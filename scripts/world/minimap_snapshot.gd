class_name MinimapSnapshot
extends RefCounted
## Shared read-only world sampler for both `DebugMinimap` and `MinimapCoordinateHud`.
##
## Reads real runtime nodes (`LocationHost`, `LocationRoot`, `Player`, `Camera3D`,
## `LocationExit`, `Interactable`, and structural `StaticBody3D` colliders) without
## mutating world state or fabricating fallback locations when none is loaded.

const STRUCTURAL_LAYER_MASK := 1
const MIN_FOOTPRINT_SPAN := 0.45
const MAX_FOOTPRINT_SPAN := 90.0
const MIN_FOOTPRINT_AREA := 0.12
const CIRCLE_SEGMENTS := 8

const EXCLUDED_SUBTREE_NAMES := {
	"furniture": true,
	"props": true,
	"actors": true,
	"interactables": true,
	"anomalies": true,
	"foliage": true,
	"decor": true,
	"characters": true,
}


## Returns the scene's `LocationHost` node if present and still valid.
static func resolve_location_host(scene: Node) -> Node:
	if scene == null or not is_instance_valid(scene):
		return null
	var host := scene.get_node_or_null(^"LocationHost")
	if host == null or not is_instance_valid(host):
		return null
	return host


## Reads the active `LocationRoot` through `LocationHost.get_current()`.
static func get_current_location(host: Node) -> LocationRoot:
	if host == null or not is_instance_valid(host):
		return null
	var current: Variant = null
	if host is LocationHost:
		current = (host as LocationHost).get_current()
	elif host.has_method("get_current"):
		current = host.call("get_current")
	if current == null or not is_instance_valid(current):
		return null
	if current is LocationRoot:
		return current as LocationRoot
	return null


## Returns the trimmed `location_id` of `location`, or "" when none is loaded.
static func get_location_id(location: LocationRoot) -> String:
	if location == null or not is_instance_valid(location):
		return ""
	return String(location.location_id).strip_edges()


## Samples the player's world position, horizontal forward vector, compass yaw, and capsule radius.
static func sample_player(scene: Node) -> Dictionary:
	var out := {
		"valid": false,
		"position": Vector3.ZERO,
		"forward_xz": Vector2(0.0, -1.0),
		"yaw_deg": 0.0,
		"capsule_radius": 0.35,
	}
	if scene == null or not is_instance_valid(scene):
		return out
	var player := scene.get_node_or_null(^"Player") as Node3D
	if player == null or not is_instance_valid(player):
		return out
	out["valid"] = true
	out["position"] = player.global_position
	if player is CharacterBody3D:
		out["capsule_radius"] = BodyStepUp.measure_capsule_radius(player as CharacterBody3D)
	var fwd := -player.global_basis.z
	var flat := Vector2(fwd.x, fwd.z)
	if flat.length_squared() > 0.0001:
		var norm := flat.normalized()
		out["forward_xz"] = norm
		out["yaw_deg"] = fposmod(rad_to_deg(atan2(norm.x, -norm.y)), 360.0)
	return out


## Samples the viewport's active `Camera3D`, including horizontal facing vector and compass yaw.
static func sample_camera(viewport: Viewport) -> Dictionary:
	var out := {
		"valid": false,
		"position": Vector3.ZERO,
		"forward_xz": Vector2(0.0, -1.0),
		"yaw_deg": 0.0,
	}
	if viewport == null or not is_instance_valid(viewport):
		return out
	var cam := viewport.get_camera_3d()
	if cam == null or not is_instance_valid(cam):
		return out
	out["valid"] = true
	out["position"] = cam.global_position
	var fwd := -cam.global_basis.z
	var flat := Vector2(fwd.x, fwd.z)
	if flat.length_squared() > 0.0001:
		var norm := flat.normalized()
		out["forward_xz"] = norm
		out["yaw_deg"] = fposmod(rad_to_deg(atan2(norm.x, -norm.y)), 360.0)
	return out


## Collects `LocationExit` markers and nearest-exit metrics via `LocationRoot.get_interactables()`.
static func collect_exits(
	location: LocationRoot, player_pos: Vector3, has_player: bool
) -> Dictionary:
	var exits: Array[Dictionary] = []
	var nearest_index := -1
	var nearest_id := ""
	var nearest_distance := -1.0
	if location != null and is_instance_valid(location):
		for item: Interactable in location.get_interactables():
			if item == null or not is_instance_valid(item):
				continue
			if not (item is LocationExit):
				continue
			var exit_node := item as LocationExit
			var spot := exit_node.global_position
			var entry := {
				"id": String(exit_node.interact_id),
				"pos": Vector2(spot.x, spot.z),
				"pos3d": spot,
				"open": exit_node.is_open(),
				"n": exits.size() + 1,
				"nearest": false,
			}
			exits.append(entry)
			if has_player:
				var gap := Vector2(player_pos.x - spot.x, player_pos.z - spot.z).length()
				if nearest_distance < 0.0 or gap < nearest_distance:
					nearest_distance = gap
					nearest_id = String(exit_node.interact_id)
					nearest_index = exits.size() - 1
	if nearest_index >= 0:
		exits[nearest_index]["nearest"] = true
	return {
		"exits": exits,
		"count": exits.size(),
		"nearest_id": nearest_id,
		"nearest_distance": nearest_distance,
	}


## Collects typed exit and interactable markers via `LocationRoot.get_interactables()`.
static func collect_markers(location: LocationRoot) -> Array[Dictionary]:
	var markers: Array[Dictionary] = []
	if location == null or not is_instance_valid(location):
		return markers
	for item: Interactable in location.get_interactables():
		if item == null or not is_instance_valid(item):
			continue
		if not item.is_visible_in_tree():
			continue
		var spot := Vector2(item.global_position.x, item.global_position.z)
		if item is LocationExit:
			var exit_node := item as LocationExit
			markers.append({
				"pos": spot,
				"kind": &"exit",
				"id": String(exit_node.interact_id),
				"open": exit_node.is_open(),
			})
		elif item.interaction_enabled:
			markers.append({
				"pos": spot,
				"kind": &"poi",
				"id": String(item.interact_id),
			})
	return markers


## Projects structural `StaticBody3D` colliders into deduplicated oriented 2D XZ polygons.
static func collect_structural_footprints(location: LocationRoot) -> Array[PackedVector2Array]:
	var footprints: Array[PackedVector2Array] = []
	if location == null or not is_instance_valid(location):
		return footprints
	var seen := {}
	var stack: Array[Node] = [location]
	while not stack.is_empty():
		var node: Node = stack.pop_back()
		if node == null or not is_instance_valid(node):
			continue
		if node != location and _is_excluded_node(node):
			continue
		if node is StaticBody3D:
			_append_body_footprints(node as StaticBody3D, footprints, seen)
			continue
		for child: Node in node.get_children():
			stack.append(child)
	return footprints


## Maps a 0..360 compass heading (0 = North / -Z, 90 = East / +X) to an 8-point code.
static func cardinal_code(yaw_deg: float) -> String:
	var dirs := ["N", "NE", "E", "SE", "S", "SW", "W", "NW"]
	var idx := int(floor((fposmod(yaw_deg + 22.5, 360.0)) / 45.0)) % 8
	return dirs[idx]


static func _is_excluded_node(node: Node) -> bool:
	if node is Node3D and not (node as Node3D).visible:
		return true
	if node.is_in_group(&"chair_solid"):
		return true
	if node is Interactable:
		return true
	var lower := node.name.to_lower()
	return EXCLUDED_SUBTREE_NAMES.has(lower)


static func _append_body_footprints(
	body: StaticBody3D, footprints: Array[PackedVector2Array], seen: Dictionary
) -> void:
	if (body.collision_layer & STRUCTURAL_LAYER_MASK) == 0:
		return
	for child: Node in body.get_children():
		if not (child is CollisionShape3D):
			continue
		var cs := child as CollisionShape3D
		if cs.disabled or cs.shape == null:
			continue
		var poly := _shape_to_xz_polygon(cs)
		if poly.size() < 3:
			continue
		var key := _footprint_dedup_key(poly)
		if key.is_empty() or seen.has(key):
			continue
		seen[key] = true
		footprints.append(poly)


static func _shape_to_xz_polygon(cs: CollisionShape3D) -> PackedVector2Array:
	var shape := cs.shape
	var xform := cs.global_transform
	if shape is BoxShape3D:
		var half := (shape as BoxShape3D).size * 0.5
		var corners := [
			Vector3(-half.x, 0.0, -half.z),
			Vector3(half.x, 0.0, -half.z),
			Vector3(half.x, 0.0, half.z),
			Vector3(-half.x, 0.0, half.z),
		]
		var poly := PackedVector2Array()
		for corner: Vector3 in corners:
			var world := xform * corner
			poly.append(Vector2(world.x, world.z))
		return poly
	if shape is CylinderShape3D or shape is CapsuleShape3D:
		var r := (
			(shape as CylinderShape3D).radius
			if shape is CylinderShape3D
			else (shape as CapsuleShape3D).radius
		)
		var poly := PackedVector2Array()
		for i in range(CIRCLE_SEGMENTS):
			var ang := TAU * float(i) / float(CIRCLE_SEGMENTS)
			var world := xform * Vector3(cos(ang) * r, 0.0, sin(ang) * r)
			poly.append(Vector2(world.x, world.z))
		return poly
	if shape is ConvexPolygonShape3D:
		var pts := PackedVector2Array()
		for v: Vector3 in (shape as ConvexPolygonShape3D).points:
			var world := xform * v
			pts.append(Vector2(world.x, world.z))
		return Geometry2D.convex_hull(pts)
	return PackedVector2Array()


static func _footprint_dedup_key(poly: PackedVector2Array) -> String:
	var min_p := poly[0]
	var max_p := poly[0]
	var area := 0.0
	var n := poly.size()
	for i in range(n):
		var a := poly[i]
		var b := poly[(i + 1) % n]
		min_p = min_p.min(a)
		max_p = max_p.max(a)
		area += a.x * b.y - b.x * a.y
	area = absf(area) * 0.5
	var span := max_p - min_p
	var max_span := maxf(span.x, span.y)
	if max_span < MIN_FOOTPRINT_SPAN or max_span > MAX_FOOTPRINT_SPAN:
		return ""
	if area < MIN_FOOTPRINT_AREA:
		return ""
	var center := (min_p + max_p) * 0.5
	return "%d:%d:%d:%d:%d" % [
		roundi(center.x * 10.0),
		roundi(center.y * 10.0),
		roundi(span.x * 10.0),
		roundi(span.y * 10.0),
		roundi(area * 10.0),
	]
