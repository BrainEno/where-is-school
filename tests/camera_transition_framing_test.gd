extends SceneTree
## A location change starts on the default framing.
##
## The rig owns three things that belong to the room it was in: a framed point
## (`frame_point`, used by `ExitWatch` at a blocked door), one focus layer per
## engaged shot (`focus_on`, used by an interaction that carries a `CameraShot`),
## and the roll. `LocationFlow._stand_player_up()` cleared them - but only for a
## transition that posed a `departure`, and the classroom's curtain fall is the
## only one in the game that does. Every ordinary doorway left the rig's framing
## alone, so a shot still gliding out (`release_seconds`, 0.8 s by default) kept
## pulling the new room's camera towards a point in the room the player had just
## left. The rule the code already states - "a shot belongs to the room it was
## taken in" - was not kept on the path most transitions take.
##
## This drives a real doorway through the real flow with the rig in a dirty state
## and checks the new room starts on the default framing.

const Harness = preload("res://tests/test_harness.gd")

const CORRIDOR := "res://scenes/locations/corridor/corridor.tscn"
const CORRIDOR_SPAWN := &"FromClassroom"
const CORRIDOR_ID := &"corridor"

## How long the rig may take to glide into the shot this test puts it in.
const FOCUS_SETTLE_SECONDS := 3.0

var _failures: Array[String] = []
var _main: Node = null
var _host: LocationHost = null
var _player: PlayerController = null
var _rig: CameraRig = null
var _sequence: OpeningSequence = null


func _initialize() -> void:
	Harness.arm_watchdog(self, 240.0, "camera_transition_framing_test.gd")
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
		Harness.finish(
			self, ["Main did not expose the host, the player, the rig or the director."], ""
		)
		return
	_sequence.allow_player_control()

	Harness.stage = "framing across a doorway"
	await _check_framing_does_not_survive_a_doorway()

	Harness.finish(
		self, _failures, "a location change starts on the default framing."
	)


## Puts the rig in the state a shot leaves it in - a framed point and a focus
## layer - then walks through an ordinary doorway and checks that neither
## survives the change of room.
func _check_framing_does_not_survive_a_doorway() -> void:
	var flow: LocationFlow = _sequence.get("_flow") as LocationFlow
	if flow == null:
		_failures.append("The director has no LocationFlow to drive.")
		return
	if _host.get_current() == null:
		_failures.append("No room is loaded, so there is nothing to leave.")
		return

	# A subject for the shot: a plain node standing in the room, so the focus
	# layer counts as live and the rig really glides towards it.
	var subject := Node3D.new()
	subject.name = "FramingSubject"
	_main.add_child(subject)
	subject.global_position = _player.global_position + Vector3(2.0, 0.0, 2.0)

	_rig.focus_on(subject, CameraShot.new())
	_rig.frame_point(subject.global_position, 0.0)
	var focused := await Harness.wait_until(
		func() -> bool: return _rig.get_focus_weight() > 0.0, FOCUS_SETTLE_SECONDS
	)
	if not focused:
		_failures.append("The rig never took the focus layer, so this check proves nothing.")
	if _rig.get_frame_weight() <= 0.0:
		_failures.append("The rig never took the framed point, so this check proves nothing.")
	var dirty_focus := _rig.get_focus_weight()
	var dirty_frame := _rig.get_frame_weight()

	# An ordinary doorway: no `departure`, nothing posed, the plain path.
	var entered: bool = await flow.transition_to(
		CORRIDOR, CORRIDOR_SPAWN, CORRIDOR_ID, {"label": "the framing contract"}
	)
	if not entered:
		_failures.append("The corridor transition failed, so the framing was never tested.")
		subject.queue_free()
		return

	if _rig.get_frame_weight() > 0.0:
		_failures.append(
			"The framed point survived the location change (weight %.3f, was %.3f)."
			% [_rig.get_frame_weight(), dirty_frame]
		)
	if _rig.get_focus_weight() > 0.0:
		_failures.append(
			"A focus layer survived the location change (weight %.3f, was %.3f)."
			% [_rig.get_focus_weight(), dirty_focus]
		)
	if _rig.get_focus_subject() != null:
		_failures.append("The rig still names a focus subject after the location change.")
	subject.queue_free()


func _physics_frames(count: int) -> void:
	for _index in count:
		await physics_frame
