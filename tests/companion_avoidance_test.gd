extends SceneTree
## Local avoidance: Q walks around the bodies on its route, waits for the ones it cannot
## pass, and is still following when they leave.
##
##     godot --headless --resolution 1600x900 --path . --script res://tests/companion_avoidance_test.gd
##
## The fixture is the product's own code and the real engine, on a floor this test bakes:
##
## - the real player (`scenes/actors/player/player.tscn`), a 0.35 m capsule on layer 1
##   with mask 5, moved the way the game moves it - write `velocity`, call
##   `move_and_slide()`;
## - the real companion (`scenes/actors/npc/companion.tscn`), joined and following, with
##   the same controller, capsule and animator the game runs;
## - the real q character model inside the companion's `Actor` (`visual_scene`), so the
##   animator is the real one and "stops into idle" is measured on it;
## - walkers on layer 4 - the companion's own body layer, which is how this project makes
##   an actor solid without changing what the map bakes (the authored classroom actor is
##   found through that layer too). A walker moves its transform at a steady speed the way
##   an authored NPC does: a body moved by hand, not a physics mover.
##
## Stages:
##
## Why a baked floor instead of one of the shipped rooms: the cases need a clear, known
## approach lane, and the classroom and corridor are full of furniture and doors whose
## exact positions would make "did Q give way, or did it just walk round a desk?" a guess.
## Stage F puts the shipped corridor back in the middle of the run, so the real rooms'
## navigation is exercised as well.
##
## A. **Following.** Q closes the gap along its own route, stops when the player stops, and
##    is not asking the map for a route while it stands there.
## B. **Head-on.** A walker comes straight at Q. Q must make room before the walker is on
##    top of it, must never stand inside it, and must be walking again once it has passed.
## C. **Crossing.** The walker's course crosses Q's at a right angle. Both make progress;
##    Q's distance to the player does not swing back and forth.
## D. **Blocked passage.** The walker parks on Q's route. Q may wait but must not push
##    through: measured as capsule overlap, not as "it looked fine".
## E. **The way clearing.** The walker walks off. Q resumes by itself - no re-invite, no
##    teleport - and reaches the player.
## F. **The room changing.** A real location swap while Q is following: Q is on the new
##    room's floor, has a fresh route and no memory of the side it took in the old one, and
##    follows again.
## G. **A crowd.** Six walkers on the same floor at once: Q reaches the player, the numbers
##    are reported, and nothing leaks.
## H. **Off.** `avoid_other_bodies = false` is the old behaviour.
##
## What a headless run cannot say is whether a sidestep reads as graceful; those numbers
## are the contract, and the pull request's manual checklist is where the look is judged.

const Harness = preload("res://tests/test_harness.gd")
const MAIN_SCENE := "res://scenes/main/main.tscn"

const TIME_SCALE := 3.0
## Every assertion in this file goes through the shared checker (tests/README.md: new
## tests do not bring their own `_expect`).
var checks := Harness.Checker.new()
var stage := ""
const FLOOR_SIZE := 40.0
const PLAYER_RADIUS := 0.35
const WALKER_RADIUS := 0.3
## Two people this close are standing inside one another. The capsules are on separate
## layers (1 and 4), so the engine will not push them apart for Q: this is the measure.
const OVERLAP_LIMIT := 0.05

var _main: Node = null
var _companion: CompanionController = null
var _player: PlayerController = null
var _host: LocationHost = null
var _game_state: Node = null
var _narrative: Node = null
## The floor the fixture walks on, and the navigation map it was baked onto.
var _floor_origin := Vector3.ZERO
var _map: RID = RID()
## RIDs this test created and must free, so the leak check at the end is the game's.
var _fixture_rids: Array[RID] = []


func _initialize() -> void:
	Harness.arm_watchdog(self, 420.0, "companion_avoidance_test.gd")
	call_deferred("_run")


func _run() -> void:
	var autoloads := Harness.ensure_state_autoloads(self)
	_game_state = autoloads["game_state"]
	_narrative = autoloads["narrative_state"]
	if _game_state == null or _narrative == null:
		Harness.finish(self, ["State autoloads are unavailable."], "")
		return
	Harness.clear_session_state(self)
	root.size = Vector2i(1600, 900)
	await process_frame

	var packed: PackedScene = load(MAIN_SCENE)
	if packed == null:
		Harness.finish(self, ["main.tscn could not be loaded."], "")
		return
	_main = packed.instantiate()
	var sequence := _main.get_node_or_null("OpeningSequence")
	if sequence != null:
		sequence.set("autostart", false)
	root.add_child(_main)
	await process_frame
	await process_frame
	_companion = _main.get_node_or_null("Companion") as CompanionController
	_player = _main.get_node_or_null("Player") as PlayerController
	_host = _main.get_node_or_null("LocationHost") as LocationHost
	if _companion == null or _player == null or _host == null:
		Harness.finish(self, ["Main did not expose the player, the host or the companion."], "")
		return
	var director := _main.get_node_or_null("OpeningSequence")
	if director != null:
		director.call("allow_player_control")

	_build_floor()
	await _join_on_floor()
	Engine.time_scale = TIME_SCALE

	var done: Array[String] = []
	await _check_following()
	done.append("A")
	await _check_head_on()
	done.append("B")
	await _check_crossing()
	done.append("C")
	await _check_blocked_passage()
	done.append("D")
	await _check_way_clearing()
	done.append("E")
	await _check_location_swap()
	done.append("F")
	await _check_crowd()
	done.append("G")
	await _check_avoidance_off()
	done.append("H")
	await _check_no_leaks()

	for rid: RID in _fixture_rids:
		NavigationServer3D.free_rid(rid)
	_fixture_rids.clear()
	Engine.time_scale = 1.0
	Harness.finish(
		self, checks.failures,
		("Q followed, gave way to walkers it could pass, waited for one parked on its route, "
		+ "resumed once the way cleared and followed again after a room change (%s).")
		% ", ".join(done)
	)


# --- The fixture ------------------------------------------------------------


## A floor and its baked navigation at this test's own origin: real geometry, a real bake
## through the server, and a region that answers `map_get_path` before anything walks.
func _build_floor() -> void:
	_floor_origin = Vector3(120.0, 0.0, 120.0)
	var body := StaticBody3D.new()
	body.name = "AvoidanceFloor"
	body.collision_layer = 1
	body.collision_mask = 0
	body.global_position = _floor_origin + Vector3(0.0, -0.1, 0.0)
	var shape := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = Vector3(FLOOR_SIZE, 0.2, FLOOR_SIZE)
	shape.shape = box
	body.add_child(shape)
	root.add_child(body)

	# The source geometry is given *in world space*: `bake_from_source_geometry_data` does
	# not apply the region's transform, so a floor built at the origin and then moved would
	# bake a mesh at the origin and put it somewhere else. `set_vertices` takes flat
	# floats, and the two faces are the rect's four corners twice.
	var source := NavigationMeshSourceGeometryData3D.new()
	var half := FLOOR_SIZE * 0.5
	source.set_vertices(PackedFloat32Array([
		_floor_origin.x - half, 0.0, _floor_origin.z - half, _floor_origin.x + half, 0.0, _floor_origin.z - half,
		_floor_origin.x + half, 0.0, _floor_origin.z + half, _floor_origin.x - half, 0.0, _floor_origin.z + half,
	]))
	source.add_face(PackedInt32Array([0, 1, 2]))
	source.add_face(PackedInt32Array([0, 2, 3]))
	var mesh := NavigationMesh.new()
	mesh.cell_size = 0.25
	mesh.cell_height = 0.25
	mesh.agent_radius = 0.4
	NavigationServer3D.bake_from_source_geometry_data(mesh, source)

	_map = NavigationServer3D.map_create()
	_fixture_rids.append(_map)
	NavigationServer3D.map_set_up(_map, Vector3.UP)
	NavigationServer3D.map_set_active(_map, true)
	var region := NavigationServer3D.region_create()
	_fixture_rids.append(region)
	NavigationServer3D.region_set_map(region, _map)
	NavigationServer3D.region_set_navigation_mesh(region, mesh)
	NavigationServer3D.region_set_transform(region, Transform3D.IDENTITY)
	NavigationServer3D.map_force_update(_map)


## The fixture floor becomes the world the game's own bodies navigate on, and Q joins and
## is told the floor will answer - the same question its controller asks in the game.
func _join_on_floor() -> void:
	# A bare floor with the player standing on it is still a floor: the player has no navmesh
	# of their own, so the bodies and the map are put where they belong, below or above the
	# surface, rather than the floor being raised to meet the player's feet.
	_companion.get_world_3d().navigation_map = _map
	_companion.global_position = _floor_origin + Vector3(0.0, 0.05, 8.0)
	_player.global_position = _floor_origin + Vector3(0.0, 0.05, 0.0)
	_player.velocity = Vector3.ZERO
	_game_state.call("set_flag", StoryFlags.Q_COMPANION, true)
	_companion.call("join")
	await physics_frame
	_companion.set("_navigation_ready", true)
	await physics_frame


## A body a walker can be: the person layer, the companion's own capsule size, and an
## actor for its name, so it is a person to the avoidance and nothing to the map.
func _spawn_walker(label: String, at: Vector3) -> CharacterBody3D:
	var walker := CharacterBody3D.new()
	walker.name = label
	walker.collision_layer = CompanionAvoidance.PERSON_LAYER
	walker.collision_mask = 1
	var shape := CollisionShape3D.new()
	var capsule := CapsuleShape3D.new()
	capsule.radius = WALKER_RADIUS
	capsule.height = 1.8
	shape.shape = capsule
	shape.position = Vector3(0.0, 0.9, 0.0)
	walker.add_child(shape)
	var actor := NpcActor.new()
	actor.name = "Actor"
	actor.npc_id = StringName(label.to_lower())
	walker.add_child(actor)
	walker.global_position = at + Vector3(0.0, 0.05, 0.0)
	root.add_child(walker)
	return walker


## Moves a walker at `speed` towards `target` for one physics frame, and returns the
## remaining distance. No `move_and_slide`: the walker is scenery that happens to move,
## like an authored actor on a tween.
func _step_walker(walker: CharacterBody3D, target: Vector3, speed: float) -> float:
	var to := target - walker.global_position
	to.y = 0.0
	var step := speed / float(Engine.physics_ticks_per_second)
	if to.length() <= step:
		walker.global_position = target
		walker.velocity = Vector3.ZERO
		return 0.0
	walker.global_position += to.normalized() * step
	walker.velocity = to.normalized() * speed
	return to.length()


## Walks a walker along a course, one point after another, for at most `seconds`.
func _walk_course(walker: CharacterBody3D, points: PackedVector3Array, speed: float, seconds: float) -> void:
	var budget := seconds
	var index := 0
	while budget > 0.0 and index < points.size() and is_instance_valid(walker):
		if _step_walker(walker, points[index], speed) <= 0.01:
			index += 1
		budget -= 1.0 / float(Engine.physics_ticks_per_second)
		await physics_frame
	if is_instance_valid(walker):
		walker.velocity = Vector3.ZERO


# --- A. Following -----------------------------------------------------------


func _check_following() -> void:
	stage = "A. following"
	await _place_pair(8.0)
	var start := _companion.global_position
	var repaths_before := _companion.get_repath_count()
	var reached := await _until(func() -> bool:
		return _gap_to_player() <= _companion.stop_distance + 0.15, 12.0)
	_check(reached, "Q did not close the gap to the player (%.2f m)." % _gap_to_player())
	_check(_flat(_companion.global_position - start) > 0.5, "Q did not walk at all.")
	_check(_companion.get_avoidance_obstacle_count() == 0,
		"the avoidance found %d obstacles on an empty floor." % _companion.get_avoidance_obstacle_count())
	_check(_companion.get_route().size() >= 2, "Q has no route to walk.")
	# The route is the map's, not a straight line: it starts at Q and ends at the player.
	var route := _companion.get_route()
	_check(_flat(route[route.size() - 1] - _player.global_position) <= _companion.arrival_radius + 0.3,
		"the route Q walks does not end at the player.")

	# The player stops. Q stops with it, and stops asking the map for routes.
	var rests_at := _companion.global_position
	await _settle(1.5)
	var repaths_standing := _companion.get_repath_count() - repaths_before
	var drift := _flat(_companion.global_position - rests_at)
	_check(drift <= 0.08, "Q drifted %.2f m while the player stood still." % drift)
	_check(repaths_standing <= 6, "Q asked for %d routes while everyone stood still." % repaths_standing)
	var animator := _companion.get_character_animator()
	if animator != null:
		_check(animator.get_locomotion_state() == CharacterVisualAnimation.STATE_IDLE,
			"Q is '%s' while standing beside the player." % animator.get_locomotion_state())
	else:
		print("A: the companion has no animator in this build; idle not measured.")


# --- B. Head-on -------------------------------------------------------------


func _check_head_on() -> void:
	stage = "B. head-on"
	await _place_pair(6.0)
	# From 10 m in front of Q, straight at the player's line: a meeting, not a chase.
	var walker := _spawn_walker("WalkerHeadOn", _floor_origin + Vector3(0.0, 0.0, 10.0))
	var steered_before := _companion.get_avoidance_frames()
	var bends_before := _companion.get_avoidance_bend_frames()
	var worst_overlap := 0.0
	var closest := 999.0
	var seconds := 0.0
	while seconds < 9.0 and is_instance_valid(walker):
		_step_walker(walker, _floor_origin + Vector3(0.0, 0.0, -2.0), 1.3)
		var gap := _flat(walker.global_position - _companion.global_position)
		closest = minf(closest, gap)
		worst_overlap = maxf(worst_overlap, PLAYER_RADIUS + WALKER_RADIUS - gap)
		if walker.global_position.z <= _floor_origin.z - 1.5:
			break
		seconds += 1.0 / float(Engine.physics_ticks_per_second)
		await physics_frame
	if is_instance_valid(walker):
		walker.queue_free()
	await physics_frame
	_check(worst_overlap <= OVERLAP_LIMIT,
		"Q and the walker stood %.2f m inside each other (closest %.2f m)." % [worst_overlap, closest])
	_check(_companion.get_avoidance_frames() > steered_before,
		"the avoidance never looked while the walker crossed Q's way.")
	_check(_companion.get_avoidance_bend_frames() > bends_before,
		"Q never gave way: no frame bent the step aside for the walker.")
	var resumed := await _until(func() -> bool: return _gap_to_player() <= _companion.stop_distance + 0.25, 12.0)
	_check(resumed, "Q did not continue to the player after the walker passed (%.2f m)." % _gap_to_player())
	_check(not _companion.is_waiting(), "Q gave up and waits after one walker.")
	print("B: %s" % _companion.get_avoidance_report())


# --- C. Crossing ------------------------------------------------------------


func _check_crossing() -> void:
	stage = "C. crossing"
	await _place_pair(6.0)
	var walker := _spawn_walker("WalkerCrossing", _floor_origin + Vector3(-6.0, 0.0, 3.0))
	var gaps: Array[float] = []
	var seconds := 0.0
	while seconds < 8.0 and is_instance_valid(walker):
		_step_walker(walker, _floor_origin + Vector3(6.0, 0.0, 3.0), 1.4)
		gaps.append(_gap_to_player())
		seconds += 1.0 / float(Engine.physics_ticks_per_second)
		await physics_frame
	if is_instance_valid(walker):
		walker.queue_free()
	await physics_frame
	var closing := gaps.size() > 1 and gaps[gaps.size() - 1] < gaps[0] - 0.5
	_check(closing, "Q made no progress through the crossing.")
	var regressions := 0
	for index in range(1, gaps.size()):
		if gaps[index] > gaps[index - 1] + 0.35:
			regressions += 1
	_check(regressions <= 3, "Q's distance to the player went backwards %d times in the crossing." % regressions)
	var resumed := await _until(func() -> bool: return _gap_to_player() <= _companion.stop_distance + 0.25, 12.0)
	_check(resumed, "Q did not recover following after the crossing.")
	_check(not _companion.is_waiting(), "the crossing left Q waiting.")


# --- D. Blocked passage -----------------------------------------------------


func _check_blocked_passage() -> void:
	stage = "D. blocked passage"
	await _place_pair(6.0)
	var parked_at := _floor_origin + Vector3(0.0, 0.0, 3.0)
	var walker := _spawn_walker("WalkerParked", parked_at)
	var stops_before := _companion.get_avoidance_stop_frames()
	var min_gap := 999.0
	var worst_overlap := 0.0
	var seconds := 0.0
	while seconds < 4.0:
		walker.global_position = parked_at
		walker.velocity = Vector3.ZERO
		var gap := _flat(walker.global_position - _companion.global_position)
		min_gap = minf(min_gap, gap)
		worst_overlap = maxf(worst_overlap, PLAYER_RADIUS + WALKER_RADIUS - gap)
		seconds += 1.0 / float(Engine.physics_ticks_per_second)
		await physics_frame
	_check(worst_overlap <= OVERLAP_LIMIT,
		"Q pushed %.2f m into the parked walker (closest gap %.2f m)." % [worst_overlap, min_gap])
	_check(_companion.get_avoidance_stop_frames() > stops_before,
		"a body parked on the route never made Q hold its step.")
	walker.queue_free()
	await physics_frame


# --- E. The way clearing ----------------------------------------------------


func _check_way_clearing() -> void:
	stage = "E. way clearing"
	await _place_pair(6.0)
	var walker := _spawn_walker("WalkerLeaving", _floor_origin + Vector3(0.0, 0.0, 3.0))
	# Let Q walk into the blockage and be held there.
	await _settle(3.0)
	var joined_before := _companion.is_joined()
	var repaths_before := _companion.get_repath_count()
	var waiting_while_blocked := _companion.is_waiting()
	# The obstacle walks away. Not a teleport, not a reset of the scene.
	await _walk_course(walker, PackedVector3Array([
		_floor_origin + Vector3(9.0, 0.0, 3.0),
	]), 1.4, 7.0)
	if is_instance_valid(walker):
		walker.queue_free()
	await physics_frame
	_check(joined_before and _companion.is_joined(), "Q stopped being a companion.")
	# No re-invite: the only change is that the way is clear.
	var resumed := await _until(func() -> bool: return _gap_to_player() <= _companion.stop_distance + 0.3, 18.0)
	_check(resumed, "Q stayed stuck after the walker left (%.2f m, waiting=%s, note='%s')."
		% [_gap_to_player(), str(_companion.is_waiting()), _companion.get_last_chase_note()])
	_check(_companion.get_repath_count() > repaths_before,
		"Q never asked the map for a fresh route after the way cleared.")
	print("E: was waiting while blocked: %s; %s" % [str(waiting_while_blocked), _companion.get_avoidance_report()])


# --- F. The room changing ---------------------------------------------------


func _check_location_swap() -> void:
	stage = "F. location swap"
	var walker := _spawn_walker("WalkerAtSwap", _floor_origin + Vector3(0.0, 0.0, 3.0))
	await _settle(1.0)
	_companion.get_avoidance().preferred_side = 1
	var before := _companion.global_position
	_check(_host.call("load_location", "res://scenes/locations/corridor/corridor.tscn",
		&"FromClassroom", _player, &"corridor"), "the corridor would not load.")
	await _settle(4.0)
	walker.queue_free()
	_check(_companion.get_avoidance().preferred_side == 0,
		"Q kept the side it took round a body in the previous room.")
	var here := _companion.global_position
	var map := _companion.get_world_3d().navigation_map
	var on_mesh := NavigationServer3D.map_get_closest_point(map, here)
	var off_mesh := _flat(on_mesh - here)
	_check(off_mesh <= 1.5, "Q ended up %.2f m off the new room's mesh." % off_mesh)
	_check(_gap_to_player() < 3.0, "Q was not placed near the player in the new room (%.2f m)." % _gap_to_player())
	_check(before.distance_to(here) > 1.0, "the room change did not move Q anywhere.")
	var followed := await _until(func() -> bool: return _gap_to_player() <= _companion.stop_distance + 0.3, 12.0)
	_check(followed, "Q did not follow on the new room's navigation.")
	var qs := 0
	for node: Node in _main.get_children():
		if node is CompanionController:
			qs += 1
	_check(qs == 1, "the main scene holds %d companions." % qs)


# --- G. A crowd -------------------------------------------------------------


func _check_crowd() -> void:
	stage = "G. crowd"
	# Back onto the fixture floor, which is where six walkers can be placed exactly.
	_companion.get_world_3d().navigation_map = _map
	await _place_pair(8.0)
	var walkers: Array[CharacterBody3D] = []
	for index in 6:
		walkers.append(_spawn_walker("Crowd%d" % index, _floor_origin + Vector3(-2.5 + float(index), 0.0, 4.0)))
	await physics_frame
	var orphans_before := Performance.get_monitor(Performance.OBJECT_ORPHAN_NODE_COUNT)
	var steered_before := _companion.get_avoidance_frames()
	var stops_before := _companion.get_avoidance_stop_frames()
	var seconds := 0.0
	var frames := 0
	var moved := 0.0
	var last := _companion.global_position
	var arrived_at := -1.0
	while seconds < 8.0:
		for index in walkers.size():
			var phase := sin(seconds * 1.1 + float(index) * 0.9)
			_step_walker(walkers[index], _floor_origin
				+ Vector3(-2.5 + float(index) + phase * 1.1, 0.0, 4.0 + phase * 0.8), 1.0)
		moved += _flat(_companion.global_position - last)
		last = _companion.global_position
		if arrived_at < 0.0 and _gap_to_player() <= _companion.stop_distance + 0.6:
			arrived_at = seconds
		frames += 1
		seconds += 1.0 / float(Engine.physics_ticks_per_second)
		await physics_frame
	var steered := _companion.get_avoidance_frames() - steered_before
	var stops := _companion.get_avoidance_stop_frames() - stops_before
	print("G: %.1f s, 6 walkers, %d/%d frames steered (%.1f%%), %d held, %.1f m walked"
		% [seconds, steered, frames, 100.0 * float(steered) / maxf(float(frames), 1.0), stops, moved])
	_check(arrived_at >= 0.0, "Q did not get through the crowd (%.2f m from the player)." % _gap_to_player())
	_check(stops < frames, "the avoidance held Q on every frame of the crowd run.")
	for walker: CharacterBody3D in walkers:
		if is_instance_valid(walker):
			walker.queue_free()
	# `queue_free()` is a deletion request; the node leaves the tree on the frame it is
	# processed, so a deletion still pending this frame is not a leak. Anything heavier
	# than the walkers themselves - scripts, agents, timers per walker - would show here.
	await _settle(1.0)
	var orphans_after := Performance.get_monitor(Performance.OBJECT_ORPHAN_NODE_COUNT)
	_check(orphans_after - orphans_before <= walkers.size() + 2,
		"%d orphan nodes were left behind by the crowd run." % int(orphans_after - orphans_before))


# --- H. Off -----------------------------------------------------------------


func _check_avoidance_off() -> void:
	stage = "H. avoidance off"
	_companion.avoid_other_bodies = false
	await _place_pair(6.0)
	var walker := _spawn_walker("WalkerIgnored", _floor_origin + Vector3(0.0, 0.0, 3.0))
	var steered_before := _companion.get_avoidance_frames()
	await _settle(1.5)
	var steered := _companion.get_avoidance_frames() - steered_before
	_check(steered == 0, "the avoidance ran %d frames with `avoid_other_bodies` off." % steered)
	walker.queue_free()
	_companion.avoid_other_bodies = true
	await physics_frame


func _check_no_leaks() -> void:
	stage = "leaks"
	var orphans := Performance.get_monitor(Performance.OBJECT_ORPHAN_NODE_COUNT)
	_check(orphans <= 2, "the run left %d orphan nodes behind." % int(orphans))
	_check(is_instance_valid(_companion) and is_instance_valid(_player),
		"the player or the companion was freed during the run.")


# --- Helpers ----------------------------------------------------------------


## Both on the fixture floor: the player at its origin, Q `gap` behind, both standing.
func _place_pair(gap: float) -> void:
	_player.global_position = _floor_origin + Vector3(0.0, 0.05, 0.0)
	_player.velocity = Vector3.ZERO
	_companion.global_position = _floor_origin + Vector3(0.0, 0.05, gap)
	_companion.velocity = Vector3.ZERO
	_companion.call("_reset_avoidance")
	_companion.set("_navigation_ready", true)
	await physics_frame
	await physics_frame


func _settle(seconds: float) -> void:
	var deadline := Time.get_ticks_msec() + int(seconds * 1000.0 / maxf(TIME_SCALE, 0.001))
	while Time.get_ticks_msec() < deadline:
		await physics_frame


func _until(condition: Callable, limit_seconds: float) -> bool:
	var deadline := Time.get_ticks_msec() + int(limit_seconds * 1000.0 / maxf(TIME_SCALE, 0.001))
	while Time.get_ticks_msec() < deadline:
		if bool(condition.call()):
			return true
		await physics_frame
	return bool(condition.call())


func _gap_to_player() -> float:
	return _flat(_companion.global_position - _player.global_position)


func _flat(offset: Vector3) -> float:
	return Vector2(offset.x, offset.z).length()


## One assertion, prefixed with the stage it failed in. The shared checker owns the
## failure list and `Harness.finish` writes the verdict; this is only the stage label.
func _check(condition: bool, message: String) -> bool:
	if not condition:
		checks.fail("[%s] %s" % [stage, message])
	return condition
