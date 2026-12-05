extends SceneTree
## Developer Debug Mode evidence, real window edition (Phase C): under Xvfb the same
## F12/F7 path reads the root window's actual frame at render resolution, waits for a
## posted frame while the strip is hidden (and restores it), and writes PNGs that load
## at the window's own size. The headless twin (`debug_evidence_test.gd`) covers the
## file and metadata contract with an injected frame; this one proves the engine path
## a player's window takes. Isolated data directory required.

const Harness := preload("res://tests/test_harness.gd")
const Main := preload("res://scenes/main/main.tscn")
const Entry := preload("res://scripts/ui/debug_entry.gd")
const StoryEntry := preload("res://scripts/ui/story_editor_entry.gd")

const EvidenceRoot := "user://debug_evidence"

var _check := Harness.Checker.new()
var _world: Node
var _settings: Node
var _session: Node


func _initialize() -> void:
	Harness.arm_watchdog(self, 240.0, "debug_evidence_render_test.gd")
	call_deferred("_run")


func _run() -> void:
	if not _check.expect(
		OS.get_environment("XDG_DATA_HOME").is_absolute_path()
			and OS.get_user_data_dir().begins_with(OS.get_environment("XDG_DATA_HOME") + "/"),
		"Use an isolated test data directory"
	):
		Harness.finish(self, _check.failures, "")
		return
	if not _check.expect(
		DisplayServer.get_name() != "headless",
		"This test needs a real window (run it under Xvfb)"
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
		func() -> bool: return Entry.installed(root) != null, 6.0
	)
	if not _check.expect(installed, "F10 did not install the debug manager"):
		Harness.finish(self, _check.failures, "")
		return
	var manager := Entry.installed(root)
	var evidence := manager.get_node_or_null(^"DebugEvidence")
	if not _check.expect(evidence != null, "The evidence node is missing"):
		Harness.finish(self, _check.failures, "")
		return
	var session_dir := String(evidence.call("session_dir"))
	_check.expect(
		session_dir.begins_with(EvidenceRoot + "/"),
		"Evidence does not live under %s: %s" % [EvidenceRoot, session_dir]
	)

	Harness.stage = "F12 saves the window's own frame"
	_press(Entry.key_for(&"screenshot"))
	var shot_path := await _wait_result(
		manager, func(text: String) -> bool: return text.begins_with("user://")
	)
	if not _check.expect(shot_path.contains("/shot_"), "F12 result is not a shot path: %s" % shot_path):
		Harness.finish(self, _check.failures, "")
		return
	var image := Image.load_from_file(ProjectSettings.globalize_path(shot_path))
	var viewport_size := root.get_texture().get_size()
	if not _check.expect(
		image != null and not image.is_empty() and image.get_size() == Vector2i(viewport_size),
		"The shot is not the window's frame (%s vs viewport %s)"
			% [str(image.get_size() if image != null else null), str(viewport_size)]
	):
		Harness.finish(self, _check.failures, "")
		return
	_check.expect(
		viewport_size.x >= 640 and viewport_size.y >= 360,
		"The window is too small to be a real frame: %s" % str(viewport_size)
	)

	Harness.stage = "F12 with the panel open leaves no panel pixels in the PNG"
	# The panel is open here (F10 showed it). Its picture rectangle must read the same in
	# the shot taken with the panel open as in one taken after it is hidden: any difference
	# would mean the panel was drawn into the PNG.
	var panel_box := manager.get_node_or_null(^"DebugPanel/PanelBox") as Control
	if _check.expect(panel_box != null and panel_box.visible, "The panel is not open for the pixel check"):
		var panel_rect := panel_box.get_global_rect().intersection(Rect2(Vector2.ZERO, Vector2(viewport_size)))
		_check.expect(panel_rect.size.x >= 100 and panel_rect.size.y >= 100, "The panel rectangle is too small to test: %s" % str(panel_rect))
		var open_pixels := _region_bytes(image, panel_rect)
		var panel_was_visible := panel_box.visible
		panel_box.visible = false
		await process_frame
		await process_frame
		_press(Entry.key_for(&"screenshot"))
		var hidden_shot := await _wait_result(
			manager,
			func(text: String) -> bool: return text.begins_with("user://") and text != shot_path
		)
		panel_box.visible = panel_was_visible
		var hidden_image := Image.load_from_file(ProjectSettings.globalize_path(hidden_shot)) if not hidden_shot.is_empty() else null
		if _check.expect(hidden_image != null and hidden_image.get_size() == image.get_size(), "The panel-hidden shot is missing"):
			_check.expect(
				_region_bytes(hidden_image, panel_rect) == open_pixels,
				"The panel's pixels reached the PNG: the open-panel shot differs from the hidden-panel shot inside the panel"
			)
		_check.expect(panel_box.visible, "The panel did not come back after the pixel check")

	Harness.stage = "the strip is hidden for an excluding shot and restored"
	var toggle := _find_toggle(manager, "显示场景 / 房间 / 对白节点 / 帧率")
	if _check.expect(toggle != null, "The overlay toggle is missing"):
		toggle.button_pressed = true
		await process_frame
		_check.expect(manager.call("is_overlay_visible"), "The strip did not turn on")
		_press(Entry.key_for(&"screenshot"))
		var excluded := await _wait_result(
			manager,
			func(text: String) -> bool: return text.begins_with("user://") and text != shot_path
		)
		_check.expect(not excluded.is_empty(), "The excluded-overlay shot failed")
		_check.expect(
			manager.call("is_overlay_visible"),
			"The strip stayed hidden after a shot that excludes it"
		)
		var excluded_image := Image.load_from_file(ProjectSettings.globalize_path(excluded))
		_check.expect(
			excluded_image != null and not excluded_image.is_empty()
				and excluded_image.get_size() == Vector2i(viewport_size),
			"The excluded shot is not a full window frame"
		)
		toggle.button_pressed = false
		await process_frame

	Harness.stage = "F7 writes a real-window issue folder"
	var description := _find_node(manager, "IssueDescription")
	if _check.expect(description != null, "The description line edit is missing"):
		(description as LineEdit).text = "真实窗口的证据"
	_press(Entry.key_for(&"mark"))
	var issue_dir := await _wait_result(
		manager, func(text: String) -> bool: return text.begins_with("已标记：")
	)
	_check.expect(issue_dir.begins_with("已标记：" + session_dir + "/issue_"), "Bad issue folder: %s" % issue_dir)
	var folder := issue_dir.trim_prefix("已标记：")
	var report := String(folder).path_join("issue.json")
	_check.expect(FileAccess.file_exists(String(folder).path_join("shot.png")), "The issue shot is missing")
	_check.expect(FileAccess.file_exists(report), "issue.json is missing")
	var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string(report))
	if _check.expect(parsed is Dictionary, "issue.json is not a JSON object"):
		var meta := parsed as Dictionary
		_check.expect(String(meta.get("description", "")) == "真实窗口的证据", "The description did not land")
		_check.expect(int(meta.get("fps", 0)) > 0, "A rendering window reports no fps")
		var issue_shot := Image.load_from_file(
			ProjectSettings.globalize_path(String(folder).path_join("shot.png"))
		)
		_check.expect(
			issue_shot != null and issue_shot.get_size() == Vector2i(viewport_size),
			"The issue shot is not a full window frame"
		)

	Harness.stage = "shutdown keeps every file it wrote"
	var close := _find_button(manager, "关闭调试模式")
	if not _check.expect(close != null, "The shutdown button is missing"):
		Harness.finish(self, _check.failures, "")
		return
	close.pressed.emit()
	var gone := await Harness.wait_until(
		func() -> bool: return Entry.installed(root) == null, 6.0
	)
	if not _check.expect(gone, "Shutdown left the manager behind"):
		Harness.finish(self, _check.failures, "")
		return
	_check.expect(
		FileAccess.file_exists(shot_path) and FileAccess.file_exists(report),
		"Shutdown deleted the evidence"
	)

	StoryEntry.window_forced = -1
	paused = false
	_world.queue_free()
	await process_frame
	Harness.finish(
		self,
		_check.failures,
		"F12 and F7 captured the real window frame with the strip excluded and restored"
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


## Waits for the panel's result label to hold a value the predicate accepts and
## returns that value.
func _wait_result(manager: Node, accepted: Callable) -> String:
	var found := await Harness.wait_until(
		func() -> bool:
			var label := _find_node(manager, "EvidenceResult") as Label
			if label == null:
				return false
			return bool(accepted.call(label.text)) and not String(label.text).begins_with("尚未"),
		10.0
	)
	if not found:
		var label := _find_node(manager, "EvidenceResult") as Label
		_check.fail("No acceptable result label (have: %s)" % (label.text if label != null else "none"))
		return ""
	return String((_find_node(manager, "EvidenceResult") as Label).text)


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


func _region_bytes(image: Image, rect: Rect2) -> PackedByteArray:
	if image == null or image.is_empty():
		return PackedByteArray()
	var cropped := image.get_region(Rect2i(Vector2i(rect.position), Vector2i(rect.size)))
	return cropped.get_data()


func _find_node(node: Node, name: String) -> Node:
	if String(node.name) == name:
		return node
	for child in node.get_children():
		var found := _find_node(child, name)
		if found != null:
			return found
	return null
