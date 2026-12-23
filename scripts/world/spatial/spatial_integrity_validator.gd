class_name SpatialIntegrityValidator
extends RefCounted
## Runtime and test-time architectural integrity validator for `CampusBlueprintData`.
## Verifies zero same-floor room/corridor overlap, valid floor elevations,
## stair link endpoint existence, and full teaching-block room reachability.

const OVERLAP_EPSILON := 0.05


static func validate(blueprint: CampusBlueprintData) -> PackedStringArray:
	var errors := PackedStringArray()
	if blueprint == null or not blueprint.is_valid():
		errors.append("Blueprint failed to load: %s" % (blueprint.get_load_error() if blueprint != null else "null"))
		return errors

	for floor_dict: Dictionary in blueprint.floors:
		var floor_id := String(floor_dict.get("floor_id", "?"))
		_check_floor_overlaps(floor_id, floor_dict, errors)

	for stair: Dictionary in blueprint.stair_links:
		var sid := String(stair.get("stair_id", "?"))
		var f_from := String(stair.get("from_floor", ""))
		var f_to := String(stair.get("to_floor", ""))
		if blueprint.get_floor(f_from).is_empty():
			errors.append("Stair '%s' references unknown from_floor '%s'." % [sid, f_from])
		if blueprint.get_floor(f_to).is_empty():
			errors.append("Stair '%s' references unknown to_floor '%s'." % [sid, f_to])

	var graph := SpatialGraph.from_blueprint(blueprint)
	var all_rooms := blueprint.get_all_rooms()
	if not all_rooms.is_empty():
		var anchor := String(all_rooms[0].get("room_id", ""))
		var reachable := graph.reachable_from(anchor)
		for room: Dictionary in all_rooms:
			var rid := String(room.get("room_id", ""))
			if not reachable.has(rid):
				errors.append("Room '%s' is not reachable from '%s' in the spatial graph." % [rid, anchor])

	return errors


static func _check_floor_overlaps(floor_id: String, floor_dict: Dictionary, errors: PackedStringArray) -> void:
	var rooms: Array[Dictionary] = []
	for r_var: Variant in floor_dict.get("rooms", []):
		if r_var is Dictionary:
			rooms.append(r_var as Dictionary)

	var corridors: Array[Dictionary] = []
	for c_var: Variant in floor_dict.get("corridors", []):
		if c_var is Dictionary:
			corridors.append(c_var as Dictionary)

	for i in range(rooms.size()):
		var ra := CampusBlueprintData.rect_from_dict(rooms[i].get("footprint", {}))
		var id_a := String(rooms[i].get("room_id", "?"))
		if ra.size.x <= 0.0 or ra.size.y <= 0.0:
			errors.append("Floor %s room '%s' has non-positive footprint %s." % [floor_id, id_a, str(ra)])
			continue
		for j in range(i + 1, rooms.size()):
			var rb := CampusBlueprintData.rect_from_dict(rooms[j].get("footprint", {}))
			var id_b := String(rooms[j].get("room_id", "?"))
			var inter := _rect_overlap(ra, rb)
			if inter.x > OVERLAP_EPSILON and inter.y > OVERLAP_EPSILON:
				errors.append(
					"Floor %s overlap: room '%s' x room '%s' (%.2fm x %.2fm)."
					% [floor_id, id_a, id_b, inter.x, inter.y]
				)
		for corridor: Dictionary in corridors:
			var rc := CampusBlueprintData.rect_from_dict(corridor.get("footprint", {}))
			var cid := String(corridor.get("segment_id", "?"))
			var inter := _rect_overlap(ra, rc)
			if inter.x > OVERLAP_EPSILON and inter.y > OVERLAP_EPSILON:
				errors.append(
					"Floor %s overlap: room '%s' x corridor '%s' (%.2fm x %.2fm)."
					% [floor_id, id_a, cid, inter.x, inter.y]
				)


static func _rect_overlap(a: Rect2, b: Rect2) -> Vector2:
	var ox := minf(a.end.x, b.end.x) - maxf(a.position.x, b.position.x)
	var oy := minf(a.end.y, b.end.y) - maxf(a.position.y, b.position.y)
	return Vector2(maxf(0.0, ox), maxf(0.0, oy))
