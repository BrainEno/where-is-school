# Where Is School — 关键审查报告与后续规划（PR 审核稿）

| 字段 | 值 |
|---|---|
| 项目 | Where Is School（Godot 4.7.2 叙事探索） |
| 仓库 | https://github.com/BrainEno/where-is-school |
| 审计分支 | `arena/3a25c7e7-where-is-school` |
| 基线 HEAD | `2528b19b1747d1c3335000b3cadfd55ba6fe88b6` |
| 审计时间 | 2026-11-29 04:08:01 → 约 04:39 UTC（约 31 分钟） |
| 本 PR 范围 | **仅本文档**（审查结论 + 路线图）；不含任何代码/场景/数据修改 |
| 完整证据包 | Google Drive `Where Is School / Project Audits/`（完整 16 章报告 MD/PDF、54 文件截图证据 ZIP、问题 CSV） |

---

## 1. 执行摘要

Where Is School 的架构成熟度**显著高于典型独立原型**：地点切换是带 pre-flight/commit 的事务、序章以 flag 驱动可断点续玩、高亮单一所有者、内容占位符有专门 release 门禁、文档与测试密度高。静态交叉验证确认：

- **23** 个已注册地点、**52** 条场景连接、**116** 个可交互物、**57** 个出生点
- 连接图除里程碑终点（`FarGap`）外**双向闭合**
- Python 测试面可跑部分大面积通过；`check_content_placeholders --release` **真实阻断**

同时确认四类会直接影响体验与发布的问题（见 §3）。**本环境无法运行 Godot/Blender**（网络白名单阻止官方二进制 302 下载，apt 不可达），故运行时行为均标「静态验证」；截图证据全部来自仓库 CI/历史 capture，**非本 Agent 实时截取**。

**总体判断**：可继续作为长期开发基线。优先修复朝向连续性与占位文本，再推进序章触发重构与命名统一，能以较低风险显著提升空间可信度与成品感。

---

## 2. 审计方法与证据边界

| 做了什么 | 怎么做的 | 可信度 |
|---|---|---|
| 地点/出口/出生/交互全量清点 | 解析 `locations.json` + 全部 `*.tscn` 实例化节点 | 高（可复算） |
| 序章与 N 入场机制 | 精读 `prologue_steps.gd` / `prologue_beats.gd` / `opening_sequence.gd` | 高（逻辑已读通） |
| 朝向连续性 | 52 出口 × 目标 spawn 朝向表 × `ARCHITECTURE §5h` | 静态；手感未跑 |
| 空间/集装箱入口 | 坐标 + 场景独立性 + 围网缺口节点 | 静态；可发现性未实测 |
| 文本 AI 痕迹与占位 | 经典模式扫描 + `tools/check_content_placeholders.py` 实跑 | 门禁输出为实跑结果 |
| 测试面 | 批跑可用 Python 测试；gd 测试需引擎未跑 | 部分实跑 |
| 截图 | 仓库 `docs/screenshots` + `map_art` 复制入证据包并编号索引 | CI 真实帧；非本 Agent 新截 |

**明确未做**：未修改 `scenes/` / `scripts/` / `data/` / `docs/` 正文；未切换分支；未合并他人 PR；未编造运行结果或截图。

---

## 3. 关键问题（按优先级）

### 3.1 P1 — 应优先处理

#### TRANS-001｜10 个在用出生点继承上一场景朝向

- **现象**：目标 spawn 无 `entry_facing`、`rotation_degrees` 为单位朝向时，`LocationHost` 按单位 basis 落位，**保留上一场景 facing**。
- **影响路径**（静态表，10 条在用）：小巷回程、集装箱堆场双向、港口、居民楼、街上回校、工地出口、实验室入口等——玩家可能背对入口出生、看似从错误方向进入、或出生即撞墙。
- **证据**：`scripts/.../location_host.gd` `_place_player`；出口 `destination_spawn` 静态全表；`docs/ARCHITECTURE.md §5h` **官方已承认该转换未完成**。
- **修复**：为 10 处 Marker3D 设 `rotation` 或 `metadata/entry_facing = true`；新增 CI 断言（见 §5 TECH-001）。
- **验收**：每条在用边目标 facing 与期望方向夹角达标；ENTRY-FACING 测试绿。
- **工作量**：0.5–1 人日｜风险低（纯元数据/朝向，不改玩法逻辑）

#### STORY-001｜N 入场被书包步最长阻塞 95 秒（隐形软门槛）

- **实测机制（代码）**：步骤序 `wake → q_wake → expectation → bag → bell → substitute`；`PrologueBeats.BAG_WAIT_LIMIT = 95.0`。
- **不翻书包时**：`bag` 步等待 `textbook_missing` 消除，最长 95 秒故事时间后走 `bag_wait_expired`，**铃声与 N 入场随后自动发生**——书包不是硬锁，但是**会卡住主线近一分半且无环境提示**。
- **玩家预期**：应能自由探索/触发铃声，而不是「被书包步骤卡住」。
- **修复（方案 A，低风险，推荐先做）**：
  1. `bag` 与后续可并行：超时前若玩家已离开教室/接近门口，可提前收束等待；
  2. `BAG_WAIT_LIMIT` 缩到 **35–45s**；
  3. 等待期间加环境提示（桌面高亮、Q 台词、「上课铃快响了」类 cue）。
- **修复（方案 B，深度，依赖 A 验证）**：自由期 `ambient_director`——玩家在教室/走廊自由活动时由环境事件驱动铃声与 N，而不是步进器死等。
- **验收**：不翻书包约 40s 内铃响 N 入；旧存档 flag 断点可续；`n_arrived` 防重入不回归。
- **工作量**：方案 A 约 1 人日｜风险中（存档兼容需测）

#### TEXT-004｜242 个占位字段阻断 release（20/69 JSON）

- **实跑输出**：
  ```
  CONTENT_PLACEHOLDERS_RELEASE_BLOCKED: 242 placeholder field(s) in 20 of 69 JSON files
  ```
- **玩家可见重灾区**：想象课 `expected_b` **47/53** 节点正文 + **40** 个选项仍为「待做·…」；`q_wake`「去想象B / 不去想」两关键选项也是占位——**主线可选内容直接穿帮**。
- **修复**：按既有 issue 线（#345/#346/#412/#431）分批清零；想象课选项可先下线或换安全文案，避免占位进玩家路径。
- **验收**：`check_content_placeholders --release` 绿，或占位选项从可达路径移除。
- **工作量**：内容批处理（依赖作者）｜风险低（代码侧）

#### TEXT-001｜想象课/关键选项占位（与 TEXT-004 同源，单独跟踪玩家路径）

- **范围**：`prologue.json` 对白层；不改 B 台词正文（author-final 边界）。
- **修复选项**：作者回填正式文案，或临时禁用/改写选项分支使玩家不可达占位。
- **验收**：玩家路径上 0 占位；release 门禁与体验一致。

#### TEXT-003｜后门元规则句破坏沉浸

- **原文（zh）**：「这扇门从来不会打开，除非使用的手段。」
- **问题**：向玩家解释游戏规则的元腔，无观察对象；en 同类问题。
- **修复**：改为环境/角色视角的检视文案（完整对照见完整报告 §9.2）；**须作者确认后**再改 author-final 文本。
- **工作量**：0.5h｜验收：作者批准 + 中英同步

### 3.2 P2 — 结构与体验

| ID | 问题 | 要点 | 修复方向 | 量 |
|---|---|---|---|---|
| **MAP-001** | 操场北围网集装箱入口可发现性 | 入口在球场东北角围网缺口（`ToContainerYard` ≈ (13, 0.9, -18.2)），**不穿球场、无跨场景坐标冲突**；问题是玩家能否发现缺口 | 保持独立场景；加强缺口描边/接近音；文档平面关系图 | 0.5d |
| **NAMING-002** | 小巷回程提示文案错误 | `alley → residential` 仍用 `prompt.back_to_street`；MAP_PLAN 已建议未实施 | 新增 `prompt.back_to_courtyard` 双语并替换 | 0.5h |
| **NAMING-001** | locale 缺地点键 | `place.gym` / `place.north_grove` / `place.laboratory` 中英均缺 | 双语补齐 | 0.5h |
| **DOC-001** | README vs 场景冲突 | README 称 laboratory 不可达，`corridor.tscn` 有 `LaboratoryDoor` | 单一事实源：改文档或给门加锁（需内容决策） | 0.5h |
| **TECH-001** | 朝向/命名无回归门禁 | 现有 transition 测试未断言 facing | 见 §5 新测试清单 | 1d |
| **ENTRY-002** | 双向高亮未运行时验证 | 52/52 出口静态均有 `outline_paths` | 需引擎的 hover 清单 | 0.5d |
| **INTERACT-001** | 教室视觉交互物少于设计暗示 | 场景 vs Interactable 静态差 | 补 2–3 个「看一眼」检视（如挂钟） | 1d |
| **MAP-002** | 15+ 地点无当前截图 | 证据包覆盖不全 | CI `capture_locations` 扩到全部注册地点 | 1d |

### 3.3 P3 — 清理项

`NAMING-003`（README 地点表滞后）、`SPATIAL-001`（未使用出生点 FromSchool/FromStair 等）、`TECH-003`（model_library 缺 new-Q 行）、`TECH-004`（历史 commit message 非 conventional）、附属门 `radius` 过小等——详见完整问题表。

### 3.4 未发现 P0

静态 + 测试面**未发现**「无法进场景 / 永久卡死 / 无法启动」级 P0。若运行证实 `LaboratoryDoor` 无锁可进导致穿帮，可升为 P1 内容问题。

---

## 4. 正面结论（建议保持的架构资产）

1. **转场事务**：`LocationFlow.transition_to` + `LocationHost.load_location` 的 pre-flight/commit/回滚与 `FAILURE_RECOVERY_LIMIT` 与文档一致。
2. **序章可续玩**：flag 证明步进；`NPresence` 防重入正确；`n_arrived` 幂等。
3. **镜头连续**：`CameraRig` 固定 offset + snap，跨场景不跳。
4. **高亮单一所有者**：`OutlineOverlay` + `HoverCue` 分层清晰；52 出口均带 `outline_paths`。
5. **连接闭合**：除里程碑空目标外双向成对——可固化为对称性测试。
6. **内容与代码分离**：对白/检视/locale 独立 JSON，便于门禁与翻译。
7. **测试与 CI 密度**：154 gd + 44 py + 5 sh；35 workflows；截图证据有 MANIFEST。

---

## 5. 自动化测试与回归建议

**已有且应保持**：`location_transition_test`、`location_pressure_test`、`opening_resume_test`、`companion_route_test`、`camera_rig_test`、`content_placeholders`、`screenshot_evidence`、locale/dialogue 类测试。

**建议新增（防回归，按杠杆排序）**：

| 测试 | 断言 | 封死的问题 |
|---|---|---|
| **ENTRY-FACING-TEST** | 枚举全部 `destination_spawn`：`entry_facing==true` 或 `rotation_degrees` 非零，否则 fail 并打印边列表 | TRANS-001 |
| **CONNECTION-SYMMETRY-TEST** | 除 `is_milestone_end` 外每条边有反向边 | 连接回归 |
| **PLACE-LOCALE-TEST** | `set(locations.json) ⊆ set(place.*)` | NAMING-001 |
| **PROMPT-TARGET-SANITY** | 小巷回程不得使用 `prompt.back_to_street`（白名单例外） | NAMING-002 |
| **截图回归** | `capture_locations` 覆盖全部 23 地点 wide+entry | MAP-002 |
| **朝向点积（需引擎）** | A→B→A 后 facing 与期望向量点积 > 0.7 | TRANS-001 运行时 |

连接清单可用**测试侧派生表**（从 tscn 解析），不必先改运行时 `LocationExit` 架构。

---

## 6. 后续规划（Phase A–E）

### Phase A — 基础体验修复（1 周内，P1）

| # | 任务 | 依赖 | 量 | 风险 | 验收 |
|---|---|---|---|---|---|
| A1 | TRANS-001：10 点朝向/entry_facing | 无 | 1d | 低 | TECH 新测试绿 |
| A2 | STORY-001 方案 A：并行等待 + 35–45s + 环境提示 | 无 | 1d | 中 | 不翻包约 40s 铃响；旧档可续 |
| A3 | TEXT-004/001：占位清零或下线不可达选项 | 作者 | 分批 | 低 | release 门禁绿 |
| A4 | TEXT-003 后门文案 | 作者确认 | 0.5h | 低 | 双语同步 |
| A5 | NAMING-002 alley 提示 | 无 | 0.5h | 低 | 提示与目标一致 |
| A6 | DOC-001 laboratory 文档/门 | 内容决策 | 0.5h | 低 | 单一事实源 |

### Phase B — 地图与空间（第 2 周）

- B1 全地点截图 CI（MAP-002）
- B2 集装箱入口可发现性打磨（MAP-001）
- B3 未使用出生点清理/声明（SPATIAL-001）
- B4 附属门交互半径（ENTRY-003）
- B5 连接对称 + place.locale 测试（TECH-001 部分）

### Phase C — 序章与交互（第 2–3 周，依赖 A2）

- C1 方案 B 环境自由期（若 A2 验证成功）
- C2 教室高暗示检视 2–3 个（INTERACT-001）
- C3 双向高亮实测清单（ENTRY-002，需 Godot）
- C4 Q/N/B 行为回归（扩展 opening_resume / companion 测试）

### Phase D — 文本与叙事（并行，依赖作者）

- D1 清 242 占位（分 issue）
- D2 文本风格指南进 `docs/` 并链到 AGENTS
- D3 补齐 `place.gym` / `place.north_grove` / `place.laboratory`
- D4 占位落地后的文学润色（走廊/操场等）

### Phase E — 长期架构（第 3–4 周+）

- E1 连接/facing/locale 门禁全量化进 CI
- E2 `capture_locations` 全地点 + 朝向帧
- E3 tools venv（gdtoolkit/meshoptimizer）进 CI 镜像文档
- E4 model_library 补 new-Q（TECH-003）
- E5 每次 PR 默认跑：connection + facing + placeholders + locale

### 依赖关系（简图）

```
A1 朝向 ──────────────► TECH-001 门禁 ──► E1 CI 固化
A2 方案A ──验证──► C1 方案B
A3/A4 占位与文案 ──依赖作者──► D1/D2/D3
B1 截图 CI ──► MAP-002 关闭
B5 对称/locale 测试 ──► NAMING/连接回归封死
```

---

## 7. 建议本 PR 之后的首批落地顺序（若审核通过）

1. **不改玩法的纯修复**：A1 朝向 + A5 alley 提示 + A6 文档冲突 + NAMING-001 locale 键  
2. **门禁**：ENTRY-FACING / PLACE-LOCALE / PROMPT-SANITY 三件套进 CI  
3. **体验**：A2 序章方案 A（单独 PR，便于存档回归评审）  
4. **内容**：与作者并行推进 A3/A4 与 D 系列  

每步独立可回滚；全部验收标准见 §3–§6 表格「验收」列。

---

## 8. 交付与限制（审核时请知悉）

| 项 | 状态 |
|---|---|
| 本 PR 文件 | **仅** `WHERE_IS_SCHOOL_AUDIT_REVIEW.md` |
| 完整 16 章报告 / PDF / 54 截图证据 / 问题 CSV | Google Drive `Where Is School / Project Audits/`（本 PR 不附二进制） |
| 代码修改 | **无**（业务代码零 diff） |
| Godot 运行 / 新截图 / Blender | **本环境未能执行**；结论中的运行项均标静态或未验证 |
| 作者文本规则 | 改写仅为建议，author-final 须 owner 确认后才可合入后续 PR |

---

## AGENT EXECUTION SIGNATURE

| 字段 | 值 |
|---|---|
| 分支 | `arena/3a25c7e7-where-is-school` |
| 基线 HEAD | `2528b19b1747d1c3335000b3cadfd55ba6fe88b6` |
| 审计开始 | 2026-11-29 04:08:01 UTC |
| 审计结束（完整证据） | 2026-11-29 04:39 UTC |
| 本 PR 文档整理 | 2026-11-29（同分支追加，仍不改业务代码） |
| 是否修改项目代码 | **否** |
| 是否成功使用 Godot / Blender | **否**（环境限制，已如实标注） |
| 是否成功上传 Google Drive | **是**（完整审计包；本 PR 只含本摘要文档） |

*本文件为审核用摘要与规划；完整证据链与逐条问题表见 Drive 完整报告，不在本 PR 内重复塞入代码或二进制附件。*
