#!/usr/bin/env python3
"""Validate and export the authoritative Where Is School campus spatial blueprint.

Usage:
  python3 tools/campus_spatial_blueprint.py --check   # validate 0 overlaps & fresh JSON
  python3 tools/campus_spatial_blueprint.py --export  # write data/locations/campus_architecture.json
"""

from __future__ import annotations

import argparse
import json
from pathlib import Path
import sys

REPO_ROOT = Path(__file__).resolve().parent.parent
if str(REPO_ROOT / "tools") not in sys.path:
    sys.path.insert(0, str(REPO_ROOT / "tools"))

from architecture.campus_blueprint import build_campus_blueprint, validate_blueprint  # noqa: E402

OUT_JSON = REPO_ROOT / "data" / "locations" / "campus_architecture.json"


def render_json() -> str:
    blueprint = build_campus_blueprint()
    report = validate_blueprint(blueprint)
    payload = {
        "blueprint": blueprint.to_dict(),
        "audit": report.to_dict(),
    }
    return json.dumps(payload, ensure_ascii=False, indent=2) + "\n"


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--check", action="store_true", help="verify zero overlaps and up-to-date JSON")
    parser.add_argument("--export", action="store_true", help="write data/locations/campus_architecture.json")
    args = parser.parse_args()

    blueprint = build_campus_blueprint()
    report = validate_blueprint(blueprint)
    for finding in report.findings:
        print(f"[{finding.severity}] {finding.message}")

    if not report.passed:
        print(f"CAMPUS_BLUEPRINT: FAIL ({len(report.errors)} error(s))", file=sys.stderr)
        return 1

    rendered = render_json()
    if args.export:
        OUT_JSON.parent.mkdir(parents=True, exist_ok=True)
        OUT_JSON.write_text(rendered, encoding="utf-8", newline="\n")
        print(f"CAMPUS_BLUEPRINT: exported {OUT_JSON.relative_to(REPO_ROOT)} (0 errors)")
        return 0

    if args.check:
        if not OUT_JSON.exists() or OUT_JSON.read_text(encoding="utf-8") != rendered:
            print(f"STALE: {OUT_JSON.relative_to(REPO_ROOT)} (run --export)", file=sys.stderr)
            return 1
        print(
            f"CAMPUS_BLUEPRINT: PASS ({len(blueprint.floors)} floors, "
            f"{len(blueprint.all_rooms())} rooms/bays, 0 overlaps)"
        )
        return 0

    print(
        f"CAMPUS_BLUEPRINT: OK ({len(blueprint.floors)} floors, "
        f"{len(blueprint.all_rooms())} rooms/bays, 0 errors)"
    )
    return 0


if __name__ == "__main__":
    sys.exit(main())
