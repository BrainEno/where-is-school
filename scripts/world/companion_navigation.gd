class_name CompanionNavigation
extends RefCounted
## Stateless navigation, standing-spot selection, and route-math helpers for
## CompanionController. Keeps NavigationServer3D queries and spatial geometry
## separated from companion follow/wait state transitions.


static func navigation_map(owner: Node3D) -> RID:
	if not owner.is_inside_tree():
		return RID()
	return owner.get_world_3d().navigation_map


static func current_navigation(host: LocationHost) -> LocationNavigation:
	if host == null:
		return null
	var location := host.get_current()
	if location == null:
		return null
	return location.get_node_or_null("Navigation") as LocationNavigation


static func current_mesh_is_ready(owner: Node3D, host: LocationHost) -> bool:
	var navigation := current_navigation(host)
	if navigation == null:
		return NavMapUtil.has_geometry(navigation_map(owner))
	return navigation.is_synchronized()


static func current_region_owns(host: LocationHost, point: Vector3) -> bool:
	var navigation := current_navigation(host)
	if navigation == null or not navigation.is_baked():
		return false
	var region := navigation.get_rid()
	if not region.is_valid():
		return false
	return NavigationServer3D.region_owns_point(region, point)


static func snap_to_mesh(owner: Node3D, host: LocationHost, spot: Vector3) -> Vector3:
	var snapped := NavigationServer3D.map_get_closest_point(navigation_map(owner), spot)
	if Vector2(snapped.x - spot.x, snapped.z - spot.z).length() > 1.5:
		return spot
	if not current_region_owns(host, snapped):
		return spot
	return Vector3(snapped.x, spot.y, snapped.z)


static func pick_standing_spot(
	host: LocationHost,
	player: Node3D,
	back: Vector3,
	stop_distance: float
) -> Vector3:
	var here := player.global_position
	var shoulder := player.global_basis.x
	var candidates: Array[Vector3] = [
		here + back * stop_distance,
		here + back * (stop_distance * 0.7),
		here + back * (stop_distance * 1.4),
		here + back * stop_distance + shoulder * 1.0,
		here + back * stop_distance - shoulder * 1.0,
	]
	for candidate: Vector3 in candidates:
		if current_region_owns(host, candidate):
			return candidate
	return candidates[0]


static func build_route(owner: Node3D, player: Node3D) -> Dictionary:
	var map := navigation_map(owner)
	if not NavMapUtil.has_geometry(map):
		return {"ok": false}
	var goal := NavigationServer3D.map_get_closest_point(map, player.global_position)
	if Vector2(goal.x - player.global_position.x, goal.z - player.global_position.z).length() > 1.0:
		return {"ok": false}
	var path := NavigationServer3D.map_get_path(map, owner.global_position, goal, true)
	if path.size() < 2:
		return {"ok": false}
	return {
		"ok": true,
		"path": path,
		"goal": goal,
		"target": path[path.size() - 1],
	}


static func remaining_route_length(
	origin: Vector3,
	route: PackedVector3Array,
	route_index: int
) -> float:
	if route.size() < 2:
		return 0.0
	var previous := Vector3(origin.x, 0.0, origin.z)
	var total := 0.0
	var from := maxi(route_index, 0)
	for index in range(from, route.size()):
		var point := Vector3(route[index].x, 0.0, route[index].z)
		total += previous.distance_to(point)
		previous = point
	return total


static func step_route_direction(
	origin: Vector3,
	route: PackedVector3Array,
	route_index: int,
	route_target: Vector3,
	waypoint_radius: float,
	arrival_radius: float
) -> Dictionary:
	if route.size() < 2:
		return {"direction": Vector3.ZERO, "index": route_index, "short_of_player": false}
	var idx := route_index
	var here := Vector3(origin.x, 0.0, origin.z)
	while idx < route.size() - 1:
		var leg := Vector3(route[idx].x, 0.0, route[idx].z)
		if leg.distance_to(here) <= waypoint_radius:
			idx += 1
		else:
			break
	var next := route[idx]
	var to_next := next - origin
	to_next.y = 0.0
	if to_next.length() < 0.05:
		var to_target := route_target - origin
		to_target.y = 0.0
		if to_target.length() <= arrival_radius:
			return {"direction": Vector3.ZERO, "index": idx, "short_of_player": true}
		return {"direction": to_target.normalized(), "index": idx, "short_of_player": false}
	return {"direction": to_next.normalized(), "index": idx, "short_of_player": false}
