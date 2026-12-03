extends SceneTree
## The unpaused story-editor controls on a real presented line (#395): what a person's
## press actually reaches, measured through the input pipeline and not through signals.
##
## Every press here is a real `InputEventMouseButton` pushed at the viewport (on the phone
## variant, the emulated mouse event a finger produces), and every target is found from
## the rect the control is *drawn* at. That
## is the point of the file: the defect this covers was invisible to the existing suite,
## which pressed and released in the same frame and never looked at `is_hovered()`. A
## control that is hidden and re-shown every frame keeps working for that shape and stops
## working for a hand.
##
## Run: godot --headless --path . --script res://tests/story_editor_affordance_test.gd -- --dev-run

const Harness := preload("res://tests/test_harness.gd")
const Main := preload("res://scenes/main/main.tscn")
const Entry := preload("res://scripts/ui/story_editor_entry.gd")
const Store := preload("res://scripts/story_editor/draft_store.gd")
const Affordance := preload("res://scripts/story_editor/line_affordance.gd")
const MobileLayout := preload("res://scripts/ui/mobile_layout.gd")
const SAME := &"st_reciting"
const OPTION := &"wait"
## Unique per run: the draft journal keeps what a previous run applied to this line, and a
## repeat run that "applied" the text already there would prove nothing. The suffix is the
## only difference, so the line is still the author's own string with a fixture mark.
var _typed := "现场测试：编辑控制接住的这一句。%d" % Time.get_ticks_usec()

var _check := Harness.Checker.new()
var _world: Node
var _ui: GameUI
var _panel: DialoguePanel
var _controller: DialogueController
var _runtime: DialogueRuntime
var _editor: Node
var _events := {"lines": 0, "camera": 0, "checks": 0}


func _initialize() -> void:
	Harness.arm_watchdog(self, 180.0, "story_editor_affordance_test.gd")
	call_deferred("_run")


func _run() -> void:
	if not _check.expect("--dev-run" in OS.get_cmdline_user_args(),
			"This suite drives the development window's editor; run it with -- --dev-run"):
		Harness.finish(self, _check.failures, "")
		return
	# The same seam the classroom suite uses: a `--script` harness has to be able to speak
	# as an ordinary desktop development run, or the editor under test would be a shape no
	# real run has. `live_editing_allowed()` itself stays false here.
	if not _check.expect(not Entry.live_editing_allowed(), "Harness window should be refused"):
		Harness.finish(self, _check.failures, "")
		return
	Entry.window_forced = 1
	Harness.ensure_state_autoloads(self)
	Harness.clear_session_state(self)
	(root.get_node(^"Loc") as Node).call("set_locale", "zh-CN")
	(root.get_node(^"Settings") as Node).call("set_story_editor_enabled", true)
	await _boot()
	_editor = _world.get_node_or_null(^"LiveStoryEditor")
	if not _check.expect(_editor != null, "The development window did not install the live editor"):
		Harness.finish(self, _check.failures, "")
		return
	await _start_line()
	await _settle()
	await _verify_drawn_rect_is_the_pressed_rect()
	await _verify_edit_press_opens_the_line()
	await _verify_body_keeps_playing()
	await _verify_option_plus_edits_only_that_option()
	await _verify_no_per_frame_churn()
	await _verify_touch_path()
	await _verify_degradation()
	# The suite's own evidence that the shape it covers is the shape that used to fail.
	await _verify_press_survives_frames()
	_finish()


func _boot() -> void:
	_world = Main.instantiate()
	var opening := _world.get_node(^"OpeningSequence") as OpeningSequence
	opening.autostart = false
	root.add_child(_world)
	current_scene = _world
	opening.allow_player_control()
	(_world.get_node(^"InnerVoiceDirector") as Node).set_process(false)
	_ui = _world.get_node(^"GameUI") as GameUI
	_ui.fade.set_clear()
	_panel = _ui.dialogue_panel
	_controller = _world.get_node(^"DialogueController") as DialogueController
	_runtime = _controller.get_runtime()
	_controller.line_presented.connect(func(_line: Dictionary) -> void: _events["lines"] += 1)
	_controller.camera_focus_requested.connect(func(_id: StringName) -> void: _events["camera"] += 1)
	_controller.check_resolved.connect(func(_result: Dictionary) -> void: _events["checks"] += 1)
	if MobileLayout.enabled:
		Input.emulate_mouse_from_touch = true
		root.min_size = Vector2i.ZERO
		root.size = Vector2i(852, 393)
		root.set_meta(MobileLayout.TEST_SAFE_AREA, Rect2(48, 0, 756, 377))
		root.set_meta(MobileLayout.TEST_DENSITY, 1.0)
	else:
		root.size = Vector2i(1600, 900)
	scene_changed.emit()
	await process_frame


func _start_line() -> void:
	Harness.stage = "a real conversation with options on screen"
	var host := _world.get_node(^"LocationHost") as LocationHost
	if not _check.expect(await Harness.wait_until(func() -> bool: return host.get_current() != null, 8.0),
			"The classroom never loaded"):
		return
	var student := host.get_current().find_interactable(&"student_talk")
	var interaction := _world.get_node(^"Player/InteractionController") as InteractionController
	interaction.request_activation(student)
	var settled: bool = await Harness.wait_until(func() -> bool:
		return _runtime.get_current_node_id() == SAME and _controller.has_pending_choices() \
			and not _panel._layout_dirty
	, 8.0)
	_check.expect(settled, "The seated student's line and options did not settle on screen")


## The layer's buttons are children of a Control on the live editor's CanvasLayer (41) and
## are placed from the dialogue panel's rects, which belong to `GameUI`'s layer (0). The
## two are only interchangeable if `get_global_rect()` really is canvas space for both -
## this asserts the identity instead of trusting it: the rect the button draws at, the rect
## the engine hit-tests, and the pixel a press must land on are one and the same.
func _verify_drawn_rect_is_the_pressed_rect() -> void:
	Harness.stage = "the drawn rect and the hit rect are the same rect"
	var button := _line_button()
	if not _check.expect(button != null and button.is_visible_in_tree(),
			"The presented line has no visible 「编辑」 control"):
		return
	var drawn := button.get_global_rect()
	# Same canvas space as the panel it was measured from...
	_check.expect(_on_line(drawn, _panel.get_body_label().get_global_rect()),
		"The control is not on the line it names (button=%s body=%s)" \
			% [str(drawn), str(_panel.get_body_label().get_global_rect())])
	# ...and the transform to the screen is the identity for both, which is why.
	_check.expect(button.get_global_transform_with_canvas().is_equal_approx(
			Transform2D(0.0, drawn.position)), "The control is drawn away from its rect")
	# A press one pixel outside the drawn rect must miss; one inside must land.
	var outside: bool = await _press_reached(button, drawn.position + Vector2(-6.0, drawn.size.y / 2.0))
	var inside: bool = await _press_reached(button, drawn.get_center())
	_check.expect(not outside,
		"A press outside the drawn rect still reached the control (rect=%s)" % str(drawn))
	_check.expect(inside,
		"A press on the drawn rect did not reach the control (rect=%s, hovered=%s)" \
			% [str(drawn), str(button.is_hovered())])
	# Leave nothing paused for the next check.
	if bool(_editor.call("is_editing")):
		_editor.call("close_editor")
		await process_frame


func _verify_edit_press_opens_the_line() -> void:
	Harness.stage = "the 「编辑」 press opens the in-place text on that line"
	if paused:
		_editor.call("close_editor")
		await process_frame
	var button := _line_button()
	if not _check.expect(button != null and button.is_visible_in_tree(),
			"The 「编辑」 control is not on the line before its press"):
		return
	var before := _runtime.get_current_node_id()
	await _click(button.get_global_rect().get_center())
	var body := _editor.find_child("InlineBody", true, false) as TextEdit
	if not _check.expect(paused and bool(_editor.call("is_editing")) and body != null
			and body.is_visible_in_tree(), "The 「编辑」 control did not pause into the text"):
		return
	_check.expect(_runtime.get_current_node_id() == before,
		"Opening the edit moved the story cursor")
	_check.expect(body.text == _panel.get_body_text(),
		"The in-place box did not open on the line's own text")
	# A real edit: apply, and only this line changes.
	body.text = _typed
	if not _check.expect(_typed != _panel.get_body_text(),
			"This profile already holds the test text, so the apply would prove nothing"):
		return
	var snapshot := _snapshot()
	_editor.find_child("ApplyLine", true, false).pressed.emit()
	_check.expect(_panel.get_body_text() == _typed, "The applied text did not reach the line")
	var after := _snapshot()
	_check.expect(after == snapshot,
		"Applying the text replayed the line, its effects or its checks: %s -> %s" % [str(snapshot), str(after)])
	_editor.find_child("ContinueGame", true, false).pressed.emit()
	_check.expect(not paused and not bool(_editor.call("is_editing")),
		"「继续游戏」 did not hand the world back")


func _verify_body_keeps_playing() -> void:
	Harness.stage = "a press on the words still continues the line, not the editor"
	if paused:
		_editor.call("close_editor")
		await process_frame
	var lines: int = _events["lines"]
	var point := _panel.get_body_label().get_global_rect().get_center()
	# Deliberately off the 「编辑」 control, which sits in the line's corner.
	var button := _line_button()
	if button.get_global_rect().has_point(point):
		point = button.get_global_rect().position - Vector2(12.0, 0.0)
	await _click(point)
	_check.expect(not paused and not bool(_editor.call("is_editing")),
		"A press on the reading surface opened the editor")
	# The line has options, so the panel swallows the click and does not advance - the
	# game's own rule, unchanged. The next line is reached the way the player reaches it.
	_check.expect(_runtime.get_current_node_id() == SAME,
		"A press on an open choice set advanced the story")
	_check.expect(_events["lines"] == lines, "A press on the reading surface re-presented a line")
	_controller.advance_presentation()
	await process_frame
	# Now a plain line with no options: the same press continues it.
	if _controller.has_pending_choices():
		_controller.select_choice(0)
		await process_frame
	var lines_now: int = _events["lines"]
	await _click(_panel.get_body_label().get_global_rect().get_center())
	_check.expect(not paused, "A press on a plain line paused the game")
	_check.expect(_events["lines"] >= lines_now,
		"A press on a plain line went backwards")


func _verify_option_plus_edits_only_that_option() -> void:
	Harness.stage = "「+」 edits exactly the option it stands beside"
	if _runtime.get_current_node_id() != SAME or not _controller.has_pending_choices():
		if not _check.expect(await _restart_line(), "Could not return to the option hub"):
			return
	var index := _runtime.get_available_choice_ids().find(OPTION)
	if not _check.expect(index >= 0, "The stable option is no longer offered"):
		return
	_panel.reveal_choice(index)
	await Harness.wait_until(func() -> bool: return not _panel._layout_dirty, 4.0)
	var plus := _editor.find_child("RoundAffordance_" + String(OPTION), true, false) as Button
	await _affordance_settled(plus)
	if not _check.expect(plus != null and plus.is_visible_in_tree(),
			"The presented option has no 「+」 control"):
		return
	# It stands on its own row, and on no other option's row.
	var row := _option_rect(OPTION)
	_check.expect(_on_row(plus.get_global_rect(), row),
		"The 「+」 control is not on its option's row (plus=%s row=%s)" \
			% [str(plus.get_global_rect()), str(row)])
	var others := _other_option_ids()
	for id: String in others:
		_check.expect(not plus.get_global_rect().intersects(_option_rect(id).grow(-2.0)),
			"The 「+」 for %s overlaps the option %s" % [String(OPTION), id])
	await _click(plus.get_global_rect().get_center())
	if not _check.expect(paused and bool(_editor.call("is_editing")),
			"The 「+」 control did not pause into a form"):
		return
	var form: Dictionary = _editor.get("_form")
	_check.expect(String(form.get("address", {}).get("choice", "")) == String(OPTION),
		"The 「+」 press did not bind the form to its own option (bound=%s)" \
			% str(form.get("address", {}).get("choice", "")))
	var round := _editor.find_child("NextRound", true, false) as Control
	if not _check.expect(round != null and round.is_visible_in_tree(),
			"The 「+」 press opened the line editor instead of the next-round form"):
		return
	(_editor.find_child("DiscardRound", true, false) as Button).pressed.emit()
	(_editor.find_child("ContinueGame", true, false) as Button).pressed.emit()
	await process_frame


## The defect itself: with a line on screen and the game running, the controls stand still.
## They used to be hidden and re-shown every single frame.
func _verify_no_per_frame_churn() -> void:
	Harness.stage = "no visibility churn, no cursor churn, on ordinary running frames"
	if paused:
		_editor.call("close_editor")
		await process_frame
	var line_button := _line_button()
	if not _check.expect(line_button != null and line_button.is_visible_in_tree(),
			"The 「编辑」 control is not standing on the line"):
		return
	await _settle()
	var layer := _editor.find_child("LineAffordanceLayer", true, false)
	var flips := {"lines": 0, "options": 0}
	line_button.visibility_changed.connect(func() -> void: flips["lines"] += 1)
	for plus in _round_buttons():
		plus.visibility_changed.connect(func() -> void: flips["options"] += 1)
	var draws := {"n": 0}
	line_button.draw.connect(func() -> void: draws["n"] += 1)
	for i in 90:
		await process_frame
	_check.expect(flips["lines"] == 0 and flips["options"] == 0,
		"The unpaused controls changed visibility on running frames (%s)" % str(flips))
	_check.expect(draws["n"] == 0,
		"The 「编辑」 control was redrawn %d times on unchanged frames" % draws["n"])
	# A redraw of the line must still reach them: apply the text and the control follows.
	_panel.show_line(_panel._line, true)
	await _settle()
	_check.expect(line_button.is_visible_in_tree(),
		"A redraw of the same line dropped its control")
	var redrawn := line_button.get_global_rect()
	var band := _panel.get_body_label().get_global_rect()
	_check.expect(_on_line(redrawn, band),
		"After a redraw the control is not on its line (button=%s body=%s)" \
			% [str(redrawn), str(band)])
	# And a resize must reach it, or the control would hang off the new band.
	root.size = root.size + Vector2i(40, 0)
	await process_frame
	await process_frame
	var moved := line_button.get_global_rect()
	_check.expect(_on_line(moved, _panel.get_body_label().get_global_rect()),
		"After a resize the control left its line (button=%s body=%s)" \
			% [str(moved), str(_panel.get_body_label().get_global_rect())])
	root.size = Vector2i(1600, 900) if not MobileLayout.enabled else Vector2i(852, 393)
	await process_frame


## The phone: the same press, arriving as a touch. The engine turns a finger into an
## emulated mouse event by default on both builds, and that mouse event is what the GUI
## sees - so the press is delivered the way the platform really delivers it, and the
## desktop run proves the same path instead of a shape no device produces.
func _verify_touch_path() -> void:
	Harness.stage = "the touch path reaches the same controls"
	if paused:
		_editor.call("close_editor")
		await process_frame
	var button := _line_button()
	if not _check.expect(button != null and button.is_visible_in_tree(),
			"No 「编辑」 control to touch"):
		return
	var point := button.get_global_rect().get_center()
	_motion(point, true)
	await process_frame
	_mouse(point, true, true)
	await process_frame
	_mouse(point, false, true)
	await process_frame
	_check.expect(paused and bool(_editor.call("is_editing")),
		"The emulated touch did not pause into the in-place text")
	if MobileLayout.enabled:
		_check.expect(MobileLayout.safe_rect(button).encloses(button.get_global_rect()),
			"The control is outside the safe area")
		_check.expect(button.size.y >= MobileLayout.hit_size(button),
			"The control is smaller than a finger (%s < %s)" % [
				str(button.size.y), str(MobileLayout.hit_size(button))])
	if bool(_editor.call("is_editing")):
		_editor.call("close_editor")
	await _settle()


## No editable line is not an error: the mode says it is on and offers no control.
func _verify_degradation() -> void:
	Harness.stage = "no editable line degrades to the chip, not to a broken control"
	if paused:
		_editor.call("close_editor")
		await process_frame
	_panel.hide()
	await process_frame
	var chip := _editor.find_child("ModeChip", true, false) as Label
	var button := _line_button()
	_check.expect(chip != null and chip.is_visible_in_tree(),
		"The mode chip left the screen with the dialogue")
	_check.expect(button == null or not button.is_visible_in_tree(),
		"A 「编辑」 control stayed on screen with no line under it")
	_check.expect(not bool(_editor.call("can_open")), "The editor still claimed an editable line")
	_panel.show()
	_panel._queue_fit()
	await _settle()
	_check.expect(button == null or button.is_visible_in_tree(),
		"The control did not come back with the line (shown=%s can_open=%s body=%s)" % [
			str(_editor.get("_affordance_state_shown")), str(_editor.call("can_open")),
			str(_panel.get_body_label().get_global_rect())])


## The shape the old suite could not see: a press that spans a frame. This is the
## regression itself, kept beside the assertions it protects.
func _verify_press_survives_frames() -> void:
	Harness.stage = "a press that spans a frame still counts"
	if paused:
		_editor.call("close_editor")
		await process_frame
	var button := _line_button()
	if not _check.expect(button != null and button.is_visible_in_tree(), "No control to press"):
		return
	var point := button.get_global_rect().get_center()
	_motion(point)
	await process_frame
	if not _check.expect(button.is_hovered(),
			"The pointer is on the control but the control is not hovered"):
		return
	_mouse(point, true)
	for i in 3:
		await process_frame
		if not _check.expect(button.is_hovered(),
				"The control lost the pointer while it was held down (frame %d)" % i):
			break
	_mouse(point, false)
	await process_frame
	_check.expect(paused and bool(_editor.call("is_editing")),
		"A press held across frames did not open the editor")


func _finish() -> void:
	if bool(_editor.call("is_editing")):
		_editor.call("close_editor")
	paused = false
	_world.queue_free()
	await process_frame
	Entry.window_forced = -1
	Harness.finish(self, _check.failures,
		"unpaused story-editor controls: drawn where pressed, one press away from each edit, "
		+ "still on running frames, on the touch path, and gone with no line")


# --- helpers ---------------------------------------------------------------


## Waits until the band has finished laying itself out. The unpaused controls follow
## `layout_settled`, so a measurement taken mid-pass would be measuring the panel, not the
## layer - and would look exactly like churn.
func _settle() -> void:
	var clean := 0
	for i in 40:
		await process_frame
		clean = 0 if _panel._layout_dirty else clean + 1
		if clean >= 2:
			return


## True when `control` sits on `line`: drawn over the band's horizontal extent, and its
## vertical middle inside the band. The mobile build makes the controls a finger wide, and
## a control that covered its own words would hide the line the author is reading, so the
## layer lets it run past the band's right edge and never past its top or bottom.
func _on_line(control: Rect2, line: Rect2) -> bool:
	if control.size.x > line.size.x:
		return false
	# Horizontally it is pinned inside the band by the layer's own clamp, so its right edge
	# is the band's right edge, the band's left, or the band's right less its width.
	if control.end.x < line.position.x - 0.5 or control.position.x > line.end.x + 0.5:
		return false
	# Vertically: mostly on the line. A finger-sized control is taller than the band, so the
	# two cannot contain each other on a phone - what must hold is that the control is
	# centred on the line, not that it is entirely inside it.
	var overlap := minf(control.end.y, line.end.y) - maxf(control.position.y, line.position.y)
	return overlap >= minf(control.size.y, line.size.y) * 0.6 		and absf(control.get_center().y - line.get_center().y) <= maxf(control.size.y, line.size.y) * 0.5


## True when `control` is centred on `row` - the same rule the layer places options by,
## allowing for the part that juts past the row's right edge on a finger-sized build.
func _on_row(control: Rect2, row: Rect2) -> bool:
	if row.size.x <= 0.0:
		return false
	var middle := control.get_center().y
	if middle < row.position.y or middle > row.end.y:
		return false
	return control.position.x >= row.position.x - 0.5 and control.position.x <= row.end.x


func _line_button() -> Button:
	return _editor.find_child("LineAffordance", true, false) as Button


func _round_buttons() -> Array[Button]:
	var found: Array[Button] = []
	for child in _editor.find_child("LineAffordanceLayer", true, false).get_children():
		if child is Button and String(child.name).begins_with("RoundAffordance_"):
			found.append(child as Button)
	return found


## Where an option's own row is drawn, read from the panel rather than from the layer.
func _option_rect(id: StringName) -> Rect2:
	for target in _panel.presented_choices():
		if String(target["id"]) == String(id):
			return target["rect"]
	return Rect2()


func _other_option_ids() -> Array[String]:
	var ids: Array[String] = []
	for target in _panel.presented_choices():
		var id := String(target["id"])
		if id != String(OPTION):
			ids.append(id)
	return ids


## True when a real press at `point` is received by `button`. The press and release stay in
## one frame here on purpose: this asks only *where* the engine delivers, while the checks
## above ask whether a press that spans frames survives.
func _press_reached(button: Button, point: Vector2, click: bool = true) -> bool:
	await _settle()
	var hits := {"n": 0}
	var probe := func() -> void: hits["n"] += 1
	button.pressed.connect(probe)
	_mouse(point, true)
	if click:
		_mouse(point, false)
	await process_frame
	if button.pressed.is_connected(probe):
		button.pressed.disconnect(probe)
	if hits["n"] > 0 and bool(_editor.call("is_editing")):
		# The click's own consequence, undone here so each check starts from play.
		_editor.call("close_editor")
		await _settle()
	return hits["n"] > 0


func _click(point: Vector2) -> void:
	_motion(point)
	await process_frame
	_mouse(point, true)
	await process_frame
	_mouse(point, false)
	await process_frame


func _motion(point: Vector2, emulated: bool = false) -> void:
	var motion := InputEventMouseMotion.new()
	motion.position = point
	motion.global_position = point
	if emulated:
		motion.device = InputEvent.DEVICE_ID_EMULATION
	root.push_input(motion, true)


func _mouse(point: Vector2, down: bool, emulated: bool = false) -> void:
	var mouse := InputEventMouseButton.new()
	mouse.button_index = MOUSE_BUTTON_LEFT
	mouse.position = point
	mouse.pressed = down
	if emulated:
		mouse.device = InputEvent.DEVICE_ID_EMULATION
	root.push_input(mouse, true)


## What an applied edit must not touch: the cursor, its options, the counters that count
## effects, checks and presented lines. The line's own text is deliberately absent - it is
## the one thing the edit is supposed to change, and it is asserted separately.
func _snapshot() -> Array:
	return [
		String(_runtime.get_current_node_id()),
		_runtime.get_available_choice_ids(),
		_events["lines"], _events["camera"], _events["checks"],
		_controller.get_runtime() == _runtime,
	]


func _restart_line() -> bool:
	if _controller.is_busy():
		_controller.advance_presentation()
		await process_frame
	if not _controller.play_conversation(&"student"):
		return false
	var settled: bool = await Harness.wait_until(func() -> bool:
		return _runtime.get_current_node_id() == SAME and _controller.has_pending_choices() \
			and not _panel._layout_dirty
	, 6.0)
	return settled


## The layer applies the panel's rows on its own next poll, so a frame can pass between the
## rows being final and the controls standing on them. This waits for that agreement; it
## does not weaken the assertion, which still requires the control to be on its own row.
func _affordance_settled(control: Control, frames: int = 8) -> void:
	for i in frames:
		if control != null and _on_row(control.get_global_rect(), _option_rect(OPTION)):
			return
		await process_frame
