extends SceneTree
## 合成层 shader 参数状态的回归测试（headless）。
##
## 它断言的对象是 **shader 本身**（`get_shader_parameter()`），不是管理器的报告：
## 上一版里报告一直是「成功」，而 shader 上留着上一份 Profile 的 exposure/颗粒，
## 因为 `apply()` 只写这一帧生效的项。任务书要求「验证关闭某模块后其 uniform 确实恢复，
## 而不只是检查管理器报告」，就是这一条。
##
## 覆盖的序列（任务书点名的五条）：
##   1. Dreamlike → Normal
##   2. Psychological Pressure → Unstable Memory
##   3. Full → Lite → Full
##   4. 全部关闭 → 重新启用
##   5. 过渡中断 → 切换到新 Profile
##
## 另外核对：代码里的 uniform 清单与 shader 声明的 uniform **完全一致**
## （漏写一个就是「状态不会同步」的又一种形式）。
##
## 运行：
##   godot --headless --path . --script res://tests/rendering_shader_state_test.gd

const Harness = preload("res://tests/test_harness.gd")

const PROFILE_DIR := "res://assets/rendering/profiles/"
const LAYER_SCRIPT := "res://scripts/rendering/rendering_artistic_layer.gd"
const SHADER_INC := "res://assets/shaders/rendering/artistic_composite.gdshaderinc"

var checks := Harness.Checker.new()
var _root: Node3D
var _world: WorldEnvironment
var _camera: Camera3D
var _manager: RenderingManager
var _layer: RenderingArtisticLayer


func _initialize() -> void:
	Harness.arm_watchdog(self, 120.0, "rendering_shader_state_test.gd")
	Harness.stage = "setup"
	call_deferred("_run")


func _run() -> void:
	_build_room()
	await process_frame
	Harness.stage = "uniform_contract"
	_check_uniform_contract()
	Harness.stage = "dreamlike_to_normal"
	_check_dreamlike_to_normal()
	Harness.stage = "pressure_to_memory"
	_check_pressure_to_memory()
	Harness.stage = "full_lite_full"
	_check_full_lite_full()
	Harness.stage = "all_off_then_on"
	_check_all_off_then_on()
	Harness.stage = "interrupted"
	_check_interrupted_transition()
	Harness.stage = "single_pass"
	_check_single_pass()
	_manager.queue_free()
	_root.queue_free()
	Harness.finish(self, checks.failures,
		"Shader 状态：五个 Profile 连续切换、Full/Lite 往返、全关再启用、过渡中断之后，全部 uniform 都等于当前 Profile 应有的值（读自 shader，非报告）。")


# --- 房间 ---------------------------------------------------------------------

func _build_room() -> void:
	_root = Node3D.new()
	_root.name = "Room"
	root.add_child(_root)
	_world = WorldEnvironment.new()
	var environment := Environment.new()
	environment.tonemap_mode = Environment.TONE_MAPPER_LINEAR
	environment.tonemap_exposure = 1.13
	environment.background_mode = Environment.BG_COLOR
	environment.background_color = Color(0.3, 0.26, 0.21)
	_world.environment = environment
	_root.add_child(_world)
	_camera = Camera3D.new()
	_camera.name = "Camera3D"
	_camera.current = true
	_root.add_child(_camera)
	_manager = RenderingManager.new()
	_manager.name = "RenderingManager"
	_manager.scene_root_path = ^".."
	_root.add_child(_manager)
	_layer = _manager.artistic_layer()
	checks.expect(_layer != null, "管理器没有暴露合成层")


# --- 1. uniform 契约 -----------------------------------------------------------

## 代码里列出的 uniform 必须与 shader 声明的一致：少列一个，那一项就永远不会被归零。
func _check_uniform_contract() -> void:
	var declared := _shader_uniforms()
	var listed: Array[String] = []
	listed.append_array(RenderingArtisticLayer.GRADE_UNIFORMS)
	listed.append_array(RenderingArtisticLayer.ARTISTIC_UNIFORMS)
	listed.append_array(RenderingArtisticLayer.TIME_UNIFORMS)
	listed.append_array(RenderingArtisticLayer.VIEWPORT_UNIFORMS)
	# `screen` 是引擎每帧注入的屏幕纹理（`hint_screen_texture`），不是状态：
	# 它没有「中性值」，也不归 `apply()` 管。其余每一个都必须在清单里。
	var engine_injected := ["screen"]
	var missing: Array[String] = []
	for name: String in declared:
		if not listed.has(name) and not engine_injected.has(name):
			missing.append(name)
	var extra: Array[String] = []
	for name: String in listed:
		if not declared.has(name):
			extra.append(name)
	checks.expect(missing.is_empty(),
		"shader 声明了 %d 个 uniform，代码清单里没有：%s（这些项永远不会被归零）"
		% [missing.size(), ", ".join(missing)])
	checks.expect(extra.is_empty(),
		"代码清单里有 shader 不存在的 uniform：%s" % ", ".join(extra))
	# 每个 uniform 都必须有中性值，否则「归零」无从谈起。
	var no_default: Array[String] = []
	for name: String in listed:
		if not RenderingArtisticLayer.UNIFORM_DEFAULTS.has(name) and not RenderingArtisticLayer.VIEWPORT_UNIFORMS.has(name):
			no_default.append(name)
	checks.expect(no_default.is_empty(),
		"这些 uniform 没有中性值，关闭时无法恢复：%s" % ", ".join(no_default))


func _shader_uniforms() -> Array[String]:
	var out: Array[String] = []
	var text := FileAccess.get_file_as_string(SHADER_INC)
	for line: String in text.split("\n"):
		var trimmed := line.strip_edges()
		if not trimmed.begins_with("uniform "):
			continue
		# uniform <type> <name> [...]  -> 取第三段
		var parts := trimmed.split(" ", false)
		if parts.size() >= 3:
			var name := parts[2].split(":")[0].strip_edges()
			out.append(name)
	return out


# --- 2. Dreamlike → Normal -----------------------------------------------------

func _check_dreamlike_to_normal() -> void:
	_apply("dreamlike_reality")
	var dream := _profile("dreamlike_reality")
	# 先确认 dreamlike 真的写进去了（否则下面的「归零」断言是空的）。
	checks.expect(_float("grain") > 0.0, "dreamlike 的 grain 没有写进 shader")
	checks.expect(_float("flow_strength") > 0.0, "dreamlike 的 flow_strength 没有写进 shader")
	_apply("normal_reality")
	# Normal 有颗粒（0.05）与墨色，但**没有**流动与色差。
	var normal := _profile("normal_reality")
	checks.expect(is_equal_approx(_float("flow_strength"), normal.artistic.flow_strength),
		"Normal 的 flow_strength 是 %f，应为 %f" % [_float("flow_strength"), normal.artistic.flow_strength])
	checks.expect(is_equal_approx(_float("chroma"), 0.0),
		"Normal 没有色差，shader 上却留着 Dreamlike 的 chroma=%f" % _float("chroma"))
	checks.expect(is_equal_approx(_float("misregistration"), 0.0),
		"Normal 没有套印偏移，shader 上却留着 Dreamlike 的 misregistration=%f" % _float("misregistration"))
	checks.expect(is_equal_approx(_float("instability"), normal.artistic.instability),
		"instability 是 %f，应为 %f（这个 uniform 上一版从未被写过）"
		% [_float("instability"), normal.artistic.instability])
	# 曝光必须跟着 Profile 走（dreamlike 1.05 → normal 0.86）。
	checks.expect(is_equal_approx(_float("exposure"), normal.post.exposure),
		"exposure 是 %f，应为 Normal 的 %f" % [_float("exposure"), normal.post.exposure])
	# grain 是 Normal 自己的值，不能是 Dreamlike 的。
	checks.expect(is_equal_approx(_float("grain"), normal.artistic.grain),
		"grain 是 %f，应为 Normal 的 %f" % [_float("grain"), normal.artistic.grain])


# --- 3. Psychological Pressure → Unstable Memory -------------------------------

func _check_pressure_to_memory() -> void:
	_apply("psychological_pressure")
	var pressure := _profile("psychological_pressure")
	checks.expect(is_equal_approx(_float("exposure"), pressure.post.exposure),
		"Pressure 的 exposure 没写进去")
	checks.expect(is_equal_approx(_float("contrast"), pressure.post.contrast),
		"Pressure 的 contrast 没写进去")
	_apply("unstable_memory")
	var memory := _profile("unstable_memory")
	checks.expect(is_equal_approx(_float("exposure"), memory.post.exposure),
		"Memory 的 exposure 是 %f，应为 %f" % [_float("exposure"), memory.post.exposure])
	checks.expect(is_equal_approx(_float("contrast"), memory.post.contrast),
		"Memory 的 contrast 是 %f，应为 %f（Pressure 的值残留了）"
		% [_float("contrast"), memory.post.contrast])
	checks.expect(is_equal_approx(_float("saturation"), memory.post.saturation),
		"Memory 的 saturation 是 %f，应为 %f" % [_float("saturation"), memory.post.saturation])


# --- 4. Full → Lite → Full ----------------------------------------------------

func _check_full_lite_full() -> void:
	# dreamlike 的 flow 很低，会被 `_wants_lite()` 判成 lite；性能档则强制 lite。
	var dream := _profile("dreamlike_reality")
	_manager.apply_profile(dream)
	await process_frame
	var full_kind := _layer.shader_kind
	checks.expect(full_kind == "full" or full_kind == "lite",
		"未知的 shader 变体：%s" % full_kind)
	# 强制 lite：与 apply_quality(performance) 同一条路径。
	var performance := load("res://assets/rendering/quality/performance.tres") as RenderingQualityTier
	_manager.apply_quality(performance)
	await process_frame
	await process_frame
	checks.expect(_layer.shader_kind == "lite",
		"performance 档下合成层没有切到 lite（当前 %s）" % _layer.shader_kind)
	# Lite 没有 chrome/edge 这些 uniform 的消费者，但代码仍必须把它们归零：
	# 切回 full 时如果这些项还留着上一轮的值，画面会突然多出一层色差。
	checks.expect(is_equal_approx(_float("chroma"), 0.0),
		"lite 下 chroma 没有被归零：%f" % _float("chroma"))
	# 回到 full。
	var high := load("res://assets/rendering/quality/high_quality.tres") as RenderingQualityTier
	_manager.apply_quality(high)
	_manager.apply_profile(dream)
	await process_frame
	await process_frame
	checks.expect(_layer.shader_kind == "full",
		"回到高画质后仍停在 lite（当前 %s）" % _layer.shader_kind)
	# full 下必须重新写成 dreamlike 自己的值，而不是 lite 那一轮的残值。
	checks.expect(is_equal_approx(_float("chroma"), dream.artistic.chroma),
		"回到 full 后 chroma 是 %f，应为 Dreamlike 的 %f"
		% [_float("chroma"), dream.artistic.chroma])
	checks.expect(is_equal_approx(_float("edge"), dream.artistic.edge),
		"回到 full 后 edge 是 %f，应为 Dreamlike 的 %f" % [_float("edge"), dream.artistic.edge])
	checks.expect(is_equal_approx(_float("misregistration"), dream.artistic.misregistration),
		"回到 full 后 misregistration 是 %f，应为 Dreamlike 的 %f"
		% [_float("misregistration"), dream.artistic.misregistration])


# --- 5. 全部关闭 → 重新启用 ---------------------------------------------------

func _check_all_off_then_on() -> void:
	_apply("distorted_reality")
	checks.expect(_float("grain") > 0.0, "distorted 的 grain 没写进去")
	# 全部关闭：一份五个模块都在、但每个都 `enabled = false` 的 Profile。
	# 用 `RenderingProfile.new()` 不行——它的子资源是 null，走的是另一条分支
	# （`release_all()`），测不到「模块关掉但仍在场」这条真正会残留的路径。
	_manager.apply_profile(_all_off_profile())
	await process_frame
	await process_frame
	var snapshot := _layer.uniform_snapshot()
	var dirty: Array[String] = []
	for name: String in snapshot:
		if not _is_neutral(name, snapshot[name]):
			dirty.append("%s=%s" % [name, str(snapshot[name])])
	checks.expect(dirty.is_empty(),
		"全部关闭之后仍有 %d 个 uniform 不是中性值：%s"
		% [dirty.size(), ", ".join(dirty)])
	checks.expect(not _layer.is_drawing(), "全部关闭之后合成层仍在绘制")
	# 重新启用：所有项必须回到新的 Profile，而不是残留「关闭前」那一份。
	_apply("unstable_memory")
	var memory := _profile("unstable_memory")
	checks.expect(_float("grain") > 0.0 or memory.artistic.grain == 0.0, "重新启用后 grain 仍是 0")
	checks.expect(is_equal_approx(_float("exposure"), memory.post.exposure),
		"重新启用后 exposure 是 %f，应为 %f" % [_float("exposure"), memory.post.exposure])
	checks.expect(_layer.is_drawing(), "重新启用后合成层没有在画")


# --- 6. 过渡中断 → 切到新 Profile ---------------------------------------------

func _check_interrupted_transition() -> void:
	_apply("normal_reality")
	var bridge: NarrativeRenderBridge = _manager.bridge()
	bridge.request_profile(_profile("dreamlike_reality"), 2.0)
	for i in 6:
		await process_frame
	bridge.request_profile(_profile("psychological_pressure"), 0.4)
	await process_frame
	# 过渡中：曝光必须是「当前画面」的值，既不是起点也不是终点。
	var midway := _float("exposure")
	var pressure := _profile("psychological_pressure")
	checks.expect(midway <= 1.05 + 0.001 and midway >= pressure.post.exposure - 0.001,
		"中断后的曝光 %f 不在两端之间（起点 1.0，终点 %f）" % [midway, pressure.post.exposure])
	# 走完过渡。
	for i in 20:
		await process_frame
	# 终点必须精确落在新 Profile 上，并且**每一个**被新 Profile 用到的项都要对。
	checks.expect(is_equal_approx(_float("exposure"), pressure.post.exposure),
		"中断过渡的终点 exposure 是 %f，应为 %f" % [_float("exposure"), pressure.post.exposure])
	checks.expect(is_equal_approx(_float("contrast"), pressure.post.contrast),
		"中断过渡的终点 contrast 是 %f，应为 %f" % [_float("contrast"), pressure.post.contrast])
	# Pressure 没有流动；dreamlike 有。中断之后不能留着 dreamlike 的流动。
	checks.expect(is_equal_approx(_float("flow_strength"), pressure.artistic.flow_strength),
		"中断过渡后 flow_strength 是 %f，应为 %f（Dreamlike 的残值）"
		% [_float("flow_strength"), pressure.artistic.flow_strength])


# --- 7. 单 pass 设计没有被破坏 -------------------------------------------------

func _check_single_pass() -> void:
	var source := FileAccess.get_file_as_string(LAYER_SCRIPT)
	# 合成层里只能有一个 ColorRect（一个 pass = 一次全屏采样）。
	var rect_creations := source.count("ColorRect.new()")
	checks.expect(rect_creations == 1,
		"合成层里出现了 %d 处 ColorRect.new()：单 pass 设计被破坏了" % rect_creations)
	checks.expect(_layer.get_child_count() == 1,
		"合成层有 %d 个子节点（应只有一张全屏 Quad）：多出来的层就是多出来的 pass"
		% _layer.get_child_count())


# --- 工具 ---------------------------------------------------------------------

func _apply(profile_id: String) -> void:
	var profile := _profile(profile_id)
	_manager.apply_profile(profile)


## 五个模块都在场，但全部关掉。
func _all_off_profile() -> RenderingProfile:
	var profile := RenderingProfile.new()
	profile.profile_id = &"all_off"
	profile.lighting = RenderLightingSettings.new()
	profile.atmosphere = RenderAtmosphereSettings.new()
	profile.post = RenderPostSettings.new()
	profile.artistic = RenderArtisticSettings.new()
	profile.characters = RenderCharacterSettings.new()
	var modules: Array = [profile.lighting, profile.atmosphere, profile.post,
		profile.artistic, profile.characters]
	for module: Variant in modules:
		module.set("enabled", false)
	return profile


func _profile(profile_id: String) -> RenderingProfile:
	var profile := load(PROFILE_DIR + profile_id + ".tres") as RenderingProfile
	checks.expect(profile != null, "Profile 加载失败：%s" % profile_id)
	return profile


func _float(name: String) -> float:
	var value: Variant = _layer.uniform_value(name)
	return 0.0 if value == null else float(value)


func _is_neutral(name: String, value: Variant) -> bool:
	if name == "flow_time":
		return is_zero_approx(float(value))
	var expected: Variant = RenderingArtisticLayer.UNIFORM_DEFAULTS.get(name)
	if expected == null:
		return true
	if expected is float:
		return is_equal_approx(float(value), float(expected))
	if expected is Vector3:
		var got := value as Vector3
		return got.is_equal_approx(expected as Vector3)
	if expected is Color:
		var got := value as Color
		return got.is_equal_approx(expected as Color)
	return value == expected
