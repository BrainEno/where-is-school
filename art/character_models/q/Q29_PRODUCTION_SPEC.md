# 新 Q 生产资产升级规格书（q29 → 生产合同）

状态：**待生产侧（Blender）执行**。本文件是 issue 任务「新 Q 模型完整迁移」的资产侧规格；
执行者在生产管线侧的 `.blend` 完成后，把候选 GLB 交回本仓库，由集成方完成合并、校验与替换。

验收靶不是本文件的主观描述，而是仓库里三个**已存在的硬合同**，全部可自动执行：

| 合同 | 位置 | 断言 |
|---|---|---|
| 生产模型测试 | `tests/q_model_test.gd` | 60 骨 / 9 网格 / 16 表面 / 13 morph / 6 源动作 / 指骨层级 / 读书与摇头探针 |
| 证据采集 | `tests/capture_q_migration.gd` + `.github/workflows/q-model-capture.yml` | before/after 双相真机截图，含 `16_authored_head_turn`、`17_gesturing_fingers`、读书 72 帧 |
| 资产校验工具 | `tools/check_q_parity.py`（本 PR 新增） | 逐项比对候选 GLB 与现役 Q 的结构合同 |

**总原则：新几何 + 旧结构。** 骨架、网格划分、材质槽、morph 命名、动作命名全部复刻现役
Q（`assets/models/q/new-Q.glb`，其可编辑源为 `art/character_models/q/new-Q_source.glb`，
SHA-256 见 `docs/ASSET_PROVENANCE.md`）。结构一致后，游戏侧代码、`q.tscn`、`q_look.tres`、
全部测试与 capture **零改动**直接工作——这就是「同一个 Q 换了更好的模型」的实现方式，
也是可随时回滚（换回旧文件即回滚）的原因。

---

## 任务 A — 骨架：克隆现役 Q 的完整骨架

1. 以 `art/character_models/q/new-Q_source.glb` 的 `Q_Armature` 为模板，**原样克隆**
   60 根骨骼：命名、父子层级、rest 位置/旋转/缩放逐骨一致，不改名、不增删、不重定向。
2. 60 骨清单（层级路径，`Q_Armature/` 前缀省略）：
   - 躯干：`Root` → `Pelvis` → `Spine` → `Spine_01` → `Spine_02` → `Chest`
   - 左右臂（×2 侧）：`Clavicle_{L,R}` → `UpperArm_{L,R}` → `Forearm_{L,R}` → `Hand_{L,R}`
   - 手指（×2 侧，每手 15 骨）：`Thumb_01/02/03_{L,R}`、`Index_01/02/03_{L,R}`、
     `Middle_01/02/03_{L,R}`、`Ring_01/02/03_{L,R}`、`Little_01/02/03_{L,R}`，
     全部 `*_01_*` 的父骨 = `Hand_{L,R}`
   - 头颈：`Chest` → `Neck` → `Head` → `Eye_L`、`Eye_R`
   - 腿（×2 侧）：`Thigh_{L,R}` → `Shin_{L,R}` → `Foot_{L,R}` → `Toe_{L,R}`
   - IK 辅助骨（挂在 `Root` 下）：`IK_Foot_L`、`IK_Foot_R`、`IK_Hand_L`、`IK_Hand_R`
   - **不要**给新骨架加 `Jaw` 骨（现役 Q 没有；张嘴用 morph `Jaw_Open`）。
3. 为什么逐骨克隆：现役 6 条动作、`q_textbook_pose.gd`（`Chest/Neck/Head` + 指骨
   `Index_01_L` 等按名查找）、`tests/capture_q_migration.gd` 的掌面取景（依赖
   `Index_01*`/`Little_01*`）全部按这些名字工作；rest 一致则旧动画的绝对局部旋转键
   直接可播，无需任何运行时重定向。

## 任务 B — 蒙皮：把新网格权重转移到克隆骨架

1. 新 Q 网格绑定到克隆骨架（Transfer Mesh Data / Surface Deform 或直接 Weight Paint）。
2. 每骨权重归一化；`Head` 骨不得被手指/衣饰骨污染（头饰网格 100% `Head`）。
3. 验证：Blender 里逐骨独占显示（顶点组）检查指骨、前臂、颈、裙摆；导出后跑
   `python3 tools/check_q_parity.py <候选.glb>`（结构）与 CI 内 `q_model_test.gd`
   （运行时：`walk` 前臂摆幅、`talk` 指关节旋转跨度、`pose_preview` 卷曲后
   `walk` 复位 <0.1°）。

## 任务 C — 手指几何（本任务的硬要求，不得跳过）

现役 Q 的读书姿态（`scripts/actors/npc/q_textbook_pose.gd`）逐指驱动
`Index/Middle/Ring/Little`（`FOLD = [8°, 14°, 9°]`）与 `Thumb`；手势动画
`Q_Casual_Hand_Gesture` 含右手 15 条指骨轨道；`q_model_test` 断言 30 根指骨存在、
`talk` 时指关节在动、`walk` 后全部复位。

1. 新模型手指若为并合几何（PR #512 记录「源几何手指并合」），先在 Blender 中
   **分离/重建五指**：拇指对掌、四指独立，指间有可见缝隙，比例对齐现役 Q 手部
   （可直接以 `new-Q_source.glb` 的手部为造型参考）。
2. 每指三节骨（`*_01..03`），权重按指节绘制；指甲/指尖过渡用 `Hand_*` 骨兜底。
3. 若几何分离实在无法完成：**不得静默放弃**——在交付说明中写明卡点与截图，指骨
   骨架仍按任务 A 建好（骨架合同先绿），几何分离列为遗留项单独验收。

## 任务 D — 网格拆分与材质：16 个表面

现役 Q = 9 个网格、16 个 prim-材质槽；`q_look.tres` 按材质名逐区绘制
（`CharacterLookApplier` 报告 `replaced == 16` 且无白模兜底是 `q_model_test` 的断言）。

1. 按区域把新网格拆成 9 个网格，**名字精确为**：
   `Q_Body`、`Q_Eyes`、`Q_Feet`、`Q_Hair`、`Q_Hands`、`Q_Head`、`Q_Hood`、
   `Q_Hoodie`、`Q_HoodieDetails`。
2. 材质槽与 prim 结构**逐格复刻现役 Q**（顺序也一致，`check_q_parity.py` 会逐槽比对）：

   | 网格 | prim 数 | 材质（按 prim 顺序） |
   |---|---|---|
   | `Q_Body` | 2 | `Q_Mat_SkinBody`, `Q_Mat_Trousers` |
   | `Q_Eyes` | 3 | `Q_Mat_Sclera`, `Q_Mat_Iris`, `Q_Mat_Pupil` |
   | `Q_Feet` | 2 | `Q_Mat_Shoes`, `Q_Mat_Sole` |
   | `Q_Hair` | 1 | `Q_Mat_Hair` |
   | `Q_Hands` | 1 | `Q_Mat_SkinBody` |
   | `Q_Head` | 3 | `Q_Mat_Skin`, `Q_Mat_Hair`, `Q_Mat_MouthInner` |
   | `Q_Hood` | 1 | `Q_Mat_Hoodie` |
   | `Q_Hoodie` | 2 | `Q_Mat_Hoodie`, `Q_Mat_HoodieRib` |
   | `Q_HoodieDetails` | 1 | `Q_Mat_Hoodie` |

3. 区域边界按新模型贴图/造型语义划分：皮肤 vs 头发 vs 眼（巩膜/虹膜/瞳孔分三个
   prim，贴图可继续用窄缝画法）vs 口腔内 vs 连帽衫（含罗纹）vs 裤子 vs 鞋/鞋底。
   皮肤区域必须覆盖脸+颈+手，与 `q_look` 的 `q_mat_skin/skinbody` 绘制区对应。
4. **不需要改 `q_look.tres`、不需要改任何 Look/Shader 代码**——材质名对上，
   #511 渲染框架的逐区处理与现役 Q 完全同路；这同时满足「不得破坏其他角色渲染」。

## 任务 E — 面部 shape keys：13 个，名字与顺序精确

在 `Q_Head` 网格上建立 13 个 morph target，`targetNames` 顺序与现役 Q 完全一致
（`tests/q_model_test.gd` 按名查找，`q_look.tres` 的 `blink_shapes`、`face_states`
与 `q_textbook_pose` 的写入也按名查找）：

| # | 名字 | 行为 | 驱动方 |
|---|---|---|---|
| 1 | `Eye_Blink_L` | 左眼闭合（窄缝眼的睑压扁） | `q_look` 眨眼通道（间隔 2.5–5s） |
| 2 | `Eye_Blink_R` | 右眼闭合 | 同上 |
| 3 | `Brow_Raise` | 双眉整体上抬 | look `face_states` + 静息 expression |
| 4 | `Brow_Compress` | 双眉下压聚拢 | look `face_states` |
| 5 | `Brow_Asymmetric` | 单侧眉挑（左高右低为基线） | 备用表情 |
| 6 | `Frown` | 嘴角下拉 | look `face_states` |
| 7 | `Mouth_Open` | 张嘴（含下唇随动） | `q_textbook_pose` 读书/背诵 |
| 8 | `Mouth_Close` | 闭嘴抿紧 | look `face_states` |
| 9 | `Mouth_Wide` | 横向咧嘴 | 备用表情 |
| 10 | `Lip_Tension` | 唇线绷紧 | 备用表情 |
| 11 | `Jaw_Open` | 下颌下移（几何驱动，非骨骼） | look `face_states` friendly |
| 12 | `Smile` | 微笑（嘴角+颧部） | `q_textbook_pose` 回应/咧嘴 cue |
| 13 | `Smirk` | 单侧坏笑 | 备用表情 |

1. 造型参考：Blender 里同时载入 `new-Q_source.glb`，逐 morph 对照其 `Q_Head`
   形变方向与幅度（它是同一批 shape key 的来源）；新脸更立体，delta 需要重画，
   **方向与语义必须一致**。
2. 每个 key 存 POSITION delta（法线 delta 可选，仓库轻量档已省略）。
3. 验收：`q_model_test` 的 `Q_Face_Test` 探针要求17 采样内最大形变 >0.2；
   look 眨眼/表情状态与读书 `Smile` 写入均按名生效。

## 任务 F — 导出参数

- glTF 2.0 `.glB`，Y-up、米制，**面向 +Z**（与现役 Q/主角一致；`CharacterAnimation`
  默认 `faces_negative_z = false` 依赖此朝向）。
- 骨架导入后 Godot 节点路径必须为 `Model/Q_Armature/Skeleton3D`
  （`q_model_test` 断言；即 `Q_Armature` 为根骨架节点名）。
- **不导出动画**（6 条旧动作由 `tools/merge_q_clips.py` 从现役 Q 逐字节合并，
  避免 Blender 往返损伤关键帧）。
- 不导出骨骼显示、不导出辅助空物体；`Eye_L/Eye_R` 保持为骨。
- 贴图内嵌（WebP/PNG 均可，单边 ≤2048），目标单文件 **≤ 10 MiB**（仓库上限 12 MiB，
  留余量）。
- morph 导出为 glTF morph targets（`targetNames` 见任务 E）。

## 任务 G — 交回后的集成步骤（仓库侧，集成方执行）

```bash
# 1) 合并 6 条旧动作（含 Q_Face_Test 的 morph 权重轨道）
python3 tools/merge_q_clips.py \
  --source assets/models/q/new-Q.glb --candidate <候选.glb> --output <候选+动作.glb>

# 2) 结构合同校验（应全绿；现役 Q 自身为参考可直接通过）
python3 tools/check_q_parity.py <候选+动作.glb>

# 3) 替换生产文件并更新 provenance 行，然后：
python3 -m unittest tests.q_parity_tools_test   # 工具自检
# CI：q_model_test、capture_q_migration before/after、全套 Godot CI
```

替换点与回滚：生产文件路径不变（`assets/models/q/new-Q.glb`），git 历史即回滚点；
`art/character_models/q/new-Q_source.glb` 保持旧源不动（provenance 钉死）。

## 验收清单（对齐 `tests/q_model_test.gd` 断言）

- [ ] 骨架 60 骨，命名/层级/rest 与现役逐骨一致；`Model/Q_Armature/Skeleton3D` 路径
- [ ] 9 个网格名精确；16 个 prim-材质槽逐格一致；12 个 `Q_Mat_*` 材质名精确
- [ ] `Q_Head` 13 个 morph，名字与顺序如表；`Q_Face_Test` 形变 >0.2
- [ ] 30 根指骨存在且层级正确；`talk` 指关节动、`walk` 后复位 <0.1°
- [ ] `Q_Head`/`Q_Body` 等 9 网格蒙皮完整（skin bind 均指向存在骨）
- [ ] 6 条动作由 merge 工具合并且轨道全部有效（无一被静默丢弃）
- [ ] `walk` 前臂摆幅 >4°；`head_movement` 头部旋幅 >15°；`idle` Chest 呼吸 >0.5°
- [ ] 读书探针：低头 >29°、摇摆 pitch>7°/roll>12°/书移 >0.025m、腕贴书 <9mm
- [ ] `q-model-capture` before/after 双相通过；`16_authored_head_turn`、
      `17_gesturing_fingers`、读书 72 帧产出
- [ ] Look `replaced == 16` 无白模；眨眼 2.5–5s 自然发生

## 明确不在本规格内（如实边界）

- 不改任何游戏代码、`q.tscn`、`q_look.tres`、测试与 capture（结构对齐后零改动是
  本方案的验收标准之一）。
- 不动现役 Q 的任何文件与动画资产（只读复制）。
- 单表面 PBR 中间态（#512 隔离资产现状）不是目标态；本规格完成后自然消失。
