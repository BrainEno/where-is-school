extends SceneTree
## Photographs the duty-sheet loop's six states, in the order a player meets them
## (#382): look, prepare, roll, compare, look again, reload. Not a headless
## assertion suite: it runs under Xvfb with a real window (the same flags as
## `capture_exit_views.gd`) and saves what the player sees at each step.
##
## Frames (docs/screenshots/):
##   duty_before_observe  the staff office, the rota's cue lit, nothing read yet
##   duty_check_overlay   the shed sheet's visible check, +1 from the office look
##   duty_result_after    the success line, right after the roll landed
##   duty_notebook_compare the notebook's Compare tab with the completed pair
##   duty_reread_repeat   back in the office: the authored repeat line
##   duty_restored        a save reloaded: the pair is back without re-reading
##
## Every frame is verified from the game's own state before the shutter - the cue
## target, the overlay's own detail text, the success flag, the notebook's row
## ids - so a frame without what its caption claims fails instead of captioning
## a wish. The log is docs/screenshots/DUTY_SHEETS.log; a failure writes
## FAIL_duty_*.png next to the frames.

const Harness = preload("res://tests/test_harness.gd")

const SHOT_DIR := "res://docs/screenshots"
const LOG_NAME := "DUTY_SHEETS.log"
const LOCATIONS_JSON := "res://data/story/locations.json"
const PLAYGROUND_JSON := "res://data/dialogue/en/playground.json"
const INSPECTION_JSON := "res://data/inspections/en/staff_office.json"
const TIMEOUT_SECONDS := 45.0

const OFFICE := &"staff_office"
const OFFICE_SPAWN := &"FromCorridor"
const OFFICE_INSPECTION := &"staff_office_rota"
const OFFICE_ENTRY := &"saw_staff_office_rota"
const OFFICE_TARGET := &"staff_office_rota"
const PLAYGROUND := &"playground"
const PLAYGROUND_SPAWN := &"FromCorridor"
const SHED_TARGET := &"pg_shed_door"
const ROTA_ENTRY := &"pg_rota_read"
const CHECK_NODE := &"ps_ledger_check"
const REPEAT_TEXT := "The boxes are stamped. The names have not been entered."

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
var _narrative: Node = null

var _log_lines: Array[String] = []
var _failures: Array[String] = []


func _initialize() -> void:
	Harness.arm_watchdog(self, 420.0, "capture_duty_sheets_views.gd")
	call_deferred("_run")


func _run() -> void:
	var override := OS.get_environment("DUTY_VIEW_DIR").strip_edges()
	if not override.is_empty():
		_shot_dir = override
		_log_path = _shot_dir + "/" + LOG_NAME
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(_shot_dir))
	_note("duty-sheet view capture started")

	var autoloads := Harness.ensure_state_autoloads(self)
	if autoloads["game_state"] == null or autoloads["narrative_state"] == null:
		await _fail("State autoloads are unavailable.")
		return
	Harness.clear_session_state(self)
	_game_state = autoloads["game_state"]
	_narrative = autoloads["narrative_state"]

	if not await _boot():
		return
	if root.get_texture() == null or root.get_texture().get_image() == null:
		await _fail("The viewport has no image: this is not a real window.")
		return
	_note("viewport: %dx%d" % [
		root.get_texture().get_image().get_width(),
		root.get_texture().get_image().get_height(),
	])

	# 1. Before any of it: the office, the rota's cue lit, nothing read yet.
	if not await _cue_shot(OFFICE, OFFICE_SPAWN, OFFICE_TARGET,
		"duty_before_observe",
		"The staff office before the look: the duty sheet's cue is lit."
	):
		return

	# The look itself, through the controller the player uses.
	_panel_speed_zero()
	if not _dialogue.present_inspection(OFFICE_INSPECTION):
		await _fail("duty_before_observe: the rota could not be presented.")
		return
	await _drain()
	if not bool(_game_state.get_flag(&"seen:staff_office_rota", false)) \
			or not _narrative.call("has_entry", OFFICE_ENTRY):
		await _fail("The office look did not record its entry and seen flag.")
		return
	_note("office look recorded: entry=%s seen flag set" % OFFICE_ENTRY)

	# 2. The shed's visible check, with the +1 the look is worth.
	if not await _cue_shot(PLAYGROUND, PLAYGROUND_SPAWN, SHED_TARGET,
		"duty_check_overlay",
		"The shed window's check: the office look is worth +1."
	):
		return
	var shed := _find_target(SHED_TARGET)
	if shed == null:
		await _fail("duty_check_overlay: the shed interactable is gone.")
		return
	_interaction.request_activation(shed)
	if not await _check_overlay_shot():
		return

	# 3. The success line, and with it the recorded second entry.
	if not await _advance_to_success():
		return
	if not bool(_game_state.get_flag(&"playground_rota_read", false)) \
			or not _narrative.call("has_entry", ROTA_ENTRY):
		await _fail("The success branch did not record pg_rota_read.")
		return
	await _shot(
		"duty_result_after",
		"The success line after the roll: the second entry is recorded."
	)

	# 4. The notebook: the completed pair, from the log the game kept.
	if not await _notebook_shot("duty_notebook_compare",
		"The notebook's Compare tab with the completed duty_sheets pair."
	):
		return

	# 5. Back in the office: the repeat line, and nothing recorded twice.
	if not await _cue_shot(OFFICE, OFFICE_SPAWN, OFFICE_TARGET,
		"duty_reread_repeat",
		"The office again: the authored repeat line, not a second record."
	):
		return
	_panel_speed_zero()
	if not _dialogue.present_inspection(OFFICE_INSPECTION):
		await _fail("duty_reread_repeat: the second look could not be presented.")
		return
	await _frames(2)
	var repeat_text := String(_dialogue.get_current_line().get("text", ""))
	if repeat_text != REPEAT_TEXT:
		await _fail("The second look shows '%s', not the authored repeat." % repeat_text)
		return
	var office_reads := _entry_count(OFFICE_ENTRY)
	await _shot(
		"duty_reread_repeat",
		"Back in the office: the repeat line, the entry count still %d." % office_reads
	)
	await _drain()
	if _entry_count(OFFICE_ENTRY) != office_reads:
		await _fail("The repeat look recorded the entry again.")
		return

	# 6. A save taken, the run torn down, the file reloaded: the pair returns.
	var written: Dictionary = _sequence.call("autosave", "capture")
	if not bool(written.get("ok", false)):
		await _fail("autosave() did not write a file: %s" % str(written))
		return
	_note("autosave written; tearing the run down")
	_main.queue_free()
	for _index in 4:
		await process_frame
	_main = null
	_game_state.clear()
	_narrative.clear()
	if _entry_count(OFFICE_ENTRY) != 0 or _entry_count(ROTA_ENTRY) != 0:
		await _fail("The knowledge log survived a hand wipe.")
		return
	if not await _boot():
		return
	if not _narrative.call("has_entry", OFFICE_ENTRY) \
			or not _narrative.call("has_entry", ROTA_ENTRY):
		await _fail("The reload did not bring both entries back from the file.")
		return
	if not await _notebook_shot("duty_restored",
		"After a reload: the pair is back without reading anything again."
	):
		return

	if _failures.is_empty():
		_note("RESULT: all six duty-sheet views captured.")
		_write_log()
		quit(0)
	else:
		for failure: String in _failures:
			_note("FAILURE: %s" % failure)
		_write_log()
		quit(1)


# --- the world ---------------------------------------------------------------------------------


func _boot() -> bool:
	var packed: PackedScene = load("res://scenes/main/main.tscn")
	if packed == null:
		await _fail("main.tscn could not be loaded.")
		return false
	_main = packed.instantiate()
	var sequence_node := _main.get_node_or_null("OpeningSequence")
	if sequence_node != null:
		sequence_node.set("autostart", false)
	root.add_child(_main)
	await _frames(3)
	_host = _main.get_node_or_null("LocationHost") as LocationHost
	_player = _main.get_node_or_null("Player") as PlayerController
	_dialogue = _main.get_node_or_null("DialogueController") as DialogueController
	_sequence = _main.get_node_or_null("OpeningSequence") as OpeningSequence
	_ui = _main.get_node_or_null("GameUI") as GameUI
	if _player != null:
		_interaction = _player.get_node_or_null("InteractionController") as InteractionController
	if _host == null or _player == null or _interaction == null \
			or _dialogue == null or _sequence == null or _ui == null:
		await _fail("Main did not expose the nodes this capture needs.")
		return false
	_sequence.allow_player_control()
	# The game seeds the dice from the clock; a capture must not depend on what
	# time it happens to run, so the session seed is pinned the way the tests
	# pin it (save_roundtrip does the same). Seed 29 rolls 12 on the shed check.
	_dialogue.set_session_seed(29)
	# With autostart off the wake never runs its fade_from_black; clear the
	# presentation layer so the real rooms are what the camera sees.
	if _ui.fade != null:
		_ui.fade.set_clear()
	var voice := _main.get_node_or_null("InnerVoiceDirector")
	if voice != null:
		voice.set_process(false)
	return true


func _load(loc_id: StringName, spawn_id: StringName) -> bool:
	var entry := _catalog_entry(String(loc_id))
	if entry.is_empty():
		await _fail("Location '%s' is not in data/story/locations.json." % loc_id)
		return false
	if not _host.load_location(
		String(entry["scene"]), spawn_id, _player, loc_id
	):
		await _fail("Could not load %s for the capture." % loc_id)
		return false
	await _frames(3)
	await _settle_dialogue()
	if _ui.fade != null:
		if not await Harness.wait_until(
			func() -> bool: return not _ui.fade.visible, 5.0
		):
			await _fail("The fade never cleared after loading %s." % loc_id)
			return false
	var current := _host.get_current()
	if current == null or current.location_id != loc_id:
		await _fail("Host current location changed while settling (%s)." % loc_id)
		return false
	return true


## Stand on the approach of an interactable, wait for the game itself to light
## the cue, then photograph it. A frame without the cue would caption a wish.
func _cue_shot(
	loc_id: StringName,
	spawn_id: StringName,
	target_id: StringName,
	shot_name: String,
	caption: String,
) -> bool:
	if not await _load(loc_id, spawn_id):
		return false
	var target := _find_target(target_id)
	if target == null:
		await _fail("%s: interactable '%s' not found in %s."
			% [shot_name, target_id, loc_id])
		return false
	_interaction.mouse_targeting = false
	var spawn := _host.get_current().get_spawn(_catalog_spawn(loc_id))
	var into := Vector3.RIGHT
	if spawn != null:
		into = Vector3(
			spawn.global_position.x - target.global_position.x, 0.0,
			spawn.global_position.z - target.global_position.z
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
		var point := target.global_position + into * stand_off + side * lateral
		var ground := _floor_below(point, target.global_position.y + 1.5)
		if absf(ground - target.global_position.y) > 1.5:
			continue
		var yaw := atan2(
			-(target.global_position.x - point.x),
			-(target.global_position.z - point.z)
		)
		_player.teleport(Transform3D(Basis(Vector3.UP, yaw), Vector3(point.x, ground, point.z)))
		await _physics_frames(2)
		if not _interaction.is_in_reach_at(_player.global_position, target):
			continue
		if not _interaction.has_line_of_sight_from(
			_player.global_position + Vector3.UP * 1.5, target
		):
			continue
		if not _interaction.is_seen_by_camera(target):
			continue
		if not await Harness.wait_until(
			func() -> bool: return _interaction.get_current_target() == target, 2.0
		):
			continue
		if not target.is_highlighted():
			continue
		var overlay := OutlineOverlay.for_node(_player)
		if overlay == null or not await Harness.wait_until(
			func() -> bool: return overlay.is_active(), 1.5
		):
			continue
		_note("cue lit for %s at stance off=%.1f side=%.1f" %
			[target_id, stand_off, lateral])
		await _shot(shot_name, caption)
		return true
	await _fail("%s: no stance on the approach lit the cue for '%s'."
		% [shot_name, target_id])
	return false


func _find_target(target_id: StringName) -> Interactable:
	var location := _host.get_current()
	if location == null:
		return null
	for interactable in location.get_interactables():
		if interactable is Interactable and interactable.interact_id == target_id:
			return interactable as Interactable
	return null


# --- the check, the notebook, the save ----------------------------------------------------------


## Drives the shed conversation to its visible check and photographs the overlay
## while its own detail line is on screen.
func _check_overlay_shot() -> bool:
	var started := Time.get_ticks_msec()
	while not _ui.check_overlay.visible:
		if _dialogue.is_busy():
			if _dialogue.has_pending_choices():
				# ps_2's three choices; "Read the sheet in the window." is the
				# middle one while both checks are unrecorded (fresh session).
				_dialogue.select_choice(1)
			else:
				_dialogue.advance_presentation()
		await process_frame
		if float(Time.get_ticks_msec() - started) / 1000.0 > TIMEOUT_SECONDS:
			await _fail("duty_check_overlay: the visible check never appeared.")
			return false
	var detail := _ui.check_overlay.find_child("Detail", true, false)
	var detail_text := String(detail.text) if detail != null else ""
	# The rendered line puts spaces around the modifier ("7 + 1"); the digits
	# are what the check cares about.
	var compact := detail_text.replace(" ", "").replace("　", "")
	if not compact.contains("+1"):
		await _fail("duty_check_overlay: the overlay detail is '%s', not +1." % detail_text)
		return false
	_note("overlay detail: %s" % detail_text)
	await _shot(
		"duty_check_overlay",
		"The visible check with the office look's +1: %s" % detail_text
	)
	return true


## Advances past the check to the success node's own line.
func _advance_to_success() -> bool:
	var ok_text := _success_text()
	if ok_text.is_empty():
		await _fail("ps_ledger_ok text could not be read from playground.json.")
		return false
	var started := Time.get_ticks_msec()
	while String(_dialogue.get_current_line().get("text", "")) != ok_text:
		if _dialogue.is_busy():
			if _dialogue.has_pending_choices():
				_dialogue.select_choice(0)
			else:
				_dialogue.advance_presentation()
		elif not _dialogue.is_busy():
			await _fail("duty_result_after: the conversation ended before the success line.")
			return false
		await process_frame
		if float(Time.get_ticks_msec() - started) / 1000.0 > TIMEOUT_SECONDS:
			await _fail("duty_result_after: the success line never appeared.")
			return false
	await _frames(2)
	return true


## Opens the real pause menu's notebook on the Compare tab, verifies the pair by
## its row ids, photographs, and closes again.
func _notebook_shot(shot_name: String, caption: String) -> bool:
	await _settle_dialogue()
	var menu := _main.get_node_or_null("PauseMenu") as PauseMenu
	if menu == null:
		await _fail("%s: the pause menu is missing." % shot_name)
		return false
	menu.open_journal(true)
	await _frames(3)
	var journal := menu.get_journal_panel()
	if journal == null or not journal.is_open():
		await _fail("%s: the notebook did not open." % shot_name)
		return false
	journal.set_filter(JournalPage.COMPARE)
	await _frames(2)
	var expected: Array[StringName] = [OFFICE_ENTRY, ROTA_ENTRY]
	if journal.get_row_ids() != expected:
		await _fail("%s: the Compare tab shows %s, not the pair."
			% [shot_name, str(journal.get_row_ids())])
		return false
	var card := journal.find_child("Comparison_duty_sheets", true, false)
	if card == null:
		await _fail("%s: the duty_sheets card is missing." % shot_name)
		return false
	await _shot(shot_name, caption)
	menu.close()
	await _frames(2)
	return true


# --- content and plumbing ----------------------------------------------------------------------


func _success_text() -> String:
	var data: Variant = JSON.parse_string(FileAccess.get_file_as_string(PLAYGROUND_JSON))
	if not (data is Dictionary):
		return ""
	var conversations: Dictionary = (data as Dictionary).get("conversations", {})
	var shed: Variant = conversations.get("pg_shed", null)
	if not (shed is Dictionary):
		return ""
	for entry: Variant in ((shed as Dictionary).get("nodes", []) as Array):
		if entry is Dictionary and String((entry as Dictionary).get("id", "")) == "ps_ledger_ok":
			return String((entry as Dictionary).get("text", ""))
	return ""


func _entry_count(entry_id: StringName) -> int:
	var count := 0
	for entry: NarrativeEntry in _narrative.get_entries():
		if entry.entry_id == entry_id:
			count += 1
	return count


func _catalog_entry(loc_id: String) -> Dictionary:
	var file := FileAccess.open(LOCATIONS_JSON, FileAccess.READ)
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


func _panel_speed_zero() -> void:
	var panel := _dialogue.get_node_or_null(_dialogue.panel_path) as DialoguePanel
	if panel != null:
		panel.set_reveal_speed(0.0)


func _drain() -> void:
	var started := Time.get_ticks_msec()
	while _dialogue.is_busy():
		if _dialogue.has_pending_choices():
			_dialogue.select_choice(0)
		else:
			_dialogue.advance_presentation()
		await process_frame
		if float(Time.get_ticks_msec() - started) / 1000.0 > TIMEOUT_SECONDS:
			await _fail("The dialogue never finished draining.")
			return
	await _frames(2)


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
	var small := image.duplicate() as Image
	# The verify job relays this preview in annotation-sized parts (the runner
	# caps a notice at 4096 characters, a step at 10 notices and a job at 50),
	# so the copy that travels is 400x225: enough for a reviewer to recognise
	# the view, while the full PNG stays in the artifact.
	small.resize(400, 225, Image.INTERPOLATE_LANCZOS)
	var preview_dir := _shot_dir + "/preview"
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(preview_dir))
	var preview_err := small.save_jpg("%s/%s.jpg" % [preview_dir, shot_name], 0.5)
	if preview_err != OK:
		_failures.append("Preview %s could not be saved (error %d)." % [shot_name, preview_err])
		return
	_note("preview %s: %s/%s.jpg" % [shot_name, preview_dir, shot_name])


func _fail(reason: String) -> void:
	_failures.append(reason)
	await _shot("FAIL_duty_stopped", "The frame where the capture stopped: %s" % reason)
	for failure: String in _failures:
		_note("FAILURE: %s" % failure)
	_write_log()
	quit(1)


func _note(message: String) -> void:
	var line := "[%s] %s" % [Time.get_time_string_from_system(), message]
	_log_lines.append(line)
	print("DUTYSHEET %s" % line)


func _write_log() -> void:
	var file := FileAccess.open(_log_path, FileAccess.WRITE)
	if file == null:
		push_error("Could not write %s" % _log_path)
		return
	file.store_string("\n".join(_log_lines) + "\n")
	file.close()


func _frames(count: int) -> void:
	for _index in count:
		await process_frame


func _physics_frames(count: int) -> void:
	for _index in count:
		await physics_frame
