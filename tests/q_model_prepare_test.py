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
        self.assertEqual(q.prepare(), self.runtime_bytes)
        with self.assertRaisesRegex(ValueError, "approved Q source changed"):
            q.prepare(self.source_bytes[:-1] + bytes([self.source_bytes[-1] ^ 1]))
        with self.assertRaisesRegex(ValueError, "approved Q source changed"):
            q.prepare_hoodie_era(self.source_bytes[:-1] + bytes([self.source_bytes[-1] ^ 1]))

    def test_skeleton_is_the_approved_60_joint_rig_verbatim(self) -> None:
        self.assertEqual(len(self.runtime["skins"][0]["joints"]), 60)
        self.assertEqual(self.approved["skins"][0]["joints"], self.runtime["skins"][0]["joints"])
        self.assertEqual(self.runtime["scenes"][0]["nodes"], [69])
        self.assertEqual(self.runtime["nodes"][69].get("name"), "Q_Armature")

        def ibm(doc: dict, blob: bytes) -> bytes:
            acc = doc["accessors"][doc["skins"][0]["inverseBindMatrices"]]
            view = doc["bufferViews"][acc["bufferView"]]
            base = view.get("byteOffset", 0) + acc.get("byteOffset", 0)
            return blob[base:base + view["byteLength"]]

        self.assertEqual(ibm(self.approved, self.approved_bin), ibm(self.runtime, self.runtime_bin))
        approved_nodes = [self.approved["nodes"][j] for j in self.approved["skins"][0]["joints"]]
        runtime_nodes = [self.runtime["nodes"][j] for j in self.runtime["skins"][0]["joints"]]
        self.assertEqual(approved_nodes, runtime_nodes)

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

    def test_size_budget(self) -> None:
        self.assertLessEqual(len(self.runtime_bytes), 12 * 1024 * 1024)


if __name__ == "__main__":
    unittest.main()
