#!/usr/bin/env python3
"""Q 模型迁移状态审计（只读，不改任何资产）。

为什么需要它：有一份任务书要求「把新上传的 Q 模型迁移为游戏正式角色，并继承旧 Q 的
全部骨骼能力、动画、程序化动作」。那份任务书描述的前提（新模型 29 根骨骼、4 个 Blend
Shape、旧动画还没接上）与仓库当前状态**不符**：迁移已经完成并合入 main（PR #202）。

这个脚本把「当前到底处于什么状态」变成可重复验证的结论，而不是一段口头说明。
它只读三类证据：

1. `art/character_rig_audit/runtime_model_manifest.json`——从**已提交的 .glb** 里量出来的
   骨骼数、网格数、动画通道、逐通道目标骨骼（`tools/model_library.py` 产出）；
2. 生产包装场景 `scenes/environment/characters/q.tscn`——实际引用哪个模型、
   哪些动作层；
3. 代码与测试里对骨骼/动作/手指/形变的实际使用。

它不做审美判断，也不声称「迁移成功」：能证明的是结构上接没接上，
不能证明五指美观、肩颈自然、无穿模。后者需要 Owner 人工签收。

用法：
    python3 tools/q_migration_audit.py            # 结论摘要
    python3 tools/q_migration_audit.py --verbose  # 逐项明细
    python3 tools/q_migration_audit.py --check     # 有「声明的能力缺失」时非零退出
"""

from __future__ import annotations

import argparse
import json
import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
MANIFEST = ROOT / "art/character_rig_audit/runtime_model_manifest.json"
WRAPPER = ROOT / "scenes/environment/characters/q.tscn"
LOOK = ROOT / "assets/characters/q/q_look.tres"
MOTION = ROOT / "assets/characters/q/q_motion.tres"
TEXTBOOK_POSE = ROOT / "scripts/actors/npc/q_textbook_pose.gd"
MODEL_TEST = ROOT / "tests/q_model_test.gd"

# 任务书里点名必须保留的动作 → 生产动作层名
REQUIRED_LAYERS = {
    "idle": "Idle / Breathing",
    "talk": "Talk",
    "head_movement": "摇头晃脑 / Head Movement",
    "hand_gesture": "Hand Gesture",
    "body_lean": "Body Lean",
    "pose_preview": "Pose Preview",
}

FINGERS = ("Thumb", "Index", "Middle", "Ring", "Little")


def load_q() -> dict:
    manifest = json.loads(MANIFEST.read_text(encoding="utf-8"))
    for model in manifest["models"]:
        if str(model["path"]).endswith("new-Q.glb"):
            return model
    raise SystemExit("runtime_model_manifest.json 里没有 new-Q.glb：无法审计")


def wrapper_model() -> str:
    text = WRAPPER.read_text(encoding="utf-8")
    match = re.search(r'path="(res://[^"]+\.glb)"', text)
    return match.group(1) if match else ""


def wrapper_layers() -> dict[str, list[str]]:
    text = WRAPPER.read_text(encoding="utf-8")
    block = re.search(r"authored_clip_layers\s*=\s*Dictionary\[String, PackedStringArray\]\(\{(.*?)\}\)",
                      text, re.S)
    if not block:
        return {}
    layers: dict[str, list[str]] = {}
    for name, clips in re.findall(r'"([a-z_]+)":\s*PackedStringArray\(([^)]*)\)', block.group(1)):
        layers[name] = re.findall(r'"([^"]+)"', clips)
    return layers


def finger_joints(joints: list[str]) -> dict[str, int]:
    """每根手指在 skin 里有几个关节（按名字数，不是按通道数）。"""
    counts: dict[str, int] = {}
    for joint in joints:
        leaf = joint.rsplit("/", 1)[-1]
        for finger in FINGERS:
            if leaf.startswith(finger):
                counts[finger] = counts.get(finger, 0) + 1
    return counts


def channel_targets(model: dict, name: str) -> list[str]:
    for animation in model["animations"]:
        if animation["name"] == name:
            return [str(t.get("node", "")).rsplit("/", 1)[-1] for t in animation.get("targets", [])]
    return []


def spine_chain(targets: list[str]) -> list[str]:
    return [t for t in targets if t in ("Chest", "Neck", "Head", "Spine", "Spine_01", "Spine_02", "Pelvis")]


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description=__doc__.split("\n\n")[0])
    parser.add_argument("--verbose", action="store_true", help="逐项明细")
    parser.add_argument("--check", action="store_true", help="声明的能力缺失时非零退出")
    args = parser.parse_args(argv)

    model = load_q()
    counts = model["counts"]
    joints = model["skins"][0]["joints"]
    short_joints = [j.rsplit("/", 1)[-1] for j in joints]
    animations = [a["name"] for a in model["animations"]]
    layers = wrapper_layers()
    problems: list[str] = []

    print("== Q 模型迁移状态 ==")
    print(f"生产包装引用的模型      : {wrapper_model()}")
    print(f"关节 / 网格 / 材质       : {counts.get('joints')} / {counts.get('meshes')} / {counts.get('materials')}")
    print(f"源动作                   : {len(animations)} 个 -> {', '.join(animations)}")
    fingers = finger_joints(short_joints)
    print(f"手指关节（每根手指）     : " + ", ".join(f"{k}={v}" for k, v in fingers.items()))
    if sum(fingers.values()) == 0:
        problems.append("skin 里没有任何手指关节：读书/手势依赖指骨，这是硬缺口")

    print("\n-- 任务书点名必须保留的动作 --")
    for layer, label in REQUIRED_LAYERS.items():
        clips = layers.get(layer)
        state = "已接入：" + ", ".join(clips) if clips else "缺失"
        print(f"  {layer:<14} {label:<22} {state}")
        if not clips:
            problems.append(f"生产动作层缺 `{layer}`（{label}）")

    print("\n-- 摇头晃脑的骨骼协调（任务书要求头+颈+身，不是单个骨头转）--")
    head_targets = channel_targets(model, "Q_Head_Movement")
    chain = spine_chain(head_targets)
    print(f"  Q_Head_Movement 通道目标: {', '.join(head_targets) or '无'}")
    print(f"  躯干链参与: {', '.join(chain) if chain else '无'}")
    if len(chain) < 2:
        problems.append("摇头晃脑没有躯干链参与：会退化成「单个骨头左右转」")

    print("\n-- 手势的手指覆盖 --")
    gesture = channel_targets(model, "Q_Casual_Hand_Gesture")
    gesture_fingers = [t for t in gesture if any(t.startswith(f) for f in FINGERS)]
    print(f"  Q_Casual_Hand_Gesture 通道 {len(gesture)} 条，其中手指 {len(gesture_fingers)} 条")
    print(f"  覆盖: {', '.join(sorted(set(t.split('_')[0] for t in gesture_fingers))) or '无'}")
    if len(gesture_fingers) == 0:
        problems.append("手势动作没有驱动任何指骨：读书/手势会变成整手旋转")

    print("\n-- 读书动作（程序化，不是动画片段）--")
    pose = TEXTBOOK_POSE.read_text(encoding="utf-8") if TEXTBOOK_POSE.exists() else ""
    for need, label in (("find_bone(\"Chest\")", "胸骨"), ("find_bone(\"Neck\")", "颈骨"),
                        ("find_bone(\"Head\")", "头骨"), ("_curls", "手指蜷曲"),
                        ("hand.L", "左手接触"), ("hand.R", "右手接触")):
        found = need in pose
        print(f"  {label:<10} {'有' if found else '缺'}")
        if not found:
            problems.append(f"读书姿势缺{label}")

    print("\n-- 面部 --")
    test = MODEL_TEST.read_text(encoding="utf-8") if MODEL_TEST.exists() else ""
    morph = re.search(r"get_blend_shape_count\(\)\s*==\s*(\d+)", test)
    print(f"  回归测试断言的形变数量: {morph.group(1) if morph else '未断言'}")
    print(f"  Q_Face_Test 动画: {'有' if 'Q_Face_Test' in animations else '无'}")
    if not morph:
        problems.append("没有测试锁住面部形变数量")

    print("\n== 结论 ==")
    if problems:
        print(f"发现 {len(problems)} 个缺口：")
        for problem in problems:
            print(f"  - {problem}")
    else:
        print("任务书点名的动作能力在结构上全部接上了（idle/talk/摇头/手势/身体倾斜/")
        print("读书/手指/面部）。**这不等于审美通过**：五指是否美观、肩颈是否自然、")
        print("有无穿模，需要 Owner 在真实游戏里人工签收，见")
        print("docs/Q_MODEL_MIGRATION.md 第 8 节。")

    if args.check and problems:
        print("Q_MIGRATION_AUDIT=failure", file=sys.stderr)
        return 1
    print("Q_MIGRATION_AUDIT=success")
    return 0


if __name__ == "__main__":
    sys.exit(main())
