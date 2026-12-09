shader_type canvas_item;
// 艺术化合成层 —— Performance 档变体。
//
// 同一份实现（artistic_composite.gdshaderinc），更少的宏：
//
// - 保留：调色、墨色、颗粒、暗角。这四项决定「这是同一幅画」，是风格识别度所在。
// - 去掉：色差（3 次额外采样）、屏幕边缘（8 次邻域采样）、套色抖动（2 次额外采样）。
// - 流动扰动只保留极低成本的路径？不：流动是本层唯一的坐标偏移，去掉后
//   `dreamlike_reality` 在低端机上就不再是梦境。因此流动保留，但 `RenderingQualityTier`
//   会把它的强度压到与帧预算相称的水平（见 `allow_expensive_composite`）。
//
// 这与「不支持的渲染方法上静默降级」是两件事：这里是**主动的预算决定**，并且
// `RenderingManager` 会在调试报告里列出被降级的模块。

#define ARTISTIC_GRADE
#define ARTISTIC_FLOW
#define ARTISTIC_GRAIN
#define ARTISTIC_VIGNETTE

render_mode unshaded, blend_disabled;

#include "res://assets/shaders/rendering/artistic_composite.gdshaderinc"
