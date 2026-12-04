#!/usr/bin/env python3
"""Apply a glossary patch produced in the game by the developer debug mode.

The debug panel's glossary editor cannot write `res://data/locale/*.json` - a running
game does not rewrite its own content, and a player's package is read-only. What it
does instead is `scripts/debug/debug_glossary_overlay.gd`'s `render_patch()`: a JSON file
under `user://debug_mode/locale_patch/` holding `{"strings": {locale: {key: text}}}`,
already checked for parity and for two keys reading the same words in one language.

This tool is the other half: it takes that file, re-checks it against the tables on
disk (the game's checks are about the run, this one is about the repository), and
writes the new `data/locale/<locale>.json` in place - keeping `format_version`,
`locale`, `name` and every other key exactly as they were.

    python3 tools/authoring/apply_locale_patch.py path/to/locale_patch.json        # dry run
    python3 tools/authoring/apply_locale_patch.py path/to/locale_patch.json --write

Exit codes: 0 = applied or would apply cleanly, 1 = refused (nothing written),
2 = the patch file itself could not be read.

Refusals, each with the reason, are: a key that does not exist in the table it names
(a typo must not create a key no screen will ever read), a key that exists in one
language only, a blank value, a value that still contains a `{placeholder}`, two keys
that would read the same words in one language, and a patch whose declared keys and
`strings` disagree.
"""

from __future__ import annotations

import argparse
import json
import os
import shutil
import sys
import uuid
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent.parent
LOCALE_DIR = ROOT / "data" / "locale"
FORMAT_VERSION = 1


class Refused(Exception):
    """The patch must not be applied; the message says why."""


def load_table(locale: str) -> dict:
    path = LOCALE_DIR / f"{locale}.json"
    if not path.is_file():
        raise Refused(f"没有 {path.relative_to(ROOT)}：补丁指向了不存在的语言。")
    try:
        data = json.loads(path.read_text(encoding="utf-8"))
    except json.JSONDecodeError as error:
        raise Refused(f"{path.relative_to(ROOT)} 不是合法 JSON：{error}") from error
    if not isinstance(data, dict) or not isinstance(data.get("strings"), dict):
        raise Refused(f"{path.relative_to(ROOT)} 没有 strings 对象。")
    if int(data.get("format_version", 0)) != FORMAT_VERSION:
        raise Refused(f"{path.relative_to(ROOT)} 的 format_version 不是 {FORMAT_VERSION}。")
    return data


def placeholders(text: str) -> list[str]:
    """`{name}` occurrences, in order. A lone brace is not a placeholder."""
    found: list[str] = []
    start = text.find("{")
    while start >= 0:
        end = text.find("}", start + 1)
        if end < 1:
            break
        found.append(text[start:end + 1])
        start = text.find("{", end + 1)
    return found


def check(patch: dict, tables: dict[str, dict]) -> dict[str, dict]:
    """Returns `{locale: {key: text}}` to write, or raises `Refused`.

    `tables` is `{locale: table}` for a *copy* of the on-disk data, so a refusal
    part-way through leaves nothing half-applied.
    """
    if not isinstance(patch, dict):
        raise Refused("补丁根值必须是对象。")
    if int(patch.get("format_version", 0)) != FORMAT_VERSION:
        raise Refused(f"补丁 format_version 不是 {FORMAT_VERSION}。")
    strings = patch.get("strings")
    if not isinstance(strings, dict) or not strings:
        raise Refused("补丁里没有 strings，或它是空的。")
    declared = {locale: set(rows) for locale, rows in strings.items() if isinstance(rows, dict)}
    total = sum(len(rows) for rows in declared.values())
    if "keys" in patch and int(patch["keys"]) != len(set().union(*declared.values()) if declared else set()):
        raise Refused(
            f"补丁声明 {patch['keys']} 个 key，实际带有 "
            f"{len(set().union(*declared.values()) if declared else set())} 个。"
        )
    if total == 0:
        raise Refused("补丁没有任何词条。")

    for locale, rows in strings.items():
        if not isinstance(rows, dict):
            raise Refused(f"{locale} 下的内容不是对象。")
        if locale not in tables:
            raise Refused(f"补丁里的语言 {locale} 不在 data/locale 里。")

    # Validation and mutation are separate passes: a patch refused on its fourth key must
    # not leave the first three written into the dicts the caller handed in.
    applied: dict[str, dict[str, str]] = {}
    for locale, rows in strings.items():
        table = tables[locale]
        applied[locale] = {}
        for key, text in rows.items():
            if not isinstance(text, str):
                raise Refused(f"{locale}:「{key}」的值不是字符串。")
            text = text.strip()
            if not text:
                raise Refused(f"{locale}:「{key}」是空的。")
            if key not in table["strings"]:
                raise Refused(
                    f"{locale}:「{key}」不在这张表里（拼错了，或者这个词条已经被删掉）。"
                )
            if placeholders(text) != placeholders(table["strings"][key]):
                raise Refused(
                    f"{locale}:「{key}」的占位符从 "
                    f"{placeholders(table['strings'][key])} 变成了 {placeholders(text)}；"
                    "游戏会少一段或原样打印花括号。"
                )
            applied[locale][key] = text

    # Every key is known and well formed; only now does anything change.
    for locale, rows in applied.items():
        for key, text in rows.items():
            tables[locale]["strings"][key] = text

    # Parity is the one rule the whole locale system is built on, so it is re-checked
    # on the result rather than trusted from the patch.
    keys_by_locale = {locale: set(table["strings"]) for locale, table in tables.items()}
    reference = max(keys_by_locale, key=lambda locale: len(keys_by_locale[locale]))
    for locale, keys in keys_by_locale.items():
        missing = keys_by_locale[reference] - keys
        extra = keys - keys_by_locale[reference]
        if missing:
            raise Refused(f"{locale} 缺少 {reference} 里的 {sorted(missing)[:5]}。")
        if extra:
            raise Refused(f"{locale} 多出 {reference} 里没有的 {sorted(extra)[:5]}。")
    for locale in keys_by_locale:
        seen: dict[str, str] = {}
        for key, value in tables[locale]["strings"].items():
            if not (key.startswith("place.") or key.startswith("prompt.")):
                continue
            other = seen.get(value)
            if other is not None and other != key:
                raise Refused(f"{locale}:「{other}」和「{key}」会读成同一个名字（{value}）。")
            seen[value] = key
    return applied


def render_locale_values(original: str, rows: dict[str, str], locale: str) -> str:
    """Replace only named string values, preserving every other byte and line ending."""
    lines = original.splitlines(keepends=True)
    for key, value in rows.items():
        needle = json.dumps(key, ensure_ascii=False) + ":"
        matches = [
            index for index, line in enumerate(lines)
            if line.strip().startswith(needle)
        ]
        if len(matches) != 1:
            raise Refused(
                f"{locale}:「{key}」在原文件中应恰好出现一次，实际找到 {len(matches)} 次；拒绝猜测写入位置。"
            )
        index = matches[0]
        line = lines[index]
        ending = "\r\n" if line.endswith("\r\n") else "\n" if line.endswith("\n") else ""
        body = line[:-len(ending)] if ending else line
        trimmed = body.strip()
        indent = body[:len(body) - len(body.lstrip())]
        has_comma = trimmed.endswith(",")
        lines[index] = (
            indent + json.dumps(key, ensure_ascii=False) + ": "
            + json.dumps(value, ensure_ascii=False) + ("," if has_comma else "") + ending
        )
    return "".join(lines)


def write_tables_transactionally(changes: dict[str, dict[str, str]]) -> None:
    """Stage every locale file, keep backups, and roll back on a caught publish failure.

    Separate file renames cannot form one filesystem transaction. All outputs are
    staged first; if publishing a later locale fails, every earlier replacement is
    restored from its same-directory backup. Backups remain if rollback itself fails.
    Only edited string lines are rewritten; unrelated bytes and key order are kept.
    """
    token = uuid.uuid4().hex
    staged: dict[Path, Path] = {}
    backups: dict[Path, Path] = {}
    committed: list[Path] = []
    rollback_failed = False
    try:
        for locale in sorted(changes):
            target = LOCALE_DIR / f"{locale}.json"
            temporary = target.with_name(f".{target.name}.{token}.tmp")
            backup = target.with_name(f".{target.name}.{token}.bak")
            original = target.read_text(encoding="utf-8")
            updated = render_locale_values(original, changes[locale], locale)
            with temporary.open("xb") as handle:
                handle.write(updated.encode("utf-8"))
                handle.flush()
                os.fsync(handle.fileno())
            staged[target] = temporary
            backups[target] = backup

        for target, backup in backups.items():
            shutil.copy2(target, backup)

        for target, temporary in staged.items():
            os.replace(temporary, target)
            committed.append(target)

    except (OSError, Refused) as error:
        rollback_errors: list[str] = []
        for target in reversed(committed):
            backup = backups[target]
            try:
                os.replace(backup, target)
            except OSError as rollback_error:
                rollback_failed = True
                rollback_errors.append(f"{target.name}: {rollback_error}; backup={backup}")
        detail = (
            "；回滚也失败：" + "；".join(rollback_errors)
            if rollback_errors
            else "；已恢复所有已替换文件"
        )
        raise Refused(f"写入术语表失败：{error}{detail}") from error

    finally:
        for temporary in staged.values():
            try:
                temporary.unlink(missing_ok=True)
            except OSError:
                pass
        if not rollback_failed:
            for backup in backups.values():
                try:
                    backup.unlink(missing_ok=True)
                except OSError:
                    pass


def main(argv: list[str]) -> int:
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument("patch", type=Path, help="glossary patch written by the debug panel")
    parser.add_argument("--write", action="store_true", help="write the tables (default: dry run)")
    args = parser.parse_args(argv)

    try:
        patch = json.loads(args.patch.read_text(encoding="utf-8"))
    except (OSError, json.JSONDecodeError) as error:
        print(f"REFUSED: 读不了补丁 {args.patch}: {error}", file=sys.stderr)
        return 2

    try:
        locales = sorted({path.stem for path in LOCALE_DIR.glob("*.json")})
        tables = {locale: load_table(locale) for locale in locales}
        applied = check(patch, tables)
        if args.write:
            write_tables_transactionally(applied)
    except Refused as error:
        print(f"REFUSED: {error}", file=sys.stderr)
        return 1

    for locale, rows in sorted(applied.items()):
        for key, text in sorted(rows.items()):
            print(f"{locale}: {key} → {text}")
        if args.write:
            print(f"written: data/locale/{locale}.json")
    if not args.write:
        print(f"dry run: {sum(len(rows) for rows in applied.values())} 条词条会被改写；加 --write 写入。")
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
