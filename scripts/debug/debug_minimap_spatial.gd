extends RefCounted
## Spatial diagnostic collector for `DebugMinimap` and `DebugInspector`.
##
## Reads real runtime nodes on demand: named building/landmark footprints (even
## non-colliding landmarks such as `BuildingSite/EllipsoidBuilding`), structural
## colliders, spawns, stairs/ladders, interactables, campus blueprint floor/room
## context, and per-node resource/transform/collision summaries.

const NAMED_BUILDINGS := {
	"SchoolBlock": "教学楼",
	"SchoolBlockSouth": "教学楼",
	"SchoolBlockNorthArm": "教学楼北翼",
	"SchoolBackWall": "教学楼",
	"GroveBlockFacade": "教学楼",
	"EllipsoidBuilding": "建造中的大楼",
	"Excavator": "挖掘机",
	"ShedBody": "器材棚",
	"EquipmentRoom": "器材室",
	"ChangingRoom": "更衣室",
	"Gym": "体育馆",
	"ContainerBody": "集装箱",
	"CactusPlot": "仙人掌",
	"EstateBlockSouth": "居民楼",
	"DreamAnnex": "梦境附楼",
	"StableYard": "马棚院落",
}

const FLOOR_MAX_HEIGHT := 0.45
const GROUND_MAX_SPAN := 38.0
const MIN_STRUCT_AREA := 0.25


## Collects oriented XZ footprints for named buildings/landmarks and other solid structures.
static func collect_buildings(location: LocationRoot) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	if location == null or not is_instance_valid(location):
		return out
	var covered_nodes := {}
	var seen_keys := {}
	_walk_buildings(location, location, out, covered_nodes, seen_keys)
	return out


static func _walk_buildings(
	node: Node,
	root: LocationRoot,
	out: Array[Dictionary],
	covered: Dictionary,
	seen: Dictionary
) -> void:
	if node == null or not is_instance_valid(node):
		return
	if node is Node3D and not (node as Node3D).visible:
		return
	var node_name := String(node.name)
	if node != root:
		if node is Interactable or node.is_in_group(&"chair_solid"):
			return
		var lower := node_name.to_lower()
		if lower in ["actors", "characters", "interactables", "spawnpoints", "foliage"]:
			return
		if NAMED_BUILDINGS.has(node_name) and node is Node3D:
			var entry := _build_named_entry(node as Node3D, String(NAMED_BUILDINGS[node_name]))
			if not entry.is_empty():
				out.append(entry)
				covered[node.get_instance_id()] = true
				return
		if node.get_parent() != null and String(node.get_parent().name) == "Containers" and node is Node3D:
			var c_entry := _build_named_entry(node as Node3D, "", "container")
			if not c_entry.is_empty():
				out.append(c_entry)
				covered[node.get_instance_id()] = true
				return
		if node is StaticBody3D and not _is_skip_structural_name(lower):
			var s_entry := _build_static_entry(node as StaticBody3D, seen)
			if not s_entry.is_empty():
				out.append(s_entry)
				return
	for child: Node in node.get_children():
		_walk_buildings(child, root, out, covered, seen)


static func _is_skip_structural_name(lower: String) -> bool:
	for token: String in ["ground", "floor", "ceiling", "apron", "pavement", "court", "surface", "plinth", "rail", "fence", "wire", "threshold", "trunk", "tree", "curb", "step", "mat", "hoop", "footing", "ball"]:
		if token in lower:
			return true
	return false


static func _build_named_entry(node: Node3D, label: String, kind: String = "building") -> Dictionary:
	var poly := _extract_footprint_poly(node, true)
	if poly.size() < 3:
		return {}
	var center := _poly_center(poly)
	var area := _poly_area(poly)
	var fwd := -node.global_basis.z
	var flat := Vector2(fwd.x, fwd.z)
	var fwd_xz := flat.normalized() if flat.length_squared() > 0.0001 else Vector2(0.0, -1.0)
	var yaw := fposmod(rad_to_deg(atan2(fwd_xz.x, -fwd_xz.y)), 360.0)
	return {
		"label": label,
		"name": String(node.name),
		"kind": kind,
		"poly": poly,
		"center": center,
		"area": area,
		"forward_xz": fwd_xz,
		"yaw_deg": yaw,
		"node": node,
		"node_path": str(node.get_path()),
		"pos3d": node.global_position,
	}


static func _build_static_entry(body: StaticBody3D, seen: Dictionary) -> Dictionary:
	if (body.collision_layer & 1) == 0:
		return {}
	var box_info := _largest_solid_box(body)
	if box_info.is_empty():
		return {}
	var size3: Vector3 = box_info["size"]
	if size3.y <= FLOOR_MAX_HEIGHT or maxf(size3.x, size3.z) > GROUND_MAX_SPAN:
		return {}
	var poly: PackedVector2Array = box_info["poly"]
	var area := _poly_area(poly)
	if area < MIN_STRUCT_AREA:
		return {}
	var center := _poly_center(poly)
	var key := "%d:%d:%d" % [roundi(center.x * 5.0), roundi(center.y * 5.0), roundi(area * 5.0)]
	if seen.has(key):
		return {}
	seen[key] = true
	var fwd := -body.global_basis.z
	var flat := Vector2(fwd.x, fwd.z)
	var fwd_xz := flat.normalized() if flat.length_squared() > 0.0001 else Vector2(0.0, -1.0)
	return {
		"label": "",
		"name": String(body.name),
		"kind": "structure",
		"poly": poly,
		"center": center,
		"area": area,
		"forward_xz": fwd_xz,
		"yaw_deg": fposmod(rad_to_deg(atan2(fwd_xz.x, -fwd_xz.y)), 360.0),
		"node": body,
		"node_path": str(body.get_path()),
		"pos3d": body.global_position,
	}


static func _largest_solid_box(body: StaticBody3D) -> Dictionary:
	var best_area := 0.0
	var best := {}
	for child: Node in body.get_children():
		if not (child is CollisionShape3D):
			continue
		var cs := child as CollisionShape3D
		if cs.disabled or not (cs.shape is BoxShape3D):
			continue
		var sz := (cs.shape as BoxShape3D).size
		var poly := _box_xz_poly(cs.global_transform, sz * 0.5)
		var area := _poly_area(poly)
		if area > best_area:
			best_area = area
			best = {"size": sz, "poly": poly}
	return best


static func _extract_footprint_poly(root: Node3D, allow_meshes: bool) -> PackedVector2Array:
	var min_x := INF
	var max_x := -INF
	var min_z := INF
	var max_z := -INF
	var found := false
	if root is StaticBody3D:
		var solid := _largest_solid_box(root as StaticBody3D)
		if not solid.is_empty():
			return solid["poly"]
	var stack: Array[Node] = [root]
	while not stack.is_empty():
		var cur: Node = stack.pop_back()
		if cur is CollisionShape3D:
			var cs := cur as CollisionShape3D
			if not cs.disabled and cs.shape is BoxShape3D:
				var poly := _box_xz_poly(cs.global_transform, (cs.shape as BoxShape3D).size * 0.5)
				for pt: Vector2 in poly:
					min_x = minf(min_x, pt.x)
					max_x = maxf(max_x, pt.x)
					min_z = minf(min_z, pt.y)
					max_z = maxf(max_z, pt.y)
					found = true
		elif allow_meshes and cur is MeshInstance3D:
			var mi := cur as MeshInstance3D
			if mi.visible and mi.mesh != null:
				var aabb := mi.mesh.get_aabb()
				for c in 8:
					var corner := Vector3(
						aabb.position.x + (aabb.size.x if (c & 1) != 0 else 0.0),
						aabb.position.y + (aabb.size.y if (c & 2) != 0 else 0.0),
						aabb.position.z + (aabb.size.z if (c & 4) != 0 else 0.0)
					)
					var w := mi.global_transform * corner
					min_x = minf(min_x, w.x)
					max_x = maxf(max_x, w.x)
					min_z = minf(min_z, w.z)
					max_z = maxf(max_z, w.z)
					found = true
		for ch: Node in cur.get_children():
			stack.append(ch)
	if not found:
		return PackedVector2Array()
	if max_x - min_x < 0.25 or max_z - min_z < 0.25:
		return PackedVector2Array()
	return PackedVector2Array([
		Vector2(min_x, min_z),
		Vector2(max_x, min_z),
		Vector2(max_x, max_z),
		Vector2(min_x, max_z),
	])


static func _box_xz_poly(xform: Transform3D, half: Vector3) -> PackedVector2Array:
	var corners := [
		Vector3(-half.x, 0.0, -half.z),
		Vector3(half.x, 0.0, -half.z),
		Vector3(half.x, 0.0, half.z),
		Vector3(-half.x, 0.0, half.z),
	]
	var poly := PackedVector2Array()
	for v: Vector3 in corners:
		var w := xform * v
		poly.append(Vector2(w.x, w.z))
	return poly


static func _poly_center(poly: PackedVector2Array) -> Vector2:
	if poly.is_empty():
		return Vector2.ZERO
	var sum := Vector2.ZERO
	for pt: Vector2 in poly:
		sum += pt
	return sum / float(poly.size())


static func _poly_area(poly: PackedVector2Array) -> float:
	var n := poly.size()
	if n < 3:
		return 0.0
	var area := 0.0
	for i in n:
		var a := poly[i]
		var b := poly[(i + 1) % n]
		area += a.x * b.y - b.x * a.y
	return absf(area) * 0.5


static func collect_spawns(location: LocationRoot) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	if location == null or not is_instance_valid(location):
		return out
	var sp := location.get_node_or_null(^"SpawnPoints")
	if sp == null:
		return out
	for child: Node in sp.get_children():
		if child is Node3D:
			var n := child as Node3D
			out.append({
				"id": String(n.name),
				"pos": Vector2(n.global_position.x, n.global_position.z),
				"pos3d": n.global_position,
				"node": n,
			})
	return out


static func collect_stairs(location: LocationRoot) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	if location == null or not is_instance_valid(location):
		return out
	var seen := {}
	var stack: Array[Node] = [location]
	while not stack.is_empty():
		var cur: Node = stack.pop_back()
		var lower := cur.name.to_lower()
		if cur is Node3D and cur != location and ("stair" in lower or "ladder" in lower or "bleacher" in lower):
			var n := cur as Node3D
			var key := "%d:%d" % [roundi(n.global_position.x), roundi(n.global_position.z)]
			if not seen.has(key):
				seen[key] = true
				out.append({
					"id": String(n.name),
					"pos": Vector2(n.global_position.x, n.global_position.z),
					"pos3d": n.global_position,
					"node": n,
				})
			continue
		for ch: Node in cur.get_children():
			stack.append(ch)
	return out


static func collect_interactables(
	location: LocationRoot, player_pos: Vector3, has_player: bool
) -> Dictionary:
	var items: Array[Dictionary] = []
	var nearest_idx := -1
	var nearest_id := ""
	var nearest_dist := -1.0
	if location != null and is_instance_valid(location):
		for item: Interactable in location.get_interactables():
			if item == null or not is_instance_valid(item) or item is LocationExit or not item.is_visible_in_tree():
				continue
			var pos3 := item.global_position
			var d := {
				"id": String(item.interact_id),
				"pos": Vector2(pos3.x, pos3.z),
				"pos3d": pos3,
				"nearest": false,
				"node": item,
			}
			items.append(d)
			if has_player:
				var gap := Vector2(player_pos.x - pos3.x, player_pos.z - pos3.z).length()
				if nearest_dist < 0.0 or gap < nearest_dist:
					nearest_dist = gap
					nearest_id = String(item.interact_id)
					nearest_idx = items.size() - 1
	if nearest_idx >= 0:
		items[nearest_idx]["nearest"] = true
	return {"items": items, "count": items.size(), "nearest_id": nearest_id, "nearest_distance": nearest_dist}


## Resolves building, floor, and room label from `LocationRoot` and `CampusBlueprintData`.
static func describe_location_context(location: LocationRoot, player_pos: Vector3) -> Dictionary:
	var loc_id := MinimapSnapshot.get_location_id(location)
	var place_key := "place." + loc_id
	var loc_name := L10n.t(place_key) if not loc_id.is_empty() and L10n.has_key(place_key) else loc_id
	var ctx := {"location_id": loc_id, "location_name": loc_name, "floor": "", "room": "", "building": ""}
	if loc_id == "corridor":
		ctx["building"] = "教学楼"
		var bp := CampusBlueprintData.load_from_file()
		if bp != null and bp.is_valid():
			for floor_data: Dictionary in bp.floors:
				var elev := float(floor_data.get("elevation_y", 0.0))
				var ceil_h := float(floor_data.get("ceiling_height", 3.2))
				if player_pos.y >= elev - 0.8 and player_pos.y < elev + ceil_h:
					ctx["floor"] = String(floor_data.get("label_zh", floor_data.get("floor_id", "")))
					for room: Dictionary in floor_data.get("rooms", []):
						var fp: Dictionary = room.get("footprint", {})
						if player_pos.x >= float(fp.get("x_min", 0)) and player_pos.x <= float(fp.get("x_max", 0)) \
								and player_pos.z >= float(fp.get("z_min", 0)) and player_pos.z <= float(fp.get("z_max", 0)):
							ctx["room"] = String(room.get("label_zh", room.get("room_id", "")))
							break
					break
	return ctx


## Shared spatial diagnostic readout used by both `DebugMinimap` and `DebugInspector`.
static func describe_node_spatial(node: Node) -> Dictionary:
	if node == null or not is_instance_valid(node):
		return {}
	var res_path := ""
	var script := node.get_script() as Script
	if not String(node.scene_file_path).is_empty():
		res_path = String(node.scene_file_path)
	elif script != null:
		res_path = String(script.resource_path)
	elif node is MeshInstance3D and (node as MeshInstance3D).mesh != null:
		res_path = String((node as MeshInstance3D).mesh.resource_path)
	var pos := (node as Node3D).global_position if node is Node3D else Vector3.ZERO
	var rot := (node as Node3D).global_rotation_degrees if node is Node3D else Vector3.ZERO
	var col_info := _collision_summary(node)
	return {
		"name": String(node.name),
		"node_path": str(node.get_path()),
		"resource_path": res_path if not res_path.is_empty() else "（内联/无外部资源）",
		"position": pos,
		"rotation_deg": rot,
		"collision": col_info,
		"is_3d": node is Node3D,
	}


static func _collision_summary(node: Node) -> String:
	var bodies: Array[CollisionObject3D] = []
	if node is CollisionObject3D:
		bodies.append(node as CollisionObject3D)
	else:
		for ch: Node in node.get_children():
			if ch is CollisionObject3D:
				bodies.append(ch as CollisionObject3D)
	if bodies.is_empty():
		return "无碰撞体"
	var b := bodies[0]
	var enabled := 0
	var disabled := 0
	for ch: Node in b.get_children():
		if ch is CollisionShape3D:
			if (ch as CollisionShape3D).disabled:
				disabled += 1
			else:
				enabled += 1
	return "layer=%d mask=%d 形状=%d启用/%d禁用" % [b.collision_layer, b.collision_mask, enabled, disabled]


static func format_spatial_lines(info: Dictionary) -> Array[String]:
	if info.is_empty():
		return []
	var lines: Array[String] = []
	lines.append("场景资源（scene）: %s" % String(info.get("resource_path", "")))
	if bool(info.get("is_3d", false)):
		var rot: Vector3 = info.get("rotation_deg", Vector3.ZERO)
		lines.append("旋转角度（deg）: (%.1f, %.1f, %.1f)" % [rot.x, rot.y, rot.z])
	lines.append("碰撞状态（collision）: %s" % String(info.get("collision", "无碰撞体")))
	return lines


## On-demand asset sanity audit for the active location, shown inside `DebugInspector`.
static func audit_location_assets(location: LocationRoot) -> Array[String]:
	if location == null or not is_instance_valid(location):
		return ["当前没有已加载的 LocationRoot。"]
	var buildings := collect_buildings(location)
	var spawns := collect_spawns(location)
	var stairs := collect_stairs(location)
	var exits := MinimapSnapshot.collect_exits(location, Vector3.ZERO, false)
	var ints := collect_interactables(location, Vector3.ZERO, false)
	var missing_outlines: Array[String] = []
	var missing_ids: Array[String] = []
	for item: Interactable in location.get_interactables():
		if item == null or not is_instance_valid(item):
			continue
		if String(item.interact_id).is_empty():
			missing_ids.append(String(item.name))
		for path: NodePath in item.outline_paths:
			if not item.has_node(path):
				missing_outlines.append("%s -> %s" % [String(item.name), str(path)])
	var no_col_buildings: Array[String] = []
	for b: Dictionary in buildings:
		if String(b.get("kind", "")) == "building":
			var info := describe_node_spatial(b["node"] as Node)
			if String(info.get("collision", "")) == "无碰撞体":
				no_col_buildings.append(String(b.get("name", "")))
	var lines: Array[String] = [
		"=== 当前地点资产自检：%s ===" % String(location.location_id),
		"建筑/地标轮廓：%d · 出口：%d · 交互物：%d · 出生点：%d · 楼梯/梯子：%d" % [
			buildings.size(), int(exits["count"]), int(ints["count"]), spawns.size(), stairs.size()
		],
		"缺少 interact_id：%s" % ("无" if missing_ids.is_empty() else ", ".join(missing_ids)),
		"失效 outline_paths：%s" % ("无" if missing_outlines.is_empty() else ", ".join(missing_outlines)),
		"无碰撞体的建筑/地标（如远景节点属正常）：%s" % ("无" if no_col_buildings.is_empty() else ", ".join(no_col_buildings)),
	]
	return lines
