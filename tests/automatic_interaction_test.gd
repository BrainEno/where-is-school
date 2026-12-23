extends SceneTree
## Clicking an object: walk to it, then use it — the same way E does.
##
## What this pins down:
##
## 1. clicking a person out of reach walks the character over and then starts the
##    conversation, once, through `InteractionController.activation_requested`;
## 2. clicking something already within reach activates it at once, without a step;
## 3. clicking an inspectable prop opens its inspection and nothing else;
## 4. clicking an exit performs the normal transition, story routing included;
## 5. a target that is disabled or freed while the character walks is *not* activated,
##    and the walk ends instead of continuing forever;
## 6. E still works and reaches the same activation path;
## 7. a ground click moves and never activates anything;
## 8. activating once means once: no repeat on the frames after arrival;
## 9. an approach the body physically cannot finish - boxed in by walls only physics
##    knows about, so the map keeps offering a route - ends after the one re-route the walk
##    is allowed: the target is abandoned exactly once, never activated, the cue goes, and
##    the next click on it starts a fresh approach that works (#145);
## 10. taking control away, or a movement key, ends an approach the same way.
##
## The classroom is used for the person and the props, because it is the room with a
## talk target, an inspectable sheet, and a door in one place.

const Harness = preload("res://tests/test_harness.gd")

const CLASSROOM := "res://scenes/locations/classroom/classroom.tscn"
const STREET := "res://scenes/locations/street/street.tscn"
const FRONT_YARD := "res://scenes/locations/front_yard/front_yard.tscn"
const NORTH_GROVE := "res://scenes/locations/north_grove/north_grove.tscn"
const PROBE_SCENE := "res://scenes/interaction/interactable.tscn"
## Collided with by the player (mask 5), read by neither the navigation bake (25), the
## interaction occluders (9) nor the click ground ray (1). See `navigation_test.gd`.
const PHYSICS_ONLY_LAYER := 4

var _failures: Array[String] = []
var _main: Node = null
var _host: LocationHost = null
var _player: PlayerController = null
var _interaction: InteractionController = null
var _dialogue: DialogueController = null
var _sequence: OpeningSequence = null
var _navigator: PointerNavigator = null
var _location: LocationRoot = null
var _activations: Array[StringName] = []
var _approaches_activated: Array[StringName] = []
var _approaches_abandoned: Array[StringName] = []
var _paths_cancelled := 0
var _paths_finished := 0
var _paths_rerouted := 0


func _initialize() -> void:
	Harness.arm_watchdog(self, 260.0, "automatic_interaction_test.gd")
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
	await _frames(2)

	_host = _main.get_node_or_null("LocationHost") as LocationHost
	_player = _main.get_node_or_null("Player") as PlayerController
	_dialogue = _main.get_node_or_null("DialogueController") as DialogueController
	_sequence = _main.get_node_or_null("OpeningSequence") as OpeningSequence
	if _player != null:
		_interaction = _player.get_node_or_null("InteractionController") as InteractionController
		_navigator = _player.get_node_or_null("PointerNavigator") as PointerNavigator
	if _host == null or _player == null or _interaction == null or _dialogue == null:
		Harness.finish(self, ["Main did not expose the nodes this test needs."], "")
		return
	if _navigator == null:
		Harness.finish(self, ["The player has no pointer navigator."], "")
		return
	if _sequence != null:
		_sequence.allow_player_control()

	# The passive inner voice can open its own conversation at any time, which would
	# lock the player mid-walk and make these timings a race. It is switched off here;
	# it has its own test.
	var voice := _main.get_node_or_null("InnerVoiceDirector")
	if voice != null:
		voice.set_process(false)
	_interaction.activation_requested.connect(_on_activation)
	_navigator.approach_activated.connect(_on_approach_activated)
	_navigator.approach_abandoned.connect(_on_approach_abandoned)
	_player.path_cancelled.connect(func() -> void: _paths_cancelled += 1)
	_player.path_finished.connect(func() -> void: _paths_finished += 1)
	if _player.has_signal(&"path_rerouted"):
		_player.connect(&"path_rerouted", func() -> void: _paths_rerouted += 1)
	Engine.time_scale = 4.0
	await _frames(2)

	await _check_click_distant_person()
	await _check_click_in_reach_is_immediate()
	await _check_click_inspectable()
	await _check_click_exit_transitions()
	await _check_click_real_street_stair_exit()
	await _check_street_passage_is_scenery()
	await _check_north_lane_is_the_way()
	await _check_street_north_end_filled()
	await _check_disabled_target_is_not_activated()
	await _check_freed_target_is_not_activated()
	await _check_e_still_works()
	await _check_ground_click_does_not_activate()
	await _check_blocked_approach_is_abandoned()
	await _check_lock_and_keys_end_an_approach()

	Harness.finish(
		self, _failures,
		"a click on a person, a prop or an exit walks there and uses it exactly once, through the same path as E."
	)


# --- cases ------------------------------------------------------------------


## The headline case: the person is across the room, the character walks over, and the
## conversation starts on arrival — once.
func _check_click_distant_person() -> void:
	var location := await _enter(CLASSROOM, &"PlayerStart")
	if location == null:
		return
	var q := _find_interactable(location, &"q_talk")
	if q == null:
		_failures.append("The classroom lost the person to talk to.")
		return
	if not await _stand_far_from(q, 3.2, 4.6):
		_failures.append("Could not find a spot 3-4.6 m from the person with a clear view of it.")
		return
	# The hotspot's sensor radius is not the player's interaction reach. A tiny
	# sensor around the real seated person must still offer a reachable standing spot.
	var old_radius := q.radius
	q.radius = 0.1
	var spot: Variant = _navigator._find_approach_spot(q)
	q.radius = old_radius
	if spot == null or not _interaction.is_in_reach_at(spot, q):
		_failures.append("A small hotspot around the classroom person has no usable approach spot.")
	_activations.clear()
	_approaches_activated.clear()
	var screen := _screen_of(q.global_position)
	if _interaction.get_target_at_screen_position(screen, false) != q:
		_failures.append("Pointing at the person did not resolve to them before the click.")
		return
	_navigator.click_at_screen_position(screen)
	if not _navigator.was_last_click_accepted():
		_failures.append("Clicking the person was refused.")
		return
	if _navigator.get_pending_target() != q:
		_failures.append("Clicking the person did not make them the pending target.")
		return
	if not await _wait_until(func() -> bool: return not _activations.is_empty(), 16.0):
		_failures.append("The character never reached the person to talk to.")
		return
	if _activations.size() != 1:
		_failures.append("The person was activated %d times for one click." % _activations.size())
	if not _activations.is_empty() and _activations[0] != &"q_talk":
		_failures.append("The click activated '%s' instead of the person." % String(_activations[0]))
	if _approaches_activated.size() != 1:
		_failures.append("The approach reported %d activations." % _approaches_activated.size())
	if not _dialogue.is_busy():
		_failures.append("Activating the person did not start a conversation.")
	# Standing still afterwards must not re-trigger the conversation.
	var after := _activations.size()
	await _frames(40)
	if _activations.size() != after:
		_failures.append("The person was activated again while the conversation was open.")
	await _settle_dialogue()
	await _frames(3)


func _check_click_in_reach_is_immediate() -> void:
	var location := await _enter(CLASSROOM, &"PlayerStart")
	if location == null:
		return
	var probe := _make_probe(location, &"probe_near", &"classroom_own_desk")
	probe.radius = 0.6
	if not await _place_clear_of_props(probe, 1.0, 1.8):
		_failures.append("Could not place an in-reach probe with a clear view.")
		_free(probe)
		return
	await _physics_frames(3)
	_activations.clear()
	var screen := _screen_of(probe.global_position)
	if _interaction.get_target_at_screen_position(screen, false) != probe:
		_failures.append("The close probe was not under the click position.")
		_free(probe)
		return
	_navigator.click_at_screen_position(screen)
	if _player.is_path_active():
		_failures.append("Clicking something within reach started a walk instead of using it.")
	if _activations.size() != 1:
		_failures.append("An in-reach click activated %d times." % _activations.size())
	if _navigator.get_pending_target() != null:
		_failures.append("An in-reach click left a pending target behind.")
	_free(probe)
	await _frames(2)
	await _settle_dialogue()


func _check_click_inspectable() -> void:
	var location := await _enter(CLASSROOM, &"PlayerStart")
	if location == null:
		return
	var sheet := _find_interactable(location, &"timetable")
	if sheet == null:
		_failures.append("The classroom lost the timetable sheet.")
		return
	if not await _stand_near(sheet, 1.0, 1.6):
		_failures.append("Could not stand in front of the timetable sheet.")
		return
	_activations.clear()
	var screen := _screen_of(sheet.global_position)
	if _interaction.get_target_at_screen_position(screen, false) != sheet:
		_failures.append("The timetable sheet was not under the click position.")
		return
	_navigator.click_at_screen_position(screen)
	if _activations.size() != 1:
		_failures.append("Clicking the sheet activated %d times." % _activations.size())
	if not await _wait_until(func() -> bool: return _dialogue.is_busy(), 4.0):
		_failures.append("Clicking the sheet opened nothing.")
	await _settle_dialogue()
	await _frames(2)


## The shipped classroom door to the corridor: clicking the visible, authored exit has to
## use the normal approach and transition path, not a synthetic exit in empty space.
func _check_click_exit_transitions() -> void:
	var location := await _enter(CLASSROOM, &"PlayerStart")
	if location == null:
		return
	var exit := _find_interactable(location, &"classroom_door") as LocationExit
	if exit == null:
		_failures.append("The classroom's authored exit is missing.")
		return
	var game_state := root.get_node_or_null(^"GameState")
	if game_state == null:
		_failures.append("GameState is unavailable to open the classroom door for this test.")
		return
	# The opening sequence normally sets this flag after the lesson. The test skips that
	# narrative beat but still exercises the actual exit node and its transition routing.
	game_state.set_flag(StoryFlags.CLASS_DISMISSED, true)
	if not await _stand_near(exit, 1.4, 2.0):
		_failures.append("Could not stand in a visible, reachable spot beside the classroom door.")
		return
	await _check_authored_door_highlight_and_transition(exit)


func _check_authored_door_highlight_and_transition(exit: LocationExit) -> void:
	_activations.clear()
	_approaches_activated.clear()
	var screen := _screen_for_target(exit)
	if screen == Vector2.ZERO:
		_failures.append("The classroom door's visible frame could not be pointed at.")
		return
	_interaction.set_mouse_override(screen)
	await _physics_frames(3)
	if _interaction.get_current_target() != exit or _interaction.get_highlighted() != exit:
		_failures.append("Pointing at the authored classroom door did not highlight that exit.")
		_interaction.clear_mouse_override()
		return
	_interaction.clear_mouse_override()
	if _interaction.get_target_at_screen_position(screen, false) != exit:
		_failures.append("The authored classroom door was not under its click position.")
		return
	_navigator.click_at_screen_position(screen)
	if not _navigator.was_last_click_accepted():
		_failures.append(
			"Clicking the authored classroom door was refused: %s"
			% _navigator.get_last_rejection()
		)
		return
	var entered := await _wait_until(
		func() -> bool:
			var current := _host.get_current()
			return current != null and current.location_id == &"corridor",
		18.0
	)
	if not entered:
		_failures.append("Clicking the authored classroom door did not transition to the corridor.")
		return
	if _activations.size() != 1 or _activations[0] != &"classroom_door":
		_failures.append(
			"The classroom door click activated %d time(s) (%s), expected exactly once."
			% [_activations.size(), str(_activations)]
		)
	if _approaches_activated.size() != 1 or _approaches_activated[0] != &"classroom_door":
		_failures.append(
			"The authored door click completed %d approach activation(s) (%s)."
			% [_approaches_activated.size(), str(_approaches_activated)]
		)
	if _player.global_position.y < -1.0:
		_failures.append("The transition dropped the character through the floor.")
	if not await _wait_for_transition_idle(&"corridor", 20.0):
		_failures.append("The classroom door transition did not return control in the corridor.")


## From the foot of the generated street stair, a click on its real exit must route up
## the same ramp the character walks, activate once on arrival, and enter residential.
func _check_click_real_street_stair_exit() -> void:
	var location := await _enter(STREET, &"FromCorridor")
	if location == null:
		return
	var exit := _find_interactable(location, &"street_to_residential") as LocationExit
	if exit == null:
		_failures.append("The generated street stair exit is missing.")
		return
	_player.teleport(Transform3D(Basis.IDENTITY, Vector3(10.5, 0.0, -29.8)))
	await _physics_frames(4)
	if _interaction.is_in_reach(exit):
		_failures.append(
			"The stair-exit click starts within interaction reach, not at the foot of the stairs."
		)
		return
	var screen := _screen_of(exit.global_position)
	var hit := _interaction.get_target_at_screen_position(screen, false)
	if hit != exit:
		_failures.append(
			"The real street stair exit is not clickable from below (hit '%s' at %s)."
			% [_name_of(hit), str(screen)]
		)
		return
	_activations.clear()
	_approaches_activated.clear()
	_navigator.click_at_screen_position(screen)
	if not _navigator.was_last_click_accepted() or not _player.is_path_active():
		_failures.append(
			"Clicking the real stair exit did not start an approach: %s"
			% _navigator.get_last_rejection()
		)
		return
	var entered := await _wait_until(
		func() -> bool:
			var current := _host.get_current()
			return current != null and current.location_id == &"residential",
		25.0
	)
	if not entered:
		_failures.append("Clicking the real street stair did not transition to residential.")
		return
	if _activations.size() != 1 or _activations[0] != &"street_to_residential":
		_failures.append(
			"The stair exit activated %d time(s) (%s), expected exactly once."
			% [_activations.size(), str(_activations)]
		)
	if _approaches_activated.size() != 1 or _approaches_activated[0] != &"street_to_residential":
		_failures.append(
			"The stair click completed %d approach activation(s) (%s)."
			% [_approaches_activated.size(), str(_approaches_activated)]
		)
	if _player.global_position.y < -1.0:
		_failures.append("The stair transition dropped the character through the floor.")
	if not await _wait_for_transition_idle(&"residential", 30.0):
		_failures.append("The street stair transition did not return control in residential.")


## The passage behind the flats' doorway is scenery (round 33's stuck report): the bake
## must not route into it, and its walls, ceiling and back must be camera occluders, so
## a click on the lit far end walks the character no further than the doorway plane and
## nothing inside the passage can fill the screen with an unfaded wall.
func _check_street_passage_is_scenery() -> void:
	var location := await _enter(STREET, &"FromCorridor")
	if location == null:
		return
	for piece in ["PassageWallWest", "PassageWallEast", "PassageCeiling", "PassageBack"]:
		var node := location.get_node_or_null(NodePath(piece))
		if node == null:
			_failures.append("The street passage piece '%s' is missing." % piece)
		elif not node.is_in_group("camera_occluder"):
			_failures.append("The street passage piece '%s' is not a camera occluder." % piece)
	var map := _player.navigation_agent.get_navigation_map()
	_player.teleport(Transform3D(Basis.IDENTITY, Vector3(10.5, 1.65, -35.4)))
	# The teleport lands this frame and the bake forced the map current at load, so the
	# query runs at once; a fixed-frame settle here would only race the clock (issue #207).
	var path := NavigationServer3D.map_get_path(
		map, _player.global_position, Vector3(10.5, 1.65, -39.3), true)
	if path.is_empty():
		_failures.append("The stair landing has no navigation path at all (bake lost the stair).")
	elif path[path.size() - 1].z < -37.0:
		_failures.append(
			"The passage behind the flats' doorway is walkable: the bake routes to %s."
			% str(path[path.size() - 1]))


## Round 34: the lane behind the teaching block (小树林的窄通道) is the way into the
## grove - the north rail splits around its mouth, the wall's lane door and its twin in
## the grove are camera occluders, and the bake routes the walk from the yard through
## the gap and the strip's tree weave to the door (and out of the lane onto the strip's
## walk on the grove's side).
func _check_north_lane_is_the_way() -> void:
	var location := await _enter(FRONT_YARD, &"FromCorridor")
	if location == null:
		return
	for piece in ["NorthRailWest", "NorthRailEast", "FlowerbedVaultRail", "FlowerbedVaultCurb"]:
		var node := location.get_node_or_null(NodePath(piece))
		if node == null:
			_failures.append("The lane's piece '%s' is missing." % piece)
		elif not node.is_in_group("camera_occluder"):
			_failures.append("The lane's piece '%s' is not a camera occluder." % piece)
	var to_grove := _find_interactable(location, &"front_yard_to_grove") as LocationExit
	if to_grove == null or not to_grove.vault_railing:
		_failures.append("front_yard_to_grove must be a vault_railing exit over the flowerbed railing.")
	var map := _player.navigation_agent.get_navigation_map()
	_player.teleport(Transform3D(Basis.IDENTITY, Vector3(-0.6, 1.65, -6.0)))
	# Same-frame query as above: the teleport is synchronous and the map is current.
	var path := NavigationServer3D.map_get_path(
		map, _player.global_position, Vector3(-0.1, 1.65, -19.9), true)
	if path.is_empty():
		_failures.append("The lane has no navigation path from the yard to its door.")
	elif path[path.size() - 1].z > -19.0:
		_failures.append(
			"The lane's walk does not reach the wall's lane door: the bake stops at %s."
			% str(path[path.size() - 1]))
	var grove := await _enter(NORTH_GROVE, &"FromFrontYard")
	if grove == null:
		return
	var vault_rail := grove.get_node_or_null(^"FlowerbedVaultRailEast")
	if vault_rail == null:
		_failures.append("The grove's east flowerbed vault railing is missing.")
	elif not vault_rail.is_in_group("camera_occluder"):
		_failures.append("The grove's east flowerbed vault railing is not a camera occluder.")
	var to_yard := _find_interactable(grove, &"north_grove_to_front_yard") as LocationExit
	if to_yard == null or not to_yard.vault_railing:
		_failures.append("north_grove_to_front_yard must be a vault_railing exit.")
	var grove_map := _player.navigation_agent.get_navigation_map()
	_player.teleport(Transform3D(Basis.IDENTITY, Vector3(-0.6, 1.65, -19.2)))
	# Same-frame query as above: the teleport is synchronous and the map is current.
	var walk := NavigationServer3D.map_get_path(
		grove_map, _player.global_position, Vector3(0.3, 1.65, -16.5), true)
	if walk.is_empty():
		_failures.append("The lane's walk has no navigation path onto the grove's strip.")
	elif walk[walk.size() - 1].z < -18.0:
		_failures.append(
			"The lane's walk does not reach the strip: the bake stops at %s."
			% str(walk[walk.size() - 1]))


## Round 34: the street's north end fills in - the flats' wings and back close the block
## behind its front, the school grounds' back wall carries on north to meet them, the
## ground under it all catches a fall, and the new furniture (the container with its two
## shut leaves, the tyre stack, the pull-up bars) stands where the haze was.
func _check_street_north_end_filled() -> void:
	var location := await _enter(STREET, &"FromCorridor")
	if location == null:
		return
	for piece in ["FlatsSideWest", "FlatsSideEast", "FlatsBack", "SchoolWallNorth"]:
		var node := location.get_node_or_null(NodePath(piece))
		if node == null:
			_failures.append("The street's north-end piece '%s' is missing." % piece)
		elif not node.is_in_group("camera_occluder"):
			_failures.append("The street's north-end piece '%s' is not a camera occluder." % piece)
	for piece in ["NorthGround", "Container", "ContainerDoorL", "ContainerDoorR",
			"TyreStack0", "TyreStack1", "TyreStack2", "PullUpBar"]:
		if location.get_node_or_null(NodePath(piece)) == null:
			_failures.append("The street's north-end furniture '%s' is missing." % piece)


func _check_disabled_target_is_not_activated() -> void:
	var location := await _enter(CLASSROOM, &"PlayerStart")
	if location == null:
		return
	var probe := _make_probe(location, &"probe_disabled", &"classroom_own_desk")
	var placed := await _place_clear_of_props(probe, 3.0, 4.5)
	if not placed:
		_failures.append("Could not place a reachable probe 3-4.5 m away.")
		_free(probe)
		return
	await _physics_frames(3)
	_activations.clear()
	_approaches_abandoned.clear()
	var screen := _screen_of(probe.global_position)
	if _interaction.get_target_at_screen_position(screen, false) != probe:
		_failures.append("The disabled-target probe was not under the click position.")
		_free(probe)
		return
	_navigator.click_at_screen_position(screen)
	if not _player.is_path_active():
		_failures.append(
			"Clicking a distant probe did not start a walk (accepted=%s, pending=%s, %s)."
			% [
				str(_navigator.was_last_click_accepted()), _name_of(_navigator.get_pending_target()),
				_navigator.get_last_rejection()
			]
		)
		_free(probe)
		return
	await _physics_frames(2)
	probe.interaction_enabled = false
	if not await _wait_until(func() -> bool: return not _player.is_path_active(), 16.0):
		_failures.append("The walk towards a disabled target never ended.")
		_player.cancel_path()
	await _frames(4)
	if not _activations.is_empty():
		_failures.append("A target disabled mid-walk was still activated.")
	if _approaches_abandoned.is_empty():
		_failures.append("Abandoning a disabled target was not reported.")
	_free(probe)
	await _frames(2)


func _check_freed_target_is_not_activated() -> void:
	var location := await _enter(CLASSROOM, &"PlayerStart")
	if location == null:
		return
	var probe := _make_probe(location, &"probe_freed", &"classroom_own_desk")
	var placed := await _place_clear_of_props(probe, 3.0, 4.5)
	if not placed:
		_failures.append("Could not place the vanishing probe.")
		_free(probe)
		return
	await _physics_frames(3)
	_activations.clear()
	_approaches_abandoned.clear()
	var screen := _screen_of(probe.global_position)
	if _interaction.get_target_at_screen_position(screen, false) != probe:
		_failures.append("The vanishing probe was not under the click position.")
		_free(probe)
		return
	_navigator.click_at_screen_position(screen)
	await _physics_frames(2)
	_free(probe)
	if not await _wait_until(
		func() -> bool: return not _player.is_path_active() and _navigator.get_pending_target() == null,
		16.0
	):
		_failures.append("The walk towards a freed target never ended.")
		_player.cancel_path()
	await _frames(4)
	if not _activations.is_empty():
		_failures.append("A target freed mid-walk was still activated.")
	if _approaches_abandoned.is_empty():
		_failures.append(
			"A vanished target was not reported as abandoned (pending=%s, walk=%s)."
			% [str(_navigator.get_pending_target()), str(_player.is_path_active())]
		)


## The keyboard has to keep working, and it has to reach the same activation path.
func _check_e_still_works() -> void:
	var location := await _enter(CLASSROOM, &"PlayerStart")
	if location == null:
		return
	if not await _stand_away_from_interactables(2.5):
		_failures.append("Could not find a spot away from the other objects for the E check.")
		return
	var probe := _make_probe(location, &"probe_key", &"classroom_own_desk")
	probe.radius = 0.6
	if not await _place_clear_of_props(probe, 1.0, 1.8, true):
		_failures.append("Could not place the probe for the E check.")
		_free(probe)
		return
	await _physics_frames(4)
	_activations.clear()
	# Pin the pointer on the probe so the target is decided, not guessed: this case is
	# about the key, not about what the player happens to be facing.
	_interaction.set_mouse_override(_screen_of(probe.global_position))
	await _physics_frames(4)
	if _interaction.get_current_target() != probe:
		_failures.append(
			"The probe was not the current target before pressing E (got '%s')."
			% _name_of(_interaction.get_current_target())
		)
	_interaction.clear_mouse_override()
	await _physics_frames(2)
	var event := InputEventKey.new()
	event.physical_keycode = KEY_E
	event.pressed = true
	root.push_input(event)
	await _frames(3)
	var release := InputEventKey.new()
	release.physical_keycode = KEY_E
	release.pressed = false
	root.push_input(release)
	var pressed_activation := not _activations.is_empty()
	if not pressed_activation:
		_failures.append("Pressing E activated nothing with a probe in reach.")
	elif _activations[0] != &"probe_key":
		_failures.append("E activated '%s' instead of the probe in front of the player." % String(_activations[0]))
	_free(probe)
	await _frames(2)
	await _settle_dialogue()


func _check_ground_click_does_not_activate() -> void:
	var location := await _enter(STREET, &"FromCorridor")
	if location == null:
		return
	_activations.clear()
	var destination: Variant = _reachable_ground_point(4.5)
	if destination == null:
		_failures.append("The street offered no walkable ground point for the ground click.")
		return
	var screen := _screen_of(destination)
	# Make sure nothing is in the way of the click: this case is about the floor.
	if _interaction.get_target_at_screen_position(screen, false) != null:
		_failures.append("The chosen ground click position was over an interactable.")
		return
	_navigator.click_at_screen_position(screen)
	if not _navigator.was_last_click_accepted():
		_failures.append("A walkable ground click was refused.")
		return
	if not _player.is_path_active():
		_failures.append("A ground click did not start a walk.")
	if not await _wait_until(func() -> bool: return not _player.is_path_active(), 16.0):
		_failures.append("The ground walk never finished.")
		_player.cancel_path()
	if not _activations.is_empty():
		_failures.append("A ground click activated something.")
	var gap := Vector2(
		_player.global_position.x - destination.x, _player.global_position.z - destination.z
	).length()
	if gap > 1.2:
		_failures.append("The ground walk stopped %.2f m from the clicked point." % gap)
	# A click on the school wall is not a destination.
	var wall_click := await _find_wall_screen_position()
	if wall_click != Vector2.ZERO:
		var before := _player.global_position
		_navigator.click_at_screen_position(wall_click)
		await _physics_frames(3)
		if _navigator.was_last_click_accepted():
			_failures.append("A click on a wall was accepted as a destination.")
		if _player.is_path_active():
			_player.cancel_path()
		if _player.global_position.distance_to(before) > 0.3:
			_failures.append("A refused wall click moved the character.")


# --- helpers ----------------------------------------------------------------


## The player is boxed in by low walls the map knows nothing about, and a probe is
## clicked across the room. The map routes the approach out of the box; the body walks
## into the box's side and stalls. One re-route, the same stall, and the approach has to
## end: abandoned once, not activated, no cue, no walk - and it stays that way for longer
## than another two stalls would take. Then the box goes and the same probe is clicked
## again: a new request, a new budget, and it is reached and used once.
func _check_blocked_approach_is_abandoned() -> void:
	var location := await _enter(CLASSROOM, &"PlayerStart")
	if location == null:
		return
	var probe := _make_probe(location, &"probe_boxed_in", &"classroom_own_desk")
	if not await _place_clear_of_props(probe, 3.0, 4.5):
		_failures.append("boxed in: could not place a reachable probe 3-4.5 m away.")
		_free(probe)
		return
	var box := _box_in_player(location)
	await _physics_frames(3)
	var screen := _screen_of(probe.global_position)
	if _interaction.get_target_at_screen_position(screen, false) != probe:
		_failures.append("boxed in: the probe is not under the click position with the box up.")
		_free(box)
		_free(probe)
		return
	_activations.clear()
	_approaches_activated.clear()
	_approaches_abandoned.clear()
	_paths_cancelled = 0
	_paths_finished = 0
	_paths_rerouted = 0
	var inside := _player.global_position
	_navigator.click_at_screen_position(screen)
	if not _player.is_path_active() or _navigator.get_pending_target() != probe:
		_failures.append(
			"boxed in: clicking the probe started no approach (accepted=%s, pending=%s, %s)."
			% [
				str(_navigator.was_last_click_accepted()), _name_of(_navigator.get_pending_target()),
				_navigator.get_last_rejection()
			]
		)
		_navigator.cancel()
		_free(box)
		_free(probe)
		return
	if _navigator.get_cue_role() != WorldCue.ROLE_TARGET:
		_failures.append("boxed in: the approach drew '%s', not the target cue." % _navigator.get_cue_role())

	# Four stall timeouts and then some, in story time: two stalls end the walk, and
	# whatever is left of the watch is there to catch a walk that does not stay ended.
	var timer := create_timer(_player.stall_timeout * 4.0 + 2.0, true, true)
	var real_deadline := Time.get_ticks_msec() + 20000
	while timer.time_left > 0.0 and Time.get_ticks_msec() < real_deadline:
		await physics_frame
	var state := "walk=%s pending=%s cue='%s' rerouted=%d cancelled=%d finished=%d abandoned=%s" % [
		str(_player.is_path_active()), _name_of(_navigator.get_pending_target()),
		_navigator.get_cue_role(), _paths_rerouted, _paths_cancelled, _paths_finished,
		str(_approaches_abandoned),
	]
	var flat_out := Vector2(
		_player.global_position.x - inside.x, _player.global_position.z - inside.z
	).length()
	if flat_out > 0.85:
		_failures.append("boxed in: the body left the box (%.2f m from where it stood). %s" % [flat_out, state])
	if _player.is_path_active() or _navigator.get_pending_target() != null or _navigator.is_approaching():
		_failures.append("boxed in: the approach was still running after four stall timeouts. %s" % state)
	if _approaches_abandoned.size() != 1 or _approaches_abandoned[0] != &"probe_boxed_in":
		_failures.append("boxed in: the target was not abandoned exactly once. %s" % state)
	if not _activations.is_empty() or not _approaches_activated.is_empty():
		_failures.append("boxed in: the unreachable target was activated. %s" % state)
	if _navigator.get_cue_role() != "":
		_failures.append("boxed in: the cue still shows '%s'. %s" % [_navigator.get_cue_role(), state])
	if _paths_cancelled != 1 or _paths_finished != 0:
		_failures.append("boxed in: the walk did not end with exactly one path_cancelled. %s" % state)
	if not _player.has_signal(&"path_rerouted"):
		_failures.append("boxed in: PlayerController reports no re-route (no path_rerouted signal).")
	elif _paths_rerouted != 1:
		_failures.append("boxed in: %d re-routes instead of exactly one. %s" % [_paths_rerouted, state])
	_navigator.cancel()
	_player.cancel_path()

	# A new click is a new walk with its own re-route; with the box gone it arrives.
	_free(box)
	await _physics_frames(3)
	_activations.clear()
	_approaches_abandoned.clear()
	_paths_cancelled = 0
	screen = _screen_of(probe.global_position)
	if _interaction.get_target_at_screen_position(screen, false) != probe:
		_failures.append("boxed in: the probe left the click position once the box was gone.")
		_free(probe)
		return
	_navigator.click_at_screen_position(screen)
	if _navigator.get_pending_target() != probe:
		_failures.append("boxed in: the second click on the probe started no approach.")
	elif not await _wait_until(func() -> bool: return not _activations.is_empty(), 16.0):
		_failures.append(
			"boxed in: the second approach never used the probe (walk=%s, pending=%s, cancelled=%d)."
			% [str(_player.is_path_active()), _name_of(_navigator.get_pending_target()), _paths_cancelled]
		)
		_navigator.cancel()
	elif _activations.size() != 1 or _activations[0] != &"probe_boxed_in":
		_failures.append("boxed in: the second approach activated %s." % str(_activations))
	await _frames(4)
	await _settle_dialogue()
	_free(probe)
	await _frames(2)


## Four low walls around the player, on `PHYSICS_ONLY_LAYER`: too tall to step over, too
## low to hide anything from the camera, and invisible to the map.
func _box_in_player(location: LocationRoot) -> Node3D:
	var box := Node3D.new()
	box.name = "PhysicsOnlyBox"
	location.add_child(box)
	box.global_position = _player.global_position
	var half := 0.8
	var thickness := 0.2
	var height := 0.7
	for side: Vector3 in [Vector3.RIGHT, Vector3.LEFT, Vector3.FORWARD, Vector3.BACK]:
		var wall := StaticBody3D.new()
		wall.collision_layer = PHYSICS_ONLY_LAYER
		wall.collision_mask = 0
		var shape_node := CollisionShape3D.new()
		var shape := BoxShape3D.new()
		var span := (half + thickness) * 2.0
		shape.size = Vector3(thickness, height, span) if side.x != 0.0 else Vector3(span, height, thickness)
		shape_node.shape = shape
		wall.add_child(shape_node)
		box.add_child(wall)
		wall.position = side * (half + thickness * 0.5) + Vector3.UP * (height * 0.5)
	return box


## Control taken away mid-approach (dialogue, a beat, a transition) and a movement key
## mid-approach both end it: walk over, target abandoned once, cue gone, nothing used.
func _check_lock_and_keys_end_an_approach() -> void:
	var location := await _enter(CLASSROOM, &"PlayerStart")
	if location == null:
		return
	var probe := _make_probe(location, &"probe_interrupted", &"classroom_own_desk")
	if not await _place_clear_of_props(probe, 3.0, 4.5):
		_failures.append("interrupted approach: could not place a reachable probe.")
		_free(probe)
		return
	await _physics_frames(3)
	for how in ["control lock", "movement key"]:
		_activations.clear()
		_approaches_abandoned.clear()
		_paths_cancelled = 0
		_paths_finished = 0
		var screen := _screen_of(probe.global_position)
		if _interaction.get_target_at_screen_position(screen, false) != probe:
			_failures.append("interrupted approach (%s): the probe is not under the click." % how)
			break
		_navigator.click_at_screen_position(screen)
		if not _player.is_path_active() or _navigator.get_pending_target() != probe:
			_failures.append("interrupted approach (%s): the click started no approach." % how)
			_navigator.cancel()
			break
		await _physics_frames(2)
		if how == "control lock":
			_player.set_control_enabled(false)
			await _physics_frames(2)
		else:
			Input.action_press("move_forward")
			await _physics_frames(2)
			Input.action_release("move_forward")
		var state := "walk=%s pending=%s cue='%s' cancelled=%d finished=%d abandoned=%s" % [
			str(_player.is_path_active()), _name_of(_navigator.get_pending_target()),
			_navigator.get_cue_role(), _paths_cancelled, _paths_finished, str(_approaches_abandoned),
		]
		if _player.is_path_active() or _navigator.get_pending_target() != null:
			_failures.append("interrupted approach (%s): the approach kept going. %s" % [how, state])
		if _approaches_abandoned.size() != 1 or _approaches_abandoned[0] != &"probe_interrupted":
			_failures.append("interrupted approach (%s): not abandoned exactly once. %s" % [how, state])
		if _paths_cancelled != 1 or _paths_finished != 0:
			_failures.append("interrupted approach (%s): not exactly one path_cancelled. %s" % [how, state])
		if _navigator.get_cue_role() != "":
			_failures.append("interrupted approach (%s): the cue still shows. %s" % [how, state])
		_player.set_control_enabled(true)
		await _physics_frames(6)
		if not _activations.is_empty():
			_failures.append("interrupted approach (%s): the abandoned probe was used later." % how)
		# Back where a click can reach the probe again for the next way of interrupting.
		await _place_clear_of_props(probe, 3.0, 4.5)
		await _physics_frames(3)
	_free(probe)
	await _frames(2)


func _enter(scene: String, spawn: StringName) -> LocationRoot:
	if not _host.load_location(scene, spawn, _player):
		return null
	await _frames(3)
	await _physics_frames(2)
	# A transition the test drove itself can leave a story beat holding the body: the
	# beat belongs to the place the player just left. This test jumps between rooms on
	# purpose, so it hands control back rather than blaming the next click for it.
	var waited := 0
	while _player != null and not _player.is_control_enabled() and waited < 40:
		await _frames(1)
		waited += 1
	if _player != null and not _player.is_control_enabled() and _sequence != null:
		_sequence.allow_player_control()
		await _frames(3)
	# Wait for a *routable* map, not just a baked mesh: the region's polygons reach
	# the navigation server a frame or two after the bake, and a query in that window
	# answers with nothing at all.
	var guard := 0
	while guard < 120:
		var current := _host.get_current()
		var nav: LocationNavigation = null
		if current != null:
			nav = current.get_node_or_null("Navigation") as LocationNavigation
		if nav != null and nav.is_baked() and nav.is_routable():
			break
		await physics_frame
		guard += 1
	_location = _host.get_current()
	_navigator.cancel()
	return _location


func _find_interactable(location: LocationRoot, interact_id: StringName) -> Interactable:
	return location.find_interactable(interact_id)


func _make_probe(location: LocationRoot, interact_id: StringName, inspection_id: StringName) -> Interactable:
	var packed: PackedScene = load(PROBE_SCENE)
	var probe := packed.instantiate() as Interactable
	probe.name = String(interact_id)
	probe.interact_id = interact_id
	probe.prompt_text = "Probe"
	probe.inspection_id = inspection_id
	probe.radius = 0.6
	location.add_child(probe)
	return probe


func _free(node: Node) -> void:
	if node != null and is_instance_valid(node):
		node.queue_free()


## Stands the player at a navmesh point 3-4.6 m from `target` that both has a clear
## line of sight and a screen position that resolves to it.
func _stand_far_from(target: Interactable, min_distance: float, max_distance: float) -> bool:
	var map := _player.navigation_agent.get_navigation_map()
	var origin := target.global_position
	for radius in [max_distance, (min_distance + max_distance) * 0.5, min_distance + 0.3]:
		for index in 16:
			var angle := TAU * float(index) / 16.0
			var candidate := origin + Vector3(cos(angle) * radius, 0.0, sin(angle) * radius)
			var snapped := NavigationServer3D.map_get_closest_point(map, candidate)
			if Vector2(snapped.x - candidate.x, snapped.z - candidate.z).length() > 0.5:
				continue
			if _interaction.is_in_reach_at(snapped, target):
				continue
			_player.teleport(Transform3D(Basis.IDENTITY, Vector3(snapped.x, snapped.y + 0.05, snapped.z)))
			await _physics_frames(3)
			if _screen_for_target(target) != Vector2.ZERO:
				return true
	return false


## Stands the player `distance` from `target`, on the mesh, with the target under the
## cursor.
func _stand_near(target: Interactable, min_distance: float, max_distance: float) -> bool:
	var map := _player.navigation_agent.get_navigation_map()
	var origin := target.global_position
	# Search a broader ring than the nominal approach radius: the classroom's elevated
	# stage and desk corners make a handful of snapped points poor representatives of the
	# walkable floor around a door.
	var radii: Array[float] = []
	for step in 5:
		var radius := min_distance + 0.15 + (max_distance - min_distance + 0.3) * float(step) / 4.0
		if not radii.has(radius):
			radii.append(radius)
	for radius: float in radii:
		for index in 24:
			var angle := TAU * float(index) / 24.0
			var candidate := origin + Vector3(cos(angle) * radius, 0.0, sin(angle) * radius)
			var snapped := NavigationServer3D.map_get_closest_point(map, candidate)
			if Vector2(snapped.x - candidate.x, snapped.z - candidate.z).length() > 0.5:
				continue
			if not _interaction.is_in_reach_at(snapped, target):
				continue
			var to_target := origin - snapped
			var yaw := atan2(-to_target.x, -to_target.z)
			if is_zero_approx(yaw):
				yaw = deg_to_rad(0.01)
			_player.teleport(Transform3D(Basis(Vector3.UP, yaw), Vector3(snapped.x, snapped.y + 0.05, snapped.z)))
			await _physics_frames(3)
			# Remote picking no longer implies the player can use the object from
			# this stance. The immediate-activation cases need both conditions.
			if _interaction.has_line_of_sight(target) and _screen_for_target(target) != Vector2.ZERO:
				return true
	return false


## Moves a freshly added probe/exit to a spot the player can see and reach from where
## they stand, and leaves the player in front of it.
func _place_clear_of_props(
	target: Interactable, min_distance: float, max_distance: float, nearest: bool = false
) -> bool:
	var map := _player.navigation_agent.get_navigation_map()
	var origin := _player.global_position
	for radius in [max_distance - 0.3, (min_distance + max_distance) * 0.5, min_distance + 0.3]:
		for index in 16:
			var angle := TAU * float(index) / 16.0
			var candidate := origin + Vector3(cos(angle) * radius, 0.0, sin(angle) * radius)
			var snapped := NavigationServer3D.map_get_closest_point(map, candidate)
			if Vector2(snapped.x - candidate.x, snapped.z - candidate.z).length() > 0.5:
				continue
			target.global_position = Vector3(snapped.x, origin.y + 0.9, snapped.z)
			await _physics_frames(2)
			var path := NavigationServer3D.map_get_path(map, origin, snapped, true)
			if path.size() < 2:
				continue
			# A click must be answered by *this* probe: somewhere else to stand next to
			# it, and no other object close enough to win the cursor instead.
			if _crowded(target, 1.0):
				continue
			if not _interaction.is_in_reach(target) and not _has_approach_room(target):
				continue
			if nearest and not _is_nearest(target):
				continue
			if _interaction.get_target_at_screen_position(_screen_of(target.global_position), false) == target:
				return true
	return false


## Moves the player somewhere the only thing in reach is what the check adds. E acts on
## the nearest object in reach, so a probe dropped beside the desk the player starts at
## proves the wrong thing however well it is placed.
func _stand_away_from_interactables(clearance: float, ignore: Interactable = null) -> bool:
	var map := _player.navigation_agent.get_navigation_map()
	var origin := _player.global_position
	for radius: float in [4.0, 3.5, 3.0, 2.5, 2.0]:
		for index in 16:
			var angle := TAU * float(index) / 16.0
			var candidate := origin + Vector3(cos(angle) * radius, 0.0, sin(angle) * radius)
			var snapped := NavigationServer3D.map_get_closest_point(map, candidate)
			if Vector2(snapped.x - candidate.x, snapped.z - candidate.z).length() > 0.5:
				continue
			var clear := true
			if _location != null:
				for other in _location.get_interactables():
					if other == ignore or not is_instance_valid(other):
						continue
					var offset := Vector2(
						other.global_position.x - snapped.x, other.global_position.z - snapped.z
					)
					if offset.length() < clearance:
						clear = false
						break
			if not clear:
				continue
			_player.teleport(Transform3D(Basis.IDENTITY, Vector3(snapped.x, snapped.y + 0.05, snapped.z)))
			await _physics_frames(3)
			return true
	return false


## True when another interactable in this location stands closer than `clearance` to
## the given one. The interaction controller answers with the best target under the
## cursor, so a probe parked beside the person who is already in the room proves the
## wrong thing.
func _crowded(target: Interactable, clearance: float) -> bool:
	if _location == null:
		return false
	for other in _location.get_interactables():
		if other == null or other == target or not is_instance_valid(other):
			continue
		var offset := Vector2(
			other.global_position.x - target.global_position.x,
			other.global_position.z - target.global_position.z
		)
		if offset.length() < clearance:
			return true
	return false


## True when no other interactable stands closer to the player than this one. E acts on
## the nearest object in reach, so a probe parked behind the classmate proves the wrong
## thing.
func _is_nearest(target: Interactable) -> bool:
	if _location == null:
		return true
	var mine := Vector2(
		target.global_position.x - _player.global_position.x,
		target.global_position.z - _player.global_position.z
	).length()
	for other in _location.get_interactables():
		if other == target or not is_instance_valid(other):
			continue
		var theirs := Vector2(
			other.global_position.x - _player.global_position.x,
			other.global_position.z - _player.global_position.z
		).length()
		if theirs < mine - 0.15:
			return false
	return true


## There has to be somewhere to stand next to the target and walk from, or the
## approach search has nothing to offer however well the target itself is placed.
func _has_approach_room(target: Interactable) -> bool:
	var map := _player.navigation_agent.get_navigation_map()
	for index in 16:
		var angle := TAU * float(index) / 16.0
		var candidate := target.global_position + Vector3(cos(angle) * 0.7, 0.0, sin(angle) * 0.7)
		var snapped := NavigationServer3D.map_get_closest_point(map, candidate)
		if Vector2(snapped.x - candidate.x, snapped.z - candidate.z).length() > 0.35:
			continue
		if NavigationServer3D.map_get_path(
			map, _player.global_position, Vector3(snapped.x, candidate.y, snapped.z), true
		).size() < 2:
			continue
		# The navigator also wants to see the object from where it would stand.
		if not _interaction.has_line_of_sight_from(
			Vector3(snapped.x, candidate.y + _interaction.eye_height, snapped.z), target
		):
			continue
		return true
	return false


func _reachable_ground_point(distance: float) -> Variant:
	var map := _player.navigation_agent.get_navigation_map()
	var origin := _player.global_position
	for radius in [distance, distance * 0.75]:
		for index in 16:
			var angle := TAU * float(index) / 16.0
			var candidate := origin + Vector3(cos(angle) * radius, 0.0, sin(angle) * radius)
			var snapped := NavigationServer3D.map_get_closest_point(map, candidate)
			if Vector2(snapped.x - candidate.x, snapped.z - candidate.z).length() > 0.4:
				continue
			if NavigationServer3D.map_get_path(map, origin, snapped, true).size() < 2:
				continue
			return snapped
	return null


## Some screen position over a wall, found by trial: the capture run asks the same
## question with a real cursor.
func _find_wall_screen_position() -> Vector2:
	var camera := _player.get_viewport().get_camera_3d()
	if camera == null:
		return Vector2.ZERO
	var size := _player.get_viewport().get_visible_rect().size
	for x in [0.2, 0.5, 0.8]:
		for y in [0.25, 0.5, 0.75]:
			var screen := Vector2(size.x * x, size.y * y)
			if _interaction.get_target_at_screen_position(screen, false) != null:
				continue
			if _navigator.is_enabled() and _navigator.can_walk_to_screen_position(screen):
				continue
			return screen
	return Vector2.ZERO


## A door's interaction anchor is in the middle of its opening, where there is no
## outlined surface. Point at the visible frame instead: these are still rays through
## the real interaction area, and the outline's depth-tested mesh is what the player sees.
func _screen_for_target(target: Interactable) -> Vector2:
	var camera := _player.get_viewport().get_camera_3d()
	if camera == null or target == null:
		return Vector2.ZERO
	var view := _player.get_viewport().get_visible_rect().size
	var points: Array[Vector3] = [target.global_position]
	for mesh: GeometryInstance3D in target.get_outline_meshes():
		if mesh == null or not mesh.is_visible_in_tree():
			continue
		var bounds := mesh.get_aabb()
		points.append(mesh.to_global(bounds.get_center()))
		var xs: Array[float] = [bounds.position.x, bounds.end.x]
		var ys: Array[float] = [bounds.position.y, bounds.end.y]
		var zs: Array[float] = [bounds.position.z, bounds.end.z]
		for x: float in xs:
			for y: float in ys:
				for z: float in zs:
					points.append(mesh.to_global(Vector3(x, y, z)))
	for point: Vector3 in points:
		if camera.is_position_behind(point):
			continue
		var screen := camera.unproject_position(point)
		if screen.x < 1.0 or screen.y < 1.0 or screen.x >= view.x - 1.0 or screen.y >= view.y - 1.0:
			continue
		if _interaction.get_target_at_screen_position(screen, false) == target:
			return screen
	return Vector2.ZERO


func _screen_of(world_position: Vector3) -> Vector2:
	var camera := _player.get_viewport().get_camera_3d()
	if camera == null:
		return Vector2.ZERO
	return camera.unproject_position(world_position)


func _name_of(interactable: Interactable) -> String:
	return String(interactable.interact_id) if interactable != null else "<nothing>"


func _on_activation(interactable: Interactable) -> void:
	_activations.append(interactable.interact_id)


func _on_approach_activated(interactable: Interactable) -> void:
	_approaches_activated.append(interactable.interact_id)


func _on_approach_abandoned(interactable: Interactable) -> void:
	# A target freed mid-walk is reported as null: there is no object left to name.
	_approaches_abandoned.append(
		String(interactable.interact_id) if is_instance_valid(interactable) else "<gone>"
	)


func _wait_until(condition: Callable, limit_seconds: float) -> bool:
	return await Harness.wait_until(condition, limit_seconds)


func _wait_for_transition_idle(location_id: StringName, limit_seconds: float) -> bool:
	var deadline := Time.get_ticks_msec() + int(limit_seconds * 1000.0)
	while Time.get_ticks_msec() <= deadline:
		if _dialogue.is_busy():
			if _dialogue.has_pending_choices():
				_dialogue.select_choice(0)
			else:
				_dialogue.advance_presentation()
		var current := _host.get_current()
		if (
			current != null
			and current.location_id == location_id
			and _player.is_control_enabled()
			and not _dialogue.is_busy()
		):
			return true
		await process_frame
	return false


func _settle_dialogue() -> void:
	var started := Time.get_ticks_msec()
	while _dialogue.is_busy():
		if _dialogue.has_pending_choices():
			_dialogue.select_choice(0)
		else:
			_dialogue.advance_presentation()
		await process_frame
		if Time.get_ticks_msec() - started > 20000:
			_failures.append("A conversation would not close.")
			return


func _frames(count: int) -> void:
	for _index in count:
		await process_frame


func _physics_frames(count: int) -> void:
	for _index in count:
		await physics_frame
