extends SceneTree
## Developer Debug Mode must not exist in a player's package (#395: "a retail build exposes none of
## it"). This suite asserts that about the **files**, not about a boolean: the flag a run reads is
## only trustworthy if the code behind it is genuinely absent, so the checks below are the same ones
## `tools/verify_build.py` and the export presets make, read here so a preset edited later fails in
## a test rather than in somebody's download.
##
## What is pinned:
##
## - every preset except the two developer ones excludes `scripts/dev/*` - and the Windows Dev pack
##   excludes it too, because Debug Mode is not what that pack exists to carry (it carries the story
##   editor, which is a different folder and a different gate);
## - Debug Mode's own scripts live **only** under `scripts/dev/debug/`, so that exclusion is what
##   removes them;
## - the one production file that mentions the mode (`scripts/ui/game_session.gd`) mentions it by
##   path inside `ResourceLoader.exists()`, so a package without the folder gets `null` and does
##   nothing - it does not `preload` it, which would fail the export instead;
## - the debug directories are under `user://`, never beside a save, and no debug file is ever
##   written to `res://`;
## - nothing in the player-facing story editor gained a dependency on Debug Mode.
##
## Run: godot --headless --path . --script res://tests/debug_mode_release_test.gd

const Harness := preload("res://tests/test_harness.gd")
const DEBUG_FILES := [
	"res://scripts/dev/debug/entry.gd",
	"res://scripts/dev/debug/panel.gd",
	"res://scripts/dev/debug/hotkeys.gd",
	"res://scripts/dev/debug/perf_monitor.gd",
	"res://scripts/dev/debug/screenshot.gd",
	"res://scripts/dev/debug/evidence.gd",
	"res://scripts/dev/debug/recorder.gd",
	"res://scripts/dev/debug/world_inspector.gd",
	"res://scripts/dev/debug/glossary_overlay.gd",
	"res://scripts/dev/debug/scene_navigator.gd",
	"res://scripts/dev/debug/facts.gd",
	"res://scripts/dev/debug/capture_scene.gd",
	"res://scripts/dev/debug/stills_runner.gd",
]

var _check := Harness.Checker.new()


func _initialize() -> void:
	Harness.arm_watchdog(self, 120.0, "debug_mode_release_test.gd")
	call_deferred("_run")


func _run() -> void:
	_check_files_stay_in_the_dev_folder()
	_check_presets_drop_the_folder()
	_check_no_production_preload()
	_check_data_directories()
	_check_editor_gate_unchanged()
	Harness.finish(self, _check.failures,
		"release isolation: every preset drops scripts/dev/, the mode's files are all inside it, "
		+ "production reaches it only through a path check, and its data lives outside the saves")


func _check_files_stay_in_the_dev_folder() -> void:
	Harness.stage = "every debug-mode file is inside scripts/dev/debug/"
	for path: String in DEBUG_FILES:
		_check.expect(FileAccess.file_exists(path), "Missing debug-mode file: %s" % path)
		_check.expect(path.begins_with("res://scripts/dev/debug/"),
			"A debug-mode file lives outside the excluded folder: %s" % path)
	# Nothing that ships may sit in the same folder, or a player's package would carry it.
	var directory := DirAccess.open("res://scripts/dev/debug")
	_check.expect(directory != null, "The debug folder is not readable")
	if directory == null:
		return
	for name: String in directory.get_files():
		if not name.ends_with(".gd"):
			continue
		var listing := "\n".join(DEBUG_FILES)
		_check.expect(listing.contains("res://scripts/dev/debug/" + name),
			"%s is not in the suite's list, so nothing asserts where it ships" % name)


func _check_presets_drop_the_folder() -> void:
	Harness.stage = "every export preset excludes scripts/dev/*"
	var config := ConfigFile.new()
	if not _check.expect(config.load("res://export_presets.cfg") == OK,
			"export_presets.cfg could not be read"):
		return
	var index := 0
	var presets := 0
	while config.has_section("preset.%d" % index):
		var section := "preset.%d" % index
		var name := String(config.get_value(section, "name", ""))
		var excludes := String(config.get_value(section, "exclude_filter", ""))
		_check.expect(excludes.contains("scripts/dev/*"),
			"The %s export would ship scripts/dev/: %s" % [name, excludes])
		presets += 1
		index += 1
	_check.expect(presets >= 4, "Only %d presets were readable" % presets)


func _check_no_production_preload() -> void:
	Harness.stage = "production code reaches the mode by path, never by preload"
	var session := FileAccess.get_file_as_string("res://scripts/ui/game_session.gd")
	_check.expect(session.contains("res://scripts/dev/debug/entry.gd"),
		"The session no longer looks for the panel at its path")
	_check.expect(not session.contains("preload(\"res://scripts/dev/"),
		"A preload of the debug folder would fail a player's export instead of being absent")
	_check.expect(session.contains("ResourceLoader.exists("),
		"The session does not check whether the panel is in this build before loading it")
	# The editor is the other production file that names the tool. It must not need it.
	var entry := FileAccess.get_file_as_string("res://scripts/ui/story_editor_entry.gd")
	_check.expect(not entry.contains("scripts/dev/"),
		"The player-facing story editor has grown a dependency on the debug mode")


func _check_data_directories() -> void:
	Harness.stage = "debug data lives under user://, never in a save or in res://"
	for path: String in [
		"res://scripts/dev/debug/screenshot.gd",
		"res://scripts/dev/debug/evidence.gd",
		"res://scripts/dev/debug/recorder.gd",
		"res://scripts/dev/debug/glossary_overlay.gd",
	]:
		var source := FileAccess.get_file_as_string(path)
		for line: String in source.split("\n"):
			var text := line.strip_edges()
			if not (text.begins_with("const ") and text.contains("= \"user://")):
				continue
			_check.expect(not text.contains("save"),
				"A debug file writes beside the saves: %s" % text)
		_check.expect(not source.contains("FileAccess.open(\"res://"),
			"%s writes into the project's own content" % path.get_file())


func _check_editor_gate_unchanged() -> void:
	Harness.stage = "the story editor's own gate is untouched"
	var editor: GDScript = load("res://scripts/ui/story_editor_entry.gd")
	_check.expect(editor.HOTKEY == KEY_F9, "The editor's key moved")
	# The rules this project relies on are the ones #395/#396/#487 pinned. If a change here is
	# intended, this assertion is the place it gets restated - not silently.
	_check.expect(not editor.development_window_allows(true, false, false, false, false),
		"The iOS pack may carry live editing")
	_check.expect(not editor.development_window_allows(false, true, false, false, false),
		"An Android pack may carry live editing")
	_check.expect(not editor.development_window_allows(false, false, true, false, false),
		"A headless run may carry live editing")
	_check.expect(not editor.development_window_allows(false, false, false, true, false),
		"CI's player view may carry live editing")
	_check.expect(not editor.development_window_allows(false, false, false, false, true),
		"A --script harness may carry live editing")
	_check.expect(editor.development_window_allows(false, false, false, false, false),
		"An ordinary desktop development window may no longer carry live editing")
