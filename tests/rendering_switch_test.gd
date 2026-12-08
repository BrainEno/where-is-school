extends SceneTree
## 运行时切换测试（headless）。
##
## 覆盖任务书第十一部分的 3、5、10 条：
##
##   3. 运行时切换测试   —— 连续切五个 Profile，每次都真的写入 Environment / 灯光；
##   5. 资源引用检查     —— 绑定场景后控制器能找到 WorldEnvironment、相机、灯；
##  10. 切换后恢复测试   —— `restore_baseline()` 之后逐字段回到绑定时的原值。
##
## 这里用**一台合成的房间**（代码建 WorldEnvironment + 一盏灯 + 相机），而不是加载真实
## 房间：真实房间的断言放在 `rendering_scene_test.gd` 里，那个测试需要导入的 .tscn。
## 分开的理由是失败定位——切换逻辑坏了不应该表现为「31 个场景加载失败」。
##
## 运行：
##   godot --headless --path . --script res://tests/rendering_switch_test.gd

const Harness = preload("res://tests/test_harness.gd")

const PROFILES := [
	"res://assets/rendering/profiles/normal_reality.tres",
	"res://assets/rendering/profiles/unstable_memory.tres",
	"res://assets/rendering/profiles/distorted_reality.tres",
	"res://assets/rendering/profiles/psychological_pressure.tres",
	"res://assets/rendering/profiles/dreamlike_reality.tres",
]
const QUALITY := [
	"res://assets/rendering/quality/high_quality.tres",
	"res://assets/rendering/quality/balanced.tres",
	"res://assets/rendering/quality/performance.tres",
]

var checks := Harness.Checker.new()

var _root: Node3D
var _world: WorldEnvironment
var _camera: Camera3D
var _key: DirectionalLight3D
var _manager: RenderingManager

# 绑定时的原值，用于「恢复」断言。
var _basis: Dictionary = {}


func _initialize() -> void:
	Harness.arm_watchdog(self, 120.0, "rendering_switch_test.gd")
	Harness.stage = "setup"
	call_deferred("_run")


func _run() -> void:
	_build_room()
	await process_frame
	Harness.stage = "bind"
	_check_bind()
	Harness.stage = "switch"
	await _check_switching()
	Harness.stage = "restore"
	_check_restore()
	Harness.stage = "quality"
	await _check_quality_switch()
	Harness.stage = "partial"
	await _check_single_effect_toggle()
	Harness.stage = "teardown"
	_manager.queue_free()
	_root.queue_free()
	Harness.finish(self, checks.failures, "运行时切换、单效果开关、画质档位与基线恢复均符合契约。")


func _build_room() -> void:
	_root = Node3D.new()
	_root.name = "Room"
	root.add_child(_root)

	_world = WorldEnvironment.new()
	_world.name = "WorldEnvironment"
	var environment := Environment.new()
	# 给一组「非默认」的初值：如果框架没有真的写，这些值会暴露。
	environment.tonemap_mode = Environment.TONE_MAPPER_LINEAR
	environment.tonemap_exposure = 1.37
	environment.background_mode = Environment.BG_COLOR
	environment.background_color = Color(0.31, 0.27, 0.22)
	environment.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	environment.ambient_light_color = Color(0.44, 0.41, 0.38)
	environment.ambient_light_energy = 0.73
	environment.fog_enabled = true
	environment.fog_density = 0.023
	environment.fog_light_color = Color(0.61, 0.6, 0.57)
	_world.environment = environment
	_root.add_child(_world)

	_camera = Camera3D.new()
	_camera.name = "Camera3D"
	_camera.current = true
	_root.add_child(_camera)

	_key = DirectionalLight3D.new()
	_key.name = "Sun"
	_key.light_energy = 1.9
	_key.shadow_enabled = true
	_key.rotation_degrees = Vector3(-42.0, 31.0, 0.0)
	_root.add_child(_key)

	var lamp := OmniLight3D.new()
	lamp.name = "Lamp"
	lamp.light_energy = 0.62
	lamp.position = Vector3(1.4, 2.5, -0.8)
	_root.add_child(lamp)

	var off_lamp := OmniLight3D.new()
	off_lamp.name = "DeadLamp"
	off_lamp.light_energy = 1.1
	off_lamp.visible = false
	_root.add_child(off_lamp)

	_basis = _snapshot()

	_manager = RenderingManager.new()
	_manager.name = "RenderingManager"
	_manager.scene_root_path = ^".."
	_root.add_child(_manager)


## 把会被框架写到的字段抄一份（只抄断言需要的，避免依赖控制器内部）。
func _snapshot() -> Dictionary:
	var environment := _world.environment
	return {
		"tonemap_mode": environment.tonemap_mode,
		"tonemap_exposure": environment.tonemap_exposure,
		"ambient_energy": environment.ambient_light_energy,
		"ambient_color": environment.ambient_light_color,
		"fog_density": environment.fog_density,
		"fog_color": environment.fog_light_color,
		"background": environment.background_color,
		"key_energy": _key.light_energy,
		"key_shadow": _key.shadow_enabled,
	}


func _check_bind() -> void:
	checks.expect(_manager.world_environment() == _world, "bind_scene 没有找到 WorldEnvironment")
	var described: Dictionary = _manager.describe()
	checks.expect(described["bound_camera"], "bind_scene 没有找到相机")
	checks.expect(int(described["lights"]) >= 3, "灯光控制器只登记了 %d 盏灯" % int(described["lights"]))
	# 未指定 Profile 时不允许改动画面。
	var after := _snapshot()
	for key in _basis.keys():
		checks.expect(str(after[key]) == str(_basis[key]), "未指定 Profile 时字段 %s 被改写：%s → %s" % [key, _basis[key], after[key]])


func _check_switching() -> void:
	for path in PROFILES:
		var profile := load(path) as RenderingProfile
		if not checks.expect(profile != null, "Profile 加载失败：%s" % path):
			continue
		var report: Dictionary = _manager.apply_profile(profile)
		await process_frame
		checks.expect(_manager.current_profile_id() == profile.profile_id,
			"切换后 current_profile_id 是 %s，期望 %s" % [_manager.current_profile_id(), profile.profile_id])
		checks.expect(report.has("modules"), "apply_profile 没有返回模块报告")
		_verify_written(profile)
	# 五个都切过之后，环境字段不应还在基线。
	var now := _snapshot()
	var changed := 0
	for key in _basis.keys():
		if str(now[key]) != str(_basis[key]):
			changed += 1
	checks.expect(changed >= 3, "连续切换五个 Profile 后只有 %d 个字段变化：控制器可能没生效" % changed)


## 断言「这个 Profile 声明的模块真的写了东西」。
func _verify_written(profile: RenderingProfile) -> void:
	var environment := _world.environment
	if profile.post != null and profile.post.tonemap_mode_enabled:
		checks.expect(environment.tonemap_mode == profile.post.tonemap_mode,
			"%s：色调映射算子未写入（%d ≠ %d）" % [profile.profile_id, environment.tonemap_mode, profile.post.tonemap_mode])
	if profile.lighting != null and profile.lighting.enabled:
		checks.expect(is_equal_approx(environment.ambient_light_energy,
			_basis["ambient_energy"] * profile.lighting.ambient_energy_scale)
			or profile.lighting.ambient_color_mix > 0.0,
			"%s：环境光强度未按 ambient_energy_scale 写入" % profile.profile_id)
	if profile.atmosphere != null and profile.atmosphere.enabled and profile.atmosphere.fog_enabled:
		checks.expect(environment.fog_enabled, "%s：声明了雾但 fog_enabled 为 false" % profile.profile_id)
		checks.expect(not is_equal_approx(environment.fog_density, _basis["fog_density"]) or is_equal_approx(profile.atmosphere.density_scale, 1.0),
			"%s：雾密度没有按 density_scale 变化" % profile.profile_id)
	if profile.artistic != null and profile.artistic.needs_composite_pass():
		checks.expect(_manager.describe()["profile"] == profile.profile_id, "合成层路径下 describe() 丢失了 profile id")


func _check_restore() -> void:
	_manager.restore_baseline()
	await process_frame
	var after := _snapshot()
	for key in _basis.keys():
		checks.expect(str(after[key]) == str(_basis[key]),
			"restore_baseline 后字段 %s 未回到原值：%s ≠ %s" % [key, after[key], _basis[key]])
	checks.expect(_manager.current_profile_id() == &"", "restore_baseline 后仍有当前 Profile")
	checks.expect(_manager.describe()["last_report"].is_empty(), "restore_baseline 后仍保留上一份模块报告")


func _check_quality_switch() -> void:
	var profile := load(PROFILES[4]) as RenderingProfile  # dreamlike：含体积雾
	for path in QUALITY:
		var tier := load(path) as RenderingQualityTier
		if not checks.expect(tier != null, "质量档位加载失败：%s" % path):
			continue
		_manager.apply_quality(tier)
		await process_frame
		checks.expect(_manager.quality() == tier, "apply_quality 未生效：%s" % path)
		if tier.tier_id == &"performance":
			checks.expect(not tier.allow_volumetric_fog, "性能档不应允许体积雾")
			# 体积雾在性能档下必须真的没被打开。
			checks.expect(not _world.environment.volumetric_fog_enabled,
				"性能档下体积雾仍被写入：档位削减没有落到 Environment 上")
	_manager.apply_profile(profile)
	await process_frame
	checks.expect(_world.environment.volumetric_fog_enabled or not RenderFrameworkSupport.is_forward_plus(),
		"高画质 + Dreamlike 在 Forward+ 上应打开体积雾")
	print("::error::PROBE fog method=%s fwd=%s vol=%s atm_on=%s fog_en=%s notes=%s" % [
		RenderFrameworkSupport.method_name(), RenderFrameworkSupport.is_forward_plus(),
		_world.environment.volumetric_fog_enabled,
		profile.atmosphere != null and profile.atmosphere.enabled,
		_world.environment.fog_enabled, str(_manager.describe().get("report", {}).get("notes", []))])
	var rep: Dictionary = _manager.describe().get("last_report", {})
	var mods: Dictionary = rep.get("modules", {})
	print("::error::PROBE report profile=%s atmosphere=%s post=%s res_notes=%s" % [
		String(rep.get("profile", &"")), str(mods.get("atmosphere", {})), str(mods.get("post", {})),
		str(rep.get("notes", []))])
	print("::error::PROBE profile volatile=%s tier=%s" % [
		str(profile.atmosphere.volumetric_fog_enabled), str(_manager.describe().get("quality", &"none"))])
	_manager.apply_quality(load(QUALITY[0]) as RenderingQualityTier)
	_manager.restore_baseline()
	await process_frame


func _check_single_effect_toggle() -> void:
	# 复制 Dreamlike，只关掉艺术化层，其它模块保持不变：只有艺术化相关的字段该变。
	var dream := load(PROFILES[4]) as RenderingProfile
	var muted: RenderingProfile = dream.duplicate_profile()
	muted.post = null
	_manager.apply_profile(dream)
	await process_frame
	var with_post := _world.environment.tonemap_exposure
	var fog_with := _world.environment.fog_density
	_manager.apply_profile(muted)
	await process_frame
	checks.expect(is_equal_approx(_world.environment.tonemap_exposure, _basis["tonemap_exposure"]),
		"关掉 post 模块后 tonemap_exposure 没有回到原值：单模块开关失效")
	checks.expect(is_equal_approx(_world.environment.fog_density, fog_with),
		"关掉 post 模块把 atmosphere 的雾也一起还原了：模块边界不清")
	checks.expect(not is_equal_approx(with_post, _basis["tonemap_exposure"]), "测试前提失效：post 模块没有写过曝光")
	_manager.restore_baseline()
	await process_frame
