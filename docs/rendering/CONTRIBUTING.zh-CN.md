# 渲染框架 — 贡献规则

> **状态：** 现行
> **最后核对：** 2026-12-08
> **负责人：** 渲染工程 Agent
> **取代者：** 无

给以后要改这套框架的人（包括下一个 agent）。这份文档只写**会被门禁拒绝的做法**和**会被作者退回的做法**，不重复仓库里的通用规则（那些在 [AGENTS.md](../../AGENTS.md) 与 [AGENT_PROTOCOL.md](../AGENT_PROTOCOL.md)）。

## 一、改哪里

| 想做的事 | 改这里 | 不要动 |
|---|---|---|
| 改某种画面的数值 | `assets/rendering/profiles/<id>.tres` | 不要改控制器里的默认值（那是给「模块关掉」用的） |
| 新增一种画面 | 新建一份 `RenderingProfile` 资源 + 在 `main.tscn` 的 `available_profiles` 里加一项 | **不要**复制一份 shader |
| 新增一个渲染模块 | 新的 `Render*Settings` + 对应的控制器 + `RenderingProfile` 的一个字段 | 不要塞进 `RenderingManager`（它只编排） |
| 让剧情切换画面 | 调用 `manager.bridge().request_profile(...)` / `switch_to(...)` | **不要**让渲染层引用 `GameState`/对白/任务 |
| 改人物材质的某一条 | `scripts/rendering/settings/render_character_settings.gd`（强度）+ `assets/rendering/materials/*.tres`（材质基线） | 不要改 `CharacterLook` 资源，也不要改 `CharacterLookApplier` |
| 新增画质档 | `assets/rendering/quality/*.tres` | 不要让档位**增加** Profile 的效果（档位只能削减） |

## 二、会被自动门禁拒绝的

这些是真实的失败消息，不是建议：

1. **`check_agent_docs.py`**：任何新 `class_name` 必须有一行在 `docs/MODULE_INDEX.md`，写清「它负责什么、不要拿它做什么」。它只统计 **git 已跟踪** 的文件，所以新 `.gd` 要先 `git add` 再跑。
2. **`check_docs_index.py`**：每个 `docs/**/*.md` 必须在 `docs/README.md` 索引里恰好出现一次，带状态、负责人、ISO 日期；ADR 还要在 `docs/adr/README.md` 有一行，且表里的状态词与文件头的 `Proposed`/`Accepted` 一致。文档里的相对链接必须能解析。
3. **`check_ui_palette.py`**：同一个 RGB 字面量不能出现在两个非豁免文件里。颜色只能有**一个**定义点——人物材质的颜色放在 `CharacterMaterialPreset`，`RenderCharacterSettings` 一律用 `Color.WHITE`。新写一个 `Color(0.3, 0.4, 0.5)` 到展台和控制器里就会红。
4. **`check_test_registration.py`**：每个 `tests/*_test.gd` 必须 `extends SceneTree`、有 `_initialize()`，并且在某个 workflow 里有**字面量** `--script` 调用（`run_check` 包装可以）。注释、路径过滤、heredoc 都不算注册。
5. **`check_scene_order.py`**：`.tscn` 里子节点必须排在父节点之后。用脚本改 `.tscn` 时最容易踩。
6. **`check_gdscript_quality.py --base <base>`**：单文件 600 行上限、禁止某些写法。`rendering_manager.gd` 现在是 405 行——**加东西之前先想清楚该不该加在它身上**。
7. **`tools/rendering_audit.py --check`**：五份 Profile、三个档位、人物 shader 钩子、合成层实现文件必须齐全且路径可解析。新增 Profile 时它会要求六份。

## 三、会被作者退回的

1. **把 B/C/D 写成 A。** 状态字母有定义（[RENDERING_ACCEPTANCE.zh-CN.md](RENDERING_ACCEPTANCE.zh-CN.md) 开头）。没有真实运行截图就是 B；只在 Forward+ 有效的效果在 Mobile 上是 D 或降级，不是 A。
2. **编造性能数字。** 没有测过就写「未测量」。`RenderingDebugTools.sample()` 不报 GPU 时间，因为引擎不提供——不要用一个看起来合理的数补上。
3. **用概念图/AI 图当证据。** 视觉证据必须是真实运行截图，且**同一相机、同一模型、同一灯光**下的对比。
4. **为了「统一」改现有角色的几何/材质资源。** 框架的价值在于它不拥有那些东西。
5. **在每个 Profile 里复制 shader。** 五个 Profile 共用 `artistic_composite.gdshaderinc`；变体只靠宏。
6. **在渲染层里 `if GameState...`。** 解耦由 `tests/rendering_narrative_test.gd` 的 `_check_decoupling` 静态断言，不是口头约定。

## 四、改完要跑的

```bash
# 本地，不需要引擎（用装了 PyYAML 的 python）
/tmp/venv/bin/python tools/check_agent_docs.py --check
/tmp/venv/bin/python tools/check_docs_index.py --check
/tmp/venv/bin/python tools/check_test_registration.py --check
/tmp/venv/bin/python tools/check_gdscript_quality.py --base <base-sha>
python3 tools/check_ui_palette.py
python3 tools/check_scene_order.py --check
python3 tools/rendering_audit.py --check

# 引擎侧（本地没有 Godot 时走 CI：gh workflow run godot-ci.yml --ref <branch>）
godot --headless --path . --script res://tests/rendering_framework_test.gd
godot --headless --path . --script res://tests/rendering_switch_test.gd
godot --headless --path . --script res://tests/rendering_narrative_test.gd
godot --headless --path . --script res://tests/rendering_scene_test.gd
godot --headless --path . --script res://tests/rendering_editor_model_test.gd
```

截图（需要显示或 Xvfb）见 [RENDERING_ACCEPTANCE.zh-CN.md](RENDERING_ACCEPTANCE.zh-CN.md) 的「复现命令」。

## 五、改 `.tscn` 的额外注意

`scenes/main/main.tscn` 里挂了 `RenderingManager`，它引用五份 Profile 与三个档位资源。如果你：

- **删除**某份 Profile 资源 → 场景加载会缺引用，`rendering_switch_test` 之外的测试不会发现（它们不加载 `main.tscn`），但 `location_art` / 开场流程的截图会变。
- **重命名** Profile 的 `profile_id` → 存档与剧情引脚用的是 id，不是文件名。改名等于破坏存档。
- **在 `main.tscn` 里指定 `default_profile`** → 整个游戏启动就不是「原始画面」了。默认必须留空，这是「默认不干预」的唯一保证。

## 六、性能与兼容的底线

1. 任何新效果都要回答：**在 `gl_compatibility` 上怎么办？** 有答案写进 `RenderFrameworkSupport.supports()`，没有答案就说明它不该进 Profile 的必需能力。
2. 任何新效果都要回答：**关掉它时，画面是不是回到绑定时的值？** 不是的话，控制器没有正确实现 `release()`。
3. 合成层只能有**一层**。加第二层全屏 pass 会让「一次采样、一个 pass」的承诺失效，也就是回到「后处理堆叠」——那是这套框架明确拒绝的形态。
