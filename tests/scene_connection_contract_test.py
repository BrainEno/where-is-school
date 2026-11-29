#!/usr/bin/env python3
"""Scene-connection continuity contract (TRANS-001 / ENTRY-002 / NAMING-001/002).

Four static checks over the shipped locations, so a future agent cannot quietly
break doorway arrival, bidirectional links, place names, or exit prompts:

1. **ENTRY-FACING** — every spawn an exit actually lands on declares an arrival
   heading (`metadata/entry_facing`) or carries a non-identity rotation that
   `PlayerController.teleport()` already applies. An identity marker with no
   `entry_facing` keeps the previous room's heading (ARCHITECTURE §5h).
2. **CONNECTION-SYMMETRY** — every non-milestone exit has a reverse exit in the
   other location (same location-id pair, either direction). Milestone ends and
   explicit one-way allowances are declared here, not discovered by failing.
3. **PLACE-LOCALE** — every id in `data/story/locations.json` has a non-empty
   `place.<id>` string in both `zh-CN` and `en`, and the two locales agree on
   the key set.
4. **PROMPT-TARGET-SANITY** — exit `prompt_key`s exist in both locales, and a
   prompt that names a place (e.g. ``prompt.back_to_street``) may only be used
   when the exit's ``destination_id`` is that place.

Also pins EXIT-OUTLINE: every non-milestone exit resolves at least one
``outline_paths`` entry so both directions of a doorway can highlight.

Run with ``python3 tests/scene_connection_contract_test.py`` (CI does).
Standard library only.
"""

from __future__ import annotations

import json
import math
import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent

FAILURES: list[str] = []
CHECKS = 0

# Locations that may lack a reverse exit without being a bug. Milestone ends are
# marked on the exit itself (`is_milestone_end`); this table is only for
# intentional one-way narrative links if any appear later.
ONE_WAY_ALLOWANCE: set[tuple[str, str, str]] = set()
# (source_location, destination_location, source_exit_node)

# Prompts whose wording names a destination place. Key -> required destination_id.
PLACE_NAMED_PROMPTS: dict[str, str] = {
    "prompt.back_to_street": "street",
    "prompt.back_to_courtyard": "residential",
    "prompt.back_to_school": "front_yard",
    "prompt.back_to_classroom": "classroom",
    "prompt.return_to_corridor": "corridor",
    "prompt.back_inside": "corridor",
    "prompt.yard_to_corridor": "corridor",
    "prompt.out_gate": "street",
    "prompt.gate": "front_yard",
    "prompt.to_grove": "north_grove",
    "prompt.to_gym": "gym",
    "prompt.gym_to_grove": "north_grove",
    "prompt.grove_to_yard": "front_yard",
    "prompt.grove_to_court": "playground",
    "prompt.court_to_grove": "north_grove",
    "prompt.container_yard": "container_yard",
    "prompt.container_yard_out": "playground",
    "prompt.port": "port",
    "prompt.port_out": "container_yard",
    "prompt.alley_gate": "alley" if False else None,  # filled below carefully
    "prompt.site_gate": "site_interior",
    "prompt.site_climb": "site_interior",
    "prompt.site_porch_out": "playground",
    "prompt.yard_door": "playground",
    # `prompt.alley_gate` is bidirectional (alley <-> playground): it names the act
    # of going through the gate, not one destination, so it is intentionally absent.
    # `prompt.back_inside` is checked loosely below (corridor or classroom).
}


def check(condition: bool, message: str) -> None:
    global CHECKS
    CHECKS += 1
    if not condition:
        FAILURES.append(message)


def location_id_from_scene_path(scene_path: str) -> str:
    """res://scenes/locations/<folder>/<file>.tscn -> folder name (stable id)."""
    parts = scene_path.replace("\\", "/").split("/")
    if "locations" in parts:
        i = parts.index("locations")
        if i + 1 < len(parts):
            return parts[i + 1]
    return Path(scene_path).stem


def parse_nodes(path: Path) -> list[dict]:
    text = path.read_text(encoding="utf-8", errors="replace")
    ext: dict[str, str] = {}
    for m in re.finditer(r'\[ext_resource[^\]]*path="([^"]+)"[^\]]*id="([^"]+)"', text):
        ext[m.group(2)] = m.group(1)
    nodes: list[dict] = []
    for part in re.split(r"(?=^\[node )", text, flags=re.M):
        if not part.startswith("[node "):
            continue
        header = part.split("\n", 1)[0]
        name_m = re.search(r'name="([^"]+)"', header)
        parent_m = re.search(r'parent="([^"]*)"', header)
        type_m = re.search(r'type="([^"]+)"', header)
        inst_m = re.search(r'instance=ExtResource\("([^"]+)"\)', header)
        body = part.split("\n", 1)[1] if "\n" in part else ""
        body = re.split(r"\n\[(?!node )", body)[0]
        nodes.append(
            {
                "name": name_m.group(1) if name_m else "?",
                "parent": parent_m.group(1) if parent_m else "",
                "type": type_m.group(1) if type_m else "",
                "instance_path": ext.get(inst_m.group(1), "") if inst_m else "",
                "body": body,
                "header": header,
            }
        )
    return nodes


def prop(body: str, key: str, default: str | None = None) -> str | None:
    m = re.search(rf"^{re.escape(key)} = (.+)$", body, re.M)
    if not m:
        return default
    v = m.group(1).strip()
    if v.startswith('&"') and v.endswith('"'):
        return v[2:-1]
    if v.startswith('"') and v.endswith('"'):
        return v[1:-1]
    return v


def meta(body: str, key: str) -> str | None:
    m = re.search(rf"^metadata/{re.escape(key)} = (.+)$", body, re.M)
    if not m:
        return None
    return m.group(1).strip().strip('"')


def rotation_degrees(body: str) -> tuple[float, float, float] | None:
    m = re.search(r"^rotation_degrees = Vector3\(([^)]+)\)", body, re.M)
    if m:
        parts = [float(x.strip()) for x in m.group(1).split(",")]
        if len(parts) == 3:
            return (parts[0], parts[1], parts[2])
    m = re.search(r"transform = Transform3D\(([^)]+)\)", body)
    if m:
        nums = [float(x.strip()) for x in m.group(1).split(",")]
        if len(nums) == 12:
            # Non-identity basis counts as explicit heading for teleport().
            xx, xy, xz, yx, yy, yz, zx, zy, zz = nums[:9]
            identity = (
                abs(xx - 1) < 1e-5
                and abs(yy - 1) < 1e-5
                and abs(zz - 1) < 1e-5
                and all(abs(n) < 1e-5 for n in (xy, xz, yx, yz, zx, zy))
            )
            if not identity:
                yaw = math.degrees(math.atan2(xz, zz))
                return (0.0, round(yaw, 3), 0.0)
            return (0.0, 0.0, 0.0)
    return (0.0, 0.0, 0.0)


def has_explicit_heading(body: str) -> bool:
    if meta(body, "entry_facing") == "true":
        return True
    rot = rotation_degrees(body)
    if rot is None:
        return False
    return any(abs(a) > 0.01 for a in rot)


def load_inventory() -> tuple[list[dict], dict[tuple[str, str], dict], dict[str, str]]:
    exits: list[dict] = []
    spawns: dict[tuple[str, str], dict] = {}
    scene_loc: dict[str, str] = {}
    for path in sorted((ROOT / "scenes" / "locations").rglob("*.tscn")):
        rel = str(path.relative_to(ROOT)).replace("\\", "/")
        loc_id = location_id_from_scene_path(rel)
        scene_loc[rel] = loc_id
        for n in parse_nodes(path):
            body = n["body"]
            is_exit = "destination_scene" in body or "location_exit.tscn" in n["instance_path"]
            # Milestone ends (e.g. FarGap) carry no destination; they are still exits.
            if is_exit and (
                prop(body, "destination_scene") is not None
                or prop(body, "is_milestone_end") == "true"
            ):
                dest_res = prop(body, "destination_scene") or ""
                dest_rel = dest_res.replace("res://", "")
                exits.append(
                    {
                        "scene": rel,
                        "source_loc": loc_id,
                        "node": n["name"],
                        "dest_res": dest_rel,
                        "dest_loc": prop(body, "destination_id") or location_id_from_scene_path(dest_rel),
                        "dest_spawn": prop(body, "destination_spawn") or "default",
                        "milestone": prop(body, "is_milestone_end") == "true",
                        "prompt_key": prop(body, "prompt_key") or "",
                        "interact_id": prop(body, "interact_id") or "",
                        "outline_paths": prop(body, "outline_paths") or "",
                        "body": body,
                    }
                )
            if n["type"] == "Marker3D" and (
                "SpawnPoints" in n["parent"] or "spawn_point" in body
            ):
                spawns[(rel, n["name"])] = {
                    "scene": rel,
                    "loc": loc_id,
                    "name": n["name"],
                    "body": body,
                    "entry_facing": meta(body, "entry_facing") == "true",
                    "explicit": has_explicit_heading(body),
                }
    return exits, spawns, scene_loc


def resolve_target_spawn(exit_rec: dict, spawns: dict) -> dict | None:
    scene = exit_rec["dest_res"]
    name = exit_rec["dest_spawn"]
    if name in ("", "default"):
        for key, sp in spawns.items():
            if key[0] == scene and key[1] in ("PlayerStart", "Default", "default"):
                return sp
        # first spawn in tree order among matches
        candidates = [sp for key, sp in spawns.items() if key[0] == scene]
        return candidates[0] if candidates else None
    return spawns.get((scene, name))


def section_entry_facing(exits: list[dict], spawns: dict) -> None:
    for e in exits:
        if e["milestone"]:
            continue
        sp = resolve_target_spawn(e, spawns)
        label = (
            f"{e['source_loc']}:{e['node']} -> {e['dest_loc']}:{e['dest_spawn']} "
            f"({e['scene']})"
        )
        check(sp is not None, f"ENTRY-FACING: {label} target spawn missing")
        if sp is None:
            continue
        check(
            sp["explicit"],
            "ENTRY-FACING: "
            f"{label} lands on {sp['scene']}::{sp['name']} with identity rotation "
            f"and no metadata/entry_facing — arrival keeps the previous room's "
            f"heading. Fix: set rotation_degrees and/or metadata/entry_facing=true "
            f"on that Marker3D.",
        )


def section_symmetry(exits: list[dict]) -> None:
    # location-id pairs that have at least one exit each way
    forward: set[tuple[str, str]] = set()
    for e in exits:
        if e["milestone"]:
            continue
        forward.add((e["source_loc"], e["dest_loc"]))

    for src, dst in sorted(forward):
        if (src, dst, "*") in ONE_WAY_ALLOWANCE:
            continue
        if (dst, src) in forward:
            continue
        # find a concrete exit for the message
        sample = next(e for e in exits if e["source_loc"] == src and e["dest_loc"] == dst)
        check(
            False,
            "CONNECTION-SYMMETRY: "
            f"{src} -> {dst} has no reverse exit ({dst} -> {src}). "
            f"Example edge: {sample['scene']}::{sample['node']} "
            f"(interact_id={sample['interact_id']}). "
            f"Add a reverse LocationExit or declare ONE_WAY_ALLOWANCE.",
        )


def section_place_locale() -> None:
    locs = json.loads((ROOT / "data" / "story" / "locations.json").read_text(encoding="utf-8"))
    raw = locs["locations"]
    if isinstance(raw, dict):
        ids = sorted(raw.keys())
    else:
        ids = sorted(str(item.get("id", "")) for item in raw if item.get("id"))

    locales: dict[str, dict] = {}
    for code in ("zh-CN", "en"):
        data = json.loads(
            (ROOT / "data" / "locale" / f"{code}.json").read_text(encoding="utf-8")
        )
        locales[code] = data.get("strings", data)

    zh_keys = set(locales["zh-CN"])
    en_keys = set(locales["en"])
    check(
        zh_keys == en_keys,
        "PLACE-LOCALE: zh-CN and en key sets differ: "
        f"only_zh={sorted(zh_keys - en_keys)[:20]} only_en={sorted(en_keys - zh_keys)[:20]}",
    )

    for loc_id in ids:
        for code in ("zh-CN", "en"):
            key = f"place.{loc_id}"
            value = locales[code].get(key)
            check(
                isinstance(value, str) and value.strip() != "",
                f"PLACE-LOCALE: {code} missing or empty {key} for registered location "
                f"'{loc_id}'",
            )


def section_prompt_target(exits: list[dict]) -> None:
    locales: dict[str, dict] = {}
    for code in ("zh-CN", "en"):
        data = json.loads(
            (ROOT / "data" / "locale" / f"{code}.json").read_text(encoding="utf-8")
        )
        locales[code] = data.get("strings", data)

    for e in exits:
        key = e["prompt_key"]
        if not key:
            continue
        label = f"{e['source_loc']}:{e['node']} (prompt={key}, dest={e['dest_loc']})"
        for code in ("zh-CN", "en"):
            check(
                key in locales[code],
                f"PROMPT-TARGET-SANITY: {label} missing from {code}.locale",
            )
        required = PLACE_NAMED_PROMPTS.get(key)
        if required is None:
            continue
        # back_to_school historically lands on front_yard (school side of the gate).
        # Allow front_yard or corridor if the prompt says "school".
        if key == "prompt.back_to_school":
            ok = e["dest_loc"] in ("front_yard", "corridor")
        elif key == "prompt.back_inside":
            ok = e["dest_loc"] in ("corridor", "classroom")
        else:
            ok = e["dest_loc"] == required
        check(
            ok,
            "PROMPT-TARGET-SANITY: "
            f"{label} uses {key} which names '{required}' but the exit goes to "
            f"'{e['dest_loc']}'. Change prompt_key or the connection.",
        )


def section_exit_outline(exits: list[dict]) -> None:
    for e in exits:
        if e["milestone"]:
            continue
        check(
            bool(e["outline_paths"].strip()),
            "EXIT-OUTLINE: "
            f"{e['source_loc']}:{e['node']} ({e['scene']}) has no outline_paths — "
            f"the doorway cannot highlight. Set outline_paths to the door mesh(es).",
        )


def main() -> int:
    exits, spawns, _ = load_inventory()
    check(len(exits) >= 40, f"expected a full exit inventory, got {len(exits)} exits")
    check(len(spawns) >= 40, f"expected a full spawn inventory, got {len(spawns)} spawns")

    section_entry_facing(exits, spawns)
    section_symmetry(exits)
    section_place_locale()
    section_prompt_target(exits)
    section_exit_outline(exits)

    if FAILURES:
        print(f"SCENE_CONNECTION_CONTRACT_FAIL: {len(FAILURES)} problem(s), {CHECKS} checks")
        for line in FAILURES:
            print(f"  - {line}")
        return 1
    print(
        f"SCENE_CONNECTION_CONTRACT_OK: {CHECKS} checks; "
        f"{len(exits)} exits, {len(spawns)} spawns, 2 locales"
    )
    return 0


if __name__ == "__main__":
    sys.exit(main())
