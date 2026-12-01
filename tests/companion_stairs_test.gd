extends SceneTree
## Q climbs and descends the real stairs with the player, and never sinks into them.
##
## The bugs this test was written for, seen in play: Q walks onto a stair landing and drops
## through it, or stands on a kerb and never gets up, or its route ends on the far side of a
## step it cannot climb. Each one shows up as a number here, not as a feeling:
##
## - Q's feet, sampled on every physics frame, never go below the floor (`SINK_LIMIT`);
## - Q's centre never stands inside a landing's footprint with its feet below the landing's
##   top (`PENETRATION_MARGIN`): that is the body inside the platform;
## - Q never drops more than `FALL_DROP` below the player while it is within `FALL_RANGE`
##   of them: that is Q falling off the edge of a step while the player stands on it;
## - each leg ends with the player at its target (path completion) and Q back on the floor,
##   at the player's height, within `CATCH_UP_DISTANCE` (no permanent stuck).
##
## Cases, in order, all through the real scenes, the real navigation mesh and both bodies'
## real physics:
##  1. the front yard: down the porch steps, a flat leg on the yard, and back up the porch;
##  2. the street: from the pavement up the continuous stair to the landing and back down;
##  3. the residence: from the stair foot up the stair to its landing and back down.
##
## What this deliberately does not prove:
##
## - the classroom follow, avoidance, wait, rejoin and leave states: they are covered by
##   `companion_route_test.gd` and `companion_avoidance_test.gd`, which run unchanged;
## - how it looks: a headless run cannot judge the animation, the visual seam or the
##   screen. The manual acceptance list in the pull request covers that.
##
## The waits go through `TestHarness.wait_until`, never a fixed frame count: this file is
## new, so the fixed-frame ratchet in `tools/check_flaky_waits.py` allows it no waits.

const Harness = preload("res://tests/test_harness.gd")

const FRONT_YARD := "res://scenes/locations/front_yard/front_yard.tscn"
const STREET := "res://scenes/locations/street/street.tscn"
const RESIDENTIAL := "res://scenes/locations/residential/residential.tscn"

const TIME_SCALE := 4.0
const LOAD_LIMIT_SECONDS := 30.0
const PLACE_LIMIT_SECONDS := 15.0
const LEG_LIMIT_SECONDS := 45.0
const CATCH_UP_LIMIT_SECONDS := 15.0

## How close (on the flat) the player has to be to a leg's target to count as arrived.
## The same figure `step_up_test.gd` uses for its own stair walk.
const ARRIVAL_TOLERANCE := 1.2
## Q has caught up when it is this close on the flat, on the floor, at the player's height.
const CATCH_UP_DISTANCE := 2.5
const HEIGHT_TOLERANCE := 0.3

## Q's feet (the capsule's origin, which is its bottom) may not go below the ground at y = 0.
## Q's body is 0.34 m across: where a floor edge leaves a gap of up to 0.5 m, the capsule
## settles about 0.1 m into it rather than falling through. That dip is the sink this check
## exists for, so the limit is tight enough to see it.
const SINK_LIMIT := -0.1
## Q's centre inside a landing's footprint with its feet this far below the top is sinking
## into the landing. Standing on the top puts the feet at the top, so this is never reached by
## a body that is simply walking on it.
const PENETRATION_MARGIN := 0.1
## Q this far below the player, and this close, while the player stands on something, is
## Q having fallen off a step rather than walking behind.
const FALL_DROP := 1.2
const FALL_RANGE := 1.5

## How far (on the flat) the mesh's nearest walkable point may be from a requested target.
const SNAP_TOLERANCE := 0.6

## The height a leg has to reach to count as having gone up, and the height at or below
## which it counts as having come down. The landings are 1.6 m and 1.8 m up; the foot of a
## stair is at most about 0.6 m, so 0.7 m separates "off the landing" from "still on it" without
## asking the foot to be exactly the ground.
const UP_TO := 1.35
const DOWN_TO := 0.7

## The assertions go through the shared checker, as new tests do: `fail()` records a message,
## `failures` is what the run reports.
var _checker := Harness.Checker.new()
var _notes: Array[String] = []
var _main: Node = null
var _host: LocationHost = null
var _player: PlayerController = null
var _companion: CompanionController = null
var _sequence: OpeningSequence = null
## The landing Q must not sink into in the current location: `footprint` (Rect2 on x/z)
## and `top` (the walking height). Empty where there is no landing to watch.
var _landing: Dictionary = {}
var _sampling := false
var _sink_frames := 0
var _penetration_frames := 0
var _fall_frames := 0
var _first_sink := ""
var _first_penetration := ""
var _first_fall := ""


func _initialize() -> void:
	Harness.arm_watchdog(self, 300.0, "companion_stairs_test.gd")
	call_deferred("_run")


func _run() -> void:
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
	_host = _main.get_node_or_null("LocationHost") as LocationHost
	_player = _main.get_node_or_null("Player") as PlayerController
	_sequence = _main.get_node_or_null("OpeningSequence") as OpeningSequence
	_companion = _main.get_node_or_null("Companion") as CompanionController
	if _host == null or _player == null or _sequence == null or _companion == null:
		Harness.finish(self, ["Main did not expose the nodes this test needs."], "")
		return
	_sequence.allow_player_control()
	Engine.time_scale = TIME_SCALE
	physics_frame.connect(_on_physics_frame)

	var entered: bool = await _enter(FRONT_YARD, &"FromCorridor", _porch())
	if not entered:
		_finish()
		return
	_companion.join()
	var placed: bool = await _wait_companion_placed("the front yard, after Q joined")
	if not placed:
		_finish()
		return

	# Case 1: the porch. Down the steps, a flat leg on the yard, and back up.
	await _leg("front yard: down the porch steps", Vector3(-4.5, 0.0, 15.8))
	await _leg("front yard: flat on the yard", Vector3(-2.0, 0.0, 15.8))
	await _leg("front yard: back up onto the porch", Vector3(-9.975, 0.6, 15.8))
	_expect_height("front yard: the porch", _player.global_position.y, 0.5, INF)

	# Case 2: the street stair, continuous, up from the pavement and back down.
	var on_street: bool = await _enter(STREET, &"FromCorridor", _street_landing())
	if on_street:
		await _leg("street: pavement to the stair foot", Vector3(10.5, 0.0, -29.8))
		await _leg("street: up the stair", Vector3(10.5, 1.6, -35.8))
		_expect_height("street: the landing", _player.global_position.y, UP_TO, INF)
		await _leg("street: back down the stair", Vector3(10.5, 0.0, -29.8))
		_expect_height("street: the foot of the stair", _player.global_position.y, -INF, DOWN_TO)

	# Case 3: the residence stair, from its foot up to the landing and back down.
	var in_residence: bool = await _enter(RESIDENTIAL, &"FromStreet", _residence_landing())
	if in_residence:
		var foot := _snap(Vector3(-9.9, 0.0, -7.0))
		await _leg("residence: to the stair foot", foot)
		await _leg("residence: up the stair", Vector3(-9.9, 1.8, -13.7))
		_expect_height("residence: the landing", _player.global_position.y, 1.6, INF)
		await _leg("residence: back down the stair", foot)
		_expect_height("residence: the foot of the stair", _player.global_position.y, -INF, DOWN_TO)

	_finish()


# --- the legs ----------------------------------------------------------------


## One stretch of the walk: the player is asked to walk to `target` (snapped to the mesh,
## and refused if the mesh has no walkable point near it), the walk must finish, and Q must
## catch up with the player on the floor afterwards.
func _leg(label: String, target: Vector3) -> void:
	var goal := _snap(target)
	if _flat_distance(goal, target) > SNAP_TOLERANCE:
		_checker.fail(
			"%s: the navigation mesh has no walkable point at %s (nearest %s)."
			% [label, str(target), str(goal)]
		)
		return
	if not _player.request_path_to(goal):
		_checker.fail("%s: the player could not be asked to walk to %s." % [label, str(goal)])
		return
	var arrived: bool = await Harness.wait_until(
		func() -> bool: return _arrived(goal), LEG_LIMIT_SECONDS
	)
	if not arrived:
		_checker.fail(
			"%s: the player did not reach %s (path active: %s, at %s)."
			% [label, str(goal), str(_player.is_path_active()), str(_player.global_position)]
		)
		return
	var caught: bool = await Harness.wait_until(_q_caught_up, CATCH_UP_LIMIT_SECONDS)
	_notes.append("%s: player at %s, Q at %s" % [label, str(_player.global_position), str(_companion.global_position)])
	if not caught:
		_checker.fail("%s: Q did not catch up with the player: %s." % [label, _state()])


func _expect_height(label: String, y: float, low: float, high: float) -> void:
	if y < low or y > high:
		_checker.fail("%s: the player is at height %.2f, outside %.2f..%.2f." % [label, y, low, high])


func _arrived(goal: Vector3) -> bool:
	return not _player.is_path_active() and _flat_distance(_player.global_position, goal) <= ARRIVAL_TOLERANCE


func _q_caught_up() -> bool:
	return (
		_companion.is_on_floor()
		and _flat_distance(_companion.global_position, _player.global_position) <= CATCH_UP_DISTANCE
		and absf(_companion.global_position.y - _player.global_position.y) <= HEIGHT_TOLERANCE
	)


# --- sampling, one per physics frame ------------------------------------------


## Runs on every physics tick, so a frame in which Q dips through a landing is counted even
## if the walk has already moved on by the time anything waits on it.
func _on_physics_frame() -> void:
	if not _sampling or _companion == null or _player == null or not _companion.is_with_player():
		return
	# A body that is not in the tree has no global position to read; reading one is an error.
	if not _companion.is_inside_tree() or not _player.is_inside_tree():
		return
	var feet := _companion.global_position
	if feet.y < SINK_LIMIT:
		_sink_frames += 1
		if _first_sink.is_empty():
			_first_sink = "Q's feet at y=%.2f at %s" % [feet.y, str(feet)]
	if _landing.has("footprint"):
		var footprint: Rect2 = _landing["footprint"]
		var top := float(_landing["top"])
		if footprint.has_point(Vector2(feet.x, feet.z)) and feet.y < top - PENETRATION_MARGIN:
			_penetration_frames += 1
			if _first_penetration.is_empty():
				_first_penetration = (
					"Q's feet at y=%.2f inside the %s footprint (top %.2f), at %s"
					% [feet.y, str(_landing.get("label", "landing")), top, str(feet)]
				)
	var drop := _player.global_position.y - feet.y
	if (
		_player.is_on_floor()
		and drop > FALL_DROP
		and _flat_distance(feet, _player.global_position) <= FALL_RANGE
	):
		_fall_frames += 1
		if _first_fall.is_empty():
			_first_fall = "Q at %s, %.2f m below the player at %s" % [str(feet), drop, str(_player.global_position)]


# --- setup ----------------------------------------------------------------


func _enter(scene: String, spawn: StringName, landing: Dictionary) -> bool:
	_sampling = false
	if not _host.load_location(scene, spawn, _player):
		_checker.fail("%s did not load from %s." % [scene.get_file(), str(spawn)])
		return false
	_sequence.allow_player_control()
	var ready: bool = await Harness.wait_until(_location_ready, LOAD_LIMIT_SECONDS)
	if not ready:
		_checker.fail("%s did not become routable from %s." % [scene.get_file(), str(spawn)])
		return false
	_landing = landing
	if _companion.is_joined():
		if not await _wait_companion_placed("%s, after the walk in" % scene.get_file()):
			return false
	_sampling = true
	return true


func _location_ready() -> bool:
	var current := _host.get_current()
	if current == null:
		return false
	var nav := current.get_node_or_null("Navigation") as LocationNavigation
	if nav == null or not nav.is_baked() or not nav.is_routable() or not nav.is_synchronized():
		return false
	return _player.is_control_enabled()


## Q is placed behind the player on arrival, and on the floor a few frames later. Both have to
## hold before a leg starts, or a leg would be judged against a Q that has not landed yet.
func _wait_companion_placed(label: String) -> bool:
	var placed: bool = await Harness.wait_until(
		func() -> bool: return _companion.is_with_player() and _companion.is_on_floor(),
		PLACE_LIMIT_SECONDS
	)
	if not placed:
		_checker.fail("Q was not placed on the floor, %s: %s." % [label, _state()])
	return placed


func _snap(point: Vector3) -> Vector3:
	var map := _player.navigation_agent.get_navigation_map()
	return NavigationServer3D.map_get_closest_point(map, point)


func _porch() -> Dictionary:
	return {"label": "porch landing", "footprint": Rect2(-11.0, 12.5, 2.05, 6.6), "top": 0.6}


func _street_landing() -> Dictionary:
	return {"label": "street stair landing", "footprint": Rect2(8.5, -37.0, 4.0, 2.1), "top": 1.6}


func _residence_landing() -> Dictionary:
	return {"label": "residence stair landing", "footprint": Rect2(-11.0, -14.75, 2.2, 2.1), "top": 1.8}


# --- reporting ----------------------------------------------------------------


func _state() -> String:
	return "Q at %s (velocity %s, route %d, waiting %s, on floor %s, avoiding %s, last note '%s'), player at %s" % [
		str(_companion.global_position),
		str(_companion.velocity),
		_companion.get_route().size(),
		str(_companion.is_waiting()),
		str(_companion.is_on_floor()),
		str(_companion.is_avoiding()),
		_companion.get_last_chase_note(),
		str(_player.global_position),
	]


func _flat_distance(a: Vector3, b: Vector3) -> float:
	return Vector2(a.x - b.x, a.z - b.z).length()


func _finish() -> void:
	_sampling = false
	Engine.time_scale = 1.0
	if _sink_frames > 0:
		_checker.fail("Q sank below the floor on %d physics frame(s); first: %s." % [_sink_frames, _first_sink])
	if _penetration_frames > 0:
		_checker.fail(
			"Q was inside a landing below its top on %d physics frame(s); first: %s."
			% [_penetration_frames, _first_penetration]
		)
	if _fall_frames > 0:
		_checker.fail(
			"Q fell away from the player on %d physics frame(s); first: %s." % [_fall_frames, _first_fall]
		)
	for line in _notes:
		print("companion_stairs_test: ", line)
	Harness.finish(
		self, _checker.failures,
		"Q follows the player up and down the porch, the street stair and the residence stair, "
		+ "on the floor, never sinks into a landing, and catches up at each stop."
	)
