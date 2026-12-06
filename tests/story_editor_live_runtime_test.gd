extends SceneTree
## The #395 live runtime on the real classroom: a human-timing click (press, hold
## across frames, release) on the visible 「编辑」 must pause into the in-place text,
## F9 must survive twenty off/on cycles without a second instance or a heavier
## frame, and every conversation the store knows must keep its affordance honest -
## a visible button is a button that answers, and a line with nothing editable
## shows nothing dead. Events go through `root.push_input` at the control's own
## screen position - layer transform first, with the identity of that transform
## asserted rather than assumed - never through `pressed.emit()`.

const Harness := preload("res://tests/test_harness.gd")
const Main := preload("res://scenes/main/main.tscn")
const StoryEditorEntry := preload("res://scripts/ui/story_editor_entry.gd")
const MobileLayout := preload("res://scripts/ui/mobile_layout.gd")
const Store := preload("res://scripts/story_editor/draft_store.gd")
const SAME := &"st_reciting"
const OPTION := &"wait"
const CONVERSATION := &"student"
const CHAPTER := "prologue"
const CYCLES := 20

var _check := Harness.Checker.new()
var _world: Node
var _controller: DialogueController
var _runtime: DialogueRuntime
var _panel: DialoguePanel
var _editor: Node
var _trace: Array[String] = []


func _initialize() -> void:
	Harness.arm_watchdog(self, 300.0, "story_editor_live_runtime_test.gd")
	call_deferred("_run")


func _run() -> void:
	var arguments := OS.get_cmdline_user_args()
	var dev_run := "--dev-run" in arguments
	var profile := OS.get_environment("XDG_DATA_HOME")
	if not _check.expect(
		profile.is_absolute_path() and OS.get_user_data_dir().begins_with(profile + "/")
			and dev_run,
		"Use an isolated test data directory and the --dev-run seam"
	):
		Harness.finish(self, _check.failures, "")
		return
	Harness.ensure_state_autoloads(self)
	Harness.clear_session_state(self)
	var loc := Harness.ensure_autoload(self, "Loc", "res://scripts/i18n/loc.gd")
	loc.call("set_locale", "zh-CN")
	var settings := Harness.ensure_autoload(
		self, "Settings", "res://scripts/autoload/settings_manager.gd"
	)
	var session := Harness.ensure_autoload(self, "Session", "res://scripts/ui/game_session.gd")
	if not _check.expect(
		session != null and bool(session.call("is_processing_shortcut_input")),
		"The owner of F9 is not receiving shortcut input"
	):
		Harness.finish(self, _check.failures, "")
		return
	# The scripted harness speaks as a player's copy until the window seam says
	# otherwise - the same rule `tests/authoring_live_classroom_test.gd` uses.
	StoryEditorEntry.window_forced = 1
	settings.call("set_story_editor_enabled", true)
	await _boot()
	if not _check.expect(
		await Harness.wait_until(
			func() -> bool:
				return root.has_node(^"StoryEditor") and _world.has_node(^"LiveStoryEditor") \
					and _world.has_node(^"AuthorOverlay"),
			6.0
		),
		"The development window did not install the live editor"
	):
		Harness.finish(self, _check.failures, "")
		return
	_editor = _world.get_node(^"LiveStoryEditor")
	if not await _start_student():
		Harness.finish(self, _check.failures, "")
		return

	Harness.stage = "steady frame with the mode on"
	var affordance := _affordance()
	var on_before := _counter(affordance, "applies")
	var on_us := await _measure_frames("mode-on steady")
	_check.expect(
		_counter(affordance, "applies") == on_before,
		"The steady line re-applied the affordance every frame (%d applies over the window)"
			% (_counter(affordance, "applies") - on_before)
	)
	print(
		(
			"PERF mode-on steady: %.0f µs/frame (%.1f fps), affordance applies=%d polls=%d"
			% [
				on_us,
				1000000.0 / maxf(on_us, 1.0),
				_counter(affordance, "applies"),
				_counter(affordance, "polls"),
			]
		)
	)

	Harness.stage = "human-timing clicks through the input dispatch"
	if not await _verify_body_click_advances():
		Harness.finish(self, _check.failures, "")
		return
	if not await _verify_line_click_edits():
		Harness.finish(self, _check.failures, "")
		return
	if not await _verify_touch_click_edits():
		Harness.finish(self, _check.failures, "")
		return
	if not await _verify_plus_click_opens_round():
		Harness.finish(self, _check.failures, "")
		return
	if not await _verify_choice_text_click():
		Harness.finish(self, _check.failures, "")
		return
	if not await _verify_choice_text_conflict():
		Harness.finish(self, _check.failures, "")
		return
	if not await _verify_choice_text_keep_resume():
		Harness.finish(self, _check.failures, "")
		return
	if not await _verify_back_to_previous_line():
		Harness.finish(self, _check.failures, "")
		return

	Harness.stage = "F9 off measures the bare game"
	_f9()
	if not await _wait_release("F9 off before the cycle count"):
		Harness.finish(self, _check.failures, "")
		return
	var off_us := await _measure_frames("mode-off")
	print(
		(
			"PERF mode-off: %.0f µs/frame (%.1f fps)"
			% [off_us, 1000000.0 / maxf(off_us, 1.0)]
		)
	)
	_f9()
	if not await _wait_install("F9 on before the cycle count"):
		Harness.finish(self, _check.failures, "")
		return

	Harness.stage = "twenty F9 cycles without a second instance"
	var baselines := _instance_baselines()
	print("INSTANCES baseline on: %s" % str(baselines))
	for cycle in CYCLES:
		_f9()
		if not await _wait_release("F9 cycle %d off" % (cycle + 1)):
			return
		_check_off_counts(baselines, cycle)
		_f9()
		if not await _wait_install("F9 cycle %d on" % (cycle + 1)):
			return
		_check_on_counts(baselines, cycle)
		if cycle == 9:
			if not await _verify_line_click_edits():
				return
			_editor = _world.get_node(^"LiveStoryEditor")

	Harness.stage = "frame cost after the cycles"
	_editor = _world.get_node(^"LiveStoryEditor")
	affordance = _affordance()
	var after_before := _counter(affordance, "applies")
	var after_us := await _measure_frames("mode-on after cycles")
	print(
		(
			"PERF mode-on after %d toggles: %.0f µs/frame (%.1f fps), affordance applies=%d polls=%d"
			% [
				CYCLES,
				after_us,
				1000000.0 / maxf(after_us, 1.0),
				_counter(affordance, "applies") - after_before,
				_counter(affordance, "polls"),
			]
		)
	)
	_check.expect(
		_counter(affordance, "applies") == after_before,
		"The line re-applied the affordance every frame after the cycles (%d applies)"
			% (_counter(affordance, "applies") - after_before)
	)
	_check.expect(
		after_us <= on_us * 1.5 + 2000.0,
		"Frame cost grew from %.0f µs to %.0f µs across %d toggles"
			% [on_us, after_us, CYCLES]
	)
	print(
		(
			"PERF comparison off=%.0f on=%.0f after=%d toggles: %.0f (µs/frame)"
			% [off_us, on_us, CYCLES, after_us]
		)
	)

	Harness.stage = "F9 while editing keeps and restores the unsaved input"
	if not await _verify_editing_close_edge():
		return
	if not await _verify_rapid_toggles():
		return

	Harness.stage = "every conversation keeps its affordance honest"
	# The click phases left the classroom conversation active at its hub; a start
	# needs an idle controller, so walk it out the way a reader would.
	await _finish_active_conversation()
	await _sweep_conversations()
	# The final phase needs a line on screen again, the way a reader returns to
	# the classroom after reading everything else.
	if _controller.is_busy():
		await _finish_active_conversation()
	if _check.expect(
		_controller.play_conversation(CONVERSATION),
		"The classroom could not be reopened after the sweep"
	):
		await _check.expect(
			await Harness.wait_until(
				func() -> bool:
					return _controller.has_pending_choices() and not _panel._layout_dirty,
				4.0
			),
			"The classroom did not settle after the sweep"
		)

	Harness.stage = "a release still finishing when the scene boundary arrives"
	await _verify_pending_release_across_scene_boundary()

	StoryEditorEntry.window_forced = -1
	paused = false
	_world.queue_free()
	await process_frame
	Harness.finish(
		self,
		_check.failures,
		(
			"live runtime: human-timing clicks open the in-place edit, F9 survives %d cycles "
			+ "without growth, and every conversation keeps its affordance honest"
		) % CYCLES
	)


func _boot() -> void:
	_world = Main.instantiate()
	var opening := _world.get_node(^"OpeningSequence") as OpeningSequence
	opening.autostart = false
	root.add_child(_world)
	current_scene = _world
	opening.allow_player_control()
	_world.get_node(^"InnerVoiceDirector").set_process(false)
	var ui := _world.get_node(^"GameUI") as GameUI
	ui.fade.set_clear()
	_controller = _world.get_node(^"DialogueController") as DialogueController
	_runtime = _controller.get_runtime()
	_panel = ui.dialogue_panel
	if DisplayServer.get_name() == "headless":
		root.size = Vector2i(1600, 900)
	scene_changed.emit()
	await process_frame


func _start_student() -> bool:
	if not _check.expect(
		_world.get_node(^"LocationHost") != null, "The classroom has no location host"
	):
		return false
	var host := _world.get_node(^"LocationHost") as LocationHost
	var student := host.get_current().find_interactable(&"student_talk")
	if not _check.expect(student != null, "The seated classroom student is missing"):
		return false
	var interaction := _world.get_node(^"Player/InteractionController") as InteractionController
	interaction.request_activation(student)
	return _check.expect(
		await Harness.wait_until(
			func() -> bool:
				return _runtime.get_current_node_id() == SAME \
					and _controller.has_pending_choices() and not _panel._layout_dirty,
			6.0
		),
		"Real seated-student choices did not appear"
	)


# --- The click under test ------------------------------------------------------


## The control's own centre through its own layer to the window - the transform
## input lives in - with the identity of that transform asserted, not assumed.
func _screen_point(control: Control) -> Vector2:
	var through_layer := control.get_global_transform_with_canvas() * (control.size * 0.5)
	var naive := control.get_global_rect().get_center()
	_check.expect(
		(through_layer - naive).length() <= 1.0,
		"Layer transforms diverged for %s: layer-aware %s vs global rect %s"
			% [control.name, str(through_layer), str(naive)]
	)
	_check.expect(
		control.get_global_rect().has_point(through_layer),
		"%s's visible rectangle does not contain its own layer-aware centre" % control.name
	)
	return through_layer


## A human press: down, held across whole frames (the closed editor's `_process`
## runs in every one of them), then up. A click that only exists inside one frame
## is not the click anybody makes.
func _human_click(control: Control, hold_frames: int = 3) -> void:
	var point := _screen_point(control)
	_trace.append(
		(
			"hit=%s rect=%s visible=%s"
			% [str(point), str(control.get_global_rect()), str(control.is_visible_in_tree())]
		)
	)
	_mouse(point, true)
	for index in hold_frames:
		await process_frame
	_mouse(point, false)
	await process_frame


func _mouse(point: Vector2, down: bool, touch: bool = false) -> void:
	var event := InputEventMouseButton.new()
	event.button_index = MOUSE_BUTTON_LEFT
	event.position = point
	event.pressed = down
	if touch:
		event.device = InputEvent.DEVICE_ID_EMULATION
	root.push_input(event, true)


func _f9() -> void:
	var key := InputEventKey.new()
	key.keycode = KEY_F9
	key.physical_keycode = KEY_F9
	key.pressed = true
	root.push_input(key, true)
	_check.expect(root.is_input_handled(), "The story-editor key was left to the game")


func _affordance() -> Node:
	return _editor.find_child("LineAffordanceLayer", true, false)


func _counter(node: Node, property: String) -> int:
	if node == null or not (property in node):
		return -1
	return int(node.get(property))


## Click the words, not the corner control: on a settled line without choices the
## story must advance and nothing may pause - the other half of "click edit = edit,
## click body = normal advance", at the same human timing the edit click uses.
func _verify_body_click_advances() -> bool:
	Harness.stage = "a human click on the words advances the line"
	# Walk off the hub onto a plain line, the way a reader does: pick the leaving
	# option, let its line settle, then click the words themselves.
	var leave := _runtime.get_available_choice_ids().find(&"leave")
	if not _check.expect(leave >= 0, "The classroom no longer offers the leaving option"):
		return false
	_controller.select_choice(leave)
	if not _check.expect(
		await Harness.wait_until(
			func() -> bool:
				return not _panel._layout_dirty and not _panel.is_revealing() \
					and not _controller.has_pending_choices(),
			4.0
		),
		"The line after the leaving option never settled"
	):
		return false
	var body := _panel.get_body_label()
	var before_node := _runtime.get_current_node_id()
	var before_steps := _runtime._steps
	_trace.clear()
	await _human_click(body, 3)
	_check.expect(
		not paused and not bool(_editor.call("is_editing")),
		"A plain click on the words paused the world (trace: %s)" % str(_trace)
	)
	_check.expect(
		_runtime.get_current_node_id() != before_node or _runtime._steps != before_steps,
		"A plain click on the words did not advance the story (trace: %s)" % str(_trace)
	)
	# Back to the hub line the rest of the checks read.
	if not _controller.play_conversation(CONVERSATION):
		_check.expect(false, "The classroom conversation could not be replayed")
		return false
	return _check.expect(
		await Harness.wait_until(
			func() -> bool:
				return _controller.has_pending_choices() and not _panel._layout_dirty,
			4.0
		),
		"The classroom did not return to its choices after the advancing click"
	)


## THE #395 click: press on the visible 「编辑」, hold across the frames where the
## closed editor's per-frame work runs, release - and the editor must be open with
## the in-place text on the line. Every hop the press has to survive is recorded
## before the press, so a failure says where the chain stopped instead of only
## that nothing happened.
func _verify_line_click_edits(close_after: bool = true) -> bool:
	Harness.stage = "a human click on 「编辑」 pauses into the in-place text"
	_editor = _world.get_node(^"LiveStoryEditor")
	var line_button := _editor.find_child("LineAffordance", true, false) as Button
	if not _check.expect(
		line_button != null and line_button.is_visible_in_tree(),
		"The presented line has no visible edit control"
	):
		return false
	var affordance := _affordance()
	var pressed_count := [0]
	var emitted_count := [0]
	var on_pressed := func() -> void: pressed_count[0] += 1
	var on_emitted := func() -> void: emitted_count[0] += 1
	line_button.pressed.connect(on_pressed)
	affordance.connect("line_edit_requested", on_emitted)
	_trace.clear()
	_trace.append(
		(
			"state=%s can_open=%s address=%s locale=%s blocked=%s"
			% [
				str(_editor.call("_affordance_state")),
				str(_editor.call("can_open")),
				str(_editor.call("_address")),
				str(L10n.current),
				str(_editor.get("store").get("blocked") if _editor.get("store") != null else "?"),
			]
		)
	)
	await _human_click(line_button, 3)
	var inline := _editor.find_child("InlineBody", true, false) as TextEdit
	var opened := paused and bool(_editor.call("is_editing")) and inline != null \
		and inline.is_visible_in_tree()
	_trace.append(
		(
			"pressed=%d emitted=%d opened=%s paused=%s editing=%s state_after=%s"
			% [
				pressed_count[0],
				emitted_count[0],
				str(opened),
				str(paused),
				str(bool(_editor.call("is_editing"))),
				str(_editor.call("_affordance_state")),
			]
		)
	)
	line_button.pressed.disconnect(on_pressed)
	affordance.disconnect("line_edit_requested", on_emitted)
	if not _check.expect(
		opened,
		"The visible 「编辑」 did not pause into the in-place text (trace: %s)" % str(_trace)
	):
		return false
	_check.expect(
		pressed_count[0] == 1 and emitted_count[0] == 1,
		"The edit chain did not fire exactly once (trace: %s)" % str(_trace)
	)
	if not close_after:
		return true
	# Close through the toolbar's own control, at the same human timing.
	var close := _editor.find_child("ContinueGame", true, false) as Button
	if not _check.expect(close != null and close.is_visible_in_tree(), "No way back to play"):
		return false
	await _human_click(close, 2)
	_check.expect(
		await Harness.wait_until(
			func() -> bool: return not paused and not bool(_editor.call("is_editing")),
			4.0
		),
		"Closing the in-place edit did not hand the world back"
	)
	return true


func _verify_touch_click_edits() -> bool:
	Harness.stage = "a human touch on 「编辑」 pauses into the in-place text"
	_editor = _world.get_node(^"LiveStoryEditor")
	var line_button := _editor.find_child("LineAffordance", true, false) as Button
	if not _check.expect(
		line_button != null and line_button.is_visible_in_tree(),
		"The presented line has no visible edit control for the touch path"
	):
		return false
	var point := _screen_point(line_button)
	_mouse(point, true, true)
	for index in 3:
		await process_frame
	_mouse(point, false, true)
	await process_frame
	var inline := _editor.find_child("InlineBody", true, false) as TextEdit
	if not _check.expect(
		paused and bool(_editor.call("is_editing")) and inline != null
			and inline.is_visible_in_tree(),
		"A human-timing touch on 「编辑」 did not pause into the in-place text"
	):
		return false
	_press("ContinueGame")
	_check.expect(
		await Harness.wait_until(
			func() -> bool: return not paused and not bool(_editor.call("is_editing")),
			4.0
		),
		"Closing after the touch did not hand the world back"
	)
	return true


func _verify_plus_click_opens_round() -> bool:
	Harness.stage = "a human click on an option's + opens that option's round"
	_editor = _world.get_node(^"LiveStoryEditor")
	var index := _runtime.get_available_choice_ids().find(OPTION)
	if not _check.expect(index >= 0, "The stable option is no longer offered"):
		return false
	_panel.reveal_choice(index)
	if not _check.expect(
		await Harness.wait_until(func() -> bool: return not _panel._layout_dirty, 4.0),
		"Choices did not settle for the + control"
	):
		return false
	var plus := _editor.find_child("RoundAffordance_" + String(OPTION), true, false) as Button
	if not _check.expect(plus != null and plus.is_visible_in_tree(), "The presented option has no + control"):
		return false
	var before_node := _runtime.get_current_node_id()
	_trace.clear()
	await _human_click(plus, 3)
	if not _check.expect(
		paused and _editor.find_child("ApplyRound", true, false) != null,
		"The + control did not pause into the next-round form (trace: %s)" % str(_trace)
	):
		return false
	_check.expect(
		_runtime.get_current_node_id() == before_node,
		"The + control entered the option instead of editing it"
	)
	_press("DiscardRound")
	_press("ContinueGame")
	return _check.expect(
		await Harness.wait_until(
			func() -> bool: return not paused and not bool(_editor.call("is_editing")),
			4.0
		),
		"Discarding the round did not hand the world back"
	)


## The layer's 「改」 on an option: one click pauses into the in-place text loaded with
## that option's own words, a blank write is refused like the line's, and a real
## rewrite redraws the option on screen without moving the runtime's cursor - the
## wording is the only thing that changed. The paused row's 「改字」 button is the
## same callable, asserted here while the editor holds the screen.
func _verify_choice_text_click() -> bool:
	Harness.stage = "a human click on an option's 改 rewrites that option's own words"
	_editor = _world.get_node(^"LiveStoryEditor")
	var index := _runtime.get_available_choice_ids().find(OPTION)
	if not _check.expect(index >= 0, "The stable option is no longer offered"):
		return false
	_panel.reveal_choice(index)
	if not _check.expect(
		await Harness.wait_until(func() -> bool: return not _panel._layout_dirty, 4.0),
		"Choices did not settle for the 改 control"
	):
		return false
	var wording := _editor.find_child("ChoiceTextAffordance_" + String(OPTION), true, false) as Button
	if not _check.expect(
		wording != null and wording.is_visible_in_tree(),
		"The presented option has no 改 control"
	):
		return false
	var store := _editor.get("store") as Store
	var before_node := _runtime.get_current_node_id()
	var before_words := String(
		store.call("editable_text", CHAPTER, CONVERSATION, String(before_node), String(OPTION))
	)
	_check.expect(not before_words.is_empty(), "The option's own words were not readable")
	# The option's identity is frozen: the same node and the same choice key, and the
	# same route out of it. A wording edit may change the words, never the target.
	var option_address := {
		"chapter": CHAPTER,
		"conversation": CONVERSATION,
		"node": String(before_node),
		"choice": String(OPTION),
	}
	var option_next := String(
		(store.call("round_anchor", option_address) as Dictionary).get("before", "")
	)
	_check.expect(not option_next.is_empty(), "The option's route was not readable")
	await _human_click(wording, 3)
	var body := _editor.find_child("InlineBody", true, false) as TextEdit
	if not _check.expect(
		paused and body != null and body.is_visible_in_tree(),
		"The 改 control did not pause into the option's own words"
	):
		return false
	_check.expect(
		body.text == before_words,
		"The inline entry did not start from the option's words:\n开始：%s\n选项：%s"
			% [body.text, before_words]
	)
	_check.expect(
		_panel.find_child("ChoiceTextEdit", true, false) != null,
		"The paused row lost its 「改字」 button"
	)
	body.text = "  \n"
	_press("ApplyLine")
	_check.expect(
		body.visible and String(
			store.call("editable_text", CHAPTER, CONVERSATION, String(before_node), String(OPTION))
		) == before_words,
		"Blank text replaced the option"
	)
	body.text = "现场改写的选项文字"
	_press("ApplyLine")
	if not _check.expect(
		not body.visible and String(
			store.call("editable_text", CHAPTER, CONVERSATION, String(before_node), String(OPTION))
		) == "现场改写的选项文字",
		"Applying did not write the option's own words"
	):
		return false
	_check.expect(
		index < _panel.get_choice_buttons().size()
			and String(_panel.get_choice_buttons()[index].text).contains("现场改写的选项文字"),
		"The option on screen was not redrawn with the new words"
	)
	_check.expect(
		_runtime.get_current_node_id() == before_node
			and _runtime.get_available_choice_ids().has(OPTION),
		"Rewriting wording advanced, reloaded, or dropped the route"
	)
	var next_after := String(
		(store.call("round_anchor", option_address) as Dictionary).get("before", "")
	)
	_check.expect(
		next_after == option_next,
		"Rewriting wording changed the option's route: %s -> %s" % [option_next, next_after]
	)
	_press("ContinueGame")
	return _check.expect(
		await Harness.wait_until(
			func() -> bool: return not paused and not bool(_editor.call("is_editing")), 4.0
		),
		"Closing after the rewrite did not hand the world back"
	)


## The paused 「改字」 entry's conflict guard: while the form holds the option's
## older words, another editor rewrites the row. Apply must refuse, keep the other
## editor's line, leave the stale draft in the form, and say 未应用 - never write a
## stale value over a newer one.
func _verify_choice_text_conflict() -> bool:
	Harness.stage = "an option's 改字 refuses to overwrite another editor's newer line"
	_editor = _world.get_node(^"LiveStoryEditor")
	var index := _runtime.get_available_choice_ids().find(OPTION)
	if not _check.expect(index >= 0, "The stable option is no longer offered"):
		return false
	_panel.reveal_choice(index)
	if not _check.expect(
		await Harness.wait_until(func() -> bool: return not _panel._layout_dirty, 4.0),
		"Choices did not settle for the conflict case"
	):
		return false
	var wording := _editor.find_child("ChoiceTextAffordance_" + String(OPTION), true, false) as Button
	if not _check.expect(
		wording != null and wording.is_visible_in_tree(),
		"The presented option has no 改 control"
	):
		return false
	await _human_click(wording, 3)
	var body := _editor.find_child("InlineBody", true, false) as TextEdit
	if not _check.expect(
		paused and body != null and body.is_visible_in_tree(),
		"The 改 control did not pause into the option's own words"
	):
		return false
	var store := _editor.get("store") as Store
	var node := String(_runtime.get_current_node_id())
	var stale := String(store.call("editable_text", CHAPTER, CONVERSATION, node, String(OPTION)))
	# Another editor rewrites the row while our form still holds the older text.
	store.call("set_text", CHAPTER, CONVERSATION, node, String(OPTION), "外部改写的选项原文")
	_press("ApplyLine")
	await process_frame
	_check.expect(
		body.visible and _editor.call("is_editing"),
		"The conflict closed the form instead of refusing"
	)
	_check.expect(
		String(store.call("editable_text", CHAPTER, CONVERSATION, node, String(OPTION)))
			== "外部改写的选项原文",
		"The refusal did not leave the other editor's line in place"
	)
	_check.expect(
		body.text == stale,
		"The form silently adopted the other editor's line: %s" % body.text
	)
	var status := _editor.find_child("Status", true, false) as Label
	_check.expect(
		status != null and status.text.contains("未应用"),
		"The refusal did not say the line was not applied: %s"
			% (status.text if status != null else "<none>")
	)
	_press("DiscardInput")
	await process_frame
	_check.expect(not body.visible, "The form stayed open after discarding")
	_press("ContinueGame")
	return _check.expect(
		await Harness.wait_until(
			func() -> bool: return not paused and not bool(_editor.call("is_editing")), 4.0
		),
		"Closing after the conflict did not hand the world back"
	)


## The paused 「改字」 entry's KeepLine keeps an unfinished choice edit across the
## editor closing, and ResumeInput brings the very same text back when it reopens.
## Nothing is written until Apply; Discard really clears the kept input.
func _verify_choice_text_keep_resume() -> bool:
	Harness.stage = "an unfinished choice edit survives closing and resumes on reopening"
	_editor = _world.get_node(^"LiveStoryEditor")
	var index := _runtime.get_available_choice_ids().find(OPTION)
	if not _check.expect(index >= 0, "The stable option is no longer offered"):
		return false
	_panel.reveal_choice(index)
	if not _check.expect(
		await Harness.wait_until(func() -> bool: return not _panel._layout_dirty, 4.0),
		"Choices did not settle for the keep case"
	):
		return false
	var wording := _editor.find_child("ChoiceTextAffordance_" + String(OPTION), true, false) as Button
	if not _check.expect(
		wording != null and wording.is_visible_in_tree(),
		"The presented option has no 改 control"
	):
		return false
	await _human_click(wording, 3)
	var body := _editor.find_child("InlineBody", true, false) as TextEdit
	if not _check.expect(
		paused and body != null and body.is_visible_in_tree(),
		"The 改 control did not pause into the option's own words"
	):
		return false
	var store := _editor.get("store") as Store
	var node := String(_runtime.get_current_node_id())
	var committed := String(store.call("editable_text", CHAPTER, CONVERSATION, node, String(OPTION)))
	body.text = "保留的选项输入"
	_press("KeepLine")
	await process_frame
	_check.expect(not body.visible, "Keep did not close the form")
	var kept := store.live_buffer
	_check.expect(
		String(kept.get("kind", "")) == "choice_text"
			and String(kept.get("text", "")) == "保留的选项输入",
		"Keep did not hold the choice input: %s" % kept
	)
	_check.expect(
		String(store.call("editable_text", CHAPTER, CONVERSATION, node, String(OPTION))) == committed,
		"Keep wrote the line before Apply"
	)
	_press("ContinueGame")
	if not _check.expect(
		await Harness.wait_until(
			func() -> bool: return not paused and not bool(_editor.call("is_editing")), 4.0
		),
		"Closing with a kept input did not hand the world back"
	):
		return false
	# Reopen: the toolbar offers ResumeInput, and it restores the very same text.
	if not _check.expect(_editor.call("open_editor"), "The live editor would not reopen"):
		return false
	var resume := _editor.find_child("ResumeInput", true, false) as Button
	if not _check.expect(
		resume != null and resume.visible,
		"ResumeInput is not offered for the kept choice input"
	):
		return false
	_press("ResumeInput")
	await process_frame
	body = _editor.find_child("InlineBody", true, false) as TextEdit
	if not _check.expect(
		body != null and body.visible and body.text == "保留的选项输入",
		"Resuming did not restore the kept choice text: %s"
			% (body.text if body != null else "<no form>")
	):
		return false
	_press("DiscardInput")
	await process_frame
	_check.expect(store.live_buffer.is_empty(), "Discard did not clear the kept input")
	_check.expect(
		String(store.call("editable_text", CHAPTER, CONVERSATION, node, String(OPTION))) == committed,
		"Discard changed the committed line"
	)
	_press("ContinueGame")
	return _check.expect(
		await Harness.wait_until(
			func() -> bool: return not paused and not bool(_editor.call("is_editing")), 4.0
		),
		"Closing after the discard did not hand the world back"
	)


## The live toolbar's 「上一句」: pick an option, walk the presentation back to the
## line behind it, refuse honestly at the first line, edit the returned line twice
## through the in-place form, and play forward again - then restore the hub this
## fixture's later stages read. The world is never rolled back; only the
## presentation cursor moves, so the assertions are about the cursor, the history
## tail and the text the author can reach again.
func _verify_back_to_previous_line() -> bool:
	Harness.stage = "「上一句」 walks back so an edited line can be edited again"
	_editor = _world.get_node(^"LiveStoryEditor")
	var wait_index := _runtime.get_available_choice_ids().find(OPTION)
	if not _check.expect(wait_index >= 0, "The stable option is no longer offered"):
		return false
	# Onto a plain line behind the hub, so there is somewhere to walk back to.
	_controller.select_choice(wait_index)
	if not _check.expect(
		await Harness.wait_until(
			func() -> bool:
				return _runtime.get_current_node_id() != SAME and not _panel._layout_dirty \
					and not _panel.is_revealing() and not _controller.has_pending_choices(),
			4.0
		),
		"The line behind the stable option never settled"
	):
		return false
	var history: Variant = _controller.get("_history")
	var before_back := int(history.call("size"))
	if not _check.expect(
		before_back >= 2, "Only %d line(s) on the record; nothing to walk back over" % before_back
	):
		return false
	if not _check.expect(_editor.call("open_editor"), "The live editor would not open"):
		return false
	var back_button := _editor.find_child("PreviousLine", true, false) as Button
	if not _check.expect(
		back_button != null and back_button.is_visible_in_tree(),
		"The toolbar offers no way back to the previous line"
	):
		return false
	_press("PreviousLine")
	_check.expect(
		_runtime.get_current_node_id() == SAME,
		"「上一句」 left the cursor on %s instead of the hub line" % str(_runtime.get_current_node_id())
	)
	_check.expect(
		String(_controller.get_current_line().get("node_id", "")) == String(SAME),
		"The presented line is not the one the cursor moved onto"
	)
	_check.expect(
		String(_panel.get_body_label().text)
			== String(_controller.get_current_line().get("text", "")),
		"The panel does not show the previous line's words"
	)
	_check.expect(
		int(history.call("size")) == before_back - 1,
		"Stepping back left %d history rows; the line on screen must not stay recorded"
			% int(history.call("size"))
	)
	# Keep walking: every press either steps further back or, at the very first
	# line this conversation ever presented, refuses and says so without moving.
	var status := _editor.find_child("Status", true, false) as Label
	var refused := false
	var presses := 0
	while not refused and presses <= before_back + 2:
		var before_step := _runtime.get_current_node_id()
		_press("PreviousLine")
		presses += 1
		if status != null and status.text.contains("第一句"):
			refused = true
			_check.expect(
				_runtime.get_current_node_id() == before_step,
				"A refused walk still moved the cursor to %s" % str(_runtime.get_current_node_id())
			)
			break
		_check.expect(
			_runtime.get_current_node_id() != before_step,
			"A walk that did not refuse also did not move (stuck on %s)" % str(before_step)
		)
	_check.expect(
		refused,
		"Walking back never reached the first line (%d presses, status: %s)"
			% [presses, status.text if status != null else "<missing>"]
	)
	_check.expect(
		String(_controller.get_current_line().get("node_id", "")) == String(SAME),
		"The first line of this conversation is not the hub line (%s)"
			% String(_controller.get_current_line().get("node_id", ""))
	)
	# Edit the returned line through the in-place form - twice, which is the point.
	var original := String(_panel.get_body_label().text)
	_press("EditLine")
	var inline := _editor.find_child("InlineBody", true, false) as TextEdit
	if not _check.expect(
		inline != null and inline.is_visible_in_tree() and inline.text == original,
		"The form did not open on the previous line's text"
	):
		return false
	_check.expect(
		not back_button.is_visible_in_tree(),
		"「上一句」 still offers a move while a form holds the screen"
	)
	inline.text = original + "（回退后改的）"
	_press("ApplyLine")
	_check.expect(
		String(_controller.get_current_line().get("text", "")).contains("回退后改"),
		"Applying after the walk did not reach the line (%s)"
			% String(_controller.get_current_line().get("text", ""))
	)
	# And change it again: the returned line stays editable, not read-only memory.
	_press("EditLine")
	inline = _editor.find_child("InlineBody", true, false) as TextEdit
	if not _check.expect(inline != null and inline.is_visible_in_tree(), "The form would not reopen"):
		return false
	inline.text = original
	_press("ApplyLine")
	_check.expect(
		String(_controller.get_current_line().get("text", "")) == original,
		"The second change did not take the line back to its words"
	)
	_press("ContinueGame")
	if not _check.expect(
		await Harness.wait_until(
			func() -> bool: return not paused and not bool(_editor.call("is_editing")),
			4.0
		),
		"Closing after the walk did not hand the world back"
	):
		return false
	# Play forward from the returned line: the cursor continues where it left off.
	wait_index = _runtime.get_available_choice_ids().find(OPTION)
	if not _check.expect(wait_index >= 0, "The hub no longer offers the stable option"):
		return false
	_controller.select_choice(wait_index)
	if not _check.expect(
		await Harness.wait_until(
			func() -> bool:
				return _runtime.get_current_node_id() != SAME and not _panel._layout_dirty \
					and not _controller.has_pending_choices(),
			4.0
		),
		"Playing forward after the walk never left the hub line"
	):
		return false
	_check.expect(
		int(history.call("size")) >= 2,
		"Replaying the line after the walk recorded %d row(s)" % int(history.call("size"))
	)
	# A reader walks out of the line on screen before starting over - and the
	# later stages need the hub, so finish the presentation first (a start needs
	# an idle controller), then restore it the way the advancing-click stage does.
	if _controller.is_busy():
		await _finish_active_conversation()
	if not _controller.play_conversation(CONVERSATION):
		_check.expect(false, "The classroom conversation could not be replayed")
		return false
	return _check.expect(
		await Harness.wait_until(
			func() -> bool:
				return _controller.has_pending_choices() and not _panel._layout_dirty,
			4.0
		),
		"The classroom did not return to its choices after the walk check"
	)


# --- F9 lifecycle --------------------------------------------------------------


func _wait_release(label: String) -> bool:
	return _check.expect(
		await Harness.wait_until(
			func() -> bool:
				return not root.has_node(^"StoryEditor") and not _world.has_node(^"LiveStoryEditor") \
					and not _world.has_node(^"AuthorOverlay"),
			6.0
		),
		"%s: the editor did not release" % label
	)


func _wait_install(label: String) -> bool:
	if not _check.expect(
		await Harness.wait_until(
			func() -> bool:
				return root.has_node(^"StoryEditor") and _world.has_node(^"LiveStoryEditor") \
					and _world.has_node(^"AuthorOverlay"),
			6.0
		),
		"%s: the editor did not install" % label
	):
		return false
	_editor = _world.get_node(^"LiveStoryEditor")
	return true


func _count_named(parent: Node, pattern: String, type: String = "") -> int:
	return parent.find_children(pattern, type, true, false).size()


func _instance_baselines() -> Dictionary:
	return {
		"story": _count_named(root, "StoryEditor"),
		"live": _count_named(root, "LiveStoryEditor"),
		"overlay": _count_named(root, "AuthorOverlay"),
		"timers": _count_named(root, "*", "Timer"),
		"scene_conns": scene_changed.get_connections().size(),
		"size_conns": root.size_changed.get_connections().size(),
	}


func _check_on_counts(baselines: Dictionary, cycle: int) -> void:
	var now := _instance_baselines()
	for key: String in ["story", "live", "overlay", "timers", "scene_conns", "size_conns"]:
		_check.expect(
			now[key] == baselines[key],
			"F9 cycle %d on: %s grew from %s to %s"
				% [cycle + 1, key, str(baselines[key]), str(now[key])]
		)


func _check_off_counts(_baselines: Dictionary, cycle: int) -> void:
	_check.expect(
		_count_named(root, "StoryEditor") == 0
			and _count_named(root, "LiveStoryEditor") == 0
			and _count_named(root, "AuthorOverlay") == 0,
		"F9 cycle %d off left an instance behind" % (cycle + 1)
	)


func _measure_frames(label: String, frames: int = 90) -> float:
	var start := Time.get_ticks_usec()
	for index in frames:
		await process_frame
	var us := float(Time.get_ticks_usec() - start) / float(frames)
	print("PERF %s: %.0f µs/frame over %d frames" % [label, us, frames])
	return us


# --- Close-process edges -------------------------------------------------------


## F9 while the in-place edit holds text: the input survives into the journal,
## the world comes back, and the next on-cycle still has exactly one editor.
func _verify_editing_close_edge() -> bool:
	Harness.stage = "F9 off while editing keeps the unsaved input"
	_editor = _world.get_node(^"LiveStoryEditor")
	if not await _verify_line_click_edits(false):
		return false
	_editor = _world.get_node(^"LiveStoryEditor")
	var inline := _editor.find_child("InlineBody", true, false) as TextEdit
	if not _check.expect(inline != null and inline.is_visible_in_tree(), "No in-place text to keep"):
		return false
	inline.text = "F9 关闭时不能丢的草稿"
	_f9()
	if not await _wait_release("F9 off while editing"):
		return false
	_f9()
	if not await _wait_install("F9 on after the editing close"):
		return false
	# The editor died with the old store; the property that matters is that the
	# fresh install's journal recovered the buffer from disk, not a reference that
	# outlived the node that wrote it.
	_editor = _world.get_node(^"LiveStoryEditor")
	var store: Variant = _editor.get("store")
	_check.expect(
		store != null and String(store.get("live_buffer").get("text", ""))
			.contains("F9 关闭时不能丢的草稿"),
		"The unsaved in-place input did not survive the F9 close (buffer: %s)"
			% str(store.get("live_buffer") if store != null else null)
	)
	# Survival is proven; clear the journal's buffer so later clicks at other
	# addresses are not refused by this fixture's own leftover - that refusal is
	# the product's correct guard, not what the sweep is here to observe.
	if store != null:
		_check.expect(
			bool(store.call("save_live_buffer", {})),
			"Could not clear the proven buffer for the phases that follow"
		)
	return true


## Toggling faster than the deferred sync can settle must still end in one
## consistent world - never two editors, never a stranded one - and the tool must
## answer a real click afterwards.
func _verify_rapid_toggles() -> bool:
	Harness.stage = "rapid F9 presses settle on one consistent world"
	for press in 4:
		_f9()
	for frame in 6:
		await process_frame
	var settings := root.get_node(^"Settings") as Node
	var want_on := bool(settings.call("is_story_editor_enabled"))
	if want_on:
		if not await _wait_install("rapid toggles ending on"):
			return false
		_check.expect(
			_count_named(root, "StoryEditor") == 1
				and _count_named(root, "LiveStoryEditor") == 1
				and _count_named(root, "AuthorOverlay") == 1,
			"Rapid toggles ending on left %d editors"
				% _count_named(root, "LiveStoryEditor")
		)
		if not await _verify_line_click_edits():
			return false
	else:
		if not await _wait_release("rapid toggles ending off"):
			return false
		_f9()
		if not await _wait_install("recovery after rapid toggles"):
			return false
		if not await _verify_line_click_edits():
			return false
	return true


## A release the editor refuses (the journal will not take the input) is still
## waiting when the scene boundary arrives: the attach behind it must not install
## a second world's worth of editor under the pending teardown, and the finish
## must leave nothing behind.
func _verify_pending_release_across_scene_boundary() -> bool:
	Harness.stage = "a pending release meets the scene boundary"
	_editor = _world.get_node(^"LiveStoryEditor")
	if not await _verify_line_click_edits(false):
		return false
	_editor = _world.get_node(^"LiveStoryEditor")
	var live: Node = _editor
	var inline := live.find_child("InlineBody", true, false) as TextEdit
	if not _check.expect(inline != null, "No in-place text for the pending release"):
		return false
	inline.text = "release pending across a scene boundary"
	var saved_store: Variant = live.get("store")
	var refusing := Store.new("user://story_editor/runtime-refusal", true)
	refusing.blocked = "fixture refuses journal writes"
	live.set("store", refusing)
	_f9()
	await process_frame
	if not _check.expect(
		root.has_node(^"StoryEditor") and _world.has_node(^"LiveStoryEditor")
			and bool(live.call("is_editing")) and paused,
		"The refused save did not hold the release open"
	):
		live.set("store", saved_store)
		return false
	var before := _count_named(root, "LiveStoryEditor")
	scene_changed.emit()
	for frame in 3:
		await process_frame
	_check.expect(
		_count_named(root, "LiveStoryEditor") == before
			and _count_named(root, "AuthorOverlay") == 1,
		"The scene boundary installed a second editor under the pending release"
	)
	live.set("store", saved_store)
	_press("ContinueGame")
	if not await _wait_release("the release finishing after the scene boundary"):
		return false
	_check.expect(not paused, "The finished release left the world paused")
	return true


# --- Content sweep -------------------------------------------------------------


## Every conversation the store knows, walked to its end: at each presented line
## the layer's state must agree with what a click would do, every option the panel
## reports must carry its + while on the line, and no button may stand where a
## press could not open anything. One real human click per chapter proves the
## chain in that chapter's room, without paying a click per line.
func _sweep_conversations() -> void:
	var store: Variant = _editor.get("store")
	if not _check.expect(store != null, "The live editor has no store to sweep"):
		return
	var chapters: Array = store.call("chapter_ids")
	_check.expect(chapters.size() >= 8, "The store knows fewer chapters than the game ships")
	var conversations := 0
	var started := 0
	var lines := 0
	var clicked_chapters: Dictionary = {}
	for chapter_variant: Variant in chapters:
		var chapter := String(chapter_variant)
		var ids: Array = store.call("conversation_ids", chapter)
		for id_variant: Variant in ids:
			conversations += 1
			var id := StringName(id_variant)
			if _controller.is_busy():
				# A walk that could not finish would poison every start after it
				# with the controller's own busy refusal; say so and stop.
				_check.expect(
					false,
					"Conversation %s left the controller busy after its walk" % str(id)
				)
				return
			if not _controller.play_conversation(id):
				_check.expect(false, "Conversation %s would not start" % str(id))
				return
			started += 1
			var steps := 0
			var seen: Dictionary = {}
			while _controller.is_busy() and steps < 60:
				steps += 1
				lines += 1
				var node := String(_runtime.get_current_node_id())
				var visits := int(seen.get(node, 0)) + 1
				seen[node] = visits
				if visits > 2:
					# Data may loop on purpose (the prologue's book shelf does). The
					# sweep owes an honest affordance on every line it reaches, not
					# an acyclicity proof; end the way the graph itself ends so the
					# next start is not refused as busy.
					print("SWEEP escape: %s revisited %s; ending the conversation" % [str(id), node])
					_runtime.call("_finish")
					await process_frame
					break
				if not await _settle_line():
					return
				if not await _check_affordance_here(chapter, id, steps):
					return
				if not clicked_chapters.has(chapter):
					clicked_chapters[chapter] = true
					if not await _sample_click():
						return
				if _controller.has_pending_choices():
					if not await _settle_choices():
						return
					if not await _check_plus_row():
						return
					var options := _runtime.get_available_choice_ids()
					if not _check.expect(
						not options.is_empty(),
						"Choices pending with no stable ids on node %s"
							% str(_runtime.get_current_node_id())
					):
						return
					_controller.select_choice(steps % options.size())
				else:
					_controller.advance_presentation()
				await process_frame
			if _controller.is_busy():
				print("SWEEP escape: %s hit the step bound; ending the conversation" % str(id))
				_runtime.call("_finish")
				await process_frame
			_check.expect(
				not _controller.is_busy(),
				"Conversation %s could not be left idle" % str(id)
			)
	print("SWEEP conversations=%d started=%d lines=%d" % [conversations, started, lines])
	_check.expect(
		started == conversations and conversations >= 51,
		"Only %d of %d conversations were swept" % [started, conversations]
	)


## Walk whatever conversation is active to its natural end, the way
## `authoring_live_classroom_test.gd`'s `_finish_old_route` does: `is_busy()` means
## a conversation session is active, and the next `play_conversation` refuses a
## busy controller with an engine error.
func _finish_active_conversation() -> void:
	# A phase that failed mid-edit can leave the paused editor holding the world;
	# hand it back first or every advance below runs against a paused tree.
	if _editor != null and is_instance_valid(_editor) and bool(_editor.call("is_editing")):
		_press("ContinueGame")
		await Harness.wait_until(
			func() -> bool: return not paused and not bool(_editor.call("is_editing")),
			4.0
		)
	var steps := 0
	while _controller.is_busy() and steps < 80:
		steps += 1
		if _controller.has_pending_choices():
			_controller.select_choice(0)
		else:
			_controller.advance_presentation()
		await process_frame
	_check.expect(
		not _controller.is_busy(),
		"The active conversation could not be walked to its end"
	)


func _settle_line() -> bool:
	return _check.expect(
		await Harness.wait_until(
			func() -> bool:
				return not _controller.is_busy() \
					or String(_controller.get_current_line().get("node_id", "")) \
						== String(_runtime.get_current_node_id()),
			3.0
		),
		"The presented line never caught up to the runtime (node=%s)"
			% str(_runtime.get_current_node_id())
	)


func _settle_choices() -> bool:
	if not _panel._layout_dirty:
		return true
	return _check.expect(
		await Harness.wait_until(func() -> bool: return not _panel._layout_dirty, 2.0),
		"Choice layout never settled on node %s" % str(_runtime.get_current_node_id())
	)


## The layer's state is computed live but its buttons move on the closed editor's
## own frame; a check that runs the instant a line appears must let that sync
## catch up instead of reading a one-frame-old stage as a dead button.
func _affordance_converged() -> bool:
	return await Harness.wait_until(
		func() -> bool:
			var state: StringName = _editor.call("_affordance_state")
			var line_button := _editor.find_child("LineAffordance", true, false) as Button
			var chip := _editor.find_child("ModeChip", true, false) as Label
			var line_up := line_button != null and line_button.is_visible_in_tree()
			var chip_up := chip != null and chip.is_visible_in_tree()
			if state == &"on_line":
				return line_up and chip_up
			if state == &"chip":
				return chip_up and not line_up
			return not line_up and not chip_up,
		2.0
	)


## The rule that makes a visible button honest: the layer says on-line exactly
## when a click could open, the visible 「编辑」 exists exactly then, and the chip
## alone stands when the mode is on but nothing on screen is addressable.
func _check_affordance_here(chapter: String, conversation: StringName, step: int) -> bool:
	if not _check.expect(
		await _affordance_converged(),
		"%s/%s step %d: the layer never converged with its state"
			% [chapter, str(conversation), step]
	):
		return false
	var state: StringName = _editor.call("_affordance_state")
	var can := bool(_editor.call("can_open"))
	var address: Dictionary = _editor.call("_address")
	var line_button := _editor.find_child("LineAffordance", true, false) as Button
	var chip := _editor.find_child("ModeChip", true, false) as Label
	var where := "%s/%s step %d node %s" % [
		chapter, str(conversation), step, str(_runtime.get_current_node_id())
	]
	var ok := true
	if state == &"on_line":
		ok = _check.expect(
			can and not address.is_empty() and line_button != null
				and line_button.is_visible_in_tree(),
			"%s: on-line without a press that could open (%s)" % [where, str(address)]
		) and ok
	elif state == &"chip":
		ok = _check.expect(
			chip != null and chip.is_visible_in_tree()
				and (line_button == null or not line_button.is_visible_in_tree()),
			"%s: chip state with a standing edit control" % where
		) and ok
		ok = _check.expect(
			not can or address.is_empty(),
			"%s: chip while a click would open" % where
		) and ok
	else:
		ok = _check.expect(false, "%s: hidden affordance in a running, unpaused game" % where) and ok
	return ok


## One real click per chapter: the chain that broke on Windows has to work in
## every room the sweep reaches, not only in the classroom.
func _sample_click() -> bool:
	if not await _verify_line_click_edits():
		return false
	_editor = _world.get_node(^"LiveStoryEditor")
	return true


func _check_plus_row() -> bool:
	var where := "node %s" % str(_runtime.get_current_node_id())
	# Same one-frame story as the line control: the + rows are built by the sync,
	# so wait for them to match what the panel reports before judging them.
	var converged := await Harness.wait_until(
		func() -> bool:
			var state: StringName = _editor.call("_affordance_state")
			var presented: Array = _panel.presented_choices()
			for target: Dictionary in presented:
				var button := _editor.find_child(
					"RoundAffordance_" + String(target["id"]), true, false
				) as Button
				if button == null or not button.is_visible_in_tree():
					return false
			if state == &"on_line":
				return true
			for node: Node in _editor.find_children("RoundAffordance_*", "", true, false):
				if (node as Control).is_visible_in_tree():
					return false
			return true,
		2.0
	)
	if not _check.expect(converged, "%s: the + controls never settled" % where):
		return false
	var presented: Array = _panel.presented_choices()
	for target: Dictionary in presented:
		var id := String(target["id"])
		var plus := _editor.find_child("RoundAffordance_" + id, true, false) as Button
		if not _check.expect(
			plus != null and plus.is_visible_in_tree(),
			"%s: presented choice %s has no + control" % [where, id]
		):
			return false
	var state: StringName = _editor.call("_affordance_state")
	if state != &"on_line":
		var standing := _editor.find_children("RoundAffordance_*", "", true, false)
		for node: Node in standing:
			if not _check.expect(
				not (node as Control).is_visible_in_tree(),
				"%s: a + control stands while the layer is %s" % [where, str(state)]
			):
				return false
	return true


# --- Helpers copied from the classroom's own conventions ------------------------


func _press(name: String) -> void:
	var button := _editor.find_child(name, true, false) as Button
	if _check.expect(button != null, "Missing editor control %s" % name):
		button.pressed.emit()
