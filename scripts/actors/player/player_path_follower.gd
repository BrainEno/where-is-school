class_name PlayerPathFollower
extends RefCounted
## Encapsulates PlayerController's automatic navigation path state, stall watchdog,
## corner stepping, and re-routing.

var _player: PlayerController = null
var active: bool = false
var pointer_jog: bool = false
var target: Vector3 = Vector3.ZERO
var legs: PackedVector3Array = PackedVector3Array()
var index: int = 0
var _progress_elapsed: float = 0.0
var _stall_repaths_left: int = 0
var _last_position: Vector3 = Vector3.ZERO


func _init(player: PlayerController) -> void:
	_player = player


func request_path_to(destination: Vector3, jog: bool = false) -> bool:
	if not _player.is_control_enabled() or not _player._touch_move.is_zero_approx() or _player.navigation_agent == null:
		return false
	var map := _player.navigation_agent.get_navigation_map()
	var validated := validate_destination(map, destination)
	if not bool(validated.get("ok", false)):
		return false
	var dest: Vector3 = validated["target"]
	if _flat_distance(dest) <= _player.arrival_radius:
		target = dest
		finish_path()
		return true
	if not route_to(map, dest):
		return false
	pointer_jog = jog
	_stall_repaths_left = PlayerController.STALL_REPATHS_PER_WALK
	return true


func route_to(map: RID, dest: Vector3) -> bool:
	var path := query_route(map, _player.global_position, dest)
	if path.is_empty():
		return false
	active = true
	target = dest
	legs = path
	index = 1
	_progress_elapsed = 0.0
	_last_position = _player.global_position
	_player.navigation_agent.target_position = dest
	return true


func cancel_path() -> void:
	if not active:
		return
	active = false
	pointer_jog = false
	legs = PackedVector3Array()
	index = 0
	_stall_repaths_left = 0
	if _player.navigation_agent != null:
		_player.navigation_agent.target_position = _player.global_position
	_player.path_cancelled.emit()


func step_direction(delta: float) -> Vector3:
	if _flat_distance(target) <= _player.arrival_radius or legs.size() < 2:
		finish_path()
		return Vector3.ZERO

	var moved := _player.global_position.distance_to(_last_position)
	_last_position = _player.global_position
	if moved > 0.01:
		_progress_elapsed = 0.0
	else:
		_progress_elapsed += delta
		if _progress_elapsed > _player.stall_timeout:
			if _stall_repaths_left > 0 and reroute():
				return Vector3.ZERO
			abort_path()
			return Vector3.ZERO

	var step := step_along_legs(_player.global_position, legs, index, target, _player.waypoint_radius)
	index = int(step["index"])
	return step["direction"] as Vector3


func reroute() -> bool:
	_stall_repaths_left -= 1
	if not _player.is_control_enabled() or _player.navigation_agent == null:
		return false
	var map := _player.navigation_agent.get_navigation_map()
	if not NavMapUtil.has_geometry(map) or not route_to(map, target):
		return false
	_player.path_rerouted.emit()
	return true


func finish_path() -> void:
	active = false
	pointer_jog = false
	legs = PackedVector3Array()
	index = 0
	_stall_repaths_left = 0
	if _player.navigation_agent != null:
		_player.navigation_agent.target_position = _player.global_position
	_player.path_finished.emit()


func abort_path() -> void:
	active = false
	pointer_jog = false
	legs = PackedVector3Array()
	index = 0
	_stall_repaths_left = 0
	if _player.navigation_agent != null:
		_player.navigation_agent.target_position = _player.global_position
	_player.path_cancelled.emit()


func _flat_distance(point: Vector3) -> float:
	var delta := point - _player.global_position
	return Vector2(delta.x, delta.z).length()


static func validate_destination(map: RID, destination: Vector3) -> Dictionary:
	if not NavMapUtil.has_geometry(map):
		return {"ok": false}
	var closest := NavigationServer3D.map_get_closest_point(map, destination)
	if Vector2(closest.x - destination.x, closest.z - destination.z).length() > 0.75:
		return {"ok": false}
	if absf(closest.y - destination.y) > 1.5:
		return {"ok": false}
	return {"ok": true, "target": Vector3(closest.x, destination.y + 0.05, closest.z)}


static func query_route(map: RID, origin: Vector3, dest: Vector3) -> PackedVector3Array:
	var path := NavigationServer3D.map_get_path(map, origin, dest, true)
	var snapped_target := NavigationServer3D.map_get_closest_point(map, dest)
	if path.size() < 2 or path[-1].distance_to(snapped_target) > 0.25:
		return PackedVector3Array()
	return path


static func step_along_legs(
	origin: Vector3,
	route_legs: PackedVector3Array,
	current_index: int,
	dest: Vector3,
	waypoint_radius: float
) -> Dictionary:
	var idx := current_index
	var here := Vector3(origin.x, 0.0, origin.z)
	while idx < route_legs.size() - 1:
		var leg := Vector3(route_legs[idx].x, 0.0, route_legs[idx].z)
		if leg.distance_to(here) <= waypoint_radius:
			idx += 1
		else:
			break
	var next_point := route_legs[idx]
	var to_next := next_point - origin
	to_next.y = 0.0
	if to_next.length() < 0.05:
		var to_target := dest - origin
		to_target.y = 0.0
		var dir := to_target.normalized() if to_target.length() > 0.05 else Vector3.ZERO
		return {"direction": dir, "index": idx}
	return {"direction": to_next.normalized(), "index": idx}
