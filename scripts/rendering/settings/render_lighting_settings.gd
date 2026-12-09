class_name RenderLightingSettings
extends Resource
## 光照配置：一份 RenderingProfile 里「光怎么打」的部分。
##
## 只描述**相对当前场景**的调整量，不描述一个房间的绝对布光：场景自己有 Sun、吸顶灯、
## 补光（这是 `docs/ARCHITECTURE.md` §4 规定的场景所有权），本资源只回答「在它的基础上，
## 这个 Profile 要把关键光/补光/环境光各压到多少、要不要把被作者关掉的灯打开」。
##
## 默认值全部是**恒等变换**（缩放 1.0、开关 false）：一份不填任何字段的实例等价于「不改」。

## 整个光照模块的开关。false 时控制器不写任何灯光或环境光字段。
@export var enabled: bool = false

## 环境光能量倍率（1.0 = 保持场景原值）。
@export_range(0.0, 3.0, 0.01) var ambient_energy_scale: float = 1.0
## 环境光颜色的染色；与 `ambient_color_mix` 一起生效，mix 为 0 时颜色不变。
@export var ambient_color_tint: Color = Color(1.0, 1.0, 1.0)
@export_range(0.0, 1.0, 0.01) var ambient_color_mix: float = 0.0

## 关键光（场景里 `render_key` 组的灯，缺省时用第一盏平行光）的能量倍率。
@export_range(0.0, 3.0, 0.01) var key_energy_scale: float = 1.0
## 补光（`render_fill` 组）的能量倍率。
@export_range(0.0, 3.0, 0.01) var fill_energy_scale: float = 1.0
## 关键光的阴影不透明度倍率。1.0 = 保持；0 让投影消失；大于 1 让影子更实。
@export_range(0.0, 1.0, 0.01) var shadow_opacity: float = 1.0

## 是否点亮被作者 `visible = false` 的室内灯（教室的吸顶灯与补光，见审计报告 §1.3）。
## 默认关闭：这是对场景作者决定的显式覆盖，只能由 Profile 主动要求。
@export var light_hidden_lamps: bool = false
## 点亮时的能量；只在 `light_hidden_lamps` 为真时使用。
@export_range(0.0, 3.0, 0.01) var hidden_lamp_energy: float = 0.55
## 近处接触阴影的替代：给平行光一个略更近的阴影淡出终点，让物件的底部有暗部。
## 1.0 = 保持场景原值；小于 1 把 `directional_shadow_max_distance` 收紧。
@export_range(0.2, 1.5, 0.01) var shadow_distance_scale: float = 1.0


## 是否与恒等变换完全相同。控制器用它跳过空写入。
func is_identity() -> bool:
	if not enabled:
		return true
	return (
		is_equal_approx(ambient_energy_scale, 1.0)
		and is_equal_approx(ambient_color_mix, 0.0)
		and is_equal_approx(key_energy_scale, 1.0)
		and is_equal_approx(fill_energy_scale, 1.0)
		and is_equal_approx(shadow_opacity, 1.0)
		and not light_hidden_lamps
		and is_equal_approx(shadow_distance_scale, 1.0)
	)


## `a` 与 `b` 之间按 `weight`（0..1）插值出的一份新资源。目标值会先被夹到合法范围。
func blend(a: RenderLightingSettings, b: RenderLightingSettings, weight: float) -> RenderLightingSettings:
	var out := RenderLightingSettings.new()
	var w := clampf(weight, 0.0, 1.0)
	out.enabled = b.enabled if w > 0.0 else a.enabled
	out.ambient_energy_scale = lerpf(a.ambient_energy_scale, b.ambient_energy_scale, w)
	out.ambient_color_tint = a.ambient_color_tint.lerp(b.ambient_color_tint, w)
	out.ambient_color_mix = lerpf(a.ambient_color_mix, b.ambient_color_mix, w)
	out.key_energy_scale = lerpf(a.key_energy_scale, b.key_energy_scale, w)
	out.fill_energy_scale = lerpf(a.fill_energy_scale, b.fill_energy_scale, w)
	out.shadow_opacity = lerpf(a.shadow_opacity, b.shadow_opacity, w)
	# 布尔量在过渡过半时切换：灯光是离散开关，插值没有意义。
	out.light_hidden_lamps = b.light_hidden_lamps if w >= 0.5 else a.light_hidden_lamps
	out.hidden_lamp_energy = lerpf(a.hidden_lamp_energy, b.hidden_lamp_energy, w)
	out.shadow_distance_scale = lerpf(a.shadow_distance_scale, b.shadow_distance_scale, w)
	return out
