# 两套开发者调试模式的对照（#395）

`main` 已经用 #489（B/C/D）、#490（E/F）、#491（G：真正的 MJPEG AVI 录制）交付了一套完整的调试模式（`scripts/debug/` + `scripts/ui/debug_entry.gd`）。本分支带着**另一套**独立实现（`scripts/dev/debug/`，13 个文件，A–G 全阶段）。

这份文档不是推荐信，是**对照表**：两套都在仓库里、都能跑、都各自有测试。任何一支判定谁留谁去，应当依据下面的行为差异，而不是依据哪一套先合进来。

## 0. 先说结论：本分支不再"多出"任何能力

本分支开工时，`main` 只到 D。写完 A–G 再合并回来，`main` 已经用 #490/#491 把 E、F、G 全部补齐了，而且做得比本分支细。所以诚实的说法是：

**能力上，`main` 是超集或至少持平；本分支剩下的独特之处是三样工具，不是三样功能。**

1. **跨进程的术语写回工具链**：本套把改动做成**补丁文件**，由 `tools/authoring/apply_locale_patch.py` 在游戏之外复查后写回仓库，`tests/locale_patch_test.py` 单独覆盖校验规则（拒绝未知 key、空值、占位符变化、同语言重名）。`main` 的 `debug_glossary` 是在游戏里直接改 `res://data/locale`，两阶段暂存 + 单步撤销。**两条路都有价值，`main` 那条更快，本套这条可被离线测试单独钉住**。
2. **"读不到什么"的显式清单**：证据目录的 `report.json` 里有一个 `missing` 数组，把这一帧读不到的字段逐个列名（而不是写成空串或猜一个默认值）。`main` 的 `issue.json` 记的是读到的场景事实。
3. **两套实现的互斥开关被写成代码而不是文档**（见第 0.5 节）。这一条只在两套共存时才有意义。

除此之外，本分支的录制**不如** `main`：见第 2 节的开头。

## 0.5 两套如何共存

两套都抢同一排功能键（F10 面板、F7 标记、F12/F8 截图、F5 录制），所以**同一时刻只装一套**：

| 想要 | 启动方式 | 谁在跑 |
|---|---|---|
| 已交付的那套（默认） | 普通开发运行 / `--script ... -- --dev-run` | `scripts/debug/`，由 `DebugEntry` 装 |
| 另一套 | 加 `-- --debug-mode-alt`（或 `WHERE_IS_SCHOOL_DEBUG_MODE_ALT=1`） | `scripts/dev/debug/`，由 `Session` 装 |

落地方式：

- `scripts/ui/game_session.gd`：只有请求了 alt 才 `attach` alt；否则一律交给 `DebugEntry`。
- `scripts/ui/debug_entry.gd`：请求了 alt 时 `handle_shortcut_input()` 直接返回，不抢 F10。
- `scripts/dev/debug/entry.gd::should_start()`：**必须**显式请求，不再继承 `development_default()`——继承正是"两套同时装上"的成因；`requested()` 同时认 `--debug-mode` 与 alt 两个开关，否则 `Session` 的安装会是个空操作。
- `tests/debug_mode_test.gd` 属于已交付那套；`tests/debug_mode_alt_test.gd`、`tests/debug_mode_cost_test.gd` 属于本套，命令行都带 `--debug-mode-alt`。

## 1. 逐项对照

| 需求（#395） | 已交付：`scripts/debug/` | 另一套：`scripts/dev/debug/` |
|---|---|---|
| 统一入口 / 非阻塞 UI | `debug_manager` 持有 panel/overlay/perf/evidence/recorder，F10 装、面板按钮关；strip 鼠标穿透 | `entry.attach()` 装一个 `CanvasLayer`；浮层 `MOUSE_FILTER_IGNORE` |
| 可配置且不撞键 | `DEFAULT_KEYS` + `user://debug_mode.cfg`，`key_for()` 对照 input map | 默认值 + `debug/hotkeys/*` 项目设置 + `--debug-hotkeys "screenshot=F8"`；冲突时报出**是谁**占了这个键，拒绝后保留上一份可用配置 |
| 截图 | `session_dir()` 下 `prefix_时间戳.png`，重名加序号，永不覆盖；可选带/不带浮层 | `user://debug_screenshots/`，毫秒+序号唯一名，**另有同名 `.json` 附注**；同样可选叠加 |
| 问题证据 | `issue_NNN/shot.png` + `issue_NNN/issue.json`（场景事实 + 描述） | `user://debug_evidence/<时间>_<序号>/frame.png + report.json`；**多一项 `missing` 清单**，逐个列出这次读不到的字段 |
| 性能浮层 | `debug_perf` 环形缓冲 120 帧、可折叠、sparkline；数字分「引擎 / 采样 / 不可得」，GPU 帧时间明确写不可得；隐藏时停采样 | `perf_monitor` 240 帧窗口、历史分桶；`rows()` 每条带 `source`（engine / sampled / unavailable），不可得行**值为空**并附 `why`；无 `_process`，20 Hz Timer 采样 |
| 世界检视 | `debug_inspector` 317 行，区分节点名 / 对象 id / 词条 key / 显示名 | `world_inspector` 113 行，同样五层区分，**另有**"提示是写死字面量 → 切换语言不会变"的显式问题项 |
| 术语编辑 | `debug_glossary` 直接改 `res://data/locale/*.json`，两阶段暂存 + 失败不动文件 + 单步撤销 + 运行时重载 | `glossary_overlay` **只改内存覆盖层**（`L10n.set_overlay()`），导出补丁文件，由 `tools/authoring/apply_locale_patch.py` 复查后写回仓库；拒绝未知 key / 空值 / 占位符变化 / 同语言重名，拒绝时一个词条都不写 |
| 场景导航 | `debug_navigator` 323 行，从 `data/story/locations.json` 读，含受保护传送 | `scene_navigator` 178 行，同样只读注册表并校验 spawn；进入条件只报数据声明过的，没声明写「未声明」；传送先 `Save.suspend_writes(true)`，暂停不了就拒绝 |
| 录制（G） | **更强**：`debug_recorder.gd` 293 行，纯 GDScript 写**真正的 MJPEG AVI**——固定 224 字节头、每帧追加 `00dc` 的 JPEG、停止时回填 `dwTotalFrames`/`dwLength` 并追加 `idx1`，落盘即可播放；24 fps 节流、尺寸不符的帧计为跳过、关闭模式时先收尾；headless 先取帧再建文件，取不到就不创建 | **更弱**：`recorder.gd` 只**报告** 4.7.2 能做什么——`--write-movie` 正在录时读帧数、没在录时给出可复制的重开命令、以及逐帧抓取的 fallback；`F3` 抓的是**帧序列**，manifest 写 `video: false`。**不产生视频文件** |
| 发行隔离 | `scripts/debug/` 被预设排除，`entry` 在包里就 inert | `scripts/dev/debug/` 同理；`tests/debug_mode_release_test.gd` **直接读 `export_presets.cfg`** 断言每个预设都排除 `scripts/dev/*` |

## 2. 必须承认的三件事

1. **录制上本分支输了。** 本分支的 `recorder.gd` 在文档里写"4.7.2 没有 `Engine.start_movie`，所以运行中起停不可能"——这句话本身没错，但它推出"所以只能给重开命令 + 帧序列"这一步是**多余的谨慎**：#491 用纯 GDScript 写 AVI，不需要任何引擎绑定就做到了运行中起停。本分支的这段文字现在应当改成引用 `debug_recorder.gd`，而不是当作限制陈述。
2. **术语写回上 `main` 更快，本分支更可测。** `main` 在游戏里一键落盘，只靠单步撤销兜底；本分支多一步，但校验规则能被 `tests/locale_patch_test.py` 在没有引擎、没有画面的情况下逐条跑。合成方向是：面板里直接编辑，落盘仍走补丁工具。
3. **"两套并存"的代价是实打实的**：两套面板、两套测试、`Session` 里多一个开关、CI 多一步。本分支的价值只在第 0 节列的三样工具；如果那三样被吸收进 `scripts/debug/`，这套就没有继续存在的理由，应当整目录删除而不是长期并行。

## 3. 要并进去，只需做这三件事

1. 把 `missing` 清单加进 `main` 的 `issue.json`（`debug_evidence.gd` 里已有框架，加一个读不到的字段来源即可）。
2. 把 `tools/authoring/apply_locale_patch.py` + `tests/locale_patch_test.py` 接到 `main` 的 `debug_glossary` 的导出按钮上，落盘走补丁而不是直接写 `res://`。
3. 删掉本分支的 `recorder.gd` 与 `stills_runner.gd` 的"不能录"叙述，改为指向 `debug_recorder.gd`；`scenes/dev/debug_capture.tscn` 与 `tools/debug_mode_capture.py` 仍可用于 CI 里的静帧回归。

三件事都不需要保留 `scripts/dev/debug/` 的其余部分。
