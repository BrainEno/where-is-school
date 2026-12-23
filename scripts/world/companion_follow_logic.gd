class_name CompanionFollowLogic
extends RefCounted
## Stateless steering, yield, and visibility helpers for CompanionController.


static func yield_to_approacher(
	companion: CompanionController,
	player: Node3D,
	avoidance_enabled: bool,
	yield_distance: float,
	closing_speed: float,
	contact_distance: float,
	steer_fn: Callable,
	delta: float
) -> Vector3:
	if not avoidance_enabled or player == null:
		return Vector3.ZERO
	var player_body := player as CharacterBody3D
	if player_body == null:
		return Vector3.ZERO
	var away := companion.global_position - player_body.global_position
	away.y = 0.0
	var separation := away.length()
	if separation <= 0.001 or separation > yield_distance:
		return Vector3.ZERO
	var towards := away / separation
	if player_body.velocity.dot(towards) < closing_speed and separation > contact_distance:
		return Vector3.ZERO
	var step: Vector3 = steer_fn.call(towards, delta)
	if step.length_squared() <= 0.0001:
		return Vector3.ZERO
	return step


static func should_resume(
	catching_up: bool,
	player: Node3D,
	stuck: bool,
	distance: float,
	follow_distance: float,
	give_up_distance: float,
	stuck_player_position: Vector3,
	resume_move_distance: float
) -> bool:
	if catching_up:
		return true
	if player == null:
		return false
	if not stuck:
		return distance <= follow_distance
	if distance > give_up_distance:
		return false
	return player.global_position.distance_to(stuck_player_position) > resume_move_distance


static func compute_route_length(route: PackedVector3Array) -> float:
	var total := 0.0
	for index in range(1, route.size()):
		total += Vector2(
			route[index].x - route[index - 1].x, route[index].z - route[index - 1].z
		).length()
	return total


static func compute_behind_spot(
	host: LocationHost,
	player: Node3D,
	stop_distance: float
) -> Vector3:
	var back := player.global_basis.z
	back.y = 0.0
	if back.length_squared() <= 0.0001:
		back = Vector3.BACK
	var spot := CompanionNavigation.pick_standing_spot(host, player, back.normalized(), stop_distance)
	spot.y = player.global_position.y
	return spot


static func should_show_companion(
	owner: Node,
	joined: bool,
	npc_id: StringName,
	location: LocationRoot
) -> bool:
	var game_state := owner.get_node_or_null(^"/root/GameState")
	var fell_from_curtain := StoryFlags.has_curtain_landing(game_state)
	var authored := location.find_actor(npc_id) if location != null else null
	return joined and not fell_from_curtain and authored == null
