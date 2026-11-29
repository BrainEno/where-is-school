#!/usr/bin/env python3
"""PLACE-LOCALE: every registered location has a bilingual, well-formed `place.*` key.

NAMING-001 was three missing keys (`place.gym`, `place.north_grove`,
`place.laboratory`) that made the journal and the route table show a raw id instead of
a name. This test pins the whole contract, so the next location added to
`data/story/locations.json` cannot ship nameless either:

- every location id has a non-empty `place.<id>` in **both** `data/locale` languages;
- the two languages carry the same set of place keys;
- no `place.*` key points at a location the registry no longer has (a dead name);
- keys are well formed — exactly one segment, the location id itself;
- no two locations share a display name inside one language (a name must identify
  one place).

Run with `python3 tests/place_locale_test.py`; no engine and no network.
"""

from __future__ import annotations

import json
import sys
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
LOCALE_DIR = ROOT / "data" / "locale"
LOCATIONS_JSON = ROOT / "data" / "story" / "locations.json"


def audit_place_names(registry_ids: set[str], locales: dict[str, dict[str, str]]) -> list[str]:
    """Every naming violation across the given locale tables."""
    problems: list[str] = []
    place_keys_by_language: dict[str, set[str]] = {}

    for language, strings in sorted(locales.items()):
        place_keys = {k for k in strings if k.startswith("place.")}
        place_keys_by_language[language] = place_keys

        for key in sorted(place_keys):
            suffix = key[len("place."):]
            if not suffix or "." in suffix:
                problems.append(
                    f"{language}: malformed place key '{key}' — the part after 'place.' "
                    f"must be the bare location id."
                )
                continue
            if suffix not in registry_ids:
                problems.append(
                    f"{language}: orphan place key '{key}' — no location '{suffix}' in "
                    f"{LOCATIONS_JSON.relative_to(ROOT)} (rename or delete the key)."
                )
            elif not strings[key].strip():
                problems.append(f"{language}: '{key}' is empty — write the place name.")

        for location_id in sorted(registry_ids):
            key = f"place.{location_id}"
            if key not in strings:
                problems.append(
                    f"{language}: location '{location_id}' has no {key} — add it to "
                    f"data/locale/{language}.json (both languages must carry every id)."
                )

        seen: dict[str, str] = {}
        for key in sorted(place_keys):
            name = strings[key].strip()
            if not name:
                continue
            if name in seen:
                problems.append(
                    f"{language}: '{key}' and '{seen[name]}' both read '{name}' — a "
                    f"display name must identify exactly one place."
                )
            else:
                seen[name] = key

    languages = sorted(place_keys_by_language)
    if len(languages) == 2:
        left, right = languages
        only_left = place_keys_by_language[left] - place_keys_by_language[right]
        only_right = place_keys_by_language[right] - place_keys_by_language[left]
        for key in sorted(only_left):
            problems.append(f"place key '{key}' exists in {left} but not in {right}.")
        for key in sorted(only_right):
            problems.append(f"place key '{key}' exists in {right} but not in {left}.")
    return problems


def load_repo() -> tuple[set[str], dict[str, dict[str, str]]]:
    registry_ids = set(json.loads(LOCATIONS_JSON.read_text(encoding="utf-8"))["locations"])
    locales: dict[str, dict[str, str]] = {}
    for path in sorted(LOCALE_DIR.glob("*.json")):
        locales[path.stem] = json.loads(path.read_text(encoding="utf-8"))["strings"]
    return registry_ids, locales


class PlaceLocaleTest(unittest.TestCase):
    def test_every_registered_location_is_named_in_both_languages(self) -> None:
        registry_ids, locales = load_repo()
        self.assertEqual(len(registry_ids), len(json.loads(
            LOCATIONS_JSON.read_text(encoding="utf-8"))["locations"]),
            "duplicate location ids in the registry")
        self.assertGreaterEqual(len(locales), 2, "expected zh-CN and en locale tables")
        problems = audit_place_names(registry_ids, locales)
        self.assertEqual(problems, [], "\n" + "\n".join(problems))

    def test_a_missing_key_is_reported_with_the_location_and_file(self) -> None:
        problems = audit_place_names(
            {"gym", "street"},
            {"zh-CN": {"place.gym": "体育馆", "place.street": "街上"},
             "en": {"place.street": "Street"}},
        )
        joined = "\n".join(problems)
        self.assertIn("location 'gym' has no place.gym", joined)
        self.assertIn("data/locale/en.json", joined)
        self.assertIn("place key 'place.gym' exists in zh-CN but not in en", joined)

    def test_an_orphan_key_is_reported(self) -> None:
        problems = audit_place_names(
            {"street"},
            {"zh-CN": {"place.street": "街上", "place.old_yard": "旧院子"},
             "en": {"place.street": "Street", "place.old_yard": "Old yard"}},
        )
        joined = "\n".join(problems)
        self.assertIn("orphan place key 'place.old_yard'", joined)
        self.assertEqual(len(problems), 2, problems)  # once per language

    def test_a_malformed_key_is_reported(self) -> None:
        problems = audit_place_names(
            {"street"},
            {"zh-CN": {"place.street": "街上", "place.sub.room": "小房间"},
             "en": {"place.street": "Street", "place.sub.room": "Small room"}},
        )
        self.assertTrue(any("malformed place key" in p for p in problems), problems)

    def test_duplicate_display_names_are_reported(self) -> None:
        problems = audit_place_names(
            {"restroom", "restroom_02"},
            {"zh-CN": {"place.restroom": "厕所", "place.restroom_02": "厕所"},
             "en": {"place.restroom": "Restroom", "place.restroom_02": "Restroom"}},
        )
        joined = "\n".join(problems)
        self.assertIn("both read '厕所'", joined)
        self.assertIn("both read 'Restroom'", joined)

    def test_a_language_missing_a_key_the_other_has_is_reported(self) -> None:
        problems = audit_place_names(
            {"gym"},
            {"zh-CN": {"place.gym": "体育馆"}, "en": {}},
        )
        joined = "\n".join(problems)
        self.assertIn("place key 'place.gym' exists in zh-CN but not in en", joined)
        self.assertIn("location 'gym' has no place.gym", joined)


if __name__ == "__main__":
    unittest.main(verbosity=2)
