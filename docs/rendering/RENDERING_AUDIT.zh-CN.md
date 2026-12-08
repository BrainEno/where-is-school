> **状态：** 现行
> **最后核对：** 2026-12-08
> **负责人：** 渲染工程 Agent
> **取代者：** 无（本文是本轮渲染框架工作的审计基线）

# Where Is School 渲染系统技术审计报告

本报告是「表现主义实时渲染框架」任务的**第一阶段交付物**，对应任务书第二部分。它只描述
审计时（基线提交 `1549221`）仓库里真实存在的状态：每一条结论都有可复核的源码位置或可重跑的
命令。凡是没有测量到的东西，本文明确写「未测量」，不估算、不推断。

审计方法：只读静态检查（`git grep`、脚本化解析 `.tscn`/`.gdshader`）、仓库既有文档
（ADR 0001/0004/0006、`docs/ART_BIBLE.md`、`docs/CHARACTER_ART.md`、`docs/ARCHITECTURE.md`）、
以及既有的 CI 证据流程（`.github/workflows/`）。**本次审计没有运行 Godot**：沙盒内没有引擎
二进制、没有显示服务器、没有 GPU，详见 §10「审计环境与可复核性」。

---

## 1. 现有渲染架构说明

### 1.1 引擎与渲染方法

| 项目 | 实际值 | 来源 |
|---|---|---|
| 引擎版本 | **Godot 4.7.2 Stable**，标准构建（非 .NET） | `.godot-version`；`project.godot` 文件头注释；ADR 0001 |
| 脚本语言 | GDScript（无 C#、无 GDExtension、无第三方渲染插件） | `project.godot`、`addons/` 只有一个第一方编辑器插件 |
| 桌面渲染方法 | `forward_plus` | `project.godot` `[rendering] renderer/rendering_method` |
| iOS 覆盖 | `mobile` | `renderer/rendering_method.ios="mobile"` |
| 移动端覆盖 | `gl_compatibility`（GLES3） | `renderer/rendering_method.mobile="gl_compatibility"` |
| 3D 缩放 | 移动端 `scaling_3d/scale.mobile=0.8` | `project.godot` |
| 默认清屏色 | `Color(0.106, 0.118, 0.118)` | `project.godot` |
| 设计分辨率 | 1600×900，可缩放 | `project.godot` `[display]` |

结论：项目是**单引擎版本 + 三渲染方法**（Forward+ / Mobile / Compatibility）。任何新框架
必须同时在这三条路径上编译通过；这是本任务的硬约束，不是可选优化。

### 1.2 场景级渲染配置的分布方式

渲染配置目前**分散写在 31 个场景文件里**，没有集中层：

- 31 个文件包含 `WorldEnvironment` 节点（`git grep -l 'type="WorldEnvironment"' -- scenes/`）：
  23 个是 `scenes/locations/*` 的出货场景，8 个是 `scenes/dev/*` 的实验场景。
  `scenes/locations/*` 下另有 8 个**子场景**没有 `Environment`（`imagined_lesson`、`teaching_block`、
  `dream_annex`、`laboratory_fittings`、`terminal_*`、`courtyard_view`、`roof_encounter`），它们
  依附宿主场景的环境。
- 每个场景自带一个内联 `[sub_resource type="Environment"]`，全部字段直接写在 `.tscn` 里。
- 23 个出货场景的 `Environment` 属性合计 228 条赋值（脚本化统计，见 `tools/rendering_audit.py`）。

各场景的 `Environment` 属性数差异很大，说明它们不是从一个模板派生的：

| 属性数 | 场景 | 特点 |
|---|---|---|
| 19 | `corridor.tscn` | 唯一同时使用**深度雾 + 高度雾**的场景（`fog_mode=1`、`fog_height=-4.8`、`fog_height_density=0.05`） |
| 13 | `street`、`front_yard`、`playground`、`north_grove`、`gym`、`container_yard`、`port`、`residential` | 室外：雾 + 色调调整 |
| 11 | `site_interior.tscn` | 全场唯一启用 `glow_*`（bloom）的场景 |
| 10 | `alley.tscn` | 曝光 0.76 + 饱和度/对比度 |
| 9 | `laboratory.tscn` | 唯一使用 `adjustment_brightness` 的场景 |
| 7 | `archive`、`plan_room`、`projection_room`、`restroom*`、`staff_office`、`vacant_office`、`principal_office`、`computer_room` | 只设定背景/环境光/色调映射/曝光 |
| 5 | `classroom.tscn` | **只设背景色、环境光颜色与能量**；无色调映射、无雾、无调整、无辉光 |

直接后果（不是推测，是字段缺失）：

- **没有统一入口**：改一次「整体曝光」或「雾的一致口径」需要编辑 23 个文件。
- **同类空间口径不一致**：`classroom` 与 `corridor` 都属教学楼层、同一美术方向，但前者没有
  tonemap（引擎默认 Linear）、后者是 Filmic + 曝光 0.58 + 雾；两者之间切换时画面跳变来自
  配置，而不是叙事。
- **同一参数写了两套语义**：`corridor` 的 `fog_height=-4.8` 与 `fog_depth_*` 同时生效，
  而其它室外场景只有 `fog_density`；不存在「雾的强度」这一共同量纲。

### 1.3 灯光与阴影

脚本化统计（`tools/rendering_audit.py --report`）：

| 场景 | 灯光组成 | 阴影 |
|---|---|---|
| `classroom.tscn` | 1×Directional + 3×Omni | 仅 Directional `shadow_enabled=true`；**3 盏 Omni 全部 `visible=false`** |
| `corridor.tscn` | 1×Directional | 仅 Directional |
| `laboratory.tscn` | 8×Omni | **没有任何投影**（`shadow_enabled` 未出现） |
| `teaching_block.tscn`（走廊子场景） | 24×Omni | **没有任何投影** |
| `dream_annex.tscn` | 7×Omni | **没有任何投影** |
| 室外 9 个场景 | 1×Directional | Directional 投影 |

要点：

1. **室内没有有效的人工光**。教室的 `FittingLight1`、`Fitting0/1`、`BackFill` 全是
   `visible = false`（`classroom.tscn:595-624`），仓库里**没有任何脚本**会把它们打开
   （`git grep -n "FittingLight1" -- scenes/ scripts/` 只能找到声明本身）。教室的实际照明 =
   一盏太阳 + 环境光。这是当前室内画面「平」的直接原因，而不是 shader 问题。
2. **楼梯/楼层空间的 24–31 盏 Omni 不投影**（`teaching_block.tscn`、`dream_annex.tscn`），
   地面与墙面只靠衰减分层，因此没有接触暗部。
3. `directional_shadow_max_distance` 只在教室（40 m）、`visual_experiments`（90 m）等处显式
   给出；其余场景用引擎默认值。没有按房间尺度配置阴影距离的机制。
4. 没有 `LightmapGI`、`VoxelGI`、`SDFGI`、`ReflectionProbe`、`SSIL`、`SSR`、`SSAO` 的任何实际
   使用：`git grep -l "sdfgi_enabled\|voxel_gi\|ssil_enabled\|ssr_enabled"` 命中 0 个出货
   场景；`ssao_enabled` 只出现在 `scenes/dev/folded_drum/preview.tscn`（开发预览）；
   `ReflectionProbe` 命中 0。
5. **没有遮挡剔除**（`occlusion_culling` / `OccluderInstance3D` 命中 0），31 个场景全部按视锥绘制。

### 1.4 材质与 Shader 库

`git ls-files '*.gdshader' '*.gdshaderinc'` = **57 个文件**（52 个 `.gdshader` + 5 个 `.gdshaderinc`），全部第一方，按用途分组：

| 目录 | 内容 | 与本次任务的关系 |
|---|---|---|
| `assets/shaders/characters/` | `character_paint.gdshader(+inc)`、`character_paint_two_sided`、`character_outline`、`character_shape.inc` | 人物着色核心：三阶色带 toon、无镜面、`specular_disabled`、对象空间/绑定空间颜料噪声 |
| `assets/shaders/painterly/` | 环境色场、反向外壳描边、角色 pigment 实验材质 | ADR 0006 的实验，未全局采用 |
| `assets/shaders/interaction/` | 轮廓描边、地面标记 | 交互可读性，不属于画面风格 |
| `assets/shaders/imagined/`、`school/`、`injury/`、`playground/` | 场景特异的叙事 shader（梦境人物、梦波、脑震荡拼贴、误印等） | 已有的「叙事驱动视觉」，但每个都是一次性资产 |
| 全屏后处理 | **0 个通用栈**：57 个 shader 中有 10 个 `canvas_item`，全部是**局部/叙事用途**（脑震荡拼贴、梦波、stench haze、site trip、描边、肖像淡入、终端壁纸、实验场景的画笔滤镜），没有可配置的通用后处理框架 | 没有统一的后处理框架 |

环境材质实际以 `StandardMaterial3D` 与顶点色/程序网格为主（`docs/ART_BIBLE.md` §「Procedural
geometry, vertex masks, and shader-authored surfaces」）；`environment_surface.gdshader` 只用于
`scenes/dev/painterly_lab`，未进入出货场景。

### 1.5 人物渲染

- 角色模型：`assets/models/protagonist/`（12 个 GLB 材质）、`assets/models/q/new-Q.glb`（12）、
  `assets/models/teacher-n/teacher-n.glb`（17）、`teacher_b`、`classmates/*`、`classroom_student`。
- 外观资源：`assets/characters/<id>/<id>_look.tres`（`CharacterLook`），由
  `CharacterLookApplier` 在运行时按材质名逐表面替换。
- 着色：`character_paint.gdshader` 三阶色带、阴影色为「画的颜色」、斑块噪声、可选笔触，
  `render_mode specular_disabled`。
- 线稿：`character_outline.gdshader` 作为 `next_pass` 反向外壳。
- **没有**：皮肤次表面散射（无 `subsurf_scatter_*`）、眼睛专用湿润高光、头发各向异性高光、
  服装织物高光。眼睛/头发目前与皮肤使用**同一套**色带着色，只是颜色不同。

这是本任务第五部分要补的东西，但也说明：**不能靠替换材质破坏现有美术**，现有 look 资源是按
owner 锁定的发型与脸型调好的。

### 1.6 相机与后处理

| 项目 | 现状 | 位置 |
|---|---|---|
| 相机 | `CameraRig` 跟随 + `Camera3D`（fov 60、far 120），2.5D 固定构图 | `scenes/main/main.tscn`、`scripts/world/camera_rig.gd` |
| 交互取景 | `CameraShot` 资源（`assets/camera/shots/*.tres`） | `scripts/world/camera_shot.gd` |
| 相机属性 | 仅 `scenes/dev/animation_retarget_test` 使用 `CameraAttributesPractical` | — |
| 景深 / 运动模糊 | 未使用 | — |
| 全屏滤镜 | 6 个 `CanvasLayer` 型世界滤镜，各自独立：`ConcussionView`（-2）、`StenchHaze`（-3）、`SiteTrip`（-3）、`ImaginedLesson/Wave`、`YardImpactMisprint`、`TerminalSession` | `scenes/main/main.tscn`、`scenes/locations/*` |
| UI 层 | `GameUI`、`PauseMenu`（layer 20） | `scenes/ui/*` |

这些滤镜的共同点是：**都直接读 `hint_screen_texture`、都在自己的 `CanvasLayer` 上、都没有统一的
强度/顺序/开关约定**。它们之间靠 `layer` 数字维持顺序，没有任何代码或测试断言这个顺序。

### 1.7 场景之间的渲染差异

- 同一个「房间」概念的 23 个场景里，色调映射有 3 种：未设置（Linear 默认）、`2`（Filmic）、
  `4`（AgX，只在 `scenes/dev/folded_drum/preview.tscn`）。
- 曝光取值从 `0.58`（走廊）到 `0.95`（site_interior），跨度接近 2 档。
- 雾：11 个场景开雾，参数组合各不相同（`fog_density` 0.045–0.64；只有走廊用了深度+高度雾）。
- 辉光：只有 `site_interior` 开。

结论：**不存在「项目级渲染基线」**。每换一个房间，观众看到的是另一位作者的一次性决定。

---

## 2. 现有资源组织情况

| 类别 | 组织方式 | 数量 | 评价 |
|---|---|---|---|
| 场景 | `scenes/locations/<id>/<id>.tscn`，每个自带 `LocationRoot` 脚本与 `WorldEnvironment` | 23 出货 + 8 实验 | 结构清楚、命名稳定；渲染配置因此天然分散 |
| 角色模型 | `assets/models/<character>/*.glb`，GLB 自带平面材质与骨骼 | 主角 82 节点/64 网格 | 保持 GLB 原样，运行时靠 look 覆盖 |
| 角色外观 | `assets/characters/<id>/<id>_look.tres` + `textures/` | 4 套 look（主角、Q、N、教室学生） | 材质按名字索引，可复用 |
| 环境贴图 | 大多数环境没有贴图，走程序几何 + 顶点色；教室道具的贴图在 `assets/textures/` | — | 贴图不是主要表现手段 |
| Shader | 按用途分目录（见 §1.4） | 57 | 目录清楚，但缺少「框架层」目录 |
| 相机取景 | `assets/camera/shots/*.tres` | 20+ | 可直接复用于 Showcase 的构图 |
| 截图证据 | `docs/screenshots/**`（283 张，已提交） | 283 | 有成熟的截图与对比文化，可直接沿用 |
| 文档 | `docs/*.md` + `docs/adr/*` + 集中索引 `docs/README.md` | 80+ | 索引由 `tools/check_docs_index.py` 强制，新增文档必须登记 |

**没有任何**「渲染配置资源」目录。本框架需要新建 `assets/rendering/`，且必须与现有
`assets/shaders/`、`assets/characters/` 的职责分开。

---

## 3. 当前主要视觉问题

按影响面排序，全部有源码依据：

1. **室内照明缺失**（严重）。教室三盏吸顶灯与补光灯永久 `visible=false`，无人打开；讲台区
   只有太阳直射 + 环境光，学生的桌面与墙面上半部没有明暗落差。走廊只有一盏平行光穿过窗洞。
2. **接触阴影缺失**。24–31 盏 Omni 的楼层空间不投影；没有任何 SSAO/接触阴影替代方案在出货
   路径上。物件与地面之间没有暗部，物体像贴在背景上。
3. **色调映射与曝光口径不统一**。同学楼层的教室（Linear）与走廊（Filmic 0.58）相邻，跨门时
   画面在一帧内跳变；这不是叙事，是配置残留。
4. **雾的语义不统一**。只有走廊用高度雾；室外场景只有密度。不存在「空气感」的统一量纲，
   无法按叙事强度调「同一场雾」。
5. **人物与环境的着色语言割裂**。环境是 toon/flat 色块，人物是三阶 painter 着色，中间没有
   「画面统一层」：没有统一调色、没有统一 bloom、没有统一暗角。同一画面里三套颜色逻辑共存。
6. **缺少艺术化层**。现有的艺术化表现全部是**场景特异的局部滤镜**（脑震荡、梦波、误印），
   叙事一结束就消失；没有可复用的「记忆不稳定性 / 心理压迫 / 梦境」表达手段。
7. **没有 A/B 与量化手段**。除 `painterly_lab` 有 `TIME_PROCESS` 采样外，没有统一的
   「开/关框架」对比开关，也没有把渲染改动与像素差异、帧时间绑定起来的自动化证据。
8. **人物近景的分级粗糙**。眼睛与皮肤共用色带着色器；没有湿润感、虹膜层次的专用表达；
   头发没有各向异性或合理的替代高光，只有平面色块 + 轮廓线。

## 4. 当前主要技术债务

| 债务 | 说明 | 影响 |
|---|---|---|
| 渲染配置不可组合 | 23 份 `Environment` 各自为政，没有「配置继承/覆盖」概念 | 新增一种风格 = 复制 23 个文件；叙事驱动的情绪变化无法统一实现 |
| 后处理没有栈 | 6 个世界滤镜各自读屏、各自定义 layer，无顺序契约、无强度契约 | 新增滤镜就有叠层/顺序回归风险；无法做「整体调色」 |
| 灯光没有分组契约 | 灯光只按类型存在，没有「关键光/补光/氛围光」标记 | 质量档位无法只调补光；profile 无法只压环境光 |
| 没有能力探测 | 代码里没有任何地方查询当前渲染方法/支持特性 | 移动端与 Forward+ 走同一份配置，效果回退靠人工发现 |
| 人物着色参数硬编码在 look 里 | look 是美术资源，被运行时替换材质 | 想按叙事整体提亮人物，只能改 look（破坏美术资产） |
| 没有渲染回归测试 | 147 个测试入口中，与渲染相关的只有 `painterly_rendering_test`（实验场景）与若干像素级测试（`interaction_outline_occlusion_test`） | 任何渲染改动都没有「现有场景仍可加载/材质仍存在」的守卫 |
| 没有性能基线 | 仓库没有提交过帧时间基线（ADR 0006 的表格全部是「Not measured」） | 无法回答「这次改动是否变慢」 |

---

## 5. 适合本项目的技术路线

### 5.1 判定

**采用「组合式配置层 + 单次全屏艺术化合成 + 人物材质变体」路线，不重写渲染管线。**

理由（与 ADR 0001/0006 一致）：

- 项目已经在 Forward+ / Mobile / Compatibility 三条路径上出图，`hint_screen_texture` 与
  `CanvasLayer` 全屏 pass 在三条路径都可用（`docs/ARCHITECTURE.md` §5j 与
  `concussion_collage.gdshader` 已证明）。这是**唯一一条不需要 `CompositorEffect`
  （仅 Forward+）就能覆盖全部目标平台的全屏方案**。
- `CompositorEffect` 只在 Forward+ 可用，移动端与 GLES3 直接不可用；引入它会把框架锁死在桌面。
  结论：**不使用 CompositorEffect**，本轮把它记为「不采用（平台不兼容）」。
- 人物不能在屏幕空间处理，因为 UI/轮廓/世界滤镜在人物上方；人物必须走材质层。已有
  `CharacterLookApplier` 是唯一合法的写入者，因此人物模块以「材质变体 + 参数覆盖」接入，
  由它自己的 API 完成，不新增第二套写入者。

### 5.2 采用的 Godot 原生能力（明确标注）

| 能力 | 采用方式 | 平台 |
|---|---|---|
| `Environment`（fog / glow / tonemap / adjustment / SSAO / SSIL / SSR / SDFGI / volumetric fog） | **作为可选项**，由 profile 显式开启，并做能力探测 | SSAO/SSIL/SSR/SDFGI/体积雾仅 Forward+ |
| `DirectionalLight3D` 阴影、`RenderingServer` 阴影图集尺寸 | 质量档位控制 | 全部 |
| `CameraAttributesPractical` 景深 | 可选，Forward+ | Forward+ |
| `CanvasLayer` + `hint_screen_texture` | 艺术化合成层 | 全部 |
| 既有 `character_paint` 着色器 | 以 `#define` 钩子扩展 | 全部 |

### 5.3 自行实现的部分（明确标注）

| 能力 | 实现方式 | 是否物理正确 |
|---|---|---|
| 调色（lift/gamma/gain、色温、分离色调） | 全屏 shader，自行实现 | 是（数学定义清晰） |
| 暗角、胶片颗粒、色差 | 全屏 shader | 近似（颗粒为解析噪声，不是物理胶片模型） |
| 受控空间扰动（记忆不稳定/梦境流动） | 全屏 shader 的坐标场扰动 | 艺术化，非物理 |
| 屏幕空间边缘强调 | 亮度 Sobel | 艺术化，**不是几何轮廓** |
| 皮肤「次表面近似」 | 色带内 wrap 光照 + 阴影色偏移，**不是** SSS | 否，明确标注为近似 |
| 头发「各向异性高光近似」 | 基于半程向量的带状高光 + 轮廓光 | 近似，非 Kajiya-Kay |
| 眼睛湿润感 | 角膜高光带 + 虹膜径向暗化 | 近似 |
| 叙事过渡与状态恢复 | `RenderingManager` 的 profile 插值 | — |

### 5.4 不采用的方案及原因

| 方案 | 原因 |
|---|---|
| `CompositorEffect` | 仅 Forward+，与三个目标渲染方法冲突 |
| 全局 `material_override` 重写着色 | 会一次性改变所有环境材质，破坏 23 个场景已批准的画面；无法逐场景回退 |
| 用 SDFGI 替代全部 GI | SDFGI 仅 Forward+，且当前场景为程序几何 + 平面色块，SDFGI 的收益未经验证；ADR 0006 已否定「全屏滤镜解决一切」的路线 |
| 新建 autoload | `docs/ARCHITECTURE.md` §3 限定 autoload 数量；渲染管理器作为 `main.tscn` 的普通节点即可被场景、测试与 Showcase 直接实例化 |
| 复制一套人物 shader | 会与 `character_paint.gdshader` 分叉；改用 `#define` 钩子 + 变体 shader，复用同一个 include |

---

## 6. 预计修改的文件与系统

### 6.1 新增（框架本体，随游戏导出）

```
scripts/rendering/rendering_profile.gd            配置资源（含五个子设置资源）
scripts/rendering/rendering_quality.gd            质量档位资源
scripts/rendering/settings/render_lighting_settings.gd
scripts/rendering/settings/render_atmosphere_settings.gd
scripts/rendering/settings/render_post_settings.gd
scripts/rendering/settings/render_artistic_settings.gd
scripts/rendering/settings/render_character_settings.gd
scripts/rendering/rendering_manager.gd            编排、过渡、质量、能力探测
scripts/rendering/rendering_environment_controller.gd
scripts/rendering/rendering_lighting_controller.gd
scripts/rendering/rendering_atmosphere_controller.gd
scripts/rendering/rendering_post_process_controller.gd
scripts/rendering/rendering_artistic_layer.gd
scripts/rendering/character_material_system.gd
scripts/rendering/character_material_preset.gd
scripts/rendering/artistic_shader_library.gd
scripts/rendering/narrative_render_bridge.gd
scripts/rendering/render_framework_support.gd     能力探测与渲染方法查询
assets/shaders/rendering/*.gdshader(.inc)         艺术化合成层与人物材质变体
assets/rendering/profiles/*.tres                  五个 Rendering Profile
assets/rendering/quality/*.tres                   三个质量档位
assets/rendering/materials/*.tres                 人物材质预设
scenes/dev/rendering_showcase/rendering_showcase.tscn   验收实验室
scripts/dev/rendering/*.gd                        Showcase 与调试工具（不导出）
tests/rendering_*_test.gd                         自动化测试
tests/capture_rendering_showcase.gd               截图证据脚本（Xvfb）
tools/rendering_audit.py                          可重跑的静态审计报告
.github/workflows/rendering-showcase-capture.yml  截图与三渲染方法编译证据
docs/rendering/*.zh-CN.md                          审计、架构、验收文档
docs/adr/0008-expressionist-rendering-framework.md 技术决定记录
```

### 6.2 修改

| 文件 | 改动 | 影响面 |
|---|---|---|
| `assets/shaders/characters/character_paint.gdshaderinc` | 仅增加两处 `#ifdef CHARACTER_RENDER_EXTRA` 钩子；未定义宏时生成的代码与现在**逐字节等价** | 所有角色材质；默认零影响 |
| `scenes/main/main.tscn` | 追加一个 `RenderingManager` 节点，不指定 profile（不改变任何现有画面） | 主场景；默认零影响 |
| `.github/workflows/godot-ci.yml` | 登记 4 个渲染测试的 `run_check` 行 | CI |
| `docs/README.md`、`docs/adr/README.md`、`docs/MODULE_INDEX.md` | 索引新文档与新 `class_name` | 文档契约 |

### 6.3 明确不修改

角色 `.glb`、骨骼、`*_look.tres`、`assets/camera/shots/*.tres`、任何 `scenes/locations/*`
场景文件、`project.godot` 的渲染方法、既有 6 个世界滤镜的 shader 与脚本。

---

## 7. 可能影响的现有功能

| 功能 | 为何可能受影响 | 缓解措施 |
|---|---|---|
| 角色外观（owner 锁定的发型/脸型） | 人物材质系统会改写 `ShaderMaterial` 参数 | 只做 `duplicate()` 后的参数覆盖；不改 mesh、不改 look 资源、不动骨骼；默认 profile 参数全为 0（等价于现在） |
| 交互描边（`OutlineOverlay`） | 新的全屏合成层若层号更高会盖住描边 | 合成层固定 `layer = -4`，低于既有全部世界滤镜（-3、-2、-1）与 UI（0、20） |
| 脑震荡/stench/site trip 等叙事滤镜 | 它们读的是 `hint_screen_texture`，会读到**已调色**的画面 | 这是有意的合成顺序；文档与测试断言层号关系，并验证滤镜仍在其上方绘制 |
| 场景切换 | 每个房间有自己的 `WorldEnvironment` | 控制器只绑定「当前活动」环境；切换时 `rebind()` 捕获新原值；`release()` 逐字段还原 |
| 性能（移动端 60fps 上限） | 全屏 pass + 人物变体 | 全屏 pass 在全模块为 0 时**隐藏节点**（零开销）；Performance 档关闭色差/边缘/颗粒；人物变体只在非中性 profile 下启用 |
| CI 时间 | 新增 4 个 headless 测试 + 1 个截图工作流 | 测试均为短时（< 90s 看门狗）；截图工作流按路径触发 |
| 导出内容 | 新资源会进入 pack | 框架本体随游戏（必要）；Showcase 与调试工具在 `scenes/dev/`、`scripts/dev/`，已被所有导出预设排除；`tools/verify_build.py` 会守卫 |

## 8. 迁移风险

| 风险 | 等级 | 处理 |
|---|---|---|
| 修改 `character_paint.gdshaderinc` 引入编译错误 → 所有角色消失 | 高 | 钩子只在 `#ifdef` 下生效；本地 `gdparse` 不能验证 GLSL，因此**必须**用元数据端点触发真实编译（截图/测试作业），未通过前不得视为完成 |
| 全屏层顺序错误 → UI 被调色 | 中 | 层号写死并测试断言 `layer < -3`；不参与 `world_filter` 组 |
| Profile 插值导致每帧重写 `Environment` → 着色器/管线重编译卡顿 | 中 | 只在数值真正变化时写入；全屏 uniform 批量写入；过渡期间只写变化的 uniform |
| 移动端 `gl_compatibility` 不支持某特性（SSAO/SSIL/SSR/景深/体积雾） | 高 | 能力探测 + profile 侧显式 `requires` 字段；关闭时在调试工具中打印原因 |
| 恢复原状不完整（`release()` 后画面与基线不同） | 高 | 捕获「逐字段原值」快照并做逐字段还原；测试比较 `Environment` 全字段 |
| 新增 `class_name` 未登记 → 文档检查失败 | 低 | 同 PR 更新 `docs/MODULE_INDEX.md`，CI 强制 |

## 9. 开发阶段规划

| 阶段 | 内容 | 完成判据 |
|---|---|---|
| P0 审计 | 本报告 + `tools/rendering_audit.py` | 任一第三方可重跑审计命令并得到相同数字 |
| P1 配置层 | `RenderingProfile` / `RenderingQuality` / 子设置资源 / 五个 profile / 三个档位 | 资源加载测试通过；profile 数值有中文说明 |
| P2 控制器 | 环境、光照、大气、后处理、艺术化层、人物材质、调试工具 | 管理器测试通过（开关、恢复、过渡、中断） |
| P3 艺术化 Shader | 合成栈 + 人物材质变体 + 钩子 | 三条渲染方法上编译无 `SHADER ERROR`（CI 截图作业证据） |
| P4 验收实验室 | `rendering_showcase.tscn` 五个实验区 + A/B + 质量对比 | Showcase 加载测试 + 截图证据 |
| P5 证据与文档 | 自动化测试、性能记录、验收报告、ADR | 最终报告按任务书第十五部分结构提交 |

---

## 10. 审计环境与可复核性

| 项目 | 值 |
|---|---|
| 审计日期 | 2026-12-08 |
| 审计基线提交 | `1549221`（`arena/6e47f9a3-where-is-school` 的父提交 `main`） |
| 审计工具 | `git`、`python3`（仓库脚本）、`gdtoolkit 4.5.0` 语法解析 |
| **Godot 引擎** | **审计时未运行**：沙盒无引擎二进制、无 X/GPU、无系统 GL/Vulkan 驱动，且网络只允许 `github.com` / npm / PyPI 元数据端点，无法取得引擎发布包 |
| 因此未测量的项 | 实际帧时间、GPU 时间、着色器编译结果、画面观感、Draw Call 实测值 |

**这意味着什么**：本报告全部结论是静态的、可复核的。凡需要引擎运行才能回答的问题（例如
「新的合成层在 Mobile 上是否正确」），在后续阶段一律标记为「未验证」，直到 CI 在真实引擎上
跑出结果。`tools/rendering_audit.py --report` 的输出是可复核的数字来源。

## 11. 复现审计的命令

```sh
python3 tools/rendering_audit.py --report     # 本报告 §1.2/§1.3/§1.4 的数字
python3 tools/rendering_audit.py --check      # 框架资源与 shader 的契约检查
git grep -l 'type="WorldEnvironment"' -- scenes/ | wc -l
git grep -l 'sdfgi_enabled\|voxel_gi\|ssil_enabled\|ssr_enabled' -- scenes/
git grep -n 'visible = false' -- scenes/locations/classroom/classroom.tscn
```
