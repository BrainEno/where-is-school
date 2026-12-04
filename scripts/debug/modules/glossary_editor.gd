class_name GlossaryEditor
extends RefCounted
## Glossary Editor for the Developer Debug Mode.
##
## Views and edits internal names (glossary keys) for world objects: locations,
## interactables, dialogue nodes. The editable data source is a runtime override
## written to `user://debug/glossary_overrides.json`; the shipped `res://` data is
## never modified, and the player's save (`user://save.json`) is never touched.
##
## Each term carries: glossary key, node name, object id, current display name
## (resolved from locale or override), and the locale key it resolves from.

const SOURCE := "res://data/debug/glossary.json"
const OVERRIDES := "user://debug/glossary_overrides.json"

var evidence_bus: Object = null
var _terms: Dictionary = {}        # key -> {name: {locale: text}}
var _overrides: Dictionary = {}    # key -> {locale: text} (runtime edits)
var _dirty := false

## Discovered world terms (key -> {node_name, object_id, locale_key, scope}).
var _world_terms: Dictionary = {}

func _init() -> void:
	_load_source()
	_load_overrides()

func set_evidence_bus(bus: Object) -> void:
	evidence_bus = bus

## All glossary keys known (source + overrides + discovered world terms).
func keys() -> Array:
	var result := []
	for k in _terms.keys():
		result.append(k)
	for k in _world_terms.keys():
		if not result.has(k):
			result.append(k)
	result.sort()
	return result

## The display name for a key in the given locale, honouring runtime overrides.
func name(key: String, locale: String = "zh-CN") -> String:
	if _overrides.has(key) and _overrides[key].has(locale):
		return _overrides[key][locale]
	if _terms.has(key) and _terms[key].has(locale):
		return _terms[key][locale]
	return key

## The locale key a term resolves from (for display in the inspector).
func locale_key(key: String) -> String:
	if _world_terms.has(key):
		return _world_terms[key].get("locale_key", "")
	return ""

## The scope of a term ("location", "interactable", "dialogue").
func scope(key: String) -> String:
	if _world_terms.has(key):
		return _world_terms[key].get("scope", "unknown")
	return "authored"

## Set the display name for a key in a locale (runtime edit, not yet saved).
func set_name(key: String, locale: String, text: String) -> void:
	if text.is_empty():
		# Clearing an override restores the authored value.
		if _overrides.has(key) and _overrides[key].has(locale):
			_overrides[key].erase(locale)
			if _overrides[key].is_empty():
				_overrides.erase(key)
		_dirty = True
		return
	if not _overrides.has(key):
		_overrides[key] = {}
	_overrides[key][locale] = text
	_dirty = True

## Persist overrides to `user://debug/glossary_overrides.json`. Returns true on
## success, false with `push_warning` on failure.
func save() -> bool:
	var data := {"format_version": 1, "overrides": _overrides}
	var file := FileAccess.open(OVERRIDES, FileAccess.WRITE)
	if file == null:
		push_warning("GlossaryEditor: could not write %s" % OVERRIDES)
		return false
	file.store_string(JSON.stringify(data, "", true, true))
	file.close()
	_dirty = False
	print("GlossaryEditor: saved overrides to %s" % OVERRIDES)
	return true

## Restore all overrides to the authored values.
func restore() -> void:
	_overrides = {}
	_load_overrides()
	_dirty = False

func has_unsaved() -> bool:
	return _dirty

## Discover glossary terms from the current running world (locations +
## interactables), so the inspector shows what is actually on screen.
func discover_world_terms() -> void:
	_world_terms = {}
	var world := get_tree().current_scene
	if world == null:
		return
	var root := world.get_node_or_null(^"LocationRoot")
	if root != null:
		var loc_id := String(root.location_id)
		if not loc_id.is_empty():
			_world_terms[loc_id] = {
				"node_name": root.name,
				"object_id": loc_id,
				"locale_key": "place.%s" % loc_id,
				"scope": "location",
			}
		for it in root.get_interactables():
			if it == null:
				continue
			var id := String(it.interact_id)
			if id.is_empty():
				id = it.name
			_world_terms[id] = {
				"node_name": it.name,
				"object_id": String(it.interact_id),
				"locale_key": _locale_key_for(it),
				"scope": "interactable",
			}

func _locale_key_for(it: Interactable) -> String:
	if not String(it.inspection_id).is_empty():
		return "inspection.%s" % String(it.inspection_id)
	if not String(it.conversation_route).is_empty():
		return "route.%s" % String(it.conversation_route)
	return "prompt.%s" % String(it.interact_id)

func _load_source() -> void:
	var file := FileAccess.open(SOURCE, FileAccess.READ)
	if file == null:
		push_warning("GlossaryEditor: source %s not found" % SOURCE)
		return
	var json := JSON.new()
	var result := json.parse(file.get_as_text())
	file.close()
	if result != OK or not json.data is Dictionary:
		push_warning("GlossaryEditor: malformed glossary source")
		return
	var data := json.data
	var terms := data.get("terms", {})
	if terms is Dictionary:
		_terms = terms

func _load_overrides() -> void:
	var file := FileAccess.open(OVERRIDES, FileAccess.READ)
	if file == null:
		return
	var json := JSON.new()
	var result := json.parse(file.get_as_text())
	file.close()
	if result == OK and json.data is Dictionary:
		var ov := json.data.get("overrides", {})
		if ov is Dictionary:
			_overrides = ov
