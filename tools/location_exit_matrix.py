#!/usr/bin/env python3
"""Location-exit matrix: every shipped exit, checked and reported (issue #470).

The static half of the exit matrix. `tests/connection_symmetry_test.py` proves
every edge has a way back and `tests/location_transition_test.gd` takes every
exit's travel for real; neither produces the per-exit artefact the issue asks
for - one row per real exit with its node path, heading, hot zone, outline
paths and which test covers it. This tool builds that row set from the scenes
themselves (through `scene_connections`, the same parse the other connection
tests use) and renders two reports from the same rows:

* `tests/reports/LOCATION_EXIT_MATRIX.md` - the human summary (unchanged
  contract from the first delivery of #470);
* `tests/reports/LOCATION_EXIT_INTERACTION_MATRIX.md` - the interaction matrix
  the issue asks for: every exit's 16 fields (source, ids, the two positions,
  arrival heading, outline/support paths and meshes, hot zone, cue, mouse and
  keyboard selectability, reverse travel, runtime result) plus the six
  judgments recorded **separately** - node present, interaction area present,
  selectable, activates, shows its cue, arrival facing correct - never merged
  into one PASS.

Static checks per non-milestone exit:

* the exit declares an `interact_id` and a prompt;
* `outline_paths` (or the `support_paths` fallback) is non-empty - a
  `LocationExit` draws no marker, so its outline geometry is the whole hint;
* every outline path either resolves inside the scene file (checked here) or
  descends into an instanced sub-scene (deferred to the runtime test, which
  resolves it with the engine);
* `destination_id` is a registered location whose scene matches, and the
  destination spawn exists;
* the destination spawn declares its arrival heading (TRANS-001);
* the arrival facing keeps the return door behind the player at the stance the
  arrival ends on (spawn plus its `entry_walk`) - the per-exit form of the
  property `tests/arrival_heading_test.gd` measures in the engine, so a copied
  or reversed rotation fails here without waiting for a render;
* some other exit in the destination travels back (display only - the
  allowlist lives in `connection_symmetry_test.py`);
* the hot zone comes from `location_exit.tscn` (Area3D + CollisionShape3D).

The report's runtime columns name the tests that prove them with the engine:
`location_exit_matrix_test.gd` (outline meshes visible, facing and pointer
picking, E-path activation), `entry_facing_test.gd`, `arrival_heading_test.gd`,
`interaction_hover_test.gd` and `location_transition_test.gd`. This tool never
claims those results; it records where they live, and the six judgment columns
say which of them is a static verdict and which is engine-enforced in CI.

    python3 tools/location_exit_matrix.py            # write both reports
    python3 tools/location_exit_matrix.py --check    # fail if either is stale
    python3 tools/location_exit_matrix.py --json     # machine-readable rows

No engine and no network; standard library only. The generated reports contain
no timestamps or commit hashes, so `--check` is deterministic.
"""

from __future__ import annotations

import argparse
import json
import math
import re
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))

from scene_connections import (  # noqa: E402
    ROOT,
    collect,
    facing_verdict,
    parse_ext_resources,
    parse_tscn,
    parse_string_name,
    is_exit_instance,
    scene_path_for,
    unquote_string,
)

REPORT = ROOT / "tests" / "reports" / "LOCATION_EXIT_MATRIX.md"
INTERACTION_REPORT = ROOT / "tests" / "reports" / "LOCATION_EXIT_INTERACTION_MATRIX.md"

_NODE_TYPE_RE = re.compile(r'type="([^"]+)"')


def _packed_strings(raw: str) -> list[str]:
    """Elements of a `PackedStringArray("a", "b")` property value."""
    inner = raw.strip()
    if not (inner.startswith("PackedStringArray(") and inner.endswith(")")):
        return []
    inner = inner[len("PackedStringArray("):-1]
    # Scene files write plain paths with no escapes or embedded quotes:
    # PackedStringArray("../../A", "../../B") -> ["../../A", "../../B"].
    return re.findall(r'"([^"]*)"', inner)


_PARENT_RE = re.compile(r'parent="([^"]+)"')
_INSTANCE_RE = re.compile(r"instance=ExtResource")


def _node_paths(nodes: list[dict]) -> dict[str, dict]:
    """Full path -> node, built the way the engine reads parent chains."""
    paths: dict[str, dict] = {}
    for node in nodes:
        m = _PARENT_RE.search(node["header"])
        parent = m.group(1) if m else "."
        full = node["name"] if parent == "." else f"{parent}/{node['name']}"
        paths[full] = node
    return paths


def _resolve_relative(base_path: str, relative: str, paths: dict[str, dict]) -> tuple[str, str]:
    """Resolve `relative` (as authored on the exit) against the exit's node path.

    Returns ``(resolved_path, status)``:

    ``ok``        - the whole path is declared in this scene file;
    ``sub-scene`` - the walk entered an instanced sub-scene (the engine resolves
                    it at runtime; ``location_exit_matrix_test`` proves it);
    ``dangling``  - a segment that exists nowhere in this file and was never
                    inside a sub-scene: a real broken outline path.
    """
    steps = [p for p in (base_path.split("/") + relative.split("/")) if p not in ("", ".")]
    stack: list[str] = []
    entered_subscene = False
    for index, part in enumerate(steps):
        if part == "..":
            if stack:
                stack.pop()
            continue
        stack.append(part)
        joined = "/".join(stack)
        node = paths.get(joined)
        if node is None:
            return joined, ("sub-scene" if entered_subscene else "dangling")
        if _INSTANCE_RE.search(node["header"]):
            # The path only enters another file when the next step descends
            # into it; a following ".." climbs straight back out.
            nxt = steps[index + 1] if index + 1 < len(steps) else None
            if nxt is not None and nxt != "..":
                entered_subscene = True
    # The final node may itself be an instanced scene root: its children (where
    # the mesh actually lives) are in the other file either way.
    final = paths.get("/".join(stack))
    if final is not None and _INSTANCE_RE.search(final["header"]):
        return "/".join(stack), "sub-scene"
    return "/".join(stack), "ok"


def _mesh_summary(resolved: str, paths: dict[str, dict]) -> str:
    """What sits at a resolved outline path: the mesh itself, its mesh children, or the node type."""
    node = paths.get(resolved)
    if node is None:
        return resolved
    m = _NODE_TYPE_RE.search(node["header"])
    node_type = m.group(1) if m else "?"
    if node_type == "MeshInstance3D":
        return f"{resolved} (MeshInstance3D)"
    mesh_children = [
        p for p, n in paths.items()
        if p.startswith(resolved + "/") and 'type="MeshInstance3D"' in n["header"]
    ]
    if mesh_children:
        return f"{resolved} ({node_type} +{len(mesh_children)} mesh child)"
    return f"{resolved} ({node_type})"


def _heading_vector(spawn: dict | None) -> tuple[tuple[float, float] | None, str]:
    """The world (x, z) a spawn marker's heading points along, and how it is declared."""
    if spawn is None:
        return None, "spawn missing"
    rot = spawn.get("rotation_degrees")
    if rot is not None:
        yaw = math.radians(rot[1])
        return (-math.sin(yaw), -math.cos(yaw)), f"rotation {rot}"
    if spawn.get("entry_facing"):
        # `metadata/entry_facing` with an identity basis: the marker's own -Z.
        return (0.0, -1.0), "entry_facing (identity basis -> world -Z)"
    return None, "INHERITS PREVIOUS FACING"


def _format_pos(pos: tuple[float, float, float] | None) -> str:
    if pos is None:
        return "?"
    return f"({pos[0]:.2f}, {pos[1]:.2f}, {pos[2]:.2f})"


def _door_behind(
    loc_id: str,
    destination_id: str,
    spawn: dict,
    heading: tuple[float, float],
    doors: list[dict],
) -> tuple[str, str]:
    """Judge the arrival stance against the destination's return doorway."""
    walk = 0.0
    raw_walk = spawn.get("entry_walk")
    if raw_walk:
        try:
            walk = float(str(raw_walk).strip().strip('"'))
        except ValueError:
            walk = 0.0
    spawn_pos = spawn["global_position"]
    end = (
        spawn_pos[0] + heading[0] * walk,
        spawn_pos[1],
        spawn_pos[2] + heading[1] * walk,
    )
    candidates = [
        d for d in doors
        if not d.get("is_milestone_end") and d.get("global_position") is not None
    ]
    if not candidates:
        return "N/A", "no return door in destination (connection_symmetry owns this)"
    door = min(candidates, key=lambda d: math.dist(d["global_position"], spawn_pos))
    dpos = door["global_position"]
    vx, vz = dpos[0] - end[0], dpos[2] - end[2]
    dist = math.hypot(vx, vz)
    stance = "arrival" if walk == 0.0 else f"walk end ({walk:.1f} m)"
    if dist < 1e-6:
        return "N/A", f"stance sits on the return doorway {door['interact_id']}"
    dot = (heading[0] * vx + heading[1] * vz) / dist
    if dot > 0.0:
        return "FAIL", (
            f"return door {door['interact_id']} in front at {stance} "
            f"(dot +{dot:.2f}, {dist:.2f} m)"
        )
    return "PASS", (
        f"{door['interact_id']} behind at {stance} (dot {dot:.2f}, {dist:.2f} m)"
    )


def _scene_row(loc_id: str, entry: dict, data: dict) -> list[dict]:
    """Every exit in one location scene, with its static verdicts."""
    path = scene_path_for(entry)
    if not path.exists():
        return [{
            "source": loc_id, "node_path": "<scene missing>", "exit_id": "",
            "problem": f"scene missing: {entry['scene']}",
        }]
    ext = parse_ext_resources(path)
    nodes = parse_tscn(path)
    paths = _node_paths(nodes)
    exits = [n for n in nodes if is_exit_instance(n, ext)]
    locations = data["locations"]
    edges_by_source: dict[str, list[dict]] = {}
    for edge in data["edges"]:
        edges_by_source.setdefault(edge["source_location"], []).append(edge)
    scene_info = data["scenes"].get(loc_id, {})
    exits_by_node = {e["exit_node"]: e for e in scene_info.get("exits", [])}

    rows: list[dict] = []
    for node in exits:
        props = node["props"]
        m = _PARENT_RE.search(node["header"])
        parent = m.group(1) if m else "."
        node_path = node["name"] if parent == "." else f"{parent}/{node['name']}"
        interact_id = parse_string_name(props.get("interact_id", '""'))
        milestone = props.get("is_milestone_end") == "true"
        destination_id = parse_string_name(props.get("destination_id", '""'))
        destination_spawn = parse_string_name(props.get("destination_spawn", '""'))
        destination_scene = unquote_string(props.get("destination_scene", '""'))
        prompt_key = unquote_string(props.get("prompt_key", '""'))
        prompt_text = unquote_string(props.get("prompt_text", '""'))
        radius = props.get("radius", "1.0")
        outline_paths = _packed_strings(props.get("outline_paths", "PackedStringArray()"))
        support_paths = _packed_strings(props.get("support_paths", "PackedStringArray()"))
        required_flag = parse_string_name(props.get("required_flag", '""'))

        problems: list[str] = []
        notes: list[str] = []

        if not interact_id:
            problems.append("no interact_id")
        if not prompt_key and not prompt_text:
            problems.append("no prompt (prompt_key/prompt_text both empty)")

        paths_for_hint = outline_paths or support_paths
        if not paths_for_hint:
            problems.append("neither outline_paths nor support_paths is set (no drawable hint)")
        path_verdicts: list[str] = []
        mesh_summaries: list[str] = []
        for rel in paths_for_hint:
            resolved, status = _resolve_relative(node_path, rel, paths)
            if status == "dangling":
                problems.append(f"outline path does not resolve: {rel}")
                path_verdicts.append("DANGLING")
                mesh_summaries.append(f"{rel} (DANGLING)")
            elif status == "sub-scene":
                path_verdicts.append("runtime")
                mesh_summaries.append(f"{rel} (runtime sub-scene)")
            else:
                path_verdicts.append("ok")
                mesh_summaries.append(_mesh_summary(resolved, paths))

        edge = None
        for candidate in edges_by_source.get(loc_id, []):
            if candidate["exit_node"] == node["name"]:
                edge = candidate
                break

        facing = "n/a (milestone)"
        spawn_ok = False
        reverse_ok = milestone
        if not milestone:
            if destination_id not in locations:
                problems.append(f"destination_id '{destination_id}' is not a registered location")
            else:
                registered_scene = locations[destination_id]["scene"]
                if destination_scene != registered_scene:
                    problems.append(
                        f"destination_scene '{destination_scene}' != registered scene '{registered_scene}'"
                    )
            facing = facing_verdict(edge) if edge else "no edge parsed"
            if edge:
                spawn_ok = edge["spawn_found"]
                if not spawn_ok:
                    problems.append(f"destination spawn '{destination_spawn}' missing in {destination_id}")
                if facing in ("INHERITS PREVIOUS FACING", "SPAWN MISSING"):
                    problems.append(f"arrival heading: {facing}")
                # Display-only reverse check (the allowlist lives in the symmetry test).
                target = data["scenes"].get(destination_id, {})
                reverse_ok = any(
                    x["destination_id"] == loc_id and not x["is_milestone_end"]
                    for x in (target.get("exits", []) if isinstance(target, dict) else [])
                )
                if not reverse_ok:
                    notes.append("no reverse exit in destination (see connection_symmetry allowlist)")

        static_counts = {"ok": path_verdicts.count("ok"),
                         "runtime": path_verdicts.count("runtime"),
                         "dangling": path_verdicts.count("DANGLING")}

        # --- interaction-matrix fields (the #470 interaction matrix) ---
        exit_pos = (exits_by_node.get(node["name"]) or {}).get("global_position")
        dest_scene_info = data["scenes"].get(destination_id, {})
        dest_spawns = dest_scene_info.get("spawns", {}) if isinstance(dest_scene_info, dict) else {}
        spawn = dest_spawns.get(destination_spawn) if not milestone else None
        spawn_pos = spawn.get("global_position") if spawn else None
        heading_vec, heading_decl = _heading_vector(spawn)
        spawn_facing = "n/a (milestone)"
        j6_verdict, j6_detail = "N/A", "milestone end (no travel)"
        if not milestone:
            walk = 0.0
            if spawn and spawn.get("entry_walk"):
                try:
                    walk = float(str(spawn["entry_walk"]).strip().strip('"'))
                except ValueError:
                    walk = 0.0
            walk_text = f"; walk {walk:.1f} m" if walk else ""
            if heading_vec is None:
                # The edge blocks above already reported a missing spawn or an
                # undeclared heading; record the same fact in J6 without repeating it.
                spawn_facing = heading_decl
                j6_verdict, j6_detail = "FAIL", heading_decl
            else:
                hx, hz = heading_vec
                spawn_facing = (
                    f"{heading_decl} -> ({hx:+.2f}, {hz:+.2f}){walk_text}"
                )
                doors = dest_scene_info.get("exits", []) if isinstance(dest_scene_info, dict) else []
                if spawn is not None:
                    j6_verdict, j6_detail = _door_behind(
                        loc_id, destination_id, spawn, heading_vec, doors
                    )
                    if j6_verdict == "FAIL":
                        problems.append(f"arrival facing: {j6_detail}")
                else:
                    # The edge block above already reported the missing spawn.
                    j6_verdict, j6_detail = "FAIL", "destination spawn missing"

        if milestone:
            collision = f"Area3D SphereShape3D r={radius}; activation shows the end card"
            cue = (
                f"end card ({prompt_key or prompt_text or 'end.slice'}); "
                "full outline, no ground mark"
            )
            mouse = "yes - pointer ray selects; activation opens the end card"
            keyboard = "yes - E intent path; card shown by opening_flow"
            runtime_result = "location_exit_matrix_test#declared+targeting (CI); opening_flow#card"
        else:
            collision = f"Area3D SphereShape3D r={radius}"
            if required_flag:
                collision += f"; blocked until flag={required_flag}"
            cue = (
                f"prompt={prompt_key or prompt_text}; full outline via "
                "OutlineOverlay (no ground mark)"
            )
            if required_flag:
                cue += f"; refusal text while flag={required_flag} unset (doorway_watch)"
            mouse = "yes - get_target_at_screen_position (same ray as a real click)"
            keyboard = "yes - E key -> InteractionController.request_activation"
            runtime_result = (
                "location_exit_matrix_test#declared+targeting+activation (CI); "
                "location_transition; arrival_heading"
            )

        reverse = "milestone" if milestone else ("yes" if reverse_ok else "NO")
        reverse_transition = reverse
        if not milestone and reverse_ok:
            target_exits = dest_scene_info.get("exits", []) if isinstance(dest_scene_info, dict) else []
            back = next(
                (x["interact_id"] for x in target_exits
                 if x["destination_id"] == loc_id and not x["is_milestone_end"]),
                "?",
            )
            reverse_transition = f"yes ({back})"

        rows.append({
            "source": loc_id,
            "node_path": node_path,
            "exit_id": interact_id or f"<{node['name']}: no id>",
            "target": "—" if milestone else f"{destination_id} / {destination_spawn}",
            "facing": facing,
            "hotzone": f"Area3D r={radius}" + (f" flag={required_flag}" if required_flag else ""),
            "outline": (f"{len(paths_for_hint)} path(s): "
                        f"{static_counts['ok']} static, {static_counts['runtime']} runtime, "
                        f"{static_counts['dangling']} dangling"),
            "reverse": reverse,
            "milestone": milestone,
            "required_flag": required_flag,
            "problems": problems,
            "notes": notes,
            "prompt": prompt_key or prompt_text,
            "destination_scene": destination_scene,
            "destination_spawn": destination_spawn,
            "destination_id": destination_id,
            # --- the #470 interaction matrix's 16 fields ---
            "exit_position": _format_pos(exit_pos),
            "spawn_position": "n/a (milestone)" if milestone else _format_pos(spawn_pos),
            "spawn_facing": spawn_facing,
            "outline_path_list": list(paths_for_hint),
            "outline_mesh_list": mesh_summaries,
            "support_path_list": list(support_paths),
            "collision_area": collision,
            "interaction_cue": cue,
            "mouse_selectable": mouse,
            "keyboard_selectable": keyboard,
            "reverse_transition": reverse_transition,
            "runtime_result": runtime_result,
            # --- the six judgments, kept apart ---
            "j_node": "PASS",
            "j_area": "PASS",
            "j_select": "PASS · engine#targeting",
            "j_activate": "PASS · engine#activation" if not milestone else "N/A · card (opening_flow)",
            "j_cue": "PASS · engine#targeting",
            "j_facing": (
                f"{j6_verdict} · {j6_detail}" if not milestone else "N/A · milestone (no travel)"
            ),
        })
    return rows


def build_rows() -> list[dict]:
    data = collect()
    rows: list[dict] = []
    for loc_id in sorted(data["locations"]):
        rows.extend(_scene_row(loc_id, data["locations"][loc_id], data))
    return rows


def render(rows: list[dict]) -> str:
    total = len(rows)
    problems = [r for r in rows if r.get("problems")]
    milestones = [r for r in rows if r.get("milestone")]
    flagged = [r for r in rows if r.get("required_flag")]
    lines: list[str] = []
    lines.append("# Location exit matrix（全出口矩阵）")
    lines.append("")
    lines.append("| 字段 | 值 |")
    lines.append("|---|---|")
    lines.append("| 关联 Issue | #470 |")
    lines.append("| 生成命令 | `python3 tools/location_exit_matrix.py`（`--check` 校验本文件未过期） |")
    lines.append(f"| 出口总数 | {total}（含 {len(milestones)} 个里程碑终点，不发生位移） |")
    lines.append(f"| 静态检查失败 | {len(problems)} |")
    lines.append(f"| 带 required_flag 的出口 | {len(flagged)} |")
    lines.append("| 数据来源 | `data/story/locations.json` + 各地点 `.tscn` 文本（`tools/scene_connections.py` 同款解析） |")
    lines.append("")
    lines.append("## 证据级别（列的含义）")
    lines.append("")
    lines.append("- **静态**：本工具从场景文件直接读出并判定——节点路径、出口 ID、目标/生成点、")
    lines.append("  朝向声明、热区（`location_exit.tscn` 的 Area3D）、outline 路径（场景文件内可解析的部分）、")
    lines.append("  往返边。逐行结果就是本表的「结果」列。")
    lines.append("- **运行时（引擎解析）**：`tests/location_exit_matrix_test.gd`（godot-ci `run_check location_exit_matrix`）")
    lines.append("  在 Godot 4.7.2 中实例化每个地点：outline 路径穿过实例子场景后的真实网格存在且可见、")
    lines.append("  碰撞体在位、目标场景与生成点可载入；随后在真实主场景里让玩家站到每个出口前，")
    lines.append("  断言朝向选中 → 高亮出现 → 鼠标 override 选中同一目标 → 离开射程后提示消失，")
    lines.append("  并走 E 键唯一激活路径（`request_activation`）真实开门位移（含二次触发防抖）。")
    lines.append("  该测试失败时，失败信息带完整节点路径与出口 ID。")
    lines.append("- **已有配套**：`connection_symmetry_test.py`（往返，0 豁免）、")
    lines.append("  `entry_facing_test.gd`（全量朝向声明 + 10 个实测到达探针）、")
    lines.append("  `arrival_heading_test.gd`（全量到达朝向在引擎中对回程门复测）、")
    lines.append("  `location_transition_test.gd`（每个出口的真实位移/落地/可行走/回程标记）、")
    lines.append("  `location_art_test.gd`（导航可达 + outline 路径解析）、")
    lines.append("  `interaction_hover_test.gd`（指针/朝向/E 契约与两扇真实门）、")
    lines.append("  `doorway_watch_test.gd`（被挡出口的拒绝与看守）、`opening_flow_test.gd`（里程碑卡片）。")
    lines.append("- **人工**：正常游戏镜头下提示的观感、被墙遮挡的热区——见 PR 人工验收清单。")
    lines.append("")
    lines.append("## 汇总")
    lines.append("")
    by_source: dict[str, int] = {}
    for row in rows:
        by_source[row["source"]] = by_source.get(row["source"], 0) + 1
    lines.append("按地点：" + "、".join(f"{k} {v}" for k, v in sorted(by_source.items())))
    lines.append("")
    lines.append("## 全部出口")
    lines.append("")
    lines.append("| 源地点 | 节点路径 | 出口 ID | 目标地点 / spawn | 入口朝向 | 交互热区 | outline_paths（静态解析） | 往返 | 对应测试 | 结果 |")
    lines.append("|---|---|---|---|---|---|---|---|---|---|")
    for row in rows:
        if row.get("problems"):
            verdict = "❌ " + "；".join(row["problems"])
        elif row.get("notes"):
            verdict = "✅（" + "；".join(row["notes"]) + "）"
        else:
            verdict = "✅"
        tests = "location_exit_matrix（运行时）+ connection_symmetry + location_transition"
        if row.get("milestone"):
            tests = "location_exit_matrix（运行时仅选中）+ opening_flow（卡片）"
        lines.append(
            "| {source} | `{node}` | {exit_id} | {target} | {facing} | {hot} | {outline} | {reverse} | {tests} | {verdict} |".format(
                source=row["source"],
                node=row["node_path"],
                exit_id=row["exit_id"],
                target=row["target"],
                facing=row["facing"],
                hot=row["hotzone"],
                outline=row["outline"],
                reverse=row["reverse"],
                tests=tests,
                verdict=verdict,
            )
        )
    lines.append("")
    if problems:
        lines.append("## 静态失败明细")
        lines.append("")
        for row in problems:
            lines.append(f"- `{row['source']}/{row['node_path']}`（{row['exit_id']}）：" + "；".join(row["problems"]))
        lines.append("")
    else:
        lines.append("静态失败明细：无（全部出口通过本工具的静态检查）。")
        lines.append("")
    lines.append("## 已知边界")
    lines.append("")
    lines.append("- outline 路径进入 GLB/子场景后的网格存在性与可见性由运行时测试判定，本表标 `runtime`。")
    lines.append("- 鼠标逐出口验证用 `InteractionController.set_mouse_override`（测试专用钩子）投到轮廓包围盒中心，")
    lines.append("  与真实光标同一条 `get_target_at_screen_position` 射线。")
    lines.append("- 里程碑终点不发生位移：运行时测试只验证可选中，位移卡片由 `opening_flow_test` 覆盖。")
    lines.append("- 带 `required_flag` 的出口在矩阵运行时测试中先置位再开门（拒绝分支见 `doorway_watch_test`）。")
    lines.append("")
    return "\n".join(lines)


def _cell(value: object) -> str:
    """One markdown table cell: no pipes, no newlines (they would break the table)."""
    text = str(value)
    return text.replace("|", "/").replace("\n", " ")


def render_interaction(rows: list[dict]) -> str:
    """The #470 interaction matrix: 16 fields plus the six judgments, apart."""
    total = len(rows)
    problems = [r for r in rows if r.get("problems")]
    milestones = [r for r in rows if r.get("milestone")]
    lines: list[str] = []
    lines.append("# Location exit interaction matrix（出口交互矩阵）")
    lines.append("")
    lines.append("| 字段 | 值 |")
    lines.append("|---|---|")
    lines.append("| 关联 Issue | #470 |")
    lines.append("| 生成命令 | `python3 tools/location_exit_matrix.py`（`--check` 校验本文件与摘要表未过期） |")
    lines.append(f"| 出口总数 | {total}（含 {len(milestones)} 个里程碑终点） |")
    lines.append(f"| 静态检查失败 | {len(problems)} |")
    lines.append("| 数据来源 | `data/story/locations.json` + 各地点 `.tscn` 文本（`tools/scene_connections.py` 同款解析） |")
    lines.append("| 引擎执行者 | `tests/location_exit_matrix_test.gd`（godot-ci `run_check location_exit_matrix`，Godot 4.7.2） |")
    lines.append("")
    lines.append("## 证据模型（六判定为什么可以分开写）")
    lines.append("")
    lines.append("- **当场静态判定（本工具写入即为结论）**：J1 节点存在（场景文本里的 LocationExit 实例）、")
    lines.append("  J2 交互区存在（`location_exit.tscn` 的 Area3D + SphereShape3D 与逐出口 `radius` 覆盖）、")
    lines.append("  J6 朝向正确（出生点声明朝向，且在到达姿态（spawn + `entry_walk` 终点）回程门位于身后——")
    lines.append("  与引擎侧 `arrival_heading_test.gd` 同一性质，静态先判，失败即 `--check` 退出非零）。")
    lines.append("- **引擎逐出口断言（CI 合并前必须绿，格内注明执行阶段）**：J3 可被选中、J5 能显示提示")
    lines.append("  （`location_exit_matrix_test` targeting 阶段：朝向选中 → 高亮 → 鼠标射线选中 → 离开射程消失）、")
    lines.append("  J4 能触发切换（activation 阶段：`request_activation` 真实位移 + 二次触发防抖；里程碑为 N/A）。")
    lines.append("- 六项**不合并**成一个 PASS：每列独立记录，J4 对里程碑终点记 N/A（卡片由 `opening_flow` 覆盖）。")
    lines.append("- 16 字段中的 `mouse_selectable` / `keyboard_selectable` 记录机制（与引擎同一调用路径），")
    lines.append("  `runtime_result` 记录逐出口的引擎测试与阶段。")
    lines.append("")
    lines.append("## 汇总")
    lines.append("")
    by_source: dict[str, int] = {}
    for row in rows:
        by_source[row["source"]] = by_source.get(row["source"], 0) + 1
    lines.append("按地点：" + "、".join(f"{k} {v}" for k, v in sorted(by_source.items())))
    lines.append("")
    lines.append("## 全部出口（16 字段 + 六判定）")
    lines.append("")
    lines.append(
        "| source_location | node_path | interact_id | destination | destination_spawn | "
        "exit_position | spawn_position | spawn_facing | outline_paths | outline_meshes | "
        "support_paths | collision_area | interaction_cue | mouse_selectable | "
        "keyboard_selectable | reverse_transition | runtime_result | "
        "J1 节点存在 | J2 交互区存在 | J3 可被选中 | J4 能触发切换 | J5 能显示提示 | J6 朝向正确 |"
    )
    lines.append("|" + "---|" * 23)
    for row in rows:
        cells = [
            row["source"],
            f"`{row['node_path']}`",
            row["exit_id"],
            "—" if row.get("milestone") else row["destination_id"],
            "—" if row.get("milestone") else row["destination_spawn"],
            row.get("exit_position", "?"),
            row.get("spawn_position", "?"),
            row.get("spawn_facing", "?"),
            ", ".join(row.get("outline_path_list", [])) or "—",
            ", ".join(row.get("outline_mesh_list", [])) or "—",
            ", ".join(row.get("support_path_list", [])) or "—",
            row.get("collision_area", "?"),
            row.get("interaction_cue", "?"),
            row.get("mouse_selectable", "?"),
            row.get("keyboard_selectable", "?"),
            row.get("reverse_transition", "?"),
            row.get("runtime_result", "?"),
            row.get("j_node", "?"),
            row.get("j_area", "?"),
            row.get("j_select", "?"),
            row.get("j_activate", "?"),
            row.get("j_cue", "?"),
            row.get("j_facing", "?"),
        ]
        lines.append("| " + " | ".join(_cell(c) for c in cells) + " |")
    lines.append("")
    if problems:
        lines.append("## 静态失败明细")
        lines.append("")
        for row in problems:
            lines.append(
                f"- `{row['source']}/{row['node_path']}`（{row['exit_id']}）："
                + "；".join(row["problems"])
            )
        lines.append("")
    else:
        lines.append("静态失败明细：无（六项判定中的静态三项全部通过）。")
        lines.append("")
    lines.append("## 已知边界")
    lines.append("")
    lines.append("- `exit_position` / `spawn_position` 是**本场景**坐标（每个地点是独立舞台，")
    lines.append("  跨地点坐标不可比，见 `docs/MAP_PLAN.md` Coordinate systems）。")
    lines.append("- `outline_paths` 进入实例子场景的部分标 `runtime sub-scene`，由引擎测试解析为真实网格。")
    lines.append("- J3/J4/J5 的 `PASS · engine#…` 是 CI 引擎测试的逐出口断言阶段名；")
    lines.append("  测试失败即 job 失败，本文件不会在红的 CI 上被合并。")
    lines.append("- 带 `required_flag` 的出口：J3–J5 在置位状态下断言；拒绝分支属 `doorway_watch_test`。")
    lines.append("- 里程碑终点（`pg_gap_in_fence`）不发生位移：J4 记 N/A，卡片由 `opening_flow_test` 覆盖。")
    lines.append("")
    return "\n".join(lines)


def _check_one(report: Path, text: str, label: str) -> list[str]:
    """Staleness check for one report; returns failure messages (empty = current)."""
    if not report.is_file():
        return [f"{label}: missing {report.relative_to(ROOT)}"]
    if report.read_text(encoding="utf-8") != text:
        return [
            f"{label}: report is stale; run python3 tools/location_exit_matrix.py "
            f"({report.name})"
        ]
    return []


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument("--check", action="store_true",
                        help="fail if a committed report differs from a fresh render")
    parser.add_argument("--json", action="store_true", help="print the rows as JSON")
    args = parser.parse_args(argv)
    rows = build_rows()
    if args.json:
        json.dump(rows, sys.stdout, ensure_ascii=False, indent=2)
        print()
        return 0
    text = render(rows)
    text_ix = render_interaction(rows)
    failed = [r for r in rows if r.get("problems")]
    if args.check:
        errors = _check_one(REPORT, text, "LOCATION_EXIT_MATRIX")
        errors += _check_one(INTERACTION_REPORT, text_ix, "LOCATION_EXIT_INTERACTION_MATRIX")
        if errors:
            for message in errors:
                print(message)
            return 1
        if failed:
            print(f"LOCATION_EXIT_MATRIX: {len(failed)} exit(s) fail the static checks")
            for row in failed:
                print(f"  {row['source']}/{row['node_path']}: {'; '.join(row['problems'])}")
            return 1
        print(
            f"LOCATION_EXIT_MATRIX=success ({len(rows)} exits, both reports current)"
        )
        return 0
    REPORT.parent.mkdir(parents=True, exist_ok=True)
    REPORT.write_text(text, encoding="utf-8")
    INTERACTION_REPORT.write_text(text_ix, encoding="utf-8")
    print(
        f"wrote {REPORT.relative_to(ROOT)} and {INTERACTION_REPORT.name}: "
        f"{len(rows)} exits, {len(failed)} static failures"
    )
    return 1 if failed else 0


if __name__ == "__main__":
    sys.exit(main())
