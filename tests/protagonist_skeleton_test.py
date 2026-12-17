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
* the model stands at the shipped height with its soles at the origin;
* the skin-weight field keeps the shipped blend-band quality: soup-vertex
  count, hard chain-boundary edge count, and a synthetic ladder-grip stress
  probe (both arms raised 115 deg with 55 deg of extra elbow bend) may not
  tear worse than the shipped field. This pins the field the installed GLB
  ships with, so a re-export that regresses the armpit/jacket seam fails
  here before it fails in the engine; the engine capture remains the visual
  acceptance (this file is numbers, not a screenshot).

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

# --- skin-weight field contract --------------------------------------------
#
# The P0 ladder-descent deformation round measured the shipped field: the blend
# band between anatomical chains (torso / arm / leg) is one mesh edge wide in
# places (armpit ring y 1.11-1.16, jacket hem), and when the ladder grip raises
# an arm ~115 deg the triangles spanning that band stretch up to ~35x, which is
# the visible jacket/sleeve rip in the engine. The gates below pin the shipped
# field so a future re-export may not regress it; the actual repair belongs to
# the Blender pipeline (tools/protagonist_rig_blender.py), not to this file.

# skin-row indices per anatomical chain (fingers and IK leaves ride the hand).
FIELD_CHAINS = {
    "torso": ["Root", "Pelvis", "Spine", "Spine_01", "Spine_02", "Chest", "Neck",
              "Head", "Eye_L", "Eye_R"],
    "arm_L": ["Clavicle_L", "UpperArm_L", "Forearm_L", "Hand_L"] + [
        f"{finger}_{knuckle}_L" for finger in ("Index", "Middle", "Ring", "Little", "Thumb")
        for knuckle in ("01", "02", "03")] + ["IK_Hand_L"],
    "arm_R": ["Clavicle_R", "UpperArm_R", "Forearm_R", "Hand_R"] + [
        f"{finger}_{knuckle}_R" for finger in ("Index", "Middle", "Ring", "Little", "Thumb")
        for knuckle in ("01", "02", "03")] + ["IK_Hand_R"],
    "leg_L": ["Thigh_L", "Shin_L", "Foot_L", "Toe_L", "IK_Foot_L"],
    "leg_R": ["Thigh_R", "Shin_R", "Foot_R", "Toe_R", "IK_Foot_R"],
}
CHAIN_ORDER = ["torso", "arm_L", "arm_R", "leg_L", "leg_R"]

## Shipped-field baselines (measured on the installed GLB this round). A
## re-export that lands worse than these fails the tree; improvements pass and
## the owner can tighten the pins afterwards.
SOUP_VERTEX_BASELINE = 348          # vertices whose dominant chain share < 0.55
HARD_BOUNDARY_BASELINE = 100        # edges whose endpoint share vectors differ by L1 > 0.9

## The synthetic grip stress probe: the ladder grip's own magnitudes.
GRIP_RAISE_DEG = 115.0              # both upper arms forward/up about world X
GRIP_BEND_DEG = 55.0                # extra elbow bend, same sense
GRIP_WORST_MM_BASELINE = 398.0      # worst edge-length change in the probe
GRIP_TEAR_COUNT_BASELINE = 831      # probe edges stretched > 30 mm
GRIP_RATIO_BASELINE = 27.0          # worst edge-length ratio in the probe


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


def quat_to_basis(q):
    x, y, z, w = q
    return (
        (1.0 - 2.0 * (y * y + z * z), 2.0 * (x * y - z * w), 2.0 * (x * z + y * w)),
        (2.0 * (x * y + z * w), 1.0 - 2.0 * (x * x + z * z), 2.0 * (y * z - x * w)),
        (2.0 * (x * z - y * w), 2.0 * (y * z + x * w), 1.0 - 2.0 * (x * x + y * y)),
    )


def axis_angle_quat(axis, degrees):
    angle = math.radians(degrees) * 0.5
    s = math.sin(angle)
    n = math.sqrt(axis[0] ** 2 + axis[1] ** 2 + axis[2] ** 2)
    return (axis[0] / n * s, axis[1] / n * s, axis[2] / n * s, math.cos(angle))


def basis_mul(a, b):
    return tuple(
        tuple(sum(a[i][k] * b[k][j] for k in range(3)) for j in range(3))
        for i in range(3)
    )


def basis_vec(m, v):
    return tuple(sum(m[i][k] * v[k] for k in range(3)) for i in range(3))


def skin_field_checks(document, binary, skin, name2idx, world_pos, world_quat, attrs):
    """Weight-field band metrics + the synthetic ladder-grip stress probe."""
    positions = accessor(document, binary, attrs["POSITION"])
    joints_rows = accessor(document, binary, attrs["JOINTS_0"])
    weights_rows = accessor(document, binary, attrs["WEIGHTS_0"])
    primitive = document["meshes"][0]["primitives"][0]
    index_rows = accessor(document, binary, primitive["indices"])
    indices = [row[0] for row in index_rows]
    count = len(positions)

    # JOINTS_0 indexes the skin's joint array; glb_io returns u8-normalised
    # weights as raw 0..255 bytes, so renormalise by the row sum.
    row_names = [document["nodes"][i].get("name") for i in skin["joints"]]

    # anatomical chain of every joint
    chain_of = {}
    for ci, cname in enumerate(CHAIN_ORDER):
        for member in FIELD_CHAINS[cname]:
            chain_of[member] = ci

    # per-vertex share of each chain, from the shipped influences
    shares = [[0.0] * len(CHAIN_ORDER) for _ in range(count)]
    top_share = [0.0] * count
    for v in range(count):
        row_j = joints_rows[v]
        row_w = weights_rows[v]
        total = sum(row_w)
        if total <= 0.0:
            continue
        for k in range(4):
            jname = row_names[row_j[k]] if row_j[k] < len(row_names) else None
            ci = chain_of.get(jname)
            if ci is not None and row_w[k] > 0.0:
                shares[v][ci] += row_w[k] / total
        top_share[v] = max(shares[v])

    soup = sum(1 for t in top_share if t < 0.55)
    note(f"skin field: {soup} soup vertices (dominant chain share < 0.55, shipped {SOUP_VERTEX_BASELINE})")
    if soup > SOUP_VERTEX_BASELINE:
        fail(f"soup vertex count regressed: {soup} > {SOUP_VERTEX_BASELINE}")

    # unique mesh edges
    edges = set()
    for t in range(0, len(indices), 3):
        for a, b in ((indices[t], indices[t + 1]), (indices[t + 1], indices[t + 2]),
                     (indices[t + 2], indices[t])):
            edges.add((a, b) if a < b else (b, a))
    hard = 0
    for a, b in edges:
        if sum(abs(shares[a][c] - shares[b][c]) for c in range(len(CHAIN_ORDER))) > 0.9:
            hard += 1
    note(f"skin field: {hard} hard chain-boundary edges (L1 share jump > 0.9, shipped {HARD_BOUNDARY_BASELINE})")
    if hard > HARD_BOUNDARY_BASELINE:
        fail(f"hard chain-boundary edge count regressed: {hard} > {HARD_BOUNDARY_BASELINE}")

    # --- the synthetic ladder-grip stress probe -----------------------------
    # World-space rotation of the arm chains. The rig faces +Z with arms hanging
    # along -Y, so a negative rotation about world X (the left-right axis)
    # raises both arms forward symmetrically; children ride the rotated parent.
    raise_q = axis_angle_quat((1.0, 0.0, 0.0), -GRIP_RAISE_DEG)
    elbow_q = axis_angle_quat((1.0, 0.0, 0.0), -GRIP_BEND_DEG)
    raise_basis = quat_to_basis(raise_q)
    elbow_basis = quat_to_basis(elbow_q)

    def mat(name):
        return (quat_to_basis(world_quat[name2idx[name]]), world_pos[name2idx[name]])

    def rel(parent, child):
        pb, pp = mat(parent)
        cb, cp = mat(child)
        # child position in parent's local frame
        inv = tuple(tuple(sum(pb[i][k] * pb[j][k] for k in range(3)) for j in range(3))
                    for i in range(3))
        d = tuple(cp[i] - pp[i] for i in range(3))
        local = tuple(sum(inv[i][k] * d[k] for k in range(3)) for i in range(3))
        return (tuple(tuple(sum(inv[i][k] * cb[k][j] for k in range(3)) for j in range(3))
                      for i in range(3)), local)

    # posed arm chains: upper rotated about its own origin (the shoulder), the
    # forearm re-pivoted at the rotated elbow with the extra bend, fingers and
    # the hand's IK leaf riding rigidly; the rest of the body stays at rest.
    posed = {}
    for side in ("L", "R"):
        ua, fa, h = f"UpperArm_{side}", f"Forearm_{side}", f"Hand_{side}"
        ub, up = mat(ua)
        posed[ua] = (basis_mul(raise_basis, ub), up)
        rel_uf = rel(ua, fa)
        fb, fp = posed[ua]
        elbow_pos = tuple(fp[i] + basis_vec(fb, rel_uf[1])[i] for i in range(3))
        posed[fa] = (basis_mul(raise_basis, basis_mul(elbow_basis, mat(fa)[0])), elbow_pos)
        rel_fh = rel(fa, h)
        hb, hp = posed[fa]
        posed[h] = (basis_mul(hb, rel_fh[0]),
                    tuple(hp[i] + basis_vec(hb, rel_fh[1])[i] for i in range(3)))
        for finger in FIELD_CHAINS[f"arm_{side}"][4:]:
            if finger == f"IK_Hand_{side}" or finger not in name2idx:
                continue
            rel_hand = rel(h, finger)
            posed[finger] = (basis_mul(hb, rel_hand[0]),
                             tuple(hp[i] + basis_vec(hb, rel_hand[1])[i] for i in range(3)))

    # skinned positions: identity probe first (must reproduce the rest pose),
    # then the grip probe; measure edge-length changes of the grip probe.
    # Skinning composes each joint's posed transform with the joint's rest
    # inverse (the file's bind pose is exactly the composed node rest), so
    # skin(pose) = sum_k w_k * (pose_k @ inverse(rest_k)) @ v. Rest joints
    # contribute pose = rest, i.e. the identity, and drop out.
    rest_inverse = {}
    for name in name2idx:
        b, p = mat(name)
        inv_b = tuple(tuple(b[k][j] for k in range(3)) for j in range(3))  # transpose
        inv_p = tuple(-sum(inv_b[i][k] * p[k] for k in range(3)) for i in range(3))
        rest_inverse[name] = (inv_b, inv_p)

    def skin(pose_map):
        out = []
        for v in range(count):
            acc = [0.0, 0.0, 0.0]
            row_j = joints_rows[v]
            row_w = weights_rows[v]
            total = max(sum(row_w), 1e-9)
            for k in range(4):
                w = row_w[k] / total
                if w <= 0.0:
                    continue
                jname = row_names[row_j[k]]
                if jname not in pose_map:
                    # unposed joint: pose = rest, so pose @ rest_inverse is the
                    # identity and the vertex keeps its rest position
                    acc[0] += w * positions[v][0]
                    acc[1] += w * positions[v][1]
                    acc[2] += w * positions[v][2]
                    continue
                b, p = pose_map[jname]
                inv_b, inv_p = rest_inverse[jname]
                # M = pose @ rest_inverse, then M @ v
                local = basis_vec(inv_b, positions[v])
                local = tuple(local[i] + inv_p[i] for i in range(3))
                moved = basis_vec(b, local)
                moved = tuple(moved[i] + p[i] for i in range(3))
                acc[0] += w * moved[0]
                acc[1] += w * moved[1]
                acc[2] += w * moved[2]
            out.append(tuple(acc))
        return out

    identity = skin({})
    drift = 0.0
    for v in range(0, count, 97):
        drift = max(drift, max(abs(identity[v][i] - positions[v][i]) for i in range(3)))
    if drift > 1e-4:
        fail(f"identity skin probe drifted {drift:.6f} m from the rest pose; "
             "the bind composition in this test is wrong")
        return
    note("identity skin probe reproduces the rest pose exactly")

    gripped = skin(posed)
    worst = 0.0
    worst_ratio = 1.0
    tears = 0
    for a, b in edges:
        rest = math.dist(positions[a], positions[b])
        now = math.dist(gripped[a], gripped[b])
        change = abs(now - rest)
        ratio = now / max(rest, 1e-9)
        if change > 0.03:
            tears += 1
        if change > worst:
            worst = change
        if ratio > worst_ratio:
            worst_ratio = ratio
    note(f"grip probe ({GRIP_RAISE_DEG:.0f} deg raise + {GRIP_BEND_DEG:.0f} deg elbow): "
         f"worst edge change {worst * 1000:.1f} mm, {tears} edges > 30 mm, worst ratio {worst_ratio:.1f}")
    if worst * 1000.0 > GRIP_WORST_MM_BASELINE * 1.02 + 1.0:
        fail(f"grip-probe tear regressed: worst edge change {worst * 1000:.1f} mm "
             f"> shipped {GRIP_WORST_MM_BASELINE:.0f} mm")
    if tears > GRIP_TEAR_COUNT_BASELINE:
        fail(f"grip-probe tear count regressed: {tears} edges > 30 mm "
             f"(shipped {GRIP_TEAR_COUNT_BASELINE})")
    if worst_ratio > GRIP_RATIO_BASELINE * 1.05:
        fail(f"grip-probe worst stretch ratio regressed: {worst_ratio:.1f} "
             f"> shipped {GRIP_RATIO_BASELINE:.0f}")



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

    if attrs.get("JOINTS_0") is not None and attrs.get("WEIGHTS_0") is not None \
            and "indices" in document["meshes"][0]["primitives"][0]:
        skin_field_checks(document, binary, skin, name2idx, world_pos, world_quat, attrs)

    if FAILURES:
        print(f"RESULT: FAILURE ({len(FAILURES)} problem(s))")
        return 1
    print(f"RESULT: SUCCESS ({len(NOTES)} note(s))")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
