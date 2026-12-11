#!/usr/bin/env python3
"""把 Q 的腿在「修复前 / 修复后」两种 posture 下的实际蒙皮结果画出来。

沙箱没有 Godot，无法开窗口截图。这个脚本用与 `CharacterAnimation.bind()` 相同的数学
（`rest * F * offset * F⁻¹`，再乘骨骼层级与该骨骼的蒙皮权重）直接算出每个顶点的世界位置，
所以它画的是**引擎会画出的东西**，不是示意图：

1. 读 GLB 的节点层级、rest 变换、skin 的 inverse-bind；
2. 按 `q_motion.tres` 的 posture 与 `character_animation.gd` 的语义轴，算出各腿骨的姿态；
3. 对大腿/小腿/脚的顶点做线性混合蒙皮；
4. 正视图（从前看）与侧视图各画一列，修复前后并排。

它刻意只画**骨骼与受腿骨影响的顶点**，把腿单独放大到侧边，这样 2–3° 的差别在图上
能看出来。这不是美术验收，是「改对了方向、改了多少」的测量。

用法：
    python3 tools/q_leg_posture_preview.py --out /tmp/q_legs.png
"""

from __future__ import annotations

import argparse
import json
import math
import struct
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
MODEL = ROOT / "assets/models/q/q_new.gltf"

LEG_BONES = ("Thigh_L", "Shin_L", "Foot_L", "Toe_L", "Thigh_R", "Shin_R", "Foot_R", "Toe_R")


# ------------------------------------------------------------------ 数学


def quat_to_matrix(q):
    x, y, z, w = q
    return [
        [1 - 2 * (y * y + z * z), 2 * (x * y - z * w), 2 * (x * z + y * w)],
        [2 * (x * y + z * w), 1 - 2 * (x * x + z * z), 2 * (y * z - x * w)],
        [2 * (x * z - y * w), 2 * (y * z + x * w), 1 - 2 * (x * x + y * y)],
    ]


def quat_mul(a, b):
    ax, ay, az, aw = a
    bx, by, bz, bw = b
    return (
        aw * bx + ax * bw + ay * bz - az * by,
        aw * by - ax * bz + ay * bw + az * bx,
        aw * bz + ax * by - ay * bx + az * bw,
        aw * bw - ax * bx - ay * by - az * bz,
    )


def quat_from_euler(x, y, z):
    rx, ry, rz = x / 2, y / 2, z / 2
    cx, sx = math.cos(rx), math.sin(rx)
    cy, sy = math.cos(ry), math.sin(ry)
    cz, sz = math.cos(rz), math.sin(rz)
    return (sx * cy * cz - cx * sy * sz, cx * sy * cz + sx * cy * sz,
            cx * cy * sz - sx * sy * cz, cx * cy * cz + sx * sy * sz)


def mat_mul(a, b):
    return [[sum(a[i][k] * b[k][j] for k in range(3)) for j in range(3)] for i in range(3)]


def mat_vec(m, v):
    return [sum(m[i][k] * v[k] for k in range(3)) for i in range(3)]


def quat_to_mat3(q):
    return quat_to_matrix(q)


def mat3_to_quat(m):
    trace = m[0][0] + m[1][1] + m[2][2]
    if trace > 0:
        s = math.sqrt(trace + 1.0) * 2
        return ((m[2][1] - m[1][2]) / s, (m[0][2] - m[2][0]) / s, (m[1][0] - m[0][1]) / s, 0.25 * s)
    if m[0][0] > m[1][1] and m[0][0] > m[2][2]:
        s = math.sqrt(1.0 + m[0][0] - m[1][1] - m[2][2]) * 2
        return (0.25 * s, (m[0][1] + m[1][0]) / s, (m[0][2] + m[2][0]) / s, (m[2][1] - m[1][2]) / s)
    if m[1][1] > m[2][2]:
        s = math.sqrt(1.0 + m[1][1] - m[0][0] - m[2][2]) * 2
        return ((m[0][1] + m[1][0]) / s, 0.25 * s, (m[1][2] + m[2][1]) / s, (m[0][2] - m[2][0]) / s)
    s = math.sqrt(1.0 + m[2][2] - m[0][0] - m[1][1]) * 2
    return ((m[0][2] + m[2][0]) / s, (m[1][2] + m[2][1]) / s, 0.25 * s, (m[1][0] - m[0][1]) / s)


# ------------------------------------------------------------------ GLB


def read_glb(path):
    if path.suffix == ".gltf":
        # 分离式 glTF：JSON 在文件里，几何在相邻的 .bin 中。把每个 buffer 拼成一块，
        # 因为下面只按 bufferView 的 byteOffset 取数。
        gltf = json.loads(path.read_text(encoding="utf-8"))
        # 分离式 glTF 可以有多个 buffer，而且 accessor 会跨 buffer 引用（新 Q 的
        # JOINTS_0 在 buffer 0、WEIGHTS_0 在 buffer 1）。拼成一块会让后者读错位置，
        # 所以要保留成列表，由 accessor 自己按 bufferView.buffer 挑。
        binaries = []
        for buffer in gltf.get("buffers", []):
            uri = buffer.get("uri", "")
            if uri and not uri.startswith("data:"):
                binaries.append((path.parent / uri).read_bytes())
            else:
                binaries.append(b"")
        return gltf, binaries
    data = path.read_bytes()
    length = int.from_bytes(data[8:12], "little")
    offset, gltf, binary = 12, None, b""
    while offset + 8 <= min(length, len(data)):
        size = int.from_bytes(data[offset:offset + 4], "little")
        kind = data[offset + 4:offset + 8]
        payload = data[offset + 8:offset + 8 + size]
        if kind == b"JSON":
            gltf = json.loads(payload.decode("utf-8"))
        elif kind == b"BIN\x00":
            binary = payload
        offset += 8 + size
    return gltf, binary


def reader(gltf, binary):
    def read(index):
        acc = gltf["accessors"][index]
        if "bufferView" not in acc:
            return None
        view = gltf["bufferViews"][acc["bufferView"]]
        start = view.get("byteOffset", 0) + acc.get("byteOffset", 0)
        width = {"SCALAR": 1, "VEC2": 2, "VEC3": 3, "VEC4": 4, "MAT4": 16}[acc["type"]]
        code = {5126: "f", 5123: "H", 5121: "B", 5125: "I"}[acc["componentType"]]
        size = struct.calcsize(code)
        stride = view.get("byteStride") or width * size
        # binary 可能是单个 bytes（.glb）或多个 buffer 的列表（分离式 .gltf）。
        data = binary[view.get("buffer", 0)] if isinstance(binary, list) else binary
        return [struct.unpack_from("<" + code * width, data, start + i * stride)
                for i in range(acc["count"])]
    return read


# ------------------------------------------------------------------ rig


class Rig:
    def __init__(self, gltf, binary):
        self.gltf = gltf
        self.nodes = gltf["nodes"]
        self.read = reader(gltf, binary)
        self.parent = {}
        for i, node in enumerate(self.nodes):
            for child in node.get("children") or []:
                self.parent[child] = i
        self.name_to_index = {n.get("name"): i for i, n in enumerate(self.nodes)}
        skin = gltf["skins"][0]
        self.joints = skin["joints"]
        self.ibm = self.read(skin["inverseBindMatrices"]) if "inverseBindMatrices" in skin else None
        self.joint_name = {slot: self.nodes[j].get("name") for slot, j in enumerate(self.joints)}

    def local(self, index, overrides=None):
        node = self.nodes[index]
        translation = list(node.get("translation") or [0, 0, 0])
        scale = list(node.get("scale") or [1, 1, 1])
        rotation = list(node.get("rotation") or [0, 0, 0, 1])
        if overrides and index in overrides:
            rotation = list(overrides[index])
        basis = quat_to_matrix(rotation)
        return basis, translation, scale

    def world(self, index, overrides=None):
        """(3x3 旋转基, 世界位置)"""
        chain = []
        k = index
        while k is not None:
            chain.append(k)
            k = self.parent.get(k)
        rotation = [[1, 0, 0], [0, 1, 0], [0, 0, 1]]
        position = [0.0, 0.0, 0.0]
        for k in reversed(chain):
            basis, translation, scale = self.local(k, overrides)
            scaled = [[basis[i][j] * scale[j] for j in range(3)] for i in range(3)]
            position = [position[i] + sum(rotation[i][j] * translation[j] for j in range(3))
                        for i in range(3)]
            rotation = mat_mul(rotation, scaled)
        return rotation, position

    def semantic_side(self, index):
        """骨骼的语义 X/Z 轴，与 `CharacterAnimation.semantic_frame()` 同一套定义。"""
        rotation, _ = self.world(index)
        along = [rotation[i][1] for i in range(3)]     # 局部 Y = 骨方向
        norm = math.sqrt(sum(v * v for v in along))
        if norm < 1e-9:
            return None
        along = [v / norm for v in along]
        axis = [1.0, 0.0, 0.0]                         # skeleton +X（Q 面朝 +Z）
        dot = sum(axis[i] * along[i] for i in range(3))
        side = [axis[i] - along[i] * dot for i in range(3)]
        length = math.sqrt(sum(v * v for v in side))
        if length < 0.2:
            return None
        side = [v / length for v in side]
        z = [side[1] * along[2] - side[2] * along[1],
             side[2] * along[0] - side[0] * along[2],
             side[0] * along[1] - side[1] * along[0]]
        return side, z

    def posed(self, rotations_by_name):
        """name -> (world basis, world position)：把姿态角作为语义偏移叠加到 rest 上。"""
        overrides = {}
        for name, degrees in rotations_by_name.items():
            index = self.name_to_index.get(name)
            if index is None:
                continue
            frame = self.semantic_side(index)
            rest = list(self.nodes[index].get("rotation") or [0, 0, 0, 1])
            offset = quat_from_euler(*[math.radians(d) for d in degrees])
            if frame is None:
                overrides[index] = quat_mul(rest, offset)
                continue
            side, z = frame
            rotation, _ = self.world(index)
            along = [rotation[i][1] for i in range(3)]
            n = math.sqrt(sum(v * v for v in along))
            along = [v / n for v in along]
            # F：语义基 -> 骨骼局部基
            semantic = [[side[0], along[0], z[0]], [side[1], along[1], z[1]],
                        [side[2], along[2], z[2]]]
            local = [[rotation[j][i] for j in range(3)] for i in range(3)]   # 世界基的转置
            f = mat_mul(local, semantic)
            fq = mat3_to_quat(f)
            inverse = (fq[0], fq[1], fq[2], fq[3])
            # 逆四元数（单位四元数取共轭）
            inverse = (-inverse[0], -inverse[1], -inverse[2], inverse[3])
            overrides[index] = quat_mul(quat_mul(rest, fq), quat_mul(offset, inverse))
        return overrides


def skinned_points(rig, overrides, bone_filter, mesh_name="Q_Body"):
    """只取 `bone_filter` 里的骨骼主导（w>=0.5）的顶点，做线性混合蒙皮。"""
    gltf = rig.gltf
    meshes = [m for m in gltf["meshes"] if m.get("name") == mesh_name]
    if not meshes:
        # 新 Q 是单网格，名字不一定叫 Q_Body；退回到第一个带 skin 的网格。
        meshes = [m for m in gltf["meshes"]
                  if any("JOINTS_0" in p["attributes"] for p in m["primitives"])]
    mesh = meshes[0]
    slots = {slot for slot, name in rig.joint_name.items() if name in bone_filter}
    out = []
    for primitive in mesh["primitives"]:
        attributes = primitive["attributes"]
        if "JOINTS_0" not in attributes:
            continue
        positions = rig.read(attributes["POSITION"])
        joints = rig.read(attributes["JOINTS_0"])
        weights = rig.read(attributes["WEIGHTS_0"])
        for k, (position, joint, weight) in enumerate(zip(positions, joints, weights)):
            dominant = [(slot, w) for slot, w in zip(joint, weight) if w > 0.0]
            if not dominant:
                continue
            # 只留「腿骨主导」的顶点：最大权重落在腿骨上，且确实够大。否则在新 Q
            # 那种 18 万顶点的单网格里，整个身体都会被选进来，腿就看不见了。
            strongest_slot, strongest_weight = max(dominant, key=lambda p: p[1])
            if strongest_slot not in slots or strongest_weight < 0.25:
                continue
            # 再按位置筛一层：只画髋部以下、且在身体两侧的顶点，否则躯干和手会把画面
            # 填满（新 Q 是单网格，腿骨权重会渗到相邻部位）。
            if position[1] > 0.98 or abs(position[0]) < 0.06:
                continue
            total = [0.0, 0.0, 0.0]
            for slot, w in dominant:
                if w <= 0.0 or slot >= len(rig.joints):
                    continue
                node_index = rig.joints[slot]
                rotation, translation = rig.world(node_index, overrides)
                ibm = rig.ibm[slot] if rig.ibm else None
                if ibm:
                    # inverse-bind 是列主序 mat4
                    m = [[ibm[0], ibm[4], ibm[8]], [ibm[1], ibm[5], ibm[9]],
                         [ibm[2], ibm[6], ibm[10]]]
                    offset = [ibm[12], ibm[13], ibm[14]]
                    local = [sum(m[i][j] * position[j] for j in range(3)) + offset[i]
                             for i in range(3)]
                else:
                    local = list(position)
                moved = [sum(rotation[i][j] * local[j] for j in range(3)) + translation[i]
                         for i in range(3)]
                for i in range(3):
                    total[i] += moved[i] * w
            out.append((tuple(position), tuple(total)))
    return out


# ------------------------------------------------------------------ 画图


def draw(panels, path, title):
    from PIL import Image, ImageDraw  # noqa: F401  (import moved below keeps one import)
    from PIL import Image, ImageDraw
    width, height = 1180, 760
    image = Image.new("RGB", (width, height), (250, 250, 248))
    draw_ = ImageDraw.Draw(image)
    columns = len(panels)
    gutter = 20
    panel_w = (width - gutter * (columns + 1)) // columns
    for i, (label, points, color, joints) in enumerate(panels):
        x0 = gutter + i * (panel_w + gutter)
        draw_.rectangle([x0, 60, x0 + panel_w, height - 60], outline=(210, 210, 205))
        draw_.text((x0 + 8, 40), label, fill=(20, 20, 20))
        if not points:
            continue
        # 正视图：x 水平、y 垂直；把腿的包围盒铺满面板
        # points 里每一对是 (原始位置, 蒙皮后位置)；画的是蒙皮后的位置。
        xs = [moved[0] for _, moved in points]
        ys = [moved[1] for _, moved in points]
        lo_x, hi_x = min(xs), max(xs)
        lo_y, hi_y = min(ys), max(ys)
        span_x = max(hi_x - lo_x, 0.02)
        span_y = max(hi_y - lo_y, 0.02)
        scale = min((panel_w - 40) / span_x, (height - 160) / span_y)
        for original, moved in points:
            sx = x0 + panel_w / 2 + (moved[0] - (lo_x + hi_x) / 2) * scale
            sy = height - 60 - (moved[1] - lo_y) * scale
            draw_.ellipse([sx - 2, sy - 2, sx + 2, sy + 2], fill=color)
        # 骨骼线：髋→膝→踝，直接标出「腿往哪边张」
        for chain in (("Thigh_L", "Shin_L", "Foot_L"), ("Thigh_R", "Shin_R", "Foot_R")):
            line = []
            for bone in chain:
                if bone in joints:
                    line.append((x0 + panel_w / 2 + (joints[bone][0] - (lo_x + hi_x) / 2) * scale,
                                 height - 60 - (joints[bone][1] - lo_y) * scale))
            for a, b in zip(line, line[1:]):
                draw_.line([a, b], fill=(200, 40, 40), width=2)
    draw_.text((20, 14), title, fill=(0, 0, 0))
    image.save(path)


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__.split("\n\n")[0])
    parser.add_argument("--out", default="/tmp/q_legs.png")
    args = parser.parse_args(argv)

    gltf, binary = read_glb(MODEL)
    rig = Rig(gltf, binary)

    # 修复前：posture 的 ±2.5°。resolve_rig() 把 .L 换到 Thigh_R 上，所以这对符号
    # 是对称的 —— 但它们对称地把两踝从 rest 的 0.340 m 撑到 0.414 m，站姿成了 A 字，
    # 走路整个过程也都带着这个外张。
    before = {"Thigh_L": (0, 0, 2.5), "Thigh_R": (0, 0, -2.5)}
    # 修复后：去掉这 2.5°，腿回到 rest 的方向（两踝 0.340 m）。
    after = {"Thigh_L": (0, 0, 0.0), "Thigh_R": (0, 0, 0.0)}
    # 第三列：完全归零，作为「垂直」基准
    zero = {"Thigh_L": (0, 0, 0), "Thigh_R": (0, 0, 0)}

    panels = []
    for label, posture in (("before  (posture ±2.5)", before),
                           ("after   (posture 0)", after),
                           ("neutral (0)", zero)):
        overrides = rig.posed(posture)
        points = skinned_points(rig, overrides, set(LEG_BONES))
        joints = {b: rig.world(rig.name_to_index[b], overrides)[1]
                  for b in ("Thigh_L", "Shin_L", "Foot_L", "Thigh_R", "Shin_R", "Foot_R")}
        panels.append((label, points, (30, 90, 190), joints))

    draw(panels, args.out, "Q legs, skinned by the engine's own math (front view)")

    # 数值摘要。注意 posture 里的 `.L` 在引擎里落到 Thigh_R 骨（resolve_rig 按 rest
    # 位置交换左右），所以这里也按那个映射算，否则数字与游戏里看到的不是一回事。
    print("== 腿的数值（引擎映射：posture['thigh.L'] → Thigh_R 骨）==")
    for label, posture in (("before", before), ("after", after), ("neutral", zero)):
        overrides = rig.posed({"Thigh_R": posture["Thigh_L"], "Thigh_L": posture["Thigh_R"]})
        left_hip = rig.world(rig.name_to_index["Thigh_L"], overrides)[1][0]
        left_ankle = rig.world(rig.name_to_index["Foot_L"], overrides)[1][0]
        right_hip = rig.world(rig.name_to_index["Thigh_R"], overrides)[1][0]
        right_ankle = rig.world(rig.name_to_index["Foot_R"], overrides)[1][0]
        spread = left_ankle - right_ankle
        sym = (left_ankle - left_hip) - (right_hip - right_ankle)
        print(f"  {label:<8} 左踝相对髋={left_ankle - left_hip:+.4f}  "
              f"右踝相对髋={right_hip - right_ankle:+.4f}  "
              f"两踝间距={spread:.4f} m  对称差={sym:+.4f} m  "
              f"{'对称' if abs(sym) < 0.006 else '不对称'}")
    print(f"\n图已写到 {args.out}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
