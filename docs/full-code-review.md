# 全库代码审查报告 — Where Is School

> **状态：** 证据/记录
> **最后核对：** 2026-11-30（UTC / UTC+8 同日）
> **负责人：** 审查 Agent
> **性质：** 只审查、报告与问题登记；未修改业务代码、场景、数据，未合并 PR，未关闭任何 Issue。
> **与旧审计的区分：** [archive/full-code-review.md](archive/full-code-review.md) 是 `f027f35` 基线（2026-11-17 前）的旧审计索引，本文件是 `e1975fcd` 基线的新审查，两者不互相取代。

---

## 0. 审查元信息

| 字段 | 值 |
|---|---|
| 仓库 | https://github.com/BrainEno/where-is-school |
| 审查基线 | `main` @ `e1975fcd`（Merge PR #456，2026-12-01 02:09 +0800 = 2026-11-30 18:09 UTC） |
| 会话工作分支 | `arena/8bdbbe70-where-is-school`，基于 `7b477023`（PR #455 合并点，比 main 落后 1 个 PR）；main 级别的验证全部在 `e1975fcd` 独立 worktree 中复跑 |
| 审查时间 | 2026-11-30 18:00–21:00 UTC |
| 引擎 | Godot 4.7.2 Stable standard（`.godot-version` 唯一钉死；本次审查环境**无法运行引擎**，运行时行为均为静态验证或引用 CI/历史 capture，详见 §10） |
| 开放 Issue（审查前） | 39 个（#54 … #441） |
| 本次新建 Issue | 4 个：[#457](https://github.com/BrainEno/where-is-school/issues/457)、[#458](https://github.com/BrainEno/where-is-school/issues/458)、[#459](https://github.com/BrainEno/where-is-school/issues/459)、[#460](https://github.com/BrainEno/where-is-school/issues/460) |
| 环境边界 | 无 Godot 二进制、无 Blender、无 `Python.h`（meshoptimizer 无法编译）→ 引擎内测试与 `tools/prepare_teacher_n.py --check` 无法本机执行；GitHub 分支保护配置 API 返回 403（无权限读取），以合并行为反推 |

**执行摘要。** 这是一个工程成熟度显著高于典型独立原型的 Godot 4 叙事游戏仓库：事务化的地点切换、可复算的资产生成链、136 处引擎内检查登记、343 个 Python 维护工具检查、文档/索引/证据都有门禁。但审查发现三类真实问题：**(1)** `main` 在审查时三个核心 CI workflow 全红，根因是一个主角 PR 修改了共享 look 生成器却未再生成 Q 的资产（[#457](https://github.com/BrainEno/where-is-school/issues/457)）；**(2)** 这类红检查的 Draft PR 在「请勿合并」的自述下 5–10 秒内被合入——仓库最强的「Owner 视觉验收」契约没有任何机制承载（[#458](https://github.com/BrainEno/where-is-school/issues/458)）；**(3)** 主角模型的四轮重写中，V4 阶段（11-28）造成了已证实的发型回退与眉部「把缺陷写成设计」，11-30/12-01 的两轮恢复方向正确且本机验证通过，但当前 main 的引擎近照与 V1 基线在眼睑/眼形上仍有可见差异，验收未闭环（§4）。

---

## 1. 项目规模与构成

统计命令见 §5。不含 `.git`，共 **2,682 个跟踪文件**：

| 类别 | 文件数 | 说明 |
|---|---|---|
| `scenes/`（.tscn/.gd 等） | 804 | 109 个 `.tscn`；大量 dev 实验场景 |
| `scripts/` + `addons/`（GDScript 生产代码） | 350 | **47,320 行**；`class_name` 公共类型 117 个，全部登记于 MODULE_INDEX |
| `tests/` | 372 | **80,099 行 GDScript**（SceneTree 测试 + capture 脚本）+ 若干 Python 测试 |
| `tools/` + `art/`（Python 管线与生成器） | 218 | **47,902 行 Python**；85 个 tools 脚本、27 个 `--check` 门禁 |
| `docs/` | 380 | 含 63MB 截图证据；全部文档有索引、状态、负责人、核对日期门禁 |
| `data/` | 82 | 对话/检视/地点/能力的双语文本数据 |
| `assets/` | 420 | 运行期资产（模型、look、音频、字体子集、肖像） |
| `.tres` 资源 | 572 | — |
| `.github/` | 40 | **33 个 workflow**；godot-ci 单文件 136 处 `run_check` 登记 |

**仓库体积：** `.git` pack **893.44 MiB**（issue #220 记录时约 600 MB，已恶化）。最大 blob：`art/props/dirty_football/dirty_football_4k.glb` 70.6 MB、两份完整中文字体 11.6+10.6 MB（发布用子集由 `subset_font.py` 生成）、`UAL1_Standard.glb` 7.6 MB、`Head_Studies.blend` 历史 5 份共约 20 MB、两份吉他 wav 约 9 MB。截图/证据的历史版本是 pack 膨胀的主因（与 #220 判断一致）。

**内容量：** 对话 49 段 / 332 节点 ×2 语言（en 135.8 KB、zh-CN 8,704 汉字）；73 个注册故事 flag（17 个按设计只写不读）；**242 个「待做/TODO」占位字段分布在 20/69 个内容 JSON**（`check_content_placeholders` 实测）。

**结论：** 生产代码 47k 行 vs 测试代码 80k+47k 行，测试/工具密度极高；这是「工程重、内容轻」的阶段结构，与 README 自述的第三里程碑状态一致。

## 2. 设计思想、架构与数据流

### 2.1 设计思想（从 AGENTS.md / ARCHITECTURE.md / ADR 提炼，已对照源码）

1. **一切玩家可读文本是数据**：`data/dialogue/*.json`（format_version + conversations + nodes/effects/flags），脚本不写台词。
2. **边界先于实现**：ARCHITECTURE.md 定义依赖方向（场景→交互→对话 runtime→UI 单向）；「实现一个子系统，当且仅当可玩需求需要它」。
3. **事务与可恢复**：地点切换 pre-flight/commit（门 id、目标场景声明、spawn marker 三重预检，失败则旧房间原样保留）；存档 staged→verify→swap→backup→recover（`SaveFileStore`）；设置同样暂存→校验→换名→回读（`SettingsStore.write`，#347 修复后）。
4. **可复算的资产**：运行期模型/look/字体/音乐全部由确定性脚本生成，`--check` 双向验证「生成器↔已提交资产」；证据（截图）必须带 commit/哈希/引擎版本。
5. **Owner 是美术与文本的唯一验收人**：AGENTS.md、CODEOWNERS、PR 模板三层声明（但见 §4/issue #458——只有声明，没有机制）。

### 2.2 分层与主要数据流（已读源码验证）

```text
输入（键盘/鼠标/手柄）
  → PlayerController（WASD/跑/相机相对移动）
  → PointerNavigator（点击地面→NavigationAgent3D；点击物体→到达后激活）
  → InteractionController（指针优先/朝向兜底的目标选择；统一 E/点击激活路径）
      → Interactable 派发：
          对话 → ConversationRouter → DialogueController → DialogueRuntime
                 （data/dialogue/*.json 图遍历；effects 写 flag）
          检视 → data/inspections/*.json → 一/两行观察 + 状态变更
          门/出口 → LocationFlow（borrow begin_beat/end_beat 锁）
                    → LocationCatalog（data/story/locations.json）
                    → pre-flight → LocationHost 换场景 → LocationRoot.Navigation 烘焙导航网格
  → NarrativeState / GameState（flag、条目、来源计数）
  → SaveManager（到达/对话结束 = checkpoint；SaveCodec 类型化 JSON；.bak/.staged/恢复）

Autoload（6 个，均 <600 行）：GameState / NarrativeState / Save(save_manager) / Settings / Loc / Music / OfflineDiagnostics

离线管线（Python，CI 双向验证）：
  tools/head_v2.py → assets/models/protagonist/Protagonist_Character.glb（V2 头部合同）
  tools/prepare_q.py / prepare_teacher_n.py / prepare_classroom_student.py → 各 GLB
  art/characters/build_character_looks.py → assets/characters/*_look.tres（look 参数表）
  tools/subset_font.py → 发布字体子集；tools/verify_build.py → 导出包回读门禁
```

模块职责边界在源码里执行得相当严格（抽查 `interaction_controller.gd`、`location_flow.gd`、`dialogue_controller.gd` 的头注释与实际信号流向一致；`LocationFlow` 从 `opening_sequence.gd` 拆出后按 LocationCatalog 参数化，不再 `match` 地点 id）。**没有发现循环依赖、越层直改 UI、或第二份状态存储。**

### 2.3 架构评估

**合理且自律的部分（证据充分）：**
- autoload 只有 6 个、每个职责单一；「查找既有 owner」被 `MODULE_INDEX.md`（197 行索引）+ `check_agent_docs.py` 强制。
- 存档/设置两条持久化链路都有完整的事务语义与故障注入测试设计（本机复核 `save_file_store.gd`、`settings_store.gd`）。
- 生成器↔资产双向 `--check` 是同规模独立项目里罕见的自律。

**结构债（非 Bug）：**
- 13 个 GDScript 文件超 600 行（`dialogue_panel.gd` 1,658 行最大），质量闸门只拦新增（`check_gdscript_quality.py --base`），存量 14 条由 issue #349 跟踪——本机实测 14 条，issue 里的「20 条」数字已过期。
- `scenes/dev/` 下两个实验场景（`biology_classroom.gd` 1,230 行、`room.gd` 1,300 行）也计入质量清单，属于实验代码混入生产清单，可考虑隔离。
- 命名双轨制（玩家名 `walkway` ↔ id `corridor`、`schoolyard` ↔ `playground`、`Save` autoload ↔ `save_manager.gd`）是已知取舍，GLOSSARY.md 承接，但新 PR 仍会踩（#446 即为此修复）。

## 3. 多维度审查结果

区分 **[Bug]**（已证实缺陷）/ **[风险]**（有证据但未复现）/ **[债]**（结构/流程改进）。

### 健壮性

- **[Bug→已立 issue #457]** `art/characters/build_character_looks.py` 与 `assets/characters/q/q_look.tres` 脱节：共享库 `look_experiments.py` 的 `q_oil()` 加了 `shadow_fill_lift`，Q 资产未再生 → main 双红。根因与修复见 issue。
- **[风险]** `scripts/dialogue/read_log.gd:260-267`：rename 失败先删正式文件再重试（注释自认取舍）；第二次仍失败则旧阅读记录丢失、`.tmp` 不被 `load_file()` 恢复——issue #374 的静态证据**今日仍原样成立**（本机复读确认），故障注入回归仍缺。
- **[风险→部分缓解]** 新游戏清理失败后旧存档复活（#373）：`discard_strays()` + `suspend_writes()` 已落地（`save_manager.gd:199-218`），但 issue 要求的「清理失败→复激活」故障注入测试未见对应文件，风险未证伪。
- **[良好]** 存档 swap 全链（temp→verify→rename→fallback move-aside→backup）、设置暂存写、Quarantine、`recover_pending_swap` 仅在无存档时生效——本机通读，语义自洽。
- **[良好]** 脑震荡倒计时每秒 flag 写已改为 `set_flag_quiet`（`concussion_view.gd:138-140`，「A tick, not an event」），笔记整页重建已被 PR #448 修复——#348 的两个主张各有一半消解。

### 安全 / 隐私

- 单机游戏，无网络服务、无遥测、无凭据面（README 声明与 `project.godot` 一致）。存档为明文 JSON（可接受，未声称防篡改）。
- `Crypto.new().generate_random_bytes` 用于临时文件名唯一化，用途正当。
- **[债]** 用户目录写入无配额/损坏上限防护，`.bak`/`.tmp` 在极端情况下可累积（`leftovers()` 有枚举与清理，风险低）。

### UI/UX / 国际化

- **[风险→内容 P1]** 242 个占位字段中含序章必经对话（#345 的统计本机复算成立：zh-CN prologue.json 91 处），发布门禁 `--release` 会真实阻断，但普通导出/开发构建不拦。
- 双语运行时切换、对话条带排版测量、名称牌仅开发期显示——均有对应测试与 capture（未运行，引用 CI 绿记录）。
- **[债]** UI 设计令牌分散（#210，未复核）；`dialogue_panel.gd` 1,658 行使布局逻辑与状态机耦合在单文件，改动风险偏高。

### 性能

- 未做任何运行时测量（无引擎环境）。静态看：每地点自烘焙导航网格、`set_flag_quiet` 避免无谓广播、笔记按 flag 依赖重建（#448）——已知热点都有处理记录。**不做无证据的性能断言。**
- **[债]** `.git` 893 MiB 与每个 clone 的 2682 文件全量截图历史拖慢一切操作（#220，实测恶化至 893 MiB）。

### 测试

- 面广：引擎内 136 项 `run_check`、Python 维护工具 27 个 `--check`、双语文档/索引/注册表一致性检查。TestHarness 统一 watchdog/退出码。
- **盲区 1：** 故障注入类（#371 #373 #374 #375）长期停留在「静态确认、待执行」，本次复核 #374 仍未动。
- **盲区 2：** 视觉回归只有 capture 工作流产出 artifact，没有消费 artifact 的自动对照（对比基线靠人眼，而人眼环节失灵时无兜底——§4 即实例）。
- **盲区 3：** `character_geometry_test.py` 等需要 `meshoptimizer` 的测试在审查环境无法执行（编译缺 `Python.h`），CI 的 `.venv` 可跑——标注为环境阻塞，不据此下结论。

### CI/CD

- **[Bug→#459]** `check_docs_index.py:89-96` 用 runner 本地（UTC）日期判定「最后核对」是否未来，对 UTC+8 作者在本地 0:00–8:00 写「今天」必假红灯（#455/#456 即触发）。
- **[Bug→#458]** 门禁全部是「跑」而不是「拦」：无分支保护（合并行为反推；API 读取 403 无法确证配置，行为证据为红检查 head 秒合并）。
- **[良好]** 发布三平台 + `verify_build.py` 包回读 + 字体子集 `--check` + 版本戳；mobile 独立 workflow；`setup-godot` 统一版本源（#217 修复后无散落字面量）。
- 审查时点 main 状态：Godot CI ❌ / Test tooling ❌ / Agent documentation ❌ / Mobile input regression ✅ / Playthrough capture ✅。

## 4. 重点专项：主角模型的历次修改——改进还是回退？

**审查方法：** 逐提交读 `tools/head_v2.py` / `tests/head_v2_test.py` 的 diff；提取 4 个时期的引擎近照（`docs/screenshots/character_brow/protagonist_front.png` 的历史版本）与 2 张离线对比图并排查看；对三张同机位正面图做像素差量化；在 `e1975fcd` 与 `7b477023` 两个 worktree 各跑一遍 `head_v2.py check` + `head_v2_test.py`（全部通过）。

### 4.1 时间线与证据

| 阶段 | 提交 / PR | 内容 | 截图证据 | 判断 |
|---|---|---|---|---|
| 11-24 | `840c2851` | V2 头部：UV 图集、细分、形变重采样 | — | 管线建设，中性 |
| 11-26 | `a19731a4`（#385 追进） | 眉环贴合各自局部皮肤 | — | 修复贴合，中性 |
| 11-27 | `bb144218`/`1172f275`/`7a784dfb`/`ab430b4e`（#434） | 皮肤柔化、颜料路径收敛 | `character_integration/final/*before_after*` | look 层迭代 |
| **11-28** | **`b8fd7277`+`1a9c94e7`+`75ae59bb`**（随 PR #438 的 agent 分支入 main） | **V4：rest-space 面部重雕、wrap_lids、relief_ears；发型 `style_locks` 压平（bbox 顶 1.7669→1.7083 m）；静止眉「设计性不对称」（右眉高 ~2.2 mm、厚 12%），并被测试 pin 死（residual.mean 1.0–3.5 mm）** | `6abee3ec` 正面近照：炸毛消失、头发贴头压眉、上睑低垂 | **真实回退 ×2**：① 违背 Owner 已批准的 V1 炸毛轮廓；② 把 Owner 在 #385 抱怨的「双眉不对称」参数化成默认设计 |
| 11-30 | `b0237b34`（PR #452） | 恢复 V3 `reshape_locks`；ink hull 收敛 0.012/0.55→0.006/0.22（下巴黑块，追溯出旧修复 `55ff9d6f` 从未进 main 祖先链） | `fa185774`：炸毛恢复 | **改进**（修复发型回退），但只验了束数与 bbox，未验逐束几何 |
| 12-01 | `82d2f5d1`（PR #455） | 96 锁逐顶点 pin + 独立头皮帽；look 参数修复（outline 0.012→0.004、wobble 0.55→0.12、`patch_strength→0`）；**副作用：共享库加 `shadow_fill_lift` 未再生 q_look → main 红（#457）** | `O_hair_restore_five_view_comparison.png`（五视图与 V1 基线轮廓一致）、`P_…gameplay_capture.png`、`03476c7c` 引擎近照 | **改进**，恢复有逐顶点回归保护（本机 `head_v2.py check` + 9/9 测试通过） |
| 12-01 | `b70fadb2`（PR #456，现 main） | 面部回退 V1 基线（去 V4 雕刻/眼睑包覆/耳浮雕，保留 UV/形变处理）；静止眉对称化（新测试 pin residual.mean ≤ 0.8 mm、无侧向优势）；颜料斑块回位 | `Q_face_baseline_brow_alignment.png`（离线，几何贴近 V1）；`f9bd42cb` 引擎近照（眉毛等高，**但眼睑仍低垂，与 V1 基线的圆眼可见不同**） | **方向正确的改进，但引擎结果与基线仍有可见差异，验收未闭环** |

像素差（1080p 同机位正面，本机测量）：V4 期 vs #455 后 mean|Δ|=0.032、8.4% 像素变化>0.1；#455 vs #456 mean|Δ|=0.009、2.6% 变化——证明同名截图确实是三次不同几何，而非重导噪音。

### 4.2 结论（有根据的判断）

1. **发型：V4 是回退，11-30 之后的恢复是改进。** 铁证是数字（bbox 1.7669→1.7083→1.76688 m）、五视图对比图、以及逐顶点 96 锁回归测试（本机通过）。当前 main 的炸毛轮廓与 2026-11-20 Owner 批准基线一致。
2. **面部：V4 的整脸重雕 + 不对称眉是「过度改进」（把缺陷写成设计），#456 的 V1 回退 + 眉对称化是对 #385 原始诉求的正确回归。** 测试契约的变迁是最好证据：`75ae59bb` pin「designed asymmetry 1.0–3.5 mm」→ `b70fadb2` 改为「aligned ≤ 0.8 mm」。
3. **但「恢复」没有在引擎里完整闭环：** 当前 main 的引擎近照（`f9bd42cb`）眉已齐，眼睑仍明显低垂，与 V1 离线基线的圆眼不同。可能原因（待验证，不预设）：V1 面部顶点恢复与 look 描边/阴影的组合读感、capture 脚本的形变叠加、或恢复确实不完整。裁决手段正是 #384 早已要求的「同条件引擎证据 + 基线并排」——目前缺位。**因此对「现在的脸是否 = Owner 记忆中的脸」保持存疑，不应宣布收官。**
4. **流程层面的回退比几何层面的更严重：** 四轮改写在 4 天内发生，每一轮都以「秒级合并 + 自我验收」进入 main，每轮又各自留下新的未验收状态（#457 资产漂移、#460 证据覆盖）。修复一个模型的速度快过验证一个模型的速度，这是 #458 的核心事实。

## 5. 实际执行记录（命令、退出码）

| 命令（基线） | 结果 | 用途 |
|---|---|---|
| `git fetch --unshallow` | OK（1562 提交全历史） | 历史与截图考古 |
| `python3 art/characters/build_character_looks.py --check`（7b477023 与 e1975fcd） | **exit 1**，`out of date: assets/characters/q/q_look.tres` | #457 主证据 |
| 同上生成器实跑 + `git diff` + 还原 | diff = 4 × `shadow_fill_lift = 0.45` | #457 根因 |
| `python3 tools/head_v2.py check`（e1975fcd） | exit 0，「runtime GLB matches the build, and meets the V2 contract」 | 恢复合同验证 |
| `python3 tests/head_v2_test.py`（e1975fcd） | OK（9/9） | 同上 |
| `python3 tests/q_model_prepare_test.py` + `tools/prepare_q.py --check` | OK（7/7）/ exit 0 | Q 资产链未受牵连 |
| `python3 tools/check_docs_index.py --check`（e1975fcd） | **exit 1**，CHARACTER_ART future date | #459 主证据 |
| `python3 tests/agent_docs_test.py` | OK（26/26） | 工具本身正常 |
| `python3 tools/check_content_placeholders.py --release` | **exit 1**（BLOCKED: 242 fields / 20 of 69 files） | #345/#346 复核 |
| `python3 tools/check_story_flags.py` | success：73 flags、17 write-only by decision | #277 复核 |
| `python3 tools/check_gdscript_quality.py --inventory` | 14 findings / 226 scripts | #349 数字更新 |
| `tools/*.py --check` ×24 循环 | 21 通过；`prepare_teacher_n`（缺 meshoptimizer，环境阻塞）、`check_test_registration` 等 4 个初跑因缺依赖失败，安装 pyyaml/numpy/PIL/fontTools 后复跑通过 | 门禁覆盖面抽查 |
| `python3 tests/commit_messages_test.py` 遵循格式核对 | （未跑，读 `check_commit_messages.py` 规则） | 本报告提交格式 |
| CI（GitHub Actions API） | main@e1975fcd：Godot CI ❌（step「Check approved Q preparation and retirement」）、Test tooling ❌（step「Check Python tools and asset sources without rewriting them」）、Agent documentation ❌（step「Check documentation index, states and local links」） | §3 CI/CD |
| PR 时间线 API | #455 ready 17:35:32→merge 17:35:37；#456 ready 18:09:03→merge 18:09:13；两 PR head 的 test-tooling/agent-docs 均先期 failure | #458 主证据 |
| 截图像素分析（numpy/PIL 脚本，未入仓） | §4.1 数字 | §4 判断 |

## 6. 问题索引（本次新建）

| Issue | 优先级 | 一句话 | 状态 |
|---|---|---|---|
| [#457](https://github.com/BrainEno/where-is-school/issues/457) | P1 | main 双红：q_look.tres 缺 `shadow_fill_lift`，生成器与资产脱节 | open |
| [#458](https://github.com/BrainEno/where-is-school/issues/458) | P1 | 视觉验收门禁无强制：红检查 Draft PR 秒合并 | open |
| [#459](https://github.com/BrainEno/where-is-school/issues/459) | P3 | docs 索引日期门禁按 UTC 判未来，+0800 作者假红灯 | open |
| [#460](https://github.com/BrainEno/where-is-school/issues/460) | P3 | character_brow 证据图就地覆盖 4 次，不可追溯 | open |

既有问题中与本审查直接相关的引用：#345/#346（占位文本，复测成立）、#374（ReadLog 删除重试，代码原样）、#383（V2 管线，本机验证其合同通过）、#384（同条件特写证据，本次主角事件正是其缺位的代价）、#385（其原始诉求已被 #456 几何层满足，待 Owner 确认）、#220（.git 893 MiB，恶化）、#349（14 条存量，数字更新）。

## 7. 现有开放 Issue 清理（39 个）

**A. 已满足验收标准、建议关闭（2）：**

| Issue | 证据 |
|---|---|
| [#441](https://github.com/BrainEno/where-is-school/issues/441) Loc 失败上报 | PR #449 已合并；`loc.gd:63-100` 有 `_store_failure`/`get_last_store_failure`，`settings_panel.gd:1136`、`title_screen.gd:259` 消费；本机读码确认。关闭前建议在 issue 里贴一次只读目录故障注入的截图 |
| [#350](https://github.com/BrainEno/where-is-school/issues/350) MODULE_INDEX 漏 WorldAudio / preset 数字 | `MODULE_INDEX.md:253` 已有 WorldAudio 行；`ASSET_LICENSE_AUDIT.md:179` 已写「5 个 preset」（`行164` 的「两个发布 preset」是发行上下文的正确表述） |

**B. 部分完成、仍需补充工作（5）：**

| Issue | 已完成 | 待补 |
|---|---|---|
| [#347](https://github.com/BrainEno/where-is-school/issues/347) 设置原子写 | `SettingsStore.write` 暂存→校验→换名→回读（`settings_store.gd:91-110`）；失败上报到面板 | 验收要求的「只读 user:// 回归测试」证据贴入后可关（其 Loc 半边已由 #441→#449 覆盖） |
| [#348](https://github.com/BrainEno/where-is-school/issues/348) 脑震荡计时性能 | 笔记整页重建已被 PR #448 修复；每秒写改为 `set_flag_quiet`（设计如此，有注释） | 关闭或窄化为「若仍测得性能影响再立新单」 |
| [#373](https://github.com/BrainEno/where-is-school/issues/373) 新游戏清理→旧档复活 | `discard_strays` + `suspend_writes` 落地 | issue 自拟的 4 步故障注入复现仍未执行 |
| [#385](https://github.com/BrainEno/where-is-school/issues/385) 双眉不对称 | 几何层：#456 已锁静止对称 ≤0.8 mm（本机跑过） | Owner 实机确认 + #384 规格的对照证据；**注意其引擎近照仍有眼睑问题（§4.2-3）** |
| [#389](https://github.com/BrainEno/where-is-school/issues/389) 实验室门 CI 失败 | 近期 location-art-capture 连续绿（11-29 五连 success） | 保留到根因说明或复现一次；不宜静默关 |

**C. 真实问题仍在、必须保留（12）：** #345（P1 占位在必经对话，复测 242/20）、#346（同根因门禁面）、#371（story_doc 双写事务，未复核但方向真实）、#374（本机复读代码原样）、#375（存档边界回归）、#384（特写证据规格——本次专项的裁决手段）、#387（表情通路，模型基础已具备）、#395/#396（现场编辑器，与 `scripts/story_editor/` 存在对应）、#431（集装箱/轮胎/健身杠文案占位，属于 #346 子集但独立可交付）、#220（.git 893 MiB 恶化）、#219（148 分支未清）。

**D. 过期/需重新定义（其余 20）：** #383（V2 管线主体已交付并通过合同验证，应改写为「定向贴图/迁移剩余阶段」）、#349（数字 20→14，建议更新描述）、#218（「15 个 workflow」→现 33 个，重复度问题需重测）、#351（41/0 勾选复测仍成立，但应与 #458 的流程修复合并处理验收纪律）、#277（「18 个 flag 无读取方」→ 现口径为 17 write-only **by decision**，语义已变）、#289/#285/#284/#283/#282/#281/#279/#278（玩法/内容路线图类，与 MAP_PLAN/NARRATIVE_BIBLE 现行版有重叠，建议逐条对齐现行文档后归并）、#210/#168/#376/#269/#67/#54（未能在本次环境复核，保留原样并标注「待复核」）。

> 只提出关闭建议，未关闭任何 issue（遵守任务约束）。

## 8. 最严重问题与实施方案

**最严重问题：[#458](https://github.com/BrainEno/where-is-school/issues/458) —— Owner 视觉验收契约没有任何机制承载，红检查 Draft PR 秒级合入 main。** 它不是单个 Bug，而是让仓库所有其他质量机制（136 项引擎检查、27 个工具门禁、三层验收声明）在「最后一公里」集体失效的通道；#457 的红灯、§4 的四轮重写、#460 的证据覆盖都是它的直接后果。实施方案见 §8.1（独立成节，便于评审）。

## 8.1 实施方案：把「验收」从散文变成闸门

**目标：** 视觉路径的改动在没有「绿色门禁 + 显式验收记录」时物理上无法进入 main；main 恢复并保持全绿。

**Step 0 — 解堵（先行，≤0.5 天，对应 #457）**
1. Owner 决策 `shadow_fill_lift` 是否应作用于 Q 的油彩 look（是→跑 `python3 art/characters/build_character_looks.py` 提交再生成的 `q_look.tres`；否→把参数移到主角调参分支）。
2. 顺手修 #459（`check_docs_index.py` 参照时区钉死 Asia/Shanghai + 跨午夜测试）与 CHARACTER_ART.md 行日期。
3. 验证：push 后 Godot CI / Test tooling / Agent documentation 三绿。
4. 回滚：纯资产再生 + 单文件工具修改，`git revert` 即可。

**Step 1 — 分支保护（≤1 小时，Owner 在 GitHub 设置界面操作）**
- main：Require pull request before merging；Require status checks：`Godot CI`、`Test tooling`、`Agent documentation`（按 workflow 名以界面实际展示为准）；禁止 force push/delete。
- 风险：单人+Agent 工作流会略慢；收益：这是唯一无法被「顺手合并」绕过的闸门。
- 备注：审查环境读不到保护配置（403），实施后用一次「红 PR 尝试合并被拒」做验收。

**Step 2 — CODEOWNERS 补齐（≤0.5 小时）**
- 追加：`/assets/models/` @BrainEno、`/assets/characters/` @BrainEno、`/docs/screenshots/` @BrainEno、`/data/` 已覆盖。
- 开启 Require review from Code Owners；视觉路径 PR 由 Owner 在 review UI 显式 Approve（这一下点击就是「视觉验收」的落点与留痕）。

**Step 3 — 验收留痕（≤0.5 天，改 `.github/pull_request_template.md` + AGENTS.md 一行）**
- PR 模板加「视觉验收」小节：触发 `assets/**`、`docs/screenshots/**` 路径的 PR 必须贴 capture artifact 链接 + 与基线的并排对照（基线 = 上一轮已验收目录，#460 的子目录方案）；Owner 在该小节回复一句批准（可被 GitHub 搜索）。
- AGENTS.md 加一条 Agent 硬规则：触碰 OWNER-LOCKED 路径的 PR，Agent 会话**不得执行 merge**，停在 Ready 等人工。

**Step 4 — 证据可追溯（0.5–1 天，对应 #460）**
- `capture_brow_review.gd` 输出改到 `docs/screenshots/character_brow/<date>-<head8>/`；旧轮 `historical` 化；每轮 README 记 commit/engine/GLB 哈希。
- 验证：连续两轮 capture 无同名覆盖。

**Step 5 — 闭环当前主角状态（0.5–1 天，依赖 #384）**
- 用同条件引擎 capture 出「V1 离线基线 vs 当前 main」四视图 + 近景并排；Owner 对照后要么确认收官，要么把眼睑/眼形差异转成窄范围修复单。
- 这是 §4.2-3 存疑的唯一裁决手段。

**依赖关系：** Step 0 →（先有绿 main）→ Step 1 → Step 2/3 → Step 4/5 可并行。预计总投入 2–3 个工作日（其中 Owner 界面操作 <1 小时）。

**影响面：** 无业务代码改动；仅资产再生、一个工具文件、模板与配置。回滚全部可 `git revert`。

## 9. 推荐开发顺序

1. **#457 + #459**（绿 main，一切前提）
2. **#458 Step 1–3**（保护 + CODEOWNERS + 验收留痕）
3. **#460 + #384**（证据基线化 + 主角状态闭环裁决）
4. **#345**（P1 内容：序章占位文本，发布阻断项）
5. **#374/#373/#371/#375**（持久化故障注入回归——四个 issue 共享一套 FaultIO 测试基建，一并做）
6. #220/#219（仓库瘦身：截图历史外移、分支清理）
7. 其余内容/玩法路线图类按 MAP_PLAN 推进。

## 10. 未解决的问题与验证边界

| 事项 | 边界 |
|---|---|
| 引擎内运行时行为（导航、对话、存档恢复） | 本环境无 Godot 4.7.2 二进制（官方下载源 302/网络白名单不可达；godot-builds API 元数据可读但 300s 下载超时两次）。全部运行时结论为静态验证或引用 CI/历史 capture，未实机复现 |
| `tools/prepare_teacher_n.py --check`、`tests/character_geometry_test.py` | 缺 `meshoptimizer`（编译需 `Python.h`，环境无 python3-dev）——CI 的 `.venv` 可跑，未复核 |
| 分支保护配置 | API 403；「无强制门禁」的判断来自合并行为（红检查 head 秒合并），不是读到的配置 |
| #456 后引擎近照眼睑低垂 vs V1 基线 | 视觉判断基于历史截图对比与像素差，**未定位到几何 or look or 光照根因**；列为待验证，不下结论 |
| #389 实验室门 CI 失败根因 | 近五次 location-art-capture 全绿，无法在静态环境复现；保留观察 |
| UI 性能、渲染帧率、内存 | 无测量，不做任何断言 |
| 审查者模型/框架信息 | 见附录 §A.4：模型 ID 不可确认处一律标「未知」 |

## A. 附录：工作记录（可审计摘要）

### A.1 使用的工具与接口
`git`（log/show/worktree/cat-file/merge-base，含 `git fetch --unshallow`）、`gh`（issue list/view/create、pr view/checks/timeline、run list/view、api：actions runs/jobs/check-runs annotations、commits pulls、branches protection→403）、GitHub REST API（runs 46475040999/46475041097/46481155788/46481155902 等）、python3（numpy+PIL 截图分析脚本，/tmp 内，未入仓）、两个 git worktree（`7b477023` 主工作区、`e1975fcd` /tmp/wis-main）。

### A.2 阅读的核心文件与调用链
`AGENTS.md`、`README.md`、`docs/ARCHITECTURE.md`、`docs/MODULE_INDEX.md`、`docs/GLOSSARY.md`、`docs/CHARACTER_MODEL_STANDARD.md`、`docs/CHARACTER_ART(.zh-CN).md`、`docs/archive/full-code-review.md`、`WHERE_IS_SCHOOL_AUDIT_REVIEW.md`；主角链：`tools/head_v2.py`、`tests/head_v2_test.py`、`art/characters/build_character_looks.py`、`art/characters/look_experiments.py`、`art/protagonist_reconstruction_review/HAIR_RESTORE_REVIEW.md` + 22 张渲染图、`docs/screenshots/character_brow/`（历史 4 版）、PR #452/#455/#456 正文与 timeline；持久化链：`scripts/save/save_file_store.gd`、`scripts/save/settings_store.gd`、`scripts/autoload/save_manager.gd`、`scripts/autoload/settings_manager.gd`、`scripts/i18n/loc.gd`、`scripts/dialogue/read_log.gd`；交互链抽查：`interaction_controller.gd`、`location_flow.gd`、`dialogue_controller.gd`、`concussion_view.gd`、`game_state.gd`；CI：`godot-ci.yml`、`test-tooling.yml`、`agent-docs.yml`、`character-brow-capture.yml`、`setup-godot action`、`check_docs_index.py`、`check_commit_messages.py`、`check_gdscript_quality.py`。

### A.3 验证等级标注
**源码验证：** §2.2 调用链、§4 时间线 diff、§7 A/B 类判定、#457/#459/#460 根因。**测试验证（本机实跑）：** head_v2 check+tests、q_model_prepare、placeholders、story_flags、gdscript inventory、docs_index、24 个工具 `--check`。**CI 证据引用：** main 三个 workflow 的失败 step、PR 时间线间隔、capture runs。**静态推断/未验证：** §10 全表。**视觉判断：** §4.2-3（有图有像素差，但根因未定位）。

### A.4 误判与修正记录
1. 初看 CI 红灯误以为 Q 资产管线（`prepare_q`）损坏——实跑通过后定位到真正的脱节是 look 生成器↔q_look.tres，修正为 #457。
2. 初测眉毛像素时把发绀阴影计入统计导致左右读数失衡——改为裁剪放大图逐张目视 + 全帧差分佐证，放弃被污染的条带统计作为结论依据。
3. 初读 `build_character_looks.py --check` 的退出码经管道 tail 丢失（echo 显示 0）——改为无管道直跑确认 exit 1，并纠正报告中所有退出码引用。
4. 工作区基线（7b477023）落后 main 一个 PR：所有 main 级验证改在 `e1975fcd` worktree 复跑后才写入报告。
5. 初判「PR 无任何检查」——`gh pr checks` 的「no checks reported」与 run 列表矛盾；拉 pull_request 事件 run 后修正为「检查存在且已失败，合并未等待」。

### A.5 环境信息
- 模型提供商 / 具体模型 ID：**未知**（执行环境不暴露；Arena.ai Agent Mode 框架，模型可含 Claude/ChatGPT/Gemini 等多种）。
- Agent 框架：Arena.ai Agent Mode（版本未知）；推理模式：未知（未获得可确认的推理配置）。
- 可用工具：bash（sandbox）、git/gh（GitHub 实际读写：创建 issue ✓、push 分支 ✓；分支保护读取 ✗ 403）、文件系统读写、process 工具；外网白名单：github.com/api.github.com/codeload、npm、pypi/files.pythonhosted（godot-builds 资产下载 302 可达但下载超时）。
- 终端/文件系统/GitHub 权限：终端 ✓、文件系统 ✓（仓库根 `/home/user/where-is-school`）、GitHub issue/PR 读 ✓、issue 创建 ✓、合并 ✗（本任务也不允许）。

### A.6 三个最重要的技术判断及证据
1. **main 红灯的根因是共享生成器与资产的脱节，不是生成器本身坏**——实跑生成器得到恰好 4 处 `shadow_fill_lift` diff，且同链 `prepare_q --check` 通过。
2. **验收失灵是通道问题而非意愿问题**——两个 PR 的 head 检查在合并前已经 failure（run 列表时间戳），ready→merge 间隔 5/10 秒；AGENTS.md 的 OWNER-LOCKED 条款（`82d2f5d1` 加入）本身就是在同一次红灯合并里写进仓库的。
3. **发型恢复是改进、面部恢复方向正确但未闭环**——`head_v2.py check`/9 测试本机双绿 + 五视图对比图（几何级一致）支持前半；当前 main 引擎近照与 V1 基线的眼睑差异（有图、有 2.6% 像素差）支持后半。
