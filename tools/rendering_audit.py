#!/usr/bin/env python3
"""Audit the rendering configuration the project actually ships (report, no engine).

`docs/rendering/RENDERING_AUDIT.zh-CN.md` quotes numbers; this tool is where they come
from, so a reader can re-run them instead of trusting a table. It reads `git ls-files`,
parses the `.tscn` text (no Godot, no display, no GPU) and prints:

* every shipped location scene's `Environment`: how many fields it sets and which;
* every shipped scene's lights, and which of them cast shadows;
* which renderer features (SDFGI, VoxelGI, SSIL, SSR, SSAO, volumetric fog, glow,
  lightmaps, reflection probes, occlusion culling) are used anywhere;
* the shader inventory by directory, and how many full-screen (canvas) shaders exist;
* the expressionist rendering framework's own assets, once they exist: profiles,
  quality tiers, material presets and the compositing shader.

Standard library only. `--check` additionally enforces the framework contracts that
must not drift silently (a shader hook that names a macro nobody defines, a profile
that points at a missing shader, and so on) and exits non-zero on a violation.

    python3 tools/rendering_audit.py --report
    python3 tools/rendering_audit.py --check
"""

from __future__ import annotations

import argparse
import re
import subprocess
import sys
from collections import Counter
from dataclasses import dataclass, field
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent

ENVIRONMENT = "sub_resource type=\"Environment\""
WORLD_ENVIRONMENT = "type=\"WorldEnvironment\""
LIGHT_TYPES = ("DirectionalLight3D", "OmniLight3D", "SpotLight3D")

#: Renderer features the audit looks for, with the `Environment` key that enables each.
FEATURES: dict[str, str] = {
    "SDFGI": "sdfgi_enabled",
    "VoxelGI": "voxel_gi",
    "SSIL": "ssil_enabled",
    "SSR": "ssr_enabled",
    "SSAO": "ssao_enabled",
    "体积雾": "volumetric_fog_enabled",
    "辉光": "glow_enabled",
    "景深": "dof_blur_far_enabled",
    "反射探针": "ReflectionProbe",
    "遮挡剔除": "OccluderInstance3D",
    "LightmapGI": "LightmapGI",
}

#: Keys of the framework's own contracts, checked by `--check`.
COMPOSITE_SHADER = "assets/shaders/rendering/artistic_composite.gdshader"
COMPOSITE_INC = "assets/shaders/rendering/artistic_composite.gdshaderinc"
PROFILE_DIR = "assets/rendering/profiles"
QUALITY_DIR = "assets/rendering/quality"
PRESET_DIR = "assets/rendering/materials"
CHARACTER_INC = "assets/shaders/characters/character_paint.gdshaderinc"
CHARACTER_EXTRA_INC = "assets/shaders/characters/character_material_extra.gdshaderinc"
CHARACTER_PRESET_SHADER = "assets/shaders/characters/character_material_extra.gdshader"
#: The five profiles the brief names, by file name. A missing one is a contract failure.
REQUIRED_PROFILES = (
    "normal_reality",
    "unstable_memory",
    "distorted_reality",
    "psychological_pressure",
    "dreamlike_reality",
)
REQUIRED_QUALITY = ("high_quality", "balanced", "performance")


@dataclass
class SceneReport:
    path: str
    environment_fields: list[str] = field(default_factory=list)
    lights: Counter = field(default_factory=Counter)
    shadow_casters: int = 0
    hidden_lights: int = 0
    features: list[str] = field(default_factory=list)


def tracked(*patterns: str) -> list[str]:
    out = subprocess.run(
        ["git", "ls-files", *patterns], cwd=ROOT, capture_output=True, text=True, check=True
    ).stdout
    return [line for line in out.splitlines() if line]


def read(relative: str) -> str:
    return (ROOT / relative).read_text(encoding="utf-8", errors="replace")


def audit_scene(relative: str) -> SceneReport:
    text = read(relative)
    report = SceneReport(relative)
    for match in re.finditer(r"\[sub_resource type=\"Environment\" id=\"[^\"]+\"\]\n(.*?)(?=\n\[)", text, re.S):
        for key in re.findall(r"^([a-z0-9_]+) =", match.group(1), re.M):
            report.environment_fields.append(key)
    for light in re.finditer(r"\[node name=\"([^\"]+)\" type=\"(Directional|Omni|Spot)Light3D\"", text):
        report.lights[light.group(2) + "Light3D"] += 1
    # A light's own `visible = false` line, before the next node header.
    for block in re.finditer(r"\[node name=\"[^\"]+\" type=\"(?:Directional|Omni|Spot)Light3D\"[^\]]*\]\n(.*?)(?=\n\[|\Z)", text, re.S):
        body = block.group(1)
        if re.search(r"^visible = false", body, re.M):
            report.hidden_lights += 1
        if re.search(r"^shadow_enabled = true", body, re.M):
            report.shadow_casters += 1
    for label, key in FEATURES.items():
        if key in text:
            report.features.append(label)
    return report


def report() -> int:
    print("=" * 78)
    print("Where Is School — 渲染配置静态审计（无引擎）")
    print("=" * 78)

    locations = sorted(tracked("scenes/locations/*/*.tscn"))
    scenes = [audit_scene(path) for path in locations]
    lit = [s for s in scenes if s.environment_fields or s.lights]

    print(f"\n[1] 出货场景：{len(locations)} 个 .tscn，其中 {len(lit)} 个带灯光或 Environment")
    print(f"    WorldEnvironment 节点：{len(tracked('scenes/**/*.tscn')) and sum(WORLD_ENVIRONMENT in read(p) for p in tracked('scenes/locations/*/*.tscn'))} 个出货场景")

    print("\n[2] 每个场景的 Environment 字段数（越多说明越是一次性配置）")
    for scene in sorted(scenes, key=lambda s: -len(s.environment_fields)):
        if not scene.environment_fields:
            continue
        name = Path(scene.path).stem
        print(f"    {name:24s} {len(scene.environment_fields):2d}  {','.join(scene.environment_fields)}")
    total = sum(len(s.environment_fields) for s in scenes)
    print(f"    合计 {total} 条字段赋值；有 Environment 的场景 {sum(1 for s in scenes if s.environment_fields)} 个")

    print("\n[3] 灯光与阴影")
    for scene in scenes:
        if not scene.lights:
            continue
        composition = "+".join(f"{count}×{kind}" for kind, count in sorted(scene.lights.items()))
        flag = ""
        if scene.hidden_lights:
            flag += f"  隐藏灯 {scene.hidden_lights}"
        if scene.shadow_casters == 0:
            flag += "  无投影"
        print(f"    {Path(scene.path).stem:24s} {composition:38s} 投影 {scene.shadow_casters}{flag}")
    print(f"    投射阴影的灯：{sum(s.shadow_casters for s in scenes)} / 灯光节点 {sum(sum(s.lights.values()) for s in scenes)}")
    print(f"    visible=false 的灯：{sum(s.hidden_lights for s in scenes)}")

    print("\n[4] 渲染特性使用情况（出货场景）")
    used: Counter = Counter()
    for scene in scenes:
        for feature in scene.features:
            used[feature] += 1
    for label in FEATURES:
        hits = used.get(label, 0)
        print(f"    {label:10s} {'使用于 %d 个场景' % hits if hits else '未使用'}")

    print("\n[5] Shader 清单")
    shaders = tracked("*.gdshader", "*.gdshaderinc")
    by_dir: Counter = Counter()
    for path in shaders:
        by_dir[str(Path(path).parent)] += 1
    for directory, count in sorted(by_dir.items()):
        print(f"    {directory:44s} {count}")
    print(f"    合计 {len(shaders)} 个 shader 文件")
    canvas = [p for p in shaders if "shader_type canvas_item" in read(p)]
    print(f"    其中 canvas_item（全屏/2D）：{len(canvas)} 个")
    for path in canvas:
        print(f"      {path}")

    print("\n[6] 表现主义渲染框架资产")
    for label, directory, suffix in (
        ("Rendering Profile", PROFILE_DIR, ".tres"),
        ("质量档位", QUALITY_DIR, ".tres"),
        ("人物材质预设", PRESET_DIR, ".tres"),
    ):
        files = sorted(tracked(f"{directory}/*{suffix}"))
        print(f"    {label:16s} {len(files)} 个 in {directory}")
        for path in files:
            print(f"      {Path(path).name}")
    for path in (COMPOSITE_SHADER, COMPOSITE_INC, CHARACTER_EXTRA_INC, CHARACTER_PRESET_SHADER):
        print(f"    {'存在' if (ROOT / path).exists() else '缺失'}  {path}")
    print()
    return 0


def check() -> int:
    problems: list[str] = []
    inc = ROOT / CHARACTER_INC
    if not inc.exists():
        problems.append(f"{CHARACTER_INC} 缺失：人物着色器本体不存在")
    else:
        text = read(CHARACTER_INC)
        hooks = re.findall(r"#ifdef\s+(CHARACTER_RENDER_EXTRA)", text)
        if not hooks:
            problems.append(
                f"{CHARACTER_INC} 没有 CHARACTER_RENDER_EXTRA 钩子：人物材质变体将无法接入"
            )
        defines = re.findall(
            r"#define\s+CHARACTER_RENDER_EXTRA",
            read(CHARACTER_PRESET_SHADER) if (ROOT / CHARACTER_PRESET_SHADER).exists() else "",
        )
        if hooks and not defines:
            problems.append(
                f"{CHARACTER_PRESET_SHADER} 没有定义 CHARACTER_RENDER_EXTRA：钩子永远不会生效"
            )
        if hooks and not (ROOT / CHARACTER_EXTRA_INC).exists():
            problems.append(f"{CHARACTER_EXTRA_INC} 缺失：钩子引用的实现文件不存在")
        elif hooks:
            extra = read(CHARACTER_EXTRA_INC)
            for function in re.findall(r"^\s*(?:vec3|float|void)\s+(character_extra_\w+)", extra, re.M):
                if f"character_extra_" in text and function not in text and function not in extra:
                    problems.append(f"{CHARACTER_EXTRA_INC}: {function} 未定义")
            if "vec3 character_extra_light(" not in extra:
                problems.append(f"{CHARACTER_EXTRA_INC} 缺少 vec3 character_extra_light(...)")
            if "vec3 character_extra_surface(" not in extra:
                problems.append(f"{CHARACTER_EXTRA_INC} 缺少 vec3 character_extra_surface(...)")

    if not (ROOT / COMPOSITE_SHADER).exists():
        problems.append(f"{COMPOSITE_SHADER} 缺失：艺术化合成层没有 shader")
    if not (ROOT / COMPOSITE_INC).exists():
        problems.append(f"{COMPOSITE_INC} 缺失：艺术化合成的实现文件不存在")
    else:
        inc_text = read(COMPOSITE_INC)
        for macro in ("ARTISTIC_GRADE", "ARTISTIC_FLOW", "ARTISTIC_GRAIN", "ARTISTIC_VIGNETTE", "ARTISTIC_CHROMA", "ARTISTIC_EDGE", "ARTISTIC_MISREGISTER"):
            if macro not in inc_text and macro not in read(COMPOSITE_SHADER):
                problems.append(f"艺术化合成缺少 {macro}：模块边界会退化成单个滤镜")

    profiles = {Path(p).stem for p in tracked(f"{PROFILE_DIR}/*.tres")}
    for required in REQUIRED_PROFILES:
        if required not in profiles:
            problems.append(f"{PROFILE_DIR}/{required}.tres 缺失：五个 Profile 少一个")
    quality = {Path(p).stem for p in tracked(f"{QUALITY_DIR}/*.tres")}
    for required in REQUIRED_QUALITY:
        if required not in quality:
            problems.append(f"{QUALITY_DIR}/{required}.tres 缺失：三个质量档位少一个")

    # Every profile must name a real shader and a real quality tier when it names any.
    for path in tracked(f"{PROFILE_DIR}/*.tres"):
        text = read(path)
        for referenced in re.findall(r"path=\"res://([^\"]+)\"", text):
            if not (ROOT / referenced).exists():
                problems.append(f"{path}: 引用的资源不存在 res://{referenced}")

    # `load_steps` must equal the number of resources the file declares plus one: Godot's
    # loader reads it as the step budget and aborts (not a warning) on a mismatch. Four
    # hand-written profiles had the wrong number and crashed the CI import pass.
    for path in tracked("assets/rendering/profiles/*.tres") + tracked("assets/rendering/quality/*.tres") + tracked("assets/rendering/materials/*.tres"):
        text = read(path)
        declared = re.search(r"load_steps=(\d+)", text)
        if declared is None:
            continue
        steps = (
            len(re.findall(r"^\[ext_resource", text, re.MULTILINE))
            + len(re.findall(r"^\[sub_resource", text, re.MULTILINE))
            + 1
        )
        if int(declared.group(1)) != steps:
            problems.append(f"{path}: load_steps={declared.group(1)} 但文件声明了 {steps} 个资源（Godot 会在导入时中止）")

    # A `;` comment is legal between resource sections but not inside one: Godot's resource
    # loader stops at the stray token and the whole import pass aborts. Six hand-written
    # material presets carried a note under `part = 0` and did exactly that.
    scene_like = (
        tracked("assets/rendering/profiles/*.tres")
        + tracked("assets/rendering/quality/*.tres")
        + tracked("assets/rendering/materials/*.tres")
        + tracked("scenes/dev/rendering_showcase/*")
    )
    for path in scene_like:
        if not path.endswith((".tres", ".tscn")):
            continue
        lines = read(path).splitlines()
        for index, line in enumerate(lines):
            if not line.lstrip().startswith(";"):
                continue
            previous = index - 1
            while previous >= 0 and not lines[previous].strip():
                previous -= 1
            before = lines[previous].strip() if previous >= 0 else ""
            if before and not before.startswith(("[", ";")):
                problems.append(f"{path}:{index + 1}: 注释写在资源体内（上一行是 {before[:30]}）：Godot 会中止导入")

    # A GDScript member may not share a name with an engine callback: `var _ready` next to
    # `func _ready()` parses under gdtoolkit and is a hard parse error in Godot, which turns
    # into every scene that instantiates the class failing to load. CI found that one; this
    # check is why it will not find the next one.
    for path in tracked("scripts/rendering/*.gd") + tracked("scripts/rendering/settings/*.gd"):
        text = read(path)
        callbacks = set(re.findall(r"^func\s+(_(?:ready|process|physics_process|input|unhandled_input|enter_tree|exit_tree|draw|notification))\s*\(", text, re.MULTILINE))
        for name in sorted(callbacks):
            if re.search(rf"^(?:@[a-z_]+\s+)?var\s+{re.escape(name)}\s*(?::|:=|=|$)", text, re.MULTILINE):
                problems.append(f"{path}: 同时声明了 var {name} 与 func {name}()：Godot 会报 parse error")

    if problems:
        print("RENDERING_AUDIT=failure")
        for problem in problems:
            print(f"  - {problem}")
        return 1
    print(
        "RENDERING_AUDIT=success: 五个 Profile、三个质量档位、人物材质钩子与艺术化合成"
        "实现文件齐全，引用可解析"
    )
    return 0


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    group = parser.add_mutually_exclusive_group(required=True)
    group.add_argument("--report", action="store_true", help="打印审计数字")
    group.add_argument("--check", action="store_true", help="检查框架资产契约")
    args = parser.parse_args()
    return report() if args.report else check()


if __name__ == "__main__":
    sys.exit(main())
