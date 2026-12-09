# 渲染证据帧（第二阶段）

这里的图**不是**手工截的，也不是从设计稿导出的：它们是从 CI 上真跑的 Godot 画面里取回来的。

## 来源

| 文件 | 场景 | Profile / 档位 | 渲染器 | 取自 |
|---|---|---|---|---|
| `classroom_b_dreamlike.jpg` | `scenes/locations/classroom/classroom.tscn` | `dreamlike_reality` | `opengl3` | Rendering showcase capture |
| `memory_d_distorted.jpg` | 记忆场（三人并排） | `distorted_reality` | `forward_plus` | Rendering showcase capture |
| `lighting_e_shadows_performance.jpg` | 三人并排 + 阴影预算 | `performance` 档 | `forward_plus` | Rendering showcase capture |
| `rendering_evidence_three_frames.jpg` | 上面三张拼图（带标注） | — | — | 本地拼接 |

工作流 `.github/workflows/rendering-showcase-capture.yml`，截图脚本
`tests/capture_rendering_showcase.gd`。

## 必须说清楚的两件事

**一、这三张是从「注释里的 base64」重建的，不是原始 JPG 文件。**
那轮 CI（`0a4fa72`）的 artifact 存在 Azure Blob，本沙箱不可达
（`productionresultssa0.blob.core.windows.net` 不在允许的主机里），
但工作流把帧以 base64 分片写进 `::notice`，所以能从注释里拼回来。
拼回来的字节与 CI 上那张**一致**（同一段 base64），但它们没有经过
`docs/screenshots/MANIFEST.json` 的登记流程，因此没有被当作游戏的
「current 证据帧」，而是放在这里作为框架的渲染证据。

**二、那轮工作流每步只发布 40 片 base64，一张 1280×720 的 JPG 约需 20 片。**
因此每组只有前两张能完整取回，其余被截断、无法解码。工作流已改为发布
240 片（`ci(rendering): publish whole frames`），下一次运行后每组的全部
帧都可以取回。

## 还缺什么

- **同机位的「原始 vs 框架」成对图**：需要 `b_original`（框架关闭）与
  `b_dreamlike` 在同一个机位、同一次运行里各一张。目前手上只有
  `b_dreamlike`；`b_original` 在那轮被截断了。工作流修好之后补齐。
- **五个 Profile 的完整对照**：教室组声明了 `b_original`、`b_normal`、
  `b_unstable`、`b_distorted`、`b_pressure`、`b_dreamlike` 六帧，本轮只有
  `b_dreamlike` 可解码。
- **性能数字**：没有测量，见 PR 正文 §7。本沙箱无 GPU、无引擎，不能编造。
