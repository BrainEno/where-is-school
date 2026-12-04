extends RefCounted
## A problem report a developer can hand to somebody else: one folder, one picture, one JSON
## file, one description.
##
## A screenshot alone does not say what was wrong with it, and a JSON file alone is unreadable
## in a chat. So a **mark** writes both, next to each other, in a folder named after the mark:
##
##     user://dev/evidence/issue-20261204-140322/
##         shot-20261204-140322.png      the frame that was on screen
##         report.json                   everything below
##
## `report.json` is deliberately boring and stable: its shape is `SCHEMA` below and a test
## asserts the fields, so a script that collects reports later does not have to guess. It
## carries the screenshot's size and path, the wall clock, the location/chapter/room and story
## node, the player position and camera, the frame-rate snapshot and the frame watchdog's
## stalls, the interactables the room offered, the flags at the time, and the developer's own
## note. Nothing from the player's save is copied into it, and it is never written inside
## `user://save*` or `res://`.
##
## **Why not pause the game to write it.** Marking a problem during a flicker means the thing
## being reported is still moving. The snapshot is taken first, in the same frame as the key,
## and the write happens after; the world is never paused for a report, so the frame after a
## mark is the frame it would have been anyway. A report that paused the game would be a
## report that changed the evidence.
##
## **A repeated mark.** The folder name carries the second, and `Workspace.unique_name` adds a
## counter rather than overwriting, so two marks in one second are two folders with two
## pictures - never one folder whose first report silently disappeared.

const Workspace := preload("res://scripts/story_editor/author_workspace.gd")
const Capture := preload("res://scripts/debug/debug_capture.gd")

## The report's version and the fields `report.json` always has. A reader can rely on these
## existing; new fields may be added, the version says when the shape changed.
const SCHEMA_VERSION := 1
const REQUIRED_FIELDS: Array[String] = [
	"schema", "version", "at_iso", "at_unix", "note", "screenshot", "world", "performance",
	"watchdog", "debug_mode", "engine",
]


## Builds the report dictionary for one mark. `capture` is `DebugCapture`'s record,
## `performance` and `watchdog` are the panel's and the frame watchdog's summaries, and
## `world` is `DebugWorldSnapshot.capture()`'s result. Nothing is written here, so the caller
## can test the shape before anything reaches a disk.
static func build(
	note: String,
	world: Dictionary,
	capture: Dictionary,
	performance: Dictionary,
	watchdog: Dictionary,
	context: Dictionary = {}
) -> Dictionary:
	return {
		"schema": "where-is-school/debug-evidence",
		"version": SCHEMA_VERSION,
		"at_iso": String(world.get("at_iso", "")),
		"at_unix": int(world.get("at_unix", 0)),
		"note": note,
		"screenshot": Capture.describe(capture),
		"world": world,
		"performance": performance,
		"watchdog": watchdog,
		"debug_mode": context.duplicate(true),
		"engine": {
			"godot": String(Engine.get_version_info().get("string", "")),
			"build": "debug" if OS.is_debug_build() else "release",
			"platform": OS.get_name(),
			"renderer": RenderingServer.get_video_adapter_name(),
			"window": [
				DisplayServer.window_get_size().x, DisplayServer.window_get_size().y,
			],
			"locale": L10n.current,
		},
	}


## Writes one mark. Returns `{ok, folder, report, shot, error, note}`: `folder` is absolute so
## a person can be told where to look, `report` and `shot` are the two files inside it.
## A failure at any step removes nothing already written and says which step failed - a
## screenshot that saved but whose report did not is reported as exactly that, never as
## "mark failed" with the picture left unmentioned.
static func write(report: Dictionary) -> Dictionary:
	var folder := _folder()
	if not bool(folder.get("ok", false)):
		return {"ok": false, "folder": "", "error": int(folder.get("error", FAILED)),
			"note": "问题记录目录建不出来（错误 %d）。" % int(folder.get("error", FAILED))}
	var text := JSON.stringify(report, "\t", false, true) + "\n"
	var path := String(folder["path"]).path_join("report" + Workspace.EVIDENCE_SUFFIX)
	var error := Workspace.write_text(path, text)
	if error != OK:
		return {"ok": false, "folder": String(folder["path"]), "error": error,
			"note": "问题记录写不进磁盘（错误 %d）。截图仍在原目录。" % error}
	return {
		"ok": true,
		"folder": String(folder["path"]),
		"report": path,
		"shot": String(report.get("screenshot", {}).get("path", "")),
		"error": OK,
		"note": "",
	}


## A folder for one mark, named for the moment it was taken. `root` may be given by a test so
## the real `user://dev/evidence` is never touched by an automated run.
static func _folder(root: String = "") -> Dictionary:
	var base: String = Workspace.EVIDENCE_DIR if root.is_empty() else root
	var directory := Workspace.ensure("evidence")
	if not root.is_empty():
		directory = {"ok": true, "path": root, "error": OK}
	if not bool(directory.get("ok", false)):
		return directory
	var stem := "issue-" + Workspace.timestamp()
	var candidate := String(directory["path"]).path_join(stem)
	var index := 1
	while DirAccess.dir_exists_absolute(candidate):
		index += 1
		candidate = String(directory["path"]).path_join("%s-%02d" % [stem, index])
	var error := DirAccess.make_dir_recursive_absolute(candidate)
	if error != OK and not DirAccess.dir_exists_absolute(candidate):
		return {"ok": false, "path": "", "error": error}
	return {"ok": true, "path": candidate, "error": OK}


## The screenshot a mark writes lives inside the mark's own folder rather than in the general
## screenshot list. This is the path a capture should be aimed at; `DebugCapture.capture()`
## takes one from `Workspace.unique_name("screenshots", ...)`, so a mark passes this in.
static func screenshot_path(folder: String) -> String:
	return folder.path_join("%s%s.png" % [Workspace.SCREENSHOT_PREFIX, Workspace.timestamp()])


## Whether a parsed report is one of ours and has the fields a reader relies on. `{}` when it
## is, otherwise what is wrong - used by the tests and by anything that lists old reports.
static func validate(report: Dictionary) -> String:
	if String(report.get("schema", "")) != "where-is-school/debug-evidence":
		return "not a debug evidence report"
	for field: String in REQUIRED_FIELDS:
		if not report.has(field):
			return "missing field: %s" % field
	if int(report.get("version", 0)) < 1:
		return "missing version"
	if not report.get("world") is Dictionary or not report.get("screenshot") is Dictionary:
		return "world/screenshot must be objects"
	return ""


## Every report already written, newest first, for the panel's list. Read-only: it opens only
## folders this tool made and skips anything that is not a `report.json` with our schema.
static func list(root: String = "") -> Array[Dictionary]:
	var base: String = Workspace.EVIDENCE_DIR if root.is_empty() else root
	var dir := DirAccess.open(base)
	var out: Array[Dictionary] = []
	if dir == null:
		return out
	var names := PackedStringArray()
	for name: String in dir.get_directories():
		names.append(name)
	names.sort()
	names.reverse()
	for name: String in names:
		var path := base.path_join(name).path_join("report" + Workspace.EVIDENCE_SUFFIX)
		var read := Workspace.read_json(path)
		if not bool(read.get("ok", false)):
			continue
		var report: Dictionary = read["data"]
		if not validate(report).is_empty():
			continue
		out.append({
			"folder": name,
			"note": String(report.get("note", "")),
			"at_iso": String(report.get("at_iso", "")),
			"place": String(report.get("world", {}).get("location_id", "")),
			"shot": String(report.get("screenshot", {}).get("path", "")),
		})
	return out
