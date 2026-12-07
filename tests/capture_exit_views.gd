extends SceneTree
## Photographs the exit-interaction views the #470 interaction matrix documents.
##
## Not a headless assertion suite: it runs under Xvfb with a real window (the
## same flags as `capture_playthrough.gd`) and saves what the player sees when
## an exit is used the way the matrix records it - cue lit, then a real travel
## and the arrival heading on the other side.
##
## Frames (docs/screenshots/):
##   exit_teaching_block        a teaching-block door in the corridor, cue lit
##   exit_fence_gap             the yard's iron-fence gap (the milestone end), cue lit
##   exit_playground_to_corridor the yard's way back into the corridor, cue lit
##   exit_transition_before     one door taken for real: the stance facing it, cue lit
##   exit_transition_after      the arrival in the next room, way back behind the player
##
## The log is docs/screenshots/EXIT_VIEWS.log; a failure writes FAIL_exit_*.png
## next to the frames. Every cue-lit frame is verified from the game's own state
## (`get_current_target()`, `is_highlighted()`, the outline overlay) before the
## shutter, so a frame without the cue it claims to show fails instead of
## captioning a wish.

const Harness = preload("res://tests/test_harness.gd")

const SHOT_DIR := "res://docs/screenshots"
const LOG_NAME := "EXIT_VIEWS.log"
const TIMEOUT_SECONDS := 8.0

var _shot_dir := SHOT_DIR
var _log_path := SHOT_DIR + "/" + LOG_NAME
var _main: Node = null
var _host: LocationHost = null
var _player: PlayerController = null
var _interaction: InteractionController = null
var _dialogue: DialogueController = null
var _sequence: OpeningSequence = null
var _ui: GameUI = null
var _game_state: Node = null

var _log_lines: Array[String] = []
var _failures: Array[String] = []


func _initialize() -> void:
	Harness.arm_watchdog(self, 420.0, "capture_exit_views.gd")
	call_deferred("_run")


func _run() -> void:
	# The capture workflow points this at its evidence folder so the frames do
	# not mix with the playthrough's own docs/screenshots staging; locally it
	# defaults to docs/screenshots like every other capture script.
	var override := OS.get_environment("EXIT_VIEW_DIR").strip_edges()
	if not override.is_empty():
		_shot_dir = override
		_log_path = _shot_dir + "/" + LOG_NAME
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(_shot_dir))
	_note("exit view capture started")
	var autoloads := Harness.ensure_state_autoloads(self)
	if autoloads["game_state"] == null or autoloads["narrative_state"] == null:
		await _fail("State autoloads are unavailable.")
		return
	Harness.clear_session_state(self)
	_game_state = autoloads["game_state"]

	var packed: PackedScene = load("res://scenes/main/main.tscn")
	if packed == null:
		await _fail("main.tscn could not be loaded.")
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
	_ui = _main.get_node_or_null("GameUI") as GameUI
	if _player != null:
		_interaction = _player.get_node_or_null("InteractionController") as InteractionController
	if _host == null or _player == null or _interaction == null or _dialogue == null or _sequence == null:
		await _fail("Main did not expose the nodes this capture needs.")
		return
	_sequence.allow_player_control()
	# With autostart off the wake never runs its fade_from_black, so the
	# presentation layer would sit opaque over every frame from here on.
	# Clearing it is presentation only: the rooms behind it are the real ones.
	if _ui != null and _ui.fade != null:
		_ui.fade.set_clear()
	var voice := _main.get_node_or_null("InnerVoiceDirector")
	if voice != null:
		voice.set_process(false)
	if root.get_texture() == null or root.get_texture().get_image() == null:
		await _fail("The viewport has no image: this is not a real window.")
		return
	_note("viewport: %dx%d" % [
		root.get_texture().get_image().get_width(),
		root.get_texture().get_image().get_height(),
	])

	# 1. A teaching-block door from inside the corridor, cue lit.
	if not await _cue_lit_shot(
		"corridor", "FromSchoolyard", "to_schoolyard",
		"exit_teaching_block",
		"The yard door of the teaching block, outline and prompt lit."
	):
		return

	# 2. The yard's fence gap (the milestone end): selectable, no travel.
	if not await _cue_lit_shot(
		"playground", "FromCorridor", "pg_gap_in_fence",
		"exit_fence_gap",
		"The iron-fence gap in the yard (milestone end), outline lit."
	):
		return

	# 3. The yard's way back into the corridor, cue lit. FromCorridor is the
	# marker on that very door's threshold (FromSchoolyard is corridor's own
	# arrival spawn - playground has no such marker and refuses the load).
	if not await _cue_lit_shot(
		"playground", "FromCorridor", "pg_to_corridor",
		"exit_playground_to_corridor",
		"The yard entrance that leads back into the corridor, outline and prompt lit."
	):
		return

	# 4. One door taken for real: stance facing it, then the arrival heading.
	if not await _transition_pair():
		return

	if _failures.is_empty():
		_note("RESULT: all exit views captured.")
		_write_log()
		quit(0)
	else:
		for failure: String in _failures:
			_note("FAILURE: %s" % failure)
		_write_log()
		quit(1)


## Stand on the approach of `exit_id`, wait for the game itself to light the cue,
## then photograph it. Returns false (after failing the capture) when the cue
## never lights - a frame without the cue would caption a wish.
func _cue_lit_shot(
	loc_id: String,
	spawn_id: String,
	exit_id: String,
	shot_name: String,
	caption: String,
) -> bool:
	if not await _load(loc_id, spawn_id):
		return false
	var exit := _find_exit(exit_id)
	if exit == null:
		await _fail("%s: exit '%s' not found in %s." % [shot_name, exit_id, loc_id])
		return false
	if not await _light_cue(exit, shot_name):
		return false
	await _shot(shot_name, caption)
	return true


func _transition_pair() -> bool:
	if not await _load("corridor", "FromSchoolyard"):
		return false
	var exit := _find_exit("to_schoolyard")
	if exit == null:
		await _fail("exit_transition_before: corridor/to_schoolyard not found.")
		return false
	if not await _light_cue(exit, "exit_transition_before"):
		return false
	await _shot(
		"exit_transition_before",
		"Facing the yard door in the corridor, cue lit, before the transition."
	)

	# The same intent path E and a click share (issue #470's activation column).
	_interaction.request_activation(exit)
	var changed := await Harness.wait_until(
		func() -> bool:
			return _host.get_current() != null and _host.get_current().location_id == &"playground",
		TIMEOUT_SECONDS
	)
	if not changed:
		await _fail("exit_transition_after: the yard door did not reach the playground.")
		return false
	await _settle_dialogue()
	await _frames(4)
	if _ui != null and _ui.fade != null:
		if not await Harness.wait_until(
			func() -> bool: return not _ui.fade.visible, 5.0
		):
			await _fail("exit_transition_after: the fade never cleared after arrival.")
			return false

	# What J6 records: after the arrival (and its entry walk) the way back sits
	# behind the player. Measured here from the game's own vectors.
	var landed := _host.get_current()
	var back := _find_exit("pg_to_corridor")
	if landed == null or back == null:
		await _fail("exit_transition_after: playground or the way back is missing after travel.")
		return false
	var to_back := Vector3(
		back.global_position.x - _player.global_position.x, 0.0,
		back.global_position.z - _player.global_position.z
	)
	var dot := 0.0
	if to_back.length() > 0.05:
		dot = _player.get_facing_direction().normalized().dot(to_back.normalized())
	_note(
		"arrival facing: player=%s way_back_dot=%.2f (negative = behind), spawn=%s" % [
			str(_player.get_facing_direction()), dot, str(landed.location_id),
		]
	)
	if dot >= 0.0:
		await _fail(
			"exit_transition_after: the way back is not behind the player (dot %.2f)." % dot
		)
		return false
	await _shot(
		"exit_transition_after",
		"Arrived in the yard: the corridor door now sits behind the player."
	)
	return true


# --- world helpers -----------------------------------------------------------


func _load(loc_id: String, spawn_id: String) -> bool:
	var entry := _catalog_entry(loc_id)
	if entry.is_empty():
		await _fail("Location '%s' is not in data/story/locations.json." % loc_id)
		return false
	if not _host.load_location(
		String(entry["scene"]), StringName(spawn_id), _player, StringName(loc_id)
	):
		await _fail("Could not load %s/%s for the capture." % [loc_id, spawn_id])
		return false
	await _frames(3)
	await _settle_dialogue()
	# The load's fade-from-black is presentation, not a beat: a frame shot
	# mid-fade would be black and caption a door nobody can see.
	if _ui != null and _ui.fade != null:
		if not await Harness.wait_until(
			func() -> bool: return not _ui.fade.visible, 5.0
		):
			await _fail("The fade never cleared after loading %s." % loc_id)
			return false
	var current := _host.get_current()
	if current == null or current.location_id != StringName(loc_id):
		await _fail("Host current location changed while settling (%s)." % loc_id)
		return false
	return true


## Three stand-offs on the arrival side of the door, each nudged left and right,
## exactly like the matrix runtime test - a stance only counts when the body
## stayed put and the controller's own gates let facing name the exit.
func _light_cue(exit: LocationExit, shot_name: String) -> bool:
	_interaction.mouse_targeting = false
	if not exit.can_interact() and exit.required_flag != &"":
		_game_state.call("set_flag", exit.required_flag, true)
	# The side to stand on comes from the location's default spawn - the same
	# rule the matrix runtime test uses (`_face_and_wait`).
	var spawn := _host.get_current().get_spawn(_catalog_spawn(_host.get_current().location_id))
	var into := Vector3.RIGHT
	if spawn != null:
		into = Vector3(
			spawn.global_position.x - exit.global_position.x, 0.0,
			spawn.global_position.z - exit.global_position.z
		)
		if into.length_squared() < 0.04:
			into = Vector3.RIGHT
		else:
			into = into.normalized()
	var side := Vector3(-into.z, 0.0, into.x)
	var stances: Array = []
	for stand_off: float in [1.6, 1.2, 0.9]:
		for lateral: float in [0.0, 0.5, -0.5]:
			stances.append([stand_off, lateral])
	for stance in stances:
		var stand_off: float = stance[0]
		var lateral: float = stance[1]
		var point := exit.global_position + into * stand_off + side * lateral
		var ground := _floor_below(point, exit.global_position.y + 1.5)
		if absf(ground - exit.global_position.y) > 1.5:
			continue
		var yaw := atan2(
			-(exit.global_position.x - point.x),
			-(exit.global_position.z - point.z)
		)
		_player.teleport(Transform3D(Basis(Vector3.UP, yaw), Vector3(point.x, ground, point.z)))
		await _physics_frames(2)
		if not _interaction.is_in_reach_at(_player.global_position, exit):
			continue
		if not _interaction.has_line_of_sight_from(
			_player.global_position + Vector3.UP * 1.5, exit
		):
			continue
		if not _interaction.is_seen_by_camera(exit):
			continue
		if not await Harness.wait_until(
			func() -> bool: return _interaction.get_current_target() == exit, 2.0
		):
			continue
		if not exit.is_highlighted():
			continue
		var overlay := OutlineOverlay.for_node(_player)
		if overlay == null or not await Harness.wait_until(
			func() -> bool: return overlay.is_active(), 1.5
		):
			continue
		_note(
			"cue lit for %s at stance off=%.1f side=%.1f; facing=%s" % [
				String(exit.interact_id), stand_off, lateral,
				str(_player.get_facing_direction()),
			]
		)
		return true
	await _fail(
		"%s: no stance on the approach lit the cue for '%s'." % [shot_name, String(exit.interact_id)]
	)
	return false


func _find_exit(exit_id: String) -> LocationExit:
	var location := _host.get_current()
	if location == null:
		return null
	for interactable in location.get_interactables():
		if interactable is LocationExit and interactable.interact_id == StringName(exit_id):
			return interactable as LocationExit
	return null


func _catalog_entry(loc_id: String) -> Dictionary:
	var file := FileAccess.open("res://data/story/locations.json", FileAccess.READ)
	if file == null:
		return {}
	var parsed: Variant = JSON.parse_string(file.get_as_text())
	if not (parsed is Dictionary):
		return {}
	var locations: Variant = (parsed as Dictionary).get("locations")
	if not (locations is Dictionary):
		return {}
	return (locations as Dictionary).get(loc_id, {}) as Dictionary


func _catalog_spawn(loc_id: StringName) -> StringName:
	var entry := _catalog_entry(String(loc_id))
	if entry.is_empty():
		return &""
	return StringName(String(entry.get("spawn", "")))


func _floor_below(point: Vector3, from_y: float) -> float:
	var space := get_root().get_world_3d().direct_space_state
	var query := PhysicsRayQueryParameters3D.create(
		Vector3(point.x, from_y, point.z), Vector3(point.x, from_y - 50.0, point.z)
	)
	var hit := space.intersect_ray(query)
	if hit.is_empty():
		return from_y
	return hit["position"].y


# --- capture plumbing --------------------------------------------------------


func _shot(shot_name: String, caption: String) -> void:
	RenderingServer.force_draw(true)
	await process_frame
	await process_frame
	var image: Image = root.get_texture().get_image()
	if image == null:
		_failures.append("No image was available for screenshot %s." % shot_name)
		return
	var path := "%s/%s.png" % [_shot_dir, shot_name]
	var err := image.save_png(path)
	if err != OK:
		_failures.append("Screenshot %s could not be saved (error %d)." % [shot_name, err])
		return
	_note("screenshot %s: %s (%dx%d)" % [shot_name, caption, image.get_width(), image.get_height()])
	# A small JPEG of the same frame for the run's annotations, so a reviewer
	# sees the view without downloading the artifact (same idea as the
	# playthrough's inline crops).
	var small := image.duplicate() as Image
	small.resize(480, 270, Image.INTERPOLATE_LANCZOS)
	# `save_jpg_to_buffer` (Godot spells it jpg); explicit type because the
	# engine rejects `:=` inference here even though gdparse accepts it.
	# Godot's jpeg quality is 0.0-1.0 (an out-of-range value comes back empty).
	var jpeg: PackedByteArray = small.save_jpg_to_buffer(0.6)
	# The byte count goes to the staged log too: if the inline relay ever comes
	# up empty, the artifact says whether the encoder produced anything.
	_note("jpeg %s: %d bytes" % [shot_name, jpeg.size()])
	print("EXITJPEG %s %s" % [shot_name, Marshalls.raw_to_base64(jpeg)])


func _fail(reason: String) -> void:
	_failures.append(reason)
	await _shot("FAIL_exit_stopped", "The frame where the capture stopped: %s" % reason)
	for failure: String in _failures:
		_note("FAILURE: %s" % failure)
	_write_log()
	quit(1)


func _note(message: String) -> void:
	var line := "[%s] %s" % [Time.get_time_string_from_system(), message]
	_log_lines.append(line)
	print("EXITVIEW %s" % line)


func _write_log() -> void:
	var file := FileAccess.open(_log_path, FileAccess.WRITE)
	if file == null:
		push_error("Could not write %s" % _log_path)
		return
	file.store_string("\n".join(_log_lines) + "\n")
	file.close()


func _settle_dialogue() -> void:
	var started := Time.get_ticks_msec()
	while _dialogue.is_busy() or _sequence.is_beat_active():
		if _dialogue.is_busy():
			if _dialogue.has_pending_choices():
				_dialogue.select_choice(0)
			else:
				_dialogue.advance_presentation()
		await process_frame
		if float(Time.get_ticks_msec() - started) / 1000.0 > TIMEOUT_SECONDS:
			return
	await _frames(2)


func _frames(count: int) -> void:
	for _index in count:
		await process_frame


func _physics_frames(count: int) -> void:
	for _index in count:
		await physics_frame
