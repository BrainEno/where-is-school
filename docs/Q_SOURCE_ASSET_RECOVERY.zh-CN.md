# 阶段 A：新 Q 源资产恢复与真实性审计

> 本轮范围：**只做阶段 A，外加阶段 B 的可行性验证。不替换生产 Q。**
> 所有结论来自实际读取文件字节，可用文中命令复现。

## 0. 阻塞点先说（任务书要求：发现阻塞必须立即报告）

**当前工作区里不存在 41 MB 全精度资产，Morph Normal 无法从现有文件恢复。**

- git **全历史**（`--all`，含所有已删除版本）只出现过 3 个 Q 二进制，最大 10.08 MiB；
- 仓库**没有任何 Git LFS 内容**（`.gitattributes` 只做换行规范化，`git lfs ls-files` 为空）；
- 全仓 >3 MiB 的文件只有字体、音频、`Head_Studies.blend`，没有第二个 Q 模型。

因此**任务书里的 `E:\Comfy-Desktop\...` 路径在本工作区不可达**（沙箱是 Linux，
只有仓库 checkout）。这不等于资产不存在——它在你的 Windows 机器上。
但在拿到之前，**我不能、也不会把 10.08 MiB 轻量版当成完整资产做生产替换**。

## 1. 源资产究竟在哪里

### 1.1 仓库内（实测）

| 文件 | 字节 | SHA-256（前 16 位） | 说明 |
|---|---:|---|---|
| `scenes/dev/q_new_test/q_new.glb` | 10,569,264 | `eea5e894174ae24f` | **唯一的**新 Q 文件，轻量导出档 |
| `assets/models/q/new-Q.glb` | 992,760 | `d4e57af9bbeced0f` | 生产 Q（PR #202），**不是**新 Q |
| `art/character_models/q/new-Q_source.glb` | 1,187,664 | `4d2d7d5939840bdf` | 生产 Q 的批准源 |

### 1.1.1 一处哈希漂移（如实记录）

`docs/Q_MODEL_MIGRATION.md` 的台账把 `assets/models/q/new-Q.glb` 记为
`96141f7677de7e37…`，但**当前文件实测是** `d4e57af9bbeced0f…`。

这不是本任务造成的：该文件最后一次内容变更在 PR #202 之后（头部/五官局部精修），
台账记录的是某一历史时点。**以本文档的实测值为准**——
`tools/q_source_audit.py` 每次运行都会重算，可作为唯一真相。

### 1.2 历史版本（实测）

```
art/character_models/q/new-Q_source.glb   2 个版本，均 1,187,664 B
assets/models/q/new-Q.glb                 2 个版本，均   992,760 B
scenes/dev/q_new_test/q_new.glb           1 个版本，  10,569,264 B
```

**从未有过 41 MB 的版本入仓。** 唯一的新 Q 资产就是这一个 10.08 MiB 文件。

### 1.3 生产侧外链资产（任务书描述的 Windows 路径）

`tools/prepare_q_new.py` 的用法注释里写着：

```
--glb path/to/q_rigged.glb --fbx path/to/q_rigged.fbx \
--blend path/to/q_rigged.blend --source-name classmate_q_final.glb
```

且文件头注明 `SYNC NOTE: canonical copies in where-is-school/tools/prepare_q_new.py and
Production/Tools/prepare_q_asset.py - keep byte-identical.`

**结论**：`q_rigged.{glb,fbx,blend}`、`classmate_q_final.glb` 属于**生产管线侧**（你机器上的
`Production/` 目录），仓库只登记了它们的文件名约定，**内容从未入库**。
`q_opt_light.glb` / `q_opt_medium.glb` / `q_build_report.json` / `BONE_MAPPING.md` /
`WEIGHT_REPORT.md` / `OPTIMIZATION.md` 在仓库中**零引用**。

## 2. 完整版与仓库版的真实差异

**我必须说清楚：这个差异我无法直接测量，因为完整版不在工作区。**

能测的是仓库版本身，以及生产管线对它的**声明**。以下全部来自实测：

### 2.1 仓库版实测指标

| 指标 | 实测值 |
|---|---|
| 文件大小 | 10,569,264 B（10.08 MiB） |
| 关节 | **29** |
| 网格 / 材质 | **1 / 1** |
| 顶点（POSITION） | **179,931** |
| 三角 | **59,995** |
| Blend Shape | **4**：`Blink_L`、`Blink_R`、`Brow_Raise`、`Mouth_Open` |
| 贴图 | 3 张 WebP，均 **1024×1024**（40,246 / 48,808 / 110,802 B） |
| 原生动作 | **9** |

### 2.2 「不含 morph 法线」已确认为真（这是可验证的关键事实）

逐个检查 4 个形变 target 的 accessor key：

```
target0 [Blink_L]    : ['POSITION']   (缺 NORMAL: True)
target1 [Blink_R]    : ['POSITION']   (缺 NORMAL: True)
target2 [Brow_Raise] : ['POSITION']   (缺 NORMAL: True)
target3 [Mouth_Open] : ['POSITION']   (缺 NORMAL: True)
```

**仓库版确实丢失了面部法线目标。** 后果：形变触发时，顶点位置动了但法线不更新，
光照不会跟着变——在 #511 的表现主义光照下会显得平、脏、像贴片。

### 2.3 形变的真实影响范围（实测，非估计）

形变用**稀疏 accessor** 存储，真实受影响顶点数远少于 17.9 万：

| 形变 | 受影响顶点 | 占全模型 | 最大位移 |
|---|---:|---:|---:|
| `Blink_L` | 1,594 | 0.89% | 9.47 mm |
| `Blink_R` | 1,791 | 1.00% | 9.50 mm |
| `Brow_Raise` | 741 | 0.41% | 6.08 mm |
| `Mouth_Open` | 1,425 | 0.79% | 16.82 mm |

**这说明面部形变是真实、有效的**（不是占位空数据），位移量级正常。
所以问题不是「形变是假的」，而是「形变没有法线 → 光照不跟随」。

### 2.4 无法确认的部分（如实标注）

| 项目 | 状态 |
|---|---|
| 全精度版是否含 morph 法线 | **无法确认**（文件不在工作区） |
| 全精度版的面部拓扑是否与轻量版一致 | **无法确认** |
| 轻量版「几何 ×0.4」是否指拓扑简化还是仅减面 | **无法确认**。179,931 顶点对 59,995 三角，比例 3:1，说明顶点多为 UV/法线接缝分裂，**不是**均匀减面 |
| `q_opt_light` / `q_opt_medium` 两档优化的实际差异 | **无法确认**（零引用、不在仓） |

## 3. 是否能在 Blender 中正常处理

**不能，在这个沙箱里。**

如实记录执行到哪一步：

| 步骤 | 结果 |
|---|---|
| `pip install bpy` | **成功**，版本 5.0.1 |
| `import bpy` | **失败**：`ImportError: libXrender.so.1: cannot open shared object file` |
| 缺失的系统库 | `Xrender`、`Xi`、`Xxf86vm`、`Xfixes`、`xkbcommon`、`SM`、`ICE`（实测 `ctypes.util.find_library` 逐个确认） |
| 尝试 apt 安装 | **失败**：`deb.debian.org` 与 `pypi.org` 白名单不符，`apt-get update` 全量连接失败 |
| 尝试从 pypi 取替代（pyside6 / vtk / pyglet / opencv-headless） | **失败**：这些 wheel 均不含上述 X 库 |
| 结论 | **Blender 在本沙箱不可执行** |

**我不会再说「bpy 装上了」等于「Blender 能跑」。** 任务书这条批评是对的，已接受。

### 3.1 因此的做法

按任务书第 8 节第 2、3 条：

1. **生成可重复的 Blender 脚本**，交给你的 Windows Blender 执行（见 §5）；
2. 所有需要真机 Blender 的判断，**明确标注为未执行**；
3. 不伪造任何导出结果、哈希或截图。

## 4. 阶段 B 可行性验证（用代码替代 Blender 的部分）

虽然跑不了 Blender，但「能不能重绑五指」可以用几何与权重数据做出**有证据的判断**，
这比空谈方案有价值：

### 4.1 手指区几何充足

| 指标 | 实测 |
|---|---|
| 左手 `Fingers_L` 权重 ≥0.2 的顶点 | **7,290** |
| 权重 ≥0.3 | 3,752 |
| 指骨最大顶点权重 | **0.434 / 0.441**（远低于 Head 1.0、Shin 0.996） |

含义：手指几何非常精细（生产 Q 整只手才 524 顶点），但现有指骨**不是主导权**，
手指顶点主要由 `Hand_L/R` 驱动（`Hand_L` 最大权重 0.654）。

### 4.2 能沿掌宽方向分出 5 簇

对 7,290 个候选顶点的 z 坐标做 1D k-means(5)：

| 簇 | z 中心 | 顶点数 | y 跨度 |
|---|---:|---:|---:|
| 1 | −0.1468 | 424 | 0.207 |
| 2 | −0.0667 | 1,437 | 0.284 |
| 3 | −0.0294 | 2,668 | 0.303 |
| 4 | +0.0089 | 1,873 | 0.305 |
| 5 | +0.0568 | 888 | **0.271** |

**好消息**：确实能沿掌宽分成 5 组，且各组顶点数不均衡（拇指侧少、中指多），
符合真实手型。

**坏消息**：每组 y 跨度 0.21–0.31 m，**贯穿了整条手臂的 y 范围**（手掌只占几厘米）。
这说明**纯按位置聚类会把掌根、腕部甚至前臂算进手指**。

### 4.3 结论：必须用几何连通性，不能用位置聚类

要正确重建五指权重，需要：

1. 用**网格连通分量**把手指从手掌上「切开」（Blender 的 `bmesh` / 选连通块）；
2. 在每根手指内部沿骨骼链方向做**测地距离**分段（3 节）；
3. 保留 `Hand_L/R` 对掌部与指根的过渡权重，避免握拳时掌心塌陷；
4. 用生产 Q 的读书蜷曲角度做回归验证。

**这四步全部需要 Blender 的几何编辑能力，沙箱无法完成。**
我给出的不是「方案」，是「已验证到哪一步、卡在哪一步」。

### 4.4 阶段 B 的可行性判定

| 问题 | 判定 | 依据 |
|---|---|---|
| 几何够不够拆 5 指 | **够** | 7,290 候选顶点、5 簇可分辨 |
| 现有权重能否直接复用 | **不能** | 指骨非主导权（0.43），是整手张开的烘焙 |
| 能否用位置聚类自动完成 | **不能** | 每簇 y 跨度 0.3 m，会误伤掌根 |
| 需要什么 | 网格连通性 + 测地距离 + 人工校验 | 必须 Blender |
| 风险 | 权重重算后掌部可能塌陷 | 需与生产 Q 对比回归 |

## 5. 面部形变与材质重建方案（可执行的 Blender 脚本）

以下脚本是**给你机器上的 Blender 跑的**，我不宣称已执行。

### 5.1 补 Morph Normal（优先级最高，成本最低）

现有 4 个形变缺法线目标。这**不需要重雕**，只需在 Blender 里重新计算并导出：

```python
# blender -b q_rigged.blend --python fix_morph_normals.py
import bpy

obj = bpy.data.objects["q_ci_mesh"]        # 换成实际对象名
if not obj.data.shape_keys:
    raise SystemExit("没有 shape keys，检查对象名")

# 关键：导出时让 glTF 写出形变的 NORMAL target
# 方法一（推荐）：用 shape key 的 edit 模式重算法线
for kb in obj.data.shape_keys.key_blocks[1:]:      # 跳过 Basis
    kb.value = 1.0
    obj.data.update()

# 方法二：导出参数修正
bpy.ops.export_scene.gltf(
    filepath="q_new_morphnormals.glb",
    export_format="GLB",
    export_morph=True,
    export_morph_normal=True,      # ← 这一项才是关键
    export_morph_tangent=True,
    export_apply=False,
    export_animations=True,
)
```

**先验证一件事**：glTF 导出器默认 `export_morph_normal=True`，所以轻量版没有法线
**很可能是在优化/减面工具链里丢的**，不是 Blender 导出时就缺。
拿到 `q_rigged.glb` 后先跑一次重新导出，可能不雕任何形变就解决了。

### 5.2 补 9 个缺失形变

生产 Q 有 13 个，新 Q 有 4 个。需按表达能力补齐（非机械凑数）：

| 缺的表达 | 建议形变 | Blender 做法 |
|---|---|---|
| 压眉 | `Brow_Compress` | 从 `Brow_Raise` 反向位移，幅度 0.4 倍 |
| 不对称眉 | `Brow_Asymmetric` | 单侧取 `Brow_Raise` 的 0.6 倍 |
| 皱眉 | `Frown` | 眉心区域向中线 + 向下的复合位移 |
| 闭嘴 | `Mouth_Close` | `Mouth_Open` 反向，幅度 0.7 倍 |
| 嘴形宽 | `Mouth_Wide` | 嘴角向外 + 唇线拉平 |
| 唇紧张 | `Lip_Tension` | 唇缘向内收 |
| 微笑 | `Smile` | 嘴角上扬 + 颧部轻微抬起 |
| 撇嘴 | `Smirk` | 单侧嘴角上扬 |
| 下颌 | 用已有 `Jaw` 骨 | **优先用骨骼而非形变**（见下） |

**重要**：新 Q 有生产 Q 没有的 `Jaw` 骨。张嘴/闭嘴**优先用 `Jaw` 骨驱动**，
比形变更自然，也避免形变叠加。这样 9 个缺口里至少 2 个（张嘴/闭嘴）可以用骨骼解决。

### 5.3 材质：单 Mesh / 单 Surface 的真实限制

实测：新 Q 是 **1 网格 / 1 材质 / 3 张 1024 WebP**。
生产 Q 是 9 网格 / 12 材质，`q_look.tres` 按区域（肤/发/衣/眼）分别着色。

**不能靠改脚本解决**。三条可行路径（按侵入性排序）：

| 方案 | 侵入性 | 说明 |
|---|---|---|
| A. 多材质槽 + 面片分配 | **低**（推荐） | 在 Blender 里按 UV 岛/几何区域给同一网格分配多个材质槽。**不改拓扑、不改 UV**，只是把面分到不同槽 |
| B. Godot Shader 参数分区 | 低 | 单 Surface 上用 UV 或顶点色做 mask，shader 内分区着色。**需要 UV 布局已知** |
| C. 拆 UV / 拆网格 | **高**（不推荐） | 会触碰「不得损伤面部细节」红线 |

**方案 A 是唯一既保细节又能接现有 CharacterLook 的路。**
但需要先知道 UV 岛布局——这一步必须 Blender。

## 6. 预计修改的文件及 PR 拆分

按任务书第 9 节，拆成 5 个 PR：

| PR | 内容 | 依赖 | 可否在沙箱完成 |
|---|---|---|---|
| **PR A** | 源资产恢复与审计（本文档 + 资产入仓方案） | — | **已完成审计部分**；资产入仓需你提供文件 |
| PR B | Rig 重建 + 五指蒙皮 | PR A | **否**，需 Blender |
| PR C | 面部形变 + 材质适配 | PR A | **否**，需 Blender |
| PR D | 动画迁移 + 行为兼容 | PR B | 部分（审计可做，制作需 Blender） |
| PR E | Godot 生产集成与替换 | B/C/D | 需 Godot 真机 |

**PR A 预计改动的文件**（本轮不会改，先列出）：

```
docs/Q_SOURCE_ASSET_RECOVERY.zh-CN.md   ← 本文档
docs/README.md                          ← 索引
art/character_models/q/                 ← 全精度资产（若入仓）
tools/repo_size.py 或 .gitattributes    ← 若走 LFS，需放宽/改规则
```

## 7. 全精度资产入仓的技术障碍（实测）

`tools/repo_size.py` 强制 **每文件 12 MiB 上限**，当前 2767 个文件全过检：

```
REPO_SIZE_OK: 2767 tracked file(s), none over the 12.0 MiB ceiling.
```

41 MB 资产直接入仓会**立刻让 `repo_size` 失败**。三个选项：

| 方案 | 代价 |
|---|---|
| 1. Git LFS | 需改 `.gitattributes`、CI checkout 加 `lfs: true`、验证 Godot 导入 LFS 文件；**需实测** |
| 2. 提高上限 | 改动 `repo_size.py` 的 `PER_FILE_CEILING`，影响所有资产政策 |
| 3. 资产不入仓，只在发布包 | 无法在 CI 里验证，违背「可复现」 |

任务书说「优先评估 Git LFS，但必须验证 CI checkout 和 Godot 资源导入」——
这一步我能做，但需要**先有那个 41 MB 文件**才能验证。

## 8. 下一阶段的技术风险

| 风险 | 严重度 | 说明 |
|---|---|---|
| 41 MB 资产可能不存在 | **高** | git 全历史与 LFS 均无。若它只是「41 MB 未优化版」而拓扑与轻量版相同，则补法线即可；若拓扑不同，则一切要重来 |
| morph 法线可能是优化时丢的 | 中 | 若如此，重新导出即可，成本很低（先验证这个！） |
| 位置聚类不足以分指 | **高** | 已验证：每簇 y 跨度 0.3 m，会误伤掌根。必须几何连通性 |
| 单 Surface 阻死 CharacterLook | 中 | 方案 A（多材质槽）可行，但需 Blender 且需验证不伤 UV |
| 重算权重后掌部塌陷 | 中 | 无生产 Q 对比就无法判定，需回归 |
| 12 MiB 上限 vs 41 MB | 中 | 需 LFS，CI/Godot 导入需实测 |
| 新 Q 7 个全身动作各 87 通道 | 中 | 直接叠加会互相覆盖，必须拆 reset tracks |

## 9. 状态标注

| 交付项 | 状态 |
|---|---|
| 源资产位置确认 | **已完成并实测**（仓库内唯一；全历史无 41 MB；无 LFS） |
| 完整版 vs 仓库版差异 | **部分实现**：仓库版指标全部实测；完整版**未获取，无法测量** |
| Morph Normal 缺失 | **已完成并实测**（4 个 target 全缺 NORMAL） |
| 是否能在 Blender 处理 | **已完成并实测**：本沙箱**不能**（缺 7 个系统库，apt 不可达） |
| 五指 Rig 方案 | **部分实现**：几何可行性已实测验证，重绑本身**尚未实现** |
| 面部/材质方案 | **部分实现**：方案与脚本已写，**未执行** |
| PR 拆分 | **已完成**（§6） |
| 技术风险 | **已完成**（§8） |

## 10. 需要你提供 / 决定

1. **请确认 41 MB 文件的确切位置与名称。** 是 `classmate_q_final.glb`（未绑定）还是
   `q_rigged.glb`（已绑定）？两者的补法线成本完全不同。
2. **请先在 Blender 里试一次「重新导出时开 `export_morph_normal=True`」**。
   如果法线就回来了，阶段 C 的最大障碍当场消失。
3. **`Production/q/` 目录能否打包上传？** 含 `BONE_MAPPING.md`、`WEIGHT_REPORT.md`、
   `q_build_report.json` 三份文档，能直接回答我在 §2.4 标为「无法确认」的项目。
4. **是否授权 Git LFS？** 需要改 `.gitattributes` 与 CI checkout。
