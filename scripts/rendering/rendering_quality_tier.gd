class_name RenderingQualityTier
extends Resource
## 一个画质档位：把「能用多少预算」从「画面长什么样」里拆出来。
##
## Profile 决定风格（记忆的紫色、梦境的流动感），QualityTier 决定这份风格花多少成本
## 兑现（阴影分辨率、辉光层数、是否允许 SSAO/体积雾/景深、全屏合成的采样精度）。
## 同一个 Profile 在三个档位下应当**看起来是同一幅画**，只是细节多少不同；如果在大屏上
## 关掉某项效果会让风格消失（例如把 `dreamlike_reality` 的流动也关掉），那是 Profile 的
## 问题，不是档位的问题——档位只削减「更贵但不改变识别度」的部分。
##
## 档位只**削减**不**增加**：Profile 没有要求的效果，档位不会凭空打开。

@export var tier_id: StringName = &""
@export var display_name: String = ""
@export_multiline var summary: String = ""

## 3D 渲染缩放（`Viewport.scaling_3d_scale` 等价物，1.0 = 原生分辨率）。
@export_range(0.5, 1.0, 0.01) var render_scale: float = 1.0

## 平行光阴影图集尺寸（`RenderingServer.directional_shadow_atlas_set_size` 的边长）。
@export_range(512, 8192, 512) var directional_shadow_atlas: int = 4096
## 允许的最大投影点光数量（0 = 不限制）。超过的部分只被关掉阴影，不关灯。
@export var max_shadowed_local_lights: int = 8
## 是否允许 Profile 的辉光。false 时 `glow_enabled` 被强制关闭。
@export var allow_glow: bool = true
## 允许的最大辉光层数。
@export_range(0, 7, 1) var max_glow_levels: int = 5
## 是否允许 SSAO（仅 Forward+）。
@export var allow_ssao: bool = true
## 是否允许体积雾（仅 Forward+）。
@export var allow_volumetric_fog: bool = true
## 是否允许景深（仅 Forward+）。
@export var allow_dof: bool = true
## 是否允许 SSR / SSIL（仅 Forward+）。
@export var allow_screen_space_gi: bool = true
## 合成层是否允许「较贵」的模块：色差、屏幕边缘、抖动。关掉后它们被压到 0。
@export var allow_expensive_composite: bool = true
## 合成层的颗粒尺度上限：性能档用更粗的颗粒，让噪声在低采样下也不闪。
@export_range(120.0, 2000.0, 1.0) var grain_scale_cap: float = 2000.0


## 把这份档位应用到 `profile` 的一份副本，返回**实际可以兑现**的 Profile。
## 返回值与输入不共享任何子资源。`notes` 会逐条记下被削减的项，供调试工具与测试读。
func apply_to(profile: RenderingProfile, notes: Array[String]) -> RenderingProfile:
	if profile == null:
		return null
	var out := profile.duplicate_profile()
	if out.post != null and out.post.enabled:
		if out.post.glow_enabled and not allow_glow:
			out.post.glow_enabled = false
			notes.append("辉光被 %s 档关闭（allow_glow）" % String(tier_id))
		elif out.post.glow_enabled:
			var capped := mini(out.post.glow_levels, max_glow_levels)
			if capped != out.post.glow_levels:
				notes.append("辉光层数 %d → %d（%s 档上限）" % [out.post.glow_levels, capped, String(tier_id)])
				out.post.glow_levels = capped
		if out.post.ssao_enabled and not allow_ssao:
			out.post.ssao_enabled = false
			notes.append("SSAO 被 %s 档关闭（allow_ssao）" % String(tier_id))
		if out.post.dof_enabled and not allow_dof:
			out.post.dof_enabled = false
			notes.append("景深被 %s 档关闭（allow_dof）" % String(tier_id))
		if out.post.ssr_enabled and not allow_screen_space_gi:
			out.post.ssr_enabled = false
			notes.append("SSR 被 %s 档关闭（allow_screen_space_gi）" % String(tier_id))
		if out.post.ssil_enabled and not allow_screen_space_gi:
			out.post.ssil_enabled = false
			notes.append("SSIL 被 %s 档关闭（allow_screen_space_gi）" % String(tier_id))
	if out.atmosphere != null and out.atmosphere.enabled:
		if out.atmosphere.volumetric_fog_enabled and not allow_volumetric_fog:
			out.atmosphere.volumetric_fog_enabled = false
			notes.append("体积雾被 %s 档关闭（allow_volumetric_fog）" % String(tier_id))
	if out.artistic != null and out.artistic.enabled:
		if not allow_expensive_composite:
			if not is_zero_approx(out.artistic.chroma):
				out.artistic.chroma = 0.0
				notes.append("色差被 %s 档关闭（allow_expensive_composite）" % String(tier_id))
			if not is_zero_approx(out.artistic.edge):
				out.artistic.edge = 0.0
				notes.append("屏幕边缘被 %s 档关闭（allow_expensive_composite）" % String(tier_id))
			if not is_zero_approx(out.artistic.misregistration):
				out.artistic.misregistration = 0.0
				notes.append("套色抖动被 %s 档关闭（allow_expensive_composite）" % String(tier_id))
		if out.artistic.grain_scale > grain_scale_cap:
			out.artistic.grain_scale = grain_scale_cap
	return out
