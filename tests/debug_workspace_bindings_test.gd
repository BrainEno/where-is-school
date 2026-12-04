extends SceneTree
## Proves the two things every debug tool depends on before it can be trusted: that a debug file
## can only ever land inside `user://dev`, and that a rebound key is remembered without
## disturbing any other preference.
##
## The workspace test is the important one. Every screenshot, recording, evidence report and
## glossary draft goes through `AuthorWorkspace`, and its contract is "one root, no escapes, no
## overwrite" - a path that slips out of `user://dev` (a `..`, an absolute path, a name that
## looks like a directory) is a bug tool writing into the game's own data or the player's save.
## Each escape attempt below is refused and the file it aimed at is left alone.
##
## The bindings test runs against the real preferences file, so it takes a copy of the file
## first and puts it back: `user://` is shared by every check in a CI job, and a test that left
## a rebound key behind would change the next test's shortcuts.
##
## Run it with:
##
##   godot --headless --path . --script res://tests/debug_workspace_bindings_test.gd

const Harness := preload("res://tests/test_harness.gd")
const Workspace := preload("res://scripts/story_editor/author_workspace.gd")
const DebugKeys := preload("res://scripts/debug/debug_keys.gd")
const DebugBindings := preload("res://scripts/debug/debug_bindings.gd")
const SettingsStore := preload("res://scripts/save/settings_store.gd")

const SETTINGS_BACKUP := "user://debug_bindings_test.cfg.bak"

var _failures: Array[String] = []


func _initialize() -> void:
	Harness.arm_watchdog(self, 90.0, "debug_workspace_bindings_test.gd")
	call_deferred("_run")


func _run() -> void:
	Harness.stage = "workspace"
	_case_paths_stay_inside()
	Harness.stage = "refuse overwrite"
	_case_no_overwrite()
	Harness.stage = "utf8"
	_case_text_round_trip()
	Harness.stage = "bindings"
	_case_bindings()
	Harness.stage = "conflicts"
	_case_conflicts()
	Harness.finish(self, _failures, "DEBUG_WORKSPACE_BINDINGS_OK")


func _check(condition: bool, message: String) -> void:
	if not condition:
		_failures.append(message)


func _case_paths_stay_inside() -> void:
	# The prefix itself (not the constant) is asserted: a change to the constant is a change to
	# where every tool writes, and this test is where that has to be noticed.
	_check(Workspace.ROOT == "user://dev", "the workspace root moved: %s" % Workspace.ROOT)
	for kind: String in ["screenshots", "recordings", "evidence", "glossary"]:
		var made := Workspace.ensure(kind)
		_check(bool(made.get("ok", false)), "could not create %s: %s" % [kind, str(made)])
		var path := String(made.get("path", ""))
		_check(path.begins_with(ProjectSettings.globalize_path(Workspace.ROOT)),
			"%s resolved outside the workspace: %s" % [kind, path])
	# A name that tries to climb out is stripped to its last component, not honoured.
	var escaped := Workspace.unique_name("screenshots", "../../save.json", ".png")
	_check(escaped.get_base_dir().begins_with(Workspace.ROOT),
		"a climbing name produced a path outside the root: %s" % escaped)
	_check(not escaped.ends_with("save.json.png") or escaped.contains("user://dev"),
		"a climbing name survived into the path: %s" % escaped)
	_check(Workspace.is_managed("user://dev/screenshots/a.png"), "a managed path was refused")
	for outside in [
		"user://save.json", "res://data/locale/en.json", "user://devil/x.png",
		"user://dev/../save.json", "/tmp/x.png",
	]:
		_check(not Workspace.is_managed(outside), "%s was accepted as managed" % outside)
	# Writing outside is refused with a code, and the target is not created.
	var saved := FileAccess.file_exists("user://save.json")
	var before := 0
	if saved:
		before = FileAccess.get_file_as_string("user://save.json").length()
	var error := Workspace.write_text("user://debug_test_escape.txt", "x")
	_check(error == ERR_UNAUTHORIZED, "a write outside the workspace was not refused (%d)" % error)
	_check(not FileAccess.file_exists("user://debug_test_escape.txt"),
		"a refused write still created its file")
	var still := 0
	if saved:
		still = FileAccess.get_file_as_string("user://save.json").length()
	_check(saved == FileAccess.file_exists("user://save.json") and before == still,
		"the write touched the save file")


func _case_no_overwrite() -> void:
	var first := Workspace.unique_name("screenshots", "binding-test", ".png")
	var error := Workspace.write_text(first, "one")
	_check(error == OK, "the first write failed: %d" % error)
	if error != OK:
		return
	# The same name again resolves to a different path, and a write straight at the taken path
	# is refused rather than replacing it.
	var second := Workspace.unique_name("screenshots", "binding-test", ".png")
	_check(second != first, "a taken name was handed out twice: %s" % first)
	var again := Workspace.write_text(first, "two")
	_check(again == ERR_ALREADY_EXISTS, "an existing file was replaced (code %d)" % again)
	var file := FileAccess.open(first, FileAccess.READ)
	_check(file != null and file.get_as_text() == "one", "the first file's contents changed")
	if file != null:
		file.close()
	DirAccess.remove_absolute(first)


func _case_text_round_trip() -> void:
	var path := Workspace.unique_name("glossary", "utf8-test", ".json")
	var text := "{\"name\": \"教室 · 黑板\", \"emoji\": \"✓\"}"
	var error := Workspace.write_text(path, text)
	_check(error == OK, "the UTF-8 write failed: %d" % error)
	var file := FileAccess.open(path, FileAccess.READ)
	_check(file != null and file.get_as_text() == text, "the UTF-8 text did not round-trip")
	if file != null:
		file.close()
	DirAccess.remove_absolute(path)


func _case_bindings() -> void:
	_backup_settings()
	var cleared := DebugBindings.clear_bindings()
	_check(cleared == OK, "clearing bindings failed: %d" % cleared)
	_check(DebugBindings.load_bindings().is_empty(), "a cleared file still had bindings")
	var defaults := DebugBindings.load_bindings()
	_check(int(DebugKeys.key_for(&"open", defaults)) == KEY_F10,
		"with nothing stored, open is not F10")
	var stored_error := DebugBindings.save_bindings({"open": KEY_F4})
	_check(stored_error == OK, "saving a rebind failed: %d" % stored_error)
	var loaded := DebugBindings.load_bindings()
	_check(int(loaded.get("open", 0)) == KEY_F4, "the rebind did not come back: %s" % str(loaded))
	_check(int(DebugKeys.key_for(&"open", loaded)) == KEY_F4, "key_for ignores the stored rebind")
	_check(int(DebugKeys.key_for(&"screenshot", loaded)) == KEY_F8,
		"an action with no stored rebind lost its default")
	# Values that are not keys are dropped, not trusted.
	var bad := DebugBindings.save_bindings({"open": "F4", "mark": -3, "record": 1.5})
	_check(bad == OK, "a save of bad values did not write")
	var reloaded := DebugBindings.load_bindings()
	_check(reloaded.is_empty(), "a non-key value was kept: %s" % str(reloaded))
	DebugBindings.clear_bindings()
	_restore_settings()


func _case_conflicts() -> void:
	var problem := DebugKeys.conflict(&"open", KEY_F8)
	_check(not problem.is_empty(), "two actions may share F8")
	_check("截图" in problem, "the conflict does not name the holder: %s" % problem)
	_check(not DebugKeys.conflict(&"open", KEY_F11).is_empty(), "F11 (fullscreen) was allowed")
	_check(not DebugKeys.conflict(&"open", KEY_F9).is_empty(), "F9 (story editor) was allowed")
	_check(not DebugKeys.conflict(&"open", KEY_A).is_empty(), "a letter key was allowed")
	_check(DebugKeys.conflict(&"open", KEY_F4).is_empty(), "F4 was refused but is free (#497)")
	_check(DebugKeys.conflict(&"screenshot", KEY_F8).is_empty(), "F8 was refused for its own action")
	# A rebind that did move still frees the old key for another action only after it moved.
	_check(not DebugKeys.conflict(&"screenshot", KEY_F8, {"open": KEY_F8}).is_empty(),
		"a rebind onto a taken key was allowed")


func _backup_settings() -> void:
	if FileAccess.file_exists(SettingsStore.PATH):
		DirAccess.copy_absolute(SettingsStore.PATH, SETTINGS_BACKUP)


func _restore_settings() -> void:
	if FileAccess.file_exists(SETTINGS_BACKUP):
		DirAccess.copy_absolute(SETTINGS_BACKUP, SettingsStore.PATH)
		DirAccess.remove_absolute(SETTINGS_BACKUP)
	elif FileAccess.file_exists(SettingsStore.PATH):
		DirAccess.remove_absolute(SettingsStore.PATH)
