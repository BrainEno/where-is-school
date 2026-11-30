# 序章可探索：四帧 CI 取证

本目录的四张 PNG 全部由 `Exploration evidence capture` 工作流（`.github/workflows/exploration-capture.yml`）在 CI 上以 `tests/capture_exploration_evidence.gd` 驱动真实 `main.tscn` 生成，按原字节提交，未重编码、未裁剪、未绘制。它们是“序章可探索重构”（Goal A–E）的验收帧；工作流校验脚本打印的 `PASS:`、四张 PNG 的存在与下表 SHA-256 一致后才允许提交，本地 headless 不产生任何帧。

## 1. 帧与含义

| 文件 | 阶段 | 画面证明 |
|---|---|---|
| [01_explorable.png](01_explorable.png) | `explorable` | 教室中主角可自由走动，状态机 `IDLE`，HUD 提示为 `[E] Search the schoolbag`（背包检查点仍在），控制权在玩家手里。 |
| [02_new_interaction.png](02_new_interaction.png) | `interaction` | 面向课桌文具（本任务新增的交互点之一）站立，facing 评分选中 `stationery`，HUD 提示 `[E] Look at the stationery`，状态 `IDLE`、N 仍在教室外。 |
| [03_post_q_wait.png](03_post_q_wait.png) | `waiting` | Q 的对话与想象课之后的等待阶段：状态机 `WAITING`、铃未响（`bell_run` 未写）、N 不可见（距讲台 8.76 m）、玩家仍持有控制权，时钟从该位置可被 targeting，提示 `[E] Look up at the clock`。 |
| [04_n_entered.png](04_n_entered.png) | `entered` | N 入场后：状态 `DONE`（`class_dismissed` 已写）、N 可见且正好站在 `NEntryPath` 终点（0.00 m）、控制权交还，课已上完。 |

## 2. 环境与边界

- Godot `4.7.2.stable.custom_build`（`.godot-version` 4.7.2，由 CI 的 `setup-godot` 步骤准备），Linux x86_64。
- 真实窗口与渲染：`xvfb-run`（Xvfb 1600×900×24）+ 默认渲染驱动，`--resolution 1600x900`；dummy renderer 的 headless 帧被脚本本身拒绝，不作为证据。
- 驱动方式与 `tests/n_entry_test.gd` 相同：真实主场景、`_beat_bell` / `_beat_substitute`、直接写入本应游玩获得的旗帜；每张帧在拍摄前都由脚本断言（状态、可见性、控制权、提示文本）。
- 这四帧不是完整 playthrough，也没有所有者人工验收；playthrough 证据见 `docs/screenshots/PLAYTHROUGH.md` 所指的工作流。
- 帧字节以最近一次 `Exploration evidence capture` 提交的版本为准（工作流每次通过都会打印 SHA-256）；目录里已有帧时，后续运行只上传 artifact，不覆盖已提交的字节。
- 重跑方式：触发 `Exploration evidence capture`（PR 上改 `tests/`、`scenes/`、`scripts/`、`data/` 等路径即会运行，或手动 `workflow_dispatch`）。通过后工作流把帧提交到本目录并打印 SHA-256；重新生成会替换字节，属于新一次运行的证据，不是手工修补。

## 3. SHA-256（本次提交）

```
e9f5ad1650545e904539cb0ba82e76e975be98f67015d5e60a26a2198b6ac0f2  01_explorable.png
6a6e1d5323dfff5b9e05b4837cf989fc87bb7bbc659e6741af4d826537d31845  02_new_interaction.png
b9b36dde87e09096c2b4a4224d8ce9183c400842347ae97d0c52bc193cd6f0ae  03_post_q_wait.png
0ce67ba27041ee85807d8d6ef52c0e1b59131f89e77d2c28ab5b173eb37a15c4  04_n_entered.png
```
