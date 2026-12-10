# Q 腿部站姿：修复前 / 修复后

`legs_before_after.png` 由 `tools/q_leg_posture_preview.py` 生成：

```bash
python3 -m venv /tmp/v && /tmp/v/bin/pip install pillow
/tmp/v/bin/python tools/q_leg_posture_preview.py --out docs/evidence/q_leg_posture/legs_before_after.png
```

## 这张图是什么

三栏是同一套腿骨、同一份蒙皮，只换 `posture` 里 thigh 的侧向角度：

| 栏 | posture thigh Z | 两踝间距 |
|---|---|---|
| before | `L=+2.5` / `R=-2.5`（修复前） | 0.4140 m |
| after | `0` / `0`（修复后） | 0.3400 m |
| neutral | `0` / `0` | 0.3400 m |

红线是髋 → 膝 → 踝的骨链。左栏两条红线明显向外张开，中栏竖直平行。

## 它不是什么

**不是 Godot 渲染。** 沙箱里没有 Godot 引擎（`pip install bpy` 能装但 `import bpy` 因缺
`libXrender.so.1` 失败，apt 源也不可达）。这张图是用与 `CharacterAnimation.bind()` 相同的
矩阵运算复算的：`rest · F · offset · F⁻¹`（F 由 `semantic_frame()` 的语义轴构造）+ 线性混合
蒙皮，逐顶点算出世界坐标后在正视图里画点。

顶点筛选只保留「腿骨权重 ≥ 0.25 且 y ≤ 0.98 且 |x| ≥ 0.06」的顶点，所以画面里是两条腿，
不含躯干和手。

真实引擎截图需要 CI capture 工作流或 Owner 本机。这张图是数值层面的证据，不能代替
美术签收。
