#!/usr/bin/env python3
"""Production Q build contract: approved-source pins, reproducibility, and the
Q29 structural upgrade facts (Q29_PRODUCTION_SPEC tasks A–G).

The production model is built from two SHA-pinned inputs: the q29 school-uniform
model (`scenes/dev/q_new_test/q_new.glb`) and the approved 60-bone upload
(`art/character_models/q/new-Q_source.glb`) that donates the skeleton, the 13
face-morph names/deltas and the six production clips. The output must be
byte-reproducible and must keep the structural contract `tests/q_model_test.gd`
enforces in-engine.
"""
from __future__ import annotations

import hashlib
import sys
import unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "tools"))
import prepare_q as q
from merge_q_clips import load_glb
from build_q_upgrade import read_accessor, PRIM_SLOTS

EXPECTED_CLIPS = {
    "Q_Casual_Hand_Gesture": 21, "Q_Head_Movement": 3, "Q_Idle_Breathing": 7,
    "Q_Pose_Preview": 29, "Q_Slight_Body_Lean": 9, "Q_Face_Test": 1,
}
MORPH_NAMES = [
    "Eye_Blink_L", "Eye_Blink_R", "Brow_Raise", "Brow_Compress", "Brow_Asymmetric",
    "Frown", "Mouth_Open", "Mouth_Close", "Mouth_Wide", "Lip_Tension", "Jaw_Open",
    "Smile", "Smirk",
]
FINGER_SEGMENTS = ("Thumb", "Index", "Middle", "Ring", "Little")


class QProductionBuildTest(unittest.TestCase):
    @classmethod
    def setUpClass(cls) -> None:
        cls.source_bytes = q.SOURCE.read_bytes()
        cls.q29_bytes = q.Q29_SOURCE.read_bytes()
        cls.runtime_bytes = q.OUTPUT.read_bytes()
        cls.runtime, cls.runtime_bin = load_glb(q.OUTPUT)
        cls.approved, cls.approved_bin = load_glb(q.SOURCE)

    def test_exact_approved_sources_and_reproducible_output(self) -> None:
        self.assertEqual(hashlib.sha256(self.source_bytes).hexdigest(), q.SOURCE_SHA256)
        self.assertEqual(hashlib.sha256(self.q29_bytes).hexdigest(), q.Q29_SOURCE_SHA256)
        generated = q.prepare()
        mode, max_float_diff, diffs = q.compare_glb_semantically(self.runtime_bytes, generated)
        self.assertIn(
            mode,
            ("exact", "semantic"),
            f"rebuilt Q GLB diverged semantically from committed runtime GLB "
            f"(max_float_diff={max_float_diff:.3e}): {diffs[:10]}",
        )
        with self.assertRaisesRegex(ValueError, "approved Q source changed"):
            q.prepare(self.source_bytes[:-1] + bytes([self.source_bytes[-1] ^ 1]))
        with self.assertRaisesRegex(ValueError, "approved Q source changed"):
            q.prepare_hoodie_era(self.source_bytes[:-1] + bytes([self.source_bytes[-1] ^ 1]))

    def test_skeleton_is_the_fitted_60_joint_rig(self) -> None:
        import numpy as np
        from build_q_upgrade import global_rest
        self.assertEqual(len(self.runtime["skins"][0]["joints"]), 60)
        self.assertEqual(self.approved["skins"][0]["joints"], self.runtime["skins"][0]["joints"])
        self.assertEqual(self.runtime["scenes"][0]["nodes"], [69])
        self.assertEqual(self.runtime["nodes"][69].get("name"), "Q_Armature")

        # Names and parent-child hierarchy must match the approved 60-joint rig exactly.
        def parent_names(doc: dict) -> dict[str, str | None]:
            nodes = doc["nodes"]
            parent_of: dict[int, int] = {}
            for i, node in enumerate(nodes):
                for c in node.get("children", []):
                    parent_of[c] = i
            return {
                nodes[j]["name"]: (nodes[parent_of[j]]["name"] if j in parent_of else None)
                for j in doc["skins"][0]["joints"]
            }

        self.assertEqual(parent_names(self.approved), parent_names(self.runtime))

        # Freshly computed IBMs must be exact inverses of global rest transforms,
        # and hanging limbs must point downward in rest (cosine > 0.85).
        g_rest = global_rest(self.runtime, self.runtime["skins"][0]["joints"])
        ibms = read_accessor(self.runtime, self.runtime_bin,
                             self.runtime["skins"][0]["inverseBindMatrices"]).reshape(-1, 4, 4)
        max_err = 0.0
        for slot, j in enumerate(self.runtime["skins"][0]["joints"]):
            nm = self.runtime["nodes"][j]["name"]
            inv_g = ibms[slot].T  # glTF MAT4 is column-major
            max_err = max(max_err, float(np.abs(g_rest[nm] @ inv_g - np.eye(4)).max()))
        self.assertLess(max_err, 1e-4, f"max |G_rest @ IBM - I| = {max_err}")
        down = np.array([0.0, -1.0, 0.0])
        for stem in ("UpperArm", "Forearm", "Hand", "Thigh", "Shin"):
            for suf in ("L", "R"):
                nm = f"{stem}_{suf}"
                c = float(np.dot(g_rest[nm][:3, 1], down))
                self.assertGreater(c, 0.85, f"{nm} down-cosine {c:.3f}")

    def test_nine_meshes_sixteen_prim_material_slots(self) -> None:
        self.assertEqual([m["name"] for m in self.runtime["meshes"]],
                         [name for name, _ in PRIM_SLOTS])
        materials = [m["name"] for m in self.runtime["materials"]]
        slots = []
        for mesh in self.runtime["meshes"]:
            for prim in mesh["primitives"]:
                slots.append(materials[prim["material"]])
        expected = [mat for _, group in PRIM_SLOTS for _, mat in group]
        self.assertEqual(slots, expected)
        self.assertEqual(len(slots), 16)
        # The debug skeleton display never ships: exactly the 12 contracted
        # materials, 70 nodes, and nothing named "Preview".
        self.assertEqual(sorted(set(materials)), sorted(set(expected)))
        self.assertEqual(len(materials), 12)
        self.assertEqual(len(self.runtime["nodes"]), 70)
        self.assertFalse([n for n in self.runtime["nodes"] if "Preview" in n.get("name", "")])

    def test_thirteen_face_morphs_in_contracted_order(self) -> None:
        head = next(m for m in self.runtime["meshes"] if m["name"] == "Q_Head")
        self.assertEqual(head["extras"]["targetNames"], MORPH_NAMES)
        for prim in head["primitives"]:
            self.assertEqual(len(prim.get("targets", [])), 13)
        # every morph must carry real deltas somewhere on the head
        for index, name in enumerate(MORPH_NAMES):
            peak = 0.0
            for prim in head["primitives"]:
                delta = read_accessor(self.runtime, self.runtime_bin, prim["targets"][index]["POSITION"])
                peak = max(peak, float(abs(delta).max()))
            self.assertGreater(peak, 1e-4, f"morph {name} is inert")

    def test_six_clips_with_production_channel_counts(self) -> None:
        clips = {a["name"]: len(a["channels"]) for a in self.runtime.get("animations", [])}
        self.assertEqual(clips, EXPECTED_CLIPS)

    def test_weights_are_healthy_and_drive_fingers_and_eyes(self) -> None:
        names = [self.runtime["nodes"][j].get("name") for j in self.runtime["skins"][0]["joints"]]
        coverage = {name: 0.0 for name in names}
        for mesh in self.runtime["meshes"]:
            for prim in mesh["primitives"]:
                weights = read_accessor(self.runtime, self.runtime_bin, prim["attributes"]["WEIGHTS_0"])
                joints = read_accessor(self.runtime, self.runtime_bin, prim["attributes"]["JOINTS_0"])
                sums = weights.sum(axis=1)
                self.assertTrue(((sums > 0.98) & (sums < 1.02)).all(), mesh["name"])
                self.assertTrue((joints >= 0).all() and (joints < 60).all())
                for column in range(4):
                    for slot, weight in zip(joints[:, column].astype(int), weights[:, column]):
                        coverage[names[slot]] += float(weight)
        for name in names:
            if any(part in name for part in FINGER_SEGMENTS):
                self.assertGreater(coverage[name], 0.5, f"{name} never drives geometry")
        self.assertGreater(coverage["Eye_L"], 1.0)
        self.assertGreater(coverage["Eye_R"], 1.0)

        # Anti-bleed regression: no arm/hand weights on feet/lower legs, no leg/pelvis
        # weights on hands, and no L<->R cross-bleed below the crotch.
        import numpy as np
        arm_slots = np.array([i for i, n in enumerate(names)
                              if any(k in n for k in ("Clavicle", "UpperArm", "Forearm", "Hand") + FINGER_SEGMENTS)], dtype=int)
        leg_l = np.array([i for i, n in enumerate(names) if n in ("Thigh_L", "Shin_L", "Foot_L", "Toe_L")], dtype=int)
        leg_r = np.array([i for i, n in enumerate(names) if n in ("Thigh_R", "Shin_R", "Foot_R", "Toe_R")], dtype=int)
        low_slots = np.array([i for i, n in enumerate(names)
                              if n in ("Thigh_L", "Shin_L", "Foot_L", "Toe_L", "Thigh_R", "Shin_R", "Foot_R", "Toe_R", "Pelvis", "Spine", "Spine_01")], dtype=int)
        for mesh in self.runtime["meshes"]:
            if mesh["name"] == "Q_Eyes":
                continue
            for prim in mesh["primitives"]:
                pos = read_accessor(self.runtime, self.runtime_bin, prim["attributes"]["POSITION"])
                joints = read_accessor(self.runtime, self.runtime_bin, prim["attributes"]["JOINTS_0"]).astype(int)
                weights = read_accessor(self.runtime, self.runtime_bin, prim["attributes"]["WEIGHTS_0"])
                for k in range(4):
                    w = weights[:, k] > 0.001
                    j = joints[:, k]
                    in_arm = w & np.isin(j, arm_slots)
                    self.assertFalse((in_arm & (pos[:, 1] < 0.55)).any(),
                                     f"{mesh['name']} has arm weight below y=0.55")
                    self.assertFalse((in_arm & (pos[:, 1] < 0.84) & (np.abs(pos[:, 0]) <= 0.244)).any(),
                                     f"{mesh['name']} has arm weight on legs")
                    in_low = w & np.isin(j, low_slots)
                    self.assertFalse((in_low & (pos[:, 1] >= 0.58) & (pos[:, 1] < 0.84) & (np.abs(pos[:, 0]) > 0.244)).any(),
                                     f"{mesh['name']} has leg/pelvis weight on hands")
                    self.assertFalse((w & np.isin(j, leg_r) & (pos[:, 1] < 0.66) & (pos[:, 0] > 0.0)).any(),
                                     f"{mesh['name']} has R-leg weight on L-leg")
                    self.assertFalse((w & np.isin(j, leg_l) & (pos[:, 1] < 0.66) & (pos[:, 0] < 0.0)).any(),
                                     f"{mesh['name']} has L-leg weight on R-leg")

    def test_size_budget(self) -> None:
        self.assertLessEqual(len(self.runtime_bytes), 12 * 1024 * 1024)


if __name__ == "__main__":
    unittest.main()
