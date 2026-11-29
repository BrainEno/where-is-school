#!/usr/bin/env python3
"""Scene-connection inventory: the data every connection test reasons about.

Reads `data/story/locations.json` for the registered locations, then parses each
location's `.tscn` as text (the same lines the engine reads) for:

- every `LocationExit` instance — destination scene/spawn/id, prompt key, milestone;
- every `spawn_point` marker — rotation, `metadata/entry_facing`, `metadata/entry_walk`,
  and its composed global position (parent transforms folded in).

No engine is required, which is why `tests/connection_symmetry_test.py`,
`tests/place_locale_test.py` and `tests/prompt_target_sanity_test.py` import this
module instead of each re-implementing the parse. The command-line modes are the
authoring aid built on the same library:

    python3 tools/scene_connections.py            # human-readable edge table
    python3 tools/scene_connections.py --derive   # pair each edge with its return
                                                  # doorway and derive the arrival yaw
    python3 tools/scene_connections.py --json     # machine-readable dump

`--derive` is how the TRANS-001 heading fixes were computed (yaw so the doorway sits
behind the player); it is re-run by hand when a spawn moves, not by CI.
"""

from __future__ import annotations

import argparse
import json
import math
import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
LOCATIONS_JSON = ROOT / "data" / "story" / "locations.json"
EXIT_SCENE = "res://scenes/interaction/location_exit.tscn"

NODE_RE = re.compile(r'^\[node name="([^"]+)"(.*)\]$')
ATTR_RE = re.compile(r"^([A-Za-z_][A-Za-z0-9_/]*) = (.+)$")
VECTOR_RE = re.compile(r"Vector3\(([^)]*)\)")
TRANSFORM_RE = re.compile(r"Transform3D\(([^)]*)\)")


def parse_tscn(path: Path) -> list[dict]:
    """Return the scene's node headers with their directly attached properties."""
    nodes: list[dict] = []
    current: dict | None = None
    for raw in path.read_text(encoding="utf-8").splitlines():
        line = raw.rstrip()
        m = NODE_RE.match(line)
        if m:
            current = {"name": m.group(1), "header": m.group(2), "props": {}}
            nodes.append(current)
            continue
        if current is None:
            continue
        a = ATTR_RE.match(line)
        if a:
            current["props"][a.group(1)] = a.group(2)
    return nodes


def parse_ext_resources(path: Path) -> dict[str, str]:
    out: dict[str, str] = {}
    for raw in path.read_text(encoding="utf-8").splitlines():
        m = re.match(r'\[ext_resource type="PackedScene" path="([^"]+)" id="([^"]+)"\]', raw)
        if m:
            out[m.group(2)] = m.group(1)
    return out


def unquote_string(value: str) -> str:
    value = value.strip()
    if value.startswith('"') and value.endswith('"'):
        return value[1:-1]
    return value


def parse_string_name(value: str) -> str:
    value = value.strip()
    if value.startswith('&"') and value.endswith('"'):
        return value[2:-1]
    return unquote_string(value)


def is_exit_instance(node: dict, ext_resources: dict[str, str]) -> bool:
    m = re.search(r'instance=ExtResource\("([^"]+)"\)', node["header"])
    return bool(m) and ext_resources.get(m.group(1)) == EXIT_SCENE


def _vector3(text: str) -> tuple[float, float, float] | None:
    m = VECTOR_RE.search(text)
    if not m:
        return None
    nums = [p.strip() for p in m.group(1).split(",")]
    if len(nums) != 3:
        return None
    try:
        return (float(nums[0]), float(nums[1]), float(nums[2]))
    except ValueError:
        return None


def rotation_degrees(node: dict) -> tuple[float, float, float] | None:
    """The marker's (x, y, z) rotation in degrees, yaw recovered from a full transform too."""
    if "rotation_degrees" in node["props"]:
        vec = _vector3(node["props"]["rotation_degrees"])
        if vec is not None:
            return vec
    if "transform" in node["props"]:
        m = TRANSFORM_RE.search(node["props"]["transform"])
        if m:
            nums = [p.strip() for p in m.group(1).split(",")]
            if len(nums) == 12:
                vals = [float(n) for n in nums]
                # Godot Transform3D text: xx, xy, xz, yx, yy, yz, zx, zy, zz, ox, oy, oz
                yaw = math.degrees(math.atan2(-vals[6], -vals[8]))
                return (0.0, round(yaw, 3), 0.0)
    return None


def _local_transform(props: dict) -> tuple[tuple[float, float, float], float]:
    """(position, yaw_degrees) of a node from its own properties."""
    pos = (0.0, 0.0, 0.0)
    if "position" in props:
        vec = _vector3(props["position"])
        if vec is not None:
            pos = vec
    elif "transform" in props:
        m = TRANSFORM_RE.search(props["transform"])
        if m:
            nums = [p.strip() for p in m.group(1).split(",")]
            if len(nums) == 12:
                vals = [float(n) for n in nums]
                yaw = math.degrees(math.atan2(-vals[6], -vals[8]))
                return (vals[9], vals[10], vals[11]), yaw
    rot = rotation_degrees({"props": props})
    return pos, (rot[1] if rot is not None else 0.0)


def compose_global_positions(nodes: list[dict]) -> dict[str, tuple[float, float, float]]:
    """Global (x, y, z) of every node, composing yaw-only transforms down parent paths."""
    local: dict[str, tuple[tuple[float, float, float], float, str]] = {}
    order: list[str] = []
    for node in nodes:
        m = re.search(r'parent="([^"]+)"', node["header"])
        parent = m.group(1) if m else "."
        path = node["name"] if parent == "." else f"{parent}/{node['name']}"
        pos, yaw = _local_transform(node["props"])
        local[path] = (pos, yaw, parent)
        order.append(path)

    def resolve(path: str) -> tuple[tuple[float, float, float], float]:
        if path not in local:
            # A parent the scene file never declares (a sub-scene root) is identity.
            return (0.0, 0.0, 0.0), 0.0
        pos, yaw, parent = local[path]
        if parent == ".":
            return pos, yaw
        ppos, pyaw = resolve(parent)
        c = math.cos(math.radians(pyaw))
        s = math.sin(math.radians(pyaw))
        rx = pos[0] * c + pos[2] * s
        rz = -pos[0] * s + pos[2] * c
        return (ppos[0] + rx, ppos[1] + pos[1], ppos[2] + rz), pyaw + yaw

    out: dict[str, tuple[float, float, float]] = {}
    for path in order:
        out[path] = resolve(path)[0]
    # Exits and spawns are referenced by node name; keep a name lookup too.
    return {path.split("/")[-1]: pos for path, pos in out.items()}


def load_locations() -> dict:
    return json.loads(LOCATIONS_JSON.read_text(encoding="utf-8"))["locations"]


def scene_path_for(entry: dict) -> Path:
    return ROOT / entry["scene"].replace("res://", "")


def collect() -> dict:
    """The full inventory: registered locations, per-scene spawns/exits, travel edges."""
    locations = load_locations()
    scenes: dict[str, dict] = {}
    for loc_id, entry in locations.items():
        path = scene_path_for(entry)
        if not path.exists():
            scenes[loc_id] = {"error": f"scene missing: {entry['scene']}"}
            continue
        ext = parse_ext_resources(path)
        nodes = parse_tscn(path)
        globals_ = compose_global_positions(nodes)
        spawns = {}
        for node in nodes:
            header = node["header"]
            if 'type="Marker3D"' not in header or "spawn_point" not in header:
                continue
            spawns[node["name"]] = {
                "rotation_degrees": rotation_degrees(node),
                "entry_facing": node["props"].get("metadata/entry_facing") == "true",
                "entry_walk": node["props"].get("metadata/entry_walk"),
                "global_position": globals_.get(node["name"]),
            }
        exits = []
        for node in nodes:
            if not is_exit_instance(node, ext):
                continue
            props = node["props"]
            exits.append({
                "exit_node": node["name"],
                "interact_id": parse_string_name(props.get("interact_id", '""')),
                "prompt_key": unquote_string(props.get("prompt_key", '""')),
                "prompt_text": unquote_string(props.get("prompt_text", '""')),
                "destination_scene": unquote_string(props.get("destination_scene", '""')),
                "destination_spawn": parse_string_name(props.get("destination_spawn", '""')),
                "destination_id": parse_string_name(props.get("destination_id", '""')),
                "is_milestone_end": props.get("is_milestone_end") == "true",
                "required_flag": parse_string_name(props.get("required_flag", '""')),
                "global_position": globals_.get(node["name"]),
            })
        scenes[loc_id] = {"scene": entry["scene"], "spawns": spawns, "exits": exits}

    edges = []
    for loc_id, info in scenes.items():
        if "error" in info:
            continue
        for exit_ in info["exits"]:
            target = exit_["destination_id"]
            spawn_id = exit_["destination_spawn"]
            target_info = scenes.get(target, {})
            spawn = target_info.get("spawns", {}).get(spawn_id) if isinstance(target_info, dict) else None
            edges.append({
                "source_location": loc_id,
                "source_exit": exit_["interact_id"] or exit_["exit_node"],
                "exit_node": exit_["exit_node"],
                "target_location": target,
                "target_spawn": spawn_id,
                "target_scene": exit_["destination_scene"],
                "milestone": exit_["is_milestone_end"],
                "prompt_key": exit_["prompt_key"],
                "spawn_found": spawn is not None,
                "entry_facing": bool(spawn and spawn["entry_facing"]),
                "spawn_rotation": spawn["rotation_degrees"] if spawn else None,
                "entry_walk": spawn.get("entry_walk") if spawn else None,
            })
    return {"locations": locations, "scenes": scenes, "edges": edges}


def facing_verdict(edge: dict) -> str:
    """One line saying whether the target spawn's heading is explicit."""
    if edge["milestone"]:
        return "milestone (no travel)"
    if not edge["spawn_found"]:
        return "SPAWN MISSING"
    if edge["entry_facing"]:
        return "entry_facing"
    rot = edge["spawn_rotation"]
    if rot and any(abs(v) > 0.01 for v in rot):
        return "rotation only %s" % (rot,)
    return "INHERITS PREVIOUS FACING"


def yaw_from_direction(dx: float, dz: float) -> float:
    """Yaw in degrees whose -Z forward equals (dx, dz) (Godot yaw about +Y)."""
    return round(math.degrees(math.atan2(-dx, -dz)), 2)


def pair_and_derive(data: dict) -> list[dict]:
    """For every travel edge, pair its target spawn with the return doorway in the same
    scene and derive the heading that keeps that doorway behind the player."""
    scenes = data["scenes"]
    rows = []
    for edge in data["edges"]:
        if edge["milestone"] or not edge["spawn_found"]:
            continue
        target = scenes.get(edge["target_location"], {})
        source_id = edge["source_location"]
        spawn = target.get("spawns", {}).get(edge["target_spawn"], {})
        spawn_pos = spawn.get("global_position")
        if spawn_pos is None:
            rows.append({**edge, "derived_yaw": None, "door": None, "distance": None,
                         "note": "spawn has no global position"})
            continue
        doors = [
            x for x in target.get("exits", [])
            if x["destination_id"] == source_id and not x["is_milestone_end"]
            and x.get("global_position") is not None
        ]
        if not doors:
            rows.append({**edge, "derived_yaw": None, "door": None, "distance": None,
                         "note": "no return doorway in target scene"})
            continue
        door = min(doors, key=lambda d: math.dist(d["global_position"], spawn_pos))
        dpos = door["global_position"]
        dx = spawn_pos[0] - dpos[0]
        dz = spawn_pos[2] - dpos[2]
        dist = math.sqrt(dx * dx + dz * dz)
        if dist < 0.3:
            rows.append({**edge, "derived_yaw": None, "door": door["interact_id"],
                         "distance": round(dist, 2),
                         "note": "spawn sits on the return doorway (degenerate)"})
            continue
        rows.append({
            **edge,
            "door": door["interact_id"],
            "distance": round(dist, 2),
            "derived_yaw": yaw_from_direction(dx, dz),
            "door_position": dpos,
            "spawn_position": spawn_pos,
        })
    return rows


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument("--json", action="store_true")
    parser.add_argument("--derive", action="store_true",
                        help="pair each edge with its return doorway and derive the yaw")
    args = parser.parse_args()
    data = collect()
    if args.derive:
        rows = pair_and_derive(data)
        if args.json:
            json.dump(rows, sys.stdout, ensure_ascii=False, indent=2)
            print()
            return 0
        print(f"{'SOURCE':<15} {'EXIT':<30} {'TARGET':<15} {'SPAWN':<18} "
              f"{'DOOR':<28} {'DIST':>5} {'ACTUAL':>8} {'DERIVED':>8} {'DELTA':>7}  NOTE")
        for r in rows:
            actual = None
            if r.get("spawn_rotation") is not None:
                actual = round(r["spawn_rotation"][1], 2)
            derived = r.get("derived_yaw")
            delta = ""
            if actual is not None and derived is not None:
                delta = f"{(derived - actual + 180) % 360 - 180:+.1f}"
            print(f"{r['source_location']:<15} {r['source_exit']:<30} "
                  f"{r['target_location']:<15} {r['target_spawn']:<18} "
                  f"{str(r.get('door')):<28} {str(r.get('distance')):>5} "
                  f"{str(actual):>8} {str(derived):>8} {delta:>7}  {r.get('note') or facing_verdict(r)}")
        return 0
    if args.json:
        for edge in data["edges"]:
            edge["verdict"] = facing_verdict(edge)
        json.dump(data, sys.stdout, ensure_ascii=False, indent=2)
        print()
        return 0

    print(f"{'SOURCE':<16} {'EXIT':<34} {'TARGET':<16} {'SPAWN':<18} {'VERDICT'}")
    problems = 0
    for edge in data["edges"]:
        verdict = facing_verdict(edge)
        # "rotation only" is an explicit declaration too (teleport reads it); only an
        # identity spawn with no metadata inherits the previous room's heading.
        if verdict in ("INHERITS PREVIOUS FACING", "SPAWN MISSING"):
            problems += 1
        print(f"{edge['source_location']:<16} {edge['source_exit']:<34} "
              f"{edge['target_location']:<16} {edge['target_spawn']:<18} {verdict}")
    print(f"\n{len(data['edges'])} edges, {problems} inheriting or missing a heading")
    return 1 if problems else 0


if __name__ == "__main__":
    sys.exit(main())
