class_name RenderPostSettings
extends Resource
## 后处理配置：色调映射、辉光、环境遮蔽、景深，以及全屏合成层的基础调整。
##
## 这里分两类字段，混淆它们会直接导致「效果叠加两次」：
##
## - **引擎后处理**（`tonemap_*`、`glow_*`、`ssao_*`、`ssr_*`、`dof_*`）：写进
##   `Environment` / `CameraAttributes`，由 Godot 自己完成；仅在当前渲染方法支持时生效
##   （`RenderFrameworkSupport` 做能力探测，不支持的字段被忽略并记录原因）。
## - **合成层基础调整**（`exposure`、`lift/gamma/gain`、`saturation`、`contrast`）：
##   由 `artistic_composite.gdshader` 在自己的 pass 中完成，**不会**写进 `Environment`
##   的 `adjustment_*`，因此不会和引擎的色调调整重复。
##
## 默认值全部是恒等变换。

## 整个后处理模块的开关。
@export var enabled: bool = false

# --- 引擎后处理 -----------------------------------------------------------------

## 色调映射算子；`-1` 表示保持场景原值。取值与 `Environment.ToneMapper` 一致。
@export var tonemap_mode: int = -1
## 曝光倍率；`0` 表示保持场景原值，否则覆盖为给定值（不是倍率）。
@export_range(0.0, 4.0, 0.01) var tonemap_exposure: float = 0.0
## 色调映射白点（仅 AgX/Filmic 有意义）；`0` 表示保持。
@export_range(0.0, 16.0, 0.1) var tonemap_white: float = 0.0
## 采样的色调映射器数量，与 `tonemap_mode` 一起写入。
@export var tonemap_mode_enabled: bool = false

## 辉光（Bloom）。默认关闭；开启时写整组 `glow_*`，避免只开一半造成的奇异光晕。
@export var glow_enabled: bool = false
@export_range(0.0, 2.0, 0.01) var glow_intensity: float = 0.7
@export_range(0.0, 1.0, 0.01) var glow_bloom: float = 0.05
@export_range(0.0, 2.0, 0.01) var glow_hdr_threshold: float = 0.9
@export_range(0.0, 1.0, 0.01) var glow_blend_mode: float = 0.05
## 辉光的降采样数：档位越高越柔和，也越贵。
@export_range(3, 7, 1) var glow_levels: int = 4

## 环境遮蔽（SSAO）：仅 Forward+。用 `ssao_*` 一组，而不是只开一个开关。
@export var ssao_enabled: bool = false
@export_range(0.0, 8.0, 0.01) var ssao_radius: float = 1.2
@export_range(0.0, 4.0, 0.01) var ssao_intensity: float = 1.6
@export_range(0.0, 1.0, 0.01) var ssao_power: float = 1.4

## 间接光遮蔽（SSIL）：仅 Forward+，很贵。
@export var ssil_enabled: bool = false

## 屏幕空间反射（SSR）：仅 Forward+。
@export var ssr_enabled: bool = false

## 景深（CameraAttributesPractical）：仅 Forward+。
@export var dof_enabled: bool = false
@export_range(0.1, 40.0, 0.1) var dof_far_distance: float = 8.0
@export_range(0.0, 2.0, 0.01) var dof_far_transition: float = 1.2

# --- 合成层基础调整（由 artistic_composite.gdshader 完成） -----------------------

## 曝光倍率（线性空间，乘在采样颜色上）。1.0 = 不变。
@export_range(0.1, 4.0, 0.01) var exposure: float = 1.0
## 提升（阴影端偏移）。
@export var lift: Color = Color(0.0, 0.0, 0.0)
## 伽马（中间调）。
@export var gamma: Color = Color(1.0, 1.0, 1.0)
## 增益（高光端）。
@export var gain: Color = Color(1.0, 1.0, 1.0)
## 饱和度。1.0 = 不变；小于 1 去色，大于 1 加色。
@export_range(0.0, 2.0, 0.01) var saturation: float = 1.0
## 对比度（在 0.18 中灰两侧展开）。
@export_range(0.5, 2.0, 0.01) var contrast: float = 1.0
## 色温（-1 冷 → +1 暖），以类黑体位移实现。
@export_range(-1.0, 1.0, 0.01) var temperature: float = 0.0
## 分离色调：阴影染 `shadow_tint`，高光染 `highlight_tint`，强度由 `split_balance`/
## `split_strength` 控制。
@export var shadow_tint: Color = Color(0.0, 0.0, 0.0)
@export var highlight_tint: Color = Color(0.0, 0.0, 0.0)
@export_range(0.0, 1.0, 0.01) var split_strength: float = 0.0
@export_range(0.0, 1.0, 0.01) var split_balance: float = 0.5


## 是否与恒等变换完全相同（控制器用它决定是否隐藏合成层）。
func is_identity() -> bool:
	if not enabled:
		return true
	return (
		not tonemap_mode_enabled
		and is_zero_approx(tonemap_exposure)
		and is_zero_approx(tonemap_white)
		and not glow_enabled
		and not ssao_enabled
		and not ssil_enabled
		and not ssr_enabled
		and not dof_enabled
		and is_equal_approx(exposure, 1.0)
		and lift.is_equal_approx(Color.BLACK)
		and gamma.is_equal_approx(Color.WHITE)
		and gain.is_equal_approx(Color.WHITE)
		and is_equal_approx(saturation, 1.0)
		and is_equal_approx(contrast, 1.0)
		and is_zero_approx(temperature)
		and is_zero_approx(split_strength)
	)


func blend(a: RenderPostSettings, b: RenderPostSettings, weight: float) -> RenderPostSettings:
	var out := RenderPostSettings.new()
	var w := clampf(weight, 0.0, 1.0)
	out.enabled = b.enabled if w > 0.0 else a.enabled
	# 离散的枚举与开关：过半切换，避免「两种色调映射各混一半」这种没有视觉含义的中间态。
	out.tonemap_mode_enabled = b.tonemap_mode_enabled if w > 0.0 else a.tonemap_mode_enabled
	out.tonemap_mode = b.tonemap_mode if w >= 0.5 else a.tonemap_mode
	# `tonemap_exposure` 的 0 表示「保持场景原值」（见字段注释），不是一个亮度值。
	# 直接 lerp 会造出一个介于 0 和真实值之间的假曝光：控制器随后把它读成「未设置」，
	# 画面从场景原值跳到基线再跳回来——过渡的第一帧就是一整段亮度断崖。
	# 所以一侧未设置时，用另一侧的值作为插值端点（等价于「从当前画面已有的曝光出发」）。
	var exposure_a := a.tonemap_exposure
	var exposure_b := b.tonemap_exposure
	if is_zero_approx(exposure_a):
		exposure_a = exposure_b
	if is_zero_approx(exposure_b):
		exposure_b = exposure_a
	out.tonemap_exposure = lerpf(exposure_a, exposure_b, w)
	out.tonemap_white = lerpf(a.tonemap_white, b.tonemap_white, w)
	out.glow_enabled = b.glow_enabled if w >= 0.5 else a.glow_enabled
	out.glow_intensity = lerpf(a.glow_intensity, b.glow_intensity, w)
	out.glow_bloom = lerpf(a.glow_bloom, b.glow_bloom, w)
	out.glow_hdr_threshold = lerpf(a.glow_hdr_threshold, b.glow_hdr_threshold, w)
	out.glow_blend_mode = lerpf(a.glow_blend_mode, b.glow_blend_mode, w)
	out.glow_levels = b.glow_levels if w >= 0.5 else a.glow_levels
	out.ssao_enabled = b.ssao_enabled if w >= 0.5 else a.ssao_enabled
	out.ssao_radius = lerpf(a.ssao_radius, b.ssao_radius, w)
	out.ssao_intensity = lerpf(a.ssao_intensity, b.ssao_intensity, w)
	out.ssao_power = lerpf(a.ssao_power, b.ssao_power, w)
	out.ssil_enabled = b.ssil_enabled if w >= 0.5 else a.ssil_enabled
	out.ssr_enabled = b.ssr_enabled if w >= 0.5 else a.ssr_enabled
	out.dof_enabled = b.dof_enabled if w >= 0.5 else a.dof_enabled
	out.dof_far_distance = lerpf(a.dof_far_distance, b.dof_far_distance, w)
	out.dof_far_transition = lerpf(a.dof_far_transition, b.dof_far_transition, w)
	# 合成层参数可以连续插值：这是艺术化过渡的主体。
	out.exposure = lerpf(a.exposure, b.exposure, w)
	out.lift = a.lift.lerp(b.lift, w)
	out.gamma = a.gamma.lerp(b.gamma, w)
	out.gain = a.gain.lerp(b.gain, w)
	out.saturation = lerpf(a.saturation, b.saturation, w)
	out.contrast = lerpf(a.contrast, b.contrast, w)
	out.temperature = lerpf(a.temperature, b.temperature, w)
	out.shadow_tint = a.shadow_tint.lerp(b.shadow_tint, w)
	out.highlight_tint = a.highlight_tint.lerp(b.highlight_tint, w)
	out.split_strength = lerpf(a.split_strength, b.split_strength, w)
	out.split_balance = lerpf(a.split_balance, b.split_balance, w)
	return out
