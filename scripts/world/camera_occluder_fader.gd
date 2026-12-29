class_name CameraOccluderFader
extends Node3D
## Fades geometry that sits between the camera and the player.
##
## The 2.5D camera is fixed and fairly steep, so a near wall can still cover the
## player when they walk up to it. Anything in the `camera_occluder` group is
## dithered out while it blocks the view and restored afterwards, which keeps
## navigation readable without moving the camera.
##
## **How the fade is drawn (issue #115, classroom art regression).** Exactly one
## renderer owns opacity. Forward+ supports `GeometryInstance3D.transparency` directly;
## multiplying a material's alpha by the same fade made a requested 18% wall only 3.24%
## opaque (confirmed by tests/classroom_wall_render_test.gd on real frames). Forward+
## therefore leaves all authored materials alone. Mobile and Compatibility ignore instance
## transparency, so they still need alpha-blended copies whose alpha follows the fade
## (`_apply_fade`), restored to the exact resources when the wall clears. Standard and ORM
## materials duplicate with an alpha-blended copy; a spatial ShaderMaterial duplicates with
## the same shader plus an injected `wis_fade_alpha` uniform multiplied into ALPHA at the
## end of `fragment()` (issue #471: the restroom wear, site interior and other ink walls
## are ShaderMaterials and must not stay black on those renderers). A material that is
## neither - no material, a canvas shader - cannot fade, and the fader says so with a
## `push_warning` naming the node, the material and the renderer instead of passing over
## it in silence. The copies' alpha pass writes no depth, and InteractionController/outline
## masks see the same relief. On those two renderers Forward+ can instance-fade those too.
## `material_overlay`, ray selection, fade speed and collision are unchanged. Do not
## replace this renderer distinction with unconditional alpha copies.
##
## **What is faded (issue #115).** Two rays: camera to the target's eye, and camera to the
## point the target faces, `facing_reach` ahead at the same height. The second one is there
## because interaction now asks the camera too: an object is only usable while the camera
## can see it (`InteractionController.is_seen_by_camera`). Standing in front of the
## classroom timetable, the first ray passes the south wall through the door gap and that
## wall stayed opaque, hiding the sheet the player was facing; the facing ray crosses the
## wall and fades it. The facing comes from the target if it reports one
## (`get_facing_direction`), or else from what the target itself follows through its
## `target_path` - in the game the fader's target is the `CameraRig`, which follows the
## player. With no facing there is no second ray. Both rays skip that actor's own body.
##
## **What counts as one obstruction (a seam).** The walls of a room are separate bodies,
## so a ray that crosses the line where two of them meet hits one of them this tick and
## the other one the next tick. Fading one and restoring the other is what made the seam
## pulse: the player never moved, but the wall in front of them went from see-through to
## opaque and back, once per handover - and with a slow handover, once per half second.
##
## The fix is to make the seam one obstruction, not to lengthen a timer. Two bodies that
## share a flat face and touch along it are one wall (`_continues_box`), so the wall the
## ray hit brings its neighbour with it: both fade, and both come back together. The
## grace below still covers the other case: a ray that finds nothing at all for a tick,
## because the player is standing in a doorway.

@export var target_path: NodePath = ^"../.."
@export var occluder_group: StringName = &"camera_occluder"
@export var faded_transparency: float = 0.82
@export var fade_speed: float = 6.0
## Height on the target the camera should still see.
## Aligned with `CameraRig.target_height` (0.9 m) so occlusion rays and camera aim
## target the exact same eye point (issue #562).
@export var target_eye_height: float = 0.9
## How far ahead of the target its facing ray aims. 0 turns the facing ray off.
@export var facing_reach: float = 0.9
## How far apart two wall bodies may be and still count as one wall. A room's wall is
## often two bodies that meet at a seam, and the slop of authoring is not zero. The
## seam is only a seam when the two bodies share a flat face and touch along it.
@export_range(0.0, 0.2, 0.01) var seam_tolerance: float = 0.05

@onready var _camera: Camera3D = get_parent() as Camera3D

var _target: Node3D = null
## Who the facing comes from: the target, or what it follows (resolved once, lazily).
var _actor: Node = null
var _actor_resolved := false
## Stall restoration briefly at seams. A ray that grazes the gap between two walls
## finds nothing at all for a tick, and the walls around it must not restore in that
## tick. A ray that alternates between two walls that meet is covered by the seam
## grouping above, not by this.
const CLEAR_GRACE_SECONDS := 0.10
## The corners of a box, used to work out where a collision shape sits in the world.
const _BOX_CORNERS := [
	Vector3(-1, -1, -1),
	Vector3(1, -1, -1),
	Vector3(-1, 1, -1),
	Vector3(1, 1, -1),
	Vector3(-1, -1, 1),
	Vector3(1, -1, 1),
	Vector3(-1, 1, 1),
	Vector3(1, 1, 1),
]
## Occluder root -> seconds left before it can restore, kept only until fully opaque.
var _release_in: Dictionary = {}
## Occluder root -> the walls that continue it, worked out once per physics tick.
var _partners_memo: Dictionary = {}
## Geometry -> {"override": its authored material_override, "surfaces": its authored
## surface override materials, "copies": the alpha-blended copies drawn instead}, for
## every piece whose materials are currently swapped.
var _swapped: Dictionary = {}
## Geometry already told it cannot fade (once each, so a route of opaque walls is loud
## but not a flood).
var _warned_opaque: Dictionary = {}
## How many pieces this fader could not copy for fading. A test reads it to prove an
## unfadeable wall is reported, not passed over in silence (#471).
var unfaded_count := 0
## Rendering method is fixed for the lifetime of the process.
var _uses_instance_fade := false


func _ready() -> void:
	_uses_instance_fade = RenderingServer.get_current_rendering_method() == "forward_plus"
	# Before the player's InteractionController in every physics tick: it asks whether the
	# camera sees an object through these walls (#115), and it should get the answer the
	# frame about to be rendered shows, not last tick's. The cost is that the fade itself
	# follows the camera a tick late, which an 8-frame fade hides.
	process_physics_priority = -1
	_target = get_node_or_null(target_path) as Node3D
	if _target == null:
		push_error("CameraOccluderFader: target_path '%s' did not resolve." % target_path)
		set_physics_process(false)


func _physics_process(delta: float) -> void:
	if _target == null or _camera == null:
		return
	var space := _camera.get_world_3d().direct_space_state
	if space == null:
		return
	_partners_memo.clear()
	var eye := _target.global_position + Vector3(0.0, target_eye_height, 0.0)
	var own := _facing_actor() as CollisionObject3D
	var blockers: Array[Node] = []
	blockers.append_array(_occluders_along(space, eye, own))
	var facing := _target_facing()
	if facing != Vector3.ZERO:
		blockers.append_array(_occluders_along(space, eye + facing * facing_reach, own))
	# A camera focus (`CameraRig.focus_on`) centres the rig between the player and what
	# they are using, so the rig is no longer where the player is: the player's own eye
	# gets a ray too, or a wall behind them could hide them for the whole conversation.
	var followed := _focused_body()
	if followed != null:
		blockers.append_array(
			_occluders_along(
				space, followed.global_position + Vector3(0.0, target_eye_height, 0.0), own
			)
		)

	# A close-up of a wall may still send the leading ray through it. That wall is
	# the shot's background, not an obstruction. Other blockers fade as usual, and so
	# does the rest of the wall the backdrop belongs to: fading half of a wall would
	# draw the very seam this fader exists to hide.
	var rig := _target as CameraRig
	var backdrop := rig.get_insert_backdrop() if rig != null else null
	var solid: Array[Node] = []
	if backdrop != null:
		solid.append(backdrop)
		solid.append_array(_seam_partners(space, backdrop, own))
	for blocker in blockers:
		if blocker != null and not solid.has(blocker):
			_release_in[blocker] = CLEAR_GRACE_SECONDS
	for node in solid:
		if _release_in.has(node):
			_release_in[node] = 0.0
	_update_materials(delta)


## The body the rig follows, while a camera focus has moved the rig off it; else null.
func _focused_body() -> Node3D:
	var rig := _target as CameraRig
	if rig == null or rig.get_focus_weight() <= 0.0:
		return null
	return rig.get_target()


## The occluders between the camera and `to`: every wall the ray meets on the way, and
## the walls that continue each of them.
##
## The ray alone is not enough, in two ways. Two walls that meet at a seam are separate
## bodies, so a ray that crosses the seam jitters between them - one tick it hits the
## west one, the next the east one. Fading one and restoring the other is what made the
## seam pulse, so the wall that was hit brings its neighbour along.
##
## And one hit is not the whole sightline: a stair flight or a stack of slabs is several
## bodies, and stopping at the first one leaves the rest of the mass on screen (#471).
## The ray therefore walks on from each hit, skipping colliders that have no occluder
## root (furniture, floors) instead of giving up on them, until it reaches its end.
const MAX_SIGHTLINE_PIECES := 8


func _occluders_along(
	space: PhysicsDirectSpaceState3D, to: Vector3, own: CollisionObject3D
) -> Array[Node]:
	var found: Array[Node] = []
	var from: Vector3 = _camera.global_position
	var step: Vector3 = to - from
	if step.length_squared() < 0.000001:
		return found
	var direction := step.normalized()
	var exclude: Array[RID] = []
	if own != null:
		exclude.append(own.get_rid())
	for piece in range(MAX_SIGHTLINE_PIECES):
		var query := PhysicsRayQueryParameters3D.create(from, to)
		query.collide_with_areas = false
		query.collide_with_bodies = true
		query.exclude = exclude
		var hit := space.intersect_ray(query)
		if hit.is_empty():
			break
		var collider := hit.get("collider") as Node
		var root := _find_occluder_root(collider)
		if root != null and not found.has(root):
			found.append(root)
			for partner in _seam_partners(space, root, own):
				if not found.has(partner):
					found.append(partner)
		if collider is CollisionObject3D:
			exclude.append((collider as CollisionObject3D).get_rid())
		var next: Vector3 = hit["position"] + direction * 0.02
		if next.distance_squared_to(from) < 0.00000001:
			break
		from = next
	return found


## The walls that continue `root`'s wall: separate bodies that share its flat face and
## touch it, so the line between them is a seam and not an edge. Fading them one at a
## time is what made the wall in front of the player pulse; together they are one wall
## that fades and comes back as one piece.
func _seam_partners(
	space: PhysicsDirectSpaceState3D, root: Node, own: CollisionObject3D
) -> Array[Node]:
	if _partners_memo.has(root):
		return _partners_memo[root]
	var partners: Array[Node] = []
	var shapes := _box_shapes(root)
	var boxes := _world_boxes(shapes)
	if not boxes.is_empty():
		var candidates: Array[Node] = []
		for shape in shapes:
			for candidate in _bodies_touching(space, shape, own):
				if candidate != root and not candidates.has(candidate):
					candidates.append(candidate)
		for candidate in candidates:
			if _continues_wall(boxes, _world_boxes(_box_shapes(candidate))):
				partners.append(candidate)
	_partners_memo[root] = partners
	return partners


## The occluders whose bodies come within `seam_tolerance` of `shape`'s box. The probe
## is the box grown by that tolerance, so a wall that only touches the hit wall's edge
## is still found; whether it really continues that wall is decided by the boxes.
func _bodies_touching(
	space: PhysicsDirectSpaceState3D, shape: CollisionShape3D, own: CollisionObject3D
) -> Array[Node]:
	var found: Array[Node] = []
	var box := shape.shape as BoxShape3D
	if box == null:
		return found
	var probe := BoxShape3D.new()
	probe.size = box.size + Vector3.ONE * (seam_tolerance * 2.0)
	var query := PhysicsShapeQueryParameters3D.new()
	query.shape = probe
	query.transform = shape.global_transform
	query.collide_with_areas = false
	query.collide_with_bodies = true
	if own != null:
		query.exclude = [own.get_rid()]
	for result: Dictionary in space.intersect_shape(query):
		var root := _find_occluder_root(result.get("collider") as Node)
		if root != null and not found.has(root):
			found.append(root)
	return found


## The box shapes under `node`. A nested occluder is a root of its own and is skipped.
func _box_shapes(node: Node) -> Array[CollisionShape3D]:
	var result: Array[CollisionShape3D] = []
	for child in node.get_children():
		var shape := child as CollisionShape3D
		if shape != null:
			if shape.shape is BoxShape3D:
				result.append(shape)
		elif not child.is_in_group(occluder_group):
			result.append_array(_box_shapes(child))
	return result


## The world boxes of `shapes`.
func _world_boxes(shapes: Array[CollisionShape3D]) -> Array[AABB]:
	var boxes: Array[AABB] = []
	for shape in shapes:
		boxes.append(_world_box(shape))
	return boxes


## The world box of a collision shape: the corners of the box, moved by the shape's
## own transform.
func _world_box(shape: CollisionShape3D) -> AABB:
	var box := shape.shape as BoxShape3D
	if box == null:
		return AABB()
	var half := box.size * 0.5
	var xform := shape.global_transform
	var low := Vector3(INF, INF, INF)
	var high := Vector3(-INF, -INF, -INF)
	for corner: Vector3 in _BOX_CORNERS:
		var point := xform * (half * corner)
		low = low.min(point)
		high = high.max(point)
	return AABB(low, high - low)


## True when one of `other`'s boxes continues one of `own`'s boxes as the same wall.
func _continues_wall(own: Array[AABB], other: Array[AABB]) -> bool:
	for a in own:
		for b in other:
			if _continues_box(a, b):
				return true
	return false


## True when `b` continues `a` as the same wall: the same flat slab of wall, touching
## `a` along the wall's length and sharing length along the other side. A wall that
## meets another at a corner does not qualify - the two are not one surface, and
## fading one of them would draw a line that is really an edge.
func _continues_box(a: AABB, b: AABB) -> bool:
	var thin := _thin_axis(a)
	if thin != _thin_axis(b):
		return false
	# The same slab: both boxes have the same two faces along the thin axis.
	if absf(a.position[thin] - b.position[thin]) > seam_tolerance:
		return false
	if absf(a.end[thin] - b.end[thin]) > seam_tolerance:
		return false
	# Touching along one of the two long axes, sharing length along the other.
	var contact := -1
	var along := -1
	for axis in 3:
		if axis == thin:
			continue
		var gap := maxf(a.position[axis] - b.end[axis], b.position[axis] - a.end[axis])
		if gap > seam_tolerance:
			return false
		if gap >= -seam_tolerance:
			if contact != -1:
				return false
			contact = axis
		else:
			if along != -1:
				return false
			along = axis
	return contact != -1 and along != -1


## The axis a box is thinnest along: the direction the faces of a wall point.
func _thin_axis(box: AABB) -> int:
	var size := box.size
	if size.x <= size.y and size.x <= size.z:
		return 0
	if size.y <= size.z:
		return 1
	return 2


## The target's flat facing, normalised, or zero when it reports none (or facing is off).
func _target_facing() -> Vector3:
	var actor := _facing_actor()
	if facing_reach <= 0.0 or actor == null:
		return Vector3.ZERO
	var facing: Variant = actor.call(&"get_facing_direction")
	if not facing is Vector3:
		return Vector3.ZERO
	var flat: Vector3 = facing
	flat.y = 0.0
	if flat.length_squared() <= 0.0001:
		return Vector3.ZERO
	return flat.normalized()


## The node that reports the facing: the target, or the node the target follows through
## its own `target_path` (the camera rig's player). Null when neither reports one.
func _facing_actor() -> Node:
	if _actor_resolved and (_actor == null or is_instance_valid(_actor)):
		return _actor
	_actor_resolved = true
	_actor = null
	if _target.has_method(&"get_facing_direction"):
		_actor = _target
		return _actor
	var followed: Variant = _target.get(&"target_path")
	if followed is NodePath:
		var path: NodePath = followed
		var node: Node = null
		if not path.is_empty():
			node = _target.get_node_or_null(path)
		if node != null and node.has_method(&"get_facing_direction"):
			_actor = node
	return _actor


func _find_occluder_root(node: Node) -> Node:
	var current := node
	while current != null:
		if current.is_in_group(occluder_group):
			return current
		current = current.get_parent()
	return null


func _update_materials(delta: float) -> void:
	var step := fade_speed * delta
	for key: Variant in _release_in.keys():
		if not is_instance_valid(key) or not key.is_inside_tree():
			_release_in.erase(key)
			continue
		var remaining := float(_release_in[key])
		var target := faded_transparency if remaining > 0.0 else 0.0
		var settled := true
		for geometry in _collect_geometry(key):
			geometry.transparency = move_toward(geometry.transparency, target, step)
			_apply_fade(geometry)
			settled = settled and geometry.transparency <= 0.0
		if target <= 0.0 and settled:
			_release_in.erase(key)
		else:
			_release_in[key] = maxf(0.0, remaining - delta)
	# Anything freed while swapped (a location swap) is forgotten, not restored.
	for key: Variant in _swapped.keys():
		if not is_instance_valid(key):
			_swapped.erase(key)


## Material-alpha fallback only where instance transparency is not drawn.
## Forward+ must not multiply both opacity paths. At 0 restore exact resources.
func _apply_fade(geometry: GeometryInstance3D) -> void:
	if _uses_instance_fade or geometry.transparency <= 0.0:
		_restore(geometry)
		return
	var alpha := clampf(1.0 - geometry.transparency, 0.0, 1.0)
	if not _swapped.has(geometry):
		_swap(geometry)
	var entry: Dictionary = _swapped.get(geometry, {})
	for copy: Variant in entry.get("copies", []):
		_drive_fade(copy as Material, alpha)


## The fade on `material` and on every faded `next_pass` behind it. The ink
## outline rides the wall's own copy chain: left at full strength it painted the
## faded wall black on Compatibility - the owner's symptom (#471). A material
## that is not one of this fader's copies stops the walk, so an authored
## resource can never be mutated past its restore.
func _drive_fade(material: Material, alpha: float) -> void:
	var current := material
	while current != null:
		var base := current as BaseMaterial3D
		if base != null:
			if not base.has_meta(&"authored_alpha"):
				return
			var colour := base.albedo_color
			colour.a = alpha * float(base.get_meta(&"authored_alpha", 1.0))
			base.albedo_color = colour
		else:
			var shaded := current as ShaderMaterial
			if shaded == null or not shaded.has_meta(&"wis_fade_copy"):
				return
			shaded.set_shader_parameter(&"wis_fade_alpha", alpha)
		current = current.next_pass


func _swap(geometry: GeometryInstance3D) -> void:
	var entry := {"override": geometry.material_override, "surfaces": [], "copies": []}
	var copies: Array = entry["copies"]
	if geometry.material_override != null:
		var copy := OccluderFadeCopies.capable_copy(geometry.material_override)
		if copy != null:
			geometry.material_override = copy
			copies.append(copy)
		else:
			_warn_opaque(geometry, geometry.material_override)
	else:
		var mesh := geometry as MeshInstance3D
		if mesh != null and mesh.mesh != null:
			var surfaces: Array = entry["surfaces"]
			for index in mesh.get_surface_override_material_count():
				surfaces.append(mesh.get_surface_override_material(index))
				var active := mesh.get_active_material(index)
				var copy := OccluderFadeCopies.capable_copy(active)
				if copy != null:
					mesh.set_surface_override_material(index, copy)
					copies.append(copy)
				else:
					_warn_opaque(geometry, active)
	_swapped[geometry] = entry


## Say out loud that `geometry` will not fade under this renderer, once. A wall that
## stays opaque is the failure the owner reported; it must not also be silent (#471).
func _warn_opaque(geometry: GeometryInstance3D, material: Material) -> void:
	if _warned_opaque.has(geometry):
		return
	_warned_opaque[geometry] = true
	# Counted as well as warned: a test reads `unfaded_count` to prove the wall was
	# reported, not passed over in silence (#471).
	unfaded_count += 1
	var kind := "no material" if material == null else material.get_class()
	push_warning(
		(
			"CameraOccluderFader: %s between the camera and the player stays opaque: %s cannot fade under %s (#471)."
			% [str(geometry.get_path()), kind, RenderingServer.get_current_rendering_method()]
		)
	)


func _restore(geometry: GeometryInstance3D) -> void:
	if not _swapped.has(geometry):
		return
	var entry: Dictionary = _swapped[geometry]
	_swapped.erase(geometry)
	if not is_instance_valid(geometry):
		return
	geometry.material_override = entry["override"] as Material
	var mesh := geometry as MeshInstance3D
	var surfaces: Array = entry["surfaces"]
	if mesh != null:
		for index in mini(surfaces.size(), mesh.get_surface_override_material_count()):
			mesh.set_surface_override_material(index, surfaces[index] as Material)


## Every piece drawn under `node`, internal children excluded: the outline overlay's key
## twins are internal children of the meshes they copy, and a twin's material is the
## outline's, not the fader's to swap.
func _collect_geometry(node: Node) -> Array[GeometryInstance3D]:
	var result: Array[GeometryInstance3D] = []
	_collect_into(node, result)
	return result


func _collect_into(node: Node, result: Array[GeometryInstance3D]) -> void:
	var geometry := node as GeometryInstance3D
	if geometry != null:
		result.append(geometry)
	for child in node.get_children():
		_collect_into(child, result)
