#!/usr/bin/env python3
"""CODEOWNERS coverage contract (issue #458).

CODEOWNERS only bites when branch protection asks for code-owner review, but the
file itself is the map of what must never be merged unreviewed. #455 and #456
were merged seconds after going ready with red checks because the runtime model
paths were not named anywhere. This test pins that the paths the protocol and
the issues name keep an explicit entry (the `*` catch-all does not count - an
explicit line survives a future narrowing of the default), that every entry
names a real owner, and that a dropped path is detected rather than silently
losing its review requirement.

Run with python3 tests/codeowners_test.py.
"""

from __future__ import annotations

import sys
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
OWNERS_FILE = ROOT / ".github" / "CODEOWNERS"

#: Paths that must stay explicitly listed (issue #458 + AGENTS.md protections).
#: The `*` default is deliberately excluded: it is the line that gets narrowed.
REQUIRED_PATHS: tuple[str, ...] = (
    "/assets/models/",
    "/assets/characters/",
    "/docs/screenshots/",
    "/data/dialogue/",
    "/data/inspections/",
    "/data/locale/",
    "/art/",
    "/assets/ui/portraits/",
    "/.github/workflows/",
    "/AGENTS.md",
)


def parse(text: str) -> list[tuple[str, list[str]]]:
    """CODEOWNERS lines as (pattern, owners); comments and blanks ignored."""
    entries: list[tuple[str, list[str]]] = []
    for number, raw in enumerate(text.splitlines(), 1):
        line = raw.strip()
        if not line or line.startswith("#"):
            continue
        parts = line.split()
        if len(parts) < 2:
            raise ValueError(f"line {number}: entry needs at least one owner: {raw}")
        entries.append((parts[0], parts[1:]))
    return entries


def uncovered(text: str, required: tuple[str, ...] = REQUIRED_PATHS) -> list[str]:
    """Required paths no non-default entry covers.

    Coverage follows CODEOWNERS' directory semantics: ``/assets/`` covers
    ``/assets/models/``. The ``*`` catch-all is ignored on purpose - the
    contract is about explicit lines.
    """
    patterns = [pattern for pattern, _ in parse(text) if pattern != "*"]
    missing: list[str] = []
    for path in required:
        covered = any(
            pattern == path or (pattern.endswith("/") and path.startswith(pattern))
            for pattern in patterns
        )
        if not covered:
            missing.append(path)
    return missing


class CodeownersTest(unittest.TestCase):
    def test_repository_file_covers_protected_paths(self) -> None:
        text = OWNERS_FILE.read_text(encoding="utf-8")
        self.assertEqual(uncovered(text), [], "issue #458: protected path lost its entry")

    def test_every_entry_names_an_at_owner(self) -> None:
        text = OWNERS_FILE.read_text(encoding="utf-8")
        for pattern, owners in parse(text):
            self.assertTrue(owners, f"{pattern}: entry without owners")
            for owner in owners:
                self.assertTrue(
                    owner.startswith("@") and len(owner) > 1,
                    f"{pattern}: owner {owner!r} is not an @handle",
                )

    def test_a_dropped_path_is_detected(self) -> None:
        """The parser must flag the exact gap #455/#456 fell through."""
        narrowed = "* @BrainEno\n/data/dialogue/ @BrainEno\n"
        self.assertEqual(
            uncovered(narrowed),
            [path for path in REQUIRED_PATHS if path != "/data/dialogue/"],
        )

    def test_directory_prefix_covers_its_children(self) -> None:
        """A future single ``/assets/`` line still satisfies the models/characters rows."""
        text = "* @BrainEno\n/assets/ @BrainEno\n"
        self.assertNotIn("/assets/models/", uncovered(text))
        self.assertNotIn("/assets/characters/", uncovered(text))
        self.assertIn("/art/", uncovered(text))

    def test_malformed_entry_raises(self) -> None:
        with self.assertRaises(ValueError):
            parse("assets/models/\n")


if __name__ == "__main__":
    sys.exit(unittest.main())
