#!/usr/bin/env python3
"""GDScript 方法调用与定义的一致性检查（离线，不需要引擎）。

为什么需要它：`_push_grade()` 这种「调用了不存在的方法」只有 Godot 编译时才报，
`gdtoolkit` 的解析器只做语法分析，**不会**发现它。CI 抓到了（
`Parse Error: Function "_push_grade()" not found in base self`），但那时已经
跑了一轮完整工作流。这个检查把同一类错误提前到本地、不用引擎就能跑。

它检查三类真实出现过的问题：

1. 文件内调用了本文件没有定义、也不在已知外部来源里的 `_snake_case()` 方法；
2. 通过 `class_name` 其它脚本的静态常量（如 `RenderArtisticSettings.DEFAULT_X`）
   在该脚本里确实有定义；
3. 测试与文档里提到的 `res://` 路径确实存在。

它不是编译器：只会看单文件内的私有方法调用与类名限定常量，
够挡住「改名漏改一处」这一类，不假装能替代 Godot CI。

用法：
    python3 tools/check_gdscript_symbols.py            # 检查全部改动脚本
    python3 tools/check_gdscript_symbols.py --all      # 检查 scripts/ 与 tests/
"""

from __future__ import annotations

import argparse
import re
import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent

DEF = re.compile(r"^\s*(?:static\s+)?func\s+([A-Za-z_][A-Za-z_0-9]*)", re.MULTILINE)
# 本文件内的私有方法调用：`_foo(`，且前面不是 `.` 或标识符字符。
CALL = re.compile(r"(?<![\w.])_[A-Za-z_][A-Za-z_0-9]*\s*\(")
CONST_DEF = re.compile(r"^\s*const\s+([A-Z][A-Z0-9_]*)", re.MULTILINE)
QUALIFIED = re.compile(r"\b([A-Z][A-Za-z0-9_]*)\.([A-Z][A-Z0-9_]+)\b")
RES_PATH = re.compile(r'"(res://[^"]+)"')
# 这些目录是运行/CI 产物，源码里的引用不代表「文件应该在仓库里」。
OUTPUT_DIRS = ("docs/screenshots/", "builds/", "build/", ".godot/")
COMMENT = re.compile(r"#[^\n]*")
STRING = re.compile(r'"(?:[^"\\]|\\.)*"')

# GDScript 内置/全局函数里以下划线开头的那些。
BUILTIN = {
    "_init", "_ready", "_process", "_physics_process", "_input", "_unhandled_input",
    "_notification", "_enter_tree", "_exit_tree", "_draw", "_gui_input",
    "_to_string", "_get", "_set", "_get_property_list", "_property_can_revert",
    "_property_get_revert", "_validate_property", "_get_configuration_warnings",
    "_ready_deferred", "_initialize", "_finalize", "_iter_init", "_iter_next",
    "__init",
}


def changed_scripts(base: str) -> list[Path]:
    """相对 `base` 改动过的 GDScript。没有 base 就退回最近一次提交。"""
    for ref in (base, "HEAD~1", "HEAD"):
        out = subprocess.run(
            ["git", "diff", "--name-only", ref, "--"],
            cwd=ROOT, capture_output=True, text=True, check=False,
        ).stdout.split()
        changed = [ROOT / p for p in out if p.endswith(".gd") and (ROOT / p).exists()]
        if changed:
            return changed
    return []


def script_files(paths: list[str], base: str) -> list[Path]:
    if paths:
        return [ROOT / p for p in paths if (ROOT / p).suffix == ".gd"]
    return changed_scripts(base)


def strip_noise(code: str) -> str:
    code = STRING.sub('""', code)
    return COMMENT.sub("", code)


EXTENDS = re.compile(r"^extends\s+([A-Za-z_][A-Za-z_0-9]*)", re.MULTILINE)


def class_constants() -> dict[str, set[str]]:
    """`class_name X` -> 该脚本里定义的常量名。"""
    table: dict[str, set[str]] = {}
    for path in list((ROOT / "scripts").rglob("*.gd")) + list((ROOT / "tests").rglob("*.gd")):
        text = path.read_text(encoding="utf-8", errors="replace")
        match = re.search(r"^class_name\s+([A-Za-z_][A-Za-z_0-9]*)", text, re.MULTILINE)
        if match:
            table[match.group(1)] = set(CONST_DEF.findall(text))
    return table


def class_methods() -> dict[str, tuple[str, set[str]]]:
    """`class_name X` -> (父类名, 该脚本里定义的方法名)。"""
    table: dict[str, tuple[str, set[str]]] = {}
    for path in list((ROOT / "scripts").rglob("*.gd")) + list((ROOT / "tests").rglob("*.gd")):
        text = path.read_text(encoding="utf-8", errors="replace")
        match = re.search(r"^class_name\s+([A-Za-z_][A-Za-z_0-9]*)", text, re.MULTILINE)
        if not match:
            continue
        code = strip_noise(text)
        parent_match = EXTENDS.search(code)
        parent = parent_match.group(1) if parent_match else ""
        table[match.group(1)] = (parent, set(DEF.findall(code)))
    return table


def _inherited_methods(code: str, methods_by_class: dict[str, tuple[str, set[str]]]) -> set[str]:
    inherited: set[str] = set()
    match = EXTENDS.search(code)
    parent = match.group(1) if match else ""
    visited: set[str] = set()
    while parent and parent not in visited and parent in methods_by_class:
        visited.add(parent)
        next_parent, parent_methods = methods_by_class[parent]
        inherited.update(parent_methods)
        parent = next_parent
    return inherited


def check_file(path: Path, known: dict[str, set[str]], errors: list[str],
               strict_paths: bool = True,
               methods_by_class: dict[str, tuple[str, set[str]]] | None = None) -> None:
    raw = path.read_text(encoding="utf-8", errors="replace")
    code = strip_noise(raw)
    try:
        relative = path.relative_to(ROOT)
    except ValueError:
        # 测试会传仓库外的临时文件：路径按它自己的父目录显示。
        relative = Path(path.name)
    defined = set(DEF.findall(code)) | BUILTIN
    if methods_by_class:
        defined |= _inherited_methods(code, methods_by_class)
    for call in CALL.findall(code):
        name = call.rstrip("( ").strip()
        if name not in defined:
            line = code[: code.index(call)].count("\n") + 1
            errors.append(f"{relative}:{line}: 调用了未定义的方法 {name}()")
    for holder, const in QUALIFIED.findall(code):
        if holder in known and const not in known[holder]:
            errors.append(f"{relative}: {holder}.{const} 在该脚本里没有定义")
    # 只在检查「本次改动」时核对 res:// 路径。测试故意引用不存在的路径来验证
    # 缺文件时的行为，全量扫描会把它们当错误。
    if strict_paths:
        for res in RES_PATH.findall(raw):
            target = res[len("res://"):].rstrip("/")
            # 截图/构建产物目录在 CI 里才创建，不算「引用错误」。
            if any(part in target for part in OUTPUT_DIRS):
                continue
            if target and "%" not in target and not (ROOT / target).exists():
                errors.append(f"{relative}: 引用了不存在的路径 {res}")


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--all", action="store_true",
                        help="检查 scripts/ 与 tests/ 下全部脚本（噪声较多，供人工排查）")
    parser.add_argument("--base", default="",
                        help="相对这个提交检查改动的脚本（默认 HEAD~1）")
    parser.add_argument("paths", nargs="*", help="只检查这些文件（相对仓库根）")
    args = parser.parse_args()

    if args.all:
        paths = sorted((ROOT / "scripts").rglob("*.gd")) + sorted((ROOT / "tests").rglob("*.gd"))
    else:
        paths = script_files(args.paths, args.base)
    known = class_constants()
    methods_by_class = class_methods()
    errors: list[str] = []
    for path in paths:
        if not path.exists():
            errors.append(f"{path}: 文件不存在")
            continue
        check_file(path, known, errors, strict_paths=bool(args.paths),
                   methods_by_class=methods_by_class)

    for error in errors:
        print(f"ERROR: {error}")
    if errors:
        print(f"GDSCRIPT_SYMBOLS=failure: {len(errors)} finding(s) across {len(paths)} script(s)")
        return 1
    print(f"GDSCRIPT_SYMBOLS=success: {len(paths)} script(s), no undefined calls or constants")
    return 0


if __name__ == "__main__":
    sys.exit(main())
