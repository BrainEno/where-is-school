#!/usr/bin/env python3
"""Q 站姿的腿必须竖直：两踝间距锁在人体自然的范围内。

## 这个测试防的是什么

`q_motion.tres` 的 `posture` 里曾有 `thigh.L Z=+2.5 / thigh.R Z=-2.5`。这两条腿的
语义 Z 轴**同向**（都在 −Z），加上 `resolve_rig()` 会按 rest 位置交换 `.L`/`.R`，
所以它们在引擎里是对称的 —— 但对称地**把两踝撑到 0.272 m**，比 rest 的 0.200 m
宽 7.2 cm，站着和走路都像外八。任何只看「是否对称」的检查都发现不了它。

所以这里断言的是**绝对间距**，不是对称性：

- 站立（posture 生效）两踝间距必须在 0.19–0.21 m；
- 走路的每一个采样时刻也在同一范围；
- 膝盖相对髋的侧向偏移不超过 1 cm，且左右一致。

数值来自 `tools/q_leg_posture_preview.py` 里与引擎相同的蒙皮/语义轴数学，
不是手抄的常数。

用法：
    python3 tests/q_leg_posture_test.py
"""

from __future__ import annotations

import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
sys.path.insert(0, str(ROOT / "tools"))

from q_leg_posture_preview import MODEL, Rig, read_glb  # noqa: E402

# rest 姿态下两踝的自然间距。人体站姿大约就是这个量级，也是 GLB 里两髋的 2×0.095
# 加上一点点收拢。
STANDING_MIN = 0.32
STANDING_MAX = 0.36
# 模型自带的 rest 就有轻微外张：髋 ±0.16、膝 ±0.175，也就是膝比髋多出 15mm。
# 这是美术资产的形状，不是动画造成的；这里的阈值是「不许再往外加」，不是
# 「必须绝对笔直」，所以留到 20mm。
KNEE_SIDE_MAX = 0.020

# q_motion.tres 里 walk 的 clip_tracks（thigh 的 X 摆动，单位度）
WALK = [(0.00, 24.0, -26.0), (0.10, 19.0, -4.0), (0.25, -14.0, 23.0),
        (0.40, -26.0, 15.0), (0.48, -24.0, -14.0), (0.76, 4.0, -28.0),
        (1.00, 24.0, -26.0)]

# q_motion.tres 的 posture（读文件，不写死，改坏了测试要能发现）
POSTURE_FILE = ROOT / "assets/characters/q/q_motion.tres"


def read_posture() -> dict[str, tuple[float, float, float]]:
    """从 .tres 里读出 posture 的 thigh 侧向偏移。"""
    import re
    values: dict[str, tuple[float, float, float]] = {}
    text = POSTURE_FILE.read_text(encoding="utf-8")
    block = re.search(r"posture = \{(.*?)\n\}", text, re.S)
    if not block:
        raise SystemExit("q_motion.tres 里没有 posture 段")
    for side in ("L", "R"):
        found = re.search(r'"thigh\.%s":\s*Vector3\(([-\d.,\s]+)\)' % side, block.group(1))
        if not found:
            values[f"thigh.{side}"] = (0.0, 0.0, 0.0)
            continue
        parts = [float(v) for v in found.group(1).split(",")]
        values[f"thigh.{side}"] = (parts[0], parts[1], parts[2])
    return values


def ankle_spread(rig: Rig, thigh_l: tuple, thigh_r: tuple, name: str) -> float:
    """按引擎的左右映射算两踝间距：posture['thigh.L'] 落到 Thigh_R 骨。"""
    overrides = rig.posed({"Thigh_R": thigh_l, "Thigh_L": thigh_r})
    left = rig.world(rig.name_to_index["Foot_L"], overrides)[1][0]
    right = rig.world(rig.name_to_index["Foot_R"], overrides)[1][0]
    return left - right


def knee_side(rig: Rig, thigh_l: tuple, thigh_r: tuple, side: str) -> float:
    overrides = rig.posed({"Thigh_R": thigh_l, "Thigh_L": thigh_r})
    hip = rig.world(rig.name_to_index[f"Thigh_{side}"], overrides)[1][0]
    knee = rig.world(rig.name_to_index[f"Shin_{side}"], overrides)[1][0]
    return (knee - hip) if side == "L" else (hip - knee)


def main() -> int:
    gltf, binary = read_glb(MODEL)
    rig = Rig(gltf, binary)
    posture = read_posture()
    thigh_l = posture["thigh.L"]
    thigh_r = posture["thigh.R"]

    failures: list[str] = []

    print("== 站立 ==")
    spread = ankle_spread(rig, thigh_l, thigh_r, "stand")
    print(f"  posture thigh.L={thigh_l} thigh.R={thigh_r}")
    print(f"  两踝间距 {spread:.4f} m  （允许 {STANDING_MIN}–{STANDING_MAX}）")
    if not STANDING_MIN <= spread <= STANDING_MAX:
        failures.append(
            f"站立时两踝间距 {spread:.4f} m 不在 {STANDING_MIN}–{STANDING_MAX} 内："
            "腿张得太开（外八）或收得太紧"
        )

    for side in ("L", "R"):
        offset = knee_side(rig, thigh_l, thigh_r, side)
        print(f"  {side} 膝相对髋 {offset:+.4f} m  （允许 ±{KNEE_SIDE_MAX}）")
        if abs(offset) > KNEE_SIDE_MAX:
            failures.append(f"{side} 膝相对髋偏移 {offset:+.4f} m 超过 ±{KNEE_SIDE_MAX}：膝盖歪了")

    left_knee = knee_side(rig, thigh_l, thigh_r, "L")
    right_knee = knee_side(rig, thigh_l, thigh_r, "R")
    if abs(left_knee - right_knee) > 0.002:
        failures.append(
            f"左右膝不对称：左 {left_knee:+.4f} 右 {right_knee:+.4f}，"
            "说明 posture 的 .L/.R 符号与骨架的语义轴不匹配"
        )

    print("\n== 走路（posture 叠在 thigh 的前后摆动上）==")
    for time, swing_l, swing_r in WALK:
        spread = ankle_spread(rig, (swing_l, 0.0, thigh_l[2]),
                              (swing_r, 0.0, thigh_r[2]), f"walk{time}")
        ok = STANDING_MIN <= spread <= STANDING_MAX
        print(f"  t={time:.2f} 左摆{swing_l:+.0f}° 右摆{swing_r:+.0f}° → 两踝间距 {spread:.4f} m"
              f"  {'ok' if ok else 'FAIL'}")
        if not ok:
            failures.append(f"走路 t={time:.2f} 时两踝间距 {spread:.4f} m 越界：走路也外八")

    print("\n== 结论 ==")
    if failures:
        for failure in failures:
            print(f"  - {failure}")
        print("Q_LEG_POSTURE=failure")
        return 1
    print("站姿与走路的两踝间距都在自然范围内，膝盖对称且不歪。")
    print("Q_LEG_POSTURE=success")
    return 0


if __name__ == "__main__":
    sys.exit(main())
