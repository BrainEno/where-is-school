extends SceneTree
## Dynamic avoidance, played through the real walkway with real bodies.
##
## Q already walks the navigation route around walls and desks. What the map cannot
## do is notice the people in the way. This suite puts actual `CharacterBody3D`
## movers — walking, crossing, standing in doorways — into the corridor and checks
## that Q behaves like a companion rather than a machine chasing coordinates:
##
##  A. normal following stays normal with the avoidance layer installed: distance,
##     stop band, bounded path requests, and no avoidance activity without movers;
##  B. an oncoming walker is passed without collision, without sustained shoving,
##     and without the player re-inviting Q afterwards;
##  C. a crossing walker at right angles causes no deadlock and no left-right dance;
##  D. a stander in a narrow gap cannot be walked through or pushed away: Q waits;
##  E. when the stander walks away, Q resumes **by itself** and finishes the route —
##     no ask-along, no teleport, no scene reset;
##  F. switching locations while Q is parked behind a mover loses the old route and
##     the old avoidance state, keeps exactly one Q, and following resumes;
##  G. with several movers and a patrolling player nothing leaks or degrades: the
##     measured cost is printed as a real metric, not a guessed number.
##
## The movers are ordinary physics bodies driven by a tiny per-body script, so the
## avoidance layer sees them through the same physics queries it will use in the
## game. Nothing here mocks the navigation map, the collision world or Q's state
## machine; the only thing invented is "a classmate who walks", which the corridor
## does not author yet.
##
## Note on what a headless run cannot say: how the sidestep *looks*. Facing and
## gait come from `CharacterVisualAnimation` bound to this body's velocity, so the
## locomotion contract (idle below walk_enter_speed, walk/jog above) is exercised
## by physics here, but the final read is on the owner's manual checklist.

const Harness = preload("res://tests/test_harness.gd")

const CORRIDOR := "res://scenes/locations/corridor/corridor.tscn"
const CLASSROOM := "res://scenes/locations/classroom/classroom.tscn"
const TIME_SCALE := 4.0
const OVERALL_TIMEOUT_SECONDS := 380.0
## Capsule radii are 0.35 + 0.35: bodies this close are touching, not passing.
const SEPARATION_FLOOR := 0.6
const FOLLOW_TOLERANCE := 0.8

## Drives one mover: walk toward `move_target` at `move_speed`, stand when close.
const MOVER_SCRIPT := """
extends CharacterBody3D
var move_target := Vector3.ZERO
var move_speed := 1.5
func _physics_process(_delta: float) -> void:
	var flat := move_target - global_position
	flat.y = 0.0
	if flat.length() <= 0.06:
		velocity = Vector3.ZERO
	else:
		velocity = flat.normalized() * move_speed
	velocity.y = 0.0
	move_and_slide()
"""

var _failures: Array[String] = []
var _main: Node = null
var _host: LocationHost = null
var _player: PlayerController = null
var _sequence: OpeningSequence = null
var _dialogue: DialogueController = null
var _companion: CompanionController = null
var _location: LocationRoot = null
var _started_at_msec := 0
var _movers: Array[CharacterBody3D] = []
var _walls: Array[StaticBody3D] = []
## Closest the pair came, sampled on physics frames while polling.
var _min_q_mover := INF
var _max_q_lateral := 0.0
var _max_q_step := 0.0
var _q_sample_previous := Vector3.ZERO
var _has_q_sample := false


func _initialize() -> void:
	Harness.arm_watchdog(self, 400.0, "companion_avoidance_test.gd")
	call_deferred("_run")


func _run() -> void:
	_started_at_msec = Time.get_ticks_msec()
	var autoloads := Harness.ensure_state_autoloads(self)
	if autoloads["game_state"] == null or autoloads["narrative_state"] == null:
		Harness.finish(self, ["State autoloads are unavailable."], "")
		return
	Harness.clear_session_state(self)

	var packed: PackedScene = load("res://scenes/main/main.tscn")
	if packed == null:
		Harness.finish(self, ["main.tscn could not be loaded."], "")
		return
	_main = packed.instantiate()
	var sequence_node := _main.get_node_or_null("OpeningSequence")
	if sequence_node != null:
		sequence_node.set("autostart", false)
	root.add_child(_main)
	await process_frame
	await process_frame

	_host = _main.get_node_or_null("LocationHost") as LocationHost
	_player = _main.get_node_or_null("Player") as PlayerController
	_sequence = _main.get_node_or_null("OpeningSequence") as OpeningSequence
	_dialogue = _main.get_node_or_null("DialogueController") as DialogueController
	_companion = _main.get_node_or_null("Companion") as CompanionController
	if _host == null or _player == null or _sequence == null or _dialogue == null \
			or _companion == null:
		Harness.finish(self, ["Main did not expose the nodes this test needs."], "")
		return
	_sequence.allow_player_control()
	Engine.time_scale = TIME_SCALE
	await _physics_frames(4)

	_location = await _enter(CORRIDOR, &"FromClassroom")
	if _location == null:
		Harness.finish(self, ["The corridor did not load."], "")
		return
	_companion.join()
	await _physics_frames(6)
	if not _companion.is_with_player():
		Harness.finish(self, ["Q did not appear after joining in the corridor: %s." % _state()], "")
		return

	await _check_normal_following()
	await _check_oncoming_walker()
	await _check_crossing_walker()
	await _check_narrow_gap_and_release()
	await _check_transition_parked_and_back()
	await _check_multi_mover_stability()

	_clean_up()
	Harness.finish(
		self, _failures,
		"Q sidesteps and yields to moving neighbours without losing the route or the state machine."
	)


# --- A: normal following -----------------------------------------------------


func _check_normal_following() -> void:
	await _stage_pair(1.0, 3.5)
	var repaths_before := _companion.get_repath_count()
	var arrived := await _walk_player_along(5, 0.5, 15.0)
	if not arrived:
		_failures.append("A: Q did not follow a walking player on an empty walkway: %s." % _state())
	var gap := _flat_distance(_companion.global_position, _player.global_position)
	if gap > _companion.follow_distance + FOLLOW_TOLERANCE:
		_failures.append("A: Q fell %.2f m behind with nothing in the way: %s." % [gap, _state()])
	if _companion.is_waiting():
		_failures.append("A: Q waited on an empty walkway: %s." % _state())
	# Standing together must not ask the map for a route every frame: the interval
	# throttle bounds this to roughly one query per `repath_interval`.
	var repaths_at_stop := _companion.get_repath_count()
	await _dwell(2.0)
	var standing_repaths := _companion.get_repath_count() - repaths_at_stop
	if standing_repaths > 6:
		_failures.append(
			"A: %d route queries in 2 s of standing together (throttle broken)." % standing_repaths
		)
	if _companion.get_repath_count() - repaths_before < 1:
		_failures.append("A: Q closed the gap without ever asking for a route: %s." % _state())
	var stats := _companion.get_avoidance_stats()
	if int(stats["yield_frames"]) > 0 or int(stats["side_flips"]) > 0:
		_failures.append("A: avoidance decided something on an empty walkway: %s." % str(stats))
	_remove_movers()


# --- B: oncoming walker ------------------------------------------------------


func _check_oncoming_walker() -> void:
	await _stage_pair(1.0, 6.0)
	_min_q_mover = INF
	_max_q_lateral = 0.0
	var mover := _make_mover(Vector3(0.0, 0.0, 4.2), Vector3(0.0, 0.0, 0.5), 1.7)
	var crossed := await _wait_until(
		func() -> bool: return mover.global_position.z < 1.5, 25.0
	)
	if not crossed:
		_failures.append(
			"B: the oncoming walker never finished passing (q=%s mover=%s): %s."
			% [str(_companion.global_position), str(mover.global_position), _state()]
		)
	if _min_q_mover < SEPARATION_FLOOR:
		_failures.append(
			"B: Q and the oncoming walker touched (closest %.2f m): %s." % [_min_q_mover, _state()]
		)
	var stats := _companion.get_avoidance_stats()
	if _max_q_lateral < 0.25 and int(stats["yield_episodes"]) < 1:
		_failures.append(
			"B: Q neither stepped aside (max lateral %.2f m) nor paused: %s."
			% [_max_q_lateral, str(stats)]
		)
	if int(stats["side_flips"]) > 1:
		_failures.append("B: Q kept switching sidestep sides (%s)." % str(stats))
	# The passer is gone; Q must finish the job without being asked along again.
	var arrived := await _wait_until(
		func() -> bool:
			return _flat_distance(_companion.global_position, _player.global_position) \
				<= _companion.follow_distance + FOLLOW_TOLERANCE,
		20.0
	)
	if not arrived:
		_failures.append("B: Q never resumed after the passer left: %s." % _state())
	if _companion.is_waiting():
		_failures.append("B: Q stayed parked after the passer left: %s." % _state())
	_remove_movers()


# --- C: crossing walker ------------------------------------------------------


func _check_crossing_walker() -> void:
	await _stage_pair(1.0, 5.0)
	_min_q_mover = INF
	var mover := _make_mover(Vector3(-1.9, 0.0, 3.2), Vector3(1.9, 0.0, 3.2), 2.0)
	var cross_done := await _wait_until(
		func() -> bool: return mover.global_position.x > 1.5, 25.0
	)
	if not cross_done:
		_failures.append(
			"C: the crossing walker never finished (q=%s mover=%s): %s."
			% [str(_companion.global_position), str(mover.global_position), _state()]
		)
	if _min_q_mover < SEPARATION_FLOOR:
		_failures.append(
			"C: Q and the crossing walker touched (closest %.2f m): %s." % [_min_q_mover, _state()]
		)
	var arrived := await _wait_until(
		func() -> bool:
			return _flat_distance(_companion.global_position, _player.global_position) \
				<= _companion.follow_distance + FOLLOW_TOLERANCE,
		20.0
	)
	if not arrived:
		_failures.append("C: Q deadlocked or drifted after the crossing: %s." % _state())
	var stats := _companion.get_avoidance_stats()
	if int(stats["side_flips"]) > 2:
		_failures.append("C: Q oscillated between sides %d times: %s." % [int(stats["side_flips"]), str(stats)])
	_remove_movers()


# --- D + E: narrow gap, stander, and the stander leaving ----------------------


func _check_narrow_gap_and_release() -> void:
	# Player at 6.5: past the wall line, and far enough that the follow band
	# measured through the wall can never short-circuit the walk around the gap.
	await _stage_pair(1.0, 6.5)
	_make_gap_walls()
	_min_q_mover = INF
	_max_q_lateral = 0.0
	var stander := _make_mover(Vector3(0.0, 0.0, 4.2), Vector3(0.0, 0.0, 4.2), 0.0)
	if not await _rebake():
		_failures.append("D: the gap fixture did not bake.")
		return

	# D: the stander holds the only way through. Q must not walk through them or
	# push them out of the gap; it stops and parks.
	var parked := await _wait_until(
		func() -> bool:
			return _companion.is_waiting() or _companion.is_avoidance_yielding(),
		12.0
	)
	if not parked:
		_failures.append("D: Q kept trying to push past a stander in the gap: %s." % _state())
	if _min_q_mover < SEPARATION_FLOOR:
		_failures.append(
			"D: Q touched the stander (closest %.2f m): %s." % [_min_q_mover, _state()]
		)
	if _companion.global_position.z > 3.6:
		_failures.append("D: Q crossed the gap line while it was held: %s." % _state())
	if absf(stander.global_position.z - 4.2) > 0.25:
		_failures.append(
			"D: the stander was shoved out of the gap (z=%.2f)." % stander.global_position.z
		)
	if _companion.is_avoidance_yielding():
		var parked_yet := await _wait_until(func() -> bool: return _companion.is_waiting(), 8.0)
		if not parked_yet:
			_failures.append("D: a long yield never became a proper wait: %s." % _state())
	var waits_before := int(_companion.get_avoidance_stats()["waits"])

	# E: the stander walks away, out past the player's side of the gap. Q must
	# notice the empty way and carry on by itself — no ask-along, no player
	# movement, no teleport, no scene reset.
	stander.set("move_target", Vector3(1.2, 0.0, 5.6))
	stander.set("move_speed", 1.8)
	var released := await _wait_until(func() -> bool: return not _companion.is_waiting(), 10.0)
	if not released:
		_failures.append(
			"E: Q stayed parked after the stander left: %s (mover=%s)."
			% [_state(), str(stander.global_position)]
		)
	# The completion is "walked through the gap and closed to the band" — the flat
	# distance alone is small through the wall long before Q has crossed it.
	var passed := await _wait_until(
		func() -> bool:
			return _companion.global_position.z >= 4.2 \
				and _flat_distance(_companion.global_position, _player.global_position) \
					<= _companion.follow_distance + FOLLOW_TOLERANCE,
		25.0
	)
	if not passed:
		_failures.append("E: Q never finished the route after the way opened: %s." % _state())
	if _companion.global_position.z < 4.0:
		_failures.append("E: Q did not actually go through the gap: %s." % _state())
	if int(_companion.get_avoidance_stats()["waits"]) < waits_before:
		_failures.append("E: the wait counter went backwards.")
	_remove_movers()
	_clean_up_walls()
	await _rebake()


# --- F: scene switch while parked behind a mover ------------------------------


func _check_transition_parked_and_back() -> void:
	await _stage_pair(1.0, 6.5)
	_make_gap_walls()
	var stander := _make_mover(Vector3(0.0, 0.0, 4.2), Vector3(0.0, 0.0, 4.2), 0.0)
	if not await _rebake():
		_failures.append("F: the gap fixture did not bake.")
		return
	var parked := await _wait_until(
		func() -> bool: return _companion.is_waiting() or _companion.is_avoidance_yielding(),
		12.0
	)
	if not parked:
		_failures.append("F: could not park Q behind the stander: %s." % _state())
	stander.queue_free()
	await _physics_frames(2)
	_clean_up_walls()
	await _rebake()

	# The swap runs while Q is still in the parked bookkeeping, so any stale route,
	# stale side preference or stale blocker reference would surface here.
	_location = await _enter(CLASSROOM, &"PlayerStart")
	if _location == null:
		_failures.append("F: the classroom did not load.")
		return
	if _companion.visible:
		_failures.append("F: the companion showed up in the classroom, where Q is authored.")
	if _count_visible_q() != 1:
		_failures.append("F: the classroom shows %d visible Q(s)." % _count_visible_q())
	if _companion.is_walking_route():
		_failures.append("F: the old corridor route survived the swap: %s." % _state())
	if _companion.is_avoidance_yielding() or _companion.is_waiting():
		_failures.append("F: avoidance/waiting state survived the swap: %s." % _state())

	_location = await _enter(CORRIDOR, &"FromClassroom")
	if _location == null:
		_failures.append("F: the corridor did not load back.")
		return
	if _count_visible_q() != 1:
		_failures.append("F: the corridor shows %d visible Q(s)." % _count_visible_q())
	if not _companion.visible:
		_failures.append("F: Q did not come back to the corridor.")
	if not _companion.is_navigation_ready():
		_failures.append("F: navigation readiness was not re-earned on the new map: %s." % _state())
	var arrived := await _wait_until(
		func() -> bool:
			return _flat_distance(_companion.global_position, _player.global_position) \
				<= _companion.follow_distance + 1.0,
		20.0
	)
	if not arrived:
		_failures.append("F: following did not resume after the swap: %s." % _state())
	_remove_movers()


# --- G: several movers, measured cost ----------------------------------------


func _check_multi_mover_stability() -> void:
	await _stage_pair(1.0, 5.0)
	_min_q_mover = INF
	# Three patrollers and a walking player: a small crowd, not a benchmark.
	var m1 := _make_mover(Vector3(-1.6, 0.0, 2.6), Vector3(1.6, 0.0, 2.6), 1.2)
	var m2 := _make_mover(Vector3(1.1, 0.0, 5.6), Vector3(1.1, 0.0, 1.2), 1.4)
	var m3 := _make_mover(Vector3(-1.9, 0.0, 4.0), Vector3(1.9, 0.0, 4.0), 1.6)
	var repaths_before := _companion.get_repath_count()
	var waits_before := int(_companion.get_avoidance_stats()["waits"])
	var started := Time.get_ticks_msec()
	var q_started := _companion.global_position
	# 12 real seconds of walking, measured at physics-frame boundaries.
	while Time.get_ticks_msec() - started < 12000:
		_sample_pairs()
		var phase := fmod(float(Time.get_ticks_msec() - started) / 3000.0, 2.0)
		var target_z := 4.0 + 2.0 * (phase if phase < 1.0 else 2.0 - phase)
		_player.teleport(Transform3D(Basis.IDENTITY, Vector3(0.0, 0.0, target_z)))
		if _flat_distance(m1.global_position, m1.get("move_target")) < 0.1:
			m1.set("move_target", Vector3(-1.6, 0.0, 2.6) if m1.global_position.x > 0.0 else Vector3(1.6, 0.0, 2.6))
		if _flat_distance(m2.global_position, m2.get("move_target")) < 0.1:
			m2.set("move_target", Vector3(1.1, 0.0, 5.6) if m2.global_position.z < 3.0 else Vector3(1.1, 0.0, 1.2))
		if _flat_distance(m3.global_position, m3.get("move_target")) < 0.1:
			m3.set("move_target", Vector3(-1.9, 0.0, 4.0) if m3.global_position.x > 0.0 else Vector3(1.9, 0.0, 4.0))
		await physics_frame
	var elapsed_seconds := float(Time.get_ticks_msec() - started) / 1000.0
	var stats := _companion.get_avoidance_stats()
	var repaths := _companion.get_repath_count() - repaths_before
	var waits := int(stats["waits"]) - waits_before
	var travelled := _flat_distance(q_started, _companion.global_position)

	# Real numbers first: printed for the CI log and surfaced as a notice so the
	# run evidence carries the measurements instead of this report guessing them.
	var metrics := {
		"environment": "headless Godot 4.7.2 on the CI runner; 3 movers + patrolling player",
		"elapsed_seconds": snappedf(elapsed_seconds, 0.1),
		"path_queries": repaths,
		"path_queries_per_second": snappedf(float(repaths) / maxf(elapsed_seconds, 0.1), 0.01),
		"avoidance_frames": int(stats["steer_frames"]),
		"yield_frames": int(stats["yield_frames"]),
		"yield_episodes": int(stats["yield_episodes"]),
		"side_flips": int(stats["side_flips"]),
		"waits": waits,
		"q_travelled_m": snappedf(travelled, 0.1),
		"q_avg_speed_mps": snappedf(travelled / maxf(elapsed_seconds, 0.1), 0.01),
		"closest_q_mover_m": snappedf(_min_q_mover, 0.01) if is_finite(_min_q_mover) else -1.0,
	}
	print("::notice::companion-avoidance-metrics %s" % JSON.stringify(metrics))
	if OS.get_environment("GITHUB_ACTIONS") == "true":
		# Annotations are capped per step; a dedicated workflow step publishes
		# this file so the numbers are retrievable from the run afterwards.
		var record := FileAccess.open("res://companion_avoidance_metrics.json", FileAccess.WRITE)
		if record != null:
			record.store_string(JSON.stringify(metrics))
			record.close()

	if not _is_finite(travelled):
		_failures.append("G: Q ended up somewhere non-finite: %s." % _state())
	if repaths > 80:
		_failures.append("G: %d path queries in %.1f s: the throttle is not holding." % [repaths, elapsed_seconds])
	if waits > 8:
		_failures.append("G: %d waits in %.1f s of mild crowding: the state machine is thrashing." % [waits, elapsed_seconds])
	if not is_finite(_min_q_mover):
		_failures.append("G: no mover separation was sampled at all.")
	if _min_q_mover < SEPARATION_FLOOR - 0.1:
		_failures.append("G: a mover overlapped Q during the run (closest %.2f m)." % _min_q_mover)
	if absf(_companion.global_position.x) > 2.2 or _companion.global_position.y < -0.5:
		_failures.append("G: Q walked out of the corridor: %s." % _state())
	if not _companion.is_navigation_ready():
		_failures.append("G: navigation readiness was lost during the run: %s." % _state())
	_remove_movers()


# --- fixture helpers ---------------------------------------------------------


## Player and Q on the empty walkway, Q behind and walking up to the player.
func _stage_pair(q_z: float, player_z: float) -> void:
	_remove_movers()
	_clean_up_walls()
	await _rebake()
	_min_q_mover = INF
	_max_q_lateral = 0.0
	_max_q_step = 0.0
	_has_q_sample = false
	_player.teleport(Transform3D(Basis.IDENTITY, Vector3(0.0, 0.0, player_z)))
	await _physics_frames(2)
	_companion.global_position = Vector3(0.0, 0.0, q_z)
	_companion.velocity = Vector3.ZERO
	if _companion.is_waiting():
		_companion.resume_following()
	await _physics_frames(1)


func _make_mover(at: Vector3, target: Vector3, speed: float) -> CharacterBody3D:
	var body := CharacterBody3D.new()
	body.name = "AvoidanceTestMover"
	body.collision_layer = 1
	body.collision_mask = 5
	var shape := CollisionShape3D.new()
	var capsule := CapsuleShape3D.new()
	capsule.radius = 0.35
	capsule.height = 1.7
	shape.shape = capsule
	shape.position = Vector3(0.0, 0.9, 0.0)
	body.add_child(shape)
	var script := GDScript.new()
	script.source_code = MOVER_SCRIPT
	script.reload()
	body.set_script(script)
	_location.add_child(body)
	body.global_position = at
	body.set("move_target", target)
	body.set("move_speed", speed)
	_movers.append(body)
	return body


func _remove_movers() -> void:
	for body: CharacterBody3D in _movers:
		if is_instance_valid(body):
			body.queue_free()
	_movers.clear()


## The gap is 1.6 m wide — one person at a time (the companion_obstacle fixture
## width): a body standing in its middle leaves no lane wide enough to pass. The
## walls ARE baked into the navigation mesh (a route that lies about a wall makes
## every distance-based decision wrong), and the segments run 9 m to each side,
## well past any walkable floor, so there is no walking around their ends. The
## stander is a mover, so the mesh sees an open gap and only the stander decides
## whether the way is passable.
func _make_gap_walls() -> void:
	_clean_up_walls()
	for side: float in [-4.9, 4.9]:
		var wall := StaticBody3D.new()
		wall.name = "AvoidanceTestGapWall"
		wall.collision_layer = 1
		wall.collision_mask = 0
		var shape := CollisionShape3D.new()
		var box := BoxShape3D.new()
		box.size = Vector3(8.2, 3.0, 0.2)
		shape.shape = box
		wall.add_child(shape)
		_location.add_child(wall)
		wall.global_position = Vector3(side, 1.5, 4.2)
		_walls.append(wall)


func _clean_up_walls() -> void:
	for wall: StaticBody3D in _walls:
		if is_instance_valid(wall):
			wall.queue_free()
	_walls.clear()


## Restores the corridor mesh after the gap walls are taken out, so the next case
## starts on a map that agrees with the floor.
func _rebake() -> bool:
	var nav := _location.get_node_or_null("Navigation") as LocationNavigation
	if nav == null:
		return false
	if not nav.bake_region():
		return false
	var guard := 0
	while guard < 240:
		if nav.is_baked() and nav.is_routable():
			return true
		await physics_frame
		guard += 1
	return false


func _clean_up() -> void:
	_remove_movers()
	_clean_up_walls()


# --- walking and waiting -----------------------------------------------------


## Walks the player forward in small steps until Q holds the follow band.
func _walk_player_along(steps: int, step_m: float, limit_seconds: float) -> bool:
	var start := _player.global_position
	for index: int in steps:
		if _time_up(limit_seconds):
			return false
		_player.teleport(
			Transform3D(Basis.IDENTITY, start + Vector3(0.0, 0.0, step_m * float(index + 1)))
		)
		await _wait_until(
			func() -> bool:
				return _flat_distance(_companion.global_position, _player.global_position) \
					<= _companion.follow_distance + FOLLOW_TOLERANCE,
			8.0
		)
	return _flat_distance(_companion.global_position, _player.global_position) \
		<= _companion.follow_distance + FOLLOW_TOLERANCE


## Polls `condition` on physics frames, sampling the pairs this suite measures.
## Physics frames, not process frames, because the positions are post-solve.
func _wait_until(condition: Callable, limit_seconds: float) -> bool:
	var deadline := Time.get_ticks_msec() + int(limit_seconds * 1000.0)
	while not bool(condition.call()):
		_sample_pairs()
		await physics_frame
		if Time.get_ticks_msec() > deadline:
			_sample_pairs()
			return false
	return true


## Lets `seconds` of real time pass while sampling. Used only where the assertion
## is about *rate* ("no route queries while standing"), never to race an outcome.
func _dwell(seconds: float) -> void:
	var deadline := Time.get_ticks_msec() + int(seconds * 1000.0)
	while Time.get_ticks_msec() < deadline:
		_sample_pairs()
		await physics_frame


func _sample_pairs() -> void:
	if _companion == null or not is_instance_valid(_companion):
		return
	if _has_q_sample:
		_max_q_step = maxf(
			_max_q_step,
			_flat_distance(_companion.global_position, _q_sample_previous)
		)
	_q_sample_previous = _companion.global_position
	_has_q_sample = true
	_max_q_lateral = maxf(_max_q_lateral, absf(_companion.global_position.x))
	for body: CharacterBody3D in _movers:
		if is_instance_valid(body):
			_min_q_mover = minf(
				_min_q_mover,
				_flat_distance(_companion.global_position, body.global_position)
			)


func _enter(scene: String, spawn: StringName) -> LocationRoot:
	if not _host.load_location(scene, spawn, _player):
		return null
	await _frames(3)
	await _physics_frames(2)
	var waited := 0
	while _player != null and not _player.is_control_enabled() and waited < 40:
		await _frames(1)
		waited += 1
	if _player != null and not _player.is_control_enabled():
		_sequence.allow_player_control()
		await _frames(3)
	var guard := 0
	while guard < 180:
		var current := _host.get_current()
		var nav: LocationNavigation = null
		if current != null:
			nav = current.get_node_or_null("Navigation") as LocationNavigation
		if nav != null and nav.is_baked() and nav.is_routable():
			break
		await physics_frame
		guard += 1
	_location = _host.get_current()
	return _location


func _count_visible_q() -> int:
	var count := 0
	for node: Node in get_nodes_in_group("npc_actor"):
		var actor := node as NpcActor
		if actor == null or String(actor.npc_id) != "q":
			continue
		if actor.is_visible_in_tree():
			count += 1
	return count


func _state() -> String:
	var stats := _companion.get_avoidance_stats() if _companion != null else {}
	return (
		"q=(%.2f,%.2f) player=(%.2f,%.2f) gap=%.2f waiting=%s yielding=%s route=%d"
		+ " repath=%d note='%s' avoid=%s"
	) % [
		_companion.global_position.x, _companion.global_position.z,
		_player.global_position.x, _player.global_position.z,
		_flat_distance(_companion.global_position, _player.global_position),
		str(_companion.is_waiting()), str(_companion.is_avoidance_yielding()),
		_companion.get_route().size(), _companion.get_repath_count(),
		_companion.get_last_chase_note(), str(stats),
	]


func _flat_distance(a: Vector3, b: Vector3) -> float:
	return Vector2(a.x - b.x, a.z - b.z).length()


func _is_finite(value: float) -> bool:
	return not is_nan(value) and not is_inf(value)


func _time_up(limit_seconds: float) -> bool:
	return Time.get_ticks_msec() - _started_at_msec > int(limit_seconds * 1000.0)


func _frames(count: int) -> void:
	for _index in count:
		await process_frame


func _physics_frames(count: int) -> void:
	for _index in count:
		await physics_frame
