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
const CORRIDOR := "res://scenes/locations/corridor/corridor.tscn"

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

	Harness.stage = "a right click with no debug mode leaves nothing behind"
	# Before the mode ever installed a manager: a right click over the game must not
	# create debug UI. The gate lives in the manager, so with no manager there is no
	# handler to reach - the toast node simply never exists.
	var cold_click := InputEventMouseButton.new()
	cold_click.button_index = MOUSE_BUTTON_RIGHT
	cold_click.pressed = true
	cold_click.position = Vector2(800.0, 300.0)
	root.push_input(cold_click, true)
	await process_frame
	_check.expect(
		root.get_node_or_null(^"DebugMode/DebugCopyToast") == null,
		"A right click without the debug mode created debug UI"
	)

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
	_check.expect(
		manager.call("is_minimap_visible"),
		"The mode did not open with the schematic on"
	)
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
		var toast_label := manager.get_node_or_null(^"DebugCopyToast/ToastText") as Label
		_check.expect(
			toast != null and (toast as CanvasLayer).visible
				and toast_label != null and toast_label.text == handled,
			"The copied line was not shown on the toast"
		)
	# The clipboard claim must match reality: a headless run has no clipboard and
	# reports the skip instead of pretending the text was written.
	var want_status := (
		"skipped: headless has no clipboard"
		if DisplayServer.get_name() == "headless"
		else "written"
	)
	_check.expect(
		String(manager.get("clipboard_status")) == want_status,
		"The clipboard status does not report what really happened: %s"
			% String(manager.get("clipboard_status"))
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
	# A right click on the panel itself is GUI input, not a game click: no copy.
	var panel_box := manager.get_node(^"DebugPanel/PanelBox") as Control
	manager.set("last_copied_text", "")
	click.position = panel_box.get_global_rect().position + Vector2(16.0, 16.0)
	root.push_input(click, true)
	await process_frame
	_check.expect(
		String(manager.get("last_copied_text")).is_empty(),
		"A right click on the debug panel triggered the copy"
	)
	# The player's input map never binds the right button: nothing to conflict with.
	var right_bound := false
	for action: StringName in InputMap.get_actions():
		for event: InputEvent in InputMap.action_get_events(action):
			var mouse := event as InputEventMouseButton
			if mouse != null and mouse.button_index == MOUSE_BUTTON_RIGHT:
				right_bound = true
	_check.expect(not right_bound, "Right click is bound in the player's input map")

	Harness.stage = "the schematic keeps a real, non-overlapping rect at every resolution"
	var map_toggle := _find_toggle(manager, "显示小地图与主角物理坐标")
	var perf_toggle := _find_toggle(manager, "显示帧率 / 帧时间 / 历史（F6）")
	var minimap := manager.get_node(^"DebugMinimap")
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
			coords.contains("主角(局部)"),
			"The schematic coordinates do not say they are location-local: %s" % coords
		)
		_check.expect(
			coords.contains("X="),
			"The schematic does not show the physical coordinates: %s" % coords
		)
		var fps := String(minimap.call("fps_text"))
		_check.expect(
			fps.contains("帧率") and fps.contains("FPS"),
			"The schematic does not show the frame rate: %s" % fps
		)
		var compass := String(minimap.call("compass_text"))
		for direction: String in ["北", "南", "西", "东"]:
			_check.expect(
				compass.contains(direction),
				"The schematic is missing the %s cardinal: %s" % [direction, compass]
			)
		var title := String(minimap.call("title_text"))
		_check.expect(
			title.contains("方位示意图") and title.contains("（局部坐标）"),
			"The schematic title does not flag per-location local coordinates: %s" % title
		)
		_check.expect(
			bool(minimap.call("is_refreshing")),
			"The refresh timer is not running while the schematic is visible"
		)
		var original_size := root.size
		for spec: Array in [[1280, 720], [1600, 900], [3840, 2160]]:
			var want := Vector2i(int(spec[0]), int(spec[1]))
			root.size = want
			await process_frame
			await process_frame
			if not _check.expect(
				root.size == want,
				"The window did not resize to %s (got %s)" % [want, root.size]
			):
				continue
			var box: Rect2 = minimap.call("box_rect")
			if not _check.expect(
				box.size.x > 0.0 and box.size.y > 0.0,
				"MapBox has zero size at %s: %s" % [want, box]
			):
				continue
			_check.expect(
				box.size.y >= 200.0,
				"MapBox height looks collapsed at %s: %s" % [want, box.size]
			)
			var map_rect: Rect2 = minimap.call("map_rect")
			_check.expect(
				map_rect.size.x > 0.0 and map_rect.size.y >= 140.0,
				"MapCanvas is not laid out at %s: %s" % [want, map_rect.size]
			)
			var view := Vector2(want)
			_check.expect(
				box.position.x >= 0.0 and box.position.y >= 0.0
					and box.end.x <= view.x and box.end.y <= view.y,
				"MapBox is off-screen at %s: %s" % [want, box]
			)
			_check.expect(
				map_rect.position.x >= 0.0 and map_rect.end.x <= view.x
					and map_rect.position.y >= 0.0 and map_rect.end.y <= view.y,
				"MapCanvas is off-screen at %s: %s" % [want, map_rect]
			)
			_check.expect(
				int(minimap.call("redraw_count")) > 0,
				"MapCanvas never painted at %s" % want
			)
			_check.expect(
				bool(minimap.call("has_player_marker")),
				"No player marker at %s" % want
			)
			var panel_rect := panel_box.get_global_rect()
			_check.expect(
				not box.intersects(panel_rect),
				"MapBox overlaps the debug panel at %s" % want
			)
			if perf_toggle != null:
				perf_toggle.button_pressed = true
				await process_frame
				var perf_box := manager.get_node_or_null(^"DebugPerf/PerfBox") as Control
				if perf_box != null:
					_check.expect(
						not box.intersects(perf_box.get_global_rect()),
						"MapBox overlaps the perf strip at %s" % want
					)
				perf_toggle.button_pressed = false
				await process_frame
			# A copy with the schematic on parks the toast directly below the box,
			# one column wide - never over the box, the panel or the strip.
			manager.call("copy_debug_info")
			await process_frame
			var toast_layer := manager.get_node_or_null(^"DebugCopyToast") as CanvasLayer
			var toast_label := manager.get_node_or_null(^"DebugCopyToast/ToastText") as Label
			if _check.expect(
				toast_layer != null and toast_layer.visible and toast_label != null,
				"The toast did not appear at %s" % want
			):
				var toast_rect := toast_label.get_global_rect()
				_check.expect(
					not toast_rect.intersects(box),
					"The toast overlaps MapBox at %s: toast=%s box=%s" % [want, toast_rect, box]
				)
				_check.expect(
					toast_rect.position.y >= box.end.y - 0.5,
					"The toast is not below MapBox at %s: toast=%s box=%s" % [want, toast_rect, box]
				)
				_check.expect(
					not toast_rect.intersects(panel_rect),
					"The toast overlaps the panel at %s" % want
				)
		root.size = original_size
		await process_frame
		await process_frame

	Harness.stage = "the schematic reports every exit of the place and follows the player"
	if not manager.call("is_minimap_visible"):
		map_toggle.button_pressed = true
		await process_frame
	var host := _world.get_node(^"LocationHost")
	var location: Node = host.call("get_current")
	var player := _world.get_node(^"Player") as Node3D
	if _check.expect(location != null, "No location is loaded at boot"):
		var expected := _expected_exit_facts(location, player)
		_check.expect(
			int(minimap.call("exit_count")) == int(expected["count"]),
			"Exit count %d does not match the place's %d"
				% [int(minimap.call("exit_count")), int(expected["count"])]
		)
		var legend := String(minimap.call("legend_text"))
		var ids: Array = expected["ids"]
		for id: String in ids:
			_check.expect(
				legend.contains(id),
				"The legend does not name exit %s: %s" % [id, legend]
			)
		_check.expect(
			String(minimap.call("nearest_exit_id")) == String(expected["nearest_id"]),
			"Nearest exit is %s, the place says %s"
				% [String(minimap.call("nearest_exit_id")), String(expected["nearest_id"])]
		)
		_check.expect(
			absf(float(minimap.call("nearest_exit_distance")) - float(expected["nearest"])) < 0.05,
			"Nearest distance is %s, the place says %s"
				% [float(minimap.call("nearest_exit_distance")), float(expected["nearest"])]
		)
		# The player moves: the marker and the coordinate line must follow it.
		var before_coords := String(minimap.call("coords_text"))
		var before_redraws := int(minimap.call("redraw_count"))
		player.teleport(
			Transform3D(player.global_basis, player.global_position + Vector3(1.4, 0.0, -0.8))
		)
		var followed := await Harness.wait_until(
			func() -> bool:
				var marker: Vector3 = minimap.call("player_marker_position")
				var feet: Vector3 = player.global_position
				return Vector2(marker.x - feet.x, marker.z - feet.z).length() < 0.15 \
					and String(minimap.call("coords_text")) != before_coords,
			4.0
		)
		_check.expect(followed, "The marker and coordinates did not follow the player")
		_check.expect(
			int(minimap.call("redraw_count")) > before_redraws,
			"The canvas did not repaint after the move"
		)
		await process_frame
		var after_facts := _expected_exit_facts(location, player)
		_check.expect(
			String(minimap.call("nearest_exit_id")) == String(after_facts["nearest_id"]),
			"Nearest exit after the move is %s, the place says %s"
				% [String(minimap.call("nearest_exit_id")), String(after_facts["nearest_id"])]
		)

	Harness.stage = "a location swap replaces the exit data with the new place's"
	var start_path := String(host.call("get_current_path"))
	var start_spawn := StringName(host.call("get_current_spawn"))
	var start_location: Node = host.call("get_current")
	var start_id := String(start_location.get("location_id"))
	if _check.expect(
		host.load_location(CORRIDOR, &"FromClassroom", player, &"corridor"),
		"The corridor failed to load"
	):
		await process_frame
		var corridor_facts := _expected_exit_facts(host.call("get_current"), player)
		var corridor_count := int(corridor_facts["count"])
		var swapped := await Harness.wait_until(
			func() -> bool:
				return int(minimap.call("exit_count")) == corridor_count \
					and String(minimap.call("title_text")).contains("corridor"),
			4.0
		)
		_check.expect(
			swapped,
			"The exit data did not update after the swap: count=%d actual=%d title=%s"
				% [int(minimap.call("exit_count")), corridor_count,
					String(minimap.call("title_text"))]
		)
		var corridor_legend := String(minimap.call("legend_text"))
		var corridor_ids: Array = corridor_facts["ids"]
		for id: String in corridor_ids:
			_check.expect(
				corridor_legend.contains(id),
				"The corridor legend does not name exit %s: %s" % [id, corridor_legend]
			)
		_check.expect(
			host.load_location(start_path, start_spawn, player, StringName(start_id)),
			"Could not load back to %s" % start_id
		)
		await process_frame
		var back := await Harness.wait_until(
			func() -> bool: return String(minimap.call("title_text")).contains(start_id), 4.0
		)
		_check.expect(back, "The schematic did not return to %s" % start_id)

	Harness.stage = "the enhanced minimap exposes buildings, headings, and click selection"
	_check.expect(
		int(minimap.call("building_count")) > 0 or int(minimap.call("spawn_count")) > 0,
		"The minimap reported neither buildings nor spawns"
	)
	_check.expect(is_finite(float(minimap.call("player_heading_deg"))), "Player heading is not finite")
	_check.expect(is_finite(float(minimap.call("camera_heading_deg"))), "Camera heading is not finite")
	if int(minimap.call("building_count")) > 0:
		var map_node: Control = minimap.get_node_or_null(^"MapBox/MinimapColumn/Map") as Control
		var buildings: Array = map_node.get("buildings") if map_node != null else []
		if not buildings.is_empty():
			var first_name := String((buildings[0] as Dictionary).get("name", ""))
			if not first_name.is_empty():
				_check.expect(
					bool(minimap.call("select_building_by_name", first_name)),
					"Could not select building %s on minimap" % first_name
				)
				var sel: Dictionary = minimap.call("selected_node_info")
				_check.expect(
					not sel.is_empty() and String(sel.get("node_path", "")) != "",
					"Minimap selection returned empty node info"
				)

	Harness.stage = "turning the schematic off stops its refresh timer"
	map_toggle.button_pressed = false
	await process_frame
	_check.expect(not manager.call("is_minimap_visible"), "The schematic did not turn off")
	_check.expect(
		not bool(minimap.call("is_refreshing")),
		"The refresh timer kept running after the schematic turned off"
	)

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

	Harness.stage = "the story workbench edits live, writes a patch, and exports a bundle"
	var wb_btn := _find_button(manager, "打开剧情工作台（节点 / 选项 / 补丁）")
	var wb := manager.get_node_or_null(^"DebugStoryWorkbench")
	if _check.expect(wb_btn != null and wb != null, "Story Workbench button or node is missing"):
		var prev_locale := L10n.current
		var dctrl := _world.get_node_or_null(^"DialogueController")
		L10n.set_locale("zh-CN")
		if dctrl != null:
			dctrl.call("apply_locale", "zh-CN")
		wb_btn.pressed.emit()
		await process_frame
		_check.expect(bool(wb.call("is_shown")), "StoryWorkbenchButton did not open the workbench")
		_check.expect(
			bool(wb.call("select_address", "prologue", "q_wake", "q_1")),
			"Workbench could not select prologue/q_wake/q_1"
		)
		var rel: Dictionary = wb.call("get_node_relations", "prologue", "q_wake", "q_1")
		_check.expect(rel.has("predecessors") and rel.has("outgoing"), "Node relations missing keys")
		var orig_line_text := ""
		if dctrl != null:
			dctrl.call("play_conversation", &"q_wake")
			await process_frame
			orig_line_text = String((dctrl.call("get_current_line") as Dictionary).get("text", ""))
		var save_res: Dictionary = wb.call("save_body_text", "工作台测试台词。")
		_check.expect(bool(save_res.get("ok", false)), "Workbench save_body_text failed: %s" % str(save_res))
		_check.expect(
			FileAccess.file_exists("user://debug_mode/story_patch/story_patch_latest.json"),
			"Workbench did not write story_patch_latest.json"
		)
		if dctrl != null and not orig_line_text.is_empty():
			var live_text := String((dctrl.call("get_current_line") as Dictionary).get("text", ""))
			_check.expect(live_text == "工作台测试台词。", "Live line did not refresh: %s" % live_text)
		var bundle_dir := OS.get_environment("XDG_DATA_HOME").path_join("wb_bundle_test")
		var bundle: Dictionary = wb.call("export_commit_bundle", bundle_dir)
		_check.expect(bool(bundle.get("ok", false)), "Workbench export_commit_bundle failed: %s" % str(bundle))
		_check.expect(FileAccess.file_exists(bundle_dir.path_join("MANIFEST.json")), "Bundle missing MANIFEST.json")
		_check.expect(FileAccess.file_exists(bundle_dir.path_join("dialogue_draft.json")), "Bundle missing dialogue_draft.json")
		_check.expect(
			DirAccess.dir_exists_absolute(bundle_dir.path_join("chapters/prologue")),
			"Bundle missing chapters/prologue directory"
		)
		wb.call("undo_last")
		if dctrl is DialogueController:
			var dc := dctrl as DialogueController
			if dc.get_runtime() != null and dc.get_runtime().is_active():
				dc.get_runtime().abort_debug()
			if dc.is_busy():
				DialoguePresentationHelper.close_presentation(dc)
		wb.call("set_shown", false)
		L10n.set_locale(prev_locale)
		if dctrl != null:
			dctrl.call("apply_locale", prev_locale)
		await process_frame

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


## The place's own exit facts, walked fresh from the nodes: how many `LocationExit`
## nodes it has, their ids, and the horizontally nearest one to the body. The same
## walk the schematic does, computed independently for the assertion.
func _expected_exit_facts(location: Node, player: Node3D) -> Dictionary:
	var ids: Array[String] = []
	var nearest_id := ""
	var nearest := -1.0
	for child: Node in location.find_children("*", "", true, false):
		if not (child is LocationExit) or not (child is Node3D):
			continue
		var exit := child as LocationExit
		var spot: Vector3 = (child as Node3D).global_position
		ids.append(String(exit.interact_id))
		if player != null:
			var feet: Vector3 = player.global_position
			var gap := Vector2(feet.x - spot.x, feet.z - spot.z).length()
			if nearest < 0.0 or gap < nearest:
				nearest = gap
				nearest_id = String(exit.interact_id)
	return {"count": ids.size(), "ids": ids, "nearest_id": nearest_id, "nearest": nearest}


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
