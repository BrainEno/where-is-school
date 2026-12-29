#!/usr/bin/env python3
"""Unit and integration tests for spatial precision CLI tooling (#558-#563).

Verifies `tools/spatial_precision_report.py` math, full-repo audit invariants,
JSON/Markdown formatters, and CLI exit codes.
"""

from __future__ import annotations

import json
import subprocess
import sys
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
if str(ROOT / "tools") not in sys.path:
    sys.path.insert(0, str(ROOT / "tools"))

import spatial_precision_report as report_tool  # noqa: E402


class TestSpatialPrecisionMath(unittest.TestCase):
    def test_look_azimuth_degrees_quadrants(self) -> None:
        # Default SE offset (+3.4, 6.4, +3.4) looks NW (-3.4, -3.4) -> 225 deg.
        self.assertAlmostEqual(report_tool.look_azimuth_degrees((3.4, 6.4, 3.4)), 225.0, places=2)
        # North offset (0, 5, -5) looks South (0, +5) -> 0 deg.
        self.assertAlmostEqual(report_tool.look_azimuth_degrees((0.0, 5.0, -5.0)), 0.0, places=2)
        # South offset (0, 5, +5) looks North (0, -5) -> 180 deg.
        self.assertAlmostEqual(report_tool.look_azimuth_degrees((0.0, 5.0, 5.0)), 180.0, places=2)
        # West offset (-5, 5, 0) looks East (+5, 0) -> 90 deg.
        self.assertAlmostEqual(report_tool.look_azimuth_degrees((-5.0, 5.0, 0.0)), 90.0, places=2)
        # East offset (+5, 5, 0) looks West (-5, 0) -> 270 deg.
        self.assertAlmostEqual(report_tool.look_azimuth_degrees((5.0, 5.0, 0.0)), 270.0, places=2)

    def test_angular_delta_wraparound(self) -> None:
        self.assertAlmostEqual(report_tool.angular_delta_degrees(355.0, 5.0), 10.0, places=4)
        self.assertAlmostEqual(report_tool.angular_delta_degrees(5.0, 355.0), 10.0, places=4)
        self.assertAlmostEqual(report_tool.angular_delta_degrees(225.0, 45.0), 180.0, places=4)
        self.assertAlmostEqual(report_tool.angular_delta_degrees(225.0, 218.16), 6.84, places=2)

    def test_parse_vec3_variants(self) -> None:
        self.assertEqual(report_tool.parse_vec3("Vector3(2.2, 2.7, 2.8)"), (2.2, 2.7, 2.8))
        self.assertEqual(report_tool.parse_vec3("Vector3(-1.6, 4.4, -1.1)"), (-1.6, 4.4, -1.1))
        self.assertIsNone(report_tool.parse_vec3("not a vector"))


class TestSpatialPrecisionRepoAudit(unittest.TestCase):
    @classmethod
    def setUpClass(cls) -> None:
        cls.summary = report_tool.run_audit()

    def test_repo_audit_passes_cleanly(self) -> None:
        self.assertTrue(
            self.summary.passed,
            f"Expected clean repo audit, got errors: {self.summary.errors}",
        )
        self.assertGreaterEqual(self.summary.scenes_scanned, 25)
        self.assertEqual(self.summary.within_scene_overlaps, 0)
        self.assertEqual(self.summary.buried_points, 0)

    def test_gym_origin_normalized(self) -> None:
        gym = self.summary.gym_origin_check
        self.assertTrue(gym.normalized, f"Gym origin check failed: {gym.issues}")
        self.assertAlmostEqual(gym.top_y, 0.0, places=2)
        self.assertAlmostEqual(gym.center[0], 0.0, places=2)
        self.assertAlmostEqual(gym.center[2], 0.0, places=2)

    def test_all_camera_zones_safe(self) -> None:
        self.assertGreaterEqual(self.summary.camera_zones_scanned, 1)
        for finding in self.summary.camera_zone_findings:
            self.assertEqual(
                finding.status,
                "PASS",
                f"CameraZone {finding.scene}:{finding.node_path} failed: {finding.issues}",
            )
            self.assertTrue(finding.zenith_safe)
            self.assertLessEqual(finding.azimuth_delta_deg, report_tool.MAX_SAFE_AZIMUTH_DELTA_DEG)

    def test_corridor_north_stair_lower_zone_present_and_fixed(self) -> None:
        matches = [
            f
            for f in self.summary.camera_zone_findings
            if "NorthStairLowerCameraZone" in f.node_path
        ]
        self.assertEqual(len(matches), 1)
        zone = matches[0]
        self.assertLess(zone.azimuth_delta_deg, 10.0)
        self.assertEqual(zone.camera_offset, (2.2, 2.7, 2.8))

    def test_script_constants_aligned(self) -> None:
        by_name = {c.name: c for c in self.summary.script_checks}
        self.assertIn("camera_eye_height_sync", by_name)
        self.assertTrue(by_name["camera_eye_height_sync"].passed)
        self.assertIn("spatial_integrity_overlap_epsilon", by_name)
        self.assertTrue(by_name["spatial_integrity_overlap_epsilon"].passed)
        self.assertLessEqual(by_name["spatial_integrity_overlap_epsilon"].actual, 0.01)

    def test_formatters_and_cli(self) -> None:
        text_out = report_tool.format_text(self.summary)
        self.assertIn("RESULT: PASS", text_out)

        md_out = report_tool.format_markdown(self.summary)
        self.assertIn("## Spatial & Camera Precision Audit Report", md_out)
        self.assertIn("NorthStairLowerCameraZone", md_out)

        proc_json = subprocess.run(
            [sys.executable, str(ROOT / "tools/spatial_precision_report.py"), "--strict", "--json"],
            capture_output=True,
            text=True,
            check=False,
        )
        self.assertEqual(proc_json.returncode, 0, proc_json.stderr)
        payload = json.loads(proc_json.stdout)
        self.assertEqual(payload["within_scene_overlaps"], 0)
        self.assertEqual(payload["buried_points"], 0)
        self.assertTrue(payload["gym_origin_check"]["normalized"])


if __name__ == "__main__":
    unittest.main()
