# 表现主义渲染框架 — 使用说明

> **状态：** 现行
> **最后核对：** 2026-12-08
> **负责人：** 渲染工程 Agent
> **取代者：** 无

这份文档回答一个问题：**我要让某个房间或某段剧情变成某种画面，该改哪个文件、调哪个字段？**

框架的设计理由在 [RENDERING_ARCHITECTURE.zh-CN.md](RENDERING_ARCHITECTURE.zh-CN.md)，决策记录在 [ADR 0008](../adr/0008-expressionist-rendering-framework.md)，验收状态在 [RENDERING_ACCEPTANCE.zh-CN.md](RENDERING_ACCEPTANCE.zh-CN.md)。

## 一分钟上手

`main.tscn` 里已经有一个 `RenderingManager` 节点（`scene_root_path = ".."`）。它**默认什么都不做**：没有被要求时，画面与加入框架之前逐像素相同。

框架**没有 autoload**：管理器是 `main.tscn` 里的一个场景节点。取它：

```gdscript
@onready var _render: RenderingManager = %RenderingManager

func _ready() -> void:
    # 让整个游戏进入「不稳定的记忆」，1.2 秒过渡，可被下一次切换打断。
    _render.switch_to(&"unstable_memory", 1.2)
```

`switch_to()` 先查管理器上的 `available_profiles`，再查 `assets/rendering/profiles/<id>.tres`；两种方式都不需要加载代码。已经有资源对象时可以直接用 `apply_profile(profile)`（立即）或 `bridge().request_profile(profile, 秒数)`（过渡）。

开发场景（`scenes/dev/**`）可以自己 `add_child(RenderingManager.new())` 并手动 `bind_scene()`，不需要改 `main.tscn`。

## 五个 Profile

| id | 中文名 | 意图（一句话） | 组合的模块 | 只在 Forward+ 兑现 |
|---|---|---|---|---|
| `normal_reality` | 正常现实 | 其它四种状态的反面参照：干净的色调映射、近乎不可见的纸颗粒 | post, lighting, artistic | — |
| `unstable_memory` | 不稳定的记忆 | 颜色被抽走、阴影偏冷、空间缓慢漂移、皮肤透出记忆里的血色 | post, artistic, atmosphere, characters | — |
| `distorted_reality` | 扭曲的现实 | 印刷套色错位、边缘墨线、明暗被拉开，像反复复印的练习册 | post, artistic, lighting | SSAO |
| `psychological_pressure` | 心理压迫 | 静止且逼近：暗角收紧、环境光被压到只剩轮廓、角膜高光变锐 | post, artistic, lighting, characters | SSAO |
| `dreamlike_reality` | 梦境现实 | 空气有厚度、光有形状、人物在雾里亮一点 | post, artistic, atmosphere, characters | 体积雾 |

文件在 `assets/rendering/profiles/*.tres`。每个都是一份 `RenderingProfile` 资源，在检查器里直接改，不需要改代码。

**切换回「没有 Profile」**用 `bridge().restore(0.8)` 或 `manager.restore_baseline()`——不要切到 `normal_reality`。`normal_reality` 是一个有内容的 Profile（它写色调映射与曝光），而基线是「场景自己原本的样子」。

## 三个画质档位

`assets/rendering/quality/*.tres`（`RenderingQualityTier`）。它们不改变 Profile 的意图，只削减兑现方式：

| 档位 | 渲染缩放 | 阴影图集 | 投影本地灯 | 辉光层 | 体积雾 | SSAO | 景深 | 合成变体 |
|---|---|---|---|---|---|---|---|---|
| `high_quality` | 1.0 | 4096 | 12 | 7 | 是 | 是 | 是 | full |
| `balanced` | 0.9 | 2048 | 4 | 3 | 是 | 是 | 否 | full |
| `performance` | 0.8 | 1024 | 2 | 1 | 否 | 否 | 否 | lite |

`performance` 仍然保留调色、墨色、颗粒、暗角、流动——这四项决定「这是同一幅画」。色差、屏幕边缘、套色抖动、体积雾、SSAO、景深、GI 被关掉。

切换：`manager.apply_quality(tier)`。档位是**运行时**的削减，Profile 资源本身不被修改。

## 逐字段说明

五个模块各自的字段都在 `scripts/rendering/settings/`，每个字段上面的注释说明了「改动它会看见什么」。这里只列最容易调错的：

### `post`（`RenderPostSettings`）

| 字段 | 范围 | 注意 |
|---|---|---|
| `tonemap_mode` | `Environment.TONE_MAPPER_*` | 离散量，过渡过半时切换；不同房间原本不一致，Profile 会统一它 |
| `tonemap_exposure` | 0–4 | 与 `exposure` 相乘的关系见控制器；两个都调会双倍生效 |
| `saturation` / `contrast` | 0–2 / 0.5–2 | 在合成 shader 里是 sRGB 域的近似，不是线性运算 |
| `shadow_tint` / `highlight_tint` | Color | 分离色调；`split_balance` 决定分界 |
| `ssao_*` | — | 只在 Forward+ 兑现；其它渲染方法会被 `enforce_capabilities()` 关掉并记 notes |

### `artistic`（`RenderArtisticSettings`）—— 表现主义层

| 字段 | 范围 | 看见的效果 |
|---|---|---|
| `ink` | 0–1 | 阴影被收进墨色；`ink_color` 是墨的颜色 |
| `edge` / `edge_threshold` | 0–1 | 屏幕边缘墨线（深度差 + 亮度差），`edge_threshold` 越高线越少 |
| `flow_strength` | 0–0.05 | 空间流动的位移，以屏幕高度为单位；0.004 是「走动时才察觉」 |
| `grain` / `grain_scale` | 0–1 / 40–2000 | 纸颗粒；`grain_scale` 越大颗粒越细 |
| `vignette` / `vignette_start` | 0–1 | 暗角强度与起始半径 |
| `chroma` | 0–0.03 | 色差；超过 0.03 会破坏 UI 可读性，测试会拒绝 |
| `misregistration` | 0–0.01 | 套色错位（红/蓝版位移），`distorted_reality` 用它 |
| `instability` | 0–1 | 不稳定的频率扰动，梦境/记忆用它 |

**`performance` 档会关掉的是：**`chroma`、`edge`、`misregistration`。**保留的是：**`ink`、`grain`、`vignette`、`flow_strength`。

### `lighting`（`RenderLightingSettings`）

写的是**相对**倍率，不是绝对值：`ambient_energy_scale = 0.45` 表示「把房间原本的环境光强度乘 0.45」。这样同一个 Profile 在不同房间都能保持「压暗」的意图，而不是把某个房间的 0.7 写成 0.31。

`light_hidden_lamps` 会打开场景里 `visible = false` 的灯（教室的 3 盏 Omni 就是这种）——这是审计报告里发现的问题：它们从未被点亮过。

### `atmosphere`（`RenderAtmosphereSettings`）

`density_scale` 是相对房间原雾密度的倍率；`volumetric_*` 只在 Forward+ 兑现。

### `characters`（`RenderCharacterSettings`）

人物是**唯一**需要额外预设的模块。`CharacterMaterialSystem` 按材质名把表面分到 5 个部位（皮肤/头发/虹膜/眼白/服装），每个部位用一份 `CharacterMaterialPreset`（`assets/rendering/materials/*.tres`）给「这个部位是什么材质」，Profile 的 `RenderCharacterSettings` 给「这一刻有多强」。

```gdscript
manager.set_character_presets({
    0: load("res://assets/rendering/materials/skin_default.tres"),
    1: load("res://assets/rendering/materials/hair_default.tres"),
    2: load("res://assets/rendering/materials/eye_default.tres"),
    3: load("res://assets/rendering/materials/sclera_default.tres"),
    4: load("res://assets/rendering/materials/cloth_default.tres"),
})
```

没注入预设时，强度仍然生效，但颜色用中性值——人物会变「平」而不是变「错」。这是有意的降级。

## 叙事接口

`NarrativeRenderBridge`（`manager.bridge()`）是剧情层唯一需要认识的对象。它不认识 `GameState`、不认识对话、不认识任务。

```gdscript
var bridge := _render.bridge()

# 平滑过渡：可配时长、可中断、连续切换不叠加。按 id 的捷径是 switch_to()。
bridge.request_profile(load("res://assets/rendering/profiles/psychological_pressure.tres"), 2.5)

# 脉冲：一次事件级的瞬时扰动，自动回落，不改变 Profile。
bridge.pulse(0.8)          # 强度 0–1
bridge.pulse(0.8, 3.0)     # 持续 3 秒后归零

# 恢复：回到场景原样，同样可配时长。
bridge.restore(1.0)

# 查询：当前在哪个 Profile、是否正在过渡、进度。
bridge.describe()  # {"target": &"...", "from": &"...", "transitioning": true, "progress": 0.42, ...}
```

约定：

1. **不叠加**：一次新的 `request_profile` 会从**当前画面**（`current_profile_copy()`）出发，而不是从上一个过渡的终点重来。
2. **终点精确**：过渡结束时 `apply_profile(_to)` 精确落位，不留插值误差；脉冲归零时精确设 0，不留「几乎为 0」的颗粒。
3. **中断不丢**：中断时的起点是 `current_profile_copy()`，因此连切三次也只会看见三段连续的画面，不会跳。
4. **叙事层不持有时长逻辑**：时长是参数，状态机在 bridge 里面。

从 `GameState.story_flag_changed` 接过来的先例见 `scripts/rendering/narrative_render_bridge.gd` 的头注释——那里写的是「为什么通知放这里，而不是让渲染器监听剧情」。

## 调试

`RenderingDebugTools`（`scripts/rendering/rendering_debug_tools.gd`）是运行时的设备面板与开关集合，只由开发者工具创建，不进玩家构建：

```gdscript
var tools := RenderingDebugTools.new()
add_child(tools)
tools.attach(_render)        # 绑定管理器，开始采集
tools.toggle_overlay(true)   # 屏幕左上角的性能/状态叠层
tools.cycle_profile()        # 依次切五个 Profile（Showcase 用它）
tools.set_module_enabled("artistic", false)  # 只关一个模块，其余照常
tools.toggle_comparison()    # A/B：set_comparison(a, b) 之后在两份 Profile 之间翻
tools.dump_state()           # 打印 describe()，用于贴进报告
```

**`set_module_enabled()` 的语义**：它不改 Profile 资源，只把当前 Profile 复制一份、把该模块的
settings 置空后重新应用；控制器因此 `release()` 该模块写过的字段，其它模块不受影响。可用的模块名
是 `lighting`、`atmosphere`、`post`、`artistic`、`characters`，未知名字只记一条 warning 并返回
`false`。`is_module_enabled(name)` 用来读回当前状态——同一个模块重复关闭是幂等的。

编辑器侧：**项目设置 → 插件 → Expressionist Rendering** 打开后，底部面板出现「渲染配置」页，可以浏览五份 Profile、三个质量档、人物材质预设，以及**当前编辑器进程**能兑现哪些能力（能力页显示的是本机答案，玩家的手机可能不同）。面板**只读**：它不写任何资源，改数值请打开 `assets/rendering/profiles/*.tres`。页面在第一次显示时才搭，因此无头编辑器（CI 的导入步骤）里它什么都不加载。

## 边界与已知限制

1. **不改几何与动画**：框架不碰 GLB、骨骼、blend shape、UV、`.tres` 的引用。
2. **合成层是 canvas item**：调色是 sRGB 域近似，不是线性光运算。
3. **体积雾、SSAO、SSIL、SSR、SDFGI 只在 Forward+ 兑现**；`enforce_capabilities()` 会关掉并在 `describe()["support_notes"]` 里记录原因，不会静默失败。
4. **`CharacterLookApplier.apply_treatment()` 重装材质后，人物模块的覆盖会失效**，需要再次 `apply_to()`（见 ADR 0008 的「代价」）。
5. **性能数字尚未在真实设备上测量**：三档的取舍是成本估算，不是基准测试结论。测量计划在 [RENDERING_ACCEPTANCE.zh-CN.md](RENDERING_ACCEPTANCE.zh-CN.md)。
