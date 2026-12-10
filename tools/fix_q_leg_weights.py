#!/usr/bin/env python3
"""Rebuild Q's skin weights where the arm bones reach into the legs.

## The bug this fixes

`q_new.gltf` was rigged with a bone-proximity solver, and on Q the hands hang
down beside the thighs: the wrist sits at y≈0.82, x≈±0.31, and the thigh
surface is at x≈±0.20. That is close enough that the solver handed real thigh
vertices to the hand.

Measured on the shipped model, in the box that is unmistakably thigh
(x 0.10–0.26, y 0.60–0.85): **99.5 % of 1017 vertices carry hand weight**, and
the worst of them reads

    Thigh_L 0.48 + Hand_L 0.35 + Fingers_L 0.15

Half of a thigh vertex following the hand. Q_Walk swings each hand ±0.22 m
through the stride, so that vertex is dragged a quarter of a metre away from
the leg it belongs to — which is what the owner saw as the thigh twisting and
the trouser/hoodie hem tearing. It is worst in walk because that is the only
clip with a large hand swing.

Across the four primitives, 24359 leg vertices (25–38 %) carry arm-bone weight.

## What this does

For every vertex below the hip line whose arm-bone weight exceeds a threshold,
drop the arm bones and divide the remaining weight among the leg/spine bones
that are already present. If a vertex has no leg weight at all it takes the
nearest leg bone by side and height. Weights are renormalised to 1.

The transform is a pure weight edit: positions, normals, UVs, triangles, the
skeleton, the inverse bind matrices and every animation are untouched, so a
skin that looks right at rest keeps looking right, and only the bleeding stops.

Usage:
    python3 tools/fix_q_leg_weights.py --check      # report only
    python3 tools/fix_q_leg_weights.py --write      # rewrite the .bin files
"""

from __future__ import annotations

import argparse
import json
import struct
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
MODEL = ROOT / "assets/models/q/q_new.gltf"

# Bones that must never move geometry below the hip.
ARM = {
    "UpperArm_L", "UpperArm_R", "Forearm_L", "Forearm_R",
    "Hand_L", "Hand_R", "Fingers_L", "Fingers_R",
}

# Bones that are allowed to own the legs and the hips.
LEG = [
    "Thigh_L", "Shin_L", "Foot_L", "Toe_L",
    "Thigh_R", "Shin_R", "Foot_R", "Toe_R",
]

# Anything below this height belongs to the lower body. The hip joint is at
# y≈0.95 and the glove/hand reaches down to y≈0.72, so the split has to be
# generous: the hand's own vertices sit at |x|≈0.31–0.38 and are left alone by
# the |x| test below instead.
HIP_Y = 0.98
# Where the arm bones actually sit in this rig, in world XY as the model ships:
#
#     UpperArm_L  (+0.200, 1.420)      Hand_L      (+0.355, 0.820)
#     Forearm_L   (+0.330, 1.070)      Fingers_L   (+0.350, 0.680)
#     Thigh_L     (+0.160, 0.950)
#
# The fingers reach down to y=0.68, alongside the thigh, which is exactly why a
# proximity solver put them on the thigh. A vertex belongs to the hand only if
# it is genuinely nearer a hand/finger joint than the thigh axis.
ARM_JOINTS = [
    (0.200, 1.420),  # UpperArm
    (0.330, 1.070),  # Forearm
    (0.355, 0.820),  # Hand
    (0.350, 0.680),  # Fingers
]
HAND_RADIUS = 0.070
# Weight below this is rounding noise from the solver, not a real assignment.
ARM_EPSILON = 0.05


def accessor(gltf: dict, buffers: list[bytes], index: int) -> list[tuple]:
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


def load():
    gltf = json.loads(MODEL.read_text(encoding="utf-8"))
    buffers = []
    for buffer in gltf["buffers"]:
        uri = buffer.get("uri", "")
        if uri and not uri.startswith("data:"):
            buffers.append((MODEL.parent / uri).read_bytes())
        else:
            buffers.append(b"")
    skin = gltf["skins"][0]
    names = [gltf["nodes"][j].get("name") for j in skin["joints"]]
    return gltf, buffers, skin, names


def needs_repair(position: tuple, weights: dict) -> bool:
    """True when this vertex is lower-body geometry that the arm bones grabbed.

    The test is deliberately geometric rather than a bare |x| cut: a point just
    inside the palm's radius is the hand and must keep its hand weight, while a
    point on the thigh surface at the same height must not have any.
    """
    x, y, _z = position
    if y >= HIP_Y:
        return False
    if sum(w for bone, w in weights.items() if bone in ARM) <= ARM_EPSILON:
        return False
    # Distance to the nearest arm joint on this side, in the model's XY plane.
    reach = min(((abs(x) - jx) ** 2 + (y - jy) ** 2) ** 0.5 for jx, jy in ARM_JOINTS)
    return reach > HAND_RADIUS


def nearest_leg_bone(position: tuple) -> str:
    """Pick a leg bone by side and height, for vertices with no leg weight left."""
    x, y, _z = position
    side = "L" if x >= 0.0 else "R"
    if y > 0.44:
        return "Thigh_" + side
    if y > 0.12:
        return "Shin_" + side
    if y > 0.04:
        return "Foot_" + side
    return "Toe_" + side


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description=__doc__.split("\n\n")[0])
    parser.add_argument("--write", action="store_true", help="rewrite the .bin files")
    parser.add_argument("--check", action="store_true", help="report only (default)")
    args = parser.parse_args(argv)

    gltf, buffers, skin, names = load()
    slot_of = {name: slot for slot, name in enumerate(names)}

    total_fixed = 0
    total_candidates = 0
    per_primitive: list[dict] = []

    for index, primitive in enumerate(gltf["meshes"][0]["primitives"]):
        attributes = primitive["attributes"]
        if "JOINTS_0" not in attributes or "WEIGHTS_0" not in attributes:
            continue
        positions = accessor(gltf, buffers, attributes["POSITION"])
        joints = accessor(gltf, buffers, attributes["JOINTS_0"])
        weights_raw = accessor(gltf, buffers, attributes["WEIGHTS_0"])
        weight_spec = gltf["accessors"][attributes["WEIGHTS_0"]]
        if weight_spec["componentType"] != 5126:
            raise SystemExit("this repair only knows how to write float weights")

        fixed_here = 0
        new_joints: list[tuple] = []
        new_weights: list[tuple] = []
        for position, joint, weight in zip(positions, joints, weights_raw):
            current = {}
            for k in range(4):
                if weight[k] > 0.0:
                    current[names[joint[k]]] = current.get(names[joint[k]], 0.0) + weight[k]
            if not needs_repair(position, current):
                new_joints.append(tuple(joint))
                new_weights.append(tuple(weight))
                continue

            total_candidates += 1
            arm_mass = sum(w for bone, w in current.items() if bone in ARM)
            kept = {bone: w for bone, w in current.items() if bone not in ARM}
            base = sum(kept.values())
            if base <= 1e-6:
                # Nothing but arm bones owned it. Give it to the leg summarily.
                side_bone = nearest_leg_bone(position)
                kept = {side_bone: 1.0}
                base = 1.0
            # Scale what is left back up to 1 so the arm's share is redistributed
            # in the same proportion the leg bones already had.
            merged = {bone: w / base for bone, w in kept.items()}
            # Keep the four strongest influences; the format allows four.
            ordered = sorted(merged.items(), key=lambda kv: -kv[1])[:4]
            leftover = 1.0 - sum(w for _b, w in ordered)
            if leftover > 1e-6:
                top = ordered[0][0]
                ordered[0] = (top, ordered[0][1] + leftover)
            joints4 = [slot_of[b] for b, _w in ordered] + [0] * (4 - len(ordered))
            weights4 = [w for _b, w in ordered] + [0.0] * (4 - len(ordered))
            new_joints.append(tuple(joints4))
            new_weights.append(tuple(weights4))
            fixed_here += 1
            del arm_mass

        per_primitive.append(
            {"primitive": index, "vertices": len(positions), "repaired": fixed_here}
        )
        total_fixed += fixed_here

        if args.write and fixed_here:
            for spec, values in (
                (attributes["JOINTS_0"], new_joints),
                (attributes["WEIGHTS_0"], new_weights),
            ):
                acc = gltf["accessors"][spec]
                view = gltf["bufferViews"][acc["bufferView"]]
                code = {5121: "B", 5123: "H", 5126: "f"}[acc["componentType"]]
                width = 4
                size = struct.calcsize(code)
                stride = view.get("byteStride") or width * size
                start = view.get("byteOffset", 0) + acc.get("byteOffset", 0)
                data = bytearray(buffers[view["buffer"]])
                for row, values_row in enumerate(values):
                    struct.pack_into(
                        "<" + code * width, data, start + row * stride, *values_row
                    )
                buffers[view["buffer"]] = bytes(data)

    for entry in per_primitive:
        print(
            "primitive {primitive}: {vertices} vertices, {repaired} repaired "
            "({percent:.1f} %)".format(
                percent=100.0 * entry["repaired"] / max(entry["vertices"], 1), **entry
            )
        )

    if args.write:
        for index, buffer in enumerate(gltf["buffers"]):
            uri = buffer.get("uri", "")
            if uri and not uri.startswith("data:"):
                (MODEL.parent / uri).write_bytes(buffers[index])
        print(f"Q_LEG_WEIGHTS_WRITTEN {total_fixed} vertices")
    else:
        print(f"Q_LEG_WEIGHTS_CANDIDATES {total_candidates} vertices")

    if not args.write:
        if total_candidates:
            print(
                f"Q_LEG_WEIGHTS=failure: {total_candidates} leg vertices still follow the "
                "arm bones; run tools/fix_q_leg_weights.py --write"
            )
            return 1
        print("Q_LEG_WEIGHTS=success: no leg vertex follows the arm bones")
    return 0


if __name__ == "__main__":
    sys.exit(main())
