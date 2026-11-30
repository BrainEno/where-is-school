class_name InteractionController
extends Node
## Finds the best interaction target near the player and forwards the player's
## intent. Owns no UI and no narrative logic.
##
## Two ways to pick a target, one of them always wins the same way:
##
## 1. **The pointer.** If the mouse is over an interactable that is close enough,
##    not behind a wall, and drawn at that pixel (`is_drawn_at_screen_ray`), that
##    object is the target, whatever the player is facing. A pointer is an explicit
##    statement of intent.
## 2. **Facing.** Otherwise the object in front of the player and nearest to them
##    wins, so two props in the same aisle do not produce a flickering prompt. It has
##    to be in sight of the player's eye and drawn somewhere on screen
##    (`is_seen_by_camera`): what has no outline gets no prompt.
##
## To stop the prompt blinking at the edge of a prop, a pointer pick has to hold
## still for `mouse_hold_frames` frames before it takes over from a different
## target. Nothing else about the two paths differs: both end in the same
## `_set_current`, the same highlight, and the same E/`request_activation` call,
## so what the cue shows is what the key uses.

const MobileLayout := preload("res://scripts/ui/mobile_layout.gd")

signal target_changed(interactable: Interactable)

## Re-emits `target_changed` with whatever the pointer or facing resolves now. The
## opening's flag handler defers to this after a story flag changes, so a stage swap
## (a `FlagBoundInspection`, an exit that opens) has already applied before the
## prompt is re-read - one shared refresh path instead of a second copy of it.
func refresh_target() -> void:
	target_changed.emit(_current)


signal activation_requested(interactable: Interactable)

## How many see-through bodies (a wall the camera has faded, a collider with nothing drawn)
## one camera ray may pass before it gives up. Bounded so a room full of glass cannot spin
## the pointer; past the limit the object counts as hidden.
const CAMERA_SEE_THROUGH_LIMIT := 6
## How far in front of the object's drawn surface a body may stand and still not hide it.
## The pick boxes the comparison uses are already `Interactable.PICK_PADDING` larger than
## the meshes, so this only absorbs a coplanar surface, the way the outline mask's own key
## pull does.
const CAMERA_DEPTH_TOLERANCE := 0.01
## Bound overlapping hotspots while still looking beyond their anchor spheres.
const POINTER_CANDIDATE_LIMIT := 64
## A marked object (`Interactable.CueStyle.MARKER` or `TALK`: things to look at, people) is found by
## the pointer on the object - its pick boxes - and otherwise only this close to its anchor.
## Its proximity sphere (a metre or more) is no pointer target: that halo is what turned a
## click on the floor beside a window into a hop at the window (round 24).
const MARKER_ANCHOR_PICK_RADIUS := 0.18

@export var player_path: NodePath = ^".."
@export var sensor_path: NodePath = ^"../InteractionSensor"
@export var max_distance: float = 2.4
## How strongly facing direction outweighs raw distance when ranking targets.
@export var facing_weight: float = 0.9
## Physics layers that can hide an interactable: world colliders and visible navigation-only
## stair blocks. Invisible bake-only treads use layer 5 and must not block sight.
@export_flags_3d_physics var occluder_mask: int = 9
## Eyeball height used for the line-of-sight probe.
@export var eye_height: float = 1.1
## Whether the mouse can pick a target. Turning this off leaves facing-only
## targeting, which is what the headless tests for the old behaviour assume.
@export var mouse_targeting: bool = true
## Frames a new pointer pick must survive before it replaces a different target.
## One frame is ~16 ms: enough to swallow a jitter at a prop's edge, invisible to
## a player who means to point at something.
@export var mouse_hold_frames: int = 1

var _player: Node3D = null
var _sensor: Area3D = null
var _current: Interactable = null
var _enabled: bool = true
var _highlighted: Interactable = null
## A pointer pick that has not yet been adopted, and how many frames it has held.
var _mouse_pending: Interactable = null
var _mouse_pending_frames: int = 0
## Test seam: a pinned pointer position, used instead of the real cursor. Headless
## runs have no cursor, and the capture run uses the real one, so this exists only
## so a headless test can ask the same question the mouse asks.
var _mouse_override := Vector2.ZERO
var _has_mouse_override := false
## Counts completed target scans. Diagnostics only: it proves the scan is alive.
var _scan_count: int = 0


func _ready() -> void:
	_player = get_node_or_null(player_path) as Node3D
	if _player == null:
		push_error("InteractionController: player_path '%s' did not resolve." % player_path)
	_sensor = get_node_or_null(sensor_path) as Area3D
	if _sensor == null:
		push_error("InteractionController: sensor_path '%s' did not resolve." % sensor_path)
	set_process_input(false)


func set_enabled(enabled: bool) -> void:
	_enabled = enabled
	if enabled:
		set_process_input(true)
	else:
		set_process_input(false)
		_set_current(null)


func is_enabled() -> bool:
	return _enabled


func get_scan_count() -> int:
	return _scan_count


func get_current_target() -> Interactable:
	return _current


## Every interactable currently marked as the target (there is at most one, and it
## is the same node `get_current_target` returns). Kept as a helper so a test can
## assert the cue and the key cannot drift apart.
func get_highlighted() -> Interactable:
	return _highlighted


func _physics_process(_delta: float) -> void:
	if not _enabled or _player == null or _sensor == null:
		_set_current(null)
		return
	# A location swap frees the old props; never hold a dangling target.
	if _current != null and not is_instance_valid(_current):
		_set_current(null)
	if _highlighted != null and not is_instance_valid(_highlighted):
		_set_highlighted(null)
	_set_current(_resolve_target())
	_scan_count += 1


## The screen-space ray ask: which interactable is under this point, if any?
## Public so a test (and the capture run) can ask the exact question the mouse
## path asks, without needing a real cursor.
##
## `require_reach` is what separates the two callers: hovering and the E key only care
## about something the player could use right now, while a click may legitimately name
## an object across the room that the character should walk to first.
func get_target_at_screen_position(screen_position: Vector2, require_reach: bool = true) -> Interactable:
	var camera := get_viewport().get_camera_3d() if is_inside_tree() else null
	if camera == null or _player == null:
		return null
	var from := camera.project_ray_origin(screen_position)
	var direction := camera.project_ray_normal(screen_position)
	if direction.length_squared() <= 0.0001:
		return null
	var far_point := from + direction * 60.0
	var space := _player.get_world_3d().direct_space_state if _player.get_world_3d() != null else null
	if space == null:
		return null
	# The first physics hit is often an oversized proximity sphere, not the thing
	# drawn under the cursor. Inspect all overlapping areas and prefer actual mesh
	# bounds; only use an anchor sphere when no drawn target was hit. In particular,
	# a window's sphere must not steal a click on a person in front of it. A marked
	# object's sphere is not used at all, apart from a pinpoint at its anchor.
	var excluded: Array[RID] = []
	var best: Interactable = null
	var best_depth := INF
	var fallback: Interactable = null
	for _attempt in POINTER_CANDIDATE_LIMIT:
		var query := PhysicsRayQueryParameters3D.create(from, far_point, Interactable.INTERACTION_LAYER)
		query.collide_with_areas = true
		query.collide_with_bodies = false
		query.exclude = excluded
		var hit := space.intersect_ray(query)
		if hit.is_empty():
			break
		var passed: RID = hit.get("rid", RID())
		if not passed.is_valid():
			break
		excluded.append(passed)
		var candidate := hit.get("collider") as Interactable
		if candidate == null or not candidate.can_interact():
			continue
		if not is_drawn_at_screen_ray(from, direction, candidate):
			continue
		var ray := direction.normalized()
		var depth := _nearest_box_entry(from, ray, candidate.get_outline_meshes())
		if depth >= 0.0 and depth < best_depth:
			best = candidate
			best_depth = depth
		elif depth < 0.0 and fallback == null and _accepts_anchor_pick(from, ray, candidate):
			fallback = candidate
	var selected := best if best != null else fallback
	# Resolve what the player pointed at before applying reach. Otherwise an
	# out-of-reach person could make hover fall through to a window behind them.
	# A remote click can approach around obstacles; activation still checks sight.
	if selected != null and require_reach:
		if not _in_reach(selected) or not _has_line_of_sight(selected):
			return null
	return selected


## Whether a ray that met `candidate`'s area but none of its drawn boxes may still pick it.
## An outlined object (an exit) keeps its whole sphere; a marked one only a pinpoint around
## its anchor (`MARKER_ANCHOR_PICK_RADIUS`), so an object with nothing to box (a probe, floor
## paint) is still pointable exactly where it is anchored.
func _accepts_anchor_pick(from: Vector3, ray: Vector3, candidate: Interactable) -> bool:
	if not candidate.uses_marker_cue():
		return true
	var offset := candidate.global_position - from
	var along := offset.dot(ray)
	return along > 0.0 and (offset - ray * along).length() <= MARKER_ANCHOR_PICK_RADIUS


## Whether the camera sees `candidate` along this pixel's ray, by the rule the outline mask
## draws with (`OutlineOverlay`): the object counts where it is the nearest *drawn* surface.
##
## The pointer ray itself only meets interaction areas, and an area is not a picture: the
## timetable's anchor sphere pokes out through the back of the classroom wall, so from the
## fixed camera outside that wall the pointer found the sheet while the depth-tested outline,
## correctly, drew nothing (issue #115). The player's eye seeing the object is a different
## question - it is about the character - and stays in `has_line_of_sight_from`.
##
## * On the object (the ray enters one of the boxes around its outline meshes): the ray is
##   cast from the camera to that entry point, and any opaque drawn body in between hides it.
##   Per pixel, so a partly covered object is pointable exactly on its uncovered part.
## * Off the object, on its anchor sphere: it counts while any part of it is in view - a ray
##   to the centre or a corner of one of its boxes reaches the box first.
## * For an occupied chair, the sitter's full-height movement capsule would hide its
##   visible backrest. Count the sitter as part of that support only; the highlight
##   still depth-tests against the actual character mesh.
## * Nothing to draw (no outline meshes): there is no outline to disagree with; true.
##
## What a body may be looked through is the same ray as `_probe_is_clear`, with two
## differences that both come from the renderer rather than from gameplay. A body the camera
## draws see-through - a wall `CameraOccluderFader` has faded (drawn with alpha-blended
## materials, which write no depth; see `_draws_opaque`), or a collider with no visible
## mesh - hides nothing. And the object's own bodies (the ones its outline meshes belong to) never hide it.
## Declared `support_paths` are *not* looked through here: the renderer does not know about
## them, and a wall drawn between the camera and a notice hides it whoever declared what.
func is_drawn_at_screen_ray(from: Vector3, direction: Vector3, candidate: Interactable) -> bool:
	if not is_live_target(candidate) or _player == null or occluder_mask == 0:
		return is_live_target(candidate)
	var meshes := candidate.get_outline_meshes()
	if meshes.is_empty():
		return true
	var world := _player.get_world_3d()
	var space := world.direct_space_state if world != null else null
	if space == null:
		return true
	var camera := get_viewport().get_camera_3d() if is_inside_tree() else null
	var cull_mask := camera.cull_mask if camera != null else 0xFFFFF
	var own := _screen_pick_bodies(candidate, meshes)
	var none: Array[RID] = []
	var see_through := func(body: CollisionObject3D) -> bool:
		return not _draws_opaque(body, cull_mask)
	var ray := direction.normalized()
	var entry := _nearest_box_entry(from, ray, meshes)
	if entry >= 0.0:
		return _probe_is_clear(
			space, from, from + ray * maxf(entry - CAMERA_DEPTH_TOLERANCE, 0.0), own, none, see_through
		)
	return _any_box_in_view(space, from, meshes, own, see_through)


## Whether any part of `candidate` is drawn from the current camera: the facing path's form
## of `is_drawn_at_screen_ray`, with no pixel to ask about. Same rule as the anchor-sphere
## case there - a ray to the centre or a corner of one of its outline boxes reaches the box
## before an opaque drawn body. True when there is no camera or nothing to draw.
func is_seen_by_camera(candidate: Interactable) -> bool:
	if not is_live_target(candidate):
		return false
	var camera := get_viewport().get_camera_3d() if is_inside_tree() else null
	if camera == null or _player == null or occluder_mask == 0:
		return true
	var meshes := candidate.get_outline_meshes()
	if meshes.is_empty():
		return true
	var world := _player.get_world_3d()
	var space := world.direct_space_state if world != null else null
	if space == null:
		return true
	var cull_mask := camera.cull_mask
	var see_through := func(body: CollisionObject3D) -> bool:
		return not _draws_opaque(body, cull_mask)
	return _any_box_in_view(space, camera.global_position, meshes, _screen_pick_bodies(candidate, meshes), see_through)


func _screen_pick_bodies(candidate: Interactable, meshes: Array[GeometryInstance3D]) -> Array[RID]:
	var own := _bodies_owning(meshes)
	var sitter := _player as CollisionObject3D
	if sitter != null and candidate.is_occupied_by(sitter):
		own.append(sitter.get_rid())
	return own


## The anchor-sphere half of `is_drawn_at_screen_ray`: true while a ray from the camera to
## the centre, or to a corner pulled 10% inwards, of any outline box reaches that box before
## an opaque drawn body.
func _any_box_in_view(
	space: PhysicsDirectSpaceState3D,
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
			var reach := _nearest_box_entry(from, aim, only)
			if reach < 0.0:
				continue
			var none: Array[RID] = []
			if _probe_is_clear(
				space, from, from + aim * maxf(reach - CAMERA_DEPTH_TOLERANCE, 0.0), own, none,
				see_through
			):
				return true
	return false


## Distance along `ray` (normalised) to where it first enters any of these meshes' boxes,
## grown by the same padding as the pick boxes; -1 when it misses all of them. Measured in
## each mesh's own frame, so a rotated or scaled mesh is boxed tightly, not by a world AABB.
func _nearest_box_entry(from: Vector3, ray: Vector3, meshes: Array[GeometryInstance3D]) -> float:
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


## The collision bodies the outline meshes belong to: the object's own geometry, which can
## stand in front of its own drawn surface (a collision box a little larger than the model)
## without hiding it.
func _bodies_owning(meshes: Array[GeometryInstance3D]) -> Array[RID]:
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


## Whether the camera draws this body as something that hides what is behind it: at least
## one visible piece under it, on a layer the camera renders, that writes depth.
##
## What writes depth is decided by the material, the way the renderer decides it: an
## alpha-blended `BaseMaterial3D` (`TRANSPARENCY_ALPHA`, depth not forced) is drawn in the
## transparent pass and hides nothing - in the frame and in the outline mask alike. That is
## how `CameraOccluderFader` draws a faded wall. `GeometryInstance3D.transparency` alone
## counts only on Forward+: Mobile and Compatibility ignore it (Godot documentation; a real
## Compatibility frame of the classroom showed a wall at 0.82 fully opaque), and the game
## ships on Compatibility. A `ShaderMaterial`, or a piece with no material, counts as opaque.
## Internal children (the outline's key twins) are not part of what the body draws.
func _draws_opaque(body: CollisionObject3D, cull_mask: int) -> bool:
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
		if geometry.transparency > 0.0 and _instance_transparency_drawn():
			continue
		if _writes_depth(geometry):
			return true
	return false


## True when any material the piece is drawn with writes depth.
func _writes_depth(geometry: GeometryInstance3D) -> bool:
	if geometry.material_override != null:
		return not _is_alpha_blended(geometry.material_override)
	var mesh := geometry as MeshInstance3D
	if mesh == null or mesh.mesh == null:
		return true
	for surface in mesh.get_surface_override_material_count():
		if not _is_alpha_blended(mesh.get_active_material(surface)):
			return true
	return false


static func _is_alpha_blended(material: Material) -> bool:
	var base := material as BaseMaterial3D
	if base == null:
		return false
	return base.transparency == BaseMaterial3D.TRANSPARENCY_ALPHA \
		and base.depth_draw_mode != BaseMaterial3D.DEPTH_DRAW_ALWAYS


## Whether the running renderer draws `GeometryInstance3D.transparency` at all.
static func _instance_transparency_drawn() -> bool:
	return RenderingServer.get_current_rendering_method() == "forward_plus"


## Pins the pointer to a screen position (tests only). The real cursor path is
## unchanged for the game and for the capture run.
func set_mouse_override(screen_position: Vector2) -> void:
	_has_mouse_override = true
	_mouse_override = screen_position


func clear_mouse_override() -> void:
	_has_mouse_override = false


func _find_mouse_target() -> Interactable:
	if not mouse_targeting or not is_inside_tree():
		return null
	if _has_mouse_override:
		return get_target_at_screen_position(_mouse_override)
	if MobileLayout.enabled and InputHint.device(self) == InputHint.DEVICE_TOUCH:
		return null
	if DisplayServer.get_name() == "headless":
		# There is no cursor and no window; the pointer path stays dormant instead
		# of returning a meaningless (0, 0) hit.
		return null
	return get_target_at_screen_position(get_viewport().get_mouse_position())


## Public view of the reach test, used by the pointer navigator before it activates
## something it walked to.
func is_in_reach(candidate: Interactable) -> bool:
	return _in_reach(candidate)


## Public view of the line-of-sight test. Kept as a wrapper so the "can I see it"
## rule has exactly one implementation.
func has_line_of_sight(candidate: Interactable) -> bool:
	return _has_line_of_sight(candidate)


## True when `candidate` is something this controller may still ask about: the object
## exists, it has not left the scene tree, and it can take interaction right now.
##
## A location swap frees the old room's props one frame and instantiates the new room's the
## next. Between those two frames a sensor can still be holding an area that is on its way
## out, and `global_position` on that object is exactly the read that produced
## "previously freed instance" in the log - an unhandled GDScript error inside a test whose
## assertions all passed. The fix is to drop the target, not to catch the error: a dead
## prop cannot be reached, seen or highlighted, so every caller treats it as absent.
## Takes an untyped candidate on purpose: the callers hold a target across frames, and
## passing an already-freed instance to a typed parameter would raise "Trying to cast a
## freed object" before this function got the chance to say it is dead. `is_instance_valid()`
## is the only test that is safe on a freed reference, so it comes first and the cast after.
static func is_live_target(candidate: Variant) -> bool:
	if not is_instance_valid(candidate):
		return false
	var interactable := candidate as Interactable
	if interactable == null:
		return false
	return interactable.is_inside_tree()


func _in_reach(candidate: Interactable) -> bool:
	if _player == null:
		return false
	return is_in_reach_at(_player.global_position, candidate)


## The same reach test measured from an arbitrary point, so a caller looking for
## somewhere to stand can ask "would this spot be close enough?" without moving the
## character to find out.
func is_in_reach_at(from: Vector3, candidate: Interactable) -> bool:
	if not is_live_target(candidate):
		return false
	var offset := candidate.global_position - from
	offset.y = 0.0
	return offset.length() <= max_distance and offset.length() > 0.001


## Pointer first, facing second, with one frame of hysteresis in between.
func _resolve_target() -> Interactable:
	var facing_target := _find_best_target()
	if not is_live_target(facing_target):
		facing_target = null
	if not mouse_targeting:
		return facing_target
	var mouse_target := _find_mouse_target()
	if not is_live_target(mouse_target):
		mouse_target = null
	if mouse_target == null:
		_mouse_pending = null
		_mouse_pending_frames = 0
		return facing_target
	if mouse_target == _current:
		_mouse_pending = null
		_mouse_pending_frames = 0
		return _current
	if _mouse_pending != mouse_target:
		_mouse_pending = mouse_target
		_mouse_pending_frames = 0
	if _mouse_pending_frames < mouse_hold_frames:
		_mouse_pending_frames += 1
		return _current if _current != null and is_instance_valid(_current) else facing_target
	return mouse_target


func _unhandled_input(event: InputEvent) -> void:
	if not _enabled:
		return
	if not event.is_action_pressed("interact"):
		return
	# Held keys repeat; only a fresh press may trigger a new interaction, so the
	# player can let go and press again for the next object.
	if event is InputEventKey and (event as InputEventKey).echo:
		return
	if _current == null or not is_instance_valid(_current):
		return
	get_viewport().set_input_as_handled()
	request_activation(_current)


## The single activation intent path: input, automated tests, and any future
## remapping layer all come through here. The interactable still decides whether
## it can be used, so callers do not need to pre-check.
func request_activation(interactable: Interactable) -> void:
	if not _enabled or interactable == null:
		return
	if not interactable.activate():
		return
	activation_requested.emit(interactable)


func _find_best_target() -> Interactable:
	var best: Interactable = null
	var best_score := INF
	var origin := _player.global_position
	# The actor's own facing, not the node's basis: the player turns its visual
	# pivot and reports the direction separately, so the body itself never rotates.
	var facing := -_player.global_basis.z
	var actor := _actor_with_facing(_player)
	if actor != null:
		facing = actor.get_facing_direction()
	facing.y = 0.0
	if facing.length_squared() <= 0.0001:
		facing = Vector3.FORWARD
	facing = facing.normalized()

	for area: Area3D in _sensor.get_overlapping_areas():
		# The sensor's own list can name an area that was freed or has left the tree since
		# the physics step that filled it; `as` on a freed object is null, which is the test.
		var candidate := area as Interactable
		if not is_live_target(candidate) or not candidate.can_interact():
			continue
		if not _sensor_reaches_anchor(candidate):
			continue
		var offset := candidate.global_position - origin
		offset.y = 0.0
		var distance := offset.length()
		if distance > max_distance or distance <= 0.001:
			continue
		var alignment := facing.dot(offset.normalized())
		if not _has_line_of_sight(candidate):
			continue
		# The same camera question the pointer asks (issue #115): an object the camera sees
		# only through an opaque wall gets no outline, so it gets no prompt and no E either.
		if not is_seen_by_camera(candidate):
			continue
		var score := distance + facing_weight * (1.0 - maxf(alignment, 0.0))
		if score < best_score:
			best_score = score
			best = candidate
	return best


## Proximity is about the object's anchor sphere, as it always was.
##
## An interactable's area also carries pick boxes around the meshes its outline traces
## (`Interactable._build_pick_shapes`), so the pointer finds a door where the door is drawn.
## Those boxes make the area larger, and the sensor overlaps it from farther away; without
## this gate a long fence or a wide shutter would join the facing candidates from where its
## anchor was never in reach of the sensor. The test is the sphere-against-sphere overlap the
## sensor used to report on its own.
func _sensor_reaches_anchor(candidate: Interactable) -> bool:
	var sensor_shape := _sensor.get_node_or_null(^"CollisionShape3D") as CollisionShape3D
	if sensor_shape == null:
		return true
	var sphere := sensor_shape.shape as SphereShape3D
	if sphere == null:
		return true
	var reach := sphere.radius + maxf(candidate.radius, 0.0)
	return sensor_shape.global_position.distance_to(candidate.global_position) <= reach + 0.01


## You cannot read a notice through a wall. Three probes are cast (upper body, knee
## height, and straight across at eye height) and either one being clear is enough, so
## a desk in front of a schoolbag does not make the bag unusable.
##
## Something does have to be ignored: the object's own furniture is the usual thing a
## ray hits first — a desk "hides" the bag lying on it, and a wall hides the notice
## pinned to that wall. The set of things that may be looked through is explicit and
## belongs to the object: `Interactable.support_paths`, plus any body parented under the
## interactable itself. Anything else in the way blocks, whatever its distance.
##
## An earlier version excluded colliders whose origin was close to the object's, on the
## assumption that near means "part of it". A free-standing wall 0.9 m from a prop was
## excluded by that rule, so the prop could be highlighted, clicked and used from the
## other side of the wall. Distance is not ownership.
## The node that knows where the player is looking: the body that reports its own
## facing direction. The controller may be attached to the body, to one of its
## pivots, or to a wrapper, so this walks up instead of assuming a path.
func _actor_with_facing(start: Node) -> Node:
	var node := start
	while node != null:
		if node.has_method("get_facing_direction"):
			return node
		node = node.get_parent()
	return null


func _has_line_of_sight(candidate: Interactable) -> bool:
	if not is_live_target(candidate):
		return false
	return has_line_of_sight_from(_player.global_position + Vector3.UP * eye_height, candidate) \
		if _player != null else true


## The same probe from an arbitrary eye position, so a caller choosing where to stand
## can ask "could I see it from there?" without walking there first.
func has_line_of_sight_from(from: Vector3, candidate: Interactable) -> bool:
	if not is_live_target(candidate):
		return false
	if _player == null or occluder_mask == 0:
		return true
	var world := _player.get_world_3d()
	if world == null:
		return true
	var space := world.direct_space_state
	if space == null:
		return true
	var allowed: Array[RID] = candidate.get_support_rids()
	var excluded: Array[RID] = []
	var player_body := _player as CollisionObject3D
	if player_body != null:
		excluded.append(player_body.get_rid())
	var probes: Array[Vector3] = [
		candidate.global_position + Vector3.UP * 0.35,
		candidate.global_position + Vector3.UP * 0.05,
		Vector3(candidate.global_position.x, from.y, candidate.global_position.z),
	]
	for probe in probes:
		if _probe_is_clear(space, from, probe, allowed, excluded):
			return true
	return false


## One ray, and the only place a collider is ever ignored.
##
## A hit on something the object declares as its own support — a desk, a wall it is
## mounted on, a door frame — is not an obstruction for that object, so the ray is
## re-cast without it. Every other hit blocks, full stop. The loop is bounded by the
## number of declared supports so a badly authored object cannot spin here.
##
## `see_through` is the camera's addition (`is_drawn_at_screen_ray`): a body it answers
## true for is not drawn opaque, so it hides nothing from the camera and is passed too, at
## most `CAMERA_SEE_THROUGH_LIMIT` times. The player's eye never passes one.
func _probe_is_clear(
	space: PhysicsDirectSpaceState3D,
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


func _set_current(interactable: Interactable) -> void:
	# A freed object compares equal to null, so a location swap can otherwise reach
	# the assignment below with a dangling reference and raise a type error.
	if not is_instance_valid(_current):
		_current = null
	if not is_instance_valid(interactable):
		interactable = null
	if _current == interactable:
		_set_highlighted(_current)
		return
	_current = interactable
	# The highlight follows the target, never the other way round: one call site
	# keeps the cue and the E key describing the same object.
	_set_highlighted(_current)
	target_changed.emit(_current)


func _set_highlighted(interactable: Interactable) -> void:
	if not is_instance_valid(_highlighted):
		_highlighted = null
	if not is_instance_valid(interactable):
		interactable = null
	if _highlighted == interactable:
		return
	if _highlighted != null and is_instance_valid(_highlighted):
		_highlighted.set_highlighted(false)
	_highlighted = interactable
	if _highlighted != null and is_instance_valid(_highlighted):
		_highlighted.set_highlighted(true)
