# 人物渲染 — 皮肤、眼睛、头发、服装

> **状态：** 现行
> **最后核对：** 2026-12-08
> **负责人：** 渲染工程 Agent
> **取代者：** 无

这份文档只讲人物。它回答两个问题：**每个人物效果是怎么实现的**，以及**它离真东西还差多远**。

人物是任务书里标注「最重要之一」的部分，也是本框架里唯一**不能**靠屏幕空间做完的部分：皮肤的次表面散射、虹膜的深度、发丝的各向异性都是表面属性，必须进材质。

## 所有权：谁决定人物长什么样

改动人物的东西一共有三样，它们的分工不能混：

| 系统 | 文件 | 决定什么 | 本框架动它吗 |
|---|---|---|---|
| `CharacterLook`（资源） | `assets/characters/*/\*_look.tres` | 每个表面用哪份材质、脸的静止表情、眨眼 | **不动** |
| `CharacterLookApplier` | `scripts/actors/character_look_applier.gd` | 在运行时把 look 装到网格上；PAINTED/PIGMENT/ORIGINAL 三种 Treatment；唯一写 blend shape 的地方 | **不动** |
| `CharacterMaterialSystem` | `scripts/rendering/character_material_system.gd` | 在 look 之后，对**已装上的材质**做副本、写渲染参数 | 这是本框架的部分 |

因此，「人物变好看了吗」这个问题永远不会以「模型换了」来回答。模型、骨骼、UV、贴图、blend shape 全部保持原样。

## 接入方式：一个 `#ifdef` 钩子

`assets/shaders/characters/character_paint.gdshaderinc` 是现有 52 个 shader 里人物绘制的核心。改动只有 3 处，每处都用宏包住：

```glsl
// 1. 引入附加实现（只在变体里）
#ifdef CHARACTER_RENDER_EXTRA
#include "res://assets/shaders/characters/character_material_extra.gdshaderinc"
#endif

// 2. 在 ALBEDO 之前，给表面颜色一次改写机会
#ifdef CHARACTER_RENDER_EXTRA
    colour = character_extra_surface(colour, paint_position);
#endif

// 3. 在 light() 的漫反射项之后，加一层包裹光/轮廓光
#ifdef CHARACTER_RENDER_EXTRA
    DIFFUSE_LIGHT += character_extra_light(ndl, attenuation, light_colour, NORMAL, VIEW, LIGHT) / PI;
#endif
```

`character_material_extra.gdshader` 定义 `#define CHARACTER_RENDER_EXTRA` 后包含同一份 `character_paint.gdshaderinc`。**没有定义该宏时，编译产物与改动前逐字节等价**，所以默认角色（`character_paint.gdshader`）的画面不变。这一条由 `tests/rendering_framework_test.gd` 的 `_check_shaders` 静态断言。

`CharacterMaterialSystem` 把表面材质 `duplicate()` 一份、换成变体 shader、写参数，再放回同一表面；回退时恢复原引用（只在该表面仍是本系统的副本时）。见 `docs/rendering/RENDERING_ARCHITECTURE.zh-CN.md` 的决定四。

## 部位判定

材质名（GLB 里的小写名）先精确匹配、再按关键词分组：

| 部位 | 关键词（节选） | 为什么这样分 |
|---|---|---|
| 0 皮肤 | `skin`, `face`, `brow`, `lip`, `teeth`, `mouth` | 脸的部件很多，它们共享散射特征 |
| 1 头发 | `hair`, `swept`, `crest`, `bristle` | 主角的 96 束尖刺发型在 GLB 里是多个材质 |
| 2 虹膜 | `iris`, `pupil`, `glint`, `cornea` | 角膜高光与虹膜深度分开控制 |
| 3 眼白 | `sclera`, `eye_offwhite` | 眼白是「假人感」最容易出现的地方 |
| 4 服装 | `shirt`, `trouser`, `jacket`, `cardigan`, `shoe`…… | 未知材质落到这一类（影响最小） |

**先精确后模糊**的理由：`MouthInner` 含 `mouth`（皮肤），但 `Eye_Glint` 同时含 `eye` 与 `glint`——如果先模糊匹配，它会被分到眼白。`tests/rendering_scene_test.gd` 用真实材质名逐条断言这个顺序。

## 皮肤：散射近似（不是 SSS）

引擎的 `StandardMaterial3D` 有 SSS 选项，但人物用的是 `ShaderMaterial`，而且本项目要兼容 `gl_compatibility`。因此这里给的是**包裹光照近似**：

```glsl
// character_material_extra.gdshaderinc（逐字，见 character_extra_light）
float half_lambert = clamp((ndl + 1.0) * 0.5, 0.0, 1.0);
float wrapped = clamp((ndl + scatter_wrap) / (1.0 + scatter_wrap), 0.0, 1.0);
// 「渗出来」的部分 = 半兰伯特比包裹兰伯特多出来的那一段，也就是明暗交界往阴影里的一圈。
float bleed = clamp((half_lambert - wrapped) * 2.0, 0.0, 1.0);
extra += skin_scatter_tint * bleed * skin_scatter * 0.35 * attenuation * light_colour;
```

注意它加的是 `bleed` 而不是整片 `wrapped`：整片包裹会让背光侧整体变亮（像开了环境光），
只有多出来的那一圈才像**光透进皮肤薄处**。这是这个近似里唯一「不像偷懒」的细节。

- `skin_scatter`（0..1）：散射强度，来自 Profile 的 `RenderCharacterSettings`。
- `scatter_wrap`（0..1）：包裹宽度，越大明暗交界越软。
- `skin_scatter_tint`：散射颜色，来自 `CharacterMaterialPreset`（`skin_default.tres` 给的是偏红的 `(0.86, 0.42, 0.36)`）。

**它是什么**：让明暗交界线偏红、让背光侧的皮肤不死黑，这是真实皮肤的**主要视觉特征之一**。
**它不是什么**：不是次表面散射。没有厚度、没有折射、没有多层皮肤、没有耳廓透光。**在验收报告里必须标为「近似」**，不能写成「实现了 SSS」。

代价：多一次 `mix`/`pow`，在 4 个角色 × 若干表面上的开销可以忽略；但**未测量**。

## 眼睛

眼睛是四个 shader 项的组合，全部由 `RenderCharacterSettings` 的强度与 `eye_default.tres` 的基线相乘：

| 项 | 实现 | 想解决什么 |
|---|---|---|
| 虹膜深度（`eye_iris_depth`） | 用**对象空间半径** `length(object_position.xz)` 做解析的径向渐变，把虹膜外缘压暗 | 平面贴图的虹膜看起来像贴纸；压暗外缘给一层「凹进去」的错觉。用解析图形而不是贴图，是因为模型没有 UV 时也不会失效 |
| 角膜高光（`eye_cornea`） | `pow(max(dot(normal, normalize(light_dir + view)), 0.0), 96.0)`——沿真实光源方向的锐利高光 | 眼睛必须有清晰的高光点，否则读作「死」；且高光必须随灯移动 |
| 湿润（`eye_wetness`） | 提亮并加一点冷白偏置 `mix(colour, colour * 1.08 + vec3(0.02), wetness * 0.35)` | 干眼白是塑料；湿润是眼白与皮肤的分界 |
| 反射（由光源驱动） | 高光项含 `light_dir` 与 `view`，因此随相机与灯的位置变化 | 塑料感的最大来源是「高光固定在贴图上、不随视角动」 |

**诚实标注**：没有折射、没有真实角膜厚度、没有虹膜视差。`eye_cornea` 是加法高光，不是 BRDF。

## 头发

| 项 | 实现 | 限制 |
|---|---|---|
| 各向异性（`hair_anisotropy`） | 半程向量与一个**固定的对象空间发流方向** `CHARACTER_HAIR_FLOW = (1, 0.25, 0)` 做点积，用切向分量 `1 - along²` 的幂做高光带 | 人物 GLB **没有切线数据**，所以这不是 Kajiya-Kay，更不是 Marschner：只是一个沿「头发大致生长方向」展宽的高光带 |
| 高光带（`hair_sheen`） | 与各向异性叠加的宽高光 | — |
| 轮廓光（`hair_rim`） | 背光侧的边缘项，颜色来自 `hair_rim_color` | 会让逆光时头发「发光」，这是有意的表现主义用法（见 Dreamlike） |
| 层次（`hair_depth`） | 对象空间里的一条低频正弦带 `sin(y * 41 + x * 9)`，幅度只有 ±10% | 不是发束深度图；它给的是「一束束之间有一点明暗差」的错觉，不给真实遮挡 |

**保留现有发型轮廓**：所有项只改明暗，不改几何、不改 alpha、不改顶点。主角的 96 束尖刺、Q 的齐肩、N 的短发轮廓都不变。

## 服装

四类预设，全部按部位共享（`CharacterMaterialPreset`），**不是每人一套 shader**：

| 预设 | 用于 | 参数 |
|---|---|---|
| `cloth_default` | 衬衫、针织、长裤、裙子 | 粗糙度高、无高光、对比 0.2 |
| `cloth_leather_shoe` | 鞋、皮带、书包带 | 粗糙度低、允许一点高光 |
| `skin_default` / `hair_default` / `eye_default` / `sclera_default` | 其余部位 | 见各自的 `.tres` |

预设给「这个部位是什么材质」，Profile 的 `RenderCharacterSettings` 给「这一刻有多强」。这样同一个角色在五个 Profile 下不会变成五个模型，只是同一件衬衫在不同光下。

## 已知限制与未做的事

1. **散射是近似**，不是 SSS。
2. **各向异性是切线近似**，没有发丝几何。
3. **没有次表面厚度图**：耳廓、鼻翼的透光没有单独处理。
4. **`CharacterLookApplier.apply_treatment()` 会覆盖本系统的材质**：它在运行时整表重装，之后需要再 `apply_to()`。框架不监听它（渲染层不该依赖人物内部流程）。这是**已知技术债**，写在 ADR 0008 的「代价」里。
5. **只覆盖 `ShaderMaterial`**：没有 look 的 GLB 原材质（`StandardMaterial3D`）会被跳过并记进报告。`teacher_n` 的 PIGMENT treatment 部分表面属于这一类。
6. **没有人眼 A/B 对照**：四个效果都能单独开关，但没有和「只改贴图」的路线做过对照实验，因此不能声称这是最好的人眼方案。
7. **视觉复核未完成**：没有经过作者在 Windows 上的确认，状态是 B（已实现未充分验证）而不是 A。

## 怎么自己看

```bash
# 展台 A 区：主角/Q/N 的全身、面部、眼睛、头发、服装，每项「原始/框架开启」两帧
xvfb-run -a --server-args="-screen 0 1600x900x24" \
  godot --path . --resolution 1600x900 --rendering-driver opengl3 \
  --script res://tests/capture_rendering_showcase.gd -- --group=cast
```

或在编辑器里打开 `scenes/dev/rendering_showcase/rendering_showcase.tscn`，F6 运行，用 `RenderingDebugTools` 的 `set_module_enabled("characters", false)` 逐项对比。
