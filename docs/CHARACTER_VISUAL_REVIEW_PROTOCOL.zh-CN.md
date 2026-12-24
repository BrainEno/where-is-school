# 人物模型视觉审看与身份基线协议

状态：执行规范。适用于主角及后续正式角色模型变更。模型/外观的作者性风格重设计仍须由所有者明确确认；通过技术测试不等于艺术批准。

## 1. 主角身份锚点（P0）

- 已批准尖刺发型五视图参考：`art/protagonist_reconstruction_review/O_hair_restore_five_view_comparison.png`。上排为 2026-11-20 V1 基线，下排为 2026-12-01 恢复候选；参考图 SHA-256 由 `tests/head_v2_test.py::test_owner_approved_hair_anchor_image_is_immutable` 锁定。
- 现有几何合同包括 96 个发束原始根部/杆部/尖端、头皮边界、V1 面部表面、冠高与地线。相关检查位于 `tests/head_v2_test.py`。视角图只是视觉证据，几何合同是防止无意替换/压扁的机械守卫。
- 不得以 V2/V4 短发或其他“更干净”的碎刺发束覆盖该身份基线，除非变更明确标为 `STYLE REDESIGN — OWNER REVIEW REQUIRED`，并在 PR/审看记录中附所有者确认。没有确认时只允许修复穿插、法线、UV、绑定等不改变身份的技术缺陷。
- 若所有者批准新基线，必须显式更新本协议、截图、哈希与测试，说明旧/新变化以及批准来源；不得仅通过更新散列值静默接受视觉回归。

## 2. 单项可逆 A/B（P1）

一次试验只改一个视觉因素：下庭、眼间距、鼻唇、材质/颜料、服装褶皱或发束。几何/材质变更须有可恢复的现版基线，试验先不覆盖正式 runtime GLB。输出 A（当前 approved）与 B（candidate），写明 commit、GLB SHA-256、来源、工具版本、渲染器、曝光/环境光、焦距、相机位置和是否离线。

主角验收视角最小集合：正面、左右 45°、左右侧面、背面、顶部；游戏距离、对话特写；三种主光方向；至少一个静息姿态与一个动作姿态。服装几何须同时看全身/游戏距离和正/3/4，避免只看近景高估微细褶皱收益。不能靠裁切或镜头变化隐藏问题。

## 3. 跨角色统一审看（P1）

- 统一米制单位、鞋底基准、相同像素尺寸/正交或透视焦距、曝光、白平衡、背景、灯光方向和相机相对角色比例；记录身高差导致的相机位移。
- 视角命名固定为 `front`, `quarter_left`, `quarter_right`, `profile_left`, `profile_right`, `back`, `top`, `game_distance`, `dialogue_closeup`, `light_left/right/top`。动作图命名注明动作与帧时间。
- 每张图注明渲染器及版本：Blender/Cycles、离线 GLB viewer、Godot Forward+ 或 Godot Compatibility。必须诚实标记 `offline=true/false`；离线 GLB 图不能伪称游戏实机截图。
- 正式模型至少保留静息和一项代表动作（走/说/角色标志动作）。Q、B、N 与同学各自维护同机位基准，不能只拿主角进行横向比较。

## 4. 截图与数据验收（P2）

`Character art capture` 工作流使用仓库锁定的 Godot 版本和 Compatibility/OpenGL3，对实际游戏场景采集。此工作流现生成 `capture-manifest.json`，记录 commit、引擎、renderer、分组、分辨率、离线标记、各正式人物 GLB 的 SHA-256，以及各帧 SHA-256。图像和 manifest 与 capture log 同包上传为 Actions artifact。

这不覆盖 Forward+ 验收；重要着色器/光照变更需要另外运行支持的 Forward+ 场景截图。每个截图应与其 manifest 一起保存，便于确认图像对应何模型版本。CI 截图成功仅证明资产在该场景被呈现，不代表所有者批准设计。

## 5. 模型体积与画质预算（P3）

`python3 tools/model_library.py --check` 的 384 KiB 为提示阈值而非角色硬上限。任何优化前后都应记录 GLB 字节、顶点/三角、纹理字节、导入/加载表现与游戏镜头截图；优先评估纹理编码、重复材质/顶点色和静态细节 LOD，再考虑降面。不可为了通过软提示牺牲可辨识轮廓、眼睛/手指变形或动作质量。优化须有目标设备与画质差异证据，并保留原 SHA。

## 6. 证据解释

判断优先级：所有者明确批准的视觉基线 > 同机位实际游戏截图 > 同机位离线截图 > 几何/拓扑与测量合同 > 提交说明/自评。若没有同视角对照或渲染器信息，需明确标记结论为有限，而非认定“已经变好”。
