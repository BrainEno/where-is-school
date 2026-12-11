#!/usr/bin/env python3
"""新 Q（PR #512）源资产的真实性审计：报告里的每个数字都由它算出。

阶段 A 的结论如果不带可复现脚本，就只是叙述。这个工具把
`docs/Q_SOURCE_ASSET_RECOVERY.zh-CN.md` 里的每个数字重新算一遍：

- 文件大小、SHA-256；
- 关节数、网格/材质数、顶点/三角数；
- 4 个 Blend Shape 的名字、是否带 NORMAL 目标、稀疏存储的真实影响顶点数与位移；
- 9 个动画的通道数；
- 指骨区的候选顶点数与沿掌宽的 5 簇划分。

它只读文件，不修改任何东西。**它不判断美术好坏**，也不宣称 Blender 能跑。

用法：
    python3 tools/q_source_audit.py                    # 摘要
    python3 tools/q_source_audit.py --json             # 机器可读
    python3 tools/q_source_audit.py --check            # 与文档记录的基线不符即失败
"""

from __future__ import annotations

import argparse
import hashlib
import json
import struct
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
DEV_GLB = ROOT / "scenes/dev/q_new_test/q_new.glb"
PRODUCTION_GLB = ROOT / "assets/models/q/new-Q.glb"

# 文档里记录的基线。变了就说明资产被换过，报告需要重新核对。
BASELINE = {
    "dev_bytes": 10569264,
    "dev_sha256": "eea5e894174ae24f36f5569cc1a776c5d3323771dae75ea4ca5985996cbf77ec",
    "dev_joints": 29,
    "dev_morphs": ["Blink_L", "Blink_R", "Brow_Raise", "Mouth_Open"],
    "dev_animations": 9,
}


def sha256(path: Path) -> str:
    digest = hashlib.sha256()
    with open(path, "rb") as handle:
        for chunk in iter(lambda: handle.read(1 << 20), b""):
            digest.update(chunk)
    return digest.hexdigest()


def parse_glb(path: Path) -> tuple[dict, bytes]:
    data = path.read_bytes()
    if data[:4] != b"glTF":
        raise ValueError(f"{path} 不是 GLB")
    length = int.from_bytes(data[8:12], "little")
    offset, gltf, binary = 12, None, b""
    while offset + 8 <= min(length, len(data)):
        chunk_length = int.from_bytes(data[offset:offset + 4], "little")
        chunk_type = data[offset + 4:offset + 8]
        payload = data[offset + 8:offset + 8 + chunk_length]
        if chunk_type == b"JSON":
            gltf = json.loads(payload.decode("utf-8"))
        elif chunk_type == b"BIN\x00":
            binary = payload
        offset += 8 + chunk_length
    if gltf is None:
        raise ValueError(f"{path} 没有 JSON chunk")
    return gltf, binary


def read_accessor(gltf: dict, binary: bytes, index: int) -> list[tuple] | None:
    accessor = gltf["accessors"][index]
    if "bufferView" not in accessor:
        return None
    view = gltf["bufferViews"][accessor["bufferView"]]
    start = view.get("byteOffset", 0) + accessor.get("byteOffset", 0)
    width = {"SCALAR": 1, "VEC2": 2, "VEC3": 3, "VEC4": 4}[accessor["type"]]
    code = {5126: "f", 5123: "H", 5121: "B", 5125: "I"}[accessor["componentType"]]
    size = struct.calcsize(code)
    stride = view.get("byteStride") or width * size
    return [struct.unpack_from("<" + code * width, binary, start + i * stride)
            for i in range(accessor["count"])]


def read_sparse(gltf: dict, binary: bytes, index: int) -> list[tuple[float, float, float]]:
    """形变多是稀疏存储：只有被移动的顶点才有值。"""
    accessor = gltf["accessors"][index]
    sparse = accessor.get("sparse")
    if not sparse:
        return []
    count = sparse["count"]
    index_view = gltf["bufferViews"][sparse["indices"]["bufferView"]]
    index_offset = index_view.get("byteOffset", 0) + sparse["indices"].get("byteOffset", 0)
    index_code = {5121: ("B", 1), 5123: ("H", 2), 5125: ("I", 4)}[sparse["indices"]["componentType"]]
    value_view = gltf["bufferViews"][sparse["values"]["bufferView"]]
    value_offset = value_view.get("byteOffset", 0) + sparse["values"].get("byteOffset", 0)
    indices = [struct.unpack_from("<" + index_code[0], binary, index_offset + i * index_code[1])[0]
               for i in range(count)]
    values = [struct.unpack_from("<fff", binary, value_offset + i * 12) for i in range(count)]
    return list(zip(indices, values))


def audit_dev() -> dict:
    gltf, binary = parse_glb(DEV_GLB)
    skin = gltf["skins"][0]
    nodes = gltf["nodes"]
    bone_names = [nodes[j].get("name") for j in skin["joints"]]
    mesh = gltf["meshes"][0]
    primitive = mesh["primitives"][0]
    morph_names = mesh.get("extras", {}).get("targetNames") or []

    positions = gltf["accessors"][primitive["attributes"]["POSITION"]]["count"]
    triangles = sum(gltf["accessors"][p["indices"]]["count"] // 3
                    for p in mesh["primitives"] if "indices" in p)

    shapes = []
    for number, target in enumerate(primitive.get("targets") or []):
        keys = sorted(target)
        moved = read_sparse(gltf, binary, target["POSITION"])
        magnitudes = [sum(c * c for c in value) ** 0.5 for _, value in moved]
        shapes.append({
            "name": morph_names[number] if number < len(morph_names) else f"target{number}",
            "target_keys": keys,
            "has_normals": "NORMAL" in keys,
            "moved_vertices": len(moved),
            "max_millimetres": round(max(magnitudes) * 1000, 2) if magnitudes else 0.0,
        })

    animations = [{"name": a.get("name"), "channels": len(a["channels"])}
                  for a in gltf.get("animations", [])]

    # 指骨区：权重 >= 0.2 的顶点，沿掌宽（z）做 5 簇划分，看是否像五根手指。
    weights = read_accessor(gltf, binary, primitive["attributes"]["WEIGHTS_0"])
    joints = read_accessor(gltf, binary, primitive["attributes"]["JOINTS_0"])
    coords = read_accessor(gltf, binary, primitive["attributes"]["POSITION"])
    finger_slots = {i for i, name in enumerate(bone_names) if name and name.startswith("Fingers_")}
    candidates = {slot_name: [] for slot_name in ("Fingers_L", "Fingers_R")}
    for vertex, (joint, weight) in enumerate(zip(joints, weights)):
        for slot, value in zip(joint, weight):
            if value >= 0.2 and slot in finger_slots:
                candidates[bone_names[slot]].append(coords[vertex])

    clusters: dict[str, list[dict]] = {}
    for bone, points in candidates.items():
        if len(points) < 5:
            clusters[bone] = []
            continue
        zs = sorted(p[2] for p in points)
        centres = [zs[int(len(zs) * (i + 0.5) / 5)] for i in range(5)]
        groups: list[list[tuple]] = [[] for _ in range(5)]
        for _ in range(30):
            groups = [[] for _ in range(5)]
            for point in points:
                nearest = min(range(5), key=lambda i: abs(point[2] - centres[i]))
                groups[nearest].append(point)
            for i, group in enumerate(groups):
                if group:
                    centres[i] = sum(p[2] for p in group) / len(group)
        clusters[bone] = [
            {"count": len(g),
             "y_span": round(max(p[1] for p in g) - min(p[1] for p in g), 3) if g else 0.0}
            for g in groups
        ]

    return {
        "path": str(DEV_GLB.relative_to(ROOT)),
        "bytes": DEV_GLB.stat().st_size,
        "sha256": sha256(DEV_GLB),
        "joints": len(bone_names),
        "bone_names": bone_names,
        "meshes": len(gltf["meshes"]),
        "materials": len(gltf.get("materials", [])),
        "vertices": positions,
        "triangles": triangles,
        "morphs": shapes,
        "animations": animations,
        "finger_candidates": {k: len(v) for k, v in candidates.items()},
        "finger_clusters": clusters,
        "images": [im.get("mimeType") for im in gltf.get("images", [])],
    }


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description=__doc__.split("\n\n")[0])
    parser.add_argument("--json", action="store_true", help="输出机器可读 JSON")
    parser.add_argument("--check", action="store_true", help="与文档基线不符即失败")
    args = parser.parse_args(argv)

    if not DEV_GLB.exists():
        print(f"新 Q 不在工作区：{DEV_GLB}", file=sys.stderr)
        return 2

    report = audit_dev()
    if args.json:
        print(json.dumps(report, ensure_ascii=False, indent=2))
    else:
        print("== 新 Q（PR #512，dev-only）资产审计 ==")
        print(f"  路径      : {report['path']}")
        print(f"  大小/SHA  : {report['bytes']:,} B / {report['sha256'][:16]}…")
        print(f"  关节/网格 : {report['joints']} / {report['meshes']}（材质 {report['materials']}）")
        print(f"  顶点/三角 : {report['vertices']:,} / {report['triangles']:,}")
        print(f"  贴图      : {len(report['images'])} 张 {set(report['images'])}")
        print(f"  动作      : {len(report['animations'])} 个")
        print("\n  面部形变：")
        for shape in report["morphs"]:
            normal = "有法线" if shape["has_normals"] else "**缺法线**"
            print(f"    {shape['name']:<12} {shape['moved_vertices']:>5} 顶点  "
                  f"最大 {shape['max_millimetres']:6.2f} mm  {normal}")
        print("\n  指骨区候选顶点：", report["finger_candidates"])
        for bone, group in report["finger_clusters"].items():
            spans = ", ".join(f"{c['count']}顶点/y跨{c['y_span']}" for c in group)
            print(f"    {bone} 5 簇: {spans}")

    if args.check:
        problems = []
        if report["bytes"] != BASELINE["dev_bytes"]:
            problems.append(f"大小变了：{report['bytes']} != {BASELINE['dev_bytes']}，报告需重新核对")
        if report["joints"] != BASELINE["dev_joints"]:
            problems.append(f"关节数变了：{report['joints']} != {BASELINE['dev_joints']}")
        names = [s["name"] for s in report["morphs"]]
        if names != BASELINE["dev_morphs"]:
            problems.append(f"形变变了：{names} != {BASELINE['dev_morphs']}")
        if len(report["animations"]) != BASELINE["dev_animations"]:
            problems.append(f"动作数变了：{len(report['animations'])} != {BASELINE['dev_animations']}")
        if problems:
            for problem in problems:
                print(f"  ! {problem}", file=sys.stderr)
            print("Q_SOURCE_AUDIT=failure", file=sys.stderr)
            return 1

    print("\nQ_SOURCE_AUDIT=success")
    return 0


if __name__ == "__main__":
    sys.exit(main())
