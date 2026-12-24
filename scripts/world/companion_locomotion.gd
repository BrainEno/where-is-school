class_name CompanionLocomotion
extends RefCounted
## Follow-decision state machine, movement integration, and visibility/transition
## helpers for CompanionController.

var _c: CompanionController = null


func _init(companion: CompanionController) -> void:
	_c = companion


func follow_direction(delta: float) -> Vector3:
	var to_player := _c._player.global_position - _c.global_position
	to_player.y = 0.0
	var distance := to_player.length()
	var height_delta := absf(_c._player.global_position.y - _c.global_position.y)

	if _c._waiting:
		if _c._should_resume(distance):
			_c._release_waiting()
		else:
			_c._face_player()
			_c._idle_look(delta)
			return Vector3.ZERO

	if distance > _c.give_up_distance and not _c._catching_up:
		_c._enter_waiting("the player is %.1f m away, past the give-up distance" % distance, false)
		_c._face_player()
		return Vector3.ZERO

	if distance <= _c.stop_distance and height_delta <= _c.stop_height_tolerance and not _c._waiting:
		_c._moving = false
		_c._catching_up = false
		_c._no_route_elapsed = 0.0
		var stepped := _c._yield_to_approacher(delta)
		if stepped.length_squared() > 0.0001:
			return stepped
		_c._avoidance.reset()
		_face_player_when_settled()
		_c._idle_look(delta)
		return Vector3.ZERO

	if not _c._navigation_ready:
		_c._avoidance.reset()
		return Vector3.ZERO

	if _c._repath_due(delta):
		if not _c._rebuild_route():
			_c._face_player()
			_c._avoidance.reset()
			_c._no_route_elapsed += delta
			if _c._no_route_elapsed >= _c.stall_timeout:
				_c._enter_waiting("no route to the player from %s" % str(_c.global_position))
			return Vector3.ZERO
		_c._no_route_elapsed = 0.0

	if not _c._route_reaches_the_player():
		_c._enter_waiting(
			"the route ends %.1f m short of the player" % _c._flat_length(_c._route_target - _c._route_goal)
		)
		_c._face_player()
		return Vector3.ZERO

	var remaining := _c._remaining_route_length()
	var detour := remaining > distance + _c.detour_slack
	if not _c._moving and not detour and distance <= _c.follow_distance and height_delta <= _c.stop_height_tolerance:
		_c._avoidance.reset()
		_face_player_when_settled()
		_c._idle_look(delta)
		return Vector3.ZERO

	if remaining <= _c.stop_distance and height_delta <= _c.stop_height_tolerance:
		_c._moving = false
		_c._catching_up = false
		_c._avoidance.reset()
		_face_player_when_settled()
		_c._idle_look(delta)
		return Vector3.ZERO

	_c._moving = true
	var direction := _c._route_direction()
	if direction.length_squared() > 0.0001:
		var wanted := direction
		direction = _c._steer_around_characters(direction, delta)
		if direction.length_squared() <= 0.0001:
			_c._moving = false
			_c._actor.turn_towards(_c.global_position + wanted, delta, _c.walk_turn_speed)
			return Vector3.ZERO
		_c._actor.turn_towards(_c.global_position + direction, delta, _c.walk_turn_speed)
		_c._look_timer = 0.0
		_c._look_aside = false
	return direction


func apply_movement(direction: Vector3, delta: float) -> void:
	var target := direction * _c.catch_up_speed
	_c.velocity.x = move_toward(_c.velocity.x, target.x, _c.acceleration * delta)
	_c.velocity.z = move_toward(_c.velocity.z, target.z, _c.acceleration * delta)
	if not _c.is_on_floor():
		_c.velocity.y -= _c.gravity * delta
	elif _c.velocity.y < 0.0:
		_c.velocity.y = 0.0
	var step_motion := Vector3(_c.velocity.x, 0.0, _c.velocity.z) * delta
	BodyStepUp.try_lift(_c, step_motion, _c.max_step_height, _c._body_radius)
	_c.move_and_slide()
	watch_progress(delta)


func watch_progress(delta: float) -> void:
	var moved := _c.global_position.distance_to(_c._last_body_position)
	_c._last_body_position = _c.global_position
	if not _c._moving or _c._route.is_empty() or _c._waiting:
		_c._stall_elapsed = 0.0
		return
	if moved > 0.01:
		_c._stall_elapsed = 0.0
		return
	_c._stall_elapsed += delta
	if _c._stall_elapsed >= _c.stall_timeout:
		_c._enter_waiting(
			"no progress for %.1f s; stopped at %s" % [_c.stall_timeout, str(_c.global_position)]
		)


func refresh_visibility(location: LocationRoot) -> void:
	var should_show := CompanionFollowLogic.should_show_companion(_c, _c._joined, _c.npc_id, location)
	_c.visible = should_show
	_c.collision_layer = _c.body_collision_layer if should_show else 0
	_c.collision_mask = _c.walk_collision_mask
	_c._catching_up = false
	_c._moving = false
	_c._stuck = false
	_c._avoidance.reset()
	_c._clear_route()
	_c._stall_elapsed = 0.0
	_c._no_route_elapsed = 0.0
	_c._set_waiting(false)
	if _c._ask != null:
		_c._ask.interaction_enabled = false
	_c._refresh_talk()
	if should_show:
		_c._place_behind_player()


func settle_after_transition() -> void:
	_c._navigation_ready = false
	_c._avoidance.reset()
	_c._clear_route()
	_c._moving = false
	_c._stall_elapsed = 0.0
	_c._no_route_elapsed = 0.0
	if not _c.visible:
		_c._navigation_ready = true
		return
	var placed_at := _c.global_position
	var budget := maxi(1, int(minf(_c.navigation_ready_timeout, 0.5) * 60.0))
	while _c.is_inside_tree() and budget > 0:
		if _c._current_mesh_is_ready():
			break
		await _c.get_tree().physics_frame
		budget -= 1
	_c._navigation_ready = true
	if _c.global_position.distance_to(placed_at) > 0.5:
		return
	var snapped := _c._snap_to_the_mesh(placed_at)
	if snapped.distance_to(placed_at) <= 0.01:
		return
	_c._place_count += 1
	_c._last_place_from = placed_at
	_c._last_place_to = snapped
	_c.global_position = snapped
	_c.velocity = Vector3.ZERO
	_c._last_body_position = snapped


func join() -> void:
	if _c._joined:
		return
	_c._joined = true
	_c._look_timer = 0.0
	_c._avoidance.reset()
	_c._set_waiting(false)
	var game_state := _c.get_node_or_null(^"/root/GameState")
	if game_state != null and not String(_c.joined_flag).is_empty():
		game_state.set_flag(_c.joined_flag, true)
	refresh_visibility(_c._host.get_current() if _c._host != null else null)
	_c.joined.emit()


func leave() -> void:
	_c._joined = false
	_c._look_timer = 0.0
	_c._avoidance.reset()
	_c._set_waiting(false)
	var game_state := _c.get_node_or_null(^"/root/GameState")
	if game_state != null and not String(_c.joined_flag).is_empty():
		game_state.set_flag(_c.joined_flag, false)
	_c.visible = false
	_c.collision_layer = 0
	_c._catching_up = false
	_c._moving = false
	_c._stuck = false
	_c._clear_route()
	_c._stall_elapsed = 0.0
	_c._no_route_elapsed = 0.0
	if _c._ask != null:
		_c._ask.interaction_enabled = false
	_c._refresh_talk()


func restore_from_story() -> void:
	if _c._joined or not _c._story_says_joined():
		return
	_c._joined = true
	_c._look_timer = 0.0
	var location: LocationRoot = _c._host.get_current() if _c._host != null else null
	if location == null:
		return
	refresh_visibility(location)
	if _c.visible:
		_c.call_deferred("_settle_after_transition")


func enter_waiting(note: String, stuck: bool = true) -> void:
	if not note.is_empty():
		_c._last_chase_note = note
	_c._moving = false
	_c._catching_up = false
	_c._stall_elapsed = 0.0
	_c._no_route_elapsed = 0.0
	_c._avoidance.reset()
	_c._clear_route()
	_c._stuck = stuck
	if _c._player != null:
		_c._stuck_player_position = _c._player.global_position
	_c._set_waiting(true)


func release_waiting() -> void:
	_c._stuck = false
	_c._stall_elapsed = 0.0
	_c._no_route_elapsed = 0.0
	_c._avoidance.reset()
	_c._set_waiting(false)


func _face_player_when_settled() -> void:
	if Vector2(_c.velocity.x, _c.velocity.z).length() > 0.5:
		return
	_c._face_player()


func idle_look(delta: float) -> void:
	_c._look_timer += delta
	if _c._look_timer < _c.idle_look_interval:
		return
	_c._look_timer = 0.0
	_c._look_aside = not _c._look_aside
	if _c._look_aside:
		var aside := _c.global_position + _c.global_basis.x * 2.0
		_c._actor.face_towards(aside)
	else:
		_c._face_player()
