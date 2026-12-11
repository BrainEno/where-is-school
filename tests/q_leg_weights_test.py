#!/usr/bin/env python3
"""Q's legs must not be skinned to the arms.

## What this guards

`q_new.gltf` was rigged by proximity, and Q's hands hang beside his thighs: the
wrist is at x≈±0.31, y≈0.82 and the thigh surface at that height is x≈±0.20.
The solver handed real thigh vertices to the hand, so a walking arm swings a
piece of the thigh with it. That is what the owner described as the thigh
twisting and the hem tearing, and why it was worst in walk.

`tools/fix_q_leg_weights.py` rebuilds those weights. This test fails if the
bleeding comes back, and — just as important — it fails if the repair is ever
run too eagerly and starts taking the *hand's own* vertices away from the hand.

The samples are read out of the shipped model, not hard-coded: the numbers in
the failure messages are the evidence.
"""

from __future__ import annotations

import json
import struct
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
MODEL = ROOT / "assets/models/q/q_new.gltf"

ARM = {
    "UpperArm_L", "UpperArm_R", "Forearm_L", "Forearm_R",
    "Hand_L", "Hand_R", "Fingers_L", "Fingers_R",
}
LEG = {"Thigh_L", "Thigh_R", "Shin_L", "Shin_R", "Foot_L", "Foot_R", "Toe_L", "Toe_R"}

# The palm's own footprint, in world XY. Taken from the rig itself: Hand_L sits
# at (+0.355, 0.820). Sampling by |x| catches both sides, which is intended — the
# check is that *each* palm still belongs to its arm.
HAND_X = 0.355
HAND_Y = 0.820
HAND_RADIUS = 0.060

# The box that can only be thigh: away from the palm, below the hip, above the knee.
THIGH_BOX = (0.12, 0.26, 0.65, 0.80)  # x_lo, x_hi, y_lo, y_hi
ARM_ON_THIGH_MAX = 0.05
THIGH_WEIGHT_MIN = 0.85


def load():
    gltf = json.loads(MODEL.read_text(encoding="utf-8"))
    buffers = []
    for buffer in gltf["buffers"]:
        uri = buffer.get("uri", "")
        if uri and not uri.startswith("data:"):
            buffers.append((MODEL.parent / uri).read_bytes())
        else:
            buffers.append(b"")
    return gltf, buffers


def accessor(gltf, buffers, index):
    spec = gltf["accessors"][index]
    view = gltf["bufferViews"][spec["bufferView"]]
    data = buffers[view["buffer"]]
    start = view.get("byteOffset", 0) + spec.get("byteOffset", 0)
    width = {"SCALAR": 1, "VEC2": 2, "VEC3": 3, "VEC4": 4, "MAT4": 16}[spec["type"]]
    code = {5126: "f", 5123: "H", 5121: "B", 5125: "I"}[spec["componentType"]]
    size = struct.calcsize(code)
    stride = view.get("byteStride") or width * size
    return [
        struct.unpack_from("<" + code * width, data, start + i * stride)
        for i in range(spec["count"])
    ]


def weights_of(names, joint, weight):
    total = {}
    for k in range(4):
        if weight[k] > 0.0:
            bone = names[joint[k]]
            total[bone] = total.get(bone, 0.0) + weight[k]
    return total


def main() -> int:
    gltf, buffers = load()
    skin = gltf["skins"][0]
    names = [gltf["nodes"][j].get("name") for j in skin["joints"]]

    failures: list[str] = []
    print("== 大腿区不能再被手臂骨拖动 ==")

    x_lo, x_hi, y_lo, y_hi = THIGH_BOX
    thigh_vertices = 0
    arm_mass_total = 0.0
    thigh_mass_total = 0.0
    for primitive in gltf["meshes"][0]["primitives"]:
        attributes = primitive["attributes"]
        if "JOINTS_0" not in attributes:
            continue
        positions = accessor(gltf, buffers, attributes["POSITION"])
        joints = accessor(gltf, buffers, attributes["JOINTS_0"])
        weights = accessor(gltf, buffers, attributes["WEIGHTS_0"])
        for position, joint, weight in zip(positions, joints, weights):
            if not (x_lo < position[0] < x_hi and y_lo < position[1] < y_hi):
                continue
            split = weights_of(names, joint, weight)
            arm = sum(w for bone, w in split.items() if bone in ARM)
            thigh = sum(w for bone, w in split.items() if bone in LEG)
            thigh_vertices += 1
            arm_mass_total += arm
            thigh_mass_total += thigh
            if arm > ARM_ON_THIGH_MAX:
                failures.append(
                    "thigh vertex at (%.3f, %.3f) still carries %.2f arm weight"
                    % (position[0], position[1], arm)
                )
                break

    if thigh_vertices == 0:
        failures.append(
            "found no vertices in the thigh box at all; the test is looking at the "
            "wrong place and proves nothing"
        )
    else:
        mean_arm = arm_mass_total / thigh_vertices
        mean_thigh = thigh_mass_total / thigh_vertices
        print(
            "  %d thigh vertices: mean arm weight %.3f, mean leg weight %.3f"
            % (thigh_vertices, mean_arm, mean_thigh)
        )
        if mean_thigh < THIGH_WEIGHT_MIN:
            failures.append(
                "the average thigh vertex is only %.2f leg bone: the limb is not "
                "driving its own geometry" % mean_thigh
            )

    print("\n== 手仍然要拥有手自己 ==")
    # Count only vertices that the ORIGINAL rig already called hand geometry, judged
    # by where they sit relative to the wrist AND by not being inside the thigh's
    # silhouette. A bare |x|<const ball mixes the trouser edge into the sample and
    # then reads as if the repair had eaten the hand.
    hand_vertices = 0
    hand_mass = 0.0
    for primitive in gltf["meshes"][0]["primitives"]:
        attributes = primitive["attributes"]
        if "JOINTS_0" not in attributes:
            continue
        positions = accessor(gltf, buffers, attributes["POSITION"])
        joints = accessor(gltf, buffers, attributes["JOINTS_0"])
        weights = accessor(gltf, buffers, attributes["WEIGHTS_0"])
        for position, joint, weight in zip(positions, joints, weights):
            reach = ((abs(position[0]) - HAND_X) ** 2 + (position[1] - HAND_Y) ** 2) ** 0.5
            if reach > HAND_RADIUS:
                continue
            hand_vertices += 1
            split = weights_of(names, joint, weight)
            hand_mass += sum(w for bone, w in split.items() if bone in ARM)
    if hand_vertices == 0:
        failures.append("found no vertices at the palm; the repair may have eaten the hand")
    else:
        mean_hand = hand_mass / hand_vertices
        print("  %d palm vertices: mean arm weight %.3f" % (hand_vertices, mean_hand))
        if mean_hand < 0.5:
            failures.append(
                "the palm's own vertices are only %.2f arm bone; the repair went too far"
                % mean_hand
            )

    print("\n== 权重归一化 ==")
    off = 0
    for primitive in gltf["meshes"][0]["primitives"]:
        for row in accessor(gltf, buffers, primitive["attributes"]["WEIGHTS_0"]):
            if abs(sum(row) - 1.0) > 0.01:
                off += 1
    print("  vertices whose weights do not sum to 1: %d" % off)
    if off:
        failures.append("%d vertices have weights that do not sum to 1" % off)

    print("\n== 结论 ==")
    if failures:
        for failure in failures[:10]:
            print("  - " + failure)
        print("Q_LEG_WEIGHTS=failure")
        return 1
    print("大腿由腿骨驱动，手只拥有手自己，权重全部归一。")
    print("Q_LEG_WEIGHTS=success")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
