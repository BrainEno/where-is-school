class_name LocalAvoidance
extends RefCounted
## Local avoidance for a route-following body: sidestep and yield to moving
## neighbours while the caller keeps owning where the body is ultimately going.
##
## This is deliberately **not** `NavigationAgent3D` avoidance (RVO). RVO only knows
## about bodies that registered avoidance callbacks, and the single most important
## moving neighbour — the player — walks with `move_and_slide()` and no agent at all,
## so an RVO-only answer would see an empty street while the player stands in the
## doorway. RVO also hands back a velocity that knows nothing about the global
## navigation route: blended carelessly it walks the companion off its path and the
## route logic drags it back, which is the "dodge, correct, dodge" wobble this class
## exists to prevent. Instead this class answers one narrow question per physics
## frame — *given the way the route wants to go, what should change about the next
## few metres of walking?* — and the caller applies the answer on top of the route.
##
## The rules, in the order they are applied:
##
## 1. **Perception.** A sphere query around the body finds `CharacterBody3D`
##    neighbours (any layer in `avoidance_mask`, so the player, Q's classmates and
##    test movers all qualify) and short rays along the movement direction find
##    whatever is actually in the way — bodies *and* local static props the
##    navigation mesh may not know about. Nothing is cached between frames: a
##    neighbour that leaves the query is gone, which is what makes "the obstacle
##    moved away" a fact rather than a memory.
## 2. **Repulsion.** Neighbours inside `personal_space` push away with a smooth
##    falloff. The followed player is exempt beyond the contact band: the follow
##    logic already owns the distance to the player, and repelling from the person
##    being followed would fight `stop_distance`.
## 3. **Sidestep.** A neighbour in the front sector that is coming towards the body
##    (or standing still in the way) biases the steering to one side. Which side is
##    a **held preference** — keep right by default — kept for as long as that lane
##    stays open (`side_lock_seconds` records how long the hold has lasted). Two
##    people who both dodge twice end up dancing; two people who hold their side
##    pass cleanly. The side changes only when the held lane is actually closed:
##    when both lanes are closed the body yields instead of dancing on the spot.
##    Lane openness is a footprint probe against static geometry only — a body in
##    the lane moves and is exactly what the sidestep exists for, while a wall
##    decides whether the lane exists at all.
## 4. **Speed and yield.** A ray along the steering direction scales the speed down
##    as the way closes. Static scenery gets the slowest creep below `yield_gap`;
##    a *moving* blocker gets a full stop below `stop_gap` ("yield") rather than
##    pressing, and the yield resumes by itself the moment the ray is clear again.
## 5. **Degradation.** If a *moving* neighbour still holds the way after
##    `yield_patience_seconds`, `wait_requested` turns true and the caller parks the
##    body in its normal waiting state. `blocker_cleared()` is then the honest
##    re-entry condition: the wait ends when the mover is gone, not on a timer.
##    A wait caused by static geometry is not this class's business — the caller's
##    stall watchdog already owns that case.
## 6. **Route dominance.** The blended direction is clamped to
##    `max_deviation_deg` from the route direction. Local avoidance may bend the
##    next step; it may never repoint the journey.
##
## Cost is bounded on purpose: one sphere query and at most three short rays per
## physics frame, only while the caller is actually walking. The counters in
## `get_stats()` exist so tests can show that cost instead of guessing at it.

## Where neighbours are looked for, as a physics collision mask. 1 is world solids
## (the player stands on it), 4 is the companion's own body layer.
@export_flags_3d_physics var avoidance_mask: int = 5
## Radius of the neighbour sphere query, in metres.
@export var radius: float = 2.4
## Neighbours closer than this push away. The followed player only counts inside
## `contact_band`, so following is never repelled.
@export var personal_space: float = 1.35
## Inside this distance the followed player is treated like any other neighbour:
## walking into the companion is met with a sidestep, not a shove through.
@export var contact_band: float = 1.1
## Ahead rays reach this far: the distance the body starts slowing over.
@export var brake_distance: float = 1.5
## Below this ray distance static scenery gets the slowest creep. Static things
## cannot leave, so this is courtesy only; the caller's stall watchdog owns what
## happens when the body presses against one.
@export var yield_gap: float = 0.6
## Below this ray distance a moving blocker gets a full stop. Sized above the
## body's own coasting distance (catch_up_speed^2 / 2*acceleration is about 0.7 m)
## so "stop" is decided early enough to actually stop before contact.
@export var stop_gap: float = 0.9
## How long the current sidestep preference has been held (diagnostics). The
## anti-zigzag rule is "keep the side while its lane is open", not a timer.
@export var side_lock_seconds: float = 2.5
## A yield that lasts longer than this asks the caller to park in waiting. Deliberately
## shorter than the companion's `stall_timeout` (2.0 s): the "a mover holds the way"
## decision must happen before the stall watchdog's "no progress" decision, so the wait
## that lands carries the cause and can resume on the right condition.
@export var yield_patience_seconds: float = 1.2
## The blended direction may bend at most this far from the route direction.
@export_range(10.0, 89.0, 1.0) var max_deviation_deg: float = 62.0
## How strongly repulsion and sidestep bend the route direction, relative to it.
@export var repulsion_weight: float = 0.55
@export var sidestep_weight: float = 0.8
## The body height the queries run at: above the floor, below the head.
@export var probe_height: float = 1.0

## The direction the caller should walk this frame (already clamped to the route).
var steer_direction: Vector3 = Vector3.ZERO
## 0..1 multiplier on the caller's normal speed.
var speed_scale: float = 1.0
## True while the body is deliberately standing still in front of a moving blocker.
var yielding: bool = false
## True when a moving blocker outlasted `yield_patience_seconds` and the caller
## should park in its waiting state. Cleared by `reset()` or `blocker_cleared()`.
var wait_requested: bool = false

var _sphere := SphereShape3D.new()
var _lane_sphere := SphereShape3D.new()
var _side := 1
var _side_lock_left := 0.0
var _yield_seconds := 0.0
var _saw_mover_blocker := false
var _probe_direction := Vector3.ZERO
## Whether the last `_ahead_clearance()` hit was a `CharacterBody3D` (a mover) rather
## than scenery. Read right after the call; `_ray_distance()` keeps it fresh.
var _ahead_is_mover := false
var _last_hit_mover := false

var _frames := 0
var _steer_frames := 0
var _yield_frames := 0
var _side_flips := 0
var _yield_episodes := 0
var _wait_reports := 0


## One steering answer, derived only from what the physics space holds right now.
## `route_direction` is what the global navigation wants; `follow_target` (may be
## null) is the body being followed and gets the contact-band exemption.
func update(
	space: PhysicsDirectSpaceState3D,
	self_body: CharacterBody3D,
	route_direction: Vector3,
	follow_target: Node3D,
	delta: float
) -> void:
	_frames += 1
	steer_direction = route_direction
	speed_scale = 1.0
	if space == null or self_body == null or not self_body.is_inside_tree():
		return
	var route := route_direction
	route.y = 0.0
	if route.length_squared() < 0.0001:
		return
	route = route.normalized()
	var here := self_body.global_position

	var neighbours := _collect_neighbours(space, self_body, here, follow_target)
	var repulsion := Vector3.ZERO
	var sidestep_needed := false
	for neighbour: Dictionary in neighbours:
		var offset: Vector3 = neighbour["offset"]
		var distance: float = neighbour["distance"]
		var body: CharacterBody3D = neighbour["body"]
		if body == follow_target:
			# The followed player is not a road obstacle: the caller's follow band
			# owns the distance to them. They count only in the contact band, where
			# walking into each other means somebody has to give way.
			if distance > contact_band:
				continue
			sidestep_needed = true
		var reach := personal_space * 1.2
		if distance < reach:
			var strength := clampf((reach - distance) / reach, 0.0, 1.0)
			var away := offset.normalized() if distance > 0.001 else -route
			away.y = 0.0
			repulsion += away * strength
		if body == follow_target:
			continue
		# `offset` points from the body to the neighbour: aligned with the route,
		# the neighbour is in the front sector. `towards` points the other way —
		# from the neighbour to the body — and is what "coming towards me" means.
		var towards := -offset
		towards.y = 0.0
		if towards.length_squared() < 0.0001:
			continue
		var alignment := route.dot(offset.normalized())
		if alignment <= 0.3:
			continue
		# Front sector. Coming towards the body, or standing in the way: either
		# one is a reason to pick a side. A neighbour crossing perpendicular is
		# not: the speed rule lets it pass in front.
		var mover: Vector3 = neighbour["velocity"]
		mover.y = 0.0
		var approaching := mover.dot(towards.normalized()) > 0.4
		var standing := mover.length() < 0.35
		if approaching or standing:
			sidestep_needed = true

	_probe_direction = route
	var tangent := route.cross(Vector3.UP)
	tangent.y = 0.0
	if tangent.length_squared() > 0.0001:
		tangent = tangent.normalized()

	var steer := route + repulsion * repulsion_weight
	if sidestep_needed:
		_refresh_side(space, self_body, here, route, tangent, follow_target)
		if _side != 0:
			steer += tangent * float(_side) * sidestep_weight
	if steer.length_squared() < 0.0001:
		steer = route
	steer = steer.normalized()
	var deviation := rad_to_deg(route.angle_to(steer))
	if deviation > max_deviation_deg:
		var axis := route.cross(steer)
		axis.y = 0.0
		if axis.length_squared() > 0.0001:
			steer = route.rotated(axis.normalized(), deg_to_rad(max_deviation_deg)).normalized()
		else:
			steer = route
	steer_direction = steer

	var clearance := _ahead_clearance(space, self_body, here, steer, false, follow_target)
	if clearance >= 0.0 and clearance < brake_distance:
		if _ahead_is_mover:
			# A moving blocker can move: stopping is a decision with a way out.
			speed_scale = clampf((clearance - stop_gap) / (brake_distance - stop_gap), 0.0, 1.0)
			if clearance < stop_gap:
				_begin_yield(delta, true)
			else:
				_end_yield()
		else:
			speed_scale = clampf((clearance - yield_gap) / (brake_distance - yield_gap), 0.0, 1.0)
			_end_yield()
	else:
		_end_yield()

	if yielding:
		steer_direction = route
		speed_scale = 0.0
		_yield_frames += 1
	else:
		_steer_frames += 1
	if _side_lock_left > 0.0:
		_side_lock_left = maxf(_side_lock_left - delta, 0.0)


## True when no moving neighbour holds the way ahead any more. Only meaningful
## after `wait_requested`; a wait caused by static geometry is answered by the
## caller's own stall rules, so a street that only holds a wall reports true here
## and the caller keeps its existing behaviour.
func blocker_cleared(
	space: PhysicsDirectSpaceState3D,
	self_body: CharacterBody3D,
	follow_target: Node3D = null
) -> bool:
	if not _saw_mover_blocker:
		return false
	if space == null or self_body == null or not self_body.is_inside_tree():
		return false
	var here := self_body.global_position
	var probe := _probe_direction if _probe_direction.length_squared() > 0.0001 else Vector3.FORWARD
	# Same perception the sidestep uses — the neighbour sphere — rather than one
	# ray: a ray can skim past a body that is still squarely in the way, and one
	# narrow miss would park Q forever. A mover only holds the way while it is
	# close (inside 2 m) and roughly ahead (alignment over 0.5). The followed
	# player is never "the obstacle": standing in front of Q is their right.
	for neighbour: Dictionary in _collect_neighbours(space, self_body, here, follow_target):
		if neighbour["body"] == follow_target:
			continue
		var offset: Vector3 = neighbour["offset"]
		if offset.length() > 2.0:
			continue
		if offset.length_squared() < 0.0001:
			return false
		if probe.dot(offset.normalized()) > 0.5:
			return false
	wait_requested = false
	_saw_mover_blocker = false
	_yield_seconds = 0.0
	yielding = false
	return true


## Forgets every preference and in-flight decision. Called whenever the caller's
## situation changes underneath it: a location swap, a join, a fresh invitation.
func reset() -> void:
	steer_direction = Vector3.ZERO
	speed_scale = 1.0
	yielding = false
	wait_requested = false
	_side = 1
	_side_lock_left = 0.0
	_yield_seconds = 0.0
	_saw_mover_blocker = false
	_probe_direction = Vector3.ZERO
	_ahead_is_mover = false
	_last_hit_mover = false


## Counters for tests and logs: what this class actually cost and decided.
func get_stats() -> Dictionary:
	return {
		"frames": _frames,
		"steer_frames": _steer_frames,
		"yield_frames": _yield_frames,
		"yield_seconds": _yield_seconds,
		"side_flips": _side_flips,
		"yield_episodes": _yield_episodes,
		"wait_reports": _wait_reports,
		"on_mover_wait": _saw_mover_blocker,
	}


func is_waiting_on_mover() -> bool:
	return _saw_mover_blocker


## Ends an in-flight yield without clearing anything else. The caller parks the body
## in its own waiting state; leaving `yielding` latched would misreport the reason.
func end_yield() -> void:
	_end_yield()


# --- internals ---------------------------------------------------------------


## Neighbours in the sphere, as flat offsets and velocities. Bodies only: a wall is
## not a neighbour, it is scenery, and the rays already see it.
func _collect_neighbours(
	space: PhysicsDirectSpaceState3D,
	self_body: CharacterBody3D,
	here: Vector3,
	_follow_target: Node3D
) -> Array[Dictionary]:
	var found: Array[Dictionary] = []
	_sphere.radius = radius
	var query := PhysicsShapeQueryParameters3D.new()
	query.shape = _sphere
	query.transform = Transform3D(Basis.IDENTITY, here + Vector3.UP * probe_height)
	query.collision_mask = avoidance_mask
	query.collide_with_bodies = true
	query.collide_with_areas = false
	query.exclude = [self_body.get_rid()]
	for hit: Dictionary in space.intersect_shape(query, 16):
		var body := hit.get("collider") as CharacterBody3D
		if body == null or body == self_body:
			continue
		var offset := body.global_position - here
		offset.y = 0.0
		found.append({
			"body": body,
			"offset": offset,
			"distance": offset.length(),
			"velocity": body.velocity,
		})
	return found


## Keeps the sidestep preference honest: hold the current side for as long as that
## lane stays open (the anti-zigzag rule), pick a free side when there is none (right
## first), and drop to no sidestep at all when both lanes are closed — a gap too
## narrow to pass is a yield, not a dance. The side_lock timer only names how long
## the preference has been held; it never overrides a lane that closed.
func _refresh_side(
	space: PhysicsDirectSpaceState3D,
	self_body: CharacterBody3D,
	here: Vector3,
	route: Vector3,
	tangent: Vector3,
	follow_target: Node3D = null
) -> void:
	var right_free := _side_clear(space, self_body, here, route, tangent, 1, follow_target)
	var left_free := _side_clear(space, self_body, here, route, tangent, -1, follow_target)
	var chosen := 0
	if _side != 0 and _side_clear(space, self_body, here, route, tangent, _side, follow_target):
		chosen = _side
	elif right_free:
		chosen = 1
	elif left_free:
		chosen = -1
	if chosen == 0:
		_side = 0
		return
	if _side != 0 and chosen != _side:
		_side_flips += 1
	_side = chosen
	_side_lock_left = side_lock_seconds


## True when the diagonal lane to one side of the route can hold the body's width.
## A thin ray can see through gaps a body cannot fit (it aimed Q at the corner of
## the very gap it was crossing), so the lane is probed with the body's own
## footprint. Only static geometry counts: a body standing in the lane moves — it is
## what sidestepping is *for* — while a wall decides whether the lane exists at all.
func _side_clear(
	space: PhysicsDirectSpaceState3D,
	self_body: CharacterBody3D,
	here: Vector3,
	route: Vector3,
	tangent: Vector3,
	side: int,
	follow_target: Node3D = null
) -> bool:
	var probe_at := here + Vector3.UP * probe_height + route * 0.8 + tangent * float(side) * 0.55
	_lane_sphere.radius = 0.48
	var query := PhysicsShapeQueryParameters3D.new()
	query.shape = _lane_sphere
	query.transform = Transform3D(Basis.IDENTITY, probe_at)
	query.collision_mask = avoidance_mask | 1
	query.collide_with_bodies = true
	query.collide_with_areas = false
	query.exclude = [self_body.get_rid()]
	if follow_target is CollisionObject3D:
		query.exclude.append((follow_target as CollisionObject3D).get_rid())
	for hit: Dictionary in space.intersect_shape(query, 8):
		var collider: Object = hit.get("collider")
		if collider is CharacterBody3D:
			continue
		return false
	return true


## Distance to the first thing along `direction`, or -1 when the lane is open.
## When `movers_only` is true, static geometry is ignored.
func _ahead_clearance(
	space: PhysicsDirectSpaceState3D,
	self_body: CharacterBody3D,
	here: Vector3,
	direction: Vector3,
	movers_only: bool = false,
	follow_target: Node3D = null
) -> float:
	var distance := _ray_distance(
		space, self_body, here, direction, brake_distance + 0.35, movers_only, follow_target
	)
	_ahead_is_mover = _last_hit_mover
	return distance


func _ray_distance(
	space: PhysicsDirectSpaceState3D,
	self_body: CharacterBody3D,
	here: Vector3,
	direction: Vector3,
	length: float,
	movers_only: bool = false,
	follow_target: Node3D = null
) -> float:
	var flat := direction
	flat.y = 0.0
	if flat.length_squared() < 0.0001:
		return -1.0
	flat = flat.normalized()
	var from := here + Vector3.UP * probe_height
	var query := PhysicsRayQueryParameters3D.create(from, from + flat * length, avoidance_mask | 1)
	query.collide_with_bodies = true
	query.collide_with_areas = false
	query.exclude = [self_body.get_rid()]
	if follow_target is CollisionObject3D:
		# The followed player owns the space in front of Q through the follow band,
		# not through the avoidance rays.
		query.exclude.append((follow_target as CollisionObject3D).get_rid())
	var hit := space.intersect_ray(query)
	if hit.is_empty():
		_last_hit_mover = false
		return -1.0
	_last_hit_mover = hit.get("collider") is CharacterBody3D
	if movers_only and not _last_hit_mover:
		return -1.0
	return from.distance_to(hit["position"])


func _begin_yield(delta: float, mover: bool) -> void:
	if not mover:
		# Static geometry has no "it moved away" event and no patience worth
		# measuring: the speed rule already stopped the body short of it, and the
		# caller's stall watchdog owns that case end to end.
		return
	if not yielding:
		yielding = true
		_yield_seconds = 0.0
		_yield_episodes += 1
	_yield_seconds += delta
	if _yield_seconds >= yield_patience_seconds and not wait_requested:
		wait_requested = true
		_saw_mover_blocker = true
		_wait_reports += 1


func _end_yield() -> void:
	yielding = false
	_yield_seconds = 0.0
