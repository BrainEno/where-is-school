extends SceneTree
## Developer Debug Mode story-state window: the panel offers it, the window reads
## GameState's snapshot, the current objective, dict-valued flags as check records,
## NarrativeState's knowledge entries and the live dialogue cursor, the search box
## filters, every value is shown under its own label, and the whole pass is
## read-only - opening and refreshing the window changes no flag, no knowledge
## entry and no objective. Isolated data directory required.

const Harness := preload("res://tests/test_harness.gd")
const Main := preload("res://scenes/main/main.tscn")
const Entry := preload("res://scripts/ui/debug_entry.gd")
const StoryEntry := preload("res://scripts/ui/story_editor_entry.gd")

var _check := Harness.Checker.new()
var _world: Node
var _settings: Node
var _session: Node


func _initialize() -> void:
	Harness.arm_watchdog(self, 180.0, "debug_state_test.gd")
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
	Harness.clear_session_state(self)
	_settings = Harness.ensure_autoload(self, "Settings", "res://scripts/autoload/settings_manager.gd")
	_session = Harness.ensure_autoload(self, "Session", "res://scripts/ui/game_session.gd")
	if not _check.expect(
		_settings != null and _session != null
			and bool(_session.call("is_processing_shortcut_input")),
		"The owner of the debug keys is not receiving shortcut input"
	):
		Harness.finish(self, _check.failures, "")
		return
	StoryEntry.window_forced = 1
	StoryEntry.debug_run = true
	await _boot_world()

	Harness.stage = "install the mode"
	_press(Entry.key_for(&"panel"))
	var installed := await Harness.wait_until(
		func() -> bool: return Entry.installed(root) != null, 4.0
	)
	if not _check.expect(installed, "F10 did not install the debug manager"):
		Harness.finish(self, _check.failures, "")
		return
	var manager := Entry.installed(root)
	var panel := manager.get_node_or_null(^"DebugPanel")
	if not _check.expect(panel != null, "The panel is missing"):
		Harness.finish(self, _check.failures, "")
		return
	_check.expect(
		_find_button(panel, "打开状态检视（旗标 / 目标 / 知识）") != null,
		"The panel's story-state button is missing"
	)
	var state_window := manager.get_node_or_null(^"DebugState")
	if not _check.expect(state_window != null, "The story-state window is missing"):
		Harness.finish(self, _check.failures, "")
		return
	_check.expect(not bool(state_window.get("visible")), "The window opens with the mode")

	Harness.stage = "seeded facts appear under their own labels"
	var game_state := root.get_node(^"GameState")
	var narrative := root.get_node(^"NarrativeState")
	game_state.call("set_flag", StoryFlags.TEXTBOOK_MISSING, true)
	game_state.call("set_flag", StoryFlags.OBJECTIVE_KEY, "find_the_textbook")
	game_state.call(
		"set_flag", StoryFlags.check_record_flag(&"student", &"probe_check"),
		{"success": true, "roll": 4}
	)
	var recorded: bool = narrative.call(
		"record", &"debug_state_probe", int(NarrativeEntry.Source.OBSERVED),
		&"protagonist", "检定探针"
	)
	_check.expect(recorded, "The knowledge probe could not be recorded")
	var snapshot_before: Dictionary = game_state.call("get_snapshot")
	var knowledge_before := (narrative.call("get_entries") as Array).size()
	state_window.call("set_shown", true)
	await process_frame
	var list := _find_node(state_window, "StateList") as ItemList
	var detail := _find_node(state_window, "StateDetail") as Label
	var status := _find_node(state_window, "StateStatus") as Label
	var search := _find_node(state_window, "StateSearch") as LineEdit
	var refresh := _find_node(state_window, "RefreshState") as Button
	if not _check.expect(
		list != null and detail != null and status != null and search != null and refresh != null,
		"The story-state window's controls are missing"
	):
		Harness.finish(self, _check.failures, "")
		return
	_check.expect(_list_has(list, "目标 · find_the_textbook"), "The objective is not listed")
	_check.expect(
		_list_has(list, "旗标 · textbook_missing = true"),
		"A seeded bool flag is not listed with its value"
	)
	_check.expect(
		_list_has(list, "检定 · ") and _list_has(list, "→ 成功"),
		"The check record is not listed as a verdict"
	)
	_check.expect(
		_list_has(list, "知识 · debug_state_probe"),
		"The knowledge entry is not listed"
	)

	Harness.stage = "each row explains its own fields"
	var probe_index := _index_of(list, "知识 · debug_state_probe")
	if not _check.expect(probe_index >= 0, "The knowledge row is missing"):
		Harness.finish(self, _check.failures, "")
		return
	list.item_selected.emit(probe_index)
	await process_frame
	_check.expect(detail.text.contains("entry_id"), "The detail hides the entry id")
	_check.expect(detail.text.contains("source"), "The detail hides the source")
	_check.expect(detail.text.contains("检定探针"), "The detail hides the entry text")
	var flag_index := _index_of(list, "旗标 · textbook_missing = true")
	if not _check.expect(flag_index >= 0, "The flag row is missing"):
		Harness.finish(self, _check.failures, "")
		return
	list.item_selected.emit(flag_index)
	await process_frame
	_check.expect(detail.text.contains("名称（flag）"), "The detail hides the flag's name field")
	_check.expect(detail.text.contains("值（value）"), "The detail hides the flag's value field")

	Harness.stage = "the search box filters by name"
	search.text = "textbook"
	search.text_changed.emit("textbook")
	await process_frame
	_check.expect(
		list.item_count >= 1 and _list_has(list, "textbook_missing"),
		"The filter hid the flag it should keep (%d rows)" % list.item_count
	)
	_check.expect(not _list_has(list, "知识 · debug_state_probe"), "The filter kept a non-match")
	search.text = ""
	search.text_changed.emit("")
	await process_frame

	Harness.stage = "a live conversation shows its cursor"
	var controller := _world.get_node_or_null(^"DialogueController")
	if _check.expect(controller != null, "The dialogue controller is missing"):
		_check.expect(
			bool(controller.call("play_conversation", &"student")),
			"The classroom conversation would not start"
		)
		var running := await Harness.wait_until(
			func() -> bool:
				var runtime: Variant = controller.call("get_runtime")
				return runtime != null and bool(runtime.call("is_active")),
			4.0
		)
		_check.expect(running, "The conversation never became active")
		refresh.pressed.emit()
		await process_frame
		_check.expect(
			_list_has(list, "对白游标 · student / "),
			"The live dialogue cursor is not listed (%d rows)" % list.item_count
		)

	Harness.stage = "the whole pass writes nothing"
	refresh.pressed.emit()
	await process_frame
	var snapshot_after: Dictionary = game_state.call("get_snapshot")
	_check.expect(
		snapshot_after == snapshot_before,
		"Reading the state window changed the flags: %s vs %s"
			% [str(snapshot_after), str(snapshot_before)]
	)
	_check.expect(
		(narrative.call("get_entries") as Array).size() == knowledge_before,
		"Reading the state window changed the knowledge entries"
	)
	_check.expect(
		status.text.contains("只读"),
		"The status does not say the snapshot is read-only: %s" % status.text
	)

	Harness.stage = "shutdown takes the window with the mode"
	# F10 only toggles the panel; the mode stays installed so the next F10 can
	# bring the panel back. The shutdown button is what takes everything down.
	_press(Entry.key_for(&"panel"))
	var panel_down := await Harness.wait_until(
		func() -> bool: return not panel.is_visible_in_tree(), 4.0
	)
	_check.expect(panel_down, "F10 did not take the panel down")
	_check.expect(
		Entry.installed(root) != null,
		"F10 uninstalled the mode (it only toggles the panel)"
	)
	Entry.shutdown(root)
	_check.expect(
		Entry.installed(root) == null,
		"The shutdown button left the mode installed"
	)
	_check.expect(
		_find_node(root, "DebugState") == null,
		"The story-state window outlived the mode"
	)
	_check.expect(
		_find_node(root, "DebugPanel") == null,
		"The panel outlived the mode"
	)
	Harness.finish(self, _check.failures, "")


func _boot_world() -> void:
	_world = Main.instantiate()
	var opening := _world.get_node(^"OpeningSequence") as OpeningSequence
	opening.autostart = false
	root.add_child(_world)
	current_scene = _world
	opening.allow_player_control()
	_world.get_node(^"InnerVoiceDirector").set_process(false)
	var ui := _world.get_node(^"GameUI") as GameUI
	ui.fade.set_clear()
	await process_frame


func _press(key: Key) -> void:
	var event := InputEventKey.new()
	event.keycode = key
	event.pressed = true
	root.push_input(event)
	var release := InputEventKey.new()
	release.keycode = key
	release.pressed = false
	release.echo = false
	root.push_input(release)


func _list_has(list: ItemList, text: String) -> bool:
	return _index_of(list, text) >= 0


func _index_of(list: ItemList, text: String) -> int:
	for index in list.item_count:
		if text in String(list.get_item_text(index)):
			return index
	return -1


func _find_button(node: Node, text: String) -> Button:
	if node is Button and String((node as Button).text) == text:
		return node
	for child in node.get_children():
		var found := _find_button(child, text)
		if found != null:
			return found
	return null


func _find_node(node: Node, name: String) -> Node:
	if String(node.name) == name:
		return node
	for child in node.get_children():
		var found := _find_node(child, name)
		if found != null:
			return found
	return null
