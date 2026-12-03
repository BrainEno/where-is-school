extends SceneTree
## The camera's state across real location changes, read off the running game.
##
## `camera_transition_framing_test.gd` covers one doorway with a framed point and a focus
## layer. This drives the real flow (`LocationFlow.transition_to`) through several doorways
## and checks what the camera is actually doing afterwards, frame by frame:
##
## - a doorway taken mid-glide, with a shot still gliding in, leaves the default view and
##   no focus owned by the room it left (and that room's nodes are gone);
## - a roll set in one room does not tilt the next one (the roll was never cleared on an
##   ordinary doorway; only the curtain fall's departure cleared it);
## - an awaited glide (a framed point, a roll settle) returns when a cut or a location change
##   ends it, instead of waiting for a `finished` that a killed tween never emits;
## - a shot or a framed point that is released returns the default view, and a focus never
##   turns the movement axes;
## - a teleport moves the view with the body without turning it;
## - repeated round trips leave one room in the tree and a clean rig each time;
## - the entry walk of a doorway moves the body, not the framing.
##
## Every check reads the rig, the camera and the player after the frames have run. None of
## them only asserts that a function was called.

const Harness = preload("res://tests/test_harness.gd")

const CORRIDOR := "res://scenes/locations/corridor/corridor.tscn"
const FRONT_YARD := "res://scenes/locations/front_yard/front_yard.tscn"
const NORTH_GROVE := "res://scenes/locations/north_grove/north_grove.tscn"
const CLASSROOM_TO_CORRIDOR := &"FromClassroom"
const CORRIDOR_ID := &"corridor"

## Metres: how far the camera may sit from where the default framing puts it.
const POSE_TOLERANCE := 0.002
## Seconds a test waits for a glide to land before calling it stuck.
const GLIDE_LIMIT := 3.0

var _checker := Harness.Checker.new()
var _main: Node = null
var _host: LocationHost = null
var _player: PlayerController = null
var _rig: CameraRig = null
var _sequence: OpeningSequence = null
var _flow: LocationFlow = null


func _initialize() -> void:
	Harness.arm_watchdog(self, 300.0, "camera_transition_state_test.gd")
	call_deferred("_run")


func _run() -> void:
	var autoloads := Harness.ensure_state_autoloads(self)
	if autoloads["game_state"] == null or autoloads["narrative_state"] == null:
		Harness.finish(self, ["State autoloads are unavailable."], "")
		return
	Harness.clear_session_state(self)

	var packed := load("res://scenes/main/main.tscn") as PackedScene
	if packed == null:
		Harness.finish(self, ["main.tscn could not be loaded."], "")
		return
	_main = packed.instantiate()
	var sequence_node := _main.get_node_or_null("OpeningSequence")
	if sequence_node != null:
		sequence_node.set("autostart", false)
	root.add_child(_main)
	await _physics_frames(3)

	_host = _main.get_node_or_null("LocationHost") as LocationHost
	_player = _main.get_node_or_null("Player") as PlayerController
	_rig = _main.get_node_or_null("CameraRig") as CameraRig
	_sequence = _main.get_node_or_null("OpeningSequence") as OpeningSequence
	if _host == null or _player == null or _rig == null or _sequence == null:
		Harness.finish(self, ["Main did not expose the host, the player, the rig or the director."], "")
		return
	_sequence.allow_player_control()
	# With autostart off, the opening's wake roll (the view is tilted while the protagonist
	# wakes) is still on the rig. The wake is not under test here: start upright, so every
	# check below sees only what a location change leaves behind.
	_rig.set_roll(0.0)
	_flow = _sequence.get("_flow") as LocationFlow
	if _flow == null or _host.get_current() == null:
		Harness.finish(self, ["The director has no flow, or no room is loaded."], "")
		return

	Harness.stage = "a teleport moves the view with the body, not with its heading"
	await _check_teleport_keeps_the_view()

	Harness.stage = "a roll does not survive a doorway"
	await _check_doorway_clears_roll()

	Harness.stage = "a doorway taken mid-glide leaves no focus behind"
	await _check_doorway_during_focus_glide()

	Harness.stage = "a released shot and a released framed point restore the default view"
	await _check_release_restores_default_view()

	Harness.stage = "awaited glides return when a cut or a location change ends them"
	await _check_cut_wakes_awaited_glides()

	Harness.stage = "round trips keep one room and a clean rig"
	await _check_round_trips()

	Harness.stage = "the entry walk moves the body, not the framing"
	await _check_entry_walk_keeps_framing()

	Harness.finish(self, _checker.failures, "the camera's state is clean across location changes.")


# --- helpers ----------------------------------------------------------------


func _physics_frames(count: int) -> void:
	for _index in count:
		await physics_frame


## The default view, measured: the camera where the rig's offset puts it, upright, with the
## default lens, aimed at the player's eye, and no layer or framed point left over.
func _default_view_problems() -> PackedStringArray:
	var problems := PackedStringArray()
	var camera := _rig.camera
	if _rig.get_focus_weight() > 0.0:
		problems.append("focus weight %.3f" % _rig.get_focus_weight())
	if _rig.get_frame_weight() > 0.0:
		problems.append("frame weight %.3f" % _rig.get_frame_weight())
	if not is_zero_approx(_rig.get_roll()):
		problems.append("roll %.2f deg" % _rig.get_roll())
	if not is_equal_approx(camera.fov, _rig.fov):
		problems.append("lens %.1f (default %.1f)" % [camera.fov, _rig.fov])
	var expected := _player.global_position + _rig.offset
	var away := camera.global_position.distance_to(expected)
	if away > POSE_TOLERANCE:
		problems.append("camera %.3f m from its default position" % away)
	if absf(camera.global_basis.x.y) > 0.0005:
		problems.append("camera rolled (right axis y %.4f)" % camera.global_basis.x.y)
	var eye := _player.global_position + Vector3.UP * _rig.target_height
	var aim := (-camera.global_basis.z).dot((eye - camera.global_position).normalized())
	if aim < 0.99999:
		problems.append("camera not aimed at the player (dot %.5f)" % aim)
	return problems


## Lets the rig settle for two physics frames, then checks the default view.
func _expect_default_view(label: String) -> void:
	await _physics_frames(2)
	var problems := _default_view_problems()
	_checker.expect(
		problems.is_empty(),
		"%s: the view is not the default one (%s)." % [label, ", ".join(problems)]
	)


## A doorway through the real flow. Returns whether the player is now in the new room.
func _hop(scene: String, spawn: StringName, id: StringName, label: String) -> bool:
	var entered: bool = await _flow.transition_to(scene, spawn, id, {"label": label})
	_checker.expect(entered, "The transition to '%s' (%s) was refused." % [id, label])
	return entered


func _room_count() -> int:
	var total := 0
	for child in _host.get_children():
		if child is LocationRoot:
			total += 1
	return total


## A plain node standing in the current room, to be the subject of a shot.
func _subject_in_room(offset: Vector3) -> Node3D:
	var subject := Node3D.new()
	subject.name = "StateSubject"
	_host.get_current().add_child(subject)
	subject.global_position = _player.global_position + offset
	return subject


# --- the checks -------------------------------------------------------------


func _check_teleport_keeps_the_view() -> void:
	await _physics_frames(2)
	var basis_before := _rig.camera.global_basis
	var right_before := _rig.planar_right()
	var forward_before := _rig.planar_forward()
	var destination := _player.global_position + Vector3(0.5, 0.0, -0.5)
	# A quarter turn: the body's heading changes, the view must not.
	_player.teleport(Transform3D(Basis(Vector3.UP, deg_to_rad(90.0)), destination))
	_checker.expect(
		_rig.camera.global_position.distance_to(destination + _rig.offset) < POSE_TOLERANCE,
		"The camera did not arrive with the teleported body in the same frame."
	)
	_checker.expect(
		_rig.camera.global_basis.is_equal_approx(basis_before),
		"The camera turned when the body was teleported and turned."
	)
	_checker.expect(
		_rig.planar_right().is_equal_approx(right_before)
		and _rig.planar_forward().is_equal_approx(forward_before),
		"The movement axes followed the body's heading instead of the default framing."
	)
	await _expect_default_view("after a teleport")


func _check_doorway_clears_roll() -> void:
	_rig.set_roll(3.5)
	await _physics_frames(2)
	_checker.expect(
		absf(_rig.get_roll() - 3.5) < 0.001,
		"The test could not set a roll to carry through the doorway."
	)
	if not await _hop(CORRIDOR, CLASSROOM_TO_CORRIDOR, CORRIDOR_ID, "roll"):
		return
	await _expect_default_view("in the corridor, after a doorway taken while rolled")


func _check_doorway_during_focus_glide() -> void:
	var subject := _subject_in_room(Vector3(2.0, 0.0, 1.5))
	var shot := CameraShot.new()
	shot.yaw_degrees = 25.0
	shot.distance_scale = 0.6
	shot.fov = 40.0
	_checker.expect(_rig.focus_on(subject, shot), "The shot could not be requested.")
	var mid_glide := await Harness.wait_until(
		func() -> bool: return _rig.get_focus_weight() > 0.2 and _rig.get_focus_weight() < 0.9,
		GLIDE_LIMIT
	)
	_checker.expect(mid_glide, "The shot never reached a mid-glide state; the test proves nothing.")

	var front_yard_entered := await _hop(FRONT_YARD, &"FromCorridor", &"front_yard", "mid-glide")
	_checker.expect(_rig.get_focus_subject() == null, "The rig still names the old room's subject.")
	_checker.expect(_rig.get_focus_weight() == 0.0, "A focus layer survived the doorway.")
	if front_yard_entered:
		await _expect_default_view("in the yard, after a doorway taken mid-glide")
	await _physics_frames(2)
	_checker.expect(
		not is_instance_valid(subject),
		"The old room's subject is still alive after the room was replaced."
	)
	# The yard is the room the rest of the checks work in; the corridor is one hop back.
	if front_yard_entered:
		await _hop(CORRIDOR, &"FromTeachingEntrance", CORRIDOR_ID, "back from the yard")


func _check_release_restores_default_view() -> void:
	var subject := _subject_in_room(Vector3(-2.0, 0.0, 1.0))
	var right_before := _rig.planar_right()
	var forward_before := _rig.planar_forward()
	var shot := CameraShot.new()
	shot.yaw_degrees = -30.0
	shot.fov = 40.0
	_checker.expect(_rig.focus_on(subject, shot), "The shot could not be requested.")
	var held := await Harness.wait_until(
		func() -> bool: return _rig.get_focus_weight() >= 0.99, GLIDE_LIMIT
	)
	_checker.expect(held, "The shot never settled on its full weight.")
	_checker.expect(
		absf(_rig.camera.fov - 40.0) < 0.5,
		"The shot's lens did not apply (%.1f, wanted 40.0)." % _rig.camera.fov
	)
	_checker.expect(
		_rig.planar_right().is_equal_approx(right_before)
		and _rig.planar_forward().is_equal_approx(forward_before),
		"A focus turned the movement axes; keys would now steer differently."
	)

	_rig.release_focus()
	var released := await Harness.wait_until(
		func() -> bool: return _rig.get_focus_weight() == 0.0, GLIDE_LIMIT
	)
	_checker.expect(released, "The shot did not give the framing back.")
	await _expect_default_view("after the shot was released")

	# The framed point, awaited: the call must come back once the glide has landed.
	var returned := [false]
	var waiter := func() -> void:
		await _rig.frame_point(_player.global_position + Vector3(1.5, 0.0, 0.5), 0.2)
		returned[0] = true
	waiter.call()
	var landed := await Harness.wait_until(func() -> bool: return returned[0], GLIDE_LIMIT)
	_checker.expect(landed, "An awaited frame_point never returned after it landed.")
	await _rig.release_frame(0.2)
	await _expect_default_view("after a framed point was released")
	subject.queue_free()
	await _physics_frames(1)


func _check_cut_wakes_awaited_glides() -> void:
	# A frame glide is cut by a release (the way a location change ends it).
	var woke := [false]
	var frame_waiter := func() -> void:
		await _rig.frame_point(_player.global_position + Vector3(1.0, 0.0, 1.0), 0.8)
		woke[0] = true
	frame_waiter.call()
	await _physics_frames(3)
	_checker.expect(
		_rig.get_frame_weight() > 0.0 and _rig.get_frame_weight() < 1.0,
		"The framed point was not mid-glide when it was cut."
	)
	_rig.release_frame(0.0)
	var cut_woke := await Harness.wait_until(func() -> bool: return woke[0], 1.0)
	_checker.expect(
		cut_woke,
		"An awaited frame_point did not return when a cut ended its glide: a beat waiting on it "
		+ "would hold the player's lock for ever."
	)

	# A glide replaced by another one: the first caller resumes, the second lands.
	woke[0] = false
	frame_waiter.call()
	await _physics_frames(3)
	_rig.frame_point(_player.global_position + Vector3(-1.0, 0.0, 0.0), 0.3)
	var replaced_woke := await Harness.wait_until(func() -> bool: return woke[0], 1.0)
	_checker.expect(replaced_woke, "An awaited frame_point did not return when it was replaced.")
	var replacement_landed := await Harness.wait_until(
		func() -> bool: return _rig.get_frame_weight() >= 0.999, GLIDE_LIMIT
	)
	_checker.expect(replacement_landed, "The replacing frame_point never landed.")
	_rig.release_frame(0.0)

	# A roll settle is awaited by the caller (the wake beat); a location change ends it.
	_rig.set_roll(3.0)
	var settled := [false]
	var settler := func() -> void:
		await _player.settle_camera_roll(2.0)
		settled[0] = true
	settler.call()
	await _physics_frames(3)
	_checker.expect(_rig.get_roll() < 3.0, "The roll did not start to settle.")
	var entered := await _hop(
		FRONT_YARD, &"FromCorridor", &"front_yard", "while the roll is settling"
	)
	var roll_woke := await Harness.wait_until(func() -> bool: return settled[0], 1.0)
	_checker.expect(
		roll_woke,
		"An awaited settle_camera_roll never returned after the location changed."
	)
	if entered:
		await _expect_default_view("in the yard, after a doorway taken during a roll settle")
		await _hop(CORRIDOR, &"FromTeachingEntrance", CORRIDOR_ID, "back from the yard")


func _check_round_trips() -> void:
	# corridor -> yard -> grove -> yard -> corridor, twice. Before each hop the rig is
	# dirtied the way a shot and a blocked door leave it, so each arrival must clean up.
	var route := [
		[FRONT_YARD, &"FromCorridor", &"front_yard"],
		[NORTH_GROVE, &"FromFrontYard", &"north_grove"],
		[FRONT_YARD, &"FromGrove", &"front_yard"],
		[CORRIDOR, &"FromTeachingEntrance", CORRIDOR_ID],
	]
	for round_index in 2:
		for hop: Array in route:
			var subject := _subject_in_room(Vector3(1.5, 0.0, 1.5))
			var shot := CameraShot.new()
			shot.yaw_degrees = 18.0
			_rig.focus_on(subject, shot)
			_rig.set_roll(2.0)
			_rig.frame_point(_player.global_position + Vector3(-1.0, 0.0, 1.0), 0.0)
			await _physics_frames(2)
			var label := "round %d, to %s" % [round_index + 1, String(hop[2])]
			if not await _hop(hop[0] as String, hop[1] as StringName, hop[2] as StringName, label):
				return
			_checker.expect(
				_room_count() == 1,
				"%s: %d location scenes are in the tree (want 1)." % [label, _room_count()]
			)
			_checker.expect(
				_host.get_current().location_id == (hop[2] as StringName),
				"%s: the current room is '%s'." % [label, _host.get_current().location_id]
			)
			await _expect_default_view(label)
			_checker.expect(
				not is_instance_valid(subject),
				"%s: the subject of the previous room survived the change." % label
			)
			_checker.expect(
				_rig.get_focus_subject() == null and _rig.get_insert_backdrop() == null,
				"%s: the rig still references the previous room." % label
			)


func _check_entry_walk_keeps_framing() -> void:
	if not await _hop(FRONT_YARD, &"FromCorridor", &"front_yard", "the entry walk"):
		return
	var spawn := _host.get_current().get_spawn(&"FromCorridor")
	var walked := _player.global_position.distance_to(spawn.global_position)
	_checker.expect(
		walked > 1.0,
		"The doorway's entry walk did not happen (the body is %.2f m from the marker)." % walked
	)
	await _expect_default_view("after the entry walk")
	await _hop(CORRIDOR, &"FromTeachingEntrance", CORRIDOR_ID, "back from the yard")
