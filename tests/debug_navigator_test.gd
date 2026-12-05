extends SceneTree
## Developer Debug Mode navigator (Phase F): the list is exactly what
## data/story/locations.json declares, the first press arms a confirmation and the
## second commits, the jump goes through LocationHost.load_location directly so the
## save file is never touched and the arrival flow never runs, CURRENT_LOCATION
## follows the player quietly, the return button walks back, and a host refusal
## (no usable spawn) is explained while the player stays put. Isolated data
## directory required.

const Harness := preload("res://tests/test_harness.gd")
const Main := preload("res://scenes/main/main.tscn")
const Entry := preload("res://scripts/ui/debug_entry.gd")
const StoryEntry := preload("res://scripts/ui/story_editor_entry.gd")

var _check := Harness.Checker.new()
var _world: Node
var _settings: Node
var _session: Node


func _initialize() -> void:
	Harness.arm_watchdog(self, 180.0, "debug_navigator_test.gd")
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
		_find_button(panel, "打开场景导航") != null,
		"The panel's navigator button is missing"
	)

	Harness.stage = "the window lists what locations.json declares"
	var navigator := manager.get_node_or_null(^"DebugNavigator")
	if not _check.expect(navigator != null, "The navigator window is missing"):
		Harness.finish(self, _check.failures, "")
		return
	_check.expect(not bool(navigator.get("visible")), "The navigator opens with the mode")
	navigator.call("set_shown", true)
	await process_frame
	var list := _find_node(navigator, "LocationList") as ItemList
	var current := _find_node(navigator, "Current") as Label
	var detail := _find_node(navigator, "Detail") as Label
	var status := _find_node(navigator, "Status") as Label
	var undeclared := _find_node(navigator, "Undeclared") as Label
	if _check.expect(undeclared != null, "The undeclared-scene list is missing"):
		_check.expect(
			undeclared.text.contains("locations.json") and undeclared.text.contains("不判断用途"),
			"The undeclared list does not say it lists paths only: %s" % undeclared.text
		)
	var go := _find_node(navigator, "GoButton") as Button
	var back := _find_node(navigator, "BackButton") as Button
	if not _check.expect(
		list != null and current != null and detail != null and status != null
			and go != null and back != null,
		"The navigator's controls are missing"
	):
		Harness.finish(self, _check.failures, "")
		return
	_check.expect(list.item_count >= 20, "The catalog list is short: %d" % list.item_count)
	_check.expect(
		_list_has(list, "classroom") and _list_has(list, "corridor"),
		"The declared locations are not all listed"
	)
	_check.expect(current.text.contains("classroom"), "The start room is not the current one")
	_check.expect(back.disabled, "Return is offered before any teleport happened")

	Harness.stage = "selecting a room shows its declared scene and spawn"
	var corridor_index := _index_of(list, "corridor")
	if not _check.expect(corridor_index >= 0, "corridor is not in the list"):
		Harness.finish(self, _check.failures, "")
		return
	list.item_selected.emit(corridor_index)
	await process_frame
	_check.expect(
		detail.text.contains("res://scenes/locations/corridor/corridor.tscn"),
		"The detail hides the scene path: %s" % detail.text
	)
	_check.expect(detail.text.contains("声明出生点"), "The detail hides the declared spawn")
	_check.expect(detail.text.contains("地点 ID"), "The detail hides the location id")
	var spawn_pick := _find_node(navigator, "SpawnPick") as OptionButton
	if not _check.expect(spawn_pick != null, "The spawn picker is missing"):
		Harness.finish(self, _check.failures, "")
		return
	var has_from_classroom := false
	for option in spawn_pick.item_count:
		if String(spawn_pick.get_item_text(option)) == "FromClassroom":
			has_from_classroom = true
	_check.expect(
		has_from_classroom,
		"The probed spawn markers are not offered: %d option(s)" % spawn_pick.item_count
	)
	_check.expect(
		status.text.contains("请明选一个"),
		"The invalid declared spawn was not explained: %s" % status.text
	)

	Harness.stage = "a jump without a chosen spawn is refused before arming"
	go.pressed.emit()
	await process_frame
	_check.expect(
		not go.text.contains("确认：传送到"),
		"A placeholder spawn armed the confirmation anyway"
	)
	_check.expect(
		status.text.contains("还没有出生点"),
		"The missing spawn choice was not explained: %s" % status.text
	)

	Harness.stage = "the first press only arms the confirmation"
	spawn_pick.select(_index_of_text(spawn_pick, "FromClassroom"))
	var save_path := String(ProjectSettings.globalize_path("user://save.json"))
	var save_before := (
		FileAccess.get_modified_time(save_path) if FileAccess.file_exists(save_path) else 0
	)
	go.pressed.emit()
	await process_frame
	_check.expect(go.text.contains("确认：传送到"), "The first press did not arm a confirmation")
	var host := _world.get_node(^"LocationHost")
	_check.expect(
		String((host.call("get_current") as LocationRoot).location_id) == "classroom",
		"The first press already moved the player"
	)

	Harness.stage = "the second press teleports without writing the save"
	go.pressed.emit()
	var arrived := await Harness.wait_until(
		func() -> bool: return _at(host, &"corridor"), 6.0
	)
	if not _check.expect(arrived, "The confirmed teleport did not arrive"):
		Harness.finish(self, _check.failures, "")
		return
	_check.expect(
		current.text.contains("corridor"),
		"The current-room line did not follow the jump: %s" % current.text
	)
	var state := root.get_node_or_null(^"GameState")
	if _check.expect(state != null, "GameState is missing"):
		_check.expect(
			String(state.call("get_flag", StoryFlags.CURRENT_LOCATION)) == "corridor",
			"CURRENT_LOCATION did not follow the jump: %s"
				% String(state.call("get_flag", StoryFlags.CURRENT_LOCATION))
		)
	var save_after := (
		FileAccess.get_modified_time(save_path) if FileAccess.file_exists(save_path) else 0
	)
	_check.expect(save_before == save_after, "The teleport wrote the save file")
	_check.expect(
		status.text.contains("未写存档"),
		"The status does not admit the jump skipped the save: %s" % status.text
	)
	_check.expect(not back.disabled, "Return stayed disabled after a successful jump")

	Harness.stage = "one click walks back"
	back.pressed.emit()
	var back_home := await Harness.wait_until(
		func() -> bool: return _at(host, &"classroom"), 6.0
	)
	_check.expect(back_home, "Return did not walk back to the start room")
	var save_back := (
		FileAccess.get_modified_time(save_path) if FileAccess.file_exists(save_path) else 0
	)
	_check.expect(save_before == save_back, "The return trip wrote the save file")

	Harness.stage = "a refused jump explains itself and changes nothing"
	var refused: bool = navigator.call(
		"_attempt",
		"res://scenes/locations/corridor/corridor.tscn",
		StringName("NoSuchSpawnMarker"),
		&"corridor"
	)
	await process_frame
	_check.expect(not refused, "A jump with no usable spawn reported success")
	_check.expect(
		status.text.contains("传送被拒绝"),
		"The refusal was not explained: %s" % status.text
	)
	_check.expect(
		String((host.call("get_current") as LocationRoot).location_id) == "classroom",
		"A refused jump still moved the player"
	)

	Harness.stage = "shutdown leaves no navigator behind"
	navigator.call("set_shown", false)
	var close := _find_button(manager, "关闭调试模式")
	if not _check.expect(close != null, "The shutdown button is missing"):
		Harness.finish(self, _check.failures, "")
		return
	close.pressed.emit()
	var gone := await Harness.wait_until(
		func() -> bool: return Entry.installed(root) == null, 4.0
	)
	if not _check.expect(gone, "Shutdown left the manager behind"):
		Harness.finish(self, _check.failures, "")
		return
	_check.expect(
		_find_node(root, "DebugNavigator") == null,
		"The navigator window outlived the mode"
	)

	StoryEntry.window_forced = -1
	paused = false
	_world.queue_free()
	await process_frame
	Harness.finish(
		self,
		_check.failures,
		"The navigator jumps between declared rooms without touching the save file"
	)


func _boot_world() -> void:
	Harness.stage = "actual classroom loading"
	_world = Main.instantiate()
	var opening := _world.get_node(^"OpeningSequence") as OpeningSequence
	opening.autostart = false
	root.add_child(_world)
	current_scene = _world
	opening.allow_player_control()
	_world.get_node(^"InnerVoiceDirector").set_process(false)
	await process_frame
	await process_frame


func _press(key: Key) -> void:
	var event := InputEventKey.new()
	event.keycode = key
	event.physical_keycode = key
	event.pressed = true
	root.push_input(event, true)
	var release := InputEventKey.new()
	release.keycode = key
	release.physical_keycode = key
	release.pressed = false
	root.push_input(release, true)


func _at(host: Node, id: StringName) -> bool:
	if host == null or not host.has_method("get_current"):
		return false
	var location: LocationRoot = host.call("get_current")
	return location != null and location.location_id == id


func _index_of_text(pick: OptionButton, text: String) -> int:
	for option in pick.item_count:
		if String(pick.get_item_text(option)) == text:
			return option
	return 0


func _list_has(list: ItemList, text: String) -> bool:
	return _index_of(list, text) >= 0


func _index_of(list: ItemList, text: String) -> int:
	for index in list.item_count:
		if String(list.get_item_text(index)) == text:
			return index
	return -1


func _find_button(node: Node, text: String) -> Button:
	if node is Button and (node as Button).text == text:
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
