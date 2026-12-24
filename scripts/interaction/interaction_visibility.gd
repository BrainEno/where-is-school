class_name InteractionVisibility
extends RefCounted
## Camera visibility, screen-ray depth testing, and line-of-sight probes for
## InteractionController. Keeps 3D physics raycasting and depth-writing checks out of
## the targeting state machine.

const CAMERA_DEPTH_TOLERANCE := 0.04
const CAMERA_SEE_THROUGH_LIMIT := 8


static func is_drawn_at_screen_ray(
	owner: Node,
	player: Node3D,
	occluder_mask: int,
	from: Vector3,
	direction: Vector3,
	candidate: Interactable
) -> bool:
	if not InteractionController.is_live_target(candidate) or player == null or occluder_mask == 0:
		return InteractionController.is_live_target(candidate)
	var meshes := candidate.get_outline_meshes()
	if meshes.is_empty():
		return true
	var world := player.get_world_3d()
	var space := world.direct_space_state if world != null else null
	if space == null:
		return true
	var camera := owner.get_viewport().get_camera_3d() if owner.is_inside_tree() else null
	var cull_mask := camera.cull_mask if camera != null else 0xFFFFF
	var any_in_cull_mask := false
	for mesh: GeometryInstance3D in meshes:
		if (mesh.layers & cull_mask) != 0:
			any_in_cull_mask = true
			break
	if not any_in_cull_mask:
		return false
	var own := screen_pick_bodies(player, candidate, meshes)
	var none: Array[RID] = []
	var see_through := func(body: CollisionObject3D) -> bool:
		return not draws_opaque(body, cull_mask)
	var ray := direction.normalized()
	var entry := nearest_box_entry(from, ray, meshes)
	if entry >= 0.0:
		return probe_is_clear(
			space, occluder_mask, from,
			from + ray * maxf(entry - CAMERA_DEPTH_TOLERANCE, 0.0), own, none, see_through
		)
	return any_box_in_view(space, occluder_mask, from, meshes, own, see_through)


static func is_seen_by_camera(
	owner: Node,
	player: Node3D,
	occluder_mask: int,
	candidate: Interactable
) -> bool:
	if not InteractionController.is_live_target(candidate):
		return false
	var camera := owner.get_viewport().get_camera_3d() if owner.is_inside_tree() else null
	if camera == null or player == null or occluder_mask == 0:
		return true
	var meshes := candidate.get_outline_meshes()
	if meshes.is_empty():
		return true
	var world := player.get_world_3d()
	var space := world.direct_space_state if world != null else null
	if space == null:
		return true
	var cull_mask := camera.cull_mask
	var see_through := func(body: CollisionObject3D) -> bool:
		return not draws_opaque(body, cull_mask)
	return any_box_in_view(
		space, occluder_mask, camera.global_position, meshes,
		screen_pick_bodies(player, candidate, meshes), see_through
	)


static func has_line_of_sight_from(
	player: Node3D,
	occluder_mask: int,
	from: Vector3,
	candidate: Interactable
) -> bool:
	if not InteractionController.is_live_target(candidate):
		return false
	if player == null or occluder_mask == 0:
		return true
	var world := player.get_world_3d()
	if world == null:
		return true
	var space := world.direct_space_state
	if space == null:
		return true
	var allowed: Array[RID] = candidate.get_support_rids()
	var excluded: Array[RID] = []
	var player_body := player as CollisionObject3D
	if player_body != null:
		excluded.append(player_body.get_rid())
	var probes: Array[Vector3] = [
		candidate.global_position + Vector3.UP * 0.35,
		candidate.global_position + Vector3.UP * 0.05,
		Vector3(candidate.global_position.x, from.y, candidate.global_position.z),
	]
	for probe in probes:
		if probe_is_clear(space, occluder_mask, from, probe, allowed, excluded):
			return true
	return false


static func screen_pick_bodies(
	player: Node3D,
	candidate: Interactable,
	meshes: Array[GeometryInstance3D]
) -> Array[RID]:
	var own := bodies_owning(meshes)
	var sitter := player as CollisionObject3D
	if sitter != null and candidate.is_occupied_by(sitter):
		own.append(sitter.get_rid())
	return own


static func any_box_in_view(
	space: PhysicsDirectSpaceState3D,
	occluder_mask: int,
	from: Vector3,
	meshes: Array[GeometryInstance3D],
	own: Array[RID],
	see_through: Callable
) -> bool:
	for mesh in meshes:
		var box := mesh.get_aabb().grow(Interactable.PICK_PADDING)
		var points: Array[Vector3] = [box.get_center()]
		for corner in 8:
			points.append(box.get_center().lerp(box.get_endpoint(corner), 0.9))
		for point in points:
			var toward := mesh.global_transform * point - from
			if toward.length_squared() <= 0.000001:
				return true
			var aim := toward.normalized()
			var only: Array[GeometryInstance3D] = [mesh]
			var reach := nearest_box_entry(from, aim, only)
			if reach < 0.0:
				continue
			var none: Array[RID] = []
			if probe_is_clear(
				space, occluder_mask, from,
				from + aim * maxf(reach - CAMERA_DEPTH_TOLERANCE, 0.0), own, none, see_through
			):
				return true
	return false


static func nearest_box_entry(from: Vector3, ray: Vector3, meshes: Array[GeometryInstance3D]) -> float:
	var best := -1.0
	for mesh in meshes:
		if not is_instance_valid(mesh) or not mesh.is_inside_tree():
			continue
		var box := mesh.get_aabb().grow(Interactable.PICK_PADDING)
		var to_local := mesh.global_transform.affine_inverse()
		var local_from := to_local * from
		var local_ray := to_local.basis * ray
		var near := 0.0
		var far := INF
		var missed := false
		for axis in 3:
			var low := box.position[axis]
			var high := box.end[axis]
			if absf(local_ray[axis]) < 0.0000001:
				if local_from[axis] < low or local_from[axis] > high:
					missed = true
					break
				continue
			var t1 := (low - local_from[axis]) / local_ray[axis]
			var t2 := (high - local_from[axis]) / local_ray[axis]
			near = maxf(near, minf(t1, t2))
			far = minf(far, maxf(t1, t2))
			if near > far:
				missed = true
				break
		if missed:
			continue
		if best < 0.0 or near < best:
			best = near
	return best


static func bodies_owning(meshes: Array[GeometryInstance3D]) -> Array[RID]:
	var rids: Array[RID] = []
	for mesh in meshes:
		var node: Node = mesh
		while node != null:
			var body := node as CollisionObject3D
			if body != null and not (body is Area3D):
				if not rids.has(body.get_rid()):
					rids.append(body.get_rid())
				break
			node = node.get_parent()
	return rids


static func draws_opaque(body: CollisionObject3D, cull_mask: int) -> bool:
	var nodes: Array[Node] = [body]
	var index := 0
	while index < nodes.size():
		var node := nodes[index]
		index += 1
		nodes.append_array(node.get_children())
		var geometry := node as GeometryInstance3D
		if geometry == null or not geometry.is_visible_in_tree():
			continue
		if (geometry.layers & cull_mask) == 0:
			continue
		if geometry.transparency > 0.0 and instance_transparency_drawn():
			continue
		if writes_depth(geometry):
			return true
	return false


static func writes_depth(geometry: GeometryInstance3D) -> bool:
	if geometry.material_override != null:
		return not is_alpha_blended(geometry.material_override)
	var mesh := geometry as MeshInstance3D
	if mesh == null or mesh.mesh == null:
		return true
	for surface in mesh.get_surface_override_material_count():
		if not is_alpha_blended(mesh.get_active_material(surface)):
			return true
	return false


static func is_alpha_blended(material: Material) -> bool:
	var base := material as BaseMaterial3D
	if base == null:
		return false
	return base.transparency == BaseMaterial3D.TRANSPARENCY_ALPHA \
		and base.depth_draw_mode != BaseMaterial3D.DEPTH_DRAW_ALWAYS


static func instance_transparency_drawn() -> bool:
	return RenderingServer.get_current_rendering_method() == "forward_plus"


static func probe_is_clear(
	space: PhysicsDirectSpaceState3D,
	occluder_mask: int,
	from: Vector3,
	to: Vector3,
	allowed: Array[RID],
	excluded: Array[RID],
	see_through: Callable = Callable()
) -> bool:
	var skipped: Array[RID] = []
	var limit := allowed.size() + 1
	if see_through.is_valid():
		limit += CAMERA_SEE_THROUGH_LIMIT
	for _attempt in limit:
		var query := PhysicsRayQueryParameters3D.create(from, to, occluder_mask)
		query.exclude = excluded + skipped
		query.collide_with_areas = false
		query.collide_with_bodies = true
		var hit := space.intersect_ray(query)
		if hit.is_empty():
			return true
		var body := hit.get("collider") as CollisionObject3D
		if body == null:
			return false
		var rid := body.get_rid()
		if not allowed.has(rid) and not (see_through.is_valid() and see_through.call(body)):
			return false
		skipped.append(rid)
	return false
