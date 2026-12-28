extends SceneTree
## Headless tests for WorldBarkSystem (lifecycle, eviction, overlap relaxation,
## behind-camera culling) and InteractionCalloutDirector (verb tags, visited
## state, hysteresis anti-jitter, and interaction intent buffer).

var _failures: Array[String] = []


func _assert(cond: bool, msg: String) -> void:
	if not cond:
		_failures.append(msg)
		push_error("FAIL: " + msg)


func _initialize() -> void:
	call_deferred("_run")


func _run() -> void:
	_test_bark_lifecycle_and_eviction()
	_test_bark_overlap_relaxation_and_clamping()
	await _test_bark_behind_camera_culling()
	_test_callout_descriptor_and_visited()
	_test_hysteresis_and_intent_buffer()
	if _failures.is_empty():
		print("PASS: world_bark_and_callout_test")
		quit(0)
	else:
		print("world_bark_and_callout_test: FAIL (%d)" % _failures.size())
		quit(1)


func _test_bark_lifecycle_and_eviction() -> void:
	var barks := WorldBarkSystem.new()
	barks.set_viewport_size_override(Vector2(1280.0, 720.0))

	var empty_id := barks.show_bark("   ", Vector3.ZERO)
	_assert(empty_id.is_empty(), "blank bark text is ignored")

	var id1 := barks.show_bark("Rain on the awning.", Vector3(0, 1, -4), WorldBarkSystem.BarkKind.NARRATION_FLOAT, "", Palette.PAPER, 2.0, 1)
	_assert(not id1.is_empty(), "valid bark returns id")
	_assert(barks.get_active_count() == 1, "active count == 1")

	# Step into hold phase -> alpha reaches 1.0
	barks.step_for_test(0.5)
	var active := barks.get_active_barks()
	_assert(is_equal_approx(float(active[0]["alpha"]), 1.0), "alpha == 1.0 during hold")

	# Spawn 4 more barks -> capped at MAX_CONCURRENT_BARKS (4)
	for i in 4:
		barks.show_bark("Bark %d" % i, Vector3(float(i), 1, -4), WorldBarkSystem.BarkKind.NPC_BARK, "NPC", Palette.LOOK_GREEN, 2.0, 2)
	_assert(
		barks.get_active_count() == WorldBarkSystem.MAX_CONCURRENT_BARKS,
		"concurrent barks capped at MAX_CONCURRENT_BARKS"
	)

	# Step past total_duration -> all expire cleanly
	barks.step_for_test(5.0)
	_assert(barks.get_active_count() == 0, "all barks expire after duration")
	barks.free()


func _test_bark_overlap_relaxation_and_clamping() -> void:
	var vp := Vector2(1280.0, 720.0)
	var overlapping: Array[Rect2] = [
		Rect2(Vector2(500.0, 300.0), Vector2(220.0, 50.0)),
		Rect2(Vector2(510.0, 305.0), Vector2(220.0, 50.0)),
	]
	var relaxed := WorldBarkSystem.relax_rects(overlapping, vp, WorldBarkSystem.SAFE_MARGIN)
	_assert(relaxed.size() == 2, "relax_rects preserves rect count")
	_assert(not relaxed[0].intersects(relaxed[1]), "relaxed bark rects no longer overlap")

	var offscreen := Rect2(Vector2(-50.0, 900.0), Vector2(200.0, 60.0))
	var clamped := WorldBarkSystem.clamp_rect_to_viewport(offscreen, vp, 18.0)
	_assert(clamped.position.x >= 18.0, "clamped left edge respects margin")
	_assert(clamped.end.y <= vp.y - 18.0 + 0.01, "clamped bottom edge respects margin")


func _test_bark_behind_camera_culling() -> void:
	var scene := Node3D.new()
	var cam := Camera3D.new()
	cam.position = Vector3(0.0, 1.5, 0.0)
	scene.add_child(cam)
	root.add_child(scene)
	cam.look_at(Vector3(0.0, 1.5, -10.0), Vector3.UP)

	var barks := WorldBarkSystem.new()
	barks.set_camera_override(cam)
	barks.set_viewport_size_override(Vector2(1280.0, 720.0))
	root.add_child(barks)
	await process_frame

	barks.show_bark("In front", Vector3(0.0, 0.0, -5.0), WorldBarkSystem.BarkKind.NPC_BARK)
	barks.show_bark("Behind camera", Vector3(0.0, 0.0, 8.0), WorldBarkSystem.BarkKind.NPC_BARK)
	barks.step_for_test(0.25)

	var states := barks.get_active_barks()
	_assert(states.size() == 2, "both barks tracked")
	_assert(bool(states[0]["visible_on_screen"]) == true, "front bark visible on screen")
	_assert(bool(states[1]["visible_on_screen"]) == false, "behind-camera bark culled")

	barks.clear_all()
	root.remove_child(barks)
	barks.free()
	root.remove_child(scene)
	scene.free()


func _test_callout_descriptor_and_visited() -> void:
	var state: Node = preload("res://scripts/autoload/game_state.gd").new()
	var prop := Interactable.new()
	prop.interact_id = &"desk_notice"
	prop.inspection_id = &"notice_board"
	prop.prompt_text = "Timetable"

	var d1 := InteractionCalloutDirector.describe_interactable(prop, state)
	_assert(d1.verb == InteractionCalloutDirector.VerbKind.LOOK, "inspection prop classifies as LOOK")
	_assert(not d1.visited, "fresh prop is not visited")
	_assert(d1.formatted_prompt == "[LOOK] Timetable", "fresh prompt formatted with [LOOK]")

	InteractionCalloutDirector.mark_visited(prop, state)
	var d2 := InteractionCalloutDirector.describe_interactable(prop, state)
	_assert(d2.visited, "marked prop reports visited == true")
	_assert(d2.formatted_prompt.contains("(seen)"), "visited prompt appends (seen)")

	var npc := Interactable.new()
	npc.interact_id = &"npc_q"
	npc.speaker_id = &"q"
	npc.prompt_text = "Q"
	var d_npc := InteractionCalloutDirector.describe_interactable(npc, state, "Talk to Q", true)
	_assert(d_npc.verb == InteractionCalloutDirector.VerbKind.TALK, "speaker prop classifies as TALK")
	_assert(d_npc.formatted_prompt.contains("[RETRY]"), "retryable check appends [RETRY]")
	_assert(d_npc.accent_color == Palette.WARN, "retryable check uses WARN accent")

	prop.free()
	npc.free()
	state.free()


func _test_hysteresis_and_intent_buffer() -> void:
	var dir := InteractionCalloutDirector.new(0.35, 0.18)

	var first := dir.select_best_candidate([
		{"id": &"desk", "distance": 1.2, "facing_dot": 0.9},
		{"id": &"window", "distance": 1.5, "facing_dot": 0.8},
	])
	_assert(first == &"desk", "initial closest aligned target is desk")

	# Window becomes marginally closer, but hysteresis keeps desk sticky (anti-jitter)
	var sticky := dir.select_best_candidate([
		{"id": &"desk", "distance": 1.35, "facing_dot": 0.85},
		{"id": &"window", "distance": 1.25, "facing_dot": 0.88},
	])
	_assert(sticky == &"desk", "hysteresis prevents flicker on near-tie")

	# Window becomes decisively closer and better aligned -> switches cleanly
	var switched := dir.select_best_candidate([
		{"id": &"desk", "distance": 2.4, "facing_dot": 0.2},
		{"id": &"window", "distance": 0.8, "facing_dot": 0.98},
	])
	_assert(switched == &"window", "decisive advantage switches target to window")

	# Intent buffer stays alive for 0.18s and expires after
	dir.buffer_interaction_intent(&"window")
	_assert(dir.has_buffered_intent(), "intent buffered")
	dir.step_buffer(0.10)
	_assert(not dir.consume_buffered_intent(&"desk"), "wrong target does not consume targeted intent")
	_assert(dir.consume_buffered_intent(&"window"), "matching target consumes intent")
	_assert(not dir.has_buffered_intent(), "consumed intent clears buffer")

	dir.buffer_interaction_intent()
	dir.step_buffer(0.25)
	_assert(not dir.has_buffered_intent(), "buffer expires cleanly past 0.18s")
