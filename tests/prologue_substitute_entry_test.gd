extends SceneTree
## The classroom-event rework: substitute N's entrance is one explicit event on the
## director, not a rung behind the schoolbag. The states, in order, are GATED (Q's key
## talk has not finished), QUEUED (talk done, event queued behind the remaining steps),
## WAITING (the bell beat's lead-in is running and the player still holds the controls),
## ENTERING (N is shown at the door and walking her path), DONE (class dismissed or
## skipped). This test drives the real main scene and checks, without touching the
## schoolbag at all:
##
## 1. **Gating and the natural run.** While Q's opening conversation is still on screen
##    the event stays GATED even after `met_q` has been written, the bell never rings and
##    N stays hidden - however long the player keeps the talk open. When the talk ends the
##    event queues itself, the waiting phase runs for at least `BELL_LEAD_IN` story
##    seconds, and N walks in and dismisses the class.
## 2. **No bag dependency.** The whole run above never searches the schoolbag:
##    `textbook_missing` and `bag_wait_expired` stay false and the lesson happens anyway.
## 3. **Once only.** Restarting the prologue, asking Q again and re-entering the room
##    never replay the entrance: one N, one `n_arrived` write, one `n_class`, and the
##    phase never leaves DONE.
## 4. **Interruption safety.** A schoolbag search (and the shared reply it queues) and a
##    Q conversation held open past the whole lead-in both delay the bell instead of
##    being cut off by it; after everything closes, the bell rings, N enters, and the
##    player's controls and interaction surface come back.
##
## The schoolbag search in check 4 doubles as the proof that the removed bag step's
## conversation (q_after_bag) still plays, once, without any step behind it.

const Harness = preload("res://tests/test_harness.gd")
const MAIN := "res://scenes/main/main.tscn"
const CLASSROOM := "res://scenes/locations/classroom/classroom.tscn"
const TIME_SCALE := 8.0
const WALL_BUDGET := 120.0

var check := Harness.Checker.new()
var _state: Node = null
var _narrative: Node = null
var _world: Node = null
var _sequence: OpeningSequence = null
var _dialogue: DialogueController = null
var _player: PlayerController = null
var _interaction: InteractionController = null
var _host: LocationHost = null
var _phases: Array[int] = []
var _started: Array[StringName] = []
var _finished: Array[StringName] = []
var _n_arrived_writes := 0


func _initialize() -> void:
	Harness.arm_watchdog(self, 420.0, "prologue_substitute_entry_test.gd")
	call_deferred("_run")


func _run() -> void:
	var autoloads := Harness.ensure_state_autoloads(self)
	_state = autoloads["game_state"]
	_narrative = autoloads["narrative_state"]
	if _state == null or _narrative == null:
		Harness.finish(self, ["State autoloads are unavailable."], "")
		return
	await _check_natural_run_no_bag()
	await _check_repeat_and_resume()
	await _check_bag_search_interruption()
	await _check_held_talk_interruption()
	Engine.time_scale = 1.0
	await _release()
	Harness.clear_session_state(self)
	Harness.finish(
		self, check.failures,
		"N's entrance is a five-state event (GATED, QUEUED, WAITING, ENTERING, DONE): "
		+ "gated by Q's finished talk, delayed by the bell's lead-in, never waiting on "
		+ "the schoolbag, played exactly once across restarts, re-entries and repeat "
		+ "talks, and safe to a search or a conversation held open through the lead-in."
	)


# --- 1 + 2. The natural run, bag untouched ----------------------------------


func _check_natural_run_no_bag() -> void:
	Harness.stage = "the natural run, bag untouched"
	await _boot(true, {})
	if _world == null:
		return
	Engine.time_scale = TIME_SCALE
	check.expect(_sequence.substitute_phase() == OpeningSequence.SubstitutePhase.GATED,
		"The event did not start GATED (phase %s)."
			% _phase_name(_sequence.substitute_phase()))
	check.expect(not _n_visible(), "N is on stage before anything has happened.")

	# The opening conversation opens on its own. While it is on screen, the event must
	# stay GATED - even after met_q has been written - and neither the bell nor N may
	# move, however long the player keeps the talk open.
	var met_q_at := -1
	var frames := 0
	while not _finished.has(&"q_wake"):
		if _dialogue.is_busy():
			frames += 1
			if not _flag(StoryFlags.MET_Q) and met_q_at < 0:
				met_q_at = frames
			if _flag(StoryFlags.MET_Q):
				check.expect(_sequence.substitute_phase() == OpeningSequence.SubstitutePhase.GATED,
					"The event left GATED while Q's talk was still open (phase %s)."
						% _phase_name(_sequence.substitute_phase()))
			check.expect(not _flag(StoryFlags.BELL_RUNG),
				"The bell rang while Q's opening talk was still on screen.")
			check.expect(_n_visible() == false, "N was visible during Q's opening talk.")
			_advance()
		if Time.get_ticks_msec() > WALL_BUDGET * 1000:
			check.expect(false, "Q's opening talk never finished (phases %s)." % str(_phases))
			return
		await process_frame
	check.expect(_flag(StoryFlags.MET_Q), "The opening talk ended without met_q.")
	# By the time the talk's finished signal reaches this loop the director may have
	# already skipped the expectation step and started the bell's lead-in; both are
	# the queue behaving correctly.
	var after_talk := _sequence.substitute_phase()
	check.expect(after_talk == OpeningSequence.SubstitutePhase.QUEUED \
			or after_talk == OpeningSequence.SubstitutePhase.WAITING,
		"After the talk the event is '%s', not QUEUED or WAITING."
			% _phase_name(after_talk))

	# The waiting phase: the bell lead-in runs with the player in control and the bag
	# still untouched. N must not appear before the bell has rung.
	var waiting_at := Time.get_ticks_msec()
	var arrived_ok := await _pump_until(
		func() -> bool: return _flag(StoryFlags.BELL_RUNG),
		20.0, "the bell to ring after the lead-in"
	)
	if not arrived_ok:
		return
	var lead_in_story := float(Time.get_ticks_msec() - waiting_at) * TIME_SCALE / 1000.0
	check.expect(lead_in_story >= PrologueBeats.BELL_LEAD_IN - 0.5,
		"The bell rang %.1f story seconds into the waiting phase; the lead-in is %.1f."
			% [lead_in_story, PrologueBeats.BELL_LEAD_IN])
	check.expect(not _flag(StoryFlags.TEXTBOOK_MISSING),
		"The run never searched the bag, but textbook_missing is set.")
	check.expect(not _flag(StoryFlags.BAG_WAIT_EXPIRED),
		"bag_wait_expired is set; the bag no longer has a fallback clock.")

	# The bell conversation, then the entrance: N shows at the door while the player
	# still holds the controls, walks the path, and the class is dismissed once.
	var saw_entering := false
	var control_seen_during_walk := false
	var dismissed_ok := await _pump_until(
		func() -> bool:
			var phase := _sequence.substitute_phase()
			if phase == OpeningSequence.SubstitutePhase.ENTERING:
				saw_entering = true
				if _player.is_control_enabled():
					control_seen_during_walk = true
			if saw_entering and _flag(StoryFlags.N_ARRIVED) and not _dialogue.is_busy() \
					and _flag(StoryFlags.CLASS_DISMISSED) \
					and not _sequence.is_beat_active():
				return true
			return false,
		90.0, "N to walk in and dismiss the class"
	)
	if not dismissed_ok:
		return
	Engine.time_scale = 1.0
	check.expect(saw_entering, "The event never reported ENTERING.")
	check.expect(control_seen_during_walk, "The player lost control during N's walk-in.")
	check.expect(_phases == [
		OpeningSequence.SubstitutePhase.QUEUED,
		OpeningSequence.SubstitutePhase.WAITING,
		OpeningSequence.SubstitutePhase.ENTERING,
		OpeningSequence.SubstitutePhase.DONE,
	], "The phase sequence was %s, not QUEUED, WAITING, ENTERING, DONE." % str(_phases))
	check.expect(_n_arrived_writes == 1,
		"n_arrived was written %d time(s) in one run." % _n_arrived_writes)
	check.expect(_started.count(&"n_class") == 1 and _finished.count(&"n_class") == 1,
		"n_class played %d/%d time(s) in one run."
			% [_started.count(&"n_class"), _finished.count(&"n_class")])
	check.expect(_n_count() == 1, "The room holds %d N(s) after the entrance." % _n_count())
	var room := _host.get_current()
	var points := room.get_waypoint_path(&"NEntryPath")
	var n := room.find_actor(&"n")
	if n != null and points.size() >= 2:
		var stand: Vector3 = points[points.size() - 1]
		check.expect(n.global_position.distance_to(stand) < 0.05,
			"N ended %.3f m from the lectern's stand." % n.global_position.distance_to(stand))
		check.expect(n.is_visible_in_tree(), "N is hidden after her entrance.")
	check.expect(_player.is_control_enabled() and _interaction.is_enabled(),
		"The player's controls did not come back after the class was dismissed.")
	print("PROLOGUE_ENTRY natural run: bag untouched=%s, phases=%s, "
		+ "lead_in=%.1f story seconds, n_class once, N at the lectern."
		% [str(not _flag(StoryFlags.TEXTBOOK_MISSING)), str(_phases), lead_in_story])


# --- 3. Once only, across restarts and re-entry -----------------------------


func _check_repeat_and_resume() -> void:
	Harness.stage = "restart, repeat talks and re-entry after the event"
	if _world == null:
		return
	Engine.time_scale = TIME_SCALE
	var n_class_count := _started.count(&"n_class")
	var writes := _n_arrived_writes

	# Restarting the whole prologue must be a no-op now.
	_sequence.start()
	_settle(2.0)
	check.expect(_started.count(&"n_class") == n_class_count,
		"Restarting the prologue replayed n_class.")
	check.expect(_n_arrived_writes == writes, "Restarting the prologue rewrote n_arrived.")
	check.expect(_sequence.substitute_phase() == OpeningSequence.SubstitutePhase.DONE,
		"The phase left DONE after a restart.")

	# Asking Q again after the dismissal routes to his dismissal reply, never to N.
	var talk := _host.get_current().find_interactable(&"q_talk")
	check.expect(talk != null, "The classroom lost its Q talk anchor.")
	if talk != null:
		_interaction.request_activation(talk)
		await _pump_until(func() -> bool: return _dialogue.is_busy(), 10.0,
			"Q's dismissal reply to start")
		check.expect(not _started.has(&"n_class") or _started.count(&"n_class") == n_class_count,
			"Talking to Q replayed n_class.")
		await _finish_dialogue()
	check.expect(_started.count(&"n_class") == n_class_count,
		"n_class played %d time(s) after a repeat talk." % _started.count(&"n_class"))

	# Out and back in: a fresh classroom instance restores the one N at the lectern.
	var spawn := _host.get_current_spawn()
	check.expect(_host.load_location(CLASSROOM, spawn, _player, &"classroom"),
		"The classroom could not be re-entered after the event.")
	_settle(1.0)
	var room := _host.get_current()
	var points := room.get_waypoint_path(&"NEntryPath")
	var n := room.find_actor(&"n")
	check.expect(n != null and n.is_visible_in_tree(), "The re-entered room's N is hidden.")
	if n != null and points.size() >= 2:
		var stand: Vector3 = points[points.size() - 1]
		check.expect(n.global_position.distance_to(stand) < 0.05,
			"The re-entered room's N sits %.3f m off the lectern's stand."
				% n.global_position.distance_to(stand))
	check.expect(_n_count() == 1, "The re-entered room holds %d N(s)." % _n_count())
	check.expect(_sequence.substitute_phase() == OpeningSequence.SubstitutePhase.DONE,
		"The phase is '%s' after re-entry; DONE was expected."
			% _phase_name(_sequence.substitute_phase()))
	check.expect(_n_arrived_writes == writes, "Re-entry rewrote n_arrived.")
	_settle(1.5)
	check.expect(_started.count(&"n_class") == n_class_count,
		"The restored room replayed n_class on its own.")


# --- 4a. A search (and its queued reply) delays the bell --------------------


func _check_bag_search_interruption() -> void:
	Harness.stage = "a schoolbag search held open through the lead-in"
	await _boot(true, {})
	if _world == null:
		return
	Engine.time_scale = TIME_SCALE
	if not await _reach_waiting_phase():
		return
	var bag := _host.get_current().find_interactable(&"schoolbag")
	check.expect(bag != null, "The classroom has no schoolbag.")
	if bag == null:
		return
	_interaction.request_activation(bag)
	var search_ok := await _pump_until(
		func() -> bool:
			return _dialogue.is_busy() \
				and String(_dialogue.get_current_line().get("inspection_id", "")) == "classroom_schoolbag",
		30.0, "the schoolbag search to open its inspection"
	)
	if not search_ok:
		return
	# Hold the bag text open past the whole lead-in: the bell must wait, not cut in.
	var held_from := Time.get_ticks_msec()
	while float(Time.get_ticks_msec() - held_from) / 1000.0 < PrologueBeats.BELL_LEAD_IN / TIME_SCALE + 1.0:
		check.expect(not _flag(StoryFlags.BELL_RUNG),
			"The bell rang while the schoolbag text was still open.")
		check.expect(_sequence.substitute_phase() == OpeningSequence.SubstitutePhase.WAITING,
			"The event left WAITING while the schoolbag text was still open.")
		await process_frame
	check.expect(_flag(StoryFlags.TEXTBOOK_MISSING),
		"The search finished without textbook_missing.")
	await _finish_dialogue()
	# The search's shared reply queues itself now that the text is closed - this is
	# what the removed bag step used to do.
	var reply_ok := await _pump_until(
		func() -> bool: return _started.has(&"q_after_bag"), 20.0,
		"Q's shared reply to follow the search"
	)
	if not reply_ok:
		return
	check.expect(_started.count(&"q_after_bag") == 1,
		"The shared reply started %d times." % _started.count(&"q_after_bag"))
	await _finish_dialogue()
	# The bell is now free to ring; everything after it runs once.
	var done_ok := await _pump_until(
		func() -> bool: return _sequence.substitute_phase() == OpeningSequence.SubstitutePhase.DONE,
		120.0, "the class to be dismissed after the interrupted search"
	)
	if not done_ok:
		return
	Engine.time_scale = 1.0
	check.expect(_started.count(&"n_class") == 1 and _n_arrived_writes == 1 and _n_count() == 1,
		"After the interrupted search the entrance did not run exactly once "
		+ "(n_class %d, writes %d, N count %d)."
			% [_started.count(&"n_class"), _n_arrived_writes, _n_count()])
	check.expect(_player.is_control_enabled() and _interaction.is_enabled(),
		"The controls stayed locked after the interrupted search resolved.")


# --- 4b. A held conversation past the whole lead-in -------------------------


func _check_held_talk_interruption() -> void:
	Harness.stage = "a Q conversation held open through the lead-in"
	await _boot(true, {})
	if _world == null:
		return
	Engine.time_scale = TIME_SCALE
	if not await _reach_waiting_phase():
		return
	var talk := _host.get_current().find_interactable(&"q_talk")
	check.expect(talk != null, "The classroom has no Q talk anchor.")
	if talk == null:
		return
	_interaction.request_activation(talk)
	var talk_ok := await _pump_until(func() -> bool: return _dialogue.is_busy(), 10.0,
		"Q's reply to start")
	if not talk_ok:
		return
	# Hold the conversation open, advancing nothing, for the whole lead-in plus a
	# margin: the bell must not ring into a live dialogue.
	var held_from := Time.get_ticks_msec()
	while float(Time.get_ticks_msec() - held_from) / 1000.0 < PrologueBeats.BELL_LEAD_IN / TIME_SCALE + 2.0:
		check.expect(not _flag(StoryFlags.BELL_RUNG),
			"The bell rang while Q's reply was still being read.")
		check.expect(_dialogue.is_busy(), "The held dialogue closed on its own mid-hold.")
		check.expect(not _player.is_control_enabled(),
			"The player kept free controls during a live dialogue (expected lock).")
		await process_frame
	await _finish_dialogue()
	var done_ok := await _pump_until(
		func() -> bool: return _sequence.substitute_phase() == OpeningSequence.SubstitutePhase.DONE,
		120.0, "the class to be dismissed after the held talk"
	)
	if not done_ok:
		return
	Engine.time_scale = 1.0
	check.expect(_flag(StoryFlags.BELL_RUNG), "The bell never rang after the talk closed.")
	check.expect(_started.count(&"n_class") == 1 and _n_arrived_writes == 1 and _n_count() == 1,
		"After the held talk the entrance did not run exactly once "
		+ "(n_class %d, writes %d, N count %d)."
			% [_started.count(&"n_class"), _n_arrived_writes, _n_count()])
	check.expect(_player.is_control_enabled() and _interaction.is_enabled(),
		"The controls stayed locked after the held talk resolved.")
	print("PROLOGUE_ENTRY interruption: held talk and search both delay the bell; "
		+ "the entrance still runs exactly once.")


# --- shared helpers ---------------------------------------------------------


## Drives a fresh boot to the waiting phase (talk finished, lead-in running) without
## touching the schoolbag, and asserts the event queued itself on the way.
func _reach_waiting_phase() -> bool:
	await _pump_until(func() -> bool: return _dialogue.is_busy(), 30.0,
		"Q's opening talk to start")
	var queued_ok := await _pump_until(
		func() -> bool: return not _flag(StoryFlags.MET_Q) or _finished.has(&"q_wake"),
		120.0, "Q's opening talk to finish"
	)
	if not queued_ok:
		return false
	var after_talk := _sequence.substitute_phase()
	check.expect(after_talk == OpeningSequence.SubstitutePhase.QUEUED \
			or after_talk == OpeningSequence.SubstitutePhase.WAITING,
		"After the talk the event is '%s', not QUEUED or WAITING."
			% _phase_name(after_talk))
	var waiting_ok := await _pump_until(
		func() -> bool: return _sequence.substitute_phase() == OpeningSequence.SubstitutePhase.WAITING,
		20.0, "the waiting phase to begin"
	)
	if not waiting_ok:
		return false
	check.expect(_sequence.substitute_phase() == OpeningSequence.SubstitutePhase.WAITING,
		"The event is '%s'; WAITING was expected."
			% _phase_name(_sequence.substitute_phase()))
	return true


func _boot(autostart: bool, flags: Dictionary) -> void:
	await _release()
	Harness.clear_session_state(self)
	for flag: StringName in flags:
		_state.set_flag(flag, flags[flag])
	Engine.time_scale = 1.0
	_world = (load(MAIN) as PackedScene).instantiate()
	_sequence = _world.get_node(^"OpeningSequence") as OpeningSequence
	if _sequence == null:
		check.failures.append("main.tscn has no OpeningSequence.")
		_world.queue_free()
		_world = null
		return
	_sequence.autostart = autostart
	_sequence.autosave_enabled = false
	root.add_child(_world)
	await _frames(3)
	_dialogue = _world.get_node(^"DialogueController") as DialogueController
	_host = _world.get_node(^"LocationHost") as LocationHost
	_player = _world.get_node(^"Player") as PlayerController
	_interaction = _player.get_node(^"InteractionController") as InteractionController
	if _dialogue == null or _host == null or _player == null or _interaction == null:
		check.failures.append("main.tscn did not expose its core nodes.")
		return
	var voices := _world.get_node_or_null(^"InnerVoiceDirector")
	if voices != null:
		voices.set_process(false)
	_phases.clear()
	_started.clear()
	_finished.clear()
	_n_arrived_writes = 0
	_sequence.substitute_phase_changed.connect(func(phase) -> void:
		_phases.append(phase))
	_dialogue.conversation_started.connect(func(id: StringName) -> void:
		_started.append(id))
	_dialogue.conversation_finished.connect(func(id: StringName) -> void:
		_finished.append(id))
	_state.story_flag_changed.connect(func(flag: StringName, _previous: Variant, value: Variant) -> void:
		if flag == StoryFlags.N_ARRIVED and bool(value):
			_n_arrived_writes += 1)


func _release() -> void:
	if _world != null:
		_world.queue_free()
		await _frames(3)
	_world = null
	_sequence = null


func _advance() -> void:
	if _dialogue.has_pending_choices():
		# The imagined lesson is not this run's subject: pass on picturing B.
		var choices: Array = _dialogue.get_runtime().get_current_choices()
		for choice: Dictionary in choices:
			if StringName(choice.get("choice_id", &"")) == &"ignore_b":
				_dialogue.select_choice(int(choice["index"]))
				return
		_dialogue.select_choice(0)
	else:
		_dialogue.advance_presentation()


func _finish_dialogue() -> void:
	var until := Time.get_ticks_msec() + 45000
	while (_dialogue.is_busy() or _sequence.is_beat_active()) \
			and Time.get_ticks_msec() < until:
		if _dialogue.is_busy():
			_advance()
		await process_frame
	check.expect(not _dialogue.is_busy(), "%s: a conversation did not finish." % Harness.stage)


## Just lets the tree run for `seconds` of wall time, with no deadline failure:
## the pump is for waiting on a condition, settling is for letting a change land.
func _settle(seconds: float) -> void:
	var until := Time.get_ticks_msec() + int(seconds * 1000.0)
	while Time.get_ticks_msec() < until:
		await process_frame


func _pump_until(predicate: Callable, timeout_seconds: float, label: String) -> bool:
	var started := Time.get_ticks_msec()
	while not bool(predicate.call()):
		if _dialogue != null and _dialogue.is_busy():
			_advance()
		await process_frame
		if Time.get_ticks_msec() - started > int(timeout_seconds * 1000.0):
			check.failures.append("%s: timed out waiting for %s (phases %s, started %s)."
				% [Harness.stage, label, str(_phases), str(_started)])
			return false
	return true


func _n_count() -> int:
	var count := 0
	for node in get_nodes_in_group("npc_actor"):
		var actor := node as NpcActor
		if actor != null and actor.npc_id == &"n" and not actor.is_queued_for_deletion():
			count += 1
	return count


func _n_visible() -> bool:
	var room := _host.get_current()
	var n := room.find_actor(&"n") if room != null else null
	return n != null and n.is_visible_in_tree()


func _phase_name(phase: OpeningSequence.SubstitutePhase) -> String:
	match phase:
		OpeningSequence.SubstitutePhase.GATED: return "GATED"
		OpeningSequence.SubstitutePhase.QUEUED: return "QUEUED"
		OpeningSequence.SubstitutePhase.WAITING: return "WAITING"
		OpeningSequence.SubstitutePhase.ENTERING: return "ENTERING"
		OpeningSequence.SubstitutePhase.DONE: return "DONE"
	return "?"


func _flag(flag: StringName) -> bool:
	return _state != null and bool(_state.get_flag(flag, false))


func _frames(count: int) -> void:
	for _index in count:
		await process_frame

