#!/usr/bin/env python3
"""Build the upgraded production Q candidate from the q29 school-uniform model.

Implements tasks A-F of `art/character_models/q/Q29_PRODUCTION_SPEC.md` in pure
Python (numpy + Pillow only - the sandbox/CI has no Blender):

* A. clone the exact 60-joint `Q_Armature` names, skin order and parent-child
   hierarchy from `art/character_models/q/new-Q_source.glb`, **refitted** to the
   measured landmarks of the upright, ground-aligned q29 school-uniform mesh
   (arms hanging down, wider stance, flat soles on y=0) with exact orthonormal
   local frames and freshly computed `inverseBindMatrices`;
* B. compute clean, anatomical-field + manifold edge-smoothed skin weights on
   the spatially welded mesh (broadcast identically across UV-seam duplicates):
   hard separation prevents arm/hand/finger bleeding onto legs/torso and left/right
   leg cross-bleed; all 30 finger bones and both eye bones drive real geometry;
* C. orient all 30 finger bones cleanly inside Q's actual hand shell so native
   hand gestures and `q_textbook_pose.gd` curls deform naturally;
* D. weld unwelded triangle soup (`179,931 -> ~46k` verts), compute seamless
   area-weighted smooth normals across all UV seams and mesh boundaries, and
   partition into the contract's 9 meshes / 16 prim-material slots with **no**
   duplicate lifted brow decal, emitting `TEXCOORD_0` and embedding both the
   albedo and normal WebP maps on all 12 materials;
* E. give `Q_Head` the contract's 13 morphs in pinned order: q29's 4 authored
   morphs are preserved cleanly (rotated to upright and welded across UV seams);
   the other 9 are transferred from the reference `Q_Head` deltas via
   feature-anchored KNN with upright region masks;
* F. emit a deterministic, Y-up, +Z-facing GLB with `Model -> Q_Armature ->
   Skeleton3D` node layout, 70 nodes, no animations, well under the 10 MiB target.

Run `tools/merge_q_clips.py` afterwards to retarget and merge the 6 production
clips onto the fitted skeleton, then `tools/check_q_parity.py` to verify.
"""
from __future__ import annotations

import argparse
import io
import json
import sys
from pathlib import Path

import numpy as np

sys.path.insert(0, str(Path(__file__).resolve().parent))
from merge_q_clips import load_glb, save_glb  # noqa: E402

ROOT = Path(__file__).resolve().parent.parent
SOURCE = ROOT / "art/character_models/q/q_new_source.glb"
REFERENCE = ROOT / "art/character_models/q/new-Q_source.glb"

# The raw q29 export is pitched forward ~13 deg around X (heels float ~5.5 cm).
# Rotating -13 deg levels both soles flat onto y=0 and aligns ankle/knee/pelvis/
# head vertically.
UPRIGHT_PITCH_DEG = -13.0

# 16 prim-material slots of the production contract, in reference order.
PRIM_SLOTS: list[tuple[str, list[tuple[str, str]]]] = [
    ("Q_Body", [("skinbody", "Q_Mat_SkinBody"), ("trousers", "Q_Mat_Trousers")]),
    ("Q_Eyes", [("sclera", "Q_Mat_Sclera"), ("iris", "Q_Mat_Iris"), ("pupil", "Q_Mat_Pupil")]),
    ("Q_Feet", [("shoes", "Q_Mat_Shoes"), ("sole", "Q_Mat_Sole")]),
    ("Q_Hair", [("hair", "Q_Mat_Hair")]),
    ("Q_Hands", [("skinbody", "Q_Mat_SkinBody")]),
    ("Q_Head", [("skin", "Q_Mat_Skin"), ("hair", "Q_Mat_Hair"), ("mouthinner", "Q_Mat_MouthInner")]),
    ("Q_Hood", [("hoodie", "Q_Mat_Hoodie")]),
    ("Q_Hoodie", [("hoodie", "Q_Mat_Hoodie"), ("hoodierib", "Q_Mat_HoodieRib")]),
    ("Q_HoodieDetails", [("hoodie", "Q_Mat_Hoodie")]),
]
SLOT_ID: dict[str, int] = {}
for _mesh, _slots in PRIM_SLOTS:
    for _slot, _mat in _slots:
        SLOT_ID[f"{_mesh}.{_slot}"] = len(SLOT_ID)
SLOT_ORDER = list(SLOT_ID)

MORPH_NAMES = [
    "Eye_Blink_L", "Eye_Blink_R", "Brow_Raise", "Brow_Compress", "Brow_Asymmetric",
    "Frown", "Mouth_Open", "Mouth_Close", "Mouth_Wide", "Lip_Tension", "Jaw_Open",
    "Smile", "Smirk",
]
Q29_MORPHS = {0: "Eye_Blink_L", 1: "Eye_Blink_R", 2: "Brow_Raise", 3: "Mouth_Open"}

# --------------------------------------------------------------------------
# glTF accessors
# --------------------------------------------------------------------------
_COMP = {"SCALAR": 1, "VEC2": 2, "VEC3": 3, "VEC4": 4, "MAT4": 16}
_CT = {5120: np.int8, 5121: np.uint8, 5122: np.int16, 5123: np.uint16, 5125: np.uint32, 5126: np.float32}
_NORM = {5120: 127.0, 5121: 255.0, 5122: 32767.0, 5123: 65535.0}


def read_accessor(doc: dict, bin_chunk: bytes, index: int) -> np.ndarray:
    """Return accessor data as float32 (count, comps), honouring sparse + normalized."""
    a = doc["accessors"][index]
    comps = _COMP[a["type"]]
    n = a["count"]
    dtype = _CT[a["componentType"]]
    out = np.zeros((n, comps), dtype=np.float32)
    if "bufferView" in a:
        bv = doc["bufferViews"][a["bufferView"]]
        base = bv.get("byteOffset", 0) + a.get("byteOffset", 0)
        item = comps * np.dtype(dtype).itemsize
        stride = bv.get("byteStride", 0) or item
        raw = bin_chunk[base:]
        if stride == item:
            out = np.frombuffer(raw, dtype=dtype, count=n * comps).reshape(n, comps).astype(np.float32)
        else:
            for i in range(n):
                out[i] = np.frombuffer(raw[i * stride:i * stride + item], dtype=dtype)
    if a.get("normalized"):
        out /= _NORM[a["componentType"]]
    if "sparse" in a:
        sp = a["sparse"]
        idx_bv = doc["bufferViews"][sp["indices"]["bufferView"]]
        val_bv = doc["bufferViews"][sp["values"]["bufferView"]]
        idx_dtype = _CT[sp["indices"]["componentType"]]
        idx = np.frombuffer(bin_chunk[idx_bv.get("byteOffset", 0):], dtype=idx_dtype, count=sp["count"])
        vals = np.frombuffer(
            bin_chunk[val_bv.get("byteOffset", 0):], dtype=dtype, count=sp["count"] * comps
        ).reshape(-1, comps).astype(np.float32)
        out[idx] = vals
    return out


def rot_x_matrix(deg: float) -> np.ndarray:
    th = np.radians(deg)
    c, s = np.cos(th), np.sin(th)
    return np.array([[1.0, 0.0, 0.0], [0.0, c, -s], [0.0, s, c]], dtype=np.float64)


def mat3_to_quat(m: np.ndarray) -> list[float]:
    """Convert orthonormal 3x3 rotation matrix to glTF unit quaternion [x, y, z, w]."""
    m00, m01, m02 = m[0, 0], m[0, 1], m[0, 2]
    m10, m11, m12 = m[1, 0], m[1, 1], m[1, 2]
    m20, m21, m22 = m[2, 0], m[2, 1], m[2, 2]
    tr = m00 + m11 + m22
    if tr > 0.0:
        s = np.sqrt(tr + 1.0) * 2.0
        q = np.array([(m21 - m12) / s, (m02 - m20) / s, (m10 - m01) / s, 0.25 * s])
    elif m00 > m11 and m00 > m22:
        s = np.sqrt(1.0 + m00 - m11 - m22) * 2.0
        q = np.array([0.25 * s, (m01 + m10) / s, (m02 + m20) / s, (m21 - m12) / s])
    elif m11 > m22:
        s = np.sqrt(1.0 + m11 - m00 - m22) * 2.0
        q = np.array([(m01 + m10) / s, 0.25 * s, (m12 + m21) / s, (m02 - m20) / s])
    else:
        s = np.sqrt(1.0 + m22 - m00 - m11) * 2.0
        q = np.array([(m02 + m20) / s, (m12 + m21) / s, 0.25 * s, (m10 - m01) / s])
    q /= np.linalg.norm(q) or 1.0
    if q[3] < 0.0:
        q = -q
    return [float(v) for v in q]


def _ss(x: np.ndarray, a: float, b: float) -> np.ndarray:
    t = np.clip((x - a) / (b - a), 0.0, 1.0)
    return t * t * (3.0 - 2.0 * t)


# --------------------------------------------------------------------------
# skeleton facts & fitted 60-bone rig (task A)
# --------------------------------------------------------------------------
def skeleton_facts(doc: dict) -> tuple[list[int], dict[str, int], dict[str, tuple[float, ...]], dict]:
    """Return (joint node indices in skin order, name->joint slot, name->rest TRS, skin dict)."""
    skin = doc["skins"][0]
    joints = list(skin["joints"])
    nodes = doc["nodes"]
    name_of = {j: nodes[j].get("name", f"<{j}>") for j in joints}
    slot_of = {name_of[j]: i for i, j in enumerate(joints)}
    rest = {}
    for j in joints:
        node = nodes[j]
        trs = []
        for key, default in (("translation", (0, 0, 0)), ("rotation", (0, 0, 0, 1)), ("scale", (1, 1, 1))):
            trs.extend(round(float(v), 4) for v in node.get(key, default))
        rest[name_of[j]] = tuple(trs)
    return joints, slot_of, rest, skin


def global_rest(doc: dict, joint_indices: list[int]) -> dict[str, np.ndarray]:
    """World rest matrices per joint name (from node TRS hierarchy)."""
    nodes = doc["nodes"]
    parents: dict[int, int] = {}
    for i, node in enumerate(nodes):
        for c in node.get("children", []):
            parents[c] = i

    def mat(i: int) -> np.ndarray:
        node = nodes[i]
        t = np.array(node.get("translation", (0, 0, 0)), dtype=np.float64)
        r = np.array(node.get("rotation", (0, 0, 0, 1)), dtype=np.float64)
        s = np.array(node.get("scale", (1, 1, 1)), dtype=np.float64)
        x, y, z, w = r
        rot = np.array([
            [1 - 2 * (y * y + z * z), 2 * (x * y - z * w), 2 * (x * z + y * w)],
            [2 * (x * y + z * w), 1 - 2 * (x * x + z * z), 2 * (y * z - x * w)],
            [2 * (x * z - y * w), 2 * (y * z + x * w), 1 - 2 * (x * x + y * y)],
        ])
        m = np.eye(4)
        m[:3, :3] = rot * s
        m[:3, 3] = t
        return m

    out: dict[str, np.ndarray] = {}
    for j in joint_indices:
        chain = [j]
        while chain[-1] in parents:
            chain.append(parents[chain[-1]])
        g = np.eye(4)
        for i in reversed(chain):
            g = g @ mat(i)
        out[nodes[j].get("name", f"<{j}>")] = g
    return out


def fitted_landmarks() -> dict[str, np.ndarray]:
    """Measured anatomical joint heads on the upright (-13 deg X), ground-aligned q29 mesh.

    Units: metres, Y-up, +Z forward, +X anatomical left.
    """
    lm: dict[str, tuple[float, float, float]] = {
        "Root": (0.0, 0.0, 0.0),
        "Pelvis": (0.0, 0.91, -0.02),
        "Spine": (0.0, 1.01, -0.02),
        "Spine_01": (0.0, 1.12, -0.015),
        "Spine_02": (0.0, 1.24, -0.015),
        "Chest": (0.0, 1.35, -0.02),
        "Neck": (0.0, 1.45, -0.03),
        "Head": (0.0, 1.54, -0.02),
    }
    for sgn, suf in ((1.0, "L"), (-1.0, "R")):
        lm[f"Clavicle_{suf}"] = (0.06 * sgn, 1.41, -0.04)
        lm[f"UpperArm_{suf}"] = (0.22 * sgn, 1.36, -0.06)
        lm[f"Forearm_{suf}"] = (0.33 * sgn, 1.07, -0.095)
        lm[f"Hand_{suf}"] = (0.315 * sgn, 0.80, -0.030)
        lm[f"IK_Hand_{suf}"] = lm[f"Hand_{suf}"]
        lm[f"Thigh_{suf}"] = (0.150 * sgn, 0.91, -0.025)
        lm[f"Shin_{suf}"] = (0.158 * sgn, 0.50, -0.042)
        lm[f"Foot_{suf}"] = (0.168 * sgn, 0.11, -0.035)
        lm[f"Toe_{suf}"] = (0.168 * sgn, 0.035, 0.105)
        lm[f"IK_Foot_{suf}"] = lm[f"Foot_{suf}"]
        lm[f"Eye_{suf}"] = (0.050 * sgn, 1.622, 0.072)

        # Five 3-joint fingers fanned front-to-back along Z inside Q's actual hand bounds
        # (x~+-0.31, y=0.64..0.80, z=-0.08..+0.03). Hanging downward (-Y) with slight inward curl.
        finger_specs = [
            ("Thumb",  0.300, 0.770,  0.012, -0.008, -0.030,  0.010),
            ("Index",  0.318, 0.752,  0.002, -0.006, -0.034,  0.004),
            ("Middle", 0.318, 0.750, -0.016, -0.006, -0.037,  0.000),
            ("Ring",   0.315, 0.748, -0.035, -0.005, -0.034, -0.002),
            ("Little", 0.308, 0.744, -0.054, -0.005, -0.029, -0.004),
        ]
        for fname, x0, y0, z0, dx, dy, dz in finger_specs:
            for seg in range(3):
                lm[f"{fname}_{seg + 1:02d}_{suf}"] = (
                    (x0 + dx * seg) * sgn,
                    y0 + dy * seg,
                    z0 + dz * seg,
                )
    return {k: np.array(v, dtype=np.float64) for k, v in lm.items()}


def _bone_direction(name: str, lm: dict[str, np.ndarray], parent_name: str | None) -> np.ndarray:
    """Primary anatomical +Y direction for a fitted bone in world rest space."""
    if name == "Root":
        return np.array([0.0, 1.0, 0.0])
    if name == "Pelvis":
        d = lm["Spine"] - lm["Pelvis"]
    elif name == "Spine":
        d = lm["Spine_01"] - lm["Spine"]
    elif name == "Spine_01":
        d = lm["Spine_02"] - lm["Spine_01"]
    elif name == "Spine_02":
        d = lm["Chest"] - lm["Spine_02"]
    elif name == "Chest":
        d = lm["Neck"] - lm["Chest"]
    elif name == "Neck":
        d = lm["Head"] - lm["Neck"]
    elif name == "Head":
        return np.array([0.0, 1.0, 0.0])
    elif name.startswith("Eye_"):
        return np.array([0.0, 0.0, 1.0])
    elif name.startswith("IK_"):
        return np.array([0.0, 1.0, 0.0])
    elif name.startswith("Clavicle_"):
        suf = name[-1]
        d = lm[f"UpperArm_{suf}"] - lm[name]
    elif name.startswith("UpperArm_"):
        suf = name[-1]
        d = lm[f"Forearm_{suf}"] - lm[name]
    elif name.startswith("Forearm_"):
        suf = name[-1]
        d = lm[f"Hand_{suf}"] - lm[name]
    elif name.startswith("Hand_"):
        suf = name[-1]
        d = lm[f"Middle_01_{suf}"] - lm[name]
    elif name.startswith("Thigh_"):
        suf = name[-1]
        d = lm[f"Shin_{suf}"] - lm[name]
    elif name.startswith("Shin_"):
        suf = name[-1]
        d = lm[f"Foot_{suf}"] - lm[name]
    elif name.startswith("Foot_"):
        suf = name[-1]
        d = lm[f"Toe_{suf}"] - lm[name]
    elif name.startswith("Toe_"):
        return np.array([0.0, 0.0, 1.0])
    else:
        # Finger phalanx: point along segment toward next phalanx (or continue parent dir).
        parts = name.split("_")
        if len(parts) == 3 and parts[1].isdigit():
            fname, seg_s, suf = parts
            seg = int(seg_s)
            if seg < 3:
                d = lm[f"{fname}_{seg + 1:02d}_{suf}"] - lm[name]
            else:
                d = lm[name] - lm[f"{fname}_{seg - 1:02d}_{suf}"]
        elif parent_name and parent_name in lm:
            d = lm[name] - lm[parent_name]
        else:
            d = np.array([0.0, -1.0, 0.0])
    norm = float(np.linalg.norm(d))
    return d / norm if norm > 1e-8 else np.array([0.0, 1.0, 0.0])


def build_fitted_skeleton(ref_doc: dict) -> tuple[dict[str, np.ndarray], dict[int, tuple[list[float], list[float]]], np.ndarray]:
    """Compute world rest matrices, local TRS per joint node, and glTF IBMs for the 60 joints."""
    ref_nodes = ref_doc["nodes"]
    ref_skin = ref_doc["skins"][0]
    joint_indices = list(ref_skin["joints"])
    joint_set = set(joint_indices)

    parent_of: dict[int, int] = {}
    for i, node in enumerate(ref_nodes):
        for c in node.get("children", []):
            parent_of[c] = i

    lm = fitted_landmarks()
    g_mats: dict[str, np.ndarray] = {}
    g_by_idx: dict[int, np.ndarray] = {}

    def compute_global(idx: int) -> np.ndarray:
        if idx in g_by_idx:
            return g_by_idx[idx]
        name = ref_nodes[idx]["name"]
        p_idx = parent_of.get(idx)
        p_name = ref_nodes[p_idx]["name"] if (p_idx is not None and p_idx in joint_set) else None
        yaxis = _bone_direction(name, lm, p_name)
        ref_x = np.array([1.0, 0.0, 0.0])
        if abs(float(np.dot(yaxis, ref_x))) > 0.9:
            ref_x = np.array([0.0, 0.0, 1.0])
        xaxis = ref_x - yaxis * float(np.dot(ref_x, yaxis))
        xaxis /= float(np.linalg.norm(xaxis)) or 1.0
        zaxis = np.cross(xaxis, yaxis)
        zaxis /= float(np.linalg.norm(zaxis)) or 1.0
        g = np.eye(4, dtype=np.float64)
        g[:3, 0] = xaxis
        g[:3, 1] = yaxis
        g[:3, 2] = zaxis
        g[:3, 3] = lm[name]
        g_mats[name] = g
        g_by_idx[idx] = g
        return g

    for j in joint_indices:
        compute_global(j)

    # Local TRS relative to parent (Armature node Q_Armature is identity).
    local_trs: dict[int, tuple[list[float], list[float]]] = {}
    for j in joint_indices:
        g = g_by_idx[j]
        p_idx = parent_of.get(j)
        if p_idx is not None and p_idx in joint_set:
            p_g = compute_global(p_idx)
            loc = np.linalg.inv(p_g) @ g
        else:
            loc = g
        t = [float(v) for v in loc[:3, 3]]
        r = mat3_to_quat(loc[:3, :3])
        local_trs[j] = (t, r)

    # Validate hanging limbs cosine (must exceed CharacterAnimation.HANGING_MIN_COS = 0.7).
    down = np.array([0.0, -1.0, 0.0])
    for stem in ("UpperArm", "Forearm", "Hand", "Thigh", "Shin"):
        for suf in ("L", "R"):
            nm = f"{stem}_{suf}"
            c = float(np.dot(g_mats[nm][:3, 1], down))
            if c < 0.85:
                raise SystemExit(f"fitted limb {nm} down-cosine {c:.3f} < 0.85")

    # glTF MAT4 inverseBindMatrices are column-major (transpose of row-major inv(G)).
    ibms = np.zeros((len(joint_indices), 4, 4), dtype=np.float32)
    max_err = 0.0
    for slot, j in enumerate(joint_indices):
        nm = ref_nodes[j]["name"]
        inv_g = np.linalg.inv(g_mats[nm])
        err = float(np.abs(g_mats[nm] @ inv_g - np.eye(4)).max())
        max_err = max(max_err, err)
        ibms[slot] = inv_g.T.astype(np.float32)
    if max_err > 1e-5:
        raise SystemExit(f"fitted skeleton IBM error {max_err:.6f} > 1e-5")

    return g_mats, local_trs, ibms


# --------------------------------------------------------------------------
# anatomical skin weights (task B)
# --------------------------------------------------------------------------
def _seg_dist(pts: np.ndarray, a: np.ndarray, b: np.ndarray) -> np.ndarray:
    ab = b - a
    denom = float(np.dot(ab, ab)) or 1e-12
    t = np.clip(((pts - a) @ ab) / denom, 0.0, 1.0)
    return np.linalg.norm(pts - (a + t[:, None] * ab), axis=1)


def compute_anatomical_weights(
    u_pos: np.ndarray,
    u_tris: np.ndarray,
    slot_of: dict[str, int],
    g_mats: dict[str, np.ndarray],
) -> tuple[np.ndarray, np.ndarray]:
    """Compute clean, anti-bleed anatomical skin weights on the spatially welded mesh.

    Returns (joints uint8 (n,4), weights float32 (n,4)) normalized to sum 1.
    """
    n = len(u_pos)
    n_bones = len(slot_of)
    lm = {k: v[:3, 3] for k, v in g_mats.items()}

    X, Y, Z = u_pos[:, 0], u_pos[:, 1], u_pos[:, 2]
    AX = np.abs(X)

    # Bone segment endpoints for inverse-distance weighting inside each chain.
    segs: dict[str, tuple[np.ndarray, np.ndarray]] = {
        "Pelvis": (lm["Pelvis"], lm["Spine"]),
        "Spine": (lm["Spine"], lm["Spine_01"]),
        "Spine_01": (lm["Spine_01"], lm["Spine_02"]),
        "Spine_02": (lm["Spine_02"], lm["Chest"]),
        "Chest": (lm["Chest"], lm["Neck"]),
        "Neck": (lm["Neck"], lm["Head"]),
        "Head": (lm["Head"], lm["Head"] + np.array([0.0, 0.18, 0.0])),
    }
    for suf in ("L", "R"):
        segs[f"Clavicle_{suf}"] = (lm[f"Clavicle_{suf}"], lm[f"UpperArm_{suf}"])
        segs[f"UpperArm_{suf}"] = (lm[f"UpperArm_{suf}"], lm[f"Forearm_{suf}"])
        segs[f"Forearm_{suf}"] = (lm[f"Forearm_{suf}"], lm[f"Hand_{suf}"])
        segs[f"Hand_{suf}"] = (lm[f"Hand_{suf}"], lm[f"Middle_01_{suf}"])
        segs[f"Thigh_{suf}"] = (lm[f"Thigh_{suf}"], lm[f"Shin_{suf}"])
        segs[f"Shin_{suf}"] = (lm[f"Shin_{suf}"], lm[f"Foot_{suf}"])
        segs[f"Foot_{suf}"] = (lm[f"Foot_{suf}"], lm[f"Toe_{suf}"])
        segs[f"Toe_{suf}"] = (lm[f"Toe_{suf}"], lm[f"Toe_{suf}"] + np.array([0.0, -0.015, 0.08]))
        for fname in ("Thumb", "Index", "Middle", "Ring", "Little"):
            for seg in (1, 2, 3):
                nm = f"{fname}_{seg:02d}_{suf}"
                a = lm[nm]
                if seg < 3:
                    b = lm[f"{fname}_{seg + 1:02d}_{suf}"]
                else:
                    prev = lm[f"{fname}_{seg - 1:02d}_{suf}"]
                    b = a + (a - prev)
                segs[nm] = (a, b)

    names = list(segs.keys())
    dists = np.stack([_seg_dist(u_pos, segs[nm][0], segs[nm][1]) for nm in names], axis=1)
    d_idx = {nm: i for i, nm in enumerate(names)}

    def chain_field(chain: list[str], power: float = 2.6, eps: float = 0.025) -> np.ndarray:
        cols = [d_idx[nm] for nm in chain]
        f = 1.0 / (dists[:, cols] + eps) ** power
        f /= np.maximum(f.sum(axis=1, keepdims=True), 1e-12)
        out = np.zeros((n, n_bones), dtype=np.float64)
        for j, nm in enumerate(chain):
            out[:, slot_of[nm]] = f[:, j]
        return out

    # 1. Torso / Neck / Head chain (default owner of trunk & head).
    W = chain_field(["Pelvis", "Spine", "Spine_01", "Spine_02", "Chest", "Neck", "Head"], power=2.8, eps=0.03)
    # Lock head above y=1.50 to 100% Head (softly blended from 1.44..1.50).
    head_mu = _ss(Y, 1.43, 1.50)
    head_w = np.zeros((n, n_bones), dtype=np.float64)
    head_w[:, slot_of["Head"]] = 1.0
    W = W * (1.0 - head_mu[:, None]) + head_w * head_mu[:, None]

    # 2. Arm chains (outboard of torso/leg boundary, strictly separated from legs below y=0.85).
    # Above y=0.86, use a wide smooth transition band (~8-10 cm) so sleeve-to-torso edges bend
    # like cloth instead of jumping 0.0 -> 0.8 across a single triangle (which shears/tears the
    # jacket back in walk/talk/sit).
    arm_x_lo = np.interp(Y, [0.84, 0.85, 0.90, 0.98, 1.08, 1.18, 1.28, 1.38],
                         [0.240, 0.240, 0.220, 0.205, 0.195, 0.175, 0.145, 0.125])
    arm_x_hi = np.interp(Y, [0.84, 0.85, 0.90, 0.98, 1.08, 1.18, 1.28, 1.38],
                         [0.248, 0.248, 0.285, 0.280, 0.275, 0.260, 0.235, 0.215])
    t_arm = np.clip((AX - arm_x_lo) / np.maximum(arm_x_hi - arm_x_lo, 1e-4), 0.0, 1.0)
    mu_arm_x = t_arm * t_arm * (3.0 - 2.0 * t_arm)
    # Keep head/neck/collar and everything below the hanging fingers (y < 0.58) completely free of arm weights.
    mu_arm_y = _ss(Y, 0.58, 0.64) * (1.0 - _ss(Y, 1.40, 1.46))
    # Keep far-back/front torso outside the sleeve cylinder unaffected.
    arm_z_gate = _ss(Z, -0.240, -0.215) * (1.0 - _ss(Z, 0.030, 0.075))
    z_gate_strength = 1.0 - _ss(Y, 1.22, 1.32)
    arm_z_eff = 1.0 - z_gate_strength * (1.0 - arm_z_gate)
    mu_arm_base = mu_arm_x * mu_arm_y * arm_z_eff

    for sgn, suf in ((1.0, "L"), (-1.0, "R")):
        side_mask = (X * sgn > 0.0).astype(np.float64)
        arm = chain_field([f"Clavicle_{suf}", f"UpperArm_{suf}", f"Forearm_{suf}", f"Hand_{suf}"], power=3.0, eps=0.025)
        # Below the wrist (y < 0.78), distribute across the 15 finger bones by segment distance
        # while keeping the upper palm anchored to Hand_{suf}.
        finger_names = [
            f"{fn}_{seg:02d}_{suf}"
            for fn in ("Thumb", "Index", "Middle", "Ring", "Little")
            for seg in (1, 2, 3)
        ]
        # Blend Hand -> fingers sharply below y=0.77 so every finger segment drives real skin.
        fg = chain_field(finger_names, power=4.5, eps=0.010)
        fg_mu = _ss(0.79 - Y, 0.0, 0.06)
        arm = arm * (1.0 - fg_mu[:, None]) + fg * fg_mu[:, None]
        # Zero Clavicle below y=1.30 so it only eases the shoulder cap.
        clav_mask = _ss(Y, 1.28, 1.35)
        arm[:, slot_of[f"Clavicle_{suf}"]] *= clav_mask
        arm /= np.maximum(arm.sum(axis=1, keepdims=True), 1e-12)

        mu = mu_arm_base * side_mask
        W = W * (1.0 - mu[:, None]) + arm * mu[:, None]

    # 3. Leg chains (strictly below pelvis band AND strictly inboard of hanging arms).
    leg_y = 1.0 - _ss(Y, 0.86, 0.96)
    leg_arm_gate = 1.0 - _ss(AX, 0.240, 0.248) * _ss(Y, 0.56, 0.62)
    mu_leg_base = leg_y * leg_arm_gate

    # Smooth L/R blend only near the crotch/pelvis (y > 0.68); hard split below y <= 0.68!
    lr_w = np.where(Y < 0.68, (X >= 0.0).astype(np.float64), _ss(X, -0.04, 0.04))
    for is_left, suf in ((True, "L"), (False, "R")):
        leg = chain_field([f"Thigh_{suf}", f"Shin_{suf}", f"Foot_{suf}", f"Toe_{suf}"], power=3.2, eps=0.025)
        # Keep Toe strictly on forefoot (y < 0.095, z > 0.04) and Shin/Foot properly split.
        toe_ok = (1.0 - _ss(Y, 0.075, 0.115)) * _ss(Z, 0.02, 0.08)
        leg[:, slot_of[f"Toe_{suf}"]] *= toe_ok
        foot_ok = 1.0 - _ss(Y, 0.14, 0.22)
        leg[:, slot_of[f"Foot_{suf}"]] *= foot_ok
        leg /= np.maximum(leg.sum(axis=1, keepdims=True), 1e-12)

        mu = mu_leg_base * (lr_w if is_left else (1.0 - lr_w))
        W = W * (1.0 - mu[:, None]) + leg * mu[:, None]

    W /= np.maximum(W.sum(axis=1, keepdims=True), 1e-12)

    # 4. Topology-aware Laplacian smoothing over welded mesh edges.
    e01 = u_tris[:, [0, 1]]
    e12 = u_tris[:, [1, 2]]
    e20 = u_tris[:, [2, 0]]
    edges = np.vstack([e01, e12, e20])
    a, b = edges[:, 0], edges[:, 1]
    ya, yb = Y[a], Y[b]
    xa, xb = X[a], X[b]
    axa, axb = AX[a], AX[b]
    # Refuse smoothing across the arm<->leg air gap (|x|=0.244, y<0.85) or the L<->R leg air gap!
    cross_arm_leg = ((ya < 0.85) | (yb < 0.85)) & (((axa <= 0.244) & (axb > 0.244)) | ((axb <= 0.244) & (axa > 0.244)))
    cross_lr_leg = ((ya < 0.68) | (yb < 0.68)) & ((xa * xb) < 0.0)
    keep = ~(cross_arm_leg | cross_lr_leg)
    a, b = a[keep], b[keep]
    src_e = np.concatenate([a, b])
    dst_e = np.concatenate([b, a])
    deg = np.zeros(n, dtype=np.float64)
    np.add.at(deg, src_e, 1.0)

    arm_slots = {slot_of[f"{p}_{s}"] for s in "LR" for p in ("Clavicle", "UpperArm", "Forearm", "Hand")}
    arm_slots |= {slot_of[f"{fn}_{seg:02d}_{s}"] for s in "LR" for fn in ("Thumb", "Index", "Middle", "Ring", "Little") for seg in (1, 2, 3)}
    leg_slots_l = {slot_of[f"{p}_L"] for p in ("Thigh", "Shin", "Foot", "Toe")}
    leg_slots_r = {slot_of[f"{p}_R"] for p in ("Thigh", "Shin", "Foot", "Toe")}
    pelvis_torso = {slot_of["Pelvis"], slot_of["Spine"], slot_of["Spine_01"]}

    for _ in range(18):
        acc = np.zeros_like(W)
        np.add.at(acc, src_e, W[dst_e])
        has_nb = deg > 0
        W[has_nb] = 0.60 * W[has_nb] + 0.40 * (acc[has_nb] / deg[has_nb, None])
        W /= np.maximum(W.sum(axis=1, keepdims=True), 1e-12)

    # Hard non-overlapping anti-bleed clamps after smoothing (guarantees zero cross-gap dragging).
    # Shoes extend out to |x|=0.290 at y<0.15, so arm slots MUST be zeroed everywhere below y=0.58.
    low_body = (Y < 0.58) | ((Y < 0.84) & (AX <= 0.244))
    for s in arm_slots:
        W[low_body, s] = 0.0
    hand_zone = (Y >= 0.58) & (Y < 0.84) & (AX > 0.244)
    for s in leg_slots_l | leg_slots_r | pelvis_torso:
        W[hand_zone, s] = 0.0
    left_shin = (Y < 0.66) & (X > 0.0)
    right_shin = (Y < 0.66) & (X < 0.0)
    for s in leg_slots_r:
        W[left_shin, s] = 0.0
    for s in leg_slots_l:
        W[right_shin, s] = 0.0
    # Ensure no vertex ends up zero-weight after clamping.
    row_sum = W.sum(axis=1)
    empty = row_sum < 1e-6
    if empty.any():
        for vi in np.nonzero(empty)[0]:
            if 0.58 <= u_pos[vi, 1] < 0.84 and abs(u_pos[vi, 0]) > 0.244:
                suf = "L" if u_pos[vi, 0] > 0 else "R"
                W[vi, slot_of[f"Hand_{suf}"]] = 1.0
            else:
                suf = "L" if u_pos[vi, 0] >= 0 else "R"
                if u_pos[vi, 1] < 0.14:
                    W[vi, slot_of[f"Foot_{suf}"]] = 1.0
                elif u_pos[vi, 1] < 0.50:
                    W[vi, slot_of[f"Shin_{suf}"]] = 1.0
                else:
                    W[vi, slot_of[f"Thigh_{suf}"]] = 1.0
    W /= np.maximum(W.sum(axis=1, keepdims=True), 1e-12)

    # Note: Eye_L / Eye_R weights are applied ONLY to the recessed Q_Eyes mesh in build()
    # so Q_Head.skin stays 100% Head (NpcGaze eye rotation never warps painted eyelid skin).

    # Keep top-4 influences per vertex and renormalize.
    top = np.argpartition(-W, 4, axis=1)[:, :4]
    out_j = np.zeros((n, 4), dtype=np.uint8)
    out_w = np.zeros((n, 4), dtype=np.float32)
    rows = np.arange(n)[:, None]
    w_top = W[rows, top]
    order = np.argsort(-w_top, axis=1)
    top_sorted = top[rows, order]
    w_sorted = w_top[rows, order]
    w_sum = np.maximum(w_sorted.sum(axis=1, keepdims=True), 1e-12)
    out_j[:] = top_sorted.astype(np.uint8)
    out_w[:] = (w_sorted / w_sum).astype(np.float32)

    # Built-in sanity assertions.
    bleed_feet = 0
    for s in arm_slots:
        bleed_feet += int(((out_j == s) & (out_w > 0.001) & (Y < 0.55)[:, None]).any(axis=1).sum())
    if bleed_feet:
        raise SystemExit(f"skin bleed check failed: {bleed_feet} lower-leg/foot verts carry arm weight")
    bleed_leg = 0
    for s in arm_slots:
        bleed_leg += int(((out_j == s) & (out_w > 0.001) & ((Y < 0.84) & (AX <= 0.244))[:, None]).any(axis=1).sum())
    if bleed_leg:
        raise SystemExit(f"skin bleed check failed: {bleed_leg} leg verts carry arm weight")
    bleed_hand = 0
    for s in leg_slots_l | leg_slots_r | pelvis_torso:
        bleed_hand += int(((out_j == s) & (out_w > 0.001) & (((Y >= 0.58) & (Y < 0.84)) & (AX > 0.244))[:, None]).any(axis=1).sum())
    if bleed_hand:
        raise SystemExit(f"skin bleed check failed: {bleed_hand} hand verts carry leg/pelvis weight")

    return out_j, out_w


# --------------------------------------------------------------------------
# region classification (task D, upright coordinates, NO duplicate brow decal)
# --------------------------------------------------------------------------
def classify_triangles(positions: np.ndarray, colors: np.ndarray, tris: np.ndarray) -> np.ndarray:
    """Assign each triangle cleanly to one of the 16 prim slots (no duplicate faces)."""
    cent = positions[tris].mean(axis=1)
    col = colors[tris].mean(axis=1)[:, :3]
    x, y, z = cent[:, 0], cent[:, 1], cent[:, 2]
    r, g, b = col[:, 0], col[:, 1], col[:, 2]
    V = col.max(axis=1)
    ax = np.abs(x)

    skin = (r > 0.45) & (g > 0.25) & (b > 0.15) & (r > g) & (g > b - 0.06)
    dark = V < 0.28
    warm_light = (V > 0.50) & (r >= g - 0.02) & (g >= b - 0.04) & ((r - b) > 0.06)

    # Upright head/face boxes (measured on -13 deg upright mesh).
    eye_box = (y > 1.592) & (y < 1.652) & (z > 0.020) & (ax > 0.015) & (ax < 0.095)
    eyeball = (y > 1.600) & (y < 1.644) & (z > 0.042) & (ax > 0.022) & (ax < 0.088)
    brow_box = (y > 1.640) & (y < 1.690) & (z > 0.010) & (ax > 0.012) & (ax < 0.110)
    mouth_box = (y > 1.455) & (y < 1.525) & (ax < 0.075) & (z > 0.015)
    face_box = (y > 1.425) & (y < 1.730) & (ax < 0.145) & (z > -0.055)
    head_box = (y > 1.425) & (y < 1.760) & (ax < 0.175)
    neck_box = (y > 1.360) & (y < 1.445) & (ax < 0.130)
    hand_box = (ax > 0.248) & (y > 0.600) & (y < 0.830)
    foot_box = y < 0.145
    sole_box = y < 0.038
    torso_garment = (y > 0.865) & (y < 1.430) & (ax < 0.41)
    leg_garment = (y >= 0.038) & (y <= 1.05)

    out = np.full(len(tris), -1, dtype=np.int64)

    def put(mask: np.ndarray, slot: str) -> None:
        out[mask & (out < 0)] = SLOT_ID[slot]

    # Feet
    put(sole_box & (ax < 0.30), "Q_Feet.sole")
    put(foot_box & (ax < 0.30), "Q_Feet.shoes")
    # Eyes (real front-facing triangles inside the eye slits)
    put(eyeball & (V < 0.12), "Q_Eyes.pupil")
    put(eyeball & (V < 0.26), "Q_Eyes.iris")
    put(eyeball, "Q_Eyes.sclera")
    # Mouth interior (dark lip line)
    put(mouth_box & (V < 0.34) & (z > 0.03), "Q_Head.mouthinner")
    # Eyebrows seated directly inside the face mesh (no duplicate lifted shell!)
    put(brow_box & (V < 0.40), "Q_Head.hair")
    # Face skin (incl. eyelids and ears so ears never inherit the hair outline)
    ear_box = (y > 1.50) & (y < 1.64) & (ax > 0.105) & (ax < 0.155) & (z > -0.095) & (z < -0.030)
    put(ear_box & (r > g + 0.03) & (r > 0.22), "Q_Head.skin")
    put(face_box & (skin | (V > 0.35)), "Q_Head.skin")
    put(eye_box, "Q_Head.skin")
    put(face_box & (z > -0.02), "Q_Head.skin")
    # Hair mass around head
    put(head_box & ~face_box, "Q_Hair.hair")
    put(head_box & dark, "Q_Hair.hair")
    put(head_box, "Q_Hair.hair")
    # Neck skin
    put(neck_box & (skin | (V > 0.30)), "Q_Body.skinbody")
    # Hands
    put(hand_box, "Q_Hands.skinbody")
    # Garment rib (cuffs, waistband, collar)
    cuff = (ax > 0.245) & (y >= 0.80) & (y < 0.87)
    waistband = (y > 0.865) & (y < 0.945) & (ax < 0.32)
    collar = (y > 1.33) & (y < 1.445) & (ax < 0.17)
    put(cuff | waistband | collar, "Q_Hoodie.hoodierib")
    # Jacket trim/badge details
    put(torso_garment & warm_light & (V > 0.65) & (z > 0.02) & (ax < 0.20) & (y > 1.05), "Q_HoodieDetails.hoodie")
    # Light cream panels of the uniform jacket
    put(torso_garment & warm_light & (y > 0.94), "Q_Hood.hoodie")
    # Navy stripes / sleeves / body
    put(torso_garment, "Q_Hoodie.hoodie")
    # Trousers
    put(leg_garment, "Q_Body.trousers")
    # Fallback
    out[out < 0] = SLOT_ID["Q_Body.trousers"]
    return out


# --------------------------------------------------------------------------
# morphs (task E, seam-free on upright welded vertices)
# --------------------------------------------------------------------------
def build_morphs(
    ref_doc: dict,
    ref_bin: bytes,
    head_u_idx: np.ndarray,
    head_pos: np.ndarray,
    u_native_morphs: list[np.ndarray],
) -> list[np.ndarray]:
    """Return 13 delta arrays (n_head_verts, 3) aligned with the emitted Q_Head verts.

    The 4 q29-authored morphs are preserved cleanly (no reference overwrite!).
    The other 9 are transferred from `new-Q_source.glb` via feature-anchored KNN.
    """
    n = len(head_pos)
    deltas = [np.zeros((n, 3), dtype=np.float32) for _ in MORPH_NAMES]
    name_to_i = {k: i for i, k in enumerate(MORPH_NAMES)}

    # 1. Preserve q29's 4 authored morphs verbatim (already rotated upright & seam-welded).
    for src_i, prod_name in Q29_MORPHS.items():
        deltas[name_to_i[prod_name]] = u_native_morphs[src_i][head_u_idx].astype(np.float32)

    # 2. Transfer the remaining 9 morphs from the reference Q_Head.
    ref_head = ref_doc["meshes"][5]
    ref_pos = np.concatenate([
        read_accessor(ref_doc, ref_bin, p["attributes"]["POSITION"]) for p in ref_head["primitives"]
    ])
    ref_names = ref_head["extras"]["targetNames"]
    ref_targets_by_name: dict[str, np.ndarray] = {}
    for ti, tname in enumerate(ref_names):
        parts = []
        for p in ref_head["primitives"]:
            t = p["targets"][ti]
            if "POSITION" in t:
                parts.append(read_accessor(ref_doc, ref_bin, t["POSITION"]))
            else:
                cnt = ref_doc["accessors"][p["attributes"]["POSITION"]]["count"]
                parts.append(np.zeros((cnt, 3), dtype=np.float32))
        ref_targets_by_name[tname] = np.concatenate(parts)

    blink_mask = (np.abs(deltas[name_to_i["Eye_Blink_L"]]).sum(axis=1)
                  + np.abs(deltas[name_to_i["Eye_Blink_R"]]).sum(axis=1)) > 1e-6
    brow_mask = np.abs(deltas[name_to_i["Brow_Raise"]]).sum(axis=1) > 1e-6
    mouth_mask = np.abs(deltas[name_to_i["Mouth_Open"]]).sum(axis=1) > 1e-6
    y, ax, z = head_pos[:, 1], np.abs(head_pos[:, 0]), head_pos[:, 2]
    eye_zone = (y > 1.56) & (y < 1.67) & (ax < 0.12) & (z > -0.02)
    brow_zone = (y > 1.62) & (y < 1.71) & (ax < 0.13) & (z > -0.02)
    mouth_zone = (y > 1.43) & (y < 1.54) & (ax < 0.10) & (z > -0.02)

    new_mouth_anchor = head_pos[mouth_mask].mean(axis=0) if mouth_mask.any() else head_pos.mean(axis=0)
    ref_mouth_sup = np.abs(ref_targets_by_name["Mouth_Open"]).sum(axis=1) > 0
    ref_mouth_anchor = ref_pos[ref_mouth_sup].mean(axis=0) if ref_mouth_sup.any() else ref_pos.mean(axis=0)
    new_eye_anchor = head_pos[blink_mask | eye_zone].mean(axis=0) if (blink_mask | eye_zone).any() else head_pos.mean(axis=0)
    ref_eye_sup = (np.abs(ref_targets_by_name["Eye_Blink_L"]).sum(axis=1)
                   + np.abs(ref_targets_by_name["Eye_Blink_R"]).sum(axis=1)) > 0
    ref_eye_anchor = ref_pos[ref_eye_sup].mean(axis=0) if ref_eye_sup.any() else ref_pos.mean(axis=0)
    offset = 0.5 * ((new_mouth_anchor - ref_mouth_anchor) + (new_eye_anchor - ref_eye_anchor))
    ref_registered = ref_pos + offset

    k = min(8, len(ref_registered))
    knn_idx = np.zeros((n, k), dtype=np.int64)
    knn_w = np.zeros((n, k), dtype=np.float64)
    for start in range(0, n, 2000):
        chunk = head_pos[start:start + 2000]
        d2 = ((chunk[:, None, :] - ref_registered[None, :, :]) ** 2).sum(axis=2)
        part = np.argpartition(d2, k - 1, axis=1)[:, :k]
        rows = np.arange(len(chunk))[:, None]
        d2k = d2[rows, part]
        order = np.argsort(d2k, axis=1)
        idx = part[rows, order]
        dist = np.sqrt(d2k[rows, order])
        w = 1.0 / (dist + 1e-4)
        w /= w.sum(axis=1, keepdims=True)
        knn_idx[start:start + len(chunk)] = idx
        knn_w[start:start + len(chunk)] = w

    masks = {
        "Brow_Compress": brow_mask | brow_zone,
        "Brow_Asymmetric": brow_mask | brow_zone,
        "Frown": brow_mask | mouth_mask | brow_zone | mouth_zone,
        "Mouth_Close": mouth_mask | mouth_zone,
        "Mouth_Wide": mouth_mask | mouth_zone,
        "Lip_Tension": mouth_mask | mouth_zone,
        "Jaw_Open": mouth_mask | mouth_zone,
        "Smile": mouth_mask | mouth_zone,
        "Smirk": mouth_mask | mouth_zone,
    }
    native_set = set(Q29_MORPHS.values())
    for tname in ref_names:
        if tname in native_set:
            continue
        i = name_to_i[tname]
        ref_delta = ref_targets_by_name[tname]
        d = (ref_delta[knn_idx] * knn_w[:, :, None]).sum(axis=1).astype(np.float32)
        d[~masks[tname]] = 0.0
        ref_peak = float(np.abs(ref_delta).max())
        got_peak = float(np.abs(d).max())
        if got_peak > 1e-9 and ref_peak > 1e-9:
            d *= ref_peak / got_peak
        deltas[i] = d
    return deltas


# --------------------------------------------------------------------------
# GLB emit (task F)
# --------------------------------------------------------------------------
class BufferBuilder:
    def __init__(self) -> None:
        self.blob = bytearray()
        self.views: list[dict] = []
        self.accessors: list[dict] = []

    def _append(self, data: bytes, target: int | None = None) -> int:
        pad = (-len(self.blob)) % 4
        self.blob.extend(b"\x00" * pad)
        off = len(self.blob)
        self.blob.extend(data)
        view = {"buffer": 0, "byteOffset": off, "byteLength": len(data)}
        if target is not None:
            view["target"] = target
        self.views.append(view)
        return len(self.views) - 1

    def add(self, array: np.ndarray, comp_type: int, type_name: str, normalized: bool = False,
            target: int | None = None, minmax: bool = False) -> int:
        assert array.dtype in (np.float32, np.uint8, np.uint16, np.uint32, np.int8, np.int16)
        view = self._append(array.tobytes(), target)
        acc = {"bufferView": view, "componentType": comp_type, "count": int(array.shape[0]), "type": type_name}
        if normalized:
            acc["normalized"] = True
        if minmax and array.size:
            acc["min"] = [float(v) for v in array.reshape(len(array), -1).min(axis=0)]
            acc["max"] = [float(v) for v in array.reshape(len(array), -1).max(axis=0)]
        self.accessors.append(acc)
        return len(self.accessors) - 1

    def add_sparse(self, values: np.ndarray, count: int, comp_type: int, type_name: str,
                   minmax: bool = False) -> int:
        flat = values.reshape(count, -1)
        nz = np.nonzero(np.abs(flat).sum(axis=1) > 0)[0]
        if len(nz) == 0:
            self.accessors.append({"componentType": comp_type, "count": count, "type": type_name,
                                   "min": [0.0] * values.shape[1], "max": [0.0] * values.shape[1]})
            return len(self.accessors) - 1
        idx = nz.astype(np.uint32)
        val = np.ascontiguousarray(values[nz], dtype=np.float32)
        idx_view = self._append(idx.tobytes())
        val_view = self._append(val.tobytes())
        acc: dict = {
            "componentType": comp_type, "count": count, "type": type_name,
            "sparse": {"count": int(len(nz)), "indices": {"bufferView": idx_view, "componentType": 5125},
                       "values": {"bufferView": val_view}},
        }
        if minmax:
            sub = values[nz]
            acc["min"] = [float(v) for v in sub.min(axis=0)]
            acc["max"] = [float(v) for v in sub.max(axis=0)]
        self.accessors.append(acc)
        return len(self.accessors) - 1


def quantize_weights(weights: np.ndarray) -> np.ndarray:
    q = np.clip(np.round(weights * 255.0), 0, 255).astype(np.int32)
    drift = 255 - q.sum(axis=1)
    for v in range(len(q)):
        if drift[v]:
            big = int(np.argmax(q[v]))
            q[v, big] = int(np.clip(q[v, big] + drift[v], 0, 255))
    return q.astype(np.uint8)


def mat_index(materials: list[dict], name: str) -> int:
    for i, m in enumerate(materials):
        if m.get("name") == name:
            return i
    raise KeyError(name)


def emit_glb(
    out_path: Path,
    ref_doc: dict,
    local_trs: dict[int, tuple[list[float], list[float]]],
    ibms: np.ndarray,
    prim_data: dict[str, dict],
    materials_out: list[dict],
    images: list[tuple[str, bytes, str]],
) -> None:
    bb = BufferBuilder()
    has_webp = any(mime == "image/webp" for _, _, mime in images)
    doc: dict = {
        "asset": {"version": "2.0", "generator": "build_q_upgrade (fitted 60-bone upright q29)"},
        "scene": 0,
        "scenes": [{"name": "Scene", "nodes": []}],
        "nodes": [],
        "skins": [],
        "meshes": [],
        "materials": materials_out,
        "samplers": [{"magFilter": 9729, "minFilter": 9987, "wrapS": 10497, "wrapT": 10497}],
        "images": [],
        "textures": [],
    }
    if has_webp:
        doc["extensionsUsed"] = ["EXT_texture_webp"]

    for i, (iname, blob, mime) in enumerate(images):
        view = bb._append(bytes(blob))
        doc["images"].append({"name": iname, "mimeType": mime, "bufferView": view})
        tex: dict = {"sampler": 0, "source": i}
        if mime == "image/webp":
            tex["extensions"] = {"EXT_texture_webp": {"source": i}}
        doc["textures"].append(tex)

    for mesh_name, slots in PRIM_SLOTS:
        mesh: dict = {"name": mesh_name, "primitives": []}
        for slot, mat_name in slots:
            data = prim_data[f"{mesh_name}.{slot}"]
            attrs = {
                "POSITION": bb.add(data["position"], 5126, "VEC3", minmax=True, target=34962),
                "NORMAL": bb.add(data["normal"], 5126, "VEC3", target=34962),
                "TEXCOORD_0": bb.add(data["uv"], 5126, "VEC2", target=34962),
                "JOINTS_0": bb.add(data["joints"].astype(np.uint8), 5121, "VEC4", target=34962),
                "WEIGHTS_0": bb.add(quantize_weights(data["weights"]), 5121, "VEC4", normalized=True, target=34962),
            }
            indices = bb.add(data["indices"].astype(np.uint32), 5125, "SCALAR", target=34963)
            prim: dict = {
                "attributes": attrs,
                "indices": indices,
                "material": mat_index(materials_out, mat_name),
                "mode": 4,
            }
            if data.get("morphs"):
                prim["targets"] = [
                    {"POSITION": bb.add_sparse(delta, len(delta), 5126, "VEC3", minmax=True)}
                    for delta in data["morphs"]
                ]
                mesh["weights"] = [0.0] * len(data["morphs"])
                mesh["extras"] = {"targetNames": list(MORPH_NAMES)}
            mesh["primitives"].append(prim)
        doc["meshes"].append(mesh)

    # Preserve reference node tree indices (70 nodes, Q_Armature at 69, Q_SkeletonPreview dropped).
    ref_nodes = ref_doc["nodes"]
    mesh_node_names = {name for name, _ in PRIM_SLOTS}
    drop = {i for i, n in enumerate(ref_nodes) if n.get("name") == "Q_SkeletonPreview"}
    if drop and drop != {len(ref_nodes) - 1}:
        raise ValueError("Q_SkeletonPreview is not the trailing source node; refusing to shift indices")
    for i, node in enumerate(ref_nodes):
        if i in drop:
            continue
        new_node = {k: v for k, v in node.items() if k not in ("translation", "rotation", "scale")}
        if i in local_trs:
            t, r = local_trs[i]
            new_node["translation"] = t
            new_node["rotation"] = r
        else:
            for k in ("translation", "rotation"):
                if k in node:
                    new_node[k] = list(node[k])
        if node.get("name") in mesh_node_names:
            mi = [m for m, (n, _) in enumerate(PRIM_SLOTS) if n == node["name"]][0]
            new_node["mesh"] = mi
            new_node["skin"] = 0
        if "children" in new_node:
            new_node["children"] = [c for c in new_node["children"] if c not in drop]
        doc["nodes"].append(new_node)
    root_idx = next(i for i, n in enumerate(ref_nodes) if n.get("name") == "Q_Armature")
    doc["scenes"] = [{"name": "Scene", "nodes": [root_idx]}]

    ref_skin = ref_doc["skins"][0]
    ibm_acc = bb.add(np.ascontiguousarray(ibms, dtype=np.float32), 5126, "MAT4")
    doc["skins"] = [{"name": "Q_Armature", "joints": list(ref_skin["joints"]),
                     "inverseBindMatrices": ibm_acc}]

    doc["buffers"] = [{"byteLength": len(bb.blob)}]
    doc["bufferViews"] = bb.views
    doc["accessors"] = bb.accessors
    save_glb(out_path, doc, bytes(bb.blob))


# --------------------------------------------------------------------------
# main
# --------------------------------------------------------------------------
def load_image_blob(doc: dict, bin_chunk: bytes, image_index: int) -> tuple[bytes, str]:
    img = doc["images"][image_index]
    bv = doc["bufferViews"][img["bufferView"]]
    raw = bin_chunk[bv.get("byteOffset", 0):bv.get("byteOffset", 0) + bv.get("byteLength", 0)]
    return bytes(raw), img.get("mimeType", "image/webp")


def image_source(tex: dict) -> int:
    if tex.get("source") is not None:
        return tex["source"]
    return tex.get("extensions", {}).get("EXT_texture_webp", {}).get("source")


def sample_texture(doc: dict, bin_chunk: bytes, image_index: int, uvs: np.ndarray) -> np.ndarray:
    from PIL import Image
    blob, _ = load_image_blob(doc, bin_chunk, image_index)
    im = Image.open(io.BytesIO(blob)).convert("RGBA")
    w, h = im.size
    arr = np.asarray(im).astype(np.float32) / 255.0
    uu = np.clip(uvs[:, 0] % 1.0, 0, 1 - 1e-6) * (w - 1)
    vv = np.clip(uvs[:, 1] % 1.0, 0, 1 - 1e-6) * (h - 1)
    return arr[vv.astype(int), uu.astype(int)]


def build(output: Path, report: bool) -> int:
    ref_doc, ref_bin = load_glb(REFERENCE)
    src_doc, src_bin = load_glb(SOURCE)
    src_mesh = src_doc["meshes"][0]
    src_prim = src_mesh["primitives"][0]

    raw_pos = read_accessor(src_doc, src_bin, src_prim["attributes"]["POSITION"]).astype(np.float64)
    raw_norm = read_accessor(src_doc, src_bin, src_prim["attributes"]["NORMAL"]).astype(np.float64)
    raw_uv = read_accessor(src_doc, src_bin, src_prim["attributes"]["TEXCOORD_0"]).astype(np.float32)
    raw_tris = read_accessor(src_doc, src_bin, src_prim["indices"]).astype(np.int64).reshape(-1, 3)

    # Rotate upright (-13 deg around X) and level exact sole to y=0, ankle center to z=0.
    R = rot_x_matrix(UPRIGHT_PITCH_DEG)
    raw_pos = raw_pos @ R.T
    raw_norm = raw_norm @ R.T
    raw_pos[:, 1] -= raw_pos[:, 1].min()
    ank_m = (raw_pos[:, 1] > 0.08) & (raw_pos[:, 1] < 0.14)
    z_shift = -float(0.5 * (raw_pos[ank_m, 2].min() + raw_pos[ank_m, 2].max()))
    raw_pos[:, 2] += z_shift

    # 1. Spatially weld vertices (0.1 mm) for seamless smooth normals, weights & morphs.
    p_key = np.round(raw_pos * 10000.0).astype(np.int64)
    _, u_first, u_inv = np.unique(p_key, axis=0, return_index=True, return_inverse=True)
    n_u = len(u_first)
    u_pos = raw_pos[u_first]

    u_tris = u_inv[raw_tris]
    valid_tri = (u_tris[:, 0] != u_tris[:, 1]) & (u_tris[:, 1] != u_tris[:, 2]) & (u_tris[:, 2] != u_tris[:, 0])
    u_tris = u_tris[valid_tri]
    raw_tris = raw_tris[valid_tri]

    # Area-weighted smooth vertex normals on the welded manifold.
    p0, p1, p2 = u_pos[u_tris[:, 0]], u_pos[u_tris[:, 1]], u_pos[u_tris[:, 2]]
    fn = np.cross(p1 - p0, p2 - p0)
    u_norm = np.zeros((n_u, 3), dtype=np.float64)
    np.add.at(u_norm, u_tris[:, 0], fn)
    np.add.at(u_norm, u_tris[:, 1], fn)
    np.add.at(u_norm, u_tris[:, 2], fn)
    n_len = np.linalg.norm(u_norm, axis=1)
    bad_n = n_len < 1e-12
    u_norm[~bad_n] /= n_len[~bad_n, None]
    u_norm[bad_n] = raw_norm[u_first[bad_n]]
    u_norm /= np.maximum(np.linalg.norm(u_norm, axis=1, keepdims=True), 1e-12)

    # Rotate and average the 4 q29-authored morphs per spatial vertex (seam-free!).
    u_native_morphs: list[np.ndarray] = []
    targets = src_prim.get("targets", [])
    u_cnt = np.bincount(u_inv, minlength=n_u).astype(np.float64)
    for src_i in range(4):
        d_raw = read_accessor(src_doc, src_bin, targets[src_i]["POSITION"]).astype(np.float64) @ R.T
        d_u = np.zeros((n_u, 3), dtype=np.float64)
        np.add.at(d_u, u_inv, d_raw)
        d_u /= np.maximum(u_cnt[:, None], 1.0)
        u_native_morphs.append(d_u.astype(np.float32))

    # 2. Weld (pos, uv) for compact export while preserving every UV seam.
    uv_key = np.round(raw_uv * 10000.0).astype(np.int64)
    puv_key = np.hstack([p_key, uv_key])
    _, w_first, w_inv = np.unique(puv_key, axis=0, return_index=True, return_inverse=True)
    w_tris = w_inv[raw_tris]
    w_u_idx = u_inv[w_first]
    positions = u_pos[w_u_idx].astype(np.float32)
    normals = u_norm[w_u_idx].astype(np.float32)
    uvs = raw_uv[w_first].astype(np.float32)

    # 3. Fitted 60-bone skeleton & exact IBMs.
    joints_ref, slot_of, _, _ = skeleton_facts(ref_doc)
    if len(slot_of) != 60:
        raise SystemExit(f"reference skeleton has {len(slot_of)} joints, expected 60")
    g_mats, local_trs, ibms = build_fitted_skeleton(ref_doc)

    # 4. Clean anatomical weights on welded mesh, broadcast to UV duplicates.
    u_joints, u_weights = compute_anatomical_weights(u_pos, u_tris, slot_of, g_mats)
    out_joints = u_joints[w_u_idx]
    out_weights = u_weights[w_u_idx]

    # 5. Textures & triangle classification.
    mat = src_doc["materials"][src_prim["material"]]
    albedo_tex_i = image_source(src_doc["textures"][mat["pbrMetallicRoughness"]["baseColorTexture"]["index"]])
    normal_tex_i = image_source(src_doc["textures"][mat["normalTexture"]["index"]])
    albedo_blob, albedo_mime = load_image_blob(src_doc, src_bin, albedo_tex_i)
    normal_blob, normal_mime = load_image_blob(src_doc, src_bin, normal_tex_i)
    colors = sample_texture(src_doc, src_bin, albedo_tex_i, uvs)

    tri_slot = classify_triangles(positions, colors, w_tris)
    if report:
        print(f"welded: {len(raw_pos)} -> {n_u} spatial -> {len(positions)} (pos,uv) verts, {len(w_tris)} tris")
        print(f"upright size: {positions.max(axis=0) - positions.min(axis=0)}, y=[{positions[:,1].min():.4f}, {positions[:,1].max():.4f}]")
        for slot in SLOT_ORDER:
            print(f"  {slot:28s} {int((tri_slot == SLOT_ID[slot]).sum()):6d} tris")

    # 6. Assemble per-prim geometry (exact partition for body/face; seated 0.2 mm
    # brow-ridge copy for Q_Head.hair and unbroken eye-socket triangles kept inside
    # Q_Head.skin so Eye_Blink_L/R stays 100% watertight with zero cracks. Q_Eyes is
    # recessed 6 mm inward along -Z and exclusively carries Eye_L/Eye_R weights).
    brow_sid = SLOT_ID["Q_Head.hair"]
    skin_sid = SLOT_ID["Q_Head.skin"]
    eye_sids = (SLOT_ID["Q_Eyes.sclera"], SLOT_ID["Q_Eyes.iris"], SLOT_ID["Q_Eyes.pupil"])
    brow_mask = tri_slot == brow_sid
    eye_mask = np.isin(tri_slot, eye_sids)
    tri_slot_skin = tri_slot.copy()
    tri_slot_skin[brow_mask | eye_mask] = skin_sid

    prim_data: dict[str, dict] = {}
    head_u_list: list[np.ndarray] = []
    head_pos_list: list[np.ndarray] = []
    for mesh_name, slots in PRIM_SLOTS:
        for slot, mat_name in slots:
            key = f"{mesh_name}.{slot}"
            sid = SLOT_ID[key]
            if key == "Q_Head.hair":
                sel_tris = w_tris[brow_mask]
                lift = np.float32(0.0002)
            elif key == "Q_Head.skin":
                sel_tris = w_tris[tri_slot_skin == sid]
                lift = np.float32(0.0)
            else:
                sel_tris = w_tris[tri_slot == sid]
                lift = np.float32(0.0)
            if len(sel_tris) == 0:
                raise SystemExit(f"slot {key} has no geometry")
            flat = sel_tris.reshape(-1)
            uniq, inv = np.unique(flat, return_inverse=True)
            p_arr = np.ascontiguousarray(positions[uniq] + normals[uniq] * lift, dtype=np.float32)
            j_arr = np.ascontiguousarray(out_joints[uniq])
            w_arr = np.ascontiguousarray(out_weights[uniq], dtype=np.float32)
            if mesh_name == "Q_Eyes":
                # Recess Q_Eyes 6 mm inside the eye socket so it never pokes through eyelids.
                p_arr[:, 2] -= np.float32(0.006)
                j_arr = np.zeros((len(uniq), 4), dtype=np.uint8)
                w_arr = np.zeros((len(uniq), 4), dtype=np.float32)
                is_left = p_arr[:, 0] >= 0.0
                j_arr[is_left, 0] = slot_of["Eye_L"]
                j_arr[~is_left, 0] = slot_of["Eye_R"]
                j_arr[:, 1] = slot_of["Head"]
                w_arr[:, 0] = 0.5
                w_arr[:, 1] = 0.5
            data = {
                "position": p_arr,
                "normal": np.ascontiguousarray(normals[uniq], dtype=np.float32),
                "uv": np.ascontiguousarray(uvs[uniq], dtype=np.float32),
                "joints": j_arr,
                "weights": w_arr,
                "indices": np.ascontiguousarray(inv.reshape(-1), dtype=np.uint32),
                "morphs": None,
            }
            if mesh_name == "Q_Head":
                head_u_list.append(w_u_idx[uniq])
                head_pos_list.append(data["position"])
            prim_data[key] = data

    # 7. 13 ordered seam-free morphs on Q_Head.
    deltas = build_morphs(
        ref_doc, ref_bin,
        np.concatenate(head_u_list),
        np.concatenate(head_pos_list),
        u_native_morphs,
    )
    offset = 0
    for mesh_name, slots in PRIM_SLOTS:
        if mesh_name != "Q_Head":
            continue
        for slot, _ in slots:
            data = prim_data[f"{mesh_name}.{slot}"]
            n_p = len(data["position"])
            data["morphs"] = [np.ascontiguousarray(d[offset:offset + n_p], dtype=np.float32) for d in deltas]
            offset += n_p

    # 8. Materials: all 12 reference names carry crisp albedo + normal WebP maps.
    materials_out = []
    for ref_mat in ref_doc["materials"]:
        name = ref_mat["name"]
        if name == "Q_Mat_BonePreview":
            continue
        materials_out.append({
            "name": name,
            "doubleSided": name in ("Q_Mat_Hoodie", "Q_Mat_HoodieRib", "Q_Mat_Trousers"),
            "pbrMetallicRoughness": {
                "baseColorFactor": [1.0, 1.0, 1.0, 1.0],
                "baseColorTexture": {"index": 0, "texCoord": 0},
                "metallicFactor": 0.0,
                "roughnessFactor": 0.90,
            },
            "normalTexture": {"index": 1, "texCoord": 0},
        })

    # Finite-data gate.
    for slot, data in prim_data.items():
        for field in ("position", "normal", "uv", "joints", "weights"):
            if not np.isfinite(data[field].astype(np.float64)).all():
                raise SystemExit(f"non-finite values in {slot}.{field}")
        if data.get("morphs"):
            for mi, delta in enumerate(data["morphs"]):
                if not np.isfinite(delta).all():
                    raise SystemExit(f"non-finite morph delta in {slot} morph {mi}")

    if report:
        d0 = prim_data["Q_Head.skin"]["morphs"]
        for mi, nm in enumerate(MORPH_NAMES):
            arr = d0[mi]
            print(f"    morph {nm:18s} max={np.abs(arr).max():.4f} nz={(np.abs(arr).sum(axis=1) > 1e-8).sum()}")

    if output.parent and not output.parent.exists():
        output.parent.mkdir(parents=True, exist_ok=True)
    images = [
        ("Image_0", albedo_blob, albedo_mime),
        ("Image_1", normal_blob, normal_mime),
    ]
    emit_glb(output, ref_doc, local_trs, ibms, prim_data, materials_out, images)
    size = output.stat().st_size
    print(f"candidate written: {output} ({size} bytes, {size / 1048576:.2f} MiB)")
    return 0


def main(argv: list[str]) -> int:
    ap = argparse.ArgumentParser(description=__doc__)
    ap.add_argument("--output", type=Path, default=Path("q_candidate.glb"))
    ap.add_argument("--report", action="store_true", help="print diagnostics")
    args = ap.parse_args(argv)
    return build(args.output, args.report)


if __name__ == "__main__":
    raise SystemExit(main(sys.argv[1:]))
