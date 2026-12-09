class_name RenderFrameworkSupport
extends RefCounted
## 渲染能力探测：哪些效果在当前渲染方法/驱动上能真的生效。
##
## 项目的三套渲染方法（`project.godot`）：`forward_plus`（Windows PC）、`mobile`（iOS）、
## `gl_compatibility`（Android）。很多 `Environment` 特性只在 Forward+ 存在；不探测就写，
## 结果是「在桌面上很好的效果，到手机上静默消失」——这正是要避免的兼容性债务。
##
## 本类是唯一回答「这台机器能不能做 X」的地方。控制器只通过它判断，不自己 `if OS...`。

enum Capability {
	SSAO,          ## 屏幕空间环境遮蔽（Forward+）
	SSIL,          ## 屏幕空间间接光（Forward+）
	SSR,           ## 屏幕空间反射（Forward+）
	SDFGI,         ## 有符号距离场 GI（Forward+）
	VOLUMETRIC_FOG,## 体积雾（Forward+）
	DEPTH_OF_FIELD,## 景深（Forward+ 的 CameraAttributes）
	GLOW,          ## 辉光（三种方法都支持，但 GLES3 上更贵）
	SCREEN_TEXTURE,## 全屏 shader 采样上一帧（三种方法都支持；**必须**假设支持）
	MULTIVIEW,     ## 立体渲染（不使用，仅登记）
	DIRECTIONAL_SHADOWS,
	OMNI_SHADOWS,
	SPOT_SHADOWS,
}

const CAPABILITY_NAMES := {
	Capability.SSAO: "SSAO",
	Capability.SSIL: "SSIL",
	Capability.SSR: "SSR",
	Capability.SDFGI: "SDFGI",
	Capability.VOLUMETRIC_FOG: "体积雾",
	Capability.DEPTH_OF_FIELD: "景深",
	Capability.GLOW: "辉光",
	Capability.SCREEN_TEXTURE: "全屏采样",
	Capability.MULTIVIEW: "立体渲染",
	Capability.DIRECTIONAL_SHADOWS: "平行光阴影",
	Capability.OMNI_SHADOWS: "点光阴影",
	Capability.SPOT_SHADOWS: "聚光阴影",
}

## 本会话里已经记录过的降级原因（去重，调试工具直接打印）。
static var _notes: PackedStringArray = PackedStringArray()


## 当前渲染方法的机器名：`forward_plus`、`mobile` 或 `gl_compatibility`。
## 在没有渲染服务器的环境（`--headless`）里同样可用：它读的是项目设置与运行时方法，
## 不要求创建 GPU 资源。
static func method_name() -> String:
	return RenderingServer.get_current_rendering_method()


static func is_forward_plus() -> bool:
	return method_name() == "forward_plus"


static func is_compatibility() -> bool:
	return method_name() == "gl_compatibility"


## `capability` 在当前环境是否真的可用。
static func supports(capability: Capability) -> bool:
	if not ClassDB.class_exists("RenderingServer"):
		return false
	match capability:
		Capability.SSAO, Capability.SSIL, Capability.SSR, Capability.SDFGI, Capability.VOLUMETRIC_FOG, Capability.DEPTH_OF_FIELD:
			return is_forward_plus()
		Capability.GLOW, Capability.SCREEN_TEXTURE:
			# `hint_screen_texture` 在三条路径都由 canvas item 提供：
			# assets/shaders/injury/concussion_collage.gdshader 已在三者上取得截图证据。
			return true
		Capability.DIRECTIONAL_SHADOWS, Capability.SPOT_SHADOWS:
			return true
		Capability.OMNI_SHADOWS:
			# Omni 阴影在三种渲染方法都支持，但 GLES3 上的成本显著更高；
			# 能力层只回答「能不能」，成本由 RenderingQualityTier 决定。
			return true
		Capability.MULTIVIEW:
			return false
	return false


## 一个能力的人话名字，供日志与调试面板使用。
static func capability_name(capability: Capability) -> String:
	return CAPABILITY_NAMES.get(capability, String(Capability.keys()[capability]))


## 记录一次降级（同一个原因只记一次）。控制器的 `report` 会带上这些行。
static func note_unsupported(capability: Capability, where: String) -> void:
	var line := "%s 在 %s 上不支持（%s）" % [capability_name(capability), method_name(), where]
	if not _notes.has(line):
		_notes.append(line)


static func notes() -> PackedStringArray:
	return _notes.duplicate()


static func clear_notes() -> void:
	_notes.clear()


## 全部能力的当前状态，调试工具与测试用。
static func describe() -> Dictionary:
	var out := {"method": method_name(), "driver": RenderingServer.get_current_rendering_driver_name()}
	var capabilities := {}
	for capability: Capability in Capability.values():
		capabilities[capability_name(capability)] = supports(capability)
	out["capabilities"] = capabilities
	return out
