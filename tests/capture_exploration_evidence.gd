extends SceneTree
## Evidence for the prologue-as-explorable-scene work: four frames from the real game.
##
## 1. `01_explorable.png`     the classroom with the player in control, mid-room.
## 2. `02_new_interaction.png` facing the desk stationery - one of the new points -
##    with its prompt on screen.
## 3. `03_post_q_wait.png`    the waiting phase after Q's conversation: N has not
##    come in, the player still holds control, and the clock is targetable from here.
## 4. `04_n_entered.png`      N in the room at the lectern, the class dismissed.
##
## Needs a real display and renderer (the capture workflow runs it under Xvfb); a
## headless run is refused, because a frame from the dummy renderer proves nothing.
## Frames go to `EXPLORATION_EVIDENCE_DIR` (default `user://exploration`), and a small
## JPEG of each is printed as a `CROP: <name> <base64>` line for the run's annotations.
##
## The story is driven the way `tests/n_entry_test.gd` drives it - the real main
## scene, the same beat calls, flags written directly where a run would have earned
## them - and every frame is asserted before it is taken.

const Harness = preload("res://tests/test_harness.gd")
const MAIN := "res://scenes/main/main.tscn"
const SETTINGS_SCRIPT := "res://scripts/autoload/settings_manager.gd"
const SESSION_SCRIPT := "res://scripts/ui/game_session.gd"
const TIME_SCALE := 4.0
## Where the player stands for the establishing frame: the aisle, facing the stage.
const VIEW_FROM := Vector3(0.0, 0.0, 0.25)
const CROP_SIZE := Vector2i(320, 180)
## Story seconds of the waiting phase: long enough to photograph, short enough that
## the ring follows the third frame on its own.
const WAIT_DELAY := 3.0

var _failures: Array[String] = []
var _notes: Array[String] = []
var _out := "user://exploration"
var _state: Node = null
var _world: Node = null
var _sequence: OpeningSequence = null
var _dialogue: DialogueController = null
var _host: LocationHost = null
var _player: PlayerController = null
var _interaction: InteractionController = null


func _initialize() -> void:
	Harness.arm_watchdog(self, 300.0, "capture_exploration_evidence.gd")
	call_deferred("_run")


func _run() -> void:
	if DisplayServer.get_name() == "headless":
		Harness.finish(self, ["A real display/renderer is required; headless is not evidence."], "")
		return
	var from_env := OS.get_environment("EXPLORATION_EVIDENCE_DIR")
	if not from_env.is_empty():
		_out = from_env
	var error := DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(_out))
	if error != OK:
		Harness.finish(self, ["Cannot create the evidence folder: %s" % error_string(error)], "")
		return
	var autoloads := Harness.ensure_state_autoloads(self)
	_state = autoloads["game_state"]
	if _state == null:
		Harness.finish(self, ["State autoloads are unavailable."], "")
		return
	Harness.clear_session_state(self)
	var settings := Harness.ensure_autoload(self, "Settings", SETTINGS_SCRIPT)
	Harness.ensure_autoload(self, "Session", SESSION_SCRIPT)
	if settings != null:
		settings.call("reset_to_defaults")

	_world = (load(MAIN) as PackedScene).instantiate()
	_sequence = _world.get_node(^"OpeningSequence") as OpeningSequence
	_sequence.autostart = false
	root.add_child(_world)
	await _frames(3)
	_dialogue = _world.get_node(^"DialogueController") as DialogueController
	_host = _world.get_node(^"LocationHost") as LocationHost
	_player = _world.get_node(^"Player") as PlayerController
	_sequence = _world.get_node(^"OpeningSequence") as OpeningSequence
	_interaction = _player.get_node_or_null(^"InteractionController") as InteractionController
	var voices := _world.get_node_or_null(^"InnerVoiceDirector")
	if voices != null:
		voices.set_process(false)
	_sequence.allow_player_control()
	_sequence.sync_player_locks()
	(_world.get_node(^"GameUI") as GameUI).fade.set_clear()
	await _frames(10)

	# 1. The classroom as the player meets it after the opening hands over: free to
	#    move, nothing on screen, nobody at the lectern yet.
	await _view(VIEW_FROM)
	_expect(
		_player.is_control_enabled() and not _dialogue.is_busy(),
		"explorable: control is not handed over."
	)
	_report("explorable")
	await _shot("01_explorable.png")

	# 2. A representative new interaction: the stationery on the protagonist's desk,
	#    targeted from reach with its prompt on screen.
	var stationery := _find(&"stationery")
	_expect(stationery != null, "interaction: the classroom lost the stationery point.")
	if stationery != null and await _stand_in_reach(stationery):
		_interaction.mouse_targeting = false
		await _frames(10)
		_expect(
			_interaction.get_current_target() == stationery,
			(
				"interaction: facing the stationery selected %s."
				% _name_of(_interaction.get_current_target())
			)
		)
		var prompt := _hud_prompt()
		_expect(not prompt.is_empty(), "interaction: no prompt over the stationery.")
		_notes.append("stationery prompt: %s" % prompt)
	_report("interaction")
	await _shot("02_new_interaction.png")

	# 3. The waiting phase: Q's conversation and the expectation beat are behind the
	#    player, the delay is running, N is still out of the room, and the player -
	#    still in control - can target the clock from here.
	for flag: StringName in [
		StoryFlags.MET_Q,
		StoryFlags.Q_FIRST_TALK_DONE,
		StoryFlags.EXPECTATION_SKIPPED,
	]:
		_state.set_flag(flag, true)
	_sequence._beats.n_entry_delay_seconds = WAIT_DELAY
	var event := _sequence.get_n_entry()
	var waiting := false
	var started := Time.get_ticks_msec()
	# The wait begins the moment the beat runs; start it and photograph the state it
	# holds, driving the conversation the pump below would otherwise have to. The
	# coroutine runs on its own: dismissal (pumped below) is its finish line.
	_drive_arrival()
	while Time.get_ticks_msec() - started < 8000:
		if event != null and event.state_name() == "WAITING":
			waiting = true
			break
		if _dialogue.is_busy():
			if _dialogue.has_pending_choices():
				_dialogue.select_choice(0)
			else:
				_dialogue.advance_presentation()
		await process_frame
	_expect(waiting, "wait: the event never reached WAITING.")
	_expect(
		not bool(_state.get_flag(StoryFlags.BELL_RUNG, false)),
		"wait: the bell rang before the delay was photographed."
	)
	var n := _find_n()
	_expect(n == null or not n.visible, "wait: N is already in the room.")
	_expect(_player.is_control_enabled(), "wait: the waiting player does not hold control.")
	var clock := _find(&"clock")
	if clock != null and await _stand_in_reach(clock):
		_interaction.mouse_targeting = false
		await _frames(10)
		_expect(
			_interaction.get_current_target() == clock,
			"wait: the clock is not targetable during the wait."
		)
		_notes.append("clock prompt while waiting: %s" % _hud_prompt())
	_report("waiting")
	await _shot("03_post_q_wait.png")

	# The driver runs the authored steps (delay, ring, walk, lesson) while the pump
	# below keeps advancing whatever dialogue those steps put on screen.
	Engine.time_scale = TIME_SCALE
	await _pump_until(
		func() -> bool:
			return (
				bool(_state.get_flag(StoryFlags.CLASS_DISMISSED, false))
				and not _dialogue.is_busy()
				and _player.is_control_enabled()
			),
		240.0,
		"N to come in and dismiss the class"
	)
	Engine.time_scale = 1.0
	await _view(VIEW_FROM)
	_report("entered")
	await _shot("04_n_entered.png")

	_world.queue_free()
	await _frames(3)
	Harness.clear_session_state(self)
	print("EXPLORATION frames written to %s: %s" % [_out, " | ".join(_notes)])
	Harness.finish(
		self,
		_failures,
		"explorable classroom, new interaction prompt, post-Q wait, N entered (%s)." % _out
	)


# --- Frame plumbing ---------------------------------------------------------


## Runs the two beats in order: the bell (its own delay, ring and Q's tail), then
## the substitute step. Fire-and-forget from the caller's point of view: the pump
## advances the dialogue these beats await.
func _drive_arrival() -> void:
	await _sequence.call("_beat_bell")
	await _sequence.call("_beat_substitute")


func _view(where: Vector3) -> void:
	_player.teleport(Transform3D(Basis(Vector3.UP, 0.0001), where))
	await _frames(40)


func _shot(file_name: String) -> void:
	await RenderingServer.frame_post_draw
	var image := root.get_texture().get_image()
	if image == null or image.is_empty():
		_failures.append("%s: no frame was rendered." % file_name)
		return
	var path := ProjectSettings.globalize_path(_out.path_join(file_name))
	var error := image.save_png(path)
	if error != OK:
		_failures.append("%s could not be written: %s" % [file_name, error_string(error)])
		return
	var small := image.duplicate() as Image
	small.resize(CROP_SIZE.x, CROP_SIZE.y, Image.INTERPOLATE_LANCZOS)
	print(
		(
			"CROP: %s %s"
			% [
				file_name.get_basename() + ".jpg",
				Marshalls.raw_to_base64(small.save_jpg_to_buffer(0.6))
			]
		)
	)


func _report(moment: String) -> void:
	var room := _host.get_current()
	var n := room.find_actor(&"n") if room != null else null
	var points: PackedVector3Array = []
	if room != null:
		points = room.get_waypoint_path(&"NEntryPath")
	var stand: Vector3 = points[points.size() - 1] if not points.is_empty() else Vector3.INF
	var distance := n.global_position.distance_to(stand) if n != null else INF
	var event := _sequence.get_n_entry()
	print(
		(
			"EXPLORATION %s: state %s, N visible %s at %.2f m from the stand, control %s, prompt '%s'"
			% [
				moment,
				event.state_name() if event != null else "?",
				str(n.is_visible_in_tree()) if n != null else "absent",
				distance,
				str(_player.is_control_enabled()),
				_hud_prompt(),
			]
		)
	)


func _pump_until(predicate: Callable, timeout_seconds: float, label: String) -> bool:
	var started := Time.get_ticks_msec()
	while not bool(predicate.call()):
		if _dialogue.is_busy():
			if _dialogue.has_pending_choices():
				_dialogue.select_choice(0)
			else:
				_dialogue.advance_presentation()
		await process_frame
		if (
			timeout_seconds > 0.0
			and Time.get_ticks_msec() - started > int(timeout_seconds * 1000.0)
		):
			_failures.append("Timed out waiting for %s." % label)
			return false
	return true


## Stands somewhere the interaction sensor can reach `target`, facing it, with the
## pointer out of the way (the same navigation snap the tests use).
## Stand at the first nearby point on the navmesh from which the controller itself
## picks `target`: facing scoring is the game's, so a pose that merely reaches is
## not enough when a neighbour (the schoolbag on the same desk) would win instead.
## The first merely-reachable pose is kept as a fallback so the caller's own
## expectation can name whatever did win.
func _stand_in_reach(target: Interactable) -> bool:
	var map := _player.navigation_agent.get_navigation_map()
	var origin := target.global_position
	_interaction.mouse_targeting = false
	var fallback: Dictionary = {}
	for radius: float in [1.0, 1.4, 1.8]:
		for index in 16:
			var angle := TAU * float(index) / 16.0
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
			if fallback.is_empty():
				fallback = {"position": snapped, "yaw": yaw}
			_player.teleport(
				Transform3D(Basis(Vector3.UP, yaw), Vector3(snapped.x, snapped.y + 0.05, snapped.z))
			)
			await _frames(8)
			_interaction.refresh_target()
			if _interaction.get_current_target() == target:
				return true
	if not fallback.is_empty():
		var pos: Vector3 = fallback["position"]
		var yaw: float = fallback["yaw"]
		_player.teleport(
			Transform3D(Basis(Vector3.UP, yaw), Vector3(pos.x, pos.y + 0.05, pos.z))
		)
		await _frames(8)
		_interaction.refresh_target()
		return true
	return false


func _hud_prompt() -> String:
	var ui := _world.get_node_or_null(^"GameUI") as GameUI
	if ui == null or ui.hud == null:
		return ""
	return ui.hud.get_prompt_text()


func _find(interact_id: StringName) -> Interactable:
	var room := _host.get_current() if _host != null else null
	return room.find_interactable(interact_id) if room != null else null


func _find_n() -> NpcActor:
	var room := _host.get_current() if _host != null else null
	return room.find_actor(&"n") if room != null else null


func _name_of(node: Variant) -> String:
	var interactable := node as Interactable
	return String(interactable.interact_id) if interactable != null else "nothing"


func _expect(condition: bool, message: String) -> void:
	if not condition:
		_failures.append(message)


func _frames(count: int) -> void:
	for _index in count:
		await physics_frame
