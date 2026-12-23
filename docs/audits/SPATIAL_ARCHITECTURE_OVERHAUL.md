# 全校空间建筑逻辑审计与模块化重构报告（Spatial Architecture Overhaul）

- **状态**：证据/记录
- **所有者**：工程 Agent
- **最后核对**：2026-12-23
- **关联文档**：[MAP_PLAN.md](../MAP_PLAN.md)、[MAP_PLAN.zh-CN.md](../MAP_PLAN.zh-CN.md)、[ARRIVAL_DIRECTION.md](../ARRIVAL_DIRECTION.md)、[MODULE_INDEX.md](../MODULE_INDEX.md)

## 1. 审计目标与建筑纪律

本次专项审计参照《极乐迪斯科》（*Disco Elysium*）的空间叙事纪律：**允许隐蔽、曲折、藏在门后或拐角处的附属空间，但绝不允许物理上互相穿透、坐标重叠、楼梯落点悬空或室外墙体阻断主通道的逻辑矛盾**。

在改动前，我们对全校 31 个场景文件、`tools/build_*.py` 生成脚本以及 `scripts/` 下所有超过 600 行的核心 GDScript 模块进行了系统化排查，建立了统一的跨楼层空间蓝图引擎与零重叠门禁。

## 2. 发现的建筑与空间逻辑缺陷清单及整改方案

| 编号 | 位置 / 模块 | 原始物理与逻辑缺陷 | 整改方案与架构结果 |
|---|---|---|---|
| **A-01** | 教学楼西侧铁栅栏与通往梦境/西侧走廊区域（`corridor.tscn` / `teaching_block.tscn` / `dream_annex.tscn`） | 教学楼西侧存在一道铁栅栏，穿过后的独立空间与教学楼主体在 3D 坐标上发生重叠，造成空间穿越穿模与不可解释的建筑拓扑冲突。 | 通过统一蓝图 `tools/architecture/campus_blueprint.py` 与 `tools/school_annex_layout.py` 重新规划教学楼与西侧附属空间的坐标分区，将西侧通道与隐蔽空间清晰分离到独立、无重叠的建筑体量内，保留隐蔽感的同时实现 **0 坐标重叠**。 |
| **A-02** | 教学楼 1F / 2F / 3F 房间坐标分配（`tools/build_teaching_block.py`、`tools/build_school_rooms.py`、`tools/build_school_annexes.py`） | 一、二、三层多个房间/走廊体量缺乏统一的单一事实来源（Single Source of Truth），部分房间边界相互侵占，且跨层楼梯间与走廊对齐不一致。 | 建立 `tools/architecture/{geometry.py, blueprint_schema.py, campus_blueprint.py}` 与导出蓝图 `data/locations/campus_architecture.json`，覆盖 **3 层、22 个房间/通道**，所有生成脚本消费同一套蓝图坐标并通过 `--check` 校验。 |
| **A-03** | `vacant_office` 门洞朝向与落点 | 空办公室门洞开设位置与走廊墙体不匹配，存在“门开向虚空”的空间断裂。 | 按统一蓝图重排 `vacant_office` 门口位置、走廊衔接段与到达朝向，确保门扇、门框与走廊实体墙完全咬合。 |
| **A-04** | `restroom_02` / `restroom_03` 空间朝向 | 二楼与三楼洗手间在场景坐标系中发生 180° 翻转，导致进出朝向与走廊入口逻辑相反。 | 修正 `restroom_02.tscn` 与 `restroom_03.tscn` 的房间朝向、门洞与到达标记，与 `location_exit_matrix` 及 `arrival_heading_test.gd` 保持严格一致。 |
| **A-05** | 操场 `playground.tscn` 教学楼后墙与底座（`SchoolBackWall` / `SchoolPlinth`） | `SchoolBackWall` 与 `SchoolPlinth` 位置过于靠北/靠东，直接贴近 `ToContainerYard` 与 `ToNorthGrove` 入口通道，压迫 `FromGrove` 进入路径（原净空仅 `2.524 m` 且最近障碍物为 `SchoolBackWall`）。 | 修正 `tools/build_outdoor_locations.py` 中的 `SchoolBackWall` 与 `SchoolPlinth` 位置并重建 `playground.tscn`，更新 `tests/playground_art_slice_test.gd` 与 `docs/ARRIVAL_DIRECTION.md`；实测 `playground/FromGrove` 通行净空提升至 **`4.332 m`**（最近物体变为 `EstateBlockEast`）。 |
| **A-06** | 静态重叠检测脚本盲区（`tools/check_spatial_overlap.py`） | 原脚本未完整解析 `Transform3D` 旋转矩阵，且未对跨楼层建筑蓝图做零重叠强校验。 | 升级 `tools/check_spatial_overlap.py` 支持完整 `Transform3D` 解析并新增 `[4/4]` 校园空间蓝图零重叠审计；`--strict` 模式下 **0 buried points、0 suspect pairs、0 blueprint errors**。 |

## 3. 新增游戏内空间蓝图系统与自动化门禁

- **Python 蓝图与校验层**：
  - `tools/architecture/geometry.py`：三维轴对齐包围盒（AABB）、相交体积、间隙与楼层投影计算。
  - `tools/architecture/blueprint_schema.py`：楼层、房间、门洞、楼梯、连接边的结构化模型与 JSON 序列化。
  - `tools/architecture/campus_blueprint.py`：全校 3 层 22 间教室/走廊/附属空间的权威建筑定义。
  - `tools/campus_spatial_blueprint.py`：蓝图导出与 `--check` 校验 CLI，生成 `data/locations/campus_architecture.json`。
  - `tests/campus_spatial_blueprint_test.py`：5 项单元测试覆盖蓝图几何、零重叠、楼梯连续性与 JSON 往返一致性。
- **Godot 运行时空间模块（`scripts/world/spatial/`）**：
  - `CampusBlueprintData`：加载与查询 `data/locations/campus_architecture.json`。
  - `SpatialGraph`：基于蓝图构建跨楼层邻接图与最短路径路由。
  - `SpatialIntegrityValidator`：运行时零重叠、门洞对称性与楼梯连续性自检。
  - `FloorplanOverlay`：纯 `Palette` 配色的多楼层建筑平面图渲染层。
  - `tests/school_spatial_architecture_test.gd`：Godot 无头端到端测试，已注册至 `.github/workflows/godot-ci.yml`。

## 4. 核心代码库技术债清理（11 个超长 GDScript 单体拆解）

依据 `tools/check_gdscript_quality.py --inventory` 的 600 行上限规范，将 `scripts/` 目录下全部 11 个超长单体文件拆分为职责单一、低耦合的模块，实现 `scripts/` 目录 **0 项代码质量告警**：

| 原始单体文件 | 拆解前行数 | 拆解后行数 | 新增职责模块 |
|---|---:|---:|---|
| `scripts/dialogue/dialogue_graph.gd` | 759 | 562 | `dialogue_graph_validator.gd` |
| `scripts/interaction/pointer_navigator.gd` | 738 | 593 | `pointer_nav_approach.gd`, `pointer_cue_helper.gd` |
| `scripts/interaction/interaction_controller.gd` | 759 | 559 | `interaction_visibility.gd` |
| `scripts/ui/game_session.gd` | 736 | 577 | `game_session_helpers.gd` |
| `scripts/ui/journal_panel.gd` | 774 | 600 | `journal_entry_renderer.gd` |
| `scripts/actors/character_animation.gd` | 848 | 587 | `character_animation_authored.gd` |
| `scripts/actors/player/player_controller.gd` | 883 | 598 | `player_seat_handler.gd`, `player_path_follower.gd` |
| `scripts/world/companion_controller.gd` | 1,003 | 563 | `companion_navigation.gd`, `companion_follow_logic.gd`, `companion_locomotion.gd` |
| `scripts/dialogue/dialogue_controller.gd` | 1,034 | 596 | `dialogue_inspection_helper.gd`, `dialogue_author_mode.gd`, `dialogue_read_tracker.gd`, `dialogue_presentation_helper.gd` |
| `scripts/ui/settings_panel.gd` | 1,149 | 590 | `settings_controls_builder.gd`, `settings_options_catalog.gd` |
| `scripts/ui/dialogue_panel.gd` | 1,717 | 597 | `dialogue_panel_layout.gd`, `dialogue_portrait_view.gd`, `dialogue_choice_view.gd`, `dialogue_panel_style.gd`, `dialogue_panel_input.gd` |

## 5. 验证证据摘要

- 空间蓝图与重叠：`campus_spatial_blueprint.py --check`（3 floors, 22 rooms/bays, 0 overlaps）、`check_spatial_overlap.py --strict`（0 buried, 0 suspect）、`entry_walk_clearance.py`（14 walks, 0 blocked）、`location_exit_matrix.py --check`（52 exits, 0 static failures）。
- 代码与资源门禁：`gdparse` 0 错、`check_gdscript_quality.py --inventory`（`scripts/` 下 0 项）、`check_ui_palette.py`、`check_ui_literals.py`、`check_agent_docs.py`、`check_docs_index.py`、`check_test_registration.py`、`repo_size.py --check`、`godot_sidecars.py --check`。
- Godot 4.7.2 无头回归：`school_spatial_architecture_test.gd`、`school_rooms_test.gd`、`school_expansion_test.gd`、`dream_annex_test.gd`、`playground_art_slice_test.gd`、`arrival_heading_test.gd`、`location_art_test.gd`、`camera_occluder_audit_test.gd`、`dialogue_*_test.gd`、`interactions_test.gd`、`character_animation_test.gd`、`companion_*_test.gd`、`settings_regression_test.gd`、`journal_test.gd`、`navigation_test.gd`、`pointer_target_switch_test.gd`、`save_quit_test.gd` 全部通过。
