extends SceneTree
## Q does not fall through a stair landing, and walks down the steps with the player.
##
## The bug this test was written for: Q's body collided only with world geometry (layer 1),
## while the player also stands on the raised stair landings (layer 3). The navigation mesh
## walks Q onto the landing, the body had no floor there, and Q dropped through it and ended
## up at ground level inside the porch block. The player never showed it, because the player
## collides with both.
##
## The front yard is used because its porch is the case the bug was seen on: a landing one
## step up from the yard, a sloped ramp down to the yard on the east side, and the glass
## entrance behind.
##
## Cases:
##  1. contract: Q collides with the player's floors, and climbs the step the navigation
##     mesh promises (`agent_max_climb`);
##  2. Q joins the player on the landing and is placed on it, not beneath it;
##  3. the player walks down the steps to the yard: Q follows the whole way and its feet never
##     go below the landing footprint while it is over the porch;
##  4. at the end Q has caught up with the player on the yard floor, not inside the porch.

const Harness = preload("res://tests/test_harness.gd")

const FRONT_YARD := "res://scenes/locations/front_yard/front_yard.tscn"
const TIME_SCALE := 4.0

## The porch landing is a box from x -11.0 to -8.65 at height 0.6 (`front_yard.tscn`,
## `PorchLandingSurface`). Anything standing under it, with feet below the landing's top,
## has fallen through.
const PORCH_MIN_X := -10.9
const PORCH_MAX_X := -8.75
const PORCH_TOP := 0.6
const PORCH_UNDERSIDE_MARGIN := 0.1
const PORCH_MIN_Z := 12.5
const PORCH_MAX_Z := 19.1

## A point on the yard, past the foot of the steps, to walk the player to.
const YARD_TARGET := Vector3(-4.5, 0.0, 15.8)

var _failures: Array[String] = []
var _main: Node = null
var _host: LocationHost = null
var _player: PlayerController = null
var _sequence: OpeningSequence = null
var _companion: CompanionController = null
var _location: LocationRoot = null
## The lowest Q's feet went while it was over the porch footprint; INF until it is.
var _lowest_feet_over_porch := INF


func _initialize() -> void:
	Harness.arm_watchdog(self, 200.0, "companion_stairs_test.gd")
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
	await process_frame
	await process_frame

	_host = _main.get_node_or_null("LocationHost") as LocationHost
	_player = _main.get_node_or_null("Player") as PlayerController
	_sequence = _main.get_node_or_null("OpeningSequence") as OpeningSequence
	_companion = _main.get_node_or_null("Companion") as CompanionController
	if _host == null or _player == null or _sequence == null or _companion == null:
		Harness.finish(self, ["Main did not expose the nodes this test needs."], "")
		return
	_sequence.allow_player_control()
	Engine.time_scale = TIME_SCALE
	await _frames(4)

	# The front yard is entered on the porch landing, through the glass entrance's spawn.
	_location = await _enter(FRONT_YARD, &"FromCorridor")
	if _location == null:
		Harness.finish(self, ["The front yard did not load."], "")
		return
	_companion.join()
	await _physics_frames(30)
	if not _companion.is_with_player():
		Harness.finish(self, ["Q did not appear after joining in the front yard."], "")
		return

	_check_contract()
	await _check_follows_down_the_steps()
	Engine.time_scale = 1.0
	Harness.finish(
		self, _failures,
		"Q stands on the porch landing, walks down the steps with the player, and never sinks into them."
	)


# --- case 1: the contract -------------------------------------------------------


func _check_contract() -> void:
	if _companion.collision_mask != _player.collision_mask:
		_failures.append(
			"Q collides with mask %d but the player with %d: Q does not stand on the same floors (the stair landing is on layer 3)."
			% [_companion.collision_mask, _player.collision_mask]
		)
	var navigation := _location.get_node_or_null("Navigation") as LocationNavigation
	if navigation == null:
		_failures.append("The front yard has no navigation node.")
		return
	if not is_equal_approx(_companion.max_step_height, navigation.agent_max_climb):
		_failures.append(
			"Q climbs %.2f m but the navigation mesh promises %.2f m: a route Q cannot walk."
			% [_companion.max_step_height, navigation.agent_max_climb]
		)


# --- cases 2-4: the walk down the steps -------------------------------------


func _check_follows_down_the_steps() -> void:
	# Q is placed behind the player on the landing; it must not be under it.
	await _physics_frames(30)
	if _companion.global_position.y < PORCH_TOP - 0.2 and _over_porch(_companion.global_position):
		_failures.append(
			"Q was placed beneath the porch landing at %s." % str(_companion.global_position)
		)

	if not _player.request_path_to(YARD_TARGET):
		_failures.append("The player could not be asked to walk to the yard past the steps.")
		return

	var arrived := false
	var frames := 0
	while frames < 60 * 30:
		await physics_frame
		frames += 1
		_sample_over_porch()
		if not _player.is_path_active() and _flat_distance(_player.global_position, YARD_TARGET) < 1.0:
			arrived = true
			break
	if not arrived:
		_failures.append(
			"The player did not reach the yard past the steps: %s." % _state()
		)
	if _lowest_feet_over_porch < PORCH_TOP - PORCH_UNDERSIDE_MARGIN:
		_failures.append(
			"Q dropped through the porch: its feet reached y=%.2f while over the landing (the top is %.2f)."
			% [_lowest_feet_over_porch, PORCH_TOP]
		)

	# Q keeps up: it ends near the player, standing on the yard floor, not inside the porch.
	var caught_up := await _wait_until(
		func() -> bool: return _flat_distance(_companion.global_position, _player.global_position) <= 3.0,
		12.0
	)
	if not caught_up:
		_failures.append("Q did not catch up with the player on the yard: %s." % _state())
	if _over_porch(_companion.global_position):
		_failures.append("Q ended up inside the porch block: %s." % _state())
	if absf(_companion.global_position.y - _player.global_position.y) > 0.25:
		_failures.append(
			"Q is at a different height from the player after the walk: %s." % _state()
		)


## Records how low Q's feet went while Q was over the porch footprint, so a fall through the
## landing shows up as a number rather than a feeling.
func _sample_over_porch() -> void:
	if not _over_porch(_companion.global_position):
		return
	_lowest_feet_over_porch = minf(_lowest_feet_over_porch, _companion.global_position.y)


func _over_porch(point: Vector3) -> bool:
	return (
		point.x >= PORCH_MIN_X and point.x <= PORCH_MAX_X
		and point.z >= PORCH_MIN_Z and point.z <= PORCH_MAX_Z
	)


# --- helpers ----------------------------------------------------------------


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
	return _host.get_current()


func _state() -> String:
	return "Q at %s (route %d, waiting %s), player at %s" % [
		str(_companion.global_position),
		_companion.get_route().size(),
		str(_companion.is_waiting()),
		str(_player.global_position),
	]


func _flat_distance(a: Vector3, b: Vector3) -> float:
	return Vector2(a.x - b.x, a.z - b.z).length()


func _wait_until(condition: Callable, limit_seconds: float) -> bool:
	var deadline := Time.get_ticks_msec() + int(limit_seconds * 1000.0)
	while not condition.call():
		_sample_over_porch()
		await physics_frame
		if Time.get_ticks_msec() > deadline:
			return false
	return true


func _frames(count: int) -> void:
	for _index in count:
		await process_frame


func _physics_frames(count: int) -> void:
	for _index in count:
		_sample_over_porch()
		await physics_frame
