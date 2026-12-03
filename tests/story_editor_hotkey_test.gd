extends SceneTree
## The author's key, pressed the way a hand presses it (#395, #396): through
## `Session._shortcut_input`, twenty times over, on a world that keeps playing.
##
## The defects this covers are the two that made the mode unusable in a real window: a
## press that appeared to do nothing, and a second press that left the game stuttering.
## Both are answerable only in the engine - node counts, signal counts, pause state and
## whether the dialogue still advances are facts about a running tree, not about a switch
## variable - so the assertions below read those and never a private flag alone.
##
## Run: godot --headless --path . --script res://tests/story_editor_hotkey_test.gd -- --dev-run

const Harness := preload("res://tests/test_harness.gd")
const Main := preload("res://scenes/main/main.tscn")
const Entry := preload("res://scripts/ui/story_editor_entry.gd")
const CYCLES := 22
const SAME := &"st_reciting"

var _check := Harness.Checker.new()
var _world: Node
var _session: Node
var _settings: Node
var _ui: GameUI
var _panel: DialoguePanel
var _controller: DialogueController
var _runtime: DialogueRuntime


func _initialize() -> void:
	Harness.arm_watchdog(self, 240.0, "story_editor_hotkey_test.gd")
	call_deferred("_run")


func _run() -> void:
	if not _check.expect("--dev-run" in OS.get_cmdline_user_args(),
			"This suite drives the development window's key; run it with -- --dev-run") \
			or not _check.expect(not Entry.live_editing_allowed(), "Harness window should be refused"):
		Harness.finish(self, _check.failures, "")
		return
	Entry.window_forced = 1
	Harness.ensure_state_autoloads(self)
	Harness.clear_session_state(self)
	_settings = root.get_node(^"Settings")
	(root.get_node(^"Loc") as Node).call("set_locale", "zh-CN")
	_settings.call("set_story_editor_enabled", true)
	await _boot()
	await _start_line()
	await _verify_key_reaches_the_owner()
	await _verify_many_cycles()
	await _verify_closed_editor_is_free()
	await _verify_special_closes()
	await _verify_dialogue_still_plays()
	_end()


# --- the key itself --------------------------------------------------------


## The engine hands F9 to `Session._shortcut_input` and to nothing else: the unit below is
## the input path from the event to the installed tool, not a call to `toggle()`.
func _verify_key_reaches_the_owner() -> void:
	Harness.stage = "F9 arrives through the session's shortcut handler"
	_session = root.get_node(^"Session")
	_check.expect(_session != null, "The session that owns the key is not running")
	if _session == null:
		return
	var before: bool = _settings.call("is_story_editor_enabled")
	_push_key(KEY_F9)
	await _settle_install()
	var after: bool = _settings.call("is_story_editor_enabled")
	_check.expect(after != before, "F9 did not reach the settings switch")
	_check.expect(Entry.installed(root) == null,
		"The key turned the mode off but left its bootstrap installed")
	# A repeated press is still one press; a chord is somebody else's.
	var repeated := _key(KEY_F9)
	repeated.echo = true
	root.push_input(repeated, true)
	_check.expect(not bool(_settings.call("is_story_editor_enabled")),
		"A held F9 flipped the mode back on")
	var chord := _key(KEY_F9)
	chord.ctrl_pressed = true
	root.push_input(chord, true)
	_check.expect(not bool(_settings.call("is_story_editor_enabled")),
		"Ctrl+F9 was taken as the author's key")
	_push_key(KEY_F9)
	await _settle_install()
	_check.expect(bool(_settings.call("is_story_editor_enabled")) and Entry.installed(root) != null,
		"The key could not turn the mode back on")


## Twenty-two off/on cycles, each through the key, each verified against the tree rather
## than the switch: exactly one bootstrap, one overlay, one live editor, one scene
## connection, and no growth in nodes or objects from the first cycle to the last.
func _verify_many_cycles() -> void:
	Harness.stage = "%d F9 cycles leave nothing behind" % CYCLES
	var first := {}
	for cycle in CYCLES:
		_push_key(KEY_F9)
		await _settle_install()
		if not _check.expect(Entry.installed(root) == null and not _world.has_node(^"LiveStoryEditor")
				and not _world.has_node(^"AuthorOverlay"),
				"Cycle %d: the mode went off but its nodes stayed (bootstrap=%s live=%s overlay=%s)" % [
					cycle + 1, str(Entry.installed(root) != null),
					str(_world.has_node(^"LiveStoryEditor")), str(_world.has_node(^"AuthorOverlay"))]):
			return
		_check.expect(not paused,
			"Cycle %d: turning the mode off left the tree paused" % (cycle + 1))
		_push_key(KEY_F9)
		await _settle_install()
		if not _check.expect(_count("StoryEditor") == 1 and _count("LiveStoryEditor") == 1
				and _count("AuthorOverlay") == 1 and _attach_connections() == 1,
				"Cycle %d: duplicates after re-enabling (bootstrap=%d live=%d overlay=%d scene=%d)" % [
					cycle + 1, _count("StoryEditor"), _count("LiveStoryEditor"),
					_count("AuthorOverlay"), _attach_connections()]):
			return
		# A press while the editor is open puts it away, not the whole mode: the key is
		# the mode's switch, and the open editor is the mode.
		if cycle == 0:
			first = _inventory()
	# Node and object counts are stable, and the scene stays untouched.
	var last := _inventory()
	_check.expect(last["nodes"] == first["nodes"],
		"The tree grew across %d cycles (%d -> %d nodes)" % [CYCLES, first["nodes"], last["nodes"]])
	_check.expect(abs(int(last["objects"]) - int(first["objects"])) <= 2,
		"Engine objects drifted across %d cycles (%d -> %d)" % [
			CYCLES, first["objects"], last["objects"]])
	_check.expect(last["timers"] == first["timers"],
		"Timers accumulated across the cycles (%d -> %d)" % [first["timers"], last["timers"]])


## With the mode on and no editor open, a closed editor must cost nothing per frame: the
## layer is driven by events now, and this is the assertion that keeps it that way.
func _verify_closed_editor_is_free() -> void:
	Harness.stage = "a closed editor does no per-frame layout work"
	var editor := _editor()
	if not _check.expect(editor != null, "The live editor is not installed"):
		return
	if bool(editor.call("is_editing")):
		_editor().call("close_editor")
		await _settle_install()
	var layer := editor.find_child("LineAffordanceLayer", true, false)
	var line_button := editor.find_child("LineAffordance", true, false) as Button
	var flips := {"n": 0}
	line_button.visibility_changed.connect(func() -> void: flips["n"] += 1)
	# What the layer last applied, or nothing before its first pass: either way it must not
	# change on a frame where nothing else did. `_applied` is the dictionary `sync` compares
	# against, so a change here is a change that was applied to a control.
	var applied_before: Variant = layer.get("_applied")
	for i in 120:
		await process_frame
	_check.expect(flips["n"] == 0,
		"A closed editor changed the control's visibility %d times in 120 frames" % flips["n"])
	_check.expect(layer.get("_applied") == applied_before,
		"A closed editor's layer applied a change on a frame where nothing moved")
	_check.expect(editor.is_processing(),
		"The editor stopped processing; the pause-menu state would go stale")


# --- the closes that are not the simple one --------------------------------


func _verify_special_closes() -> void:
	Harness.stage = "closing while editing, with unapplied input, and while busy"
	if _count("LiveStoryEditor") == 0:
		_push_key(KEY_F9)
		await _settle_install()
	if not await _reopen_line():
		return
	# 1. Editing, with text typed and never applied: the key closes the editor, and the
	#    input is kept in the draft rather than destroyed with the widget.
	var editor := _editor()
	editor.call("open_editor")
	await process_frame
	editor.call("_begin")
	await process_frame
	var body := editor.find_child("InlineBody", true, false) as TextEdit
	body.text = "现场测试：关掉开关时不该丢的输入。"
	_push_key(KEY_F9) # closes the editor, and with it the mode
	await _settle_install()
	_check.expect(Entry.installed(root) == null and not _world.has_node(^"LiveStoryEditor"),
		"The key while editing did not put the mode away")
	_check.expect(not paused, "Closing the mode from inside the editor left the tree paused")
	_check.expect(not _controller._author_editing and not _panel._edit_line.is_valid(),
		"Closing the mode from inside the editor left the panel in author mode")
	# 2. The key again: back on, and the unapplied input is still there to recover.
	_push_key(KEY_F9)
	await _settle_install()
	if not await _reopen_line():
		return
	var recovered: Dictionary = _editor().get("store").get("live_buffer")
	_check.expect(String(recovered.get("text", "")) == "现场测试：关掉开关时不该丢的输入。",
		"The typed text did not survive the mode going off (kept=%s)" % str(recovered.get("text", "")))
	_check.expect(_editor().find_child("ResumeInput", true, false) != null,
		"The editor has no way to take the kept input back")
	# 3. Rapid toggling: three presses inside one frame. The mode is a switch, so three
	#    presses from on end off - and whatever it ends on, the tree must agree with it.
	var was_on: bool = _settings.call("is_story_editor_enabled")
	for i in 3:
		_push_key(KEY_F9)
	await _settle_install()
	var now_on: bool = _settings.call("is_story_editor_enabled")
	# Three flips from either state land on its opposite.
	_check.expect(now_on != was_on,
		"Three presses in one frame did not flip the switch three times (%s -> %s)" % [
			str(was_on), str(now_on)])
	_check.expect(_count("StoryEditor") <= 1 and _count("LiveStoryEditor") <= 1,
		"Rapid toggling duplicated the editor (bootstrap=%d live=%d)" % [
			_count("StoryEditor"), _count("LiveStoryEditor")])
	_check.expect((Entry.installed(root) != null) == now_on,
		"After rapid toggling the tree disagrees with the switch (on=%s installed=%s)" % [
			str(now_on), str(Entry.installed(root) != null)])
	if not now_on:
		_push_key(KEY_F9)
		await _settle_install()
	if not _check.expect(Entry.installed(root) != null, "The mode could not be turned back on"):
		return
	if not await _reopen_line():
		return
	# 4. A scene change with the mode on must reattach exactly once.
	scene_changed.emit()
	await _settle_install()
	_check.expect(_count("LiveStoryEditor") == 1 and _count("AuthorOverlay") == 1
			and _attach_connections() == 1,
		"A scene change duplicated the editor (live=%d overlay=%d scene=%d)" % [
			_count("LiveStoryEditor"), _count("AuthorOverlay"), _attach_connections()])
	# 5. Release pending: the mode goes off while a draft write is refused. Nothing may
	#    be freed, the text must stay on screen, and a later close finishes the release.
	var live := _editor()
	live.call("open_editor")
	await process_frame
	live.call("_begin")
	await process_frame
	(live.find_child("InlineBody", true, false) as TextEdit).text = "现场测试：写不进去时不能丢。"
	var script: Script = load("res://scripts/story_editor/draft_store.gd")
	var refusing: Variant = script.new("user://story_editor/refusal-test", true)
	refusing.blocked = "fixture refuses journal writes"
	var saved_store: Variant = live.get("store")
	live.set("store", refusing)
	_push_key(KEY_F9)
	await _settle_install()
	_check.expect(Entry.installed(root) != null and _world.has_node(^"LiveStoryEditor")
			and bool(live.call("is_editing")) and paused,
		"A refused draft write let the release destroy the editor holding the input")
	_check.expect((live.find_child("InlineBody", true, false) as TextEdit).text
			== "现场测试：写不进去时不能丢。",
		"The refused close lost the text on screen")
	live.set("store", saved_store)
	if not _check.expect(live.call("close_editor"),
			"A close with the real store, after a refusal, was itself refused"):
		return
	await _settle_install()
	_check.expect(Entry.installed(root) == null and not _world.has_node(^"LiveStoryEditor"),
		"The deferred release did not finish after the close succeeded")


## The game the author is standing in still plays. The mode being on is not allowed to make
## the dialogue stop advancing, and the editor must not be left holding the world.
func _verify_dialogue_still_plays() -> void:
	Harness.stage = "the story still advances with the mode on"
	if Entry.installed(root) == null:
		_push_key(KEY_F9)
		await _settle_install()
	if not _check.expect(not paused and not _controller._author_editing,
			"Game input is still held after the cycles"):
		return
	if not await _start_line():
		return
	var before := _runtime.get_current_node_id()
	var lines := {"n": 0}
	_controller.line_presented.connect(func(_line: Dictionary) -> void: lines["n"] += 1)
	_controller.select_choice(_runtime.get_available_choice_ids().find(&"leave"))
	await process_frame
	_check.expect(_runtime.get_current_node_id() != before,
		"Choosing an option with the mode on did not move the story")
	_check.expect(lines["n"] >= 1, "The choice presented no new line")
	_controller.advance_presentation()
	await process_frame


func _end() -> void:
	paused = false
	_world.queue_free()
	await process_frame
	Entry.window_forced = -1
	Harness.finish(self, _check.failures,
		"the author's key: one press per toggle through the session, %d round trips with no "
		% CYCLES + "duplicates or growth, an idle closed editor, the hard closes, and a story "
		+ "that still plays with the mode on")


# --- helpers ---------------------------------------------------------------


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
	_session = root.get_node_or_null(^"Session")
	root.size = Vector2i(1600, 900)
	scene_changed.emit()
	await process_frame


func _start_line() -> bool:
	var host := _world.get_node(^"LocationHost") as LocationHost
	if not _check.expect(await Harness.wait_until(func() -> bool: return host.get_current() != null, 8.0),
			"The classroom never loaded"):
		return false
	if _controller.is_busy():
		_controller.advance_presentation()
		await process_frame
	var student := host.get_current().find_interactable(&"student_talk")
	var interaction := _world.get_node(^"Player/InteractionController") as InteractionController
	interaction.request_activation(student)
	var ready: bool = await Harness.wait_until(func() -> bool:
		return _runtime.get_current_node_id() == SAME and _controller.has_pending_choices() \
			and not _panel._layout_dirty
	, 8.0)
	return _check.expect(ready, "The seated student's line did not settle on screen")


## Opens the mode's editor on the presented line through the same entry the pause menu
## uses, so the checks below start from a real edit rather than a `_begin` call.
func _reopen_line() -> bool:
	await _settle_install()
	var editor := _editor()
	if editor == null:
		return _check.expect(false, "No live editor to open")
	if bool(editor.call("is_editing")):
		editor.call("close_editor")
		await _settle_install()
	if paused:
		_check.expect(false, "The tree was paused before opening the editor")
		return false
	editor.call("open_editor")
	await process_frame
	return _check.expect(paused and bool(editor.call("is_editing")),
		"The live editor would not open on the presented line")


## The deferred install/teardown `Settings` schedules needs the frame it was scheduled on,
## plus the one after it for the nodes to leave the tree.
func _settle_install() -> void:
	for i in 3:
		await process_frame


func _editor() -> Node:
	return _world.get_node_or_null(^"LiveStoryEditor")


func _count(name: String) -> int:
	var total := 0
	var stack: Array[Node] = [root]
	while not stack.is_empty():
		var node: Node = stack.pop_back()
		if String(node.name) == name:
			total += 1
		for child in node.get_children():
			stack.append(child)
	return total


func _attach_connections() -> int:
	var total := 0
	for conn in scene_changed.get_connections():
		if String(conn["callable"].get_method()) == "_attach":
			total += 1
	return total


func _inventory() -> Dictionary:
	var timers := 0
	var stack: Array[Node] = [_world]
	while not stack.is_empty():
		var node: Node = stack.pop_back()
		if node is Timer:
			timers += 1
		if node.has_meta(&"unused"):
			pass
		for child in node.get_children():
			stack.append(child)
	return {
		"nodes": _count_nodes(root),
		"objects": Performance.get_monitor(Performance.OBJECT_COUNT),
		"timers": timers,
	}


func _count_nodes(node: Node) -> int:
	var total := 1
	for child in node.get_children():
		total += _count_nodes(child)
	return total


func _key(code: Key) -> InputEventKey:
	var key := InputEventKey.new()
	key.keycode = code
	key.physical_keycode = code
	key.pressed = true
	return key


## A press and its release, the way the engine delivers a keyboard click.
func _push_key(code: Key) -> void:
	root.push_input(_key(code), true)
	var up := _key(code)
	up.pressed = false
	root.push_input(up, true)
