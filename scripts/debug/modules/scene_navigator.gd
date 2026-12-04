class_name SceneNavigator
extends RefCounted
## Scene Navigator for the Developer Debug Mode.
##
## Lists every location declared in `data/story/locations.json`, with its entry
## conditions (arrival conversation, arrival flags, objective) and a developer
## teleport that only works in Debug Mode. Normal players cannot reach this, and a
## teleport never silently writes the player's save.
##
## A teleported location is reached through the same `LocationHost.load_location()`
## transaction a normal exit uses, so cameras, spawn markers and interaction state
## are initialized exactly as they would be in play.

const CATALOG := "res://scripts/world/location_catalog.gd"
var evidence_bus: Object = null

func _init() -> void:
	DirAccess.make_dir("user://debug/")

func set_evidence_bus(bus: Object) -> void:
	evidence_bus = bus

## All location ids in file order.
func list_locations() -> Array:
	var catalog := _catalog()
	if catalog == null:
		return []
	return catalog.get_ids_in_file_order()

## The catalog entry for a location, or null.
func get_entry(location_id: StringName) -> Object:
	var catalog := _catalog()
	if catalog == null:
		return null
	return catalog.get_entry(location_id)

## The entry conditions for a location, as a human-readable dictionary.
func entry_conditions(location_id: StringName) -> Dictionary:
	var entry := get_entry(location_id)
	var result := {
		"location_id": String(location_id),
		"scene": "",
		"spawn": "",
		"objective": "",
		"arrival_conversation": "",
		"arrival_flag": "",
		"arrival_flags": [],
		"is_start": false,
		"reachable": false,
		"debug_teleport": true,
		"notes": "",
	}
	if entry == null:
		result["notes"] = "Not declared in locations.json"
		return result
	result["scene"] = entry.scene
	result["spawn"] = String(entry.spawn)
	result["objective"] = entry.objective
	result["arrival_conversation"] = String(entry.arrival_conversation)
	result["arrival_flag"] = String(entry.arrival_flag)
	result["arrival_flags"] = entry.arrival_flags.duplicate()
	result["is_start"] = entry.is_start
	result["reachable"] = _is_reachable(location_id)
	if not entry.is_start and entry.arrival_flag.is_empty() and entry.arrival_flags.is_empty():
		result["notes"] = "No arrival flag: reachable from any exit that names it."
	elif not entry.is_start:
		result["notes"] = "Normal entry requires the arrival flag/conversation to be satisfied."
	return result

## Whether the location appears reachable from current story state (best effort).
func _is_reachable(location_id: StringName) -> bool:
	var entry := get_entry(location_id)
	if entry == null:
		return false
	if entry.is_start:
		return true
	var game_state := get_node_or_null("/root/GameState")
	if game_state == null or not game_state.has_method("has_flag"):
		return false
	for flag in entry.arrival_flags:
		if not game_state.call("has_flag", flag):
			return false
	if not String(entry.arrival_flag).is_empty():
		if not game_state.call("has_flag", StringName(entry.arrival_flag)):
			return false
	return true

## Teleport the player to a location. Only callable from Debug Mode. Returns true
## when the transaction started; the location change completes asynchronously.
func teleport(location_id: StringName, spawn_id: StringName = "") -> bool:
	var entry := get_entry(location_id)
	if entry == null:
		push_warning("SceneNavigator: unknown location %s" % String(location_id))
		return false
	var world := get_tree().current_scene
	if world == null:
		return false
	var host := world.get_node_or_null("LocationHost")
	var player := world.get_node_or_null("Player")
	if host == null or not host.has_method("load_location"):
		push_warning("SceneNavigator: no LocationHost in the current world")
		return false
	if player == null:
		push_warning("SceneNavigator: no Player node in the current world")
		return false
	var spawn := spawn_id
	if spawn.is_empty():
		spawn = entry.spawn
	_report_evidence("teleport", "", {"to": String(location_id), "spawn": String(spawn)})
	return bool(host.call("load_location", entry.scene, spawn, player, location_id))

## The current location id.
func current_location() -> String:
	var world := get_tree().current_scene
	if world == null:
		return ""
	var host := world.get_node_or_null("LocationHost")
	if host != null and host.has_method("get_current"):
		var current := host.call("get_current")
		if current != null:
			return String(current.get("location_id", ""))
	return ""

func _catalog() -> Object:
	var catalog := get_node_or_null("/root/LocationCatalog")
	if catalog != null:
		return catalog
	var script := load(CATALOG) as GDScript
	if script == null:
		return null
	catalog = script.new()
	catalog.call("load_all")
	return catalog

func _report_evidence(kind: String, path: String, meta: Dictionary) -> void:
	if evidence_bus == null or not evidence_bus.has_method("add"):
		return
	evidence_bus.call("add", kind, path, meta)
