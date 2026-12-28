extends RefCounted
## Two checked slots. A torn write to the older slot cannot erase the last good draft.
## Not a save slot and not part of the normal game session/reset path.

const Patch := preload("res://scripts/story_editor/dialogue_patch.gd")
const DIRECTORY := "user://story_editor"

var _directory: String
var _sequence := 0
var _digest := ""
var problem := ""
var recovery_notice := ""
var last_error: Error = OK


func _init(directory: String = DIRECTORY) -> void:
	_directory = directory


func recover() -> Dictionary:
	_sequence = 0
	_digest = ""
	problem = ""
	recovery_notice = ""
	last_error = OK
	var latest: Dictionary = {}
	var unreadable := 0
	for index in 2:
		var path := _slot(index)
		if not FileAccess.file_exists(path):
			continue
		var wrapper := Patch.read_json(path)
		var generation: Variant = wrapper.get("generation")
		var body: Variant = wrapper.get("body")
		if not (generation is float or generation is int) or not is_finite(float(generation)) \
				or generation != int(generation) or generation <= 0 or generation > 2_000_000_000 \
				or not body is String or body.sha256_text() != wrapper.get("sha256"):
			unreadable += 1
			continue
		var value: Variant = JSON.parse_string(body)
		if not value is Dictionary or not value.get("draft") is Dictionary:
			unreadable += 1
			continue
		if generation > _sequence:
			_sequence = int(generation)
			_digest = wrapper["sha256"]
			latest = value
	if unreadable > 0:
		if latest.is_empty():
			problem = "未找到可校验的草稿。已保留原文件。"
		else:
			recovery_notice = "一份草稿损坏，已恢复可读取的版本。"
	return latest


## Where this journal is in its own two-slot history. A workspace handed to the next
## install of the editor continues from here instead of replaying a generation, which is
## what a fresh journal with the same files would otherwise do (#395).
func sequence() -> int:
	return _sequence


func digest() -> String:
	return _digest


func directory() -> String:
	return _directory


func slot_paths() -> Array[String]:
	var out: Array[String] = []
	for index in 2:
		var path := _slot(index)
		if FileAccess.file_exists(path):
			out.append(path)
	return out


## Continues from another workspace's history. The next `save()` writes generation
## `sequence + 1` unless the body is byte-identical to `digest`, exactly as if this
## journal had written those slots itself.
func restore(known_digest: String, known_sequence: int) -> void:
	_digest = known_digest
	_sequence = maxi(known_sequence, 0)
	problem = ""
	last_error = OK
	recovery_notice = ""


## Clears a corrupt-journal lock only after the caller has backed up the original slots.
func reset_after_backup() -> void:
	problem = ""
	recovery_notice = ""
	last_error = OK
	_digest = ""


func save(payload: Dictionary) -> bool:
	if not problem.is_empty():
		last_error = ERR_FILE_CORRUPT
		return false
	last_error = OK
	var body := JSON.stringify(payload, "", true, true)
	var digest := body.sha256_text()
	if _digest == digest:
		return true
	var next := _sequence + 1
	var wrapped := JSON.stringify({"generation": next, "body": body, "sha256": digest})
	last_error = write_checked(_slot(next % 2), wrapped)
	if last_error != OK:
		return false
	_sequence = next
	_digest = digest
	return true


func _slot(index: int) -> String:
	return _directory.path_join("draft-%d.json" % index)


## Used for the journal and exported files. Temp and destination are on the same volume.
static func write_checked(path: String, content: String) -> Error:
	var bytes := content.to_utf8_buffer()
	if bytes.size() > Patch.MAX_BYTES:
		return ERR_INVALID_PARAMETER
	var absolute := ProjectSettings.globalize_path(path)
	var result := DirAccess.make_dir_recursive_absolute(absolute.get_base_dir())
	if result != OK:
		return result
	var temporary := absolute + "." + Patch.new_id() + ".writing"
	var file := FileAccess.open(temporary, FileAccess.WRITE)
	if file == null:
		return FileAccess.get_open_error()
	var wrote := file.store_buffer(bytes)
	file.flush()
	var write_error := file.get_error()
	file.close()
	if not wrote or write_error != OK or FileAccess.get_file_as_bytes(temporary) != bytes:
		DirAccess.remove_absolute(temporary)
		return ERR_FILE_CANT_WRITE
	result = DirAccess.rename_absolute(temporary, absolute)
	if result != OK:
		DirAccess.remove_absolute(temporary)
	return result
