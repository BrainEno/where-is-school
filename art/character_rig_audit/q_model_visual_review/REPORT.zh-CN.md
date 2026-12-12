# Q 模型骨骼绑定 / 动画 / 服装 实测分析报告

分析对象：`assets/models/q/new-Q.glb`（现役生产模型，60 骨 / 9 网格 / 16 prim / 12 材质 / 6 动作 / 13 morph）。
方法：stdlib+numpy 直接解析 GLB JSON/BIN（绑定矩阵、JOINTS/WEIGHTS、动画采样器、三角网格），
线性混合蒙皮（LBS）模拟 `assets/characters/q/q_motion.tres` 的 walk / talk 姿态，并用
点-三角距离+法线符号判定穿模。渲染图为纯软件平光渲染（`scratch_q_render.py` 产出）。
所有数字可由本目录 `audit_*.py` 复算。

## 一、绑定 / 动画：结论与证据

### A. 结构层无硬伤（实测）

| 检查 | 结果 |
|---|---|
| 60 骨 `global_rest × inverseBind = I` | 最大误差 **6.8e-7**（Eye_R） |
| 全部 prim 权重归一 `\|Σw−1\|` | ≤ **3.4e-8**，零权重点 **0**，非法关节 **0** |
| 每顶点影响数 | ≤3（引擎上限 4） |
| 6 动作 70 通道 | 全部指向真实节点；无 scale/translation 轨道 |
| 四元数归一误差 | ≤ 1.3e-7 |
| 循环闭合 | 5 条 4s 动作首帧=尾帧（距离 0.00e+00） |
| 手指 | 30 指骨各有 18–19 个加权顶点（Q_Hands 524 顶点） |

→ 不存在“绑错骨 / 权重和不为 1 / 动画曲线损坏 / 循环跳变”这类硬伤。

### B. 存在的质量问题（会导致变形难看）

1. **关节过渡带过窄（近似刚性蒙皮）**
   - 证据：Q_Hoodie[0] 影响数分布 `{1:206, 2:266, 3:26}`；肘部仅 **12** 个顶点在
     UpperArm↔Forearm 间混合；肩缝仅 **5–7** 个顶点在 Clavicle↔UpperArm 间混合。
     LBS 模拟 walk 摆臂（上臂 ±23°）：相距 21mm 的两肩部顶点位移差 **35mm**（硬折线）。
   - 原因：权重混合半径过小，接近分段刚性。
   - 修改：Blender 对肩/肘/髋/膝重刷平滑权重（混合带 3–5 圈、每点 2–4 影响）；
     衣/皮重复位置顶点权重保持一致（现约定 max L1 差=0）；改后跑
     `tools/check_q_parity.py`（结构）+ `tests/q_model_test.gd`（变形探针）。

2. **肩部露肉 / 穿模（随动作放大）**
   - 证据：rest 下肩顶/领口 42 个皮肤顶点中 **19** 个距卫衣壳 >8mm（完全无覆盖，
     x±0.18, y1.386–1.433）；覆盖区内穿模（>2mm 穿出壳外）：rest **2** 点（17mm）、
     walk **11** 点（25mm）、talk 手势 **18** 点（15mm，含右臂后肩/腋下 x−0.467）。
     `docs/Q_MODEL_MIGRATION.md` §8.1 记录同一现象（清空骨骼动画后仍存在）。
   - 原因：①卫衣壳覆盖不到皮肤肩顶（Q_Hoodie 顶 y1.475，皮肤肩部 y1.60）；
     ②袖山权重近刚性，抬臂时衣/皮运动不一致；③单层壳无厚度。
   - 修改：扩大卫衣肩顶/领口覆盖或降低肩部皮肤高度；肩缝衣-皮权重一致化；
     用 `tests/capture_q_migration.gd` 的 06/19 机位复查。

3. **动画覆盖不足（曲线本身干净，是“没做的动作”）**
   - 证据：`Q_Casual_Hand_Gesture` 21 通道全部右臂+胸+头——**talk 时左臂完全静止**；
     `q_motion.tres` walk/jog 轨道不含 clavicle/shoulder（行走中肩胛永不抬起，与 B-2 叠加）；
     共享动作集 45/60 骨恒静（含 walk 的 30 指骨）；`IK_Foot/IK_Hand` 4 骨无任何解算（死节点）；
     无 foot IK / root motion / 口型同步（文档已声明为边界）。
   - 修改：talk 加左臂次级摆动（q_motion.tres layers 即可，不动资产）；
     walk/jog 给 clavicle ±3–6° 随摆臂联动；不建议加骨（会破坏 60 骨结构合同）。
   - 已妥善处理、无需修：动作切换复位（complete_pose_resets，测试断言 walk 后指骨复位 <0.1°）。

4. 小项：动作首帧 t=0.04s（非 0）；`Q_Pose_Preview` 是 29 单帧诊断 pose，非动画。

## 二、衣服为什么看起来怪

证据图为 `q_shoulder.png`（肩部特写，肉眼可见双肩三角形露肉）、`q_quarter.png`、
`q_walk_front.png`、`q_shoulder_walk.png`（抬臂后穿模增多）。

1. **肩顶缺口 + 动态穿模**（同 B-2，主因）。rest 即存在，不是动画错绑造成。
2. **7 个法线反向三角**：Q_Hoodie 位于 x±0.19、y1.30–1.35（肩缝两侧）；另有
   Q_Head 鼻梁/眉间 9 个三角（x±0.05, y1.66, z0.09）——渲染出脏斑/黑点。
3. **单层无厚度开口壳**：Q_Hoodie 72 条边界边（领口/下摆/袖口开口），`doubleSided=True`；
   罗纹 `Q_Hoodie[1]` 只有领口环+下摆环两圈开口带（96 三角全为边界边），
   **袖口无罗纹**；从开口处能看见壳内侧反面，像“纸片衣服”。
4. **全模型无 UV、无贴图**：12 材质全是纯 `baseColorFactor`（metallic=0, rough=0.85）。
   游戏内 `q_look.tres` 重绘为橄榄绿卫衣 (0.34,0.41,0.25)+土金罗纹 (0.63,0.53,0.31)
   +程序化颜料噪声；但没有任何织物/缝线/褶皱细节（Q 的 .import 因无 UV 设
   `ensure_tangents=false`，见 `docs/Q_MODEL_MIGRATION.md` §3）。
5. **低模盒状轮廓**：卫衣 498 顶点/928 三角，袖筒为 6–8 边棱柱，肩肘无形体转折。

### 修复路线（建议顺序）

1. **服装修补（几何）**：肩顶/领口覆盖缝合（或降皮肤肩高）+ 翻正 7+9 反向面
   （鼻孔/眼睑内壁若是故意内翻则保留）→ 需 Owner 授权后按 `Q29_PRODUCTION_SPEC.md`
   任务 B/D 路线在 Blender 执行，交回走 `tools/merge_q_clips.py` + `tools/check_q_parity.py`。
2. **权重平滑**：肩/肘混合带加宽，衣-皮缝线权重一致化（不动 60 骨结构）。
3. **壳加厚**：Solidify 0.5–1.5cm 或挤出内衬；袖口补罗纹/收口；领口罗纹与壳缝合。
4. **质感（可选）**：卫衣/兜帽展简单 UV + 512–1024 WebP 噪声法线/色图（注意 12MiB
   单文件上限与 16 表面合同）；或维持 q_look.tres 程序化路线，调 mark_* / pigment_* 参数。
5. **动画侧（轻量）**：talk 左臂次级动作、walk clavicle 联动（q_motion.tres/共享 clip 层）。

## 附：本目录文件

- `audit_rig_anim.py`：绑定矩阵/权重/动画通道审计（§一A 的全部数字）。
  `python3 audit_rig_anim.py ../../../../assets/models/q/new-Q.glb`
- `audit_mesh.py`：网格边界边/反向法线/包围盒/顶点距分析（§二 1–3 的几何数字）。
- `audit_cloth.py`：按区域统计权重对、LBS 姿态模拟、位移跳变（§一B 1、§二 1）+ 渲染。
- `audit_poke.py`：点-三角穿模判定，rest/walk/talk 三姿态（§一B 2 的穿模数字）。
  需要 numpy（`pip install numpy`；audit_cloth 渲染另需 matplotlib）。
- `q_*.png`：软件平光渲染证据图（rest 正/侧/背/三四分之一、walk、肩部特写、下摆）。
