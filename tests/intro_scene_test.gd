extends SceneTree
## Headless test for the Disco Elysium-style black-screen opening sequence (`IntroScene`),
## verifying data integrity, audio hook placeholders, low-pass filter sweep, keyboard/mouse
## stepping, Skip button behavior, and the synchronous white-flash handoff into `q_wake`.

const Harness = preload("res://tests/test_harness.gd")
const INTRO_SCENE := "res://scenes/ui/intro_scene.tscn"
const MAIN_SCENE := "res://scenes/main/main.tscn"
const DATA_PATH := "res://data/story/intro_sequence.json"

const EXPECTED_EVENTS: Array[StringName] = [
	&"thud_and_slam",
	&"marbles_rolling",
	&"chair_and_sweep",
	&"tinnitus_fade_in",
	&"door_slam_and_heels",
	&"muffle_audio_lowpass",
	&"wake_up_knock_loop",
]

const EXPECTED_TRANSITION_LINE := "醒醒。刚才睡得挺爽啊？"

var _checks := Harness.Checker.new()


func _initialize() -> void:
	Harness.arm_watchdog(self, 120.0, "intro_scene_test.gd")
	call_deferred("_run")


func _run() -> void:
	var autoloads := Harness.ensure_state_autoloads(self)
	if autoloads["game_state"] == null or autoloads["narrative_state"] == null:
		Harness.finish(self, ["State autoloads are unavailable."], "")
		return
	var loc := Harness.ensure_autoload(self, "Loc", "res://scripts/i18n/loc.gd")
	var settings := Harness.ensure_autoload(self, "Settings", "res://scripts/autoload/settings_manager.gd")
	var session := Harness.ensure_autoload(self, "Session", "res://scripts/ui/game_session.gd")
	if settings != null:
		settings.call("reset_to_defaults")
	if loc != null:
		loc.call("set_locale", "zh-CN")
	Harness.clear_session_state(self)

	_check_data_file()
	await _check_intro_playback_and_events()
	await _check_climax_flash_handoff(session)
	await _check_skip_handoff(session)

	if current_scene != null and is_instance_valid(current_scene):
		current_scene.queue_free()
		await process_frame
		await process_frame
	Harness.clear_session_state(self)
	Harness.finish(
		self, _checks.failures,
		"IntroScene data, audio hooks, low-pass muffle, input stepping, skip, and white-flash handoff to q_wake verified."
	)


func _check_data_file() -> void:
	_checks.expect(FileAccess.file_exists(DATA_PATH), "Missing intro sequence JSON at %s." % DATA_PATH)
	var file := FileAccess.open(DATA_PATH, FileAccess.READ)
	if file == null:
		_checks.fail("Failed to open %s." % DATA_PATH)
		return
	var parsed: Variant = JSON.parse_string(file.get_as_text())
	file.close()
	if not (parsed is Dictionary):
		_checks.fail("Root JSON in %s must be a Dictionary." % DATA_PATH)
		return
	var data := parsed as Dictionary
	var segments: Variant = data.get("segments", [])
	if not (segments is Array):
		_checks.fail("'segments' must be an Array in %s." % DATA_PATH)
		return
	var seg_list := segments as Array
	_checks.expect(seg_list.size() == 11, "Expected 11 intro segments, got %d." % seg_list.size())
	var line_meta: Dictionary = data.get("transition_line", {})
	_checks.expect(
		String(line_meta.get("text", "")) == EXPECTED_TRANSITION_LINE,
		"transition_line text mismatch: %s" % str(line_meta.get("text", ""))
	)
	var seen_events: Dictionary = {}
	for i in seg_list.size():
		var seg: Dictionary = seg_list[i]
		_checks.expect(not String(seg.get("text", "")).is_empty(), "Segment %d has empty text." % i)
		for ev: Variant in seg.get("events", []):
			seen_events[StringName(String(ev))] = true
	for ev_name: StringName in EXPECTED_EVENTS:
		_checks.expect(seen_events.has(ev_name), "Data file missing expected event '%s'." % String(ev_name))


func _check_intro_playback_and_events() -> void:
	var err := change_scene_to_file(INTRO_SCENE)
	_checks.expect(err == OK, "Failed to change scene to IntroScene (error %d)." % err)
	if not await Harness.wait_until(func() -> bool: return current_scene is IntroScene, 5.0):
		_checks.fail("IntroScene did not become current_scene.")
		return

	var intro := current_scene as IntroScene
	intro.auto_transition = false
	intro.lowpass_tween_seconds = 0.08
	intro.climax_knock_delay = 0.04
	intro.flash_in_seconds = 0.04
	intro.flash_hold_seconds = 0.02

	_checks.expect(intro.get_segment_count() == 11, "IntroScene loaded %d segments, expected 11." % intro.get_segment_count())
	_checks.expect(intro.get_current_index() == 0, "IntroScene should start at segment 0.")
	_checks.expect(intro.is_revealing(), "First segment should begin in revealing state.")

	# Audio players exist and use IntroSFX (or SFX/Master fallback).
	for ev_name: StringName in IntroScene.AUDIO_NODE_MAP:
		var player := intro.get_audio_player(ev_name)
		_checks.expect(player != null, "Missing AudioStreamPlayer for event '%s'." % String(ev_name))
		if player != null:
			_checks.expect(
				player.bus == &"IntroSFX" or player.bus == &"SFX" or player.bus == &"Master",
				"AudioStreamPlayer for '%s' uses unexpected bus '%s'." % [String(ev_name), String(player.bus)]
			)

	var seen_signals: Array[StringName] = []
	intro.intro_event.connect(func(ev: StringName) -> void: seen_signals.append(ev))

	# First Space completes typing reveal without advancing the segment index.
	_send_key(KEY_SPACE)
	await process_frame
	_checks.expect(not intro.is_revealing(), "Space did not finish revealing segment 0.")
	_checks.expect(intro.get_current_index() == 0, "Completing reveal should stay on segment 0.")

	# Second Space advances to segment 1.
	_send_key(KEY_SPACE)
	await process_frame
	_checks.expect(intro.get_current_index() == 1, "Second Space did not advance to segment 1.")

	# Enter completes reveal, left click advances to segment 2.
	_send_key(KEY_ENTER)
	await process_frame
	_checks.expect(not intro.is_revealing(), "Enter did not finish revealing segment 1.")
	_send_left_click(Vector2(300.0, 300.0))
	await process_frame
	_checks.expect(intro.get_current_index() == 2, "Left click did not advance to segment 2.")

	# Walk through remaining segments up to the end (segment 10).
	for _step in 32:
		if intro.get_current_index() == 10 and not intro.is_revealing():
			break
		intro.advance_or_complete()
		await process_frame
		if intro.get_current_index() == 9:
			# Wait for low-pass filter sweep to finish once muffle fires.
			await Harness.wait_until(
				func() -> bool:
					var hz := intro.get_lowpass_cutoff_hz()
					return intro.is_lowpass_enabled() and hz >= 400.0 and hz <= 600.0,
				2.0
			)
			_checks.expect(intro.is_lowpass_enabled(), "Low-pass filter was not enabled by muffle_audio_lowpass.")
			var cutoff := intro.get_lowpass_cutoff_hz()
			_checks.expect(
				cutoff >= 400.0 and cutoff <= 600.0,
				"Low-pass cutoff %.1f Hz is outside [400, 600] Hz." % cutoff
			)

	_checks.expect(intro.get_current_index() == 10, "Did not reach final segment 10 (at %d)." % intro.get_current_index())
	for ev_name: StringName in EXPECTED_EVENTS:
		_checks.expect(
			seen_signals.has(ev_name),
			"Signal intro_event was not emitted for '%s' (got %s)." % [String(ev_name), str(seen_signals)]
		)

	# Trigger climax transition and confirm filter resets cleanly and signal fires.
	var finished_flags := {"done": false, "skipped": true}
	intro.intro_finished.connect(func(skipped: bool) -> void:
		finished_flags["done"] = true
		finished_flags["skipped"] = skipped
	)
	intro.advance_or_complete()
	_checks.expect(
		await Harness.wait_until(func() -> bool: return bool(finished_flags["done"]), 3.0),
		"Climax transition did not emit intro_finished(false)."
	)
	_checks.expect(not bool(finished_flags["skipped"]), "Climax transition should report skipped=false.")
	_checks.expect(not intro.is_lowpass_enabled(), "Low-pass filter stayed enabled after climax transition.")
	_checks.expect(intro.get_lowpass_cutoff_hz() >= 20000.0, "Low-pass cutoff was not restored after climax.")


func _check_climax_flash_handoff(session: Node) -> void:
	Harness.clear_session_state(self)
	var err := change_scene_to_file(INTRO_SCENE)
	_checks.expect(err == OK, "Failed to reload IntroScene for handoff test.")
	if not await Harness.wait_until(func() -> bool: return current_scene is IntroScene, 5.0):
		_checks.fail("IntroScene did not reload for handoff test.")
		return

	var intro := current_scene as IntroScene
	intro.lowpass_tween_seconds = 0.05
	intro.climax_knock_delay = 0.02
	intro.flash_in_seconds = 0.02
	intro.flash_hold_seconds = 0.01

	# Advance past segment 10 into real white-flash handoff to main.tscn.
	for _i in 30:
		intro.advance_or_complete()
		if intro.is_transitioning():
			break
		await process_frame

	_checks.expect(
		await Harness.wait_until(
			func() -> bool: return current_scene != null and current_scene.scene_file_path == MAIN_SCENE,
			8.0
		),
		"Climax flash did not transition to %s." % MAIN_SCENE
	)
	if current_scene == null or current_scene.scene_file_path != MAIN_SCENE:
		return

	var main := current_scene
	var dialogue := main.get_node_or_null(^"DialogueController") as DialogueController
	_checks.expect(dialogue != null, "Main scene missing DialogueController.")
	if dialogue == null:
		return
	var got_line := await Harness.wait_until(
		func() -> bool:
			var line := dialogue.get_current_line()
			return dialogue.is_busy() and not String(line.get("text", "")).is_empty(),
		5.0
	)
	_checks.expect(got_line, "Classroom did not open Q's first line immediately after the white flash.")
	if got_line:
		var line := dialogue.get_current_line()
		_checks.expect(
			String(line.get("text", "")) == EXPECTED_TRANSITION_LINE,
			"Opening classroom line was '%s', expected '%s'." % [String(line.get("text", "")), EXPECTED_TRANSITION_LINE]
		)
	if session != null:
		_checks.expect(not bool(session.call("consume_intro_flash")), "Pending intro flash flag was not consumed.")


func _check_skip_handoff(session: Node) -> void:
	Harness.clear_session_state(self)
	if current_scene != null and is_instance_valid(current_scene):
		var director := current_scene.get_node_or_null(^"OpeningSequence")
		if director != null:
			director.set("autosave_enabled", false)
		current_scene.queue_free()
		await process_frame
		await process_frame

	var err := change_scene_to_file(INTRO_SCENE)
	_checks.expect(err == OK, "Failed to reload IntroScene for skip test.")
	if not await Harness.wait_until(func() -> bool: return current_scene is IntroScene, 5.0):
		_checks.fail("IntroScene did not reload for skip test.")
		return

	var intro := current_scene as IntroScene
	var skip_btn := intro.get_skip_button()
	_checks.expect(skip_btn != null, "IntroScene is missing its Skip button.")
	_checks.expect(skip_btn.focus_mode == Control.FOCUS_NONE, "Skip button must not steal Space/Enter focus.")
	_checks.expect(skip_btn.modulate.a < 0.5, "Skip button should stay low-opacity at rest (alpha=%.2f)." % skip_btn.modulate.a)

	var skipped := {"done": false, "value": false}
	intro.intro_finished.connect(func(flag: bool) -> void:
		skipped["done"] = true
		skipped["value"] = flag
	)
	skip_btn.pressed.emit()
	_checks.expect(bool(skipped["done"]) and bool(skipped["value"]), "Skip did not emit intro_finished(true).")
	_checks.expect(
		await Harness.wait_until(
			func() -> bool: return current_scene != null and current_scene.scene_file_path == MAIN_SCENE,
			8.0
		),
		"Skip button did not transition to %s." % MAIN_SCENE
	)
	if session != null:
		_checks.expect(not bool(session.call("consume_intro_flash")), "Skip should not arm the climax white flash.")


func _send_key(keycode: Key) -> void:
	var ev := InputEventKey.new()
	ev.pressed = true
	ev.keycode = keycode
	ev.physical_keycode = keycode
	root.push_input(ev, true)


func _send_left_click(pos: Vector2) -> void:
	var ev := InputEventMouseButton.new()
	ev.button_index = MOUSE_BUTTON_LEFT
	ev.pressed = true
	ev.position = pos
	ev.global_position = pos
	root.push_input(ev, true)
