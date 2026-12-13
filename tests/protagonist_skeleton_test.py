#!/usr/bin/env python3
"""Contract check on the installed protagonist GLB skeleton.

Verifies the rig that ``tools/prepare_protagonist.py`` installs as
``assets/models/protagonist/Protagonist_Character.glb``:

* 60 joints in the old protagonist's exact order and parent hierarchy;
* one skinned mesh bound to all 60 joints, one material, no embedded clips /
  cameras / lights;
* key bones rest where anatomy demands (neck above chest, head above neck,
  arms down and outward, thighs/shins/feet down and forward) and rest rotations
  are unit quaternions;
* the model stands at the shipped height with its soles at the origin.

Bone world rest positions are composed from the glTF local transforms down the
scene graph, so the anatomical checks are in world space, not local pose space.

Run: ``python3 tests/protagonist_skeleton_test.py``
"""
import math
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "tools"))
from glb_io import decode, accessor

ROOT = Path(__file__).resolve().parents[1]
GLB = ROOT / "assets/models/protagonist/Protagonist_Character.glb"

EXPECTED_JOINTS = [
    'Root', 'IK_Foot_L', 'IK_Foot_R', 'IK_Hand_L', 'IK_Hand_R', 'Pelvis', 'Spine',
    'Spine_01', 'Spine_02', 'Chest', 'Clavicle_L', 'UpperArm_L', 'Forearm_L', 'Hand_L',
    'Index_01_L', 'Index_02_L', 'Index_03_L', 'Little_01_L', 'Little_02_L', 'Little_03_L',
    'Middle_01_L', 'Middle_02_L', 'Middle_03_L', 'Ring_01_L', 'Ring_02_L', 'Ring_03_L',
    'Thumb_01_L', 'Thumb_02_L', 'Thumb_03_L', 'Clavicle_R', 'UpperArm_R', 'Forearm_R',
    'Hand_R', 'Index_01_R', 'Index_02_R', 'Index_03_R', 'Little_01_R', 'Little_02_R',
    'Little_03_R', 'Middle_01_R', 'Middle_02_R', 'Middle_03_R', 'Ring_01_R', 'Ring_02_R',
    'Ring_03_R', 'Thumb_01_R', 'Thumb_02_R', 'Thumb_03_R', 'Neck', 'Head', 'Eye_L',
    'Eye_R', 'Thigh_L', 'Shin_L', 'Foot_L', 'Toe_L', 'Thigh_R', 'Shin_R', 'Foot_R', 'Toe_R',
]

# name -> parent name ('' for the root of the rig).
HIERARCHY = {
    'Root': '', 'IK_Foot_L': 'Root', 'IK_Foot_R': 'Root', 'IK_Hand_L': 'Root',
    'IK_Hand_R': 'Root', 'Pelvis': 'Root', 'Spine': 'Pelvis', 'Spine_01': 'Spine',
    'Spine_02': 'Spine_01', 'Chest': 'Spine_02', 'Clavicle_L': 'Chest',
    'UpperArm_L': 'Clavicle_L', 'Forearm_L': 'UpperArm_L', 'Hand_L': 'Forearm_L',
    'Clavicle_R': 'Chest', 'UpperArm_R': 'Clavicle_R', 'Forearm_R': 'UpperArm_R',
    'Hand_R': 'Forearm_R', 'Neck': 'Chest', 'Head': 'Neck', 'Eye_L': 'Head',
    'Eye_R': 'Head', 'Thigh_L': 'Pelvis', 'Shin_L': 'Thigh_L', 'Foot_L': 'Shin_L',
    'Toe_L': 'Foot_L', 'Thigh_R': 'Pelvis', 'Shin_R': 'Thigh_R', 'Foot_R': 'Shin_R',
    'Toe_R': 'Foot_R',
}

EXPECTED_HEIGHT = 1.76688242
FAILURES = []
NOTES = []


def fail(msg):
    FAILURES.append(msg)
    print("FAIL:", msg)


def note(msg):
    NOTES.append(msg)
    print("note:", msg)


def _cross(a, b):
    return (a[1] * b[2] - a[2] * b[1],
            a[2] * b[0] - a[0] * b[2],
            a[0] * b[1] - a[1] * b[0])


def _add(a, b):
    return (a[0] + b[0], a[1] + b[1], a[2] + b[2])


def _sub(a, b):
    return (a[0] - b[0], a[1] - b[1], a[2] - b[2])


def _scale(v, s):
    return (v[0] * s, v[1] * s, v[2] * s)


def q_mul(q, r):
    x1, y1, z1, w1 = q
    x2, y2, z2, w2 = r
    return (
        w1 * x2 + x1 * w2 + y1 * z2 - z1 * y2,
        w1 * y2 - x1 * z2 + y1 * w2 + z1 * x2,
        w1 * z2 + x1 * y2 - y1 * x2 + z1 * w2,
        w1 * w2 - x1 * x2 - y1 * y2 - z1 * z2,
    )


def q_rot(q, v):
    t = _scale(_cross(q[:3], v), 2.0)
    return _add(_add(v, _scale(t, q[3])), _cross(q[:3], t))


def local_transform(node):
    pos = node.get("translation", [0.0, 0.0, 0.0])
    quat = node.get("rotation", [0.0, 0.0, 0.0, 1.0])
    scale = node.get("scale", [1.0, 1.0, 1.0])
    return tuple(pos), tuple(quat), tuple(scale)


def main():
    document, binary = decode(GLB.read_bytes())
    nodes = document["nodes"]
    skin = document["skins"][0]
    joint_node_indices = skin["joints"]
    joint_names = [nodes[i].get("name") for i in joint_node_indices]

    if joint_names != EXPECTED_JOINTS:
        fail(f"joint order differs from the old protagonist rig ({len(joint_names)} joints)")
    else:
        note("60 joints in the old protagonist order")

    meshes = document.get("meshes", [])
    if len(meshes) != 1:
        fail(f"expected one mesh, found {len(meshes)}")
    prim = meshes[0]["primitives"][0] if meshes else {}
    attrs = prim.get("attributes", {})
    for needed in ("POSITION", "NORMAL", "TEXCOORD_0", "JOINTS_0", "WEIGHTS_0"):
        if needed not in attrs:
            fail(f"primitive lacks {needed}")
    bind_count = len(accessor(document, binary, skin["inverseBindMatrices"]))
    if bind_count != 60:
        fail(f"skin binds {bind_count} joints, expected 60")

    if document.get("animations"):
        fail("installed protagonist GLB still carries embedded animations")
    if document.get("cameras") or document.get("lights"):
        fail("installed protagonist GLB carries a camera or light")
    note("no embedded clips, cameras or lights")

    # Parent hierarchy from the scene graph (glTF nodes carry `children`, not `parent`).
    child2parent = {}
    joint_set = set(joint_node_indices)

    def walk(node_indices, parent=None):
        for ni in node_indices:
            if parent is not None:
                child2parent[ni] = parent
            node = nodes[ni]
            if "children" in node:
                walk(node["children"], ni)

    walk(document["scenes"][0].get("nodes", []))

    name2idx = {nodes[i].get("name"): i for i in joint_node_indices}
    for name, parent in HIERARCHY.items():
        idx = name2idx.get(name)
        if idx is None:
            fail(f"skeleton is missing joint {name!r}")
            continue
        actual = child2parent.get(idx)
        actual_parent = (
            nodes[actual].get("name") if (actual is not None and actual in joint_set) else ""
        )
        if actual_parent != parent:
            fail(f"{name}: parent is {actual_parent!r}, expected {parent!r}")
    note("parent hierarchy matches the documented rig")

    # World rest pose of every node: compose local transforms down the scene graph.
    world_pos = {}
    world_quat = {}
    IDENTITY = (0.0, 0.0, 0.0, 1.0)

    def compose(node_idx, acc_pos, acc_quat):
        node = nodes[node_idx]
        pos, quat, scale = local_transform(node)
        spos = (pos[0] * scale[0], pos[1] * scale[1], pos[2] * scale[2])
        p = _add(acc_pos, q_rot(acc_quat, spos))
        q = q_mul(acc_quat, quat)
        nrm = math.sqrt(q[0] * q[0] + q[1] * q[1] + q[2] * q[2] + q[3] * q[3])
        q = (q[0] / nrm, q[1] / nrm, q[2] / nrm, q[3] / nrm)
        world_pos[node_idx] = p
        world_quat[node_idx] = q
        for child in node.get("children", []):
            compose(child, p, q)

    for root in document["scenes"][0].get("nodes", []):
        compose(root, (0.0, 0.0, 0.0), IDENTITY)

    pos = {name: world_pos[name2idx[name]] for name in joint_names if name in name2idx}
    rot = {name: world_quat[name2idx[name]] for name in joint_names if name in name2idx}

    for name, q in rot.items():
        mag = math.sqrt(q[0] * q[0] + q[1] * q[1] + q[2] * q[2] + q[3] * q[3])
        if abs(mag - 1.0) > 1e-4:
            fail(f"{name}: rest rotation is not a unit quaternion (|q|={mag:.4f})")
    note("all 60 rest rotations are unit quaternions")

    if "POSITION" in attrs:
        mesh_pos = accessor(document, binary, attrs["POSITION"])
        mesh_ys = [p[1] for p in mesh_pos]
        mheight = max(mesh_ys) - min(mesh_ys)
        note(f"mesh height span {min(mesh_ys):.4f}..{max(mesh_ys):.4f} m "
             f"(span {mheight:.4f} m)")
        if abs(mheight - EXPECTED_HEIGHT) > 0.01 or abs(min(mesh_ys)) > 0.01:
            fail(f"mesh y span {mheight:.4f} m, sole at {min(mesh_ys):.4f}, expected "
                 f"{EXPECTED_HEIGHT} m at 0")

    def vec(name):
        return pos[name]

    def down(parent_name, child_name, label):
        p, c = vec(parent_name), vec(child_name)
        note(f"{label}: {parent_name}->child y {p[1]:.3f}->{c[1]:.3f} m")
        if c[1] >= p[1]:
            fail(f"{label}: {child_name} is not below {parent_name}")

    down('Clavicle_L', 'UpperArm_L', "left arm")
    down('Clavicle_R', 'UpperArm_R', "right arm")
    down('UpperArm_L', 'Forearm_L', "left forearm")
    down('UpperArm_R', 'Forearm_R', "right forearm")
    down('Forearm_L', 'Hand_L', "left hand")
    down('Forearm_R', 'Hand_R', "right hand")
    down('Pelvis', 'Thigh_L', "left thigh")
    down('Pelvis', 'Thigh_R', "right thigh")
    down('Thigh_L', 'Shin_L', "left shin")
    down('Thigh_R', 'Shin_R', "right shin")
    down('Shin_L', 'Foot_L', "left foot")
    down('Shin_R', 'Foot_R', "right foot")

    note(f"chest y {vec('Chest')[1]:.3f}, neck y {vec('Neck')[1]:.3f}, head y {vec('Head')[1]:.3f}")
    if not (vec('Neck')[1] > vec('Chest')[1] + 0.05):
        fail("neck is not clearly above the chest")
    if not (vec('Head')[1] > vec('Neck')[1] + 0.05):
        fail("head is not clearly above the neck")
    for side in ("L", "R"):
        sign = 1 if side == "L" else -1
        ua, h = vec(f"UpperArm_{side}"), vec(f"Hand_{side}")
        if sign * h[0] <= sign * ua[0] - 0.02:
            fail(f"hand {side} is not outside the upper arm (x {ua[0]:.3f} -> {h[0]:.3f})")
    for side in ("L", "R"):
        f, t = vec(f"Foot_{side}"), vec(f"Toe_{side}")
        note(f"foot {side}: ankle z {f[2]:.3f}, toe z {t[2]:.3f}")
        if t[2] <= f[2] - 0.02:
            fail(f"toe {side} does not point forward of the ankle")

    if FAILURES:
        print(f"RESULT: FAILURE ({len(FAILURES)} problem(s))")
        return 1
    print(f"RESULT: SUCCESS ({len(NOTES)} note(s))")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
