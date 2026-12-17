#!/usr/bin/env python3
"""Visual evidence for the Q rig/animation migration (owner brief §8).

Renders the historical green-uniform Q (16-bone rig) and the approved production
Q (60-bone rig) in matching poses: rest from three views, a shared walk cycle
key, dialogue gestures, seated pose, arm raises, head turns, finger control and
face close-ups. Poses come from `tools/q_rig_migration.py` measurements (shared
CLIPS FK on the old rig; the rest-relative retarget bake on the new rig).

Run: python3 art/character_rig_audit/q_rig_migration/render_migration.py
"""
from __future__ import annotations

import sys
from pathlib import Path

import numpy as np
import matplotlib
matplotlib.use("Agg")
import matplotlib.pyplot as plt
from mpl_toolkits.mplot3d.art3d import Poly3DCollection

ROOT = Path(__file__).resolve().parents[3]
sys.path.insert(0, str(ROOT / "tools"))
import q_rig_migration as qrm  # noqa: E402

OUT = Path(__file__).parent / "evidence"
OUT.mkdir(exist_ok=True)


# ---- local math helpers (mirror tools/q_rig_migration.py tuple math) ----

def quat_mat(q):
    x, y, z, w = q
    return ((1 - 2 * (y * y + z * z), 2 * (x * y - w * z), 2 * (x * z + w * y)),
            (2 * (x * y + w * z), 1 - 2 * (x * x + z * z), 2 * (y * z - w * x)),
            (2 * (x * z - w * y), 2 * (y * z + w * x), 1 - 2 * (x * x + y * y)))


def mat_mul(a, b):
    return tuple(tuple(sum(a[i][k] * b[k][j] for k in range(3)) for j in range(3))
                 for i in range(3))


def mat_vec(m, v):
    return tuple(sum(m[i][k] * v[k] for k in range(3)) for i in range(3))


def to44(R, t):
    M = np.eye(4)
    M[:3, :3] = np.array(R)
    M[:3, 3] = np.array(t)
    return M


def quat_slerp_sample(rows, t):
    times = [r[0] for r in rows]
    if t <= times[0]:
        return rows[0][1]
    if t >= times[-1]:
        return rows[-1][1]
    for i in range(1, len(rows)):
        if times[i] >= t:
            a, b = rows[i - 1], rows[i]
            span = b[0] - a[0]
            u = (t - a[0]) / span if span > 0 else 0.0
            qa, qb = a[1], b[1]
            dot = sum(x * y for x, y in zip(qa, qb))
            if dot < 0:
                qb = tuple(-x for x in qb)
                dot = -dot
            if dot > 0.9995:
                q = tuple(x + u * (y - x) for x, y in zip(qa, qb))
            else:
                theta = np.arccos(min(1.0, dot))
                q = tuple((np.sin((1 - u) * theta) * x + np.sin(u * theta) * y) / np.sin(theta)
                          for x, y in zip(qa, qb))
            n = np.sqrt(sum(x * x for x in q))
            return tuple(x / n for x in q)
    return rows[-1][1]


def pose_globals_quats(model, local_quats):
    doc = model.doc
    parents = {i: None for i in range(len(doc["nodes"]))}
    for i, n in enumerate(doc["nodes"]):
        for c in n.get("children", []):
            parents[c] = i
    rest = model.global_rest()
    G = {}

    def walk(node, p):
        # The glTF node translation is already parent-local; rotating a world
        # delta by the parent's basis (the previous formula) breaks chains whose
        # rest axes are not identity (fingers, feet).
        t_local = tuple(doc["nodes"][node].get("translation", [0.0, 0.0, 0.0]))
        name = doc["nodes"][node].get("name", "n%d" % node)
        # Local rotation: the clip's, else the node's own rest TRS (not its
        # global rest basis - compounding that double-counts parent rotation).
        q_local = local_quats.get(name, qrm.basis_to_quat(qrm._local_basis_of(model, node)))
        M = quat_mat(q_local)
        if p is None:
            G[node] = (M, t_local)
        else:
            G[node] = (mat_mul(G[p][0], M),
                       tuple(a + b for a, b in
                             zip(mat_vec(G[p][0], t_local), G[p][1])))
        for c in doc["nodes"][node].get("children", []):
            walk(c, node)

    for r in [i for i in range(len(doc["nodes"])) if parents[i] is None]:
        walk(r, None)
    return G


def G_from_fk(model, pose):
    # fk_pose returns (global rotation quaternion, global position).
    return {node: (quat_mat(pose[node][0]), pose[node][1])
            for node in range(len(model.doc["nodes"]))}


def load_parts(path):
    model = qrm.Model.load(path)
    doc = model.doc
    joints = doc["skins"][0]["joints"]
    ibm = np.array(model.acc(doc["skins"][0]["inverseBindMatrices"]), float)
    ibm = ibm.reshape(-1, 4, 4).transpose(0, 2, 1)  # glTF MAT4 is column-major
    parts = []
    for mesh in doc["meshes"]:
        for pi, prim in enumerate(mesh["primitives"]):
            pos = np.array(model.acc(prim["attributes"]["POSITION"]), float)
            if len(pos.shape) == 1:
                pos = pos.reshape(-1, 3)
            j0 = np.array(model.acc(prim["attributes"]["JOINTS_0"]), int)
            if len(j0.shape) == 1:
                j0 = j0.reshape(-1, 4)
            w0 = np.array(model.acc(prim["attributes"]["WEIGHTS_0"]), float)
            if len(w0.shape) == 1:
                w0 = w0.reshape(-1, 4)
            idx = np.array(model.acc(prim["indices"]), int).reshape(-1, 3)
            parts.append({"name": mesh["name"], "pos": pos, "j0": j0, "w0": w0,
                          "tris": idx})
    return model, joints, ibm, parts


def skin(parts, joints, ibm, G):
    order_of = {node: k for k, node in enumerate(joints)}  # IBM rows follow skin joint order
    out = []
    for part in parts:
        verts = np.zeros_like(part["pos"])
        for i in range(len(part["pos"])):
            v = np.append(part["pos"][i], 1.0)
            acc = np.zeros(4)
            for k in range(4):
                j = joints[part["j0"][i][k]]
                acc += part["w0"][i][k] * (to44(*G[j]) @ ibm[order_of[j]] @ v)
            verts[i] = acc[:3]
        out.append((part["name"], verts, part["tris"]))
    return out


def render(fname, title, parts, color_of, elev, azim, xlim, ylim, zlim, legend=None):
    """xlim = scene x, ylim = scene y (height), zlim = scene z (depth).

    The game scene is Y-up; matplotlib's 3d z axis is up, so vertices are
    mapped (x, y, z) -> (x, z, y) and the limits swap accordingly.
    """
    fig = plt.figure(figsize=(10, 12), dpi=100)
    ax = fig.add_subplot(111, projection="3d")
    for name, verts, tris in parts:
        polys = verts[tris][:, :, [0, 2, 1]]
        n = np.cross(polys[:, 1] - polys[:, 0], polys[:, 2] - polys[:, 0])
        area = np.linalg.norm(n, axis=1)
        shade = 0.5 + 0.5 * np.clip(area / (area.max() + 1e-9), 0, 1)
        base = np.array(color_of(name), float) / 255.0
        colors = np.clip(base[None, :] * shade[:, None], 0, 1)
        ax.add_collection3d(Poly3DCollection(polys, facecolors=colors, edgecolors="none"))
    ax.set_xlim(*xlim)
    ax.set_ylim(*zlim)   # plot y = scene z (depth)
    ax.set_zlim(*ylim)   # plot z = scene y (height)
    ax.set_box_aspect((xlim[1] - xlim[0], zlim[1] - zlim[0], ylim[1] - ylim[0]))
    ax.view_init(elev=elev, azim=azim)
    ax.set_axis_off()
    ax.set_title(title, fontsize=11, family="monospace")
    if legend:
        ax.text2D(0.02, 0.02, legend, transform=ax.transAxes, fontsize=8, family="monospace")
    fig.tight_layout()
    fig.savefig(fname, bbox_inches="tight", facecolor="white")
    plt.close(fig)
    print("wrote", fname.name)


OLD_COLORS = {"Q_Top_mesh.001": (74, 110, 66), "Q_Pants_mesh.001": (64, 96, 58),
              "Q_Neck_Hands_mesh.001": (222, 184, 150), "Q_Head_mesh.001": (222, 184, 150),
              "Q_Hair_mesh.001": (52, 40, 34), "Q_Shoes_mesh.001": (44, 42, 40),
              "Torus.001": (120, 110, 96)}
NEW_COLORS = {"Q_Body": (226, 196, 172), "Q_Head": (232, 198, 174), "Q_Hair": (62, 44, 36),
              "Q_Hands": (228, 194, 170), "Q_Hoodie": (212, 212, 212),
              "Q_HoodieDetails": (150, 150, 150), "Q_Hood": (198, 198, 198),
              "Q_Trousers": (86, 92, 100), "Q_Feet": (60, 58, 56), "Q_Eyes": (40, 40, 40)}


def main():
    old_model, old_joints, old_ibm, old_parts = load_parts(qrm.old_glb_path())
    new_model, new_joints, new_ibm, new_parts = load_parts(qrm.PRODUCTION)
    old_rig = qrm.resolve_rig(old_model)
    new_rig = qrm.resolve_rig(new_model)
    shared = qrm.parse_shared_clips()
    legacy = qrm.retarget_clips()
    print("old meshes:", [p["name"] for p in old_parts])
    print("new meshes:", [p["name"] for p in new_parts])

    def old_pose(clip, t):
        offsets = {}
        for canon, rows in shared[clip]["tracks"].items():
            bone = old_rig["resolved"].get(canon)
            if bone:
                offsets[bone] = tuple(qrm.sample_keys(rows, t))
        return G_from_fk(old_model, qrm.fk_pose(old_model, old_rig, offsets))

    def new_legacy(clip, t):
        local = {bone: quat_slerp_sample(rows, t)
                 for bone, rows in legacy["clips"][clip]["_keys"].items()}
        return pose_globals_quats(new_model, local)

    def rest_new():
        return G_from_fk(new_model, qrm.fk_pose(new_model, new_rig, {}))

    def rest_old():
        return G_from_fk(old_model, qrm.fk_pose(old_model, old_rig, {}))

    def pair(old_G, new_G, y_range=None):
        # Viewing the front (azim 90) mirrors scene X on screen: +0.8 shows left.
        parts = []
        for name, verts, tris in skin(old_parts, old_joints, old_ibm, old_G):
            shifted = verts + np.array([0.8, 0, 0])
            parts.append((name, shifted, tris))
        for name, verts, tris in skin(new_parts, new_joints, new_ibm, new_G):
            shifted = verts + np.array([-0.8, 0, 0])
            parts.append(("@" + name, shifted, tris))
        return parts

    def mixed_color(name):
        if name.startswith("@"):
            return NEW_COLORS.get(name[1:], (120, 120, 120))
        return OLD_COLORS.get(name, (120, 120, 120))

    xs, zs = (-1.15, 1.15), (-1.15, 1.15)

    # 1-3: rest front/side/back (the game models face scene -Z; front = azim 90)
    for view, elev, azim in (("front", 8, 90), ("side", 8, 0), ("back", 8, -90)):
        render(OUT / f"cmp_rest_{view}.png",
               f"rest {view}: green-uniform Q (16-bone, left) | approved Q (60-bone, right)",
               pair(rest_old(), rest_new()), mixed_color, elev, azim, xs, (0, 2), zs,
               legend="poses: both rigs at rest\nleft = historical production model, "
                      "right = current approved model")

    # 4: walk key
    render(OUT / "cmp_walk_key.png",
           "walk key t=0.25: shared CLIPS on old rig | retargeted Q_Legacy_Walk on new rig",
           pair(old_pose("walk", 0.25), new_legacy("Q_Walk", 0.25)), mixed_color,
           8, 60, xs, (0, 2), zs)

    # 5: dialogue gesture
    render(OUT / "cmp_talk_gesture.png",
           "dialogue gesture t=1.2: shared talk poses | retargeted Q_Legacy_Talk_Gesture",
           pair(old_pose("talk", 1.2), new_legacy("Q_Talk_Gesture", 1.2)),
           mixed_color, 10, 70, xs, (0, 2), zs)

    # 6: seated
    render(OUT / "cmp_sit_idle.png",
           "seated: shared sit_idle | retargeted Q_Legacy_Sit_Idle (hip clearance kept)",
           pair(old_pose("sit_idle", 0.6), new_legacy("Q_Sit_Idle", 0.6)),
           mixed_color, 12, 70, xs, (-0.1, 1.7), zs)

    # 7-8: semantic arm poses on the new rig
    for name, offsets, note in (
            ("arms_raised", {"UpperArm_L": (0, 0, 150), "UpperArm_R": (0, 0, -150),
                             "ForeArm_L": (0, 0, 20), "ForeArm_R": (0, 0, -20)},
             "Z signs raised both arms (clip-semantic .L -> -X side)"),
            ("arms_crossed", {"UpperArm_L": (0, 0, -40), "UpperArm_R": (0, 0, 40),
                              "ForeArm_L": (-90, 0, 0), "ForeArm_R": (-90, 0, 0)},
             "arms crossed in front of the chest")):
        G = G_from_fk(new_model, qrm.fk_pose(new_model, new_rig, offsets))
        render(OUT / f"new_{name}.png", f"new rig semantic offsets: {name}",
               skin(new_parts, new_joints, new_ibm, G),
               lambda n: NEW_COLORS.get(n, (120, 120, 120)),
               8, 80, xs, (0, 2.2), zs, legend=note)

    # 9: head turn
    G = G_from_fk(new_model, qrm.fk_pose(new_model, new_rig, {"Head": (0, 60, 0),
                                                             "Neck": (0, 20, 0)}))
    render(OUT / "new_head_turn.png", "new rig: head yaw (60) + neck yaw (20)",
           skin(new_parts, new_joints, new_ibm, G),
           lambda n: NEW_COLORS.get(n, (120, 120, 120)),
           14, 105, (-0.85, 0.85), (1.05, 2.1), (-0.85, 0.85))

    # 10: face close-ups
    render(OUT / "cmp_face.png",
           "face: historical Q head (left) | approved Q head with 13 morph targets (right)",
           pair(rest_old(), rest_new()), mixed_color, 6, 90,
           (-1.35, 1.35), (1.35, 2.05), (-0.6, 0.6))

    # 11: reading approximation
    G = G_from_fk(new_model, qrm.fk_pose(new_model, new_rig, {
        "Spine": (6, 0, 0), "Neck": (14, 0, 0), "Head": (10, 0, 0),
        "UpperArm_L": (-40, 0, -25), "UpperArm_R": (-40, 0, 25),
        "ForeArm_L": (-80, 0, 0), "ForeArm_R": (-80, 0, 0),
        "Hand_L": (-15, 0, -10), "Hand_R": (-15, 0, 10)}))
    render(OUT / "new_reading.png",
           "new rig: reading/holding-book pose (FK verification, book props come from the game)",
           skin(new_parts, new_joints, new_ibm, G),
           lambda n: NEW_COLORS.get(n, (120, 120, 120)),
           10, 75, (-0.95, 0.95), (0, 1.95), (-0.95, 0.95))

    # 12: fingers from the native gesture clip
    anim = next(a for a in new_model.doc["animations"]
                if a.get("name") == "Q_Casual_Hand_Gesture")
    local = {}
    for ch in anim["channels"]:
        if ch["target"]["path"] != "rotation":
            continue
        bone = new_model.doc["nodes"][ch["target"]["node"]].get("name")
        times = [x[0] for x in new_model.acc(anim["samplers"][ch["sampler"]]["input"])]
        outputs = new_model.acc(anim["samplers"][ch["sampler"]]["output"])
        rows = [(times[i], tuple(outputs[i])) for i in range(len(times))]
        local[bone] = quat_slerp_sample(rows, times[len(times) // 2])
    G = pose_globals_quats(new_model, local)
    render(OUT / "new_fingers.png",
           "new rig: Q_Casual_Hand_Gesture fingers (30 finger joints, independently keyed)",
           skin(new_parts, new_joints, new_ibm, G),
           lambda n: NEW_COLORS.get(n, (120, 120, 120)),
           25, 95, (-0.6, -0.05), (0.75, 1.4), (-0.15, 0.5))

    print("\nALL RENDERS DONE ->", OUT)


if __name__ == "__main__":
    main()
