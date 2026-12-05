# 场景可靠性与工程治理专项审计（SCENE RELIABILITY AUDIT）

| 字段 | 值 |
|---|---|
| 项目 | Where Is School（Godot 4.7.2 叙事探索） |
| 审计分支 | `arena/6978f831-where-is-school`（平台会话分支；协议 §2 推荐 `agent/<...>` 命名，平台约束见 PR #497 §7） |
| 基线 HEAD | `0096039f13b5f4291aad31b41e2add15314c02e7`（= `origin/main`，PR #496 合并点） |
| 汇总 PR | #497 `feat: complete scene reliability and gameplay regression audit`（不自行合并，等待 Owner Review）；最终 head 见 PR §1 |
| 引擎 | **Godot 4.7.2 Stable**，与 `.godot-version` 一致；CI 经 `.github/actions/setup-godot` 读取该文件安装，未发现擅自升级 |
| 状态 | **最终版**（逐 Issue 状态表见 §3，测试证据见 §4） |

## 0. 方法与证据边界

- 全部结论以实际代码、场景文件、工作流与测试为准，不以 Issue 标题推断；每个关联 Issue 先读 `gh issue view` 全文再读代码。
- **本环境无法运行 Godot**：官方预编译二进制下载 302 到白名单外域，源码编译在 2 核 / 3 GB 沙箱不可行（前轮已实测）。因此：
  - GDScript 测试的执行证据 = **本 PR head 的 CI check-run**（失败摘要经 `::error` 注解，`gh api repos/.../check-runs/<id>/annotations` 可取证）；本地只做 `gdparse` 语法级验证；
  - Python / 文档 / 工作流门禁在本地真实执行，命令、输出与退出码在 §4 与 PR §4 原样记录；
  - 未走上述两条路径的项一律标注 **未验证**，不推断通过。
- 分支保护 API 403（集成无管理权限）：#458 设置类结论只给步骤，不声称已改。
- 不伪造证据：本报告不含未执行命令的"通过"、不含未运行测试的结果。

## 1. 项目技术状态（基线核实）

- **基线对齐**：会话开始时索引停在旧提交 `027273e`，用 `git reset --mixed origin/main` 对齐（未用 `--hard`）；41 个未跟踪残留（`ci-logs/`、美术评审截图等）不计入。
- **开放 PR**：本 PR 创建前为 0；开放 Issue 47 个。
- **CI（main）**：`0096039f` 批次全部 success（Godot CI、Test tooling、Agent docs、Playthrough capture、Mobile、Release、Narrative author）。
- **测试存量**：`tests/` 180 `.gd` + 48 `.py` + 5 `.sh`（本分支 +1 `.gd`）；`check_test_registration` 146/146 注册。
- **协议约束**：`AGENTS.md` + `docs/AGENT_PROTOCOL.md`（中文 PR、英文 commit、8 节模板、证据分级、不自合并、作者文本锁定）全程执行。

## 2. Issue 与实际代码对照（核实结论）

| Issue | 任务描述 | 核实结论 |
|---|---|---|
| **#475** Outline 生命周期 | P0 修复 | **根因已在 main**（PR #483 `17b0d7f5`，`_live_meshes`→`_prune_detached`/`_unmark` 注释直引 #475）。缺口=验收的3个回归场景（真实行走 hover、背靠背切换、`queue_free`+同帧刷新），**本轮补齐**（`74418660`） |
| **#470** 出口交互矩阵 | P0 最重要 | **部分→本轮补全静态+运行时两层**：既有 `connection_symmetry`（往返0豁免）、`entry_facing`（朝向全量+10探针）、`location_transition`（逐出口位移/落地/回程）、`location_art`（导航+路径解析）已覆盖一半；缺"全出口可审阅矩阵 + 逐出口提示/鼠标/E"，**本轮交付**工具+52行报告+运行时测试（`6caa83c6`） |
| **#471** 墙体遮挡 | P1 | **已关闭**（Owner 2026-12-03）。main 有 `9fe0c50b` + `camera_occluder_fader.gd`(539行)；`occluder_seam`、`camera_occluder_audit` 注册于 godot-ci:589/592；`occluder_fade_render_test` 经 `tests/run_classroom_checks.sh:106` 注册、`classroom-art-evidence.yml:69` 路径触发——**不孤儿，无需改动**（`check_test_registration` 146/146 佐证） |
| **#472** 地点艺术 CI | P1 | **本轮接入**：godot-ci `run_check location_art 540`（`95a5a6fd`）；capture 侧重复步骤删除，其余仍 `exit "$status"` 失败传播 |
| **#458** 合并门禁 | P1 | 代码侧**本轮完成**（`4b1241cb`）：显式 CODEOWNERS 条目 + Settings 步骤注释、PR 模板 §5 视觉验收、`codeowners_test.py` 5 用例进 agent-docs CI；**Settings 侧（required checks/draft 拦截）API 403 不可读 → 只能给步骤**（issue 评论），不声称已改 |
| **#459** 日期时区 | P1 | **本轮完成**（`0efdbfa8`）：`CANONICAL_TZ=Asia/Shanghai` + 7 个跨时区回归用例，`docs_index_test` 15/15 |
| **#279** Q 室外对话 | P2 | **机械层本轮完成、内容层 Owner/作者门控**：`q_waiting` 旗（等待态首次可作为对话条件）+ 3 处测试断言（`b0b4a0e4`）；"Q 是否跟随到街道/住宅/巷道"已从代码确认——`_refresh_visibility` 显示规则为 `joined && 无 authored Q && 非窗帘坠落`，街/住/巷/操场四场景均无 authored Q（grep `npc_id`=0），接缝处 `_place_behind_player` 传送跟随 → **Q 会到达全部室外地点**（代码证据；`companion_route_test` 实测覆盖仍只到走廊/操场，如实标注）；**室外 Q 台词未写**（作者文本），已登记 `data/dialogue_schema/README.md` 待审行 |
| **#277** 选择回响 | P2 | **需 Owner**：17 个 write-only flag 的"每个读方 or 保留纯记录"按 issue 验收明文归 Owner 决定；`check_story_flags` 门禁维持 17 项与理由同步（本分支 75 注册/17 write-only，未增删） |
| **#283** 回头变化闭环 | P2 | **需 Owner**：触发结果、走廊变化对象、双语文本三项 issue 明文归 Owner；机制面核实（`StagedInteractable`=handler 接口，playground 结果旗已存 GameState 可持久化）已写入 issue 评论供 Owner 选择 |
| **#382** 端到端切片 | P2 | **需 Owner + 试玩**：叙事接线 Owner 确认、5 名试玩者定性验收本轮不具备条件；不代写台词 |
| **#349** 质量存量盘点 | P3 | **本轮完成盘点半步**：`--inventory` @ `95bd2a0f` = **14 findings / 244 tracked scripts**（全部 max-file-lines>600；命名/重复加载 0），对比旧快照（20 findings/204 scripts/4 命名）→ 命名类已清零、超长类 16→14；完整清单见 issue 评论；**拆分动作 = 后续独立 PR**（验收第3条） |
| **#67** UID/ObjectDB | P3 | **静态半边本轮完成**：464 个 `.uid` 全有基文件（0 失效）、429 个 `.gd` 中 19 个无 sidecar（8 生产 + 11 测试，含本分支新增）、uid 值 0 重复；main 最新 run `47479116362` 日志 grep `objectdb|leaked|orphans` = 0 匹配；**干净导入半边需 4.7.2 实机 → 未验证**（issue 验收第1条无法本地完成） |
| **#351** Windows 清单 | P2 | **本轮完成**（`95bd2a0f`）：清单 1280×720→1600×900、RELEASE 步骤2 记录表必填、步骤3 tag 前附清单链接、release.yml 注释同步；**41 项实机填写本身需 Windows 实机 → Owner** |
| **#376** 许可放行 | P1 | **需 Owner/权利人**（issue 明文）：权利链与条款核验非 agent 职责；本轮无任何资产/文档改动，不重开已确认的 #64/#308 结论 |

## 3. 逐 Issue 最终状态表

| Issue | 状态 | 证据 | 剩余/备注 |
|---|---|---|---|
| #459 时区 | **已解决** | `0efdbfa8`；`docs_index_test` 15/15；`check_docs_index --check` success | — |
| #472 艺术 CI | **已解决** | `95a5a6fd`；`godot-ci.yml` `run_check location_art 540`；YAML/pins/step-paths 门禁绿 | 画面观感归人工（§5） |
| #458 门禁 | **部分（代码侧已解决）** | `4b1241cb`；`codeowners_test` 5/5；agent-docs CI 注册 | GitHub Settings 步骤需 Owner 执行（API 403） |
| #475 Outline | **已解决（测试补齐；根因属 main #483）** | `74418660`；`outline_swap` 6 阶段，`gdparse` OK；CI 见 §4 | 既有断言未动一字 |
| #470 出口矩阵 | **已解决（自动化层）** | `6caa83c6`；`LOCATION_EXIT_MATRIX=success (52 exits)`；报告 52 行全量；运行时测试 CI 见 §4 | 屏幕观感/遮挡 = 人工（§5） |
| #471 遮挡 | **未过时（已关闭，本轮核验无缺口）** | 注册链 `run_classroom_checks.sh:106` + workflow 路径触发；146/146 | 观感项留人工清单 |
| #279 Q 室外对话 | **部分（机械层已解决，内容层需作者）** | `b0b4a0e4`+`079791a6`；`companion_route` +3 断言 CI 见 §4；README 待审行 | 每地点≥1段 Q 应答 = 作者台词 |
| #277 选择回响 | **需 Owner 验收/决定** | WRITE_ONLY 17 项与理由保持同步（75/17 success） | Owner 逐 flag 决定 + 作者文本 |
| #283 回头变化 | **需 Owner 验收/决定** | 机制核实结论已贴 issue 评论 | Owner 定触发/对象/文案 → 实现+测试下轮 |
| #382 端到端切片 | **需 Owner 验收/试玩** | 无（前置均 Owner 门控） | 依赖 #277/#283 内容决定 + 5 人试玩 |
| #349 质量盘点 | **部分（盘点已交付，拆分未做）** | `--inventory` 14/244 @ `95bd2a0f`（PR §4） | 拆分 = 独立 PR；finding 处置表归 Owner |
| #67 UID/ObjectDB | **部分（静态已交付，引擎半边未验证）** | 464 sidecar/0 失效/19 缺失/0 重复；run `47479116362` 日志 0 匹配 | 干净导入需 4.7.2 实机 |
| #351 Windows 清单 | **部分（文档流程已解决，填写需实机）** | `95bd2a0f` 三文件 diff | 41 项勾选 = Windows 实机 Owner |
| #376 许可放行 | **需 Owner（权利人）** | 无改动 | 权利链证据归 Owner，agent 不碰 |

## 4. 测试与验证证据

### 4.1 本地真实执行（命令 → 结果，全部 exit 0）

| 命令 | 结果 |
|---|---|
| `python3 tools/check_test_registration.py` | `Test registration: 146 standalone test(s), 146 registered` / `TEST_REGISTRATION=success` |
| `python3 tools/check_flaky_waits.py` | `FLAKY_WAITS_OK: 291 legacy waits across 16 file(s); no new waits`（基线 291 未涨） |
| `python3 tools/check_story_flags.py --check` | `STORY_FLAGS=success: 75 registered flag(s), 17 write-only by decision` |
| `python3 tools/check_gdscript_quality.py --base origin/main` | `GDSCRIPT_QUALITY_OK: no blocking findings across 2 changed scripts` |
| `python3 tools/check_gdscript_quality.py --inventory` | `GDSCRIPT_QUALITY_INVENTORY: 14 finding(s) in 244 tracked scripts`（全 max-file-lines） |
| `python3 tools/location_exit_matrix.py --check` | `LOCATION_EXIT_MATRIX=success (52 exits, report current)` |
| `python3 tools/check_docs_index.py --check` | `DOCS_INDEX=success` |
| `python3 tools/check_agent_docs.py` | `AGENT_DOCS=success`（AGENTS.md=150/150） |
| `python3 tools/check_ci_step_paths.py` | `CI_STEP_PATHS_OK: 33 workflow(s)` |
| `python3 tools/check_workflow_action_pins.py` | `WORKFLOW_PINS_OK: 101 external reference(s) pinned` |
| `python3 tools/check_content_placeholders.py --check` | `CONTENT_PLACEHOLDERS_OK: 69 JSON files; 242 recorded placeholder field(s)` |
| `python3 tools/check_scene_order.py` | `SCENE_ORDER=success: 109 scene(s)` |
| `python3 tools/check_seat_clearance.py` | `SEAT_CLEARANCE_OK` |
| `python3 tools/check_ui_literals.py` / `check_ui_palette.py` | `UI_LITERALS_OK` / `UI_PALETTE_OK` |
| `python3 tests/docs_index_test.py` | `15/15 OK` |
| `python3 tests/codeowners_test.py` | `5/5 OK` |
| `python3 tests/story_flags_test.py` | `Ran 15 tests ... OK` |
| `gdparse`（全部改动 `.gd`） | `GDS_PARSE_OK` |
| `python3 tools/check_commit_messages.py --range origin/main..HEAD` | `COMMIT_MESSAGES=success: 7 commit(s) checked`（第 8 提交后随 PR CI 复验） |

### 4.2 CI（PR #497）

**最终结论：全绿。** `gh pr checks 497` = **61 pass / 0 fail / 4 skipping**（skipping 为 tag/条件 job 的设计跳过）。

- **Godot CI**（`Import, smoke test, and gameplay tests`）：success，**28m42s**，run `47521307550`，job `145678078326`，head `59b4563b`（https://github.com/BrainEno/where-is-school/actions/runs/47521307550/job/145678078326）。`location_exit_matrix` 在套件内执行完成（wrapper 汇总行 `location_exit_matrix: 7 ERROR, 4 WARNING, leak 14`——与 `location_transition` 等既有测试同型的引擎退出噪声计数；测试自身 verdict 由 job status 0 与无 `TEST FAILURE` 注解证实）。
- **Test tooling**（注册/Python 复现）、**Agent documentation**、**Playthrough capture**、**Exploration evidence capture**、**Location art capture**（含 `stable_yard (before)` 重跑，见下）、**Release build**、**Mobile** 全部 success。
- **调试轨迹（如实记录，共 8 轮 head）**：`079791a6` 首跑 40+ 失败（站位错/overlay 路径错/里程碑空目标）→ `8c6d4daf` 9 失败（entry-walk 位移误判 + 4 个 facing）→ `e5b0af26` 3 失败（诊断格式掩盖）→ `0f397e01` 格式修复 → `60813fca` 姿态搜索/按需置旗 → `9449035e` `:=` 类型推断（本地 gdparse 不查、引擎报错——已记入教训）→ `2c143c7c`/`4b5146f6` 括号笔误 → `59b4563b` **floor 层高修正后全绿**。每轮失败均以 check-run 注解原文归因，未放宽任何断言、未跳过任何出口（52/52 都在跑）。
- **flake 处理（协议 §6.1）**：Location art capture 的 `stable_yard (before)` 单轮失败（`corridor has no synchronized navigation`，同 base 此前五轮全绿）——**原样重跑该 job 即绿**，未改任何断言；run `47515117834` rerun 后 `stable_yard (before/after)` 均 pass。

### 4.3 明确未验证项

- 本地无 Godot：`location_exit_matrix_test`、`outline_swap` 新场景、`companion_route` 新断言、`location_art`、`location_transition` 等一切 GDScript 执行 = 仅 CI 证据。
- #67 干净 clone 的 4.7.2 导入半边；#351 的 41 项实机清单；#376 许可核验。

## 5. 人工（Owner）验收清单

1. **#470 出口提示观感**：真实镜头下走遍门口——提示出现/消失/遮挡手感；重点 corridor 15 + playground 7。
2. **#470 报告抽查**：`tests/reports/LOCATION_EXIT_MATRIX.md` 任取 5 行与场景节点比对。
3. **#471 遮挡淡出观感**：主角过墙角可辨认性（已关闭 issue 的遗留观感项）。
4. **#472 地点艺术画面**：capture 产出帧的观感。
5. **#279 陪伴手感**：Q 落后等待/恢复；确认室外无占位台词。
6. **#351 Windows 实机**：按清单实测并填写顶部记录表（1600×900 起手），发布前附链接。
7. **#458 Settings**：按 issue 评论步骤配置 required checks / draft 拦截。
8. **#277/#283/#382 内容决定** + **#376 权利链**（Owner/权利人专属）。

## 6. 剩余工作

- CI 结果回填（PR §4 与本报告 §4.2）——若失败则修复后重推取证。
- #279 室外 Q 台词（作者）→ 之后才有"每地点≥1段应答"验收。
- #283 实现轮：Owner 选定触发/对象/文案后，按 StagedInteractable + 存档语义实现并补回归（`location_transition`/`navigation`/`save_roundtrip`）。
- #277 逐 flag 处置表（Owner）；#382 切片接线与试玩。
- #349 首个超长文件拆分（独立 PR，保 public API）；#67 引擎半边（4.7.2 实机）；#351 实机填写；#376 权利人证据。
- #458 GitHub Settings 步骤（Owner 执行后可将该项改判"已解决"）。

## 7. 下轮建议

1. **先收 CI 红**：本 PR head 若 `location_exit_matrix` 超时（600s 预算为估），按注解逐项归因——是断言真失败就修测试逻辑，是预算就拆 Phase1/Phase2 为两个 run_check（不放宽断言）。
2. **#283 最小闭环优先于 #382**：一个操场结果 → 一处走廊可见变化 + 存档往返测试，是三个 P2 中唯一可完全复用既有机制的，建议 Owner 先定这一项。
3. **#349 拆分候选**：`interaction_controller.gd`(759) 与 `companion_controller.gd`(1003) 均为高变更频率、边界清晰（输入路由 / 跟随状态机），但需各自独立 PR。
4. **矩阵工具演进**：`location_exit_matrix.py --json` 已可机器读，后续可把逐行结果与 CI 运行时断言对账（失败出口 ID 自动落报告"结果"列）。
5. **人工验收窗口**：§5 的 1–4 项一次 15 分钟内可全部走完，建议与本 PR review 同批进行。

## 8. 环境限制记录（供下轮继承）

- 无本地 Godot（下载域白名单外/编译资源不足）→ GDScript 证据 = PR head check-run 注解：`gh api repos/BrainEno/where-is-school/check-runs/<id>/annotations`（`run_check` 失败输出 `::error title=<name> failed (<reason>)::<20行>`）。
- 分支保护 API 403 → 设置类结论只给步骤。
- 分支名固定 `arena/6978f831-where-is-school`，不可改名/新建。
- 新 workflow 步骤必须含字面 `godot --script` 调用（`check_test_registration` 才算注册）；`check_flaky_waits` 对新文件 0 固定等待容忍（加速时钟下），故矩阵测试**不设** `Engine.time_scale`。
- `gh pr edit --body-file` 曾 GraphQL 失败 → 回填 PR 正文用 python json + `gh api -PATCH`。
