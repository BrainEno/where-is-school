# 《Where Is School》全项目审计报告（精简版）与后续规划

> **文档性质：** 审阅用审计文档，不属于游戏生产材料。本文件未修改任何游戏场景、脚本、对话、检视文本或资源。
> **审计对象：** 分支 `arena/031c1a9e-where-is-school`，基线 `2528b19b1747d1c3335000b3cadfd55ba6fe88b6`（`main`）。
> **审计日期：** 2026-11-29（UTC）。开始 03:59:07，最后一次核对 04:11:42，实际耗时约 12 分 35 秒。
> **完成度：** 部分完成。静态审计（地图、出口、序章流程、占位文本、命名）已完成；运行时测试、截图、Blender 检查与完整文风审计**未完成**，文中均标注为“未验证”。

---

## 1. 关键结论

1. **玩家会在序章看到占位文本。** 想象中的 B 老师课堂（`expected_b`）在 Q 的对话结束后播放，其中的选项与台词仍为 `TODO · …` 或 `待做·…`。GitHub 议题 #345（P1，OPEN）已记录此问题；CI 通过白名单放行了它。
2. **N 的入场不是“只看有没有搜书包”，但确实受书包步骤约束。** 序章步骤中，`substitute`（N 入场）在 `bag`（书包）步骤结束后才开始；`bag` 在“搜到课本”或“95 秒超时”两者之一出现时结束。运行时的实际时序未验证。
3. **序章第一段对话在句子中间截断**（`q_wake / q_who_2`，中英文都是）。
4. **后门楼梯文字是死内容。** `classroom_rear_door` 对话（含悬空楼梯）没有任何调用方，`suspended_stair.tscn` 未被任何场景放置；但 MAP_PLAN 称该设计已在 #159 撤回，两者矛盾。另有 `residential_arrival`、`street_arrival` 两段对话同样没有调用方。
5. **后巷出口的提示与目的地不一致。** 提示写“回到街上”，实际进入 `residential`。
6. **文档与代码有两处矛盾。** 实验室在 README 与术语表中写“不可达”，但其门没有任何 `required_flag`（静态结论）；MAP_PLAN §4 称 `playground/FromSchool` 未使用，但屋顶坠落实际使用了它。
7. **“集装箱区 ↔ 教学楼栅栏”的重叠是命名歧义，不是几何重叠。** 集装箱入口位于操场北侧栅栏；`playground.tscn` 中没有教学楼几何体（详见 §4.5）。

---

## 2. 范围与方法

- **静态审计（只读）：** 解析 109 个场景、12,431 个节点、52 个 `LocationExit`；核对所有出口的目标场景与出生点；比对中英文对话结构；扫描对话 ID 的调用方；统计占位文本；对 `scripts/` 与 `scenes/` 运行 gdlint。
- **对话结构对等性：** 所有对话文件的节点 ID、顺序、`next` 与选项 ID 在中英文之间完全一致（每种语言 47 段对话）。
- **未覆盖：** `AGENTS.md`（部分）、`AGENT_PROTOCOL.md`、`ARCHITECTURE.md`、`MODULE_INDEX.md`、`PLAYTEST_CHECKLIST.md` 未通读；MAP_PLAN §11 之后与 zh-CN 配对文档未核对。

---

## 3. 能力边界

| 能力 | 结果 | 说明 |
|---|---|---|
| Godot 4.7.2 编辑器构建 | **未完成** | 从源码编译，核对时仍在编译（约 1,208 个编译单元，pid 1651）。 |
| 无头运行 / 序章标志测试 | **未运行** | 依赖上一项。所有运行时结论均未验证。 |
| 游戏内截图 / 编辑器截图 | **无** | 没有可运行的游戏或编辑器，证据目录中没有截图。 |
| Blender / bpy | **阻塞** | `bpy 4.2.0` 可安装，但导入失败：缺少系统库 `libXrender.so.1`。 |
| 静态场景解析 | **完成** | 109 场景，52 出口。 |
| gdlint 4.5.0 | **完成** | 13 个文件超过 600 行（`max-file-lines`）。 |
| 对话结构对等性 | **完成** | 中英文结构一致。 |
| 占位文本统计 | **完成** | 对话与检视文本的数量在两种语言中一致。 |
| 孤立对话扫描 | **完成** | 使用标识符边界匹配。 |
| Google Drive 凭据 | **有效** | 完整证据包已上传至 Drive（见 §9）。 |

---

## 4. 关键发现

### 4.1 序章流程与 N 的入场

- 步骤顺序（`PrologueSteps.STEPS`，由 `OpeningSequence._run_opening` 线性执行）：`wake` → `q_wake` → `expectation` → `bag` → `bell` → `substitute`。每步等待前一步结束。
- `bag` 步骤每 0.25 秒（剧情时间）检查一次 `textbook_missing`，上限 `BAG_WAIT_LIMIT = 95` 秒；遇到 `skipped_class` 提前返回；超时则写入 `bag_wait_expired` 并结束。
- `substitute` 只有在 `bell` 结束后才开始；`class_dismissed` 由 `prologue.json` 中 N 的 `n_turn_2` 节点设置，并解锁教室前门。
- **结论：** N 的入场受书包步骤约束，该步骤以“搜到课本”或“95 秒超时”结束。用户担心的“必须搜书包才能进入 N 的剧情”**部分成立**：它不是纯粹的搜书包门槛，但剧情确实会卡在这一步直到条件满足或超时。运行时时序未验证。

### 4.2 占位文本（P1-01、P1-02）

- **序章：** `expected_b` 及其分支（如 `e1_n1_b`）的选项与台词为占位。例如选项 `TODO · picture B` / `待做·去想象B`，台词 `待做·「站起来」之后·…`。`story_flags.gd:174` 注释说明该课堂会在 Q 的对话后播放，普通玩家会遇到。
- **检视文本：** 22 处文本，中英文一致，分布在 8 个文件中（`container_yard`、`front_yard`、`gym`、`north_grove`、`playground`、`port`、`site_interior`、`street`）。
- **标记不统一：** zh-CN 同时使用 `待做·` 与 `TODO ·` 两种标记（P2-14）。
- **白名单：** `tools/content_placeholder_allowlist.json` 中 `issue: 345` 组登记了占位文本的哈希，使 CI 通过。检视文本是否也在 #345 范围内，未核实。

### 4.3 死内容与孤立对话（P2-05、P2-06）

- `classroom_rear_door` 对话（序章，中英文，节点 `rd_1`–`rd_3`，记录 `saw_suspended_stair`）：**没有调用方。** 代码与测试中所有 `classroom_rear_door` 引用都是**检视 ID**，二者只是同名。`suspended_stair.tscn` 未被任何场景实例化。
- `residential_arrival`、`street_arrival`：中英文各一份，**没有调用方**，可能是预留内容。
- 测试 `tests/classroom_anomaly_test.gd:470` 只检查检视文件中不得出现 `classroom_rear_door_open`，并未覆盖该死对话。

### 4.4 地图与出口

- **静态出口校验：** 52 个出口全部指向存在的场景；所有 `destination_spawn` 都存在于目标场景；每个注册地点至少有一个入口；`pg_gap_in_fence` 是有意设置的结束卡，没有目的地。
- **后门（教室）：** 有 `borrow_from_next_class` 标记的玩家会获得一次检定（`rdb_check`）；成功则经走廊离开并跳过课程。检定的成功/失败文本由代码驱动，与注释一致，无问题。
- **实验室：** `corridor.tscn` 中 `LaboratoryDoor`（`to_laboratory`）没有 `required_flag`，静态上可达；README 与术语表写“不可达”（P2-09）。
- **后巷出口（P2-07）：** `alley.tscn` 第 594–600 行 `BackToCourtyard`：`prompt.back_to_street`（“回到街上”）→ `residential.tscn` 的 `FromAlley`。
- **教学楼出口命名（P2-13）：** `teaching_entrance_to_street`（`corridor.tscn:269`）实际指向 `front_yard`。
- **出生点：** 部分出生点定义了朝向（`rotation_degrees`、`entry_facing`、`entry_walk`），部分没有。解析器中的 `world_forward` 对所有节点都是 (0,0,-1)，不能用于朝向判断，运行时朝向**未验证**（P3-19）。
- **`FromSchool` 与 `FromStair`：** `playground/FromSchool` 被 `roof_encounter.gd`（`ROOF_SPAWN`）与 `container_landing.gd` 使用，因此 MAP_PLAN §4 的“未使用”已过时（P2-08）。`residential/FromStair` 确实未被引用。

### 4.5 命名与术语：集装箱、栅栏与教学楼

用户提出的案例：**篮球场围栏后的入口通向集装箱区，是否与教学楼重叠？**

| 元素 | 位置 (x, z) | 说明 |
|---|---|---|
| `ToContainerYard` 出口 | (13.0, −18.2) | 位于 `FenceRunNorth/YardGapFlap`（北侧栅栏）；提示“从集装箱后面的铁丝网钻过去”。 |
| 集装箱 `ContainerBody` | (12.0, −15.5) | |
| 器材棚 `ShedBody` | (4.8, −16.9) | 术语表称其“背靠教学楼前的栅栏”。 |
| `ToNorthGrove` 出口 | (18.6, −17.9) | 提示“到墙尽头的小道去”。 |
| 球场节点 | — | `CourtSurface`、`CourtLine*`、`HoopNear*`，与入口同场景。 |

**结论：**

1. 集装箱入口位于北侧栅栏（`FenceRunNorth`），场景中没有名为“篮球场围栏”的节点。
2. `playground.tscn` 中没有任何教学楼节点（搜索 `TeachingBlock` / `teaching` 无结果）。场景中只有 `EstateBlockSouth`、`EstateBlockEast`，它们是住宅楼而非学校建筑。教学楼位于另一个场景（`corridor.tscn` / `teaching_block.tscn`）。
3. 因此，“教学楼前的栅栏”只存在于术语表的文字中，**没有几何重叠的证据**。真正的问题是命名歧义（P2-12）。运行时的视觉重叠**未验证**。
4. 器材棚、器材室、杂物室、更衣室之间的命名也冲突（P2-11）。术语表自己说器材棚与器材室是两间屋，但 `front_yard.json`（zh-CN）第 30 行写“器材室的铁门关着”。

### 4.6 工程

- gdlint：13 个文件超过 600 行（P2-15），包括 `dialogue_panel.gd`（1658）、`settings_panel.gd`（1125）、`dialogue_controller.gd`（961）、`player_controller.gd`（929）等。
- Godot 编辑器构建：未完成，无可用二进制；构建使用了临时 `pkg-config` 桩（仅在沙箱临时目录中）。
- Blender：`bpy` 导入失败（P3-20，环境问题）。

---

## 5. 问题清单

级别：P0 阻塞发布或软锁；P1 核心路径上玩家可见的缺陷；P2 实质缺陷或文档矛盾；P3 次要或环境问题。**本表中所有“静态”结论均未经运行时验证，除非特别说明。**

| ID | 级别 | 问题 | 位置 | 工作量 | 风险 |
|---|---|---|---|---|---|
| P0 | — | **未发现已确认的 P0**（未验证运行时，无软锁或崩溃证据） | — | — | — |
| P1-01 | P1 | 想象 B 课堂仍显示 TODO/待做 占位 | `prologue.json` 的 `expected_b` 及分支（中英文） | M（需作者写文案） | M |
| P1-02 | P1 | 8 个地点的检视文本仍为占位 | `data/inspections/{en,zh-CN}/` 中 8 个文件，22 处 | M | M |
| P1-03 | P1 | N 的入场受书包步骤约束（搜书或 95 秒超时） | `prologue_steps.gd`、`prologue_beats.gd`（`bag()`）、`opening_sequence.gd` | S–M（设计决定） | M |
| P1-04 | P1 | 序章第一段对话句子截断（中英文） | `prologue.json` `q_wake/q_who_2` | S（需作者补全） | L |
| P2-05 | P2 | 死对话 `classroom_rear_door` 与未放置的 `suspended_stair.tscn` | 序章对话（中英文）；`classroom_art/suspended_stair.tscn` | S | L |
| P2-06 | P2 | 孤立对话 `residential_arrival`、`street_arrival` | `residential.json`、`street.json`（中英文） | S | L |
| P2-07 | P2 | 后巷出口提示“回到街上”，实际进入 residential | `alley.tscn` 594–600；`locale/*.json:55` | S | L |
| P2-08 | P2 | MAP_PLAN §4 称 `FromSchool` 未使用，但屋顶坠落在用 | `docs/MAP_PLAN.md` §4 | S | L |
| P2-09 | P2 | 实验室文档写“不可达”，门无标记（静态） | `corridor.tscn` 371–380；README；术语表 | S | M |
| P2-10 | P2 | 术语表检视文件数过时（写 21，实际 23） | `docs/GLOSSARY.md:111` | S | L |
| P2-11 | P2 | 器材棚 / 器材室 / 杂物室 / 更衣室 命名冲突 | `front_yard.json`（zh-CN）第 30 行；术语表第 47 行 | M（需所有者决定） | M |
| P2-12 | P2 | 集装箱入口与教学楼栅栏：命名歧义，未发现几何重叠 | `playground.tscn`；术语表第 47 行 | S（文档）/ M（若改名） | L |
| P2-13 | P2 | `teaching_entrance_to_street` 实际指向 `front_yard` | `corridor.tscn:269` | S | L |
| P2-14 | P2 | zh-CN 同时使用 `待做·` 与 `TODO ·` 两种标记 | zh-CN 检视与对话文件 | S | L |
| P2-15 | P2 | 13 个 GDScript 文件超过 600 行 | §4.6 所列文件 | M–L | M |
| P2-16 | P2 | 文风审计未完成，“机器感”文本未评估 | 全部叙事文本 | M | — |
| P2-17 | P2 | 运行时未验证：无无头运行、无截图 | — | M | — |
| P3-18 | P3 | 术语表 `north_grove` 行的 id 列混入中文 | `docs/GLOSSARY.md` | S | L |
| P3-19 | P3 | 出生点朝向数据不一致 | 17 个以上场景 | M | L |
| P3-20 | P3 | Blender 运行时被系统库阻塞（`libXrender.so.1`） | 环境 | S | L |

---

## 6. 后续规划

- **阶段 A：消除玩家可见的占位（所有者主导）。** P1-01、P1-02、P1-04。由所有者写定文案；移除白名单中的 #345 条目；统一占位标记（P2-14）。
- **阶段 B：决定 N 的入场方式（设计）。** P1-03。可选方案：(a) N 在铃声后入场，不再等待书包；(b) 保留书包门槛，但去掉 95 秒超时；(c) 保持现状并写明。选定后做无头运行验证。
- **阶段 C：清理死内容，校正文档（小工作量）。** P2-05、P2-06、P2-08、P2-09、P2-10、P3-18。删除或接入孤立对话；修正 MAP_PLAN §4 与术语表计数；确定实验室可达性。
- **阶段 D：命名与提示（中等工作量）。** P2-07、P2-11、P2-12、P2-13。每个房间只保留一个正式名称；修正后巷提示；处理 `teaching_entrance_to_street` 的命名或目的地。
- **阶段 E：验证与工程（中到大工作量）。** 完成 Godot 构建（C1）；做序章无头运行，验证标志与 N 的时序（P1-03）；在真实游戏中截图；拆分超过 600 行的文件（P2-15）；如需 Blender，修复 bpy 导入（P3-20）。

---

## 7. 自动化测试建议

1. **占位文本门禁：** 非白名单的对话与检视文本中出现 `TODO` 或 `待做` 即失败。清空 `issue: 345` 组后即可启用。
2. **孤立对话检查：** 对话 ID 无调用方即失败。须使用精确的标识符匹配，不能使用子串搜索（子串搜索曾误判 `classroom_rear_door`）。
3. **未放置场景检查：** `scenes/environment/props/` 下的 `.tscn` 未被实例化即失败（会捕获 `suspended_stair.tscn`）。
4. **出口提示与目的地一致性：** 每个 `LocationExit` 的提示地名须与目的地地点名称一致（会捕获 P2-07 与 P2-13）。
5. **截断检查：** 对话文本未以句末标点结束即提示（会捕获 P1-04；属启发式检查，需作者复核）。
6. **序章无头测试（需 Godot 构建）：** 分别在“未搜书”与“搜到书”两种情况下运行步骤链，断言 N 的入场时间（P1-03）。
7. **文档计数检查：** 术语表中的数量与 `ls data/inspections/<locale>` 一致（会捕获 P2-10）。

---

## 8. 自评与局限

- **做得好的部分：** 在无法运行时坚持静态证据；核实了后门文字的死内容问题；修正了自己一处错误（最初误称英文 gym 有占位而中文没有，经核对两种语言数量一致）。
- **不足：**
  - 没有运行时证据：Godot 构建未完成，没有无头测试，没有截图。
  - 文风审计未完成，“机器感文本”部分未覆盖。
  - 多份规范与架构文档未通读。
  - 用户关于 N 入场的疑问只能依据源码回答。
- **可信度：** 对静态结论（出口、占位、死内容、对话结构）信心较高，且可复现；对命名结论信心中等；对游戏的实际体验不作判断。

---

## 9. 证据位置

完整证据包（脚本、对话导出、构建日志、CSV 清单、完整 20 条问题登记表）已上传至 Google Drive：

- 文件夹 `Where Is School / Project Audits`：https://drive.google.com/drive/folders/1x14hO3v38iPdMT63WF4JTzN4VziJLoRN
- 证据压缩包：https://drive.google.com/file/d/1PDoU1SRaNtqknlmtfCx9sNelKXtuZL7w/view
- 问题登记表（CSV）：https://drive.google.com/file/d/1FPSlIOlty1DGmm_sCLPv7cUImBQHG-y3/view
- 完整英文报告（PDF）：https://drive.google.com/file/d/1wQac7z4kAgp7aHtx-afk-uTijiOwqOcR/view

本 PR 不包含任何代码文件，证据包不在仓库中。

---

## 10. 需要所有者决定的事项

1. N 的入场：采用 §6 阶段 B 的哪一种方案？
2. 实验室：应当可达还是不可达？文档与门需要统一。
3. 器材室与器材棚：是否合并？统一使用哪个名称？
4. 死内容：`classroom_rear_door` 对话、`suspended_stair.tscn`、`residential_arrival`、`street_arrival` 删除还是保留？
5. 后巷出口：提示与目的地不一致，应改提示（文案由所有者撰写）还是改目的地？
6. 所有占位文本与截断句子的文案：由所有者撰写（依照 `AGENTS.md`，新增文案归所有者所有）。

---

## 11. AGENT EXECUTION SIGNATURE

- **Agent：** Arena.ai Agent Mode
- **模型名称与版本：** 平台未显示，无法核实
- **分支：** `arena/031c1a9e-where-is-school`（仅使用此分支；未切换、未合并、未关闭其他 PR）
- **基线 SHA：** `2528b19b1747d1c3335000b3cadfd55ba6fe88b6`
- **开始时间（UTC）：** 2026-11-29 03:59:07；**最后核对：** 04:11:42；**实际耗时：** 约 12 分 35 秒
- **官方文件修改：** 无（游戏场景、脚本、对话、检视文本与资源均未改动）
- **运行时状态：** Godot 构建未完成；未进行无头运行；无截图；bpy 导入失败
- **未验证项：** 所有运行时、时序、朝向、视觉重叠与实验室可达性结论；完整文风审计；AGENTS.md、AGENT_PROTOCOL.md、ARCHITECTURE.md、MODULE_INDEX.md、PLAYTEST_CHECKLIST.md 未通读
