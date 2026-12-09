# 新 Q（导入管线样机）隔离测试说明

状态：**隔离验证资源，未替换现役 Q，不属于正式角色替换。** 人物材质/Look 集成尚未完成，
不在本次工作的验收范围（见文末与 PR #511 的兼容性说明）。

## 资源位置

- 测试模型：`scenes/dev/q_new_test/q_new.glb`（单 Mesh / 单 Surface / 贴图 PBR；
  模型自带动画与 morph，纹理已内嵌于 GLB，无外部纹理依赖）。
  注：为满足本仓库单文件 12 MiB 上限，仓库内测试模型为同一骨架的轻量导出档
  （几何×0.4、纹理 1024 WebP、不含 morph 法线目标，约 10.1 MiB）；
  全精度资产（41 MB）保留在生产管线侧，不入本仓库。
- 测试场景：`scenes/dev/q_new_test/q_test.tscn`（脚本 `q_test.gd`）
- 资产校验工具：`tools/prepare_q_new.py`（与生产侧 `Production/Tools/prepare_q_asset.py` 逐字节同步）

## 如何运行

在 Godot 4.7.2 中打开本项目，先正常导入资源，然后运行测试场景：

```bash
godot --path . --rendering-driver opengl3 res://scenes/dev/q_new_test/q_test.tscn
```

脚本会依次：用项目自带 `CharacterAnimation.bind()` 绑定新 Q，播放其原生动作并截图，
再把现役 Q 的部分旧动作重定向播放并测量。截图默认写入 Godot 用户目录的
`q_new_test_shots/`（`user://`），可通过命令行参数改到任意目录：

```bash
godot --path . res://scenes/dev/q_new_test/q_test.tscn -- --out=D:/tmp/qshots
```

资产校验（正常与失败路径、退出码语义）：

```bash
python tools/prepare_q_new.py --glb scenes/dev/q_new_test/q_new.glb \
  --variant original --output /tmp/q_manifest.json
python tools/prepare_q_new.py --glb scenes/dev/q_new_test/q_new.glb \
  --variant original --output /tmp/q_manifest.json --check   # 与已生成清单比对
python tools/prepare_q_new.py --glb 不存在.glb --output /tmp/x.json  # 退出码 2 并打印原因
```

## 骨骼与动画（已验证）

- 骨架 29 关节，映射版本 `q29-v1`：命名取现役 Q 60 骨中的核心子集
  （Root/Pelvis/Spine/Chest/Clavicle/UpperArm/Forearm/Hand/Neck/Head/Eye/Thigh/Shin/Foot/Toe），
  另加 Jaw 与单关节 Fingers_L/R。`CharacterAnimation.bind()` 解析 19/19 canonical 骨、0 缺失。
- 原生动作 9 个：Q_Idle_Breathing、Q_Walk、Q_Jog、Q_Sit_Idle、Q_Stand_Up、Q_Talk_Gesture、
  Q_Turn_Beat、Q_Blink、Q_Talk_Mouth。
- Blend Shape 4 个：Blink_L、Blink_R、Brow_Raise、Mouth_Open（眨眼/口型为表面场 morph，
  眼睛本身是贴图窄缝，效果细微但可用）。
- **尚未支持**：现役 Q 的 30 根手指骨在本骨架不存在，旧手势的精细手指轨道无法迁移
  （上肢部分可重定向）；现役 `Q_Face_Test` 的 13 个头部 morph 不可迁移。
- 旧动作中呼吸（Q_Idle_Breathing）、头部（Q_Head_Movement）、身体前倾（Q_Slight_Body_Lean）
  的骨骼在新骨架齐全，可直接复用；共享规范动作（idle/walk/jog/sit/get_up/talk 等）
  经 bind() 按 canonical 名解析，左右按 rest 位置自动镜像。

## 与表现主义渲染框架 PR #511 的兼容性

- 本工作**没有修改**渲染框架，也没有修改 PR #511 的任何文件；测试不依赖其未合并代码，
  以最新 `main` 为 base 独立运行。
- PR #511 的 `CharacterMaterialSystem` 按表面材质处理：只覆盖 ShaderMaterial，
  并按 `character_part` 参数或材质名关键词把表面分为皮肤/头发/虹膜/眼白/服装；
  **未配置的 StandardMaterial3D 会被跳过**（其代码中以"不是 ShaderMaterial"记录到 skipped）。
- 新 Q 是单 Surface 贴图 PBR 材质，无法被该系统逐区处理，也无法直接套用现役 Q 的
  `CharacterLook` 资源（现役为 16 个分区 surface）。
- 因此本次测试场景的渲染外观**不代表**正式游戏内的人物渲染效果通过。
- 后续集成需要独立的材质分区方案（例如在 Blender 侧按区域拆分材质，
  或为新 Q 制定整表 CharacterLook），该决策不在本次范围内；
  本 PR 不通过绕过 CharacterLook 或修改渲染系统核心接口来解决此问题。

## 为什么不直接替换现役 Q

骨骼/动画/Blend Shape 已验证，但材质分区与 Look 集成未完成、旧手指动作有损、
游戏内像素级验收与 wrapper 接线未做。当前仅作为**隔离验证资产**保留，
替换决策留待材质方案确定后单独进行。
