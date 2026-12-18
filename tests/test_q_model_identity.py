#!/usr/bin/env python3
"""Production-Q model identity and dev-isolation guards.

These static checks protect the Q model identity described in
docs/Q_IMPORTED_CHARACTER.md and docs/Q_MODEL_MIGRATION.md without needing a
Godot build:

1. The production Q wrapper (`scenes/environment/characters/q.tscn`) always
   references the approved production GLB `assets/models/q/new-Q.glb`.
2. The 29-bone dev test asset (`scenes/dev/q_new_test/q_new.glb`) stays inside
   the isolated `scenes/dev/q_new_test/` directory and is never referenced by a
   production scene (so it cannot silently replace the production Q).
3. The protagonist wrapper references the production protagonist GLB.

Run with: python3 tests/test_q_model_identity.py
"""

from __future__ import annotations

import re
import sys
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent

PRODUCTION_Q_GLB = "res://assets/models/q/new-Q.glb"
PRODUCTION_Q_TSCN = ROOT / "scenes/environment/characters/q.tscn"
PRODUCTION_Q_MODEL = ROOT / "assets/models/q/new-Q.glb"
DEV_Q_ASSET = ROOT / "scenes/dev/q_new_test/q_new.glb"
DEV_Q_DIR = ROOT / "scenes/dev/q_new_test"
PROTAGONIST_TSCN = ROOT / "scenes/environment/characters/protagonist.tscn"
PROTAGONIST_GLB = "res://assets/models/protagonist/Protagonist_Character.glb"


def _read(path: Path) -> str:
	return path.read_text(encoding="utf-8")


def _ext_resources(text: str) -> list[str]:
	"""All `path="res://..."` values declared as ext_resources."""
	return re.findall(r'path="([^"]+)"', text)


def _instance_refs(text: str) -> list[str]:
	"""All `instance=ExtResource("...id")` references resolved to their paths.

	Godot text scenes use named resource ids (e.g. `1_model`), not just digits.
	"""
	ids = re.findall(r'instance=ExtResource\("([^"]+)"\)', text)
	path_by_id = {}
	for m in re.finditer(
			r'\[ext_resource type="[^"]+" path="([^"]+)" id="([^"]+)"\]', text):
		path_by_id[m.group(2)] = m.group(1)
	return [path_by_id[i] for i in ids if i in path_by_id]


class QModelIdentityTest(unittest.TestCase):
	def test_production_q_scene_references_production_glb(self):
		text = _read(PRODUCTION_Q_TSCN)
		self.assertIn(PRODUCTION_Q_GLB, text,
					  "q.tscn must declare the production new-Q.glb")
		# The Model node must instance that production GLB, not the dev asset.
		refs = _instance_refs(text)
		self.assertIn(PRODUCTION_Q_GLB, refs,
					  "q.tscn Model must instance production new-Q.glb")
		self.assertNotIn("q_new.glb", refs,
						 "q.tscn must not instance the dev q_new.glb")

	def test_production_q_glb_exists_and_dev_asset_is_isolated(self):
		self.assertTrue(PRODUCTION_Q_MODEL.is_file(),
						"production new-Q.glb must be present")
		self.assertTrue(DEV_Q_ASSET.is_file(),
						"dev q_new.glb must be present for isolation checks")
		self.assertTrue(DEV_Q_ASSET.resolve().is_relative_to(DEV_Q_DIR.resolve()),
						"dev asset must live under scenes/dev/q_new_test/")

	def test_no_production_scene_instances_the_dev_q_asset(self):
		"""The dev asset is an isolation fixture; production must never load it."""
		dev_path = "res://scenes/dev/q_new_test/q_new.glb"
		offenders = []
		for tscn in sorted(ROOT.glob("scenes/**/*.tscn")):
			# Skip the dev test directory itself and any scenes/dev previews.
			if "scenes/dev/" in str(tscn.resolve()):
				continue
			text = _read(tscn)
			if dev_path in text or "q_new.glb" in text:
				offenders.append(tscn.relative_to(ROOT))
		self.assertEqual(offenders, [],
						 f"production scenes reference the dev Q asset: {offenders}")

	def test_protagonist_scene_references_production_glb(self):
		text = _read(PROTAGONIST_TSCN)
		self.assertIn(PROTAGONIST_GLB, text,
					  "protagonist.tscn must declare Protagonist_Character.glb")
		refs = _instance_refs(text)
		self.assertIn(PROTAGONIST_GLB, refs,
					  "protagonist.tscn Model must instance the production GLB")


if __name__ == "__main__":
	unittest.main(verbosity=2)
