extends RefCounted

class_name BodyStepUp
## The one step-up rule for every walking `CharacterBody3D` in the game.
##
## `CharacterBody3D` treats every box as a wall. A kerb or a threshold that the navigation
## mesh walks over (`agent_max_climb`) therefore stops a body dead unless something lifts it
## onto the step. The player used to own that rule privately, and Q, which walks the same
## navigation mesh, had none: every kerb on Q's route was a wall it pressed against until the
## stall watchdog gave up. The rule lives here so both bodies take the same climb, through the
## same probe, and cannot drift apart.
##
## Only a near-horizontal tread is lifted onto. A smooth ramp is already a walkable floor, and
## treating its slope as a new step makes the body fight the ramp contact (`STEP_UP_SURFACE_DOT`).
## Callers keep their own `max_step_height`, because the navigation mesh's `agent_max_climb`
## has to be equal to it, and that check belongs to the owner of the body.

## A tread's normal must be this close to straight up to count as a step, not a ramp.
const STEP_UP_SURFACE_DOT := 0.985

## How far past the body's own radius the step probe looks for the surface it is about to
## step onto. A capsule stops when its *edge* touches the step, so the step's face is one
## radius away from the origin: a probe shorter than the radius always lands on the surface
## the body is already standing on, and the step-up never fires.
const STEP_PROBE_MARGIN := 0.15


## The radius of the first enabled capsule under `body`, read once by the owner: it decides
## where the step probe has to look, and it is a property of the scene, not of the frame.
static func measure_capsule_radius(body: CharacterBody3D) -> float:
	for child in body.get_children():
		var shape_node := child as CollisionShape3D
		if shape_node == null or shape_node.disabled:
			continue
		var capsule := shape_node.shape as CapsuleShape3D
		if capsule != null:
			return capsule.radius
	return 0.4


## Lifts `body` onto a low step instead of letting it press against one. Called before the
## owner's `move_and_slide()`, with the horizontal motion it is about to make.
##
## Only when the body is on the floor, moving, and actually blocked: the block has to be low
## enough to step over (a kerb, a threshold) and there has to be room above it. Anything taller
## (a desk, a wall) still stops the body. The probe uses the body's own collision mask, so it
## sees exactly the floors the body would collide with.
static func try_lift(
	body: CharacterBody3D, motion: Vector3, max_step_height: float, body_radius: float
) -> void:
	if max_step_height <= 0.0 or not body.is_on_floor() or motion.length() < 0.0001:
		return
	# A walkable slope also blocks a horizontal motion (the body cannot slide along it in a test),
	# so "blocked" alone would lift the body off every ramp it walks up. What makes a step is a
	# face the body cannot walk over: its normal is not floor-like. A ramp's normal is floor-like,
	# and the body walks it; lifting it is a jump, which is what the ramp test measures.
	var blocker := KinematicCollision3D.new()
	if not body.test_move(body.global_transform, motion, blocker):
		return
	if blocker.get_normal().dot(Vector3.UP) >= cos(body.floor_max_angle):
		return
	var raised := body.global_transform.translated(Vector3.UP * max_step_height)
	if body.test_move(raised, motion):
		return
	# Past the body's edge, not from the middle of it: see `STEP_PROBE_MARGIN`.
	var reach := maxf(body_radius + STEP_PROBE_MARGIN, motion.length() + STEP_PROBE_MARGIN)
	var ahead := motion.normalized() * reach
	var from := body.global_position + Vector3.UP * max_step_height + ahead
	var query := PhysicsRayQueryParameters3D.create(
		from, from - Vector3.UP * max_step_height * 2.0, body.collision_mask
	)
	query.exclude = [body.get_rid()]
	var hit := body.get_world_3d().direct_space_state.intersect_ray(query)
	if hit.is_empty():
		return
	var hit_normal: Vector3 = hit.get("normal", Vector3.UP)
	if hit_normal.dot(Vector3.UP) < STEP_UP_SURFACE_DOT:
		return
	var rise := float(hit["position"].y) - body.global_position.y
	if rise <= 0.02 or rise > max_step_height:
		return
	body.global_position.y += rise + 0.01
