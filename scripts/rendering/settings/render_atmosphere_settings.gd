class_name RenderAtmosphereSettings
extends Resource
## 大气配置：雾、体积雾与空气透视。
##
## 场景自己已经有雾（走廊的深度雾 + 高度雾，室外场景的密度雾，见审计报告 §1.2）。
## 本资源以「倍率 + 可选覆盖」的方式叠在上面，让同一场雾能按叙事强度调浓淡，
## 而不是把每个房间的雾重新写一遍。
##
## 默认值全部是恒等变换。

## 整个大气模块的开关。
@export var enabled: bool = false

## 雾的整体开关。false 且 `force_fog_off` 为真时把场景的雾关掉；否则保持场景原值。
@export var fog_enabled: bool = false
@export var force_fog_off: bool = false
## 雾密度倍率（1.0 = 场景原值）。
@export_range(0.0, 4.0, 0.01) var density_scale: float = 1.0
## 雾色染色与混合量；mix 为 0 时保持场景雾色。
@export var fog_color: Color = Color(1.0, 1.0, 1.0)
@export_range(0.0, 1.0, 0.01) var fog_color_mix: float = 0.0
## 高度雾的竖直分布倍率。1.0 = 场景原值；大于 1 让雾更贴地。
@export_range(0.0, 8.0, 0.01) var height_density_scale: float = 1.0
## 空气透视：远处的雾染上天空的颜色。0 = 关闭，1 = 完全。
@export_range(0.0, 1.0, 0.01) var aerial_perspective: float = 0.0

## 体积雾（仅 Forward+ 生效，见 `RenderFrameworkSupport`）。
@export var volumetric_fog_enabled: bool = false
@export_range(0.0, 1.0, 0.01) var volumetric_density: float = 0.02
@export var volumetric_albedo: Color = Color(0.85, 0.88, 0.95)
@export var volumetric_emission: Color = Color(0.0, 0.0, 0.0)
## 体积雾的散射各向异性：正值让光在雾里更「前向散射」，逆光的光柱更明显。
@export_range(-1.0, 1.0, 0.01) var volumetric_anisotropy: float = 0.3
## 体积雾的最大长度（米）。走廊这类长空间要大于房间。
@export_range(1.0, 200.0, 0.5) var volumetric_length: float = 48.0


func is_identity() -> bool:
	if not enabled:
		return true
	return (
		not fog_enabled
		and not force_fog_off
		and is_equal_approx(density_scale, 1.0)
		and is_equal_approx(fog_color_mix, 0.0)
		and is_equal_approx(height_density_scale, 1.0)
		and is_zero_approx(aerial_perspective)
		and not volumetric_fog_enabled
	)


func blend(a: RenderAtmosphereSettings, b: RenderAtmosphereSettings, weight: float) -> RenderAtmosphereSettings:
	var out := RenderAtmosphereSettings.new()
	var w := clampf(weight, 0.0, 1.0)
	out.enabled = b.enabled if w > 0.0 else a.enabled
	out.fog_enabled = b.fog_enabled if w > 0.0 else a.fog_enabled
	out.force_fog_off = b.force_fog_off if w >= 0.5 else a.force_fog_off
	out.density_scale = lerpf(a.density_scale, b.density_scale, w)
	out.fog_color = a.fog_color.lerp(b.fog_color, w)
	out.fog_color_mix = lerpf(a.fog_color_mix, b.fog_color_mix, w)
	out.height_density_scale = lerpf(a.height_density_scale, b.height_density_scale, w)
	out.aerial_perspective = lerpf(a.aerial_perspective, b.aerial_perspective, w)
	# 体积雾是真的「效果」，过渡过半才开：中途开一半的雾比没有更难解释。
	out.volumetric_fog_enabled = b.volumetric_fog_enabled if w >= 0.5 else a.volumetric_fog_enabled
	out.volumetric_density = lerpf(a.volumetric_density, b.volumetric_density, w)
	out.volumetric_albedo = a.volumetric_albedo.lerp(b.volumetric_albedo, w)
	out.volumetric_emission = a.volumetric_emission.lerp(b.volumetric_emission, w)
	out.volumetric_anisotropy = lerpf(a.volumetric_anisotropy, b.volumetric_anisotropy, w)
	out.volumetric_length = lerpf(a.volumetric_length, b.volumetric_length, w)
	return out
