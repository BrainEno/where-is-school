class_name CompanionAvoidance
extends RefCounted
## Local avoidance for the companion: a steering offset around the bodies standing on
## Q's route, applied to a route that is planned and kept elsewhere.
##
## This is deliberately not `NavigationAgent3D` avoidance. That feature moves a body
## around the *other bodies registered as avoidance agents*, and the people Q meets are
## not agents: an authored `NpcActor` has meshes and no collider at all, the player is a
## `CharacterBody3D` on a layer the companion's own capsule does not scan, and a pointer
## walk is just a body with a velocity. Registering the companion alone would have it
## avoid nobody, which is not a solution.
##
## So the obstacles are asked for directly, in the physics space, and this class answers
## one question per frame: **given where Q is walking, what is in the way right now?**
##
## ## The rules that keep it stable
##
## - **One sample, one snapshot.** Obstacles are read where Q stood at the start of the
##   frame, so nothing is measured against a half-updated world.
## - **A side, not a coin flip.** When the two ways round an obstacle score alike, the
##   side already taken is kept. Without that, a walker drifting a few centimetres across
##   Q's nose swaps the choice every frame - the "shuffle" this class exists to prevent.
## - **A turn limit.** The offset is a sideways step added to the route's own direction,
##   capped at `MAX_TURN_DEGREES`, so it can never point Q backwards and never spins it.
## - **Stop rather than squeeze.** Inside `BLOCKED_DISTANCE` the honest answer is to stand
##   still this frame; the companion's own stall watchdog turns a long stop into its normal
##   waiting state, and its existing resume rules free it again.
## - **A step aside, not a detour.** The offset never exceeds `MAX_SIDESTEP`; the route
##   stays in charge of where Q is going.
##
## ## What it does not own
##
## Route planning, waiting, resuming, turning the model and moving the body all stay in
## `scripts/world/companion_controller.gd`; this class takes the direction it was asked to
## walk and returns the direction to walk instead. Its only state between frames is the
## chosen side and two counters, and `reset()` clears them - the companion calls it on a
## location change and whenever it starts or stops waiting.
##
## ## Cost
##
## One `intersect_shape` per physics frame while Q walks, over a narrow box in front of it
## (about 5 m by 4 m at adult shoulder height), nothing while Q is stopped, waiting,
## hidden or before the room's navigation answers.

## Physics layers a person stands on. The companion's capsule is on 4 and nothing else
## collides with it, so a layer-4 body here is the player - or Q itself, which the scan
## skips by node.
const PERSON_LAYER := 4
## A collider this short is floor or a step on that layer, not someone standing on it.
## A box has to stand this tall to be treated as a person at all. The people in this
## project are capsules (the player, authored Q, the test walkers); the boxes that share
## this layer with them are the corridor's glazing panes, 1.29 m tall.
const PERSON_HEIGHT := 1.6
const MINIMUM_BODY_HEIGHT := 0.4
## The floor a box can stand on and still be met inside the sample.
const SAMPLE_FLOOR := 0.05
## Half the length of the sample box, forward from Q, and half its width. The width
## covers an adult's personal space either side (about 2.5 m with the body's own radius),
## so a body beside Q is seen and judged rather than silently dropped out of the sample.
const LOOK_AHEAD := 2.4
const LOOK_HALF_WIDTH := 2.5
## How far above Q's feet the sample box starts, and how tall it is (hip to shoulder).
const SAMPLE_BOTTOM := 0.3
const SAMPLE_HEIGHT := 1.1
## Personal space kept around another body, on top of both capsules.
const MARGIN := 0.2
## The turn the offset may add to the route's direction. A wall around it is walked at
## about 45 degrees, so the cap is set just above that: a step aside has to be able to
## point as far as the wall it is stepping around, or the two make a corner Q cannot turn.
const MAX_TURN_DEGREES := 60.0
## The sideways step aside grows from here to there, as the room needed grows.
const MIN_SIDESTEP := 0.45
const MAX_SIDESTEP := 1.2
## Inside this distance along the way, a body is waited out rather than squeezed past.
const GOAL_REACH := 1.0
## Close enough behind the player that the next step would be into them.
const FOLLOWING_HOLD := 1.4
## How far past Q a body has to be before it stops being traffic.
const PASSED_DISTANCE := 0.6
## The two together are the hysteresis that keeps Q from shuffling in place.
const BLOCKED_DISTANCE := 0.9
## A body moving faster than this is a walker; its heading then says whether it is closing.
const MOVING_SPEED := 0.05
## Behind this factor of a head-on course, a walker counts as approaching.
const APPROACH_FACTOR := 0.35
## Used until the companion's own capsule has been measured.
const FALLBACK_BODY_RADIUS := 0.34
## A crowd in one spot must not cost an unbounded scan.
const MAX_OBSTACLES := 16
const MAX_COST := 1000000.0

## What the last frame decided: a stop, and who caused it (the actor node when the body
## carries one). Never kept beyond the frame by this class.
var last_stop := false
var last_blocker: Node = null
var last_obstacle_count := 0
## Which way round: +1 Q's right, -1 Q's left, 0 when no call has been made. Kept across
## frames on purpose (see "a side, not a coin flip").
var preferred_side := 0
## Consecutive frames a body has been in the way since the last `reset()`; the companion
## reads it to tell "this frame was bent aside" from "nothing happened".
var nudge_frames := 0

## The look-ahead the box is built from and the ceiling on the sidestep, pushed in by the
## companion from its exported values so an authored scene can tune both in the inspector.
var look_ahead := LOOK_AHEAD
var max_sidestep := MAX_SIDESTEP

var _shape := BoxShape3D.new()
var _params := PhysicsShapeQueryParameters3D.new()
var _body_radius := FALLBACK_BODY_RADIUS


## The companion's capsule half-width, measured once from its own collision shape.
func set_body_radius(radius: float) -> void:
	_body_radius = maxf(radius, 0.05)


## The companion's own exported tuning: how far ahead a body matters, and how far aside Q
## will step for one.
func refresh_tuning(ahead: float, sidestep: float) -> void:
	look_ahead = clampf(ahead, 0.5, LOOK_AHEAD * 2.0)
	max_sidestep = clampf(sidestep, MIN_SIDESTEP, MAX_SIDESTEP)


## A new room or a new waiting episode carries no information about which way to go, and
## its counters belong to the episode that ended.
func reset() -> void:
	preferred_side = 0
	nudge_frames = 0
	last_stop = false
	last_blocker = null
	last_obstacle_count = 0


## The direction to walk: `direction` itself when the way is clear, a turned and stretched
## version of it when something is beside the way, and `Vector3.ZERO` when a body is too
## close to pass. `here` is where the body stands, `self_node` the node that must not be
## its own obstacle, and `towards` the body Q is walking to (the player): that one is the
## destination, and the capsule's own contact - not this class - is what happens if the
## two meet, unless the way past it is a step aside rather than a stop.
func adjust(
	direction: Vector3, here: Vector3, world: World3D, self_node: Node,
	towards: Node = null
) -> Vector3:
	last_stop = false
	last_blocker = null
	last_obstacle_count = 0
	var forward := Vector3(direction.x, 0.0, direction.z)
	if forward.length_squared() <= 0.0001:
		return direction
	var obstacles := scan(world, here, forward, self_node, towards)
	last_obstacle_count = obstacles.size()
	if OS.has_environment("WIS_AVOIDANCE_DEBUG"):
		var names: Array[String] = []
		for o: Dictionary in obstacles:
			names.append("%s@%s ignored=%s" % [o["node"].name, str(o["position"]), str(o["ignored"])])
		print("AVOID here=%s dir=%s obstacles=%s" % [str(here), str(forward), str(names)])
	if obstacles.is_empty():
		return direction
	var heading := forward.normalized()
	var goal := _find(obstacles, towards)
	if not goal.is_empty() and float(goal["distance"]) <= FOLLOWING_HOLD:
		# The player is right there and the step is still aimed at them: holding is the only
		# movement that does not end with Q pressed into their back. This is not a wait -
		# the route is untouched, and the player walking away restores it next frame.
		nudge_frames += 1
		return Vector3.ZERO
	# Q's left, for an observer looking along `heading`: a right-handed turn.
	var left := Vector3(heading.z, 0.0, -heading.x)
	var cost_left := MAX_COST
	var cost_right := MAX_COST
	var need_left := 0.0
	var need_right := 0.0
	var worst: Dictionary = {}
	var worst_cost := -1.0
	for obstacle: Dictionary in obstacles:
		var offset: Vector3 = obstacle["position"] - here
		offset.y = 0.0
		var along := offset.dot(heading)
		if along < -PASSED_DISTANCE:
			continue
		var lateral := offset.dot(left)
		var clearance := float(obstacle["radius"]) + _body_radius + MARGIN
		# Inside the personal space and across Q's path: too close to step around.
		var in_front := along > 0.0 and absf(lateral) < clearance
		if in_front and along < BLOCKED_DISTANCE and not bool(obstacle["ignored"]):
			# Already inside the personal space: no sideways step is wide enough to be a
			# separation, so this frame is a hold and the rest of the scan cannot help.
			last_stop = true
			last_blocker = _actor_of(obstacle["node"] as Node)
			nudge_frames += 1
			return Vector3.ZERO
		var need := clearance - lateral
		if bool(obstacle["ignored"]):
			# Just far enough that the capsule is not aimed at the player's: a lean, so the
			# contact that follows slides Q past instead of stopping it head-on. The full
			# sidestep is for traffic Q wants to be clear of, not for the goal.
			need = minf(need, clearance * 0.5)
		if bool(obstacle["approaching"]) and along > 0.0:
			# Someone bearing down on Q is already a reason to make room: waiting until it
			# is inside the personal space turns every meeting into a stop-and-restart.
			need = maxf(need, clearance * 0.75 + 0.15)
		if need <= 0.0 or minf(need, max_sidestep) <= 0.0:
			# Beside the way, outside the personal space: nothing to do about this one.
			continue
		if need > max_sidestep and not bool(obstacle["ignored"]):
			# Wider than the widest step aside this companion will take - a cluster of
			# people, a doorway full of them, a queue. Steering round it is a detour the
			# route would have planned; a step beside it is not, so this frame is a hold.
			# The goal is the exception: standing between Q and the player is what a player
			# walking towards Q looks like, and the step aside is how the player gets past.
			last_stop = true
			last_blocker = _actor_of(obstacle["node"] as Node)
			nudge_frames += 1
			return Vector3.ZERO
		var hazard := clampf(1.0 - maxf(along, 0.0) / look_ahead, 0.0, 1.0)
		var cost := need * hazard
		if cost > worst_cost:
			# The one body that defines this frame's sidestep: the largest need, weighted
			# by how close it is to the end of the look-ahead.
			worst_cost = cost
			worst = obstacle
		if cost < cost_left:
			cost_left = cost
			need_left = need
		if cost < cost_right:
			cost_right = cost
			need_right = need
	if worst.is_empty():
		# Everything the sample found is beside the way rather than on it.
		return direction
	preferred_side = _choose_side(cost_left, cost_right)
	var needed := need_left if preferred_side < 0 else need_right
	var step := clampf(needed, minf(MIN_SIDESTEP, max_sidestep), max_sidestep)
	var turned := heading + left * (float(preferred_side) * step)
	var limited := _limit_turn(forward, turned, deg_to_rad(MAX_TURN_DEGREES))
	nudge_frames += 1
	return limited


## Everything on the person layer inside the sample box, nearest along the way first.
##
## A dictionary per obstacle: `node`, `position`, `velocity` (zero for a tweened actor),
## `radius`, `approaching`, `ignored`, `distance` (along the way; negative is behind Q).
## `ignored` is the body Q is walking towards: the player the route is aimed at is the
## destination, not traffic, and the capsule's own contact is the right answer when the
## two meet. Holding a step for it would be Q refusing to walk to its goal.
func scan(
	world: World3D, here: Vector3, direction: Vector3, self_node: Node, towards: Node = null
) -> Array[Dictionary]:
	var obstacles: Array[Dictionary] = []
	if world == null or direction.length_squared() <= 0.0001:
		return obstacles
	var space := world.direct_space_state
	if space == null:
		return obstacles
	var forward := Vector3(direction.x, 0.0, direction.z)
	if forward.length_squared() <= 0.0001:
		return obstacles
	forward = forward.normalized()
	# The box is axis-aligned, so it is turned to face the way Q is walking: half of it in
	# front, and its square section across that line. It starts just above the floor the two
	# bodies share, so a body standing on it is met at its own height.
	_shape.size = Vector3(look_ahead * 2.0, SAMPLE_HEIGHT, LOOK_HALF_WIDTH * 2.0 + _body_radius)
	var facing := Basis(Vector3.UP, atan2(forward.x, forward.z))
	_params.shape = _shape
	_params.transform = Transform3D(
		facing,
		Vector3(here.x + forward.x * look_ahead, SAMPLE_FLOOR + SAMPLE_HEIGHT * 0.5,
			here.z + forward.z * look_ahead)
	)
	_params.collision_mask = PERSON_LAYER
	_params.collide_with_bodies = true
	_params.collide_with_areas = false
	_params.exclude = []
	var hits := space.intersect_shape(_params, MAX_OBSTACLES)
	var seen: Dictionary = {}
	for hit: Dictionary in hits:
		var collider: Object = hit.get("collider")
		if collider == null or collider == self_node or not (collider is Node):
			continue
		var body := collider as Node
		if body is StaticBody3D:
			# Scenery that happens to share the layer (see `PERSON_HEIGHT`). A static body
			# does not move, so nothing about it is traffic: Q's capsule meets it the way
			# it always has.
			continue
		if seen.has(body):
			continue
		seen[body] = true
		var obstacle := _describe(body)
		if obstacle.is_empty():
			continue
		obstacle["ignored"] = is_goal(body, towards)
		obstacles.append(obstacle)
	for obstacle: Dictionary in obstacles:
		var offset: Vector3 = obstacle["position"] - here
		offset.y = 0.0
		obstacle["distance"] = offset.dot(forward)
		obstacle["approaching"] = _is_approaching(obstacle, offset)
	obstacles.sort_custom(_nearest)
	return obstacles


func _describe(body: Node) -> Dictionary:
	var radius := FALLBACK_BODY_RADIUS
	var velocity := Vector3.ZERO
	if body is CharacterBody3D:
		velocity = (body as CharacterBody3D).velocity
		velocity.y = 0.0
		var capsule := capsule_radius_of(body)
		if capsule > 0.0:
			radius = capsule
	var height := _body_height(body)
	if height > 0.0 and (height < MINIMUM_BODY_HEIGHT or height < PERSON_HEIGHT):
		# A box shorter than a person - a pane of glass, a sill, a rail - is not someone
		# to step around. The capsule moving Q is still stopped by it in the usual way.
		return {}
	return {
		"node": body,
		"position": body.global_position,
		"velocity": velocity,
		"radius": radius,
		"approaching": false,
		"ignored": false,
		"distance": 0.0,
	}


## A walker is approaching while its velocity still closes the gap. A body with no velocity
## to read is an authored actor walking on a tween (`NpcActor.walk_along()`), which cannot
## be asked; the companion's stall watchdog is what tells that story, not this guess.
func _is_approaching(obstacle: Dictionary, offset: Vector3) -> bool:
	var velocity: Vector3 = obstacle["velocity"]
	if offset.length_squared() <= 0.0001 or velocity.length() <= MOVING_SPEED:
		return false
	return -offset.normalized().dot(velocity.normalized()) > APPROACH_FACTOR


## The side already taken while the call is close; a clearly cheaper side still wins. The
## point is stability, not stubbornness - a walker that has genuinely gone past must not
## drag Q along beside it.
func _choose_side(cost_left: float, cost_right: float) -> int:
	if preferred_side == 0:
		return -1 if cost_left <= cost_right else 1
	var preferred := cost_left if preferred_side < 0 else cost_right
	var other := cost_right if preferred_side < 0 else cost_left
	if preferred <= other * 1.35 + 0.05:
		return preferred_side
	return -preferred_side


## `to`, turned to lie at most `limit` radians from `from`, keeping `from`'s length.
func _limit_turn(from: Vector3, to: Vector3, limit: float) -> Vector3:
	var length := from.length()
	if length <= 0.0001:
		return to
	var a := from.normalized()
	var b := to.normalized()
	var angle := a.angle_to(b)
	if angle <= limit:
		return b * length
	var axis := a.cross(b)
	if axis.length_squared() <= 0.0001:
		return a * length
	return a.rotated(axis.normalized(), limit) * length


## The half-width of the capsule a body carries, or 0 when it carries none. Public and
## static because the companion measures itself with the same question this class asks
## about everyone else; two readers of one shape would drift.
static func capsule_radius_of(body: Node) -> float:
	if body == null:
		return 0.0
	for child: Node in body.get_children():
		var shape_node := child as CollisionShape3D
		if shape_node != null and shape_node.shape is CapsuleShape3D:
			return (shape_node.shape as CapsuleShape3D).radius
	return 0.0


## The tallest box the body carries, or 0 when it carries none (a character body whose
## shape is not a box is a person, whatever it is).
##
## Boxes are read because the layer alone is not a person test: the corridor's glazing adds
## a thin `GlassSafety` static body on this layer for every bay (1.29 m tall, 8 cm deep), and
## a body like that is scenery Q must let its own capsule collide with, not traffic to walk
## around. A person is taller than the sample and stands on the floor.
func _body_height(body: Node) -> float:
	var tallest := 0.0
	for child: Node in body.get_children():
		var shape_node := child as CollisionShape3D
		if shape_node != null and shape_node.shape is BoxShape3D:
			tallest = maxf(tallest, (shape_node.shape as BoxShape3D).size.y)
	return tallest


## The obstacle that is the goal, or an empty dictionary when the scan met none.
static func _find(obstacles: Array[Dictionary], towards: Node) -> Dictionary:
	if towards == null:
		return {}
	for obstacle: Dictionary in obstacles:
		if bool(obstacle["ignored"]):
			return obstacle
	return {}


## True when `body` is the thing Q is walking towards. Identity is not enough on its own:
## the player's capsule and Q's are on separate layers, and a scan can meet one frame's
## worth of a body before the other's transform has been copied, so a body standing within
## the goal's reach is the goal too. Holding a step for the player is the one behaviour
## that must never happen by accident.
static func is_goal(body: Node, towards: Node) -> bool:
	if towards == null or body == null:
		return false
	if body == towards:
		return true
	var offset: Vector3 = body.global_position - towards.global_position
	offset.y = 0.0
	return offset.length() <= GOAL_REACH


## The actor a body belongs to, for diagnostics only: the body itself, the `NpcActor` it
## carries, or the body when it carries none.
func _actor_of(body: Node) -> Node:
	if body is NpcActor:
		return body
	for child: Node in body.get_children():
		if child is NpcActor:
			return child
	return body


func _nearest(a: Dictionary, b: Dictionary) -> bool:
	return float(a["distance"]) < float(b["distance"])
