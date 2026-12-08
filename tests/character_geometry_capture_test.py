#!/usr/bin/env python3
"""Test capture orchestration/cache restoration with explicitly synthetic fixtures.

These fixture PNGs never render a character and are NOT game or Godot evidence. Real
rendering remains the separate Xvfb workflow on its exact code head.
"""
from __future__ import annotations

import base64
import hashlib
import io
import math
import json
import os
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest

from PIL import Image

ROOT = Path(__file__).resolve().parents[1]
MODELS = {"n": "assets/models/teacher-n/teacher-n.glb",
          "student": "assets/models/protagonist/protagonist.glb",
          "protagonist": "assets/models/protagonist/Protagonist_Character.glb"}
MOTION = "assets/characters/protagonist/protagonist_motion.tres"
Q_MODEL = "assets/models/q/new-Q.glb"
Q_LOOK = "assets/characters/q/q_look.tres"
Q_MOTION = "assets/characters/q/q_motion.tres"


def write(path: Path, text: str, executable: bool = False) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(text)
    if executable:
        path.chmod(0o755)


class GeometryCaptureOrchestrationTest(unittest.TestCase):
    def fixture(self, folder: Path, fail: str = "", dense: bool = False,
                group: str = "n", frames: str = "face,hands",
                same_models: bool = False) -> subprocess.CompletedProcess:
        baseline = folder / "baseline"
        shots = folder / "docs/screenshots/character_integration"
        shots.mkdir(parents=True, exist_ok=True)
        for variant in ("baseline", "after"):
            Image.new("RGB", (40, 40), "red").save(shots / f"n_stale__{variant}.png")
        for label, relative in MODELS.items():
            write(folder / relative, "fixture-head-" + label)
            write(folder / (relative + ".import"), f'path="res://.godot/imported/{label}.scn"\n')
            base_model = "fixture-head-" + label if same_models else "fixture-base-" + label
            write(baseline / (label + ".glb"), base_model)
            write(baseline / (label + ".tres"), "fixture-base-look-" + label)
        write(folder / "assets/characters/teacher_n/teacher_n_look.tres", "fixture-head-look-n")
        write(folder / "assets/characters/classroom_student/student_look.tres", "fixture-head-look-student")
        write(folder / "assets/characters/protagonist/protagonist_look.tres", "fixture-head-look-protagonist")
        write(folder / MOTION, "fixture-head-walk")
        write(baseline / "protagonist_motion.tres", "fixture-base-walk")
        write(folder / Q_MODEL, "fixture-head-q")
        write(folder / (Q_MODEL + ".import"), 'path="res://.godot/imported/q.scn"\n')
        write(baseline / "q.glb", "fixture-base-q")
        write(baseline / "q.tres", "fixture-base-look-q")
        write(folder / Q_LOOK, "fixture-head-look-q")
        write(folder / Q_MOTION, "fixture-head-q-walk")
        write(baseline / "q_motion.tres", "fixture-base-q-walk")
        # The exact values identify synthetic test revisions, never a real evidence run.
        write(baseline / "base-sha.txt", "fixture-base-revision\n")
        tools = folder / "bin"
        write(tools / "git", '#!/bin/sh\nprintf "%s\\n" "fixture-head-revision"\n', True)
        write(tools / "xvfb-run", '#!/bin/sh\nwhile [ "${1#-}" != "$1" ]; do shift; done\nexec "$@"\n', True)
        write(tools / "fixture-engine", f"#!{sys.executable}\n" + r'''
# Intentionally synthetic: checks file/process sequencing, not glTF or rendering.
import os, sys
from pathlib import Path
from PIL import Image
if '--version' in sys.argv:
    print('fixture-not-godot')
    raise SystemExit(0)
models = [('n', 'assets/models/teacher-n/teacher-n.glb'),
          ('student', 'assets/models/protagonist/protagonist.glb'),
          ('protagonist', 'assets/models/protagonist/Protagonist_Character.glb'),
          ('q', 'assets/models/q/new-Q.glb')]
base = any(Path(path).read_text().startswith('fixture-base') for _, path in models)
if '--import' in sys.argv:
    if base and os.environ.get('FIXTURE_FAIL') == 'baseline-import':
        print('ERROR: synthetic baseline import failure')
        raise SystemExit(6)
    for label, path in models:
        for suffix in ['scn', 'md5']:
            target = Path(f'.godot/imported/{label}.{suffix}')
            target.parent.mkdir(parents=True, exist_ok=True)
            target.write_text('fixture-cache-' + Path(path).read_text())
    raise SystemExit(0)
variant = next(a.split('=', 1)[1] for a in sys.argv if a.startswith('--variants='))
group = next(a.split('=', 1)[1] for a in sys.argv if a.startswith('--group='))
leg = 'base' if variant == 'baseline' else 'head'
if group in ('protagonist', 'compare_p'):
    assert Path('assets/characters/protagonist/protagonist_motion.tres').read_text() == f'fixture-{leg}-walk'
    protagonist_model = Path('assets/models/protagonist/Protagonist_Character.glb')
    assert Path('.godot/imported/protagonist.scn').read_text() == 'fixture-cache-' + protagonist_model.read_text()
    if group == 'compare_p':
        expected_input = Path(os.environ['GEOMETRY_BASELINE' if variant == 'baseline' else 'GEOMETRY_VAULT']) / 'protagonist.glb'
        assert protagonist_model.read_text() == expected_input.read_text()
if group == 'compare_q':
    # Q's own GLB, look and motion profile move together, and the imported mesh is the
    # leg's own: a material-only swap would pass a look check and fail here.
    assert Path('assets/models/q/new-Q.glb').read_text() == f'fixture-{leg}-q'
    assert Path('assets/characters/q/q_motion.tres').read_text() == f'fixture-{leg}-q-walk'
    assert Path('.godot/imported/q.scn').read_text() == f'fixture-cache-fixture-{leg}-q'
if variant == 'baseline' and os.environ.get('FIXTURE_FAIL') == 'baseline-capture':
    print('ARTNOTE: RESULT: FAILURE')
    raise SystemExit(7)
folder = Path('docs/screenshots/character_integration')
folder.mkdir(parents=True, exist_ok=True)
dense = bool(os.environ.get('FIXTURE_DENSE'))
kinds = ['face', 'hands', 'seated', 'cloth', 'profile', 'walk', 'lectern'] if dense else ['face', 'hands']
# The real script photographs `--frames`; honour it so a fixture cannot claim a panel
# the capture never asked for.
asked = next((a.split('=', 1)[1] for a in sys.argv if a.startswith('--frames=')), '')
if asked and not dense:
    kinds = [kind for kind in asked.split(',') if kind]
for kind in kinds:
    # Explicit high-entropy synthetic panels exercise annotation rounding and resizing.
    if dense:
        image = Image.effect_noise((520, 380), 95).convert('RGB')
    else:
        image = Image.new('RGB', (40, 40), '#336699' if base else '#bb7733')
    image.save(folder / f'{group}_{kind}__{variant}.png')
    print(f'ARTSHEET: {group}_{kind}__{variant}.jpg synthetic-fixture-not-evidence')
(folder / f'CHARACTER_INTEGRATION_{group}.log').write_text('synthetic fixture only\n')
print('ARTNOTE: RESULT: SUCCESS')
''', True)
        env = dict(os.environ, PATH=str(tools) + os.pathsep + os.environ["PATH"],
                   GODOT_BIN=str(tools / "fixture-engine"), EVIDENCE_PYTHON=sys.executable,
                   FIXTURE_FAIL=fail, FIXTURE_DENSE="1" if dense else "")
        return subprocess.run(["bash", str(ROOT / "tools/capture_character_geometry.sh"),
                               group, frames, str(baseline)], cwd=folder, env=env,
                              text=True, capture_output=True, timeout=30)

    def assert_restored(self, folder: Path) -> None:
        self.assertEqual((folder / MOTION).read_text(), "fixture-head-walk")
        for label, relative in MODELS.items():
            self.assertEqual((folder / relative).read_text(), "fixture-head-" + label)
            for suffix in ("scn", "md5"):
                self.assertEqual((folder / f".godot/imported/{label}.{suffix}").read_text(),
                                 "fixture-cache-fixture-head-" + label)
            self.assertEqual((folder / (relative + ".import")).read_text(),
                             f'path="res://.godot/imported/{label}.scn"\n')

    def test_actual_base_inputs_and_panel_order_are_recorded_and_head_cache_restored(self) -> None:
        with tempfile.TemporaryDirectory() as directory:
            folder = Path(directory)
            result = self.fixture(folder)
            self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
            self.assert_restored(folder)
            shots = folder / "docs/screenshots/character_integration"
            manifest = json.loads((shots / "geometry_comparison_n.json").read_text())
            self.assertTrue(manifest["status"].startswith("complete;"))
            self.assertEqual(len(manifest["rendered_sheets"]), 2)
            self.assertEqual(set(manifest["models"]), {"n", "student"})
            for label, entry in manifest["models"].items():
                self.assertEqual(entry["baseline_sha256"], hashlib.sha256(("fixture-base-" + label).encode()).hexdigest())
                self.assertEqual(entry["head_sha256"], hashlib.sha256(("fixture-head-" + label).encode()).hexdigest())
            with Image.open(shots / "n_hands__geometry_base_after.png") as image:
                self.assertEqual(image.getpixel((20, 40)), (0x33, 0x66, 0x99))
                self.assertEqual(image.getpixel((64, 40)), (0xbb, 0x77, 0x33))
            log = (folder / "capture.log").read_text()
            self.assertEqual(log.count("ARTSHEET: "), 2)

    def test_protagonist_swap_uses_both_production_profiles_and_restores_them(self) -> None:
        for fail in ("", "baseline-capture"):
            with self.subTest(fail=fail), tempfile.TemporaryDirectory() as directory:
                folder = Path(directory)
                result = self.fixture(folder, group="protagonist", fail=fail)
                self.assertEqual(result.returncode != 0, bool(fail), result.stdout + result.stderr)
                self.assert_restored(folder)
                manifest = folder / "docs/screenshots/character_integration/geometry_comparison_protagonist.json"
                info = json.loads(manifest.read_text())
                self.assertEqual(set(info["models"]), {"protagonist"})
                self.assertEqual(info["motion_profiles"]["protagonist"], {
                    "baseline_sha256": hashlib.sha256(b"fixture-base-walk").hexdigest(),
                    "head_sha256": hashlib.sha256(b"fixture-head-walk").hexdigest(),
                })
                self.assertEqual(info["status"].startswith("complete;"), not fail)

    def test_every_preview_fits_the_published_chunk_budget(self) -> None:
        with tempfile.TemporaryDirectory() as directory:
            folder = Path(directory)
            result = self.fixture(folder, dense=True)
            self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
            self.assert_restored(folder)
            log = (folder / "capture.log").read_text()
            chunks = 0
            published = []
            for line in log.splitlines():
                if not line.startswith("ARTSHEET: "):
                    continue
                _, name, text = line.split()
                published.append(name)
                chunks += math.ceil(len(text) / 4000)
                with Image.open(io.BytesIO(base64.b64decode(text, validate=True))) as preview:
                    self.assertGreater(preview.width, 300)
            self.assertEqual(len(published), 7)
            self.assertIn("n_seated__geometry_base_after.jpg", published)
            self.assertLessEqual(chunks, 46)
            with Image.open(folder / "docs/screenshots/character_integration/n_seated__geometry_base_after.png") as png:
                self.assertEqual(png.size, (1044, 400), "never shrink the artifact's original panel")

    def test_failed_baseline_import_does_not_report_a_comparison_or_leave_old_meshes(self) -> None:
        with tempfile.TemporaryDirectory() as directory:
            folder = Path(directory)
            result = self.fixture(folder, "baseline-import")
            self.assertNotEqual(result.returncode, 0)
            self.assert_restored(folder)
            self.assertNotIn("ARTSHEET: ", (folder / "capture.log").read_text())

    def test_failed_baseline_capture_restores_head_bytes_and_import_cache(self) -> None:
        with tempfile.TemporaryDirectory() as directory:
            folder = Path(directory)
            result = self.fixture(folder, "baseline-capture")
            self.assertNotEqual(result.returncode, 0)
            self.assert_restored(folder)
            self.assertNotIn("ARTSHEET: ", (folder / "capture.log").read_text())


    def test_q_native_comparison_swaps_q_glb_look_and_motion_and_restores_them(self) -> None:
        """#384: Q's dual-session comparison, not only the protagonist's."""
        with tempfile.TemporaryDirectory() as directory:
            folder = Path(directory)
            result = self.fixture(folder, group="compare_q", frames="cp_front,ms_blink")
            self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
            self.assert_restored(folder)
            self.assertEqual((folder / Q_MODEL).read_text(), "fixture-head-q")
            self.assertEqual((folder / Q_MOTION).read_text(), "fixture-head-q-walk")
            shots = folder / "docs/screenshots/character_integration"
            manifest = json.loads((shots / "geometry_comparison_compare_q.json").read_text())
            self.assertEqual(set(manifest["models"]), {"q"})
            self.assertTrue(manifest["has_model_asset_delta"])
            self.assertEqual(manifest["model_asset_changes"], {"q": True})
            self.assertEqual(manifest["models"]["q"]["baseline_sha256"],
                             hashlib.sha256(b"fixture-base-q").hexdigest())
            self.assertEqual(manifest["models"]["q"]["head_sha256"],
                             hashlib.sha256(b"fixture-head-q").hexdigest())
            self.assertEqual(manifest["looks"]["q"]["baseline_sha256"],
                             hashlib.sha256(b"fixture-base-look-q").hexdigest())
            self.assertEqual(manifest["motion_profiles"]["q"],
                             {"baseline_sha256": hashlib.sha256(b"fixture-base-q-walk").hexdigest(),
                              "head_sha256": hashlib.sha256(b"fixture-head-q-walk").hexdigest()})
            self.assertNotEqual(manifest["models"]["q"]["baseline_sha256"],
                                manifest["models"]["q"]["head_sha256"],
                                "the artifact must prove the two GLBs really differ")
            self.assertTrue((shots / "compare_q_cp_front__geometry_base_after.png").is_file())
            self.assertTrue((shots / "compare_q_ms_blink__geometry_base_after.png").is_file())


    def test_protagonist_native_comparison_records_model_and_motion_inputs(self) -> None:
        with tempfile.TemporaryDirectory() as directory:
            folder = Path(directory)
            result = self.fixture(folder, group="compare_p", frames="cp_front,ms_blink")
            self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
            self.assert_restored(folder)
            shots = folder / "docs/screenshots/character_integration"
            manifest = json.loads((shots / "geometry_comparison_compare_p.json").read_text())
            self.assertEqual(set(manifest["models"]), {"protagonist"})
            self.assertTrue(manifest["has_model_asset_delta"])
            self.assertEqual(manifest["model_asset_changes"], {"protagonist": True})
            self.assertEqual(manifest["motion_profiles"]["protagonist"], {
                "baseline_sha256": hashlib.sha256(b"fixture-base-walk").hexdigest(),
                "head_sha256": hashlib.sha256(b"fixture-head-walk").hexdigest(),
            })
            self.assertTrue((shots / "compare_p_cp_front__geometry_base_after.png").is_file())

    def test_identical_protagonist_models_are_not_reported_as_geometry_changes(self) -> None:
        with tempfile.TemporaryDirectory() as directory:
            folder = Path(directory)
            result = self.fixture(
                folder, group="compare_p", frames="cp_front,ms_blink", same_models=True
            )
            self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
            self.assert_restored(folder)
            manifest = json.loads(
                (folder / "docs/screenshots/character_integration/geometry_comparison_compare_p.json").read_text()
            )
            self.assertEqual(manifest["models"]["protagonist"]["baseline_sha256"],
                             manifest["models"]["protagonist"]["head_sha256"])
            self.assertFalse(manifest["has_model_asset_delta"])
            self.assertEqual(manifest["model_asset_changes"], {"protagonist": False})
            self.assertIn("parity, not a geometry change", manifest["model_asset_delta_note"])
            self.assertEqual(manifest["motion_profiles"]["protagonist"], {
                "baseline_sha256": hashlib.sha256(b"fixture-base-walk").hexdigest(),
                "head_sha256": hashlib.sha256(b"fixture-head-walk").hexdigest(),
            })


if __name__ == "__main__":
    unittest.main(verbosity=2)
