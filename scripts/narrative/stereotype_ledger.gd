class_name StereotypeLedger
extends RefCounted
## Subjective NPC impression catalog and validation helpers for the notebook (#533).
##
## Models Kingdom Come: Deliverance 2 style subjective impressions grouped by NPC (`q`, `n`, `b`).
## Every entry is either `active` (current impression) or `struck` (retained with strikethrough
## when superseded by a newer impression). All display strings resolve through external `text_key`s.

const CATALOG_PATH := "res://data/story/stereotypes.json"
const STATE_ACTIVE := "active"
const STATE_STRUCK := "struck"
const VALID_STATES: Array[String] = [STATE_ACTIVE, STATE_STRUCK]

var _catalog: Dictionary = {}
var _slot_keys: Dictionary = {}
var _npc_order: Array[StringName] = []


func _init(catalog_override: Dictionary = {}) -> void:
	if not catalog_override.is_empty():
		_catalog = catalog_override.duplicate(true)
	else:
		_catalog = load_catalog()
	_index_catalog()


static func load_catalog(path: String = CATALOG_PATH) -> Dictionary:
	if not FileAccess.file_exists(path):
		return {}
	var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string(path))
	return parsed as Dictionary if parsed is Dictionary else {}


func _index_catalog() -> void:
	_slot_keys.clear()
	_npc_order.clear()
	for npc_raw: Variant in _catalog.get("npcs", []):
		if not (npc_raw is Dictionary):
			continue
		var npc := npc_raw as Dictionary
		var npc_id := StringName(String(npc.get("npc_id", "")))
		if String(npc_id).is_empty():
			continue
		_npc_order.append(npc_id)
		for slot_raw: Variant in npc.get("slots", []):
			if not (slot_raw is Dictionary):
				continue
			var slot := slot_raw as Dictionary
			var slot_id := StringName(String(slot.get("id", "")))
			var text_key := String(slot.get("text_key", ""))
			if not String(slot_id).is_empty() and not text_key.is_empty():
				_slot_keys[slot_id] = text_key


func get_registered_npcs() -> Array[StringName]:
	return _npc_order.duplicate()


func is_valid_npc(npc_id: StringName) -> bool:
	return _npc_order.has(npc_id)


func has_slot(entry_id: StringName) -> bool:
	return _slot_keys.has(entry_id)


func get_slots_for_npc(npc_id: StringName) -> Array[Dictionary]:
	var result: Array[Dictionary] = []
	for npc_raw: Variant in _catalog.get("npcs", []):
		if not (npc_raw is Dictionary):
			continue
		var npc := npc_raw as Dictionary
		if StringName(String(npc.get("npc_id", ""))) != npc_id:
			continue
		for slot_raw: Variant in npc.get("slots", []):
			if slot_raw is Dictionary:
				result.append((slot_raw as Dictionary).duplicate(true))
	return result


func resolve_text_key(entry_id: StringName, fallback_key: String = "") -> String:
	if _slot_keys.has(entry_id):
		return String(_slot_keys[entry_id])
	if not fallback_key.is_empty():
		return fallback_key
	return "stereotype.%s" % String(entry_id)


static func normalize_entry(raw: Dictionary) -> Dictionary:
	var entry_id := StringName(String(raw.get("id", "")).strip_edges())
	var npc_id := StringName(String(raw.get("npc_id", "")).strip_edges())
	var state := String(raw.get("state", STATE_ACTIVE)).strip_edges()
	var text_key := String(raw.get("text_key", "")).strip_edges()
	var replaced_by := StringName(String(raw.get("replaced_by", "")).strip_edges())
	if String(entry_id).is_empty() or String(npc_id).is_empty():
		return {"ok": false, "detail": "stereotype entry missing id or npc_id"}
	if not VALID_STATES.has(state):
		return {"ok": false, "detail": "stereotype '%s' has invalid state '%s'" % [entry_id, state]}
	if text_key.is_empty():
		return {"ok": false, "detail": "stereotype '%s' missing text_key" % entry_id}
	return {
		"ok": true,
		"entry": {
			"id": String(entry_id),
			"npc_id": String(npc_id),
			"text_key": text_key,
			"state": state,
			"replaced_by": String(replaced_by),
		},
	}
