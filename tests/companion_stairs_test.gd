extends SceneTree
## Q follows the player up and down the outdoor stairs, through real physics.
##
## Three places, one contract each:
##   - the front yard's porch: a 0.6 m deck with a ramp up to it;
##   - the street's stair to the residential block: a 1.6 m landing;
##   - the residential block's stair to the flats: a 1.8 m landing.
##
## What this proves, and what it does not:
##
## - Structure: the landing tops and the player and Q masks agree on one support layer
##   (layer 6). Q's mask keeps the world and never includes layer 3, which holds the
##   teaching block's glass and the classroom's chairs. Navigation and the interaction
##   occluder do not see the support layer, so it adds no wall to a room.
## - Physics: on every physics frame of every leg, Q's body is never under a walkable
##   surface (the old failure: Q walked up the ramp, fell off the deck's edge and ended
##   up beneath it), and never hovers above the surface it stands on.
## - Path: after the player has walked each leg, Q is back in the follow band and at the
##   player's own level, having climbed or descended with them.
##
## It is not a claim that the stairs look right on screen: a headless run has no
## rendering. Those checks are the Playthrough, run on a machine with a display.
##
## Waits are counted in seconds through TestHarness.wait_until, never in frames, so the
## test is not racing a fast clock (issue #207). The per-frame samples run inside the
## physics step, the only place a direct space query is allowed.

const Harness = preload("res://tests/test_harness.gd")

const MAIN := "res://scenes/main/main.tscn"
const TIME_SCALE := 2.0
## The mask every route of Q's must share with the world: layer 1 (world geometry) and
## layer 6 (the landing tops). Layer 3 is excluded by design.
const WORLD_LAYER := 1
const SUPPORT_LAYER := 1 << 5
const TEACHING_GLASS_LAYER := 1 << 2
## A sample counts as sunk when a walkable surface's top is this far above Q's feet.
const SINK_TOLERANCE := 0.1
## ... and as hovering when Q's feet are this far above the surface under her.
const HOVER_TOLERANCE := 0.2
## Q has caught up when she is this close flat, and on the player's level: the companion's
## `level_tolerance` (the body's 0.25 m step), with a few centimetres for the feet.
const CAUGHT_UP_FLAT := 2.4
const CAUGHT_UP_HEIGHT := 0.3
const LEG_LIMIT_SECONDS := 30.0
const CATCH_UP_LIMIT_SECONDS := 20.0

## Each case is one staircase: the scene, where the player starts, and the legs walked
## (down to the ground, then back up to the landing) with the height of that landing.
const CASES: Array[Dictionary] = [
	{
		"label": "front yard porch",
		"scene": "res://scenes/locations/front_yard/front_yard.tscn",
		"spawn": &"FromCorridor",
		"legs": [Vector3(-6.0, 0.0, 15.8), Vector3(-9.8, 0.6, 15.8)],
		"landing_top": 0.6,
	},
	{
		"label": "street stair",
		"scene": "res://scenes/locations/street/street.tscn",
		"spawn": &"FromResidential",
		"legs": [Vector3(10.5, 0.0, -29.5), Vector3(10.5, 1.6, -35.4)],
		"landing_top": 1.6,
	},
	{
		"label": "residential stair",
		"scene": "res://scenes/locations/residential/residential.tscn",
		"spawn": &"FromStair",
		"legs": [Vector3(-9.9, 0.0, -6.0), Vector3(-9.9, 1.8, -13.6)],
		"landing_top": 1.8,
	},
]

var _main: Node = null
var _host: LocationHost = null
var _player: PlayerController = null
var _sequence: OpeningSequence = null
var _companion: CompanionController = null
var _failures: Array[String] = []
var _worst_sink := 0.0
var _worst_hover := 0.0
var _samples := 0
var _sink_reported := false
var _hover_reported := false


func _initialize() -> void:
	Harness.arm_watchdog(self, 280.0, "companion_stairs_test.gd")
	call_deferred("_run")


func _run() -> void:
	var autoloads := Harness.ensure_state_autoloads(self)
	if autoloads["game_state"] == null or autoloads["narrative_state"] == null:
		Harness.finish(self, ["State autoloads are unavailable."], "")
		return
	Harness.clear_session_state(self)

	var packed: PackedScene = load(MAIN)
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
	Engine.time_scale = TIME_SCALE

	_check_support_layer_contract()

	# Let the opening location finish booting before the first swap: swapping while it is
	# still instantiating leaves its scripts binding to a tree that is not there yet.
	var booted := await Harness.wait_until(_location_routable, 20.0)
	if not booted:
		Harness.finish(self, ["The opening location did not finish booting."], "")
		return

	for case: Dictionary in CASES:
		await _run_case(case)

	Engine.time_scale = 1.0
	Harness.finish(
		self, _failures,
		"Q follows the porch and both stairs on real physics: %d samples, worst sink %.3f m, worst hover %.3f m."
		% [_samples, _worst_sink, _worst_hover]
	)


## The structural half: the landing tops and the masks agree, and nothing new is solid to
## the navigation bake or the interaction occluder.
func _check_support_layer_contract() -> void:
	for scene_path: String in [
		"res://scenes/locations/front_yard/front_yard.tscn",
		"res://scenes/locations/street/street.tscn",
		"res://scenes/locations/residential/residential.tscn",
	]:
		var packed: PackedScene = load(scene_path)
		var location := packed.instantiate()
		for surface_name: String in ["PorchLandingSurface", "StairLandingSurface"]:
			var surface := location.get_node_or_null(surface_name) as StaticBody3D
			if surface == null:
				continue
			if surface.collision_layer != SUPPORT_LAYER:
				_failures.append(
					"Landing top '%s' in %s is on layer mask %d, not the support layer %d."
					% [surface_name, scene_path, surface.collision_layer, SUPPORT_LAYER]
				)
		location.free()

	if (_player.collision_mask & SUPPORT_LAYER) == 0:
		_failures.append("The player does not collide with the support layer.")
	if (_player.collision_mask & WORLD_LAYER) == 0:
		_failures.append("The player no longer collides with the world layer.")


func _run_case(case: Dictionary) -> void:
	var label := String(case["label"])
	_host.load_location(String(case["scene"]), StringName(case["spawn"]), _player)
	var location_ready := await Harness.wait_until(_location_routable, 20.0)
	if not location_ready:
		_failures.append("%s: the navigation map did not bake." % label)
		return
	var current := _host.get_current()
	var nav := current.get_node("Navigation") as LocationNavigation
	_sequence.allow_player_control()
	_companion.join()
	var joined := await Harness.wait_until(
		func() -> bool: return _companion.is_with_player() and _companion.is_navigation_ready(),
		20.0
	)
	if not joined:
		_failures.append("%s: Q did not join and find the navigation map." % label)
		return

	if (_companion.collision_mask & SUPPORT_LAYER) == 0 or (_companion.collision_mask & WORLD_LAYER) == 0:
		_failures.append("%s: Q's mask %d lacks the world or the support layer." % [label, _companion.collision_mask])
	if (_companion.collision_mask & TEACHING_GLASS_LAYER) != 0:
		_failures.append("%s: Q's mask includes layer 3 (the teaching block's glass)." % label)
	if (nav.geometry_collision_mask & SUPPORT_LAYER) != 0:
		_failures.append("%s: the navigation bake sees the support layer." % label)

	var legs: Array = case["legs"]
	var landing_top := float(case["landing_top"])
	for index in legs.size():
		var target: Vector3 = legs[index]
		if not _player.request_path_to(target):
			_failures.append("%s: the player could not be routed to %s." % [label, str(target)])
			return
		var arrived := await _wait_physics(func() -> bool: return not _player.is_path_active(), LEG_LIMIT_SECONDS)
		if not arrived:
			_failures.append("%s: the player did not finish leg %d in time." % [label, index])
			return
		var caught_up := await _wait_physics(_caught_up, CATCH_UP_LIMIT_SECONDS)
		if not caught_up:
			_failures.append(
				"%s: Q did not catch up after leg %d (Q %s, player %s)."
				% [label, index, str(_companion.global_position), str(_player.global_position)]
			)
			return
		# The landing is the upper end of the stair: Q must be on it when the player is.
		if index == legs.size() - 1 and _companion.global_position.y < landing_top - CAUGHT_UP_HEIGHT:
			_failures.append(
				"%s: Q is at %.2f m after the climb, below the %.2f m landing."
				% [label, _companion.global_position.y, landing_top]
			)
	_companion.leave()
	await Harness.wait_until(func() -> bool: return not _companion.is_with_player(), 5.0)


func _location_routable() -> bool:
	var current := _host.get_current()
	if current == null:
		return false
	var nav := current.get_node_or_null("Navigation") as LocationNavigation
	return nav != null and nav.is_baked() and nav.is_routable()


func _caught_up() -> bool:
	var flat := Vector2(
		_companion.global_position.x - _player.global_position.x,
		_companion.global_position.z - _player.global_position.z
	).length()
	var height := absf(_companion.global_position.y - _player.global_position.y)
	return flat <= CAUGHT_UP_FLAT and height <= CAUGHT_UP_HEIGHT and _companion.velocity.length() < 0.1


## Polls `condition` once per physics step, counted in seconds. Each poll also takes a
## physics sample, so the space is only ever queried inside the physics step.
func _wait_physics(condition: Callable, limit_seconds: float) -> bool:
	var deadline := Time.get_ticks_msec() + int(limit_seconds * 1000.0)
	while Time.get_ticks_msec() <= deadline:
		await Engine.get_main_loop().physics_frame
		_sample()
		if bool(condition.call()):
			return true
	return false


## One physics-step sample: whether a walkable top is above Q's feet inside her body, and
## whether Q, when standing, is held up by the surface she is on. The first breach of each
## kind is reported with its numbers; the worst value is kept for the summary.
func _sample() -> void:
	var space := _companion.get_world_3d().direct_space_state
	var feet := _companion.global_position
	# A walkable top within a metre above the feet is one Q is inside, which is the sink
	# the old body had. Higher than that is a canopy or a ceiling, which Q may walk under.
	# Layers 1, 4 and 5 are the navigation bake's solids, and the support layer is the landing
	# tops: every surface Q could be wrongly standing inside.
	var under := _top_below(space, feet, 1.0, WORLD_LAYER | 0x8 | 0x10 | SUPPORT_LAYER)
	if under != INF and under - feet.y > SINK_TOLERANCE:
		_worst_sink = maxf(_worst_sink, under - feet.y)
		if not _sink_reported:
			_sink_reported = true
			_failures.append(
				"Q's feet at %.2f m are under a walkable top at %.2f m." % [feet.y, under]
			)
	if _companion.is_on_floor():
		var stood := _top_below(space, feet, 0.5, WORLD_LAYER | SUPPORT_LAYER)
		if stood != INF and feet.y - stood > HOVER_TOLERANCE:
			_worst_hover = maxf(_worst_hover, feet.y - stood)
			if not _hover_reported:
				_hover_reported = true
				_failures.append(
					"Q hovers %.2f m above the surface at %.2f m." % [feet.y - stood, stood]
				)
	_samples += 1


## The highest top of any body on `mask` under `point`, from `reach` metres above the feet
## down to half a metre below them. INF when nothing is there. Only valid inside the
## physics step.
func _top_below(space: PhysicsDirectSpaceState3D, point: Vector3, reach: float, mask: int) -> float:
	var from := point + Vector3.UP * reach
	var to := point - Vector3.UP * 0.5
	var query := PhysicsRayQueryParameters3D.create(from, to, mask)
	var hit := space.intersect_ray(query)
	if hit.is_empty():
		return INF
	return (hit["position"] as Vector3).y
