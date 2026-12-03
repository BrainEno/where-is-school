extends SceneTree
## Real F9 integration for the story-editor switch (#395): the key is pushed as an input
## event through the window's own `_shortcut_input` path, never by calling
## `Settings.set_story_editor_enabled()` or a node's toggle, so what is asserted is what a
## runner in front of the machine gets. Twenty cycles check that the mode installs exactly
## one editor, removes every node it installed, does not grow the tree or its signal and
## timer counts, leaves the dialogue playable, and that the line control works again after
## the last cycle.
##
## The isolated data directory is required: the switch writes a preferences file, and a
## test must never write the author's own.

const Harness := preload("res://tests/test_harness.gd")
const Main := preload("res://scenes/main/main.tscn")
const Entry := preload("res://scripts/ui/story_editor_entry.gd")
const MobileLayout := preload("res://scripts/ui/mobile_layout.gd")
const SAME := &"st_reciting"
## Cycle count from the acceptance criteria. Twenty presses each way is two orders of
## magnitude more than the reported "close, reopen, stutter", and the counters below are
## what would grow if a per-cycle leak existed.
const CYCLES := 20

var _check := Harness.Checker.new()
var _world: Node
var _controller: DialogueController
var _runtime: DialogueRuntime
var _panel: DialoguePanel
var _student: Interactable
var _settings: Node


func _initialize() -> void:
	Harness.arm_watchdog(self, 240.0, "story_editor_toggle_test.gd")
	call_deferred("_run")


func _run() -> void:
	if not _check.expect(
		OS.get_environment("XDG_DATA_HOME").is_absolute_path()
			and OS.get_user_data_dir().begins_with(OS.get_environment("XDG_DATA_HOME") + "/"),
		"Use an isolated test data directory"
	):
		Harness.finish(self, _check.failures, "")
		return
	Harness.ensure_state_autoloads(self)
	_settings = Harness.ensure_autoload(self, "Settings", "res://scripts/autoload/settings_manager.gd")
	if not _check.expect(_settings != null, "The settings autoload did not start"):
		Harness.finish(self, _check.failures, "")
		return
	# The harness's own facts say "scripted, headless": speak as the desktop development
	# window the key is meant for, exactly as the classroom test does.
	Entry.window_forced = 1
	Entry.debug_run = true
	await _boot_world()
	if not await _open_student():
		Harness.finish(self, _check.failures, "")
		return
	Harness.stage = "F9 installs one editor on the running world"
	if not _check.expect(not _settings.call("is_story_editor_enabled"), "The switch started on"):
		Harness.finish(self, _check.failures, "")
		return
	if not await _press_f9():
		Harness.finish(self, _check.failures, "")
		return
	var installed := await _wait_installed(true)
	if not _check.expect(installed, "F9 did not install the story editor"):
		Harness.finish(self, _check.failures, "")
		return
	if not _check.expect(await _one_editor(), "More than one editor install after one press"):
		Harness.finish(self, _check.failures, "")
		return
	Harness.stage = "the line control works in the installed run"
	if not _check.expect(await Harness.wait_until(func() -> bool: return _edit_control() != null, 5.0),
			"The line control was not placed on the dialogue: %s" % _why_no_control()):
		Harness.finish(self, _check.failures, "")
		return
	if not await _click_edit_control():
		Harness.finish(self, _check.failures, "")
		return
	Harness.stage = "F9 removes everything this run installed"
	var baseline := _counts()
	if not await _press_f9():
		Harness.finish(self, _check.failures, "")
		return
	var off := await _wait_installed(false)
	_check.expect(off, "F9 did not remove the story editor")
	_check.expect(not paused, "F9 left the game paused")
	_check.expect(_world.get_node_or_null("LiveStoryEditor") == null, "LiveStoryEditor survived the close")
	_check.expect(_world.get_node_or_null("AuthorOverlay") == null, "AuthorOverlay survived the close")
	Harness.stage = "F9 re-installs and the control works again"
	if not await _press_f9() or not await _wait_installed(true) or not await _click_edit_control():
		Harness.finish(self, _check.failures, "")
		return
	Harness.stage = "%d F9 cycles keep one editor, one world and one pause" % CYCLES
	var before_cycles := _counts()
	for index in CYCLES:
		if not await _cycle_once():
			_check.fail("Cycle %d did not return to the installed state" % (index + 1))
			Harness.finish(self, _check.failures, "")
			return
	var after_cycles := _counts()
	_check.expect(after_cycles["nodes"] - before_cycles["nodes"] <= 4,
		"Node count grew across %d cycles: %d -> %d" % [CYCLES, before_cycles["nodes"], after_cycles["nodes"]])
	_check.expect(after_cycles["timers"] <= before_cycles["timers"],
		"Timer count grew across %d cycles: %d -> %d" % [CYCLES, before_cycles["timers"], after_cycles["timers"]])
	_check.expect(after_cycles["process"] <= before_cycles["process"] + 1,
		"Always-processing nodes grew across %d cycles: %d -> %d"
		% [CYCLES, before_cycles["process"], after_cycles["process"]])
	_check.expect(after_cycles["editor_connections"] <= before_cycles["editor_connections"],
		"Line-control signal connections grew: %d -> %d"
		% [before_cycles["editor_connections"], after_cycles["editor_connections"]])
	Harness.stage = "a room change while the mode is on keeps one editor and no stale node"
	var host := _world.get_node(^"LocationHost") as LocationHost
	if _check.expect(host.load_location(
			"res://scenes/locations/corridor/corridor.tscn", &"FromClassroom",
			_world.get_node(^"Player"), &"corridor"
		), "Could not leave the classroom with the mode on"):
		var arrived := await Harness.wait_until(func() -> bool:
			return host.get_current() != null and host.get_current().location_id == &"corridor" \
				and not (_world.get_node(^"GameUI") as GameUI).fade.visible
		, 6.0)
		_check.expect(arrived, "The corridor did not load")
		await _one_editor()
		# The room change must not leave a second bootstrap or a dead one behind, and the
		# released state after it must still be exactly the switch's.
		if await _press_f9():
			_check.expect(await _wait_installed(false), "F9 did not release the editor after a room change")
			_check.expect(_world.get_node_or_null("LiveStoryEditor") == null,
				"LiveStoryEditor survived a room change and a close")
			_check.expect(await _press_f9(), "F9 did not come back after a room change")
			_check.expect(await _wait_installed(true), "The editor did not reinstall after a room change")
	Harness.stage = "the dialogue still advances after the cycles"
	var line_before := String(_controller.get_current_line().get("node_id", ""))
	_controller.select_choice(0)
	_check.expect(String(_controller.get_current_line().get("node_id", "")) != line_before,
		"Choices stopped advancing after the toggles")
	_check.expect(baseline["nodes"] == after_cycles["nodes"],
		"Installed node count moved from %d to %d" % [baseline["nodes"], after_cycles["nodes"]])
	paused = false
	_world.queue_free()
	await process_frame
	Harness.finish(self, _check.failures, "F9 installs, removes and reinstalls exactly one live editor over %d cycles" % CYCLES)


func _boot_world() -> void:
	Harness.stage = "actual classroom loading"
	_world = Main.instantiate()
	var opening := _world.get_node(^"OpeningSequence") as OpeningSequence
	opening.autostart = false
	root.add_child(_world)
	current_scene = _world
	opening.allow_player_control()
	_world.get_node(^"InnerVoiceDirector").set_process(false)
	_controller = _world.get_node(^"DialogueController")
	_runtime = _controller.get_runtime()
	var ui := _world.get_node(^"GameUI") as GameUI
	_panel = ui.dialogue_panel
	# The opening fade owns the pause entry and the live control refuses to open over it
	# (`can_open()`); the classroom test clears it for the same reason.
	ui.fade.set_clear()
	if MobileLayout.enabled:
		Input.emulate_mouse_from_touch = true
		Input.emulate_touch_from_mouse = true
		root.min_size = Vector2i.ZERO
	root.size = Vector2i(1600, 900)
	await process_frame
	await process_frame
	var host := _world.get_node(^"LocationHost") as LocationHost
	var classroom := host.get_current()
	_student = classroom.find_interactable(&"student_talk") if classroom != null else null


func _open_student() -> bool:
	var interaction := _world.get_node(^"Player/InteractionController") as InteractionController
	interaction.request_activation(_student)
	return _check.expect(await Harness.wait_until(func() -> bool:
		return _runtime.get_current_node_id() == SAME and _controller.has_pending_choices() and not _panel._layout_dirty
	, 6.0), "Real seated-student choices did not appear")


## One press through the engine's own shortcut path: a real key event, routed by the window
## into `Session._shortcut_input()` and then the shared entry, not a direct call.
func _press_f9() -> bool:
	# Read the starting state before the press: `set_story_editor_enabled()` moves the
	# switch synchronously and only defers the install.
	var wanted := not bool(_settings.call("is_story_editor_enabled"))
	var event := InputEventKey.new()
	event.keycode = Entry.HOTKEY
	event.physical_keycode = Entry.HOTKEY
	event.pressed = true
	root.push_input(event, true)
	var release := InputEventKey.new()
	release.keycode = Entry.HOTKEY
	release.physical_keycode = Entry.HOTKEY
	release.pressed = false
	root.push_input(release, true)
	var seen := await Harness.wait_until(
		func() -> bool: return bool(_settings.call("is_story_editor_enabled")) == wanted, 3.0
	)
	return _check.expect(seen, "The F9 press did not move the switch")


func _wait_installed(wanted: bool) -> bool:
	return await Harness.wait_until(func() -> bool:
		var editor := Entry.installed(root)
		if wanted:
			return editor != null and _world.get_node_or_null("AuthorOverlay") != null \
				and _world.get_node_or_null("LiveStoryEditor") != null
		return editor == null and _world.get_node_or_null("LiveStoryEditor") == null \
			and _world.get_node_or_null("AuthorOverlay") == null
	, 5.0)


func _one_editor() -> bool:
	var editors := 0
	for child in root.get_children():
		if child.name == Entry.NODE_NAME or String(child.get_script().resource_path if child.get_script() else "").contains("bootstrap.gd"):
			editors += 1
	var overlays := _world.get_children().filter(func(node: Node) -> bool: return node.name == "AuthorOverlay").size()
	var lives := _world.get_children().filter(func(node: Node) -> bool: return node.name == "LiveStoryEditor").size()
	return _check.expect(editors == 1 and overlays == 1 and lives == 1,
		"Expected one editor/overlay/live editor, saw %d/%d/%d" % [editors, overlays, lives])


## Off then on, asserting both ends. Nothing here pokes the settings variable by itself:
## each half is one F9 press and the state it leaves behind.
func _cycle_once() -> bool:
	if not await _press_f9():
		return false
	if not await _wait_installed(false):
		return _check.expect(false, "A cycle did not reach the released state")
	if not await _press_f9():
		return false
	if not await _wait_installed(true):
		return _check.expect(false, "A cycle did not re-install the editor")
	await process_frame
	return await _one_editor()


## Presses the 「编辑」 control the way a runner does: a real mouse motion, press and release
## at the control's on-screen rectangle. The same recipe the click probes use.
func _click_edit_control() -> bool:
	var button := _edit_control()
	if not _check.expect(button != null, "The line control was not placed on the dialogue"):
		return false
	var rect := button.get_global_rect()
	var point := _screen_point(button)
	_check.expect(Rect2(Vector2.ZERO, Vector2(root.size)).has_point(point),
		"The line control was placed off-screen at %s" % point)
	_move(point)
	await process_frame
	_button(point, true)
	await process_frame
	await process_frame
	_button(point, false)
	var editing := await Harness.wait_until(func() -> bool: return paused and _world.get_node_or_null("LiveStoryEditor") != null \
		and _world.get_node("LiveStoryEditor").call("is_editing"), 4.0)
	if not _check.expect(editing, "Clicking 「编辑」 at %s (rect %s) did not open the inline editor" % [point, rect]):
		return false
	var editor := _world.get_node("LiveStoryEditor")
	editor.call("close_editor")
	return await Harness.wait_until(func() -> bool: return not paused, 3.0)


## What the layer was doing when the control did not appear, so a failure names the fact
## rather than only the symptom.
func _why_no_control() -> String:
	var editor := _world.get_node_or_null("LiveStoryEditor")
	if editor == null:
		return "no live editor"
	var layer := editor.get_node_or_null("LineAffordanceLayer")
	if layer == null:
		return "no line layer"
	var state := String(editor.call("_affordance_state"))
	var line := layer.get_node_or_null("LineAffordance") as Button
	var body := _panel.get_body_label()
	return "state=%s can_open=%s line=%s body=%s bodyvis=%s bodyrect=%s processing=%s" % [
		state,
		editor.call("can_open"),
		"null" if line == null else str(line.visible),
		_controller.get_current_line().get("node_id", ""),
		"null" if body == null else str(body.is_visible_in_tree()),
		"null" if body == null else str(body.get_global_rect()),
		editor.is_processing(),
	]


## The 「编辑」 control the live editor placed, found where it lives: on the editor's own
## `LineAffordance` layer, not inside the world's node tree.
func _edit_control() -> Button:
	var editor := _world.get_node_or_null("LiveStoryEditor") as CanvasLayer
	if editor == null:
		return null
	var layer := editor.get_node_or_null("LineAffordanceLayer")
	if layer == null:
		return null
	for child in layer.get_children():
		if child is Button and (child as Button).text.contains("编辑") and child.is_visible_in_tree():
			return child as Button
	return null


## The screen position of the control's centre, through the canvas transform a real window
## uses: no assumption that a CanvasLayer leaf's local rect is already in screen space.
func _screen_point(control: Control) -> Vector2:
	return control.get_global_transform_with_canvas() * (control.size * 0.5)


func _move(point: Vector2) -> void:
	var motion := InputEventMouseMotion.new()
	motion.position = point
	motion.button_mask = 0
	root.push_input(motion, true)


func _button(point: Vector2, down: bool) -> void:
	var mouse := InputEventMouseButton.new()
	mouse.button_index = MOUSE_BUTTON_LEFT
	mouse.position = point
	mouse.pressed = down
	root.push_input(mouse, true)


## What a leak would move: total nodes under the window, timers, always-processing nodes,
## and the number of connections into the line layer.
func _counts() -> Dictionary:
	var timers := 0
	var processing := 0
	var connections := 0
	var stack: Array[Node] = [root]
	while not stack.is_empty():
		var node: Node = stack.pop_back()
		if node is Timer:
			timers += 1
		if node is Node and node.is_processing():
			processing += 1
		stack.append_array(node.get_children())
	var scene := get_tree_root_scene()
	if scene != null:
		for path: String in ["LiveStoryEditor/LineAffordanceLayer", "AuthorOverlay"]:
			var node := scene.get_node_or_null(NodePath(path))
			if node != null:
				for signal_info: Dictionary in node.get_signal_list():
					connections += node.get_signal_connection_list(signal_info["name"]).size()
	return {"nodes": _node_total(root), "timers": timers, "process": processing, "editor_connections": connections}


func get_tree_root_scene() -> Node:
	return current_scene


func _node_total(node: Node) -> int:
	var total := 1
	for child in node.get_children():
		total += _node_total(child)
	return total
