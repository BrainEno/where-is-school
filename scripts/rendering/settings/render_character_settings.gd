class_name RenderCharacterSettings
extends Resource
## 人物渲染配置：一份 Profile 里「人物怎么被画」的部分。
##
## 与 `RenderPostSettings` 的分工是硬的：**人物不会被屏幕空间处理**。原因是画面层级——
## UI、交互描边和已有的世界滤镜都在人物上方（`docs/ARCHITECTURE.md` §5j），一个全屏
## 调色会连 UI 一起染色。所以人物必须走材质层，由 `CharacterMaterialSystem` 把下面的
## 数值写进每个角色材质的**副本**。
##
## 每一项都对应 `assets/shaders/characters/character_material_extra.gdshaderinc` 里的
## 一个实现，而那段代码只有在材质使用
## `assets/shaders/characters/character_material_extra.gdshader`
## （它 `#define CHARACTER_RENDER_EXTRA` 后包含 `character_paint.gdshaderinc`）时才存在。
## 因此本资源**不会**改变任何使用原 `character_paint.gdshader` 的材质——那是默认状态。
##
## 默认值全部是恒等变换。

## 整个人物材质模块的开关。
@export var enabled: bool = false

# --- 皮肤 -----------------------------------------------------------------------

## 皮肤次表面近似的强度。**这不是物理 SSS**：它是在现有三阶色带内，把背光侧的
## 半调色向 `skin_scatter_tint` 偏移并把亮度提高一点（所谓的 wrap lighting 近似）。
@export_range(0.0, 1.0, 0.01) var skin_scatter: float = 0.0
## 次表面近似的颜色（通常取皮肤红色的暖化）。
## 默认色由 `CharacterMaterialPreset.skin_scatter_tint` 提供（只能写一次，见
## `tools/check_ui_palette.py`）；这里给白色，含义是「不染散射色」。
@export var skin_scatter_tint: Color = Color.WHITE
## 散射在阴影侧的渗透范围：越大，明暗交界带越往阴影里推。
@export_range(0.0, 1.0, 0.01) var scatter_wrap: float = 0.35
## 皮肤高光的强度（皮肤是哑光的，默认几乎没有）。它加在**已有的无高光着色器**上，
## 所以一旦大于 0 就是一个明确的、可回退的艺术决定。
@export_range(0.0, 0.2, 0.001) var skin_specular: float = 0.0

# --- 头发 -----------------------------------------------------------------------

## 各向异性高光的近似强度（基于半程向量带的替代方案，不是 Kajiya-Kay）。
@export_range(0.0, 1.0, 0.01) var hair_sheen: float = 0.0
## 各向异性方向在切线空间上的展开：越大越「宽」。
@export_range(0.02, 1.0, 0.01) var hair_anisotropy: float = 0.35
## 头发的轮廓光强度（边缘补光），用来把头发从背景与脸颊上分离出来。
@export_range(0.0, 1.0, 0.01) var hair_rim: float = 0.0
## 轮廓光的颜色由 `CharacterMaterialPreset.hair_rim_color` 提供；这里给白色。
@export var hair_rim_color: Color = Color.WHITE
## 发丝明暗层次：在现有颜料块上再叠一层沿发流方向的低频明暗。
@export_range(0.0, 1.0, 0.01) var hair_depth: float = 0.0

# --- 眼睛 -----------------------------------------------------------------------

## 角膜高光强度：一个小而锐的高光点，让眼睛「湿」。
@export_range(0.0, 2.0, 0.01) var eye_cornea: float = 0.0
## 虹膜暗角：虹膜外缘压暗，形成环形深度。
@export_range(0.0, 1.0, 0.01) var eye_iris_depth: float = 0.0
## 眼白湿润感（巩膜的边缘压暗 + 轻微反光）。
@export_range(0.0, 1.0, 0.01) var eye_wetness: float = 0.0

# --- 服装 -----------------------------------------------------------------------

## 织物高光（只给丝绸/皮鞋一类）：强度。
@export_range(0.0, 1.0, 0.01) var cloth_sheen: float = 0.0
## 织物高光的粗糙度（越大越散）。
@export_range(0.0, 1.0, 0.01) var cloth_roughness: float = 0.85
## 服装的轮廓分离：在肩线、领口给一点暗部，避免人物「一片平」。
@export_range(0.0, 1.0, 0.01) var cloth_contrast: float = 0.0

## 环境对人物的调色（与 `RenderPostSettings` 无关）：0 = 人物保持自己的颜色。
@export_range(0.0, 1.0, 0.01) var world_tint_strength: float = 0.0
@export var world_tint: Color = Color(1.0, 1.0, 1.0)


## 是否没有任何有效项。全 0 时系统根本不切换材质，人物与今天逐像素相同。
func has_any_effect() -> bool:
	if not enabled:
		return false
	return (
		not is_zero_approx(skin_scatter)
		or not is_zero_approx(skin_specular)
		or not is_zero_approx(hair_sheen)
		or not is_zero_approx(hair_rim)
		or not is_zero_approx(hair_depth)
		or not is_zero_approx(eye_cornea)
		or not is_zero_approx(eye_iris_depth)
		or not is_zero_approx(eye_wetness)
		or not is_zero_approx(cloth_sheen)
		or not is_zero_approx(cloth_contrast)
		or not is_zero_approx(world_tint_strength)
	)


func blend(a: RenderCharacterSettings, b: RenderCharacterSettings, weight: float) -> RenderCharacterSettings:
	var out := RenderCharacterSettings.new()
	var w := clampf(weight, 0.0, 1.0)
	out.enabled = b.enabled if w > 0.0 else a.enabled
	out.skin_scatter = lerpf(a.skin_scatter, b.skin_scatter, w)
	out.skin_scatter_tint = a.skin_scatter_tint.lerp(b.skin_scatter_tint, w)
	out.scatter_wrap = lerpf(a.scatter_wrap, b.scatter_wrap, w)
	out.skin_specular = lerpf(a.skin_specular, b.skin_specular, w)
	out.hair_sheen = lerpf(a.hair_sheen, b.hair_sheen, w)
	out.hair_anisotropy = lerpf(a.hair_anisotropy, b.hair_anisotropy, w)
	out.hair_rim = lerpf(a.hair_rim, b.hair_rim, w)
	out.hair_rim_color = a.hair_rim_color.lerp(b.hair_rim_color, w)
	out.hair_depth = lerpf(a.hair_depth, b.hair_depth, w)
	out.eye_cornea = lerpf(a.eye_cornea, b.eye_cornea, w)
	out.eye_iris_depth = lerpf(a.eye_iris_depth, b.eye_iris_depth, w)
	out.eye_wetness = lerpf(a.eye_wetness, b.eye_wetness, w)
	out.cloth_sheen = lerpf(a.cloth_sheen, b.cloth_sheen, w)
	out.cloth_roughness = lerpf(a.cloth_roughness, b.cloth_roughness, w)
	out.cloth_contrast = lerpf(a.cloth_contrast, b.cloth_contrast, w)
	out.world_tint_strength = lerpf(a.world_tint_strength, b.world_tint_strength, w)
	out.world_tint = a.world_tint.lerp(b.world_tint, w)
	return out
