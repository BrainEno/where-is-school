# Q 骨骼与动画能力迁移验证报告

由 `tools/q_rig_migration.py --report` 生成；数据为实测值。

## 1. 骨骼映射（旧 16 骨绿校服 Q → 新 60 骨生产 Q）

| 语义骨 | 旧骨 | 新骨 | 旧 rest (x,y,z) | 新 rest (x,y,z) |
|---|---|---|---|---|
| hips | Root | Pelvis | (0.000, 0.000, 0.000) | (0.000, 0.940, 0.000) |
| spine | Spine | Spine | (0.000, 0.860, 0.000) | (0.000, 1.020, -0.002) |
| chest | — | Chest | — | (0.000, 1.290, -0.009) |
| neck | Neck | Neck | (0.000, 1.360, 0.015) | (0.000, 1.465, -0.010) |
| head | Head | Head | (0.000, 1.465, 0.025) | (0.000, 1.560, 0.006) |
| shoulder.L | — | Clavicle_R | — | (-0.025, 1.425, -0.012) |
| shoulder.R | — | Clavicle_L | — | (0.025, 1.425, -0.012) |
| upper_arm.L | UpperArm.L | UpperArm_R | (-0.200, 1.270, 0.005) | (-0.205, 1.395, -0.012) |
| upper_arm.R | UpperArm.R | UpperArm_L | (0.200, 1.270, 0.005) | (0.205, 1.395, -0.012) |
| fore_arm.L | LowerArm.L | Forearm_R | (-0.300, 1.020, 0.040) | (-0.397, 1.164, -0.012) |
| fore_arm.R | LowerArm.R | Forearm_L | (0.300, 1.030, 0.045) | (0.397, 1.164, -0.012) |
| hand.L | Hand.L | Hand_R | (-0.306, 0.755, 0.150) | (-0.556, 0.957, 0.031) |
| hand.R | Hand.R | Hand_L | (0.270, 1.100, 0.300) | (0.556, 0.957, 0.031) |
| thigh.L | Thigh.L | Thigh_R | (-0.100, 0.880, 0.000) | (-0.095, 0.920, 0.000) |
| thigh.R | Thigh.R | Thigh_L | (0.100, 0.880, 0.000) | (0.095, 0.920, 0.000) |
| shin.L | Shin.L | Shin_R | (-0.105, 0.480, -0.000) | (-0.097, 0.490, 0.012) |
| shin.R | Shin.R | Shin_L | (0.105, 0.480, -0.000) | (0.097, 0.490, 0.012) |
| foot.L | Foot.L | Foot_R | (-0.105, 0.100, 0.015) | (-0.100, 0.090, -0.015) |
| foot.R | Foot.R | Foot_L | (0.105, 0.100, 0.015) | (0.100, 0.090, -0.015) |

- 旧 rig joints: 16；新 rig joints: 60。
- 按 rest 位置镜像解析的侧对（`.L` 语义 = 骨架 −X 侧）：shoulder, upper_arm, fore_arm, hand, thigh, shin, foot。

## 2. 蒙皮权重合法性

- 检查顶点：11556；权重和越界 0；范围越界 0；NaN 0；>4 影响 0。
- 30 指骨各自影响顶点数：{"Index_01_L": 19, "Index_01_R": 19, "Index_02_L": 18, "Index_02_R": 18, "Index_03_L": 19, "Index_03_R": 19, "Little_01_L": 19, "Little_01_R": 19, "Little_02_L": 18, "Little_02_R": 18, "Little_03_L": 19, "Little_03_R": 19, "Middle_01_L": 19, "Middle_01_R": 19, "Middle_02_L": 18, "Middle_02_R": 18, "Middle_03_L": 19, "Middle_03_R": 19, "Ring_01_L": 19, "Ring_01_R": 19, "Ring_02_L": 18, "Ring_02_R": 18, "Ring_03_L": 19, "Ring_03_R": 19, "Thumb_01_L": 19, "Thumb_01_R": 19, "Thumb_02_L": 18, "Thumb_02_R": 18, "Thumb_03_L": 19, "Thumb_03_R": 19}。

## 3. 动作清单与迁移结果

| 动作 | 来源 | 原始出处 | 当前迁移结果 |
|---|---|---|---|
| idle | shared | CharacterAnimation.CLIPS.idle + Q motion profile | state machine idle; Q layers Q_Idle_Breathing + Q_Slight_Body_Lean |
| walk | shared | CharacterAnimation.CLIPS.walk + q_motion tuned clip_tracks | state machine walk (semantic bind on the 60-bone rig) |
| jog | shared | CharacterAnimation.CLIPS.jog + q_motion tuned clip_tracks | state machine jog |
| sit_idle | shared | CharacterAnimation.CLIPS.sit_idle | state machine sit_idle |
| sit_talk | shared | CharacterAnimation.CLIPS.sit_talk | state machine sit_talk |
| get_up | shared | CharacterAnimation.CLIPS.get_up | state machine get_up (one-shot) |
| wave | shared | CharacterAnimation.CLIPS.wave | state machine action wave |
| talk | shared+native | dialogue talk state | talk layer Q_Casual_Hand_Gesture + Q_Idle_Breathing, dialogue clip |
| head_movement | native6 | Q_Head_Movement | authored layer head_movement |
| hand_gesture | native6 | Q_Casual_Hand_Gesture | authored layer hand_gesture |
| body_lean | native6 | Q_Slight_Body_Lean | authored layer body_lean |
| pose_preview | native6 | Q_Pose_Preview | authored layer pose_preview |
| face_test | native6 | Q_Face_Test | dev preview key F (morph diagnostic) |
| reading/book/page | textbook | q_textbook_cues STOWED/RECITE/REPLY/SHOW_PAGE/GRIN | TextbookPerformance node on q.tscn (finger grips + head/neck/chest chain) |
| blink | native6 | look applier blink | CharacterLook blink (same system) |
| legacy_idle | 29bone | q_new.gltf Q_Idle_Breathing | retargeted -> legacy_motion/Q_Legacy_Idle_Breathing |
| legacy_talk_gesture | 29bone | q_new.gltf Q_Talk_Gesture | retargeted -> legacy_motion/Q_Legacy_Talk_Gesture |
| legacy_walk | 29bone | q_new.gltf Q_Walk | retargeted -> legacy_motion/Q_Legacy_Walk |
| legacy_jog | 29bone | q_new.gltf Q_Jog | retargeted -> legacy_motion/Q_Legacy_Jog |
| legacy_sit_idle | 29bone | q_new.gltf Q_Sit_Idle | retargeted -> legacy_motion/Q_Legacy_Sit_Idle |
| legacy_get_up | 29bone | q_new.gltf Q_Stand_Up | retargeted -> legacy_motion/Q_Legacy_Stand_Up |
| legacy_turn_beat | 29bone | q_new.gltf Q_Turn_Beat | retargeted -> legacy_motion/Q_Legacy_Turn_Beat |
| legacy_blink_mouth | 29bone | q_new.gltf Q_Blink/Q_Talk_Mouth (morph clips) | covered by look blink + dialogue face director on the 13-morph head; no bone retarget |

## 3b. 动画健康检查（循环闭环 / 指部卷曲 / 读书视线）

| 循环检查 | 接缝 (deg) |
|---|---|
| clip:idle | 0.000 |
| clip:jog | 0.000 |
| clip:sit_idle | 0.000 |
| clip:talk | 0.000 |
| clip:walk | 0.000 |
| clip:wave | 0.000 |
| legacy:Q_Idle_Breathing | 0.000 |
| legacy:Q_Jog | 0.000 |
| legacy:Q_Sit_Idle | 0.000 |
| legacy:Q_Talk_Gesture | 0.000 |
| legacy:Q_Walk | 0.000 |
| motion:jog | 0.000 |
| motion:walk | 0.000 |
| native:Q_Casual_Hand_Gesture | 0.030 |
| native:Q_Face_Test | 0.000 |
| native:Q_Head_Movement | 0.009 |
| native:Q_Idle_Breathing | 0.009 |
| native:Q_Pose_Preview | 0.034 |
| native:Q_Slight_Body_Lean | 0.009 |

| 指部卷曲 | 向掌心 (m) | 伸展保持 |
|---|---|---|
| Index_L | +0.0137 | 0.989 |
| Index_R | +0.0137 | 0.989 |
| Little_L | +0.0109 | 0.989 |
| Little_R | +0.0109 | 0.989 |
| Middle_L | +0.0152 | 0.989 |
| Middle_R | +0.0152 | 0.989 |
| Ring_L | +0.0139 | 0.989 |
| Ring_R | +0.0139 | 0.989 |

- 读书低头视线对书本中心点积：0.971。
- 2026-12 修复：29 骨源 Q_Jog 循环接缝 8.8 deg、Sit_Idle/Talk_Gesture 微缝——烘焙时尾段 slerp 闭环；取证渲染的姿态数学（局部平移/旋转基）同轮修正并重出 12 图。

## 4. 原生 6 段动作轨道

- `Q_Casual_Hand_Gesture`：21 条轨道，目标骨均存在，四元数归一。
- `Q_Head_Movement`：3 条轨道，目标骨均存在，四元数归一。
- `Q_Idle_Breathing`：7 条轨道，目标骨均存在，四元数归一。
- `Q_Pose_Preview`：29 条轨道，目标骨均存在，四元数归一。
- `Q_Slight_Body_Lean`：9 条轨道，目标骨均存在，四元数归一。
- `Q_Face_Test`：1 条轨道，目标骨均存在，四元数归一。

## 5. 左右侧映射

- `shoulder`：clip .L → Clavicle_R (rest x=-0.025)，clip .R → Clavicle_L (rest x=0.025)（镜像对）。
- `upper_arm`：clip .L → UpperArm_R (rest x=-0.205)，clip .R → UpperArm_L (rest x=0.205)（镜像对）。
- `fore_arm`：clip .L → Forearm_R (rest x=-0.397)，clip .R → Forearm_L (rest x=0.397)（镜像对）。
- `hand`：clip .L → Hand_R (rest x=-0.556)，clip .R → Hand_L (rest x=0.556)（镜像对）。
- `thigh`：clip .L → Thigh_R (rest x=-0.095)，clip .R → Thigh_L (rest x=0.095)（镜像对）。
- `shin`：clip .L → Shin_R (rest x=-0.097)，clip .R → Shin_L (rest x=0.097)（镜像对）。
- `foot`：clip .L → Foot_R (rest x=-0.100)，clip .R → Foot_L (rest x=0.100)（镜像对）。

## 6. 姿态模拟（共享 CLIPS 语义绑定）

- 坐姿手掌-大腿净距（m）：{"L": 0.3922, "R": 0.7675}。
- FK 问题：无。

## 7. 29 骨历史动作重定向（rest-relative 语义映射）

| 原始动作 | 目标动作 | 时长 | 轨道 | 最大活动角 |
|---|---|---|---|---|
| Q_Walk | Q_Legacy_Walk | 1.00s | 19 | 33.7° (Shin_L) |
| Q_Jog | Q_Legacy_Jog | 0.70s | 19 | 54.1° (Shin_L) |
| Q_Sit_Idle | Q_Legacy_Sit_Idle | 2.40s | 19 | 2.7° (Chest) |
| Q_Stand_Up | Q_Legacy_Stand_Up | 1.50s | 19 | 88.0° (Thigh_R) |
| Q_Talk_Gesture | Q_Legacy_Talk_Gesture | 2.40s | 19 | 22.7° (Hand_R) |
| Q_Turn_Beat | Q_Legacy_Turn_Beat | 2.00s | 19 | 68.0° (Chest) |
| Q_Idle_Breathing | Q_Legacy_Idle_Breathing | 4.00s | 19 | 2.8° (UpperArm_L) |

## 8. 校验结论

全部检查通过。
