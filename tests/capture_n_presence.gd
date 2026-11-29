extends SceneTree
## #166 evidence: the classroom from the game camera before substitute teacher N comes in,
## once she has, and after the player has left the room and come back. The classroom-event
## rework adds the three frames the wait phase owes as evidence: the room after Q's talk
## with the bell still pending (the explorable wait), the wall clock offered as a target
## with its prompt, and the clock's inspection open.
##
## Needs a real display and renderer (the playthrough workflow runs it under Xvfb); a
## headless run is refused, because a frame from the dummy renderer proves nothing. The
## frames go to `N_PRESENCE_EVIDENCE_DIR` (default `user://n_presence`), a small JPEG of
## each is printed as a `CROP: <name> <base64>` line for the run's annotations, and each
## entry frame also prints an `EVIDENCE {json}` record for the relay (`pack --set entry`).
##
## The story is driven as `tests/n_presence_test.gd` drives it - the real main scene, the
## bell already rung, lines continued and doors used through the same calls the UI makes -
## and each frame is taken from the same spot in the room, looking at the lectern.

const Harness = preload("res://tests/test_harness.gd")
const EvidenceContract = preload("res://tests/evidence_contract.gd")
const MAIN := "res://scenes/main/main.tscn"
const SETTINGS_SCRIPT := "res://scripts/autoload/settings_manager.gd"
const SESSION_SCRIPT := "res://scripts/ui/game_session.gd"
const TIME_SCALE := 4.0
## Where the player stands for every frame: the aisle in front of the stage, facing it.
const VIEW_FROM := Vector3(0.0, 0.0, 0.25)
## Where the player stands for the clock frames: east of the lectern and the set square,
## facing west, where the wall clock's score wins the target scan outright.
const CLOCK_VIEW_FROM := Vector3(2.6, 0.0, -4.0)
const CROP_SIZE := Vector2i(320, 180)

var _failures: Array[String] = []
var _out := "user://n_presence"
var _state: Node = null
var _world: Node = null
var _sequence: OpeningSequence = null
var _dialogue: DialogueController = null
var _host: LocationHost = null
var _player: PlayerController = null
var _interaction: InteractionController = null


func _initialize() -> void:
	Harness.arm_watchdog(self, 240.0, "capture_n_presence.gd")
	call_deferred("_run")


func _run() -> void:
	if DisplayServer.get_name() == "headless":
		Harness.finish(self, ["A real display/renderer is required; headless is not evidence."], "")
		return
	var from_env := OS.get_environment("N_PRESENCE_EVIDENCE_DIR")
	if not from_env.is_empty():
		_out = from_env
	var error := DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(_out))
	if error != OK:
		Harness.finish(self, ["Cannot create the evidence folder: %s" % error_string(error)], "")
		return
	var autoloads := Harness.ensure_state_autoloads(self)
	_state = autoloads["game_state"]
	Harness.clear_session_state(self)
	var settings := Harness.ensure_autoload(self, "Settings", SETTINGS_SCRIPT)
	Harness.ensure_autoload(self, "Session", SESSION_SCRIPT)
	if settings != null:
		settings.call("reset_to_defaults")
	# The wait phase first: the talk is over, the imagined lesson was skipped, and the
	# bell has not rung. The three entry frames are taken here; `bell_rung` is set
	# afterwards, before the #166 frames, exactly as the older fixture did.
	for flag: StringName in [
		StoryFlags.MET_Q, StoryFlags.Q_FIRST_TALK_DONE, StoryFlags.EXPECTATION_SKIPPED,
	]:
		_state.set_flag(flag, true)
	_state.set_flag(StoryFlags.OBJECTIVE_KEY, "objective.bell")

	_world = (load(MAIN) as PackedScene).instantiate()
	_sequence = _world.get_node(^"OpeningSequence") as OpeningSequence
	_sequence.autostart = false
	root.add_child(_world)
	await _frames(3)
	_dialogue = _world.get_node(^"DialogueController") as DialogueController
	_host = _world.get_node(^"LocationHost") as LocationHost
	_player = _world.get_node(^"Player") as PlayerController
	_interaction = _player.get_node(^"InteractionController") as InteractionController
	var voices := _world.get_node_or_null(^"InnerVoiceDirector")
	if voices != null:
		voices.set_process(false)
	_sequence.allow_player_control()
	_sequence.sync_player_locks()
	(_world.get_node(^"GameUI") as GameUI).fade.set_clear()

	# 0a. The wait phase: Q's talk is over, the bell's lead-in is still pending, the
	# room belongs to the player. N must stay hidden and the bell must stay silent.
	await _view_the_lectern()
	await _entry_frame("entry_1_waiting", "waiting", func() -> String:
		if bool(_state.get_flag(StoryFlags.BELL_RUNG, false)):
			return "the bell rang during the wait phase"
		return _n_or_control_problem())

	# 0b. The wall clock offered as a target, with its own localized prompt.
	await _clock_target_frame()

	# 0c. The clock's inspection open on screen.
	await _clock_inspection_frame()

	# The #166 frames start where they always have: the bell has rung, N has not
	# come in.
	_state.set_flag(StoryFlags.BELL_RUNG, true)

	# 1. Before: the bell has rung, the substitute has not come in.
	await _view_the_lectern()
	_report("before", false)
	await _shot("n166_1_before.png")

	# 2. She has come in, taken the register and let the class go.
	Engine.time_scale = TIME_SCALE
	_sequence.start()
	await _pump_until(
		func() -> bool: return bool(_state.get_flag(StoryFlags.CLASS_DISMISSED, false)) \
			and not _dialogue.is_busy() and _player.is_control_enabled(),
		120.0, "N to come in and dismiss the class"
	)
	Engine.time_scale = 1.0
	await _view_the_lectern()
	_report("arrived", true)
	await _shot("n166_2_arrived.png")

	# 3. Out to the walkway and back in: a new instance of the classroom.
	Engine.time_scale = TIME_SCALE
	await _use_exit(&"classroom_door", &"corridor")
	await _use_exit(&"back_to_classroom", &"classroom")
	Engine.time_scale = 1.0
	await _view_the_lectern()
	_report("re-entered", true)
	await _shot("n166_3_reentered.png")

	_world.queue_free()
	await _frames(3)
	Harness.clear_session_state(self)
	Harness.finish(self, _failures, "N's frames: before, arrived, re-entered (%s)." % _out)


func _view_the_lectern() -> void:
	_player.teleport(Transform3D(Basis(Vector3.UP, 0.0001), VIEW_FROM))
	await _frames(40)


## Whether N is on stage right now.
func _n_shown() -> bool:
	var room := _host.get_current()
	var n := room.find_actor(&"n") if room != null else null
	return n != null and n.is_visible_in_tree()


## What is wrong with a wait-phase frame, or "" when it shows the room it must: the
## player in control, nobody talking, N still hidden.
func _n_or_control_problem() -> String:
	if _n_shown():
		return "N is visible before her entrance"
	if not _player.is_control_enabled():
		return "the player lost control during the wait phase"
	if _dialogue.is_busy():
		return "a conversation is open during the wait phase"
	return ""


## One entry frame: view, check, shot, JPEG and its EVIDENCE record.
func _entry_frame(stem: String, moment: String, problem_probe: Callable) -> void:
	await _frames(20)
	var problem := String(problem_probe.call())
	if not problem.is_empty():
		_failures.append("%s: %s." % [stem, problem])
	await _shot(stem + ".png")
	await _entry_record(stem, moment)


## Stands where the clock wins the scan, waits for it to be offered, and photographs
## the prompt that names it.
func _clock_target_frame() -> void:
	_player.teleport(Transform3D(Basis(Vector3.UP, PI / 2.0), CLOCK_VIEW_FROM))
	var offered: Interactable = null
	var waited := Time.get_ticks_msec() + 20000
	while Time.get_ticks_msec() < waited and offered == null:
		await physics_frame
		var target := _interaction.get_current_target()
		if target != null and target.interact_id == &"clock":
			offered = target
	if offered == null:
		_failures.append("entry_2_clock_prompt: the clock was never offered from the wall spot.")
		await _shot("entry_2_clock_prompt.png")
		await _entry_record("entry_2_clock_prompt", "clock_prompt")
		return
	var prompt := _dialogue.get_interact_prompt(offered)
	var hud_prompt := _prompt_text()
	if hud_prompt != prompt:
		_failures.append("entry_2_clock_prompt: the HUD reads '%s', the clock's prompt is '%s'."
			% [hud_prompt, prompt])
	await _frames(20)
	await _shot("entry_2_clock_prompt.png")
	await _entry_record("entry_2_clock_prompt", "clock_prompt")


## Activates the clock through the same path the E key takes and photographs the
## inspection text, then closes it the way the player does.
func _clock_inspection_frame() -> void:
	var room := _host.get_current()
	var clock := room.find_interactable(&"clock") if room != null else null
	if clock == null:
		_failures.append("entry_3_clock_inspection: the classroom has no clock interactable.")
		return
	_interaction.request_activation(clock)
	var opened := await _pump_until(
		func() -> bool:
			return _dialogue.is_busy() \
				and String(_dialogue.get_current_line().get("inspection_id", "")) == "classroom_clock",
		15.0, "the clock's inspection to open"
	)
	if not opened:
		await _shot("entry_3_clock_inspection.png")
		await _entry_record("entry_3_clock_inspection", "clock_inspection")
		return
	await _frames(20)
	await _shot("entry_3_clock_inspection.png")
	await _entry_record("entry_3_clock_inspection", "clock_inspection")
	var until := Time.get_ticks_msec() + 15000
	while _dialogue.is_busy() and Time.get_ticks_msec() < until:
		_dialogue.advance_presentation()
		await process_frame


## The HUD's prompt line, asked the way a player sees it (empty when none).
func _prompt_text() -> String:
	var hud := (_world.get_node(^"GameUI") as GameUI).hud
	return hud.get_prompt_text() if hud != null else ""


## Prints the EVIDENCE record one entry frame owes the relay.
func _entry_record(stem: String, moment: String) -> void:
	await RenderingServer.frame_post_draw
	var image := root.get_texture().get_image()
	if image == null or image.is_empty():
		_failures.append("%s: no frame was rendered for its record." % stem)
		return
	var record := {
		"frame": stem,
		"size": [image.get_width(), image.get_height()],
		"godot": "%d.%d.%d" % [
			int(Engine.get_version_info().get("major", 0)),
			int(Engine.get_version_info().get("minor", 0)),
			int(Engine.get_version_info().get("patch", 0)),
		],
		"shows": {
			"kind": "entry",
			"moment": moment,
			"scene": "classroom",
			"locale": L10n.current,
			"bell_rung": bool(_state.get_flag(StoryFlags.BELL_RUNG, false)),
			"n_visible": _n_shown(),
			"inspection": "classroom_clock" if moment != "waiting" else "",
			"prompt": _prompt_text() if moment == "clock_prompt" else "",
		},
	}
	print(EvidenceContract.evidence_line(record))


## Prints where N is and whether she is shown, and holds the frame to what it must show.
func _report(moment: String, expect_shown: bool) -> void:
	var room := _host.get_current()
	var n := room.find_actor(&"n") if room != null else null
	if n == null:
		_failures.append("%s: the classroom has no N." % moment)
		return
	var points := room.get_waypoint_path(&"NEntryPath")
	var stand: Vector3 = points[points.size() - 1] if not points.is_empty() else Vector3.INF
	var distance := n.global_position.distance_to(stand)
	print("N_PRESENCE %s: room %s, N visible %s at %s, %.3f m from the lectern's stand, %d N(s)" % [
		moment, str(room.get_instance_id()), str(n.is_visible_in_tree()), str(n.global_position),
		distance, _count_n()
	])
	if n.is_visible_in_tree() != expect_shown:
		_failures.append("%s: N is %s." % [moment, "hidden" if expect_shown else "already shown"])
	if expect_shown and distance > 0.05:
		_failures.append("%s: N is %.2f m from the lectern's stand." % [moment, distance])


func _count_n() -> int:
	var count := 0
	for node in get_nodes_in_group("npc_actor"):
		var actor := node as NpcActor
		if actor != null and actor.npc_id == &"n" and not actor.is_queued_for_deletion():
			count += 1
	return count


func _use_exit(exit_id: StringName, destination: StringName) -> void:
	var room := _host.get_current()
	var exit := room.find_interactable(exit_id) if room != null else null
	if exit == null:
		_failures.append("No '%s' to take." % exit_id)
		return
	_interaction.request_activation(exit)
	await _pump_until(
		func() -> bool:
			var current := _host.get_current()
			return current != null and current.location_id == destination \
				and not _dialogue.is_busy() and _player.is_control_enabled(),
		60.0, "'%s' to reach the %s" % [exit_id, destination]
	)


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
	# When the relay asked for one, a full-size JPEG beside the PNG - this is the file
	# `pack --set entry` carries into the annotations.
	EvidenceContract.write_jpeg_copy(image, path)
	var small := image.duplicate() as Image
	small.resize(CROP_SIZE.x, CROP_SIZE.y, Image.INTERPOLATE_LANCZOS)
	print("CROP: %s %s" % [
		file_name.get_basename() + ".jpg", Marshalls.raw_to_base64(small.save_jpg_to_buffer(0.6))
	])


func _pump_until(predicate: Callable, timeout_seconds: float, label: String) -> bool:
	var started := Time.get_ticks_msec()
	while not bool(predicate.call()):
		if _dialogue.is_busy():
			if _dialogue.has_pending_choices():
				_dialogue.select_choice(0)
			else:
				_dialogue.advance_presentation()
		await process_frame
		if Time.get_ticks_msec() - started > int(timeout_seconds * 1000.0):
			_failures.append("Timed out waiting for %s." % label)
			return false
	return true


func _frames(count: int) -> void:
	for _index in count:
		await physics_frame
