class_name DebugEvidence
extends RefCounted
## Unified evidence manager for the Developer Debug Mode.
##
## Keeps screenshots, recordings, logs and developer issue descriptions in one
## place under `user://debug/evidence/`. Each evidence item is a structured JSON
## record next to its artefact, so a captured problem stays traceable instead of
## becoming an orphaned PNG.
##
## Nothing here writes `user://save.json`.

const DIR := "user://debug/evidence/"
const INDEX := "index.json"

var _index: Array[Dictionary] = []
var _dirty := false

func _init() -> void:
	DirAccess.make_dir(DIR)
	_load_index()

## Add an evidence item reported by any module.
##
## `kind` is one of "screenshot", "recording", "issue". `path` is the artefact
## file path. `meta` is a free-form dictionary (scene, room, FPS, timestamp,
## developer description, …).
func add(kind: String, path: String, meta: Dictionary = {}) -> void:
	var item := {
		"id": _new_id(),
		"kind": kind,
		"path": path,
		"time": Time.get_datetime_string_from_system(),
		"meta": meta,
	}
	_index.append(item)
	_dirty = True
	_write_index()
	if kind == "issue" and meta.has("description"):
		print("DebugEvidence: issue recorded - %s" % String(meta.get("description")))
	else:
		print("DebugEvidence: %s at %s" % [kind, path])

## Record a developer issue with an optional attached screenshot/recording path.
##
## `description` is the developer's free-form problem description. The record
## captures the current scene, room, FPS and timestamp automatically.
func report_issue(description: String, artefact: String = "") -> void:
	var meta := {"description": description}
	if not artefact.is_empty():
		meta["artefact"] = artefact
	add("issue", artefact, meta)

## All evidence items, newest first.
func list() -> Array[Dictionary]:
	var copy := _index.duplicate(true)
	copy.sort_custom(func(a, b):
		return String(a.get("time", "")) > String(b.get("time", ""))
	)
	return copy

## Clear the in-memory index and on-disk index. Irreversible.
func clear() -> void:
	_index = []
	_dirty = True
	_write_index()

func _load_index() -> void:
	var file := FileAccess.open(DIR + INDEX, FileAccess.READ)
	if file == null:
		return
	var json := JSON.new()
	var result := json.parse(file.get_as_text())
	file.close()
	if result == OK and json.data is Array:
		_index = json.data

func _write_index() -> void:
	if not _dirty:
		return
	_dirty = False
	var file := FileAccess.open(DIR + INDEX, FileAccess.WRITE)
	if file == null:
		push_warning("DebugEvidence: could not write index")
		return
	file.store_string(JSON.stringify(_index, "", true, true))
	file.close()

func _new_id() -> String:
	var now := Time.get_ticks_msec()
	return "ev_%d" % now
