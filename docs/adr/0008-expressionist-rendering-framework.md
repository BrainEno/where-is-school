# ADR 0008 — Expressionist Rendering Framework

- **Status:** Proposed（提案）— 框架代码、五份 Profile、三个质量档位、人物材质链与门禁已落地（见 `docs/rendering/RENDERING_ACCEPTANCE.zh-CN.md`）；真实运行截图与三档性能数字仍在 CI 侧取证，**未**获得所有者采纳决定。
- **Date:** 2026-12-08
- **Depends on:** ADR 0001（Godot 4.7.2 / Forward+）、ADR 0004（美术方向、空间逻辑与相机）、ADR 0006（绘画渲染原型）
- **Scope:** 全局画面（Environment 的五组字段）、灯光、大气、合成层、人物材质。不改变几何、骨骼、动画、`CharacterLook` 资源的所有权。

## 背景

`docs/rendering/RENDERING_AUDIT.zh-CN.md` 量化了框架之前的状态：31 个地点场景里 23 个各自内嵌 `WorldEnvironment`，共 228 条 Environment 字段但没有一套统一的调色；91 盏灯只有 23 盏投影，4 盏 `visible = false`（教室的 3 盏 Omni 全灭且没有脚本打开）；没有任何 SDFGI / VoxelGI / SSIL / SSR / 体积雾 / ReflectionProbe；57 个 shader 里 10 个是 `canvas_item`，没有一个统一的「表现主义层」。

结论是：**缺的不是效果，是所有权与配置。** 每个房间自己调色调映射，同一个 Profile 的意图无法在房间之间保持一致；后处理一旦加在 `WorldEnvironment` 上，叙事层就没有「临时扰动、结束后精确恢复」的手段。

ADR 0006 已经否定了「全屏油画滤镜」这条路线，并建议用世界空间材质、几何轮廓和可选的屏幕空间后处理做局部统一。本 ADR 把这个结论带到一个可复用的框架上：屏幕空间只做**作者明确要求的表现主义层**，而且它必须与场景材质解耦、可单独关闭、可逐字段恢复。

## 决定一 — 一个编排者，五个控制器，零 autoload

`RenderingManager`（`scripts/rendering/rendering_manager.gd`）是唯一的入口，它**不实现**任何效果：

| 模块 | 类 | 唯一写入的东西 |
|---|---|---|
| 环境 | `RenderingEnvironmentController` | `Environment` 的色调映射 / 辉光 / 遮蔽 / 反射 / 景深 |
| 光照 | `RenderingLightingController` | 灯的 `light_energy`、`shadow_enabled`、环境光 |
| 大气 | `RenderingAtmosphereController` | `fog_*`、`volumetric_fog_*` |
| 后处理 | `RenderingPostProcessController` | 一层 `CanvasLayer` + `ColorRect` 的合成材质、调色 |
| 人物 | `CharacterMaterialSystem` | 角色表面 `ShaderMaterial` 的**副本**参数 |

`RenderingManager` 挂在 `main.tscn` 里，作为普通节点，**不注册 autoload**。理由：

1. 它需要 `WorldEnvironment` 和相机作为绑定对象，而这两者在 `main.tscn` 里；autoload 会迫使它去 `get_tree()` 里找场景，把一个明确的父子关系换成字符串查找。
2. 仓库的 10 个 autoload 已经有测试守住启动顺序；新增一个「可能没绑定场景」的全局节点会让每次 `main.tscn` 之外的测试都要处理一个空管理器。
3. 开发场景（`scenes/dev/**`）不挂它时，行为必须与今天完全一致——这正是「默认不干预」的验证方式。

控制器之间的顺序是固定的：先能力降级（`RenderFrameworkSupport`），再档位削减（`RenderingQualityTier`），再写字段。反过来的话，档位削减记录里会混进「本来就不支持」的条目，调试时分不清是预算问题还是硬件问题。

## 决定二 — Profile 是组合，不是滤镜副本

`RenderingProfile` 是 `Resource`，包含 5 个子资源（`RenderLightingSettings`、`RenderAtmosphereSettings`、`RenderPostSettings`、`RenderArtisticSettings`、`RenderCharacterSettings`）。五个 Profile 共用同一批控制器和同一个合成 shader，**没有任何一份 shader 被复制成五份**。

插值在子资源内部完成（每个 settings 有自己的 `blend(a, b, weight)`）：连续量（曝光、雾密度、流动强度）逐帧平滑；离散量（色调映射算子、布尔开关）在过渡过半时切换。这使「连续切换、可中断、防叠加」成为插值本身的属性，而不是状态机里的一堆特例。

被否定的路线：把五个 Profile 做成五个 `Environment` 资源。那会让「单效果开关」变成「换整份 Environment」，恢复时无法区分「这次没写」和「写回了默认值」。

## 决定三 — 合成层走 canvas item，不走 CompositorEffect

合成层是一个 `CanvasLayer`（固定 `layer = -4`）+ 全屏 `ColorRect`，shader 用 `hint_screen_texture` 采样上一帧。

- **不采用 `CompositorEffect`**：它只在 Forward+ 存在，而项目要出 iOS（`mobile`）与 Android（`gl_compatibility`）。用它能换来更早的渲染阶段与更干净的历史缓冲，但会把整层表达锁死在桌面。
- 现有先例支持这个选择：`assets/shaders/injury/concussion_collage.gdshader` 已经在三条渲染路径上取过截图证据（`docs/screenshots/`），证明 canvas item 的全屏采样在 `gl_compatibility` 上也能工作。
- 代价必须写清楚：canvas item 在色彩空间上比 `CompositorEffect` 少一次线性空间的机会，**因此调色（lift/gamma/gain、分离色调、色温）放在合成 shader 的 sRGB 域里做，而不是假装它是线性光运算**——这在 `artistic_composite.gdshaderinc` 的头注释与 `RENDERING_USAGE` 里都标了「近似」。

`layer = -4` 的理由：要在 `OutlineOverlay`（0）、`GameUI`（1）、`PauseMenu`（20）之下，也要在叙事滤镜 `ConcussionView`（-2）与 `StenchHaze`/`SiteTrip`（-3）之下——后者是**剧情事件**，必须能盖在表现主义层之上；`-4` 是现有最低层再往下一格。

## 决定四 — 人物材质是「副本覆盖」，不是新 shader

`CharacterLookApplier` 是唯一决定角色用哪份材质的系统（`CharacterLook` 的 `PAINTED` / `PIGMENT` / `ORIGINAL` 三种 Treatment），也是唯一写 blend shape 的地方。渲染框架**不改它**。

`character_paint.gdshaderinc` 只加了 3 处 `#ifdef CHARACTER_RENDER_EXTRA` 钩子：未定义该宏时，编译产物与改动前字节等价，所有现有角色的画面不变。启用人物模块时，`CharacterMaterialSystem` 把表面的 `ShaderMaterial` **复制**一份、换成 `character_material_extra.gdshader` 变体、写参数，然后放回同一个表面。回退时把表面覆盖材质恢复为原来的引用——不是「看起来像」，是同一个对象。

好处：不改 GLB、不改 `*_look.tres`、不改骨骼/UV/贴图引用；任何一个 Profile 关掉人物模块，人物就是今天的样子。

代价：`CharacterLookApplier.apply_treatment()` 会在运行时整表重装材质，那之后本系统的覆盖会被覆盖掉。框架不监听它（否则渲染层会依赖人物内部流程），调用方需要再次 `apply_to()`。这条已列进已知限制与验收报告的技术债。

## 决定五 — 不做全局 `material_override`，不换模型

- `GeometryInstance3D.material_override` 会把所有表面压成一份材质，等于放弃每个角色已有的绘制；ADR 0006 已经否定这种「一刀切统一」。
- 不替换 GLB、不改骨骼、不删场景、不动动画引用（任务书第 11 条）。所有改动都是新增文件 + 一个 `#ifdef` 钩子 + `main.tscn` 上的一个节点。

## 后果

**好处**

- 一套 Profile 可以在任意房间切换，且切换后能逐字段回到原值（`rendering_switch_test.gd` 断言 9 个字段）。
- 单效果开关是真的：关掉 `post` 模块只还原后处理写过的字段，`atmosphere` 的雾不受影响（同一测试的 `_check_single_effect_toggle`）。
- 新房间只要有一个 `WorldEnvironment`，就自动获得全部五个 Profile，不需要美术逐房间调色。
- 三个档位是预算而不是「开关组合」：`performance` 保留调色、墨色、颗粒、暗角、流动，砍掉色差、边缘、套色、体积雾、SSAO、景深、GI。理由写在 lite shader 的头注释里。

**代价与风险**

- canvas item 合成层在 `gl_compatibility` 上要多一次全屏采样；性能数字**尚未在真实设备上测量**，报告里标「未测量」。
- 体积雾只在 Forward+ 兑现；Dreamlike 在移动端会少掉光柱，靠 `flow_*` 与 `fog_*` 保住意图。这是**降级而不是等价**，必须如实标注。
- 人物模块只覆盖 `ShaderMaterial`；未配置 look 的 GLB 原材质（`StandardMaterial3D`）会被跳过并记进报告。
- 五份 Profile 的数值是作者意图的第一版，**没有经过 Windows 视觉复核**；本 ADR 不声称它们已经定稿。

## 何时重新讨论

1. 所有者完成 Windows 视觉复核并决定是否采纳这五份 Profile 的意图与数值。
2. `RenderingServer` 的移动端渲染方法支持 `CompositorEffect`（届时可评估把合成层前移到渲染阶段，换取线性空间处理）。
3. 人物材质的所有权从 `CharacterLookApplier` 迁走（例如 look 系统自身支持运行时参数覆盖），届时副本覆盖可以退役。
4. 性能测量显示 canvas item 合成在某个目标设备上不可接受（届时评估半分辨率合成或按房间关闭）。
