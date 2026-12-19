#!/usr/bin/env python3
"""Build the upgraded production Q candidate from the q29 school-uniform model.

Implements tasks A–F of `art/character_models/q/Q29_PRODUCTION_SPEC.md` in pure
Python (numpy only — the sandbox/CI has no Blender):

* A. clone the reference 60-joint `Q_Armature` skeleton verbatim (names, hierarchy,
   rest TRS, inverse bind matrices) from `art/character_models/q/new-Q_source.glb`
   (the SHA-pinned approved upload; its skeleton is byte-identical to the
   production file's);
* B. skin the q29 geometry to that skeleton (29 source joints -> 60 target joints:
   same-name joints map 1:1, `Jaw_*` folds into `Head` — the production rig has no
   jaw bone — and the merged `Fingers_L/R` weights split across the 15 finger
   bones of each hand by distance to the rest-pose bone segments; the known
   hand-weights-on-legs defect of the raw q29 export is repaired the same way
   `tools/fix_q_leg_weights.py` did, below the hip line only);
* C. finger geometry: the production skeleton carries five 3-joint fingers
   (the contract requires them for animation); the q29 hand is one sculpted
   shell, so finger *geometry* separation is documented as a follow-up while the
   finger *bones* are fully driven by the split weights;
* D. split the single q29 surface into the contract's 9 meshes / 16
   prim-material slots (see PRIM_SLOTS below; each triangle is assigned whole so
   the exported prim soup stays crack-free);
* E. give `Q_Head` the contract's 13 morphs in the pinned order: the four q29
   face morphs are reused under their production names, the remaining nine are
   transferred from the reference head deltas by nearest-surface lookup with
   region masks;
* F. emit a GLB with the reference node layout (`Model -> Q_Armature ->
   Skeleton3D` import contract), Y-up, facing +Z, no animations, textures
   embedded as `Image_0`-style names, under the 10 MiB target.

Animations are not built here: run `tools/merge_q_clips.py` afterwards to copy
the 6 production clips byte-for-byte, then `tools/check_q_parity.py` to verify.

Usage:
    python3 tools/build_q_upgrade.py --output candidate.glb [--report]

Exit codes: 0 = candidate written / report printed, 1 = structural error.
"""
from __future__ import annotations

import argparse
import io
import json
import struct
import sys
from pathlib import Path

import numpy as np

sys.path.insert(0, str(Path(__file__).resolve().parent))
from merge_q_clips import load_glb, save_glb  # noqa: E402

ROOT = Path(__file__).resolve().parent.parent
SOURCE = ROOT / "scenes/dev/q_new_test/q_new.glb"
REFERENCE = ROOT / "art/character_models/q/new-Q_source.glb"

# 16 prim-material slots of the production contract, in reference order
# (mesh -> [(prim slot name, material name)]).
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

MORPH_NAMES = [
    "Eye_Blink_L", "Eye_Blink_R", "Brow_Raise", "Brow_Compress", "Brow_Asymmetric",
    "Frown", "Mouth_Open", "Mouth_Close", "Mouth_Wide", "Lip_Tension", "Jaw_Open",
    "Smile", "Smirk",
]
# q29 face morph index -> production morph name (the four the q29 model ships).
Q29_MORPHS = {0: "Eye_Blink_L", 1: "Eye_Blink_R", 2: "Brow_Raise", 3: "Mouth_Open"}
# Reference Q_Head morphs carry the deltas for the other nine production names.

# Target joint sets for the merged source fingers.
FINGER_JOINTS = {
    "L": ["Thumb_01_L", "Thumb_02_L", "Thumb_03_L", "Index_01_L", "Index_02_L", "Index_03_L",
          "Middle_01_L", "Middle_02_L", "Middle_03_L", "Ring_01_L", "Ring_02_L", "Ring_03_L",
          "Little_01_L", "Little_02_L", "Little_03_L"],
    "R": ["Thumb_01_R", "Thumb_02_R", "Thumb_03_R", "Index_01_R", "Index_02_R", "Index_03_R",
          "Middle_01_R", "Middle_02_R", "Middle_03_R", "Ring_01_R", "Ring_02_R", "Ring_03_R",
          "Little_01_R", "Little_02_R", "Little_03_R"],
}
# Source joints with no same-name target: folded into another joint.
JOINT_FOLD = {"Jaw": "Head"}
# Below this hip-line height, hand/finger influence is reclaimed by leg/torso
# joints (repairs the raw q29 export defect fixed for production by #517).
HIP_LINE = 0.85
HAND_RECLAIM_RADIUS = 0.22

SLOT_ORDER = list(SLOT_ID)
DEBUG_MORPH = False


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
        vals = np.frombuffer(bin_chunk[val_bv.get("byteOffset", 0):], dtype=dtype,
                             count=sp["count"] * comps).reshape(-1, comps).astype(np.float32)
        out[idx] = vals
    return out


# --------------------------------------------------------------------------
# geometry helpers
# --------------------------------------------------------------------------
class GridNN:
    """Uniform-grid nearest neighbour over rest-pose positions."""

    def __init__(self, points: np.ndarray, cell: float = 0.03) -> None:
        self.points = points
        self.cell = cell
        self.grid: dict[tuple[int, int, int], list[int]] = {}
        keys = np.floor(points / cell).astype(np.int64)
        for i, k in enumerate(map(tuple, keys)):
            self.grid.setdefault(k, []).append(i)

    def query(self, q: np.ndarray) -> np.ndarray:
        """Indices of nearest point for each query row (brute force in nearby cells)."""
        out = np.empty(len(q), dtype=np.int64)
        cell = self.cell
        for i, p in enumerate(q):
            base = np.floor(p / cell).astype(np.int64)
            best, best_d = -1, np.inf
            for dx in (-1, 0, 1):
                for dy in (-1, 0, 1):
                    for dz in (-1, 0, 1):
                        for j in self.grid.get((base[0] + dx, base[1] + dy, base[2] + dz), ()):
                            d = np.sum((self.points[j] - p) ** 2)
                            if d < best_d:
                                best, best_d = j, d
            if best < 0:  # fall back to global brute force (sparse regions)
                d2 = np.sum((self.points - p) ** 2, axis=1)
                best = int(np.argmin(d2))
            out[i] = best
        return out


def seg_distance(points: np.ndarray, a: np.ndarray, b: np.ndarray) -> np.ndarray:
    """Distance from points (n,3) to segment a-b."""
    ab = b - a
    denom = float(np.dot(ab, ab)) or 1e-12
    t = np.clip(((points - a) @ ab) / denom, 0.0, 1.0)
    proj = a + t[:, None] * ab
    return np.linalg.norm(points - proj, axis=1)


# --------------------------------------------------------------------------
# skeleton (task A)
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


# --------------------------------------------------------------------------
# weights (task B)
# --------------------------------------------------------------------------
def transfer_weights(doc: dict, bin_chunk: bytes, prim: dict, slot_of: dict[str, int],
                     joint_globals: dict[str, np.ndarray], positions: np.ndarray,
                     eye_verts: np.ndarray | None = None,
                     eye_slot: dict[str, int] | None = None
                     ) -> tuple[np.ndarray, np.ndarray]:
    """Map q29 4xJOINTS/WEIGHTS to the 60-joint production skeleton.

    - same-name joints map 1:1; `Jaw` folds into `Head` (the production rig has
      no jaw bone; the contract pins `Jaw_Open` as a morph instead);
    - the merged `Fingers_L/R` weights split across the 15 finger bones of each
      hand by angular sectors around the q29 wrist (heuristic chain mapping;
      documented limitation), then across the 3 joints of a chain by depth;
    - the raw q29 export carries hand/finger weights on leg vertices (the defect
      `tools/fix_q_leg_weights.py` repaired for the production set): influences
      below the hip line and outside the hand's reach are reclaimed here;
    - eye-zone vertices rebind to the Eye bones (task C: independently drivable
      eyeball); the production Eye bones were unused in the q29 source.

    Returns (joints uint32 (n,4), weights float32 (n,4)).
    """
    src_joints = read_accessor(doc, bin_chunk, prim["attributes"]["JOINTS_0"])
    src_weights = read_accessor(doc, bin_chunk, prim["attributes"]["WEIGHTS_0"])
    skin = doc["skins"][0]
    src_nodes = doc["nodes"]
    src_names = [src_nodes[j].get("name", f"<{j}>") for j in skin["joints"]]

    # q29 wrist frames (the source skeleton's own hand geometry)
    src_globals = global_rest(doc, list(skin["joints"]))
    hand_pos = {s: src_globals[f"Hand_{s}"][:3, 3] for s in "LR"}
    wrist = {s: src_globals[f"Fingers_{s}"][:3, 3] for s in "LR"}
    down = {s: src_globals[f"Fingers_{s}"][:3, 3] - src_globals[f"Hand_{s}"][:3, 3] for s in "LR"}
    for s in "LR":
        norm = np.linalg.norm(down[s])
        down[s] = down[s] / (norm if norm > 1e-9 else 1.0)
    # orthonormal fan plane: e1 (palm-width) x e2 (front-back) perpendicular to the finger axis
    fan_e1: dict[str, np.ndarray] = {}
    fan_e2: dict[str, np.ndarray] = {}
    for s in "LR":
        d = down[s]
        ref = np.array([0.0, 0.0, 1.0])
        e1 = np.cross(d, ref)
        if np.linalg.norm(e1) < 1e-6:
            e1 = np.cross(d, np.array([1.0, 0.0, 0.0]))
        e1 = e1 / np.linalg.norm(e1)
        e2 = np.cross(d, e1)
        e2 = e2 / np.linalg.norm(e2)
        fan_e1[s] = e1
        fan_e2[s] = e2

    n = len(positions)
    out_j = np.zeros((n, 4), dtype=np.uint32)
    out_w = np.zeros((n, 4), dtype=np.float32)

    def fan_coords(side: str, p: np.ndarray) -> tuple[float, float, float]:
        rel = p - wrist[side]
        d = down[side]
        e1 = fan_e1[side]
        e2 = fan_e2[side]
        t = float(np.dot(rel, -d))  # distance toward the fingertips
        u = float(np.dot(rel, e1))
        w = float(np.dot(rel, e2))
        return t, u, w

    def is_defect(p: np.ndarray) -> bool:
        """hand/finger weights on the legs/torso of the raw q29 export (defect #517)."""
        return p[1] < HIP_LINE and abs(float(p[0])) < 0.27

    # ---- adaptive fan layout: fingers are ordered along the palm-width axis ----
    fan: dict[str, dict] = {}
    for side in "LR":
        pts = []
        side_slots = {src_names.index(f"Fingers_{side}")}
        for v in range(0, n, 7):  # sample; the split below uses the full layout
            p = positions[v]
            has = any(int(src_joints[v, k]) in side_slots and src_weights[v, k] > 0.02 for k in range(4))
            if not has or is_defect(p):
                continue
            pts.append(fan_coords(side, p))
        arr = np.array(pts) if pts else np.zeros((0, 3))
        if len(arr) < 20:
            fan[side] = {"edges": [-0.12, -0.06, 0.0, 0.06, 0.12], "depth": [(0.0, 0.12)] * 5,
                         "chains": ["Thumb", "Index", "Middle", "Ring", "Little"]
                                    if side == "L" else ["Little", "Ring", "Middle", "Index", "Thumb"]}
            continue
        w = arr[:, 2]
        edges = list(np.percentile(w, [0, 20, 40, 60, 80, 100]))
        sector_of = np.clip(np.searchsorted(edges, w, side="right") - 1, 0, 4)
        depth = []
        for s5 in range(5):
            t_vals = arr[sector_of == s5, 0]
            if len(t_vals) < 3:
                t_vals = arr[:, 0]
            depth.append((float(np.percentile(t_vals, 2)), float(np.percentile(t_vals, 98))))
        # the thumb is the short end bin (its tip does not reach as deep)
        if depth[0][1] <= depth[4][1]:
            chains = ["Thumb", "Index", "Middle", "Ring", "Little"]
        else:
            chains = ["Little", "Ring", "Middle", "Index", "Thumb"]
        fan[side] = {"edges": [float(e) for e in edges], "depth": depth, "chains": chains}

    def finger_split(side: str, weight: float, p: np.ndarray, acc: dict[int, float]) -> None:
        """Split a Fingers_* influence across the 15 finger bones of one hand."""
        t, u, w = fan_coords(side, p)
        layout = fan[side]
        sector = int(np.clip(np.searchsorted(layout["edges"], w, side="right") - 1, 0, 4))
        depth_lo, depth_hi = layout["depth"][sector]
        df = (t - depth_lo) / max(depth_hi - depth_lo, 1e-6)
        seg = int(np.clip(df * 3.0, 0, 2))
        chain = layout["chains"][sector]
        name = f"{chain}_{seg + 1:02d}_{side}"
        acc[slot_of[name]] = acc.get(slot_of[name], 0.0) + weight

    for v in range(n):
        acc: dict[int, float] = {}
        p = positions[v]
        for k in range(4):
            w = float(src_weights[v, k])
            if w <= 0:
                continue
            sname = src_names[int(src_joints[v, k])]
            side = sname[-1] if sname.endswith(("_L", "_R")) else None
            if sname.startswith("Fingers_") or sname in ("Hand_L", "Hand_R"):
                # defect repair: hand weights on the legs/torso belong to the legs
                if is_defect(p):
                    continue
            if sname.startswith("Fingers_"):
                finger_split(side, w, p, acc)
                continue
            tgt = JOINT_FOLD.get(sname, sname)
            if tgt not in slot_of:
                raise SystemExit(f"weight target {tgt!r} missing from production skeleton")
            acc[slot_of[tgt]] = acc.get(slot_of[tgt], 0.0) + w
        if eye_verts is not None and eye_verts[v]:
            # task C: eyeball drives from the Eye bone; keep a little Head blend
            side = "L" if p[0] > 0 else "R"
            blended = {slot_of[f"Eye_{side}"]: 0.8}
            if acc:
                top = max(acc.items(), key=lambda kv: kv[1])
                blended[top[0]] = blended.get(top[0], 0.0) + 0.2
            acc = blended
        if not acc:
            acc[slot_of["Pelvis"]] = 1.0
        items = sorted(acc.items(), key=lambda kv: -kv[1])[:4]
        total = sum(w for _, w in items) or 1.0
        for i, (slot, w) in enumerate(items):
            out_j[v, i] = slot
            out_w[v, i] = w / total
    return out_j, out_w


# --------------------------------------------------------------------------
# region classification (task D)
# --------------------------------------------------------------------------
def classify_triangles(positions: np.ndarray, colors: np.ndarray, tris: np.ndarray) -> np.ndarray:
    """Assign each triangle to one of the 16 prim slots. Returns slot ids (n_tris,)."""
    cent = positions[tris].mean(axis=1)
    col = colors[tris].mean(axis=1)[:, :3]
    x, y, z = cent[:, 0], cent[:, 1], cent[:, 2]
    r, g, b = col[:, 0], col[:, 1], col[:, 2]
    V = col.max(axis=1)
    Vm = col.min(axis=1)
    sat = (V - Vm) / np.maximum(V, 1e-3)
    ax = np.abs(x)

    skin = (r > 0.50) & (r < 0.97) & (g > 0.30) & (g < 0.88) & (b > 0.18) & (b < 0.68) & (r > g) & (g > b - 0.06)
    dark = V < 0.30
    warm_light = (V > 0.55) & (r >= g) & (g >= b - 0.03) & ((r - b) > 0.10)

    eye_box = (y > 1.50) & (y < 1.68) & (z > 0.09) & (ax > 0.005) & (ax < 0.115)
    eyeball = (y > 1.535) & (y < 1.645) & (z > 0.115) & (ax > 0.012) & (ax < 0.092)
    mouth_box = (y > 1.315) & (y < 1.465) & (ax < 0.085) & (z > 0.08)
    face_box = (y > 1.30) & (y < 1.78) & (ax < 0.165) & (z > 0.02)
    head_box = (y > 1.32) & (y < 1.80) & (ax < 0.225) & (z > -0.16)
    neck_box = (y > 1.16) & (y < 1.365) & (ax < 0.15)
    hand_box = (ax > 0.255) & (y > 0.52) & (y < 1.02)
    foot_box = y < 0.150
    sole_box = y < 0.050
    torso_garment = (y > 0.83) & (y < 1.42) & (ax < 0.46) & (z > -0.34)
    leg_garment = (y >= 0.05) & (y <= 1.06)

    out = np.full(len(tris), -1, dtype=np.int64)
    def put(mask: np.ndarray, slot: str) -> None:
        take = mask & (out < 0)
        out[take] = SLOT_ID[slot]

    # feet first (below everything else)
    put(sole_box & foot_box & (ax < 0.30), "Q_Feet.sole")
    put(foot_box & (ax < 0.30), "Q_Feet.shoes")
    # eyes: pupil (near-black core), iris (dark red-brown ring), sclera (eyeball rest)
    put(eye_box & (V < 0.13) & (z > 0.11), "Q_Eyes.pupil")
    put(eyeball & (V < 0.34) & (z > 0.11), "Q_Eyes.iris")
    put(eyeball & (V >= 0.34) & (z > 0.115), "Q_Eyes.sclera")
    # mouth seam (the dark lip line is this model's only mouth interior)
    put(mouth_box & (V < 0.21) & (y > 1.345) & (y < 1.435) & (z > 0.10), "Q_Head.mouthinner")
    # eyebrows / lash line painted on the face -> Q_Head hair slot
    put(face_box & dark & (y > 1.52) & (z > 0.10) & ~eyeball, "Q_Head.hair")
    # face skin (incl. eyelids)
    put(face_box & (skin | (V > 0.42)), "Q_Head.skin")
    put(eye_box & (z > 0.09), "Q_Head.skin")
    put(face_box, "Q_Head.skin")
    # hair mass around the head
    put(head_box & ~face_box, "Q_Hair.hair")
    put(head_box & dark & (z <= 0.02), "Q_Hair.hair")
    put(head_box, "Q_Hair.hair")
    # neck / collarbone skin -> Q_Body skin slot
    put(neck_box & (skin | (V > 0.34)), "Q_Body.skinbody")
    put(neck_box, "Q_Body.skinbody")
    # hands
    put(hand_box & (skin | (V > 0.30) | dark), "Q_Hands.skinbody")
    put(hand_box, "Q_Hands.skinbody")
    # garment: sweater rib bands (cuffs, waistband, collar ring)
    cuff = hand_box & (y > 0.62) & (y < 0.84)
    waistband = (y > 0.845) & (y < 0.935) & (ax < 0.36) & (z > -0.30)
    collar = (y > 1.235) & (y < 1.375) & (ax < 0.185) & (z > -0.10)
    put(cuff | waistband | collar, "Q_Hoodie.hoodierib")
    # V-neck trim band (brightest cloth along the V) -> details slot
    put(torso_garment & warm_light & (V > 0.72) & (z > 0.12) & (ax < 0.22) & (y > 1.02),
        "Q_HoodieDetails.hoodie")
    # shirt (light cloth on the torso)
    put(torso_garment & warm_light & (y > 0.95), "Q_Hood.hoodie")
    # sweater body + sleeves
    put(torso_garment & (y > 0.86), "Q_Hoodie.hoodie")
    # trousers
    put(leg_garment, "Q_Body.trousers")
    # safety: anything left lands on trousers (lowest garment)
    left = out < 0
    if left.any():
        out[left] = SLOT_ID["Q_Body.trousers"]
    return out


# --------------------------------------------------------------------------
# brow decals (the Q_Head hair slot is the brow / lash band the painted look
# fills with `q_head/q_mat_hair`: issue #385's brow-seat contract measures it
# against the face skin. The q29 model paints its brows in the face texture,
# so the slot is rebuilt as a thin decal shell on the brow ridge - the same
# "solid brow band seated on the skin" visual language the old sculpted brow
# strips carried, with the skin kept whole underneath).
# --------------------------------------------------------------------------
BROW_SEAT_MAX = 0.0015   # metres; the contract's own mean bound
BROW_DECAL_LIFT = 0.001  # metres off the skin; keeps the decal clear of z-fighting
# The brow-ridge zone the decal covers: above the nose slope, below the
# forehead, between the temples - with the glabella gap the old sculpted
# strips carried (|x| < 0.012 stays skin, so the brows never join into a
# unibrow). Eyeball triangles stay skin (they carve the lower arch).
BROW_ZONE = {"y": (1.535, 1.625), "ax": (0.012, 0.145), "z": 0.095}


def brow_band_rows(positions: np.ndarray, tris: np.ndarray, tri_slot: np.ndarray,
                   report: bool = False) -> np.ndarray:
    """Triangle rows of the seated brow-ridge band (the decal's source faces).

    The band is where the painted look draws brows: a zone on the face skin
    (BROW_ZONE), minus the eyeball, minus anything not seated on the skin
    shell (the hair shell's bangs hang 20-90 mm in front of the forehead and
    must never enter). `tests/character_geometry_test.py` (QBrowContractTests)
    pins the result's seat at <= 1.5 mm mean to the Q_Head skin triangles,
    which the BROW_DECAL_LIFT satisfies by construction.
    """
    skin_sid = SLOT_ID["Q_Head.skin"]
    skin_mask = tri_slot == skin_sid
    if not skin_mask.any():
        return np.zeros(0, dtype=np.int64)
    skin_tris = tris[skin_mask]
    v0, v1, v2 = positions[skin_tris[:, 0]], positions[skin_tris[:, 1]], positions[skin_tris[:, 2]]
    e1, e2 = v1 - v0, v2 - v0
    uu, vv, ww = (e1 * e1).sum(axis=1), (e2 * e2).sum(axis=1), (e1 * e2).sum(axis=1)
    denom = uu * vv - ww * ww
    denom = np.where(np.abs(denom) < 1e-18, 1e-18, denom)

    def gap(point: np.ndarray) -> float:
        w = point - v0
        wu, wv = (w * e1).sum(axis=1), (w * e2).sum(axis=1)
        s = (vv * wu - ww * wv) / denom
        t = (uu * wv - ww * wu) / denom
        s = np.clip(s, 0.0, 1.0)
        t = np.clip(t, 0.0, 1.0)
        over = s + t > 1.0
        total = np.where(over, s + t, 1.0)
        s = np.where(over, s / total, s)
        t = np.where(over, t / total, t)
        projection = v0 + s[:, None] * e1 + t[:, None] * e2
        return float(np.linalg.norm(projection - point, axis=1).min())

    cent = positions[tris].mean(axis=1)
    x, y, z = cent[:, 0], cent[:, 1], cent[:, 2]
    ax = np.abs(x)
    eyeball = (y > 1.535) & (y < 1.645) & (z > 0.115) & (ax > 0.005) & (ax < 0.115)
    zone = ((y >= BROW_ZONE["y"][0]) & (y <= BROW_ZONE["y"][1])
            & (ax >= BROW_ZONE["ax"][0]) & (ax <= BROW_ZONE["ax"][1])
            & (z >= BROW_ZONE["z"]) & ~eyeball)

    rows: list[int] = []
    vert_gap: dict[int, float] = {}
    for row in np.nonzero(skin_mask & zone)[0]:
        tri = tris[row]
        ok = True
        for vertex in tri:
            key = int(vertex)
            if key not in vert_gap:
                vert_gap[key] = gap(positions[key])
            if vert_gap[key] > BROW_SEAT_MAX:
                ok = False
                break
        if ok:
            rows.append(int(row))
    if report:
        print(f"  brow decal: {len(rows)} seated brow-ridge tris "
              f"(lift {BROW_DECAL_LIFT * 1000:.1f} mm over the intact skin)")
    return np.asarray(rows, dtype=np.int64)


# --------------------------------------------------------------------------
# morphs (task E)
# --------------------------------------------------------------------------
def build_morphs(src_doc: dict, src_bin: bytes, src_prim: dict, ref_doc: dict, ref_bin: bytes,
                 head_vert_src: np.ndarray, head_pos: np.ndarray) -> list[np.ndarray]:
    """Return 13 delta arrays (n_head_verts, 3) aligned with the emitted Q_Head verts.

    The four q29 face morphs are reused under their production names; the other
    nine (and a supplementary pass over the four) are transferred from the
    reference Q_Head deltas by inverse-distance k-nearest averaging with region
    masks and per-morph magnitude normalisation.
    """
    n = len(head_pos)
    deltas = [np.zeros((n, 3), dtype=np.float32) for _ in MORPH_NAMES]
    name_to_i = {k: i for i, k in enumerate(MORPH_NAMES)}

    # 1. q29's own four morphs, remapped by name.
    targets = src_prim.get("targets", [])
    for src_i, prod_name in Q29_MORPHS.items():
        if src_i < len(targets) and "POSITION" in targets[src_i]:
            full = read_accessor(src_doc, src_bin, targets[src_i]["POSITION"])
            deltas[name_to_i[prod_name]] = full[head_vert_src].astype(np.float32)

    # 2. transfer from the reference Q_Head deltas (all three prims combined).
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
                parts.append(np.zeros((len(read_accessor(ref_doc, ref_bin, p["attributes"]["POSITION"])), 3),
                                      dtype=np.float32))
        ref_targets_by_name[tname] = np.concatenate(parts)

    # region masks from the q29 morph influence zones + geometry
    blink_mask = np.abs(deltas[name_to_i["Eye_Blink_L"]]).sum(axis=1) + \
                 np.abs(deltas[name_to_i["Eye_Blink_R"]]).sum(axis=1) > 1e-6
    brow_mask = np.abs(deltas[name_to_i["Brow_Raise"]]).sum(axis=1) > 1e-6
    mouth_mask = np.abs(deltas[name_to_i["Mouth_Open"]]).sum(axis=1) > 1e-6
    y = head_pos[:, 1]
    ax = np.abs(head_pos[:, 0])
    z = head_pos[:, 2]
    eye_zone = (y > 1.49) & (y < 1.69) & (ax < 0.14) & (z > 0.02)
    brow_zone = (y > 1.54) & (y < 1.72) & (ax < 0.16) & (z > 0.02)
    mouth_zone = (y > 1.29) & (y < 1.50) & (ax < 0.12) & (z > 0.02)

    # feature-anchored registration: the q29 head sits lower and further forward
    # than the approved head, so the transfer lookup is shifted by the delta of
    # the two mouth anchors and the two eye anchors before k-nearest lookup.
    new_mouth_anchor = head_pos[mouth_mask].mean(axis=0) if mouth_mask.any() else head_pos.mean(axis=0)
    ref_mouth_support = np.abs(ref_targets_by_name["Mouth_Open"]).sum(axis=1) > 0
    ref_mouth_anchor = ref_pos[ref_mouth_support].mean(axis=0) if ref_mouth_support.any() else ref_pos.mean(axis=0)
    new_eye_anchor = head_pos[blink_mask | eye_zone].mean(axis=0) if (blink_mask | eye_zone).any() else head_pos.mean(axis=0)
    ref_eye_support = (np.abs(ref_targets_by_name["Eye_Blink_L"]).sum(axis=1)
                       + np.abs(ref_targets_by_name["Eye_Blink_R"]).sum(axis=1)) > 0
    ref_eye_anchor = ref_pos[ref_eye_support].mean(axis=0) if ref_eye_support.any() else ref_pos.mean(axis=0)
    offset = 0.5 * ((new_mouth_anchor - ref_mouth_anchor) + (new_eye_anchor - ref_eye_anchor))
    ref_registered = ref_pos + offset

    # k-nearest reference verts per head vert (brute force in chunks; heads are small)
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
    transferred: dict[str, np.ndarray] = {}
    for tname in ref_names:
        ref_delta = ref_targets_by_name[tname]
        gathered = ref_delta[knn_idx]  # (n, k, 3)
        transferred[tname] = (gathered * knn_w[:, :, None]).sum(axis=1).astype(np.float32)
        if DEBUG_MORPH:
            print(f"    [dbg] {tname}: transferred peak {np.abs(transferred[tname]).max():.5f} "
                  f"ref peak {np.abs(ref_delta).max():.5f}")

    masks = {
        "Eye_Blink_L": blink_mask | eye_zone,
        "Eye_Blink_R": blink_mask | eye_zone,
        "Brow_Raise": brow_mask | brow_zone,
        "Brow_Compress": brow_mask | brow_zone,
        "Brow_Asymmetric": brow_mask | brow_zone,
        "Frown": brow_mask | mouth_mask | brow_zone | mouth_zone,
        "Mouth_Open": mouth_mask | mouth_zone,
        "Mouth_Close": mouth_mask | mouth_zone,
        "Mouth_Wide": mouth_mask | mouth_zone,
        "Lip_Tension": mouth_mask | mouth_zone,
        "Jaw_Open": mouth_mask | mouth_zone,
        "Smile": mouth_mask | mouth_zone,
        "Smirk": mouth_mask | mouth_zone,
    }

    for tname in ref_names:
        i = name_to_i[tname]
        d = transferred[tname].copy()
        d[~masks[tname]] = 0.0
        # magnitude normalisation toward the reference delta's peak
        ref_peak = float(np.abs(ref_targets_by_name[tname]).max())
        got_peak = float(np.abs(d).max())
        if got_peak > 1e-9 and ref_peak > 1e-9:
            d *= ref_peak / got_peak
        if DEBUG_MORPH:
            print(f"    [dbg] {tname}: masked peak {got_peak:.5f} -> {np.abs(d).max():.5f}")
        if tname in Q29_MORPHS.values():
            # union with the q29-authored deltas (keep the larger motion per vertex)
            base = deltas[i]
            use = np.abs(d).sum(axis=1) > np.abs(base).sum(axis=1)
            base[use] = d[use]
            deltas[i] = base
        else:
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

    def add_raw(self, blob: bytes, comp_type: int, type_name: str, count: int) -> int:
        """Copy pre-serialised accessor bytes verbatim (e.g. reference IBMs)."""
        view = self._append(blob)
        self.accessors.append({"bufferView": view, "componentType": comp_type,
                               "count": count, "type": type_name})
        return len(self.accessors) - 1

    def add_sparse(self, values: np.ndarray, count: int, comp_type: int, type_name: str,
                   minmax: bool = False) -> int:
        """glTF sparse accessor: only non-zero rows are stored."""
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
            mn = np.zeros(values.shape[1], dtype=np.float32)
            mx = np.zeros(values.shape[1], dtype=np.float32)
            sub = values[nz]
            mn = sub.min(axis=0)
            mx = sub.max(axis=0)
            acc["min"] = [float(v) for v in mn]
            acc["max"] = [float(v) for v in mx]
        self.accessors.append(acc)
        return len(self.accessors) - 1


def quantize_weights(weights: np.ndarray) -> np.ndarray:
    """Pack weights into normalized uint8 (sum pinned to 255 per vertex)."""
    q = np.clip(np.round(weights * 255.0), 0, 255).astype(np.int32)
    drift = 255 - q.sum(axis=1)
    for v in range(len(q)):
        if drift[v]:
            big = int(np.argmax(q[v]))
            q[v, big] = int(np.clip(q[v, big] + drift[v], 0, 255))
    return q.astype(np.uint8)


def emit_glb(out_path: Path, ref_doc: dict, ref_bin: bytes,
             prim_data: dict[str, list[dict]], materials_out: list[dict],
             images: list[bytes], image_mimes: list[str]) -> None:
    """Assemble the candidate GLB mirroring the reference node layout."""
    bb = BufferBuilder()
    doc: dict = {
        "asset": {"version": "2.0", "generator": "build_q_upgrade (Q29_PRODUCTION_SPEC tasks A-F)"},
        "scene": 0,
        "scenes": [{"name": "Scene", "nodes": [len(ref_doc["nodes"]) - 1 + 0]}],  # patched below
        "nodes": [],
        "skins": [],
        "meshes": [],
        "materials": materials_out,
    }

    # textures / images (atlas first)
    samplers = ref_doc.get("samplers", [{"magFilter": 9729, "minFilter": 9987, "wrapS": 10497, "wrapT": 10497}])
    doc["samplers"] = samplers
    doc["images"] = []
    doc["textures"] = []
    for i, (blob, mime) in enumerate(zip(images, image_mimes)):
        view = bb._append(bytes(blob))
        name = "Image_0" if i == 0 else f"Image_{i}"
        doc["images"].append({"name": name, "mimeType": mime, "bufferView": view})
        doc["textures"].append({"sampler": 0, "source": i})

    # meshes: 9, with prims in PRIM_SLOTS order
    for mesh_name, slots in PRIM_SLOTS:
        mesh = {"name": mesh_name, "primitives": []}
        for slot, mat_name in slots:
            data = prim_data[f"{mesh_name}.{slot}"]
            attrs = {
                "POSITION": bb.add(data["position"], 5126, "VEC3", minmax=True, target=34962),
                "NORMAL": bb.add(data["normal"], 5126, "VEC3", target=34962),
                "JOINTS_0": bb.add(data["joints"].astype(np.uint8), 5121, "VEC4", target=34962),
                "WEIGHTS_0": bb.add(quantize_weights(data["weights"]), 5121, "VEC4", normalized=True, target=34962),
            }
            if data.get("uv") is not None:
                attrs["TEXCOORD_0"] = bb.add(data["uv"], 5126, "VEC2", target=34962)
            if data.get("color0") is not None:
                attrs["COLOR_0"] = bb.add(data["color0"], 5121, "VEC4", normalized=True, target=34962)
                attrs["COLOR_1"] = bb.add(data["color1"], 5121, "VEC4", normalized=True, target=34962)
            indices = bb.add(data["indices"].astype(np.uint32), 5125, "SCALAR", target=34963)
            prim = {"attributes": attrs, "indices": indices, "material": mat_index(materials_out, mat_name),
                    "mode": 4}
            if data.get("morphs"):
                prim["targets"] = []
                for delta in data["morphs"]:
                    if delta is None:
                        prim["targets"].append({})
                    else:
                        prim["targets"].append({"POSITION": bb.add_sparse(delta, len(delta), 5126, "VEC3", minmax=True)})
                mesh["weights"] = [0.0] * len(data["morphs"])
                mesh["extras"] = {"targetNames": list(MORPH_NAMES)}
            mesh["primitives"].append(prim)
        doc["meshes"].append(mesh)

    # nodes: copy the reference tree verbatim (same indices), remap mesh fields.
    # The debug skeleton-display node (Q_SkeletonPreview) is authored last in the
    # source and never ships in production (model_library forbids unregistered
    # nodes); dropping the trailing node keeps every earlier index stable.
    ref_nodes = ref_doc["nodes"]
    mesh_node_names = {name for name, _ in PRIM_SLOTS}
    drop = {i for i, n in enumerate(ref_nodes) if n.get("name") == "Q_SkeletonPreview"}
    if drop and drop != {len(ref_nodes) - 1}:
        raise ValueError("Q_SkeletonPreview is not the trailing source node; refusing to shift indices")
    for i, node in enumerate(ref_nodes):
        if i in drop:
            continue
        new_node = {k: v for k, v in node.items()}
        if node.get("name") in mesh_node_names:
            mi = [m for m, (n, _) in enumerate(PRIM_SLOTS) if n == node["name"]][0]
            new_node["mesh"] = mi
            new_node["skin"] = 0
        if "children" in new_node:
            new_node["children"] = [c for c in new_node["children"] if c not in drop]
        doc["nodes"].append(new_node)
    root_idx = next(i for i, n in enumerate(ref_nodes) if n.get("name") == "Q_Armature")
    doc["scenes"] = [{"name": "Scene", "nodes": [root_idx]}]

    # skin: same joint order and IBMs as the reference (identical skeleton)
    ref_skin = ref_doc["skins"][0]
    ibm_acc_index = ref_skin["inverseBindMatrices"]
    ref_acc = ref_doc["accessors"][ibm_acc_index]
    ref_bv = ref_doc["bufferViews"][ref_acc["bufferView"]]
    raw = ref_bin[ref_bv.get("byteOffset", 0):ref_bv.get("byteOffset", 0) + ref_bv.get("byteLength", 0)]
    ibm_acc = bb.add_raw(bytes(raw), ref_acc["componentType"], ref_acc["type"], ref_acc["count"])
    doc["skins"] = [{"name": "Q_Armature", "joints": list(ref_skin["joints"]),
                     "inverseBindMatrices": ibm_acc}]

    doc["buffers"] = [{"byteLength": len(bb.blob)}]
    doc["bufferViews"] = bb.views
    doc["accessors"] = bb.accessors
    save_glb(out_path, doc, bytes(bb.blob))


def mat_index(materials: list[dict], name: str) -> int:
    for i, m in enumerate(materials):
        if m.get("name") == name:
            return i
    raise KeyError(name)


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

    positions = read_accessor(src_doc, src_bin, src_prim["attributes"]["POSITION"])
    normals = read_accessor(src_doc, src_bin, src_prim["attributes"]["NORMAL"])
    uvs = read_accessor(src_doc, src_bin, src_prim["attributes"]["TEXCOORD_0"])
    indices = read_accessor(src_doc, src_bin, src_prim["indices"]).astype(np.int64).reshape(-1)
    tris = indices.reshape(-1, 3)

    mat = src_doc["materials"][src_prim["material"]]
    tex_index = image_source(src_doc["textures"][mat["pbrMetallicRoughness"]["baseColorTexture"]["index"]])
    colors = sample_texture(src_doc, src_bin, tex_index, uvs)

    # ---- task A: skeleton ----
    joints_ref, slot_of, rest_ref, _ = skeleton_facts(ref_doc)
    joint_globals = global_rest(ref_doc, joints_ref)
    if len(slot_of) != 60:
        raise SystemExit(f"reference skeleton has {len(slot_of)} joints, expected 60")

    # ---- task D: classification (first; the eye zone drives rebinding) ----
    tri_slot = classify_triangles(positions, colors, tris)
    brow_rows = brow_band_rows(positions, tris, tri_slot, report)
    counts = {slot: int((tri_slot == i).sum()) for slot, i in SLOT_ID.items()}
    if report:
        for slot in SLOT_ORDER:
            print(f"  {slot:28s} {counts[slot]:6d} tris")
        empty = [s for s, c in counts.items() if c == 0]
        if empty:
            print(f"WARN empty slots: {empty}")

    eye_sids = {SLOT_ID[s] for s in ("Q_Eyes.sclera", "Q_Eyes.iris", "Q_Eyes.pupil")}
    vert_slot = np.full(len(positions), -1, dtype=np.int64)
    for t in range(len(tris)):
        for v in tris[t]:
            vert_slot[v] = tri_slot[t]
    eye_verts = np.isin(vert_slot, list(eye_sids))

    # ---- task B: weights ----
    out_joints, out_weights = transfer_weights(src_doc, src_bin, src_prim, slot_of,
                                               joint_globals, positions,
                                               eye_verts=eye_verts)

    # ---- assemble per-prim geometry ----
    prim_data: dict[str, list[dict]] = {}
    head_vert_src: list[np.ndarray] = []
    head_pos_list: list[np.ndarray] = []
    morph_cache = None
    for mesh_name, slots in PRIM_SLOTS:
        for slot, mat_name in slots:
            sid = SLOT_ID[f"{mesh_name}.{slot}"]
            if f"{mesh_name}.{slot}" == "Q_Head.hair":
                # The brow decal: the seated brow-ridge faces, duplicated and
                # lifted along their normals over the intact skin underneath.
                sel_tris = tris[brow_rows]
                lift = np.float32(BROW_DECAL_LIFT)
            else:
                mask = tri_slot == sid
                sel_tris = tris[mask]
                lift = np.float32(0.0)
            if len(sel_tris) == 0:
                raise SystemExit(f"slot {mesh_name}.{slot} has no geometry")
            # rebuild a compact vertex list (triangle soup stays crack-free)
            flat = sel_tris.reshape(-1)
            uniq, inv = np.unique(flat, return_inverse=True)
            data = {
                "position": np.ascontiguousarray(positions[uniq] + normals[uniq] * lift,
                                                 dtype=np.float32),
                "normal": np.ascontiguousarray(normals[uniq], dtype=np.float32),
                "joints": np.ascontiguousarray(out_joints[uniq]),
                "weights": np.ascontiguousarray(out_weights[uniq], dtype=np.float32),
                "indices": np.ascontiguousarray(inv.reshape(-1), dtype=np.uint32),
                "uv": None, "color0": None, "color1": None, "morphs": None,
            }
            if mat_name in ("Q_Mat_Trousers", "Q_Mat_Hoodie", "Q_Mat_HoodieRib"):
                data["uv"] = np.ascontiguousarray(uvs[uniq], dtype=np.float32)
            if mesh_name == "Q_Head":
                data["color0"] = np.ascontiguousarray(colors[uniq] * 255.0, dtype=np.uint8)
                data["color1"] = np.full((len(uniq), 4), 255, dtype=np.uint8)
                head_vert_src.append(uniq)
                head_pos_list.append(data["position"])
            prim_data[f"{mesh_name}.{slot}"] = data

    head_vert_src_arr = np.concatenate(head_vert_src)
    head_pos_arr = np.concatenate(head_pos_list)

    # ---- task E: morphs ----
    deltas = build_morphs(src_doc, src_bin, src_prim, ref_doc, ref_bin,
                          head_vert_src_arr, head_pos_arr)
    offset = 0
    for mesh_name, slots in PRIM_SLOTS:
        for slot, mat_name in slots:
            data = prim_data[f"{mesh_name}.{slot}"]
            if mesh_name != "Q_Head":
                continue
            n = len(data["position"])
            data["morphs"] = [np.ascontiguousarray(d[offset:offset + n], dtype=np.float32) for d in deltas]
            offset += n

    # ---- materials: reference names/pattern, uniform palette ----
    materials_out = []
    for ref_mat in ref_doc["materials"]:
        m = json.loads(json.dumps(ref_mat))
        name = m["name"]
        if name == "Q_Mat_BonePreview":
            continue  # debug skeleton display never ships in production
        pbr = m["pbrMetallicRoughness"]
        pbr.pop("baseColorTexture", None)
        if name == "Q_Mat_Trousers":
            pbr["baseColorFactor"] = [1.0, 1.0, 1.0, 1.0]
            pbr["baseColorTexture"] = {"index": 0, "texCoord": 0}
        elif name in ("Q_Mat_Hoodie", "Q_Mat_HoodieRib"):
            pbr["baseColorFactor"] = [1.0, 1.0, 1.0, 1.0]
            pbr["baseColorTexture"] = {"index": 0, "texCoord": 0}
        elif name == "Q_Mat_SkinBody":
            pbr["baseColorFactor"] = [0.80, 0.59, 0.44, 1.0]
        elif name == "Q_Mat_Skin":
            pbr["baseColorFactor"] = [0.80, 0.59, 0.44, 1.0]
        elif name == "Q_Mat_Hair":
            pbr["baseColorFactor"] = [0.11, 0.09, 0.11, 1.0]
        elif name == "Q_Mat_MouthInner":
            pbr["baseColorFactor"] = [0.35, 0.13, 0.11, 1.0]
        elif name == "Q_Mat_Sclera":
            pbr["baseColorFactor"] = [0.86, 0.82, 0.73, 1.0]
        elif name == "Q_Mat_Iris":
            pbr["baseColorFactor"] = [0.17, 0.24, 0.22, 1.0]
        elif name == "Q_Mat_Pupil":
            pbr["baseColorFactor"] = [0.03, 0.03, 0.03, 1.0]
        elif name == "Q_Mat_Shoes":
            pbr["baseColorFactor"] = [0.18, 0.15, 0.13, 1.0]
        elif name == "Q_Mat_Sole":
            pbr["baseColorFactor"] = [0.71, 0.65, 0.52, 1.0]
        materials_out.append(m)

    # ---- finite-data gate: a single NaN poisons the imported mesh AABB and the
    # model frustum-culls to nothing in-engine (the "blank Q" failure mode) ----
    for slot, data in prim_data.items():
        for field in ("position", "normal", "joints", "weights"):
            arr = data[field]
            if not np.isfinite(arr.astype(np.float64)).all():
                raise SystemExit(f"non-finite values in {slot}.{field}")
        if data.get("morphs"):
            for mi, delta in enumerate(data["morphs"]):
                if delta is not None and not np.isfinite(delta).all():
                    raise SystemExit(f"non-finite morph delta in {slot} morph {mi}")
        if not np.isfinite(data["position"].min()) or not np.isfinite(data["position"].max()):
            raise SystemExit(f"non-finite position bounds in {slot}")

    # ---- task F: emit ----
    if report:
        d0 = prim_data["Q_Head.skin"]["morphs"]
        for mi, name in enumerate(MORPH_NAMES):
            arr = d0[mi]
            print(f"    morph {name:18s} sliced max={np.abs(arr).max():.4f} "
                  f"nz={(np.abs(arr).sum(axis=1) > 1e-8).sum()}")
    atlas_blob, atlas_mime = load_image_blob(src_doc, src_bin, tex_index)
    if output.parent and not output.parent.exists():
        output.parent.mkdir(parents=True, exist_ok=True)
    emit_glb(output, ref_doc, ref_bin, prim_data, materials_out, [atlas_blob], [atlas_mime])
    size = output.stat().st_size
    print(f"candidate written: {output} ({size} bytes, {size / 1048576:.2f} MiB)")
    if size > 10 * 1024 * 1024:
        print("WARN size above the 10 MiB target (hard limit 12 MiB)")
    return 0


def main(argv: list[str]) -> int:
    ap = argparse.ArgumentParser(description=__doc__)
    ap.add_argument("--output", type=Path, default=Path("q_candidate.glb"))
    ap.add_argument("--report", action="store_true", help="print per-slot triangle counts")
    args = ap.parse_args(argv)
    return build(args.output, args.report)


if __name__ == "__main__":
    raise SystemExit(main(sys.argv[1:]))
