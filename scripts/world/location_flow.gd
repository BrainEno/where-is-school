class_name LocationFlow
extends RefCounted
## Everything that happens because of a *place*: taking an exit, changing location,
## announcing the arrival, ending the slice at a milestone, and the one door whose
## prompt depends on the story.
##
## This was the middle third of `opening_sequence.gd`, which is why adding a room
## once meant editing a script called "opening". The prologue still owns the beat
## lock - a transition is a beat like any other, and two things must never hold it -
## so this object borrows `begin_beat()`/`end_beat()` from its host instead of
## keeping a second copy of that state.
##
## Location-specific facts come from `LocationCatalog`, never from a `match` on an
## id. What is left here is genuinely generic: blocked exits, fade, load, arrival
## bookkeeping, the end card.
##
## A finished transition and a finished arrival line are **save points**: the player
## is standing in a room, no beat holds the lock, and nothing is mid-flight. The file
## itself is `SaveManager`'s business; this only says when the moment is right, by
## asking the host for a checkpoint (ADR 0005 §4).

const OfflineDiagnostics := preload("res://scripts/autoload/diagnostics.gd")
const StagedActorMotion := preload("res://scripts/actors/staged_actor_motion.gd")
const RunRecapComposer := preload("res://scripts/narrative/run_recap_composer.gd")

## The only exit whose prompt is rewritten by the story.
const COMPLETION_DOOR_ID := &"classroom_door"
const EXIT_GROUP := &"location_exit"
## How long a transition's `on_failure` may take, in story time (seconds), before the
## refused transition gives the room back anyway. A recovery that never finishes - a
## coroutine whose script error stopped it after its first `await` never completes - must
## not leave the screen black and the beat held for the rest of the session.
const FAILURE_RECOVERY_LIMIT := 5.0

var _host: Node = null
var _locations: LocationHost = null
var _catalog: LocationCatalog = null
var _game_state: Node = null
var _ui: GameUI = null
var _player: PlayerController = null
var _dialogue: DialogueController = null
var _companion: CompanionController = null
var _hud: GameHud = null
## The people a refusing exit names turn and watch the player (#174).
var _watch: ExitWatch = null

var _finished := false


func _init(
	host: Node,
	locations: LocationHost,
	catalog: LocationCatalog,
	game_state: Node,
	ui: GameUI,
	player: PlayerController,
	dialogue: DialogueController,
	companion: CompanionController
) -> void:
	_host = host
	_locations = locations
	_catalog = catalog
	_game_state = game_state
	_ui = ui
	_player = player
	_dialogue = dialogue
	_companion = companion
	if _ui != null:
		_hud = _ui.hud
	# A node, because a watch follows the player every frame; a child of the host, so it
	# goes when the host does.
	if _host != null:
		_watch = ExitWatch.new()
		_watch.name = "ExitWatch"
		_watch.setup(_player, _dialogue, _host)
		_host.add_child(_watch)


## True once the milestone card is up: the slice is over and nothing should start.
func is_finished() -> bool:
	return _finished


## The watch a refusing exit starts, for tests and diagnostics (null without a host).
func get_exit_watch() -> ExitWatch:
	return _watch


# --- Exits ------------------------------------------------------------------


## Routes one activated exit. Closed doors show their blocked text; milestone ends
## show the card; everything else is a transition.
##
## The returned coroutine is the whole visit: awaiting it means the player is
## standing in the room the exit named, or back where they started if the load was
## refused. Callers that do not care (the interaction handler) simply drop it.
func handle_exit(exit: LocationExit) -> void:
	if not String(exit.blocked_inspection_id).is_empty() and not exit.is_open():
		_dialogue.present_inspection(exit.blocked_inspection_id, exit.global_position)
		# Same frame as the text: whoever it says is watching is seen to be.
		if _watch != null:
			_watch.begin(exit, _locations.get_current() if _locations != null else null)
		return
	if not exit.is_open():
		push_warning(
			"LocationFlow: exit '%s' is closed and has no blocked text." % exit.interact_id
		)
		return
	if exit.is_milestone_end:
		await _finish_slice(exit)
		return
	# The door is only heard when it actually opens: the two returns above are the door
	# staying shut, and a swing sound on a refusal would say the opposite of the text.
	# Railing-vault exits (flowerbed / small grove) climb over the low fence instead of
	# swinging a door.
	if not exit.vault_railing:
		_play_world_sound(&"play_door")
	await _transition_to(exit)


## World-audio autoload, reached through the host node: this class is a `RefCounted`, not a
## `Node`, so it has no tree of its own and `get_node_or_null()` is not available on it.
## `_host` is the scene node that owns this flow. Silent when there is no host or no autoload.
func _play_world_sound(method: StringName) -> void:
	if _host == null or not _host.is_inside_tree():
		return
	var audio := _host.get_node_or_null(^"/root/WorldAudio")
	if audio != null and audio.has_method(method):
		audio.call(method)


func _transition_to(exit: LocationExit) -> void:
	# Loading the next location frees this one, and `exit` with it, so everything the
	# transition needs afterwards is copied first.
	var opts: Dictionary = {"label": "exit '%s'" % exit.interact_id}
	if exit.vault_railing:
		var rail_pos := exit.global_position
		opts["departure"] = func() -> void: await _vault_over_railing(rail_pos)
		opts["fade_out"] = 0.45
	await transition_to(
		exit.destination_scene,
		exit.destination_spawn,
		exit.destination_id,
		opts
	)


## Procedural railing-vault departure: faces the flowerbed/grove railing, crouches briefly,
## and arcs smoothly over the 0.85 m railing before the cross-fade completes.
func _vault_over_railing(rail_pos: Vector3) -> void:
	if _player == null or not is_instance_valid(_player) or _host == null or not _host.is_inside_tree():
		return
	var start_pos := _player.global_position
	var flat_dir := Vector3(rail_pos.x - start_pos.x, 0.0, rail_pos.z - start_pos.z)
	if flat_dir.length_squared() < 0.001:
		flat_dir = _player.get_facing_direction()
		flat_dir.y = 0.0
	if flat_dir.length_squared() < 0.001:
		flat_dir = Vector3.FORWARD
	flat_dir = flat_dir.normalized()
	_player.face_toward(flat_dir)
	var visual := _player.get_node_or_null(^"Visual") as Node3D
	var base_vis_rot := visual.rotation if visual != null else Vector3.ZERO
	var duration := 0.48
	var elapsed := 0.0
	var tree := _host.get_tree()
	while elapsed < duration:
		await tree.process_frame
		if _player == null or not is_instance_valid(_player):
			return
		elapsed += _player.get_process_delta_time()
		var u := clampf(elapsed / duration, 0.0, 1.0)
		var arc_y := 0.0
		var forward := 0.0
		var lean := 0.0
		if u < 0.14:
			var c := u / 0.14
			arc_y = -0.07 * sin(c * PI)
			lean = -0.10 * c
		elif u < 0.86:
			var v := (u - 0.14) / 0.72
			arc_y = 0.90 * sin(v * PI)
			forward = 1.10 * v
			lean = -0.26 * sin(v * PI)
		else:
			var l := (u - 0.86) / 0.14
			arc_y = -0.05 * sin(l * PI)
			forward = 1.10 + 0.12 * l
			lean = -0.06 * (1.0 - l)
		_player.global_position = start_pos + flat_dir * forward + Vector3.UP * arc_y
		if visual != null and is_instance_valid(visual):
			visual.rotation = Vector3(base_vis_rot.x + lean, base_vis_rot.y, base_vis_rot.z)
	if visual != null and is_instance_valid(visual):
		visual.rotation = base_vis_rot


## Takes the player to `destination_spawn` in `destination_scene`, the same way an exit
## does: one beat, fade, load, arrival bookkeeping, fade back, the arrival line, a save
## point. Exits come through here; so does a room that leaves by other means (the biology
## classroom's curtain, which is a fall rather than a door - see `StagedInteractable`).
##
## `destination_id` is the location id the scene must turn out to have; the load is
## refused otherwise and the player stays where they were. Returns whether the player is
## now in the new room.
##
## `options` (all optional):
##   "label": String               names the cause in error messages.
##   "beat_held": bool             the caller already holds the beat (a staged moment
##                                 that ends by leaving); it is ended here either way.
##   "departure": Callable         awaited before the fade: the room's own way of leaving,
##                                 played while the room still exists. It may pose the
##                                 player's body and roll the camera; both are put back
##                                 before the new room fades in.
##   "fade_out": float             seconds of fade to black after the departure (0.7).
##   "arrival": Callable           optional presentation after placement and flag commit.
##                                 Receives (player, fade) and owns fading from black.
##   "arrival_flags": Dictionary   flag -> value, written once the new room is loaded.
##   "arrival_conversation": StringName
##                                 plays instead of the room's own arrival line, whether
##                                 or not that line has been heard.
##   "on_failure": Callable        the caller's recovery when the destination is refused
##                                 (missing scene, wrong id, no spawn, unplaceable player).
##                                 Called at most once, and only on that path: after the
##                                 departure's pose and camera have been put back, while
##                                 the screen is still black, the beat is still held and
##                                 the old room is still current - so it can put the room
##                                 back the way the departure found it before anyone sees
##                                 it. It takes no arguments and may be a coroutine; it is
##                                 awaited, for at most `FAILURE_RECOVERY_LIMIT` seconds of
##                                 story time. The fade back and the beat release happen
##                                 whatever it does. It must not start a transition or
##                                 take the beat. Nothing else is rolled back for it:
##                                 `arrival_flags` were never written, and the room's own
##                                 state is the caller's business. The return value is
##                                 still `false`; callers must not call it again.
func transition_to(
	destination_scene: String,
	destination_spawn: StringName,
	destination_id: StringName,
	options: Dictionary = {}
) -> bool:
	var label := String(options.get("label", destination_scene))
	if not bool(options.get("beat_held", false)):
		await _host.begin_beat()
	var departure: Callable = options.get("departure", Callable())
	var posed := departure.is_valid()
	if posed:
		await departure.call()
	await _ui.fade.fade_to_black(float(options.get("fade_out", 0.7)))
	# `destination_id` is passed as the expected id, so the load fails unless the
	# scene really is the place the caller named.
	var loaded := _locations.load_location(
		destination_scene, destination_spawn, _player, destination_id
	)
	if posed:
		_stand_player_up()
	if not loaded:
		# Nothing has moved: the old location is still current, the player is still
		# standing in it, and CURRENT_LOCATION still describes it.
		push_error(
			"LocationFlow: could not enter '%s' from %s; staying put." % [destination_scene, label]
		)
		var on_failure: Callable = options.get("on_failure", Callable())
		if on_failure.is_valid():
			await _recover_from_refusal(on_failure, label)
		await _ui.fade.fade_from_black(0.5)
		_host.end_beat()
		return false

	# A shot belongs to the room it was taken in. An ordinary doorway poses no
	# departure, so `_stand_player_up()` never ran for it and the rig kept the
	# framed point and the focus layers of the room the player just left: a shot
	# still gliding out would pull the new room's camera towards a point in the
	# old one. Every location change starts on the default framing.
	#
	# This runs *before* the arrival bookkeeping for a reason: a room's own hook on
	# `LocationHost.location_entered` (the yard's resident standing in his doorway)
	# runs inside the swap, and those hooks may deliberately set a roll or a framing
	# for the place being entered. They are the room asking for a shot; only the
	# shot of the room just left is removed here.
	_reset_camera_framing()

	var entered := _locations.get_current()
	if entered != null:
		destination_id = entered.location_id
	_game_state.set_flag(StoryFlags.CURRENT_LOCATION, destination_id)
	var arrival_flags: Dictionary = options.get("arrival_flags", {})
	for flag: Variant in arrival_flags:
		_game_state.set_flag(StringName(String(flag)), arrival_flags[flag])
	_apply_arrival(destination_id)
	if _hud != null:
		_hud.clear_prompt()
	update_exit_prompt()

	var arrival: Callable = options.get("arrival", Callable())
	if arrival.is_valid():
		await arrival.call(_player, _ui.fade)
	else:
		# Story time, like every authored wait: a pause opened mid-transition holds this
		# beat where it is (see `OpeningSequence.wait_seconds()`).
		await _host.get_tree().create_timer(0.3, false).timeout
		await _ui.fade.fade_from_black(0.9)
	await _walk_off_entry()

	# The arrival line plays after the transition beat releases the lock, otherwise
	# the beat that plays the conversation would wait for itself.
	_host.end_beat()
	_play_arrival_beat(destination_id, StringName(options.get("arrival_conversation", &"")))
	return true


## The few steps a doorway asks for before control comes back (`LocationHost.ENTRY_WALK_META`):
## out from under the fire door and off its step, or down the whole flight from a landing,
## so the way back is behind the player and not under the cursor. Still inside the
## transition beat, so no click can turn it round. A walk the capsule cannot make
## (something parked on the line) is skipped, not forced.
func _walk_off_entry() -> void:
	var target: Variant = _locations.get_entry_walk_target()
	if target == null or _player == null:
		return
	var goal: Vector3 = target
	await StagedActorMotion.walk_down_to(_player, goal)


## Runs a refused transition's `on_failure` once and waits for it, but never longer than
## `FAILURE_RECOVERY_LIMIT` seconds of story time (a timer that stops under the pause menu,
## like every authored wait). The callback is started from a small runner rather than
## awaited directly: a coroutine that dies after an `await` never completes, and awaiting
## it here would hold the beat and the black screen forever.
func _recover_from_refusal(on_failure: Callable, label: String) -> void:
	var state := {"done": false}
	var runner := func() -> void:
		await on_failure.call()
		state["done"] = true
	runner.call()
	if bool(state["done"]):
		return
	var limit := _host.get_tree().create_timer(FAILURE_RECOVERY_LIMIT, false)
	while not bool(state["done"]):
		if limit.time_left <= 0.0:
			OfflineDiagnostics.note("world.recovery_timeout")
			push_error(
				(
					"LocationFlow: the failure recovery for %s did not finish within %.1f s; "
					+ "giving the room back anyway."
				)
				% [label, FAILURE_RECOVERY_LIMIT]
			)
			return
		await _host.get_tree().process_frame


## Undoes whatever a departure did to the body and the view: upright, the camera back on
## the player. The roll itself is the room change's business (`_reset_camera_framing`),
## which runs on every doorway and not only on a posed departure.
func _stand_player_up() -> void:
	if _player == null:
		return
	_player.set_wake_pose(0.0)
	if _player.visual != null:
		_player.visual.position.x = 0.0
		_player.visual.position.z = 0.0
	_reset_camera_framing()


## Puts the view back on the player: the framed point goes, every focus layer with it,
## and the roll is unwound. A shot belongs to the room it was taken in, and a location
## change is a new room whatever else was on screen.
##
## The roll used to be reset only by `_stand_player_up()`, which runs only when a
## transition poses a `departure` - one exit in the shipped game (the curtain fall). The
## other fifty-ish doorways therefore carried the old room's roll into the new one: the
## camera arrived visibly tilted, and it stayed tilted for as long as nothing else wrote
## a roll. In practice that is every doorway taken while a beat that rolls the view is
## still running - a fall, a wake, any staged departure whose beat ends by leaving the
## room - and the tilt then reads as the camera having "turned" on arrival.
##
## The focus director is cleared first so it forgets the interactables the freed room
## owned; its own record would otherwise hold a subject that no longer exists.
func _reset_camera_framing() -> void:
	if _player == null or _player.camera_rig == null:
		return
	var focus: CameraFocusDirector = _host.get_camera_focus() if _host.has_method(&"get_camera_focus") else null
	if focus != null:
		focus.clear()
	_player.camera_rig.clear_framing(0.0)


## The part of arriving that is data: the objective line, the flags this room sets,
## and the companion finally starting to follow.
func _apply_arrival(location_id: StringName) -> void:
	# Leaving the room is what starts the companion, not the dialogue choice: a player
	# who stays at the desk and walks out ten minutes later gets the same Q.
	# But if the arrival was from the curtain fall, Q was left behind in the classroom!
	# Nor does Q come along through the rear door: skipping class (`skipped_class`) is the
	# protagonist's own check and his own exit, before any dismissal, and Q stays at his desk.
	var fell_from_curtain := StoryFlags.has_curtain_landing(_game_state)
	if fell_from_curtain or _has_flag(StoryFlags.SKIPPED_CLASS):
		if _companion != null and (fell_from_curtain or _companion.is_joined()):
			_companion.leave()
	elif _companion != null and not _companion.is_joined():
		if location_id != &"classroom" and _has_flag(StoryFlags.CLASS_DISMISSED):
			_companion.join()

	var entry := _catalog.get_entry(location_id) if _catalog != null else null
	if entry == null:
		# A room the catalog does not describe still works; it just says nothing
		# about itself, which is a reasonable thing for a debug room to do.
		return
	for flag: StringName in entry.arrival_flags:
		_game_state.set_flag(flag, true)
	if not entry.objective.is_empty() and _hud != null:
		_hud.set_objective(entry.objective)


## The first line a location says about itself, once - or, when the way in was not an
## ordinary one, the line the caller asked for instead (`override`).
func _play_arrival_beat(location_id: StringName, override: StringName = &"") -> void:
	# The checkpoint comes last in every branch: after the line that this room had to
	# say, so the flags it set are in the file, and outside the beat, so nothing that
	# owns the lock is serialised half-applied.
	if not String(override).is_empty():
		await _host.begin_beat()
		await _host.play_conversation(override)
		_host.end_beat()
		_checkpoint(location_id)
		return
	var entry := _catalog.get_entry(location_id) if _catalog != null else null
	if entry == null or String(entry.arrival_conversation).is_empty():
		_checkpoint(location_id)
		return
	if String(entry.arrival_flag).is_empty() or _has_flag(entry.arrival_flag):
		_checkpoint(location_id)
		return
	await _host.begin_beat()
	await _host.play_conversation(entry.arrival_conversation)
	_host.end_beat()
	_checkpoint(location_id)


func _checkpoint(location_id: StringName) -> void:
	if _host != null and _host.has_method("autosave"):
		_host.autosave("arrival:%s" % String(location_id))


# --- The end of the implemented slice --------------------------------------


func _finish_slice(exit: LocationExit) -> void:
	_finished = true
	_host.sync_player_locks()
	# The last checkpoint of the build: everything the ending decided is in the file
	# before the card goes up.
	if _host.has_method("autosave"):
		_host.autosave(&"slice_end")
	await _ui.fade.fade_to_black(1.0)
	var title := exit.end_card_title
	var body := exit.end_card_body
	if not exit.end_card_key.is_empty():
		var title_key := "%s.title" % exit.end_card_key
		var body_key := "%s.body" % exit.end_card_key
		if L10n.has_key(title_key):
			title = L10n.t(title_key)
		if L10n.has_key(body_key):
			body = L10n.t(body_key)
	var score := _host.get_node_or_null(^"ScoreDirector") as ScoreDirector
	if score != null:
		score.show_ending()
	var recap := _compose_run_recap()
	_ui.end_card.present(title, body, L10n.t("ui.end_hint"), recap)


func _compose_run_recap() -> Dictionary:
	var entries: Array[NarrativeEntry] = []
	var narrative := _host.get_node_or_null(^"/root/NarrativeState") if _host != null else null
	if narrative != null and narrative.has_method("get_entries"):
		entries = narrative.get_entries()
	var journal_catalog: JournalCatalog = null
	if _dialogue != null:
		journal_catalog = JournalCatalog.build(
			_dialogue.get_dialogue_library(), _dialogue.get_inspection_library()
		)
	return RunRecapComposer.compose(
		entries, journal_catalog, _catalog, _game_state, L10n.current
	)


# --- The one story-dependent prompt ---------------------------------------


## The classroom door is the only exit whose prompt changes with the story.
##
## This used to match on `destination_id == "corridor"`, which also matched the
## street's return exit once the street existed: walking out of the school and
## standing at that door showed "Leave the classroom" in the middle of the street.
## The door is identified by its own id now, and the street exit keeps the prompt its
## scene gives it.
func update_exit_prompt() -> void:
	if _host == null or not _host.is_inside_tree():
		return
	var dismissed := _has_flag(StoryFlags.CLASS_DISMISSED)
	var door: LocationExit = null
	for node in _host.get_tree().get_nodes_in_group(EXIT_GROUP):
		var candidate := node as LocationExit
		if candidate != null and candidate.interact_id == COMPLETION_DOOR_ID:
			door = candidate
			break
	if door == null:
		return
	if dismissed:
		door.set_prompt("prompt.door_leave")
	else:
		door.clear_prompt_override()


func _has_flag(flag: StringName) -> bool:
	if _game_state == null:
		return false
	return bool(_game_state.get_flag(flag, false))
