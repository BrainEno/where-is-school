# 渲染证据帧（第二阶段）

这里的图**不是**手工截的，也不是从设计稿导出的：它们来自 CI 上真跑的 Godot 画面。

## `frames/` —— 15 张完整、可解码的帧

取自 Rendering showcase capture（head `4e6170f`，run 48304793511）。
每张是 640×360 的缩略图（全尺寸 PNG/JPG 在 artifact 里）。

| 文件 | 组 | 内容 |
|---|---|---|
| `b_original_thumb.jpg` | classroom | **框架关闭**——对照的「原始」那一半 |
| `b_dreamlike_thumb.jpg` | classroom | `dreamlike_reality` |
| `b_quality_high_thumb.jpg` | classroom | `dreamlike_reality` + high 档 |
| `c_dreamlike_thumb.jpg` | corridor | `dreamlike_reality` |
| `d_unstable_thumb.jpg` | memory | `unstable_memory` |
| `d_distorted_thumb.jpg` | memory | `distorted_reality` |
| `a_framework_face_thumb.jpg` / `a_framework_eyes_thumb.jpg` | cast | 主角面部 / 眼睛 |
| `e_key_spot_thumb.jpg` / `e_shadows_performance_thumb.jpg` | lighting | 主光 + 聚光 / performance 档阴影预算 |
| `f_editor_profiles_thumb.jpg` / `f_editor_capabilities_thumb.jpg` | editor | 编辑器面板两页 |
| `g_game_original_thumb.jpg` / `g_game_unstable_thumb.jpg` / `g_game_transition_thumb.jpg` | game | 真实游戏画面 |

`same_camera_original_vs_framework.jpg` 是前两行的并排对照图（同机位）。

## 这些帧能证明什么

- 框架**真的接入了游戏运行时**：`g_game_*` 三张来自 `main.tscn` 的实机画面，
  `b_original` 与 `b_dreamlike` 是同一台相机、同一次运行里的前后两张。
- 五个 Profile 里能取到 4 个（`normal` 缺，见下）。
- 主角面部、眼睛在 `a_framework_*` 里正常：五官、发型、比例没有被合成层破坏。
- performance 档的阴影预算在 `e_shadows_performance` 里可见。

## 这些帧**不能**证明什么

- **不是全尺寸原图**。640×360、质量 0.6。判断「有没有廉价滤镜感/过度锐化」
  需要全尺寸帧；artifact 里有，但需要登录下载。
- **不是五个 Profile 的完整对照**。缺 `b_normal`（`normal_reality`）与 `b_unstable`
  的教室同机位帧；`c_pressure`、`d_pressure`、`b_pressure` 本轮被 annotation 上限截断。
- **不是艺术批准**。哪一张好看、风格是否成立，由 Owner 判断，我不代替。
- **没有性能数字**。见 PR 正文 §7 第 2 条：本沙箱无 GPU、无引擎，一项都没测。

## 为什么是缩略图

GitHub 每个 check run 只保留 **30 条** annotation，而一张 1280×720 的 JPG 需要
20–30 片 base64。全尺寸帧无论怎么切都会在注释里被截断成**无法解码的文件**——
上一版就是这样，看起来像渲染坏了。

截图脚本现在为每帧多写一张 640 宽的 `_thumb.jpg`（8–12 片），发布步骤在缩略图
超过 18 片时**直接判失败并说明原因**，而不是发一张打不开的图。
