# Q 正式模型迁移记录

> **状态：** 历史/归档
> **最后核对：** 2026-12-31
> **负责人：** @BrainEno
> **取代者：** 当前主干代码与 `docs/ARCHITECTURE.md` / `docs/MODULE_INDEX.md`


## 1. 范围与来源

唯一生产模型为 `assets/models/q/new-Q.glb`，唯一包装场景仍为
`scenes/environment/characters/q.tscn`。课堂 NPC、跟随同伴与开发预览都引用该包装，
不保留旧模型兼容分支或双模型开关。

Owner 已明确确认：**new-Q 是 ChatGPT 为本项目生成的原创 Q，并批准正式使用**。
本次不再次询问来源/所有权；该确认不延伸到主角、肖像、UAL 或 #64 的其他问题。
平台未显示，无法核实本次 Agent 的模型名称/版本；不据此推测资产的生成模型版本。

| 文件 | 字节数 | SHA-256 |
|---|---:|---|
| `art/character_models/q/new-Q_source.glb`（原始批准文件，父级 `.gdignore` 排除导入/导出） | 1,187,664 | `4d2d7d5939840bdfcc8b94f111f864e1d080a715380969ec335a7e1e60509f45` |
| 迁移时的无损整理基准（`prepare_base()`） | 1,004,268 | `be670a4056f51db612653a868bff6d701a968d4b1ab19d85cafad55de92b46f1` |
| 首次独立头部精修（历史） | 992,760 | `28c9279e45ffce7e895ae00aadb036bcfa99105c9063d3927bda73122fd01293` |
| 序章近景精修前（`0ac97d7`） | 992,760 | `c290e795e2a48e4bdb8fff78c65b0b12d34b4b93aeb9ed22e7962cb5e784d250` |
| B / Q 局部精修前（`0230efb`，保留 #329） | 992,764 | `274a2da481523189723ee808490295174e11c654e979c6f24a57a5c5987247cc` |
| `assets/models/q/new-Q.glb`（短发与五官局部精修） | 992,760 | `96141f7677de7e3747702ab6dd92687ff0b3870f20d465b3932430ef4f05a7f3` |
| `assets/models/q/new-Q.glb`（服装修复层，本节） | 1,216,028 | `2d1ddffc567b2c94445be597c88d228e5463fced494d3b07ecc467c3bfbb4c3f` |
| `art/character_models/q/garment_layers.json.gz`（服装修复层数据） | 227,844 | `3b9628e26347de8c08fbd814dbc8aa1dc1444b5362301e250cd13a7c02ecac97` |
| `art/character_models/q/hoodie_fabric.png`（卫衣针织贴图） | 47,455 | `fb7abf62bc4b4cd9d64f461725c40b6a5d3c59698d0ccd8a3c0d65f0a39a78e1` |

`本轮头部编辑`（已归档）接在 #329 的近景雕刻之后，仅替换指定头部表面的位置与法线。原始批准文件、绑定、13 个形变的偏移、6 段动作和原游戏镜头不变。

源上传 commit `f9aa19d4fa8ad56b0e4d2e46c48c799d10ffbb42`，blob
`0d71fcf65cf76fa7abe7124cba7f74fbfa02efb9`。初始开发基线为
`580f6f34d3ff4e56f3d00d67cf115a98e63cfdbf`；发现 main 合入 #201 后暂停，
Owner 明确授权改以 **`c4e6bfa450153b84a823eaa5c8ece1ff28964691`** 为新评审基线，
正常 merge 到当前分支，不 rebase/force-push。新的 before 摄影使用此授权基线；
前两轮历史摄影仍标注各自原始 SHA。不使用旧 Q 的 Blender/Python 制作链描述新 Q，
也不将技术准备脚本称作新模型的几何生成器。

## 2. 检查结果：不能直接套用旧骨架

以下来自 GLB JSON/BIN、层级、rest 与 inverse bind 的实测；不是截图验收结论。

| 项目 | 基线旧 Q | 批准的新 Q（去除骨架展示网格后） |
|---|---|---|
| 节点 / 网格 / primitives / 材质 | 25 / 7 / 15 / 14 | 70 / 9 / 16 / 12 |
| 顶点 / 三角形 | 18,031 / 35,432 | 9,841 / 17,918 |
| skin joints | 16 | 60 |
| root / 导入骨架 | `Q_Root` → `Q_Humanoid_Skeleton` | `Q_Armature` → 导入的 `Skeleton3D` |
| 躯干 | Root → Spine → Neck → Head；无独立胸/锁骨 | Root → Pelvis → Spine → Spine_01 → Spine_02 → Chest → Neck → Head |
| 手臂 | `UpperArm.L/R`, `LowerArm.L/R`, `Hand.L/R` | Chest → Clavicle_L/R → UpperArm_L/R → Forearm_L/R → Hand_L/R |
| 手指 | 无独立指骨 | 每手 Thumb / Index / Middle / Ring / Little，各 01–03，共 30 根，全部有权重 |
| 腿脚 | Thigh/Shin/Foot `.L/R` | Pelvis → Thigh_L/R → Shin_L/R → Foot_L/R → Toe_L/R |
| 其他骨骼 | 无 | Eye_L/R 与四个 Root 下的 IK 目标（无新增 IK 解算器） |
| 源动作 / 头部 morph | 0 / 0 | 6 / 13 |
| rest 包围盒（宽×高×深，m） | 约 0.726 × 1.647 × 0.607 | 1.30945 × 1.78449 × 0.37586，宽度包含 A-pose 手臂 |
| 原点 / 朝向 / 缩放 | 足底 / +Z / unit | 足底 y=0 / +Z / unit |
| 旧 posed-limb 守卫 | 右前臂及双手保持旧建模姿态 | 不需要；前臂/手下垂方向 cosine >0.7，双臂均可动画 |

新 rig 的 bind × inverse-bind 最大单位矩阵误差约 `6.37e-7`；未发现非法 joint
索引或错误权重和。`Q_Hands` 有 524 个顶点，每个手指关节均影响 18–19 个顶点。
这是“五指有独立加权关节”的结构证据，不等于拇指/掌形/皮肤变形已经人工通过。

语义 `.L` 在共享动作中代表 skeleton −X；新骨架的 anatomical `_L` 在 +X。
因此七对 shoulder/arm/hand/leg/foot 按 rest 位置镜像映射，不能只替换名称：

| 共享语义 | 新骨骼 |
|---|---|
| hips / spine / chest / neck / head | Pelvis / Spine / Chest / Neck / Head |
| shoulder.L / .R | Clavicle_R / Clavicle_L |
| upper_arm.L / .R | UpperArm_R / UpperArm_L |
| fore_arm.L / .R | Forearm_R / Forearm_L |
| hand.L / .R | Hand_R / Hand_L |
| thigh.L / .R、shin.L / .R、foot.L / .R | 对应 `_R` / `_L` |

## 3. 可复现的技术整理与材质适配

`tools/prepare_q.py` 的 `prepare_base()` 固定验证原始 SHA，并且只：

1. 移除 `Q_SkeletonPreview` 展示节点、网格与 `BonePreview` 材质（1,440 顶点 /
   480 三角形）；它们不是角色身体。
2. 从六个动作中删去 831 条恒等于实际 rest 的 LINEAR/STEP 通道，保留每个非 rest
   通道及所有六个动作；不删除手指动画。余下 70 条通道。
3. 给原文件缺少 `baseColorFactor` 的十二种材质补上现有 Q 调色，不添加贴图。
4. 逐字节复制有效 accessor/view 数据并紧凑打包，正确保留 sparse morph。

上述整理阶段没有移动顶点、重拓扑、改变法线/权重/骨架层级/rest/inverse bind/morph 或更改源动作 key。
`tests/q_model_prepare_test.py` 逐数组对照批准源。后续 `Blender 头部精修`（已归档）
才调整面部/眼睛位置和法线，并仅更换 `Q_Hair` 拓扑。`prepare()` 安装该独立雕刻层；
骨架、13 个 morph 偏移及六个动作不变。第 2 节数字记录原迁移，精修后为 9,526 顶点、18,310 三角形。

新网格为 `Q_Body`、`Q_Eyes`、`Q_Feet`、`Q_Hair`、`Q_Hands`、`Q_Head`、`Q_Hood`、
`Q_Hoodie`、`Q_HoodieDetails`。`q_look.tres` 的映射迁移到实际
`Q_Mat_{SkinBody,Trousers,Sclera,Iris,Pupil,Shoes,Sole,Hair,Skin,MouthInner,Hoodie,HoodieRib}`。
保留既有 C shader/调色系统，仅调整 Q 的材质名、脸颊 patch 坐标、新眨眼名与局部轮廓：
双手不加会粘合手指的厚外壳，头部共享 skin/hair 表面按材质分别处理。
新源没有 UV/normal map，因此仅 Q 的 `.import` 设 `meshes/ensure_tangents=false`；
否则真实导入报告 `UVs are required to generate tangents`。不伪造 UV，也不改其他模型设置。

`q_motion.tres` 将双上臂向内收 14°适配新 A-pose，其余角色不换模型、不换头发、
不改材质或 C 方案。生成器重跑后主角 `.tres` 无 diff。

## 4. 动作完整迁移

没有 AnimationTree；现有 `BoundAnimationPlayer` / `char` AnimationLibrary 与
`CharacterVisualAnimation` 状态机继续使用。生产路径不是裸旧轨道复制。

| 路径 | 迁移方法 |
|---|---|
| idle | 原生 `Q_Idle_Breathing`（7 通道）+ `Q_Slight_Body_Lean`（9 通道），叠加 Q 站姿校准 |
| walk / jog | 共享 rest-relative 语义动作重新解析新 rig；双前臂和双腿活动，不冻结旧守卫骨 |
| sit_idle / get_up | 保留坐下/起身契约，首帧一致、一次性起身与状态交还不变 |
| wave | 保留共享挥手动作，新骨骼路径与语义 frame 重新生成 |
| talk | 原生 `Q_Casual_Hand_Gesture`（21 通道）+ breathing：胸、头、右锁骨、肩、肘、腕及右手全部 15 指关节 |
| head/gaze | 原生 `head_movement` 来自 `Q_Head_Movement`（3 通道）；游戏注视仍由现有 `NpcGaze` 后置骨骼 modifier 实现 |
| hand_gesture / body_lean | 单独保留对应原生动作，供现有动作播放器/开发预览使用 |
| pose_preview | 保留 `Q_Pose_Preview`（29 条非 rest 单 key），仅诊断，不替代动态 idle/walk |
| face_test | 原 `Q_Face_Test` 的 head weights 通道完整保留；是显式开发诊断，不宣称口型同步 |

原生源动作约 4 s，按实际 rest 差值组合；生产 idle 按 Q tempo 0.85 播放为约 3.4 s，
talk 按 tempo 0.8 播放为约 3.2 s，额外原生预览保持源时间。所有 bound clip 补齐“该 library 动画骨骼
并集”的 reset tracks，避免 talk/pose → walk 后指节、骨盆或锁骨滞留。额外动作不删减
共享七状态；不将它们用作静态人体替代品。

真实对话通过独立的 `CharacterDialogueAnimation` 监听已有 `line_presented` /
`presentation_active_changed`。按 `speaker_id` 匹配可见的 `NpcActor.npc_id`，
subjective voice 不让台上 Q 假装发声。仅 Q 的 `dialogue_clip` 非空。
优先级为一次性 action → seated → 移动 walk/jog → 站定 talk → idle；对话行改变/关闭
清除 speech，请求过程中移动仍可行走，停下则恢复当前台词的 talk。

## 5. 游戏位置与交互

- 包装根 `Q` 与 `Model`、`Look`、`InteractionAnchor` 组织/路径保留；模型本身无补偿
  scale/yaw/垂直位移。InteractionAnchor 仍 y=1.2。
- 课堂 `Actors/Q` 仍位于 `(-3.3,0,3.1)`、yaw −56°；`QOpeningTalk` 位于
  `(-2.75,0,1.95)`，`QPresence` 的重入/读档落点逻辑保留。
- 课堂 `QTalk` 仍 `(-3.3,0.8,3.1)`，radius=1.1；同伴 AskAlong 仍 y=0.9、radius=1.3。
- `NpcActor` 的 placement `visual_yaw_degrees=180` 保留以适配 +Z 模型，
  controller 的朝向/导航不另写一套。
- `companion.tscn` 唯一胶囊高度 1.6→1.8 m、中心 y=0.8→0.9，radius=0.34 不变；
  visual 不新增碰撞，导航/interaction layer 不变。
- 动画预览改用同一个生产 wrapper，不再引入开发专用旧 Q 副本；8/9/0/P 可查看
  额外原生骨骼动作，F 显式播放保留的 morph 诊断并临时交接眨眼控制，退出后恢复原值。
  引擎回归实际驱动 F→walk、四个原生诊断及两次 R 重绑；检查 morph 恢复、眨眼控制交还，
  且不销毁 Q 自己的播放器。
- `imported_placement_test.gd` 保留原尺寸/贴地容差，分别验证课堂 Q 与同伴使用批准源的
  实测高度 **1.78449 m**；额外验证胶囊高度/半径与底面，不能将新模型缩回退役模型的
  1.6466 m 来让旧 fixture 通过。

## 6. 资源退役

删除旧生产 `assets/models/q/q.glb{,.import}`、开发 `q_rigged.glb{,.import}`、
旧 Q 的未绑骨输入、`.blend` rig workfile/build report、旧 rig/component audit md/json。
更新共享 audit README、manifest、模型库、资产台账与动作文档。
保留共享动画代码、主角开发 retarget 模型/UAL 验证资源；UAL 及其衍生物始终开发专用，
不从本次 Q 批准中获得生产放行。旧文件只可在固定基线 Git 历史中读出做 before 对比。

`docs/ASSET_PROVENANCE.md` 的 Q 段落与 #199 同文件编辑已获 Owner 明确授权。
#201 后来接替 #199 并由 main 合入；本任务发现 main 移动后暂停，并取得 Owner 的
新基线正常整合授权。唯一文本冲突是相邻的共享 look / rejected-review 台账行：
保留 Q 的新模型路径，逐字保留 #201 的 retired experiment 记录；其余清理及
`capture_playthrough.gd` 修复与新基线一致。不自行合并 #199，不重启被否决实验。

## 7. 验证与实际画面

本节区分证据层级并保留失败记录。独立草稿 [PR #202](https://github.com/BrainEno/where-is-school/pull/202)
的「验证结果」列出最终 head SHA 及对应的最新 CI；下列历史 run 不冒充最终 head 通过。

### 已执行的静态检查

- `python3 tools/prepare_q.py --check`：通过。
- `python3 tests/q_model_prepare_test.py`：7 项通过（源 SHA、可复现、网格/skin/morph
  保真、六动作所有非 rest 通道、双手 30 加权指骨、材质修复、旧 Q 退役）。
- `python3 tools/model_library.py --check`：通过；26 个模型 / 11 类，Q 为 980.7 KiB，
  超过 384 KiB 提示线但低于 1536 KiB 硬上限；另有既存模型大小提示。
- `python3 tests/model_library_test.py`：146 项通过，包含预期拒绝的损坏 fixture 输出。
- look 生成检查、UID audit、仓库 12 MiB 上限、action SHA pins 及 diff 空白检查通过；
  初始树 233 份 GDScript grammar parse 通过，新基线清理后现存 228 份重新检查。
  UID audit 的已有非规范值仅报告不冒充本次清理目标；本次新增脚本均带规范 sidecar。
- `tools/subset_font.py --check` 在固定 fonttools 4.58.5 下通过；第二轮新诊断文字曾使
  Sans 缺少「擎」，已将该脚本的控制台输出恢复为其惯用英文，而非改游戏字体或跳过检查。

### 本地源码引擎，不是官方 standard/图形验收

官方二进制在本地下载遇 EOF；精确 `4.7.2-stable` 源码构建完成，实际版本输出
`4.7.2.stable.custom_build`，为 dummy-renderer/无 fontconfig 的环境构建。
本地 Q、已有角色动画、主角、导入资源、双位置、运行时动画、门口注视、QPresence、
同伴路线/障碍、自动交互、导航、场景切换、smoke 共 14 项通过。
`q_model_test.gd` 的新增预览 F/morph/眨眼/反复重绑及真实课堂/同伴对话均实际执行。

不能隐去环境/既有噪声：首次导入的字体顺序错误、缺 fontconfig 的编辑器错误与旧资产
导入提示均在本地日志；小 viewport 的 Q/主角肖像空间不足 warning 仍出现。
`opening_resume_test.gd`（其内部注册了 Q intro lifecycle）另实际通过、Q 生命周期
0 problems，但输出既有 missing settings key / invalid UI polygon 等引擎 ERROR，
不能写成「无错误运行」。误把 Node 型 `q_intro_lifecycle_test.gd` 当 SceneTree
单独运行曾失败；正确入口是 `opening_resume_test.gd`，未修改测试继承来掩盖误用。
该辅助库现已按 #216 更名为 `tests/q_intro_lifecycle_support.gd`，仍由上述入口调用；
这里的旧文件名只记录当时的误用，不是运行指令。

### 官方 Godot 4.7.2 Stable standard 的阶段性 CI

| 源 head / run | 实际结果，不扩大结论 |
|---|---|
| `a71aa5f…` [Godot CI 43830355329](https://github.com/BrainEno/where-is-school/actions/runs/43830355329) | 导入、Q/native/reset/真实对话及其他多数检查通过；总 job **失败**：`imported_placement` 仍断言退役 Q 身高；`destination_cue_lifecycle` 三项点击标记断言失败。前者已按批准源更新精确期望、保留容差并加强胶囊检查，后者未改/未跳过。 |
| `a71aa5f…` [Playthrough 43830355289](https://github.com/BrainEno/where-is-school/actions/runs/43830355289)、[Release build 43830355510](https://github.com/BrainEno/where-is-school/actions/runs/43830355510)、[Character art capture 43830355352](https://github.com/BrainEno/where-is-school/actions/runs/43830355352) | 流程、双平台导出/校验/打包、既有五组摄影通过；仅 tag 发布步骤跳过。不是发行授权，也不是本次 Owner 美术签收。 |
| `a71aa5f…` [Q evidence 43830355346](https://github.com/BrainEno/where-is-school/actions/runs/43830355346) | before/after 实际导入/编译成功，各取得 12 张预览；严格日志门失败，编码器缺失 exit 127。首轮不是完整成功证据集。 |
| `f574509…` [Godot CI 43833137106](https://github.com/BrainEno/where-is-school/actions/runs/43833137106) | display/input 通过；gameplay job 在字体 coverage 处失败，后续 headless **未运行**，不可借用上一轮通过。 |
| `f574509…` [Q evidence 43833137147](https://github.com/BrainEno/where-is-school/actions/runs/43833137147) | 两阶段导入/编译与脚本断言通过：before 15 张、after 20 张 full-size still，分别恢复了 12 / 13 张真实预览；实际连续行走视频编码成功。但总体仍 **失败**：`ERROR: Condition "status < 0" is true. Returning: ERR_CANT_OPEN`，匹配固定引擎 ALSA 初始化在无声卡 runner 上的失败。本次将取证命令显式设 `--audio-driver Dummy`，保留真实 OpenGL 渲染、运动及严格 ERROR 门，不过滤错误冒充通过。 |

`destination_cue_lifecycle_test.gd` 在本地固定基线只读 archive 与工作树中各运行两次，
都重现相同三项 floor-click mark 失败。这个结果仅证明本地源码引擎上的基线重现；
摄影 workflow 还在两个源 SHA 上原样运行该测试以取得官方 standard 对照。
它独立于 render/encoder 步骤、照常产生失败结论，不忽略、不降级、不改无关输入实现。

### 可复现的真实画面与证据位置

`tests/capture_q_migration.gd` / `.github/workflows/q-model-capture.yml` 使用同一摄影脚本：

- before：固定开发基线的只读 `git archive`，仅复制摄影脚本；
- after：PR head，而非 GitHub 合并预览树；同一真实 `main.tscn`、课堂/走廊、原有灯光，
  不修改主角资产/C 方案、不使用生成图片冒充画面；
- 正/侧/背 idle、掌面五指、颈肩正侧、真实 `NpcActor.walk_along()` 连续 48 帧，
  实际说话人对话、与未修改主角同框及游戏相机；
- 原生转头/手势、坐下/起身/挥手、供应的 pose preview，以及清除骨骼动画的
  **supplied-rest 肩部诊断**（明确是诊断，不替代动态测试）；
- 真实 `LocationHost` 进入走廊，由 `CompanionController.join()` 生成第二个生产位置；
  摄影其实际游戏相机同框与 `q_after_dismissal` 对话，不在摄影棚复制另一个 Q；
- ffmpeg 仅编码实拍序列，ffprobe 强制检查 **48 帧 / 24 fps**，另保存视频 SHA-256；
- full-size still、48 个原始行走帧、`walk.mp4`、manifest 和全部日志保存在对应 CI
  的 `q-migration-before-*` / `q-migration-after-*` artifact（保留 30 天），不提交生成大文件。
  manifest 标明源 SHA、官方引擎/renderer、每张原图 SHA-256；API notices 是有损缩小预览，
  不能当作 full-size 原图，也不以“有图”覆盖日志失败。

第二轮真实 artifact：[before](https://github.com/BrainEno/where-is-school/actions/runs/43833137147/artifacts/14210440396)、
[after](https://github.com/BrainEno/where-is-school/actions/runs/43833137147/artifacts/14208844139)。
它们是 `f574509…`/固定基线的阶段性证据，不包含后续新增的同伴摄影/视频帧数断言。
当前沙箱无法下载 Actions 的 signed-storage 日志/完整 artifact（EOF）；已通过 check-run
annotations 恢复真实预览，Owner 可在 Actions 页面下载原图/视频，不能声称本地看过不可访问的视频。

## 8. 结构缺陷、限制与人工验收

**尚无 Owner 人工视觉签收，暂不建议合并。** 自动骨骼/track/数值检查不能证明
五指美观、肩颈连接自然、完全无穿模、脚底不滑或主角同框协调。

### 实际发现的源模型问题（未擅改几何）

1. **肩顶/袖身接合处露出皮肤、小缺口/硬折线。** 第二轮 `06_neck_shoulders_front`
   与 `19_supplied_rest_shoulders` 对比：清空骨骼动画、恢复 supplied rest 后仍存在。
   因而不能归结为“旧骨名套错”或仅调 posture 就宣称修好；保真准备脚本没有移动顶点，
   C 主着色器也不位移身体表面。Body/Hoodie 各自重复位置顶点的 skin 权重一致
   （最大 L1 差为 0），未找到该类 seam-weight mismatch；这不等于所有权重均完美。
   **影响：** 肩部近景、抬手/侧身时像开肩缺口，不满足自然连贯的完整卫衣预期。
   **可行后续：** 若 Owner 授权，单独修补服装肩部覆盖/接合并重新核对 skin/deformation；
   不是冻结手臂、强制遮挡相机或把皮肤随意改成绿色。本任务不擅自重塑批准源。
2. **双手是低多边形简化掌形。** 新掌面照片能分辨每手五指，拇指从掌侧伸出；
   原生手势确实驱动右手 15 个指节，pose/reset 覆盖双手。
   这不证明指根皮肤、拇指对掌、握拳弯曲已经自然；需看 full-size 与连续动作。
   首轮侧缘手照不能用于五指判定，已换按真实掌面法向拍摄。
3. 站姿/脚底正面照片已改用真实中央通道，避免旧摄影位置被桌面挡住；行走经过
   课堂家具时仍保留真实遮挡。没有通过删家具/换舞台来制造“贴地通过”。

### Owner 可复现清单

- [ ] 固定版本打开真实游戏，检查 Q 前后左右、足底贴地、头身比、灯光材质及主角同框。
- [ ] 近看双手五指、拇指方向、手腕及所有指节弯曲，观察 talk 手势与复位。
- [ ] 对照 supplied-rest / idle / 转头 / 抬手的肩部缺口，决定是否另行授权局部服装修补。
- [ ] 检查 idle / walk / jog / talk、talk→walk→talk→idle、挥手、坐下/起身，确认无异常拉伸扭转。
- [ ] 开场 Q 走到玩家、门口注视、对话说话人切换、同伴跟随/暂停/重入/存读档及走廊同框。
- [ ] 查看相同相机 before/after 原图与实际行走视频，区分脚本通过与人工审美签收。
- [ ] 解决/另行跟踪未改动的点击标记基线失败；本 PR 不将红色 CI 写成整体绿色。

现有局限保留：无 foot IK/planting、无 root motion/AnimationTree、无语音口型同步；
共享坐姿不会自动下降到任意座椅。此任务不扩大到主角美术、其他角色重构、#199 合并
或 #64 关闭。未获本任务合并、发布、打 tag 或关闭 issue 的授权。

### 8b. 动画健康检查（2026-12 追加）

对全部动画数据补了一轮数值体检（`tools/q_rig_migration.py` 的 `animation_health_report()`，
阈值进了 `--check` 与 `tests/q_rig_migration_test.py::test_animation_health`）：

- **循环闭环**：共享 CLIPS、`q_motion.tres` 覆盖键、6 原生 clip、7 迁移 clip 全部逐骨量首尾角度差。
  修复实锤 1 个：29 骨源 Q_Jog 自带 8.8 deg 循环接缝（膝部回跳），Sit_Idle/Talk_Gesture 另有 ~2 deg 微缝；
  烘焙时对循环 clip 尾段 15% slerp 回首姿态（`_close_cycle`），修复后全部循环 clip 接缝 0.000 deg，
  一次性动作（Stand_Up/Turn_Beat）保持原样。`q_legacy_motion.tres` 因此重烘焙（86,618 B，sha `63f8bd74…`）。
- **指部卷曲方向**：读书表演 `q_textbook_pose.gd` 的 `Quaternion(BACK, FOLD*sign_x)`（L=+1/R=−1）
  在 30 指骨真实 rest 基下逐指验证：双手四指指尖全部向掌心位移 +0.011..+0.015 m、伸展保持 0.989——镜像符号正确，无错。
- **读书视线**：低头 37°（study=1）视线与胸框书位 `(0.026, −0.16, 0.37)` 的点积 0.971（视线略高于书心，自然），达标。
- **动作一次性收尾看门狗**：`character_animation_test` 钉死「动作播一次即交还」，但 adopt 出的动作层
  （`legacy_*`/`pose_preview` 等）全是 LOOP_LINEAR、循环 clip 不发 `animation_finished`——`play_action`
  对循环 clip 会在单周期后由看门狗交还（`_action_watchdog`），`get_up` 等一次性 clip 路径不变；
  预览/状态用的直接 `play` 循环语义不受影响。引擎侧回归见 CI（本沙箱无 Godot，本地请跑
  `godot --headless -s tests/character_animation_test.gd`）。
- **取证渲染数学修正**：`art/…/render_migration.py::pose_globals_quats` 的局部平移误用世界差、
  局部旋转误用全局 rest 基（复现 rest 误差 2.0）。改为节点自身 TRS 后 rest 复现 4.5e-7；
  12 张证据图全部用修正后数学重出（涉 cmp_walk_key / cmp_talk_gesture / cmp_sit_idle / new_fingers）。

## 9. 服装修复层（五项问题修复）

Owner 指令：修复肩顶缺口/动态穿模、法线反向三角、单层无厚度开口壳/袖口无罗纹、
无 UV 无贴图、低模盒状轮廓这五项后拉 PR 本地验收。修复采用「新几何 + 旧结构」：
`prepare_q.prepare()` 在 sculpt 层之后重放一个提交在仓库里的预计算层
`art/character_models/q/garment_layers.json.gz`（`tools/q_garment.py`，纯 stdlib，
逐字节确定；几何/贴图只由 `art/character_models/q/garment_authoring.py` 生成一次并
提交，CI 里不做 zlib/libm 计算，`--check` 可复现性不变）。

1. **肩顶缺口与动态穿模**：躯干 20 环 × 28 段 + 双袖 18 站 × 16 段的覆肩斗篷式
   交叠壳（射线取 max(皮肤+余量, 旧壳+2mm, 腋下横跨面)），静置覆盖缺口 19 → 0；
   袖/身共用同一平滑形变场并对皮肤锁步混权后，walk/talk 探针穿模 11/18 → 2/4，
   残余 2–4 点位于袖-斗篷交叉缝（实测贴面深度 ≈0mm，亚毫米）。
2. **法线反向三角**：实测 Q_Head 绕序全局一致（0 冲突），真正的病灶是鼻梁镜像缝的
   13 个顶点法线簇反向（面法线互相抵消 |acc|≈0）；Q_Body 腋下 7 个同类点，Q_Head#1
   23 个。以「2 环宏观面法线」为参照修复顶点法线（不动绕序/morph），全部收敛到 0；
   新壳逐组法线 + 同一修复，绕序一致性 0 冲突（测试固化）。
3. **厚度与罗纹**：外壳内收 7mm + 全边界环的沿条封闭 → Q_Hoodie 两个 prim 均为
   闭合流形（0 边界边/0 非流形边）；腰口、领口、双袖口新增 3cm 罗纹带
   （Q_Hoodie[1]，袖口 |x|>0.5 顶点 128 个）。
4. **UV 与贴图**：躯干/袖圆柱投影、口袋/兜帽/裤子平面投影，Q_Hoodie[0]/[1]、
   Q_Body[1]、Q_Hood、Q_HoodieDetails 均带 TEXCOORD_0；一张 256² 确定性针织贴图
   `hoodie_fabric.png`（47,455 字节，stdlib PNG）仅被 Q_Mat_Hoodie /
   Q_Mat_HoodieRib / Q_Mat_Trousers 的 baseColorTexture 引用（embase 预算内）。内嵌 glTF 图名按导入器解出贴图约定命名为 `Image_0`（运行时目录只允许 `<stem>_Image_*` 解出图，见 imported_assets_test）。
5. **低模盒状轮廓**：贴身度实测旧壳中位离皮 23–32mm，新壳按旧壳轮廓 +2mm 保形、
   肩部用覆肩曲面消除盒状转折；口袋 z 0.113–0.155 保持在壳外不穿插。

结构契约全部不变：70 nodes / 9 meshes / 16 prims / 12 materials / 60 joints /
13 morphs / 6 clips，`check_q_parity` 21/21，`tests/q_model_prepare_test.py`
（含新增：闭壳、UV、罗纹、绕序/宏观法线、权重归一、纹理范围、层指标上界）18/18，
`prepare_q.py --check` 可复现。头顶手工验收项（上表清单）仍以 Owner 实机签收为准。


## 10. 旧版骨骼与动画能力完整迁移（2026-12）

本节是 owner 追加简报（“Q 最新模型骨骼与动画完整迁移”）的交付记录：保留
§9 服装修复后的现行外观（new-Q.glb、13 morph、6 段原生 clip 全部不动），
把旧绿色校服 Q 时代“全身骨骼可驱动 + 全套动作”的能力恢复到新骨架上。
旧模型只作为骨骼/动画研究参照，不回滚外观、不进生产场景、不做运行时双模型切换。

### 10.1 调查结论（先查证、后开发）

1. **旧版绿色校服 Q**（`580f6f34:assets/models/q/q.glb`，与 `55cafddb` 同字节
   `fa4f7344…`）：**16 关节**旧骨架（Root→Spine→Neck→Head，无胸椎/锁骨/手指），
   7 个绿色校服网格，**0 段动画**。旧动作能力实际来自代码 CLIPS（13 项）与
   游戏动作层（reading/book/page、wave、recitation、dialogue）。
2. **29 骨迁移版**（`6512873d`，PR #515；`1ea1f7ea`，PR #517 修腿权重）：29 关节、
   4 morph、7 段烘焙动画 + 2 段表情 clip 的 `q_legacy_retarget.tres`（594,303 字节，
   764 轨），配套 `bake_q_legacy_retarget.gd`、`q_legacy_animation_bridge.gd`、6 个
   GDScript 测试。**`e3f0b5e9`「撤回未完成迁移」删除了这一整套**（52 文件 +80/−4720），
   此后旧动作只剩代码 CLIPS。
3. **现行批准版**（new-Q.glb）：60 关节（5 节脊柱、锁骨、30 指关节、眼球、趾）、
   13 morph、6 段原生 clip（70 轨）。语义 `.L`（−X）与解剖 `_L`（+X）**镜像**，
   由 rest 位置解析（`q_model_test` 断言 7 对全镜像）。

### 10.2 新旧结构对照

| 项 | 旧绿Q（580f6f34） | 29 骨迁移版（6512873d） | 现行批准版 |
|---|---|---|---|
| 骨骼 | 16 joints | 29 joints（Fingers_L/R 合并） | 60 joints（30 指关节独立） |
| 网格 | 7（绿校服） | —（q_new 网格族） | 9（现行服装） |
| Morph | 0 | 4（Eye_Blink_L/R、Q_Talk_Mouth、Q_Blink） | 13（面部全套） |
| 动画 | 0（代码 CLIPS 驱动） | 7+2 段烘焙（q_legacy_retarget.tres） | 6 段原生 clip |
| 语义方向 | `.L`=−X | `.L`=−X | `_L`=+X（镜像，rest 解析） |
| 脊柱/锁骨/手指 | 无 | 无胸椎/锁骨细分；手指合并不可复现 | 5 节脊柱+锁骨+30 指关节 |
| 身高 | ~1.78 m | 1.7777 m | 1.78449 m |

### 10.3 骨骼映射（19 对共享语义骨骼 + rest 变换空间）

迁移工具 `tools/q_rig_migration.py`（stdlib，可复现）用 `character_animation.gd`
同一套别名/镜像解析（BONE_ALIASES + SIDE_PAIRS 按 rest 位置交换），映射结果
19/19 全对齐、0 双侧缺失：hips/spine/neck/head/chest/shoulder/upper_arm/
fore_arm/hand/thigh/shin/foot（7 对左右全部经 rest x 符号验证，clip `.L` 落
骨架 −X 侧）。旧 16 骨 rig 自然没有 chest/shoulder.L/shoulder.R（检查白名单
显式声明），其余 16 项全解析。rest 位置与骨骼层级逐对记录在
`tools/q_rig_migration.py --report` 的 `rig`/`lateral` 节。

**变换空间（不是按名字拷轨道）**：每根骨骼的 retarget 用
`change = source_rest⁻¹·src_global(t)`、`G = tgt_rest·change`、
`pose = G_parent⁻¹·G`（与 `animation_retarget.gd` bake 逐式一致；hemisphere
连续化处理翻转），因此旧 clip 在新骨架上按 rest 语义重映射，含正确的父子
变换链。13 morph 与 Q_Head 的兼容验证：新头部 13 morph 目标全在（实测
Eye_Blink_L/R、Brow_Raise/Compress/Asymmetric、Frown、Mouth_Open/Close/Wide、
Lip_Tension、Jaw_Open、Smile、Smirk），旧 4 morph 中 Q_Talk_Mouth/Q_Blink 由
Q_Blink/Q_Casual_Hand_Gesture 等新 clip 承担。

### 10.4 动作迁移清单（source→target→tracks→method→verification→不可复现项）

29 骨时代动作全集 = 代码 CLIPS（13）+ 游戏动作 + `q_legacy_retarget.tres` 7 段
+ 2 段表情。逐项状态：

| 动作 | 来源 | 目标 | 结果 |
|---|---|---|---|
| blink | native6 | look applier blink | CharacterLook blink (same system) |
| body_lean | native6 | Q_Slight_Body_Lean | authored layer body_lean |
| face_test | native6 | Q_Face_Test | dev preview key F (morph diagnostic) |
| get_up | shared | CharacterAnimation.CLIPS.get_up | state machine get_up (one-shot) |
| hand_gesture | native6 | Q_Casual_Hand_Gesture | authored layer hand_gesture |
| head_movement | native6 | Q_Head_Movement | authored layer head_movement |
| idle | shared | CharacterAnimation.CLIPS.idle + Q motion profile | state machine idle; Q layers Q_Idle_Breathing + Q_Slight_Body_Lean |
| jog | shared | CharacterAnimation.CLIPS.jog + q_motion tuned clip_tracks | state machine jog |
| legacy_blink_mouth | 29bone | q_new.gltf Q_Blink/Q_Talk_Mouth (morph clips) | covered by look blink + dialogue face director on the 13-morph head; no bone retarget |
| legacy_get_up | 29bone | q_new.gltf Q_Stand_Up | retargeted -> legacy_motion/Q_Legacy_Stand_Up |
| legacy_idle | 29bone | q_new.gltf Q_Idle_Breathing | retargeted -> legacy_motion/Q_Legacy_Idle_Breathing |
| legacy_jog | 29bone | q_new.gltf Q_Jog | retargeted -> legacy_motion/Q_Legacy_Jog |
| legacy_sit_idle | 29bone | q_new.gltf Q_Sit_Idle | retargeted -> legacy_motion/Q_Legacy_Sit_Idle |
| legacy_talk_gesture | 29bone | q_new.gltf Q_Talk_Gesture | retargeted -> legacy_motion/Q_Legacy_Talk_Gesture |
| legacy_turn_beat | 29bone | q_new.gltf Q_Turn_Beat | retargeted -> legacy_motion/Q_Legacy_Turn_Beat |
| legacy_walk | 29bone | q_new.gltf Q_Walk | retargeted -> legacy_motion/Q_Legacy_Walk |
| pose_preview | native6 | Q_Pose_Preview | authored layer pose_preview |
| reading/book/page | textbook | q_textbook_cues STOWED/RECITE/REPLY/SHOW_PAGE/GRIN | TextbookPerformance node on q.tscn (finger grips + head/neck/chest chain) |
| sit_idle | shared | CharacterAnimation.CLIPS.sit_idle | state machine sit_idle |
| sit_talk | shared | CharacterAnimation.CLIPS.sit_talk | state machine sit_talk |
| talk | shared+native | dialogue talk state | talk layer Q_Casual_Hand_Gesture + Q_Idle_Breathing, dialogue clip |
| walk | shared | CharacterAnimation.CLIPS.walk + q_motion tuned clip_tracks | state machine walk (semantic bind on the 60-bone rig) |
| wave | shared | CharacterAnimation.CLIPS.wave | state machine action wave |

> 逐行映射方法与验证细节见 `tools/q_rig_migration.py` 的 `LEGACY_ACTION_INVENTORY`
> 表（每行含来源/目标/方法/验证/结果五列）与 `--report` 的 `retarget` 节。
> 不可复现项在“结果”列明写（如 Q_Face_Test 4 morph 无法一对一迁移，与 PR #515
> 结论一致；29 骨手指合并不能一一对应，现行 30 指关节反而更高保真）。

7 段历史烘焙动画全部 retarget 完成，落盘 `assets/characters/q/q_legacy_motion.tres`
（AnimationLibrary "legacy_motion"，84,719 字节，0.3° 关键帧抽稀）：

- `Q_Walk` → `Q_Legacy_Walk`：1.0（19 轨，31 关键帧，最大角位移 33.72 @ Shin_L，one-shot）
- `Q_Jog` → `Q_Legacy_Jog`：0.699999988079071（19 轨，22 关键帧，最大角位移 54.11 @ Shin_L，one-shot）
- `Q_Sit_Idle` → `Q_Legacy_Sit_Idle`：2.4000000953674316（19 轨，73 关键帧，最大角位移 2.74 @ Chest，loop）
- `Q_Stand_Up` → `Q_Legacy_Stand_Up`：1.5（19 轨，46 关键帧，最大角位移 88.03 @ Thigh_R，loop）
- `Q_Talk_Gesture` → `Q_Legacy_Talk_Gesture`：2.4000000953674316（19 轨，73 关键帧，最大角位移 22.73 @ Hand_R，loop）
- `Q_Turn_Beat` → `Q_Legacy_Turn_Beat`：2.0（19 轨，61 关键帧，最大角位移 68.0 @ Chest，loop）
- `Q_Idle_Breathing` → `Q_Legacy_Idle_Breathing`：4.0（19 轨，121 关键帧，最大角位移 2.84 @ UpperArm_L，loop）

### 10.5 蒙皮权重验证

新骨架 60 joints、9 网格、40,539 顶点逐顶点检查（`weights` 节）：

- 权重和越界：0；权重值越界：0；NaN/inf：0；
  超过 4 骨影响：0（40,539 顶点逐个检查）
- 30 根指关节全部影响皮肤（finger_counts > 0）
- 历史遗留手骨压腿问题（PR #517 的 fix_q_leg_weights）在现行模型不复现：上述检查 0 违例

### 10.6 测试与真实结果

新增 `tests/q_rig_migration_test.py`（12 类必测项全覆盖，14 用例）与
`tools/q_rig_migration.py --check`（结构/权重/clip/侧向/FK/retarget/烘焙可复现
十项检查），已挂入 `.github/workflows/godot-ci.yml`（“Check the Q rig migration
and legacy motion”）。本沙箱实测输出：

```
$ python3 tools/q_rig_migration.py --check
Q_RIG_MIGRATION=success
$ python3 tests/q_rig_migration_test.py
Ran 14 tests in 1.2s
OK
```

逐项（test 名 → 实测值）：身份（sha 2d1ddffc…、1,216,028 B、9 网格、1 贴图、
3 材质带贴图）；层级（16/60 关节、Pelvis→…→Head 父链逐级断言）；13 morph 名单
逐一对齐；动作清单 23 行全覆盖（13 CLIPS+7 历史 clip+wave/reading/blink）；
轨道映射（q.tscn 13 层全指向存在 clip，retarget 7/7×19 轨）；变换有效性
（烘焙四元数全部单位化 ±0.01、FK 问题 0）；权重 0 违例；左右（7 对镜像、
walk 摆腿反相、retarget 后 Thigh_L/R 摆幅 >5°）；手指（30 关节>0 权重、
五指链 Hand→01→02→03 逐级、Q_Casual_Hand_Gesture 实动指关节）；6 原生 clip
齐全；对话/阅读接线（dialogue_clip=talk、TextbookPerformance、q_model_test.gd
含 recitation/dialogue/textbook 断言）；导出体积（模型 1,216,028 B < 1536 KiB、
库 84,719 B）。姿态抽检：Z±150° 抬臂、交臂到中线、60° 头部转动 >40° 全过。
引擎侧回归（q_model_test.gd）已扩到 13 adopted 层 + 19 bound clips（6 原生
+ 12 共享动作 + 7 legacy_*），需 Godot 运行，见 §10.9 环境限制。

### 10.7 视觉对比（8 类要求 → 12 张证据图）

`art/character_rig_audit/q_rig_migration/evidence/`（`render_migration.py` 可复现，
rest 皮肤误差 1e-6 m 实测）：cmp_rest_front/side/back（旧绿Q vs 新批准 Q 三视角）、
cmp_walk_key（共享 walk 关键帧 vs retarget 后 Q_Legacy_Walk）、cmp_talk_gesture、
cmp_sit_idle（含手-大腿间距不穿插）、cmp_face（头脸特写 13 morph）、
new_arms_raised、new_arms_crossed、new_head_turn、new_reading（读书持书姿态）、
new_fingers（30 指关节手势）。

### 10.8 体积与运行时接线

- 资产增量：`q_legacy_motion.tres` 84,719 B（29 骨时代 594,303 B 的 14%，
  0.3° 抽稀）+ `q_legacy_motion.gd` 27 行桥 + 1 个 UID sidecar。Windows 导出
  预算不受影响（模型 1,216,028 B < 1536 KiB，库 < 100 KiB）。
- 运行时：`q.tscn` 挂 `LegacyMotion` 节点（Model 的源 AnimationPlayer 上库
  "legacy_motion"，生产装配前绑定）；7 个 `legacy_*` 动作层（idle/walk/jog/
  sit_idle/get_up/hand_gesture/turn_beat，命名沿用 29 骨时代 q.tscn 的动作层
  约定）。**生产状态机不动**（walk/jog/sit_idle/sit_talk/get_up/wave/talk 继续
  用经服装验证的校准 CLIPS/原生层）；要整段切到旧烘焙动作，q.tscn 对应
  authored_clip_layers 一行把目标状态指向 `legacy_motion/Q_Legacy_*` 即可。

### 10.9 未解决事项（如实记录）

1. **本沙箱无 Godot/Blender**：`tests/q_model_test.gd`（已扩展至 13 层/19 clips）
   与实机 8 类截图验收需本地跑 `godot --headless --script tests/q_model_test.gd`
   与 Godot 编辑器实机核对（可复现步骤见仓库 CI 同名步骤）；§10.7 图为离线
   FK/LBS 证据，不冒充实机画面。
2. **Q_Face_Test 的 4 个旧 morph**（Q_Talk_Mouth/Q_Blink 等）无法一对一迁到
   13 morph 新面部，由新 clip（Q_Blink/Q_Casual_Hand_Gesture）等价承担——与
   PR #515 调查结论一致，非遗漏。
3. **29 骨手指合并不可复现**（历史调查即如此），现行 30 指关节为更高保真目标，
   旧指部动作无需也不能一对一还原。
4. 证据图为 matplotlib 离线渲染（浅色 Lambert），材质/纹理观感以实机为准；
   `render_migration.py` 与 `tools/q_rig_migration.py` 均可一键复现全部数字与图。

