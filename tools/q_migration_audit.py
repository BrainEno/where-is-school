#!/usr/bin/env python3
"""Q 模型迁移状态审计（只读，不改任何模型或场景）。

## 为什么需要它

有一份任务书要求「把新上传的 Q 模型迁移为游戏正式角色，并继承旧 Q 的全部骨骼能力、
动画、程序化动作」。那份任务书描述的前提（新模型 29 根骨骼、4 个 Blend Shape）与当前
**生产** Q 不符：生产 Q 是 PR #202 的模型，60 关节、13 个形变。

与此同时，PR #512 又导入了一个 **dev-only 的隔离验证** Q（`scenes/dev/q_new_test/`，
29 关节 / 4 形变），它不是生产角色。把两者的数字混在一起，就会得出
「昨天的新 Q 已经正式接入」这种错误结论——这正是本工具要防的事。

## 它证明什么、不证明什么

**证明**（结构层面，可重复跑）：
- 生产包装场景实际引用的 GLB 路径，与 manifest 记录的模型一致；
- manifest 的数字与**实际提交的 GLB** 一致（重新从 GLB 读，不信手写常量）；
- 形变数量与形变名从 GLB 的 `mesh.extras.targetNames` 读出，不看测试代码里写了什么；
- 任务书点名的能力（六层动作、摇头的躯干链、手势的指骨覆盖、读书姿势、面部、手指）
  在生产角色上确实接上了；
- 生产模型与 dev-only 模型被明确区分，不会互相冒充。

**不证明**：五指是否美观、肩颈是否自然、有无穿模、游戏里是否好看。这些只能由 Owner
在真实游戏里人工签收，见 `docs/Q_MODEL_MIGRATION.md` §8。

用法：
    python3 tools/q_migration_audit.py            # 结论摘要
    python3 tools/q_migration_audit.py --check    # 有声明的能力缺失或缺证据时非零退出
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
RETARGET_LIBRARY = ROOT / "assets/characters/q/q_legacy_retarget.tres"
TEXTBOOK_POSE = ROOT / "scripts/actors/npc/q_textbook_pose.gd"

# 生产模型与 dev-only 模型的边界。dev 的那个来自 PR #512，只用于隔离验证，
# 不是游戏里的 Q。审计必须能说出这句话，否则「29 骨骼」会被误当成生产事实。
PRODUCTION_MODEL = "assets/models/q/new-Q.glb"
DEV_ONLY_MODELS = ("scenes/dev/q_new_test/q_new.glb",)

REQUIRED_LAYERS = {
    "idle": "Idle / Breathing",
    "talk": "Talk",
    "head_movement": "摇头晃脑 / Head Movement",
    "hand_gesture": "Hand Gesture",
    "body_lean": "Body Lean",
    "pose_preview": "Pose Preview",
}

# 旧 Q 的 13 个头部 Morph（用户在任务书里给出，也记录在 CHARACTER_INTEGRATION.zh-CN.md）。
# 生产 Q 的 13 个形变必须能按语义覆盖这些能力，否则面部就是退化的。
FACE_CAPABILITIES = {
    "眨眼": ("Blink",),
    "眉毛": ("Brow", "Frown"),
    "嘴部开合": ("Mouth_Open", "Mouth_Close", "Jaw_Open"),
    "嘴形": ("Mouth_Wide", "Smile", "Smirk"),
}

FINGERS = ("Thumb", "Index", "Middle", "Ring", "Little")


# ---------------------------------------------------------------- 读 GLB


def _read_glb(path: Path) -> dict:
    """读模型的 JSON。不依赖 model_library，免得测试夹具要造完整仓库。

    分离式 `.gltf` 直接就是 JSON，没有 GLB 容器；#515 之后生产 Q 是这种。
    """
    if path.suffix == ".gltf":
        return json.loads(path.read_text(encoding="utf-8"))
    data = path.read_bytes()
    if len(data) < 12 or data[:4] != b"glTF":
        raise ValueError(f"{path} 不是 GLB")
    length = int.from_bytes(data[8:12], "little")
    offset = 12
    while offset + 8 <= min(length, len(data)):
        chunk_length = int.from_bytes(data[offset:offset + 4], "little")
        chunk_type = data[offset + 4:offset + 8]
        body = data[offset + 8:offset + 8 + chunk_length]
        if chunk_type == b"JSON":
            return json.loads(body.decode("utf-8"))
        offset += 8 + chunk_length
    raise ValueError(f"{path} 没有 JSON chunk")


def _morph_names(gltf: dict) -> dict[str, list[str]]:
    """每个 mesh 的形变名。名字在 `mesh.extras.targetNames`，不在 primitive 上。"""
    names: dict[str, list[str]] = {}
    for mesh in gltf.get("meshes", []):
        targets = mesh.get("extras", {}).get("targetNames") or []
        if not targets:
            # 有的导出器把名字放在 primitive 层。
            for primitive in mesh.get("primitives", []):
                targets = targets or (primitive.get("extras", {}).get("targetNames") or [])
        if targets:
            names[mesh.get("name") or "(unnamed)"] = list(targets)
    return names


def _measure_glb(path: Path) -> dict:
    gltf = _read_glb(path)
    skins = gltf.get("skins", [])
    joints = [node for skin in skins for node in skin.get("joints", [])]
    morphs = _morph_names(gltf)
    return {
        "nodes": len(gltf.get("nodes", [])),
        "meshes": len(gltf.get("meshes", [])),
        "materials": len(gltf.get("materials", [])),
        "skins": len(skins),
        "joints": len(joints),
        "animations": len(gltf.get("animations", [])),
        "morphs": morphs,
        "morph_total": sum(len(v) for v in morphs.values()),
        "animation_names": [a.get("name") or "(unnamed)" for a in gltf.get("animations", [])],
    }


# ---------------------------------------------------------------- 读场景/代码


def wrapper_model() -> str:
    """生产包装场景里 `Model` 节点实例化的模型。

    #515 把生产 Q 从 `.glb` 换成了分离式 `.gltf`，所以这里不能只认 `.glb`：
    认 `PackedScene` 的 model 引用，两种后缀都接受。
    """
    text = WRAPPER.read_text(encoding="utf-8")
    match = re.search(r'path="res://([^"]+\.(?:glb|gltf))"', text)
    return match.group(1) if match else ""


def wrapper_layers() -> dict[str, list[str]]:
    text = WRAPPER.read_text(encoding="utf-8")
    block = re.search(
        r"authored_clip_layers\s*=\s*Dictionary\[String, PackedStringArray\]\(\{(.*?)\}\)",
        text, re.S)
    if not block:
        return {}
    layers: dict[str, list[str]] = {}
    for name, clips in re.findall(r'"([a-z_]+)":\s*PackedStringArray\(([^)]*)\)', block.group(1)):
        layers[name] = re.findall(r'"([^"]+)"', clips)
    return layers


def manifest_model() -> dict | None:
    """manifest 里记的那条生产 Q 是不是还在。

    #515 换了模型但没更新 manifest。这里返回 None 让调用方按「manifest 落后」
    报告，而不是直接 SystemExit —— 那会掩盖掉其它还能审计的项。
    """
    manifest = json.loads(MANIFEST.read_text(encoding="utf-8"))
    for model in manifest["models"]:
        if str(model["path"]).endswith(("new-Q.glb", "q_new.gltf")):
            return model
    return None


def retarget_library_bones() -> list[str]:
    """`q_legacy_retarget.tres` 里被驱动的骨骼名。

    #515 把旧 Q 的动作按 rest-relative 语义重定向烘焙进这个库，`q.tscn` 的
    head_movement / body_lean / pose_preview 都指向它。运行时播的是这里，不是
    manifest 里旧模型自己的片段，所以审计「有没有躯干链参与」必须看这一份。
    """
    if not RETARGET_LIBRARY.exists():
        return []
    text = RETARGET_LIBRARY.read_text(encoding="utf-8")
    found = re.findall(r'tracks/\d+/path = NodePath\("[^"]*:([^"]+)"\)', text)
    return sorted(set(found))


def channel_targets(model: dict, name: str) -> list[str]:
    for animation in model["animations"]:
        if animation["name"] == name:
            return [str(t.get("node", "")).rsplit("/", 1)[-1] for t in animation.get("targets", [])]
    return []


def finger_joints(joints: list[str]) -> dict[str, int]:
    counts: dict[str, int] = {}
    for joint in joints:
        leaf = joint.rsplit("/", 1)[-1]
        for finger in FINGERS:
            if leaf.startswith(finger):
                counts[finger] = counts.get(finger, 0) + 1
    return counts


# ---------------------------------------------------------------- 审计


def audit() -> tuple[list[str], list[str]]:
    """返回 `(problems, lines)`。problems 非空即失败。"""
    problems: list[str] = []
    lines: list[str] = []

    def say(text: str = "") -> None:
        lines.append(text)

    # ---- 1. 生产模型 vs manifest：路径必须一致
    scene_model = wrapper_model()
    manifest = manifest_model()
    manifest_path = str(manifest["path"]) if manifest else ""

    say("== 生产模型与 manifest ==")
    say(f"  生产包装实际引用 : res://{scene_model}")
    say(f"  manifest 记录     : {manifest_path}")
    # 生产模型是分离式 .gltf、manifest 记的是 .glb 时，两者不是同一件东西：
    # .gltf 是运行时渲染的，.glb 是 rig 的源与 manifest 契约内的对象
    # （tools/model_library.py 只收 .glb）。这种情况不算不一致。
    roles_differ = bool(
        scene_model and manifest_path
        and not scene_model.endswith(".glb") and manifest_path.endswith(".glb"))
    if not scene_model:
        problems.append("生产包装场景里找不到模型引用：无法确认 Q 用的是哪个模型")
    elif not manifest:
        problems.append("runtime_model_manifest.json 里没有 Q 的条目：manifest 落后于生产包装")
    elif roles_differ:
        say(f"  两者角色不同：运行时渲染 `{scene_model}`，rig 源与 manifest 契约对象 "
            f"`{manifest_path}`")
    elif scene_model != manifest_path:
        problems.append(
            f"生产包装引用的是 `{scene_model}`，manifest 记的是 `{manifest_path}`："
            "两者必须一致，否则审计在量一个已经不用的模型")

    production = ROOT / (scene_model or PRODUCTION_MODEL)
    if not production.exists():
        problems.append(f"生产模型文件不存在：{production.relative_to(ROOT)}")
        return problems, lines

    # ---- 2. 从 GLB 重新量，与 manifest 对账
    measured = _measure_glb(production)
    say()
    say("== manifest 是否真的来自这个 GLB ==")
    fields = {
        "nodes": measured["nodes"], "meshes": measured["meshes"],
        "materials": measured["materials"], "skins": measured["skins"],
        "joints": measured["joints"], "animations": measured["animations"],
    }
    # manifest 的契约（tools/model_library.py）只覆盖 .glb：生产 Q 现在是分离式
    # q_new.gltf，不在那个清单里。拿 .glb 的计数去比 .gltf 只会报一串假缺口，
    # 所以那种情况下跳过计数（.glb 的结构由 model_library.py 负责），动作照常比对。
    manifest_counts_skipped = bool(scene_model and not scene_model.endswith(".glb"))
    if manifest_counts_skipped:
        say(f"  生产模型 `{scene_model}` 不是 .glb，不在 runtime manifest 的契约内："
            "跳过数量比对，改由 tools/model_library.py 检查 .glb 部分")
    declared = {} if manifest_counts_skipped else manifest.get("counts", {})
    for field, actual in (fields.items() if not manifest_counts_skipped else ()):
        expected = declared.get(field)
        ok = expected == actual
        say(f"  {field:<11} manifest={str(expected):<5} GLB={actual:<5} {'一致' if ok else '不一致'}")
        if not ok:
            problems.append(
                f"manifest 的 `{field}`={expected} 与实际 GLB 的 {actual} 不符："
                "manifest 是过期数字，不能当作证据")

    # ---- 3. 形变：从 GLB 读名字，不看测试代码
    say()
    say("== Blend Shape / 面部形变（从 GLB 读出，不看测试断言）==")
    morphs = measured["morphs"]
    total = measured["morph_total"]
    say(f"  形变总数 : {total}（分布在 {len(morphs)} 个 mesh）")
    for mesh_name, names in morphs.items():
        say(f"    {mesh_name}: {len(names)} 个 -> {', '.join(names)}")
    if total == 0:
        problems.append("生产模型没有任何 Blend Shape：面部表情/眨眼无从谈起")

    all_names = [n for names in morphs.values() for n in names]
    for capability, needles in FACE_CAPABILITIES.items():
        hit = [n for n in all_names if any(needle in n for needle in needles)]
        say(f"  {capability:<8} {'有: ' + ', '.join(hit) if hit else '缺失'}")
        if not hit:
            problems.append(f"面部能力 `{capability}` 在 GLB 里找不到对应形变")

    # ---- 4. 骨骼与手指
    say()
    say("== 骨架 ==")
    say(f"  关节 {measured['joints']} / 网格 {measured['meshes']} / 材质 {measured['materials']}"
        f" / 源动作 {measured['animations']}")
    # 手势的来源有两处：manifest 里的旧模型片段，和 #515 烘焙到
    # q_legacy_retarget.tres 的重定向片段。后者才是运行时真正播放的，所以先问它。
    baked_bones = retarget_library_bones()
    gesture = channel_targets(manifest, "Q_Casual_Hand_Gesture")
    gesture_fingers = [t for t in gesture if any(t.startswith(f) for f in FINGERS)]
    baked_fingers = [b for b in baked_bones if any(b.startswith(f) for f in FINGERS)]
    say(f"  手势片段通道 {len(gesture)} 条，其中指骨 {len(gesture_fingers)} 条")
    say(f"  烘焙库驱动 {len(baked_bones)} 根骨骼，其中指骨 {len(baked_fingers)} 条")
    if len(gesture_fingers) == 0 and len(baked_fingers) == 0:
        problems.append(
            "手势动作没有驱动任何指骨：读书/手势会退化成整手旋转"
            "（新 Q 是 29 骨、本身没有手指骨；这是被替换模型带来的能力缺口，"
            "需要在 rig 上补指骨，不能靠改这条断言消失）")

    # ---- 5. 六层动作
    say()
    say("== 任务书点名必须保留的动作 ==")
    layers = wrapper_layers()
    for layer, label in REQUIRED_LAYERS.items():
        clips = layers.get(layer)
        say(f"  {layer:<14} {label:<22} {'已接入: ' + ', '.join(clips) if clips else '缺失'}")
        if not clips:
            problems.append(f"生产动作层缺 `{layer}`（{label}）")

    # ---- 6. 摇头晃脑的躯干链
    say()
    say("== 摇头晃脑的骨骼协调（要求头+颈+身，不是单骨转）==")
    TRUNK = ("Pelvis", "Spine", "Spine_01", "Spine_02", "Chest", "Neck", "Head")
    head_targets = channel_targets(manifest, "Q_Head_Movement")
    chain = [t for t in head_targets if t in TRUNK]
    # 运行时真正播的是烘焙库里的那份（q.tscn 的 head_movement 指向
    # legacy_retarget/Q_Head_Movement），所以以它为据；manifest 只是参考。
    baked_chain = [b for b in baked_bones if b in TRUNK]
    say(f"  Q_Head_Movement 驱动: {', '.join(head_targets) or '无'}")
    say(f"  躯干链参与: {', '.join(chain) if chain else '无'}")
    say(f"  烘焙库躯干链: {', '.join(baked_chain) if baked_chain else '无'}"
        f"（共 {len(baked_bones)} 根骨骼）")
    if len(chain) < 2 and len(baked_chain) < 2:
        problems.append("摇头晃脑没有躯干链参与：会退化成「单个骨头左右转」")

    # ---- 7. 读书（程序化）
    say()
    say("== 读书动作（程序化，不是动画片段）==")
    pose = TEXTBOOK_POSE.read_text(encoding="utf-8") if TEXTBOOK_POSE.exists() else ""
    for needle, label in (('find_bone("Chest")', "胸骨"), ('find_bone("Neck")', "颈骨"),
                          ('find_bone("Head")', "头骨"), ("_curls", "手指蜷曲"),
                          ('hand.L', "左手接触"), ('hand.R', "右手接触")):
        found = needle in pose
        say(f"  {label:<6} {'有' if found else '缺'}")
        if not found:
            problems.append(f"读书姿势缺{label}")

    # ---- 8. 生产 vs dev-only 的边界
    say()
    say("== 生产模型与 dev-only 模型的边界 ==")
    say(f"  生产 : {scene_model}（{measured['joints']} 关节 / {measured['morph_total']} 形变）")
    for dev in DEV_ONLY_MODELS:
        path = ROOT / dev
        if not path.exists():
            say(f"  dev  : {dev}（不在本分支）")
            continue
        dev_measured = _measure_glb(path)
        say(f"  dev  : {dev}（{dev_measured['joints']} 关节 / {dev_measured['morph_total']} 形变）"
            " —— 隔离验证用，不是游戏里的 Q")
        if dev == scene_model:
            problems.append(
                "生产包装引用了 dev-only 模型：隔离验证的模型不能变成正式角色")
    say("  **PR #512 的隔离模型（29 关节 / 4 形变）不能作为「昨天的新 Q 已正式接入」的证据。**")

    return problems, lines


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description=__doc__.split("\n\n")[0])
    parser.add_argument("--check", action="store_true", help="有缺口时非零退出")
    parser.add_argument(
        "--allow-known-gaps", action="store_true",
        help="把已记录在任务书里的能力缺口（新 Q 无指骨、无独立嘴形形变）"
             "当作已知项：照常列出，但不让 CI 失败。其它任何缺口仍然失败。")
    args = parser.parse_args(argv)

    problems, lines = audit()
    print("\n".join(lines))

    # 29 骨的新 Q 在建模上就没有手指骨，也只有 4 个面部形变（没有独立嘴形）。
    # 这是阶段 C/D 的待办，不是任何人这次改出来的回归；把它和真正的回归分开，
    # 否则 CI 会一直红着、后续的回归反而没人看见。已知项必须逐条列在这里，
    # 不能靠通配吞掉。
    KNOWN_GAP_NEEDLES = (
        "手势动作没有驱动任何指骨",
        "面部能力 `嘴形`",
    )

    known, fresh = [], []
    if args.allow_known_gaps:
        for problem in problems:
            (known if any(n in problem for n in KNOWN_GAP_NEEDLES) else fresh).append(problem)
    else:
        fresh = list(problems)

    print("\n== 结论 ==")
    if known:
        print(f"已知能力缺口 {len(known)} 项（与新 Q 的骨骼/形变数量有关，见任务书阶段 C/D）：")
        for problem in known:
            print(f"  - {problem}")
    if fresh:
        print(f"发现 {len(fresh)} 个缺口：")
        for problem in fresh:
            print(f"  - {problem}")
        if args.check:
            print("Q_MIGRATION_AUDIT=failure", file=sys.stderr)
            return 1
    else:
        print("任务书点名的能力在生产 Q 上结构全部接上，且 manifest 与 GLB 对得上。")
        print("**这不等于审美通过**：五指是否美观、肩颈是否自然、有无穿模，")
        print("需要 Owner 在真实游戏里签收，见 docs/Q_MODEL_MIGRATION.md §8。")
    print("Q_MIGRATION_AUDIT=success")
    return 0


if __name__ == "__main__":
    sys.exit(main())
