#!/usr/bin/env python3
"""``tools/q_migration_audit.py`` 的双向测试。

审计脚本最容易犯的错是「无论输入什么都输出成功」。这个测试用自己写的假仓库证明两边：

- 把模型换成 16 关节、没有手指、没有躯干链、没有读书姿势的版本，脚本必须**失败**，
  并且逐条说出缺什么；
- 把真实仓库的一份完整副本检查一遍，必须**通过**。

假仓库只在临时目录里造，不碰本仓库的资产。

用法：
    python3 tests/q_migration_audit_test.py
"""

from __future__ import annotations

import json
import subprocess
import sys
import tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
TOOL = ROOT / "tools" / "q_migration_audit.py"

WRAPPER = """[gd_scene load_steps=2 format=3]

[ext_resource type="PackedScene" path="res://assets/models/q/new-Q.glb" id="1_model"]

[node name="Q" type="Node3D"]
authored_clip_layers = Dictionary[String, PackedStringArray]({
"idle": PackedStringArray("Q_Idle_Breathing"),
"head_movement": PackedStringArray("Q_Head_Movement")
})
"""

TEXTBOOK_FULL = """extends Node
var _chest: int
func _install():
\trig.find_bone("Chest")
\trig.find_bone("Neck")
\trig.find_bone("Head")
var _curls := []
\tcontacts.has("hand.L")
\tcontacts.has("hand.R")
"""

MODEL_TEST = 'var n := mesh.get_blend_shape_count() == 13\n'


def build(root: Path, *, joints: list[str], channels: list[str], fingers: bool,
          textbook: str, layers: str = WRAPPER, gesture_channels: list[str] | None = None) -> None:
    """在 `root` 下造一个最小仓库。"""
    def write(relative: str, text: str) -> None:
        path = root / relative
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_text(text, encoding="utf-8")

    targets = [{"node": f"Q_Armature/{c}", "path": "rotation"} for c in channels]
    # 手势片段有自己的通道：只喂 channels 会让「手势驱动指骨」这条永远判定为缺失。
    gesture_targets = [{"node": f"Q_Armature/{c}", "path": "rotation"}
                       for c in (gesture_channels if gesture_channels is not None else channels)]
    manifest = {
        "schema": "where-is-school/runtime-model-manifest",
        "schema_version": 1,
        "models": [{
            "path": "assets/models/q/new-Q.glb",
            "counts": {"joints": len(joints), "meshes": 9, "materials": 12},
            "skins": [{"name": "Q_Armature", "joints": joints}],
            "animations": [
                {"name": "Q_Head_Movement", "channels": len(targets), "targets": targets},
                {"name": "Q_Casual_Hand_Gesture", "channels": len(gesture_targets),
                 "targets": gesture_targets},
                {"name": "Q_Face_Test", "channels": 1, "targets": []},
            ],
        }],
    }
    write("art/character_rig_audit/runtime_model_manifest.json", json.dumps(manifest))
    write("scenes/environment/characters/q.tscn", layers)
    write("scripts/actors/npc/q_textbook_pose.gd", textbook)
    write("tests/q_model_test.gd", MODEL_TEST)


def run(root: Path) -> tuple[int, str]:
    # 脚本用仓库根定位文件；在临时目录里跑需要把这个根传进去。
    code = (
        "import sys, pathlib\n"
        f"sys.path.insert(0, {str(ROOT / 'tools')!r})\n"
        "import q_migration_audit as m\n"
        f"m.ROOT = pathlib.Path({str(root)!r})\n"
        "m.MANIFEST = m.ROOT / 'art/character_rig_audit/runtime_model_manifest.json'\n"
        "m.WRAPPER = m.ROOT / 'scenes/environment/characters/q.tscn'\n"
        "m.TEXTBOOK_POSE = m.ROOT / 'scripts/actors/npc/q_textbook_pose.gd'\n"
        "m.MODEL_TEST = m.ROOT / 'tests/q_model_test.gd'\n"
        "sys.exit(m.main(['--check']))\n"
    )
    result = subprocess.run([sys.executable, "-c", code], capture_output=True, text=True, check=False)
    return result.returncode, result.stdout + result.stderr


def case(name: str, should_fail: bool, expected: str, **kwargs) -> bool:
    with tempfile.TemporaryDirectory() as directory:
        root = Path(directory)
        build(root, **kwargs)
        code, output = run(root)
        failed = code != 0
        if failed != should_fail:
            print(f"FAIL {name}: exit {code}, expected {'failure' if should_fail else 'success'}")
            print(output.strip()[:900])
            return False
        if expected and expected not in output:
            print(f"FAIL {name}: output does not mention {expected!r}")
            print(output.strip()[:900])
            return False
        print(f"ok {name}")
        return True


SPINE = ["Q_Armature/Root/Chest", "Q_Armature/Root/Chest/Neck", "Q_Armature/Root/Chest/Neck/Head"]
FINGER_JOINTS = [f"Q_Armature/Hand_R/{f}_0{i}_R" for f in
                 ("Thumb", "Index", "Middle", "Ring", "Little") for i in (1, 2, 3)]


def main() -> int:
    passed = True
    # 全部齐备的那份包装场景，第 5 条用例要用它。
    full_layers = """[gd_scene load_steps=2 format=3]

[ext_resource type="PackedScene" path="res://assets/models/q/new-Q.glb" id="1_model"]

[node name="Q" type="Node3D"]
authored_clip_layers = Dictionary[String, PackedStringArray]({
"idle": PackedStringArray("Q_Idle_Breathing", "Q_Slight_Body_Lean"),
"talk": PackedStringArray("Q_Casual_Hand_Gesture", "Q_Idle_Breathing"),
"head_movement": PackedStringArray("Q_Head_Movement"),
"hand_gesture": PackedStringArray("Q_Casual_Hand_Gesture"),
"body_lean": PackedStringArray("Q_Slight_Body_Lean"),
"pose_preview": PackedStringArray("Q_Pose_Preview")
})
"""
    # 1. 任务书描述的那种模型：16 关节、无指骨、没有躯干链动作、没有读书姿势。
    passed &= case(
        "16 关节且无手指时失败",
        True, "手指",
        joints=[f"Q_Armature/Root/Bone{i}" for i in range(16)],
        channels=["Head"],
        fingers=False,
        textbook="extends Node\nfunc _install():\n\tpass\n",
    )
    # 2. 只有头骨参与「摇头」→ 退化成单骨旋转，必须失败。
    passed &= case(
        "摇头只有单骨时失败",
        True, "躯干链",
        joints=SPINE + FINGER_JOINTS,
        channels=["Head"],
        fingers=True,
        textbook=TEXTBOOK_FULL,
    )
    # 3. 生产动作层缺 talk / body_lean → 失败。
    passed &= case(
        "缺 talk 动作层时失败",
        True, "talk",
        joints=SPINE + FINGER_JOINTS,
        channels=["Chest", "Neck", "Head"],
        fingers=True,
        textbook=TEXTBOOK_FULL,
        layers=WRAPPER.replace('"talk": PackedStringArray', '"unused": PackedStringArray'),
    )
    # 4. 读书姿势缺手指蜷曲 → 失败。
    passed &= case(
        "读书缺手指蜷曲时失败",
        True, "手指蜷曲",
        joints=SPINE + FINGER_JOINTS,
        channels=["Chest", "Neck", "Head"],
        fingers=True,
        textbook=TEXTBOOK_FULL.replace("_curls", "something_else"),
    )
    passed &= case(
        "能力齐备时通过",
        False, "Q_MIGRATION_AUDIT=success",
        joints=SPINE + FINGER_JOINTS,
        channels=["Chest", "Neck", "Head"],
        fingers=True,
        textbook=TEXTBOOK_FULL,
        layers=full_layers,
        gesture_channels=["Chest", "Hand_R", "Thumb_01_R", "Index_01_R", "Middle_01_R",
                          "Ring_01_R", "Little_01_R"],
    )
    # 6. 真实仓库必须通过（否则这个审计脚本在真实数据上就过不了）。
    result = subprocess.run([sys.executable, str(TOOL), "--check"],
                            cwd=ROOT, capture_output=True, text=True, check=False)
    if result.returncode != 0:
        print("FAIL 真实仓库没有通过审计")
        print((result.stdout + result.stderr).strip()[:900])
        passed = False
    else:
        print("ok 真实仓库通过审计")

    print("Q_MIGRATION_AUDIT_TEST=" + ("success" if passed else "failure"))
    return 0 if passed else 1


if __name__ == "__main__":
    sys.exit(main())
