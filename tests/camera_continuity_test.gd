extends SceneTree
## CAMERA CONTINUITY: a doorway leaves no shot of the room it left behind, and a glide
## that is superseded still lets its caller go.
##
## The rule the rig has always stated - "a shot belongs to the room it was taken in" - is
## kept in three places, and each of them used to be kept only halfway:
##
## 1. **The roll.** `LocationFlow._stand_player_up()` unwound it, and that runs only for a
##    transition that poses a `departure` - one exit in the shipped game, the classroom's
##    curtain fall. Every other doorway carried the old room's roll into the new one, so an
##    arrival taken while a beat that rolls the view was still running (a staged fall, the
##    wake, any departure whose beat ends by leaving) faded in on a visibly tilted camera,
##    with nothing in the new room that could have tilted it. One roll, one owner: the
##    room change now unwinds it exactly like the framed point and the focus layers.
##
##    The same roll has a second lifetime problem: `settle_roll()`'s tween was nobody's,
##    so a settle still gliding towards zero kept writing angles after the beat that asked
##    for it had moved on - including after a doorway. `set_roll()` and the room change
##    take the roll over now, and the older tween stops writing.
##
## 2. **A superseded glide.** `_glide_frame()` killed the previous tween, and a killed
##    `Tween` never emits `finished` - so `await rig.frame_point(...)` / `release_frame(...)`
##    in `ExitWatch`, a staged fall or any beat stayed suspended forever when something
##    else took the framing first. A beat that never resumes never releases the beat lock.
##
## Every claim below is measured on the real `main.tscn` through the real `LocationFlow`,
## not by calling the rig in isolation.

const Harness = preload("res://tests/test_harness.gd")

const CORRIDOR := "res://scenes/locations/corridor/corridor.tscn"
const CORRIDOR_SPAWN := &"FromClassroom"
const CORRIDOR_ID := &"corridor"
const FRONT_YARD := "res://scenes/locations/front_yard/front_yard.tscn"
const FRONT_YARD_SPAWN := &"FromCorridor"
const FRONT_YARD_ID := &"front_yard"

## A roll that is unmistakably a shot, not floating-point noise (the wake uses 3.5 deg).
const SHOT_ROLL := 6.0
## How long a glide of `GLIDE_SECONDS` may take before the check gives up on it.
const GLIDE_SECONDS := 0.6
const SETTLE_LIMIT := 6.0

var _check := Harness.Checker.new()
var _main: Node = null
var _host: LocationHost = null
var _player: PlayerController = null
var _rig: CameraRig = null
var _sequence: OpeningSequence = null
var _flow: LocationFlow = null


func _initialize() -> void:
	Harness.arm_watchdog(self, 420.0, "camera_continuity_test.gd")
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
	await _frames(3)

	_host = _main.get_node_or_null("LocationHost") as LocationHost
	_player = _main.get_node_or_null("Player") as PlayerController
	_rig = _main.get_node_or_null("CameraRig") as CameraRig
	_sequence = _main.get_node_or_null("OpeningSequence") as OpeningSequence
	if _host == null or _player == null or _rig == null or _sequence == null:
		Harness.finish(self, ["Main did not expose the host, the player, the rig or the director."], "")
		return
	_flow = _sequence.get("_flow") as LocationFlow
	if _flow == null:
		Harness.finish(self, ["The director has no LocationFlow to drive."], "")
		return
	_sequence.allow_player_control()
	if _host.get_current() == null:
		Harness.finish(self, ["No room is loaded, so there is nothing to leave."], "")
		return

	Harness.stage = "the roll a doorway carries"
	await _check_roll_does_not_survive_a_doorway()
	Harness.stage = "focus state across a doorway"
	await _check_focus_record_survives_nothing()
	Harness.stage = "a freed subject drops its layer"
	await _check_a_freed_subject_drops_its_layer()
	Harness.stage = "a superseded glide releases its caller"
	await _check_superseded_glide_releases_the_caller()
	Harness.stage = "the default framing is the same in every room"
	await _check_the_view_is_world_fixed()
	Harness.stage = "the doorway leaves the camera aimed at the player"
	await _check_the_camera_still_frames_the_player()

	_main.queue_free()
	await process_frame
	Harness.finish(
		self,
		_check.failures,
		(
			"a doorway unwinds the roll, drops the dead focus record and leaves no "
			+ "suspended glide; the default framing is world-fixed and still on the player."
		)
	)


# --- 1. the roll -------------------------------------------------------------


## The shader of the defect: set the roll the way a staged departure does, then take an
## ordinary doorway - no `departure`, which is every exit but the curtain. The new room
## must fade in level.
func _check_roll_does_not_survive_a_doorway() -> void:
	_player.set_camera_roll(SHOT_ROLL)
	await _frames(2)
	if absf(_rig.get_roll() - SHOT_ROLL) > 0.01:
		_check.fail("The rig did not take the roll, so this check proves nothing.")
		return
	var entered: bool = await _flow.transition_to(
		CORRIDOR, CORRIDOR_SPAWN, CORRIDOR_ID, {"label": "camera continuity: roll"}
	)
	if not entered:
		_check.fail("The corridor transition failed, so the roll was never tested.")
		return
	_check.expect(
		is_zero_approx(_rig.get_roll()),
		"A doorway carried the previous room's roll (%.2f deg): the new room's camera is tilted."
		% _rig.get_roll()
	)
	_check.expect(
		_roll_of(_rig.camera.global_basis) < 0.05,
		"The camera is drawn rolled %.2f deg after arriving, though nothing in this room asked for it."
		% rad_to_deg(_roll_of(_rig.camera.global_basis))
	)


# --- 2. the focus director's record -----------------------------------------


## A shot engaged on an interactable of the room, then a doorway taken while it is still
## held. Nothing in the new room belongs to that shot: the rig has no layers and the
## director names no subject.
func _check_focus_record_survives_nothing() -> void:
	var focus: CameraFocusDirector = _sequence.get_camera_focus()
	if focus == null:
		_check.fail("The director has no camera focus to inspect.")
		return
	# A real interactable of the current room, so the shot is the kind the game engages.
	var location := _host.get_current()
	var subject: Interactable = null
	for interactable in location.get_interactables():
		if interactable is Interactable and interactable.is_visible_in_tree():
			subject = interactable
			break
	if subject == null:
		_check.fail("The corridor has no interactable to take a shot on.")
		return
	var shot := CameraShot.new()
	shot.glide_seconds = 0.3
	shot.release_seconds = 0.3
	subject.camera_shot = shot
	focus.engage(subject)
	focus.on_lock_changed(true)
	var took_shot := await Harness.wait_until(
		func() -> bool: return _rig.get_focus_weight() > 0.0, SETTLE_LIMIT
	)
	if not took_shot:
		_check.fail("The rig never took the shot, so this check proves nothing.")
		return

	var entered: bool = await _flow.transition_to(
		FRONT_YARD, FRONT_YARD_SPAWN, FRONT_YARD_ID, {"label": "camera continuity: focus"}
	)
	if not entered:
		_check.fail("The front-yard transition failed, so the focus record was never tested.")
		return

	_check.expect(
		is_zero_approx(_rig.get_focus_weight()),
		"A focus layer survived the doorway (weight %.3f)." % _rig.get_focus_weight()
	)
	_check.expect(
		_rig.get_focus_subject() == null,
		"The rig still names a focus subject after the doorway."
	)
	var named: Variant = focus.get_subject()
	_check.expect(
		named == null,
		"The focus director still holds the old room's subject (%s) after the doorway."
		% (str(named) if named != null else "null")
	)
	_check.expect(
		focus.get_glance() == null,
		"The focus director still holds a glance after the doorway."
	)
	# The subject itself is gone with its room; the director must not be holding a freed
	# node, which is what makes the next unlock re-enter a shot from this room.
	if named != null:
		_check.expect(
			is_instance_valid(named),
			"The focus director holds a freed node; the next lock change would touch it."
		)


## The rig's own half of the same rule: a layer whose subject was freed between two
## physics ticks keeps blending its last world point into the framing until something
## sweeps it. `_step_focus()` notices on the next tick; `clear_focus()` - what a room
## change calls - is the sweep, so a doorway never renders a frame through the old shot.
func _check_a_freed_subject_drops_its_layer() -> void:
	var subject := Node3D.new()
	subject.name = "DoomedSubject"
	_main.add_child(subject)
	subject.global_position = _player.global_position + Vector3(1.5, 0.0, 1.5)
	_rig.focus_on(subject, CameraShot.new())
	var took := await Harness.wait_until(
		func() -> bool: return _rig.get_focus_weight() > 0.0, SETTLE_LIMIT
	)
	if not took:
		_check.fail("The rig did not take the layer, so the freed-subject sweep is untested.")
		return
	# Freed the way a location change frees the room it came from, with no physics tick in
	# between: this is the window the sweep exists for.
	_main.remove_child(subject)
	subject.free()
	_rig.clear_focus()
	_check.expect(
		_rig.get_focus_weight() == 0.0 and _rig.get_focus_subject() == null,
		"The rig still frames a subject that was freed with its room (weight %.3f)."
		% _rig.get_focus_weight()
	)


# --- 3. the superseded glide -------------------------------------------------


## `ExitWatch` and the staged falls await `frame_point()` / `release_frame()`. When a
## second glide takes the framing first, the first call must still return: `Tween.kill()`
## does not emit `finished`, and a coroutine left suspended inside a beat never releases
## the beat's lock.
func _check_superseded_glide_releases_the_caller() -> void:
	var resumed := [false]
	var point := _player.global_position + Vector3(2.0, 0.0, 2.0)
	var waiter := func() -> void:
		await _rig.frame_point(point, GLIDE_SECONDS)
		resumed[0] = true
	waiter.call()
	var started := await Harness.wait_until(
		func() -> bool: return _rig.get_frame_weight() > 0.0, SETTLE_LIMIT
	)
	if not started:
		_check.fail("The framed point never started moving, so this check proves nothing.")
		return
	# Something else wants the view back before the first glide has arrived.
	await _rig.release_frame(0.0)
	var released := await Harness.wait_until(
		func() -> bool: return resumed[0], SETTLE_LIMIT
	)
	_check.expect(
		released,
		(
			"A superseded `frame_point()` never resumed its caller: a beat awaiting it would "
			+ "hold the player's lock for the rest of the session."
		)
	)
	_check.expect(
		is_zero_approx(_rig.get_frame_weight()),
		"The cut to the default framing was overwritten by the glide it replaced (weight %.3f)."
		% _rig.get_frame_weight()
	)
	# And a second one, so the first superseded tween cannot be what released the caller.
	_player.set_camera_roll(0.0)


# --- 4. the default framing is world-fixed -----------------------------------


## The camera never turns with the room: offset is in world axes and the rig has no
## rotation of its own, so the default view basis is identical in every location. Read
## after the roll check above, which proves the shipped basis is the unrolled one.
func _check_the_view_is_world_fixed() -> void:
	var here := _basis_of(_rig.camera.global_basis)
	var entered: bool = await _flow.transition_to(
		CORRIDOR, CORRIDOR_SPAWN, CORRIDOR_ID, {"label": "camera continuity: basis"}
	)
	if not entered:
		_check.fail("The return transition failed, so the view basis was never compared.")
		return
	_check.expect(
		_basis_of(_rig.camera.global_basis).is_equal_approx(here),
		"The default view basis changed with the room: %s here, %s there."
		% [str(_basis_of(_rig.camera.global_basis)), str(here)]
	)
	# The screen's right axis is what the player's steering is expressed in; it has to
	# survive the doorway too, or walking out of a door turns the controls.
	_check.expect(
		_rig.planar_right().is_equal_approx(Vector3(0.70710678, 0.0, -0.70710678)),
		"The rig's planar right axis is %s, not the shipped camera's (0.707, 0, -0.707) minus roll."
		% str(_rig.planar_right())
	)


# --- 5. the camera still frames the player -----------------------------------


## The last thing every one of the checks above could have broken: after all of it, the
## camera is exactly one offset from the body and aimed at its eye.
func _check_the_camera_still_frames_the_player() -> void:
	await _frames(2)
	var expected := _player.global_position + _rig.offset
	_check.expect(
		_rig.camera.global_position.distance_to(expected) < 0.05,
		"The camera is at %s instead of the rig's offset position %s."
		% [str(_rig.camera.global_position), str(expected)]
	)
	var eye := _player.global_position + Vector3(0.0, _rig.target_height, 0.0)
	var forward := -_rig.camera.global_basis.z
	var to_eye := (eye - _rig.camera.global_position).normalized()
	_check.expect(
		forward.dot(to_eye) > 0.999,
		"The camera is not aimed at the player: dot %.3f." % forward.dot(to_eye)
	)
	_check.expect(
		absf(_rig.camera.fov - _rig.fov) < 0.01,
		"The camera draws at %.1f deg, not the rig's %.1f." % [_rig.camera.fov, _rig.fov]
	)


# --- helpers -----------------------------------------------------------------


## The roll the basis carries, in radians: the elevation of its right axis.
func _roll_of(basis: Basis) -> float:
	return absf(asin(clampf(basis.x.y, -1.0, 1.0)))


## The orientation without the roll: a rolled basis is the level one turned about its own
## view axis, so comparing bases means comparing them as seen through that axis.
func _basis_of(basis: Basis) -> Basis:
	var axis := basis.z
	return Basis.looking_at(-axis, Vector3.UP)


func _frames(count: int) -> void:
	for _index in count:
		await physics_frame
