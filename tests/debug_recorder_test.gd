extends SceneTree
## Developer Debug Mode recorder (Phase G): F5 opens a Motion-JPEG AVI inside the
## session's evidence folder, the panel switch follows the key, the pump only runs
## while a file is open, stopping patches the RIFF sizes and appends the index so
## the bytes on disk are a real playable AVI, a headless run with no pixels to
## offer refuses without creating a file, the save file is never touched, and
## shutting the mode down mid-recording still finalizes the file. The frames come
## from an injected source - the same seam the screenshot tests use - because a
## headless run has no picture of its own. Isolated data directory required.

const Harness := preload("res://tests/test_harness.gd")
const Main := preload("res://scenes/main/main.tscn")
const Entry := preload("res://scripts/ui/debug_entry.gd")
const StoryEntry := preload("res://scripts/ui/story_editor_entry.gd")

var _check := Harness.Checker.new()
var _world: Node
var _settings: Node
var _session: Node


func _initialize() -> void:
	Harness.arm_watchdog(self, 180.0, "debug_recorder_test.gd")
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
	var recorder: Node = manager.get("_recorder")
	var evidence: Node = manager.get("_evidence")
	if not _check.expect(
		panel != null and recorder != null and evidence != null,
		"The panel, recorder or evidence module is missing"
	):
		Harness.finish(self, _check.failures, "")
		return
	var switch := _find_toggle(panel, "录制游戏画面（F5）")
	var status := _find_node(panel, "RecordingStatus") as Label
	if not _check.expect(
		switch != null and status != null,
		"The recording switch or status line is missing"
	):
		Harness.finish(self, _check.failures, "")
		return
	_check.expect(status.text == "未录制", "The status starts dirty: %s" % status.text)

	Harness.stage = "F5 starts a recording with injected frames"
	evidence.call(
		"set_frame_source",
		func() -> Variant: return Image.create(160, 90, false, Image.FORMAT_RGBA8)
	)
	_press(Entry.key_for(&"record"))
	await process_frame
	_check.expect(bool(recorder.call("is_recording")), "F5 did not start the recorder")
	_check.expect(switch.button_pressed, "The panel switch did not follow F5 on")
	_check.expect(
		status.text.contains("录制中"),
		"The status does not show the running recording: %s" % status.text
	)
	var session_dir: String = evidence.call("session_dir")

	Harness.stage = "the pump writes frames while recording"
	var settled: bool = await Harness.wait_until(
		func() -> bool: return int(recorder.call("frame_count")) >= 5, 6.0
	)
	var frames := int(recorder.call("frame_count"))
	if not _check.expect(settled and frames >= 5, "The recorder wrote %d frame(s)" % frames):
		Harness.finish(self, _check.failures, "")
		return
	var avi_path: String = recorder.call("current_path")
	_check.expect(avi_path.ends_with(".avi"), "The recording path is not an AVI: %s" % avi_path)

	Harness.stage = "stopping finalizes a real MJPEG AVI"
	var save_path := String(ProjectSettings.globalize_path("user://save.json"))
	var save_before := (
		FileAccess.get_modified_time(save_path) if FileAccess.file_exists(save_path) else 0
	)
	_press(Entry.key_for(&"record"))
	await process_frame
	_check.expect(not bool(recorder.call("is_recording")), "F5 did not stop the recorder")
	_check.expect(not switch.button_pressed, "The panel switch did not follow F5 off")
	_check.expect(
		status.text.contains("已保存"),
		"The stop did not report the file: %s" % status.text
	)
	var bytes := _read_bytes(avi_path)
	if not _check.expect(bytes.size() > 1000, "The AVI is implausibly small: %d" % bytes.size()):
		Harness.finish(self, _check.failures, "")
		return
	_check.expect(
		bytes.slice(0, 4).get_string_from_ascii() == "RIFF"
			and bytes.slice(8, 12).get_string_from_ascii() == "AVI ",
		"The file does not open as RIFF/AVI"
	)
	_check.expect(
		_count_marker(bytes, PackedByteArray([0x69, 0x64, 0x78, 0x31])) > 0,
		"The index table is missing"
	)
	var soi := _count_marker(bytes, PackedByteArray([0xFF, 0xD8]))
	_check.expect(
		soi >= frames,
		"Expected at least %d JPEG frames, found %d" % [frames, soi]
	)
	var save_after := (
		FileAccess.get_modified_time(save_path) if FileAccess.file_exists(save_path) else 0
	)
	_check.expect(save_before == save_after, "Recording touched the save file")

	Harness.stage = "no pixels means no file, said out loud"
	var avi_before := _avis_in(session_dir).size()
	evidence.call("set_frame_source", Callable())
	_press(Entry.key_for(&"record"))
	await process_frame
	_check.expect(
		not bool(recorder.call("is_recording")),
		"Recording started with nothing to write"
	)
	_check.expect(
		status.text.contains("没有画面"),
		"The refusal was not explained: %s" % status.text
	)
	_check.expect(
		_avis_in(session_dir).size() == avi_before,
		"The refusal left a file behind"
	)

	Harness.stage = "shutting down mid-recording finalizes the file"
	evidence.call(
		"set_frame_source",
		func() -> Variant: return Image.create(160, 90, false, Image.FORMAT_RGBA8)
	)
	_press(Entry.key_for(&"record"))
	await process_frame
	var mid := await Harness.wait_until(
		func() -> bool: return int(recorder.call("frame_count")) >= 3, 6.0
	)
	if not _check.expect(mid, "Could not start the mid-recording shutdown"):
		Harness.finish(self, _check.failures, "")
		return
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
	var finalized := _newest_avi(session_dir)
	if not _check.expect(finalized != "", "Shutdown left no recording behind"):
		Harness.finish(self, _check.failures, "")
		return
	var final_bytes := _read_bytes(finalized)
	_check.expect(
		final_bytes.slice(0, 4).get_string_from_ascii() == "RIFF"
			and _count_marker(final_bytes, PackedByteArray([0x69, 0x64, 0x78, 0x31])) > 0,
		"The shutdown recording was not finalized: %s" % finalized
	)

	StoryEntry.window_forced = -1
	paused = false
	_world.queue_free()
	await process_frame
	Harness.finish(
		self,
		_check.failures,
		"F5 records a real MJPEG AVI, refuses honestly without pixels, and finalizes on shutdown"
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


func _read_bytes(path: String) -> PackedByteArray:
	if not FileAccess.file_exists(path):
		return PackedByteArray()
	var file := FileAccess.open(path, FileAccess.READ)
	return file.get_buffer(file.get_length()) if file != null else PackedByteArray()


func _count_marker(bytes: PackedByteArray, marker: PackedByteArray) -> int:
	var count := 0
	for index in bytes.size() - marker.size() + 1:
		var hit := true
		for offset in marker.size():
			if bytes[index + offset] != marker[offset]:
				hit = false
				break
		if hit:
			count += 1
	return count


func _avis_in(session_dir: String) -> Array[String]:
	var found: Array[String] = []
	var directory := DirAccess.open(session_dir)
	if directory == null:
		return found
	for file_name in directory.get_files():
		if file_name.begins_with("recording_") and file_name.ends_with(".avi"):
			found.append(session_dir.path_join(file_name))
	found.sort()
	return found


func _newest_avi(session_dir: String) -> String:
	var all: Array[String] = []
	var root_dir := DirAccess.open("user://debug_evidence")
	if root_dir == null:
		return ""
	for session in root_dir.get_directories():
		all.append_array(_avis_in("user://debug_evidence".path_join(session)))
	all.sort()
	return "" if all.is_empty() else all[all.size() - 1]


func _find_toggle(node: Node, text: String) -> Button:
	if node is CheckButton and (node as Button).text == text:
		return node
	for child in node.get_children():
		var found := _find_toggle(child, text)
		if found != null:
			return found
	return null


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
