# GitHub Actions 工作流清单与依赖矩阵

> **状态：** 现行
> **最后核对：** 2026-12-27
> **负责人：** CI / 工程 Agent
> **取代者：** 本页索引 `.github/workflows/` 全部 34 个工作流的层级、触发边界与视觉采集矩阵；架构规范见 [CI_ARCHITECTURE.md](CI_ARCHITECTURE.md)

## 1. 全量 34 个工作流清单

| 工作流文件 | 名称 | 层级 | 触发事件 | 并发取消策略 | 权限 | Artifact 留存 | 主要职责 |
|---|---|---|---|---|---|---|---|
| `agent-docs.yml` | Agent documentation | Tier 1 | PR / `main` push | PR 取消 | `contents: read` | 无 | 文档索引、模块索引与协作协议检查 |
| `test-tooling.yml` | Test tooling | Tier 1 | PR / `main` push / dispatch | PR 取消 | `contents: read` | 无 | 提交信息、台本往返、Python 工具、GDScript 符号/质量门禁、`prepare_q.py` 唯一权威 |
| `screenshot-evidence.yml` | Screenshot evidence | Tier 1 | PR（文档/证据/UI 路径）/ dispatch | PR 取消 | `contents: read` | 无 | 截图契约、无散落二进制帧检查、`ui_visual_manifest.json` 指纹单测 |
| `legacy-blender-sculpt.yml` | Legacy Blender sculpt check | Tier 1 | PR（3 条路径）/ dispatch | PR 取消 | `contents: read` | 无 | 历史 Blender 雕刻兼容检查 |
| `godot-ci.yml` | Godot CI | Tier 3 | PR / `main` push / dispatch | PR 取消 | `contents: read` | 无（cache `.godot/imported`） | 7 个并行 Job：静态契约+导入+冒烟、5 域分片（151 项测试+2 压测）、显示输入 |
| `playthrough-capture.yml` | Playthrough capture | Tier 2 / 3 | PR（精简核心路径）/ `main` push / dispatch | PR 取消 | `contents: read` | 14 天 | Xvfb 完整通关录制、对话/出口/值日表视觉证据与 PR 证据校验 |
| `exploration-capture.yml` | Exploration evidence capture | Tier 2 | PR（序章可探索路径）/ dispatch | PR 取消 | `contents: read`（已降权） | 14 天 | 序章可探索 4 帧取证（已移除自动 commit/push，改为 Artifact + Summary） |
| `dialogue-identity-capture.yml` | Dialogue identity capture | Tier 2 | PR（全量对话/叙事 UI+主题+字体+肖像）/ dispatch | PR 取消 | `contents: read` | 14 天 | 对话身份块、长文本与多分辨率 5 组矩阵截图 |
| `location-art-capture.yml` | Location art capture | Tier 2 | PR（地点与道具路径）/ dispatch | PR 取消 | `contents: read` | 14 天 | 教学楼/走廊/街道/球场等地点美术多场景截图矩阵 |
| `classroom-art-evidence.yml` | Classroom visual evidence | Tier 2 | PR（教室场景/角色/时钟路径）/ dispatch | PR 取消 | `contents: read` | 14 天 | 教室美术切片、墙体/遮挡渲染与时钟读数取证 |
| `classroom-anomaly-capture.yml` | Classroom anomaly capture | Tier 2 | PR（教室/操场异常路径）/ dispatch | PR 取消 | `contents: read` | 14 天 | 教室窗帘切口与操场集装箱异常点截图 |
| `classroom-bell-seating.yml` | Classroom bell seating | Tier 2 | PR（教室座位/铃声路径）/ dispatch | PR 取消 | `contents: read` | 14 天 | 上课铃与入座互动视觉回归 |
| `laboratory-capture.yml` | Laboratory capture | Tier 2 | PR（实验室路径）/ dispatch | PR 取消 | `contents: read` | 14 天 | 实验室场景与漫游截图 |
| `prologue-art-capture.yml` | Prologue art capture | Tier 2 | PR（序章美术/相机路径）/ dispatch | PR 取消 | `contents: read` | 14 天 | 序章表现主义美术与相机焦点截图 |
| `q-model-capture.yml` | Q model capture | Tier 2 | PR（Q 模型与角色脚本）/ dispatch | PR 取消 | `contents: read` | 14 天 | Q 骨骼迁移与姿势截图 |
| `character-art-capture.yml` | Character art capture | Tier 2 | PR（角色模型与着色器）/ dispatch | PR 取消 | `contents: read` | 14 天 | 主角与 Q 角色外观多机位截图 |
| `character-integration-capture.yml` | Character integration capture | Tier 2 | PR（角色集成与 Lab 路径）/ dispatch | PR 取消 | `contents: read` | 14 天 | 角色几何与集成审看截图 |
| `classmates-review.yml` | Classmates review | Tier 2 | PR（同学与 B 模型路径）/ dispatch | PR 取消 | `contents: read` | 14 天 | 同学角色群像审看 |
| `teacher-b-review.yml` | Teacher B review | Tier 2 | PR（教师 B 路径）/ dispatch | PR 取消 | `contents: read` | 14 天 | 生物教师 B 模型审看 |
| `imagined-lesson-capture.yml` | Imagined lesson capture | Tier 2 | PR（想象课堂路径）/ dispatch | PR 取消 | `contents: read` | 14 天 | 想象课堂波浪滤镜与变形截图 |
| `concussion-view-capture.yml` | Concussion view capture | Tier 2 | PR（恍惚滤镜路径）/ dispatch | PR 取消 | `contents: read` | 14 天 | 摔伤后拼贴恍惚画面截图 |
| `computer-room-playtest.yml` | Computer room playtest | Tier 2 | PR（机房路径）/ dispatch | PR 取消 | `contents: read` | 14 天 | 机房终端交互试玩截图 |
| `biology-classroom-capture.yml` | Biology classroom experiment capture | Tier 2 | PR（生物教室实验路径）/ dispatch | PR 取消 | `contents: read` | 14 天 | 生物教室视觉实验场景截图 |
| `rendering-showcase-capture.yml` | Rendering showcase capture | Tier 2 | PR（渲染框架路径）/ dispatch | PR 取消 | `contents: read` | 14 天 | 表现主义渲染 5 Profile 展示截图 |
| `visual-experiments-capture.yml` | Visual experiments capture | Tier 2 | PR（视觉实验路径）/ dispatch | PR 取消 | `contents: read` | 14 天 | 独立视觉实验场景截图 |
| `dev-building-review.yml` | Dev building review | Tier 2 | `main` push（2 条路径）/ dispatch | PR 取消 | `contents: read` | 14 天 | 教学楼开发评审渲染 |
| `name-quest-preview.yml` | Name quest preview | Tier 2 | PR（姓名任务开发路径）/ dispatch | PR 取消 | `contents: read` | 无 | 姓名身份预览验证 |
| `engine-hygiene-audit.yml` | Engine hygiene audit | Tier 2 | PR（引擎卫生/侧车/autoload 路径）/ dispatch | PR 取消 | `contents: read` | 14 天 | 引擎噪声与导入侧车审计 |
| `mobile-ci.yml` | Mobile input regression | Tier 2 / 3 | PR（触控/移动 UI/导出路径）/ `main` push / dispatch | PR 取消 | `contents: read` | 14 天 | 手机与平板安全区、触控与移动导出契约 |
| `authoring-ci.yml` | Narrative author build validation | Tier 2 | PR（故事编辑器/调试/语言补丁路径）/ `main` push | PR 取消 | `contents: read` | 14 天 | 作者实时编辑流程与 Windows/iOS 作者包构建 |
| `mobile-tooling.yml` | Mobile build tooling validation | Tier 4 | PR（移动导出脚本与原生工程路径） | PR 取消 | `contents: read` | 默认 | Android/iOS 原生打包工具链校验 |
| `release.yml` | Release build | Tier 4 | `v*` tag / PR（打包与内容路径）/ dispatch | 仅 PR 取消（tag 永不取消） | `contents: read`（发布 Job `write`） | 默认 | Windows / Linux / macOS 三平台导出与校验 |
| `build-android.yml` | Build Android | Tier 4 | `workflow_dispatch` / `workflow_call` | 无（按契约豁免，永不取消） | `contents: read` | 14d | Android APK 构建与模拟器冒烟 |
| `build-ios.yml` | Build iOS | Tier 4 | `workflow_dispatch` | 无（按契约豁免，永不取消） | `contents: read` | 14d | iOS Xcode 归档与导出 |

## 2. 变更类型到工作流的触发映射

| 变更类型 | 触发的 Tier 1 / Tier 3 | 触发的 Tier 2 / Tier 4 | 明确不触发（已治理） |
|---|---|---|---|
| 仅改对话 UI（`scripts/ui/dialogue_*.gd` / `narrative_*.gd`） | `agent-docs`、`test-tooling`（跳过 Q 重建）、`screenshot-evidence`、`godot-ci` | `dialogue-identity-capture`、`playthrough-capture`、`mobile-ci`（仅改 `dialogue_panel*.gd` 时）、`release` | `authoring-ci`、`exploration-capture`、`location-art-capture`、`laboratory-capture`、`classroom-art-evidence` |
| 仅改剧情 JSON（`data/dialogue/*/playground.json`） | `agent-docs`、`test-tooling`（跳过 Q 重建）、`godot-ci` | `playthrough-capture`、`location-art-capture`、`release` | `authoring-ci`、`exploration-capture`、`mobile-ci`、`dialogue-identity-capture` |
| 仅改 Q 模型（`assets/models/q/**`） | `agent-docs`、`test-tooling`（执行 `prepare_q.py --check`）、`godot-ci` | `q-model-capture`、`character-art-capture`、`character-integration-capture`、`release` | `playthrough-capture`、`exploration-capture`、`mobile-ci`、`authoring-ci`、`location-art-capture` |
| 仅改角色动画（`scripts/actors/character_animation.gd`） | `agent-docs`、`test-tooling`（跳过 Q 重建）、`godot-ci` | `character-art-capture`、`character-integration-capture`、`q-model-capture`、`classroom-art-evidence`、`classroom-anomaly-capture`、`release` | `exploration-capture`、`playthrough-capture`、`mobile-ci`、`authoring-ci` |
| 仅改教室场景（`scenes/locations/classroom/**`） | `agent-docs`、`test-tooling`（跳过 Q 重建）、`godot-ci` | `classroom-art-evidence`、`classroom-anomaly-capture`、`classroom-bell-seating`、`prologue-art-capture`、`exploration-capture`、`playthrough-capture`、`release` | `mobile-ci`、`authoring-ci`、`laboratory-capture`、`dialogue-identity-capture` |
| 仅改文档（`docs/*.md`） | `agent-docs`、`test-tooling`（跳过 Q 重建）、`screenshot-evidence`、`godot-ci` | 无 | 全部截图、移动、作者构建与 Release 工作流 |
| 仅改共享 Theme（`scripts/theme/palette.gd`） | `agent-docs`、`test-tooling`（跳过 Q 重建）、`screenshot-evidence`、`godot-ci` | `dialogue-identity-capture`、`playthrough-capture`、`mobile-ci`、`release` | `exploration-capture`、`location-art-capture`、`classroom-art-evidence`、`authoring-ci` |
