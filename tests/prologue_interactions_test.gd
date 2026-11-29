extends SceneTree
## The prologue's expanded interaction surface: the classroom interactions added or
## upgraded with the classroom-event rework, on the real main scene with the authored
## sequence parked (autostart off, waiting-phase flags preset), so the checks run in the
## free-roam state the player actually explores in. Nothing here may weaken the sequence
## itself - `prologue_substitute_entry_test.gd` drives the real beats.
##
## 1. **Coverage.** Each new or upgraded interaction (clock, Q's desk, the desk
##    stationery, the classmate's desk, the empty desk, the own-desk record) exists in
##    the instantiated scene, resolves its outline to real meshes, opens its own
##    inspection, records its knowledge entry, and - for Q's desk - sets the flag that
##    unlocks Q's doodle reply.
## 2. **Repeat safety.** A second look reads the repeat text, records nothing new, and
##    changes no flag. The doodle reply plays exactly once; after it, Q falls back to
##    his ordinary conversations.
## 3. **Prompt consistency.** Standing in front of an object offers that object with
##    its localized prompt; walking away clears the prompt; two overlapping objects on
##    the same desk resolve to one stable target every scan, and the HUD prompt always
##    matches the target's own localized prompt. N stays hidden the whole time: no
##    interaction mentions her before she arrives.

const Harness = preload("res://tests/test_harness.gd")
const MAIN := "res://scenes/main/main.tscn"

const TIME_SCALE := 4.0
const WALL_BUDGET := 120.0

## The new and upgraded interactions: interact_id -> inspection_id.
const COVERED := {
	&"clock": &"classroom_clock",
	&"q_desk": &"classroom_q_desk",
	&"stationery": &"classroom_stationery",
	&"classmate_desk": &"classroom_classmate_desk",
	&"empty_desk": &"classroom_empty_desk",
}
## The knowledge record each first read must leave behind (empty when the
## interaction only looks).
const RECORDS := {
	&"clock": "clock_nine_against_the_light",
	&"q_desk": "q_desk_doodles",
	&"classmate_desk": "classmate_has_textbook",
	&"empty_desk": "empty_desk_absent",
	&"own_desk": "own_desk_scratched_name",
}

var check := Harness.Checker.new()
var _state: Node = null
var _narrative: Node = null
var _world: Node = null
var _sequence: OpeningSequence = null
var _dialogue: DialogueController = null
var _player: PlayerController = null
var _interaction: InteractionController = null
var _host: LocationHost = null
var _hud: GameHud = null
var _started: Array[StringName] = []


func _initialize() -> void:
	Harness.arm_watchdog(self, 420.0, "prologue_interactions_test.gd")
	call_deferred("_run")


func _run() -> void:
	var autoloads := Harness.ensure_state_autoloads(self)
	_state = autoloads["game_state"]
	_narrative = autoloads["narrative_state"]
	if _state == null or _narrative == null:
		Harness.finish(self, ["State autoloads are unavailable."], "")
		return
	await _boot()
	if _world == null:
		Harness.finish(self, check.failures, "")
		return
	Engine.time_scale = TIME_SCALE
	await _check_coverage_and_repeat()
	await _check_doodle_route_once()
	await _check_prompt_consistency()
	Engine.time_scale = 1.0
	await _release()
	Harness.clear_session_state(self)
	Harness.finish(
		self, check.failures,
		"The new classroom interactions all open their own inspection, record their "
		+ "knowledge entry once, repeat as a shorter look that changes nothing, route "
		+ "Q's doodle reply exactly once, and keep the prompt on the object it names."
	)


# --- 1 + 2. Coverage and repeat safety --------------------------------------


func _check_coverage_and_repeat() -> void:
	Harness.stage = "coverage and repeat safety"
	for id: StringName in COVERED:
		var interactable := _host.get_current().find_interactable(id)
		check.expect(interactable != null, "The classroom lost its '%s' interactable." % id)
		if interactable == null:
			continue
		check.expect(not String(interactable.inspection_id).is_empty()
			and interactable.inspection_id == COVERED[id],
			"'%s' routes to '%s', not its own inspection."
				% [id, interactable.inspection_id])
		var outline := interactable.get_outline_meshes()
		check.expect(not outline.is_empty(),
			"'%s' resolves no outline meshes; it cannot be discovered." % id)
		await _read_once_and_again(id, interactable, COVERED[id])

	# The upgrade to the own desk: the scratched-out name is now knowledge.
	var own_desk := _host.get_current().find_interactable(&"own_desk")
	check.expect(own_desk != null, "The classroom lost its own desk.")
	if own_desk != null:
		await _read_once_and_again(&"own_desk", own_desk, own_desk.inspection_id)
	check.expect(_narrative.has_entry(&"own_desk_scratched_name"),
		"The scratched-out name never became knowledge.")


func _read_once_and_again(id: StringName, interactable: Interactable, inspection_id: StringName) -> void:
	var record_id: String = RECORDS.get(id, "")
	if not record_id.is_empty():
		check.expect(not _narrative.has_entry(StringName(record_id)),
			"'%s' already carries the '%s' record before being read." % [id, record_id])
	var repeat_text := _inspection_field(inspection_id, "repeat_text")
	var first_text := _inspection_field(inspection_id, "text")
	check.expect(not first_text.is_empty(), "'%s' has no inspection text to show." % id)
	var seen_flag := StoryFlags.inspection_seen_flag(inspection_id)
	var core_before := _core_flags()

	_interaction.request_activation(interactable)
	if not await _pump_until(
		func() -> bool:
			return _dialogue.is_busy() and _current_inspection() == inspection_id,
		15.0, "'%s' to open its inspection" % id
	):
		return
	var line := _dialogue.get_current_line()
	check.expect(String(line.get("variant", "")) == "first",
		"'%s' opened as a repeat (%s) instead of a first look."
			% [id, str(line.get("variant", ""))])
	check.expect(String(line.get("text", "")) == first_text,
		"'%s' opened with the repeat text instead of the first look." % id)
	check.expect(_flag(seen_flag), "'%s' read once but was not marked seen." % id)
	if not record_id.is_empty():
		check.expect(_narrative.has_entry(StringName(record_id)),
			"'%s' read once, but the '%s' record is missing." % [id, record_id])
	await _finish_dialogue()
	var core_after_first := _core_flags()
	check.expect(core_after_first == core_before or id == &"q_desk",
		"'%s' changed story flags on a plain look (%s -> %s)."
			% [id, str(core_before), str(core_after_first)])

	# The second look: shorter, and it must change nothing.
	_interaction.request_activation(interactable)
	if not await _pump_until(
		func() -> bool:
			return _dialogue.is_busy() and _current_inspection() == inspection_id,
		15.0, "'%s' to open again" % id
	):
		return
	line = _dialogue.get_current_line()
	check.expect(String(line.get("variant", "")) == "repeat",
		"'%s' opened again as '%s' instead of a repeat."
			% [id, str(line.get("variant", ""))])
	check.expect(String(line.get("text", "")) == repeat_text,
		"'%s' repeated the full first text instead of the short look." % id)
	if not record_id.is_empty():
		check.expect(_narrative.has_entry(StringName(record_id)),
			"'%s' lost its record on the second read." % id)
	await _finish_dialogue()
	check.expect(_core_flags() == core_after_first,
		"'%s' changed story flags just by being looked at twice." % id)


# --- The Q route: the doodle reply once, then the ordinary talks -------------


func _check_doodle_route_once() -> void:
	Harness.stage = "the doodle reply, once"
	# The desk look in the coverage pass set `q_desk_seen`; Q must answer it now.
	check.expect(_flag(StoryFlags.Q_DESK_SEEN),
		"Looking at Q's desk did not set q_desk_seen.")
	var talk := _host.get_current().find_interactable(&"q_talk")
	check.expect(talk != null, "The classroom lost its Q talk anchor.")
	if talk == null:
		return
	_interaction.request_activation(talk)
	var first := await _pump_until(func() -> bool: return _dialogue.is_busy(), 15.0,
		"Q's doodle reply to start")
	if not first:
		return
	check.expect(_started.count(&"q_doodle") == 1,
		"The route picked '%s' instead of the doodle reply." % str(_started.back()))
	await _finish_dialogue()
	check.expect(_flag(StoryFlags.Q_DOODLE_TOLD), "The doodle reply ended without q_doodle_told.")

	_interaction.request_activation(talk)
	var second := await _pump_until(func() -> bool: return _dialogue.is_busy(), 15.0,
		"Q's ordinary reply to start")
	if second:
		check.expect(_started.count(&"q_doodle") == 1,
			"The doodle reply played again after it was told.")
		await _finish_dialogue()
	check.expect(_flag(StoryFlags.Q_DOODLE_TOLD), "The second talk lost q_doodle_told.")


# --- 3. The prompt always names the object it points at ---------------------


func _check_prompt_consistency() -> void:
	Harness.stage = "prompt consistency"
	var clock := _host.get_current().find_interactable(&"clock")
	var stationery := _host.get_current().find_interactable(&"stationery")
	var own_desk := _host.get_current().find_interactable(&"own_desk")
	var q_desk := _host.get_current().find_interactable(&"q_desk")
	if clock == null or stationery == null or own_desk == null or q_desk == null:
		check.failures.append("The prompt checks lost one of their interactables.")
		return

	# In front of the clock: the clock is offered, with its localized prompt. The
	# clock shares the front wall with the lectern and the set square, so the spot
	# is east of both, facing west, where the clock's score beats theirs.
	_player.teleport(Transform3D(Basis(Vector3.UP, PI / 2.0), Vector3(2.6, 0.0, -4.0)))
	var targeted: Interactable = null
	var frames := 0
	while frames < 60:
		frames += 1
		await physics_frame
		var current := _interaction.get_current_target()
		if current != null and current.interact_id == &"clock":
			targeted = current
			break
	check.expect(targeted != null,
		"Standing in front of the clock for 60 frames never offered it (target %s)."
			% _target_name(_interaction.get_current_target()))
	if targeted != null:
		check.expect(_hud.get_prompt_text() == _dialogue.get_interact_prompt(targeted),
			"The prompt '%s' does not match the clock's own prompt '%s'."
				% [_hud.get_prompt_text(), _dialogue.get_interact_prompt(targeted)])
		check.expect(_hud.get_prompt_text() == _inspection_field(&"classroom_clock", "prompt"),
			"The clock's prompt is not the inspection's localized prompt.")

	# Walk away from everything: the prompt must clear with the target. The east
	# aisle has no anchor within reach (the nearest door is 2.62 m out, past the
	# 2.4 m reach), so the target and the prompt must both let go.
	_player.teleport(Transform3D(Basis(Vector3.UP, -PI / 2.0), Vector3(5.2, 0.0, 1.2)))
	var cleared := false
	frames = 0
	while frames < 90 and not cleared:
		frames += 1
		await physics_frame
		cleared = _interaction.get_current_target() == null and _hud.get_prompt_text() == ""
	check.expect(cleared,
		"Leaving the room's objects behind kept a target ('%s') or a prompt ('%s')."
			% [_target_name(_interaction.get_current_target()), _hud.get_prompt_text()])

	# Two objects share one desk: the selection must be one stable target, and the
	# prompt must always be that target's own. Facing the desk: the own desk's
	# anchor wins the score, and the stationery sits on the same desk.
	_player.teleport(Transform3D(Basis(Vector3.UP, 0.0), Vector3(-1.66, 0.0, 1.62)))
	var stable := true
	var first_target: Interactable = null
	frames = 0
	while frames < 90:
		frames += 1
		await physics_frame
		var current := _interaction.get_current_target()
		if current != null and first_target == null:
			first_target = current
		if first_target != null and current != first_target:
			stable = false
	check.expect(first_target != null,
		"Standing between the stationery and the own desk offered neither.")
	if first_target != null:
		check.expect(stable,
			"The desk cluster flickered between targets (settled on '%s')."
				% _target_name(first_target))
		check.expect(first_target == stationery or first_target == own_desk,
			"The desk cluster offered '%s', which is not on that desk."
				% _target_name(first_target))
		check.expect(_hud.get_prompt_text() == _dialogue.get_interact_prompt(first_target),
			"The prompt '%s' does not match the target's prompt '%s'."
				% [_hud.get_prompt_text(), _dialogue.get_interact_prompt(first_target)])
	check.expect(not _n_visible(), "N is visible before her entrance in the interaction checks.")


# --- shared helpers ---------------------------------------------------------


func _boot() -> void:
	Harness.clear_session_state(self)
	# The waiting phase, without the authored beats running: the talk is over, the
	# imagined lesson was skipped, and the room is free. Nothing starts the bell, so
	# the interaction surface can be examined for as long as the checks need.
	for flag: StringName in [StoryFlags.MET_Q, StoryFlags.Q_FIRST_TALK_DONE,
		StoryFlags.EXPECTATION_SKIPPED]:
		_state.set_flag(flag, true)
	_world = (load(MAIN) as PackedScene).instantiate()
	_sequence = _world.get_node(^"OpeningSequence") as OpeningSequence
	if _sequence == null:
		check.failures.append("main.tscn has no OpeningSequence.")
		_world.queue_free()
		_world = null
		return
	_sequence.autostart = false
	_sequence.autosave_enabled = false
	root.add_child(_world)
	await _frames(3)
	_dialogue = _world.get_node(^"DialogueController") as DialogueController
	_host = _world.get_node(^"LocationHost") as LocationHost
	_player = _world.get_node(^"Player") as PlayerController
	_interaction = _player.get_node(^"InteractionController") as InteractionController
	var ui := _world.get_node(^"GameUI") as GameUI
	_hud = ui.hud if ui != null else null
	if _dialogue == null or _host == null or _player == null or _interaction == null or _hud == null:
		check.failures.append("main.tscn did not expose its core nodes.")
		return
	var voices := _world.get_node_or_null(^"InnerVoiceDirector")
	if voices != null:
		voices.set_process(false)
	_sequence.allow_player_control()
	_sequence.sync_player_locks()
	if ui != null:
		ui.fade.set_clear()
	_started.clear()
	_dialogue.conversation_started.connect(func(id: StringName) -> void:
		_started.append(id))
	check.expect(_sequence.substitute_phase() == OpeningSequence.SubstitutePhase.WAITING,
		"The parked waiting-phase boot derived '%s'."
			% _phase_name(_sequence.substitute_phase()))


func _release() -> void:
	if _world != null:
		_world.queue_free()
		await _frames(3)
	_world = null
	_sequence = null


func _current_inspection() -> StringName:
	return StringName(String(_dialogue.get_current_line().get("inspection_id", "")))


func _finish_dialogue() -> void:
	var until := Time.get_ticks_msec() + 30000
	while (_dialogue.is_busy() or _sequence.is_beat_active()) and Time.get_ticks_msec() < until:
		if _dialogue.is_busy():
			if _dialogue.has_pending_choices():
				_dialogue.select_choice(0)
			else:
				_dialogue.advance_presentation()
		await process_frame
	check.expect(not _dialogue.is_busy(), "%s: an inspection did not close." % Harness.stage)


func _pump_until(predicate: Callable, timeout_seconds: float, label: String) -> bool:
	var started := Time.get_ticks_msec()
	while not bool(predicate.call()):
		await process_frame
		if Time.get_ticks_msec() - started > int(timeout_seconds * 1000.0):
			check.failures.append("%s: timed out waiting for %s." % [Harness.stage, label])
			return false
	return true


## The story flags the interaction surface must not move (except Q's desk flag,
## which a look at his desk is allowed to set).
func _core_flags() -> Dictionary:
	var snapshot := {}
	for flag: StringName in [StoryFlags.Q_DESK_SEEN, StoryFlags.Q_DOODLE_TOLD,
		StoryFlags.TEXTBOOK_MISSING, StoryFlags.BELL_RUNG, StoryFlags.N_ARRIVED]:
		snapshot[flag] = _flag(flag)
	return snapshot


func _inspection_field(inspection_id: StringName, field: String) -> String:
	var path := "res://data/inspections/%s/classroom.json" % _locale()
	var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string(path))
	if parsed is Dictionary:
		var entry: Dictionary = (parsed as Dictionary).get(String(inspection_id), {})
		return String(entry.get(field, ""))
	return ""


func _locale() -> String:
	return String(L10n.current)


func _target_name(target: Interactable) -> String:
	return "none" if target == null else String(target.interact_id)


func _phase_name(phase: OpeningSequence.SubstitutePhase) -> String:
	match phase:
		OpeningSequence.SubstitutePhase.GATED: return "GATED"
		OpeningSequence.SubstitutePhase.QUEUED: return "QUEUED"
		OpeningSequence.SubstitutePhase.WAITING: return "WAITING"
		OpeningSequence.SubstitutePhase.ENTERING: return "ENTERING"
		OpeningSequence.SubstitutePhase.DONE: return "DONE"
	return "?"


func _n_visible() -> bool:
	var room := _host.get_current()
	var n := room.find_actor(&"n") if room != null else null
	return n != null and n.is_visible_in_tree()


func _flag(flag: StringName) -> bool:
	return _state != null and bool(_state.get_flag(flag, false))


func _frames(count: int) -> void:
	for _index in count:
		await process_frame

