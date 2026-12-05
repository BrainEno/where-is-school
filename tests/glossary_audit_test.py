#!/usr/bin/env python3
"""GLOSSARY-AUDIT: the read-only glossary report classifies every key it is given correctly.

`tools/authoring/glossary_audit.py` only reads `data/locale/*.json` and the source tree,
and must never write. This test feeds it small synthetic tables and reference texts so
each finding category is pinned, then checks the real repository runs and the audit
does not change any file on disk. No engine, no network: `python3 tests/glossary_audit_test.py`.
"""

from __future__ import annotations

import hashlib
import importlib.util
import json
import sys
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
MODULE_PATH = ROOT / "tools" / "authoring" / "glossary_audit.py"

spec = importlib.util.spec_from_file_location("glossary_audit", MODULE_PATH)
audit_tool = importlib.util.module_from_spec(spec)
assert spec.loader is not None
spec.loader.exec_module(audit_tool)


def digest_tree() -> dict[str, str]:
    """SHA-256 of every file under data/locale and the three reference roots."""
    result: dict[str, str] = {}
    for folder in ("data/locale", "scenes", "scripts", "data"):
        base = ROOT / folder
        if not base.is_dir():
            continue
        for path in sorted(base.rglob("*")):
            if path.is_file():
                result[str(path.relative_to(ROOT))] = hashlib.sha256(path.read_bytes()).hexdigest()
    return result


class GlossaryAuditTest(unittest.TestCase):
    def test_unused_key_is_listed_and_used_key_is_not(self) -> None:
        tables = {"en": {"a.used": "Hello", "a.orphan": "Nobody reads me"}, "zh-CN": {"a.used": "你好", "a.orphan": "没人读"}}
        report = audit_tool.audit(tables, {"scripts/x.gd": 'label.text = tr("a.used")'})
        self.assertEqual(report["unused_or_unproven"], ["a.orphan"])

    def test_missing_translation_names_the_locale(self) -> None:
        tables = {"en": {"k": "Text"}, "zh-CN": {}}
        report = audit_tool.audit(tables, {"scripts/x.gd": '"k"'})
        self.assertEqual(report["missing_translation"], [{"key": "k", "missing_in": ["zh-CN"]}])

    def test_empty_value_is_reported_per_locale(self) -> None:
        tables = {"en": {"k": "   "}, "zh-CN": {"k": "好"}}
        report = audit_tool.audit(tables, {"scripts/x.gd": '"k"'})
        self.assertEqual(report["empty_value"], [{"key": "k", "locale": "en"}])

    def test_placeholder_drift_between_languages(self) -> None:
        tables = {"en": {"save": "Saved {year}"}, "zh-CN": {"save": "已保存"}}
        report = audit_tool.audit(tables, {"scripts/x.gd": '"save"'})
        self.assertEqual(len(report["placeholder_drift"]), 1)
        self.assertEqual(report["placeholder_drift"][0]["placeholders"], [["{year}"], []])

    def test_matching_placeholders_are_not_drift(self) -> None:
        tables = {"en": {"save": "Saved {year}"}, "zh-CN": {"save": "已保存 {year}"}}
        report = audit_tool.audit(tables, {"scripts/x.gd": '"save"'})
        self.assertEqual(report["placeholder_drift"], [])

    def test_duplicate_text_is_grouped_per_locale(self) -> None:
        tables = {"en": {"a": "Yes", "b": " Yes "}, "zh-CN": {"a": "是", "b": "是"}}
        report = audit_tool.audit(tables, {"scripts/x.gd": '"a" "b"'})
        groups = {(g["locale"], g["text"], tuple(g["keys"])) for g in report["duplicate_text"]}
        self.assertEqual(groups, {("en", "Yes", ("a", "b")), ("zh-CN", "是", ("a", "b"))})

    def test_real_repository_audit_runs_and_writes_nothing(self) -> None:
        before = digest_tree()
        tables = audit_tool.load_tables()
        report = audit_tool.audit(tables, audit_tool.reference_text())
        self.assertEqual(set(report), {
            "unused_or_unproven", "missing_translation", "empty_value", "placeholder_drift", "duplicate_text",
        })
        self.assertGreater(sum(len(table) for table in tables.values()), 0)
        self.assertEqual(before, digest_tree(), "the audit must not modify any file")

    def test_json_mode_is_valid_json(self) -> None:
        import contextlib
        import io

        buffer = io.StringIO()
        with contextlib.redirect_stdout(buffer):
            code = audit_tool.main(["--json"])
        self.assertEqual(code, 0)
        self.assertIn("unused_or_unproven", json.loads(buffer.getvalue()))


if __name__ == "__main__":
    result = unittest.main(exit=False, verbosity=1)
    sys.exit(0 if result.result.wasSuccessful() else 1)
