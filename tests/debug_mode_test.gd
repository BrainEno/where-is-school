extends SceneTree
## Developer Debug Mode (#395 follow-up): F10 through the window's own shortcut path
## installs exactly one manager, shows and hides the panel, toggles the information
## strip, drives the story-editor switch from the panel, shuts the mode down with
## nothing left behind, refuses the key in a player-shaped run, keeps every debug
## hotkey clear of the player's controls, and leaves the retail export presets
## without a debug entry. Isolated data directory required: the panel's key config
## lives in `user://debug_mode.cfg` and the switch writes a preferences file.

const Harness := preload("res://tests/test_harness.gd")
const Main := preload("res://scenes/main/main.tscn")
const Entry := preload("res://scripts/ui/debug_entry.gd")
const StoryEntry := preload("res://scripts/ui/story_editor_entry.gd")

var _check := Harness.Checker.new()
var _world: Node
var _settings: Node
var _session: Node


func _initialize() -> void:
	Harness.arm_watchdog(self, 180.0, "debug_mode_test.gd")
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
	# The scripted harness speaks as the development window the key is meant for -
	# the same seam the story editor tests use, shared through StoryEditorEntry.
	StoryEntry.window_forced = 1
	StoryEntry.debug_run = true
	await _boot_world()
	var key := Entry.key_for(&"panel")

	Harness.stage = "a player-shaped run does not answer the debug key"
	StoryEntry.window_forced = 0
	_press(key)
	await process_frame
	await process_frame
	_check.expect(Entry.installed(root) == null, "F10 installed the mode in a player-shaped run")
	StoryEntry.window_forced = 1

	Harness.stage = "F10 installs one manager with a visible panel"
	_press(key)
	var installed := await Harness.wait_until(
		func() -> bool: return Entry.installed(root) != null, 4.0
	)
	if not _check.expect(installed, "F10 did not install the debug manager"):
		Harness.finish(self, _check.failures, "")
		return
	if not _check.expect(_one_manager(), "More than one debug manager after one press"):
		Harness.finish(self, _check.failures, "")
		return
	var manager := Entry.installed(root)
	_check.expect(manager.call("is_panel_visible"), "The panel did not open with the mode")
	_check.expect(not manager.call("is_overlay_visible"), "The information strip starts off")

	Harness.stage = "F10 hides and shows the panel without touching the mode"
	_press(key)
	await process_frame
	_check.expect(
		not manager.call("is_panel_visible") and Entry.installed(root) == manager,
		"F10 did not just hide the panel"
	)
	_press(key)
	await process_frame
	_check.expect(manager.call("is_panel_visible"), "F10 did not show the panel again")

	Harness.stage = "the information strip toggles from the panel"
	var toggle := _find_toggle(manager, "显示场景 / 房间 / 对白节点 / 帧率")
	if _check.expect(toggle != null, "The overlay toggle is missing"):
		toggle.button_pressed = true
		await process_frame
		_check.expect(manager.call("is_overlay_visible"), "The strip did not turn on")
		var label := manager.get_node_or_null(^"DebugOverlay/DebugFacts")
		_check.expect(
			label != null and String((label as Label).text).contains(String(_world.name)),
			"The strip does not name the scene: %s" % (String((label as Label).text) if label != null else "no label")
		)
		toggle.button_pressed = false
		await process_frame
		_check.expect(not manager.call("is_overlay_visible"), "The strip did not turn off")

	Harness.stage = "a right click over the game shows and copies the place and coordinates"
	# The handler itself, driven directly first: filter, copy, toast - the same path
	# the event takes, without depending on which label sits under a screen point.
	var click := InputEventMouseButton.new()
	click.button_index = MOUSE_BUTTON_RIGHT
	click.pressed = true
	manager.set("last_copied_text", "")
	manager.call("_unhandled_input", click)
	var handled := String(manager.get("last_copied_text"))
	if _check.expect(
		handled.contains("location=") and handled.contains("player=") and handled.contains("scene="),
		"The right-click handler did not assemble the debug line: %s" % handled
	):
		var toast := manager.get_node_or_null(^"DebugCopyToast")
		_check.expect(
			toast != null and (toast as CanvasLayer).visible
				and String((manager.get_node_or_null(^"DebugCopyToast/ToastText") as Label).text) == handled,
			"The copied line was not shown on the toast"
		)
	# Then the same press through the engine's input path, at a point clear of the
	# panel (top-right), the objective label (top-left band) and the dialogue band.
	manager.set("last_copied_text", "")
	click.position = Vector2(1100.0, 400.0)
	root.push_input(click, true)
	await process_frame
	_check.expect(
		String(manager.get("last_copied_text")).contains("location="),
		"A right-click over the game did not reach the debug handler: %s"
			% String(manager.get("last_copied_text"))
	)

	Harness.stage = "the location schematic toggles and carries the physical coordinates"
	var map_toggle := _find_toggle(manager, "显示小地图与主角物理坐标")
	if _check.expect(map_toggle != null, "The minimap toggle is missing"):
		map_toggle.button_pressed = true
		await process_frame
		_check.expect(manager.call("is_minimap_visible"), "The schematic did not turn on")
		_check.expect(
			manager.call("minimap_point_count") >= 1,
			"The schematic has no points to draw"
		)
		var coords := String(manager.call("minimap_coords_text"))
		_check.expect(
			coords.contains("X="),
			"The schematic does not show the physical coordinates: %s" % coords
		)
		map_toggle.button_pressed = false
		await process_frame
		_check.expect(not manager.call("is_minimap_visible"), "The schematic did not turn off")

	Harness.stage = "the panel's story-editor button drives the same switch as F9"
	var editor_button := _find_button(manager, "切换剧情编辑器（与 F9 同效）")
	if _check.expect(editor_button != null, "The story-editor button is missing"):
		editor_button.pressed.emit()
		var opened := await Harness.wait_until(
			func() -> bool: return StoryEntry.installed(root) != null, 4.0
		)
		_check.expect(opened, "The panel did not open the story editor")
		editor_button.pressed.emit()
		var closed := await Harness.wait_until(
			func() -> bool: return StoryEntry.installed(root) == null, 4.0
		)
		_check.expect(closed, "The panel did not close the story editor again")

	Harness.stage = "shutdown leaves nothing behind"
	if not await _shutdown_once(manager):
		Harness.finish(self, _check.failures, "")
		return
	if not _check.expect(_no_debug_nodes(), "A debug node survived shutdown"):
		Harness.finish(self, _check.failures, "")
		return

	Harness.stage = "F10 reinstalls after shutdown"
	_press(key)
	var back := await Harness.wait_until(
		func() -> bool: return Entry.installed(root) != null, 4.0
	)
	if not _check.expect(back, "F10 did not bring the mode back after shutdown"):
		Harness.finish(self, _check.failures, "")
		return
	manager = Entry.installed(root)
	_check.expect(manager.call("is_panel_visible"), "The panel did not reopen with the mode")

	Harness.stage = "ten shutdown/install cycles do not grow the tree"
	var before := _counts()
	for index in 10:
		if not await _shutdown_once(Entry.installed(root)):
			_check.fail("Cycle %d did not shut the mode down" % (index + 1))
			Harness.finish(self, _check.failures, "")
			return
		_press(key)
		var reinstalled := await Harness.wait_until(
			func() -> bool: return Entry.installed(root) != null, 4.0
		)
		if not _check.expect(reinstalled, "Cycle %d did not reinstall the mode" % (index + 1)):
			Harness.finish(self, _check.failures, "")
			return
		await process_frame
	var after := _counts()
	_check.expect(
		after["nodes"] - before["nodes"] <= 2,
		"Node count grew across ten cycles: %d -> %d" % [before["nodes"], after["nodes"]]
	)
	_check.expect(
		after["timers"] <= before["timers"],
		"Timer count grew across ten cycles: %d -> %d" % [before["timers"], after["timers"]]
	)

	Harness.stage = "debug hotkeys never collide with the player's controls"
	for action: Variant in Entry.DEFAULT_KEYS:
		var bound := Entry.key_for(StringName(action))
		_check.expect(
			bound != StoryEntry.HOTKEY and bound != KEY_F11,
			"%s collides with a reserved key (%s)" % [String(action), Entry._key_name(bound)]
		)
		_check.expect(
			not _in_input_map(bound),
			"%s is bound in the player's input map" % String(action)
		)

	Harness.stage = "a conflicting key config is refused, a free one is taken"
	var config := ConfigFile.new()
	config.set_value("hotkeys", "panel", "F9")
	_check.expect(config.save(Entry.CONFIG_PATH) == OK, "Could not write the key config")
	Entry.reset_keys()
	_check.expect(
		Entry.key_for(&"panel") == KEY_F10,
		"An F9 rebinding was not refused (got %s)" % Entry._key_name(Entry.key_for(&"panel"))
	)
	config.set_value("hotkeys", "panel", "F8")
	_check.expect(config.save(Entry.CONFIG_PATH) == OK, "Could not rewrite the key config")
	Entry.reset_keys()
	_check.expect(
		Entry.key_for(&"panel") == KEY_F8,
		"An F8 rebinding was not taken (got %s)" % Entry._key_name(Entry.key_for(&"panel"))
	)
	DirAccess.remove_absolute(ProjectSettings.globalize_path(Entry.CONFIG_PATH))
	Entry.reset_keys()
	_check.expect(Entry.key_for(&"panel") == KEY_F10, "The default key did not come back")

	Harness.stage = "retail presets ship no debug scripts"
	_check.expect(_presets_ship_debug(), "An export preset is wrong about scripts/debug")

	StoryEntry.window_forced = -1
	paused = false
	_world.queue_free()
	await process_frame
	Harness.finish(
		self,
		_check.failures,
		"F10 installs, hides, shuts down and reinstalls one debug manager with clear hotkeys"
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


## One press through the engine's own shortcut path: a real key event, routed by the
## window into `Session._shortcut_input()` and then the shared entry.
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


func _one_manager() -> bool:
	var managers := 0
	for child in root.get_children():
		if child.name == Entry.NODE_NAME:
			managers += 1
	return _check.expect(managers == 1, "Expected one debug manager, saw %d" % managers)


func _shutdown_once(manager: Node) -> bool:
	if manager == null:
		return _check.expect(false, "No manager to shut down")
	var close := _find_button(manager, "关闭调试模式")
	if not _check.expect(close != null, "The shutdown button is missing"):
		return false
	close.pressed.emit()
	var gone := await Harness.wait_until(
		func() -> bool: return Entry.installed(root) == null, 4.0
	)
	return _check.expect(gone, "Shutdown left the manager behind")


func _no_debug_nodes() -> bool:
	var found: Array[String] = []
	_scan_debug_nodes(root, found)
	return _check.expect(found.is_empty(), "Debug nodes survived: %s" % ", ".join(found))


func _scan_debug_nodes(node: Node, found: Array[String]) -> void:
	if node != root and (node.name == Entry.NODE_NAME or _is_debug_script(node)):
		found.append(String(node.name))
	for child in node.get_children():
		_scan_debug_nodes(child, found)


func _is_debug_script(node: Node) -> bool:
	var script := node.get_script() as Script
	if script == null:
		return false
	return String(script.resource_path).contains("res://scripts/debug/")


func _counts() -> Dictionary:
	var timers := 0
	var nodes := 0
	var stack: Array[Node] = [root]
	while not stack.is_empty():
		var node: Node = stack.pop_back()
		nodes += 1
		if node is Timer:
			timers += 1
		stack.append_array(node.get_children())
	return {"nodes": nodes, "timers": timers}


func _find_button(node: Node, text: String) -> Button:
	if node is Button and (node as Button).text == text:
		return node
	for child in node.get_children():
		var found := _find_button(child, text)
		if found != null:
			return found
	return null


func _find_toggle(node: Node, text: String) -> Button:
	if node is CheckButton and (node as Button).text == text:
		return node
	for child in node.get_children():
		var found := _find_toggle(child, text)
		if found != null:
			return found
	return null


## The project's own control scheme (the player's keys); the engine's built-in `ui_*`
## dialog conventions do not count - `ui_filedialog_refresh` owns F5 by default.
func _in_input_map(key: Key) -> bool:
	for action: StringName in InputMap.get_actions():
		if String(action).begins_with("ui_"):
			continue
		for event: InputEvent in InputMap.action_get_events(action):
			var pressed := event as InputEventKey
			if pressed != null and pressed.keycode == key:
				return true
	return false


## Every preset except Windows Dev excludes `scripts/debug/*`; Windows Dev ships it,
## and every preset ships the inert entry file - `game_session` preloads it, so a pack
## that dropped it would not boot.
func _presets_ship_debug() -> bool:
	var text := FileAccess.get_file_as_string("res://export_presets.cfg")
	if text.is_empty():
		return _check.expect(false, "export_presets.cfg could not be read")
	var ok := true
	for section: String in text.split("[preset."):
		if section.strip_edges().is_empty():
			continue
		var title := ""
		var filter := ""
		for line: String in section.split("\n"):
			if line.begins_with("name="):
				title = line.trim_prefix("name=").trim_prefix("\"").trim_suffix("\"")
			elif line.begins_with("exclude_filter="):
				filter = line.trim_prefix("exclude_filter=").trim_prefix("\"").trim_suffix("\"")
		if title.is_empty() or filter.is_empty():
			continue
		var excludes_debug := filter.contains("scripts/debug/*")
		if title == "Windows Dev":
			ok = _check.expect(not excludes_debug, "Windows Dev must ship the debug scripts") and ok
		else:
			ok = _check.expect(excludes_debug, "%s must exclude scripts/debug/*" % title) and ok
		ok = _check.expect(
			not filter.contains("scripts/ui/debug_entry.gd"),
			"%s must ship the inert debug entry" % title
		) and ok
	return ok
