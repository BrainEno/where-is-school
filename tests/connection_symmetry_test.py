#!/usr/bin/env python3
"""CONNECTION-SYMMETRY: every travel edge must have a way back.

Reads the real scenes through `tools/scene_connections.py` (the same parse the other
connection tests use) and asserts, for every non-milestone exit:

- the exit's `destination_id` resolves to a registered location;
- `destination_scene` is that location's registered scene (no dangling references);
- the named spawn exists in the target scene;
- some other exit in the target scene travels back to the source location.

Declared one-way ends are honoured without weakening the rule: an exit with
`is_milestone_end = true` travels nowhere, and `ONE_WAY_ALLOWLIST` is the only place a
travel edge may be excused — it starts empty, and an entry needs a reason in its
value so a future agent cannot silently re-create TRANS-001's orphan edges.

Run with `python3 tests/connection_symmetry_test.py`; no engine and no network.
"""

from __future__ import annotations

import sys
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
sys.path.insert(0, str(ROOT / "tools"))

import scene_connections as connections  # noqa: E402

#: source/exit -> reason. A travel edge listed here needs no reverse exit.
ONE_WAY_ALLOWLIST: dict[str, str] = {}


def audit_edges(edges: list[dict], locations: dict[str, dict]) -> list[str]:
    """Every symmetry violation, phrased with the edge and the fix location."""
    problems: list[str] = []
    reverse_pairs = {
        (e["source_location"], e["target_location"])
        for e in edges
        if not e["milestone"] and e["target_location"]
    }
    for edge in edges:
        source = edge["source_location"]
        exit_id = edge["source_exit"]
        target = edge["target_location"]
        spawn = edge["target_spawn"]
        where = f"{source}/{exit_id}"

        if edge["milestone"]:
            continue  # declared one-way end: the exit travels nowhere
        if not target:
            problems.append(
                f"{where}: travels to nothing — no destination_id and no is_milestone_end. "
                f"fix: set destination_id/destination_spawn on the exit, or mark it "
                f"is_milestone_end = true."
            )
            continue
        if where in ONE_WAY_ALLOWLIST:
            continue

        entry = locations.get(target)
        if entry is None:
            problems.append(
                f"{where}: destination_id '{target}' is not a registered location. "
                f"fix: data/story/locations.json or the exit's destination_id."
            )
            continue
        if edge.get("target_scene") and edge["target_scene"] != entry["scene"]:
            problems.append(
                f"{where}: destination_scene '{edge['target_scene']}' disagrees with the "
                f"registered scene '{entry['scene']}' for '{target}'. "
                f"fix: the exit's destination_scene (the registry is the source of truth)."
            )
        if not edge["spawn_found"]:
            problems.append(
                f"{where}: spawn '{spawn}' does not exist in {target} "
                f"({entry['scene']}). "
                f"fix: the exit's destination_spawn, or a Marker3D named '{spawn}' "
                f"under SpawnPoints in that scene."
            )
        if (target, source) not in reverse_pairs:
            problems.append(
                f"{where}: no exit in '{target}' travels back to '{source}'. "
                f"fix: add the return exit in {entry['scene']} "
                f"(or list '{where}' in ONE_WAY_ALLOWLIST with a reason)."
            )
    return problems


def load_repo() -> tuple[list[dict], dict[str, dict]]:
    data = connections.collect()
    return data["edges"], data["locations"]


class ConnectionSymmetryTest(unittest.TestCase):
    def test_repository_connections_all_have_a_way_back(self) -> None:
        edges, locations = load_repo()
        self.assertGreater(len(edges), 0, "no exits were parsed — the parse is broken")
        problems = audit_edges(edges, locations)
        self.assertEqual(problems, [], "\n" + "\n".join(problems))

    def test_a_one_sided_connection_is_reported_with_its_fix(self) -> None:
        edges = [{
            "source_location": "classroom", "source_exit": "classroom_door",
            "target_location": "corridor", "target_spawn": "FromClassroom",
            "target_scene": "res://scenes/locations/corridor/corridor.tscn",
            "milestone": False, "spawn_found": True,
        }]
        locations = {"corridor": {"scene": "res://scenes/locations/corridor/corridor.tscn"}}
        problems = audit_edges(edges, locations)
        self.assertEqual(len(problems), 1, problems)
        self.assertIn("classroom/classroom_door", problems[0])
        self.assertIn("no exit in 'corridor' travels back", problems[0])
        self.assertIn("corridor.tscn", problems[0])

    def test_a_returning_edge_clears_the_report(self) -> None:
        edges = [
            {
                "source_location": "classroom", "source_exit": "classroom_door",
                "target_location": "corridor", "target_spawn": "FromClassroom",
                "target_scene": "res://scenes/locations/corridor/corridor.tscn",
                "milestone": False, "spawn_found": True,
            },
            {
                "source_location": "corridor", "source_exit": "back_to_classroom",
                "target_location": "classroom", "target_spawn": "FromCorridor",
                "target_scene": "res://scenes/locations/classroom/classroom.tscn",
                "milestone": False, "spawn_found": True,
            },
        ]
        locations = {
            "corridor": {"scene": "res://scenes/locations/corridor/corridor.tscn"},
            "classroom": {"scene": "res://scenes/locations/classroom/classroom.tscn"},
        }
        self.assertEqual(audit_edges(edges, locations), [])

    def test_milestone_ends_are_exercised_not_flagged(self) -> None:
        edges = [{
            "source_location": "playground", "source_exit": "pg_gap_in_fence",
            "target_location": "", "target_spawn": "",
            "target_scene": "", "milestone": True, "spawn_found": False,
        }]
        self.assertEqual(audit_edges(edges, {"playground": {"scene": "x"}}), [])

    def test_a_travel_edge_named_in_the_allowlist_is_excused(self) -> None:
        edges = [{
            "source_location": "school", "source_exit": "roof_hatch",
            "target_location": "ground", "target_spawn": "FromRoof",
            "target_scene": "res://scenes/locations/ground/ground.tscn",
            "milestone": False, "spawn_found": True,
        }]
        locations = {"ground": {"scene": "res://scenes/locations/ground/ground.tscn"}}
        self.assertNotEqual(audit_edges(edges, locations), [], "unset allowlist must flag it")
        ONE_WAY_ALLOWLIST["school/roof_hatch"] = "one-way drop, by design"
        try:
            self.assertEqual(audit_edges(edges, locations), [])
        finally:
            del ONE_WAY_ALLOWLIST["school/roof_hatch"]

    def test_dangling_scene_and_spawn_references_are_reported(self) -> None:
        edges = [{
            "source_location": "classroom", "source_exit": "classroom_door",
            "target_location": "corridor", "target_spawn": "FromNowhere",
            "target_scene": "res://scenes/locations/old_corridor/old_corridor.tscn",
            "milestone": False, "spawn_found": False,
        }]
        locations = {"corridor": {"scene": "res://scenes/locations/corridor/corridor.tscn"}}
        problems = audit_edges(edges, locations)
        joined = "\n".join(problems)
        self.assertIn("disagrees with the registered scene", joined)
        self.assertIn("does not exist in corridor", joined)
        self.assertIn("FromNowhere", joined)


if __name__ == "__main__":
    unittest.main(verbosity=2)
