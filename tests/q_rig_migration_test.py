#!/usr/bin/env python3
"""Q rig & animation capability migration tests (owner brief §7).

Twelve required categories, each asserted from measurements produced by
`tools/q_rig_migration.py` (rest-pose geometry, skin weights, clip tracks,
FK pose simulation, rest-relative retargeting). The Godot-side scene/dialogue
regression (category 11) runs in `tests/q_model_test.gd` and the capture
workflows; here the wiring those tests drive is checked statically.
"""
from __future__ import annotations

import math
import re
import sys
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
sys.path.insert(0, str(ROOT / "tools"))

import q_rig_migration as qrm  # noqa: E402
from glb_io import decode  # noqa: E402

PRODUCTION_SHA256 = "1bdc1fc6f1982fd814fd6dea078ddbc4e30498e66bc38ca60cd301f4f1a62e89"
PRODUCTION_BYTES = 3_152_768  # Rebuilt upright q29 with fitted 60-bone rig and embedded albedo+normal WebP maps
# Size budget: Q29_PRODUCTION_SPEC.md task F targets <= 10 MiB for this entry and
# forbids geometry reduction ("禁止缩减几何"), so the old 1536 KiB per-entry line
# cannot survive the 60k-triangle upgrade. check_q_parity's hard gate is 12 MiB.
PRODUCTION_BUDGET = 10 * 1024 * 1024


class QRigMigrationTest(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.model = qrm.Model.load(qrm.PRODUCTION)
        cls.report = qrm.full_report()
        cls.failures = qrm.check(cls.report)

    # 1. production identity and appearance assets
    def test_1_production_identity_and_appearance_assets(self):
        import hashlib
        data = qrm.PRODUCTION.read_bytes()
        self.assertEqual(hashlib.sha256(data).hexdigest(), PRODUCTION_SHA256)
        self.assertEqual(len(data), PRODUCTION_BYTES)
        self.assertLess(len(data), PRODUCTION_BUDGET, "Q29 spec size target (see PRODUCTION_BUDGET)")
        doc = self.model.doc
        mesh_names = sorted(m.get("name", "") for m in doc["meshes"])
        for name in ("Q_Body", "Q_Eyes", "Q_Feet", "Q_Hair", "Q_Hands", "Q_Head",
                     "Q_Hood", "Q_Hoodie", "Q_HoodieDetails"):
            self.assertIn(name, mesh_names)
        self.assertEqual(len(doc["images"]), 2, "the albedo and normal WebP maps must stay embedded")
        textured = [m.get("name") for m in doc["materials"]
                    if "baseColorTexture" in m.get("pbrMetallicRoughness", {})]
        self.assertEqual(sorted(textured),
                         ["Q_Mat_Hair", "Q_Mat_Hoodie", "Q_Mat_HoodieRib", "Q_Mat_Iris",
                          "Q_Mat_MouthInner", "Q_Mat_Pupil", "Q_Mat_Sclera", "Q_Mat_Shoes",
                          "Q_Mat_Skin", "Q_Mat_SkinBody", "Q_Mat_Sole", "Q_Mat_Trousers"])

    # 2. skeleton hierarchy and key semantic bones
    def test_2_skeleton_hierarchy_and_semantic_bones(self):
        rig = self.report["rig"]
        self.assertEqual(rig["old_joints"], 16)
        self.assertEqual(rig["new_joints"], 60)
        self.assertEqual(rig["new_resolved"]["missing"], [])
        self.assertEqual(rig["old_resolved"]["missing"],
                         ["chest", "shoulder.L", "shoulder.R"])
        # Parent chain: Pelvis -> Spine -> Spine_01 -> Spine_02 -> Chest -> Neck -> Head.
        chain = ["Pelvis", "Spine", "Spine_01", "Spine_02", "Chest", "Neck", "Head"]
        nodes = self.model.doc["nodes"]
        parent_of = {}
        for i, n in enumerate(nodes):
            for c in n.get("children", []):
                parent_of[c] = i
        by_name = self.model.node_index_by_name()
        for child, parent in zip(chain[1:], chain[:-1]):
            self.assertEqual(nodes[parent_of[by_name[child]]].get("name"), parent,
                             "%s must hang under %s" % (child, parent))

    # 3. the thirteen face morphs
    def test_3_thirteen_face_morphs(self):
        clips = self.report["clips"]
        self.assertTrue(clips["face_morphs_ok"], clips["morphs"])
        self.assertEqual(sorted(clips["morphs"].get("Q_Head", [])),
                         sorted(qrm.EXPECTED_MORPHS))
        self.assertGreater(len(clips["morphs"].get("Q_Head", [])), 0)

    # 4. complete legacy action inventory
    def test_4_legacy_action_inventory_is_complete(self):
        inventory = {row[0] for row in qrm.LEGACY_ACTION_INVENTORY}
        shared = set(qrm.parse_shared_clips())
        for clip in shared:
            self.assertIn(clip, inventory, "shared clip %s has no inventory row" % clip)
        origins = " ".join(row[2] for row in qrm.LEGACY_ACTION_INVENTORY)
        for clip in qrm.LEGACY_CLIPS:
            self.assertIn(clip, origins,
                          "historical clip %s has no inventory row" % clip)
        for action in ("idle", "walk", "talk", "reading/book/page", "wave"):
            self.assertIn(action, inventory)
        results = {row[0]: row[3] for row in qrm.LEGACY_ACTION_INVENTORY}
        for action, result in results.items():
            self.assertTrue(result.strip(), "action %s has an empty migration result" % action)

    # 5. animation track mapping completeness
    def test_5_track_mapping_completeness(self):
        clips = self.report["clips"]
        wrapper = qrm.WRAPPER.read_text()
        layers = dict(re.findall(r'"(\w+)": PackedStringArray\(([^\)]*)\)', wrapper))
        for layer, src in layers.items():
            for clip in re.findall(r'"([^"]+)"', src):
                if "/" in clip:
                    library, bare = clip.split("/", 1)
                    self.assertEqual(library, "legacy_motion")
                    self.assertTrue(qrm.LEGACY_LIBRARY.exists())
                    self.assertIn(bare, qrm.LEGACY_LIBRARY.read_text(),
                                  "baked library lost %s" % bare)
                else:
                    self.assertIn(clip, clips["present"],
                                  "layer %s references unknown clip %s" % (layer, clip))
        retarget = self.report["retarget"]
        self.assertEqual(len(retarget), len(qrm.LEGACY_CLIPS))
        for name, clip in retarget.items():
            self.assertNotIn("error", clip, name)
            self.assertEqual(clip["bones"], 19, "%s must map all 19 shared bones" % name)

    # 6. valid bone transforms during playback (FK + key validity)
    def test_6_bone_transforms_valid_during_playback(self):
        self.assertEqual(self.report["clips"]["invalid"], [])
        self.assertEqual(self.report["fk"]["problems"], [])
        text = qrm.LEGACY_LIBRARY.read_text()
        values = re.findall(r"PackedFloat32Array\(([^)]*)\)", text)
        self.assertGreater(len(values), 0)
        for block in values:
            numbers = [float(v) for v in block.split(",")]
            self.assertEqual(len(numbers) % 6, 0)
            for i in range(2, len(numbers), 6):
                q = numbers[i:i + 4]
                norm = math.sqrt(sum(v * v for v in q))
                self.assertAlmostEqual(norm, 1.0, places=2,
                                       msg="baked quaternion out of unit range")

    # 7. skin weight legality
    def test_7_skin_weight_legality(self):
        w = self.report["weights"]
        self.assertGreater(w["vertices"], 9000)
        self.assertEqual(w["bad_sum"], [])
        self.assertEqual(w["bad_range"], [])
        self.assertEqual(w["bad_nan"], [])
        self.assertEqual(w["over_four"], [])

    # 8. left/right limb mapping correctness
    def test_8_left_right_mapping(self):
        lateral = self.report["lateral"]
        self.assertEqual(sorted(lateral["mirrored_stems"]), sorted(qrm.SIDE_PAIRS))
        for stem, info in lateral["mirror"].items():
            self.assertLess(info["L_rest_x"], info["R_rest_x"],
                            "clip .L must land on the skeleton -X side for %s" % stem)
            self.assertTrue(info["swapped_by_position"], stem)
        # Walk swings the thighs oppositely (semantic X signs).
        clips = qrm.parse_shared_clips()
        l_mid = qrm.sample_keys(clips["walk"]["tracks"]["thigh.L"], 0.5)
        r_mid = qrm.sample_keys(clips["walk"]["tracks"]["thigh.R"], 0.5)
        self.assertLess(l_mid[0] * r_mid[0], 0.0)
        # Retargeted legacy walk keeps both thighs moving in opposite phase.
        walk = qrm.retarget_clips()["clips"]["Q_Walk"]["_keys"]
        by_bone = {bone: keys for bone, keys in walk.items()}
        self.assertIn("Thigh_L", by_bone)
        self.assertIn("Thigh_R", by_bone)

        def span_deg(keys):
            first = keys[0][1]
            return max(math.degrees(qrm.quat_angle(
                qrm.quat_mul(qrm.quat_conj(first), k[1]))) for k in keys)

        self.assertGreater(span_deg(by_bone["Thigh_L"]), 5.0)
        self.assertGreater(span_deg(by_bone["Thigh_R"]), 5.0)

    # 9. independent finger control
    def test_9_finger_independent_control(self):
        counts = self.report["weights"]["finger_counts"]
        self.assertEqual(len(counts), 30)
        for name, count in counts.items():
            self.assertGreater(count, 0, "%s drives no skin" % name)
        nodes = self.model.doc["nodes"]
        parent_of = {}
        for i, n in enumerate(nodes):
            for c in n.get("children", []):
                parent_of[c] = i
        by_name = self.model.node_index_by_name()
        for side in ("L", "R"):
            for finger in ("Thumb", "Index", "Middle", "Ring", "Little"):
                parent = "Hand_%s" % side
                for segment in (1, 2, 3):
                    bone = "%s_%02d_%s" % (finger, segment, side)
                    self.assertEqual(
                        nodes[parent_of[by_name[bone]]].get("name"), parent,
                        "%s must chain from %s" % (bone, parent))
                    parent = bone
        # The native hand-gesture clip moves finger joints.
        anim = next(a for a in self.model.doc["animations"]
                    if a.get("name") == "Q_Casual_Hand_Gesture")
        moved = {self.model.doc["nodes"][ch["target"]["node"]].get("name")
                 for ch in anim["channels"] if ch["target"]["path"] == "rotation"}
        self.assertGreater(len([n for n in moved if re.match(r"\w+_\d\d_[LR]$", n)]), 5,
                           "Q_Casual_Hand_Gesture should animate finger joints")

    # 10. six approved native clips keep working
    def test_10_native_clips_compatible(self):
        clips = self.report["clips"]
        self.assertEqual(sorted(clips["present"]), sorted(qrm.NATIVE_CLIPS))
        for name, rows in clips["tracks"].items():
            self.assertGreater(len(rows), 0, name)
        inventory = {row[0]: row[3] for row in qrm.LEGACY_ACTION_INVENTORY}
        for action in ("head_movement", "hand_gesture", "body_lean",
                       "pose_preview", "face_test"):
            self.assertIn(action, inventory)

    # 11. dialogue / reading / interaction wiring (engine side: q_model_test.gd)
    def test_11_dialogue_reading_interaction_wiring(self):
        wrapper = qrm.WRAPPER.read_text()
        self.assertIn('dialogue_clip = "talk"', wrapper)
        self.assertIn("q_textbook_cues.gd", wrapper)
        self.assertIn("biology_textbook.tscn", wrapper)
        engine = (ROOT / "tests/q_model_test.gd").read_text()
        for needle in ("recitation", "dialogue", "textbook"):
            self.assertIn(needle, engine.lower(),
                          "engine regression must cover %s" % needle)
        # play_action must hand looping adopted clips (legacy_* etc.) back after
        # one cycle - the pinned "plays once" action contract.
        visual = (ROOT / "scripts/actors/character_visual_animation.gd").read_text()
        self.assertIn("_action_watchdog", visual)
        self.assertIn("create_timer", visual)

    # 12. export package size budget
    def test_12_export_size_budget(self):
        self.assertLess(qrm.PRODUCTION.stat().st_size, PRODUCTION_BUDGET)
        self.assertTrue(qrm.LEGACY_LIBRARY.exists())
        self.assertLess(qrm.LEGACY_LIBRARY.stat().st_size, 1500 * 1024,
                        "the baked legacy library is part of the Windows export")
        for path in (qrm.PRODUCTION, qrm.LEGACY_LIBRARY):
            self.assertLess(path.stat().st_size, 12 * 1024 * 1024, path.name)

    # pose spot checks (owner brief §7 end): arms up, arms crossed, head turns
    def test_pose_spot_checks(self):
        model, rig = self.model, qrm.resolve_rig(self.model)
        index_by_name = model.node_index_by_name()
        resolved = rig["resolved"]

        def hand_pos(offsets):
            pose = qrm.fk_pose(model, resolved, offsets)
            return {side: pose[index_by_name[resolved["hand.%s" % side]]][1]
                    for side in ("L", "R")}

        rest = hand_pos({})
        raised = hand_pos({"upper_arm.L": (0, 0, 150), "upper_arm.R": (0, 0, -150)})
        self.assertGreater(raised["L"][1], rest["L"][1] + 0.3, "Z + raises the .L arm")
        self.assertGreater(raised["R"][1], rest["R"][1] + 0.3, "Z - raises the .R arm")
        crossed = hand_pos({"upper_arm.L": (0, 0, -40), "upper_arm.R": (0, 0, 40),
                            "fore_arm.L": (-90, 0, 0), "fore_arm.R": (-90, 0, 0)})
        self.assertGreater(crossed["L"][0], rest["L"][0] - 0.02,
                           "crossing pulls the .L hand toward the centre line")
        self.assertLess(crossed["R"][0], rest["R"][0] + 0.02)
        turned = qrm.fk_pose(model, resolved, {"head": (0, 60, 0)})
        head = turned[index_by_name[resolved["head"]]][0]
        angle = math.degrees(qrm.quat_angle(
            qrm.quat_mul(qrm.quat_conj(qrm.basis_to_quat(
                model.global_rest()[index_by_name[resolved["head"]]][0])), head)))
        self.assertGreater(angle, 40.0, "60 deg yaw key must visibly turn the head")

    def test_animation_health(self):
        h = qrm.animation_health_report()
        self.assertFalse([k for k, v in h["seams"].items() if v > 0.5],
                         "loop seam pops: %s" % h["seams"])
        self.assertGreaterEqual(len(h["seams"]), 18, h["seams"])
        for key, v in h["finger_curls"].items():
            self.assertGreaterEqual(v["inward_m"], 0.005, key)
            self.assertGreaterEqual(v["reach_kept"], 0.95, key)
            self.assertLessEqual(v["reach_kept"], 1.02, key)
        self.assertGreaterEqual(h["reading_gaze"]["head_to_book_dot"], 0.86,
                                h["reading_gaze"])

    def test_tool_check_passes(self):
        self.assertEqual(self.failures, [], "\n".join(self.failures))


if __name__ == "__main__":
    unittest.main(verbosity=2)
