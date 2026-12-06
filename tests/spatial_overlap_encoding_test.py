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
- ``--strict`` with the known suspects exits 1 and ends with
  ``RESULT: FAIL (5 suspect penetration(s) with --strict)``
- stdout is valid UTF-8 in both environments and still carries the original
  ``m³`` text, ``TOTAL buried: 0`` and ``suspect: 5`` (classification intact)
- no UnicodeEncodeError ever reaches stderr
"""

from __future__ import annotations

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

PASS_LINE = "RESULT: PASS [report] (0 buried points; 5 suspect pair(s) listed above)"
FAIL_LINE = "RESULT: FAIL (5 suspect penetration(s) with --strict)"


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
        self.assertIn("suspect: 5", stdout, label)
        self.assertIn(PASS_LINE, stdout, label)

    def assert_strict_contract(self, result: subprocess.CompletedProcess[bytes], label: str) -> None:
        stderr = self.assert_no_encode_error(result, label)
        stdout = result.stdout.decode("utf-8")
        self.assertEqual(result.returncode, 1, f"{label}: rc={result.returncode}\n{stderr}\n{stdout}")
        self.assertIn(b"m\xc2\xb3", result.stdout, f"{label}: the original m³ text was lost")
        self.assertIn("suspect: 5", stdout, label)
        self.assertIn(FAIL_LINE, stdout, label)

    def test_report_mode_on_gbk_console(self) -> None:
        """Default Windows GBK console: report mode must still exit 0."""
        self.assert_report_contract(run_tool(GBK_ENV), "GBK report")

    def test_strict_mode_on_gbk_console(self) -> None:
        """Default Windows GBK console: --strict keeps its exit code 1."""
        self.assert_strict_contract(run_tool(GBK_ENV, "--strict"), "GBK strict")

    def test_report_mode_on_utf8_console(self) -> None:
        """UTF-8 console: unchanged output and exit code."""
        self.assert_report_contract(run_tool(UTF8_ENV), "UTF-8 report")

    def test_strict_mode_on_utf8_console(self) -> None:
        """UTF-8 console: --strict keeps its exit code 1."""
        self.assert_strict_contract(run_tool(UTF8_ENV, "--strict"), "UTF-8 strict")

    def test_default_environment_is_unchanged(self) -> None:
        """No overrides at all (the environment CI and developers run in)."""
        self.assert_report_contract(run_tool({}), "default report")


if __name__ == "__main__":
    unittest.main()
