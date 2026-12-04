extends RefCounted
## One issue report from inside the running game: the picture, the moment, where the player was,
## what was under the crosshair, what the story was doing, and what the author has to say about it
## (#395 developer mode: "mark an issue, and everything about it is in one record").
##
## Where it goes: `user://debug_evidence/`. Deliberately **not** `user://saves/`, and not the story
## editor's own `user://story_editor/` either - a report is about the game and must survive the
## draft being thrown away, while a player's save must never contain one. Nothing here reads or
## writes a save file, and nothing here is reachable from a released build (the whole folder is
## excluded from every export preset, and `entry.gd` refuses in a player's run).
##
## Each report is a **folder per record** rather than one JSON with pictures in it: a person
## triaging bugs can drag one folder out, the PNG keeps its own timestamp, and a half-written record
## is a folder nobody links to rather than a broken JSON file. A `latest.json` pointer names the most
## recent report so a tool can find it without listing directories.
##
## The record's fields are all read from the live objects at the moment of the press. A field that
## could not be read is written as `null` with a reason in `missing`, never as `""` and never as a
## plausible substitute - the point of the document is to be trusted later.

const DIRECTORY := "user://debug_evidence"
const LATEST := "latest.json"
const FORMAT_VERSION := 1
## A report with no note is still worth keeping; a report with no picture is a bug in the caller,
## and `record()` refuses rather than writing a folder that claims a screenshot it does not have.
const NOTE_LIMIT := 2000

## Last refusal reason, "" after a success. Read by the panel and the headless test.
var last_error := ""
var last_path := ""
var written := 0


## Writes one report and returns its folder path, or `""` with `last_error` set.
##
## `facts` is what the caller could see: `{scene, chapter, room, spawn, location_id, fps,
## frame_ms, story_node, conversation, choice_count, interactable, interactable_kind, prompt,
## prompt_key, glossary_key, locale, playtime_s, position, recording, hotkey, note}`. Keys the
## caller does not have are simply absent - they end up in `missing`, so a field the tool stopped
## being able to read shows up as a gap in the evidence instead of silently going blank.
func record(png: PackedByteArray, facts: Dictionary, note: String) -> String:
	last_error = ""
	last_path = ""
	if png.is_empty():
		last_error = "截图数据为空，没有写证据。"
		return ""
	var directory := _new_directory()
	if directory.is_empty():
		return ""
	var stamp := int(Time.get_unix_time_from_system())
	var screenshot_name := "frame_%d.png" % stamp
	var file := FileAccess.open(directory.path_join(screenshot_name), FileAccess.WRITE)
	if file == null:
		last_error = "无法写入截图：%s（%s）" % [
			directory.path_join(screenshot_name), error_string(FileAccess.get_open_error())
		]
		return ""
	file.store_buffer(png)
	file.close()
	var gathered := _collected(facts)
	var report := {
		"format_version": FORMAT_VERSION,
		"kind": "debug_evidence",
		"created_unix": stamp,
		"created_iso": Time.get_datetime_string_from_unix_time(stamp, true),
		"viewport": gathered["values"].get("viewport", {}),
		"note": note.strip_edges().left(NOTE_LIMIT),
		"screenshot": screenshot_name,
		"screenshot_bytes": png.size(),
		"facts": gathered["values"],
		"missing": gathered["missing"],
		"engine": {
			"version": Engine.get_version_info().get("string", ""),
			"debug_build": OS.is_debug_build(),
			"platform": OS.get_name(),
		},
	}
	var report_path := directory.path_join("report.json")
	if not _write_json(report_path, report):
		return ""
	# The pointer is best-effort: a report that was written correctly must not be reported as a
	# failure because a convenience file could not be updated.
	_write_json(DIRECTORY.path_join(LATEST), {"folder": directory.get_file(), "created_unix": stamp})
	written += 1
	last_path = directory
	return directory


## Creates `user://debug_evidence/<stamp>_<counter>/`. Two reports in the same second are two
## folders rather than one overwritten picture, which is exactly what a person pressing the key
## twice to catch a flicker needs.
func _new_directory() -> String:
	if DirAccess.make_dir_recursive_absolute(DIRECTORY) != OK \
			and not DirAccess.dir_exists_absolute(DIRECTORY):
		last_error = "无法创建目录：%s（%s）" % [
			DIRECTORY, error_string(FileAccess.get_open_error())
		]
		return ""
	var stamp := int(Time.get_unix_time_from_system())
	var candidate := ""
	for suffix in 100:
		candidate = "%s/%d_%02d" % [DIRECTORY, stamp, suffix]
		if not DirAccess.dir_exists_absolute(candidate):
			break
		candidate = ""
	if candidate.is_empty() or DirAccess.make_dir_recursive_absolute(candidate) != OK:
		last_error = "无法创建证据目录：%s" % candidate
		return ""
	return candidate


func _write_json(path: String, value: Dictionary) -> bool:
	var file := FileAccess.open(path, FileAccess.WRITE)
	if file == null:
		last_error = "无法写入 %s（%s）" % [path, error_string(FileAccess.get_open_error())]
		return false
	file.store_string(JSON.stringify(value, "\t", false))
	file.close()
	return true


## Splits what the caller saw into the values the record keeps and the list of what is missing.
## `null` and a missing key are the same answer - this run could not read it - and `missing` is
## what lets a reader tell "the note was empty" from "the tool could not see the story".
func _collected(facts: Dictionary) -> Dictionary:
	var values := {}
	var missing: Array[String] = []
	for key: String in [
		"scene", "chapter", "room", "spawn", "location_id", "fps", "frame_ms", "story_node",
		"conversation", "choice_count", "interactable", "interactable_kind", "prompt",
		"prompt_key", "glossary_key", "locale", "playtime_s", "position", "recording", "hotkey",
		"viewport",
	]:
		var value: Variant = facts.get(key)
		if value == null:
			missing.append(key)
			continue
		values[key] = value
	return {"values": values, "missing": missing}


## Every report on disk, newest first, as `[{folder, created_unix, note, missing}]` - what a
## triage tool lists. Unreadable folders are skipped, not fatal.
func list_reports() -> Array[Dictionary]:
	var reports: Array[Dictionary] = []
	var directory := DirAccess.open(DIRECTORY)
	if directory == null:
		return reports
	for name: String in directory.get_directories():
		var path := DIRECTORY.path_join(name).path_join("report.json")
		if not FileAccess.file_exists(path):
			continue
		var file := FileAccess.open(path, FileAccess.READ)
		if file == null:
			continue
		var parsed: Variant = JSON.parse_string(file.get_as_text())
		file.close()
		if not parsed is Dictionary:
			continue
		reports.append({
			"folder": DIRECTORY.path_join(name),
			"created_unix": int((parsed as Dictionary).get("created_unix", 0)),
			"note": String((parsed as Dictionary).get("note", "")),
			"missing": (parsed as Dictionary).get("missing", []),
		})
	reports.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		return int(a["created_unix"]) > int(b["created_unix"]))
	return reports
