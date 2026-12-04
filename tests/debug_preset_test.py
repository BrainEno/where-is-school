#!/usr/bin/env python3
"""What a player's export leaves out, and what the developer build carries.

`scripts/debug/*` holds the Developer Debug Mode toolset. It must not reach any
player-facing pack (Windows Desktop, Linux, Android, iOS, macOS); the one preset
that exists to carry it is the Windows developer build, which keeps it on purpose
and still leaves the harness, authoring sources and tests out.
"""
from __future__ import annotations

import sys
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / "tools"))

import export_presets  # noqa: E402


class DebugPresetTest(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.presets = export_presets.parse((ROOT / "export_presets.cfg").read_text(encoding="utf-8"))

    def excluded(self, platform: str) -> set:
        return {item.strip() for item in self.presets[platform].exclude_filter.split(",")}

    def test_player_presets_keep_debug_scripts_out(self):
        """No player-facing export ships the debug toolset."""
        for platform in ("Windows Desktop", "Linux", "Android", "iOS", "macOS"):
            with self.subTest(platform=platform):
                self.assertIn(
                    "scripts/debug/*", self.excluded(platform),
                    "The %s export ships scripts/debug/*, which a player's pack must not carry" % platform,
                )

    def test_windows_dev_carries_debug_scripts(self):
        """The Windows developer build is the exception that carries the toolset."""
        dev = self.presets["Windows Dev"]
        self.assertNotIn(
            "scripts/debug/*", dev.exclude_filter,
            "The Windows Dev export must carry scripts/debug/* for the developer run",
        )

    def test_windows_dev_still_excludes_non_game_paths(self):
        """The developer build carries the toolset but not the harness or dev sources."""
        dev = self.excluded("Windows Dev")
        for item in ("scripts/dev/*", "tests/*", "tools/*", "addons/*"):
            self.assertIn(item, dev, "The Windows Dev export ships %s" % item)

    def test_debug_and_story_editor_are_excluded_together(self):
        """The debug toolset rides the same exclusion as the story editor runtime."""
        for platform in ("Windows Desktop", "Linux", "Android", "macOS"):
            with self.subTest(platform=platform):
                excluded = self.excluded(platform)
                self.assertIn("scripts/story_editor/*", excluded)
                self.assertIn("scripts/debug/*", excluded)


if __name__ == "__main__":
    unittest.main()
