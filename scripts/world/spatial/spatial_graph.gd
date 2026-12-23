class_name SpatialGraph
extends RefCounted
## Architectural connectivity graph built from `CampusBlueprintData`.
## Models rooms, corridor wings, vertical stair links, and exterior campus
## portals for shortest-path routing and reachability verification.

var _nodes: Dictionary = {}
var _edges: Dictionary = {}


static func from_blueprint(blueprint: CampusBlueprintData) -> SpatialGraph:
	var graph := SpatialGraph.new()
	if blueprint == null or not blueprint.is_valid():
		return graph
	graph._build(blueprint)
	return graph


func has_node(node_id: String) -> bool:
	return _nodes.has(node_id)


func get_node(node_id: String) -> Dictionary:
	return _nodes.get(node_id, {})


func get_node_ids() -> PackedStringArray:
	var ids := PackedStringArray()
	for key: Variant in _nodes.keys():
		ids.append(String(key))
	ids.sort()
	return ids


func get_neighbors(node_id: String) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for edge: Variant in _edges.get(node_id, []):
		if edge is Dictionary:
			out.append(edge as Dictionary)
	return out


func find_path(from_id: String, to_id: String) -> PackedStringArray:
	if not _nodes.has(from_id) or not _nodes.has(to_id):
		return PackedStringArray()
	if from_id == to_id:
		return PackedStringArray([from_id])

	var queue: Array[String] = [from_id]
	var parent: Dictionary = {from_id: ""}
	var head := 0
	while head < queue.size():
		var current := queue[head]
		head += 1
		if current == to_id:
			break
		for edge: Dictionary in get_neighbors(current):
			var nxt := String(edge.get("to", ""))
			if nxt.is_empty() or parent.has(nxt):
				continue
			parent[nxt] = current
			queue.append(nxt)

	if not parent.has(to_id):
		return PackedStringArray()

	var reversed: Array[String] = []
	var cursor := to_id
	while not cursor.is_empty():
		reversed.append(cursor)
		cursor = String(parent.get(cursor, ""))
	reversed.reverse()
	var result := PackedStringArray()
	for step: String in reversed:
		result.append(step)
	return result


func reachable_from(start_id: String) -> PackedStringArray:
	if not _nodes.has(start_id):
		return PackedStringArray()
	var visited: Dictionary = {start_id: true}
	var queue: Array[String] = [start_id]
	var head := 0
	while head < queue.size():
		var current := queue[head]
		head += 1
		for edge: Dictionary in get_neighbors(current):
			var nxt := String(edge.get("to", ""))
			if not nxt.is_empty() and not visited.has(nxt):
				visited[nxt] = true
				queue.append(nxt)
	var out := PackedStringArray()
	for key: Variant in visited.keys():
		out.append(String(key))
	out.sort()
	return out


func _build(blueprint: CampusBlueprintData) -> void:
	for floor_dict: Dictionary in blueprint.floors:
		var floor_id := String(floor_dict.get("floor_id", ""))
		var floor_node := "floor:%s" % floor_id
		_add_node(floor_node, "floor", floor_id, String(floor_dict.get("label_en", floor_id)))

		for corridor_variant: Variant in floor_dict.get("corridors", []):
			if not (corridor_variant is Dictionary):
				continue
			var corridor := corridor_variant as Dictionary
			var cid := String(corridor.get("segment_id", ""))
			if cid.is_empty():
				continue
			_add_node(cid, "corridor", floor_id, cid)
			_add_bidirectional_edge(floor_node, cid, "corridor")

		for room_variant: Variant in floor_dict.get("rooms", []):
			if not (room_variant is Dictionary):
				continue
			var room := room_variant as Dictionary
			var rid := String(room.get("room_id", ""))
			if rid.is_empty():
				continue
			_add_node(rid, String(room.get("kind", "room")), floor_id, String(room.get("label_en", rid)))
			_add_bidirectional_edge(rid, floor_node, "door")

	for stair: Dictionary in blueprint.stair_links:
		var from_floor := "floor:%s" % String(stair.get("from_floor", ""))
		var to_floor := "floor:%s" % String(stair.get("to_floor", ""))
		if _nodes.has(from_floor) and _nodes.has(to_floor):
			_add_bidirectional_edge(from_floor, to_floor, "stair", String(stair.get("stair_id", "")))

	for ext: Dictionary in blueprint.exterior_connections:
		var from_loc := String(ext.get("from_location", ""))
		var to_loc := String(ext.get("to_location", ""))
		if from_loc.is_empty() or to_loc.is_empty():
			continue
		if not _nodes.has(from_loc):
			_add_node(from_loc, "exterior", "exterior", from_loc)
		if not _nodes.has(to_loc):
			_add_node(to_loc, "exterior", "exterior", to_loc)
		_add_bidirectional_edge(from_loc, to_loc, "exterior", String(ext.get("id", "")))


func _add_node(node_id: String, kind: String, floor_id: String, label: String) -> void:
	_nodes[node_id] = {
		"id": node_id,
		"kind": kind,
		"floor_id": floor_id,
		"label": label,
	}
	if not _edges.has(node_id):
		_edges[node_id] = []


func _add_bidirectional_edge(a: String, b: String, kind: String, edge_id: String = "") -> void:
	if not _edges.has(a):
		_edges[a] = []
	if not _edges.has(b):
		_edges[b] = []
	(_edges[a] as Array).append({"to": b, "kind": kind, "id": edge_id})
	(_edges[b] as Array).append({"to": a, "kind": kind, "id": edge_id})
