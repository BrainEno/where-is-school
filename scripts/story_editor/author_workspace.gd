extends RefCounted
## Where a developer tool may write, and the only way it writes there.
##
## The live story editor writes into `user://story_editor/` (the journal and the bridge
## exchange). The developer tools that came after it - screenshots, recordings, evidence
## reports, glossary drafts - must not put a single byte anywhere else, and none of them may
## write into a shipped content file or a player's save. This class is that boundary:
##
## * **One directory per kind of artefact**, under `user://dev/`. A screenshot, a recording
##   and an evidence report never share a name, and a failed run never leaves a half file
##   where the next one expects a whole one.
## * **A unique name or nothing.** Every writer asks for a name that does not exist yet
##   (`unique_name`) and writes through `write_atomic`, which stages the bytes beside the
##   target and renames only after they are all on disk. A same-second screenshot, a second
##   recording, a repeated report therefore can never overwrite the previous one - the tool
##   says where the file went, and the file is the one it says.
## * **A plain refusal when the machine says no.** The result is the engine's own error code,
##   so the caller can name the step that failed (no directory, read-only disk, full disk)
##   instead of claiming a capture it did not make.
## * **No access to the player's profile.** `res://` and `user://save*` are refused here,
##   not by convention in each tool. The glossary's draft is the one exception and it is
##   still a draft under `user://dev/`, never the shipped table.
##
## Nothing in here touches the scene tree, a story flag, a save, or shipped content, so it
## is safe to test against a temporary `user://` fixture with no engine window.

## Everything the developer tools own. One root, so "the debug data" is one folder to look
## at, copy or delete.
const ROOT := "user://dev"
const SCREENSHOT_DIR := ROOT + "/screenshots"
const RECORDING_DIR := ROOT + "/recordings"
const EVIDENCE_DIR := ROOT + "/evidence"
const GLOSSARY_DIR := ROOT + "/glossary"
## The only managed file names older screenshots may be cleaned of. A cleanup never
## reaches outside this prefix, so a person's own file dropped into the folder stays.
const SCREENSHOT_PREFIX := "shot-"
const RECORDING_PREFIX := "take-"
const EVIDENCE_SUFFIX := ".json"
const GLOSSARY_DRAFT := "glossary-draft.json"
## A staged write is named this way and is renamed in the same directory only after it is
## complete. The suffix is checked before removing a stale leftover, never used as a target.
const STAGING_SUFFIX := ".writing"


## The absolute path of a managed directory, creating it when it is missing. Returns
## `{ok, path, error}` - `path` is absolute so a report can name exactly where the file went,
## and `error` is the engine's code so the caller can say why nothing was written.
static func ensure(kind: String) -> Dictionary:
	var relative := _directory(kind)
	var error := DirAccess.make_dir_recursive_absolute(relative)
	if error != OK and not DirAccess.dir_exists_absolute(relative):
		return {"ok": false, "path": "", "error": error}
	return {"ok": true, "path": ProjectSettings.globalize_path(relative), "error": OK}


## A path under `kind`'s directory that no file holds yet. `stem` is read as a name, not a
## pattern: separators and the staging suffix are stripped, so a caller cannot aim the write
## at another directory or at a file that cleanup treats specially. `extension` likewise
## (one leading dot, letters and digits). `counter` is appended only when the plain name is
## taken, which is what makes two captures inside one second two files.
static func unique_name(kind: String, stem: String, extension: String) -> String:
	var safe_stem := _safe(stem, "capture")
	var safe_extension := _extension(extension)
	var directory := _directory(kind)
	var candidate := "%s/%s%s" % [directory, safe_stem, safe_extension]
	var index := 1
	while FileAccess.file_exists(candidate) or DirAccess.dir_exists_absolute(candidate):
		index += 1
		candidate = "%s/%s-%02d%s" % [directory, safe_stem, index, safe_extension]
	return candidate


## Writes `bytes` to `path` - which must be under the developer root this class owns - and
## returns the engine's result. The bytes go to a staged sibling first and are renamed over
## nothing: a target that already exists is refused rather than replaced, so a second capture
## can never silently destroy the first. The file is read back before the rename, because a
## full disk reports its failure on write only sometimes and a truncated PNG that looks like
## a file is worse than a failed capture.
static func write_atomic(path: String, bytes: PackedByteArray) -> int:
	if not is_managed(path):
		return ERR_UNAUTHORIZED
	if bytes.is_empty():
		return ERR_INVALID_DATA
	if FileAccess.file_exists(path) or DirAccess.dir_exists_absolute(path):
		return ERR_ALREADY_EXISTS
	var error := DirAccess.make_dir_recursive_absolute(path.get_base_dir())
	if error != OK and not DirAccess.dir_exists_absolute(path.get_base_dir()):
		return error
	var staged := path + "." + _safe(stem_of(path), "write") + STAGING_SUFFIX
	if DirAccess.remove_absolute(staged) != OK and FileAccess.file_exists(staged):
		return ERR_CANT_CREATE
	var file := FileAccess.open(staged, FileAccess.WRITE)
	if file == null:
		return FileAccess.get_open_error()
	file.store_buffer(bytes)
	file.flush()
	var written := file.get_length()
	file.close()
	if written != bytes.size():
		DirAccess.remove_absolute(staged)
		return ERR_FILE_CANT_WRITE
	var verify := FileAccess.open(staged, FileAccess.READ)
	if verify == null or verify.get_length() != bytes.size():
		if verify != null:
			verify.close()
		DirAccess.remove_absolute(staged)
		return ERR_FILE_CORRUPT
	verify.close()
	error = DirAccess.rename_absolute(staged, path)
	if error != OK:
		DirAccess.remove_absolute(staged)
	return error


## Writes UTF-8 text through the same staged path. The text is checked as UTF-8 first: a
## string that cannot be encoded would otherwise be written as something else and the
## glossary draft would come back changed.
static func write_text(path: String, text: String) -> int:
	var bytes := text.to_utf8_buffer()
	if bytes.get_string_from_utf8() != text:
		return ERR_INVALID_DATA
	return write_atomic(path, bytes)


## Reads a managed JSON file into a dictionary. `{ok, data, error}`: an empty file, invalid
## JSON and an unwritable type are all refusals with the reason, never an empty success.
static func read_json(path: String) -> Dictionary:
	if not is_managed(path):
		return {"ok": false, "data": {}, "error": ERR_UNAUTHORIZED}
	if not FileAccess.file_exists(path):
		return {"ok": false, "data": {}, "error": ERR_FILE_NOT_FOUND}
	var file := FileAccess.open(path, FileAccess.READ)
	if file == null:
		return {"ok": false, "data": {}, "error": FileAccess.get_open_error()}
	var text := file.get_as_text()
	file.close()
	var parsed: Variant = JSON.parse_string(text)
	if not parsed is Dictionary:
		return {"ok": false, "data": {}, "error": ERR_FILE_CORRUPT}
	return {"ok": true, "data": parsed, "error": OK}


## Removes the developer directory's own files of one kind older than `keep`. Only files
## named with that kind's prefix are considered, so a person's file in the folder is never
## deleted; the newest `keep` are always left, so cleanup cannot make the last capture
## disappear. Returns the number removed.
static func prune(kind: String, keep: int) -> int:
	var directory := _directory(kind)
	var prefix := _prefix(kind)
	if prefix.is_empty():
		return 0
	var dir := DirAccess.open(directory)
	if dir == null:
		return 0
	var names := PackedStringArray()
	for name: String in dir.get_files():
		if name.begins_with(prefix) and not name.ends_with(STAGING_SUFFIX):
			names.append(name)
	names.sort()
	var removed := 0
	for index in maxi(names.size() - maxi(keep, 0), 0):
		if DirAccess.remove_absolute(directory.path_join(names[index])) == OK:
			removed += 1
	return removed


## Whether `path` is inside the developer root. Absolute, relative and `res://` paths all
## answer no. This is the one gate every writer goes through.
static func is_managed(path: String) -> bool:
	if path.is_empty() or path.contains("..") or path.contains("\\"):
		return false
	if not project_path(path).begins_with(ROOT + "/"):
		return false
	return not path.contains("://" + STAGING_SUFFIX) and not path.ends_with(STAGING_SUFFIX)


## `path` in the project's `user://` form, whatever form the caller had it in. A
## `user://`-relative path, a relative one and an absolute one that happens to be the user
## data directory all answer the same string, which is what makes `is_managed` reliable.
static func project_path(path: String) -> String:
	var value := path.replace("\\", "/")
	if value.begins_with("user://"):
		return value
	if value.begins_with("res://") or value.is_absolute_path():
		var user := ProjectSettings.globalize_path("user://").simplify_path()
		# Both arms are Strings; declared rather than inferred because this file is a preload of
		# scripts whose own compilation depends on it, and an explicit type cannot be the thing
		# that fails there.
		var simplified: String = value if value.begins_with("res://") else value.simplify_path()
		if simplified.begins_with(user + "/"):
			return "user://" + simplified.trim_prefix(user + "/")
		return value
	return "user://" + value.trim_prefix("./")


## A timestamp a filename can carry: sortable, second-accurate, the same clock a report
## prints. The filesystem forbids `:` on Windows, so the separators are dashes.
static func timestamp(unix_seconds: int = -1) -> String:
	var stamp := int(Time.get_unix_time_from_system()) if unix_seconds < 0 else unix_seconds
	var zone := Time.get_time_zone_from_system()
	var moment := Time.get_datetime_dict_from_unix_time(stamp + int(zone.get("bias", 0)) * 60)
	return "%04d%02d%02d-%02d%02d%02d" % [
		int(moment["year"]), int(moment["month"]), int(moment["day"]),
		int(moment["hour"]), int(moment["minute"]), int(moment["second"]),
	]


## The time a report prints, in the same local zone `timestamp` used, with seconds.
static func iso_time(unix_seconds: int = -1) -> String:
	var stamp := int(Time.get_unix_time_from_system()) if unix_seconds < 0 else unix_seconds
	var zone := Time.get_time_zone_from_system()
	var moment := Time.get_datetime_dict_from_unix_time(stamp + int(zone.get("bias", 0)) * 60)
	return "%04d-%02d-%02dT%02d:%02d:%02d" % [
		int(moment["year"]), int(moment["month"]), int(moment["day"]),
		int(moment["hour"]), int(moment["minute"]), int(moment["second"]),
	]


static func stem_of(path: String) -> String:
	var name := path.replace("\\", "/").get_file()
	var dot := name.rfind(".")
	return name if dot <= 0 else name.left(dot)


static func _directory(kind: String) -> String:
	match kind:
		"screenshots":
			return SCREENSHOT_DIR
		"recordings":
			return RECORDING_DIR
		"evidence":
			return EVIDENCE_DIR
		"glossary":
			return GLOSSARY_DIR
	return ROOT


static func _prefix(kind: String) -> String:
	match kind:
		"screenshots":
			return SCREENSHOT_PREFIX
		"recordings":
			return RECORDING_PREFIX
	return ""


static func _safe(value: String, fallback: String) -> String:
	var letters := ""
	for index in value.length():
		# Declared: indexing a String yields a String, but the inference form of this
		# expression is rejected by the compiler's "inferred from a Variant" rule.
		var character: String = value[index]
		if character in "-_. " or character.is_valid_identifier() or _is_ascii_alnum(character):
			letters += "-" if character == " " else character
	if letters.strip_edges().is_empty():
		letters = fallback
	return letters.strip_edges().left(64)


static func _extension(value: String) -> String:
	var extension := "." + value.trim_prefix(".")
	extension = extension.replace("/", "").replace("\\", "").replace("..", ".")
	return extension if extension.length() <= 12 else ".bin"


static func _is_ascii_alnum(character: String) -> bool:
	var code := character.unicode_at(0)
	return (code >= 48 and code <= 57) or (code >= 65 and code <= 90) or (code >= 97 and code <= 122)
