#!/usr/bin/env python3
"""Audit the glossary (data/locale/*.json) for unused keys, missing translations,
duplicate names and placeholder drift.

The in-game glossary (Developer Debug Mode) can edit one key at a time; it cannot see the
whole repository. This read-only report can. It is an authoring aid: it never writes, and
its exit code is 0 unless `--strict` is given and a problem other than "unused" is found.

    python3 tools/authoring/glossary_audit.py            # human-readable report
    python3 tools/authoring/glossary_audit.py --json     # the same, as JSON

What "unused" means here: a key that does not appear as a literal string in scenes/,
scripts/ or data/ (outside data/locale). A key assembled at run time from parts (for
example `"prompt." + id`) cannot be proven unused by reading text, so such keys are
reported as "no literal reference - confirm by hand", never as deleted-safe.

Every reference is found by reading files; no game code runs.
"""

from __future__ import annotations

import argparse
import json
import re
import sys
from collections import defaultdict
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent.parent
LOCALE_DIR = ROOT / "data" / "locale"
REFERENCE_ROOTS = ("scenes", "scripts", "data")
REFERENCE_SUFFIXES = (".gd", ".tscn", ".tres", ".json", ".res")
PLACEHOLDER = re.compile(r"\{[A-Za-z_][A-Za-z0-9_]*\}")


def load_tables() -> dict[str, dict[str, str]]:
    tables: dict[str, dict[str, str]] = {}
    for path in sorted(LOCALE_DIR.glob("*.json")):
        document = json.loads(path.read_text(encoding="utf-8"))
        strings = document.get("strings")
        if not isinstance(strings, dict):
            raise SystemExit(f"{path.relative_to(ROOT)} has no strings object")
        tables[path.stem] = {str(k): str(v) for k, v in strings.items()}
    if not tables:
        raise SystemExit("no locale tables found under data/locale")
    return tables


def reference_text() -> dict[str, str]:
    """Every source file that could name a key, keyed by repo-relative path."""
    texts: dict[str, str] = {}
    for folder in REFERENCE_ROOTS:
        base = ROOT / folder
        if not base.is_dir():
            continue
        for path in base.rglob("*"):
            if not path.is_file() or path.suffix not in REFERENCE_SUFFIXES:
                continue
            if LOCALE_DIR in path.parents:
                continue
            texts[str(path.relative_to(ROOT))] = path.read_text(encoding="utf-8", errors="replace")
    return texts


def audit(tables: dict[str, dict[str, str]], texts: dict[str, str]) -> dict[str, list]:
    keys: set[str] = set().union(*(set(table) for table in tables.values()))
    report: dict[str, list] = {
        "unused_or_unproven": [],
        "missing_translation": [],
        "empty_value": [],
        "placeholder_drift": [],
        "duplicate_text": [],
    }

    for key in sorted(keys):
        quoted = f'"{key}"'
        hits = sorted(path for path, body in texts.items() if quoted in body)
        if not hits:
            report["unused_or_unproven"].append(key)

    for key in sorted(keys):
        present = {locale: key in table for locale, table in tables.items()}
        if not all(present.values()):
            missing = sorted(locale for locale, here in present.items() if not here)
            report["missing_translation"].append({"key": key, "missing_in": missing})
        for locale, table in tables.items():
            if key in table and not table[key].strip():
                report["empty_value"].append({"key": key, "locale": locale})

    for key in sorted(keys):
        values = {locale: table[key] for locale, table in tables.items() if key in table}
        if len(values) < 2:
            continue
        base = None
        for locale, text in sorted(values.items()):
            found = sorted(set(PLACEHOLDER.findall(text)))
            if base is None:
                base = (locale, found)
            elif found != base[1]:
                report["placeholder_drift"].append(
                    {"key": key, "locales": [base[0], locale], "placeholders": [base[1], found]}
                )

    for locale, table in sorted(tables.items()):
        by_text: dict[str, list[str]] = defaultdict(list)
        for key, text in table.items():
            if text.strip():
                by_text[text.strip()].append(key)
        for text, owners in sorted(by_text.items()):
            if len(owners) > 1:
                report["duplicate_text"].append(
                    {"locale": locale, "text": text, "keys": sorted(owners)}
                )
    return report


def render(report: dict[str, list], tables: dict[str, dict[str, str]]) -> str:
    lines = [
        f"locales: {', '.join(sorted(tables))}; keys: {len(set().union(*map(set, tables.values())))}",
        "",
        f"no literal reference (confirm by hand): {len(report['unused_or_unproven'])}",
    ]
    lines += [f"  {key}" for key in report["unused_or_unproven"]]
    lines.append(f"missing translation: {len(report['missing_translation'])}")
    lines += [f"  {item['key']}: missing in {', '.join(item['missing_in'])}" for item in report["missing_translation"]]
    lines.append(f"empty value: {len(report['empty_value'])}")
    lines.append(f"placeholder drift: {len(report['placeholder_drift'])}")
    lines += [
        f"  {item['key']}: {item['locales'][0]} {item['placeholders'][0]} != "
        f"{item['locales'][1]} {item['placeholders'][1]}"
        for item in report["placeholder_drift"]
    ]
    lines.append(f"duplicate text within one locale: {len(report['duplicate_text'])}")
    lines += [f"  [{item['locale']}] {item['text']!r}: {', '.join(item['keys'])}" for item in report["duplicate_text"]]
    return "\n".join(lines)


def main(argv: list[str]) -> int:
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument("--json", action="store_true", help="print the report as JSON")
    parser.add_argument(
        "--strict",
        action="store_true",
        help="exit 1 when a missing translation, empty value or placeholder drift is found",
    )
    args = parser.parse_args(argv)
    tables = load_tables()
    report = audit(tables, reference_text())
    if args.json:
        print(json.dumps(report, ensure_ascii=False, indent=2))
    else:
        print(render(report, tables))
    if args.strict and (report["missing_translation"] or report["empty_value"] or report["placeholder_drift"]):
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
