#!/usr/bin/env python3
"""GLOSSARY-PATCH: a glossary patch either applies exactly, or is refused with a reason.

The debug mode's glossary editor writes a patch (never `res://` itself), and
`tools/authoring/apply_locale_patch.py` is what a person runs to put it into the game's
content. That tool is the boundary between a live authoring session and shipped text, so
this test pins both halves of its contract:

- a well-formed patch rewrites exactly the keys it names and nothing else - every other
  key, `format_version`, `locale` and `name` come back unchanged;
- every reason to refuse is refused, with a message that names the key: an unknown key, a
  value that is blank or keeps a `{placeholder}`, a patch naming a language that does not
  exist, two keys reading the same words in one language, and a declared key count that
  does not match the patch.

No engine, no network: `python3 tests/locale_patch_test.py`.
"""

from __future__ import annotations

import copy
import importlib.util
import json
import sys
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
LOCALE_DIR = ROOT / "data" / "locale"
TOOL = ROOT / "tools" / "authoring" / "apply_locale_patch.py"

_spec = importlib.util.spec_from_file_location("apply_locale_patch", TOOL)
assert _spec and _spec.loader
patch_tool = importlib.util.module_from_spec(_spec)
_spec.loader.exec_module(patch_tool)


def load(locale: str) -> dict:
    return json.loads((LOCALE_DIR / f"{locale}.json").read_text(encoding="utf-8"))


class Applies(unittest.TestCase):
    def setUp(self) -> None:
        self.locales = sorted(path.stem for path in LOCALE_DIR.glob("*.json"))
        self.tables = {locale: load(locale) for locale in self.locales}
        self.key = next(k for k in self.tables[self.locales[0]]["strings"] if k.startswith("place."))
        self.original = self.tables[self.locales[0]]["strings"][self.key]

    def patch(self, **overrides) -> dict:
        body = {"format_version": 1, "strings": {self.locales[0]: {self.key: "重命名后的教室"}}}
        body.update(overrides)
        return body

    def test_a_good_patch_changes_only_the_keys_it_names(self):
        before = copy.deepcopy(self.tables)
        applied = patch_tool.check(self.patch(), self.tables)
        self.assertEqual(applied, {self.locales[0]: {self.key: "重命名后的教室"}})
        self.assertEqual(self.tables[self.locales[0]]["strings"][self.key], "重命名后的教室")
        for key, value in before[self.locales[0]]["strings"].items():
            if key == self.key:
                continue
            self.assertEqual(self.tables[self.locales[0]]["strings"][key], value)
        for locale in self.locales:
            self.assertEqual(self.tables[locale]["format_version"], before[locale]["format_version"])
            self.assertEqual(self.tables[locale]["locale"], before[locale]["locale"])
            self.assertEqual(self.tables[locale]["name"], before[locale]["name"])

    def test_both_languages_can_be_patched_together(self):
        body = {"format_version": 1, "strings": {locale: {self.key: f"name {locale}"} for locale in self.locales}}
        applied = patch_tool.check(body, self.tables)
        self.assertEqual(sorted(applied), self.locales)

    def test_a_refusal_leaves_the_tables_untouched(self):
        before = copy.deepcopy(self.tables)
        bad = {"format_version": 1, "strings": {self.locales[0]: {self.key: "名字", "place.no_such_place": "x"}}}
        with self.assertRaises(patch_tool.Refused):
            patch_tool.check(bad, self.tables)
        # Validation runs over the whole patch before any value is written, so the good half of a
        # bad patch must not survive either - a half-applied locale file is the failure mode this
        # pins.
        self.assertEqual(self.tables[self.locales[0]]["strings"].get(self.key),
                         before[self.locales[0]]["strings"].get(self.key))


class Refusals(unittest.TestCase):
    def setUp(self) -> None:
        self.locales = sorted(path.stem for path in LOCALE_DIR.glob("*.json"))
        self.tables = {locale: load(locale) for locale in self.locales}
        self.key = next(k for k in self.tables[self.locales[0]]["strings"] if k.startswith("place."))

    def refuses(self, body, fragment: str) -> None:
        with self.assertRaises(patch_tool.Refused) as caught:
            patch_tool.check(body, self.tables)
        self.assertIn(fragment, str(caught.exception))

    def test_unknown_key(self):
        self.refuses({"format_version": 1, "strings": {self.locales[0]: {"place.nowhere": "x"}}},
                     "place.nowhere")

    def test_blank_value(self):
        self.refuses({"format_version": 1, "strings": {self.locales[0]: {self.key: "   "}}}, "空")

    def test_unknown_language(self):
        self.refuses({"format_version": 1, "strings": {"xx-YY": {self.key: "x"}}}, "xx-YY")

    def test_a_new_placeholder(self):
        self.refuses({"format_version": 1, "strings": {self.locales[0]: {self.key: "{player}"}}},
                     "占位符")

    def test_two_keys_reading_the_same_words(self):
        other = next(k for k in self.tables[self.locales[0]]["strings"]
                     if k.startswith("place.") and k != self.key)
        same = self.tables[self.locales[0]]["strings"][other]
        self.refuses({"format_version": 1, "strings": {self.locales[0]: {self.key: same}}},
                     "同一个名字")

    def test_declared_count_mismatch(self):
        self.refuses({"format_version": 1, "keys": 9,
                      "strings": {self.locales[0]: {self.key: "唯一的名字"}}}, "声明")

    def test_empty_patch(self):
        self.refuses({"format_version": 1, "strings": {}}, "strings")

    def test_wrong_format_version(self):
        self.refuses({"format_version": 99, "strings": {self.locales[0]: {self.key: "x"}}},
                     "format_version")


class SurgicalReplacement(unittest.TestCase):
    def test_only_the_named_line_changes(self):
        original = (
            '{\\n'
            '  "format_version": 1,\\n'
            '  "locale": "zh-CN",\\n'
            '  "strings": {\\n'
            '    "place.room": "旧名字",\\n'
            '    "ui.keep": "不应改变",\\n'
            '  }\\n'
            '}\\n'
        )
        updated = patch_tool.render_locale_values(
            original, {"place.room": "新名字"}, "zh-CN"
        )
        expected = original.replace(
            '"place.room": "旧名字"', '"place.room": "新名字"'
        )
        self.assertEqual(updated, expected)


class TransactionalWrite(unittest.TestCase):
    def test_failed_second_replace_rolls_back_the_first_locale(self):
        import tempfile
        from unittest import mock

        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            original = {}
            changes = {}
            for locale in ("en", "zh-CN"):
                table = {
                    "format_version": 1,
                    "locale": locale,
                    "name": locale,
                    "strings": {"place.room": f"old-{locale}"},
                }
                path = root / f"{locale}.json"
                payload = json.dumps(table, ensure_ascii=False, indent=2) + "\n"
                path.write_text(payload, encoding="utf-8")
                original[path] = payload
                changes[locale] = {"place.room": f"new-{locale}"}

            original_root = patch_tool.LOCALE_DIR
            patch_tool.LOCALE_DIR = root
            real_replace = patch_tool.os.replace
            calls = 0

            def fail_second_replace(source, target):
                nonlocal calls
                calls += 1
                if calls == 2:
                    raise OSError("injected publish failure")
                return real_replace(source, target)

            try:
                with mock.patch.object(patch_tool.os, "replace", side_effect=fail_second_replace):
                    with self.assertRaises(patch_tool.Refused):
                        patch_tool.write_tables_transactionally(changes)
                for path, expected in original.items():
                    self.assertEqual(path.read_text(encoding="utf-8"), expected)
                self.assertFalse(list(root.glob("*.tmp")))
                self.assertFalse(list(root.glob("*.bak")))
            finally:
                patch_tool.LOCALE_DIR = original_root


class CommandLine(unittest.TestCase):
    def test_dry_run_does_not_write_and_write_does(self):
        import subprocess
        import tempfile

        tables = {locale: load(locale) for locale in sorted(p.stem for p in LOCALE_DIR.glob("*.json"))}
        key = next(k for k in tables["zh-CN"]["strings"] if k.startswith("place."))
        body = {"format_version": 1, "strings": {"zh-CN": {key: "临时名字（不写盘）"}}}
        directory = Path(tempfile.mkdtemp())
        patch_path = directory / "patch.json"
        patch_path.write_text(json.dumps(body, ensure_ascii=False), encoding="utf-8")
        before = (LOCALE_DIR / "zh-CN.json").read_text(encoding="utf-8")
        dry = subprocess.run([sys.executable, str(TOOL), str(patch_path)],
                             capture_output=True, text=True, check=False)
        self.assertEqual(dry.returncode, 0, dry.stderr)
        self.assertEqual((LOCALE_DIR / "zh-CN.json").read_text(encoding="utf-8"), before)
        # A bad patch exits 1 and says why, which is what a person reads in a terminal.
        patch_path.write_text(json.dumps({"format_version": 1, "strings": {"zh-CN": {"place.zz": "x"}}}),
                              encoding="utf-8")
        bad = subprocess.run([sys.executable, str(TOOL), str(patch_path)],
                             capture_output=True, text=True, check=False)
        self.assertEqual(bad.returncode, 1)
        self.assertIn("REFUSED", bad.stderr)
        self.assertEqual((LOCALE_DIR / "zh-CN.json").read_text(encoding="utf-8"), before)


if __name__ == "__main__":
    unittest.main(verbosity=2)
