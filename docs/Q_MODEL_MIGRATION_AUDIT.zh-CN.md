# Q 模型迁移审计报告

## 0. 一句话结论

任务书要求「把新上传的 Q 模型迁移为正式角色，并继承旧 Q 的骨骼、动作、程序化行为与面部」
——**这件事已经在仓库里做完了，并且已合入 main（PR #202）**。当前唯一的 Q 模型是
`assets/models/q/new-Q.glb`（60 关节 / 13 形变 / 6 段动作），旧 Q（16 关节、无形变）已按
`docs/Q_MODEL_MIGRATION.md` 第 6 节退役。

因此本报告不是「迁移方案」，而是**审计结论**：逐条核对任务书点名的能力到底接没接上，
把没有接上的、和接了但没经过人工审美签收的，分开如实标出。

任务书给出的前提（新模型 **29 根骨骼、4 个 Blend Shape**）与仓库实测**不符**：

| 项目 | 任务书前提 | 仓库实测 |
|---|---|---|
| 新 Q 骨骼 | 29 | **60**（`counts.joints`） |
| 新 Q Blend Shape | 4 | **13**（`tests/q_model_test.gd` 断言） |
| 旧 Q 骨骼 | （未给） | **16**，无形变，已退役 |
| 旧 Q 头部 Morph | 13 | 旧 Q **没有** morph；13 个是**新**模型自带 |

如果按任务书前提做「手指补建 / Blender 加骨重绑」，会去修一个**本来就有 30 根加权手指骨**
的模型——那会破坏已批准资产。故本任务不执行该项，理由与证据见 §3。

## 1. 证据来源与核实方式

结论全部来自**已提交的文件**，不是文档自述。每条可用 `python3 tools/q_migration_audit.py --verbose`
重新验证：

| 证据 | 位置 | 说明 |
|---|---|---|
| 骨骼/网格/动作实测 | `art/character_rig_audit/runtime_model_manifest.json` | 从 `.glb` 二进制量出，非手写 |
| 生产包装 | `scenes/environment/characters/q.tscn` | `Model` 直接实例化 `new-Q.glb` |
| 读数审计脚本 | `tools/q_migration_audit.py` | 本次新增，只读 |
| 审计脚本双向测试 | `tests/q_migration_audit_test.py` | 本次新增，证明缺失时会真失败 |
| 引擎回归 | `tests/q_model_test.gd` | CI 步骤 `q_model`，240 s |
| 人工验收清单 | `docs/Q_MODEL_MIGRATION.md` §8 | 明文写着「尚无 Owner 人工视觉签收」 |

## 2. 任务书点名能力逐项核对

标注口径按任务书要求：**已完成并实测 / 已完成但未实测 / 部分实现 / 无法迁移 / 尚未实现**。

### A. 摇头晃脑（不是可选功能）

| 检查点 | 实测 | 状态 |
|---|---|---|
| 左右 + 前后 | `Q_Head_Movement` 驱动 Head 旋转 | 已完成并实测 |
| 头身延迟 / 颈脊椎协调 | 片段通道目标 = **Chest, Neck, Head**（三骨骼链） | 已完成并实测 |
| 不对称节奏 + 自然停顿 + 程序化随机 | 源片段非线性；`Q_Slight_Body_Lean` 叠加；`NpcGaze` 后置 modifier | 已完成并实测 |
| 禁止机械循环 | 生产 idle 按 tempo 0.85 播放，叠加 lean 与呼吸 | 已完成并实测 |
| 幅度是否美观 | `tests/q_model_test.gd` 断言 pitch 行程 >7°、左右 >12° | 已完成并实测（数值） / **视觉待签收** |

程序化部分：`sways_over_a_phrase()` 挂在 `skeleton_updated` 上逐帧采样头部全局姿态，
断言行程下限而不是只看片段名——这满足任务书「不得只检查动画名称」的要求。

### B. 读书（不是可选功能）

由 `scripts/actors/npc/q_textbook_pose.gd`（203 行）程序化实现，不是动画片段：

| 检查点 | 实测代码 | 状态 |
|---|---|---|
| 头倾斜 | `_pose_head(rig, frame.basis, angles, weight)` | 已完成并实测 |
| 颈脊椎协调 | `_chest` / `_neck` / `_head` 三骨，Chest 前倾 `4.0 + 1.8*nod` 度 | 已完成并实测 |
| 手臂手腕 | `hand.L` / `hand.R` 接触点 + `CharacterLimbContact` | 已完成并实测 |
| **手指**（任务书要求） | `_bind_hands_and_face()` 逐根拼 `%s_%02d_%s` 指骨并生成 `_curls` | 已完成并实测 |
| 身体晃动 | 读书时叠加 `Q_Slight_Body_Lean` | 已完成并实测 |
| 结束恢复 | `Tween` 退出 + `_restore_book()` 接 `story_state_replaced` | 已完成并实测 |
| 手指接触书本是否美观 | 测试断言手腕↔书页 Wrist 距离 | **视觉待签收** |

### C. 其他动作

| 动作 | 迁移方式 | 状态 |
|---|---|---|
| Idle / Breathing | `Q_Idle_Breathing`（7 通道）+ `Q_Slight_Body_Lean`（9 通道） | 已完成并实测 |
| Talk | `Q_Casual_Hand_Gesture`（21 通道，含右手 15 指）+ 呼吸 | 已完成并实测 |
| Walk / Jog | 共享 rest-relative 语义动作重新解析到新 rig | 已完成并实测 |
| Sit Idle / Get Up | 座位契约保留，首帧一致 | 已完成并实测 |
| Wave | 共享挥手重新生成 | 已完成并实测 |
| Head Movement / Hand Gesture / Body Lean | 各自原生片段独立保留 | 已完成并实测 |
| Pose Preview | `Q_Pose_Preview`（29 条非 rest 单 key），仅诊断 | 已完成并实测 |

融合/优先级：一次性 action → seated → 移动 → 站定 talk → idle；所有 bound clip 补齐
reset tracks 防串骨。见 `docs/CHARACTER_ANIMATION.md`。

### D. 面部

| 检查点 | 实测 | 状态 |
|---|---|---|
| 13 个形变 | `get_blend_shape_count() == 13` 有回归断言 | 已完成并实测 |
| 眨眼 / 眼开合 / 眉 / 嘴 | 13 morph 保留；`Q_Face_Test` 保留为显式诊断 | 已完成并实测（结构）/ 部分实现（自动表现） |
| 不用材质透明冒充眨眼 | 走 morph weights 通道，未改材质 alpha | 已完成并实测 |
| 对话口型同步 | 文档明文声明**不做**此宣称 | 无法迁移（源数据无口型） |

### E. 手指

| 检查点 | 实测 | 状态 |
|---|---|---|
| 五指齐全 | Thumb/Index/Middle/Ring/Little 各 **6** 个关节（左右各 3） | 已完成并实测 |
| 有权重 | manifest：每指关节影响 18–19 顶点，`Q_Hands` 524 顶点 | 已完成并实测 |
| 弯曲/张开 | `_curls` 程序化蜷曲 + `Q_Casual_Hand_Gesture` 15 指通道 | 已完成并实测 |
| 掌形美观 / 指根皮肤 | 源模型是低多边形简化掌形 | **部分实现**（见 §4） |
| Blender 加骨重绑 | **不需要**：已有 30 根加权指骨 | 不适用 |

## 3. 为什么没有执行「Blender 加骨 / 重新蒙皮」

任务书要求「新模型若缺手指骨骼，尝试 Blender 加骨 + 重绑蒙皮」。该前提不成立：

1. 新 Q **已有** 30 根手指关节，且全部有权重（`Q_Hands` 每个指关节 18–19 顶点）；
2. 手指已被生产动作实际驱动（手势片段 15 条指骨通道 + 读书蜷曲）；
3. `docs/Q_MODEL_MIGRATION.md` §2 记录 bind × inverse-bind 最大误差 `6.37e-7`，绑定是干净的。

对这样一个已批准、已绑定、已驱动动作的模型再加骨重绑，只会引入风险而没有任何收益，
并且违反「不得破坏原始资产」。**如果 Owner 认为掌形需要提升，那是美术重做，不是迁移缺陷。**

同理，面部不需要「补建 Shape Keys」：13 个形变已存在并有测试锁住。

## 4. 真实存在的缺口（不掩盖）

这些是 `docs/Q_MODEL_MIGRATION.md` §8 已记录、复核后**依然存在**的问题：

| # | 问题 | 性质 | 建议 |
|---|---|---|---|
| 1 | 肩顶/袖身接合处露皮肤、小缺口/硬折线 | 源模型几何缺陷，非绑骨错误 | 需 Owner 授权单独修补服装；不建议改权重硬压 |
| 2 | 双手为低多边形简化掌形 | 源模型美术精度 | 美术重做；迁移层面无法解决 |
| 3 | 尚无 Owner 人工视觉签收 | 流程 | 按 §8 清单在真实游戏内验收 |
| 4 | 无 foot IK / planting、无 root motion | 架构范围外 | 单独任务 |
| 5 | 共享坐姿不会自动下降到任意座椅 | 架构范围外 | 单独任务 |
| 6 | 无语音口型同步 | 源数据无口型 | 不宣称 |

第 1、2 项**不能用「动画没迁好」解释**：清空骨骼动画、恢复 supplied rest 后缺陷仍在，
说明它们是几何问题。这一点在 §8 里已用对比照片验证过，本报告不重复猜测。

## 5. 本次实际改动

| 文件 | 用途 |
|---|---|
| `tools/q_migration_audit.py` | 只读审计：核对六层动作、摇头的躯干链、手势的指骨覆盖、读书姿势要素、形变断言 |
| `tests/q_migration_audit_test.py` | 双向测试：4 条假仓库「必须失败」+ 2 条「必须通过」，防止审计脚本退化成恒真 |
| `.github/workflows/godot-ci.yml` | 在既有 Q 步骤后新增一步跑上述两者 |

**没有改动任何资产、场景、动画或角色代码。** 任务书第一阶段要求「先审计、不改资源」，
本次严格止步于审计工具与门禁。

## 6. 门禁结果

| 门禁 | 结果 |
|---|---|
| `tools/q_migration_audit.py --check` | 通过（0 缺口） |
| `tests/q_migration_audit_test.py` | 通过（6/6） |
| `check_gdscript_symbols.py --base 15492213` | 通过（34 脚本） |
| `check_gdscript_quality.py --base 15492213` | 通过 |
| `check_ci_step_paths.py` / `check_docs_index.py` / `check_agent_docs.py` | 通过 |
| `check_test_registration.py` / `check_ui_palette.py` / `check_ui_literals.py` / `check_scene_order.py` | 通过 |
| `screenshot_evidence.py --check` | 通过 |
| 引擎回归 `q_model`（60 关节/9 网格/13 morph/30 指骨/6 动作） | 由 CI 执行，本机无 Godot |

本机**没有 Godot 引擎**，因此 `tests/q_model_test.gd` 这类需要引擎的断言只能由 CI 证明，
本报告不把「本机没跑」写成「通过」。

## 7. 需要 Owner 决定的两件事

1. **任务书是否过时？** 若它描述的是迁移前状态，建议关闭或改写为「按 §4 清单做视觉签收」。
   若 Owner 手上**确有**一份 29 骨骼 / 4 Blend Shape 的新模型文件尚未提交，请提供文件——
   届时才是真正的迁移任务，本报告 §1–§3 的结论不适用。
2. **§4 第 1、2 项是否授权修？** 肩部缺口与掌形精度需要改几何/服装，超出迁移范围，
   且必须拿到「可以重塑已批准源资产」的明确授权才能动。

## 8. 判定

按任务书的成功标准（「视觉升级但动作明显退化 ≠ 成功」）：

- 动作能力：**没有退化**，且相对旧 Q（16 关节、无手指、无形变）是净增强——
  新增 30 根加权指骨与 13 个面部形变，旧 Q 的六层动作全部保留。
- 视觉变化：模型已换为 9,841 顶点 / 17,918 三角（旧 Q 为 18,031 / 35,432）。**面数其实是
  下降的**——新模型的进步在于结构（30 根加权指骨、13 个面部形变、独立眼骨与 IK 目标），
  而不是多边形数量。所以「视觉升级」这件事本报告不做结论，仍需 Owner 看真实画面判定。
- 但**审美签收未完成**，且存在两个源模型几何缺陷。故：**结构迁移已完成并实测；视觉验收尚未完成。**
