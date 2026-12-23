extends SceneTree
## 渲染框架的契约测试（headless）。
##
## 覆盖任务书第十一部分的 1、2、5、6 条：
##
##   1. Rendering Profile 加载测试      —— 五个 Profile + 三个质量档位都能加载、字段合法；
##   2. 配置完整性检查                  —— 每个 Profile 的模块组合、引用、Capability 名称；
##   5. 资源引用检查                    —— shader 库与 include 全部存在且被引用；
##   6. Shader 编译检查（静态部分）      —— 见说明：headless 无法编译 GLSL，这里检查的是
##                                          「shader 文件存在、被变体包含、宏名配对」，
##                                          真正的编译由 CI 截图作业在三条渲染路径上验证。
##
## 运行：
##   godot --headless --path . --script res://tests/rendering_framework_test.gd
##
## 这个测试**不**实例化角色或场景，因此不依赖导入产物之外的任何东西；它必须在
## 一个刚刚 `--import` 过的工程里跑（CI 的 Godot CI 作业已经这样做）。

const Harness = preload("res://tests/test_harness.gd")

const PROFILE_DIR := "res://assets/rendering/profiles"
const QUALITY_DIR := "res://assets/rendering/quality"
const PRESET_DIR := "res://assets/rendering/materials"
const REQUIRED_PROFILES := ["normal_reality", "unstable_memory", "distorted_reality", "psychological_pressure", "dreamlike_reality"]
const REQUIRED_QUALITY := ["high_quality", "balanced", "performance"]
const KNOWN_CAPABILITIES := ["SSAO", "SSIL", "SSR", "SDFGI", "VOLUMETRIC_FOG", "DEPTH_OF_FIELD", "GLOW", "SCREEN_TEXTURE"]

var checks := Harness.Checker.new()


func _initialize() -> void:
	Harness.arm_watchdog(self, 90.0, "rendering_framework_test.gd")
	Harness.stage = "profiles"
	call_deferred("_run")


func _run() -> void:
	_check_profiles()
	Harness.stage = "quality"
	_check_quality()
	Harness.stage = "presets"
	_check_presets()
	Harness.stage = "shaders"
	_check_shaders()
	Harness.stage = "capabilities"
	_check_capabilities()
	Harness.stage = "blend"
	_check_blend()
	Harness.finish(self, checks.failures, "渲染框架契约检查通过：五个 Profile、三个档位、%d 个材质预设、shader 库与能力表。" % _preset_count)


var _preset_count := 0


func _check_profiles() -> void:
	var seen_ids := {}
	for name in REQUIRED_PROFILES:
		var path := "%s/%s.tres" % [PROFILE_DIR, name]
		checks.expect(ResourceLoader.exists(path), "Profile 不存在：%s" % path)
		var profile := load(path) as RenderingProfile
		if not checks.expect(profile != null, "Profile 加载失败：%s" % path):
			continue
		checks.expect(profile.profile_id == StringName(name), "%s 的 profile_id 应为 %s，实际 %s" % [path, name, profile.profile_id])
		checks.expect(not profile.display_name.is_empty(), "%s 缺少中文显示名" % path)
		checks.expect(not profile.intent.is_empty(), "%s 缺少叙事意图说明" % path)
		checks.expect(not profile.is_empty(), "%s 没有任何模块：它等于「不干预」，不应作为出货 Profile" % path)
		checks.expect(not seen_ids.has(profile.profile_id), "profile_id 重复：%s" % profile.profile_id)
		seen_ids[profile.profile_id] = true
		# 至少两个模块：任务书要求 Profile 能「组合多个渲染模块」，只有一层的是伪装成 Profile 的参数。
		var modules := 0
		for module in [profile.lighting, profile.atmosphere, profile.post, profile.artistic, profile.characters]:
			if module != null:
				modules += 1
		checks.expect(modules >= 2, "%s 只组合了 %d 个模块；Profile 至少应组合两层" % [name, modules])
		for capability in profile.required_capabilities:
			checks.expect(KNOWN_CAPABILITIES.has(capability), "%s 声明了未知能力名：%s" % [name, capability])
		# 数值范围：资源文件里可能被手改成越界值，导出与运行时都要可预测。
		_check_profile_ranges(name, profile)


func _check_profile_ranges(name: String, profile: RenderingProfile) -> void:
	if profile.post != null:
		checks.expect(profile.post.saturation >= 0.0 and profile.post.saturation <= 2.0, "%s.post.saturation 越界：%f" % [name, profile.post.saturation])
		checks.expect(profile.post.contrast >= 0.5 and profile.post.contrast <= 2.0, "%s.post.contrast 越界：%f" % [name, profile.post.contrast])
		checks.expect(profile.post.exposure > 0.0, "%s.post.exposure 必须为正" % name)
	if profile.artistic != null:
		var a := profile.artistic
		checks.expect(a.chroma >= 0.0 and a.chroma <= 0.03, "%s.artistic.chroma 越界：%f（>0.03 会破坏 UI 可读性）" % [name, a.chroma])
		checks.expect(a.flow_strength >= 0.0 and a.flow_strength <= 0.05, "%s.artistic.flow_strength 越界：%f" % [name, a.flow_strength])
		checks.expect(a.vignette >= 0.0 and a.vignette <= 1.0, "%s.artistic.vignette 越界" % name)
	if profile.atmosphere != null:
		var at := profile.atmosphere
		checks.expect(at.density_scale >= 0.0 and at.density_scale <= 4.0, "%s.atmosphere.density_scale 越界" % name)
		if at.volumetric_fog_enabled:
			checks.expect(at.volumetric_density > 0.0, "%s 开了体积雾但密度为 0" % name)


func _check_quality() -> void:
	var tiers: Array[RenderingQualityTier] = []
	for name in REQUIRED_QUALITY:
		var path := "%s/%s.tres" % [QUALITY_DIR, name]
		var tier := load(path) as RenderingQualityTier
		if not checks.expect(tier != null, "质量档位加载失败：%s" % path):
			continue
		checks.expect(tier.tier_id == StringName(name), "%s 的 tier_id 应为 %s" % [path, name])
		checks.expect(not tier.summary.is_empty(), "%s 缺少中文说明" % path)
		checks.expect(tier.render_scale >= 0.5 and tier.render_scale <= 1.0, "%s.render_scale 越界" % name)
		checks.expect(tier.directional_shadow_atlas >= 512, "%s 的阴影图集过小" % name)
		tiers.append(tier)
	if tiers.size() == 3:
		var high := _find_tier(tiers, &"high_quality")
		var perf := _find_tier(tiers, &"performance")
		if high != null and perf != null:
			# 档位必须是单调的：高画质不能比性能档还省。
			checks.expect(high.render_scale >= perf.render_scale, "高画质渲染缩放低于性能档")
			checks.expect(high.directional_shadow_atlas >= perf.directional_shadow_atlas, "高画质阴影图集小于性能档")
			checks.expect(high.max_glow_levels >= perf.max_glow_levels, "高画质辉光层数少于性能档")
			checks.expect(high.allow_expensive_composite and not perf.allow_expensive_composite,
				"合成层预算：高画质应允许昂贵模块，性能档应禁止")


func _find_tier(tiers: Array[RenderingQualityTier], id: StringName) -> RenderingQualityTier:
	for tier in tiers:
		if tier != null and tier.tier_id == id:
			return tier
	return null


func _check_presets() -> void:
	var dir := DirAccess.open(PRESET_DIR)
	checks.expect(dir != null, "材质预设目录不存在：%s" % PRESET_DIR)
	if dir == null:
		return
	var parts := {}
	for file in dir.get_files():
		if not file.ends_with(".tres"):
			continue
		var preset := load("%s/%s" % [PRESET_DIR, file]) as CharacterMaterialPreset
		if not checks.expect(preset != null, "材质预设加载失败：%s" % file):
			continue
		_preset_count += 1
		checks.expect(not preset.preset_id.is_empty(), "%s 缺少 preset_id" % file)
		checks.expect(not preset.display_name.is_empty(), "%s 缺少中文名" % file)
		parts[int(preset.part)] = true
	for part in [0, 1, 2, 3, 4]:
		checks.expect(parts.has(part), "部位 %d 没有材质预设：人物材质系统会跳过整个部位" % part)


func _check_shaders() -> void:
	var problems := ArtisticShaderLibrary.validate()
	for problem in problems:
		checks.fail(problem)
	# 默认角色 shader 不允许定义附加层宏：这是「默认画面不变」的静态保证。
	var base := FileAccess.get_file_as_string(ArtisticShaderLibrary.CHARACTER_BASE)
	checks.expect(not base.contains("CHARACTER_RENDER_EXTRA"), "character_paint.gdshader 定义了 CHARACTER_RENDER_EXTRA，默认角色材质会变成变体")
	var include := FileAccess.get_file_as_string(ArtisticShaderLibrary.CHARACTER_BASE_INCLUDE)
	checks.expect(include.contains("#ifdef CHARACTER_RENDER_EXTRA"), "character_paint.gdshaderinc 缺少附加层钩子：人物模块将无法接入")
	var variant := FileAccess.get_file_as_string(ArtisticShaderLibrary.CHARACTER_VARIANT)
	checks.expect(variant.contains("#define CHARACTER_RENDER_EXTRA"), "人物变体 shader 没有定义 CHARACTER_RENDER_EXTRA")
	# 合成层：full 与 lite 必须共享同一份实现（否则就是两个分叉的滤镜）。
	var full := FileAccess.get_file_as_string(ArtisticShaderLibrary.COMPOSITE_FULL)
	var lite := FileAccess.get_file_as_string(ArtisticShaderLibrary.COMPOSITE_LITE)
	checks.expect(full.contains("artistic_composite.gdshaderinc"), "full 合成 shader 未包含共享实现")
	checks.expect(lite.contains("artistic_composite.gdshaderinc"), "lite 合成 shader 未包含共享实现")
	checks.expect(full.count("#define ARTISTIC_") > lite.count("#define ARTISTIC_"), "lite 变体的模块数应少于 full")
	# 每个 shader 变体都必须能被加载成 Shader 对象（引擎已导入过才会成功）。
	for variant_name in ["full", "lite"]:
		var shader := ArtisticShaderLibrary.new().shader_for(variant_name)
		checks.expect(shader != null, "合成 shader 变体无法加载：%s" % variant_name)


func _check_capabilities() -> void:
	var described: Dictionary = RenderFrameworkSupport.describe()
	checks.expect(described.has("method"), "能力描述缺少渲染方法名")
	var capabilities: Dictionary = described.get("capabilities", {})
	for capability: int in RenderFrameworkSupport.Capability.values():
		var readable := RenderFrameworkSupport.capability_name(capability)
		checks.expect(capabilities.has(readable), "能力描述缺少 %s" % readable)
	# 全屏采样必须在三种渲染方法上都被认为可用：合成层依赖它。
	checks.expect(RenderFrameworkSupport.supports(RenderFrameworkSupport.Capability.SCREEN_TEXTURE),
		"当前渲染方法被判定为不支持 hint_screen_texture；合成层无法工作")
	# headless 的渲染方法可能是 forward_plus（默认），此时 SSAO 应可用；不能强制要求，
	# 但要求「能力回答与渲染方法一致」。
	var forward := RenderFrameworkSupport.is_forward_plus()
	checks.expect(
		RenderFrameworkSupport.supports(RenderFrameworkSupport.Capability.SSAO) == forward,
		"SSAO 能力回答与渲染方法不一致（method=%s）" % RenderFrameworkSupport.method_name())


func _check_blend() -> void:
	var a := load("%s/normal_reality.tres" % PROFILE_DIR) as RenderingProfile
	var b := load("%s/dreamlike_reality.tres" % PROFILE_DIR) as RenderingProfile
	if a == null or b == null:
		checks.fail("无法加载用于插值测试的两个 Profile")
		return
	var orig_sat := a.post.saturation if a.post != null else 1.0
	var mid := RenderingProfile.new().blend(a, b, 0.5)
	checks.expect(mid != null, "blend() 返回 null")
	if mid == null:
		return
	checks.expect(mid.post != null, "插值结果丢失 post 模块")
	if mid.post != null and a.post != null and b.post != null:
		var expected := (a.post.saturation + b.post.saturation) * 0.5
		checks.expect(is_equal_approx(mid.post.saturation, expected),
			"saturation 插值错误：期望 %f 实际 %f" % [expected, mid.post.saturation])
		# 半途的色调映射必须是两者之一，不能是「第三种」。
		checks.expect(mid.post.tonemap_mode == a.post.tonemap_mode or mid.post.tonemap_mode == b.post.tonemap_mode,
			"离散量 tonemap_mode 在插值中变成了第三种取值")
	# 插值不能修改源 Profile。
	checks.expect(is_equal_approx(a.post.saturation, orig_sat), "blend() 修改了源 Profile a")
	# 0 与 1 的端点必须精确。
	var start := RenderingProfile.new().blend(a, b, 0.0)
	var end := RenderingProfile.new().blend(a, b, 1.0)
	if start.post != null and end.post != null:
		checks.expect(is_equal_approx(start.post.saturation, a.post.saturation), "weight=0 不等于起点")
		checks.expect(is_equal_approx(end.post.saturation, b.post.saturation), "weight=1 不等于终点")
	# null 一侧按空配置处理。
	var from_null := RenderingProfile.new().blend(null, b, 0.5)
	checks.expect(from_null != null and from_null.post != null, "从基线插值到 Profile 时丢失了模块")
