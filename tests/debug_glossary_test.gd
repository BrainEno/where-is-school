extends SceneTree
## Developer Debug Mode glossary (Phase E): the string table is edited where the
## game keeps it - data/locale/<locale>.json - never a player save. A change is
## written by a surgical one-line rewrite that leaves every other byte in place
## (the test proves it by restoring byte-for-byte), undo puts the previous values
## back, a write that cannot open the file reports the failure on screen and leaves
## the file untouched, and the production data root is only ever read in tests so
## the repository's own locale files are never mutated. Isolated data directory
## required.

const Harness := preload("res://tests/test_harness.gd")
const Main := preload("res://scenes/main/main.tscn")
const Entry := preload("res://scripts/ui/debug_entry.gd")
const StoryEntry := preload("res://scripts/ui/story_editor_entry.gd")

const SAMPLE_KEY := "ui.dialogue_touch_continue"
const COPY_ROOT := "user://glossary_locale_copy"
const BLOCKED_ROOT := "user://glossary_blocked/inner"

var _check := Harness.Checker.new()
var _world: Node
var _settings: Node
var _session: Node


func _initialize() -> void:
	Harness.arm_watchdog(self, 180.0, "debug_glossary_test.gd")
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
	var glossary := manager.get_node_or_null(^"DebugGlossary")
	if not _check.expect(glossary != null, "The glossary window is missing"):
		Harness.finish(self, _check.failures, "")
		return
	_check.expect(not bool(glossary.get("visible")), "The glossary opens with the mode")

	Harness.stage = "an injected copy of the real table drives every write test"
	_check.expect(_prepare_copy(), "Could not copy data/locale into the test directory")
	glossary.call("set_data_root", COPY_ROOT)
	glossary.call("set_shown", true)
	await process_frame
	var keys: Array = glossary.get("_keys")
	var locales: Array = glossary.get("_locales")
	_check.expect(locales == ["en", "zh-CN"], "Unexpected locales in the copy: %s" % str(locales))
	if not _check.expect(keys.has(SAMPLE_KEY), "The sample key is missing from the copy"):
		Harness.finish(self, _check.failures, "")
		return
	var zh_path := COPY_ROOT + "/zh-CN.json"
	var original := _read_bytes(zh_path)
	if not _check.expect(not original.is_empty(), "The copied zh-CN table is empty"):
		Harness.finish(self, _check.failures, "")
		return

	Harness.stage = "one key, every language, side by side"
	glossary.call("_select_key", SAMPLE_KEY)
	var zh_editor := _find_node(glossary, "Value_zh-CN") as LineEdit
	var en_editor := _find_node(glossary, "Value_en") as LineEdit
	if not _check.expect(
		zh_editor != null and en_editor != null,
		"The per-language editors are missing"
	):
		Harness.finish(self, _check.failures, "")
		return
	_check.expect(zh_editor.text == "继续", "The zh value did not load: %s" % zh_editor.text)
	_check.expect(en_editor.text == "Continue", "The en value did not load: %s" % en_editor.text)

	Harness.stage = "a surgical save rewrites exactly one line"
	zh_editor.text = "继续〔测试〕"
	glossary.call("save")
	await process_frame
	var after_save := _read_bytes(zh_path)
	if not _check.expect(
		after_save.get_string_from_utf8().contains("继续〔测试〕"),
		"The new value never reached the file"
	):
		Harness.finish(self, _check.failures, "")
		return
	var status := _find_node(glossary, "Status") as Label
	_check.expect(status != null and status.text.contains("已保存"), "Save reported nothing")
	_check.expect(
		after_save.size() == original.size() + "〔测试〕".to_utf8_buffer().size(),
		"The surgical edit changed the file size by more than the value"
	)
	var undo_button := _find_button(glossary, "撤销上次保存")
	if _check.expect(undo_button != null, "The undo button is missing"):
		_check.expect(not undo_button.disabled, "Undo is not armed after a save")

	Harness.stage = "undo restores the previous bytes"
	glossary.call("undo")
	await process_frame
	_check.expect(
		_read_bytes(zh_path) == original,
		"Undo did not restore the file byte-for-byte"
	)
	var restored_text := _read_bytes(zh_path).get_string_from_utf8()
	_check.expect(
		restored_text.contains("继续") and not restored_text.contains("〔测试〕"),
		"The undone value is still in the file"
	)

	Harness.stage = "a write that cannot open the file fails honestly"
	var blocked := "user://glossary_blocked"
	if FileAccess.file_exists(blocked):
		DirAccess.remove_absolute(blocked)
	DirAccess.make_dir_recursive_absolute(blocked)
	var blocker := FileAccess.open(blocked, FileAccess.WRITE)
	if blocker != null:
		blocker.store_string("not a directory")
		blocker.close()
	glossary.call("set_data_root", BLOCKED_ROOT)
	glossary.call("reload_model")
	glossary.call("_select_key", SAMPLE_KEY)
	await process_frame
	# The unreadable root falls back to the active locale, which is the default "en".
	var blocked_editor := _find_node(glossary, "Value_en") as LineEdit
	if not _check.expect(blocked_editor != null, "The blocked editor row is missing"):
		Harness.finish(self, _check.failures, "")
		return
	blocked_editor.text = "写不进去"
	glossary.call("save")
	await process_frame
	var failure_status := _find_node(glossary, "Status") as Label
	_check.expect(
		failure_status != null and failure_status.text.contains("保存失败"),
		"A failed write did not say so: %s"
			% (failure_status.text if failure_status != null else "(no status)")
	)
	_check.expect(
		failure_status != null and failure_status.text.contains("文件未改动"),
		"A failed write did not promise the file is untouched"
	)
	_check.expect(
		blocked_editor.text == "写不进去",
		"A failed write threw away the user's input"
	)
	_check.expect(
		not FileAccess.file_exists(BLOCKED_ROOT + "/zh-CN.json.tmp"),
		"A failed write left its staging file behind"
	)

	Harness.stage = "the production root is read, never written"
	glossary.call("set_data_root", "")
	glossary.call("reload_model")
	await process_frame
	var real_keys: Array = glossary.get("_keys")
	var real_locales: Array = glossary.get("_locales")
	_check.expect(
		real_locales == ["en", "zh-CN"],
		"The real table's locales are unexpected: %s" % str(real_locales)
	)
	_check.expect(real_keys.size() > 300, "The real table looks truncated: %d keys" % real_keys.size())
	var ctx_keys: Array = glossary.call("location_context_keys")
	_check.expect(
		ctx_keys.has("place.classroom"),
		"Expected place.classroom in classroom glossary context: %s" % str(ctx_keys)
	)
	var loc_filter := _find_node(glossary, "LocationFilterToggle") as CheckButton
	_check.expect(
		loc_filter != null and not loc_filter.button_pressed,
		"LocationFilterToggle should exist and default OFF"
	)
	var key_list := _find_node(glossary, "KeyList") as ItemList
	_check.expect(
		key_list != null and key_list.item_count > 0 and key_list.get_item_text(0).begins_with("[本地点] "),
		"Local-context keys should be tagged [本地点] and sorted first"
	)
	glossary.call("_select_key", "place.classroom")
	var key_ctx_label := _find_node(glossary, "KeyContextLabel") as Label
	_check.expect(
		key_ctx_label != null and key_ctx_label.text.contains("本地点关联"),
		"KeyContextLabel did not report classroom association: %s"
			% (key_ctx_label.text if key_ctx_label != null else "(missing)")
	)
	_check.expect(glossary.call("get_overlay") != null, "get_overlay() returned null on production root")
	glossary.call("_select_key", SAMPLE_KEY)
	await process_frame
	var real_zh := _find_node(glossary, "Value_zh-CN") as LineEdit
	if _check.expect(real_zh != null and real_zh.text == "继续", "The real table did not load"):
		glossary.call("_reload_live_tables")
		_check.expect(
			str(glossary.call("get_value", SAMPLE_KEY, "zh-CN")) == "继续",
			"The model lost the real value on reload"
		)
		Harness.stage = "the exported-game path previews changes and writes only a user patch"
		var real_path := "res://data/locale/zh-CN.json"
		var original_real := _read_bytes(real_path)
		var overlay: RefCounted = glossary.get("_overlay")
		var patch_path := String(overlay.call("patch_path"))
		real_zh.text = "继续〔本次修改〕"
		glossary.call("save")
		await process_frame
		var patch_file_exists := FileAccess.file_exists(patch_path)
		_check.expect(patch_file_exists, "The production glossary did not write its user:// patch")
		_check.expect(
			L10n.t_for(SAMPLE_KEY, "zh-CN") == "继续〔本次修改〕",
			"The glossary change did not become live in the running game"
		)
		_check.expect(
			_read_bytes(real_path) == original_real,
			"The production glossary wrote into res:// instead of the user patch"
		)
		if patch_file_exists:
			var patch_file := FileAccess.open(patch_path, FileAccess.READ)
			var patch: Variant = JSON.parse_string(patch_file.get_as_text()) if patch_file != null else null
			var locale_rows: Dictionary = {}
			if patch is Dictionary:
				var strings: Variant = (patch as Dictionary).get("strings", {})
				if strings is Dictionary:
					var zh_rows: Variant = (strings as Dictionary).get("zh-CN", {})
					if zh_rows is Dictionary:
						locale_rows = zh_rows
			_check.expect(
				String(locale_rows.get(SAMPLE_KEY, "")) == "继续〔本次修改〕",
				"The exported patch does not contain the edited locale value"
			)
			glossary.call("undo")
			await process_frame
			_check.expect(
				L10n.t_for(SAMPLE_KEY, "zh-CN") == "继续",
				"Undo did not restore the shipped string in the running game"
			)
			_check.expect(
				_read_bytes(real_path) == original_real,
				"Undo changed the shipped locale file"
			)
			_check.expect(
				not FileAccess.file_exists(patch_path),
				"Undo of the first overlay change left a stale patch behind"
			)

	Harness.stage = "shutdown leaves no glossary behind"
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
		_find_node(root, "DebugGlossary") == null,
		"The glossary window outlived the mode"
	)

	StoryEntry.window_forced = -1
	paused = false
	_world.queue_free()
	await process_frame
	Harness.finish(
		self,
		_check.failures,
		"The glossary previews changes live and exports reversible, session-scoped locale patches"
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


## Copies the repository's two locale files into user:// so every mutating test
## runs against the copy and the repository stays untouched.
func _prepare_copy() -> bool:
	DirAccess.make_dir_recursive_absolute(COPY_ROOT)
	for locale in ["en", "zh-CN"]:
		var source := "res://data/locale/%s.json" % locale
		if not FileAccess.file_exists(source):
			return false
		var from := FileAccess.open(source, FileAccess.READ)
		if from == null:
			return false
		var bytes := from.get_buffer(from.get_length())
		var to := FileAccess.open(COPY_ROOT + "/%s.json" % locale, FileAccess.WRITE)
		if to == null:
			return false
		to.store_buffer(bytes)
		to.close()
	return true


func _read_bytes(path: String) -> PackedByteArray:
	if not FileAccess.file_exists(path):
		return PackedByteArray()
	var file := FileAccess.open(path, FileAccess.READ)
	return file.get_buffer(file.get_length()) if file != null else PackedByteArray()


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
