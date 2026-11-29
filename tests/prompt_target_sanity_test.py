#!/usr/bin/env python3
"""PROMPT-TARGET-SANITY: what a door's prompt says is where the door goes.

NAMING-002 was `alley_back_to_courtyard` promising "Go back to the street" while the
exit travelled to `residential`. This test reads every `LocationExit` in every scene
(same parse as the other connection tests) and pins each prompt key to the set of
destinations it may be used on:

- the key must exist in **both** `data/locale` languages with non-empty text;
- a key in `EXPECTED_TARGETS` may only appear on an exit whose `destination_id` is in
  its pinned set — the pin is the reviewable contract for "the prompt names a place";
- a key in `GENERIC_PROMPTS` is deliberately target-neutral (try this door, back
  inside, the fence gap, a milestone beat) and may point anywhere;
- any other key fails: a new prompt must be classified, so the next rename cannot
  slip through unreviewed.

Run with `python3 tests/prompt_target_sanity_test.py`; no engine and no network.
"""

from __future__ import annotations

import json
import sys
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
LOCALE_DIR = ROOT / "data" / "locale"
sys.path.insert(0, str(ROOT / "tools"))

import scene_connections as connections  # noqa: E402

#: Prompts whose wording is target-neutral by design: they may travel anywhere.
GENERIC_PROMPTS = frozenset({
    "prompt.door_try",       # "try the door" — any closed room door
    "prompt.back_inside",    # "go back inside" — wherever inside is
    "prompt.alley_gate",     # "past the fence" — the gap itself, both sides
    "prompt.milestone",      # "keep walking" — a story beat, not a place name
    "prompt.gate_far",       # the end card's far-gap wording, milestone only
})

#: Prompt key -> the destinations it names. A key used outside its pin fails; a pin
#: no exit uses fails too, so the table cannot rot. Extend deliberately.
EXPECTED_TARGETS: dict[str, frozenset[str]] = {
    "prompt.back_to_street": frozenset({"street"}),
    "prompt.back_to_courtyard": frozenset({"residential"}),
    "prompt.back_to_school": frozenset({"front_yard"}),
    "prompt.container_yard": frozenset({"container_yard"}),
    "prompt.container_yard_out": frozenset({"playground"}),
    "prompt.court_to_grove": frozenset({"north_grove"}),
    "prompt.enter_archive": frozenset({"archive"}),
    "prompt.enter_plan_room": frozenset({"plan_room"}),
    "prompt.enter_restroom": frozenset({"restroom", "restroom_02", "restroom_03"}),
    "prompt.gate": frozenset({"front_yard"}),
    "prompt.grove_to_court": frozenset({"playground"}),
    "prompt.grove_to_yard": frozenset({"front_yard"}),
    "prompt.gym_to_grove": frozenset({"north_grove"}),
    "prompt.out_gate": frozenset({"street"}),
    "prompt.port": frozenset({"port"}),
    "prompt.port_out": frozenset({"container_yard"}),
    "prompt.return_to_corridor": frozenset({"corridor"}),
    "prompt.site_climb": frozenset({"site_interior"}),
    "prompt.site_gate": frozenset({"site_interior"}),
    "prompt.site_porch_out": frozenset({"playground"}),
    "prompt.stairs_up": frozenset({"residential"}),
    "prompt.to_grove": frozenset({"north_grove"}),
    "prompt.to_gym": frozenset({"gym"}),
    "prompt.yard_door": frozenset({"playground"}),
    "prompt.yard_to_corridor": frozenset({"corridor"}),
}


def audit_prompts(exits: list[dict], locales: dict[str, dict[str, str]]) -> list[str]:
    """Every prompt/target violation, phrased with the edge and the fix."""
    problems: list[str] = []
    used_keys: set[str] = set()

    for exit_ in exits:
        where = f"{exit_['location']}/{exit_['exit_id']}"
        key = exit_["prompt_key"]
        target = exit_["destination_id"]

        if not key:
            problems.append(
                f"{where}: no prompt_key — bilingual prompts resolve through a key. "
                f"fix: set prompt_key on the exit (see docs/MAP_PLAN.md §prompt keys)."
            )
            continue
        used_keys.add(key)

        for language, strings in sorted(locales.items()):
            text = strings.get(key)
            if text is None:
                problems.append(
                    f"{where}: prompt key '{key}' is missing from {language} — add it "
                    f"to data/locale/{language}.json (both languages must carry it)."
                )
            elif not text.strip():
                problems.append(f"{where}: prompt key '{key}' is empty in {language}.")

        if key in GENERIC_PROMPTS:
            continue
        allowed = EXPECTED_TARGETS.get(key)
        if allowed is None:
            problems.append(
                f"{where}: prompt key '{key}' is not classified — add it to "
                f"EXPECTED_TARGETS (the set of destinations it names) or to "
                f"GENERIC_PROMPTS (deliberately target-neutral) in this test."
            )
        elif target not in allowed:
            problems.append(
                f"{where}: prompt '{key}' names {sorted(allowed)}, but this exit "
                f"travels to '{target}'. Either the prompt is wrong (NAMING-002) or "
                f"the destination is — fix the exit's prompt_key/destination_id, or "
                f"update EXPECTED_TARGETS after reviewing both."
            )
    return problems


def audit_stale_pins(used_keys: set[str]) -> list[str]:
    """The classification tables may not rot: every pin must still be exercised."""
    problems: list[str] = []
    for key in sorted(EXPECTED_TARGETS):
        if key not in used_keys:
            problems.append(
                f"EXPECTED_TARGETS pins '{key}' but no exit uses it — remove the stale "
                f"pin or point the exit at it."
            )
    for key in sorted(GENERIC_PROMPTS):
        if key not in used_keys:
            problems.append(
                f"GENERIC_PROMPTS lists '{key}' but no exit uses it — remove the stale "
                f"entry or restore the exit that used it."
            )
    return problems


def load_repo() -> tuple[list[dict], dict[str, dict[str, str]]]:
    data = connections.collect()
    exits = [
        {
            "location": edge["source_location"],
            "exit_id": edge["source_exit"],
            "prompt_key": edge["prompt_key"],
            "destination_id": edge["target_location"],
            "milestone": edge["milestone"],
        }
        for edge in data["edges"]
    ]
    locales = {
        path.stem: json.loads(path.read_text(encoding="utf-8"))["strings"]
        for path in sorted(LOCALE_DIR.glob("*.json"))
    }
    return exits, locales


class PromptTargetSanityTest(unittest.TestCase):
    def test_every_prompt_names_where_the_exit_actually_goes(self) -> None:
        exits, locales = load_repo()
        self.assertGreater(len(exits), 0, "no exits were parsed — the parse is broken")
        problems = audit_prompts(exits, locales)
        problems += audit_stale_pins({e["prompt_key"] for e in exits})
        self.assertEqual(problems, [], "\n" + "\n".join(problems))

    def test_a_prompt_promising_the_wrong_place_is_reported(self) -> None:
        # NAMING-002, verbatim: the courtyard exit promising the street.
        exits = [{
            "location": "alley", "exit_id": "alley_back_to_courtyard",
            "prompt_key": "prompt.back_to_street", "destination_id": "residential",
            "milestone": False,
        }]
        locales = {"zh-CN": {"prompt.back_to_street": "回到街上"},
                   "en": {"prompt.back_to_street": "Go back to the street"}}
        problems = audit_prompts(exits, locales)
        joined = "\n".join(problems)
        self.assertIn("alley/alley_back_to_courtyard", joined)
        self.assertIn("names ['street']", joined)
        self.assertIn("travels to 'residential'", joined)

    def test_a_key_missing_from_one_language_is_reported(self) -> None:
        exits = [{
            "location": "alley", "exit_id": "alley_back_to_courtyard",
            "prompt_key": "prompt.back_to_courtyard", "destination_id": "residential",
            "milestone": False,
        }]
        locales = {"zh-CN": {"prompt.back_to_courtyard": "回到居民院"}, "en": {}}
        problems = audit_prompts(exits, locales)
        self.assertTrue(
            any("missing from en" in p and "prompt.back_to_courtyard" in p for p in problems),
            problems)

    def test_an_unclassified_key_is_reported(self) -> None:
        exits = [{
            "location": "street", "exit_id": "street_to_residential",
            "prompt_key": "prompt.brand_new_wording", "destination_id": "residential",
            "milestone": False,
        }]
        locales = {"zh-CN": {"prompt.brand_new_wording": "新文案"},
                   "en": {"prompt.brand_new_wording": "New wording"}}
        problems = audit_prompts(exits, locales)
        self.assertTrue(any("not classified" in p for p in problems), problems)

    def test_a_generic_key_may_point_anywhere(self) -> None:
        exits = [
            {"location": "a", "exit_id": "door", "prompt_key": "prompt.door_try",
             "destination_id": "classroom", "milestone": False},
            {"location": "b", "exit_id": "door", "prompt_key": "prompt.door_try",
             "destination_id": "archive", "milestone": False},
        ]
        locales = {"en": {"prompt.door_try": "Try the door"},
                   "zh-CN": {"prompt.door_try": "试这扇门"}}
        self.assertEqual(audit_prompts(exits, locales), [])

    def test_a_stale_pin_is_reported(self) -> None:
        problems = audit_stale_pins({"prompt.door_try"})
        self.assertTrue(any("GENERIC_PROMPTS lists" in p and "gate_far" in p
                            for p in problems), problems)
        self.assertTrue(any("EXPECTED_TARGETS pins" in p and "back_to_street" in p
                            for p in problems), problems)
        self.assertFalse(any("door_try" in p for p in problems), problems)


if __name__ == "__main__":
    unittest.main(verbosity=2)
