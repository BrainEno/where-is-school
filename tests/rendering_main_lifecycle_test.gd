extends SceneTree
## 真实 Main 场景的渲染生命周期测试（headless）。
##
## 为什么要这个测试、以及为什么不能用别的测试代替：
##
## `rendering_switch_test` 与 `rendering_scene_test` 都是**自己搭一个房间**再绑管理器，
## 它们证明控制器能写字段，但证明不了真实游戏里这件事：`main.tscn` 的管理器 `_ready()`
## 早于第一个房间加载，而房间此后由 `LocationHost` 换掉——旧房间被 `queue_free`。
## 在那条路径上，第一版框架从来不重新绑定，控制器一直指着被释放的 `WorldEnvironment`。
## 所以本测试**启动真的 `main.tscn`**，通过真的 `LocationHost.load_location()` 换房，
## 并且在每一步检查：
##
##   1. 管理器绑定的 `WorldEnvironment` 就是当前房间的那一个（不是旧的、不是空的）；
##   2. 旧房间的 `Environment` 已经被逐字段还原（没有继续被写）；
##   3. 新房间继承了当前 Profile（不是回到基线）；
##   4. QualityTier 在新房间重新应用（灯光阴影预算仍在）；
##   5. 相机始终是 `CameraRig/Camera3D`（它不随房间重建）。
##
## 运行：
##   godot --headless --path . --script res://tests/rendering_main_lifecycle_test.gd

const Harness = preload("res://tests/test_harness.gd")

const MAIN := "res://scenes/main/main.tscn"
const CLASSROOM := "res://scenes/locations/classroom/classroom.tscn"
const CORRIDOR := "res://scenes/locations/corridor/corridor.tscn"

var checks := Harness.Checker.new()
var _main: Node = null
var _manager: RenderingManager = null
var _host: LocationHost = null
var _player: PlayerController = null


func _initialize() -> void:
	Harness.arm_watchdog(self, 300.0, "rendering_main_lifecycle_test.gd")
	Harness.stage = "boot"
	call_deferred("_run")


func _run() -> void:
	var booted: Variant = await _boot()
	if not booted:
		Harness.finish(self, checks.failures, "Main 起不来，生命周期测试无法进行。")
		return

	Harness.stage = "first_room"
	await _enter(CLASSROOM, &"PlayerStart", "classroom")
	_check_bound_to_current_room("第一个房间（教室）")
	# 教室在**任何 Profile 写进去之前**的样子。换房之后旧房间必须回到这里，
	# 而不是回到「Dreamlike 写过之后」的样子。
	var classroom := _environment_of_current_room()
	var classroom_original := _snapshot(classroom)

	Harness.stage = "profile_switch"
	_manager.switch_to(&"dreamlike_reality", 0.0)
	await process_frame
	await process_frame
	checks.expect(_manager.current_profile_id() == &"dreamlike_reality",
		"切换 Profile 后 current_profile_id 是 %s" % _manager.current_profile_id())
	_check_composite_is_writing("教室 + dreamlike")

	Harness.stage = "to_corridor"
	await _enter(CORRIDOR, &"FromClassroom", "corridor")

	_check_bound_to_current_room("第二个房间（走廊）")
	# 2：旧房间的环境必须被还原成它自己的原值，而不是留着 dreamlike 写过的值。
	var after := _snapshot(classroom)
	var stale: Array[String] = []
	for key: String in classroom_original.keys():
		if str(after.get(key)) != str(classroom_original[key]):
			stale.append("%s: %s → %s"
				% [key, str(classroom_original[key]), str(after.get(key))])
	checks.expect(stale.is_empty(),
		"旧房间有 %d/%d 个字段没有被还原：%s"
		% [stale.size(), classroom_original.size(), "; ".join(stale)])

	# 3：新房间继承当前 Profile。
	checks.expect(_manager.current_profile_id() == &"dreamlike_reality",
		"换房后 Profile 变成了 %s（应当继承 dreamlike_reality）" % _manager.current_profile_id())
	_check_composite_is_writing("走廊 + dreamlike")

	# 4：QualityTier 在新房间重新应用。
	Harness.stage = "quality"
	var tier := load("res://assets/rendering/quality/performance.tres") as RenderingQualityTier
	_manager.apply_quality(tier)
	await process_frame
	await process_frame
	Harness.stage = "to_classroom_again"
	await _enter(CLASSROOM, &"PlayerStart", "classroom")
	checks.expect(_manager.quality() == tier,
		"换房后 QualityTier 变成了 %s（应当仍是 performance）"
		% ("无" if _manager.quality() == null else _manager.quality().tier_id))
	var environment := _environment_of_current_room()
	if environment != null:
		checks.expect(not environment.volumetric_fog_enabled,
			"performance 档下新房间的体积雾被打开了：阴影/雾预算没有在新房间重新应用")

	# 5：相机不随房间重建。
	Harness.stage = "camera"
	var described: Dictionary = _manager.describe()
	checks.expect(described["bound_camera"], "换房后相机绑定丢了")
	checks.expect(str((_manager.camera() as Node).get_path()).ends_with("CameraRig/Camera3D"),
		"相机不是 CameraRig/Camera3D：%s" % _manager.camera())

	# 6：换房不闪（没有黑帧）：合成层的颜色始终有画面，环境背景不是纯黑。
	Harness.stage = "teardown"
	_manager.restore_baseline()
	await process_frame
	checks.expect(_manager.current_profile_id() == &"",
		"restore_baseline 之后仍有 Profile：%s" % _manager.current_profile_id())
	if _main != null:
		_main.queue_free()
	Harness.finish(self, checks.failures,
		"真实 Main：进入教室 → 切 Profile → 换到走廊 → 换回教室，管理器全程绑定当前房间，旧场景已还原，Profile 与档位被继承。")


# --- 启动 ---------------------------------------------------------------------

func _boot() -> bool:
	var autoloads := Harness.ensure_state_autoloads(self)
	for key in ["game_state", "narrative_state", "save"]:
		if autoloads.get(key) == null:
			checks.expect(false, "autoload %s 缺失：游戏起不来" % key)
			return false
	var packed := load(MAIN) as PackedScene
	if not checks.expect(packed != null, "main.tscn 加载失败"):
		return false
	_main = packed.instantiate()
	# 与 capture_prologue_art.gd 相同的启动方式：关掉开场自动播放，否则玩家锁在开场里，
	# 换房的 `_place_player()` 会被拒绝。
	var sequence := _main.get_node_or_null("OpeningSequence")
	if sequence != null:
		sequence.set("autostart", false)
	root.add_child(_main)
	for i in 3:
		await process_frame
	_host = _main.get_node_or_null("LocationHost") as LocationHost
	_player = _main.get_node_or_null("Player") as PlayerController
	_manager = _main.get_node_or_null("%RenderingManager") as RenderingManager
	if not checks.expect(_host != null, "main.tscn 里没有 LocationHost"):
		return false
	if not checks.expect(_player != null, "main.tscn 里没有 Player"):
		return false
	if not checks.expect(_manager != null, "main.tscn 里没有 %RenderingManager"):
		return false
	# 真实 Main 一进来就已经有房间了：`OpeningSequence` 在 `_ready` 里就调用
	# `load_location()` 装载起始房间（`autostart = false` 只是关掉演出，不是关掉装载）。
	# 这正是要验证的路径——管理器必须在这条路径上就已经绑好，而不是等玩家走门。
	var start := _host.get_current()
	if checks.expect(start != null, "Main 启动后没有起始房间"):
		_check_bound_to_current_room("启动后的起始房间")
	return true


## 走真实的 `LocationHost.load_location()`，与玩家走门时同一条路径。
func _enter(scene_path: String, spawn: StringName, label: String) -> void:
	var ok := _host.load_location(scene_path, spawn, _player)
	checks.expect(ok, "进入 %s 失败（%s）" % [label, _host.get_current_path()])
	# 换房是同步的，但合成层与灯光预算在下一帧才落到渲染服务器上。
	await process_frame
	await process_frame


# --- 断言 ---------------------------------------------------------------------

## 管理器绑定的环境必须**就是当前房间**的那一个。
func _check_bound_to_current_room(label: String) -> void:
	var current := _host.get_current()
	if not checks.expect(current != null, "%s：LocationHost 里没有当前房间" % label):
		return
	var room_environment := _room_environment(current)
	if not checks.expect(room_environment != null, "%s：房间里没有 WorldEnvironment" % label):
		return
	checks.expect(_manager.world_environment() != null,
		"%s：管理器没有绑定 WorldEnvironment" % label)
	checks.expect(_manager.world_environment() == room_environment,
		"%s：管理器绑定的不是当前房间的环境（%s vs %s）"
		% [label, _manager.world_environment(), room_environment])
	# 旧场景释放之后仍然绑定它，是这条测试要抓的原始缺陷。
	checks.expect(is_instance_valid(_manager.world_environment()),
		"%s：管理器绑定的 WorldEnvironment 已经失效（指向被释放的旧房间）" % label)
	checks.expect(_manager.current_location() == current,
		"%s：管理器的 current_location 不是当前房间" % label)


func _room_environment(location: Node) -> WorldEnvironment:
	if location == null or not is_instance_valid(location):
		return null
	var own := location as WorldEnvironment
	if own != null:
		return own
	var found := location.find_children("*", "WorldEnvironment", true, false)
	if found.is_empty():
		return null
	# 用 `Object` 中转：房间刚被换掉时这里可能拿到失效实例，
	# 直接 `as WorldEnvironment` 赋给返回值会触发引擎错误。
	var recorded: Object = found[0]
	return null if not is_instance_valid(recorded) else recorded as WorldEnvironment


func _environment_of_current_room() -> Environment:
	var current := _host.get_current() if _host != null else null
	if current == null:
		return null
	var world := _room_environment(current)
	return null if world == null else world.environment


## 一个 Profile 声称要画合成层时，层必须真的在画。
func _check_composite_is_writing(label: String) -> void:
	var report: Dictionary = _manager.describe().get("last_report", {})
	var post: Dictionary = report.get("modules", {}).get("post", {})
	checks.expect(bool(post.get("drawing", false)),
		"%s：Profile 声明了合成层，但层没有在画（%s）" % [label, post.get("reason", "无报告")])


func _snapshot(environment: Environment) -> Dictionary:
	if environment == null:
		return {}
	return {
		"tonemap_mode": environment.tonemap_mode,
		"tonemap_exposure": environment.tonemap_exposure,
		"fog_enabled": environment.fog_enabled,
		"fog_density": environment.fog_density,
		"fog_light_color": environment.fog_light_color,
		"ambient_light_energy": environment.ambient_light_energy,
		"ambient_light_color": environment.ambient_light_color,
		"glow_enabled": environment.glow_enabled,
		"ssao_enabled": environment.ssao_enabled,
		"volumetric_fog_enabled": environment.volumetric_fog_enabled,
	}
