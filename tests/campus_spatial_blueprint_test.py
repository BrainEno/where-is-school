#!/usr/bin/env python3
"""Unit tests for the campus spatial blueprint package and overlap auditor."""

from __future__ import annotations

import json
from pathlib import Path
import sys
import unittest

REPO_ROOT = Path(__file__).resolve().parent.parent
TOOLS_DIR = REPO_ROOT / "tools"
if str(TOOLS_DIR) not in sys.path:
    sys.path.insert(0, str(TOOLS_DIR))

from architecture.blueprint_schema import (  # noqa: E402
    CampusBlueprint,
    CorridorSegment,
    FloorSpec,
    RoomFootprintSpec,
)
from architecture.campus_blueprint import build_campus_blueprint, validate_blueprint  # noqa: E402
from architecture.geometry import Rect2D, rect_overlap_area  # noqa: E402
import check_spatial_overlap  # noqa: E402


class CampusSpatialBlueprintTest(unittest.TestCase):
    def test_rect_2d_overlap_and_touching(self) -> None:
        a = Rect2D(0.0, 0.0, 10.0, 5.0)
        touching = Rect2D(10.0, 0.0, 20.0, 5.0)
        self.assertAlmostEqual(rect_overlap_area(a, touching), 0.0)
        overlapping = Rect2D(8.0, 2.0, 14.0, 6.0)
        self.assertAlmostEqual(rect_overlap_area(a, overlapping), 6.0)

    def test_live_campus_blueprint_has_zero_errors(self) -> None:
        bp = build_campus_blueprint()
        report = validate_blueprint(bp)
        self.assertTrue(report.passed, "\n".join(f.message for f in report.errors))
        self.assertEqual(len(bp.floors), 3)
        total_rooms = sum(len(f.rooms) for f in bp.floors)
        self.assertGreaterEqual(total_rooms, 20)

    def test_validator_catches_room_overlap(self) -> None:
        bad_floor = FloorSpec(
            floor_id="99",
            label_zh="测试层",
            label_en="Test Floor",
            elevation_y=0.0,
            ceiling_height=3.4,
            corridors=(
                CorridorSegment("c_main", "99", 0.0, Rect2D(0.0, 0.0, 20.0, 3.0)),
            ),
            rooms=(
                RoomFootprintSpec(
                    "r_a", "甲室", "Room A", "99", "playable_room", 0.0, 3.4, Rect2D(0.0, 3.0, 8.0, 9.0)
                ),
                RoomFootprintSpec(
                    "r_b", "乙室", "Room B", "99", "playable_room", 0.0, 3.4, Rect2D(6.0, 3.0, 14.0, 9.0)
                ),
            ),
        )
        bad_bp = CampusBlueprint(
            schema_version=1,
            floors=(bad_floor,),
            stairs=(),
            exterior_connections=(),
        )
        report = validate_blueprint(bad_bp)
        self.assertFalse(report.passed)
        self.assertTrue(any("r_a" in e.message and "r_b" in e.message for e in report.errors))

    def test_exported_json_matches_live_blueprint(self) -> None:
        json_path = REPO_ROOT / "data" / "locations" / "campus_architecture.json"
        self.assertTrue(json_path.exists())
        payload = json.loads(json_path.read_text(encoding="utf-8"))
        self.assertEqual(payload["audit"]["error_count"], 0)
        self.assertEqual(len(payload["blueprint"]["floors"]), 3)

    def test_transform3d_parser_in_overlap_checker(self) -> None:
        t = check_spatial_overlap.parse_transform3d(
            "Transform3D(0, 0, 1, 0, 1, 0, -1, 0, 0, 10.5, -3.4, 8.0)"
        )
        self.assertIsNotNone(t)
        assert t is not None
        self.assertEqual(t.origin, (10.5, -3.4, 8.0))
        self.assertEqual(t.basis[0], [0.0, 0.0, 1.0])
        self.assertEqual(t.basis[2], [-1.0, 0.0, 0.0])


if __name__ == "__main__":
    unittest.main()
