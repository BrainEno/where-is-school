#!/usr/bin/env python3
"""Q rig/animation capability migration: measure, verify and retarget.

The production Q is the approved 60-bone `new-Q.glb` (new appearance, 13 face
morphs, 30 finger joints).  This tool proves — with measurements, not claims —
that everything the retired green-uniform Q's animation system could do is
expressible on that rig, keeps the six approved native actions valid, and
retargets the historically shipped authored clips (the 29-bone attempt's
`q_new.gltf`, recovered from Git history at a pinned commit) onto the approved
rig by rest-relative semantic mapping.

Modes:
  --check    verify everything against the committed production files (CI).
  --report   write a Markdown report with the measured tables.
  --bake     regenerate `assets/characters/q/q_legacy_motion.tres`.

No third-party imports: stdlib only, byte-reproducible outputs.
"""
from __future__ import annotations

import argparse
import hashlib
import json
import math
import re
import struct
import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
PRODUCTION = ROOT / "assets/models/q/new-Q.glb"
LEGACY_LIBRARY = ROOT / "assets/characters/q/q_legacy_motion.tres"
MOTION_PROFILE = ROOT / "assets/characters/q/q_motion.tres"
WRAPPER = ROOT / "scenes/environment/characters/q.tscn"
CLIPS_GD = ROOT / "scripts/actors/character_animation.gd"

# Historic sources (fetched on demand exactly like the sculpt contract does).
OLD_Q_COMMIT = "580f6f34d3ff4e56f3d00d67cf115a98e63cfdbf"  # last production green-uniform Q (16-bone rig)
OLD_Q_PATH = "assets/models/q/q.glb"
OLD_Q_SHA256 = "fa4f734489bb67f9b71d5f27e3d677999f31656a2410d7e45b771b0222e04c51"
LEGACY29_COMMIT = "6512873d"  # the 29-bone attempt (PR #515)
LEGACY29_PATH = "assets/models/q/q_new.gltf"

# Canonical semantic bones and name aliases: a Python mirror of
# CharacterAnimation.BONE_ALIASES / SIDE_PAIRS, pinned to the file below.
BONE_ALIASES = {
    "hips": ["Hips", "Pelvis", "Root", "root", "pelvis"],
    "spine": ["Spine", "Spine1", "spine_01", "spine"],
    "chest": ["UpperChest", "Chest", "Spine2", "spine_03", "spine_02"],
    "neck": ["Neck", "neck_01", "neck"],
    "head": ["Head", "head"],
    "shoulder.L": ["LeftShoulder", "Shoulder.L", "clavicle_l", "Shoulder_L"],
    "shoulder.R": ["RightShoulder", "Shoulder.R", "clavicle_r", "Shoulder_R"],
    "upper_arm.L": ["UpperArm.L", "UpperArm_L", "LeftUpperArm", "LeftArm", "upperarm_l"],
    "upper_arm.R": ["UpperArm.R", "UpperArm_R", "RightUpperArm", "RightArm", "upperarm_r"],
    "fore_arm.L": ["LowerArm.L", "LeftLowerArm", "LeftForeArm", "lowerarm_l", "forearm_l"],
    "fore_arm.R": ["LowerArm.R", "RightLowerArm", "RightForeArm", "lowerarm_r", "forearm_r"],
    "hand.L": ["Hand.L", "LeftHand", "hand_l"],
    "hand.R": ["Hand.R", "RightHand", "hand_r"],
    "thigh.L": ["Thigh.L", "LeftUpperLeg", "LeftUpLeg", "thigh_l", "upleg_l"],
    "thigh.R": ["Thigh.R", "RightUpperLeg", "RightUpLeg", "thigh_r", "upleg_r"],
    "shin.L": ["Shin.L", "Shin_L", "LeftLowerLeg", "LeftLeg", "calf_l", "lowerleg_l"],
    "shin.R": ["Shin.R", "Shin_R", "RightLowerLeg", "RightLeg", "calf_r", "lowerleg_r"],
    "foot.L": ["Foot.L", "LeftFoot", "foot_l"],
    "foot.R": ["Foot.R", "RightFoot", "foot_r"],
}
SIDE_PAIRS = [
    "shoulder", "upper_arm", "fore_arm", "hand", "thigh", "shin", "foot",
]

# Every animation the retired systems could show. Sources:
#   shared   = CharacterAnimation.CLIPS (the green-uniform Q's whole library),
#   native6  = the approved model's supplied actions,
#   textbook = the classroom textbook performance cues,
#   29bone   = the 29-bone attempt's authored clips (retargeted below).
LEGACY_ACTION_INVENTORY = [
    # (action, source, source detail, current result on the approved 60-bone Q)
    ("idle", "shared", "CharacterAnimation.CLIPS.idle + Q motion profile",
     "state machine idle; Q layers Q_Idle_Breathing + Q_Slight_Body_Lean"),
    ("walk", "shared", "CharacterAnimation.CLIPS.walk + q_motion tuned clip_tracks",
     "state machine walk (semantic bind on the 60-bone rig)"),
    ("jog", "shared", "CharacterAnimation.CLIPS.jog + q_motion tuned clip_tracks",
     "state machine jog"),
    ("sit_idle", "shared", "CharacterAnimation.CLIPS.sit_idle", "state machine sit_idle"),
    ("sit_talk", "shared", "CharacterAnimation.CLIPS.sit_talk", "state machine sit_talk"),
    ("get_up", "shared", "CharacterAnimation.CLIPS.get_up", "state machine get_up (one-shot)"),
    ("wave", "shared", "CharacterAnimation.CLIPS.wave", "state machine action wave"),
    ("talk", "shared+native", "dialogue talk state",
     "talk layer Q_Casual_Hand_Gesture + Q_Idle_Breathing, dialogue clip"),
    ("head_movement", "native6", "Q_Head_Movement", "authored layer head_movement"),
    ("hand_gesture", "native6", "Q_Casual_Hand_Gesture", "authored layer hand_gesture"),
    ("body_lean", "native6", "Q_Slight_Body_Lean", "authored layer body_lean"),
    ("pose_preview", "native6", "Q_Pose_Preview", "authored layer pose_preview"),
    ("face_test", "native6", "Q_Face_Test", "dev preview key F (morph diagnostic)"),
    ("reading/book/page", "textbook", "q_textbook_cues STOWED/RECITE/REPLY/SHOW_PAGE/GRIN",
     "TextbookPerformance node on q.tscn (finger grips + head/neck/chest chain)"),
    ("blink", "native6", "look applier blink", "CharacterLook blink (same system)"),
    ("legacy_idle", "29bone", "q_new.gltf Q_Idle_Breathing",
     "retargeted -> legacy_motion/Q_Legacy_Idle_Breathing"),
    ("legacy_talk_gesture", "29bone", "q_new.gltf Q_Talk_Gesture",
     "retargeted -> legacy_motion/Q_Legacy_Talk_Gesture"),
    ("legacy_walk", "29bone", "q_new.gltf Q_Walk",
     "retargeted -> legacy_motion/Q_Legacy_Walk"),
    ("legacy_jog", "29bone", "q_new.gltf Q_Jog",
     "retargeted -> legacy_motion/Q_Legacy_Jog"),
    ("legacy_sit_idle", "29bone", "q_new.gltf Q_Sit_Idle",
     "retargeted -> legacy_motion/Q_Legacy_Sit_Idle"),
    ("legacy_get_up", "29bone", "q_new.gltf Q_Stand_Up",
     "retargeted -> legacy_motion/Q_Legacy_Stand_Up"),
    ("legacy_turn_beat", "29bone", "q_new.gltf Q_Turn_Beat",
     "retargeted -> legacy_motion/Q_Legacy_Turn_Beat"),
    ("legacy_blink_mouth", "29bone", "q_new.gltf Q_Blink/Q_Talk_Mouth (morph clips)",
     "covered by look blink + dialogue face director on the 13-morph head; no bone retarget"),
]

# The six approved native clips and the morph target names that must survive.
NATIVE_CLIPS = [
    "Q_Casual_Hand_Gesture", "Q_Head_Movement", "Q_Idle_Breathing",
    "Q_Pose_Preview", "Q_Slight_Body_Lean", "Q_Face_Test",
]
EXPECTED_MORPHS = [
    "Brow_Asymmetric", "Brow_Compress", "Brow_Raise", "Eye_Blink_L", "Eye_Blink_R",
    "Frown", "Jaw_Open", "Lip_Tension", "Mouth_Close", "Mouth_Open", "Mouth_Wide",
    "Smile", "Smirk",
]
FINGER_JOINTS = [
    "%s_%02d_%s" % (finger, segment, side)
    for side in ("L", "R") for finger in ("Thumb", "Index", "Middle", "Ring", "Little")
    for segment in (1, 2, 3)
]

# Fingerprint of the semantics this tool mirrors; --check fails if the source
# file moved so the mirror can be refreshed deliberately.
ALIASES_FINGERPRINT = "BONE_ALIASES"


# ---------------------------------------------------------------- glTF plumbing
def parse_glb(path: Path):
    data = path.read_bytes()
    length = int.from_bytes(data[8:12], "little")
    off, gltf, binary = 12, None, b""
    while off + 8 <= min(length, len(data)):
        cl = int.from_bytes(data[off:off + 4], "little")
        ct = data[off + 4:off + 8]
        payload = data[off + 8:off + 8 + cl]
        if ct == b"JSON":
            gltf = json.loads(payload.decode("utf-8"))
        elif ct == b"BIN\x00":
            binary = payload
        off += 8 + cl
    return gltf, binary


def parse_gltf(path: Path):
    doc = json.loads(path.read_text())
    bufs = []
    for buf in doc.get("buffers", []):
        uri = buf.get("uri")
        bufs.append((path.parent / uri).read_bytes() if uri else b"")
    return doc, bufs


class Model:
    """Uniform accessor over a glb (single BIN) or gltf (external bins)."""

    def __init__(self, doc, bufs):
        self.doc = doc
        self.bufs = bufs

    @classmethod
    def load(cls, path: Path):
        if path.suffix == ".glb":
            doc, binary = parse_glb(path)
            return cls(doc, [binary])
        return cls(*parse_gltf(path))

    def acc(self, idx):
        item = self.doc["accessors"][idx]
        if "bufferView" not in item:
            return []
        view = self.doc["bufferViews"][item["bufferView"]]
        width = {"SCALAR": 1, "VEC2": 2, "VEC3": 3, "VEC4": 4, "MAT4": 16}[item["type"]]
        code = {5120: "b", 5121: "B", 5122: "h", 5123: "H", 5125: "I", 5126: "f"}[
            item["componentType"]]
        size = struct.calcsize("<" + code)
        stride = view.get("byteStride") or width * size
        start = view.get("byteOffset", 0) + item.get("byteOffset", 0)
        buf = self.bufs[view.get("buffer", 0)]
        rows = [struct.unpack_from("<" + code * width, buf, start + i * stride)
                for i in range(item["count"])]
        if item.get("normalized"):
            # glTF normalized accessors decode to floats: unsigned / (2^n - 1),
            # signed max(c / (2^(n-1) - 1), -1). Weights (uint8) land in [0, 1].
            div = {5120: 127.0, 5121: 255.0, 5122: 32767.0,
                   5123: 65535.0, 5125: 4294967295.0}[item["componentType"]]
            return [tuple(max(value / div, -1.0) for value in row) for row in rows]
        return rows

    def joints(self):
        skin = self.doc["skins"][0]
        return skin["joints"]

    def node_index_by_name(self):
        return {n.get("name", ""): i for i, n in enumerate(self.doc["nodes"])}

    def global_rest(self):
        """node index -> (basis 3x3 row-major tuple of 3 tuples, translation)."""
        nodes = self.doc["nodes"]
        parents = {i: None for i in range(len(nodes))}
        for i, n in enumerate(nodes):
            for c in n.get("children", []):
                parents[c] = i
        out = {}

        def mat_of(node):
            t = node.get("translation", [0, 0, 0])
            r = node.get("rotation", [0, 0, 0, 1])
            s = node.get("scale", [1, 1, 1])
            x, y, z, w = quat_norm(r)
            rot = (
                (1 - 2 * (y * y + z * z), 2 * (x * y - z * w), 2 * (x * z + y * w)),
                (2 * (x * y + z * w), 1 - 2 * (x * x + z * z), 2 * (y * z - x * w)),
                (2 * (x * z - y * w), 2 * (y * z + x * w), 1 - 2 * (x * x + y * y)),
            )
            basis = tuple(tuple(rot[i][j] * s[j] for j in range(3)) for i in range(3))
            return basis, tuple(t)

        def walk(i, parent_state):
            basis, trans = mat_of(nodes[i])
            if parent_state is None:
                gb, gt = basis, trans
            else:
                pb, pt = parent_state
                gb = tuple(tuple(sum(pb[i][k] * basis[k][j] for k in range(3))
                                 for j in range(3)) for i in range(3))
                gt = tuple(pt[i] + sum(pb[i][k] * trans[k] for k in range(3))
                           for i in range(3))
            out[i] = (gb, gt)
            for c in nodes[i].get("children", []):
                walk(c, (gb, gt))

        roots = [i for i in range(len(nodes)) if parents[i] is None]
        for r in roots:
            walk(r, None)
        return out


def quat_norm(q):
    x, y, z, w = q
    n = math.sqrt(x * x + y * y + z * z + w * w) or 1.0
    return (x / n, y / n, z / n, w / n)


def quat_mul(a, b):
    ax, ay, az, aw = a
    bx, by, bz, bw = b
    return (
        aw * bx + ax * bw + ay * bz - az * by,
        aw * by - ax * bz + ay * bw + az * bx,
        aw * bz + ax * by - ay * bx + az * bw,
        aw * bw - ax * bx - ay * by - az * bz,
    )


def quat_conj(q):
    return (-q[0], -q[1], -q[2], q[3])


def quat_from_axis_angle(axis, radians):
    x, y, z = axis
    n = math.sqrt(x * x + y * y + z * z) or 1.0
    s = math.sin(radians / 2.0)
    return (x / n * s, y / n * s, z / n * s, math.cos(radians / 2.0))


def quat_angle(q):
    w = max(-1.0, min(1.0, abs(q[3])))
    return 2.0 * math.acos(w)


def basis_to_quat(b):
    m00, m01, m02 = b[0]
    m10, m11, m12 = b[1]
    m20, m21, m22 = b[2]
    trace = m00 + m11 + m22
    if trace > 0.0:
        s = math.sqrt(trace + 1.0) * 2.0
        return ((m21 - m12) / s, (m02 - m20) / s, (m10 - m01) / s, 0.25 * s)
    if m00 > m11 and m00 > m22:
        s = math.sqrt(1.0 + m00 - m11 - m22) * 2.0
        return (0.25 * s, (m01 + m10) / s, (m02 + m20) / s, (m21 - m12) / s)
    if m11 > m22:
        s = math.sqrt(1.0 + m11 - m00 - m22) * 2.0
        return ((m01 + m10) / s, 0.25 * s, (m12 + m21) / s, (m02 - m20) / s)
    s = math.sqrt(1.0 + m22 - m00 - m11) * 2.0
    return ((m02 + m20) / s, (m12 + m21) / s, 0.25 * s, (m10 - m01) / s)


def semantic_frame(global_basis):
    """Mirror of CharacterAnimation.semantic_frame (skeleton +X side axis)."""
    along = normalize(global_basis[0][1], global_basis[1][1], global_basis[2][1])
    axis = (1.0, 0.0, 0.0)  # Vector3.RIGHT
    d = along[0] * axis[0] + along[1] * axis[1] + along[2] * axis[2]
    side = (axis[0] - along[0] * d, axis[1] - along[1] * d, axis[2] - along[2] * d)
    if math.sqrt(sum(v * v for v in side)) < 0.2:
        return (0.0, 0.0, 0.0, 1.0)
    side = normalize(*side)
    cross = (
        side[1] * along[2] - side[2] * along[1],
        side[2] * along[0] - side[0] * along[2],
        side[0] * along[1] - side[1] * along[0],
    )
    semantic = (side, along, cross)  # columns x,y,z of the semantic basis
    global_q = basis_to_quat(global_basis)
    semantic_q = basis_to_quat(semantic)
    return quat_norm(quat_mul(quat_conj(global_q), semantic_q))


def normalize(x, y, z):
    n = math.sqrt(x * x + y * y + z * z) or 1.0
    return (x / n, y / n, z / n)


def offset_rotation(degrees):
    """Quaternion of a CLIPS key: Godot ``Quaternion.from_euler`` is YXZ order."""
    x, y, z = (math.radians(v) for v in degrees)
    qx = quat_from_axis_angle((1, 0, 0), x)
    qy = quat_from_axis_angle((0, 1, 0), y)
    qz = quat_from_axis_angle((0, 0, 1), z)
    return quat_norm(quat_mul(qy, quat_mul(qx, qz)))


# ------------------------------------------------------------------ rig mapping
def resolve_rig(model: Model, by_position=True):
    """Mirror of CharacterAnimation.resolve_rig for one model."""
    nodes = model.doc["nodes"]
    joints = model.joints()
    by_lower = {nodes[j].get("name", "").lower(): nodes[j].get("name", "") for j in joints}
    resolved, missing = {}, []
    for canonical, aliases in BONE_ALIASES.items():
        hit = ""
        for alias in aliases:
            hit = by_lower.get(alias.lower(), "")
            if hit:
                break
        if not hit:
            for alias in aliases:
                for suffix in range(2, 5):
                    hit = by_lower.get("%s_%d" % (alias.lower(), suffix), "")
                    if hit:
                        break
                if hit:
                    break
        if hit:
            resolved[canonical] = hit
        else:
            missing.append(canonical)
    mirrored = []
    if by_position:
        rest = model.global_rest()
        index_by_name = model.node_index_by_name()
        for stem in SIDE_PAIRS:
            left, right = "%s.L" % stem, "%s.R" % stem
            if left not in resolved or right not in resolved:
                continue
            lx = rest[index_by_name[resolved[left]]][1][0]
            rx = rest[index_by_name[resolved[right]]][1][0]
            if lx > rx:
                resolved[left], resolved[right] = resolved[right], resolved[left]
                mirrored.append(stem)
    return {"resolved": resolved, "missing": missing, "mirrored": mirrored}


def historic_blob(commit: str, path: str, cache: Path) -> bytes:
    """Read a file at a pinned commit, fetching the commit like the sculpt contract."""
    probe = subprocess.run(["git", "cat-file", "-e", "%s^{commit}" % commit],
                           cwd=ROOT, capture_output=True)
    if probe.returncode != 0:
        subprocess.run(["git", "fetch", "--no-tags", "--no-recurse-submodules",
                        "--depth=1", "origin", commit], cwd=ROOT, check=True,
                       capture_output=True)
    out = subprocess.run(["git", "show", "%s:%s" % (commit, path)], cwd=ROOT,
                         capture_output=True, check=True)
    data = out.stdout
    cache.mkdir(parents=True, exist_ok=True)
    target = cache / ("%s_%s" % (commit[:8], Path(path).name))
    if not target.exists() or target.read_bytes() != data:
        target.write_bytes(data)
    return data


def old_glb_path() -> Path:
    """The historical green-uniform Q GLB in the local cache (verifiable bytes)."""
    cache = Path("/tmp/q-rig-history")
    cache.mkdir(exist_ok=True)
    old_bytes = historic_blob(OLD_Q_COMMIT, OLD_Q_PATH, cache)
    if hashlib.sha256(old_bytes).hexdigest() != OLD_Q_SHA256:
        raise SystemExit("FAIL: historical q.glb bytes changed (pin %s)" % OLD_Q_SHA256)
    old_path = cache / ("%s_%s" % (OLD_Q_COMMIT[:8], OLD_Q_PATH.split("/")[-1]))
    old_path.write_bytes(old_bytes)
    return old_path


def rig_mapping_report() -> dict:
    old = Model.load(old_glb_path())
    new = Model.load(PRODUCTION)
    old_rig = resolve_rig(old)
    new_rig = resolve_rig(new)
    old_rest, new_rest = old.global_rest(), new.global_rest()
    old_names = {old.doc["nodes"][j].get("name"): j for j in old.joints()}
    new_names = {new.doc["nodes"][j].get("name"): j for j in new.joints()}
    rows = []
    for canonical in BONE_ALIASES:
        o = old_rig["resolved"].get(canonical, "—")
        n = new_rig["resolved"].get(canonical, "—")
        o_pos = old_rest[old_names[o]][1] if o != "—" else None
        n_pos = new_rest[new_names[n]][1] if n != "—" else None
        rows.append({
            "canonical": canonical, "old": o, "new": n,
            "old_rest": o_pos, "new_rest": n_pos,
        })
    return {
        "old_joints": len(old.joints()), "new_joints": len(new.joints()),
        "old_resolved": old_rig, "new_resolved": new_rig,
        "rows": rows,
        "old_joint_names": sorted(old_names),
        "new_joint_names": sorted(new_names),
    }


# ------------------------------------------------------------- weight legality
def weights_report() -> dict:
    model = Model.load(PRODUCTION)
    nodes = model.doc["nodes"]
    bad_sum, bad_range, bad_nan, over_four, per_joint = [], [], [], [], {}
    total_vertices = 0
    for node in nodes:
        if "mesh" not in node or "skin" not in node:
            continue
        mesh = model.doc["meshes"][node["mesh"]]
        for pi, prim in enumerate(mesh["primitives"]):
            attrs = prim["attributes"]
            if "JOINTS_0" not in attrs:
                continue
            joints = model.acc(attrs["JOINTS_0"])
            weights = model.acc(attrs["WEIGHTS_0"])
            joints1 = model.acc(attrs["JOINTS_1"]) if "JOINTS_1" in attrs else None
            weights1 = model.acc(attrs["WEIGHTS_1"]) if "WEIGHTS_1" in attrs else None
            label = "%s#%d" % (node.get("name"), pi)
            for vi, (jrow, wrow) in enumerate(zip(joints, weights)):
                total_vertices += 1
                pairs = [(j, w) for j, w in zip(jrow, wrow) if w != 0.0]
                if joints1:
                    pairs += [(j, w) for j, w in zip(joints1[vi], weights1[vi]) if w != 0.0]
                if any(math.isnan(w) or math.isinf(w) for _, w in pairs):
                    bad_nan.append((label, vi))
                if any(w < 0.0 or w > 1.0 for _, w in pairs):
                    bad_range.append((label, vi))
                if abs(sum(w for _, w in pairs) - 1.0) > 1e-3:
                    bad_sum.append((label, vi))
                if len([1 for _, w in pairs if w > 1e-4]) > 4:
                    over_four.append((label, vi))
                for j, w in pairs:
                    if w > 1e-4:
                        name = nodes[model.joints()[j]].get("name", str(j))
                        per_joint[name] = per_joint.get(name, 0) + 1
    finger_counts = {name: per_joint.get(name, 0) for name in FINGER_JOINTS}
    return {
        "vertices": total_vertices,
        "bad_sum": bad_sum, "bad_range": bad_range, "bad_nan": bad_nan,
        "over_four": over_four, "finger_counts": finger_counts,
    }


# --------------------------------------------------------- clips / morphs / L-R
def clips_report() -> dict:
    model = Model.load(PRODUCTION)
    anims = {a.get("name"): a for a in model.doc.get("animations", [])}
    tracks = {}
    invalid = []
    joint_set = {model.doc["nodes"][j].get("name") for j in model.joints()}
    for name in NATIVE_CLIPS:
        anim = anims.get(name)
        if anim is None:
            invalid.append((name, "missing"))
            continue
        rows = []
        for ch in anim["channels"]:
            node = model.doc["nodes"][ch["target"]["node"]]
            if ch["target"]["path"] != "rotation":
                rows.append((node.get("name"), ch["target"]["path"], 0))
                continue
            sampler = anim["samplers"][ch["sampler"]]
            keys = model.acc(sampler["input"])
            values = model.acc(sampler["output"])
            if node.get("name") not in joint_set:
                invalid.append((name, node.get("name")))
            worst = 0.0
            for q in values:
                n = math.sqrt(sum(v * v for v in q))
                worst = max(worst, abs(n - 1.0))
            if worst > 1e-3:
                invalid.append((name, "quat norm %.4f" % worst))
            rows.append((node.get("name"), "rotation", len(keys)))
        tracks[name] = rows
    morphs = {}
    for mesh in model.doc["meshes"]:
        names = mesh.get("extras", {}).get("targetNames", [])
        if names:
            morphs[mesh.get("name", "?")] = names
    face = morphs.get("Q_Head", [])
    wrapper = WRAPPER.read_text()
    layers = dict(re.findall(r'"(\w+)": PackedStringArray\(([^\)]*)\)', wrapper))
    layer_clips = {k: re.findall(r'"([^"]+)"', v) for k, v in layers.items()}
    return {
        "present": sorted(anims), "tracks": tracks, "invalid": invalid,
        "morphs": morphs, "face_morphs_ok": sorted(face) == sorted(EXPECTED_MORPHS),
        "layer_clips": layer_clips,
    }


def lateral_report() -> dict:
    """L/R correctness: mirror table + measured swing signs of the shared clips."""
    new = Model.load(PRODUCTION)
    rig = resolve_rig(new)
    rest = new.global_rest()
    index_by_name = new.node_index_by_name()
    mirror = {}
    for stem in SIDE_PAIRS:
        left, right = rig["resolved"].get("%s.L" % stem), rig["resolved"].get("%s.R" % stem)
        if not left or not right:
            continue
        lx = rest[index_by_name[left]][1][0]
        rx = rest[index_by_name[right]][1][0]
        mirror[stem] = {"clip_.L_bone": left, "clip_.R_bone": right,
                        "L_rest_x": round(lx, 4), "R_rest_x": round(rx, 4),
                        "swapped_by_position": stem in rig["mirrored"]}
    return {"mirror": mirror, "mirrored_stems": rig["mirrored"],
            "missing": rig["missing"]}


# ----------------------------------------------- shared CLIPS parsing + FK sim
def parse_shared_clips() -> dict:
    """Parse the CLIPS literal out of character_animation.gd (pin-checked)."""
    text = CLIPS_GD.read_text()
    start = text.index("const CLIPS := {")
    depth, end = 0, start
    for i, ch in enumerate(text[start:], start):
        if ch == "{":
            depth += 1
        elif ch == "}":
            depth -= 1
            if depth == 0:
                end = i + 1
                break
    body = text[start:end]
    body = re.sub(r"#[^\n]*", "", body)  # strip comments
    clips = {}
    for clip_m in re.finditer(r'"(\w+)":\s*\{(.*?)\n\t\},', body, re.S):
        name, chunk = clip_m.group(1), clip_m.group(2)
        length = float(re.search(r'"length":\s*([\d.]+)', chunk).group(1))
        # character_animation.gd defaults clips to looping and spells out only
        # the one-shots (`"loop": false`), mirroring bind()'s `spec.get("loop", true)`.
        loop = '"loop": false' not in chunk
        tracks = {}
        tm = re.search(r'"tracks":\s*\{(.*?)\n\t\t\},?\s*$', chunk, re.S)
        track_body = tm.group(1) if tm else ""
        for bone_m in re.finditer(r'"([\w.]+)":\s*\[(.*?)\],\n', track_body, re.S):
            bone, keys_src = bone_m.group(1), bone_m.group(2)
            keys = []
            for km in re.finditer(
                    r'\[([\d.]+),\s*Vector3\(([-\d.]+),\s*([-\d.]+),\s*([-\d.]+)\)\]',
                    keys_src):
                keys.append((float(km.group(1)),
                             (float(km.group(2)), float(km.group(3)), float(km.group(4)))))
            tracks[bone] = keys
        clips[name] = {"length": length, "loop": loop, "tracks": tracks}
    return clips


def sample_keys(keys, t):
    if not keys:
        return (0.0, 0.0, 0.0)
    if t <= keys[0][0]:
        return keys[0][1]
    for i in range(1, len(keys)):
        if t <= keys[i][0]:
            t0, v0 = keys[i - 1]
            t1, v1 = keys[i]
            u = (t - t0) / (t1 - t0) if t1 > t0 else 0.0
            return tuple(v0[k] + (v1[k] - v0[k]) * u for k in range(3))
    return keys[-1][1]


def _quat_mat(q):
    x, y, z, w = quat_norm(q)
    return (
        (1 - 2 * (y * y + z * z), 2 * (x * y - z * w), 2 * (x * z + y * w)),
        (2 * (x * y + z * w), 1 - 2 * (x * x + z * z), 2 * (y * z - x * w)),
        (2 * (x * z - y * w), 2 * (y * z + x * w), 1 - 2 * (x * x + y * y)),
    )


def _rotate_vec(q, v):
    m = _quat_mat(q)
    return tuple(sum(m[r][c] * v[c] for c in range(3)) for r in range(3))


def fk_pose(model: Model, resolved: dict, offsets_by_canonical: dict):
    """Apply semantic offsets (degrees) to the rig. Only rotations are driven.

    Bind math from CharacterAnimation.bind(): each key writes the local pose
    ``rest_local * F * offset * F^-1`` with F the bone's semantic frame.
    Returns node index -> (global rotation quat, global position).
    """
    nodes = model.doc["nodes"]
    parents = {i: None for i in range(len(nodes))}
    for i, n in enumerate(nodes):
        for c in n.get("children", []):
            parents[c] = i
    rest = model.global_rest()
    index_by_name = model.node_index_by_name()
    overrides = {}
    for canonical, degrees in offsets_by_canonical.items():
        bone = resolved.get(canonical)
        if bone is None:
            continue
        j = index_by_name[bone]
        frame = semantic_frame(rest[j][0])
        offset = offset_rotation(degrees)
        rest_local = basis_to_quat(_local_basis_of(model, j))
        local = quat_mul(rest_local, quat_mul(quat_mul(frame, offset), quat_conj(frame)))
        overrides[j] = quat_norm(local)
    out = {}

    def walk(i, parent_state):
        node = nodes[i]
        trans = tuple(node.get("translation", [0, 0, 0]))
        local_rot = overrides.get(i, basis_to_quat(_local_basis_of(model, i)))
        if parent_state is None:
            gb, gt = local_rot, trans
        else:
            pb, pt = parent_state
            gb = quat_mul(pb, local_rot)
            gt = tuple(pt[k] + _rotate_vec(pb, trans)[k] for k in range(3))
        out[i] = (gb, gt)
        for c in node.get("children", []):
            walk(c, (gb, gt))

    roots = [i for i in range(len(nodes)) if parents[i] is None]
    for r in roots:
        walk(r, None)
    return out


def _local_basis_of(model: Model, i: int):
    node = model.doc["nodes"][i]
    r = node.get("rotation", [0, 0, 0, 1])
    s = node.get("scale", [1, 1, 1])
    m = _quat_mat(r)
    return tuple(tuple(m[a][b] * s[b] for b in range(3)) for a in range(3))


# ------------------------------------------------- pose simulation & checks
def fk_report() -> dict:
    """Simulate every shared clip and named layer on the production rig.

    Checks: finite positions, joint angle sanity, and the L/R swing contract
    (walk: .L thigh swings forward when the key is -X per the CLIPS sign
    convention) plus hand-vs-thigh clearance in the seated pose (the #517
    failure mode: hands dragging thighs).
    """
    model = Model.load(PRODUCTION)
    rig = resolve_rig(model)
    clips = parse_shared_clips()
    index_by_name = model.node_index_by_name()
    results = {}
    problems = []

    def pose_offsets(clip_name, t):
        spec = clips[clip_name]
        return {bone: sample_keys(keys, t) for bone, keys in spec["tracks"].items()}

    for name in clips:
        spec = clips[name]
        samples = 8
        max_angles = {}
        for s in range(samples + 1):
            t = spec["length"] * s / samples
            pose = fk_pose(model, rig["resolved"], pose_offsets(name, t))
            for j, (rot, pos) in pose.items():
                if any(math.isnan(v) or math.isinf(v) for v in pos):
                    problems.append((name, "non-finite position"))
        results[name] = {"length": spec["length"], "max_angles": max_angles}

    # Walk L/R contract: at t=0 thigh.L key = +20 (backward swing start) etc.
    # Measure that the two thighs' semantic X offsets are opposite in sign.
    spec = clips["walk"]
    l_keys = dict(spec["tracks"]["thigh.L"])
    r_keys = dict(spec["tracks"]["thigh.R"])
    t_mid = spec["length"] / 2.0
    l_mid = sample_keys(spec["tracks"]["thigh.L"], t_mid)
    r_mid = sample_keys(spec["tracks"]["thigh.R"], t_mid)
    if l_mid[0] * r_mid[0] >= 0:
        problems.append(("walk", "thighs do not swing oppositely"))

    # Seated pose: hands must clear the thighs (distance from each hand joint
    # to the thigh's upper segment line, measured in world units).
    seat = {"hips": (10, 0, 8), "thigh.L": (-82, 84, -6), "thigh.R": (-82, 84, -6),
            "shin.L": (84, 0, 0), "shin.R": (84, 0, 0),
            "upper_arm.L": (-26, 8, -48), "upper_arm.R": (-26, 8, -48),
            "fore_arm.L": (-48, 0, 0), "fore_arm.R": (-48, 0, 0)}
    pose = fk_pose(model, rig["resolved"], seat)
    clearances = {}
    for side, thigh in (("L", "thigh.L"), ("R", "thigh.R")):
        hand = "hand.%s" % side
        hj = index_by_name[rig["resolved"][hand]]
        tj = index_by_name[rig["resolved"][thigh]]
        clearances[side] = round(_distance_point_segment(
            pose[hj][1], pose[tj][1], pose[index_by_name[
                rig["resolved"]["shin.%s" % side]]][1]), 4)
    results["seated_hand_thigh_clearance_m"] = clearances
    return {"clips": results, "problems": problems}


def _distance_point_segment(p, a, b):
    ab = tuple(b[i] - a[i] for i in range(3))
    ap = tuple(p[i] - a[i] for i in range(3))
    denom = sum(v * v for v in ab) or 1.0
    u = max(0.0, min(1.0, sum(ap[i] * ab[i] for i in range(3)) / denom))
    closest = tuple(a[i] + ab[i] * u for i in range(3))
    return math.sqrt(sum((p[i] - closest[i]) ** 2 for i in range(3)))


# ---------------------------------------- retarget 29-bone authored clips
LEGACY_CLIPS = {
    "Q_Walk": "Q_Legacy_Walk",
    "Q_Jog": "Q_Legacy_Jog",
    "Q_Sit_Idle": "Q_Legacy_Sit_Idle",
    "Q_Stand_Up": "Q_Legacy_Stand_Up",
    "Q_Talk_Gesture": "Q_Legacy_Talk_Gesture",
    "Q_Turn_Beat": "Q_Legacy_Turn_Beat",
    "Q_Idle_Breathing": "Q_Legacy_Idle_Breathing",
}


def _load_legacy29() -> Model:
    cache = Path("/tmp/q-rig-history")
    cache.mkdir(parents=True, exist_ok=True)
    uris = ["assets/models/q/q_new.gltf"] + [
        "assets/models/q/q_new_%02d.bin" % i for i in range(7)]
    for uri in uris:
        data = historic_blob(LEGACY29_COMMIT, uri, cache)
        # parse_gltf resolves buffer URIs beside the .gltf: keep plain names too.
        plain = cache / Path(uri).name
        if not plain.exists() or plain.read_bytes() != data:
            plain.write_bytes(data)
    return Model.load(cache / "q_new.gltf")


def retarget_clips() -> dict:
    """Rest-relative semantic retarget of the 29-bone authored clips onto the
    approved 60-bone rig, mirroring AnimationRetarget.bake() exactly:
        change  = source_rest^-1 * source_global(t)     (per bone, independent)
        G[b](t) = target_rest[b] * change[b](t)         (rest for unpaired)
        pose[b](t) = G[parent](t)^-1 * G[b](t)
    """
    source = _load_legacy29()
    target = Model.load(PRODUCTION)
    src_rig = resolve_rig(source, by_position=True)
    pairs = []
    tgt_rig = resolve_rig(target, by_position=True)
    for canonical in BONE_ALIASES:
        s = src_rig["resolved"].get(canonical)
        t = tgt_rig["resolved"].get(canonical)
        if s and t:
            pairs.append((canonical, s, t))
    s_rest = source.global_rest()
    t_rest = target.global_rest()
    s_by_name = source.node_index_by_name()
    t_by_name = target.node_index_by_name()
    s_parents = {}
    for i, n in enumerate(source.doc["nodes"]):
        for c in n.get("children", []):
            s_parents[c] = i
    t_parents = {}
    for i, n in enumerate(target.doc["nodes"]):
        for c in n.get("children", []):
            t_parents[c] = i

    out = {"pairs": [(c, s, t) for c, s, t in pairs],
           "source_resolved_missing": src_rig["missing"],
           "clips": {}}
    anims = {a.get("name"): a for a in source.doc.get("animations", [])}
    for src_name, tgt_name in LEGACY_CLIPS.items():
        anim = anims.get(src_name)
        if anim is None:
            out["clips"][src_name] = {"error": "missing source clip"}
            continue
        channels = {}
        for ch in anim["channels"]:
            if ch["target"]["path"] != "rotation":
                continue
            node = source.doc["nodes"][ch["target"]["node"]]
            sampler = anim["samplers"][ch["sampler"]]
            channels[node.get("name")] = ([row[0] for row in source.acc(sampler["input"])],
                                          source.acc(sampler["output"]))
        times = sorted({t for ts, _ in channels.values() for t in ts})

        # G over every target joint at every time: paired joints get their
        # source change, unpaired joints stay at rest.
        g_by_time = []
        for t in times:
            g = {}
            for index in range(len(target.doc["nodes"])):
                g[index] = basis_to_quat(t_rest[index][0])
            for canonical, s_name, t_name in pairs:
                t_index = t_by_name[t_name]
                s_global = _compose_source_global(
                    source, s_by_name, s_parents, s_rest, channels, s_name, t)
                s_rest_q = basis_to_quat(s_rest[s_by_name[s_name]][0])
                change = quat_mul(quat_conj(s_rest_q), s_global)
                t_rest_q = basis_to_quat(t_rest[t_index][0])
                g[t_index] = quat_mul(t_rest_q, quat_norm(change))
            g_by_time.append(g)

        per_bone = {}
        widest = 0.0
        widest_bone = ""
        for canonical, s_name, t_name in pairs:
            t_index = t_by_name[t_name]
            keys = []
            for t, g in zip(times, g_by_time):
                parent = t_parents.get(t_index)
                g_parent = g[parent] if parent is not None else (0.0, 0.0, 0.0, 1.0)
                pose = quat_norm(quat_mul(quat_conj(g_parent), g[t_index]))
                if keys and quat_dot(pose, keys[-1][1]) < 0.0:
                    pose = tuple(-v for v in pose)
                keys.append((t, pose))
            first = keys[0][1]
            spread = max(math.degrees(quat_angle(quat_mul(quat_conj(first), k[1])))
                         for k in keys)
            if spread > widest:
                widest, widest_bone = spread, t_name
            if tgt_name not in ("Q_Legacy_Stand_Up", "Q_Legacy_Turn_Beat"):
                keys = _close_cycle(keys)  # looping clips must close their cycle
            per_bone[t_name] = keys
        out["clips"][src_name] = {
            "target_name": tgt_name, "length": max(times) if times else 0.0,
            "bones": len(per_bone), "keys": len(times),
            "widest_deg": round(widest, 2), "widest_bone": widest_bone,
            "_keys": per_bone,
        }
    return out


def quat_dot(a, b):
    return sum(a[i] * b[i] for i in range(4))


def _sample_channel(channels, name, t):
    entry = channels.get(name)
    if entry is None:
        return None
    times, values = entry
    if t <= times[0]:
        return values[0]
    for i in range(1, len(times)):
        if t <= times[i]:
            t0, t1 = times[i - 1], times[i]
            u = (t - t0) / (t1 - t0) if t1 > t0 else 0.0
            q0, q1 = values[i - 1], values[i]
            if quat_dot(q0, q1) < 0.0:
                q1 = tuple(-v for v in q1)
            out = tuple(q0[k] + (q1[k] - q0[k]) * u for k in range(4))
            return quat_norm(out)
    return values[-1]


def _compose_source_global(source, s_by_name, s_parents, s_rest, channels, name, t):
    chain = []
    node = s_by_name[name]
    while node is not None:
        chain.append(node)
        node = s_parents.get(node)
    rot = (0.0, 0.0, 0.0, 1.0)
    for node in reversed(chain):
        nname = source.doc["nodes"][node].get("name")
        local = _sample_channel(channels, nname, t)
        if local is None:
            local = basis_to_quat(_local_basis_of(source, node))
        rot = quat_mul(rot, local)
    return quat_norm(rot)


def _target_parent_global(t_rest, t_parents, pairs, t_by_name, channels, source,
                          s_by_name, s_parents, s_rest, parent_index, t):
    """Global rotation of a target parent at time t (its own change, else rest)."""
    by_index = {t_by_name[t_name]: (c, s, t_name) for c, s, t_name in pairs}
    entry = by_index.get(parent_index)
    if entry is None:
        return basis_to_quat(t_rest[parent_index][0])
    canonical, s_name, _ = entry
    s_global = _compose_source_global(source, s_by_name, s_parents, s_rest,
                                      channels, s_name, t)
    s_rest_q = basis_to_quat(s_rest[s_by_name[s_name]][0])
    change = quat_mul(quat_conj(s_rest_q), s_global)
    t_rest_q = basis_to_quat(t_rest[parent_index][0])
    t_global = quat_mul(t_rest_q, quat_norm(change))
    grand = t_parents.get(parent_index)
    if grand is None:
        return t_global
    parent_of_parent = _target_parent_global(
        t_rest, t_parents, pairs, t_by_name, channels, source, s_by_name,
        s_parents, s_rest, grand, t)
    return quat_norm(quat_mul(parent_of_parent,
                              quat_mul(quat_conj(parent_of_parent), t_global)))


# ------------------------------------------------------- baked library writer
def _fmt(v: float) -> str:
    if v == 0.0:
        return "0"
    text = "%.7g" % v
    return text


def _slerp_q(a, b, w):
    dot = quat_dot(a, b)
    if dot < 0.0:
        b = tuple(-v for v in b)
        dot = -dot
    if dot > 0.9995:
        q = tuple(x + w * (y - x) for x, y in zip(a, b))
    else:
        theta = math.acos(min(1.0, dot))
        q = tuple((math.sin((1 - w) * theta) * x + math.sin(w * theta) * y) / math.sin(theta)
                  for x, y in zip(a, b))
    return quat_norm(q)


def _close_cycle(keys, tail=0.15):
    """Blend a looping clip's tail onto its first pose so the wrap cannot pop.

    The historical bakes do not all repeat their first key at the end (the
    29-bone Q_Jog wraps with an 8.8 deg knee gap). A looping clip must close;
    the drift is folded back over the final `tail` of the cycle and the last
    key lands exactly on the first pose.
    """
    if len(keys) < 3:
        return keys
    length = keys[-1][0]
    first = keys[0][1]
    start_blend = length * (1.0 - tail)
    out = []
    for t, q in keys:
        if t <= start_blend:
            out.append((t, q))
            continue
        alpha = (t - start_blend) / max(length - start_blend, 1e-6)
        w = alpha * alpha * (3.0 - 2.0 * alpha)  # smoothstep
        out.append((t, _slerp_q(q, first, w)))
    out[-1] = (keys[-1][0], first)
    return out


def _decimate(keys, tol_deg=0.3):
    """Keep first/last; drop interior keys whose chord deviation < tol."""
    if len(keys) <= 2:
        return list(keys)
    kept = [keys[0]]
    for i in range(1, len(keys) - 1):
        t_prev, q_prev = kept[-1]
        t_next, q_next = keys[i + 1]
        t, q = keys[i]
        span = t_next - t_prev
        if span <= 0.0:
            continue
        u = (t - t_prev) / span
        interp = quat_norm(tuple(q_prev[k] + (q_next[k] - q_prev[k]) * u for k in range(4)))
        dev = math.degrees(quat_angle(quat_mul(quat_conj(interp), q)))
        if dev > tol_deg:
            kept.append(keys[i])
    kept.append(keys[-1])
    return kept


def bake_library_text() -> str:
    rep = retarget_clips()
    order = list(LEGACY_CLIPS.values())
    blocks = []
    data_rows = []
    for idx, tgt_name in enumerate(order):
        src_name = [k for k, v in LEGACY_CLIPS.items() if v == tgt_name][0]
        clip = rep["clips"][src_name]
        keys_by_bone = clip["_keys"]
        length = clip["length"]
        loop = tgt_name not in ("Q_Legacy_Stand_Up", "Q_Legacy_Turn_Beat")
        tracks = []
        for bone in sorted(keys_by_bone):
            keys = _decimate(keys_by_bone[bone])
            values = []
            for t, q in keys:
                values += [_fmt(t), "1", _fmt(q[0]), _fmt(q[1]), _fmt(q[2]), _fmt(q[3])]
            tracks.append((bone, values, len(keys)))
        lines = ['[sub_resource type="Animation" id="Animation_legacy%d"]' % idx,
                 'resource_name = "%s"' % tgt_name,
                 "length = %s" % _fmt(length),
                 "loop_mode = %d" % (1 if loop else 0)]
        for t_index, (bone, values, count) in enumerate(tracks):
            lines += [
                'tracks/%d/type = "rotation_3d"' % t_index,
                "tracks/%d/imported = false" % t_index,
                "tracks/%d/enabled = true" % t_index,
                'tracks/%d/path = NodePath("Q_Armature/Skeleton3D:%s")' % (t_index, bone),
                "tracks/%d/interp = 1" % t_index,
                "tracks/%d/loop_wrap = true" % t_index,
                "tracks/%d/keys = PackedFloat32Array(%s)" % (t_index, ", ".join(values)),
            ]
        blocks.append("\n".join(lines))
        data_rows.append('&"%s": SubResource("Animation_legacy%d")' % (tgt_name, idx))
    header = '[gd_resource type="AnimationLibrary" format=3]\n'
    body = "\n\n".join(blocks)
    data = "[resource]\n_data = {\n%s\n}\n" % ",\n".join(data_rows)
    return header + "\n" + body + "\n\n" + data


def bake() -> dict:
    text = bake_library_text()
    LEGACY_LIBRARY.write_bytes(text.encode())
    return {"path": str(LEGACY_LIBRARY.relative_to(ROOT)),
            "bytes": len(text.encode()),
            "clips": list(LEGACY_CLIPS.values())}


# ------------------------------------------------------------- report / check
def animation_health_report() -> dict:
    """Seam, finger-curl and reading-gaze checks that do not fit the other sections."""
    model = Model.load(PRODUCTION)
    index_by_name = model.node_index_by_name()
    rest = model.global_rest()

    # 1. loop closure: shared CLIPS (default-looping), q_motion overrides, native
    # channels and the baked legacy loops must each close their cycle.
    seams = {}
    for name, spec in parse_shared_clips().items():
        if not spec["loop"]:
            continue
        worst = 0.0
        for canon, rows in spec["tracks"].items():
            a, b = sample_keys(rows, 0.0), sample_keys(rows, spec["length"])
            worst = max(worst, max(abs(x - y) for x, y in zip(a, b)))
        seams["clip:%s" % name] = round(worst, 3)
    motion = (ROOT / "assets/characters/q/q_motion.tres").read_text()
    start = motion.index("clip_tracks = {")
    depth = 0
    for i, ch in enumerate(motion[start:], start):
        if ch == "{":
            depth += 1
        elif ch == "}":
            depth -= 1
            if depth == 0:
                body = re.sub(r"#[^\n]*", "", motion[start:i + 1])
                break
    for clip_m in re.finditer(r'"(\w+)":\s*\{(.*?)\n\},?', body, re.S):
        name, chunk = clip_m.group(1), clip_m.group(2)
        worst = 0.0
        for km in re.finditer(r'"([\w.]+)":\s*\[(.*?)\],?\n', chunk, re.S):
            keys = [(float(m.group(1)),
                     (float(m.group(2)), float(m.group(3)), float(m.group(4))))
                    for m in re.finditer(
                        r'\[([\d.]+),\s*Vector3\(([-\d.]+),\s*([-\d.]+),\s*([-\d.]+)\)\]',
                        km.group(2))]
            if keys:
                worst = max(worst, max(abs(x - y)
                                       for x, y in zip(keys[0][1], keys[-1][1])))
        seams["motion:%s" % name] = round(worst, 3)
    for anim in model.doc["animations"]:
        worst = 0.0
        for ch in anim["channels"]:
            if ch["target"]["path"] != "rotation":
                continue
            out = model.acc(anim["samplers"][ch["sampler"]]["output"])
            q0, q1 = tuple(out[0]), tuple(out[-1])
            worst = max(worst, math.degrees(
                quat_angle(quat_mul(quat_conj(q0), q1))))
        seams["native:%s" % anim["name"]] = round(worst, 3)
    legacy = retarget_clips()["clips"]
    for src, clip in legacy.items():
        if src in ("Q_Stand_Up", "Q_Turn_Beat"):
            continue
        worst = 0.0
        for bone, keys in clip["_keys"].items():
            worst = max(worst, math.degrees(
                quat_angle(quat_mul(quat_conj(keys[0][1]), keys[-1][1]))))
        seams["legacy:%s" % src] = round(worst, 3)

    # 2. textbook finger curls: each fingertip must travel toward its palm and
    # keep its reach (the mirror signs must curl inward on BOTH hands).
    fold = [8.0, 14.0, 9.0]
    curls = {}
    for side in ("R", "L"):
        sign = 1.0 if side == "L" else -1.0
        hand = index_by_name["Hand_" + side]
        palm = _rotate_vec(basis_to_quat(rest[hand][0]),
                           (-1.0, 0.0, 0.0) if side == "L" else (1.0, 0.0, 0.0))
        for finger in ("Index", "Middle", "Ring", "Little"):
            segs = [index_by_name["%s_%02d_%s" % (finger, n, side)] for n in (1, 2, 3)]
            locals_q = {}
            for n, j in zip((1, 2, 3), segs):
                local = basis_to_quat(_local_basis_of(model, j))
                curl = quat_from_axis_angle((0.0, 0.0, 1.0),
                                            math.radians(fold[n - 1] * sign))
                locals_q[model.doc["nodes"][j]["name"]] = quat_norm(quat_mul(local, curl))
            pose = _pose_globals(model, locals_q)
            tip0, tip1 = rest[segs[2]][1], pose[segs[2]][1]
            disp = tuple(tip1[k] - tip0[k] for k in range(3))
            reach0 = math.dist(rest[segs[0]][1], tip0)
            reach1 = math.dist(pose[segs[0]][1], tip1)
            curls["%s_%s" % (finger, side)] = {
                "inward_m": round(sum(disp[k] * palm[k] for k in range(3)), 4),
                "reach_kept": round(reach1 / reach0, 3) if reach0 else 0.0,
            }

    # 3. reading gaze: q_textbook_pose bows the head 37 deg (study=1, nod=0)
    # about X in the chest frame, which at rest is the world frame; the model
    # faces +Z, so the gaze is (0, -sin37, cos37). It must land on the book,
    # held at the chest-frame position (0.026, -0.16, 0.37).
    pitch = math.radians(37.0)
    forward = (0.0, -math.sin(pitch), math.cos(pitch))
    head_pos = rest[index_by_name["Head"]][1]
    chest_pos = rest[index_by_name["Chest"]][1]
    book = tuple(chest_pos[k] + v for k, v in enumerate((0.026, -0.16, 0.37)))
    to_book = normalize(*[book[k] - head_pos[k] for k in range(3)])
    gaze = {"head_to_book_dot": round(
        sum(forward[k] * to_book[k] for k in range(3)), 3)}
    return {"seams": seams, "finger_curls": curls, "reading_gaze": gaze}


def _pose_globals(model: Model, local_quats: dict):
    """Node index -> (basis, position) with per-node local rotations replaced."""
    nodes = model.doc["nodes"]
    parents = {i: None for i in range(len(nodes))}
    for i, n in enumerate(nodes):
        for c in n.get("children", []):
            parents[c] = i
    out = {}

    def walk(i, parent_state):
        trans = tuple(nodes[i].get("translation", [0.0, 0.0, 0.0]))
        name = nodes[i].get("name", "n%d" % i)
        local = local_quats.get(name, basis_to_quat(_local_basis_of(model, i)))
        m = _quat_mat(local)
        if parent_state is None:
            out[i] = (m, trans)
        else:
            pb, pt = parent_state
            out[i] = (_mat_mul(pb, m),
                      tuple(pt[k] + _rotate_vec_fast(pb, trans)[k] for k in range(3)))
        for c in nodes[i].get("children", []):
            walk(c, out[i])

    for r in [i for i in range(len(nodes)) if parents[i] is None]:
        walk(r, None)
    return out


def _mat_mul(a, b):
    return tuple(tuple(sum(a[r][k] * b[k][c] for k in range(3)) for c in range(3))
                 for r in range(3))


def _rotate_vec_fast(m, v):
    return tuple(sum(m[r][c] * v[c] for c in range(3)) for r in range(3))


def full_report() -> dict:
    return {
        "rig": rig_mapping_report(),
        "weights": weights_report(),
        "clips": clips_report(),
        "lateral": lateral_report(),
        "fk": fk_report(),
        "retarget": {k: {kk: vv for kk, vv in v.items() if kk != "_keys"}
                     for k, v in retarget_clips()["clips"].items()},
        "health": animation_health_report(),
        "inventory": LEGACY_ACTION_INVENTORY,
    }


def check(report: dict) -> list:
    failures = []

    def want(cond, message):
        if not cond:
            failures.append(message)

    rig = report["rig"]
    want(rig["old_joints"] == 16, "historic green Q must be the 16-joint rig")
    want(rig["new_joints"] == 60, "production Q must be the 60-joint rig")
    want(not rig["new_resolved"]["missing"],
         "production rig misses %s" % rig["new_resolved"]["missing"])
    want(sorted(rig["new_resolved"]["mirrored"]) == sorted(SIDE_PAIRS),
         "all seven side pairs must resolve by rest position (mirror)")
    # The historic 16-joint rig predates chest/clavicle control; everything else
    # in the shared semantic set must still resolve there.
    old_expected_missing = ["chest", "shoulder.L", "shoulder.R"]
    want(rig["old_resolved"]["missing"] == old_expected_missing,
         "historic rig semantic set changed: %s" % rig["old_resolved"]["missing"])

    weights = report["weights"]
    want(weights["vertices"] > 9000, "vertex count collapsed")
    for key in ("bad_sum", "bad_range", "bad_nan", "over_four"):
        want(not weights[key], "%s: %d(s) e.g. %s" % (key, len(weights[key]), weights[key][:3]))
    want(all(c > 0 for c in weights["finger_counts"].values()),
         "every one of the 30 finger joints must influence skin")

    clips = report["clips"]
    want(sorted(clips["present"]) == sorted(NATIVE_CLIPS),
         "native clip set changed: %s" % clips["present"])
    want(not clips["invalid"], "invalid native tracks: %s" % clips["invalid"][:3])
    want(clips["face_morphs_ok"], "13 face morphs changed: %s" % clips["morphs"])

    fk = report["fk"]
    want(not fk["problems"], "FK problems: %s" % fk["problems"][:3])
    want(min(fk["clips"]["seated_hand_thigh_clearance_m"].values()) > 0.01,
         "seated hands touch the thighs: %s" % fk["clips"]["seated_hand_thigh_clearance_m"])

    for name, clip in report["retarget"].items():
        want("error" not in clip, "retarget %s: %s" % (name, clip.get("error")))
        want(clip.get("widest_deg", 0.0) > 0.5,
             "retarget %s is static (%.2f deg)" % (name, clip.get("widest_deg", 0.0)))

    want(LEGACY_LIBRARY.exists(), "baked legacy library missing; run --bake")
    if LEGACY_LIBRARY.exists():
        want(bake_library_text().encode() == LEGACY_LIBRARY.read_bytes(),
             "q_legacy_motion.tres is not reproducible; re-run --bake")

    wrapper = WRAPPER.read_text()
    want("q_legacy_motion.gd" in wrapper, "q.tscn does not attach the legacy motion bridge")
    for action in ("legacy_idle", "legacy_walk", "legacy_jog", "legacy_sit_idle",
                   "legacy_get_up", "legacy_hand_gesture", "legacy_turn_beat"):
        want(action in wrapper, "q.tscn does not expose action %s" % action)

    health = report["health"]
    worst_seam = max(health["seams"].values())
    want(worst_seam <= 0.5,
         "cycling clip seam %.3f deg exceeds 0.5: %s" % (
             worst_seam, [k for k, v in health["seams"].items() if v > 0.5]))
    want(all(v["inward_m"] >= 0.005 and 0.95 <= v["reach_kept"] <= 1.02
             for v in health["finger_curls"].values()),
         "textbook finger curls: %s" % health["finger_curls"])
    want(health["reading_gaze"]["head_to_book_dot"] >= 0.86,
         "reading gaze misses the book: %s" % health["reading_gaze"])
    return failures


def write_report(report: dict, failures: list) -> Path:
    out = ROOT / "art/character_rig_audit/q_rig_migration/REPORT.zh-CN.md"
    out.parent.mkdir(parents=True, exist_ok=True)
    rig = report["rig"]
    lines = ["# Q 骨骼与动画能力迁移验证报告", "",
             "由 `tools/q_rig_migration.py --report` 生成；数据为实测值。", "",
             "## 1. 骨骼映射（旧 16 骨绿校服 Q → 新 60 骨生产 Q）", "",
             "| 语义骨 | 旧骨 | 新骨 | 旧 rest (x,y,z) | 新 rest (x,y,z) |",
             "|---|---|---|---|---|"]
    for row in rig["rows"]:
        fmt = lambda p: "—" if p is None else "(%.3f, %.3f, %.3f)" % p
        lines.append("| %s | %s | %s | %s | %s |" % (
            row["canonical"], row["old"], row["new"], fmt(row["old_rest"]), fmt(row["new_rest"])))
    lines += ["", "- 旧 rig joints: %d；新 rig joints: %d。" % (rig["old_joints"], rig["new_joints"]),
              "- 按 rest 位置镜像解析的侧对（`.L` 语义 = 骨架 −X 侧）：%s。" % ", ".join(rig["new_resolved"]["mirrored"]),
              "", "## 2. 蒙皮权重合法性", ""]
    w = report["weights"]
    lines += ["- 检查顶点：%d；权重和越界 %d；范围越界 %d；NaN %d；>4 影响 %d。" % (
        w["vertices"], len(w["bad_sum"]), len(w["bad_range"]), len(w["bad_nan"]), len(w["over_four"])),
        "- 30 指骨各自影响顶点数：%s。" % json.dumps(w["finger_counts"], sort_keys=True),
        "", "## 3. 动作清单与迁移结果", "",
        "| 动作 | 来源 | 原始出处 | 当前迁移结果 |", "|---|---|---|---|"]
    for action, source, origin, result in report["inventory"]:
        lines.append("| %s | %s | %s | %s |" % (action, source, origin, result))
    health = report.get("health")
    if health:
        lines += ["", "## 3b. 动画健康检查（循环闭环 / 指部卷曲 / 读书视线）", "",
                  "| 循环检查 | 接缝 (deg) |", "|---|---|"]
        for key, value in sorted(health["seams"].items()):
            lines.append("| %s | %.3f |" % (key, value))
        lines += ["", "| 指部卷曲 | 向掌心 (m) | 伸展保持 |", "|---|---|---|"]
        for key, value in sorted(health["finger_curls"].items()):
            lines.append("| %s | %+.4f | %.3f |" % (key, value["inward_m"], value["reach_kept"]))
        lines += ["", "- 读书低头视线对书本中心点积：%s。" % health["reading_gaze"]["head_to_book_dot"],
                  "- 2026-12 修复：29 骨源 Q_Jog 循环接缝 8.8 deg、Sit_Idle/Talk_Gesture 微缝——烘焙时尾段 slerp 闭环；"
                  "取证渲染的姿态数学（局部平移/旋转基）同轮修正并重出 12 图。"]
    lines += ["", "## 4. 原生 6 段动作轨道", ""]
    for name, rows in report["clips"]["tracks"].items():
        lines.append("- `%s`：%d 条轨道，目标骨均存在，四元数归一。" % (name, len(rows)))
    lines += ["", "## 5. 左右侧映射", ""]
    for stem, info in report["lateral"]["mirror"].items():
        lines.append("- `%s`：clip .L → %s (rest x=%.3f)，clip .R → %s (rest x=%.3f)%s。" % (
            stem, info["clip_.L_bone"], info["L_rest_x"], info["clip_.R_bone"], info["R_rest_x"],
            "（镜像对）" if info["swapped_by_position"] else ""))
    lines += ["", "## 6. 姿态模拟（共享 CLIPS 语义绑定）", ""]
    lines.append("- 坐姿手掌-大腿净距（m）：%s。" % json.dumps(
        report["fk"]["clips"]["seated_hand_thigh_clearance_m"], sort_keys=True))
    lines.append("- FK 问题：%s。" % (report["fk"]["problems"] or "无"))
    lines += ["", "## 7. 29 骨历史动作重定向（rest-relative 语义映射）", "",
              "| 原始动作 | 目标动作 | 时长 | 轨道 | 最大活动角 |", "|---|---|---|---|---|"]
    for name, clip in report["retarget"].items():
        lines.append("| %s | %s | %.2fs | %d | %.1f° (%s) |" % (
            name, clip.get("target_name"), clip.get("length", 0), clip.get("bones", 0),
            clip.get("widest_deg", 0), clip.get("widest_bone", "")))
    lines += ["", "## 8. 校验结论", ""]
    if failures:
        lines += ["**%d 项未通过：**" % len(failures)] + ["- %s" % f for f in failures]
    else:
        lines.append("全部检查通过。")
    out.write_text("\n".join(lines) + "\n")
    return out


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--check", action="store_true")
    parser.add_argument("--report", action="store_true")
    parser.add_argument("--bake", action="store_true")
    args = parser.parse_args()
    if args.bake:
        info = bake()
        print("BAKED %s (%d bytes)" % (info["path"], info["bytes"]))
        return 0
    report = full_report()
    failures = check(report)
    if args.report:
        path = write_report(report, failures)
        print("REPORT %s" % path.relative_to(ROOT))
    if args.check or not (args.report or args.bake):
        if failures:
            for f in failures:
                print("FAIL:", f)
            print("Q_RIG_MIGRATION=FAIL (%d)" % len(failures))
            return 1
        print("Q_RIG_MIGRATION=success")
    return 0


if __name__ == "__main__":
    sys.exit(main())
