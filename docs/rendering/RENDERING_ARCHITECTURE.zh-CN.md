> **状态：** 现行
> **最后核对：** 2026-12-08
> **负责人：** 渲染工程 Agent
> **取代者：** 无（技术决定见 [ADR 0008](../adr/0008-expressionist-rendering-framework.md)）

# Where Is School 表现主义渲染框架 — 架构说明

本文回答一个问题：**画面是经由哪些东西被决定的，以及每一层为什么在那里。**
使用说明（剧情里怎么调、Showcase 怎么开）见 [RENDERING_USAGE.zh-CN.md](RENDERING_USAGE.zh-CN.md)；
验收状态与证据见 [RENDERING_ACCEPTANCE.zh-CN.md](RENDERING_ACCEPTANCE.zh-CN.md)。

---

## 1. 系统架构图

```
                       assets/rendering/profiles/*.tres        assets/rendering/quality/*.tres
                       ┌──────────────────────────┐            ┌───────────────────┐
                       │ RenderingProfile         │            │ RenderingQualityTier │
                       │  ├ RenderLightingSettings │            │  阴影图集 / 渲染缩放  │
                       │  ├ RenderAtmosphereSettings│ ─────────▶ │  辉光层 / SSAO / 体积雾│
                       │  ├ RenderPostSettings     │  削减       │  景深 / GI / 颗粒上限  │
                       │  ├ RenderArtisticSettings │            └───────────────────┘
                       │  └ RenderCharacterSettings│
                       └────────────┬─────────────┘
                                    │  blend() / enforce_capabilities()
                                    ▼
                          ┌───────────────────┐
 场景 ──────────────────▶ │  RenderingManager  │ ◀──── NarrativeRenderBridge ──── 剧情 / 对话 / 镜头
 (WorldEnvironment,      │  （编排，不实现）    │       request_profile(…, 秒)
  灯, 相机, 角色)         └─────────┬─────────┘       restore(…) / pulse(…)
                                    │ 按模块分发
      ┌──────────────┬──────────────┼───────────────┬──────────────────┐
      ▼              ▼              ▼               ▼                  ▼
 Environment     Lighting       Atmosphere      PostProcess        CharacterMaterial
 Controller      Controller     Controller      Controller         System
      │              │              │               │                  │
      ▼              ▼              ▼               ▼                  ▼
 Environment     Light3D        fog_* /          ArtisticComposite   角色表面的
 引擎后处理       energy/shadow  volumetric_fog   （CanvasLayer -4）   材质副本参数
 tonemap/glow    ambient_light                   + 调色 + 艺术化
 ssao/ssil/ssr
```

**读法**：箭头的方向是可依赖的方向。`RenderingManager` 认识五个控制器；五个控制器互不
认识（除了后处理控制器持有环境控制器，因为两者的字段集合互斥、需要共享同一个
`Environment`）。控制器只认识 Godot 的节点与资源，不认识剧情。剧情只认识 bridge。

## 2. 模块与文件

| 模块 | 文件 | 负责的字段 | 不负责 |
|---|---|---|---|
| 配置资源 | `scripts/rendering/rendering_profile.gd`、`scripts/rendering/settings/*.gd` | 描述画面 | 写入、IO、节点 |
| 画质 | `scripts/rendering/rendering_quality_tier.gd` | 预算削减 | 风格、颜色 |
| 能力 | `scripts/rendering/render_framework_support.gd` | 回答「能不能」 | 决定「要不要」 |
| 环境 | `scripts/rendering/rendering_environment_controller.gd` | `tonemap_*`、`glow_*`、`ssao_*`、`ssil_enabled`、`ssr_enabled`、相机景深 | 雾、灯光、颜色调整（`adjustment_*` 不写） |
| 光照 | `scripts/rendering/rendering_lighting_controller.gd` | `Light3D.light_energy/shadow_*`、`ambient_light_*` | 创建/删除灯、`Environment.fog_*` |
| 大气 | `scripts/rendering/rendering_atmosphere_controller.gd` | `fog_*`、`volumetric_fog_*` | 灯光、后处理 |
| 后处理 | `scripts/rendering/rendering_post_process_controller.gd` | 合成层节点、调色、艺术化 | `fog_*`（大气拥有）、`adjustment_*` |
| 艺术化层 | `scripts/rendering/rendering_artistic_layer.gd` + `assets/shaders/rendering/*` | 一次全屏 pass 的全部模块 | 3D 世界、人物材质 |
| 人物 | `scripts/rendering/character_material_system.gd`、`character_material_preset.gd` | 角色材质副本的 shader 参数 | 几何、骨骼、blend shape、look 资源 |
| Shader 库 | `scripts/rendering/artistic_shader_library.gd` | shader 路径登记与校验 | 编译（由引擎做） |
| 叙事接口 | `scripts/rendering/narrative_render_bridge.gd` | 过渡、中断、恢复、脉冲 | 剧情数据、存档 |

## 3. 数据流（一帧）

1. `NarrativeRenderBridge.advance(delta)` 推进过渡；若有变化，调用
   `RenderingManager.apply_blended(a, b, w)`。
2. `RenderingManager._resolve()` 先把 Profile 按能力降级（`enforce_capabilities`），
   再按画质档位削减（`RenderingQualityTier.apply_to`），得到**实际可兑现**的 Profile。
3. 五个控制器各自写入自己负责的字段（只写变化值），并返回写入计数。
4. `RenderingPostProcessController` 决定合成层是否绘制：调色与艺术化都为中性时**隐藏**
   合成层（`CanvasLayer.visible = false`），此时没有任何全屏 pass。
5. 引擎按层序绘制：3D 场景 → 合成层 (-4) → 现有世界滤镜 (-3/-2/-1) → 交互描边 (0) →
   UI (0/20)。

**写入门槛**：过渡结束后最后一次 `apply_profile(_to)` 直接应用目标值，而不是插值的
最后一个近似值；因此「过渡结束后正确恢复配置」是精确的。

## 4. Profile 切换机制

```
request_profile(profile, 2.0, "记忆开始不稳")
        │
        ├── 若正在过渡：把「当前画面副本」作为新起点，interrupted += 1
        ├── 起点 = manager.current_profile_copy()
        ├── 每帧：apply_blended(起点, 目标, smoothstep(t))
        └── 结束时：apply_profile(目标)      ← 精确落位
```

- **可中断**：新请求从当前画面继续，不跳回。
- **不叠加**：任何时刻都只是「一个起点 → 一个目标」的插值；不会把两个 Profile 的中间值
  相加。
- **可恢复**：`restore(1.5)` 的目标是 `null`，即基线（绑定时的场景原样）。
- **脉冲**：`pulse(0.4, 0.8)` 与 Profile 无关，只往艺术化层的颗粒/流动/不稳定上加一个
  随时间衰减的量，`advance()` 在归零时把值精确设为 0。

## 5. Shader 调用关系

```
character_paint.gdshader
  └── character_paint.gdshaderinc                        （现有，未改逻辑）
        ├── #include character_shape.gdshaderinc         （现有）
        └── #ifdef CHARACTER_RENDER_EXTRA                （本轮新增的两个钩子）
              └── character_material_extra.gdshaderinc   （本轮新增）

character_material_extra.gdshader                        （本轮新增）
  ├── #define CHARACTER_RENDER_EXTRA
  └── #include character_paint.gdshaderinc               （同一份实现）

artistic_composite.gdshader      ┐
artistic_composite_lite.gdshader ├── #include artistic_composite.gdshaderinc
                                 │     （每个模块一个 #ifdef：ARTISTIC_GRADE / FLOW /
                                 │      CHROMA / EDGE / GRAIN / VIGNETTE / MISREGISTER）
```

**为什么人物走材质、环境走屏幕**：人物在 UI 与交互描边之下（`OutlineOverlay` 的遮罩
渲染会读取角色轮廓），一个全屏调色会把 UI 一起染色，而人物需要的是「面部在光下的层次」，
那是材质层的事。反过来，环境是几何色块，屏幕层的调色与墨色才能把 23 个各不相同的房间
收进同一种画面语言。

## 6. 与现有游戏系统的接口

| 现有系统 | 接口方式 | 说明 |
|---|---|---|
| `LocationHost`（换房间） | `RenderingManager.bind_scene(location_root)` 或 `replace_environment()` | 换房间时旧环境先逐字段还原，再绑定新的；当前 Profile 会立即重新应用（不加过渡） |
| `WorldEnvironment`（每场景自带） | 只读写其 `environment` 的属性 | 从不替换、不删除该节点 |
| `CharacterLookApplier`（角色材质） | `CharacterMaterialSystem` 在其之后覆盖材质副本 | 不修改 look 资源；`revert()` 恢复原材质引用 |
| 剧情 flag（`GameState.story_flag_changed`） | **不直接连接**；由剧情脚本在合适的时机调用 `bridge().request_profile()` | 渲染层不认识 flag（见使用说明的示例） |
| 现有世界滤镜（脑震荡、stench、site trip） | 层序协议：合成层恒在 -4 | 滤镜读到的画面是已调色的；它们仍然是自己的 `CanvasLayer` |
| 调试工具 | `describe()` 返回可打印的字典 | 含渲染方法、能力、Profile、档位、灯光数、角色覆盖数、降级原因 |
| 存档 | **不参与** | 画面状态不属于存档：加载后由剧情按当前 beat 重新请求 |

## 7. 不采用的技术及原因

| 方案 | 原因 |
|---|---|
| `CompositorEffect` | 仅 Forward+；`project.godot` 的三个渲染方法里有两个不支持 |
| 全局 `material_override` | 一次性改变 23 个已批准场景的画面，无法逐场景回退 |
| 第二套人物 shader | 会与 `character_paint` 分叉，且违反「不改 look 资源」的约束；改用 `#ifdef` 钩子 + 变体 |
| autoload 单例 | `docs/ARCHITECTURE.md` §3 的 autoload 数量约束；管理器作为 `main.tscn` 的普通节点即可被场景、测试、Showcase 直接实例化 |
| 把渲染配置写回 `.tscn` | 配置必须能被运行时切换；`.tscn` 里的 `Environment` 是场景作者的基线，框架只在其上叠加并还原 |
