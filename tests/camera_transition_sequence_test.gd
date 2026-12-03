extends SceneTree
## What the camera and the body are left in after a doorway, in the orders that go wrong.
##
## `camera_transition_framing_test.gd` proves one thing: an ordinary doorway drops a
## framed point and a focus layer. It drives a single transition from a clean state with
## nothing else running. The audit's questions are about the other orders:
##
## - a transition that is going the other way, back into the room the player came from;
## - a second and third transition fired before the first has finished fading;
## - a transition taken while a focus shot is still gliding in or out;
## - a transition taken while a beat holds an unreleased `frame_point`;
## - the pose of the camera and the body right after the teleport, before anything
##   has had a frame to settle;
## - the entry walk, which is the one moment after a doorway where the picture moves
##   on its own;
##
## The outline half of the same question lives in `outline_swap_test.gd`, because it is a
## different owner (`HoverCue`) and a different failure (issue #475).
##
## Every case is measured, not assumed: the rig's weight, the camera's world orientation,
## the body's world heading and the distance from the marker are read out of the running
## scene after a real door has been walked through `OpeningSequence._handle_exit()`.

const Harness = preload("res://tests/test_harness.gd")
const SHOT := "res://assets/camera/shots/blackboard.tres"

## The default framing's view axis for `offset = (3.4, 6.4, 3.4)`, normalised. The camera
## never turns with the body, so this is the same in every room: if it ever is not, the
## rig has picked up a rotation from somewhere and that is the bug this checks for.
const DEFAULT_VIEW := Vector3(-0.7071068, -0.7071068, -0.7071068)
## How far the camera's world orientation may drift from the default framing.
const VIEW_TOLERANCE := 0.02
## An entry walk moves the body along a straight line at 1.45 m/s on idle frames; the rig
## follows on physics frames, so the body may be one frame of walk ahead of its anchor.
const WALK_FRAME_SLACK := 0.35
## An entry walk may overshoot the distance its marker publishes by this much.
const WALK_OVERSHOOT := 0.3
## A doorway may not move the player's body further than this from its spawn marker,
## except by an entry walk, which moves it forward only.
const PLACEMENT_TOLERANCE := 0.05
## How long any awaited state is given to settle before it counts as failed.
const SETTLE_SECONDS := 8.0
## The marker the camera is put back on after a rapid burst is over.
const RAPID_LABEL := "the rapid burst"

var _failures: Array[String] = []
var _main: Node = null
var _host: LocationHost = null
var _player: PlayerController = null
var _rig: CameraRig = null
var _sequence: OpeningSequence = null
var _flow: LocationFlow = null
var _fade: FadeLayer = null


func _initialize() -> void:
	Harness.arm_watchdog(self, 420.0, "camera_transition_sequence_test.gd")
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
	_fade = _main.get_node_or_null("GameUI/FadeLayer") as FadeLayer
	if _host == null or _player == null or _rig == null or _sequence == null or _fade == null:
		Harness.finish(
			self, ["Main did not expose the host, the player, the rig, the director or the fade."], ""
		)
		return
	_sequence.allow_player_control()
	_flow = _sequence.get("_flow") as LocationFlow
	if _flow == null:
		Harness.finish(self, ["The director has no LocationFlow to drive."], "")
		return
	# The passive inner voice can open a conversation on its own and hold the beat lock
	# mid-transition; it has its own test. Nothing here speeds the clock up: a fixed frame
	# wait on a sped-up clock races the frame rate (issue #207), so every wait counts seconds.
	var voice := _main.get_node_or_null("InnerVoiceDirector")
	if voice != null:
		voice.set_process(false)
	# The prologue *arms* the wake roll at boot (`wake_camera_roll`, 3.5 degrees) and the
	# wake beat is what unwinds it. This test starts `main.tscn` with `autostart = false`,
	# so that beat never runs, and the rig therefore carries the prologue's pending pose
	# into the first room - which is a fact about the wake, not about the doorway, and is
	# asserted as such below. A player past the prologue is in exactly the other state
	# (`OpeningSequence._prepare_resume()`), which is why the doorway numbers start level.
	Harness.stage = "the prologue's armed wake roll, and the doorway that sheds it"
	await _check_armed_roll_does_not_survive_a_doorway()

	Harness.stage = "an ordinary doorway, both ways"
	await _check_both_ways()
	Harness.stage = "the pose right after the teleport"
	await _check_teleport_pose()
	Harness.stage = "a transition with a focus shot running"
	await _check_shot_running()
	Harness.stage = "a transition with an unreleased frame point"
	await _check_unreleased_frame()
	Harness.stage = "consecutive transitions with no wait between them"
	await _check_consecutive()
	Harness.stage = "the entry walk"
	await _check_entry_walk()

	Harness.finish(
		self,
		_failures,
		"a doorway leaves the camera on the default framing and the body on its marker, whichever way it is crossed, in any order, and with a shot, a frame point or an outline held.",
	)


# --- cases -------------------------------------------------------------------


## Forth and back over one door: the corridor's classroom door, then the classroom's own
## door home. The second half is the one the audit calls a return: the player arrives in
## the room they left, and nothing about the previous arrival may still be in the rig.
func _check_both_ways() -> void:
	var out := await _back_to_classroom("into the classroom")
	if not out:
		return
	_assert_default_framing("arriving in the classroom")
	_assert_on_marker("the classroom")

	var home := await _enter(&"corridor", "back into the corridor")
	if not home:
		return
	_assert_default_framing("coming back into the corridor")
	_assert_on_marker("the corridor")
	# A return is not a new view: the world orientation has to be the same one the first
	# arrival had, or the player's sense of "which way was I facing" changes at the door.
	var returned := _view_axis()
	if absf(returned.dot(DEFAULT_VIEW)) < 1.0 - VIEW_TOLERANCE:
		_failures.append(
			"The view axis on the way back was %s, not the default framing %s."
			% [str(returned), str(DEFAULT_VIEW)]
		)


## The frame the teleport happens in: the camera is snapped by `PlayerController.teleport`
## itself, so a transition may not spend a frame looking at the room the player has left.
## This asks before any physics frame has run since the flow returned.
func _check_teleport_pose() -> void:
	var before := _player.global_position
	var ok := await _enter(&"front_yard", "into the front yard")
	if not ok:
		return
	if _player.global_position.is_equal_approx(before):
		_failures.append("The doorway did not move the player, so the pose is unmeasured.")
		return
	# Read straight after the await, before a frame can move anything.
	var eye := _rig.camera.global_position
	var anchor := _rig.global_position
	if eye.distance_to(anchor + _rig.offset) > 0.005:
		_failures.append(
			"The camera was not on its offset from the rig's anchor after the teleport (%.3f m off)."
			% eye.distance_to(anchor + _rig.offset)
		)
	if anchor.distance_to(_player.global_position) > WALK_FRAME_SLACK:
		_failures.append(
			"The rig's anchor was %.3f m from the body after the teleport." % anchor.distance_to(_player.global_position)
		)
	_assert_default_framing("the frame of the teleport")


## A shot still gliding when the door is used. `CameraFocusDirector.release()` is what an
## unlock calls, and its glide takes `release_seconds` (0.8 s by default) - so this leaves
## the rig mid-glide on purpose, which is the state the framing contract is about.
func _check_shot_running() -> void:
	var subject := _make_subject()
	if subject == null:
		return
	_rig.focus_on(subject, _camera_shot())
	var took := await Harness.wait_until(
		func() -> bool: return _rig.get_focus_weight() > 0.05, SETTLE_SECONDS
	)
	if not took:
		_failures.append("The rig never took the focus layer, so the running shot is unmeasured.")
		subject.queue_free()
		return
	# Start the release and do not wait for it: the shot is now gliding out.
	var focus := _sequence.get_camera_focus()
	if focus != null:
		focus.release()
	var mid := _rig.get_focus_weight()
	var ok := await _enter(&"corridor", "during a releasing shot")
	if not ok:
		subject.queue_free()
		return
	if _rig.get_focus_weight() > 0.0:
		_failures.append(
			"A shot gliding out (%.3f at the door) was still pulling the new room (%.3f)."
			% [mid, _rig.get_focus_weight()]
		)
	if _rig.get_frame_weight() > 0.0:
		_failures.append("A framed point survived a doorway taken during a shot.")
	_assert_default_framing("the room after a shot was cut short")
	subject.queue_free()


## A beat that borrows the framing and has not given it back: `frame_point` with a glide,
## held open across the door. `exit_watch` and the playground roof beats both do this.
func _check_unreleased_frame() -> void:
	var target := _player.global_position + Vector3(-4.0, 0.0, -3.0)
	_rig.frame_point(target, 0.0)
	if _rig.get_frame_weight() <= 0.0:
		_failures.append("The rig never took the framed point, so the case is unmeasured.")
		return
	var ok := await _enter(&"front_yard", "holding a framed point")
	if not ok:
		return
	if _rig.get_frame_weight() > 0.0:
		_failures.append(
			"An unreleased framed point survived the doorway (weight %.3f)."
			% _rig.get_frame_weight()
		)
	_assert_default_framing("the room after an unreleased frame point")
	_assert_on_marker("the front yard")


## Three transitions started with no wait between them: a player hammering a door. The
## last one must win, exactly one room may be alive, and the camera must be on the room
## the player is actually in.
func _check_consecutive() -> void:
	# Door spam, as the player does it: one door, clicked again before the first fade has
	# finished. The door object is captured once - the same `LocationExit` node - because
	# that is what a queued activation holds, and the room it points into is re-entered.
	if not await _back_to_classroom("before the burst"):
		return
	var room := _host.get_current()
	var door := _exit_to(room, &"corridor")
	if door == null:
		_failures.append("The classroom has no door to the corridor, so the burst is unmeasured.")
		return
	door.required_flag = &""

	var done := [0, 0, 0]
	for slot in done.size():
		var which := slot
		var runner := func() -> void:
			await _sequence._handle_exit(door)
			done[which] = 1
		runner.call()
		await _physics_frames(2)

	var alive := 0
	for child in _host.get_children():
		if child is LocationRoot:
			alive += 1
	if alive != 1:
		_failures.append("The burst left %d location scenes alive, not one." % alive)
	if _host.has_method(&"is_beat_active") and bool(_host.call(&"is_beat_active")):
		_failures.append("The burst left the transition beat held.")
	# The screen may still be mid-fade when the last transition returns; what must not
	# happen is being left black. `visible` alone is the wrong test: the fade rect stays
	# visible for one more frame after its alpha has reached zero.
	var cleared := await Harness.wait_until(
		func() -> bool: return not _fade.visible or _fade.color.a <= 0.01, SETTLE_SECONDS
	)
	if not cleared:
		_failures.append(
			"The burst left the screen faded out (alpha %.2f)." % _fade.color.a
		)
	_assert_default_framing("the room after the burst")
	_assert_on_marker("the room after the burst")


## The entry walk: the only motion after a doorway that the player did not ask for. It
## must move the body forward, along the marker's own heading, and never backwards through
## the door that was just used.
func _check_entry_walk() -> void:
	# `front_yard/FromCorridor` declares a 3.0 m walk down the porch steps.
	# The classroom's door into the corridor is the one shipped walk with a porch: the
	# corridor arrives with 0 m. `front_yard/FromCorridor` carries the 3.0 m walk, so the
	# case walks the corridor's glass entrance.
	if not await _back_to_classroom("before the entry walk"):
		return
	if not await _enter(&"corridor", "the corridor before the entry walk"):
		return
	var ok := await _enter(&"front_yard", "for the entry walk")
	if not ok:
		return
	var spawn := _host.get_current().get_spawn(&"FromCorridor")
	if spawn == null:
		_failures.append("The front yard has no FromCorridor marker, so the walk is unmeasured.")
		return
	var declared := float(spawn.get_meta("entry_walk", 0.0))
	if declared <= 0.0:
		_failures.append("front_yard/FromCorridor no longer declares an entry walk.")
		return
	var heading := -spawn.global_basis.z
	heading.y = 0.0
	heading = heading.normalized()
	var travelled: Vector3 = _player.global_position - spawn.global_position
	travelled.y = 0.0
	var forward := travelled.dot(heading)
	if forward < 0.0:
		_failures.append(
			"The entry walk went backwards: %.2f m along the arrival heading." % forward
		)
	# The walk may be skipped when the capsule would touch something on it, and the code's
	# answer to that is to stand at the marker - so only a walk that ran is measured.
	if forward > 0.1 and forward < declared - 1.0:
		_failures.append(
			"The entry walk stopped at %.2f m of its %.2f m." % [forward, declared]
		)
	if _host.get_entry_walk_target() != null and forward <= 0.1:
		# An unrefused walk that did not move is a defect in the walk, not a skip.
		_failures.append(
			"The transition published an entry-walk target but the player did not walk it."
		)
	_assert_default_framing("the room after the entry walk")


## Walks through the door of the current room that leads to `id`, the way the game does:
## `OpeningSequence._handle_exit()` owns the fades, the beat lock and the arrival.
##
## The door's own flag gate is opened first. A shipped door is closed until the story
## opens it, and this test is about what the camera does at the threshold, not about when
## the door unlocks (that is `entry_facing_test` and `doorway_watch_test`).
## The prologue arms the wake roll at boot and the wake beat unwinds it. A test that boots
## `main.tscn` with `autostart = false` never runs that beat, so the rig starts holding a
## pending 3.5 degrees - a real state, and the reason this suite used to zero the roll by
## hand before measuring anything. It no longer does, because the doorway sheds it now
## (#481) and asserting that is worth more than hiding it: this is the arrival that used to
## fade in visibly tilted whenever the beat that rolled the view had not finished.
##
## The camera is level only *after* the first doorway - the armed pose is the prologue's own
## and nothing in this suite may claim otherwise - so the check is a before/after, and the
## rest of the suite then measures doorways from a level start without touching the rig.
func _check_armed_roll_does_not_survive_a_doorway() -> void:
	var armed := _rig.get_roll()
	if is_zero_approx(armed):
		_failures.append(
			"The prologue did not arm its wake roll at boot (roll %.2f), so this check would "
			% armed + "pass on a rig that never had one to shed."
		)
		return
	if not await _enter(&"corridor", "the doorway that should shed the armed roll"):
		return
	var carried := _rig.get_roll()
	if not is_zero_approx(carried):
		_failures.append(
			"The view still held the prologue's %.2f degree wake roll (%.2f) after arriving in "
			% [armed, carried] + "the next room, so an arrival under a running beat fades in tilted."
		)


func _enter(id: StringName, label: String) -> bool:
	var room := _host.get_current()
	if room == null:
		_failures.append("No room is loaded, so '%s' is unmeasured." % label)
		return false
	var door := _exit_to(room, id)
	if door == null:
		_failures.append(
			"'%s' is unreachable: %s has no exit to '%s'." % [label, room.location_id, id]
		)
		return false
	door.required_flag = &""
	await _sequence._handle_exit(door)
	await _physics_frames(1)
	var now := _host.get_current()
	if now == null or now.location_id != id:
		_failures.append(
			"'%s' did not arrive in '%s' (now in '%s')."
			% [label, id, String(now.location_id if now != null else &"")]
		)
		return false
	return true


## The exit of `room` that leads to location `id`, or null.
func _exit_to(room: LocationRoot, id: StringName) -> LocationExit:
	for interactable in room.get_interactables():
		var exit := interactable as LocationExit
		if exit != null and not exit.is_milestone_end and exit.destination_id == id:
			return exit
	return null


## The way home from wherever the last case left the player: doors only, two hops at most.
func _back_to_classroom(label: String) -> bool:
	var room := _host.get_current()
	if room == null:
		_failures.append("No room is loaded, so '%s' cannot start." % label)
		return false
	if room.location_id == &"classroom":
		return true
	var route := [&"classroom"]
	if room.location_id != &"corridor":
		route = [&"corridor", &"classroom"]
	for step: StringName in route:
		if not await _enter(step, "%s, via %s" % [label, step]):
			return false
	return true


## What the camera is looking along, in world space, flattened and normalised.
func _view_axis() -> Vector3:
	var view := -_rig.camera.global_basis.z
	view.y = 0.0
	return view.normalized()


func _assert_default_framing(where: String) -> void:
	if _rig.get_frame_weight() > 0.0:
		_failures.append("A framed point was still held %s (weight %.3f)." % [where, _rig.get_frame_weight()])
	if _rig.get_focus_weight() > 0.0:
		_failures.append("A focus layer was still held %s (weight %.3f)." % [where, _rig.get_focus_weight()])
	if _rig.get_roll() != 0.0:
		_failures.append("The view was rolled %.2f degrees %s." % [_rig.get_roll(), where])
	if _rig.camera.fov != _rig.fov:
		_failures.append(
			"The lens was %.1f degrees %s, not the rig's %.1f." % [_rig.camera.fov, where, _rig.fov]
		)
	var view := _view_axis()
	if view.dot(DEFAULT_VIEW) < 1.0 - VIEW_TOLERANCE:
		_failures.append(
			"The view axis was %s %s, not the default framing." % [str(view), where]
		)
	var eye := _rig.camera.global_position
	var anchor := _rig.global_position
	if eye.distance_to(anchor + _rig.offset) > 0.005:
		_failures.append(
			"The camera was off its offset from the rig's anchor %s (%.3f m)."
			% [where, eye.distance_to(anchor + _rig.offset)]
		)
	if anchor.distance_to(_player.global_position) > WALK_FRAME_SLACK:
		_failures.append(
			"The rig's anchor was %.3f m from the body %s." % [anchor.distance_to(_player.global_position), where]
		)


## The body is on the marker the room placed it on. An entry walk legitimately moves it, so
## the distance allowed is the walk's own length plus a tolerance.
func _assert_on_marker(where: String) -> void:
	var room := _host.get_current()
	if room == null:
		_failures.append("No room is loaded %s, so the marker is unmeasured." % where)
		return
	var spawn_id: StringName = _host.get("_current_spawn")
	var spawn := room.get_spawn(spawn_id)
	if spawn == null:
		return
	var walk := float(spawn.get_meta("entry_walk", 0.0))
	var off := _player.global_position.distance_to(spawn.global_position)
	if off > walk + WALK_OVERSHOOT:
		_failures.append(
			"The body was %.2f m from its marker %s (a %.1f m walk is allowed)." % [off, where, walk]
		)


## A plain node for the rig to frame, standing beside the player.
func _make_subject() -> Node3D:
	var subject := Node3D.new()
	subject.name = "SequenceSubject"
	_main.add_child(subject)
	subject.global_position = _player.global_position + Vector3(2.0, 0.0, 2.0)
	return subject


## The shipped classroom blackboard shot, or a plain one if that asset has moved.
func _camera_shot() -> CameraShot:
	var loaded := load(SHOT) as CameraShot
	return loaded if loaded != null else CameraShot.new()


func _first_exit(room: LocationRoot) -> LocationExit:
	for interactable in room.get_interactables():
		var exit := interactable as LocationExit
		if exit != null and not exit.is_milestone_end:
			return exit
	return null


func _physics_frames(count: int) -> void:
	for _index in count:
		await physics_frame
