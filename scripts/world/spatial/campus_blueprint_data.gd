class_name CampusBlueprintData
extends RefCounted
## Loads and exposes the authoritative multi-floor campus architectural blueprint
## exported by `tools/campus_spatial_blueprint.py` into
## `res://data/locations/campus_architecture.json`.

const DEFAULT_PATH := "res://data/locations/campus_architecture.json"

var schema_version: int = 0
var floors: Array[Dictionary] = []
var stair_links: Array[Dictionary] = []
var exterior_connections: Array[Dictionary] = []
var audit_summary: Dictionary = {}
var _floor_by_id: Dictionary = {}
var _room_by_id: Dictionary = {}
var _load_error: String = ""


static func load_from_file(path: String = DEFAULT_PATH) -> CampusBlueprintData:
	var data := CampusBlueprintData.new()
	if not FileAccess.file_exists(path):
		data._load_error = "Blueprint file missing: %s" % path
		return data
	var raw := FileAccess.get_file_as_string(path)
	if raw.is_empty():
		data._load_error = "Blueprint file is empty: %s" % path
		return data
	var parsed: Variant = JSON.parse_string(raw)
	if not (parsed is Dictionary):
		data._load_error = "Blueprint JSON root is not a Dictionary."
		return data
	data._populate(parsed as Dictionary)
	return data


func is_valid() -> bool:
	return _load_error.is_empty() and not floors.is_empty()


func get_load_error() -> String:
	return _load_error


func get_floor(floor_id: String) -> Dictionary:
	return _floor_by_id.get(floor_id, {})


func get_room(room_id: String) -> Dictionary:
	return _room_by_id.get(room_id, {})


func get_all_rooms() -> Array[Dictionary]:
	var result: Array[Dictionary] = []
	for floor_dict: Dictionary in floors:
		for room_variant: Variant in floor_dict.get("rooms", []):
			if room_variant is Dictionary:
				result.append(room_variant as Dictionary)
	return result


func get_rooms_on_floor(floor_id: String) -> Array[Dictionary]:
	var result: Array[Dictionary] = []
	var floor_dict := get_floor(floor_id)
	if floor_dict.is_empty():
		return result
	for room_variant: Variant in floor_dict.get("rooms", []):
		if room_variant is Dictionary:
			result.append(room_variant as Dictionary)
	return result


func get_corridors_on_floor(floor_id: String) -> Array[Dictionary]:
	var result: Array[Dictionary] = []
	var floor_dict := get_floor(floor_id)
	if floor_dict.is_empty():
		return result
	for corridor_variant: Variant in floor_dict.get("corridors", []):
		if corridor_variant is Dictionary:
			result.append(corridor_variant as Dictionary)
	return result


func get_floor_bounds(floor_id: String) -> Rect2:
	var min_x := INF
	var min_z := INF
	var max_x := -INF
	var max_z := -INF
	for corridor: Dictionary in get_corridors_on_floor(floor_id):
		var rect := rect_from_dict(corridor.get("footprint", {}))
		min_x = minf(min_x, rect.position.x)
		min_z = minf(min_z, rect.position.y)
		max_x = maxf(max_x, rect.end.x)
		max_z = maxf(max_z, rect.end.y)
	for room: Dictionary in get_rooms_on_floor(floor_id):
		var rect := rect_from_dict(room.get("footprint", {}))
		min_x = minf(min_x, rect.position.x)
		min_z = minf(min_z, rect.position.y)
		max_x = maxf(max_x, rect.end.x)
		max_z = maxf(max_z, rect.end.y)
	if min_x == INF:
		return Rect2()
	return Rect2(Vector2(min_x, min_z), Vector2(max_x - min_x, max_z - min_z))


static func rect_from_dict(footprint: Dictionary) -> Rect2:
	var x_min := float(footprint.get("x_min", 0.0))
	var x_max := float(footprint.get("x_max", 0.0))
	var z_min := float(footprint.get("z_min", 0.0))
	var z_max := float(footprint.get("z_max", 0.0))
	return Rect2(Vector2(x_min, z_min), Vector2(x_max - x_min, z_max - z_min))


static func vec3_from_array(values: Variant) -> Vector3:
	if values is Array and (values as Array).size() >= 3:
		var arr := values as Array
		return Vector3(float(arr[0]), float(arr[1]), float(arr[2]))
	return Vector3.ZERO


func _populate(root: Dictionary) -> void:
	var bp: Dictionary = root.get("blueprint", root)
	schema_version = int(bp.get("schema_version", 1))
	audit_summary = root.get("audit", {})

	floors.clear()
	_floor_by_id.clear()
	_room_by_id.clear()
	for floor_variant: Variant in bp.get("floors", []):
		if not (floor_variant is Dictionary):
			continue
		var floor_dict := floor_variant as Dictionary
		floors.append(floor_dict)
		var fid := String(floor_dict.get("floor_id", ""))
		if not fid.is_empty():
			_floor_by_id[fid] = floor_dict
		for room_variant: Variant in floor_dict.get("rooms", []):
			if not (room_variant is Dictionary):
				continue
			var room_dict := room_variant as Dictionary
			var rid := String(room_dict.get("room_id", ""))
			if not rid.is_empty():
				_room_by_id[rid] = room_dict

	stair_links.clear()
	for stair_variant: Variant in bp.get("stairs", []):
		if stair_variant is Dictionary:
			stair_links.append(stair_variant as Dictionary)

	exterior_connections.clear()
	for ext_variant: Variant in bp.get("exterior_connections", []):
		if ext_variant is Dictionary:
			exterior_connections.append(ext_variant as Dictionary)
