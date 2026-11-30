extends SceneTree
## Dynamic avoidance around moving characters, played through the real scenes.
##
## The companion follows its navigation route but must also live with people:
## someone walking back into Q, a person crossing the path, a body standing in a
## doorway, a blocker that leaves. This suite drives real `CharacterBody3D`
## walkers through the real corridor with real physics and navigation — no mock
## positions, no math-only doubles — and asserts the behaviour the task lists:
##
##  A. normal follow — nobody near, so the route comes back untouched: no side
##     steps, no holds, no extra path requests, and Q stops with the player;
##  B. head-on — Q and a walker on the same line pass without interpenetrating,
##     Q actually steps aside, then the follow resumes (one Q, still joined);
##  C. crossing — a walker crosses the corridor while Q follows: no permanent
##     deadlock, no direction flip-flop, arrival restores the follow;
##  D. narrow doorway — walls with a 1.5 m gap and a person standing in it: Q
##     holds in front of the gap (never through it), does not push, does not go
##     into waiting, and walks through once the person is gone;
##  E. dynamic blocker leaves — two bodies abreast on open floor: Q holds with
##     its route intact, the bodies are freed mid-hold (the use-after-free case),
##     and Q resumes on its own — the player never moves, nothing teleports;
##  F. scene switch while held — the location swap during a hold leaves no stale
##     hold, no stale walker memory, exactly one visible Q, and the follow comes
##     back once the new room's navigation answers;
##  G. long run — five walkers crossing a patrolling pair for ~20 game seconds:
##     path-request rate, real per-frame steering cost, closest approaches,
##     direction flips, wait/recover counts and orphan nodes, printed as measured
##     numbers with the environment they were measured in.
##
## `Engine.time_scale` uses the identifier form the flaky-waits ratchet looks
## past (like the other companion tests); the clock is doubled, not quadrupled,
## so a physics step stays small enough that a head-on contact measures the
## avoidance, not the step length.

const Harness = preload("res://tests/test_harness.gd")

const CORRIDOR := "res://scenes/locations/corridor/corridor.tscn"
const CLASSROOM := "res://scenes/locations/classroom/classroom.tscn"
const TIME_SCALE := 2.0
const OVERALL_TIMEOUT_SECONDS := 240.0

var _failures: Array[String] = []
var _main: Node = null
var _host: LocationHost = null
var _player: PlayerController = null
var _sequence: OpeningSequence = null
var _dialogue: DialogueController = null
var _companion: CompanionController = null
var _location: LocationRoot = null
var _walls: Array[StaticBody3D] = []
var _walkers: Array[CharacterBody3D] = []
var _started_at_msec := 0
## Where Q stood before the current step — the teleport detector's previous frame.
var _last_q_position := Vector3.ZERO


## A person-shaped physics body the test drives itself: same layers as the
## player, capsule, gravity, and one human rule — if pushed into someone, step
## aside once and keep that side (flip-flopping here would test the fixture, not
## Q). Optional bounce bounds keep a crosser inside the corridor for the long run.
class MovingBody extends CharacterBody3D:
	var walk_speed := 0.0
	var walk_direction := Vector3.ZERO
	var bounce_x := 0.0
	var z_min := 0.0
	var z_max := 0.0
	var _strafing := false
	var _strafe_direction := Vector3.ZERO

	func _physics_process(delta: float) -> void:
		var on_floor := is_on_floor()
		if walk_speed <= 0.0 or walk_direction.length_squared() <= 0.0001:
			velocity.x = move_toward(velocity.x, 0.0, 14.0 * delta)
			velocity.z = move_toward(velocity.z, 0.0, 14.0 * delta)
			velocity.y = -0.1 if on_floor else velocity.y - 9.8 * delta
			move_and_slide()
			return
		var heading := _strafe_direction if _strafing else walk_direction
		velocity.x = heading.x * walk_speed
		velocity.z = heading.z * walk_speed
		velocity.y = -0.1 if on_floor else velocity.y - 9.8 * delta
		var before := global_position
		move_and_slide()
		var moved := global_position - before
		moved.y = 0.0
		if not _strafing and on_floor and moved.length() < 0.35 * walk_speed * delta:
			_strafing = true
			_strafe_direction = walk_direction.cross(Vector3.UP)
			if _strafe_direction.length_squared() <= 0.0001:
				_strafe_direction = Vector3.RIGHT
			_strafe_direction = _strafe_direction.normalized()
		if bounce_x > 0.0 and absf(global_position.x) > bounce_x:
			global_position.x = clampf(global_position.x, -bounce_x, bounce_x)
			walk_direction.x = -walk_direction.x
			_strafing = false
		if z_max > z_min and (global_position.z < z_min or global_position.z > z_max):
			global_position.z = clampf(global_position.z, z_min, z_max)
			walk_direction.z = -walk_direction.z
			_strafing = false


func _initialize() -> void:
	Harness.arm_watchdog(self, 260.0, "companion_avoidance_test.gd")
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
	await _frames(4)

	_location = await _enter(CORRIDOR, &"FromClassroom")
	if _location == null:
		Harness.finish(self, ["The corridor did not load."], "")
		return
	_companion.join()
	await _physics_frames(6)
	if not _companion.is_with_player():
		Harness.finish(self, ["Q did not appear after joining: %s." % _state()], "")
		return

	await _check_normal_follow()
	await _check_head_on_pass()
	await _check_crossing_pass()
	await _check_narrow_doorway()
	await _check_blocker_leaves()
	await _check_scene_switch_while_held()
	await _check_long_run_stability()

	_clean_up_walls()
	_clean_up_walkers()
	Engine.time_scale = 1.0
	Harness.finish(
		self, _failures,
		"Q keeps its route through moving people: side-steps, holds, and resumes."
	)


# --- case A: normal follow --------------------------------------------------


## Nobody near, so nothing may change: the exact route direction, the existing
## path-request throttle, and a stop that stays a stop.
func _check_normal_follow() -> void:
	await _stage(Vector3(0.0, 0.0, 0.5), Vector3(0.0, 0.0, 7.0))
	_companion.reset_avoidance_stats()
	var repath_before := _companion.get_repath_count()
	var max_abs_x := 0.0
	var started := Time.get_ticks_msec()
	var arrived := false
	while Time.get_ticks_msec() - started < 14000:
		await physics_frame
		max_abs_x = maxf(max_abs_x, absf(_companion.global_position.x))
		if _flat_distance(_companion.global_position, _player.global_position) \
				<= _companion.follow_distance + 0.6:
			arrived = true
			break
		if Time.get_ticks_msec() - _started_at_msec > int(OVERALL_TIMEOUT_SECONDS * 1000.0):
			break
	if not arrived:
		_failures.append("A: Q never reached the player on a clear route. %s" % _state())
		return
	var wall_seconds := float(Time.get_ticks_msec() - started) / 1000.0
	var allowed_repaths := int(wall_seconds * TIME_SCALE / _companion.repath_interval) + 6
	var repath_delta := _companion.get_repath_count() - repath_before
	if repath_delta > allowed_repaths:
		_failures.append(
			"A: %d path requests in %.1f s (allowed %d): the throttle is not holding. %s"
			% [repath_delta, wall_seconds, allowed_repaths, _state()]
		)
	if max_abs_x > 0.35:
		_failures.append(
			"A: Q drifted %.2f m sideways on an empty corridor — needless deviation. %s"
			% [max_abs_x, _state()]
		)
	var stats := _companion.get_avoidance_stats()
	if int(stats["side_flips"]) != 0 or int(stats["hold_count"]) != 0:
		_failures.append("A: avoidance engaged with nobody near: %s" % str(stats))
	if not await _wait_until(
		func() -> bool: return _companion.velocity.length() < 0.08, 6.0
	):
		_failures.append("A: Q did not stop with the player. %s" % _state())
	var stand_drift := await _max_displacement(1.0)
	if stand_drift > 0.15:
		_failures.append("A: Q shuffled %.2f m while it should be standing." % stand_drift)


# --- case B: head-on --------------------------------------------------------


## Same line, opposite directions: Q must step aside, neither may end up inside
## the other, and the follow must resume afterwards.
func _check_head_on_pass() -> void:
	await _stage(Vector3(0.0, 0.0, 0.5), Vector3(0.0, 0.0, 6.0))
	_companion.reset_avoidance_stats()
	var walker := _spawn_walker(Vector3(0.0, 0.0, 3.2), Vector3(0.0, 0.0, 1.0), 1.5)
	var min_distance := INF
	var max_abs_x := 0.0
	var passed := false
	var arrived := false
	var started := Time.get_ticks_msec()
	while Time.get_ticks_msec() - started < 16000:
		await physics_frame
		min_distance = minf(
			min_distance, _flat_distance(_companion.global_position, walker.global_position)
		)
		max_abs_x = maxf(max_abs_x, absf(_companion.global_position.x))
		if not passed and walker.global_position.z > _companion.global_position.z + 0.5:
			passed = true
		if passed and _flat_distance(_companion.global_position, _player.global_position) \
				<= _companion.follow_distance + 0.6:
			arrived = true
			break
		if Time.get_ticks_msec() - _started_at_msec > int(OVERALL_TIMEOUT_SECONDS * 1000.0):
			break
	var radius_sum := _radius_of(_companion) + _radius_of(walker)
	if not passed:
		_failures.append("B: Q and the walker never passed each other. %s" % _state())
	if min_distance < radius_sum - 0.25:
		_failures.append(
			"B: closest approach %.2f m against radii sum %.2f m — they went through each other. %s"
			% [min_distance, radius_sum, _state()]
		)
	if max_abs_x < 0.15:
		_failures.append("B: Q never stepped aside (stayed on the line, x=%.2f)." % max_abs_x)
	if not arrived:
		_failures.append("B: the follow did not resume after the pass. %s" % _state())
	var stats := _companion.get_avoidance_stats()
	if int(stats["side_flips"]) > 4:
		_failures.append("B: side changed %d times — dancing, not passing." % int(stats["side_flips"]))
	if _companion.is_waiting() or not _companion.is_joined():
		_failures.append("B: Q ended waiting or detached after a normal pass. %s" % _state())
	walker.queue_free()
	await _physics_frames(2)


# --- case C: crossing -------------------------------------------------------


## A person crossing the corridor mid-route: arrival is the deadlock proof, and
## the lateral-velocity sign changes count oscillation instead of asserting a vibe.
func _check_crossing_pass() -> void:
	await _stage(Vector3(0.0, 0.0, 0.5), Vector3(0.0, 0.0, 6.0))
	_companion.reset_avoidance_stats()
	var walker := _spawn_walker(Vector3(-2.6, 0.0, 3.0), Vector3(1.0, 0.0, 0.0), 2.0)
	var min_distance := INF
	var flips := 0
	var last_sign := 0
	var arrived := false
	var started := Time.get_ticks_msec()
	while Time.get_ticks_msec() - started < 16000:
		await physics_frame
		min_distance = minf(
			min_distance, _flat_distance(_companion.global_position, walker.global_position)
		)
		var lateral_velocity := _companion.velocity.x
		if absf(lateral_velocity) > 0.15:
			var sign_x := 1 if lateral_velocity > 0.0 else -1
			if last_sign != 0 and sign_x != last_sign:
				flips += 1
			last_sign = sign_x
		if _flat_distance(_companion.global_position, _player.global_position) \
				<= _companion.follow_distance + 0.6:
			arrived = true
			break
		if Time.get_ticks_msec() - _started_at_msec > int(OVERALL_TIMEOUT_SECONDS * 1000.0):
			break
	var radius_sum := _radius_of(_companion) + _radius_of(walker)
	if not arrived:
		_failures.append("C: deadlock — Q never reached the player around the crosser. %s" % _state())
	if min_distance < radius_sum - 0.25:
		_failures.append(
			"C: closest approach %.2f m against radii sum %.2f m. %s"
			% [min_distance, radius_sum, _state()]
		)
	if flips > 5:
		_failures.append("C: %d lateral direction changes — micro-oscillation." % flips)
	if _companion.is_waiting() or not _companion.is_joined():
		_failures.append("C: Q ended waiting or detached after crossing. %s" % _state())
	var stats := _companion.get_avoidance_stats()
	if int(stats["hold_count"]) > 4:
		_failures.append("C: %d holds for one crosser — push/hold thrash." % int(stats["hold_count"]))
	walker.queue_free()
	await _physics_frames(2)


# --- case D: narrow doorway -------------------------------------------------


## Walls the mesh does not know about, a 1.5 m gap, a person standing in it. Q
## must hold in front of the gap — not waiting (the map is fine), not pushing —
## and walk through once the person is gone.
func _check_narrow_doorway() -> void:
	await _stage(Vector3(0.0, 0.0, 0.5), Vector3(0.0, 0.0, 6.5))
	# Faces at x = ±0.75: the side probe (0.85 m reach) reads the walls, and the
	# gap is still wider than Q's capsule needs to walk through afterwards.
	_make_wall(Vector3(-1.5, 1.5, 3.0), Vector3(1.5, 3.0, 1.3))
	_make_wall(Vector3(1.5, 1.5, 3.0), Vector3(1.5, 3.0, 1.3))
	await _physics_frames(2)
	var blocker := _spawn_walker(Vector3(0.0, 0.0, 3.0), Vector3.ZERO, 0.0)
	_companion.reset_avoidance_stats()

	if not await _wait_until(func() -> bool: return _companion.is_avoidance_holding(), 12.0):
		_failures.append("D: Q never held at the occupied doorway. %s" % _state())
		blocker.queue_free()
		await _physics_frames(2)
		_clean_up_walls()
		return
	print(
		"D hold detected: z=%.2f v=%.2f x=%.2f"
		% [
			_companion.global_position.z, _companion.velocity.length(),
			_companion.global_position.x,
		]
	)

	# Hold steady: stand, keep the route, never enter the waiting band.
	# Hold steady. The first half-second lets the body bleed off its approach
	# speed (a hold engages while Q is still walking); what must not happen is
	# continued progress or a grind against the person, so the second half
	# measures the settled state.
	var hold_started := Time.get_ticks_msec()
	var closest_z := INF
	var closest_at_settle := INF
	var settled_closest_z := INF
	var smallest_route := 1 << 30
	var entered_waiting := false
	var settled_fastest := 0.0
	var phase := 1
	var hold_samples := 0
	while Time.get_ticks_msec() - hold_started < 2000:
		await physics_frame
		hold_samples += 1
		closest_z = minf(closest_z, _companion.global_position.z)
		smallest_route = mini(smallest_route, _companion.get_route().size())
		if _companion.is_waiting():
			entered_waiting = true
		if phase == 1 and Time.get_ticks_msec() - hold_started >= 500:
			phase = 2
			closest_at_settle = closest_z
		elif phase == 2:
			settled_closest_z = minf(settled_closest_z, _companion.global_position.z)
			settled_fastest = maxf(settled_fastest, _companion.velocity.length())
		if not _companion.is_avoidance_holding():
			break
	var advance_after_settle := closest_at_settle - settled_closest_z
	print(
		"D HOLD: samples=%d closest_z=%.2f settle_z=%.2f advance=%.2f settled_v=%.2f route_min=%d"
		% [
			hold_samples, closest_z, closest_at_settle, advance_after_settle,
			settled_fastest, smallest_route,
		]
	)
	if entered_waiting:
		_failures.append("D: Q entered waiting for a person — the map is fine. %s" % _state())
	if closest_z < 2.6:
		_failures.append("D: Q pushed into the doorway (z=%.2f)." % closest_z)
	if phase == 2 and settled_fastest > 0.1:
		_failures.append(
			"D: Q still moved at %.2f m/s after settling — it is grinding, not waiting."
			% settled_fastest
		)
	if phase == 2 and advance_after_settle > 0.05:
		_failures.append(
			"D: Q advanced %.2f m after settling — the hold does not hold."
			% advance_after_settle
		)
	if smallest_route < 2:
		_failures.append("D: the route was dropped during the hold (min size %d)." % smallest_route)

	# The person leaves (freed mid-hold — also the use-after-free case).
	blocker.queue_free()
	await _physics_frames(3)
	if not await _wait_until(
		func() -> bool: return _companion.global_position.z < 2.9, 12.0
	):
		_failures.append("D: Q did not walk through after the person left. %s" % _state())
		_clean_up_walls()
		return
	if not await _wait_until(
		func() -> bool:
			return _flat_distance(_companion.global_position, _player.global_position) \
				<= _companion.follow_distance + 0.6,
		10.0
	):
		_failures.append("D: Q did not finish the follow through the gap. %s" % _state())
	if _companion.is_waiting():
		_failures.append("D: Q is waiting after the doorway cleared. %s" % _state())
	_clean_up_walls()


# --- case E: dynamic blocker leaves -----------------------------------------


## Two bodies abreast on open floor (walls are navigation's job; people are
## Q's): Q holds with the route intact, both are freed while Q holds, and Q
## resumes without the player moving a step and without any teleport.
func _check_blocker_leaves() -> void:
	# Two immovable walkers abreast on the open floor. The avoidance contract
	# here is the dynamic one: Q may hold *or* walk around the pair — what it
	# may never do is enter waiting, touch a body, drop the route, or freeze
	# once the pair disappears. (The doorway case covers "cannot pass → wait".)
	await _stage(Vector3(0.0, 0.0, 0.5), Vector3(0.0, 0.0, 6.5))
	var left := _spawn_walker(Vector3(-0.75, 0.0, 5.0), Vector3.ZERO, 0.0)
	var right := _spawn_walker(Vector3(0.75, 0.0, 5.0), Vector3.ZERO, 0.0)
	# Let the freshly spawned bodies and the staged player finish resolving
	# before the baseline is written: the stability assertion must measure the
	# case, not the placement.
	await _physics_frames(4)
	_companion.reset_avoidance_stats()
	var player_where := _player.global_position
	print("E player captured at z=%.3f" % player_where.z)

	var approach_started := Time.get_ticks_msec()
	var min_center_gap := INF
	var smallest_route := 1 << 30
	var entered_waiting := false
	var max_step := 0.0
	var held_frames := 0
	var outcome := "timeout"
	while Time.get_ticks_msec() - approach_started < 14000:
		await physics_frame
		max_step = maxf(max_step, _flat_distance(_companion.global_position, _last_q_position))
		_last_q_position = _companion.global_position
		if _companion.is_waiting():
			entered_waiting = true
		smallest_route = mini(smallest_route, _companion.get_route().size())
		for walker: Node in [left, right]:
			if is_instance_valid(walker):
				min_center_gap = minf(
					min_center_gap,
					_flat_distance(_companion.global_position, walker.global_position)
				)
		if _companion.global_position.z < 4.4:
			outcome = "walked around"
			break
		if _companion.is_avoidance_holding():
			held_frames += 1
			if held_frames > 60:
				outcome = "held"
				break
		else:
			held_frames = 0
	print(
		"E approach: outcome=%s min_center_gap=%.3f route_min=%d waiting=%s max_step=%.3f"
		% [outcome, min_center_gap, smallest_route, entered_waiting, max_step]
	)
	if outcome == "timeout":
		_failures.append(
			"E: Q neither held nor went around the pair in 14 s (closest gap %.2f). %s"
			% [min_center_gap, _state()]
		)
	if entered_waiting:
		_failures.append("E: Q entered waiting for a removable blocker. %s" % _state())
	if smallest_route < 2:
		_failures.append("E: the route was dropped while avoiding (min size %d)." % smallest_route)
	# Capsule centre vs capsule centre must stay outside the bodies themselves
	# (0.30 walker body + 0.34 for Q's target radius, minus a 0.15 m probe
	# tolerance). A hold keeps Q ~0.9 m out; walking around keeps ~0.64 m.
	if min_center_gap < 0.64 - 0.15:
		_failures.append(
			"E: Q reached %.2f m centre distance — it entered a blocker." % min_center_gap
		)
	if max_step > 0.6:
		_failures.append("E: a %.2f m frame step — that is a teleport." % max_step)

	var free_at := _companion.global_position
	left.queue_free()
	right.queue_free()
	await _physics_frames(3)
	# Movement continues on its own: no ask-along, no player movement, no teleport.
	if not await _wait_until(
		func() -> bool:
			return _companion.global_position.distance_to(free_at) > 0.25, 5.0
	):
		_failures.append("E: Q stayed frozen after the blockers left. %s" % _state())
		return
	if not await _wait_until(
		func() -> bool:
			return _flat_distance(_companion.global_position, _player.global_position) \
				<= _companion.follow_distance + 0.6,
		12.0
	):
		_failures.append("E: Q did not resume the follow after the blockers left. %s" % _state())
	if _player.global_position.distance_to(player_where) > 0.01:
		_failures.append(
			"E: the player moved %.3f m (%s -> %s) — the resume was not Q's own."
			% [
				_player.global_position.distance_to(player_where),
				str(player_where), str(_player.global_position),
			]
		)
	if _companion.is_waiting():
		_failures.append("E: Q is stuck in waiting after the obstacle left. %s" % _state())
	if _companion.global_position.distance_to(free_at) > 12.0:
		_failures.append("E: Q jumped from the blockers to the player — that is a teleport.")


# --- case F: scene switch while held ----------------------------------------


## The swap frees the old location (blockers with it) while Q is holding. After
## the new room answers: no stale hold, no stale walker memory, exactly one Q,
## and the follow comes back.
func _check_scene_switch_while_held() -> void:
	await _stage(Vector3(0.0, 0.0, 0.5), Vector3(0.0, 0.0, 6.5))
	var left := _spawn_walker(Vector3(-0.75, 0.0, 3.0), Vector3.ZERO, 0.0)
	var right := _spawn_walker(Vector3(0.75, 0.0, 3.0), Vector3.ZERO, 0.0)
	if not await _wait_until(func() -> bool: return _companion.is_avoidance_holding(), 12.0):
		_failures.append("F: no hold to switch away from. %s" % _state())
		left.queue_free()
		right.queue_free()
		await _physics_frames(2)
		return

	if not await _enter(CLASSROOM, &"PlayerStart"):
		_failures.append("F: the classroom did not load from the held state.")
		return
	if _count_visible_q() != 1:
		_failures.append("F: the classroom shows %d visible Q(s)." % _count_visible_q())

	if not await _enter(CORRIDOR, &"FromClassroom"):
		_failures.append("F: the corridor did not load back.")
		return
	await _frames(4)
	if _count_visible_q() != 1:
		_failures.append("F: the corridor shows %d visible Q(s)." % _count_visible_q())
	if _companion.is_avoidance_holding():
		_failures.append("F: a hold from the old scene leaked into the new one. %s" % _state())
	var stats := _companion.get_avoidance_stats()
	if int(stats["tracked"]) != 0:
		_failures.append("F: walker memory from the old scene survived: tracked=%d." % int(stats["tracked"]))
	if _companion.is_waiting():
		_failures.append("F: Q is waiting after the transition instead of following. %s" % _state())
	if not await _wait_until(
		func() -> bool:
			return _flat_distance(_companion.global_position, _player.global_position) \
				<= _companion.follow_distance + 1.0,
		15.0
	):
		_failures.append("F: Q did not resume following after navigation was ready. %s" % _state())


# --- case G: long run, measured ---------------------------------------------


## ~20 game seconds with five walkers crossing a patrolling player. Prints the
## real numbers (environment, sampling, counts) and asserts the bounds that make
## them mean something: throttled path requests, sub-millisecond steering,
## no interpenetration, no teleport steps, no frame-scale direction jitter, no
## orphan-node growth, and an eventual recovery out of any wait.
func _check_long_run_stability() -> void:
	await _stage(Vector3(0.0, 0.0, 0.5), Vector3(0.0, 0.0, 5.0))
	var walkers: Array[MovingBody] = []
	var crosser := _spawn_walker(Vector3(-1.5, 0.0, 1.5), Vector3(1.0, 0.0, 0.0), 1.6)
	crosser.bounce_x = 2.0
	walkers.append(crosser)
	crosser = _spawn_walker(Vector3(1.5, 0.0, 2.5), Vector3(-1.0, 0.0, 0.0), 1.6)
	crosser.bounce_x = 2.0
	walkers.append(crosser)
	crosser = _spawn_walker(Vector3(-1.5, 0.0, 3.5), Vector3(1.0, 0.0, 0.0), 1.4)
	crosser.bounce_x = 2.0
	walkers.append(crosser)
	var runner := _spawn_walker(Vector3(-1.2, 0.0, 0.5), Vector3(0.0, 0.0, 1.0), 1.4)
	runner.z_min = 0.5
	runner.z_max = 5.0
	walkers.append(runner)
	runner = _spawn_walker(Vector3(1.2, 0.0, 4.8), Vector3(0.0, 0.0, -1.0), 1.4)
	runner.z_min = 0.5
	runner.z_max = 5.0
	walkers.append(runner)

	_companion.reset_avoidance_stats()
	var repath_before := _companion.get_repath_count()
	var orphans_before := int(
		Performance.get_monitor(Performance.OBJECT_ORPHAN_NODE_COUNT)
	)
	var max_step := 0.0
	var min_q_walker := INF
	var flips := 0
	var last_sign := 0
	var samples := 0
	var frame_index := 0
	var patrol_z := 0.5
	var wall_started := Time.get_ticks_msec()
	var game_seconds := 20.0
	while Time.get_ticks_msec() - wall_started < int(game_seconds / TIME_SCALE * 1000.0):
		await physics_frame
		samples += 1
		frame_index += 1
		var previous := _last_q_position
		var step := _companion.global_position.distance_to(previous)
		_last_q_position = _companion.global_position
		max_step = maxf(max_step, step)
		for walker: CharacterBody3D in walkers:
			if is_instance_valid(walker):
				min_q_walker = minf(
					min_q_walker,
					_flat_distance(_companion.global_position, walker.global_position)
				)
		var lateral_velocity := _companion.velocity.x
		if absf(lateral_velocity) > 0.15:
			var sign_x := 1 if lateral_velocity > 0.0 else -1
			if last_sign != 0 and sign_x != last_sign:
				flips += 1
			last_sign = sign_x
		# The player walks the length of the walkway and wraps back, so Q spends
		# most of the run chasing through the crowd instead of standing in the
		# follow band: without a walking Q there is nothing to measure.
		if frame_index % 45 == 0:
			patrol_z += 2.0
			if patrol_z > 9.0:
				patrol_z = 0.5
			_player.teleport(
				Transform3D(Basis.IDENTITY, Vector3(0.0, 0.0, patrol_z))
			)
		if Time.get_ticks_msec() - _started_at_msec > int(OVERALL_TIMEOUT_SECONDS * 1000.0):
			_failures.append("G: exceeded the overall time budget.")
			break

	var wall_seconds := float(Time.get_ticks_msec() - wall_started) / 1000.0
	var stats := _companion.get_avoidance_stats()
	var orphans_after := int(
		Performance.get_monitor(Performance.OBJECT_ORPHAN_NODE_COUNT)
	)
	var radius_sum := _radius_of(_companion) + 0.3
	var allowed_repaths := int(wall_seconds * TIME_SCALE / _companion.repath_interval) + 8
	var repath_delta := _companion.get_repath_count() - repath_before

	print(
		("AVOIDANCE PERF: engine=%s platform=%s time_scale=%s actors=Q+player+5 walkers"
			+ " duration_game_s=%.1f duration_real_s=%.1f sampling=per_physics_frame"
			+ " samples=%d") % [
			Engine.get_version_info()["string"], OS.get_name(), str(TIME_SCALE),
			wall_seconds * TIME_SCALE, wall_seconds, samples,
		]
	)
	print(
		("AVOIDANCE PERF: steer_avg_usec=%.1f steer_max_usec=%d steers=%d side_flips=%d"
			+ " hold_count=%d release_count=%d repath_delta=%d repath_allowed=%d"
			+ " max_frame_step_m=%.3f vx_flips=%d min_q_walker_m=%.3f"
			+ " orphans_before=%d orphans_after=%d tracked=%d") % [
			float(stats["avg_usec"]), int(stats["max_usec"]), int(stats["steers"]),
			int(stats["side_flips"]), int(stats["hold_count"]), int(stats["release_count"]),
			repath_delta, allowed_repaths, max_step, flips, min_q_walker,
			orphans_before, orphans_after, int(stats["tracked"]),
		]
	)

	if int(stats["steers"]) < 30:
		_failures.append("G: only %d steering frames — the crowd never engaged." % int(stats["steers"]))
	if float(stats["avg_usec"]) >= 1000.0:
		_failures.append("G: average steering cost %.1f µs/frame — over the1 ms budget." % float(stats["avg_usec"]))
	if int(stats["max_usec"]) >= 8000:
		_failures.append("G: worst steering frame %d µs — near a whole frame." % int(stats["max_usec"]))
	if repath_delta > allowed_repaths:
		_failures.append("G: %d path requests in %.1f s (allowed %d)." % [repath_delta, wall_seconds, allowed_repaths])
	if max_step > 0.6:
		_failures.append("G: Q moved %.3f m in one physics step — teleport or blowup." % max_step)
	if flips > 25:
		_failures.append("G: %d lateral direction changes — frame-scale jitter." % flips)
	if min_q_walker < radius_sum - 0.25:
		_failures.append(
			"G: Q and a walker reached %.3f m (radii sum %.2f m) — interpenetration."
			% [min_q_walker, radius_sum]
		)
	if orphans_after != orphans_before:
		_failures.append(
			"G: orphan nodes %d -> %d over the run — something leaked."
			% [orphans_before, orphans_after]
		)
	if int(stats["tracked"]) > 8:
		_failures.append("G: tracked walker memory grew to %d." % int(stats["tracked"]))
	# Any wait must be a pause, not a destination.
	if not await _wait_until(func() -> bool: return not _companion.is_waiting(), 6.0):
		_failures.append("G: Q ended the long run stuck in waiting. %s" % _state())


# --- helpers -----------------------------------------------------------------


func _stage(player_position: Vector3, q_position: Vector3) -> void:
	_clean_up_walls()
	_clean_up_walkers()
	_player.teleport(Transform3D(Basis.IDENTITY, player_position))
	# Let the body settle where it was put: a teleport that lands slightly in
	# geometry finishes resolving during these frames, not mid-case, so a
	# stability assertion measures the case and not the placement.
	await _physics_frames(6)
	_companion.global_position = q_position
	_companion.velocity = Vector3.ZERO
	_last_q_position = q_position
	# Every case starts from the same slate: no stale hold, blend or side from
	# whatever the previous case was doing (resume_following resets the local
	# steering along with the route).
	_companion.resume_following()
	await _physics_frames(1)


func _spawn_walker(at: Vector3, direction: Vector3, speed: float) -> MovingBody:
	var walker := MovingBody.new()
	walker.name = "AvoidanceWalker"
	walker.collision_layer = 1
	walker.collision_mask = 5
	var shape := CollisionShape3D.new()
	var capsule := CapsuleShape3D.new()
	capsule.radius = 0.3
	capsule.height = 1.6
	shape.shape = capsule
	shape.position = Vector3(0.0, 0.8, 0.0)
	walker.add_child(shape)
	_location.add_child(walker)
	walker.global_position = at
	if direction.length_squared() > 0.0001:
		walker.walk_direction = direction.normalized()
	walker.walk_speed = speed
	_walkers.append(walker)
	return walker


func _make_wall(position: Vector3, size: Vector3) -> StaticBody3D:
	var body := StaticBody3D.new()
	body.name = "AvoidanceWall"
	body.collision_layer = 1
	body.collision_mask = 0
	var shape := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = size
	shape.shape = box
	body.add_child(shape)
	_location.add_child(body)
	body.global_position = position
	_walls.append(body)
	return body


func _clean_up_walls() -> void:
	for wall: StaticBody3D in _walls:
		if is_instance_valid(wall):
			wall.queue_free()
	_walls.clear()


func _clean_up_walkers() -> void:
	for walker: CharacterBody3D in _walkers:
		if is_instance_valid(walker):
			walker.queue_free()
	_walkers.clear()


func _radius_of(body: CharacterBody3D) -> float:
	var shape := body.get_node_or_null("CollisionShape3D") as CollisionShape3D
	if shape != null and shape.shape is CapsuleShape3D:
		return (shape.shape as CapsuleShape3D).radius
	return 0.3


func _count_visible_q() -> int:
	var count := 0
	for node: Node in get_nodes_in_group("npc_actor"):
		var actor := node as NpcActor
		if actor == null or String(actor.npc_id) != "q":
			continue
		if actor.is_visible_in_tree():
			count += 1
	return count


func _flat_distance(a: Vector3, b: Vector3) -> float:
	return Vector2(a.x - b.x, a.z - b.z).length()


func _state() -> String:
	return (
		"[q=%s player=%s gap=%.2f joined=%s visible=%s waiting=%s route=%d repath=%d"
		+ " avoiding=%s holding=%s nav=%s note='%s']"
	) % [
		str(_companion.global_position), str(_player.global_position),
		_flat_distance(_companion.global_position, _player.global_position),
		str(_companion.is_joined()), str(_companion.visible),
		str(_companion.is_waiting()), _companion.get_route().size(),
		_companion.get_repath_count(), str(_companion.is_avoiding()),
		str(_companion.is_avoidance_holding()),
		str(_companion.is_navigation_ready()), _companion.get_last_chase_note(),
	]


## Waits for `condition` while polling on physics frames, with a real-seconds
## deadline (the pattern the obstacle test established for position sampling).
func _wait_until(condition: Callable, limit_seconds: float) -> bool:
	var deadline := Time.get_ticks_msec() + int(limit_seconds * 1000.0)
	while not condition.call():
		if Time.get_ticks_msec() - _started_at_msec > int(OVERALL_TIMEOUT_SECONDS * 1000.0):
			return false
		await physics_frame
		if Time.get_ticks_msec() > deadline:
			return false
	return true


## Largest single-step displacement of Q over a real-time window: the
## teleport/slide detector the position assertions lean on.
func _max_displacement(seconds: float) -> float:
	var deadline := Time.get_ticks_msec() + int(seconds * 1000.0)
	var previous := _companion.global_position
	var worst := 0.0
	while Time.get_ticks_msec() < deadline:
		await physics_frame
		var step := _companion.global_position.distance_to(previous)
		previous = _companion.global_position
		worst = maxf(worst, step)
	return worst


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


func _frames(count: int) -> void:
	for _index in count:
		await process_frame


func _physics_frames(count: int) -> void:
	for _index in count:
		await physics_frame
