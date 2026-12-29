# 空间精度、相机数学与全场景零重叠重构审计报告

> **状态：** 证据/记录
> **最后核对：** 2026-12-28
> **负责人：** 工程 Agent
> **关联议题：** `#558`、`#559`、`#560`、`#561`、`#562`、`#563`
> **自动化守门：** `tools/check_spatial_overlap.py --strict`、`tools/spatial_precision_report.py --strict`、`tests/spatial_precision_tooling_test.py`、`tests/camera_precision_math_test.gd`、`tests/camera_basis_latch_test.gd`、`tests/spatial_precision_auditor_test.gd`、`tests/spatial_camera_precision_test.gd`

---

## 1. 审计范围与核心问题总览

本轮工程重构针对 `BrainEno/where-is-school` 在 `origin/main`（`77e05154`）上积压的 6 项空间几何与相机数学缺陷（`#558–#563`），从第一性原理出发，将「相机坐标变换与输入基底稳定」「全校场景碰撞体零重叠」「Gym 原点归一化」「遮挡淡出眼高对齐」「离线 + 运行时双轨审计门禁」统一到同一套可复现、可验证的工程体系中。

| 议题 | 类别 | 根因摘要 | 修复后指标 | 验收状态 |
|---|---|---|---|---|
| `#558` | 相机区穿顶与 170° 方向翻转 | `corridor.tscn` 中 `NorthStairLowerCameraZone` 原偏移 `(-1.6, 4.4, -1.1)` 既使相机世界高度升至 `+1.00 m` 穿透 F01 楼板（`-0.30 m`），又导致朝向相对默认 NW 镜头反转 `169.5°`；`PlayerController` 亦缺少输入基底锁存。 | 偏移修正为 `(2.2, 2.7, 2.8)`（方位差 `6.84° < 15°`，相机世界 Y 在 F00 地面清晰低于 F01 楼板）；引入 `CameraBasisLatch` 持续输入基底锁存与平滑回正。 | 已闭环 |
| `#559` | 镜头数学奇点与聚焦层漂移 | `CameraRig` 直接在 `offset` 矢量上线性混合并叠加聚焦偏移，存在天顶（zenith）共线 `look_at()` 奇点与多层 `CameraShot` 并发叠加时的静态基线漂移。 | 新增纯数学模块 `CameraPrecisionMath`：天顶安全正交基、严格凸加权 `compose_focus_layers()`、圆柱坐标平滑插值与方位角包裹计算；`CameraRig` 全面接入。 | 已闭环 |
| `#560` | Gym 坐标系原点偏移 | `gym.tscn` 早期由全局舞台坐标直接平移生成，导致 `GymFloor` 未对齐本地原点 `(0, -0.15, 0)`（顶面 `Y = 0.00 m`）。 | 在 `tools/build_outdoor_locations.py` 与 `scenes/environment/props/stage_art/source/build_stage_art.py` 中对 Gym 原点归一化并重新生成场景；`GymFloor` 顶面精确为 `0.000 m`。 | 已闭环 |
| `#561` | 场景内 41 处玩家可碰撞体穿插 | 教学楼、集装箱区、户外场景与操场（含手绘 `playground_art` 节点）中存在 41 处 `StaticBody3D` 实体穿插，其中部分位于入口通道与围栏基座交界处。 | 逐项在 Python 场景构建器与 `playground.tscn` 中完成几何消歧（保留 `playground_art` 全部美术资产与导览网格），同步校正 `playground_art_slice_test.gd` 与 `ARRIVAL_DIRECTION.md`。`check_spatial_overlap.py --strict` 归零（`TOTAL: 0`，`buried: 0`）。 | 已闭环 |
| `#562` | 遮挡淡出射线眼高失配 | `CameraOccluderFader.target_eye_height` 曾滞留在旧默认值，与 `CameraRig.target_height = 0.9 m` 不一致，导致低矮门楣与窗框遮挡误判。 | 统一对齐 `CameraOccluderFader.target_eye_height = 0.9` 并纳入 `SpatialPrecisionAuditor` 与 `spatial_precision_report.py` 双向检查。 | 已闭环 |
| `#563` | 空间精度审计门禁缺口 | `SpatialIntegrityValidator.OVERLAP_EPSILON` 为 `0.05 m`（过宽），且缺乏同时覆盖运行时场景树、CameraZone 几何安全与离线 `.tscn` 的统一报告与 CI 门禁。 | 收紧 `OVERLAP_EPSILON` 至 `0.01 m`；新增 `SpatialPrecisionAuditor`、`tools/spatial_precision_report.py` 及 5 套自动化测试套件并接入 `.github/workflows/godot-ci.yml`。 | 已闭环 |

---

## 2. 核心架构与数学设计

### 2.1 模块职责划分

```text
scripts/world/
├── camera_precision_math.gd      # CameraPrecisionMath：天顶安全 look_at、凸聚焦层合成、圆柱插值、方位角与安全评估
├── camera_basis_latch.gd         # CameraBasisLatch：按键持续期间锁存输入 XZ 基底，防镜头切换时方向骤反
├── camera_rig.gd                 # 集成 CameraPrecisionMath，消除奇点并暴露 get_look_azimuth_degrees()
├── camera_occluder_fader.gd      # target_eye_height 与 CameraRig.target_height (0.9 m) 严格同步
└── spatial/
    ├── spatial_integrity_validator.gd  # CampusBlueprintData 蓝图完整性校验（OVERLAP_EPSILON = 0.01 m）
    └── spatial_precision_auditor.gd    # 运行时场景树 OBB-SAT 零重叠、出生点净空、CameraZone 安全与眼高同步审计

tools/
├── spatial_precision_report.py   # 离线全仓 31 场景精度审计 CLI（支持 --strict / --json / --markdown）
├── build_outdoor_locations.py    # Gym 原点归一化 + 户外场景零重叠几何修正
├── build_teaching_block.py       # 教学楼主体零重叠几何修正
└── build_container_yard.py       # 集装箱区零重叠几何修正
```

### 2.2 相机数学不变量（`#558` & `#559`）

1. **天顶安全正交基（Zenith-Safe Basis）**
   - 当相机位置与目标点的水平距离 `hypot(dx, dz) < 1e-4` 时，Godot 内置 `Basis.looking_at(dir, Vector3.UP)` 会因 `dir` 与 `Vector3.UP` 共线而退化。
   - `CameraPrecisionMath.safe_look_at_basis(eye, target, fallback_up)` 自动检测共线阈值，回退到稳定前向参考轴构造右手单位正交基（`det(B) = +1`，`‖x‖ = ‖y‖ = ‖z‖ = 1`，两两正交误差 `< 1e-4`）。

2. **凸聚焦层合成（Exact Convex Focus Composition）**
   - 多个 `CameraShot` 聚焦层并发激活时，以基准偏移 `base_offset` 为锚点，按各层权重 $w_i \ge 0$ 计算总权重 $W = \sum w_i$：
     - 当 $W \le 1$：在基准构图与加权目标之间线性插值，权重为 $0$ 时精确回归 `base_offset`；
     - 当 $W > 1$：对各层归一化 $w_i / W$ 做严格凸组合，杜绝旧实现对静态 `offset` 重复叠加导致的偏移漂移。

3. **方位角安全与 `NorthStairLowerCameraZone` 验证**
   - 采用统一罗盘方位角约定（北 `0°`、东 `90°`、南 `180°`、西 `270°`）：
     - 默认东南机位偏移 `(3.4, 6.4, 3.4)` 朝西北观察，方位角为 `315.00°`。
     - 旧 `NorthStairLowerCameraZone` 偏移 `(-1.6, 4.4, -1.1)` 方位角偏离达 `169.5°`（几乎完全反向），且相机世界 Y 超出 F01 楼板底面 `-0.30 m`。
     - 新偏移 `(2.2, 2.7, 2.8)` 方位角偏离仅 `6.84°`（远低于 `15°` 阈值），同时在 F00 地面保证镜头清晰位于 F01 楼板之下。

4. **持续输入基底锁存（`CameraBasisLatch`）**
   - 当玩家持续按住方向键（WASD / 摇杆）穿越 `CameraZone` 或镜头发生角度跳变时，`CameraBasisLatch` 锁存进入跳变前的水平面控制基底 `(right, forward)`；
   - 当玩家松开方向输入、输入角度变化超过解锁阈值或 `PlayerController.set_control_enabled(false)` 触发时，锁存自动释放并平滑对齐当前相机基底，彻底消除切镜头瞬间「按着 W 却往回走」的手感断层。

---

## 3. 全场景零重叠与 Gym 归一化核验（`#560` & `#561`）

### 3.1 Gym 原点归一化（`#560`）

- 调整前：`gym.tscn` 的 `GymFloor` 沿用大世界偏置坐标，导致室内导航、镜头偏移与道具相对定位存在隐式平移补偿。
- 调整后：
  - `GymFloor` 中心位于 `(0.000, -0.150, 0.000)`，厚 `0.300 m`，顶面精确对齐 `Y = 0.000 m`；
  - `SpawnPoints/FromFrontYard` 站立面与 `Y = 0.000 m` 对齐；
  - 关联舞台美术源 `scenes/environment/props/stage_art/source/build_stage_art.py` 同步更新，确保 `location_art_test.gd`（2,635 项检查）全部通过。

### 3.2 41 处碰撞体穿插消歧（`#561`）

覆盖范围与关键修正：
- **教学楼（`tools/build_teaching_block.py`）**：修正墙体转角、楼梯平台与门框碰撞体边界，保持 `--check` 字节级可复现。
- **集装箱区（`tools/build_container_yard.py`）**：修正集装箱外壳与踏板/坡道碰撞体穿插，保持可通行路径连续。
- **户外场景（`tools/build_outdoor_locations.py`）**：修正庭院、街道、巷道与北侧林地围栏、路缘与地基重叠；调整 `Beyond/Tree0` 至 `(-2.5, -17.0)`，避免侵入 `front_yard` 视线走廊。
- **操场（`scenes/locations/playground/playground.tscn`）**：保留全部 `playground_art` 视觉节点，精修 `SchoolPlinth` 与 `SouthFenceEast` 碰撞边界；同步更新 `tests/playground_art_slice_test.gd`（`NAV_POLYGONS := 151`）与 `docs/ARRIVAL_DIRECTION.md`（`playground/FromGrove` 入口步行净空 `1.640 m`）。

### 3.3 建筑接缝与真实重叠的诚实分级

运行时 `SpatialPrecisionAuditor` 能直接解析 Godot 真实弧度旋转与实例化子场景（如 `corridor.tscn` 中的 `TeachingBlock`）。针对两类工程上有意设计的建筑接缝：
- **可行走倾斜坡道趾部**（`PorchRamp` / `StairRamp` 与地面/路面薄层锚接，防胶囊体卡台阶缝）；
- **实例化门框过梁嵌口**（`Header` 嵌入结构墙 `Bay*`）；

审计器将其如实记录为 `warning`（`architectural_seam`）而非静默忽略；其余一切玩家可碰撞体穿插均触发硬性 `solid_overlap` 错误并阻断 CI。

---

## 4. 自动化验证矩阵与复现命令

本轮所有改动均已通过以下本地与 CI 门禁复核：

| 检查项 | 命令 | 覆盖议题 |
|---|---|---|
| 静态全场景零重叠门禁 | `python3 tools/check_spatial_overlap.py --strict` | `#561` |
| 离线空间与相机精度报告 | `python3 tools/spatial_precision_report.py --strict` | `#558`、`#560`、`#561`、`#562`、`#563` |
| 精度工具链单元测试（9 用例） | `python3 tests/spatial_precision_tooling_test.py` | `#563` |
| 蓝图可复现性与入口净空 | `python3 tools/campus_spatial_blueprint.py --check && python3 tools/entry_walk_clearance.py` | `#561` |
| 教学楼构建器可复现性 | `python3 tools/build_teaching_block.py --check` | `#561` |
| 相机纯数学单元测试 | `godot --headless --path . --script res://tests/camera_precision_math_test.gd` | `#558`、`#559` |
| 输入基底锁存单元测试 | `godot --headless --path . --script res://tests/camera_basis_latch_test.gd` | `#558` |
| 运行时审计器正负夹具测试 | `godot --headless --path . --script res://tests/spatial_precision_auditor_test.gd` | `#561`、`#562`、`#563` |
| 端到端实景精度集成测试 | `godot --headless --path . --script res://tests/spatial_camera_precision_test.gd` | `#558–#563` |
| 既有相机与场景美术回归 | `camera_rig_test.gd`、`camera_continuity_test.gd`、`camera_occluder_audit_test.gd`、`playground_art_slice_test.gd`、`location_art_test.gd`、`location_pressure_test.gd` | 全量回归 |

---

## 5. 开放议题复核结论（0 / 14 误关保证）

在启动实现前，对仓库全部 14 个开放议题逐条核验代码现状：
- **6 个工程议题（`#558–#563`）**：均在本轮通过代码修复与测试闭环，随 PR 合并自动关闭（`Closes #558, #559, #560, #561, #562, #563`）。
- **其余 8 个开放议题**：分属所有者美术/玩法审批、版权许可证明、叙事文案定稿或历史资产清理门禁，当前主干代码尚未满足其验收条件，严格遵守不误关原则，全部保持开放。
