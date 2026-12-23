#!/usr/bin/env python3
"""Static spatial-overlap checker for the location stages (no Godot needed).

Background: every location scene is authored around its own origin (stage design,
see docs/MAP_PLAN.md "Coordinate systems"), so this tool reports three things:

  [1] BLOCKING - a spawn point or LocationExit whose world position sits inside a
      player-collidable solid (layer & player collision_mask). A player would
      spawn stuck or an exit would be unreachable. Currently 0; keep it 0.
  [2] WARN     - within-scene BoxShape3D interpenetration above --min-volume.
      Pairs that match known construction conventions (building seated in plinth,
      wall-corner join, thin ground/ceiling seam, stair-guard tolerance) are
      labelled [convention]; everything else is [SUSPECT] and needs a visual
      check in the editor. Report-mode by default; --strict turns suspects into
      a failing exit code.
  [3] INFO     - cross-location bounding-box overlay matrix (top pairs). Expected
      under the stage design; printed for documentation/review only.

Exit codes: 0 = clean (suspects allowed in report mode), 1 = blocking findings
(or suspects with --strict), 2 = usage/parse error.

Enabling as a gate: wire `python3 tools/check_spatial_overlap.py --strict` into
pre-commit/CI only after the suspect list has been worked through once (plan:
stabilise one or two iterations in report mode first).
"""

from __future__ import annotations

import argparse
import glob
import math
import os
import re
import sys

REPO_ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
PLAYER_SCENE = os.path.join(REPO_ROOT, "scenes", "actors", "player", "player.tscn")
LOCATION_GLOB = os.path.join(REPO_ROOT, "scenes", "locations", "*", "*.tscn")

# Fallback if player.tscn cannot be read: last audited value (2026-11-29).
DEFAULT_PLAYER_MASK = 37

BLOCK_MARGIN = 0.10  # metres of shrink before a point counts as "buried"
CROSS_MIN_VOLUME = 200.0  # m^3 before a cross-location overlay pair is listed
CROSS_TOP = 10


# --------------------------------------------------------------------------- #
# .tscn text parsing (no engine; binary resources are ignored)
# --------------------------------------------------------------------------- #
def parse_scene(path: str):
    """Return (ext_resources, sub_resources, nodes) from a text .tscn file.

    Node/ext/sub headers are single lines; taking everything up to the FIRST ']'
    truncates headers containing groups=["..."] - always strip only the final
    closing bracket of the line instead.
    """
    with open(path, encoding="utf-8", errors="replace") as handle:
        lines = handle.read().splitlines()

    ext: dict[str, str] = {}
    subs: dict[str, tuple[str, dict[str, str]]] = {}
    nodes: list[tuple[dict, dict]] = []

    index = 0
    while index < len(lines):
        line = lines[index]
        stripped = line.strip()
        if stripped.startswith("[ext_resource ") and stripped.endswith("]"):
            attrs = dict(re.findall(r'(\w+)="([^"]*)"', stripped[len("[ext_resource ") : -1]))
            if "id" in attrs and "path" in attrs:
                ext[attrs["id"]] = attrs["path"]
        elif stripped.startswith("[sub_resource ") and stripped.endswith("]"):
            attrs = dict(re.findall(r'(\w+)="([^"]*)"', stripped[len("[sub_resource ") : -1]))
            body: dict[str, str] = {}
            index += 1
            while index < len(lines) and not lines[index].lstrip().startswith("["):
                entry = lines[index].strip()
                if entry and "=" in entry:
                    key, value = entry.split("=", 1)
                    body[key.strip()] = value.strip()
                index += 1
            index -= 1
            subs[attrs.get("id", "")] = (attrs.get("type", ""), body)
        elif stripped.startswith("[node ") and stripped.endswith("]"):
            header = stripped[len("[node ") : -1]
            attrs = dict(re.findall(r'(\w+)="([^"]*)"', header))
            attrs["_raw"] = header
            match = re.search(r'instance=ExtResource\("([^"]+)"\)', header)
            if match:
                attrs["instance_id"] = match.group(1)
            body = {}
            index += 1
            while index < len(lines) and not lines[index].lstrip().startswith("["):
                entry = lines[index].strip()
                if entry and "=" in entry and not entry.startswith("["):
                    key, value = entry.split("=", 1)
                    body[key.strip()] = value.strip()
                index += 1
            index -= 1
            nodes.append((attrs, body))
        index += 1
    return ext, subs, nodes


def vector3(text: str) -> tuple[float, float, float]:
    """Parse the inside of Vector3(...). Never regex bare numbers over the raw
    string: 'Vector3(' itself ends with a digit that would be swallowed first."""
    match = re.search(r"\(([^)]*)\)", text)
    if not match:
        return (0.0, 0.0, 0.0)
    parts = [part.strip() for part in match.group(1).split(",")]
    if len(parts) < 3:
        return (0.0, 0.0, 0.0)
    return (float(parts[0]), float(parts[1]), float(parts[2]))


def parse_transform3d(text: str) -> Transform | None:
    """Parse Transform3D(bx.x, by.x, bz.x, bx.y, by.y, bz.y, bx.z, by.z, bz.z, ox, oy, oz)."""
    match = re.search(r"Transform3D\(([^)]*)\)", text)
    if not match:
        return None
    parts = [part.strip() for part in match.group(1).split(",")]
    if len(parts) != 12:
        return None
    vals = [float(p) for p in parts]
    basis = [
        [vals[0], vals[1], vals[2]],
        [vals[3], vals[4], vals[5]],
        [vals[6], vals[7], vals[8]],
    ]
    return Transform(basis, (vals[9], vals[10], vals[11]))


def compose_transform(parent: Transform, local: Transform) -> Transform:
    basis = [
        [sum(parent.basis[i][k] * local.basis[k][j] for k in range(3)) for j in range(3)]
        for i in range(3)
    ]
    moved = rotate(parent.basis, local.origin)
    origin = (parent.origin[0] + moved[0], parent.origin[1] + moved[1], parent.origin[2] + moved[2])
    return Transform(basis, origin)


# --------------------------------------------------------------------------- #
# Transforms and boxes
# --------------------------------------------------------------------------- #
def euler_basis(rx: float, ry: float, rz: float) -> list[list[float]]:
    rx, ry, rz = map(math.radians, (rx, ry, rz))
    cy, sy = math.cos(ry), math.sin(ry)
    cx, sx = math.cos(rx), math.sin(rx)
    cz, sz = math.cos(rz), math.sin(rz)
    return [
        [cy * cz + sy * sx * sz, -cy * sz + sy * sx * cz, sy * cx],
        [cx * sz, cx * cz, -sx],
        [-sy * cz + cy * sx * sz, sy * sz + cy * sx * cz, cy * cx],
    ]


def rotate(matrix: list[list[float]], vec: tuple[float, float, float]) -> tuple[float, float, float]:
    return (
        matrix[0][0] * vec[0] + matrix[0][1] * vec[1] + matrix[0][2] * vec[2],
        matrix[1][0] * vec[0] + matrix[1][1] * vec[1] + matrix[1][2] * vec[2],
        matrix[2][0] * vec[0] + matrix[2][1] * vec[1] + matrix[2][2] * vec[2],
    )


class Transform:
    __slots__ = ("basis", "origin")

    def __init__(self, basis: list[list[float]], origin: tuple[float, float, float]):
        self.basis = basis
        self.origin = origin


IDENTITY = Transform([[1.0, 0.0, 0.0], [0.0, 1.0, 0.0], [0.0, 0.0, 1.0]], (0.0, 0.0, 0.0))


def compose(parent: Transform, local_pos, local_rot, local_scale) -> Transform:
    local_basis = euler_basis(*local_rot)
    scaled = [
        [local_basis[i][0] * local_scale[0], local_basis[i][1] * local_scale[1], local_basis[i][2] * local_scale[2]]
        for i in range(3)
    ]
    basis = [
        [sum(parent.basis[i][k] * scaled[k][j] for k in range(3)) for j in range(3)]
        for i in range(3)
    ]
    moved = rotate(parent.basis, local_pos)
    origin = (parent.origin[0] + moved[0], parent.origin[1] + moved[1], parent.origin[2] + moved[2])
    return Transform(basis, origin)


def box_aabb(props: dict[str, str], transform: Transform) -> tuple[float, ...]:
    size = vector3(props.get("size", "2 2 2"))
    half = (size[0] / 2.0, size[1] / 2.0, size[2] / 2.0)
    xs, ys, zs = [], [], []
    for sx in (-half[0], half[0]):
        for sy in (-half[1], half[1]):
            for sz in (-half[2], half[2]):
                corner = rotate(transform.basis, (sx, sy, sz))
                xs.append(transform.origin[0] + corner[0])
                ys.append(transform.origin[1] + corner[1])
                zs.append(transform.origin[2] + corner[2])
    return (min(xs), min(ys), min(zs), max(xs), max(ys), max(zs))


def overlap_amount(a: tuple[float, ...], b: tuple[float, ...]) -> tuple[float, float, float]:
    return (
        min(a[3], b[3]) - max(a[0], b[0]),
        min(a[4], b[4]) - max(a[1], b[1]),
        min(a[5], b[5]) - max(a[2], b[2]),
    )


def point_inside(point, box: tuple[float, ...], margin: float) -> bool:
    return (
        box[0] + margin <= point[0] <= box[3] - margin
        and box[1] + margin <= point[1] <= box[4] - margin
        and box[2] + margin <= point[2] <= box[5] - margin
    )


def box_corners(props: dict[str, str], transform: Transform) -> list[tuple[float, float, float]]:
    """The 8 world-space corners of an oriented box (AABB's exact source)."""
    size = vector3(props.get("size", "2 2 2"))
    half = (size[0] / 2.0, size[1] / 2.0, size[2] / 2.0)
    corners = []
    for sx in (-half[0], half[0]):
        for sy in (-half[1], half[1]):
            for sz in (-half[2], half[2]):
                corner = rotate(transform.basis, (sx, sy, sz))
                corners.append(
                    (transform.origin[0] + corner[0], transform.origin[1] + corner[1], transform.origin[2] + corner[2])
                )
    return corners


def box_axes(transform: Transform) -> list[tuple[float, float, float]]:
    """The 3 unit face normals of an oriented box."""
    axes = []
    for column in range(3):
        axis = (transform.basis[0][column], transform.basis[1][column], transform.basis[2][column])
        length = math.sqrt(axis[0] ** 2 + axis[1] ** 2 + axis[2] ** 2)
        if length > 1e-9:
            axes.append((axis[0] / length, axis[1] / length, axis[2] / length))
    return axes


def boxes_penetrate(first: dict, second: dict, margin: float = 1e-6) -> bool:
    """Exact oriented-box overlap test (separating axis theorem).

    AABB overlap of rotated boxes is a large over-estimate: a thin tilted
    plank's AABB is as fat as its full length, so an AABB-only check reports
    multi-cubic-metre 'penetrations' where the true clip is a few centimetres
    (or nothing at all). Only pairs whose oriented boxes truly penetrate
    past `margin` are reported; boxes that merely touch are not penetrations.
    """
    axes = list(first["axes"]) + list(second["axes"])
    for a in first["axes"]:
        for b in second["axes"]:
            cross = (
                a[1] * b[2] - a[2] * b[1],
                a[2] * b[0] - a[0] * b[2],
                a[0] * b[1] - a[1] * b[0],
            )
            length = math.sqrt(cross[0] ** 2 + cross[1] ** 2 + cross[2] ** 2)
            if length > 1e-7:
                axes.append((cross[0] / length, cross[1] / length, cross[2] / length))
    for axis in axes:
        pa = [p[0] * axis[0] + p[1] * axis[1] + p[2] * axis[2] for p in first["corners"]]
        pb = [p[0] * axis[0] + p[1] * axis[1] + p[2] * axis[2] for p in second["corners"]]
        lo = max(min(pa), min(pb))
        hi = min(max(pa), max(pb))
        if hi - lo <= margin:
            return False  # gap (or exact touch) on this axis: separated
    return True


# --------------------------------------------------------------------------- #
# Per-location world model
# --------------------------------------------------------------------------- #
class LocationModel:
    """World transforms, collidable boxes and spawn/exit points of one .tscn."""

    def __init__(self, path: str):
        self.path = path
        self.file = os.path.basename(path)
        self.location_id = self.file[:-5]
        self.ext, self.subs, raw_nodes = parse_scene(path)
        self.nodes: list[tuple[str, str | None, dict, dict]] = []
        for attrs, props in raw_nodes:
            name = attrs.get("name", "?")
            parent = attrs.get("parent", None)
            if parent is None:
                node_path = "."
            elif parent == ".":
                node_path = name
            else:
                node_path = f"{parent}/{name}"
            self.nodes.append((node_path, parent, attrs, props))

        self.transforms: dict[str, Transform] = {}
        self.broken: set[str] = set()
        self.body_layers: dict[str, int] = {}
        for node_path, parent, attrs, props in self.nodes:
            local_t3d = parse_transform3d(props["transform"]) if "transform" in props else None
            if parent is None:
                if local_t3d is not None:
                    self.transforms[node_path] = local_t3d
                else:
                    pos = vector3(props["position"]) if "position" in props else (0.0, 0.0, 0.0)
                    rot = vector3(props["rotation_degrees"]) if "rotation_degrees" in props else (0.0, 0.0, 0.0)
                    scale = vector3(props["scale"]) if "scale" in props else (1.0, 1.0, 1.0)
                    self.transforms[node_path] = compose(IDENTITY, pos, rot, scale)
                continue
            parent_path = parent if parent != "." else ""
            if parent_path and parent_path not in self.transforms:
                # Ancestor lives in an instanced sub-scene: chain collapses here.
                self.broken.add(node_path)
                self.transforms[node_path] = IDENTITY
                continue
            base = self.transforms.get(parent_path, IDENTITY)
            if local_t3d is not None:
                self.transforms[node_path] = compose_transform(base, local_t3d)
            else:
                pos = vector3(props["position"]) if "position" in props else (0.0, 0.0, 0.0)
                rot = vector3(props["rotation_degrees"]) if "rotation_degrees" in props else (0.0, 0.0, 0.0)
                scale = vector3(props["scale"]) if "scale" in props else (1.0, 1.0, 1.0)
                self.transforms[node_path] = compose(base, pos, rot, scale)
            if attrs.get("type") == "StaticBody3D" or "collision_layer" in props:
                self.body_layers[node_path] = int(props.get("collision_layer", "1"))

    def chain_ok(self, node_path: str) -> bool:
        parts = node_path.split("/")
        for depth in range(len(parts)):
            if "/".join(parts[: depth + 1]) in self.broken:
                return False
        return node_path not in self.broken

    def layer_of(self, node_path: str, default: int = 1) -> int:
        current = node_path
        while current and current != ".":
            if current in self.body_layers:
                return self.body_layers[current]
            current = current.rsplit("/", 1)[0] if "/" in current else ""
        return default

    def collidable_boxes(self, player_mask: int) -> list[dict]:
        boxes = []
        for node_path, parent, attrs, props in self.nodes:
            if "shape" not in props:
                continue
            match = re.search(r'SubResource\("([^"]+)"\)', props["shape"])
            if not match:
                continue
            sub_type, sub_props = self.subs.get(match.group(1), ("?", {}))
            if sub_type != "BoxShape3D" or not self.chain_ok(node_path):
                continue
            layer = self.layer_of(node_path)
            if not (layer & player_mask):
                continue  # occluder-only (e.g. layer 128 tree canopies): not physical
            owner = parent if parent not in (None, ".") else node_path
            transform = self.transforms.get(node_path, IDENTITY)
            boxes.append(
                {
                    "path": node_path,
                    "owner": owner,
                    "layer": layer,
                    "box": box_aabb(sub_props, transform),
                    "corners": box_corners(sub_props, transform),
                    "axes": box_axes(transform),
                }
            )
        return boxes

    def points_of_interest(self) -> list[dict]:
        found = []
        for node_path, parent, attrs, props in self.nodes:
            if "position" not in props:
                continue
            kind = None
            if "spawn_point" in attrs.get("_raw", ""):
                kind = "SPAWN"
            instance_id = attrs.get("instance_id")
            if instance_id and "location_exit" in self.ext.get(instance_id, ""):
                kind = "EXIT"
            if kind is None:
                continue
            origin = self.transforms.get(node_path, IDENTITY).origin
            found.append({"kind": kind, "name": attrs.get("name", "?"), "pos": origin})
        return found


def read_player_mask() -> tuple[int, str]:
    try:
        with open(PLAYER_SCENE, encoding="utf-8", errors="replace") as handle:
            match = re.search(r"collision_mask = (\d+)", handle.read())
        if match:
            return int(match.group(1)), os.path.relpath(PLAYER_SCENE, REPO_ROOT)
    except OSError:
        pass
    return DEFAULT_PLAYER_MASK, "fallback constant"


# --------------------------------------------------------------------------- #
# Classification of within-scene penetrations
# --------------------------------------------------------------------------- #
def classify_pair(owner_a: str, owner_b: str, ix: float, iy: float, iz: float) -> tuple[str, str]:
    """Return (label, detail). label in {'convention', 'suspect'}."""
    a = owner_a.lower()
    b = owner_b.lower()
    thin = min(ix, iy, iz)

    # Explicit suspects from the 2026-11 spatial review: walkable ramps through
    # container shells, and the school back wall into the east estate block.
    ramp = ("planks" in a or "tyre" in a or "ramp" in a, "planks" in b or "tyre" in b or "ramp" in b)
    container = ("container" in a, "container" in b)
    if (ramp[0] and container[1]) or (ramp[1] and container[0]):
        return "suspect", "ramp/plank through a container shell - needs visual check"
    pair = {a, b}
    if any("schoolbackwall" in name for name in pair) and any("estateblock" in name for name in pair):
        return "suspect", "school back wall x estate block - needs visual check"

    if "plinth" in a or "plinth" in b:
        return "convention", "building seated in its plinth"
    if ("guard" in a or "guard" in b) and thin <= 0.5:
        return "convention", "stair guard tolerance"
    if thin <= 0.2:
        return "convention", "thin ground/ceiling seam"
    wallish = lambda name: ("wall" in name or "pier" in name)  # noqa: E731
    if wallish(a) and wallish(b) and thin <= 0.5:
        return "convention", "wall-corner join"
    return "suspect", "unclassified interpenetration - needs visual check"


# --------------------------------------------------------------------------- #
# Main
# --------------------------------------------------------------------------- #
def _enable_utf8_stdio() -> None:
    """Keep the report printable on a default Windows GBK PowerShell console.

    There stdout/stderr default to the cp936/gbk codec, which cannot encode the
    "m³" in the section headings: Python raises UnicodeEncodeError and the
    process dies with the wrong exit code (1 instead of the documented 0).
    Reconfiguring both streams to UTF-8 preserves the exact output text and
    the exit-code contract (0 = report clean, 1 = blocking or --strict
    suspects, 2 = usage); a UTF-8 terminal stays byte-identical to before.
    main() is the only entry point and no print happens before it, so calling
    this first covers every write including --help and parser errors.
    """
    for stream in (sys.stdout, sys.stderr):
        reconfigure = getattr(stream, "reconfigure", None)
        if reconfigure is None:
            continue
        try:
            reconfigure(encoding="utf-8")
        except (ValueError, OSError):
            pass


def main() -> int:
    _enable_utf8_stdio()
    parser = argparse.ArgumentParser(description="Static spatial overlap checker for location stages")
    parser.add_argument("--min-volume", type=float, default=0.5, help="m^3 before a within-scene pair is listed")
    parser.add_argument("--strict", action="store_true", help="exit 1 on [SUSPECT] pairs as well")
    parser.add_argument("--matrix-min", type=float, default=CROSS_MIN_VOLUME, help="m^3 before a cross-location pair is listed")
    parser.add_argument("--matrix-top", type=int, default=CROSS_TOP, help="how many cross-location pairs to print")
    args = parser.parse_args()

    paths = sorted(glob.glob(LOCATION_GLOB))
    if not paths:
        print(f"error: no location scenes under {LOCATION_GLOB}", file=sys.stderr)
        return 2

    player_mask, mask_source = read_player_mask()
    print(f"player collision_mask = {player_mask} (from {mask_source})")
    print(f"locations: {len(paths)} scene files\n")

    models = [LocationModel(path) for path in paths]

    # [1] spawn/exit buried inside a player-collidable solid
    print(f"== [1/3] spawns & exits buried in player-collidable solids (margin {BLOCK_MARGIN:.2f} m) ==")
    buried = 0
    for model in models:
        boxes = model.collidable_boxes(player_mask)
        for poi in model.points_of_interest():
            for solid in boxes:
                if point_inside(poi["pos"], solid["box"], BLOCK_MARGIN):
                    buried += 1
                    pos = ", ".join(f"{coord:.2f}" for coord in poi["pos"])
                    print(f"  BLOCK {model.location_id}: {poi['kind']} {poi['name']} ({pos}) inside {solid['path']}")
    print(f"TOTAL buried: {buried}\n")

    # [2] within-scene interpenetration
    print(f"== [2/3] within-scene penetrations (player-collidable, volume > {args.min_volume} m³) ==")
    total_pairs = 0
    suspect_pairs = 0
    exact_filtered = 0
    for model in models:
        boxes = model.collidable_boxes(player_mask)
        for i in range(len(boxes)):
            for j in range(i + 1, len(boxes)):
                first, second = boxes[i], boxes[j]
                if first["owner"] == second["owner"]:
                    continue
                if first["path"].startswith(second["path"] + "/") or second["path"].startswith(first["path"] + "/"):
                    continue  # shape under the same body chain
                ix, iy, iz = overlap_amount(first["box"], second["box"])
                if ix <= 0.02 or iy <= 0.02 or iz <= 0.02:
                    continue
                volume = ix * iy * iz
                if volume <= args.min_volume:
                    continue
                if not boxes_penetrate(first, second):
                    # Exact oriented-box test: the AABB above is only a cheap
                    # pre-filter. Rotated boxes (planks, ramps, stairs) overlap
                    # fat AABBs while not actually touching, so this gate keeps
                    # the report honest without touching the classification
                    # rules or the volume threshold.
                    exact_filtered += 1
                    continue
                label, detail = classify_pair(first["owner"], second["owner"], ix, iy, iz)
                total_pairs += 1
                if label == "suspect":
                    suspect_pairs += 1
                print(
                    f"  [{label.upper():10s}] {model.location_id}: {first['owner']} x {second['owner']} "
                    f"pen=({ix:.2f},{iy:.2f},{iz:.2f}) vol={volume:.2f} - {detail}"
                )
    print(f"AABB pre-filter overlaps with no true box penetration (exact test): {exact_filtered}")
    print(f"TOTAL: {total_pairs}  (suspect: {suspect_pairs}, convention: {total_pairs - suspect_pairs})\n")

    # [3] cross-location overlay (stage design: expected, info only)
    print(f"== [3/3] cross-location overlay pairs > {args.matrix_min} m³ (stage design - info only) ==")
    extents: dict[str, tuple[float, ...]] = {}
    for model in models:
        boxes = model.collidable_boxes(player_mask)
        if not boxes:
            continue
        xs0 = min(b["box"][0] for b in boxes)
        ys0 = min(b["box"][1] for b in boxes)
        zs0 = min(b["box"][2] for b in boxes)
        xs1 = max(b["box"][3] for b in boxes)
        ys1 = max(b["box"][4] for b in boxes)
        zs1 = max(b["box"][5] for b in boxes)
        extents[model.location_id] = (xs0, ys0, zs0, xs1, ys1, zs1)
    overlay_pairs = []
    ids = sorted(extents)
    for i in range(len(ids)):
        for j in range(i + 1, len(ids)):
            ix, iy, iz = overlap_amount(extents[ids[i]], extents[ids[j]])
            if ix > 0 and iy > 0 and iz > 0:
                volume = ix * iy * iz
                if volume > args.matrix_min:
                    overlay_pairs.append((volume, ids[i], ids[j]))
    overlay_pairs.sort(reverse=True)
    print(f"locations with geometry: {len(extents)}; pairs > {args.matrix_min} m³: {len(overlay_pairs)}")
    for volume, first, second in overlay_pairs[: args.matrix_top]:
        print(f"  {first} x {second}: {volume:,.0f} m³")
    print(
        "NOTE: locations are stages (docs/MAP_PLAN.md, 'Coordinate systems'); "
        "overlay overlap is expected and never happens at runtime.\n"
    )

    # [4] Multi-floor campus architectural blueprint audit
    blueprint_errors: list[str] = []
    print("== [4/4] campus spatial blueprint zero-overlap audit ==")
    try:
        tools_dir = os.path.join(REPO_ROOT, "tools")
        if tools_dir not in sys.path:
            sys.path.insert(0, tools_dir)
        from architecture.campus_blueprint import build_campus_blueprint, validate_blueprint

        bp = build_campus_blueprint()
        bp_result = validate_blueprint(bp)
        blueprint_errors = [f.message for f in bp_result.errors]
        total_rooms = sum(len(floor.rooms) for floor in bp.floors)
        print(
            f"blueprint floors: {len(bp.floors)}, rooms/bays: {total_rooms}, "
            f"errors: {len(blueprint_errors)}"
        )
        for err in blueprint_errors:
            print(f"  [BLUEPRINT] {err}")
    except Exception as exc:  # pragma: no cover - defensive fallback
        blueprint_errors = [f"failed to load campus blueprint: {exc}"]
        print(f"  [BLUEPRINT] {blueprint_errors[0]}")
    print()

    # Result
    if buried:
        print(f"RESULT: FAIL ({buried} spawn/exit point(s) buried in a collidable solid)")
        return 1
    if blueprint_errors and args.strict:
        print(f"RESULT: FAIL ({len(blueprint_errors)} campus blueprint violation(s) with --strict)")
        return 1
    if suspect_pairs and args.strict:
        print(f"RESULT: FAIL ({suspect_pairs} suspect penetration(s) with --strict)")
        return 1
    mode = "strict" if args.strict else "report"
    print(f"RESULT: PASS [{mode}] (0 buried points; {suspect_pairs} suspect pair(s) listed above)")
    return 0


if __name__ == "__main__":
    sys.exit(main())
