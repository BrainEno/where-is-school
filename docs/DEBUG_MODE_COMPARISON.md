# 两套开发者调试模式的对照（#395）

`main` 已经用 #489 交付了一套调试模式（`scripts/debug/` + `scripts/ui/debug_entry.gd`，分阶段做到 B/C/D/E/F）。本分支带着**另一套**独立实现（`scripts/dev/debug/`，13 个文件，含 G 录制）。

这份文档不是推荐信，是**对照表**：两套都在仓库里、都能跑、都各自有测试。任何一支判定谁留谁去，应当依据下面的行为差异，而不是依据哪一套先合进来。

## 0. 两套如何共存（关键约束）

两套都抢同一排功能键（F10 面板、F7 标记、F12/F8 截图），所以**同一时刻只装一套**：

| 想要 | 启动方式 | 谁在跑 |
|---|---|---|
| 已交付的那套（默认） | 普通开发运行 / `--script ... -- --dev-run` | `scripts/debug/`，由 `DebugEntry` 装 |
| 另一套 | 加 `-- --debug-mode-alt`（或 `WHERE_IS_SCHOOL_DEBUG_MODE_ALT=1`） | `scripts/dev/debug/`，由 `Session` 装 |

落地方式：

- `scripts/ui/game_session.gd`：只有请求了 alt 才 `attach` alt；否则一律交给 `DebugEntry`。
- `scripts/ui/debug_entry.gd`：请求了 alt 时 `handle_shortcut_input()` 直接返回，不抢 F10。
- `scripts/dev/debug/entry.gd::should_start()`：**必须**显式请求，不再继承 `development_default()`——继承正是"两套同时装上"的成因。
- `tests/debug_mode_test.gd` 属于已交付那套；`tests/debug_mode_alt_test.gd`、`tests/debug_mode_cost_test.gd` 属于本套，命令行都带 `--debug-mode-alt`。

## 1. 逐项对照

| 需求（#395） | 已交付：`scripts/debug/` | 另一套：`scripts/dev/debug/` |
|---|---|---|
| 统一入口 / 非阻塞 UI | **有**：`debug_manager` 持有 panel/overlay/perf/evidence 四个子节点，F10 装、面板按钮关；strip 鼠标穿透 | **有**：`entry.attach()` 装一个 `CanvasLayer`；浮层 `MOUSE_FILTER_IGNORE`；两种实现都是一次装一套 |
| 可配置且不撞键 | **有**：`DEFAULT_KEYS` + `user://debug_mode.cfg`，`key_for()` 对照 input map | **有**：默认值 + `debug/hotkeys/*` 项目设置 + `--debug-hotkeys "screenshot=F8"`；冲突时报出**是谁**占了这个键，拒绝后保留上一份可用配置 |
| 截图 | **有**：`session_dir()` 下 `prefix_时间戳.png`，重名加序号，永不覆盖；可选带/不带浮层 | **有**：`user://debug_screenshots/`，毫秒+序号唯一名，**另有同名 `.json` 附注**（当时的事实）；同样可选叠加 |
| 问题证据 | **有**：`issue_NNN/shot.png` + `issue_NNN/issue.json`（场景事实 + 描述） | **有**：`user://debug_evidence/<时间>_<序号>/frame.png + report.json`；**多一项**：`missing` 清单，把"这次读不到的字段"逐个列名，不写成空串 |
| 性能浮层 | **有**：`debug_perf` 环形缓冲 120 帧、可折叠、sparkline；数字分「引擎 / 采样 / **不可得**（GPU 帧时间明确写不可得）」；隐藏时连采样一起停 | **有**：`perf_monitor` 240 帧窗口、历史分桶；`rows()` 每条带 `source` 字段（engine / sampled / unavailable），不可得行**值为空**并附 `why`；同样无 `_process`，20 Hz Timer 采样 |
| 世界检视 | **有**：`debug_inspector` 317 行，区分节点名 / 对象 id / 词条 key / 显示名 | **有**：`world_inspector` 113 行，同样的五层区分，**另有**"提示是写死字面量 → 切换语言不会变"的显式问题项 |
| 术语编辑 | **有**：`debug_glossary` 直接改 `res://data/locale/*.json`，两阶段暂存 + 失败不动文件 + 单步撤销 + 运行时重载 | **有（另一条路）**：`glossary_overlay` 只改**内存覆盖层**（`L10n.set_overlay()`），改成补丁文件，由 `tools/authoring/apply_locale_patch.py` 复查后写回仓库；拒绝未知 key / 空值 / 占位符变化 / 同语言重名，**拒绝时一个词条都不写** |
| 场景导航 | **有**：`debug_navigator` 323 行，从 `data/story/locations.json` 读，含受保护传送 | **有**：`scene_navigator` 178 行，同样只读注册表并校验 spawn；进入条件只报数据声明过的，没声明写「未声明」；传送先 `Save.suspend_writes(true)`，暂停不了就拒绝 |
| 录制（G） | **未实现**：面板「尚未实现（按阶段交付）」里点名 Phase G | **有**：`recorder` 按 4.7.2 事实分三态——`--write-movie` 正在录（读帧数）/ 需要重开（给出可复制的命令）/ 不可得；`F3` 逐帧抓取真实画面 + `manifest.json` 写明 `video: false`；`tools/debug_mode_capture.py` 用**同一个解码器**量两边的帧数与"相邻帧真的不同"的帧数 |
| 发行隔离 | 有：`scripts/debug/` 被预设排除，`entry` 在包里就 inert | 有：`scripts/dev/debug/` 同理；`tests/debug_mode_release_test.gd` **直接读 `export_presets.cfg`** 断言每个预设都排除 `scripts/dev/*` |

## 2. 值得互相借的两处

1. **已交付那套的术语编辑器**直接写 `res://data/locale`，作者在游戏里按一下就落在仓库文件上——快，但"改错了"只有单步撤销，且写入发生在运行时。另一套走「内存覆盖 → 导出补丁 → 仓库外工具复查再写」，慢一步，但写盘发生在游戏之外，且校验规则可被 `tests/locale_patch_test.py` 单独覆盖。两者可以合成一条：面板里直接编辑，落盘仍走补丁工具。
2. **另一套的 `missing` 清单**（证据里逐项列出读不到的字段）可以直接补进已交付那套的 `issue.json`；反过来，已交付那套的 `sparkline` 与折叠让浮层更适合长时间开着，比另一套的分桶条更省地方。

## 3. 结论（供决策，不含倾向）

- 如果只保留一套：已交付那套在 B/C/D/E/F 上更完整（UI 更成熟、有撤销、有 sparkline、有导航 UI），缺的只有 G 录制；另一套唯一的**能力缺口补充**是录制 + 补丁式术语写回 + `missing` 清单。
- 如果两套并存（本分支当前状态）：代价是两套测试、两套面板、`Session` 里多一条互斥开关；收益是 G 录制与补丁工具链现在就能用，且行为差异可以并排验证而不是靠文字描述。
