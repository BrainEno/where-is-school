#!/usr/bin/env python3
"""Encoding contract for tools/check_spatial_overlap.py.

The checker's headings contain "m³". On a default Windows PowerShell console
Python runs with the GBK (cp936) stdio codec, where that character used to
crash the tool with UnicodeEncodeError and a wrong exit code (1 instead of 0).
There is no Windows runner here, so the exact failure condition is reproduced
with PYTHONIOENCODING - the knob that pins the stdio codec on every platform -
in both the GBK environment a default console provides and a UTF-8 one.

The contract these tests pin (do not weaken):

- report mode exits 0 and ends with ``RESULT: PASS [report]``
- ``--strict`` exits 0 while no suspect pair exists and ends with
  ``RESULT: PASS [strict]`` (it still exits 1 the moment a suspect appears -
  the gate itself is unchanged, only the scene state moved to clean)
- stdout is valid UTF-8 in both environments and still carries the original
  ``m³`` text, ``TOTAL buried: 0``, ``suspect: 0`` and ``convention: 0``
  (reduced from 43 -> 41 -> 0 after fixing all remaining plinth, wall-corner,
  stair-guard, and ground-seam overlaps in the spatial precision overhaul -
  see ``CONVENTION_COUNT``)
- classification itself is pinned by unit tests: every pair that used to be
  reported as a suspect still classifies as ``suspect`` (the rules were not
  relaxed to obtain a clean report), and the exact oriented-box test still
  reports true penetrations while rejecting AABB-only overlaps
- no UnicodeEncodeError ever reaches stderr
"""

from __future__ import annotations

import importlib.util
import os
import subprocess
import sys
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
TOOL = ROOT / "tools" / "check_spatial_overlap.py"

# PYTHONUTF8=0 + PYTHONIOENCODING=gbk is the default-console condition;
# PYTHONUTF8=1 + PYTHONIOENCODING=utf-8 is the modern/forced UTF-8 condition.
GBK_ENV = {"PYTHONIOENCODING": "gbk", "PYTHONUTF8": "0"}
UTF8_ENV = {"PYTHONIOENCODING": "utf-8", "PYTHONUTF8": "1"}

PASS_LINE = "RESULT: PASS [report] (0 buried points; 0 suspect pair(s) listed above)"
STRICT_PASS_LINE = "RESULT: PASS [strict] (0 buried points; 0 suspect pair(s) listed above)"

# The expected number of convention pairs in the shipped scenes. It is a count, not a
# threshold: ``suspect`` must stay 0 above, and every pair here is listed in the tool's
# own convention rules. Removing the two wall-buried outer stairwell railings reduced
# convention pairs from 43 -> 41, and the spatial precision overhaul (issue #561)
# eliminated the remaining 41 plinth, wall-corner, stair-guard, and ground-seam
# overlaps in the scene builders without relaxing any detector rule (41 -> 0).
CONVENTION_COUNT = 0


def run_tool(overrides: dict[str, str], *args: str) -> subprocess.CompletedProcess[bytes]:
    env = dict(os.environ)
    env.pop("PYTHONIOENCODING", None)
    env.pop("PYTHONUTF8", None)
    env.update(overrides)
    return subprocess.run(
        [sys.executable, str(TOOL), *args],
        cwd=ROOT,
        env=env,
        capture_output=True,
        timeout=300,
    )


def load_tool_module():
    spec = importlib.util.spec_from_file_location("check_spatial_overlap", TOOL)
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


class SpatialOverlapEncodingTest(unittest.TestCase):
    def assert_no_encode_error(self, result: subprocess.CompletedProcess[bytes], label: str) -> str:
        stderr = result.stderr.decode("utf-8", "replace")
        self.assertNotIn("UnicodeEncodeError", stderr, f"{label}: {stderr}")
        return stderr

    def assert_report_contract(self, result: subprocess.CompletedProcess[bytes], label: str) -> None:
        stderr = self.assert_no_encode_error(result, label)
        stdout = result.stdout.decode("utf-8")  # must itself be valid UTF-8
        self.assertEqual(result.returncode, 0, f"{label}: rc={result.returncode}\n{stderr}\n{stdout}")
        self.assertIn(b"m\xc2\xb3", result.stdout, f"{label}: the original m³ text was lost")
        self.assertIn("TOTAL buried: 0", stdout, label)
        self.assertIn("suspect: 0", stdout, label)
        self.assertIn(f"convention: {CONVENTION_COUNT}", stdout, label)
        self.assertIn(PASS_LINE, stdout, label)

    def assert_strict_contract(self, result: subprocess.CompletedProcess[bytes], label: str) -> None:
        stderr = self.assert_no_encode_error(result, label)
        stdout = result.stdout.decode("utf-8")
        self.assertEqual(result.returncode, 0, f"{label}: rc={result.returncode}\n{stderr}\n{stdout}")
        self.assertIn(b"m\xc2\xb3", result.stdout, f"{label}: the original m³ text was lost")
        self.assertIn("suspect: 0", stdout, label)
        self.assertIn(STRICT_PASS_LINE, stdout, label)

    def test_report_mode_on_gbk_console(self) -> None:
        """Default Windows GBK console: report mode must still exit 0."""
        self.assert_report_contract(run_tool(GBK_ENV), "GBK report")

    def test_strict_mode_on_gbk_console(self) -> None:
        """Default Windows GBK console: --strict stays green with zero suspects."""
        self.assert_strict_contract(run_tool(GBK_ENV, "--strict"), "GBK strict")

    def test_report_mode_on_utf8_console(self) -> None:
        """UTF-8 console: unchanged output and exit code."""
        self.assert_report_contract(run_tool(UTF8_ENV), "UTF-8 report")

    def test_strict_mode_on_utf8_console(self) -> None:
        """UTF-8 console: --strict stays green with zero suspects."""
        self.assert_strict_contract(run_tool(UTF8_ENV, "--strict"), "UTF-8 strict")

    def test_default_environment_is_unchanged(self) -> None:
        """No overrides at all (the environment CI and developers run in)."""
        self.assert_report_contract(run_tool({}), "default report")


class ClassificationContractTest(unittest.TestCase):
    """The clean report must come from fixed geometry, not from softened rules."""

    @classmethod
    def setUpClass(cls) -> None:
        cls.tool = load_tool_module()

    def test_former_suspects_still_classify_as_suspect(self) -> None:
        """Every pair from the 2026-11 review must still be a suspect.

        The scenes no longer penetrate, so the tool reports nothing - but if
        any of these geometries regresses, classify_pair must still flag it.
        """
        former = [
            ("Containers/R3C5", "Planks/UpToDouble"),
            ("Containers/R4C45", "Planks/UpToDouble"),
            ("Containers/R5C3", "Planks/LongDown"),
            ("Containers/R5C4", "TyreFlightB"),
            ("SchoolBackWall", "EstateBlockEast"),
        ]
        for owner_a, owner_b in former:
            for pair in ((owner_a, owner_b), (owner_b, owner_a)):
                label, detail = self.tool.classify_pair(*pair, 1.0, 1.0, 1.0)
                self.assertEqual(label, "suspect", f"{pair} -> {label}: {detail}")

    def test_known_conventions_still_classify_as_convention(self) -> None:
        conventions = [
            ("SchoolBlock", "SchoolPlinth", (10.0, 1.2, 21.0)),  # building in plinth
            ("Stairs/WestFlight/Ramp", "Stairs/WestFlight/WestGuard", (7.61, 3.65, 0.03)),  # guard
            # Enclosed 2F <-> 1F switchback stairwell flights at the north end of Main.
            ("Stairs/NorthStairUpperFlight/Ramp", "Stairs/NorthStairUpperFlight/WestGuard", (0.03, 1.85, 3.90)),
            ("Stairs/NorthStairLowerFlight/Ramp", "Stairs/NorthStairLowerFlight/EastGuard", (0.03, 1.85, 3.90)),
            ("WallWest", "BayNorthWall", (0.45, 4.0, 0.5)),  # wall corner
            ("PavementEast", "FlatBlockA", (5.0, 0.15, 16.0)),  # ground seam
        ]
        for owner_a, owner_b, pen in conventions:
            label, detail = self.tool.classify_pair(owner_a, owner_b, *pen)
            self.assertEqual(label, "convention", f"{owner_a} x {owner_b} -> {label}: {detail}")


class ExactBoxTestContractTest(unittest.TestCase):
    """boxes_penetrate: exact oriented-box gate, no AABB false positives."""

    @classmethod
    def setUpClass(cls) -> None:
        cls.tool = load_tool_module()

    def make_box(self, size, origin, rotation_deg=(0.0, 0.0, 0.0)):
        props = {"size": f"Vector3({size[0]}, {size[1]}, {size[2]})"}
        transform = self.tool.Transform(self.tool.euler_basis(*rotation_deg), origin)
        return {
            "corners": self.tool.box_corners(props, transform),
            "axes": self.tool.box_axes(transform),
            "box": self.tool.box_aabb(props, transform),
        }

    def test_overlapping_axis_aligned_boxes_penetrate(self) -> None:
        a = self.make_box((2, 2, 2), (0, 0, 0))
        b = self.make_box((2, 2, 2), (0.5, 0, 0))
        self.assertTrue(self.tool.boxes_penetrate(a, b))

    def test_separated_boxes_do_not_penetrate(self) -> None:
        a = self.make_box((2, 2, 2), (0, 0, 0))
        b = self.make_box((2, 2, 2), (5, 0, 0))
        self.assertFalse(self.tool.boxes_penetrate(a, b))

    def test_exactly_touching_boxes_do_not_penetrate(self) -> None:
        a = self.make_box((2, 2, 2), (0, 0, 0))
        b = self.make_box((2, 2, 2), (2, 0, 0))
        self.assertFalse(self.tool.boxes_penetrate(a, b))

    def test_aabb_overlap_without_true_contact_is_filtered(self) -> None:
        """A thin bar tilted 45° whose AABB reaches into a wall it never touches.

        This is the false-positive class that used to inflate penetrations
        (a plank AABB is as fat as its length): the pre-filter sees overlap,
        the exact test must say there is no penetration.
        """
        bar = self.make_box((4.0, 0.1, 1.0), (0.0, 0.0, 0.0), (0.0, 0.0, 45.0))
        wall = self.make_box((1.0, 1.0, 1.0), (1.9, 0.0, 0.0))
        ix, iy, iz = self.tool.overlap_amount(bar["box"], wall["box"])
        self.assertTrue(ix > 0 and iy > 0 and iz > 0, "precondition: AABBs overlap")
        self.assertFalse(self.tool.boxes_penetrate(bar, wall), "AABB-only overlap must be filtered")

    def test_true_penetration_of_oriented_box_is_kept(self) -> None:
        """The same bar pushed into the wall: the exact test must report it."""
        bar = self.make_box((4.0, 0.1, 1.0), (1.4, 0.0, 0.0), (0.0, 0.0, 45.0))
        wall = self.make_box((1.0, 1.0, 1.0), (1.9, 0.0, 0.0))
        ix, iy, iz = self.tool.overlap_amount(bar["box"], wall["box"])
        self.assertTrue(ix > 0 and iy > 0 and iz > 0, "precondition: AABBs overlap")
        self.assertTrue(self.tool.boxes_penetrate(bar, wall), "true penetration must be kept")


if __name__ == "__main__":
    unittest.main()
