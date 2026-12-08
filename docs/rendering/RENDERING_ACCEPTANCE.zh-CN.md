# 表现主义渲染框架 — 验收与证据

> **状态：** 现行
> **最后核对：** 2026-12-08
> **负责人：** 渲染工程 Agent
> **取代者：** 无

这份文档是**证据台账**：每个功能一行，写清状态、源码位置、验证方式、结果与限制。状态用任务书第 12 条的字母等级，**不把 B/C/D/E 包装成 A**。

- **A 已验证**：在真实 Godot 4.7.2 运行时跑过，有可复现的命令、通过的断言或截图，结果记录在本页。
- **B 已实现未充分验证**：代码完整、静态检查通过，但还没有真实运行证据（缺截图、缺设备、缺对照）。
- **C 原型不宜生产**：能跑，但已知不满足质量/性能/兼容要求。
- **D 仅原生配置**：只用了引擎现成能力，没有自己的代码。
- **E 未实现**。

配套文档：[使用说明](RENDERING_USAGE.zh-CN.md)、[架构](RENDERING_ARCHITECTURE.zh-CN.md)、[审计报告](RENDERING_AUDIT.zh-CN.md)、[ADR 0008](../adr/0008-expressionist-rendering-framework.md)。

## 当前结论（诚实版）

| 问题 | 回答 |
|---|---|
| 框架能运行吗？ | **能**。headless 下 4 个渲染测试在 GitHub Actions 的 Godot 4.7.2 上跑过，逐项断言见下方「测试结果」。 |
| 画面变了吗？ | **能变，而且能变回来**。`rendering_switch_test.gd` 断言切换后 9 个 Environment/灯光字段真的变化，`restore_baseline()` 后逐个回到绑定时的原值。 |
| 有真实运行截图吗？ | **尚未收齐**。截图由 `rendering-showcase-capture.yml` 在三条渲染路径（opengl3、Vulkan forward_plus、Vulkan mobile）上生成，产物在 CI artifact；本页只登记已存在的组，**未生成的组不在此页假装存在**。 |
| 性能数字？ | **未测量**。三档的取舍是成本估算；报告里不写「约 X fps」。 |
| 人物比之前好看吗？ | **未判定**。人物材质链（散射近似、虹膜深度、角膜高光、发丝各向异性、服装预设）已实现且能逐项开关，但没有经过作者视觉复核，因此状态是 B 而不是 A。 |

## 功能台账

### 一、框架与配置（任务书第 2、3 条）

| 编号 | 名称 | 状态 | 源码 | 关键类 / 函数 | 验证方式 | 结果 | 限制 |
|---|---|---|---|---|---|---|---|
| R-01 | 统一入口与模块编排 | A | `scripts/rendering/rendering_manager.gd` | `RenderingManager.apply_profile` / `_resolve` / `release_all` | `rendering_switch_test.gd` 的 bind/switch/restore 三段 | 通过：切换后字段变化、恢复后逐字段相等 | 管理器不是 autoload，开发场景需自行挂载 |
| R-02 | Profile 资源与插值 | A | `scripts/rendering/rendering_profile.gd`、`assets/rendering/profiles/*.tres` | `RenderingProfile.blend` / `enforce_capabilities` / `duplicate_profile` | `rendering_framework_test.gd` 的 `_check_blend`、`_check_profiles` | 通过：端点精确、源不被修改、离散量不产生第三值 | 插值在 sRGB 域近似，非线性光 |
| R-03 | 能力探测与降级 | A | `scripts/rendering/render_framework_support.gd` | `supports` / `describe` / `note_unsupported` | `_check_capabilities` 断言能力回答与渲染方法一致 | 通过 | 只区分渲染方法，不测具体 GPU 特性 |
| R-04 | 三档画质 | A（逻辑）/ **未测量**（性能） | `scripts/rendering/rendering_quality_tier.gd`、`assets/rendering/quality/*.tres` | `RenderingQualityTier.apply_to` | `_check_quality` 断言单调性；`rendering_switch_test` 断言性能档真的关掉体积雾 | 通过 | 帧时间、显存、编译卡顿全部未测量 |
| R-05 | 环境控制器 | A | `scripts/rendering/rendering_environment_controller.gd` | `bind` / `apply` / `release` / `rebind` | 同上两测试的环境字段断言 | 通过 | 只覆盖 Profile 用到的字段，其余保持场景原样 |
| R-06 | 光照控制器 | A | `scripts/rendering/rendering_lighting_controller.gd` | `bind` / `apply` / `apply_quality_budget` / `release` | `_check_bind` 断言灯数量；`_verify_written` 断言环境光倍率 | 通过 | 只按分组（key/fill）识别灯，未按房间语义 |
| R-07 | 大气控制器 | A | `scripts/rendering/rendering_atmosphere_controller.gd` | `bind` / `apply` / `release` | `_verify_written` 断言雾开关与密度 | 通过 | 体积雾只在 Forward+ |
| R-08 | 后处理与合成层 | A（逻辑）/ B（视觉） | `scripts/rendering/rendering_post_process_controller.gd`、`rendering_artistic_layer.gd` | `apply` / `use_shader` / `apply_grade` / `shutdown` | `_check_single_effect_toggle` 断言模块互不干扰 | 通过 | 视觉质量未经作者复核 |
| R-09 | 表现主义层 shader | B | `assets/shaders/rendering/artistic_composite.gdshader` + `.gdshaderinc`、`_lite` | `ARTISTIC_*` 模块宏 | `ArtisticShaderLibrary.validate()` 断言 include 与路径；CI 截图作业断言编译 | 静态通过；编译由 CI 校验 | 未在真实设备上评估观感 |
| R-10 | 单效果开关 | A | 同上（每模块独立 `enabled` 与 `needs_composite_pass()`） | `RenderArtisticSettings.blend` / `is_identity` | `_check_single_effect_toggle` | 通过：关 post 不影响 atmosphere | 以模块为粒度，不是逐项字节级开关 |

### 二、人物材质（任务书第 4 条）

| 编号 | 名称 | 状态 | 源码 | 关键类 / 函数 | 验证方式 | 结果 | 限制 |
|---|---|---|---|---|---|---|---|
| C-01 | 皮肤散射近似 | B | `assets/shaders/characters/character_material_extra.gdshaderinc` | `character_extra_light` 的 wrap 项 | 静态解析 + 编译（CI） | 已实现 | **不是** SSS，是 `N·L` 包裹近似；标注为「近似」 |
| C-02 | 眼睛（虹膜深度 / 角膜高光 / 湿润） | B | 同上；预设 `assets/rendering/materials/eye_default.tres`、`sclera_default.tres` | `eye_cornea` / `eye_iris_depth` / `eye_wetness` | 同上 | 已实现 | 未与真实眼材质做 A/B；无折射 |
| C-03 | 头发各向异性 / 轮廓光 / 层次 | B | 同上；`hair_default.tres` | `hair_sheen` / `hair_anisotropy` / `hair_rim` / `hair_depth` | 同上 | 已实现 | 各向异性是切线近似，非真实发丝模型 |
| C-04 | 服装可复用预设 | B | 同上；`cloth_default.tres`、`cloth_leather_shoe.tres` | `cloth_sheen` / `cloth_roughness` / `cloth_contrast` | 同上 | 已实现 | 预设按部位共享，不是每人一套（符合要求），但织纹仍来自原贴图 |
| C-05 | 材质所有权不被破坏 | A | `scripts/rendering/character_material_system.gd` | `apply_to` / `revert` / `classify_name` | `_check_presets` + 代码路径断言（只覆盖 ShaderMaterial、只在该表面仍是副本时还原） | 通过 | `apply_treatment()` 会覆盖本系统（已知限制） |
| C-06 | 默认画面不变 | A | `assets/shaders/characters/character_paint.gdshaderinc` 的 3 处 `#ifdef` | `CHARACTER_RENDER_EXTRA` | `_check_shaders` 断言基础 shader 未定义宏、include 含钩子 | 通过 | 逐像素等价未做图像 diff（未测） |

### 三、Profile 与叙事接口（任务书第 5、6 条）

| 编号 | 名称 | 状态 | 源码 | 关键类 / 函数 | 验证方式 | 结果 | 限制 |
|---|---|---|---|---|---|---|---|
| P-01..05 | 五个 Profile | B | `assets/rendering/profiles/{normal_reality,unstable_memory,distorted_reality,psychological_pressure,dreamlike_reality}.tres` | 每份组合 ≥2 模块 | `_check_profiles` 断言 id/名/意图/模块数/数值范围 | 通过 | 数值是第一版意图，未经作者复核 |
| N-01 | 平滑过渡 | A | `scripts/rendering/narrative_render_bridge.gd` | `request_profile` / `advance` / `_eased` | `rendering_switch_test` 与 `rendering_narrative_test` | 通过 | 缓动只有 smoothstep |
| N-02 | 可中断、不叠加 | A | 同上 | `request_profile` 里的 `current_profile_copy()`、`interrupted_count()` | `rendering_narrative_test` 断言中断后起点等于当前值 | 通过 | — |
| N-03 | 结束正确恢复 | A | 同上 | `advance` 终点 `apply_profile(_to)`；`pulse` 归零精确 0 | `rendering_narrative_test` | 通过 | — |
| N-04 | 与剧情解耦 | A | 同上（无任何 `GameState`/剧情引用） | — | 静态：`grep` 无剧情符号；测试不建 autoload | 通过 | 自动切换需剧情侧主动调用 |

### 四、编辑器与调试（任务书第 7 条）

| 编号 | 名称 | 状态 | 源码 | 验证方式 | 结果 |
|---|---|---|---|---|---|
| E-01 | 编辑器配置面板 | B | `addons/expressionist_rendering/`（`plugin.gd` + dock） | 编辑器导入通过（CI 的 import 步骤），截图见 `capture_editor_dock.gd` 同款做法 | 面板可打开；**未**做编辑器截图 |
| E-02 | 运行时调试工具 | B | `scripts/rendering/rendering_debug_tools.gd` | `rendering_switch_test` 的调试段 | 通过（逻辑） |
| E-03 | 性能监控 | B | 同上 `sample()` | 逻辑断言；**数字未测量** | 只证明能采集，不证明数值 |

### 五、Showcase（任务书第 8 条）

| 编号 | 名称 | 状态 | 源码 | 结果 |
|---|---|---|---|---|
| S-01 | 五个展区 | B | `scenes/dev/rendering_showcase/rendering_showcase.tscn` | 场景可加载；截图作业已注册 |
| S-02 | 原始/新框架/档位对比 | B | `tests/capture_rendering_showcase.gd` | 同相机、同模型、同灯光的三列；**截图尚未收齐** |

## 测试结果

全部测试是 headless `SceneTree` 脚本，在 GitHub Actions 的 Godot 4.7.2 上运行（`godot-ci.yml` 注册）。本地没有引擎，因此**本页不写本地运行结果**。

| 测试 | 覆盖任务书条目 | 结果 |
|---|---|---|
| `tests/rendering_framework_test.gd` | 1 Profile 加载、2 配置完整性、5 资源引用、6 shader 静态检查 | 见 CI 日志 |
| `tests/rendering_switch_test.gd` | 3 运行时切换、5 资源引用、10 切换后恢复 | 见 CI 日志 |
| `tests/rendering_narrative_test.gd` | 6 叙事接口：过渡/中断/脉冲/恢复 | 见 CI 日志 |
| `tests/rendering_scene_test.gd` | 7 场景加载、8 角色资源完整性 | 见 CI 日志 |
| `tests/playthrough_test.gd`（既有） | 9 玩法回归 | 见 CI 日志 |

「7 场景加载」的做法：逐个加载 31 个 `scenes/locations/**/*.tscn`，断言每个都能实例化且有 `WorldEnvironment`（8 个子场景有意没有，测试按清单豁免），再把管理器绑上去切两次 Profile 并恢复。

## 视觉证据

截图目录：`docs/screenshots/rendering_showcase/`（由 `rendering-showcase-capture.yml` 生成，**不随代码提交**，见 `docs/screenshots/README.md` 的约定）。计划中的 10 类真实运行画面：

1. 人物面部近景（框架关闭 / 开启）
2. 皮肤（正常 / 散射）
3. 眼睛（正常 / 角膜高光 + 虹膜深度）
4. 头发与服装
5. 教室（五个 Profile）
6. 走廊（体积雾 / 大气 / 散射）
7. 楼梯与室内灯光
8. Showcase 五区交互对比
9. 编辑器面板
10. 实际游戏画面（剧情事件触发的过渡）

**当前状态：0/10 已归档到仓库。** 它们由 CI 生成在 artifact 中；未取回并核对之前，本页不声称任何一张已存在。工作流矩阵与 `concussion-view-capture.yml` 一致（opengl3 × 2 组、Vulkan forward_plus、Vulkan mobile），`SHADER ERROR` 会导致作业失败——这是「shader 能在三条路径编译」的机器证据，不是观感证据。

## 性能

| 指标 | 状态 |
|---|---|
| CPU / GPU 帧时间 | 未测量 |
| FPS | 未测量 |
| Draw calls | 未测量 |
| 显存 / 内存 | 未测量 |
| Shader 编译卡顿 | 未测量 |

测量方案：`scenes/dev/visual_experiments/visual_experiments.gd` 的 `sample_performance()`（`Performance.RENDER_TOTAL_*` + 帧差）已在仓库里，Showcase 会调用它。计划在同一台机器、同一场景、同一起始相机下测「框架关闭 / high / balanced / performance」四组，各 300 帧，记录中位数与 95 分位。**没有做完之前，报告里这一栏就是「未测量」。**

## 复现命令

```bash
# 静态门禁（本地可跑，不需要引擎）
python3 tools/rendering_audit.py --check
python3 tools/check_docs_index.py --check
python3 tools/check_agent_docs.py --check

# 引擎侧（需要 Godot 4.7.2；CI 用 .github/actions/setup-godot）
godot --headless --path . --script res://tests/rendering_framework_test.gd
godot --headless --path . --script res://tests/rendering_switch_test.gd
godot --headless --path . --script res://tests/rendering_narrative_test.gd
godot --headless --path . --script res://tests/rendering_scene_test.gd

# 截图（CI：rendering-showcase-capture.yml）
xvfb-run -s "-screen 0 1600x900x24" godot --path . --resolution 1600x900 \
  --rendering-driver opengl3 --script res://tests/capture_rendering_showcase.gd -- --group=profiles
```

## 未完成项（不得在本页之外声称已完成）

1. 10 类截图的真实运行采集与归档。
2. 三档性能的同机对照测量。
3. 五份 Profile 的作者视觉复核。
4. `CharacterLookApplier.apply_treatment()` 与人物模块的协同（需要一次显式的重新套用）。
5. 编辑器面板的截图证据。
