class_name PointerNavApproach
extends RefCounted
## Static spatial-approach and ground-probe helpers for `PointerNavigator`.
## Finds walkable, line-of-sight approach spots around interactables and samples
## floor height/normals for world cues.


static func find_approach_spot(
	player: PlayerController,
	interaction: InteractionController,
	target: Interactable,
	ring_fractions: PackedFloat32Array,
	ring_samples: int,
) -> Variant:
	if not is_instance_valid(target) or player == null or interaction == null:
		return null
	var map := player.navigation_agent.get_navigation_map()
	if not NavMapUtil.has_geometry(map):
		return null
	var origin := target.global_position
	var reach := maxf(interaction.max_distance - player.arrival_radius - 0.05, 0.45)
	var best: Vector3 = Vector3.ZERO
	var best_cost := INF
	for fraction: float in ring_fractions:
		var radius: float = clampf(interaction.max_distance * fraction, 0.45, reach)
		for index in ring_samples:
			var angle := TAU * float(index) / float(ring_samples)
			var candidate := origin + Vector3(cos(angle) * radius, 0.0, sin(angle) * radius)
			var snapped := NavigationServer3D.map_get_closest_point(map, candidate)
			if Vector2(snapped.x - candidate.x, snapped.z - candidate.z).length() > 0.6:
				continue
			var target_gap := Vector2(snapped.x - origin.x, snapped.z - origin.z).length()
			if target_gap < 0.35 or target_gap > reach:
				continue
			var player_gap := Vector2(
				snapped.x - player.global_position.x, snapped.z - player.global_position.z
			).length()
			if player_gap <= player.arrival_radius:
				continue
			var floor_y := snapped.y
			var path := NavigationServer3D.map_get_path(
				map, player.global_position, Vector3(snapped.x, floor_y + 0.05, snapped.z), true
			)
			if path.size() < 2 or path[-1].distance_to(snapped) > 0.25:
				continue
			if not interaction.is_in_reach_at(snapped, target):
				continue
			if not interaction.has_line_of_sight_from(
				Vector3(snapped.x, floor_y + interaction.eye_height, snapped.z), target
			):
				continue
			var cost := path_length(path)
			if cost < best_cost:
				best_cost = cost
				best = Vector3(snapped.x, floor_y, snapped.z)
	return null if best_cost == INF else best


static func path_length(path: PackedVector3Array) -> float:
	var total := 0.0
	for index in range(1, path.size()):
		total += Vector2(
			path[index].x - path[index - 1].x, path[index].z - path[index - 1].z
		).length()
	return total


static func ground_point_under(
	player: PlayerController, point: Vector3, ground_mask: int, probe_depth: float
) -> Vector3:
	if player == null:
		return point
	var world := player.get_world_3d()
	if world == null or world.direct_space_state == null:
		return point
	var query := PhysicsRayQueryParameters3D.create(
		point + Vector3.UP * 0.3, point + Vector3.DOWN * probe_depth, ground_mask
	)
	query.collide_with_bodies = true
	query.collide_with_areas = false
	query.exclude = [player.get_rid()]
	var hit := world.direct_space_state.intersect_ray(query)
	if hit.is_empty():
		return point
	return hit.get("position", point)


static func ground_normal_at(player: PlayerController, point: Vector3, ground_mask: int) -> Vector3:
	if player == null:
		return Vector3.UP
	var world := player.get_world_3d()
	if world == null:
		return Vector3.UP
	var space := world.direct_space_state
	if space == null:
		return Vector3.UP
	var query := PhysicsRayQueryParameters3D.create(
		point + Vector3.UP * 0.6, point + Vector3.DOWN * 0.6, ground_mask
	)
	query.collide_with_bodies = true
	query.collide_with_areas = false
	query.exclude = [player.get_rid()]
	var hit := space.intersect_ray(query)
	if hit.is_empty():
		return Vector3.UP
	var normal: Vector3 = hit.get("normal", Vector3.UP)
	if normal.length_squared() <= 0.0001:
		return Vector3.UP
	return normal
