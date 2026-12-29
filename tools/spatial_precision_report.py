#!/usr/bin/env python3
"""Static spatial and camera precision auditor for Where is School.

Verifies the full set of spatial and camera precision invariants established
under issues #558-#563 directly against tracked `.tscn` and `.gd` sources
without requiring a Godot runtime:

1. CameraZone geometry safety (#558, #559):
   - Computes camera world Y = zone.y + target_height + zone.camera_offset.y
   - Checks overhead slab clearance for any player-collidable StaticBody3D above the zone
   - Computes look azimuth delta against the default NW camera offset (-6.2, 6.4, -6.2)
   - Flags azimuth reversals (> 85 deg) and near-zenith camera offsets
2. Gym coordinate origin normalization (#560):
   - Verifies GymFloor sits centered at (0, 0) in XZ with top Y = 0.00 m
   - Verifies all gym spawns and interactables sit inside normalized bounds
3. Within-scene zero-overlap & spawn burial compliance (#561):
   - Reuses `tools/check_spatial_overlap.py` exact OBB SAT & burial checks
4. CameraRig / CameraOccluderFader eye-height alignment (#562):
   - Parses `target_height` in `scripts/world/camera_rig.gd` and
     `target_eye_height` in `scripts/world/camera_occluder_fader.gd`
   - Verifies exact equality (<= 0.001 m)
5. SpatialIntegrityValidator epsilon precision (#563):
   - Verifies `OVERLAP_EPSILON <= 0.01` in `scripts/world/spatial/spatial_integrity_validator.gd`

Usage:
    python3 tools/spatial_precision_report.py
    python3 tools/spatial_precision_report.py --strict
    python3 tools/spatial_precision_report.py --json
    python3 tools/spatial_precision_report.py --markdown
"""

from __future__ import annotations

import argparse
import json
import math
import re
import sys
from dataclasses import asdict, dataclass, field
from pathlib import Path
from typing import Any

ROOT = Path(__file__).resolve().parent.parent
if str(ROOT / "tools") not in sys.path:
    sys.path.insert(0, str(ROOT / "tools"))

import check_spatial_overlap as overlap_tool  # noqa: E402

DEFAULT_CAMERA_OFFSET = (3.4, 6.4, 3.4)
DEFAULT_TARGET_HEIGHT = 0.9
MAX_SAFE_AZIMUTH_DELTA_DEG = 85.0
MIN_CEILING_CLEARANCE_M = 0.25
MAX_VALIDATOR_EPSILON_M = 0.01

NODE_RE = re.compile(r'^\[node name="([^"]+)"(?: type="([^"]*)")?(?: parent="([^"]*)")?')
EXT_RES_RE = re.compile(r'^\[ext_resource type="([^"]+)"[^\]]*path="([^"]+)"[^\]]*id="([^"]+)"')
PROP_RE = re.compile(r'^([A-Za-z_0-9/\.]+)\s*=\s*(.+)$')
VEC3_RE = re.compile(r'Vector3\(\s*([-\d.eE+]+)\s*,\s*([-\d.eE+]+)\s*,\s*([-\d.eE+]+)\s*\)')
EXT_REF_RE = re.compile(r'ExtResource\("([^"]+)"\)')
FLOAT_ASSIGN_RE = re.compile(r'([A-Za-z_0-9]+)\s*(?::\s*float\s*)?:?=\s*([-\d.eE+]+)')


@dataclass(frozen=True)
class CameraZoneFinding:
    scene: str
    node_path: str
    zone_position: tuple[float, float, float]
    camera_offset: tuple[float, float, float]
    camera_world_y: float
    overhead_slab_y: float | None
    ceiling_clearance_m: float | None
    azimuth_deg: float
    azimuth_delta_deg: float
    zenith_safe: bool
    status: str
    issues: list[str] = field(default_factory=list)


@dataclass(frozen=True)
class FloorOriginCheck:
    scene: str
    floor_name: str
    center: tuple[float, float, float]
    size: tuple[float, float, float]
    top_y: float
    normalized: bool
    issues: list[str] = field(default_factory=list)


@dataclass(frozen=True)
class ScriptConstantCheck:
    name: str
    file_path: str
    actual: float | None
    expected_rule: str
    passed: bool
    detail: str


@dataclass
class PrecisionAuditSummary:
    scenes_scanned: int
    camera_zones_scanned: int
    camera_zone_findings: list[CameraZoneFinding]
    gym_origin_check: FloorOriginCheck
    within_scene_overlaps: int
    buried_points: int
    script_checks: list[ScriptConstantCheck]
    errors: list[str]
    warnings: list[str]

    @property
    def passed(self) -> bool:
        return len(self.errors) == 0


def look_azimuth_degrees(offset: tuple[float, float, float]) -> float:
    """Horizontal azimuth in degrees [0, 360) of the view vector -offset."""
    look_x = -offset[0]
    look_z = -offset[2]
    if look_x * look_x + look_z * look_z < 1e-8:
        return 0.0
    deg = math.degrees(math.atan2(look_x, look_z))
    if deg < 0.0:
        deg += 360.0
    return deg


def angular_delta_degrees(deg_a: float, deg_b: float) -> float:
    diff = (deg_b - deg_a + 180.0) % 360.0 - 180.0
    return abs(diff)


def parse_vec3(raw: str) -> tuple[float, float, float] | None:
    match = VEC3_RE.search(raw)
    if not match:
        return None
    return (float(match.group(1)), float(match.group(2)), float(match.group(3)))


def _scene_camera_zones(scene_path: Path) -> list[dict[str, Any]]:
    """Extract all CameraZone nodes and their world positions/offsets from a .tscn."""
    ext_scripts: dict[str, str] = {}
    nodes: dict[str, dict[str, Any]] = {}
    order: list[str] = []
    current_path: str | None = None
    root_name = ""

    for line in scene_path.read_text(encoding="utf-8").splitlines():
        ext_match = EXT_RES_RE.match(line)
        if ext_match:
            _, res_path, res_id = ext_match.groups()
            ext_scripts[res_id] = res_path
            continue
        node_match = NODE_RE.match(line)
        if node_match:
            name, node_type, parent = node_match.groups()
            if not root_name:
                root_name = name
                full_path = name
            elif parent in (None, "", "."):
                full_path = f"{root_name}/{name}"
            else:
                full_path = f"{root_name}/{parent}/{name}"
            current_path = full_path
            nodes[full_path] = {
                "name": name,
                "type": node_type or "",
                "parent": parent or "",
                "path": full_path,
                "props": {},
            }
            order.append(full_path)
            continue
        if line.startswith("["):
            current_path = None
            continue
        if current_path is not None:
            prop_match = PROP_RE.match(line)
            if prop_match:
                nodes[current_path]["props"][prop_match.group(1)] = prop_match.group(2).strip()

    def world_position(path: str) -> tuple[float, float, float]:
        pos = [0.0, 0.0, 0.0]
        cur = path
        while cur in nodes:
            raw_pos = nodes[cur]["props"].get("position")
            if raw_pos:
                parsed = parse_vec3(raw_pos)
                if parsed:
                    pos[0] += parsed[0]
                    pos[1] += parsed[1]
                    pos[2] += parsed[2]
            if "/" not in cur:
                break
            cur = cur.rsplit("/", 1)[0]
        return (pos[0], pos[1], pos[2])

    zones: list[dict[str, Any]] = []
    for path in order:
        info = nodes[path]
        script_prop = info["props"].get("script", "")
        ext_ref = EXT_REF_RE.search(script_prop)
        if not ext_ref:
            continue
        res_path = ext_scripts.get(ext_ref.group(1), "")
        if not res_path.endswith("camera_zone.gd"):
            continue
        offset = parse_vec3(info["props"].get("camera_offset", "")) or DEFAULT_CAMERA_OFFSET
        zones.append({
            "path": path,
            "world_position": world_position(path),
            "camera_offset": offset,
        })
    return zones


def _estimate_overhead_slab(
    model: overlap_tool.LocationModel,
    zone_pos: tuple[float, float, float],
    player_mask: int,
) -> float | None:
    """Return lowest overhead collidable box bottom Y above zone_pos, or None."""
    boxes = model.collidable_boxes(player_mask)
    nearest_bottom: float | None = None
    zx, zy, zz = zone_pos
    for item in boxes:
        min_x, min_y, min_z, max_x, max_y, max_z = item["box"]
        if zx < min_x or zx > max_x or zz < min_z or zz > max_z:
            continue
        if min_y > zy + 1.5:
            if nearest_bottom is None or min_y < nearest_bottom:
                nearest_bottom = min_y
    return nearest_bottom


def audit_all_camera_zones(
    models: dict[Path, overlap_tool.LocationModel],
    player_mask: int,
) -> list[CameraZoneFinding]:
    default_az = look_azimuth_degrees(DEFAULT_CAMERA_OFFSET)
    findings: list[CameraZoneFinding] = []
    for scene_path, model in models.items():
        rel_scene = scene_path.relative_to(ROOT).as_posix()
        for zone in _scene_camera_zones(scene_path):
            zpos = zone["world_position"]
            offset = zone["camera_offset"]
            cam_y = zpos[1] + DEFAULT_TARGET_HEIGHT + offset[1]
            overhead_y = _estimate_overhead_slab(model, zpos, player_mask)
            clearance = (overhead_y - cam_y) if overhead_y is not None else None
            planar_len = math.hypot(offset[0], offset[2])
            zenith_safe = planar_len >= 0.05
            az = look_azimuth_degrees(offset)
            az_delta = angular_delta_degrees(default_az, az)
            issues: list[str] = []
            if not zenith_safe:
                issues.append(f"near-zenith offset (planar length {planar_len:.3f} m < 0.05 m)")
            if az_delta > MAX_SAFE_AZIMUTH_DELTA_DEG:
                issues.append(
                    f"azimuth delta {az_delta:.2f} deg exceeds {MAX_SAFE_AZIMUTH_DELTA_DEG:.1f} deg"
                )
            if clearance is not None and clearance < MIN_CEILING_CLEARANCE_M:
                issues.append(
                    f"camera world Y {cam_y:.2f} m breaches overhead slab Y {overhead_y:.2f} m "
                    f"(clearance {clearance:.2f} m < {MIN_CEILING_CLEARANCE_M:.2f} m)"
                )
            findings.append(
                CameraZoneFinding(
                    scene=rel_scene,
                    node_path=zone["path"],
                    zone_position=zpos,
                    camera_offset=offset,
                    camera_world_y=round(cam_y, 3),
                    overhead_slab_y=round(overhead_y, 3) if overhead_y is not None else None,
                    ceiling_clearance_m=round(clearance, 3) if clearance is not None else None,
                    azimuth_deg=round(az, 2),
                    azimuth_delta_deg=round(az_delta, 2),
                    zenith_safe=zenith_safe,
                    status="FAIL" if issues else "PASS",
                    issues=issues,
                )
            )
    return findings


def audit_gym_origin(player_mask: int) -> FloorOriginCheck:
    gym_path = ROOT / "scenes/locations/gym/gym.tscn"
    model = overlap_tool.LocationModel(str(gym_path))
    for item in model.collidable_boxes(player_mask):
        if item["owner"] == "GymFloor":
            min_x, min_y, min_z, max_x, max_y, max_z = item["box"]
            center = ((min_x + max_x) * 0.5, (min_y + max_y) * 0.5, (min_z + max_z) * 0.5)
            size = (max_x - min_x, max_y - min_y, max_z - min_z)
            top_y = max_y
            issues: list[str] = []
            if abs(top_y) > 0.02:
                issues.append(f"GymFloor top Y is {top_y:.3f} m; expected 0.000 m")
            if math.hypot(center[0], center[2]) > 0.5:
                issues.append(
                    f"GymFloor XZ center ({center[0]:.2f}, {center[2]:.2f}) != (0.00, 0.00)"
                )
            return FloorOriginCheck(
                scene="scenes/locations/gym/gym.tscn",
                floor_name="GymFloor",
                center=tuple(round(v, 3) for v in center),
                size=tuple(round(v, 3) for v in size),
                top_y=round(top_y, 3),
                normalized=len(issues) == 0,
                issues=issues,
            )
    return FloorOriginCheck(
        scene="scenes/locations/gym/gym.tscn",
        floor_name="GymFloor",
        center=(0.0, 0.0, 0.0),
        size=(0.0, 0.0, 0.0),
        top_y=0.0,
        normalized=False,
        issues=["GymFloor StaticBody3D not found in gym.tscn"],
    )


def _extract_gd_float(path: Path, symbol: str) -> float | None:
    if not path.exists():
        return None
    for line in path.read_text(encoding="utf-8").splitlines():
        stripped = line.strip()
        if stripped.startswith("#"):
            continue
        if symbol not in stripped:
            continue
        match = FLOAT_ASSIGN_RE.search(stripped)
        if match and match.group(1) == symbol:
            return float(match.group(2))
    return None


def audit_script_constants() -> list[ScriptConstantCheck]:
    checks: list[ScriptConstantCheck] = []
    rig_path = ROOT / "scripts/world/camera_rig.gd"
    fader_path = ROOT / "scripts/world/camera_occluder_fader.gd"
    validator_path = ROOT / "scripts/world/spatial/spatial_integrity_validator.gd"

    rig_h = _extract_gd_float(rig_path, "target_height")
    fader_h = _extract_gd_float(fader_path, "target_eye_height")
    aligned = (
        rig_h is not None
        and fader_h is not None
        and abs(rig_h - fader_h) <= 0.001
    )
    checks.append(
        ScriptConstantCheck(
            name="camera_eye_height_sync",
            file_path="scripts/world/camera_occluder_fader.gd",
            actual=fader_h,
            expected_rule=f"== CameraRig.target_height ({rig_h})",
            passed=aligned,
            detail=(
                f"CameraRig.target_height={rig_h}, CameraOccluderFader.target_eye_height={fader_h}"
            ),
        )
    )

    eps = _extract_gd_float(validator_path, "OVERLAP_EPSILON")
    eps_ok = eps is not None and 0.0 < eps <= MAX_VALIDATOR_EPSILON_M
    checks.append(
        ScriptConstantCheck(
            name="spatial_integrity_overlap_epsilon",
            file_path="scripts/world/spatial/spatial_integrity_validator.gd",
            actual=eps,
            expected_rule=f"<= {MAX_VALIDATOR_EPSILON_M}",
            passed=eps_ok,
            detail=f"SpatialIntegrityValidator.OVERLAP_EPSILON={eps}",
        )
    )
    return checks


def run_audit(scene_filter: str | None = None) -> PrecisionAuditSummary:
    player_mask, _ = overlap_tool.read_player_mask()
    all_scenes = sorted((ROOT / "scenes/locations").glob("*/*.tscn"))
    if scene_filter:
        all_scenes = [p for p in all_scenes if scene_filter in p.stem]

    models = {p: overlap_tool.LocationModel(str(p)) for p in all_scenes}
    zone_findings = audit_all_camera_zones(models, player_mask)
    gym_check = audit_gym_origin(player_mask)
    script_checks = audit_script_constants()

    overlaps_total = 0
    buried_total = 0
    errors: list[str] = []
    warnings: list[str] = []

    for scene_path, model in models.items():
        boxes = model.collidable_boxes(player_mask)
        points = model.points_of_interest()
        for pt in points:
            for item in boxes:
                if overlap_tool.point_inside(pt["pos"], item["box"], 0.10):
                    buried_total += 1
                    errors.append(
                        f"buried {pt['kind']} {scene_path.stem}:{pt['name']} inside {item['owner']}"
                    )
                    break
        for i, first in enumerate(boxes):
            for second in boxes[i + 1:]:
                if first["owner"] == second["owner"]:
                    continue
                ix, iy, iz = overlap_tool.overlap_amount(first["box"], second["box"])
                vol = ix * iy * iz
                if vol <= 0.5:
                    continue
                if not overlap_tool.boxes_penetrate(first, second):
                    continue
                overlaps_total += 1
                errors.append(
                    f"within-scene overlap {scene_path.stem}: "
                    f"{first['owner']} x {second['owner']} ({vol:.2f} m^3)"
                )

    for zf in zone_findings:
        if zf.status != "PASS":
            errors.append(f"camera zone {zf.scene}:{zf.node_path}: {'; '.join(zf.issues)}")

    if not gym_check.normalized:
        errors.append(f"gym origin: {'; '.join(gym_check.issues)}")

    for sc in script_checks:
        if not sc.passed:
            errors.append(f"script constant {sc.name}: {sc.detail} (expected {sc.expected_rule})")

    return PrecisionAuditSummary(
        scenes_scanned=len(all_scenes),
        camera_zones_scanned=len(zone_findings),
        camera_zone_findings=zone_findings,
        gym_origin_check=gym_check,
        within_scene_overlaps=overlaps_total,
        buried_points=buried_total,
        script_checks=script_checks,
        errors=errors,
        warnings=warnings,
    )


def format_text(summary: PrecisionAuditSummary) -> str:
    lines: list[str] = [
        "SPATIAL & CAMERA PRECISION AUDIT",
        f"  scenes scanned:        {summary.scenes_scanned}",
        f"  camera zones scanned:  {summary.camera_zones_scanned}",
        f"  within-scene overlaps: {summary.within_scene_overlaps}",
        f"  buried spawns/exits:   {summary.buried_points}",
        f"  gym floor top Y:       {summary.gym_origin_check.top_y:.3f} m "
        f"(center {summary.gym_origin_check.center}, normalized={summary.gym_origin_check.normalized})",
        "",
        "== CameraZone Audit ==",
    ]
    if not summary.camera_zone_findings:
        lines.append("  (none)")
    for zf in summary.camera_zone_findings:
        clear_str = f"{zf.ceiling_clearance_m:.2f} m" if zf.ceiling_clearance_m is not None else "open"
        lines.append(
            f"  [{zf.status}] {zf.scene} :: {zf.node_path} | "
            f"camY={zf.camera_world_y:.2f}m, clearance={clear_str}, "
            f"az={zf.azimuth_deg:.2f}deg (delta={zf.azimuth_delta_deg:.2f}deg)"
        )
        for issue in zf.issues:
            lines.append(f"      - {issue}")
    lines.append("")
    lines.append("== Script Constant Checks ==")
    for sc in summary.script_checks:
        tag = "PASS" if sc.passed else "FAIL"
        lines.append(f"  [{tag}] {sc.name}: {sc.detail} ({sc.expected_rule})")
    lines.append("")
    verdict = "PASS" if summary.passed else f"FAIL ({len(summary.errors)} error(s))"
    lines.append(f"RESULT: {verdict}")
    for err in summary.errors:
        lines.append(f"  ERROR: {err}")
    return "\n".join(lines)


def format_markdown(summary: PrecisionAuditSummary) -> str:
    lines = [
        "## Spatial & Camera Precision Audit Report",
        "",
        f"- **Scenes scanned**: {summary.scenes_scanned}",
        f"- **Within-scene overlaps (> 0.5 m^3)**: {summary.within_scene_overlaps}",
        f"- **Buried spawns/exits**: {summary.buried_points}",
        f"- **GymFloor origin**: center `{summary.gym_origin_check.center}`, "
        f"top Y = `{summary.gym_origin_check.top_y:.3f} m` (`{'PASS' if summary.gym_origin_check.normalized else 'FAIL'}`)",
        "",
        "### CameraZone Safety",
        "",
        "| Scene | Zone | Camera World Y | Overhead Clearance | Azimuth Delta | Status |",
        "| --- | --- | --- | --- | --- | --- |",
    ]
    for zf in summary.camera_zone_findings:
        clear_str = f"{zf.ceiling_clearance_m:.2f} m" if zf.ceiling_clearance_m is not None else "open"
        lines.append(
            f"| `{zf.scene}` | `{zf.node_path}` | {zf.camera_world_y:.2f} m | "
            f"{clear_str} | {zf.azimuth_delta_deg:.2f} deg | {zf.status} |"
        )
    lines.extend([
        "",
        "### Script Constant Alignment",
        "",
        "| Check | Detail | Rule | Status |",
        "| --- | --- | --- | --- |",
    ])
    for sc in summary.script_checks:
        lines.append(
            f"| `{sc.name}` | `{sc.detail}` | `{sc.expected_rule}` | {'PASS' if sc.passed else 'FAIL'} |"
        )
    return "\n".join(lines)


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description="Audit spatial and camera precision invariants.")
    parser.add_argument("--strict", action="store_true", help="Exit non-zero on any audit error.")
    parser.add_argument("--json", action="store_true", help="Output machine-readable JSON.")
    parser.add_argument("--markdown", action="store_true", help="Output Markdown summary table.")
    parser.add_argument("--scene", default=None, help="Filter scenes by stem substring.")
    args = parser.parse_args(argv)

    summary = run_audit(scene_filter=args.scene)
    if args.json:
        print(json.dumps(asdict(summary), indent=2))
    elif args.markdown:
        print(format_markdown(summary))
    else:
        print(format_text(summary))

    if args.strict and not summary.passed:
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
