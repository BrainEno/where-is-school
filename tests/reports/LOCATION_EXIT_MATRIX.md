# Location exit matrix（全出口矩阵）

| 字段 | 值 |
|---|---|
| 关联 Issue | #470 |
| 生成命令 | `python3 tools/location_exit_matrix.py`（`--check` 校验本文件未过期） |
| 出口总数 | 54（含 1 个里程碑终点，不发生位移） |
| 静态检查失败 | 0 |
| 带 required_flag 的出口 | 9 |
| 数据来源 | `data/story/locations.json` + 各地点 `.tscn` 文本（`tools/scene_connections.py` 同款解析） |

## 证据级别（列的含义）

- **静态**：本工具从场景文件直接读出并判定——节点路径、出口 ID、目标/生成点、
  朝向声明、热区（`location_exit.tscn` 的 Area3D）、outline 路径（场景文件内可解析的部分）、
  往返边。逐行结果就是本表的「结果」列。
- **运行时（引擎解析）**：`tests/location_exit_matrix_test.gd`（godot-ci `run_check location_exit_matrix`）
  在 Godot 4.7.2 中实例化每个地点：outline 路径穿过实例子场景后的真实网格存在且可见、
  碰撞体在位、目标场景与生成点可载入；随后在真实主场景里让玩家站到每个出口前，
  断言朝向选中 → 高亮出现 → 鼠标 override 选中同一目标 → 离开射程后提示消失，
  并走 E 键唯一激活路径（`request_activation`）真实开门位移（含二次触发防抖）。
  该测试失败时，失败信息带完整节点路径与出口 ID。
- **已有配套**：`connection_symmetry_test.py`（往返，0 豁免）、
  `entry_facing_test.gd`（全量朝向声明 + 10 个实测到达探针）、
  `arrival_heading_test.gd`（全量到达朝向在引擎中对回程门复测）、
  `location_transition_test.gd`（每个出口的真实位移/落地/可行走/回程标记）、
  `location_art_test.gd`（导航可达 + outline 路径解析）、
  `interaction_hover_test.gd`（指针/朝向/E 契约与两扇真实门）、
  `doorway_watch_test.gd`（被挡出口的拒绝与看守）、`opening_flow_test.gd`（里程碑卡片）。
- **人工**：正常游戏镜头下提示的观感、被墙遮挡的热区——见 PR 人工验收清单。

## 汇总

按地点：alley 2、archive 1、classroom 1、computer_room 1、container_yard 2、corridor 16、front_yard 5、gym 1、laboratory 1、north_grove 3、plan_room 1、playground 7、port 1、principal_office 1、projection_room 1、residential 2、restroom 1、restroom_02 1、restroom_03 1、site_interior 1、staff_office 1、street 2、vacant_office 1

## 全部出口

| 源地点 | 节点路径 | 出口 ID | 目标地点 / spawn | 入口朝向 | 交互热区 | outline_paths（静态解析） | 往返 | 对应测试 | 结果 |
|---|---|---|---|---|---|---|---|---|---|
| alley | `Interactables/BackToCourtyard` | alley_back_to_courtyard | residential / FromAlley | entry_facing | Area3D r=1.4 | 4 path(s): 4 static, 0 runtime, 0 dangling | yes | location_exit_matrix（运行时）+ connection_symmetry + location_transition | ✅ |
| alley | `Interactables/ToPlayground` | alley_to_playground | playground / FromAlley | entry_facing | Area3D r=1.6 | 3 path(s): 3 static, 0 runtime, 0 dangling | yes | location_exit_matrix（运行时）+ connection_symmetry + location_transition | ✅ |
| archive | `Interactables/BackToCorridor` | archive_to_corridor | corridor / FromArchive | rotation only (0.0, 180.0, 0.0) | Area3D r=1.42 | 2 path(s): 0 static, 2 runtime, 0 dangling | yes | location_exit_matrix（运行时）+ connection_symmetry + location_transition | ✅ |
| classroom | `Interactables/ClassroomDoor` | classroom_door | corridor / FromClassroom | rotation only (0.0, -90.0, 0.0) | Area3D r=1.15 flag=class_dismissed | 1 path(s): 0 static, 1 runtime, 0 dangling | yes | location_exit_matrix（运行时）+ connection_symmetry + location_transition | ✅ |
| computer_room | `Interactables/BackToCorridor` | computer_room_to_corridor | corridor / FromComputerRoom | rotation only (0.0, 180.0, 0.0) | Area3D r=1.42 | 2 path(s): 0 static, 2 runtime, 0 dangling | yes | location_exit_matrix（运行时）+ connection_symmetry + location_transition | ✅ |
| container_yard | `Interactables/BackToPlayground` | cy_back_to_playground | playground / FromContainerYard | entry_facing | Area3D r=1.4 | 1 path(s): 1 static, 0 runtime, 0 dangling | yes | location_exit_matrix（运行时）+ connection_symmetry + location_transition | ✅ |
| container_yard | `Interactables/ToPort` | cy_to_port | port / FromContainerYard | entry_facing | Area3D r=1.4 | 1 path(s): 1 static, 0 runtime, 0 dangling | yes | location_exit_matrix（运行时）+ connection_symmetry + location_transition | ✅ |
| corridor | `Interactables/BackToClassroom` | back_to_classroom | classroom / FromCorridor | rotation only (0.0, 90.0, 0.0) | Area3D r=1.0 | 2 path(s): 0 static, 2 runtime, 0 dangling | yes | location_exit_matrix（运行时）+ connection_symmetry + location_transition | ✅ |
| corridor | `Interactables/EntranceToStreet` | teaching_entrance_to_street | front_yard / FromCorridor | entry_facing | Area3D r=1.2 | 8 path(s): 0 static, 8 runtime, 0 dangling | yes | location_exit_matrix（运行时）+ connection_symmetry + location_transition | ✅ |
| corridor | `Interactables/BlockNorthToYard` | block_north_to_yard | front_yard / FromBlockNorth | entry_facing | Area3D r=1.2 | 8 path(s): 0 static, 8 runtime, 0 dangling | yes | location_exit_matrix（运行时）+ connection_symmetry + location_transition | ✅ |
| corridor | `Interactables/HiddenGroveDoor` | corridor_to_grove | north_grove / FromCorridor | entry_facing | Area3D r=1.2 | 2 path(s): 0 static, 2 runtime, 0 dangling | yes | location_exit_matrix（运行时）+ connection_symmetry + location_transition | ✅ |
| corridor | `Interactables/YardDoor` | to_schoolyard | playground / FromCorridor | entry_facing | Area3D r=1.4 | 2 path(s): 0 static, 2 runtime, 0 dangling | yes | location_exit_matrix（运行时）+ connection_symmetry + location_transition | ✅ |
| corridor | `Interactables/LaboratoryDoor` | to_laboratory | laboratory / FromCorridor | entry_facing | Area3D r=1.35 | 3 path(s): 0 static, 3 runtime, 0 dangling | yes | location_exit_matrix（运行时）+ connection_symmetry + location_transition | ✅ |
| corridor | `Interactables/OfficeDoor` | to_staff_office | staff_office / FromCorridor | rotation only (0.0, -12.0, 0.0) | Area3D r=1.42 | 3 path(s): 0 static, 3 runtime, 0 dangling | yes | location_exit_matrix（运行时）+ connection_symmetry + location_transition | ✅ |
| corridor | `Interactables/RestroomDoor` | to_restroom | restroom / FromCorridor | rotation only (0.0, 90.0, 0.0) | Area3D r=1.42 | 3 path(s): 0 static, 3 runtime, 0 dangling | yes | location_exit_matrix（运行时）+ connection_symmetry + location_transition | ✅ |
| corridor | `Interactables/ArchiveDoor` | to_archive | archive / FromCorridor | rotation only (0.0, 12.0, 0.0) | Area3D r=0.36 flag=annex.archive.aligned | 2 path(s): 0 static, 2 runtime, 0 dangling | yes | location_exit_matrix（运行时）+ connection_symmetry + location_transition | ✅ |
| corridor | `Interactables/PlanRoomDoor` | to_plan_room | plan_room / FromCorridor | rotation only (0.0, 12.0, 0.0) | Area3D r=0.36 flag=annex.plan_room.aligned | 2 path(s): 0 static, 2 runtime, 0 dangling | yes | location_exit_matrix（运行时）+ connection_symmetry + location_transition | ✅ |
| corridor | `Interactables/ProjectionRoomDoor` | to_projection_room | projection_room / FromCorridor | rotation only (0.0, 12.0, 0.0) | Area3D r=0.36 flag=annex.projection_room.aligned | 2 path(s): 0 static, 2 runtime, 0 dangling | yes | location_exit_matrix（运行时）+ connection_symmetry + location_transition | ✅ |
| corridor | `Interactables/ComputerRoomDoor` | to_computer_room | computer_room / FromCorridor | rotation only (0.0, 12.0, 0.0) | Area3D r=0.36 flag=annex.computer_room.aligned | 2 path(s): 0 static, 2 runtime, 0 dangling | yes | location_exit_matrix（运行时）+ connection_symmetry + location_transition | ✅ |
| corridor | `Interactables/VacantOfficeDoor` | to_vacant_office | vacant_office / FromCorridor | rotation only (0.0, 12.0, 0.0) | Area3D r=0.36 flag=annex.vacant_office.aligned | 2 path(s): 0 static, 2 runtime, 0 dangling | yes | location_exit_matrix（运行时）+ connection_symmetry + location_transition | ✅ |
| corridor | `Interactables/PrincipalOfficeDoor` | to_principal_office | principal_office / FromCorridor | rotation only (0.0, 12.0, 0.0) | Area3D r=0.36 flag=annex.principal_office.aligned | 2 path(s): 0 static, 2 runtime, 0 dangling | yes | location_exit_matrix（运行时）+ connection_symmetry + location_transition | ✅ |
| corridor | `Interactables/Restroom02Door` | to_restroom_02 | restroom_02 / FromCorridor | rotation only (0.0, -90.0, 0.0) | Area3D r=1.38 | 3 path(s): 0 static, 3 runtime, 0 dangling | yes | location_exit_matrix（运行时）+ connection_symmetry + location_transition | ✅ |
| corridor | `Interactables/Restroom03Door` | to_restroom_03 | restroom_03 / FromCorridor | rotation only (0.0, -90.0, 0.0) | Area3D r=1.38 | 3 path(s): 0 static, 3 runtime, 0 dangling | yes | location_exit_matrix（运行时）+ connection_symmetry + location_transition | ✅ |
| front_yard | `Interactables/BackInside` | front_yard_back_inside | corridor / FromTeachingEntrance | entry_facing | Area3D r=1.25 | 8 path(s): 0 static, 8 runtime, 0 dangling | yes | location_exit_matrix（运行时）+ connection_symmetry + location_transition | ✅ |
| front_yard | `Interactables/ToStreet` | front_yard_to_street | street / FromCorridor | entry_facing | Area3D r=1.25 | 2 path(s): 2 static, 0 runtime, 0 dangling | yes | location_exit_matrix（运行时）+ connection_symmetry + location_transition | ✅ |
| front_yard | `Interactables/ToNorthGrove` | front_yard_to_grove | north_grove / FromFrontYard | entry_facing | Area3D r=1.1 | 2 path(s): 2 static, 0 runtime, 0 dangling | yes | location_exit_matrix（运行时）+ connection_symmetry + location_transition | ✅ |
| front_yard | `Interactables/BlockNorthInside` | front_yard_north_inside | corridor / FromBlockNorth | entry_facing | Area3D r=1.25 | 8 path(s): 0 static, 8 runtime, 0 dangling | yes | location_exit_matrix（运行时）+ connection_symmetry + location_transition | ✅ |
| front_yard | `Interactables/ToGym` | front_yard_to_gym | gym / FromFrontYard | entry_facing | Area3D r=1.4 | 2 path(s): 2 static, 0 runtime, 0 dangling | yes | location_exit_matrix（运行时）+ connection_symmetry + location_transition | ✅ |
| gym | `Interactables/ToFrontYard` | gym_to_front_yard | front_yard / FromGym | entry_facing | Area3D r=1.25 | 2 path(s): 2 static, 0 runtime, 0 dangling | yes | location_exit_matrix（运行时）+ connection_symmetry + location_transition | ✅ |
| laboratory | `Interactables/BackToCorridor` | laboratory_to_corridor | corridor / FromLaboratory | rotation only (0.0, 180.0, 0.0) | Area3D r=1.35 | 3 path(s): 0 static, 3 runtime, 0 dangling | yes | location_exit_matrix（运行时）+ connection_symmetry + location_transition | ✅ |
| north_grove | `Interactables/ToFrontYard` | north_grove_to_front_yard | front_yard / FromGrove | entry_facing | Area3D r=1.0 | 2 path(s): 2 static, 0 runtime, 0 dangling | yes | location_exit_matrix（运行时）+ connection_symmetry + location_transition | ✅ |
| north_grove | `Interactables/ToPlayground` | north_grove_to_playground | playground / FromGrove | entry_facing | Area3D r=1.3 | 2 path(s): 2 static, 0 runtime, 0 dangling | yes | location_exit_matrix（运行时）+ connection_symmetry + location_transition | ✅ |
| north_grove | `Interactables/ToCorridor` | north_grove_to_corridor | corridor / FromNorthGrove | entry_facing | Area3D r=1.15 | 1 path(s): 1 static, 0 runtime, 0 dangling | yes | location_exit_matrix（运行时）+ connection_symmetry + location_transition | ✅ |
| plan_room | `Interactables/BackToCorridor` | plan_room_to_corridor | corridor / FromPlanRoom | rotation only (0.0, 90.0, 0.0) | Area3D r=1.42 | 2 path(s): 0 static, 2 runtime, 0 dangling | yes | location_exit_matrix（运行时）+ connection_symmetry + location_transition | ✅ |
| playground | `Interactables/BackToAlley` | pg_back_to_alley | alley / FromPlayground | entry_facing | Area3D r=1.8 | 3 path(s): 3 static, 0 runtime, 0 dangling | yes | location_exit_matrix（运行时）+ connection_symmetry + location_transition | ✅ |
| playground | `Interactables/BackToCorridor` | pg_to_corridor | corridor / FromSchoolyard | entry_facing | Area3D r=1.6 | 2 path(s): 2 static, 0 runtime, 0 dangling | yes | location_exit_matrix（运行时）+ connection_symmetry + location_transition | ✅ |
| playground | `Interactables/FarGap` | pg_gap_in_fence | — | n/a (milestone) | Area3D r=1.8 | 1 path(s): 1 static, 0 runtime, 0 dangling | milestone | location_exit_matrix（运行时仅选中）+ opening_flow（卡片） | ✅ |
| playground | `Interactables/SiteGate` | pg_site_gate | site_interior / FromPorch | rotation only (0.0, 90.0, 0.0) | Area3D r=1.8 flag=site_gate_key | 2 path(s): 0 static, 2 runtime, 0 dangling | yes | location_exit_matrix（运行时）+ connection_symmetry + location_transition | ✅ |
| playground | `Interactables/SiteClimb` | pg_site_climb | site_interior / FromPorch | rotation only (0.0, 90.0, 0.0) | Area3D r=1.6 | 1 path(s): 0 static, 1 runtime, 0 dangling | yes | location_exit_matrix（运行时）+ connection_symmetry + location_transition | ✅ |
| playground | `Interactables/ToContainerYard` | pg_container_yard | container_yard / FromPlayground | entry_facing | Area3D r=1.6 | 1 path(s): 1 static, 0 runtime, 0 dangling | yes | location_exit_matrix（运行时）+ connection_symmetry + location_transition | ✅ |
| playground | `Interactables/ToNorthGrove` | playground_to_grove | north_grove / FromPlayground | entry_facing | Area3D r=1.3 | 2 path(s): 2 static, 0 runtime, 0 dangling | yes | location_exit_matrix（运行时）+ connection_symmetry + location_transition | ✅ |
| port | `Interactables/BackToContainerYard` | port_back_to_container_yard | container_yard / FromPort | entry_facing | Area3D r=1.4 | 1 path(s): 1 static, 0 runtime, 0 dangling | yes | location_exit_matrix（运行时）+ connection_symmetry + location_transition | ✅ |
| principal_office | `Interactables/BackToCorridor` | principal_office_to_corridor | corridor / FromPrincipalOffice | rotation only (0.0, 180.0, 0.0) | Area3D r=1.42 | 2 path(s): 0 static, 2 runtime, 0 dangling | yes | location_exit_matrix（运行时）+ connection_symmetry + location_transition | ✅ |
| projection_room | `Interactables/BackToCorridor` | projection_room_to_corridor | corridor / FromProjectionRoom | rotation only (0.0, 90.0, 0.0) | Area3D r=1.42 | 2 path(s): 0 static, 2 runtime, 0 dangling | yes | location_exit_matrix（运行时）+ connection_symmetry + location_transition | ✅ |
| residential | `Interactables/BackToStreet` | res_back_to_street | street / FromResidential | entry_facing | Area3D r=1.4 | 17 path(s): 17 static, 0 runtime, 0 dangling | yes | location_exit_matrix（运行时）+ connection_symmetry + location_transition | ✅ |
| residential | `Interactables/AlleyEnd` | res_alley_end | alley / FromCourtyard | entry_facing | Area3D r=1.6 | 4 path(s): 4 static, 0 runtime, 0 dangling | yes | location_exit_matrix（运行时）+ connection_symmetry + location_transition | ✅ |
| restroom | `Interactables/BackToCorridor` | restroom_to_corridor | corridor / FromRestroom | rotation only (0.0, -90.0, 0.0) | Area3D r=1.42 | 2 path(s): 0 static, 2 runtime, 0 dangling | yes | location_exit_matrix（运行时）+ connection_symmetry + location_transition | ✅ |
| restroom_02 | `Interactables/BackToCorridor` | restroom_02_to_corridor | corridor / FromRestroom02 | rotation only (0.0, 90.0, 0.0) | Area3D r=1.42 | 2 path(s): 0 static, 2 runtime, 0 dangling | yes | location_exit_matrix（运行时）+ connection_symmetry + location_transition | ✅ |
| restroom_03 | `Interactables/BackToCorridor` | restroom_03_to_corridor | corridor / FromRestroom03 | rotation only (0.0, 90.0, 0.0) | Area3D r=1.42 | 2 path(s): 0 static, 2 runtime, 0 dangling | yes | location_exit_matrix（运行时）+ connection_symmetry + location_transition | ✅ |
| site_interior | `Interactables/PorchDoor` | site_interior_porch_door | playground / FromSite | entry_facing | Area3D r=1.4 flag=site_gate_key | 2 path(s): 2 static, 0 runtime, 0 dangling | yes | location_exit_matrix（运行时）+ connection_symmetry + location_transition | ✅ |
| staff_office | `Interactables/BackToCorridor` | staff_office_to_corridor | corridor / FromStaffOffice | rotation only (0.0, 180.0, 0.0) | Area3D r=1.42 | 2 path(s): 0 static, 2 runtime, 0 dangling | yes | location_exit_matrix（运行时）+ connection_symmetry + location_transition | ✅ |
| street | `Interactables/BackToSchool` | street_back_to_school | front_yard / FromStreet | entry_facing | Area3D r=1.25 | 2 path(s): 2 static, 0 runtime, 0 dangling | yes | location_exit_matrix（运行时）+ connection_symmetry + location_transition | ✅ |
| street | `Interactables/ToResidential` | street_to_residential | residential / FromStreet | entry_facing | Area3D r=1.5 | 16 path(s): 16 static, 0 runtime, 0 dangling | yes | location_exit_matrix（运行时）+ connection_symmetry + location_transition | ✅ |
| vacant_office | `Interactables/BackToCorridor` | vacant_office_to_corridor | corridor / FromVacantOffice | rotation only (0.0, 90.0, 0.0) | Area3D r=1.42 | 2 path(s): 0 static, 2 runtime, 0 dangling | yes | location_exit_matrix（运行时）+ connection_symmetry + location_transition | ✅ |

静态失败明细：无（全部出口通过本工具的静态检查）。

## 已知边界

- outline 路径进入 GLB/子场景后的网格存在性与可见性由运行时测试判定，本表标 `runtime`。
- 鼠标逐出口验证用 `InteractionController.set_mouse_override`（测试专用钩子）投到轮廓包围盒中心，
  与真实光标同一条 `get_target_at_screen_position` 射线。
- 里程碑终点不发生位移：运行时测试只验证可选中，位移卡片由 `opening_flow_test` 覆盖。
- 带 `required_flag` 的出口在矩阵运行时测试中先置位再开门（拒绝分支见 `doorway_watch_test`）。
