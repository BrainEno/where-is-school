extends SceneTree
## Pointer targeting, the hover cue, and the promise that E uses what the cue shows.
##
## Two ways of choosing a target now exist, so the interesting question is not "does
## the pointer work" but "what wins, and does the highlight agree". The rules this
## test pins down:
##
## 1. the pointer wins over facing when it is over something in reach;
## 2. when the pointer is over nothing, facing decides again immediately;
## 3. a pointer pick that would replace a different target must hold still for a
##    frame first, which is what stops the prompt blinking at a prop's edge;
## 4. exactly one interactable is highlighted, and it is the one
##    `get_current_target()` returns;
## 5. activating that target reports the same object — the cue cannot show one thing
##    and the key use another;
## 6. the pointer obeys the same reach limit as facing.
## 7. (ENTRY-002) no highlight crosses a location transition: the old room's target and
##    the outline overlay let go within the first frames of the new room;
## 8. (ENTRY-002) a passage lights from both of its doors — the corridor's glass
##    entrance and the front yard's back-inside door point at each other, each lights
##    its own side, and each prompt is its key resolved in the current language.
##
## Most of the geometry is done with two probe interactables built in code and placed
## at known offsets from the player, because a room's real props are wherever the
## level designer put them and screen-space assertions against them are guesses. One
## case uses real classroom props, so the rule is also checked against content. The two
## doorway cases stand the player on a raycast floor beside a real exit and let facing
## (not the pointer) pick it, so they need no authored screen coordinates either.

const Harness = preload("res://tests/test_harness.gd")

const PROBE_SCENE := "res://scenes/interaction/interactable.tscn"
const CORRIDOR_SCENE := "res://scenes/locations/corridor/corridor.tscn"
const FRONT_YARD_SCENE := "res://scenes/locations/front_yard/front_yard.tscn"
const TIMEOUT_SECONDS := 6.0

var _failures: Array[String] = []
var _main: Node = null
var _host: LocationHost = null
var _player: PlayerController = null
var _interaction: InteractionController = null
var _dialogue: DialogueController = null
var _sequence: OpeningSequence = null
var _location: LocationRoot = null
var _activated: Array[StringName] = []
var _probe_front: Interactable = null
var _probe_side: Interactable = null
var _probe_far: Interactable = null
var _facing_target: Interactable = null


func _initialize() -> void:
	Harness.arm_watchdog(self, 150.0, "interaction_hover_test.gd")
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
	_dialogue = _main.get_node_or_null("DialogueController") as DialogueController
	_sequence = _main.get_node_or_null("OpeningSequence") as OpeningSequence
	if _player != null:
		_interaction = _player.get_node_or_null("InteractionController") as InteractionController
	if _host == null or _player == null or _interaction == null or _dialogue == null:
		Harness.finish(self, ["Main did not expose the nodes this test needs."], "")
		return
	_interaction.activation_requested.connect(_on_activation)
	if _sequence != null:
		# No authored beats run in this test, so control is handed over by hand.
		_sequence.allow_player_control()
	Engine.time_scale = 4.0
	await _frames(4)

	_location = _host.get_current()
	if _location == null:
		Harness.finish(self, ["The classroom is not loaded."], "")
		return

	await _place_probes()
	await _check_facing_without_a_pointer()
	await _check_pointer_beats_facing()
	await _check_pointer_leaves_and_facing_returns()
	await _check_flicker_hold()
	await _check_activation_matches_the_cue()
	await _check_out_of_reach_is_not_a_target()
	# The synthetic far probe is intentionally out of reach from its setup origin, but the
	# real classroom door test teleports near that coordinate. Remove fixtures before
	# switching from synthetic geometry to authored props.
	_free_probes()
	await _physics_frames(2)
	await _check_real_prop()
	await _check_highlight_does_not_cross_a_transition()
	await _check_both_sides_of_a_doorway_highlight()
	_interaction.mouse_targeting = true

	Harness.finish(
		self, _failures,
		"the pointer, the facing fallback, the cue, and E all name the same object, no "
		+ "highlight crosses a transition, and both sides of a doorway light up."
	)


# --- setup ------------------------------------------------------------------


## Three probes at known offsets: one straight ahead, one to the right, one out of
## reach. They use a real inspection id only so that activating them is a legal
## request; this test never reads what they say.
func _place_probes() -> void:
	_player.teleport(Transform3D(Basis.IDENTITY, Vector3(0.0, 0.0, 0.6)))
	await _physics_frames(2)
	var origin := _player.global_position
	_probe_front = _make_probe(&"test_probe_front", origin + Vector3(0.0, 0.9, -1.2))
	_probe_side = _make_probe(&"test_probe_side", origin + Vector3(1.2, 0.9, 0.1))
	_probe_far = _make_probe(&"test_probe_far", origin + Vector3(3.6, 0.9, -3.8))
	await _physics_frames(4)


func _make_probe(interact_id: StringName, position: Vector3) -> Interactable:
	var packed: PackedScene = load(PROBE_SCENE)
	var probe := packed.instantiate() as Interactable
	probe.name = String(interact_id)
	probe.interact_id = interact_id
	probe.prompt_text = "Probe"
	probe.inspection_id = &"classroom_own_desk"
	probe.radius = 0.6
	_location.add_child(probe)
	probe.global_position = position
	return probe


func _free_probes() -> void:
	for probe: Interactable in [_probe_front, _probe_side, _probe_far]:
		if probe != null and is_instance_valid(probe):
			probe.queue_free()


# --- cases ------------------------------------------------------------------


## With the pointer out of the picture, the old rule still decides. This test does
## not try to predict which prop the room offers — it records what facing chose, and
## every later assertion is relative to that. Predicting it would be a guess about
## the level layout, not a statement about the rule.
func _check_facing_without_a_pointer() -> void:
	_interaction.mouse_targeting = false
	await _physics_frames(4)
	_facing_target = _interaction.get_current_target()
	if _facing_target == null:
		_failures.append("Facing alone chose nothing in an occupied room.")
		return
	if _interaction.get_highlighted() != _facing_target:
		_failures.append("The facing target is not the highlighted object.")
	if _facing_target == _probe_side:
		_failures.append("The side probe was chosen by facing; the test cannot tell the two rules apart.")
	_interaction.mouse_targeting = true
	await _physics_frames(2)


func _check_pointer_beats_facing() -> void:
	_interaction.set_mouse_override(_screen_position_of(_probe_side))
	await _physics_frames(4)
	var target := _interaction.get_current_target()
	if target != _probe_side:
		_failures.append(
			"With the pointer on the side probe the target was '%s', not the probe." % _name_of(target)
		)
		return
	if _interaction.get_highlighted() != _probe_side:
		_failures.append("The highlighted object is not the pointer's target.")
	if not _probe_side.is_highlighted():
		_failures.append("The pointer's target did not light up.")
	if _probe_front.is_highlighted():
		_failures.append("The object the player faces stayed lit while the pointer was elsewhere.")
	if _count_highlighted() != 1:
		_failures.append("%d objects are highlighted at once." % _count_highlighted())


func _check_pointer_leaves_and_facing_returns() -> void:
	# A corner of the screen with nothing in it: the pointer releases its claim at
	# once, and facing decides again without another frame of hesitation.
	_interaction.set_mouse_override(Vector2(2.0, 2.0))
	await _physics_frames(3)
	var target := _interaction.get_current_target()
	if target != _facing_target:
		_failures.append("With the pointer off everything, facing did not decide (got '%s')." % _name_of(target))
	if _count_highlighted() != 1:
		_failures.append("After releasing the pointer, %d objects are lit." % _count_highlighted())


## A pointer pick that would replace a different target is held for one frame. Both
## halves matter: not adopted immediately, adopted once the hold is over.
func _check_flicker_hold() -> void:
	if _interaction.get_current_target() != _facing_target:
		_failures.append("The flicker check did not start from the facing target.")
		return
	_interaction.set_mouse_override(_screen_position_of(_probe_side))
	await _physics_frames(1)
	if _interaction.get_current_target() != _facing_target:
		_failures.append("A pointer pick was adopted without its one-frame hold.")
	await _physics_frames(3)
	if _interaction.get_current_target() != _probe_side:
		_failures.append("A pointer pick was never adopted after its hold.")


func _check_activation_matches_the_cue() -> void:
	var target := _interaction.get_current_target()
	var highlighted := _interaction.get_highlighted()
	if target == null:
		_failures.append("There was nothing to activate in the pointer check.")
		return
	_activated.clear()
	_interaction.request_activation(target)
	await _frames(2)
	if _activated.is_empty():
		_failures.append("Activating the current target emitted nothing.")
	elif _activated[0] != target.interact_id:
		_failures.append("E activated '%s' while the cue showed '%s'." % [
			String(_activated[0]), String(target.interact_id)
		])
	if highlighted != target:
		_failures.append("Activation used a different object than the highlighted one.")
	await _settle()


func _check_out_of_reach_is_not_a_target() -> void:
	_interaction.set_mouse_override(Vector2(2.0, 2.0))
	await _physics_frames(3)
	var hit := _interaction.get_target_at_screen_position(_screen_position_of(_probe_far))
	if hit == _probe_far:
		_failures.append("The pointer selected a probe %.1f m away, beyond the reach limit." % _probe_far.global_position.distance_to(_player.global_position))


## The same rule against real content: face the actual classroom door from within reach,
## then move to the timetable's south-wall viewpoint and point at the paper. The room grew
## around the original test coordinates, so the door and sheet are now checked from their
## authored locations rather than from the old, out-of-reach door position.
func _check_real_prop() -> void:
	var mouse_targeting := _interaction.mouse_targeting
	_interaction.mouse_targeting = false
	var door := _location.find_interactable(&"classroom_door")
	var sheet := _location.find_interactable(&"timetable")
	if door == null or sheet == null:
		_failures.append("The classroom lost the door or the timetable.")
		_interaction.mouse_targeting = mouse_targeting
		return
	# The front door is in the east wall (issue #159): stand in front of it, facing +x.
	_player.teleport(
		Transform3D(Basis(Vector3.UP, deg_to_rad(-90.0)), Vector3(5.6, 0, -3.55))
	)
	await _physics_frames(4)
	if _interaction.get_current_target() != door:
		_failures.append(
			"Facing the door did not target it (got '%s'; player at %s, door seen by the camera: %s)."
			% [
				_name_of(_interaction.get_current_target()), str(_player.global_position),
				str(_interaction.is_seen_by_camera(door))
			]
		)
		_interaction.mouse_targeting = mouse_targeting
		return
	_interaction.mouse_targeting = mouse_targeting
	# The south wall is closest to the camera's diagonal view from this side of the sheet;
	# the facing ray fades it while the player's eye and the cursor both look at the paper.
	var sheet_spot := Vector3(1.6, 0, 4.0)
	var to_sheet := sheet.global_position - sheet_spot
	var sheet_yaw := atan2(-to_sheet.x, -to_sheet.z)
	_player.teleport(Transform3D(Basis(Vector3.UP, sheet_yaw), sheet_spot))
	await _physics_frames(8)
	_interaction.set_mouse_override(_screen_position_of_drawn(sheet))
	await _physics_frames(4)
	var target := _interaction.get_current_target()
	if target != sheet:
		_failures.append("Pointing at the timetable did not target it (got '%s')." % _name_of(target))
	if _count_highlighted() != 1:
		_failures.append("With a real prop under the pointer, %d objects are lit." % _count_highlighted())
	_interaction.clear_mouse_override()


# --- ENTRY-002: doorway highlights across the transition ----------------------


## Nothing the old room lit may survive the move. The classroom door is targeted and
## lit, the location changes under it, and a physics frame later the controller and the
## outline overlay may only be holding things the new room owns — a dangling highlight
## from the previous room is the residual this case refuses.
func _check_highlight_does_not_cross_a_transition() -> void:
	Harness.stage = "highlight across a transition"
	_interaction.mouse_targeting = false
	var door := _location.find_interactable(&"classroom_door")
	if door == null:
		_failures.append("The classroom door is gone; the residual case cannot start.")
		return
	await _face_exit_through(door, &"FromCorridor")
	await Harness.wait_until(
		func() -> bool: return _interaction.get_current_target() == door, 1.5
	)
	if _interaction.get_current_target() != door or not door.is_highlighted():
		_failures.append(
			"Facing the classroom door did not light it (target '%s')."
			% _name_of(_interaction.get_current_target())
		)
		return
	var overlay := OutlineOverlay.for_node(_player)
	if overlay == null:
		_failures.append("The lit door found no outline overlay to claim.")
		return
	# The outline fades in over a few frames; `is_active()` needs a non-zero opacity,
	# so wait for the claim rather than sampling the frame the cue was revealed on.
	if not await Harness.wait_until(func() -> bool: return overlay.is_active(), 1.5):
		_failures.append("The lit door never claimed the outline overlay.")
		return
	if not _host.load_location(CORRIDOR_SCENE, &"FromClassroom", _player, &"corridor"):
		_failures.append("Entering the corridor failed; the residual case cannot run.")
		return
	_location = _host.get_current()
	# Wait for the controller to notice the room changed: the old room's target must be
	# gone from both the controller and the overlay within a moment of the new room's
	# first frames (interaction_controller drops dead references every physics step).
	await Harness.wait_until(
		func() -> bool:
			var live := _interaction.get_highlighted()
			return live == null or _location.is_ancestor_of(live),
		1.5
	)
	var held := _interaction.get_highlighted()
	if held != null and not _location.is_ancestor_of(held):
		_failures.append(
			"The corridor arrival still highlights '%s' from the classroom."
			% _name_of(held)
		)
	var target := _interaction.get_current_target()
	if target != null and not _location.is_ancestor_of(target):
		_failures.append(
			"The corridor arrival still targets the classroom's '%s'." % _name_of(target)
		)
	for mesh in overlay.get_meshes():
		if not is_instance_valid(mesh) or not _location.is_ancestor_of(mesh):
			_failures.append(
				"The outline overlay still draws '%s' after the room changed."
				% (String(mesh.name) if is_instance_valid(mesh) else "<freed mesh>")
			)


## ENTRY-002, bidirectional: one passage, two doors — the corridor's glass entrance and
## the front yard's back-inside door point at each other, and each side lights its own
## door from its own room, with the prompt the language on screen promises.
func _check_both_sides_of_a_doorway_highlight() -> void:
	Harness.stage = "bidirectional doorway highlights"
	# Side one, in the corridor the last case just entered.
	var out_door := _location.find_interactable(&"teaching_entrance_to_street")
	if out_door == null:
		_failures.append("The corridor's entrance to the street is gone.")
		return
	var out_destination: StringName = out_door.destination_id
	var out_outline := out_door.outline_paths.size()
	await _face_exit_through(out_door, &"FromClassroom")
	await Harness.wait_until(
		func() -> bool: return _interaction.get_current_target() == out_door, 1.5
	)
	if _interaction.get_current_target() != out_door or not out_door.is_highlighted():
		_failures.append(
			"The corridor side of the passage did not light (target '%s')."
			% _name_of(_interaction.get_current_target())
		)
	elif _count_highlighted() != 1:
		_failures.append(
			"The corridor passage lit %d objects at once." % _count_highlighted()
		)
	else:
		_prompt_matches_its_key(out_door)
	# Cross the passage. The return door must light from this side just as well.
	if not _host.load_location(FRONT_YARD_SCENE, &"FromCorridor", _player, &"front_yard"):
		_failures.append("Crossing to the front yard failed; the pair case cannot finish.")
		return
	_location = _host.get_current()
	await Harness.wait_until(
		func() -> bool:
			var live := _interaction.get_highlighted()
			return live == null or _location.is_ancestor_of(live),
		1.5
	)
	var back_door := _location.find_interactable(&"front_yard_back_inside")
	if back_door == null:
		_failures.append("The front yard's back-inside door is gone.")
		return
	await _face_exit_through(back_door, &"FromCorridor")
	await Harness.wait_until(
		func() -> bool: return _interaction.get_current_target() == back_door, 1.5
	)
	if _interaction.get_current_target() != back_door or not back_door.is_highlighted():
		_failures.append(
			"The yard side of the passage did not light (target '%s')."
			% _name_of(_interaction.get_current_target())
		)
	elif _count_highlighted() != 1:
		_failures.append(
			"The yard passage lit %d objects at once." % _count_highlighted()
		)
	else:
		_prompt_matches_its_key(back_door)
	# The two doors really are one passage, and both draw an outline to hover.
	if out_destination != &"front_yard" or back_door.destination_id != &"corridor":
		_failures.append(
			"The passage is not symmetric: corridor→%s, yard→%s."
			% [String(out_destination), String(back_door.destination_id)]
		)
	if out_outline == 0 or back_door.outline_paths.is_empty():
		_failures.append(
			"A door of the passage has no outline_paths (%d on the corridor side)."
			% out_outline
		)


## The prompt over a door is its prompt key resolved in the language on screen — the
## cue, the HUD and the locale cannot drift apart.
func _prompt_matches_its_key(exit: Interactable) -> bool:
	var shown := _dialogue.get_interact_prompt(exit)
	var expected := L10n.t(String(exit.prompt_key))
	if shown.is_empty() or shown != expected:
		_failures.append(
			"%s shows prompt '%s', not its key '%s' ('%s')."
			% [String(exit.interact_id), shown, String(exit.prompt_key), expected]
		)
		return false
	return true


## Stand on the room side of `exit` and face it, so facing (not the pointer) picks it.
## The room side is the direction from the door towards the spawn arrivals use for this
## room: a door you can arrive through opens towards the room it serves. The floor under
## the standing spot is found by a downward ray, so a door on a lower landing (the
## corridor's west glass entrance) still gets a walkable footing.
func _face_exit_through(exit: Interactable, arrival_spawn: StringName) -> void:
	var into := Vector3.RIGHT
	var spawn := _location.get_spawn(arrival_spawn)
	if spawn != null:
		into = Vector3(
			spawn.global_position.x - exit.global_position.x,
			0.0,
			spawn.global_position.z - exit.global_position.z
		)
		if into.length_squared() < 0.04:
			into = Vector3.RIGHT
		else:
			into = into.normalized()
	var near := Vector3(
		exit.global_position.x + into.x * 1.6, exit.global_position.y,
		exit.global_position.z + into.z * 1.6
	)
	var floor_y := _floor_below(near, exit.global_position.y)
	var stand := Vector3(near.x, floor_y, near.z)
	var to_door := exit.global_position - stand
	var yaw := atan2(-to_door.x, -to_door.z)
	_player.teleport(Transform3D(Basis(Vector3.UP, yaw), stand))


## The walkable height at `point`'s column, raycast from `from_y` downwards; the
## caller's estimate is the fallback when nothing is under the point.
func _floor_below(point: Vector3, from_y: float) -> float:
	var space := _player.get_world_3d().direct_space_state
	var hit := space.intersect_ray(
		PhysicsRayQueryParameters3D.create(
			Vector3(point.x, from_y + 1.0, point.z),
			Vector3(point.x, from_y - 8.0, point.z)
		)
	)
	if hit.is_empty():
		return from_y - 1.35
	return (hit["position"] as Vector3).y


# --- helpers ----------------------------------------------------------------


func _screen_position_of(interactable: Interactable) -> Vector2:
	var camera := _player.get_viewport().get_camera_3d()
	if camera == null:
		_failures.append("There is no current camera to project through.")
		return Vector2.ZERO
	return camera.unproject_position(interactable.global_position)


## The middle of what the object's outline traces, on screen: where a player points.
func _screen_position_of_drawn(interactable: Interactable) -> Vector2:
	var meshes := interactable.get_outline_meshes()
	if meshes.is_empty():
		return _screen_position_of(interactable)
	var bounds := meshes[0].global_transform * meshes[0].get_aabb()
	for mesh in meshes:
		bounds = bounds.merge(mesh.global_transform * mesh.get_aabb())
	var camera := _player.get_viewport().get_camera_3d()
	if camera == null:
		_failures.append("There is no current camera to project through.")
		return Vector2.ZERO
	return camera.unproject_position(bounds.get_center())


func _count_highlighted() -> int:
	var count := 0
	for interactable: Interactable in _location.get_interactables():
		if interactable.is_highlighted():
			count += 1
	return count


func _name_of(interactable: Interactable) -> String:
	return String(interactable.interact_id) if interactable != null else "<nothing>"


func _on_activation(interactable: Interactable) -> void:
	_activated.append(interactable.interact_id)


func _frames(count: int) -> void:
	for _index in count:
		await process_frame


func _physics_frames(count: int) -> void:
	for _index in count:
		await physics_frame


func _settle() -> void:
	var started := Time.get_ticks_msec()
	while _dialogue.is_busy():
		if _dialogue.has_pending_choices():
			_dialogue.select_choice(0)
		else:
			_dialogue.advance_presentation()
		await process_frame
		if Time.get_ticks_msec() - started > int(TIMEOUT_SECONDS * 1000.0):
			return
