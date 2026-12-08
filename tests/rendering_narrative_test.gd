extends SceneTree
## 叙事接口测试（headless，假时钟）。
##
## 覆盖任务书第十一部分的第 4、10 条，以及第 6 条（叙事驱动视觉接口）的全部行为：
##
##   - 过渡是**平滑的**（单调、端点精确，中途不是阶跃）；
##   - **可中断**：新请求从当前画面出发，不回到起点，不叠加；
##   - **连续切换**：三次连发只产生一段连续画面（断言中断计数与平滑性）；
##   - **脉冲**：叠加在 Profile 之上、随时间衰减、结束精确归零、不累积；
##   - **恢复**：`restore()` 回到基线而不是回到某个 Profile；
##   - **解耦**：不创建任何剧情 autoload，bridge 不需要它们就能跑完。
##
## 时间由测试用 `advance(delta)` 手动推进，因此结果与机器帧率无关（这是
## `tests/test_harness.gd` 里 issue #207 的教训：不要等真实帧）。
##
## 运行：
##   godot --headless --path . --script res://tests/rendering_narrative_test.gd

const Harness = preload("res://tests/test_harness.gd")

const PROFILE_DIR := "res://assets/rendering/profiles/"

var checks := Harness.Checker.new()
var _root: Node3D
var _world: WorldEnvironment
var _manager: RenderingManager
var _bridge: NarrativeRenderBridge


func _initialize() -> void:
	Harness.arm_watchdog(self, 120.0, "rendering_narrative_test.gd")
	Harness.stage = "setup"
	call_deferred("_run")


func _run() -> void:
	_build_room()
	await process_frame
	_bridge = _manager.bridge()
	Harness.stage = "smooth"
	_check_smooth_transition()
	Harness.stage = "interrupt"
	_check_interruption()
	Harness.stage = "chain"
	_check_rapid_chain()
	Harness.stage = "pulse"
	_check_pulse()
	Harness.stage = "restore"
	_check_restore()
	Harness.stage = "zero"
	_check_instant_and_freeze()
	Harness.stage = "decoupling"
	_check_decoupling()
	_manager.queue_free()
	_root.queue_free()
	Harness.finish(self, checks.failures, "叙事接口：过渡平滑、可中断、脉冲归零、恢复精确、与剧情解耦。")


func _build_room() -> void:
	_root = Node3D.new()
	_root.name = "Room"
	root.add_child(_root)
	_world = WorldEnvironment.new()
	var environment := Environment.new()
	environment.tonemap_mode = Environment.TONE_MAPPER_LINEAR
	environment.tonemap_exposure = 1.0
	environment.fog_enabled = false
	environment.fog_density = 0.01
	_world.environment = environment
	_root.add_child(_world)
	var camera := Camera3D.new()
	camera.current = true
	_root.add_child(camera)
	var sun := DirectionalLight3D.new()
	sun.light_energy = 1.0
	_root.add_child(sun)
	_manager = RenderingManager.new()
	_root.add_child(_manager)


func _load(id: String) -> RenderingProfile:
	var profile := load(PROFILE_DIR + id + ".tres") as RenderingProfile
	checks.expect(profile != null, "Profile 加载失败：%s" % id)
	return profile


## 曝光是连续量，用来观察过渡曲线。它由 post 模块写入。
func _exposure() -> float:
	return _world.environment.tonemap_exposure


func _check_smooth_transition() -> void:
	var from := _load("normal_reality")
	var to := _load("psychological_pressure")
	_manager.apply_profile(from)
	var start := _exposure()
	checks.expect(_bridge.request_profile(to, 1.0), "request_profile 被拒绝")
	checks.expect(_bridge.is_transitioning(), "request_profile 之后没有进入过渡")
	var samples: Array[float] = []
	var elapsed := 0.0
	# 20 帧 × 0.05 秒 = 1.0 秒，正好走完。
	for i in 20:
		_bridge.advance(0.05)
		elapsed += 0.05
		samples.append(_exposure())
	checks.expect(not _bridge.is_transitioning(), "1.0 秒后过渡仍未结束（%f s）" % elapsed)
	# 端点：过渡结束后必须精确等于目标 Profile 的值。
	checks.expect(is_equal_approx(_exposure(), to.post.tonemap_exposure),
		"过渡终点不等于目标值：%f ≠ %f" % [_exposure(), to.post.tonemap_exposure])
	# 平滑：相邻帧的差不应出现单帧大跳（目标与起点差值的 40%）。
	var span := absf(to.post.tonemap_exposure - start)
	var biggest := 0.0
	for i in range(1, samples.size()):
		biggest = maxf(biggest, absf(samples[i] - samples[i - 1]))
	checks.expect(biggest <= span * 0.40, "过渡中单帧跳变过大：%f（总跨度 %f）" % [biggest, span])
	# 单调：从起点向终点走，不来回。
	for i in range(1, samples.size()):
		var step: float = samples[i] - samples[i - 1]
		if span > 0.0:
			checks.expect(step * signf(to.post.tonemap_exposure - start) >= -0.0001,
				"过渡出现反向变化：第 %d 帧 %f" % [i, step])
	# 缓动两端慢：第一帧的变化应小于线性（1/20 跨度）。
	if span > 0.0:
		checks.expect(absf(samples[0] - start) < span * 0.05 * 1.5,
			"起点不够慢（smoothstep 起步过快）：%f vs %f" % [absf(samples[0] - start), span * 0.075])


func _check_interruption() -> void:
	_manager.restore_baseline()
	_bridge.advance(0.016)
	var a := _load("dreamlike_reality")
	var b := _load("distorted_reality")
	_manager.apply_profile(_load("normal_reality"))
	_bridge.request_profile(a, 2.0)
	for i in 10:
		_bridge.advance(0.05)  # 0.5 秒，走到 25%
	var at_interrupt := _exposure()
	var interruptions_before := _bridge.interrupted_count()
	# 中途改主意：切到 b。起点应当是「此刻的画面」，而不是 a 或基线。
	_bridge.request_profile(b, 0.5)
	checks.expect(_bridge.interrupted_count() == interruptions_before + 1,
		"中断计数没有增加：%d → %d" % [interruptions_before, _bridge.interrupted_count()])
	_bridge.advance(0.001)
	checks.expect(absf(_exposure() - at_interrupt) < absf(a.post.tonemap_exposure - at_interrupt),
		"中断后的第一帧跳回了旧起点附近：%f（中断处 %f）" % [_exposure(), at_interrupt])
	# 半秒后到 b。
	for i in 10:
		_bridge.advance(0.05)
	checks.expect(is_equal_approx(_exposure(), b.post.tonemap_exposure),
		"中断后的过渡终点不是 b：%f ≠ %f" % [_exposure(), b.post.tonemap_exposure])
	checks.expect(_bridge.describe()["target"] == b.profile_id, "describe() 的目标不是 b")


func _check_rapid_chain() -> void:
	_manager.restore_baseline()
	_bridge.advance(0.016)
	# 连续三次快速切换：每帧都换目标，模拟「剧情被反复打断」。
	var ids := ["unstable_memory", "dreamlike_reality", "psychological_pressure", "distorted_reality"]
	var previous := _exposure()
	var max_jump := 0.0
	var interruptions := _bridge.interrupted_count()
	for round in 6:
		_bridge.request_profile(_load(ids[round % ids.size()]), 1.0)
		for step in 3:
			_bridge.advance(0.033)
			var jump := absf(_exposure() - previous)
			if jump > max_jump:
				max_jump = jump
				print("::error::PROBE jump %.4f round %d step %d from %.4f to %.4f target %s" % [
					jump, round, step, previous, _exposure(), _bridge.describe()])
			previous = _exposure()
	checks.expect(_bridge.interrupted_count() >= interruptions + 5, "连发切换没有记录中断")
	# 任何一帧的跳变都不应超过「一次完整过渡的跨度」——否则就是叠加了两份插值。
	checks.expect(max_jump < 0.35, "连发切换出现大跳：%f（疑似两份 Profile 叠加）" % max_jump)
	print("::error::PROBE max_jump %f interruptions_delta %d" % [max_jump, _bridge.interrupted_count() - interruptions])
	# 结束后停在最后一个目标上。
	for i in 40:
		_bridge.advance(0.05)
	checks.expect(not _bridge.is_transitioning(), "连发之后过渡没有结束")
	print("::error::PROBE end exposure %f target %f last_request %s profile_id %s describe %s" % [
		_exposure(), _load("distorted_reality").post.tonemap_exposure, ids[5 % ids.size()],
		String(_manager.current_profile_id()), str(_bridge.describe())])
	# 最后一次请求是 ids[5 % ids.size()]（6 轮 × 每轮 4 个中的第 6 个 = 下标 5 → 1），
	# 断言要与请求本身一致，而不是写死数组末尾那一项。
	var last_requested: StringName = StringName(ids[5 % ids.size()])
	checks.expect(_manager.current_profile_id() == last_requested,
		"连发之后停在 %s，期望最后一次请求的 %s" % [_manager.current_profile_id(), last_requested])


func _check_pulse() -> void:
	_manager.apply_profile(_load("normal_reality"))
	_bridge.advance(0.016)
	checks.expect(is_zero_approx(_bridge.pulse_strength()), "静止状态下脉冲不为 0")
	_bridge.pulse(0.8, 1.0)
	checks.expect(is_equal_approx(_bridge.pulse_strength(), 0.8), "脉冲峰值不等于请求值")
	_bridge.advance(0.5)
	checks.expect(absf(_bridge.pulse_strength() - 0.4) < 0.01, "1 秒脉冲在 0.5 秒处应为 0.4，实际 %f" % _bridge.pulse_strength())
	_bridge.advance(0.6)
	checks.expect(is_zero_approx(_bridge.pulse_strength()), "脉冲结束后没有精确归零：%f" % _bridge.pulse_strength())
	# 脉冲不改变 Profile 本身。
	checks.expect(_manager.current_profile_id() == &"normal_reality", "脉冲改变了当前 Profile")
	# 两次脉冲不累积：第二次的峰值就是峰值，不是两次相加。
	_bridge.pulse(0.5, 1.0)
	_bridge.advance(0.2)
	_bridge.pulse(0.5, 1.0)
	checks.expect(_bridge.pulse_strength() <= 0.5 + 0.001, "脉冲开始叠加：%f" % _bridge.pulse_strength())


func _check_restore() -> void:
	_manager.apply_profile(_load("dreamlike_reality"))
	_bridge.advance(0.016)
	var baseline_exposure := 1.0  # `_build_room()` 里的原值
	checks.expect(_bridge.restore(0.4), "restore 被拒绝")
	checks.expect(_bridge.is_transitioning(), "restore 没有进入过渡")
	for i in 10:
		_bridge.advance(0.05)
	checks.expect(not _bridge.is_transitioning(), "restore 过渡没有结束")
	checks.expect(is_equal_approx(_exposure(), baseline_exposure),
		"restore 之后曝光不是基线值：%f ≠ %f" % [_exposure(), baseline_exposure])
	checks.expect(_manager.current_profile_id() == &"", "restore 之后仍有 Profile")
	checks.expect(_bridge.describe()["target"] == &"", "restore 之后 describe() 的目标不为空")


func _check_instant_and_freeze() -> void:
	# 0 秒 = 立即切换，不进入过渡。
	_bridge.request_profile(_load("distorted_reality"), 0.0)
	checks.expect(not _bridge.is_transitioning(), "0 秒请求仍然进入过渡")
	checks.expect(_manager.current_profile_id() == &"distorted_reality", "0 秒请求没有立刻应用")
	# freeze：停在当前画面，不跳向目标。
	_bridge.request_profile(_load("dreamlike_reality"), 2.0)
	_bridge.advance(0.4)
	var frozen := _exposure()
	_bridge.freeze()
	checks.expect(not _bridge.is_transitioning(), "freeze 之后仍在过渡")
	_bridge.advance(0.3)
	checks.expect(is_equal_approx(_exposure(), frozen), "freeze 之后画面继续变化：%f ≠ %f" % [_exposure(), frozen])
	_manager.restore_baseline()


func _check_decoupling() -> void:
	# 解耦断言看的是**代码**，不是运行时有没有这个 autoload：`GameState` 是 project.godot
	# 里的 autoload，任何一次 `--script` 运行都会把它挂在 root 上（哪怕测试一个剧情都不碰）。
	# 所以这里不断言「root 下没有 GameState」——那是永远不成立的；真正要证明的是渲染层
	# 的代码里没有一个剧情符号，以及这条路整段跑完都没有人去取它。
	for owner_name in ["rendering_manager.gd", "narrative_render_bridge.gd"]:
		var text := FileAccess.get_file_as_string("res://scripts/rendering/" + owner_name)
		for symbol in ["GameState", "NarrativeState", "StoryFlags", "DialogueManager"]:
			checks.expect(not text.contains(symbol), "%s 引用了剧情符号：%s" % [owner_name, symbol])
	var script := FileAccess.get_file_as_string("res://scripts/rendering/narrative_render_bridge.gd")
	checks.expect(not script.contains("preload(\"res://scripts/world"), "narrative_render_bridge.gd 预加载了 scripts/world")
