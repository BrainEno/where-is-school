#!/usr/bin/env python3
"""``tools/q_migration_audit.py`` 的双向测试。

审计工具最容易犯的错是「无论输入什么都输出成功」。这个测试用真实 GLB、真实的
manifest 结构和篡改过的变体，证明每一条断言都**真的会失败**，而不是恒真：

| 篡改 | 审计必须失败于 |
|---|---|
| manifest 的 `joints` 写成 29 | 「manifest 是过期数字」 |
| manifest 的 `meshes` 写错 | 同上 |
| 生产包装引用另一个 GLB | 「两者必须一致」 |
| 生产包装引用 dev-only 模型 | 「隔离验证的模型不能变成正式角色」 |
| GLB 里的形变被换成 0 个 | 「没有任何 Blend Shape」 |
| 形变名与面部能力对不上 | 「找不到对应形变」 |
| 手指通道被清空 | 「没有驱动任何指骨」 |
| 摇头只剩单骨 | 「没有躯干链参与」 |
| 缺 talk 层 | 「缺 talk」 |
| 读书缺手指蜷曲 | 「缺手指蜷曲」 |

最后两条正向用例证明它在真数据和完整数据上会变绿。

用法：
    python3 tests/q_migration_audit_test.py
"""

from __future__ import annotations

import importlib.util
import json
import shutil
import struct
import subprocess
import sys
import tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
TOOL = ROOT / "tools" / "q_migration_audit.py"
REAL_GLB = ROOT / "assets/models/q/new-Q.glb"
REAL_MANIFEST = ROOT / "art/character_rig_audit/runtime_model_manifest.json"
DEV_GLB = ROOT / "scenes/dev/q_new_test/q_new.glb"

SPINE = ["Q_Armature/Root/Chest", "Q_Armature/Root/Chest/Neck", "Q_Armature/Root/Chest/Neck/Head"]
FINGER_JOINTS = [f"Q_Armature/Hand_R/{f}_0{i}_R"
                 for f in ("Thumb", "Index", "Middle", "Ring", "Little") for i in (1, 2, 3)]

FULL_LAYERS = """[gd_scene load_steps=2 format=3]

[ext_resource type="PackedScene" path="res://%(model)s" id="1_model"]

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


def write_glb(path: Path, gltf: dict) -> None:
    """写一个只含 JSON chunk 的 GLB。审计只读 JSON，所以不需要 BIN。"""
    body = json.dumps(gltf).encode("utf-8")
    body += b" " * ((4 - len(body) % 4) % 4)
    header = b"glTF" + struct.pack("<II", 2, 12 + 8 + len(body))
    chunk = struct.pack("<I", len(body)) + b"JSON" + body
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_bytes(header + chunk)


def real_gltf() -> dict:
    """把真实生产 GLB 的 JSON 读出来当基准。"""
    data = REAL_GLB.read_bytes()
    length = int.from_bytes(data[8:12], "little")
    offset = 12
    while offset + 8 <= min(length, len(data)):
        chunk_length = int.from_bytes(data[offset:offset + 4], "little")
        if data[offset + 4:offset + 8] == b"JSON":
            return json.loads(data[offset + 8:offset + 8 + chunk_length].decode("utf-8"))
        offset += 8 + chunk_length
    raise SystemExit("真实 GLB 没有 JSON chunk")


def real_manifest_entry() -> dict:
    """真实 manifest 里 Q 的那一条，用来当夹具的起点。

    #515 之后生产模型是 `q_new.gltf`，不再是 `new-Q.glb`，所以这里两种后缀都认；
    夹具随后会把 path 改写成它自己造的那个 `new-Q.glb`。
    """
    manifest = json.loads(REAL_MANIFEST.read_text(encoding="utf-8"))
    for model in manifest["models"]:
        if str(model["path"]).endswith(("new-Q.glb", "q_new.gltf")):
            return model
    raise SystemExit("真实 manifest 里没有 Q 的条目")


def build(root: Path, *, gltf: dict | None = None, entry: dict | None = None,
          model_in_scene: str = "assets/models/q/new-Q.glb",
          textbook: str = TEXTBOOK_FULL, layers: str | None = None,
          with_dev: bool = False, retarget_library: str | None = None) -> None:
    """在 `root` 下造一个最小仓库：真实 GLB（可篡改）+ manifest（可篡改）+ 包装场景。"""
    def put(relative: str, text: str) -> None:
        target = root / relative
        target.parent.mkdir(parents=True, exist_ok=True)
        target.write_text(text, encoding="utf-8")

    write_glb(root / "assets/models/q/new-Q.glb", gltf if gltf is not None else real_gltf())
    entry = dict(entry if entry is not None else real_manifest_entry())
    entry["path"] = "assets/models/q/new-Q.glb"
    put("art/character_rig_audit/runtime_model_manifest.json",
        json.dumps({"schema": "x", "schema_version": 1, "models": [entry]}))
    put("scenes/environment/characters/q.tscn",
        layers if layers is not None else FULL_LAYERS % {"model": model_in_scene})
    put("scripts/actors/npc/q_textbook_pose.gd", textbook)

    # 烘焙库默认不存在：假仓库只测「来源里有没有躯干链」，不复制真库。
    # 想测「从烘焙库也能看出躯干链」的用例显式传 retarget_library。
    if retarget_library is not None:
        put("assets/characters/q/q_legacy_retarget.tres", retarget_library)
    if with_dev and DEV_GLB.exists():
        target = root / "scenes/dev/q_new_test/q_new.glb"
        target.parent.mkdir(parents=True, exist_ok=True)
        shutil.copyfile(DEV_GLB, target)


def run(root: Path, *args: str) -> tuple[int, str]:
    """在临时仓库里跑审计。通过覆盖模块常量把 ROOT 指过去。"""
    code = (
        "import sys, pathlib\n"
        f"sys.path.insert(0, {str(ROOT / 'tools')!r})\n"
        "import q_migration_audit as m\n"
        f"root = pathlib.Path({str(root)!r})\n"
        "m.ROOT = root\n"
        "m.MANIFEST = root / 'art/character_rig_audit/runtime_model_manifest.json'\n"
        "m.WRAPPER = root / 'scenes/environment/characters/q.tscn'\n"
        "m.TEXTBOOK_POSE = root / 'scripts/actors/npc/q_textbook_pose.gd'\n"
        "m.RETARGET_LIBRARY = root / 'assets/characters/q/q_legacy_retarget.tres'\n"
        f"sys.exit(m.main({list(args)!r}))\n"
    )
    result = subprocess.run([sys.executable, "-c", code], capture_output=True, text=True, check=False)
    return result.returncode, result.stdout + result.stderr


CASES: list[tuple[str, bool, str, dict]] = []


def case(name: str, should_fail: bool, expected: str, **kwargs) -> None:
    CASES.append((name, should_fail, expected, kwargs))


def define_cases() -> None:
    # ---- 负向：manifest 与 GLB 不一致
    stale = real_manifest_entry()
    stale["counts"] = dict(stale["counts"], joints=29)
    case("manifest 关节数写成 29 时失败", True, "过期数字", entry=stale)

    stale_mesh = real_manifest_entry()
    stale_mesh["counts"] = dict(stale_mesh["counts"], meshes=3)
    case("manifest 网格数写错时失败", True, "过期数字", entry=stale_mesh)

    # ---- 负向：生产包装引用错模型
    case("生产包装引用别的 GLB 时失败", True, "两者必须一致",
         model_in_scene="assets/models/q/other.glb")

    # ---- 负向：生产包装引用 dev-only 模型
    case("生产包装引用 dev-only 模型时失败", True, "隔离验证",
         model_in_scene="scenes/dev/q_new_test/q_new.glb", with_dev=True)

    # ---- 负向：形变被删光
    no_morph = real_gltf()
    for mesh in no_morph["meshes"]:
        mesh.get("extras", {}).pop("targetNames", None)
        for primitive in mesh.get("primitives", []):
            primitive.pop("targets", None)
    case("GLB 没有形变时失败", True, "没有任何 Blend Shape", gltf=no_morph)

    # ---- 负向：形变名与面部能力对不上（有 4 个形变但都不是脸）
    wrong = real_gltf()
    for mesh in wrong["meshes"]:
        if mesh.get("name") == "Q_Head":
            mesh.setdefault("extras", {})["targetNames"] = ["Smile_01", "Smile_02", "Smile_03", "Smile_04"]
    case("形变名对不上面部能力时失败", True, "找不到对应形变", gltf=wrong)

    # ---- 负向：手势不驱动指骨
    no_fingers = real_manifest_entry()
    for animation in no_fingers["animations"]:
        if animation["name"] == "Q_Casual_Hand_Gesture":
            animation["targets"] = [{"node": "Q_Armature/Chest", "path": "rotation"},
                                    {"node": "Q_Armature/Hand_R", "path": "rotation"}]
    case("手势不驱动指骨时失败", True, "没有驱动任何指骨", entry=no_fingers)

    # ---- 负向：摇头只剩单骨
    one_bone = real_manifest_entry()
    for animation in one_bone["animations"]:
        if animation["name"] == "Q_Head_Movement":
            animation["targets"] = [{"node": "Q_Armature/Head", "path": "rotation"}]
    case("摇头只剩单骨时失败", True, "没有躯干链参与", entry=one_bone)

    # ---- 负向：缺动作层
    case("缺 talk 动作层时失败", True, "缺 `talk`",
         layers=(FULL_LAYERS % {"model": "assets/models/q/new-Q.glb"})
         .replace('"talk": PackedStringArray("Q_Casual_Hand_Gesture", "Q_Idle_Breathing"),', ""))

    # ---- 负向：读书缺手指蜷曲
    case("读书缺手指蜷曲时失败", True, "缺手指蜷曲",
         textbook=TEXTBOOK_FULL.replace("_curls", "something_else"))

    # ---- 正向：一份自洽的"能力齐备"夹具（旧 60 骨 Q 的数据 + 完整六层场景）。
    # 不能拿当前 manifest 条目配旧场景：两者来自不同模型的快照，拼起来必然不自洽。
    # 这里显式造一条有指骨手势、有躯干链摇头的条目，证明审计在该绿的时候会绿。
    # counts 必须和夹具 GLB（真实的 60 骨 new-Q.glb）对得上，否则测的就成了
    # "manifest 过期"而不是"能力齐备"。
    gltf_for_complete = real_gltf()
    complete = real_manifest_entry()
    complete["counts"] = dict(
        complete.get("counts", {}),
        nodes=len(gltf_for_complete.get("nodes", [])),
        meshes=len(gltf_for_complete.get("meshes", [])),
        materials=len(gltf_for_complete.get("materials", [])),
        skins=len(gltf_for_complete.get("skins", [])),
        joints=len(gltf_for_complete.get("skins", [{}])[0].get("joints", [])),
        animations=len(gltf_for_complete.get("animations", [])),
    )
    complete["animations"] = [
        {"name": "Q_Casual_Hand_Gesture", "channels": 5,
         "targets": [{"node": "Root/Hand_L/Index_01_L", "path": "rotation"},
                     {"node": "Root/Hand_L/Middle_01_L", "path": "rotation"},
                     {"node": "Root/Hand_L/Ring_01_L", "path": "rotation"},
                     {"node": "Root/Hand_L/Thumb_01_L", "path": "rotation"},
                     {"node": "Root/Hand_R/Index_01_R", "path": "rotation"}]},
        {"name": "Q_Head_Movement", "channels": 3,
         "targets": [{"node": "Root/Pelvis/Spine/Chest", "path": "rotation"},
                     {"node": "Root/Pelvis/Spine/Chest/Neck", "path": "rotation"},
                     {"node": "Root/Pelvis/Spine/Chest/Neck/Head", "path": "rotation"}]},
    ]
    case("能力齐备时通过", False, "Q_MIGRATION_AUDIT=success",
         gltf=gltf_for_complete, entry=complete, args=["--check"])


def main() -> int:
    define_cases()
    passed = True
    for name, should_fail, expected, kwargs in CASES:
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            # `args` 是给审计命令行的，其余都是造仓库的参数。
            passed_args = dict(kwargs)
            cli_args = passed_args.pop("args", ("--check",))
            build(root, **passed_args)
            code, output = run(root, *cli_args)
            failed = code != 0
            if failed != should_fail:
                print(f"FAIL {name}: exit {code}, expected {'失败' if should_fail else '通过'}")
                print(output.strip()[-1200:])
                passed = False
                continue
            if expected and expected not in output:
                print(f"FAIL {name}: 输出里没有 {expected!r}")
                print(output.strip()[-1200:])
                passed = False
                continue
            print(f"ok {name}")

    # ---- 正向：真实仓库必须通过（同样的已知缺口豁免）
    result = subprocess.run([sys.executable, str(TOOL), "--check", "--allow-known-gaps"],
                            cwd=ROOT, capture_output=True, text=True, check=False)
    if result.returncode != 0:
        print("FAIL 真实仓库没有通过审计")
        print((result.stdout + result.stderr).strip()[-1200:])
        passed = False
    else:
        print("ok 真实仓库通过审计")

    # ---- 正向：真实仓库的形变是真从 GLB 读的，不是写死的 13
    gltf = real_gltf()
    head = [m for m in gltf["meshes"] if m.get("name") == "Q_Head"]
    names = head[0].get("extras", {}).get("targetNames") or [] if head else []
    if len(names) == 13 and "Eye_Blink_L" in names:
        print("ok 13 个形变名确实在 GLB 的 Q_Head.extras.targetNames 里")
    else:
        print(f"FAIL GLB 里的形变名不是预期的 13 个：{names}")
        passed = False

    print("Q_MIGRATION_AUDIT_TEST=" + ("success" if passed else "failure"))
    return 0 if passed else 1


if __name__ == "__main__":
    sys.exit(main())
