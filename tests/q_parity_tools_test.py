"""Tests for tools/merge_q_clips.py and tools/check_q_parity.py.

The two tools are the Blender-side iteration loop for the new-Q production
upgrade (art/character_models/q/Q29_PRODUCTION_SPEC.md): merge moves the six
authored clips into the candidate byte-for-byte, parity verifies the structural
contract q_model_test.gd enforces in-engine. The production GLB itself is the
positive fixture; the dev asset (scenes/dev/q_new_test/q_new.glb) is the
documented negative fixture.
"""
from __future__ import annotations

import shutil
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
REFERENCE = ROOT / "assets/models/q/new-Q.glb"
DEV_ASSET = ROOT / "scenes/dev/q_new_test/q_new.glb"
MERGE = ROOT / "tools/merge_q_clips.py"
PARITY = ROOT / "tools/check_q_parity.py"
CLIP_NAMES = [
    "Q_Casual_Hand_Gesture", "Q_Face_Test", "Q_Head_Movement",
    "Q_Idle_Breathing", "Q_Pose_Preview", "Q_Slight_Body_Lean",
]


def run_tool(script: Path, *args: str) -> subprocess.CompletedProcess:
    return subprocess.run(
        [sys.executable, str(script), *args],
        cwd=ROOT, capture_output=True, text=True, timeout=300,
    )


class ParityToolTest(unittest.TestCase):
    def test_production_reference_passes_its_own_contract(self) -> None:
        result = run_tool(PARITY, str(REFERENCE))
        self.assertEqual(result.returncode, 0,
                         f"stdout:\n{result.stdout}\nstderr:\n{result.stderr}")
        self.assertIn("summary: ", result.stdout)
        self.assertIn("0 failed", result.stdout)

    def test_dev_asset_reports_every_major_gap(self) -> None:
        """The isolated 29-bone dev asset must fail loudly, naming the gaps."""
        result = run_tool(PARITY, str(DEV_ASSET))
        self.assertEqual(result.returncode, 1, result.stdout)
        stdout = result.stdout
        self.assertIn("FAIL skeleton.count", stdout)
        self.assertIn("FAIL mesh.names", stdout)
        self.assertIn("FAIL morph.count", stdout)
        self.assertIn("FAIL animation.clips", stdout)
        self.assertIn("Q_Head_Movement", stdout)  # missing clip named explicitly
        self.assertIn("Q_Idle_Breathing", stdout)


class MergeToolTest(unittest.TestCase):
    def test_merge_into_reference_keeps_contract_green(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            out = Path(tmp) / "merged.glb"
            merged = run_tool(MERGE, "--source", str(REFERENCE),
                              "--candidate", str(REFERENCE), "--output", str(out))
            self.assertEqual(merged.returncode, 0,
                             f"stdout:\n{merged.stdout}\nstderr:\n{merged.stderr}")
            for name in CLIP_NAMES:
                self.assertIn(f"COPIED {name}", merged.stdout)
            self.assertIn("dropped=0", merged.stdout)
            checked = run_tool(PARITY, str(out))
            self.assertEqual(checked.returncode, 0,
                             f"stdout:\n{checked.stdout}\nstderr:\n{checked.stderr}")

    def test_merge_replaces_rather_than_duplicates(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            out = Path(tmp) / "merged.glb"
            for _ in range(2):
                run_tool(MERGE, "--source", str(REFERENCE),
                         "--candidate", str(REFERENCE), "--output", str(out))
            sys.path.insert(0, str(ROOT / "tools"))
            from merge_q_clips import load_glb  # noqa: PLC0415
            gltf, _ = load_glb(out)
            names = [a.get("name") for a in gltf.get("animations", [])]
            self.assertEqual(sorted(names), sorted(CLIP_NAMES),
                             f"animation names after re-merge: {names}")

    @staticmethod
    def _truncate_head_morphs(src: Path, dst: Path, keep: int) -> None:
        sys.path.insert(0, str(ROOT / "tools"))
        from merge_q_clips import load_glb, save_glb  # noqa: PLC0415
        gltf, bin_chunk = load_glb(src)
        for mesh in gltf["meshes"]:
            if mesh.get("name") != "Q_Head":
                continue
            names = mesh.get("extras", {}).get("targetNames")
            if isinstance(names, list):
                mesh.setdefault("extras", {})["targetNames"] = names[:keep]
            for primitive in mesh.get("primitives", []):
                if "targets" in primitive:
                    primitive["targets"] = primitive["targets"][:keep]
        save_glb(dst, gltf, bin_chunk)

    def test_merge_detects_morph_count_mismatch(self) -> None:
        """Face_Test writes 13 weights/key; a head mesh with fewer morphs must fail."""
        with tempfile.TemporaryDirectory() as tmp:
            candidate = Path(tmp) / "seven_morphs.glb"
            out = Path(tmp) / "merged.glb"
            self._truncate_head_morphs(REFERENCE, candidate, keep=7)
            result = run_tool(MERGE, "--source", str(REFERENCE),
                              "--candidate", str(candidate), "--output", str(out))
            self.assertEqual(result.returncode, 2, result.stdout)
            self.assertIn("morph mismatch", result.stdout)
            self.assertIn("Q_Face_Test", result.stdout)

    def test_merge_into_dev_asset_requires_allow_drop_and_reports(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            out = Path(tmp) / "merged.glb"
            strict = run_tool(MERGE, "--source", str(REFERENCE),
                              "--candidate", str(DEV_ASSET), "--output", str(out))
            self.assertEqual(strict.returncode, 2, strict.stdout)
            self.assertIn("DROPPED", strict.stdout)
            # Finger phalanx channels the single-joint dev rig cannot host:
            self.assertIn("Middle_02", strict.stdout)
            # Face_Test targets the Q_Head mesh node the dev asset does not have:
            self.assertIn("Q_Head", strict.stdout)
            lenient = run_tool(MERGE, "--source", str(REFERENCE),
                               "--candidate", str(DEV_ASSET), "--output", str(out),
                               "--allow-drop")
            self.assertEqual(lenient.returncode, 0, lenient.stdout)
            self.assertIn("DROPPED", lenient.stdout)


if __name__ == "__main__":
    unittest.main()
