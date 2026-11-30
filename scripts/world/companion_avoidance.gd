class_name CompanionAvoidance
extends RefCounted
## Local steering around moving characters, for the companion.
##
## `CompanionController` decides *where Q wants to walk*: the navigation route, the
## follow band, waiting, giving up. This class answers only the local question — given
## that direction, which way should the body step so it does not walk into someone,
## and when should it stand still instead? It never queries navigation, never rewrites
## the route, and never decides whether Q follows or waits, so a detour around a person
## bends the direction for as long as the person is in the way and cannot override the
## global path.
##
## Why not `NavigationAgent3D` avoidance: this project's bodies follow their route
## themselves (see `docs/ARCHITECTURE.md` §5d and the agent-index lag note in
## `docs/IMPLEMENTATION_NOTES_NAVIGATION.md` §3), and the characters Q must meet are
## mostly body-less `NpcActor` tweens the navigation server cannot see at all. RVO
## would need every moving thing registered as an agent with its velocity fed to the
## server — a second movement contract for one companion — and would still miss the
## walkers. One shape query per frame answers every case with the bodies that already
## exist, keeps `move_and_slide()` the only velocity writer, and is testable with
## plain physics.
##
## The rules, in one place:
##
## - **Who counts.** `CharacterBody3D` colliders (the player, any scripted walker)
##   from one small shape query, plus `npc_actor`-group walkers that have no body at
##   all — and only while they are actually moving; a seated student is scenery, not
##   an obstacle. Static geometry is never a "character": walls are what the side
##   probes read to choose a way around.
## - **Keep right, hold the side.** The default side is Q's right; it is re-evaluated
##   only when the current side's probe is blocked or the hold expired. Two people
##   meeting both keep right and pass; the hysteresis stops the side flip-flop that
##   reads as dancing in place.
## - **Rate-limited blend.** The returned direction turns towards its target at a
##   fixed rad/s, so a body appearing on one frame cannot snap Q's heading. With
##   nobody near, the exact route direction comes back untouched — normal following
##   does not deviate by a millimetre.
## - **Blocked, not pushing.** Ahead taken and neither side has room → a true zero:
##   the controller stands, holds the route, and walks on the frame the way is clear.
##   No force, no sliding through people, no repath for something the map cannot see.
## - **Cost.** One sense query always; a side probe only while steering; a group scan
##   filtered by distance. Timings are recorded in `get_stats()` so tests can quote
##   real numbers instead of guessing.

## How far around Q's centre counts as "in the way", metres. Wide enough that a
## body walking at Q is felt while there is still room to slow down: braking
## from a walk takes distance, and a sense radius that only fires at arm's length
## lets Q arrive at full speed.
const SENSE_RADIUS := 1.5
## The sense sphere sits at waist height so the floor under Q is not a hit.
const WAIST_HEIGHT := 0.55
## Side probe: how far from the body centre the room is tested, and the probe radius.
## 0.55 + 0.30 reaches ~0.85 m sideways — past a body standing in a 1 m doorway.
const SIDE_PROBE_DISTANCE := 0.55
const SIDE_PROBE_RADIUS := 0.3
## Physics layers queried: world/players (layer value 1) and companion bodies (4).
const QUERY_MASK := 1 | 4
## Half the width of the corridor Q is willing to call "ahead of me": a person
## further aside than this is being walked past, not walked into.
const CORRIDOR_HALF_WIDTH := 0.8
## Closer than this with no room to step into, and Q stands rather than presses.
## Deliberately larger than a capsule: a body decelerating from a walk needs
## braking room, and a hold that engages at the last moment lets Q coast into
## whoever it was trying to wait for.
const BLOCK_DISTANCE := 1.5
## Frames of quiet after which a hold may release: a hold is only given up after
## a sustained clear, so one flickering frame cannot walk/hold/walk.
const RELEASE_FRAMES := 4
## Minimum seconds to keep a chosen side before re-evaluating it.
const MIN_SIDE_HOLD := 0.5
## Radians per second the returned direction may turn towards its target.
const BLEND_RATE := 4.5
## Route vs sideways weights: the result stays within ~60° of the route, so
## "step aside" can never become "leave the path".
const FORWARD_WEIGHT := 0.6
const LATERAL_WEIGHT := 0.85
## A threat moving away faster than this is leaving; stepping aside for it would be
## needless deviation.
const LEAVING_SPEED := 0.5
## Below this speed an `npc_actor` walker counts as standing still — the same floor
## the animator uses to call something a walk.
const WALKER_SPEED_MIN := 0.15
## Slow down (rather than swerve harder) as a threat gets close: full speed
## beyond `NEAR_DISTANCE`, down to `NEAR_SPEED_SCALE` at `BLOCK_DISTANCE`, so the
## body is already slow when a hold starts and the coast after stopping is
## centimetres instead of half a metre.
const NEAR_SPEED_SCALE := 0.35
const NEAR_DISTANCE := 2.5

var _side := 1.0
var _side_hold_elapsed := 0.0
## The last blended steering direction; ZERO means "not steering, route untouched".
var _current_dir := Vector3.ZERO
## Frames since the corridor last looked clear, while holding: a hold is released
## only after a sustained clear, so one flickering frame cannot walk/hold/walk.
var _clear_frames := 0
var _blocked := false
## Body-less walkers last seen: instance id -> last flat position, for velocity.
var _tracked: Dictionary = {}

var _steers := 0
var _total_usec := 0
var _max_usec := 0
var _side_flips := 0
var _hold_count := 0
var _release_count := 0

## Reused query shapes: allocated once, mutated per frame.
var _sense_shape := SphereShape3D.new()
var _probe_shape := SphereShape3D.new()
var _sense_query := PhysicsShapeQueryParameters3D.new()
var _probe_query := PhysicsShapeQueryParameters3D.new()


func _init() -> void:
	_sense_shape.radius = SENSE_RADIUS
	_probe_shape.radius = SIDE_PROBE_RADIUS
	_sense_query.shape = _sense_shape
	_probe_query.shape = _probe_shape
	_sense_query.collide_with_bodies = true
	_sense_query.collide_with_areas = false
	_probe_query.collide_with_bodies = true
	_probe_query.collide_with_areas = false


## Drops all steering state: scene seams, waiting, joining and leaving start clean,
## so a hold or a side chosen in the old room can never leak into the new one.
## Statistics are deliberately kept — they are cumulative evidence for tests.
func reset() -> void:
	_side = 1.0
	_side_hold_elapsed = 0.0
	_current_dir = Vector3.ZERO
	_clear_frames = 0
	_set_blocked(false)
	_tracked.clear()


## The local answer to "which way now": a direction near `route_dir` with the side
## step blended in, scaled down when close, or a true ZERO when the way ahead is
## occupied and there is no room to step into. Never steering returns `route_dir`
## exactly, so untouched routes stay untouched.
func steer(body: CharacterBody3D, route_dir: Vector3, delta: float) -> Vector3:
	var started := Time.get_ticks_usec()
	var forward := Vector3(route_dir.x, 0.0, route_dir.z)
	if forward.length_squared() <= 0.000001 or not is_instance_valid(body) \
			or not body.is_inside_tree():
		_count(started)
		return Vector3.ZERO
	forward = forward.normalized()

	var threats := _gather_threats(body, forward, delta)
	if threats.is_empty():
		# Nobody near: hand the route back untouched once the blend has settled.
		if _blocked:
			_clear_frames += 1
			if _clear_frames < RELEASE_FRAMES:
				_count(started)
				return Vector3.ZERO
			_set_blocked(false)
			_clear_frames = 0
		if _current_dir.length_squared() <= 0.000001:
			_current_dir = Vector3.ZERO
			_set_blocked(false)
			_count(started)
			return forward
		_current_dir = _current_dir.move_toward(forward, BLEND_RATE * delta)
		if _current_dir.distance_to(forward) <= 0.05:
			_current_dir = Vector3.ZERO
		_set_blocked(false)
		_count(started)
		return _current_dir if _current_dir.length_squared() > 0.000001 else forward

	_clear_frames = 0
	# Engaging immediately (no debounce): the rate-limited blend already smooths
	# a single grazing frame, while a debounce gate would hand back the raw route
	# direction — full speed, no scaling — on every frame the sense flickers,
	# which is exactly when braking matters most.
	var just_engaged := _current_dir.length_squared() <= 0.000001
	if just_engaged:
		_current_dir = forward

	# The nearest threat that is actually in the corridor ahead.
	var nearest_distance := INF
	for threat: Dictionary in threats:
		var to_threat: Vector3 = threat["position"] - body.global_position
		to_threat.y = 0.0
		var forward_distance := to_threat.dot(forward)
		if forward_distance < -0.25:
			continue
		var lateral := to_threat - forward * forward_distance
		if lateral.length() > CORRIDOR_HALF_WIDTH:
			continue
		var threat_velocity: Vector3 = threat["velocity"]
		if to_threat.length() > 0.5 and threat_velocity.dot(to_threat.normalized()) > LEAVING_SPEED:
			continue
		nearest_distance = minf(nearest_distance, to_threat.length())

	if nearest_distance == INF:
		# Everyone counted is beside or behind now: same as a clear road.
		_count(started)
		return forward

	# Keep-right with hysteresis: re-check the chosen side only when its hold has
	# expired or right away on a fresh engagement, and flip only if it lost room
	# while the other side still has some.
	# A hold keeps the side it engaged with: re-evaluating on every held frame
	# (the blended direction reads ZERO while standing) would flip the moment a
	# probe grazed open and turn a stop into a dance.
	var fresh := just_engaged and not _blocked
	_side_hold_elapsed += delta
	if fresh or _side_hold_elapsed >= MIN_SIDE_HOLD:
		_side_hold_elapsed = 0.0
		if not _side_is_clear(body, forward, _side):
			if _side_is_clear(body, forward, -_side):
				_side = -_side
				_side_flips += 1
	# The side was re-checked above on engagement: if the chosen side still has
	# no room, either the other one was blocked too (a true standstill) or the
	# hold already owns the side. Stand, holding the route, until the way opens.
	var side_clear := _side_is_clear(body, forward, _side)
	if nearest_distance <= BLOCK_DISTANCE and not side_clear:
		_current_dir = Vector3.ZERO
		_set_blocked(true)
		_count(started)
		return Vector3.ZERO

	var lateral_dir := forward.cross(Vector3.UP) * _side
	var target := (forward * FORWARD_WEIGHT + lateral_dir * LATERAL_WEIGHT).normalized()
	_current_dir = _current_dir.move_toward(target, BLEND_RATE * delta)
	_current_dir.y = 0.0
	if _current_dir.length_squared() <= 0.000001:
		_current_dir = target
	else:
		_current_dir = _current_dir.normalized()
	_set_blocked(false)
	var speed_scale := 1.0
	if nearest_distance < NEAR_DISTANCE:
		var approach := clampf(
			(nearest_distance - BLOCK_DISTANCE) / (NEAR_DISTANCE - BLOCK_DISTANCE),
			0.0, 1.0
		)
		speed_scale = lerpf(NEAR_SPEED_SCALE, 1.0, approach)
	_count(started)
	return _current_dir * speed_scale


## True while Q is stepping around someone (blend active or holding).
func is_steering() -> bool:
	return _blocked or _current_dir.length_squared() > 0.000001


## True while the way ahead is occupied and there is no room to step into: Q is
## standing on purpose, not pushing and not waiting on navigation.
func is_blocked() -> bool:
	return _blocked


## Cumulative counters and timings, for tests and logs. `avg_usec`/`max_usec` are
## real `Time.get_ticks_usec()` spans around `steer()` in this process.
func get_stats() -> Dictionary:
	return {
		"steers": _steers,
		"avg_usec": float(_total_usec) / float(maxi(_steers, 1)),
		"max_usec": _max_usec,
		"side_flips": _side_flips,
		"hold_count": _hold_count,
		"release_count": _release_count,
		"tracked": _tracked.size(),
		"blocked": _blocked,
	}


func reset_stats() -> void:
	_steers = 0
	_total_usec = 0
	_max_usec = 0
	_side_flips = 0
	_hold_count = 0
	_release_count = 0


# --- Sensing -----------------------------------------------------------------


## Every moving character within the sense radius: physics bodies by one shape
## query, body-less `npc_actor` walkers by their last known position. Both are
## flattened to the floor plane — this is a 2D problem in a 3D room.
func _gather_threats(body: CharacterBody3D, _forward: Vector3, delta: float) -> Array[Dictionary]:
	var threats: Array[Dictionary] = []
	if not body.is_inside_tree() or body.get_world_3d() == null:
		return threats
	var space := body.get_world_3d().direct_space_state
	if space == null:
		return threats
	var here := Vector3(body.global_position.x, 0.0, body.global_position.z)

	_sense_query.transform = Transform3D(
		Basis.IDENTITY, body.global_position + Vector3.UP * WAIST_HEIGHT
	)
	var excludes: Array[RID] = [body.get_rid()]
	_sense_query.exclude = excludes
	_sense_query.collision_mask = QUERY_MASK
	for hit: Dictionary in space.intersect_shape(_sense_query):
		var collider := hit.get("collider") as CollisionObject3D
		if collider == null or not (collider is CharacterBody3D):
			continue
		var other := collider as CharacterBody3D
		var velocity := Vector3(other.velocity.x, 0.0, other.velocity.z)
		threats.append({
			"position": Vector3(other.global_position.x, 0.0, other.global_position.z),
			"velocity": velocity,
		})

	# Body-less walkers: NpcActor moves by tween, so physics cannot see them. The
	# group already exists (every actor joins it), and velocity comes from the
	# position this class last saw — no actor code changes, no second registry.
	var seen: Dictionary = {}
	for node: Node in body.get_tree().get_nodes_in_group(&"npc_actor"):
		var actor := node as NpcActor
		if actor == null or actor == body or body.is_ancestor_of(actor):
			continue
		if not actor.is_visible_in_tree():
			continue
		var id := actor.get_instance_id()
		var flat := Vector3(actor.global_position.x, 0.0, actor.global_position.z)
		if flat.distance_to(here) > SENSE_RADIUS + 0.3:
			# Out of range: forget it, so re-entering starts from a fresh sample
			# instead of a stale one inventing a huge velocity.
			continue
		seen[id] = true
		if not _tracked.has(id):
			_note_first_sighting(id, flat)
			continue
		var previous: Vector3 = _tracked[id]
		_tracked[id] = flat
		var walker_velocity := (flat - previous) / maxf(delta, 0.0001)
		if walker_velocity.length() < WALKER_SPEED_MIN:
			continue
		threats.append({"position": flat, "velocity": walker_velocity})

	# Prune: freed actors leave the group, out-of-range ones never entered `seen`.
	for id: int in _tracked.keys():
		if not seen.has(id):
			_tracked.erase(id)
	return threats


## Records a walker's first sample: no velocity yet, one frame of history later.
func _note_first_sighting(id: int, flat: Vector3) -> void:
	_tracked[id] = flat


## Is there room for Q to step `side` (+1 right, -1 left) around `forward`? Any
## collider there — wall or person — takes the option away.
func _side_is_clear(body: CharacterBody3D, forward: Vector3, side: float) -> bool:
	if not body.is_inside_tree() or body.get_world_3d() == null:
		return false
	var space := body.get_world_3d().direct_space_state
	if space == null:
		return false
	# One step ahead and to the side: the room Q would *move into*, not the space
	# beside its current feet. Probing beside the feet reads "clear" in a doorway
	# Q is already centered in, and a sidestep off-center turns a hold into a dance.
	var lateral := forward.cross(Vector3.UP) * side
	var centre := body.global_position + forward * SIDE_PROBE_DISTANCE \
		+ lateral * SIDE_PROBE_DISTANCE + Vector3.UP * WAIST_HEIGHT
	_probe_query.transform = Transform3D(Basis.IDENTITY, centre)
	var excludes: Array[RID] = [body.get_rid()]
	_probe_query.exclude = excludes
	_probe_query.collision_mask = QUERY_MASK
	return space.intersect_shape(_probe_query).is_empty()


# --- Bookkeeping -------------------------------------------------------------


func _set_blocked(value: bool) -> void:
	if _blocked == value:
		return
	_blocked = value
	if value:
		_hold_count += 1
	else:
		_release_count += 1


func _count(started_usec: int) -> void:
	_steers += 1
	var cost := Time.get_ticks_usec() - started_usec
	_total_usec += cost
	_max_usec = maxi(_max_usec, cost)
