shader_type spatial;
// 人物材质变体：与 `character_paint.gdshader` 完全相同的着色器，外加
// `character_material_extra.gdshaderinc` 里的皮肤/头发/眼睛/服装附加层。
//
// 它存在的唯一理由是让「框架的人物模块」有一个**独立、可回退**的目标：
// `CharacterMaterialSystem` 只把材质换成这个变体，从不修改 look 资源本身，
// 也不动几何、骨骼、UV。没有框架时，角色穿的仍是 `character_paint.gdshader`，
// 画面与今天逐像素相同。
//
// 定义 `CHARACTER_RENDER_EXTRA` 是唯一的开关：`character_paint.gdshaderinc` 里的
// 两处 `#ifdef` 钩子只有在它存在时才编译附加层。
#define CHARACTER_RENDER_EXTRA

#include "res://assets/shaders/characters/character_paint.gdshaderinc"
