#!/usr/bin/env python3
"""Positive and negative contracts for tools/check_docs_index.py (issue #209).

Fixture trees prove that an unindexed document, stale row, bad status, broken link,
missing ADR row or archived file without a status header cannot silently look current.
The real repository is checked as well. Run with python3 tests/docs_index_test.py.
"""

from __future__ import annotations

import contextlib
import io
import os
import sys
import tempfile
import time
import unittest
from datetime import date, datetime
from pathlib import Path
from unittest import mock
from zoneinfo import ZoneInfo

sys.path.insert(0, str(Path(__file__).resolve().parent.parent / "tools"))

import check_docs_index as index  # noqa: E402


def write(root: Path, relative: str, text: str) -> None:
    path = root / relative
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(text, encoding="utf-8")


def status_header(title: str) -> str:
    return (
        f"# {title}\n\n"
        "> **状态：** 历史/归档\n"
        "> **最后核对：** 2026-11-17\n"
        "> **负责人：** 文档 Agent\n"
        "> **取代者：** [docs/README.md](../README.md)\n\n"
    )


class DocsIndexTest(unittest.TestCase):
    def setUp(self) -> None:
        temporary = tempfile.TemporaryDirectory()
        self.addCleanup(temporary.cleanup)
        self.root = Path(temporary.name)
        self.write_clean_tree()

    def write_clean_tree(self) -> None:
        write(self.root, "docs/README.md", """# Docs index

> **状态：** 现行
> **最后核对：** 2026-11-17
> **负责人：** 文档 Agent
> **取代者：** [archive/README.md](archive/README.md)

<!-- docs-index:start -->
| 文档 | 用途 | 状态 | 负责人 | 最后核对 | 取代者 / 说明 |
|---|---|---|---|---|---|
| [README.md](README.md) | 本页 | 目录/索引 | 文档 Agent | 2026-11-17 | [AGENT_PROTOCOL.md](AGENT_PROTOCOL.md) |
| [AGENT_PROTOCOL.md](AGENT_PROTOCOL.md) | 协议 | 现行 | 仓库所有者 | 2026-11-17 | [README.md](README.md) |
| [adr/README.md](adr/README.md) | ADR 索引 | 目录/索引 | 文档 Agent | 2026-11-17 | [README.md](README.md) |
| [adr/0001-test.md](adr/0001-test.md) | ADR 0001 | 现行 | 仓库所有者 | 2026-11-17 | [adr/README.md](adr/README.md) |
| [archive/README.md](archive/README.md) | 归档清单 | 历史/归档 | 文档 Agent | 2026-11-17 | [README.md](README.md) |
| [archive/old.md](archive/old.md) | 旧审计 | 历史/归档 | 文档 Agent | 2026-11-17 | [README.md](README.md) |
<!-- docs-index:end -->
""")
        write(self.root, "docs/AGENT_PROTOCOL.md", "# Protocol\n\nNo links here.\n")
        write(self.root, "docs/adr/README.md", """# ADRs

> **状态：** 目录/索引
> **最后核对：** 2026-11-17
> **负责人：** 文档 Agent
> **取代者：** [docs/README.md](../README.md)

<!-- adr-index:start -->
| 编号 / 记录 | 状态 | 最后核对 | 复核条件 |
|---|---|---|---|
| [0001 — Test](0001-test.md) | 已接受 | 2026-11-17 | 引擎改变时 |
<!-- adr-index:end -->
""")
        write(self.root, "docs/adr/0001-test.md", """# ADR 0001 — Test

- **Status:** Accepted
- **Date:** 2026-11-17
""")
        write(self.root, "docs/archive/README.md", status_header("Archive") + "See [docs/README.md](../README.md).\n")
        write(self.root, "docs/archive/old.md", status_header("Old audit") + "Superseded by [docs/README.md](../README.md).\n")

    def replace(self, relative: str, old: str, new: str) -> None:
        path = self.root / relative
        text = path.read_text(encoding="utf-8")
        self.assertIn(old, text)
        path.write_text(text.replace(old, new), encoding="utf-8")

    def assert_problem(self, message: str) -> None:
        errors = index.check(self.root)
        self.assertTrue(any(message in error for error in errors), errors)

    def test_clean_tree_and_cli_pass(self) -> None:
        self.assertEqual(index.check(self.root), [])
        out = io.StringIO()
        with contextlib.redirect_stdout(out):
            code = index.main(["--check", "--root", str(self.root)])
        self.assertEqual(code, 0)
        self.assertIn("DOCS_INDEX=success", out.getvalue())

    def test_unindexed_document_fails(self) -> None:
        write(self.root, "docs/new.md", "# New\n")
        self.assert_problem("unindexed document docs/new.md")

    def test_stale_index_row_fails(self) -> None:
        write(self.root, "docs/stray.txt", "not a Markdown document\n")
        self.replace("docs/README.md", "[AGENT_PROTOCOL.md](AGENT_PROTOCOL.md) | 协议", "[stray.txt](stray.txt) | 协议")
        self.assert_problem("unindexed document docs/AGENT_PROTOCOL.md")
        self.assert_problem("stale index row docs/stray.txt")

    def test_unknown_status_fails(self) -> None:
        self.replace("docs/README.md", "| [AGENT_PROTOCOL.md](AGENT_PROTOCOL.md) | 协议 | 现行 |", "| [AGENT_PROTOCOL.md](AGENT_PROTOCOL.md) | 协议 | 随便 |")
        self.assert_problem("unknown status '随便'")

    def test_broken_local_link_fails(self) -> None:
        self.replace("docs/AGENT_PROTOCOL.md", "No links here.", "See [missing.md](missing.md).")
        self.assert_problem("broken local file link: missing.md")

    def test_missing_adr_row_fails(self) -> None:
        write(self.root, "docs/adr/0002-second.md", """# ADR 0002 — Second

- **Status:** Proposed
- **Date:** 2026-11-17
""")
        self.assert_problem("missing ADR row for docs/adr/0002-second.md")

    def test_archive_status_header_is_required(self) -> None:
        write(self.root, "docs/archive/old.md", "# Old audit\n\nNo header.\n")
        self.assert_problem("missing status-header field")

    def test_real_repository_is_clean(self) -> None:
        self.assertEqual(index.check(index.ROOT), [])


class CanonicalTimezoneTest(unittest.TestCase):
    """issue #459: a ``最后核对`` date is judged in one fixed zone, not the machine's."""

    def _with_tz(self, timezone_name: str) -> date:
        """Run the canonical-today read under a chosen machine timezone."""
        previous = os.environ.get("TZ")
        os.environ["TZ"] = timezone_name
        if hasattr(time, "tzset"):
            time.tzset()

        def restore() -> None:
            if previous is None:
                os.environ.pop("TZ", None)
            else:
                os.environ["TZ"] = previous
            if hasattr(time, "tzset"):
                time.tzset()

        self.addCleanup(restore)
        return index._canonical_today()

    def test_canonical_today_ignores_machine_timezone(self) -> None:
        """UTC, Taipei, Shanghai and New York all read the same canonical date."""
        before = datetime.now(index.CANONICAL_TZ).date()
        readings = {
            name: self._with_tz(name)
            for name in ("UTC", "Asia/Taipei", "Asia/Shanghai", "America/New_York")
        }
        after = datetime.now(index.CANONICAL_TZ).date()
        self.assertEqual(len(set(readings.values())), 1, readings)
        # The single reading is today in the canonical zone (the pair brackets a
        # midnight rollover, so a boundary crossing cannot fail this test).
        self.assertIn(next(iter(readings.values())), {before, after})

    def test_shanghai_and_taipei_always_agree(self) -> None:
        """Both author zones are UTC+8 with no DST, so either spelling is the same day."""
        now = datetime.now(ZoneInfo("UTC"))
        self.assertEqual(
            now.astimezone(ZoneInfo("Asia/Shanghai")).date(),
            now.astimezone(ZoneInfo("Asia/Taipei")).date(),
        )

    def test_machine_local_date_is_never_consulted(self) -> None:
        """The regression itself: ``date.today()`` (machine local) must not be read."""
        class NoLocalDate(date):
            @classmethod
            def today(cls) -> "NoLocalDate":  # pragma: no cover - the assertion is the point
                raise AssertionError("machine-local date.today() was consulted")

        with mock.patch.object(index, "date", NoLocalDate):
            self.assertTrue(index._valid_date(index._canonical_today().isoformat()))
            self.assertFalse(index._valid_date("2999-01-01"))

    def test_issue_459_scenario_utc_runner_accepts_utc8_authors_today(self) -> None:
        """A UTC machine at 00:30 accepts the date a UTC+8 author wrote that morning."""
        self._with_tz("UTC")
        authors_today = index._canonical_today().isoformat()
        self.assertTrue(index._valid_date(authors_today))

    def test_month_end_boundary(self) -> None:
        today = date(2026, 11, 30)
        self.assertTrue(index._valid_date("2026-11-30", today))
        self.assertTrue(index._valid_date("2026-11-29", today))
        self.assertFalse(index._valid_date("2026-12-01", today))

    def test_year_end_boundary(self) -> None:
        year_end = date(2026, 12, 31)
        self.assertTrue(index._valid_date("2026-12-31", year_end))
        self.assertFalse(index._valid_date("2027-01-01", year_end))
        new_year = date(2027, 1, 1)
        self.assertTrue(index._valid_date("2027-01-01", new_year))
        self.assertTrue(index._valid_date("2026-12-31", new_year))

    def test_malformed_dates_still_fail(self) -> None:
        today = date(2026, 11, 30)
        self.assertFalse(index._valid_date("", today))
        self.assertFalse(index._valid_date("30/11/2026", today))
        self.assertFalse(index._valid_date("2026-13-01", today))
        self.assertFalse(index._valid_date("2026-02-30", today))


if __name__ == "__main__":
    unittest.main()
