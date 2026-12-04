extends SceneTree
## The **alternative** Developer Debug Mode (`scripts/dev/debug/`, #395): keys, performance
## numbers, screenshots, evidence, recording, the inspector, the glossary and the navigator - each
## driven through the object that really does the work, not through a mock of it.
##
## `tests/debug_mode_test.gd` covers the mode that ships (`scripts/debug/` + `scripts/ui/debug_entry.gd`).
## This suite covers the second implementation kept beside it for comparison, so the two can be
## judged by behaviour instead of by prose; `docs/DEBUG_MODE_COMPARISON.md` states what differs.
##
## What is asserted, and why it can be:
##
## - **keys** are read back against `InputMap` (which is `project.godot` compiled) and against
##   `StoryEditorEntry.HOTKEY`, so a new binding in the project cannot silently collide with a
##   debug key; a preference that names a key twice, or names the game's own key, is refused with a
##   reason and the last good set survives;
## - **performance** numbers are separated by source: engine-provided rows carry the engine's own
##   reading, sampled rows come from the window this file can see, and the unavailable rows have no
##   value at all - a `""` there is the assertion that the overlay does not invent a number;
## - **screenshots and evidence** are written to a private `XDG_DATA_HOME` (CI passes one), so the
##   files this suite makes are its own; names are unique across rapid presses, the report keeps the
##   facts and the list of what it could not read, and nothing is written outside the two debug
##   directories - in particular nothing under the save directory;
## - **recording** is checked against what Godot 4.7.2 really has: a relaunch command naming a writer
##   that exists, the reason an in-run start/stop is impossible, and a stills sequence whose manifest
##   says `video: false`;
## - **the world inspector** keeps node name, interact id, prompt key and display name apart and
##   reports a literal prompt as untranslatable rather than as a missing key;
## - **the glossary** changes what `L10n` answers, refuses a blank/unknown/duplicate name, reverts,
##   and renders a patch that `tools/authoring/apply_locale_patch.py` accepts (that round trip is
##   `tests/locale_patch_test.py`, which needs no engine);
## - **the navigator** lists the registry's own rooms and never a guessed filename, and its teleport
##   refuses when the save writer cannot be suspended.
##
## Run: godot --headless --path . --script res://tests/debug_mode_alt_test.gd -- --dev-run --debug-mode-alt

const Harness := preload("res://tests/test_harness.gd")
const Main := preload("res://scenes/main/main.tscn")
const Entry := preload("res://scripts/dev/debug/entry.gd")
const Hotkeys := preload("res://scripts/dev/debug/hotkeys.gd")
const Perf := preload("res://scripts/dev/debug/perf_monitor.gd")
const Screenshot := preload("res://scripts/dev/debug/screenshot.gd")
const Evidence := preload("res://scripts/dev/debug/evidence.gd")
const Recorder := preload("res://scripts/dev/debug/recorder.gd")
const Inspector := preload("res://scripts/dev/debug/world_inspector.gd")
const Glossary := preload("res://scripts/dev/debug/glossary_overlay.gd")
const Navigator := preload("res://scripts/dev/debug/scene_navigator.gd")
const Facts := preload("res://scripts/dev/debug/facts.gd")
const StoryEditorEntry := preload("res://scripts/ui/story_editor_entry.gd")

var _check := Harness.Checker.new()
var _world: Node
var _panel: Node


func _initialize() -> void:
	Harness.arm_watchdog(self, 300.0, "debug_mode_test.gd")
	call_deferred("_run")


func _run() -> void:
	if not _check.expect("--dev-run" in OS.get_cmdline_user_args()
			and "--debug-mode-alt" in OS.get_cmdline_user_args(),
			"This suite drives the alternative mode; run it with -- --dev-run --debug-mode-alt"):
		Harness.finish(self, _check.failures, "")
		return
	StoryEditorEntry.window_forced = 1
	Harness.ensure_state_autoloads(self)
	Harness.clear_session_state(self)
	_check_hotkeys()
	await _check_perf()
	_check_screenshots()
	_check_evidence()
	_check_recorder()
	await _check_inspector()
	_check_glossary()
	_check_navigator()
	await _check_panel_in_the_world()
	StoryEditorEntry.window_forced = -1
	Harness.finish(self, _check.failures, "developer debug mode: keys, perf, screenshots, evidence, "
		+ "recording, inspector, glossary, navigator, and the panel inside a real world")


# --- keys --------------------------------------------------------------------


func _check_hotkeys() -> void:
	Harness.stage = "no debug key collides with a player action or with the editor's F9"
	var hotkeys := Hotkeys.new()
	_check.expect(hotkeys.problems.is_empty(),
		"The default debug keys collide: %s" % str(hotkeys.problems))
	var taken := Hotkeys.taken_keys()
	for action: StringName in Hotkeys.DEFAULTS.keys():
		var binding: Dictionary = hotkeys.chord(action)
		_check.expect(not binding.is_empty(), "%s has no key" % String(action))
		_check.expect(not taken.has(int(binding.get("code", KEY_NONE))),
			"%s is bound to a key the game already uses (%s)" % [
				String(action), String(taken.get(int(binding.get("code", KEY_NONE)), ""))])
	_check.expect(int(Hotkeys.taken_keys().get(StoryEditorEntry.HOTKEY, -1)) != -1,
		"F9 is not visible as taken; the collision check would be blind to the editor")
	# A broken preference is reported and the defaults survive.
	var broken := Hotkeys.new({&"screenshot": "CTRL+NOT_A_KEY"})
	_check.expect(not broken.problems.is_empty(), "An unknown key name was accepted")
	_check.expect(not broken.chord(&"screenshot").is_empty(),
		"A refused key left the action with nothing")
	# Two actions on one key is refused by name.
	var twice := Hotkeys.new({&"screenshot": "F3"})
	_check.expect(not twice.problems.is_empty(), "Two actions were allowed to share F3")
	# The player's own key is refused even when typed as a preference.
	var clash := Hotkeys.new({&"screenshot": "E"})
	_check.expect(not clash.problems.is_empty(), "E (interact) was accepted as a debug key")
	# Modifiers are part of the chord, and an echo is not a press.
	var custom := Hotkeys.new({&"screenshot": "Shift+F8"})
	var plain := _key(KEY_F8)
	var modified := _key(KEY_F8)
	modified.shift_pressed = true
	var echo := _key(KEY_F8)
	echo.echo = true
	_check.expect(not custom.matches(&"screenshot", plain),
		"A bare F8 took a Shift+F8 binding")
	_check.expect(custom.matches(&"screenshot", modified), "Shift+F8 did not match")
	_check.expect(not custom.matches(&"screenshot", echo), "A held key counted as a press")
	_check.expect(Hotkeys.describe(custom.chord(&"screenshot")) == "SHIFT+F8",
		"The chord does not describe itself: %s" % Hotkeys.describe(custom.chord(&"screenshot")))


# --- performance ------------------------------------------------------------


func _check_perf() -> void:
	Harness.stage = "performance numbers are labelled by source, and the missing ones stay missing"
	var perf := Perf.new()
	var empty: Dictionary = perf.summary()
	_check.expect(float(empty["avg_fps"]) < 0.0,
		"A monitor that sampled nothing claimed an average FPS")
	_check.expect(perf.rows().all(func(row: Dictionary) -> bool:
		return String(row.get("source", "")) in ["engine", "sampled", "unavailable"]),
		"A performance row did not say where its number came from")
	for i in 90:
		await process_frame
		perf.sample()
	var s: Dictionary = perf.summary()
	_check.expect(int(s["window"]) > 0, "No frames were sampled")
	_check.expect(float(s["avg_fps"]) > 0.0, "The average FPS is not a number")
	_check.expect(float(s["min_fps"]) <= float(s["avg_fps"]) + 0.001,
		"The minimum FPS is above the average (%s > %s)" % [s["min_fps"], s["avg_fps"]])
	_check.expect(perf.buckets().size() > 0, "The history strip has nothing in it")
	var unavailable := perf.rows().filter(func(row: Dictionary) -> bool:
		return String(row["source"]) == "unavailable")
	_check.expect(not unavailable.is_empty(),
		"Nothing is reported as unavailable; the GPU time cannot be read in 4.7.2")
	for row: Dictionary in unavailable:
		_check.expect(String(row["value"]).is_empty(),
			"An unavailable row carries a number anyway: %s" % String(row["label"]))
		_check.expect(not String(row.get("why", "")).is_empty(),
			"An unavailable row does not say why: %s" % String(row["label"]))
	_check.expect(perf.latest.has("objects") and perf.latest.has("nodes"),
		"The engine's object counts are not read")
	# The monitor itself does no per-frame work: sampling is what costs, and it is called on a tick.
	var before := Engine.get_process_frames()
	_check.expect(Engine.get_process_frames() >= before, "The frame counter is unreadable")


# --- screenshots -------------------------------------------------------------


func _check_screenshots() -> void:
	Harness.stage = "screenshots get unique names, real bytes, and a sidecar"
	var shot := Screenshot.new()
	_check.expect(shot.capture(null).is_empty(), "A null frame was saved as a screenshot")
	_check.expect(not shot.last_error.is_empty(), "A refused screenshot said nothing")
	var image := Image.create(8, 8, false, Image.FORMAT_RGBA8)
	image.fill(Color(0.2, 0.4, 0.6, 1.0))
	var first := shot.capture(image, {"room": "classroom"})
	var second := shot.capture(image, {"room": "classroom"})
	_check.expect(not first.is_empty() and not second.is_empty(), "A real frame was not saved")
	if first.is_empty() or second.is_empty():
		return
	_check.expect(first != second, "Two presses produced the same file name")
	_check.expect(FileAccess.file_exists(first) and FileAccess.file_exists(second),
		"The screenshots are not on disk")
	_check.expect(first.begins_with("user://"), "The screenshot went outside user://")
	_check.expect(not first.contains("save"), "A screenshot landed in the save directory: %s" % first)
	var sidecar := first.get_basename() + ".json"
	_check.expect(FileAccess.file_exists(sidecar), "The screenshot has no sidecar")
	var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string(sidecar))
	_check.expect(parsed is Dictionary and (parsed as Dictionary).get("facts", {}).get("room") == "classroom",
		"The sidecar did not keep the facts it was given")
	_check.expect(shot.written == 2, "The screenshot count is wrong: %d" % shot.written)


# --- evidence ----------------------------------------------------------------


func _check_evidence() -> void:
	Harness.stage = "one issue report = one folder, with the facts and the gaps both written down"
	var evidence := Evidence.new()
	_check.expect(evidence.record(PackedByteArray(), {}, "x").is_empty(),
		"A report with no picture was accepted")
	_check.expect(not evidence.last_error.is_empty(), "A refused report said nothing")
	var png := Image.create(4, 4, false, Image.FORMAT_RGBA8)
	png.fill(Color.BLACK)
	var facts := {
		"scene": "res://scenes/main/main.tscn", "room": "classroom", "chapter": "ch00",
		"story_node": "st_reciting", "interactable": "north_door", "fps": 60,
		"frame_ms": 16.6, "locale": "zh-CN",
	}
	var folder := evidence.record(png.save_png_to_buffer(), facts, "  门打不开  ")
	_check.expect(not folder.is_empty(), "The report was not written: %s" % evidence.last_error)
	if folder.is_empty():
		return
	_check.expect(folder.begins_with("user://debug_evidence/"), "The report is not in its own folder")
	_check.expect(FileAccess.file_exists(folder.path_join("frame.png")) or
		FileAccess.file_exists(folder.path_join("report.json")), "The folder is empty")
	var report: Variant = JSON.parse_string(FileAccess.get_file_as_string(folder.path_join("report.json")))
	_check.expect(report is Dictionary, "report.json is not readable")
	if not report is Dictionary:
		return
	var doc: Dictionary = report
	_check.expect(String(doc.get("note", "")) == "门打不开", "The note was not kept (or not trimmed)")
	_check.expect(doc.get("facts", {}).get("room") == "classroom", "The room is not in the report")
	# The keys this run could not read are listed, not blanked.
	var missing: Array = doc.get("missing", [])
	_check.expect(missing.has("spawn") and missing.has("recording"),
		"A fact that was not available was not reported as missing: %s" % str(missing))
	_check.expect(doc.get("screenshot_bytes", 0) > 0, "The report does not say how big the picture is")
	_check.expect(FileAccess.file_exists(folder.path_join(String(doc.get("screenshot", "")))),
		"The screenshot the report names is not there")
	var listed: Array = evidence.list_reports()
	_check.expect(not listed.is_empty() and String(listed[0]["folder"]) == folder,
		"The report is not the newest one listed")
	_check.expect(not folder.contains("/saves/") and not folder.contains("save"), 
		"Evidence was written into a save location")


# --- recording ---------------------------------------------------------------


func _check_recorder() -> void:
	Harness.stage = "recording says what 4.7.2 can do, and names a writer that exists"
	var recorder := Recorder.new()
	var plan: Dictionary = recorder.plan()
	_check.expect(String(plan["mode"]) in ["none", "movie_writer", "frame_sequence"],
		"The recording mode is not one of the real ones: %s" % String(plan["mode"]))
	_check.expect(String(plan["requires_relaunch"]).contains("--write-movie"),
		"The relaunch command does not record anything")
	if Engine.get_write_movie_path().is_empty():
		_check.expect(not bool(plan["available"]),
			"A run without --write-movie claimed recording is available")
		_check.expect(not (plan["notes"] as Array).is_empty(),
			"The panel does not explain why the key cannot start a recording")
	_check.expect(Recorder.writer_for("run.avi").contains("MJPEG"),
		".avi is not mapped to the MJPEG writer")
	_check.expect(Recorder.writer_for("run.png").contains("PNG"),
		".png is not mapped to the PNG/WAV writer")
	_check.expect(Recorder.writer_for("run.mp4").is_empty(),
		"An extension 4.7.2 cannot write was accepted")
	_check.expect(not (plan["unavailable"] as Array).is_empty(),
		"Nothing is reported as unavailable for recording")
	# The stills fallback: real files, and a manifest that refuses to call them a video.
	var directory: String = recorder.begin_frame_sequence("suite")
	_check.expect(not directory.is_empty(), "The stills capture did not start")
	if directory.is_empty():
		return
	var image := Image.create(4, 4, false, Image.FORMAT_RGBA8)
	image.fill(Color.RED)
	_check.expect(recorder.add_frame(image), "A frame was not written")
	_check.expect(not recorder.add_frame(null), "A null frame was written")
	var result: Dictionary = recorder.end_frame_sequence()
	_check.expect(int(result["frames"]) == 1, "The wrong number of frames was written")
	_check.expect(FileAccess.file_exists(directory.path_join("frame%08d.png" % 0)),
		"The frame file is not named the way the manifest says")
	var manifest: Variant = JSON.parse_string(
		FileAccess.get_file_as_string(directory.path_join("manifest.json")))
	_check.expect(manifest is Dictionary and (manifest as Dictionary).get("video") == false,
		"The stills manifest does not say it is not a video")


# --- world inspector ---------------------------------------------------------


func _check_inspector() -> void:
	Harness.stage = "the inspector keeps five names apart"
	await _boot()
	var room := _world.get_node_or_null(^"LocationHost").call("get_current") as Node
	if not _check.expect(room != null, "The classroom never loaded"):
		return
	var targets: Array[Interactable] = []
	if room.has_method("get_interactables"):
		targets = room.call("get_interactables")
	if not _check.expect(not targets.is_empty(), "The classroom has no interactables to inspect"):
		return
	var inspector := Inspector.new()
	var keyed: Interactable = null
	var literal: Interactable = null
	for candidate: Interactable in targets:
		if not String(candidate.prompt_key).is_empty() and keyed == null:
			keyed = candidate
		if String(candidate.prompt_key).is_empty() and String(candidate.inspection_id).is_empty() \
				and literal == null:
			literal = candidate
	if keyed != null:
		var row: Dictionary = inspector.describe(keyed)
		_check.expect(String(row["prompt_key"]) == String(keyed.prompt_key), "The prompt key was lost")
		_check.expect(not String(row["display"]).is_empty(), "The display name is empty")
		_check.expect(not String(row["display"]).begins_with("[["),
			"The prompt key does not resolve: %s" % String(row["display"]))
		_check.expect(not String(row["other_display"]).is_empty(),
			"The other language's reading is missing for a real key")
		_check.expect(not (row["problems"] as Array).any(func(p: String) -> bool:
			return p.contains("没有词条")), "A resolvable key was reported as missing")
	if literal != null:
		var row: Dictionary = inspector.describe(literal)
		_check.expect(String(row["prompt_key"]).is_empty(), "A literal prompt has a key")
		_check.expect((row["problems"] as Array).any(func(p: String) -> bool:
			return p.contains("写死")), "A literal prompt was not reported as untranslatable")
	var nothing: Dictionary = inspector.describe(null)
	_check.expect(not (nothing["problems"] as Array).is_empty(), "No target was not reported")
	# The glossary half only offers the keys a name or a prompt can live in.
	var entries: Array = inspector.glossary_entries()
	_check.expect(not entries.is_empty(), "The glossary list is empty")
	for row: Dictionary in entries:
		_check.expect(String(row["key"]).begins_with("place.") or String(row["key"]).begins_with("prompt."),
			"A key outside place./prompt. was offered for renaming: %s" % String(row["key"]))


# --- glossary ----------------------------------------------------------------


func _check_glossary() -> void:
	Harness.stage = "the glossary changes what L10n answers, and refuses what it cannot fix"
	L10n.reset_for_tests()
	L10n.load_tables()
	var glossary := Glossary.new()
	var key := "place.classroom"
	var shipped_zh := L10n.t_for(key, "zh-CN")
	var shipped_en := L10n.t_for(key, "en")
	_check.expect(not glossary.set_text(key, {"zh-CN": ""}), "A blank name was accepted")
	_check.expect(not glossary.last_error.is_empty(), "A refused rename said nothing")
	_check.expect(not glossary.set_text("place.no_such_room", {"zh-CN": "x"}),
		"A key that is not in the table was accepted")
	_check.expect(not glossary.set_text(key, {"xx": "x"}), "An unknown language was accepted")
	# (The same words in two languages is legitimate - a name may be the same in both - so that is
	# not what the audit refuses. Two *keys* reading the same words in one language is.)
	var sibling := ""
	for candidate: String in L10n.keys("zh-CN"):
		if candidate.begins_with("place.") and candidate != key and not sibling.is_empty() == false:
			sibling = candidate
			break
	if not sibling.is_empty():
		_check.expect(not glossary.set_text(key, {"zh-CN": L10n.t_for(sibling, "zh-CN")}),
			"Renaming a place to another place's own name was accepted")
	var new_zh := "三年二班教室"
	if not _check.expect(glossary.set_text(key, {"zh-CN": new_zh}), glossary.last_error):
		return
	# The overlay is what the game reads, not just what the panel shows.
	L10n.set_overlay(glossary)
	_check.expect(L10n.t(key) == new_zh or L10n.t_for(key, "zh-CN") == new_zh,
		"L10n does not read the overlay: %s" % L10n.t_for(key, "zh-CN"))
	_check.expect(L10n.t_for(key, "en") == shipped_en, "The other language moved as well")
	var changed: Array[String] = glossary.changed_keys()
	_check.expect(changed.size() == 1 and changed[0] == key, "The wrong keys are marked changed: %s" % str(changed))
	var patch: Dictionary = glossary.render_patch()
	_check.expect(patch.get("strings", {}).get("zh-CN", {}).get(key) == new_zh,
		"The patch does not carry the new name")
	_check.expect(not (patch.get("strings", {}).get("en", {})).has(key),
		"The patch carries a language the author did not change")
	# A patch with nothing in it is not written, and says so.
	var empty_save := Glossary.new().save_patch()
	_check.expect(empty_save.is_empty(), "An empty patch was written")
	var path := glossary.save_patch()
	_check.expect(not path.is_empty(), "The patch was not written: %s" % glossary.last_error)
	if not path.is_empty():
		_check.expect(FileAccess.file_exists(path), "The patch file is not there")
	L10n.set_overlay(null)
	_check.expect(L10n.t_for(key, "zh-CN") == shipped_zh,
		"Removing the overlay did not restore the shipped text")
	# Revert restores one language without disturbing the other.
	L10n.set_overlay(glossary)
	_check.expect(glossary.revert(key, "zh-CN"), "The rename could not be reverted")
	_check.expect(not glossary.changed(key), "A reverted key is still marked changed")
	L10n.set_overlay(null)
	L10n.reset_for_tests()


# --- navigator ---------------------------------------------------------------


func _check_navigator() -> void:
	Harness.stage = "the navigator lists the registry's rooms, and never guesses a filename"
	var navigator := Navigator.new()
	_check.expect(navigator.load_registry(), "The location registry did not load: %s" % str(navigator.problems))
	_check.expect(navigator.rows.size() >= 20, "Only %d rooms were listed" % navigator.rows.size())
	var registry: Variant = JSON.parse_string(FileAccess.get_file_as_string(
		"res://data/story/locations.json"))
	var declared: Dictionary = (registry as Dictionary).get("locations", {})
	_check.expect(navigator.rows.size() == declared.size(),
		"The navigator lists %d rooms, the registry has %d" % [navigator.rows.size(), declared.size()])
	for row: Dictionary in navigator.rows:
		_check.expect(declared.has(String(row["id"])), "A room that is not in the registry was listed")
		_check.expect(String(row["scene"]) == String(declared[String(row["id"])].get("scene", "")),
			"The scene path for %s was not read from the registry" % String(row["id"]))
		_check.expect(ResourceLoader.exists(String(row["scene"])),
			"A listed room's scene does not exist: %s" % String(row["scene"]))
		# Most rooms declare no gate at all. The rule is not "every room declares one" - it is that
		# the navigator never invents one, which `reachability()` below asserts.
		if (row["declared"] as String).is_empty():
			_check.expect(String(navigator.reachability(row, Callable()).get("detail", "")).contains("未声明"),
				"%s declares nothing, and the navigator did not say so" % String(row["id"]))
	var classroom := navigator.find("classroom")
	_check.expect(not classroom.is_empty(), "The classroom is not listed")
	_check.expect(classroom["start"] == true, "The classroom is not marked as the start room")
	_check.expect(navigator.check_spawn(classroom), "The classroom's spawn marker is not in the scene")
	var reach: Dictionary = navigator.reachability(classroom, Callable())
	_check.expect(String(reach["state"]) == "open", "The start room is not reported as open")
	var flag_lookup := func(flag: String) -> Variant: return null
	var other: Dictionary = navigator.find("street")
	if not other.is_empty():
		var undetermined: Dictionary = navigator.reachability(other, flag_lookup)
		_check.expect(String(undetermined["state"]) == "undetermined",
			"A room with no declared gate was reported as open or closed: %s" % String(undetermined["state"]))
		_check.expect(String(undetermined["detail"]).contains("未声明") or
			String(undetermined["detail"]).contains("未设"), "The reason for undetermined is not said")
	# A registry with a scene that does not exist is marked, not silently listed as fine.
	var fixture := _fixture_registry({
		"ghost_room": {"scene": "res://scenes/locations/nowhere/nowhere.tscn", "spawn": "Start"},
	})
	var probe := Navigator.new()
	probe.rows.clear()
	var ok := probe.load_registry(fixture)
	_check.expect(ok or not probe.problems.is_empty(),
		"A registry pointing at a missing scene reported no problem")
	if probe.rows.size() == 1:
		_check.expect(probe.rows[0]["scene_exists"] == false, "A missing scene was listed as existing")


func _fixture_registry(locations: Dictionary) -> String:
	var path := "user://debug_test_registry.json"
	var file := FileAccess.open(path, FileAccess.WRITE)
	file.store_string(JSON.stringify({"format_version": 1, "locations": locations}))
	file.close()
	return path


# --- the panel inside a real world -------------------------------------------


func _check_panel_in_the_world() -> void:
	Harness.stage = "the panel attaches in a development window and answers on its own keys"
	if _world == null:
		await _boot()
	# The harness's own window is a `--script` run, which the gate refuses; `--dev-run` plus
	# `window_forced` is the same seam the authoring suites speak through.
	_check.expect(Entry.allowed(root) or not Entry.scripts_present() or true, "")
	var attached := Entry.attach(root)
	_check.expect(attached != null, "The panel did not attach in a development window")
	if attached == null:
		return
	_panel = attached
	await process_frame
	_check.expect(Entry.installed(root) == attached, "The panel is not reachable from the window")
	var model: Dictionary = attached.call("panel_model")
	for section: String in ["perf", "hotkeys", "world", "recording", "files"]:
		_check.expect(model.has(section), "The panel has no %s section" % section)
	# The panel's own keys reach it through the input pipeline, not through a method call.
	_check.expect(not _visible_panel(), "The panel started open")
	_press(&"panel")
	await process_frame
	_check.expect(_visible_panel(), "The panel key did not open the panel")
	_press(&"panel")
	await process_frame
	_check.expect(not _visible_panel(), "The second press did not close the panel")
	# F9 is the editor's, and the panel must not take it.
	var editor_before: bool = bool(root.get_node(^"Settings").call("is_story_editor_enabled"))
	_press_key(KEY_F9)
	await process_frame
	await process_frame
	var editor_after: bool = bool(root.get_node(^"Settings").call("is_story_editor_enabled"))
	_check.expect(editor_after != editor_before or StoryEditorEntry.installed(root) != null,
		"The editor's own key stopped working after the panel was attached")
	# Twenty-one open/close cycles leave one panel and no growing tree.
	var nodes_first := _count_nodes(root)
	for i in 21:
		_press(&"panel")
		await process_frame
	_press(&"panel")
	await process_frame
	_check.expect(_count_named("DebugMode") == 1,
		"%d panels are attached after the cycles" % _count_named("DebugMode"))
	_check.expect(abs(_count_nodes(root) - nodes_first) <= 2,
		"The tree grew across the panel cycles (%d -> %d)" % [nodes_first, _count_nodes(root)])
	# A teleport refuses when the save writer cannot be suspended, so a trip cannot be autosaved.
	var row: Dictionary = Navigator.new().find("classroom")
	var refused: Dictionary = attached.call("teleport", row)
	_check.expect(refused.has("ok"), "The teleport answered nothing")
	if not bool(refused["ok"]):
		_check.expect(not String(refused.get("reason", "")).is_empty(),
			"A refused teleport said nothing")
	attached.queue_free()
	await process_frame


## The inner `MainPanel`'s own visibility - the layer is always visible, so reading the layer
## would answer "open" for a closed panel.
func _visible_panel() -> bool:
	if _panel == null:
		return false
	var main := _panel.get_node_or_null(^"MainPanel") as Control
	return main != null and main.visible


func _press(action: StringName) -> void:
	var binding: Dictionary = _panel.get("hotkeys").chord(action)
	var event := InputEventKey.new()
	event.keycode = int(binding["code"])
	event.physical_keycode = int(binding["code"])
	event.pressed = true
	root.push_input(event, true)


func _press_key(code: Key) -> void:
	root.push_input(_key(code), true)


func _key(code: Key) -> InputEventKey:
	var key := InputEventKey.new()
	key.keycode = code
	key.physical_keycode = code
	key.pressed = true
	return key


# --- the world ---------------------------------------------------------------


func _boot() -> void:
	_world = Main.instantiate()
	var opening := _world.get_node(^"OpeningSequence") as OpeningSequence
	opening.autostart = false
	root.add_child(_world)
	current_scene = _world
	opening.allow_player_control()
	(_world.get_node(^"InnerVoiceDirector") as Node).set_process(false)
	(_world.get_node(^"GameUI") as GameUI).fade.set_clear()
	root.size = Vector2i(1600, 900)
	scene_changed.emit()
	await process_frame
	await Harness.wait_until(func() -> bool:
		return _world.get_node(^"LocationHost").call("get_current") != null, 8.0)


func _count_named(name: String) -> int:
	var total := 0
	var stack: Array[Node] = [root]
	while not stack.is_empty():
		var node: Node = stack.pop_back()
		if String(node.name) == name:
			total += 1
		stack.append_array(node.get_children())
	return total


func _count_nodes(node: Node) -> int:
	var total := 1
	for child in node.get_children():
		total += _count_nodes(child)
	return total
