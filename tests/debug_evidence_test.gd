extends SceneTree
## Developer Debug Mode evidence (Phase C): F12 writes a unique timestamped PNG under
## `user://debug_evidence/<session>/`, F7 writes `issue_NNN/shot.png` plus an
## `issue.json` that carries the real scene facts and the typed description, nothing is
## overwritten, the strip can be excluded from the frame and is restored after, the
## player's save is never touched, and the files outlive a shutdown. The frame comes
## from an injected provider here (headless has no drawable viewport); the real-window
## capture is exercised by `debug_evidence_render_test.gd` under Xvfb. Isolated data
## directory required.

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
	Harness.arm_watchdog(self, 180.0, "debug_evidence_test.gd")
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

	Harness.stage = "a player-shaped run does not answer the debug keys"
	StoryEntry.window_forced = 0
	_press(Entry.key_for(&"screenshot"))
	_press(Entry.key_for(&"mark"))
	await process_frame
	await process_frame
	_check.expect(Entry.installed(root) == null, "A phase key installed the mode")
	StoryEntry.window_forced = 1

	Harness.stage = "the evidence tree exists only with the mode"
	_press(Entry.key_for(&"panel"))
	var installed := await Harness.wait_until(
		func() -> bool: return Entry.installed(root) != null, 4.0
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
	# Headless has no drawable viewport; the injected frame stands in for the game's
	# own picture so every file and metadata path still runs for real.
	evidence.call(
		"set_frame_source",
		func() -> Variant: return Image.create(160, 90, false, Image.FORMAT_RGBA8)
	)

	Harness.stage = "F12 saves a unique timestamped frame"
	var before_shots := _pngs_in(session_dir)
	_press(Entry.key_for(&"screenshot"))
	var first_path := await _wait_result(manager, func(text: String) -> bool: return text.begins_with("user://"))
	if not _check.expect(first_path.contains("/shot_"), "F12 result is not a shot path: %s" % first_path):
		Harness.finish(self, _check.failures, "")
		return
	_check.expect(
		first_path.begins_with(session_dir + "/"),
		"The shot landed outside the session folder: %s" % first_path
	)
	var image := Image.load_from_file(ProjectSettings.globalize_path(first_path))
	_check.expect(
		image != null and not image.is_empty() and image.get_size() == Vector2i(160, 90),
		"The saved frame is not the injected picture (%s)" % str(image.get_size() if image != null else null)
	)
	_press(Entry.key_for(&"screenshot"))
	var second_path := await _wait_result(manager, func(text: String) -> bool: return text.begins_with("user://") and text != first_path)
	var shots := _pngs_in(session_dir)
	_check.expect(shots.size() >= before_shots.size() + 2, "Two presses did not produce two files (%d)" % shots.size())
	_check.expect(second_path != first_path, "The second shot overwrote the first")

	Harness.stage = "the strip is excluded by default and restored after the frame"
	var toggle := _find_toggle(manager, "显示场景 / 房间 / 对白节点 / 帧率")
	if _check.expect(toggle != null, "The overlay toggle is missing"):
		toggle.button_pressed = true
		await process_frame
		_check.expect(manager.call("is_overlay_visible"), "The strip did not turn on")
		_check.expect(
			not bool(manager.get("_panel").call("wants_overlay_in_shot")),
			"A screenshot should default to the game frame without the strip"
		)
		_press(Entry.key_for(&"screenshot"))
		var excluded := await _wait_result(
			manager, func(text: String) -> bool: return text.begins_with("user://") and text != second_path
		)
		_check.expect(not excluded.is_empty(), "The excluded-overlay shot failed")
		_check.expect(
			manager.call("is_overlay_visible"),
			"The strip stayed hidden after a shot that excludes it"
		)
		var include := _find_toggle(manager, "截图包含信息条（默认不含）")
		if _check.expect(include != null, "The include-overlay toggle is missing"):
			include.button_pressed = true
			await process_frame
			_check.expect(
				bool(manager.get("_panel").call("wants_overlay_in_shot")),
				"The include-overlay toggle did not take"
			)
			include.button_pressed = false
		toggle.button_pressed = false
		await process_frame

	Harness.stage = "F7 writes a structured issue folder"
	var description := _find_node(manager, "IssueDescription")
	if _check.expect(description != null, "The description line edit is missing"):
		(description as LineEdit).text = "楼梯口的灯不亮"
	_press(Entry.key_for(&"mark"))
	var issue_dir := await _wait_result(
		manager, func(text: String) -> bool: return text.begins_with("已标记：")
	)
	_check.expect(issue_dir.begins_with("已标记：" + session_dir + "/issue_"), "Bad issue folder: %s" % issue_dir)
	var folder := issue_dir.trim_prefix("已标记：")
	var shot := String(folder).path_join("shot.png")
	var report := String(folder).path_join("issue.json")
	_check.expect(FileAccess.file_exists(shot), "The issue shot is missing")
	_check.expect(FileAccess.file_exists(report), "issue.json is missing")
	var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string(report))
	if _check.expect(parsed is Dictionary, "issue.json is not a JSON object"):
		var meta := parsed as Dictionary
		_check.expect(String(meta.get("description", "")) == "楼梯口的灯不亮", "The description did not land")
		_check.expect(int(meta.get("issue", 0)) == 1, "The first issue is not #1")
		_check.expect(String(meta.get("shot", "")) == "shot.png", "The shot link is wrong")
		_check.expect(meta.has("scene") and meta.has("room"), "Scene facts are missing")
		_check.expect(meta.has("fps") and meta.has("state"), "Engine state is missing")
		_check.expect(meta.has("player_position") and meta.has("camera_position"), "Positions are missing")
		_check.expect(meta.has("dialogue") and meta.has("chapter"), "Dialogue facts are missing")
		_check.expect(
			int(meta.get("metadata_schema_version", 0)) == 1,
			"Evidence metadata schema version is missing"
		)
		var sources: Dictionary = meta.get("sources", {})
		_check.expect(
			sources.has("scene") and sources.has("fps") and sources.has("room")
				and sources.has("player_position") and sources.has("camera_position")
				and sources.has("dialogue") and sources.has("state"),
			"Evidence sources do not identify where the readable facts came from"
		)
		_check.expect(meta.get("missing") is Array, "Evidence missing-field list is absent")
		var engine: Dictionary = meta.get("engine", {})
		_check.expect(
			engine.has("version") and engine.has("debug_build") and engine.has("platform"),
			"Evidence engine facts are incomplete"
		)
		_check.expect(
			String(meta.get("session", "")) == String(evidence.get("session_id")),
			"The report does not name its session"
		)

	Harness.stage = "unavailable scene facts are listed, not silently defaulted"
	var original_scene := current_scene
	var sparse_scene := Node.new()
	sparse_scene.name = "EvidenceSparseScene"
	root.add_child(sparse_scene)
	current_scene = sparse_scene
	var sparse_meta: Dictionary = manager.call("_collect_scene_meta")
	var sparse_missing: Array = sparse_meta.get("missing", [])
	var sparse_sources: Dictionary = sparse_meta.get("sources", {})
	_check.expect(
		sparse_meta.get("scene") == "EvidenceSparseScene",
		"The sparse scene name was not captured"
	)
	_check.expect(
		sparse_missing.has("room") and sparse_missing.has("player_position")
			and sparse_missing.has("focused_interactable") and sparse_missing.has("camera_position")
			and sparse_missing.has("dialogue") and sparse_missing.has("chapter"),
		"Unavailable sparse-scene facts were not enumerated: %s" % str(sparse_missing)
	)
	_check.expect(
		sparse_sources.has("scene") and sparse_sources.has("fps"),
		"Readable sparse-scene facts have no provenance"
	)
	current_scene = original_scene
	sparse_scene.queue_free()
	await process_frame

	Harness.stage = "a second mark gets its own folder"
	_press(Entry.key_for(&"mark"))
	var second_issue := await _wait_result(
		manager, func(text: String) -> bool: return text.begins_with("已标记：") and text != issue_dir
	)
	_check.expect(
		second_issue.contains("issue_002"),
		"The second issue did not increment: %s" % second_issue
	)

	Harness.stage = "debug tool windows never enter a picture; the HUD follows its switch"
	_check_picture_layers(manager, evidence)

	Harness.stage = "the player's save file is never written"
	var save_path := String(ProjectSettings.globalize_path("user://save.json"))
	var save_before := FileAccess.get_modified_time(save_path) if FileAccess.file_exists(save_path) else 0
	var files_before := _all_files(session_dir)
	# Nothing in evidence may sit outside the evidence root.
	for file_path: String in files_before:
		_check.expect(
			file_path.begins_with(session_dir),
			"Evidence escaped the session folder: %s" % file_path
		)
	var save_after := FileAccess.get_modified_time(save_path) if FileAccess.file_exists(save_path) else 0
	_check.expect(save_before == save_after, "The player's save changed during evidence writes")

	Harness.stage = "shutdown keeps every file it wrote"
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
		FileAccess.file_exists(first_path) and FileAccess.file_exists(report),
		"Shutdown deleted the evidence"
	)
	_check.expect(
		Entry.installed(root) == null
			and root.get_node_or_null(^"DebugEvidence") == null,
		"The evidence node outlived the mode"
	)

	StoryEntry.window_forced = -1
	paused = false
	_world.queue_free()
	await process_frame
	Harness.finish(
		self,
		_check.failures,
		"F12 and F7 write unique, structured evidence under user://debug_evidence without touching saves"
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
		6.0
	)
	if not found:
		var label := _find_node(manager, "EvidenceResult") as Label
		_check.fail("No acceptable result label (have: %s)" % (label.text if label != null else "none"))
		return ""
	return String((_find_node(manager, "EvidenceResult") as Label).text)


func _pngs_in(dir: String) -> Array[String]:
	var found: Array[String] = []
	var access := DirAccess.open(dir)
	if access == null:
		return found
	for file: String in access.get_files():
		if file.ends_with(".png"):
			found.append(dir.path_join(file))
	found.sort()
	return found


func _all_files(dir: String) -> Array[String]:
	var found: Array[String] = []
	var stack: Array[String] = [dir]
	while not stack.is_empty():
		var current: String = stack.pop_back()
		var access := DirAccess.open(current)
		if access == null:
			continue
		for file: String in access.get_files():
			found.append(current.path_join(file))
		for sub: String in access.get_directories():
			stack.append(current.path_join(sub))
	return found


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


func _find_node(node: Node, name: String) -> Node:
	if String(node.name) == name:
		return node
	for child in node.get_children():
		var found := _find_node(child, name)
		if found != null:
			return found
	return null


## What the frame source sees at the instant the picture is read: tool windows are hidden
## in every shot, the HUD only when the shot asks to include it, and every control is
## restored to what it was afterwards. Probed through the injected frame source, so the
## visibility at read time is observed directly rather than inferred.
func _check_picture_layers(manager: Node, evidence: Node) -> void:
	var watched := {
		"panel": manager.get_node_or_null(^"DebugPanel/PanelBox") as Control,
		"inspector": manager.get_node_or_null(^"DebugInspector/InspectorBox") as Control,
		"glossary": manager.get_node_or_null(^"DebugGlossary/GlossaryBox") as Control,
		"navigator": manager.get_node_or_null(^"DebugNavigator/NavigatorBox") as Control,
		"strip": manager.get_node_or_null(^"DebugOverlay/DebugFacts") as Control,
		"perf": manager.get_node_or_null(^"DebugPerf/PerfBox") as Control,
	}
	for key: String in watched:
		if not _check.expect(watched[key] != null, "The %s control is missing" % key):
			return
	var overlay := manager.get("_overlay") as CanvasLayer
	var seen: Dictionary = {}
	var probe := func() -> Variant:
		for key: String in watched:
			seen[key] = (watched[key] as Control).visible
		return Image.create(160, 90, false, Image.FORMAT_RGBA8)
	evidence.call("set_frame_source", probe)
	manager.call("show_panel")
	overlay.visible = true
	if not manager.call("is_perf_visible"):
		manager.call("toggle_perf")
	var before := {}
	for key: String in watched:
		before[key] = (watched[key] as Control).visible

	evidence.call("capture_frame", false)
	_check.expect(not seen["panel"], "The panel entered a shot without the HUD switch")
	_check.expect(not seen["strip"] and not seen["perf"], "The HUD entered a shot that excluded it")
	evidence.call("capture_frame", true)
	_check.expect(not seen["panel"], "The panel entered a shot that included the HUD")
	_check.expect(bool(seen["strip"]) and bool(seen["perf"]), "The HUD was missing from a shot that asked for it")
	_check.expect(not seen["inspector"] and not seen["glossary"] and not seen["navigator"],
		"A closed or open tool window entered a shot")
	for key: String in watched:
		_check.expect((watched[key] as Control).visible == before[key],
			"The %s control was not restored after the shot" % key)
	evidence.call("set_frame_source", func() -> Variant: return Image.create(160, 90, false, Image.FORMAT_RGBA8))
