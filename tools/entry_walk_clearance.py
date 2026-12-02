#!/usr/bin/env python3
"""Measure the room each entry walk has to itself.

A doorway can ask the player to walk a few steps after they arrive
(`metadata/entry_walk`), so the way back ends up behind them instead of under
the cursor. The player walks that line in a straight line, and
`StagedActorMotion.walk_down_to()` refuses the whole walk if the capsule would
hit anything on it - so a line that grazes a wall does not shorten itself, it
does not happen at all.

This reads the shipped scenes and reports, for every entry walk, how much room
the straight line has: the distance from the line to the nearest solid the
player actually collides with, and the body it is. It fails when a walk runs
into something (the line crosses it), because that walk can never be made.

    python3 tools/entry_walk_clearance.py

The numbers behind `docs/ARRIVAL_DIRECTION.md` section 3 come from here.
"""

from __future__ import annotations

import json
import math
import re
import sys
from dataclasses import dataclass, field
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent

# The protagonist's collision capsule, from `scenes/actors/player/player.tscn`.
CAPSULE_RADIUS = 0.35
# Godot's default `PhysicsBody3D.safe_margin`, which `test_move()` adds to the
# shapes it tests.
SAFE_MARGIN = 0.08
# The player's collision_mask, in layers: a body on any other layer is scenery
# for the player (the camera occluders, for one) and is not in the way.
PLAYER_MASK = 37
# The capsule's cylindrical part, above the player's feet.
CAPSULE_LOW = 0.35
CAPSULE_HIGH = 1.45

NODE_RE = re.compile(r'^\[node name="([^"]+)"(?: type="([^"]*)")?(?: parent="([^"]*)")?')
GROUPS_RE = re.compile(r'groups=\[(.*?)\]')
SUB_RE = re.compile(r'^\[sub_resource type="([^"]+)" id="([^"]+)"')
PROP_RE = re.compile(r'^([A-Za-z_0-9/\.]+) ?= ?(.*)$')
SUB_RESOURCE_RE = re.compile(r'SubResource\("([^"]+)"\)')
VEC_RE = re.compile(r"^Vector3\(([-\d.e]+), ([-\d.e]+), ([-\d.e]+)\)$")


@dataclass
class Node:
    name: str
    type: str
    path: str
    props: dict[str, str] = field(default_factory=dict)
    children: list["Node"] = field(default_factory=list)


@dataclass(frozen=True)
class Box:
    body: str
    shape: str
    layer: int
    origin: tuple[float, float, float]
    basis: tuple[float, ...]
    half: tuple[float, float, float]

    @property
    def top(self) -> float:
        return self.origin[1] + self.half[1]

    @property
    def bottom(self) -> float:
        return self.origin[1] - self.half[1]


@dataclass(frozen=True)
class Walk:
    location: str
    marker: str
    distance: float
    start: tuple[float, float, float]
    heading: tuple[float, float, float]
    nearest: tuple[str, str, float] | None


def parse_scene(path: Path) -> tuple[list[Node], dict[int, list[str]], dict[str, dict[str, str]]]:
    """The nodes, the groups and the sub-resources of a `.tscn`."""
    nodes: list[Node] = []
    groups: dict[int, list[str]] = {}
    subs: dict[str, dict[str, str]] = {}
    current: Node | None = None
    current_sub: str | None = None
    root_path = ""
    for line in path.read_text().splitlines():
        header = NODE_RE.match(line)
        if header is not None:
            name, node_type, parent_attr = header.group(1), header.group(2) or "", header.group(3) or ""
            if not root_path:
                root_path = name
                node_path = name
            elif parent_attr in ("", "."):
                node_path = root_path + "/" + name
            else:
                node_path = root_path + "/" + parent_attr + "/" + name
            current = Node(name, node_type, node_path)
            nodes.append(current)
            current_sub = None
            found = GROUPS_RE.search(line)
            if found:
                groups[id(current)] = [g.strip().strip('"') for g in found.group(1).split(",")]
            continue
        sub = SUB_RE.match(line)
        if sub is not None:
            current_sub = sub.group(2)
            subs[current_sub] = {"type": sub.group(1), "props": {}}
            current = None
            continue
        if line.startswith("["):
            current = None
            current_sub = None
            continue
        prop = PROP_RE.match(line)
        if prop is None:
            continue
        if current_sub is not None:
            subs[current_sub]["props"][prop.group(1)] = prop.group(2).strip()
        elif current is not None:
            current.props[prop.group(1)] = prop.group(2).strip()
    link(nodes)
    return nodes, groups, subs


def link(nodes: list[Node]) -> None:
    """Give every node its children, by path."""
    by_path = {node.path: node for node in nodes}
    for node in nodes:
        if "/" not in node.path:
            continue
        parent_path = node.path.rsplit("/", 1)[0]
        parent = by_path.get(parent_path)
        if parent is not None:
            parent.children.append(node)


def vec(text: str) -> tuple[float, float, float] | None:
    match = VEC_RE.match(text)
    if not match:
        return None
    return (float(match.group(1)), float(match.group(2)), float(match.group(3)))


def number(text: str | None, default: float = 0.0) -> float:
    if text is None:
        return default
    try:
        return float(text)
    except ValueError:
        return default


def euler(node: Node) -> tuple[float, float, float]:
    """Godot's Euler order is YXZ; the scene files write degrees."""
    if "rotation_degrees" in node.props:
        value = vec(node.props["rotation_degrees"]) or (0.0, 0.0, 0.0)
        return math.radians(value[1]), math.radians(value[0]), math.radians(value[2])
    if "rotation" in node.props:
        value = vec(node.props["rotation"]) or (0.0, 0.0, 0.0)
        return value[1], value[0], value[2]
    return 0.0, 0.0, 0.0


def mat_mul(a: tuple[float, ...], b: tuple[float, ...]) -> tuple[float, ...]:
    return (
        a[0] * b[0] + a[1] * b[3] + a[2] * b[6],
        a[0] * b[1] + a[1] * b[4] + a[2] * b[7],
        a[0] * b[2] + a[1] * b[5] + a[2] * b[8],
        a[3] * b[0] + a[4] * b[3] + a[5] * b[6],
        a[3] * b[1] + a[4] * b[4] + a[5] * b[7],
        a[3] * b[2] + a[4] * b[5] + a[5] * b[8],
        a[6] * b[0] + a[7] * b[3] + a[8] * b[6],
        a[6] * b[1] + a[7] * b[4] + a[8] * b[7],
        a[6] * b[2] + a[7] * b[5] + a[8] * b[8],
    )


def basis_of(yaw: float, pitch: float, roll: float) -> tuple[float, ...]:
    cy, sy = math.cos(yaw), math.sin(yaw)
    cp, sp = math.cos(pitch), math.sin(pitch)
    cr, sr = math.cos(roll), math.sin(roll)
    around_y = (cy, 0.0, sy, 0.0, 1.0, 0.0, -sy, 0.0, cy)
    around_x = (1.0, 0.0, 0.0, 0.0, cp, -sp, 0.0, sp, cp)
    around_z = (cr, -sr, 0.0, sr, cr, 0.0, 0.0, 0.0, 1.0)
    return mat_mul(mat_mul(around_y, around_x), around_z)


def apply(basis: tuple[float, ...], vector: tuple[float, float, float]) -> tuple[float, float, float]:
    return (
        basis[0] * vector[0] + basis[1] * vector[1] + basis[2] * vector[2],
        basis[3] * vector[0] + basis[4] * vector[1] + basis[5] * vector[2],
        basis[6] * vector[0] + basis[7] * vector[1] + basis[8] * vector[2],
    )


def world_of(node: Node, nodes: list[Node]) -> tuple[tuple[float, float, float], tuple[float, ...]]:
    """Where a node sits in its own scene, with its parents' transforms."""
    position = vec(node.props.get("position", "Vector3(0, 0, 0)")) or (0.0, 0.0, 0.0)
    basis = basis_of(*euler(node))
    by_path = {n.path: n for n in nodes}
    path = node.path
    while "/" in path:
        path = path.rsplit("/", 1)[0]
        parent = by_path.get(path)
        if parent is None:
            break
        parent_position = vec(parent.props.get("position", "Vector3(0, 0, 0)")) or (0.0, 0.0, 0.0)
        parent_basis = basis_of(*euler(parent))
        basis = mat_mul(parent_basis, basis)
        offset = apply(parent_basis, position)
        position = (parent_position[0] + offset[0], parent_position[1] + offset[1],
                    parent_position[2] + offset[2])
    return position, basis


def boxes_of(nodes: list[Node], subs: dict[str, dict[str, str]]) -> list[Box]:
    """Every solid the player can collide with, in world axes."""
    out: list[Box] = []
    for node in nodes:
        if node.type != "StaticBody3D":
            continue
        layer = int(number(node.props.get("collision_layer"), 1.0))
        for child in node.children:
            if child.type != "CollisionShape3D":
                continue
            match = SUB_RESOURCE_RE.search(child.props.get("shape", ""))
            if not match:
                continue
            sub = subs.get(match.group(1))
            if not sub or sub["type"] != "BoxShape3D":
                continue
            size = vec(sub["props"].get("size", "Vector3(1, 1, 1)")) or (1.0, 1.0, 1.0)
            origin, basis = world_of(child, nodes)
            half = (size[0] / 2.0, size[1] / 2.0, size[2] / 2.0)
            out.append(Box(node.name, child.name, layer, origin, basis, half))
    return out


def local_point(box: Box, x: float, z: float) -> tuple[float, float, float]:
    """A world point in the box's own axes."""
    m = box.basis
    dx = x - box.origin[0]
    dz = z - box.origin[2]
    return (
        m[0] * dx + m[6] * dz,
        m[1] * dx + m[7] * dz,
        m[2] * dx + m[8] * dz,
    )


def distance_to_box(box: Box, start: tuple[float, float, float],
                    end: tuple[float, float, float]) -> float:
    """The horizontal distance from a segment to a box, in the box's axes."""
    a = local_point(box, start[0], start[2])
    b = local_point(box, end[0], end[2])
    dx = b[0] - a[0]
    dz = b[2] - a[2]
    length2 = dx * dx + dz * dz
    hx, _, hz = box.half

    low, high = 0.0, 1.0
    crosses = True
    for axis, half in ((0, hx), (2, hz)):
        delta = b[axis] - a[axis]
        if abs(delta) < 1e-9:
            if a[axis] < -half or a[axis] > half:
                crosses = False
                break
            continue
        near = (-half - a[axis]) / delta
        far = (half - a[axis]) / delta
        if near > far:
            near, far = far, near
        low = max(low, near)
        high = min(high, far)
        if low > high:
            crosses = False
            break
    if crosses:
        return 0.0

    best = None
    for sx in (-hx, hx):
        for sz in (-hz, hz):
            if length2 < 1e-12:
                t = 0.0
            else:
                t = max(0.0, min(1.0, ((sx - a[0]) * dx + (sz - a[2]) * dz) / length2))
            distance = math.hypot(sx - (a[0] + dx * t), sz - (a[2] + dz * t))
            best = distance if best is None else min(best, distance)
    return best if best is not None else float("inf")


def walks_of(catalog: dict[str, dict], root: Path) -> list[Walk]:
    out: list[Walk] = []
    for location_id, info in sorted(catalog.items()):
        path = root / info["scene"].removeprefix("res://")
        nodes, groups, subs = parse_scene(path)
        boxes = boxes_of(nodes, subs)
        for node in nodes:
            if node.type != "Marker3D" or "spawn_point" not in groups.get(id(node), []):
                continue
            distance = number(node.props.get("metadata/entry_walk"))
            if distance <= 0.0:
                continue
            start, basis = world_of(node, nodes)
            heading = apply(basis, (0.0, 0.0, -1.0))
            end = (start[0] + heading[0] * distance, start[1], start[2] + heading[2] * distance)
            nearest: tuple[str, str, float] | None = None
            for box in boxes:
                if not (box.layer & PLAYER_MASK):
                    continue
                # A floor slab or a stair tread sits below the capsule: the
                # player walks on it rather than into it.
                if box.top <= start[1] + CAPSULE_LOW or box.bottom >= start[1] + CAPSULE_HIGH:
                    continue
                gap = distance_to_box(box, start, end)
                if nearest is None or gap < nearest[2]:
                    nearest = (box.body, box.shape, gap)
            out.append(Walk(location_id, node.name, distance, start, heading, nearest))
    return out


def report_rows(text: str) -> dict[tuple[str, str], tuple[str, str]]:
    """The clearance table in the report, keyed by (location, marker).

    The report is written by hand, so it can drift from the scenes; the tool
    checks its own table against what it just measured.
    """
    rows: dict[tuple[str, str], tuple[str, str]] = {}
    marker = "## 3. The entry walk"
    start = text.find(marker)
    if start < 0:
        return rows
    seen_header = False
    for line in text[start:].split("\n"):
        trimmed = line.strip()
        if not trimmed.startswith("|"):
            if seen_header:
                break
            continue
        cells = [cell.strip() for cell in trimmed[1:-1].split("|")]
        if len(cells) != 5:
            continue
        if not seen_header:
            seen_header = True
            continue
        if cells[0].startswith("---"):
            continue
        rows[(cells[0].replace("**", ""), cells[1].replace("**", ""))] = (
            cells[2].replace("**", ""), cells[3].replace("**", ""), cells[4].replace("**", "")
        )
    return rows


def check_report(walks: list[Walk]) -> list[str]:
    """The report's table against what the scenes say."""
    path = ROOT / "docs/ARRIVAL_DIRECTION.md"
    if not path.exists():
        return []
    written = report_rows(path.read_text())
    if not written:
        return []
    problems: list[str] = []
    for walk in walks:
        key = (walk.location, walk.marker)
        if key not in written:
            problems.append("the report is missing the walk %s/%s." % key)
            continue
        walk_text, clearance_text, body_text = written[key]
        if walk_text != "%.1f" % walk.distance:
            problems.append(
                "the report says %s/%s walks %s m, the scene says %.1f m."
                % (walk.location, walk.marker, walk_text, walk.distance)
            )
        if walk.nearest is None:
            continue
        body, _, gap = walk.nearest
        if clearance_text != "%.3f" % gap:
            problems.append(
                "the report says %s/%s clears by %s m, the scenes say %.3f m."
                % (walk.location, walk.marker, clearance_text, gap)
            )
        if body_text != body:
            problems.append(
                "the report says %s/%s is closest to %s, the scenes say %s."
                % (walk.location, walk.marker, body_text, body)
            )
    for key in written:
        if key not in {(walk.location, walk.marker) for walk in walks}:
            problems.append("the report lists the walk %s/%s, which no scene has." % key)
    return problems


def main() -> int:
    catalog = json.loads((ROOT / "data/story/locations.json").read_text())["locations"]
    walks = walks_of(catalog, ROOT)
    if not walks:
        print("entry_walk_clearance: no entry walk found in the shipped scenes.")
        return 1

    print("ENTRY WALK CLEARANCE")
    print("  capsule radius %.2f m, safe margin %.2f m" % (CAPSULE_RADIUS, SAFE_MARGIN))
    print("")
    print("%-15s %-19s %-6s %-9s %s" % ("LOCATION", "MARKER", "WALK", "CLEAR", "NEAREST"))
    failures = 0
    for walk in walks:
        if walk.nearest is None:
            print("%-15s %-19s %-6.1f %-9s %s" % (
                walk.location, walk.marker, walk.distance, "-", "nothing in the way"))
            continue
        body, shape, gap = walk.nearest
        note = ""
        if gap <= CAPSULE_RADIUS:
            note = "  <-- the line runs into this"
            failures += 1
        elif gap <= CAPSULE_RADIUS + SAFE_MARGIN:
            note = "  <-- within the margin: the walk may be refused"
        print("%-15s %-19s %-6.1f %-9.3f %s/%s%s" % (
            walk.location, walk.marker, walk.distance, gap, body, shape, note))
    print("")
    print("walks: %d, blocked: %d" % (len(walks), failures))
    for problem in check_report(walks):
        print("entry_walk_clearance: %s" % problem)
        failures += 1
    return 1 if failures else 0


if __name__ == "__main__":
    sys.exit(main())
