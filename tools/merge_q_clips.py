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


def merge(source: Path, candidate: Path, output: Path, allow_drop: bool) -> int:
    src_js, src_bin = load_glb(source)
    cand_js, cand_bin = load_glb(candidate)

    src_nodes = src_js.get("nodes", [])
    cand_names = _node_names(cand_js)

    # Copy only the clip samplers' accessor data from the source, byte-for-byte
    # (4-byte aligned). The rest of the source buffer (geometry, textures) is not
    # referenced by the merged clips and stays behind, so merging a candidate that
    # already carries these clips does not double the file.
    merged_bin = bytearray(cand_bin)
    used_accessors: set[int] = set()
    for animation in src_js.get("animations", []):
        for sampler in animation.get("samplers", []):
            used_accessors.add(sampler["input"])
            used_accessors.add(sampler["output"])

    accessor_map: dict[int, int] = {}
    for src_index in sorted(used_accessors):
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
        accessor_map[src_index] = len(cand_js.setdefault("accessors", []))
        cand_js["accessors"].append(new_accessor)

    report: list[str] = []
    dropped: list[str] = []
    merged_animations: list[dict] = []
    # Keep candidate-native animations; re-running the tool replaces merged clips.
    source_names = {anim.get("name") for anim in src_js.get("animations", [])}
    cand_js["animations"] = [
        anim for anim in cand_js.get("animations", [])
        if anim.get("name") not in source_names
    ]

    for animation in src_js.get("animations", []):
        name = animation.get("name", "<unnamed>")
        kept_channels: list[dict] = []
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
                dst_node = cand_js["nodes"][dst_node_index]
                if path == "weights":
                    mesh_index = dst_node.get("mesh")
                    if mesh_index is None:
                        reason = f"node {node_name!r} owns no mesh in candidate"
                    else:
                        morph_total = morph_count(cand_js, mesh_index)
                        sampler = animation["samplers"][channel["sampler"]]
                        keys = _float_count(cand_js, accessor_map[sampler["input"]])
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
            new_sampler = {
                "input": accessor_map[src_sampler["input"]],
                "output": accessor_map[src_sampler["output"]],
                "interpolation": src_sampler.get("interpolation", "LINEAR"),
            }
            kept_channels.append((channel, new_sampler, cand_names[node_name], path))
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
        report.append(f"COPIED {name}: {len(channels_out)} channel(s)")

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
