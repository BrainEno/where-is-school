# CI 架构与视觉证据治理规范

> **状态：** 现行
> **最后核对：** 2026-12-27
> **负责人：** CI / 工程 Agent
> **取代者：** 本页是全仓 GitHub Actions 分层架构、Q 模型可复现性检查与视觉证据管线的现行规范；全量 34 个工作流清单见 [CI_WORKFLOW_INVENTORY.md](CI_WORKFLOW_INVENTORY.md)

## 1. 四层 CI 架构（4-Tier CI Architecture）

仓库全部 34 个 GitHub Actions 工作流按职责与反馈速度划分为四个层级，保证快速反馈与回归覆盖不冲突：

| 层级 | 目标 | 代表工作流 | 触发策略 | 预期耗时 |
|---|---|---|---|---|
| **Tier 1：Fast CI** | 秒级/分钟级静态契约、文档索引、提交信息、Python 工具单测、UI 指纹与基础语法门禁 | `agent-docs.yml`、`test-tooling.yml`、`screenshot-evidence.yml`、`legacy-blender-sculpt.yml` | PR / `main` push；`screenshot-evidence.yml` 按文档/证据/UI 依赖路径触发 | 0.5–6 min |
| **Tier 2：Change-scoped CI** | 变更精准触发的场景截图、视觉证据、角色评审、移动触控回归与作者工作流 | `dialogue-identity-capture.yml`、`exploration-capture.yml`、`playthrough-capture.yml`、`location-art-capture.yml`、`classroom-art-evidence.yml`、`classroom-anomaly-capture.yml`、`laboratory-capture.yml`、`character-art-capture.yml`、`q-model-capture.yml`、`mobile-ci.yml`、`authoring-ci.yml` 等 | PR 按显式依赖路径触发，禁止对无关目录使用宽泛通配（`scenes/**`、`scripts/**`、`data/**`、`assets/**`） | 2–15 min |
| **Tier 3：Full Regression** | 全量 Godot 静态契约、资产导入、150+ 独立测试与主干合并后回归 | `godot-ci.yml`（7 个并行 Job）、`playthrough-capture.yml`（`main` push）、`mobile-ci.yml`（`main` push） | PR 与 `main` push；`godot-ci.yml` 拆分为 `import-and-smoke` + 5 个并行域分片 + `display-input` | 8–12 min（原 33–38 min） |
| **Tier 4：Release Validation** | 桌面三平台打包（Windows/Linux/macOS）与原生移动端构建（Android/iOS） | `release.yml`、`build-android.yml`、`build-ios.yml`、`mobile-tooling.yml` | `v*` 标签发布、手动 dispatch 或打包配置变更 PR；Tag/主干发布永不自动取消 | 10–30 min |

## 2. `godot-ci.yml` 并行分片与导入缓存

原单体 `validate` Job 串行执行 32 个步骤和 151 条 `run_check` 命令，单次耗时 33–38 分钟。重构后拆分为 7 个职责清晰的 Job，保留 100% 既有测试注册与 `tools/ci_run_check.sh` 严格判定（任何 `Parse Error`、`SCRIPT ERROR` 或缺失 `PASS:` 均失败）：

1. **`import-and-smoke`**（前置门禁，~2.5 min）：执行静态与资产契约检查、Godot `--import`、`.import` 侧车审计、`smoke_test.gd`、`tests/run_offline_diagnostics.sh`，并将 `.godot` 与重写后的 `**/*.import` 侧车一并写入 `actions/cache/save`（避免下游分片出现 `.import` 与 `.godot/imported/*` 哈希漂移）。
2. **五个并行域测试分片**（`needs: [import-and-smoke]`，各自通过 `actions/cache/restore` 复用 `.godot` + `**/*.import`，缓存未命中时自动回退执行 `--import`；按实测耗时均衡分片，将单分片峰值从 ~11.5 min 压降至 ~7.5 min）：
   - `tests-narrative-dialogue`（45 项）：叙事流、检定框架、对白运行时/校验/双语一致、序章流程、存档、日志、编辑器。
   - `tests-character-animation`（17 项）：角色骨骼动画、运行时动画、主角/Q 模型、重定向、同伴路径与视线，以及负载均衡迁入的 `corridor_art`。
   - `tests-gameplay-interaction`（34 项）：相机轨道与切换、遮挡淡出、导航、交互提示与高亮、自由活动，以及负载均衡迁入的 `prologue_art` 与 `school_room_tour`。
   - `tests-rendering-ui`（33 项）：表现主义渲染框架、着色器状态、标题/设置/HUD 多分辨率布局、字体与音频，以及负载均衡迁入的 `school_rooms`。
   - `tests-assets-world`（22 项 + 2 项压测）：模型与道具导入放置、教室/实验室/操场/走廊切片、空间建筑检查、负载均衡迁入的 `location_exit_matrix`，以及内容加载与房间压测。
3. **`display-input`**（独立并行，~3 min）：Xvfb 下显示模式、分辨率与输入设备回归。

## 3. `prepare_q.py --check` 单一权威与语义级 GLB 比对

- **根因定位**：`assets/models/q/new-Q.glb` 在同一 CPU/BLAS 下 100% 确定性；但 GitHub `ubuntu-24.04` 异构 x86_64 宿主（Intel Xeon vs AMD EPYC 的 FMA/AVX2/AVX-512 OpenBLAS 核）在 `np.linalg.inv` 矩阵运算中引入 $10^{-17}\text{–}10^{-15}$ 级 `float64` 舍入差异，导致 `nodes[].translation`/`rotation` JSON 长度变化（如 `0.0` vs `-2.7755e-17`），使原裸字节比对（`OUTPUT.read_bytes() != result`）在未改动 Q 资产的 PR 上随机误报。
- **治理方案**：
  1. `tools/prepare_q.py` 新增 `compare_glb_semantically()`：保持拓扑结构、网格/材质/节点命名、全部整型索引与骨骼权重、全部内嵌 WebP 纹理**逐字节严格一致**；仅对浮点数组与节点 TRS 允许 $\le 10^{-6}$ 的次 ULP 浮点容差，并在真实差异时输出完整诊断（提交/生成 SHA-256、源文件 SHA、Python/OS/NumPy 版本、前 10 条精确语义差异与修复命令）。单元测试见 `tests/prepare_q_test.py`。
  2. **去重与职责边界**：移除 `godot-ci.yml` 中重复执行的 `tools/prepare_q.py --check`，由 `test-tooling.yml` 作为唯一权威入口；PR 上仅在 Q 资产、构建脚本或 `tools/requirements.txt` 变更时执行全量重构建校验，`main` push 与手动 dispatch 始终全量校验；`model_library.py --check` 继续在所有 PR 上校验模型结构与引用完整性。

## 4. 视觉证据管线与 UI 依赖清单单一事实源

- **只读交付原则**：所有截图与视觉证据工作流均采用 `permissions: contents: read`，禁止自动向 PR 分支 `git commit` / `git push` 二进制截图（已重构 `exploration-capture.yml` 改为 Artifact 上传 + `GITHUB_STEP_SUMMARY` 哈希表）。
- **UI 视觉依赖单一事实源**：`tools/ui_visual_manifest.json` 统一声明决定对话与叙事阅读界面视觉外观的 14 个文件（`dialogue_panel.tscn`、`check_overlay.tscn`、模块化 `dialogue_panel_*.gd`、`dialogue_choice_view.gd`、`dialogue_mode_bar.gd`、`dialogue_portrait_view.gd`、`narrative_entry_renderer.gd`、`narrative_stream_view.gd`、`check_overlay.gd`、`notebook_paper.gd`、`scripts/theme/palette.gd`）。
- `tools/screenshot_evidence.py` 与 `tests/evidence_contract.gd` 共同读取该清单计算 `ui_fingerprint`；`tests/screenshot_evidence_test.py` 自动验证清单文件存在性、Python/GDScript 一致性、修改任一对话/叙事 UI 模块必使指纹失效，以及修改无关文档/工具不误触发失效。

## 5. 并发、超时与 Artifact 留存策略

- **全仓 Concurrency 覆盖（32/34；2 个手动/可复用移动端构建契约豁免）**：所有 PR 预览与测试工作流及 `release.yml` 均配置 `concurrency`，PR 路径使用 `group: ${{ github.workflow }}-${{ github.event.pull_request.number || github.ref }}` 且 `cancel-in-progress: ${{ github.event_name == 'pull_request' }}`；`main` push、手动 dispatch 与 `v*` 标签发布永不自动取消；`build-android.yml` 与 `build-ios.yml` 按 `tests/mobile_tools_test.py` 契约保持无 `concurrency` 以便并发手动/reusable 构建互不阻塞。
- **Artifact 留存**：非发布类截图、日志与取证 Artifact 统一设置 `retention-days: 14`，发布包保持默认策略。
- **动作安全钉死**：全部外部 Action 仍由 `tools/check_workflow_action_pins.py` 强制 40 位 commit SHA 钉死，引擎版本唯一来源为 `.godot-version`。
