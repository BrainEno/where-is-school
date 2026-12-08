shader_type canvas_item;
// 艺术化合成层 —— 全模块变体。
//
// 这是 Where Is School 的「画面统一层」：它在 3D 画面之上、在所有已有的世界滤镜与 UI
// 之下（CanvasLayer -4）做一次调色/墨色/扰动/颗粒/暗角。它是**一个** pass，不是一叠
// 各自读屏的滤镜；每个模块由下面的宏打开，`artistic_composite_lite.gdshader` 用更少的宏
// 编译同一份实现。
//
// 为什么是 canvas_item 而不是 CompositorEffect：CompositorEffect 只在 Forward+ 存在，
// 而本项目的三个出货渲染方法是 forward_plus / mobile / gl_compatibility
// （project.godot）。`hint_screen_texture` 在三条路径都由 canvas item 提供，
// assets/shaders/injury/concussion_collage.gdshader 已经在三者上取过截图证据
// （.github/workflows/concussion-view-capture.yml）。
//
// 为什么不用 `blend_mix`：本层是「替换画面」而不是「叠加颜色」，混合会把它下面的滤镜
// 二次混进来。因此 `blend_disabled`，并显式写出不透明 alpha。

#define ARTISTIC_GRADE
#define ARTISTIC_FLOW
#define ARTISTIC_CHROMA
#define ARTISTIC_EDGE
#define ARTISTIC_GRAIN
#define ARTISTIC_VIGNETTE
#define ARTISTIC_MISREGISTER

render_mode unshaded, blend_disabled;

#include "res://assets/shaders/rendering/artistic_composite.gdshaderinc"
