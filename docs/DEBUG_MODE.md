# Developer Debug Mode · 开发者调试模式

一个开发构建里的工具层：按一个键看性能、截图、标记问题、录一段画面、跳到别的房间、改一个术语。它只存在于开发运行里，发布的游戏不携带它。

## 1. 它是什么，为什么是一层独立的代码

Debug Mode 是 `scripts/debug/` 下的一组小工具，由一个节点（`scripts/debug/debug_mode.gd`）在运行中的世界里安装一次，其余每个文件只负责一件事：

| 文件 | 一件事 |
|---|---|
| `debug_mode.gd` | 安装、按键、拥有所有工具与它们的生命周期 |
| `debug_panel.gd` + `pages/*.gd` | 窗口与七页内容；只有视图，没有状态 |
| `debug_overlay.gd` | 常驻细条：帧率、最差一帧、卡顿、趋势、按键提示 |
| `frame_watchdog.gd` | 帧率窗口、卡顿与抖动的唯一每帧钩子 |
| `debug_performance.gd` | 引擎计数，以及**拿不到**的那些和原因 |
| `debug_capture.gd` | 在画完一帧之后读窗口，PNG 落盘 |
| `debug_world_snapshot.gd` | 房间、玩家、镜头、对话、旗标的只读快照 |
| `debug_evidence.gd` | 一次「标记」：截图 + `report.json` |
| `debug_recorder.gd` | 一段录制：`clip.gif` + `frames/*.png` + `take.json` |
| `gif_writer.gd` | GIF89a 编码器；没有外部依赖，逐帧增量编码 |
| `scene_catalog.gd` | 场景导航的目录，从数据与场景求出，不扫目录 |
| `debug_teleport.gd` | 走游戏自己的换房间路径跳过去，并说明为什么有时不能 |
| `glossary_editor.gd` | 术语表：改运行里的显示，永不写 `data/` |
| `debug_keys.gd` / `debug_bindings.gd` | 默认键、冲突规则、记住改过的键 |
| `author_workspace.gd`（在 `story_editor/`） | 所有开发者文件的唯一写入边界 `user://dev/**` |

为什么不是 `@tool`、不是编辑器插件：它要读的是**正在运行的世界**（玩家、`LocationHost`、对白控制器）和**真实的帧时间**。编辑器里没有这些东西，而在游戏里截图、录屏、跳房间，才是作者遇到 bug 时真正要做的动作。

## 2. 安装门：谁能拥有它

安装是 `DebugMode.install(root, world)`，门是一条三个事实的规则（`DebugMode.allowed()`）：

```gdscript
static func allowed(scripts_present: bool, developer_run: bool, developer_window: bool) -> bool
```

三条全真才可以装：

* **构建里带着这些脚本**——`StoryEditorEntry.scripts_present()`。发布导出**根本不含** `scripts/debug/`：每个导出预设都排除它，`tools/verify_build.py` 也把它的路径列为禁用资源。
* **这是开发者的一次运行**——`StoryEditorEntry.development_run()`：调试构建，或 `--dev-run`，或测试强制打开的那个窗口。
* **这是有人坐在前面的窗口**——`StoryEditorEntry.development_window()`：桌面运行；headless（导入、批处理）、CI 的播放视图、`--script` 测试、手机包一律不算。

发布构建里 `verify_build.py` 是第二把锁，运行时的门是第三把。两者都在 `tests/debug_mode_test.gd` 里被断言，包括每一条为假的情形。

## 3. 按键

| 行为 | 默认键 | 说明 |
|---|---|---|
| 打开 / 关闭面板 | **F10** | |
| 截图 | **F8** | 在 `RenderingServer.frame_post_draw` 之后读，写 worker |
| 标记问题 | **F7** | 截图 + `report.json` |
| 开始 / 结束录制 | **F6** | 上限 30 秒 / 720 帧 |
| 冻结 / 解冻常驻细条 | **F5** | |
| **PING（保留）** | **F4** | 见 [#497](https://github.com/BrainEno/where-is-school/issues/497)；`debug_keys.gd` 已把它从可用键里留出 |

不能用的键：F1（Windows 帮助）、F2、F3、F9（剧情编辑器）、F11（全屏，`project.godot` 的 `toggle_fullscreen`）、F12（开发工具）、Esc（取消 / 返回）、PrintScreen（系统截图）。字母键也一律不接受——它们属于游戏操作。

改键保存在 `user://settings.cfg` 的 `[authoring] debug_tools`，一个动作一个键码（`{"open": 4194345, ...}`），由 `debug_bindings.gd` 经 `SettingsStore` 写入，**不是** 第二个直接写设置文件的节点。写失败时键仍然对这次运行有效，面板会说出来。

冲突不是自动「修复」的：两个动作抢同一个键会**两个都不执行**，`debug_keys.gd` 的 `conflict()` 说出占用者，快捷键页把冲突列出来。

## 4. 面板的七页

窗口是 `CanvasLayer` 第 80 层（常驻细条第 78 层，所以在它下面），根 `Control` 忽略鼠标，只有窗口本身接住输入。`DebugMode` 截图前会把两层一起藏起来，拍完再恢复——干净截图不依赖当前打开了哪一页。

* **性能**：帧率、帧时间直方图、卡顿 / 抖动、引擎计数表。每个数字都标了来源：`引擎提供`、`本项目采样`、`不可靠`。**没有 CPU% / GPU%**——公共 API 没有这个数，页面把它列进「拿不到的数据」并给出原因，而不是编一个数字。叠层自己的开销（µs/帧）也在这一页，因为「是不是这个工具在掉帧」应该是一个测量结果。
* **世界**：当前房间、玩家与镜头位姿、交互目标、正在播放的对话 / 检视、全部剧情旗标、房间里每个交互物。只读，手动刷新——每帧走一遍世界会改变它测的东西。
* **场景**：`SceneCatalog` 的目录，每行写清能不能进去（`正常` / `需要旗标` / `进不去` / `起点`）和门要哪个旗标。跳转走 `DebugTeleport`。
* **术语**：见第 7 节。
* **截图**：截图、写问题说明、看已有的标记。
* **录制**：开始 / 结束、帧率选择、这一条的真实格式。
* **快捷键**：每个动作的键、冲突、不能用的键和占用者。

页面只在可见时采样（`page_entered` 开计时器，隐藏就停）。这是「调试工具不应该改变它测量的东西」的具体做法。

## 5. 帧看门狗：它证明什么，不证明什么

`frame_watchdog.gd` 是唯一挂了每帧钩子的部分，因为「刚才卡了一下」只有逐帧记录才能证明：

* 帧率取自真实时钟（60 个 16.7 ms 的桶），不是 `Engine.get_frames_per_second()` 的平滑值；
* **卡顿**：相邻两帧间隔 > 2000 ms 记一次，带它开始的墙钟时间和长度；
* **抖动**：一帧 > 120 ms 但没停，也记；
* 树被暂停（暂停中的剧情编辑器）或 `Engine.time_scale == 0` 时**不采样**——暂停的帧不是卡顿。

它**不能**证明卡顿期间发生了什么：那段时间一帧都没画，任何截图或录制都不可能包含它。这一点写在报告里，不糊过去。

## 6. 截图、证据与录制

**截图**（`debug_capture.gd`）在 `frame_post_draw` 之后读窗口，这是拿到「玻璃上那一帧」的唯一正确时机；早一步就是黑的或上一帧。PNG 编码后交给 `WorkerThreadPool` 写盘并 join，一次只允许一张在飞（第二次按会被拒绝并说明）。

**标记**（`debug_evidence.gd`）是一个文件夹：

```
user://dev/evidence/issue-20261204-140322/
    shot-20261204-140322.png
    report.json            schema `where-is-school/debug-evidence` v1
```

`report.json` 里有：说明、截图元数据、世界快照、性能采样、看门狗摘要、引擎与平台。没有存档内容。

**录制**（`debug_recorder.gd`）是**一段静音的、逐帧的 GIF**，不是视频：

```
user://dev/recordings/take-20261204-140322/
    clip.gif                GIF89a，216 色调色板，循环，无音频
    frames/frame-00001.png  每一帧的静帧（和 GIF 同一调色板）
    take.json               schema `where-is-school/debug-recording` v1
```

为什么不是 `--write-movie`：它只能在启动时由命令行开启，而且固定每帧 delta（非实时）——观察闪烁或物理抖动时，它改变要被观察的东西。为什么没有音频：`AudioEffectCapture` 只在 `--audio-driver Dummy` 下工作，Godot 没有公开的音频输出捕获。需要带声音的画面，用外部录屏工具，这一页把这条写出来而不是假装。

内存：每帧在**读回时**就量化成一像素一字节，30 秒 640×360 大约 7 MB，而不是 28 MB。GIF 编码是增量的（`GifWriter.Encoder`），不会在结束时冻结几秒。

`gif_writer.gd` 的调色板是**固定的**：每通道 6 级、216 色，索引两次乘法算出来。逐帧「找最接近的 256 色」需要对每个像素搜整张表，几帧就是几分钟的 GDScript；固定调色板是确定性的（同样帧 → 同样字节，`tests/debug_gif_writer_test.gd` 断言），也不做抖动（抖动会让两次编码不一样）。编码器写入初始 Clear 码、按 `> 2^width` 提升码宽——这两条都是真实解码器验证过的，`==` 会在长流上报错，测试里有专门的噪声帧守着。

## 7. 术语表：改显示，不改数据

`glossary_editor.gd` 同时改两套真实数据：

* `data/locale/<locale>.json` 的 `strings`，经 `L10n.override`；
* 每章检视的 `title` / `prompt`，经 `InspectionLibrary.override`，key 形如 `inspection:<chapter>:<id>:<field>`。

编辑**立即生效**：下一句对话、下一个检视提示就用新名字——这正是术语工具存在的理由。它**永不写 `res://`**：两个库的 override 是运行期的接缝，草稿在 `user://dev/glossary/glossary-draft.json`（schema `where-is-school/glossary-draft` v1，`{key: {locale: {original, text}}}`）。`tests/debug_glossary_editor_test.gd` 在每一次保存、还原、撤销和一次被拒绝的保存之后，都逐字节比较两个真实数据目录。

保存失败会把屏幕上的文字**回滚**到保存前的样子，所以面板不会显示一个游戏没用上的名字。校验：非空、单行、≤ 120 字符、必须是已存在的 key（不能在这里新建文案）。

审计回答两个表格看不出来的问题：哪些 key 没人用、哪些缺一种语言、哪两个 key 现在显示同一个名字（「我是不是把 A 改成了 B？」）。

## 8. 场景导航与跳转

目录（`scene_catalog.gd`）来自 `LocationCatalog`、每个场景自己的 `LocationExit` 节点（`ResourceLoader.load` + `SceneState`）和解析过的章节图（`DialogueGraph.load_from_data`），**不是**扫目录——它列的是游戏真能到达的房间，包括暂时没有门能到的那些。

跳转（`debug_teleport.gd`）**不是** `change_scene_to_file()`：那会把世界连同玩家、相机、导演一起换掉，得到一个「另一个 bug」。它走 `LocationHost.load_location()`——游戏自己唯一负责「换房间」的东西，所以到达就是一次门后的到达。

它会拒绝并说明：有剧情动作在进行、正在播对话或检视、场景文件不存在、出生点缺失、进门的房间自称 id 不对。它会写 `StoryFlags.CURRENT_LOCATION`（玩家现在确实在那个房间，旗标撒谎才是真损坏），并在报告里写明 `"save_written": false`。它**不写存档**：存档的唯一写入者是游戏自己的检查点。

## 9. 它不做的事

* 不写存档，不暂停游戏，不改剧情旗标（除了跳转，跳转自己说出来）。
* 不在关闭时花任何帧：唯一的每帧钩子是看门狗；细条的计时器在隐藏时停。
* 不填它拿不到的数字：没有 CPU/GPU 百分比、没有常驻内存、没有磁盘 IO，列出来并给原因。
* 不替代测试：每一条能自动断言的行为都在 `tests/debug_*_test.gd` 里。

## 10. 文件在哪

| 内容 | 位置 |
|---|---|
| 截图 | `user://dev/screenshots/shot-<stamp>.png` |
| 标记 | `user://dev/evidence/issue-<stamp>/` |
| 录制 | `user://dev/recordings/take-<stamp>/` |
| 术语草稿 | `user://dev/glossary/glossary-draft.json` |
| 改过的键 | `user://settings.cfg` `[authoring] debug_tools` |

`user://dev` 是本项目所有开发者产出的唯一根；`author_workspace.gd` 是唯一写入它的人，任何越出这个根、或覆盖已有文件的写都会被拒绝。

## 11. 检查

```bash
godot --headless --path . --script res://tests/debug_mode_test.gd
godot --headless --path . --script res://tests/debug_gif_writer_test.gd
godot --headless --path . --script res://tests/debug_recorder_test.gd
godot --headless --path . --script res://tests/debug_workspace_bindings_test.gd
godot --headless --path . --script res://tests/debug_glossary_editor_test.gd
```

`debug_gif_writer_test.gd` 用一个**独立实现**的解码器读回自己写的字节：头部、全局调色板、每帧的图形控制扩展与图像描述符、LZW 子块链、结束符，然后解码 LZW 并把像素和输入的帧比。拿编码器自己的字典做往返测试，一个共同的 bug 会通过。

`debug_mode_test.gd` 断言安装门在两个方向上的每一条：带着脚本的桌面开发运行可以装，release / headless / 手机 / `--script` 都不行。
