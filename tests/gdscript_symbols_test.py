#!/usr/bin/env python3
"""``tools/check_gdscript_symbols.py`` 的双向测试。

这个检查存在的理由是一个真实缺陷：`apply()` 里调用了 `_push_grade()`，
而那个方法叫 `push_grade()`。gdtoolkit 的解析器只做语法分析，看不见这种错误，
本地全绿、CI 上整个渲染模块编译失败、四张截图全红。所以这个检查必须先证明
它**真的会红**，再证明它**不会误报**——两边都用这个测试自己写的文件。

用法：
    python3 tests/gdscript_symbols_test.py
"""

from __future__ import annotations

import subprocess
import sys
import tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
TOOL = ROOT / "tools" / "check_gdscript_symbols.py"


def run_tool(paths: list[Path]) -> tuple[int, str]:
    result = subprocess.run(
        [sys.executable, str(TOOL), *[str(p) for p in paths]],
        capture_output=True, text=True, check=False,
    )
    return result.returncode, result.stdout + result.stderr


def case(name: str, source: str, should_fail: bool, expected: str = "") -> bool:
    with tempfile.TemporaryDirectory() as directory:
        path = Path(directory) / "sample.gd"
        path.write_text(source, encoding="utf-8")
        code, output = run_tool([path])
        failed = code != 0
        if failed != should_fail:
            print(f"FAIL {name}: exit {code}, expected {'failure' if should_fail else 'success'}")
            print(output.strip()[:500])
            return False
        if should_fail and expected and expected not in output:
            print(f"FAIL {name}: output does not mention {expected!r}")
            print(output.strip()[:500])
            return False
        print(f"ok {name}")
        return True


def main() -> int:
    if not TOOL.exists():
        print(f"FAIL: {TOOL} is missing")
        return 1

    passed = True
    # 1. 真实缺陷的形态：调用了本文件里不存在的方法（少了一个下划线）。
    passed &= case(
        "调用未定义的方法",
        "extends Node\n\n\nfunc apply() -> void:\n\t_push_grade(1)\n\n\nfunc push_grade(v: int) -> void:\n\tprint(v)\n",
        True, "_push_grade()",
    )
    # 2. 同名方法存在时不许报错。
    passed &= case(
        "方法存在则不报错",
        "extends Node\n\n\nfunc apply() -> void:\n\tpush_grade(1)\n\n\nfunc push_grade(v: int) -> void:\n\tprint(v)\n",
        False,
    )
    # 3. 引擎生命周期回调不是「未定义」。
    passed &= case(
        "生命周期回调不误报",
        "extends Node\n\n\nfunc _ready() -> void:\n\tpass\n\n\nfunc _process(delta: float) -> void:\n\tprint(delta)\n",
        False,
    )
    # 4. 注释与字符串里出现的 `_name(` 不算调用。
    passed &= case(
        "注释与字符串不算调用",
        'extends Node\n\n# 见 _reset_all()\n\n\nfunc run() -> void:\n\tprint("_reset_all()")\n',
        False,
    )
    # 5. 通过 class_name 引用不存在的常量。
    passed &= case(
        "引用不存在的常量",
        "extends Node\n\n\nfunc run() -> void:\n\tprint(Palette.NOT_A_CONSTANT)\n",
        True, "NOT_A_CONSTANT",
    )
    # 6. 引用真实存在的常量（Palette.INK 在 scripts/theme/palette.gd 里有）。
    passed &= case(
        "引用真实常量不报错",
        "extends Node\n\n\nfunc run() -> void:\n\tprint(Palette.INK)\n",
        False,
    )
    # 7. 写错的 res:// 路径。
    passed &= case(
        "引用不存在的路径",
        'extends Node\n\n\nfunc run() -> void:\n\tload("res://scenes/nope/missing.tscn")\n',
        True, "missing.tscn",
    )
    # 8. 真实存在的 res:// 路径。
    passed &= case(
        "引用真实路径不报错",
        'extends Node\n\n\nfunc run() -> void:\n\tload("res://scenes/main/main.tscn")\n',
        False,
    )
    # 9. 继承自 class_name 父类的私有方法不误报。
    passed &= case(
        "继承自父类的方法不误报",
        'extends OpeningSequence\n\n\nfunc run() -> void:\n\t_has_flag(&"met_q")\n',
        False,
    )
    # 10. 继承链上也不存在的方法依然报错。
    passed &= case(
        "父类也不存在的方法仍然报错",
        "extends OpeningSequence\n\n\nfunc run() -> void:\n\t_definitely_missing_parent_method()\n",
        True, "_definitely_missing_parent_method()",
    )

    print("GDSCRIPT_SYMBOLS_TEST=" + ("success" if passed else "failure"))
    return 0 if passed else 1


if __name__ == "__main__":
    sys.exit(main())
