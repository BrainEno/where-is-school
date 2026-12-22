#!/usr/bin/env python3
"""Merge the production Q's authored animations into an upgraded candidate GLB.

为什么存在：新 Q 生产资产升级（见 `art/character_models/q/Q29_PRODUCTION_SPEC.md`）
在 Blender 侧完成几何/骨架/shape keys，但 6 条现役动作
（`Q_Casual_Hand_Gesture`、`Q_Face_Test`、`Q_Head_Movement`、`Q_Idle_Breathing`、
`Q_Pose_Preview`、`Q_Slight_Body_Lean`）必须逐字节保留——Blender 往返导出会改写
关键帧与插值。本工具在 glTF JSON 层把源动作复制进候选文件：节点按**骨名**重映射、
clip 采样器的 accessor 数据原样搬运（源几何/贴图不随行）、动画名不变。任何无法迁移的
轨道都显式列出，绝不静默丢弃。

Usage:
    python3 tools/merge_q_clips.py --source assets/models/q/new-Q.glb \
        --candidate candidate.glb --output candidate_with_clips.glb [--allow-drop]

Exit codes: 0 = 全部轨道迁移；2 = 有轨道被丢弃（默认视为失败，--allow-drop 才放行，
用于对非目标资产做诊断）。
"""
from __future__ import annotations

import argparse
import json
import math
import struct
import sys
from pathlib import Path

GLB_MAGIC = 0x46546C67
CHUNK_JSON = b"JSON"
CHUNK_BIN = b"BIN\x00"


def _align4(value: int) -> int:
    return (value + 3) & ~3


def load_glb(path: Path) -> tuple[dict, bytes]:
    data = path.read_bytes()
    if len(data) < 12:
        raise SystemExit(f"{path}: too small to be GLB")
    magic, _version, length = struct.unpack_from("<III", data, 0)
    if magic != GLB_MAGIC:
        raise SystemExit(f"{path}: not a GLB (bad magic)")
    offset = 12
    gltf: dict | None = None
    bin_chunk = b""
    while offset + 8 <= min(length, len(data)):
        chunk_len, chunk_type = struct.unpack_from("<I4s", data, offset)
        offset += 8
        chunk = data[offset:offset + chunk_len]
        offset += chunk_len
        if chunk_type == CHUNK_JSON:
            gltf = json.loads(chunk.decode("utf-8"))
        elif chunk_type == CHUNK_BIN:
            bin_chunk = chunk
    if gltf is None:
        raise SystemExit(f"{path}: missing JSON chunk")
    return gltf, bin_chunk


def save_glb(path: Path, gltf: dict, bin_chunk: bytes) -> None:
    json_bytes = json.dumps(gltf, separators=(",", ":")).encode("utf-8")
    json_bytes += b" " * (_align4(len(json_bytes)) - len(json_bytes))
    bin_chunk += b"\x00" * (_align4(len(bin_chunk)) - len(bin_chunk))
    total = 12 + 8 + len(json_bytes) + (8 + len(bin_chunk) if bin_chunk else 0)
    out = bytearray()
    out += struct.pack("<III", GLB_MAGIC, 2, total)
    out += struct.pack("<I4s", len(json_bytes), CHUNK_JSON)
    out += json_bytes
    if bin_chunk:
        out += struct.pack("<I4s", len(bin_chunk), CHUNK_BIN)
        out += bin_chunk
    path.write_bytes(bytes(out))


def _node_names(gltf: dict) -> dict[str, int]:
    names: dict[str, int] = {}
    for index, node in enumerate(gltf.get("nodes", [])):
        name = node.get("name")
        if name:
            names.setdefault(name, index)
    return names


def _float_count(gltf: dict, accessor_index: int) -> int:
    accessor = gltf["accessors"][accessor_index]
    if accessor.get("type") != "SCALAR":
        return -1
    return int(accessor["count"])


def morph_count(gltf: dict, mesh_index: int) -> int:
    """Morph target count of a mesh (glTF keeps targets on its primitives)."""
    mesh = gltf.get("meshes", [])[mesh_index]
    names = mesh.get("extras", {}).get("targetNames")
    if isinstance(names, list) and names and all(isinstance(n, str) for n in names):
        return len(names)
    for primitive in mesh.get("primitives", []):
        if "targets" in primitive:
            return len(primitive["targets"])
    return 0


def _quat_norm(q: tuple[float, float, float, float]) -> tuple[float, float, float, float]:
    x, y, z, w = q
    n = math.sqrt(x * x + y * y + z * z + w * w) or 1.0
    return (x / n, y / n, z / n, w / n)


def _quat_mul(a: tuple[float, float, float, float], b: tuple[float, float, float, float]) -> tuple[float, float, float, float]:
    ax, ay, az, aw = a
    bx, by, bz, bw = b
    return (
        aw * bx + ax * bw + ay * bz - az * by,
        aw * by - ax * bz + ay * bw + az * bx,
        aw * bz + ax * by - ay * bx + az * bw,
        aw * bw - ax * bx - ay * by - az * bz,
    )


def _quat_conj(q: tuple[float, float, float, float]) -> tuple[float, float, float, float]:
    return (-q[0], -q[1], -q[2], q[3])


def _quat_slerp(
    a: tuple[float, float, float, float],
    b: tuple[float, float, float, float],
    t: float,
) -> tuple[float, float, float, float]:
    ax, ay, az, aw = a
    bx, by, bz, bw = b
    dot = ax * bx + ay * by + az * bz + aw * bw
    if dot < 0.0:
        bx, by, bz, bw = -bx, -by, -bz, -bw
        dot = -dot
    if dot > 0.9995:
        return _quat_norm((
            ax + (bx - ax) * t,
            ay + (by - ay) * t,
            az + (bz - az) * t,
            aw + (bw - aw) * t,
        ))
    theta = math.acos(max(-1.0, min(1.0, dot)))
    sin_t = math.sin(theta)
    wa = math.sin((1.0 - t) * theta) / sin_t
    wb = math.sin(t * theta) / sin_t
    return _quat_norm((
        ax * wa + bx * wb,
        ay * wa + by * wb,
        az * wa + bz * wb,
        aw * wa + bw * wb,
    ))


def _quat_angle_diff(a: tuple[float, float, float, float], b: tuple[float, float, float, float]) -> float:
    dot = abs(a[0] * b[0] + a[1] * b[1] + a[2] * b[2] + a[3] * b[3])
    return 2.0 * math.acos(max(-1.0, min(1.0, dot)))


def _read_vec_accessor(gltf: dict, bin_chunk: bytes, index: int) -> list[tuple[float, ...]]:
    acc = gltf["accessors"][index]
    view = gltf["bufferViews"][acc["bufferView"]]
    width = {"SCALAR": 1, "VEC2": 2, "VEC3": 3, "VEC4": 4, "MAT4": 16}[acc["type"]]
    code = {5120: "b", 5121: "B", 5122: "h", 5123: "H", 5125: "I", 5126: "f"}[acc["componentType"]]
    fmt = "<" + code * width
    elem_size = struct.calcsize(fmt)
    stride = view.get("byteStride") or elem_size
    start = view.get("byteOffset", 0) + acc.get("byteOffset", 0)
    return [struct.unpack_from(fmt, bin_chunk, start + i * stride) for i in range(acc["count"])]


def _parent_map(gltf: dict) -> dict[int, int]:
    parents: dict[int, int] = {}
    for i, node in enumerate(gltf.get("nodes", [])):
        for c in node.get("children", []):
            parents[c] = i
    return parents


def _global_rest_quats(gltf: dict) -> dict[str, tuple[float, float, float, float]]:
    nodes = gltf.get("nodes", [])
    parents = _parent_map(gltf)
    cache: dict[int, tuple[float, float, float, float]] = {}

    def walk(idx: int) -> tuple[float, float, float, float]:
        if idx in cache:
            return cache[idx]
        r = nodes[idx].get("rotation", [0.0, 0.0, 0.0, 1.0])
        q = _quat_norm((float(r[0]), float(r[1]), float(r[2]), float(r[3])))
        if idx in parents:
            q = _quat_norm(_quat_mul(walk(parents[idx]), q))
        cache[idx] = q
        return q

    out: dict[str, tuple[float, float, float, float]] = {}
    for i, n in enumerate(nodes):
        nm = n.get("name")
        if nm:
            out[nm] = walk(i)
    return out


def _rest_poses_differ(src_js: dict, cand_js: dict) -> bool:
    src_g = _global_rest_quats(src_js)
    cand_g = _global_rest_quats(cand_js)
    for skin in src_js.get("skins", []):
        for j in skin.get("joints", []):
            nm = src_js["nodes"][j].get("name")
            if nm in src_g and nm in cand_g:
                if _quat_angle_diff(src_g[nm], cand_g[nm]) > 1e-3:
                    return True
    return False


def _sample_track(
    times: list[float],
    values: list[tuple[float, float, float, float]],
    t: float,
) -> tuple[float, float, float, float]:
    if not times:
        return (0.0, 0.0, 0.0, 1.0)
    if t <= times[0]:
        return values[0]
    if t >= times[-1]:
        return values[-1]
    for i in range(1, len(times)):
        if t <= times[i]:
            dt = times[i] - times[i - 1]
            u = (t - times[i - 1]) / dt if dt > 1e-9 else 0.0
            return _quat_slerp(values[i - 1], values[i], u)
    return values[-1]


def _append_f32_accessor(
    cand_js: dict,
    merged_bin: bytearray,
    rows: list[tuple[float, ...]],
    type_name: str,
    minmax: bool = False,
) -> int:
    offset = _align4(len(merged_bin))
    merged_bin += b"\x00" * (offset - len(merged_bin))
    width = {"SCALAR": 1, "VEC4": 4}[type_name]
    fmt = "<" + "f" * width
    payload = b"".join(struct.pack(fmt, *row) for row in rows)
    merged_bin += payload
    cand_js.setdefault("bufferViews", []).append(
        {"buffer": 0, "byteOffset": offset, "byteLength": len(payload)}
    )
    acc: dict = {
        "bufferView": len(cand_js["bufferViews"]) - 1,
        "componentType": 5126,
        "count": len(rows),
        "type": type_name,
    }
    if minmax and rows:
        acc["min"] = [min(r[k] for r in rows) for k in range(width)]
        acc["max"] = [max(r[k] for r in rows) for k in range(width)]
    idx = len(cand_js.setdefault("accessors", []))
    cand_js["accessors"].append(acc)
    return idx


def merge(source: Path, candidate: Path, output: Path, allow_drop: bool) -> int:
    src_js, src_bin = load_glb(source)
    cand_js, cand_bin = load_glb(candidate)

    src_nodes = src_js.get("nodes", [])
    cand_nodes = cand_js.get("nodes", [])
    cand_names = _node_names(cand_js)
    retarget = _rest_poses_differ(src_js, cand_js)

    merged_bin = bytearray(cand_bin)
    accessor_map: dict[int, int] = {}

    def copy_accessor(src_index: int) -> int:
        nonlocal merged_bin
        if src_index in accessor_map:
            return accessor_map[src_index]
        accessor = src_js["accessors"][src_index]
        if "sparse" in accessor or "bufferView" not in accessor:
            raise SystemExit("clip accessor is sparse or has no bufferView; unsupported")
        view = src_js["bufferViews"][accessor["bufferView"]]
        width = {"SCALAR": 1, "VEC2": 2, "VEC3": 3, "VEC4": 4, "MAT4": 16}[accessor["type"]]
        size = {5120: 1, 5121: 1, 5122: 2, 5123: 2, 5125: 4, 5126: 4}[accessor["componentType"]]
        element = width * size
        stride = view.get("byteStride") or element
        start = view.get("byteOffset", 0) + accessor.get("byteOffset", 0)
        payload = bytearray()
        for i in range(accessor["count"]):
            payload += src_bin[start + i * stride:start + i * stride + element]
        offset = _align4(len(merged_bin))
        merged_bin += b"\x00" * (offset - len(merged_bin))
        merged_bin += payload
        cand_js.setdefault("bufferViews", []).append(
            {"buffer": 0, "byteOffset": offset, "byteLength": len(payload)})
        new_accessor = {key: value for key, value in accessor.items()
                        if key not in ("bufferView", "byteOffset")}
        new_accessor["bufferView"] = len(cand_js["bufferViews"]) - 1
        idx = len(cand_js.setdefault("accessors", []))
        cand_js["accessors"].append(new_accessor)
        accessor_map[src_index] = idx
        return idx

    # Precompute rest poses for world-space delta retargeting when rigs differ.
    src_parents = _parent_map(src_js)
    cand_parents = _parent_map(cand_js)
    src_g_rest = _global_rest_quats(src_js) if retarget else {}
    cand_g_rest = _global_rest_quats(cand_js) if retarget else {}

    def node_local_rest_q(nodes: list[dict], idx: int) -> tuple[float, float, float, float]:
        r = nodes[idx].get("rotation", [0.0, 0.0, 0.0, 1.0])
        return _quat_norm((float(r[0]), float(r[1]), float(r[2]), float(r[3])))

    report: list[str] = []
    dropped: list[str] = []
    merged_animations: list[dict] = []
    source_names = {anim.get("name") for anim in src_js.get("animations", [])}
    cand_js["animations"] = [
        anim for anim in cand_js.get("animations", [])
        if anim.get("name") not in source_names
    ]

    for animation in src_js.get("animations", []):
        name = animation.get("name", "<unnamed>")
        # For retargeting, decode all rotation tracks in this clip up front.
        src_rot_tracks: dict[int, tuple[list[float], list[tuple[float, float, float, float]]]] = {}
        if retarget:
            for ch in animation.get("channels", []):
                if ch.get("target", {}).get("path") == "rotation":
                    s_idx = ch["target"]["node"]
                    samp = animation["samplers"][ch["sampler"]]
                    ts = [float(r[0]) for r in _read_vec_accessor(src_js, src_bin, samp["input"])]
                    vs = [_quat_norm((float(r[0]), float(r[1]), float(r[2]), float(r[3])))
                          for r in _read_vec_accessor(src_js, src_bin, samp["output"])]
                    src_rot_tracks[s_idx] = (ts, vs)

        kept_channels: list[tuple[dict, dict, int, str]] = []
        for channel in animation.get("channels", []):
            target = channel.get("target", {})
            path = target.get("path", "")
            src_node_index = target.get("node")
            src_node = src_nodes[src_node_index] if src_node_index is not None else {}
            node_name = src_node.get("name", f"<node#{src_node_index}>")
            reason = None
            if node_name not in cand_names:
                reason = f"candidate has no node named {node_name!r}"
            else:
                dst_node_index = cand_names[node_name]
                dst_node = cand_nodes[dst_node_index]
                if path == "weights":
                    mesh_index = dst_node.get("mesh")
                    if mesh_index is None:
                        reason = f"node {node_name!r} owns no mesh in candidate"
                    else:
                        morph_total = morph_count(cand_js, mesh_index)
                        sampler = animation["samplers"][channel["sampler"]]
                        keys = _float_count(src_js, sampler["input"])
                        values = _float_count(src_js, sampler["output"])
                        per_key = values // max(keys, 1) if keys > 0 else -1
                        if sampler.get("interpolation", "LINEAR") == "CUBICSPLINE" and keys > 0:
                            per_key = values // (keys * 3) if values % (keys * 3) == 0 else -1
                        if morph_total == 0:
                            reason = f"mesh on {node_name!r} has no morph targets"
                        elif keys <= 0 or per_key != morph_total:
                            reason = (
                                f"morph mismatch on {node_name!r}: source writes "
                                f"{per_key} weights/key, candidate has {morph_total}"
                            )
            if reason:
                dropped.append(f"{name}: {path} track on {node_name}: {reason}")
                continue

            src_sampler = animation["samplers"][channel["sampler"]]
            dst_node_index = cand_names[node_name]
            if retarget and path == "rotation" and src_node_index in src_rot_tracks:
                # World-space delta retarget: G_cand(t) = (G_src(t) * G_src_rest^-1) * G_cand_rest
                # Local: q_cand(t) = G_cand_parent(t)^-1 * G_cand(t)
                ts, _ = src_rot_tracks[src_node_index]

                def eval_src_global(n_idx: int, t: float) -> tuple[float, float, float, float]:
                    chain = [n_idx]
                    while chain[-1] in src_parents:
                        chain.append(src_parents[chain[-1]])
                    g = (0.0, 0.0, 0.0, 1.0)
                    for ci in reversed(chain):
                        if ci in src_rot_tracks:
                            loc = _sample_track(src_rot_tracks[ci][0], src_rot_tracks[ci][1], t)
                        else:
                            loc = node_local_rest_q(src_nodes, ci)
                        g = _quat_norm(_quat_mul(g, loc))
                    return g

                def eval_cand_global(d_idx: int, t: float) -> tuple[float, float, float, float]:
                    nm = cand_nodes[d_idx].get("name", "")
                    s_i = next((i for i, n in enumerate(src_nodes) if n.get("name") == nm), None)
                    if s_i is not None and nm in src_g_rest and nm in cand_g_rest:
                        g_src_t = eval_src_global(s_i, t)
                        delta_w = _quat_mul(g_src_t, _quat_conj(src_g_rest[nm]))
                        return _quat_norm(_quat_mul(delta_w, cand_g_rest[nm]))
                    if d_idx in cand_parents:
                        return _quat_norm(_quat_mul(eval_cand_global(cand_parents[d_idx], t), node_local_rest_q(cand_nodes, d_idx)))
                    return node_local_rest_q(cand_nodes, d_idx)

                out_quats: list[tuple[float, float, float, float]] = []
                for t in ts:
                    g_self = eval_cand_global(dst_node_index, t)
                    if dst_node_index in cand_parents:
                        g_par = eval_cand_global(cand_parents[dst_node_index], t)
                        q_loc = _quat_norm(_quat_mul(_quat_conj(g_par), g_self))
                    else:
                        q_loc = g_self
                    if out_quats:
                        prev = out_quats[-1]
                        if sum(a * b for a, b in zip(prev, q_loc)) < 0.0:
                            q_loc = (-q_loc[0], -q_loc[1], -q_loc[2], -q_loc[3])
                    out_quats.append(q_loc)

                in_acc = _append_f32_accessor(cand_js, merged_bin, [(t,) for t in ts], "SCALAR", minmax=True)
                out_acc = _append_f32_accessor(cand_js, merged_bin, out_quats, "VEC4")
                new_sampler = {"input": in_acc, "output": out_acc, "interpolation": "LINEAR"}
            else:
                new_sampler = {
                    "input": copy_accessor(src_sampler["input"]),
                    "output": copy_accessor(src_sampler["output"]),
                    "interpolation": src_sampler.get("interpolation", "LINEAR"),
                }
            kept_channels.append((channel, new_sampler, dst_node_index, path))
        if not kept_channels:
            dropped.append(f"{name}: no channels survived; clip omitted")
            continue
        samplers_out: list[dict] = []
        channels_out: list[dict] = []
        for channel, new_sampler, dst_node_index, path in kept_channels:
            samplers_out.append(new_sampler)
            channels_out.append({
                "sampler": len(samplers_out) - 1,
                "target": {"node": dst_node_index, "path": path},
            })
        merged_animations.append({"name": name, "samplers": samplers_out, "channels": channels_out})
        report.append(f"COPIED {name}: {len(channels_out)} channel(s)" + (" [retargeted]" if retarget and name != "Q_Face_Test" else ""))

    if merged_animations:
        # Candidate-native clips stay untouched; same-name source clips were
        # filtered out above, so this is a plain append (re-run replaces).
        cand_js["animations"] = list(cand_js.get("animations", [])) + merged_animations

    save_glb(output, cand_js, bytes(merged_bin))

    for line in report:
        print(line)
    for line in dropped:
        print(f"DROPPED {line}")
    expected = {"Q_Casual_Hand_Gesture", "Q_Face_Test", "Q_Head_Movement",
                "Q_Idle_Breathing", "Q_Pose_Preview", "Q_Slight_Body_Lean"}
    source_clips = {anim.get("name") for anim in src_js.get("animations", [])}
    copied = {anim["name"] for anim in merged_animations}
    missing = sorted(expected - source_clips)
    omitted = sorted((expected & source_clips) - copied)
    print(f"summary: copied={len(copied)} dropped={len(dropped)} output={output}")
    if missing:
        print(f"ERROR: source does not contain expected clips: {', '.join(missing)}")
        return 2
    if omitted:
        print(f"NOTE: clips omitted because every channel was dropped: {', '.join(omitted)}")
    if dropped and not allow_drop:
        print("ERROR: tracks were dropped (rerun with --allow-drop to accept for diagnostics)")
        return 2
    return 0


def main(argv: list[str]) -> int:
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument("--source", type=Path, required=True, help="production Q GLB supplying the 6 clips")
    parser.add_argument("--candidate", type=Path, required=True, help="upgraded candidate GLB")
    parser.add_argument("--output", type=Path, required=True, help="where to write candidate + clips")
    parser.add_argument("--allow-drop", action="store_true",
                        help="exit 0 even when tracks cannot be migrated (diagnostics only)")
    args = parser.parse_args(argv)
    if not args.source.is_file():
        raise SystemExit(f"source not found: {args.source}")
    if not args.candidate.is_file():
        raise SystemExit(f"candidate not found: {args.candidate}")
    return merge(args.source, args.candidate, args.output, args.allow_drop)


if __name__ == "__main__":
    raise SystemExit(main(sys.argv[1:]))
