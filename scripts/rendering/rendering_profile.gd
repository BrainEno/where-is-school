class_name RenderingProfile
extends Resource
## 一份可以被运行时切换的渲染配置：Where Is School 的「一种画面」。
##
## Profile 不是「一组滤镜的参数」，而是一次**组合**：每个模块各有一个子资源，模块之间
## 互不知道对方存在，`RenderingManager` 负责把它们按顺序交给各自的控制器。因此：
##
## - 新增一种模块 = 新增一个子资源 + 一个控制器，不需要改 Profile 的其它部分；
## - 五个 Profile 共用同一批 shader 与同一个控制器，**不会**每个 Profile 复制一套 shader；
## - 某一模块关掉时（`enabled = false`）该模块的控制器不写任何字段，画面回到场景原样。
##
## 资源本身只描述意图，不做 IO、不引用场景、不认识剧情。谁在什么时候切 Profile，
## 由叙事层通过 `NarrativeRenderBridge` 决定，见 `docs/rendering/RENDERING_ARCHITECTURE.zh-CN.md`。

## 稳定的机器名（`normal_reality`、`unstable_memory`、……）。存档与剧情引脚用它，
## 不要用 `resource_name`（那是给人读的）。
@export var profile_id: StringName = &""
## 给作者看的中文名（调试工具、Showcase、验收报告用它）。
@export var display_name: String = ""
## 这层画面在叙事上是什么意思。逐字来自 owner 的美术方向，不写实现细节。
@export_multiline var intent: String = ""

## 四个总是存在的模块。全为 `null` 时 Profile 什么都不做（画面 = 场景原样）。
@export var lighting: RenderLightingSettings = null
@export var atmosphere: RenderAtmosphereSettings = null
@export var post: RenderPostSettings = null
@export var artistic: RenderArtisticSettings = null
## 人物材质。`null` = 人物保持 `CharacterLook` 原来指定的材质。
@export var characters: RenderCharacterSettings = null

## 该 Profile 需要的最低能力（见 `RenderFrameworkSupport.Capability`）。空 = 全部渲染方法可用。
## 控制器会逐项检查，缺一项就把对应模块降级并记录原因，而不是让整个 Profile 失败。
@export var required_capabilities: PackedStringArray = PackedStringArray()


## 是否所有模块都不存在（一个只有名字的 Profile 是合法的：它等于「不干预」）。
func is_empty() -> bool:
	return (
		lighting == null
		and atmosphere == null
		and post == null
		and artistic == null
		and characters == null
	)


## 两个 Profile 之间按 `weight`（0 = `a`，1 = `b`）插值出一份新的 Profile。
##
## 插值在**模块内部**完成（每个子资源有自己的 `blend()`），因此离散量（色调映射算子、
## 布尔开关）在过渡过半时切换，连续量（曝光、雾密度、流场强度）逐帧平滑变化。
## 缺一个模块时按另一侧的空配置处理，因此「有雾的房间」过渡到「无雾的 Profile」不会丢字段。
func blend(a: RenderingProfile, b: RenderingProfile, weight: float) -> RenderingProfile:
	var out := RenderingProfile.new()
	var w := clampf(weight, 0.0, 1.0)
	# id/名字取目标侧：过渡中画面属于目标 Profile，便于调试工具显示「正在进入 X」。
	out.profile_id = b.profile_id if b != null and not b.profile_id.is_empty() else (a.profile_id if a != null else &"")
	out.display_name = b.display_name if b != null and not b.display_name.is_empty() else (a.display_name if a != null else "")
	out.intent = b.intent if b != null else (a.intent if a != null else "")
	out.required_capabilities = b.required_capabilities if b != null else PackedStringArray()

	var left := a if a != null else RenderingProfile.new()
	var right := b if b != null else RenderingProfile.new()
	out.lighting = _blend_lighting(left.lighting, right.lighting, w)
	out.atmosphere = _blend_atmosphere(left.atmosphere, right.atmosphere, w)
	out.post = _blend_post(left.post, right.post, w)
	out.artistic = _blend_artistic(left.artistic, right.artistic, w)
	out.characters = _blend_characters(left.characters, right.characters, w)
	return out


static func _blend_lighting(a: RenderLightingSettings, b: RenderLightingSettings, w: float) -> RenderLightingSettings:
	if a == null and b == null:
		return null
	var template := RenderLightingSettings.new()
	return template.blend(a if a != null else RenderLightingSettings.new(), b if b != null else RenderLightingSettings.new(), w)


static func _blend_atmosphere(a: RenderAtmosphereSettings, b: RenderAtmosphereSettings, w: float) -> RenderAtmosphereSettings:
	if a == null and b == null:
		return null
	var template := RenderAtmosphereSettings.new()
	return template.blend(a if a != null else RenderAtmosphereSettings.new(), b if b != null else RenderAtmosphereSettings.new(), w)


static func _blend_post(a: RenderPostSettings, b: RenderPostSettings, w: float) -> RenderPostSettings:
	if a == null and b == null:
		return null
	var template := RenderPostSettings.new()
	return template.blend(a if a != null else RenderPostSettings.new(), b if b != null else RenderPostSettings.new(), w)


static func _blend_artistic(a: RenderArtisticSettings, b: RenderArtisticSettings, w: float) -> RenderArtisticSettings:
	if a == null and b == null:
		return null
	var template := RenderArtisticSettings.new()
	return template.blend(a if a != null else RenderArtisticSettings.new(), b if b != null else RenderArtisticSettings.new(), w)


static func _blend_characters(a: RenderCharacterSettings, b: RenderCharacterSettings, w: float) -> RenderCharacterSettings:
	if a == null and b == null:
		return null
	var template := RenderCharacterSettings.new()
	return template.blend(a if a != null else RenderCharacterSettings.new(), b if b != null else RenderCharacterSettings.new(), w)


## 按 `required_capabilities` 逐项检查当前渲染方法，把无法兑现的效果在**副本**上关掉，
## 并把原因追加到 `notes`。返回一份新的 Profile（不是原地修改：Profile 是资源，多个场景
## 可能共享同一份）。
##
## 能力名与 `RenderFrameworkSupport.Capability` 的枚举名一致（`VOLUMETRIC_FOG`、`SSAO`、
## `SSR`、`SSIL`、`DEPTH_OF_FIELD`、`GLOW`）。不认识的名称会被记录下来——拼错的能力名
## 不应该静默通过。
func enforce_capabilities(notes: Array[String]) -> RenderingProfile:
	if required_capabilities.is_empty():
		return self
	var out := duplicate_profile()
	for name in required_capabilities:
		var supported: Variant = _capability_supported(name)
		if supported == null:
			notes.append("未知能力名：%s（Profile %s）" % [name, profile_id])
			continue
		if supported:
			continue
		notes.append("%s 需要的能力 %s 在当前渲染方法上不可用，已关闭对应效果" % [profile_id, name])
		_disable_capability(out, name)
	return out


static func _capability_supported(name: String) -> Variant:
	var capability: int = -1
	match name:
		"SSAO": capability = RenderFrameworkSupport.Capability.SSAO
		"SSIL": capability = RenderFrameworkSupport.Capability.SSIL
		"SSR": capability = RenderFrameworkSupport.Capability.SSR
		"SDFGI": capability = RenderFrameworkSupport.Capability.SDFGI
		"VOLUMETRIC_FOG": capability = RenderFrameworkSupport.Capability.VOLUMETRIC_FOG
		"DEPTH_OF_FIELD": capability = RenderFrameworkSupport.Capability.DEPTH_OF_FIELD
		"GLOW": capability = RenderFrameworkSupport.Capability.GLOW
		"SCREEN_TEXTURE": capability = RenderFrameworkSupport.Capability.SCREEN_TEXTURE
		_:
			return null
	return RenderFrameworkSupport.supports(capability as RenderFrameworkSupport.Capability)


static func _disable_capability(profile: RenderingProfile, name: String) -> void:
	match name:
		"SSAO":
			if profile.post != null:
				profile.post.ssao_enabled = false
		"SSIL":
			if profile.post != null:
				profile.post.ssil_enabled = false
		"SSR":
			if profile.post != null:
				profile.post.ssr_enabled = false
		"DEPTH_OF_FIELD":
			if profile.post != null:
				profile.post.dof_enabled = false
		"GLOW":
			if profile.post != null:
				profile.post.glow_enabled = false
		"VOLUMETRIC_FOG":
			if profile.atmosphere != null:
				profile.atmosphere.volumetric_fog_enabled = false


## 深拷贝，供控制器在过渡期间持有中间值而不污染 Profile 资源本身。
func duplicate_profile() -> RenderingProfile:
	var out := RenderingProfile.new()
	out.profile_id = profile_id
	out.display_name = display_name
	out.intent = intent
	out.required_capabilities = required_capabilities
	out.lighting = _copy(lighting)
	out.atmosphere = _copy(atmosphere)
	out.post = _copy(post)
	out.artistic = _copy(artistic)
	out.characters = _copy(characters)
	return out


static func _copy(resource: Resource) -> Resource:
	return null if resource == null else resource.duplicate(true)
