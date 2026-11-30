extends SceneTree
## The substitute teacher's arrival as an event, checked through its own rules:
## N-ENTRY-GATING, N-ENTRY-DELAY, N-ENTRY-NO-BAG-DEPENDENCY, N-ENTRY-ONCE,
## N-ENTRY-INTERRUPTION-SAFETY and N-ENTRY-STATES.
##
## The real main scene, driven through the same calls the opening's step dispatch
## makes (`_beat_bell`, `_beat_substitute`), so every assertion runs against the
## shipped wiring rather than a fixture:
##
## 1. **Gating.** Before Q's key conversation and the beat behind it, neither the
##    bell nor the walk may start; once the precondition holds the event is queued,
##    and the walk still cannot be pulled forward past the bell.
## 2. **Delay, no bag.** With only the precondition set - no schoolbag search, no
##    `textbook_missing` anywhere - the bell waits out a story delay while the player
##    keeps control, the pause menu freezes the wait, and only then does N come in.
## 3. **Once.** Two callers in flight, a call after the class, and a rebuilt room
##    after leaving all produce exactly one lesson and never move N a second time.
## 4. **Interruption safety.** An inspection owns the room when the entrance wants to
##    start: the entrance waits, N stays unplaced, and it resumes exactly once when
##    the inspection closes.
## 5. **States and resume.** The mid-lesson window reads `ENTERING` until the
##    lesson's own dismissal, a cancelled wait blocks every begin without the
##    escape flag, and a save taken after the walk but before the dismissal
##    resumes into exactly one lesson with the entrance never replaying.

const Harness = preload("res://tests/test_harness.gd")
const MAIN := "res://scenes/main/main.tscn"
const SETTINGS_SCRIPT := "res://scripts/autoload/settings_manager.gd"
const SESSION_SCRIPT := "res://scripts/ui/game_session.gd"
## N's stand tolerance, same as the presence test uses.
const AT_STAND_METRES := 0.05

var _check := Harness.Checker.new()
var _notes: Array[String] = []
var _state: Node = null
var _world: Node = null
var _sequence: OpeningSequence = null
var _dialogue: DialogueController = null
var _host: LocationHost = null
var _player: PlayerController = null
var _interaction: InteractionController = null
## Set by `_drive` when the coroutine it awaited has finished.
var _drive_done := false


## Boots the real main scene with no authored run of its own.
func _boot() -> void:
	await _free_world()
	var save := root.get_node_or_null(^"Save")
	if save != null and save.has_method("forget_all"):
		save.forget_all()
	_world = (load(MAIN) as PackedScene).instantiate()
	_sequence = _world.get_node(^"OpeningSequence") as OpeningSequence
	_sequence.autostart = false
	root.add_child(_world)
	await process_frame
	await process_frame
	_host = _world.get_node(^"LocationHost") as LocationHost
	_player = _world.get_node(^"Player") as PlayerController
	_dialogue = _world.get_node(^"DialogueController") as DialogueController
	_sequence = _world.get_node(^"OpeningSequence") as OpeningSequence
	if _player != null:
		_interaction = _player.get_node_or_null(^"InteractionController") as InteractionController
	if _host == null or _player == null or _dialogue == null or _sequence == null:
		Harness.finish(self, ["Main did not expose the nodes n_entry_test needs."], "")
		_world = null
		return
	# No authored beats run in this test; hand control over the way the UI would.
	_sequence.allow_player_control()


func _free_world() -> void:
	if _world != null and is_instance_valid(_world):
		_world.queue_free()
	for i in 4:
		await process_frame
	_world = null
	_sequence = null
	_dialogue = null
	_host = null
	_player = null
	_interaction = null


## Advances whatever is on screen (lines, choices) until `predicate` holds.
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
			_check.fail("Timed out waiting for %s." % label)
			return false
	return true


## Real frames, so the count is wall-clock time whether or not time is scaled.
func _frames(count: int) -> void:
	for i in count:
		await process_frame


func _initialize() -> void:
	Harness.arm_watchdog(self, 220.0, "n_entry_test.gd")
	call_deferred("_run")


func _run() -> void:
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
	Engine.time_scale = 1.0

	await _check_gating()
	await _check_delay_and_no_bag()
	await _check_once()
	await _check_interruption_safety()
	await _check_states_and_resume()

	Engine.time_scale = 1.0
	paused = false
	await _free_world()
	Harness.clear_session_state(self)
	print("::notice title=N entry::%s" % " | ".join(_notes))
	Harness.finish(
		self,
		_check.failures,
		(
			"N's arrival is gated on Q's conversation, waits its story delay without any "
			+ "bag action, keeps the player in control, fires once, and never starts "
			+ "inside an open dialogue; the mid-lesson state, the cancel wall and a "
			+ "mid-lesson save all hold."
		)
	)


# --- Cases ------------------------------------------------------------------


## N-ENTRY-GATING: no precondition, no bell and no walk; precondition met, queued;
## and the walk still refuses to run before the bell has rung.
func _check_gating() -> void:
	Harness.clear_session_state(self)
	await _boot()
	if _world == null:
		return
	var event := _sequence.get_n_entry()
	_check.expect(event != null, "Gating: the sequence exposes no NEntryEvent.")
	if event == null:
		return
	_check.expect(
		event.state_name() == "IDLE", "Gating: boot state is %s, not IDLE." % event.state_name()
	)

	await _sequence.call("_beat_bell")
	_check.expect(
		not bool(_state.get_flag(StoryFlags.BELL_RUNG, false)),
		"Gating: the bell rang without Q's conversation behind the player."
	)
	_check.expect(
		event.state_name() == "IDLE",
		"Gating: state moved to %s on a refused ring." % event.state_name()
	)
	await _sequence.call("_beat_substitute")
	var n := _find_n()
	_check.expect(n == null or not n.visible, "Gating: N was placed without the precondition.")
	_check.expect(
		not bool(_state.get_flag(StoryFlags.N_ARRIVED, false)),
		"Gating: n_arrived without the precondition."
	)

	# Q's conversation alone is not the whole precondition: the expectation beat
	# behind it has to be finished too.
	_state.set_flag(StoryFlags.MET_Q, true)
	_state.set_flag(StoryFlags.Q_FIRST_TALK_DONE, true)
	_check.expect(
		not event.precondition_met(), "Gating: the expectation beat was skipped by Q's talk alone."
	)
	await _sequence.call("_beat_bell")
	_check.expect(
		not bool(_state.get_flag(StoryFlags.BELL_RUNG, false)),
		"Gating: the bell rang while the expectation beat was still pending."
	)

	_state.set_flag(StoryFlags.EXPECTATION_SKIPPED, true)
	_check.expect(
		event.precondition_met(), "Gating: the finished expectation did not open the event."
	)
	_check.expect(
		event.state_name() == "QUEUED", "Gating: state is %s, not QUEUED." % event.state_name()
	)

	# Queued is not ringing: the substitute step cannot pull the entrance forward
	# past the bell's delay.
	await _sequence.call("_beat_substitute")
	_check.expect(
		not bool(_state.get_flag(StoryFlags.N_ARRIVED, false)),
		"Gating: the walk ran while the event was still queued."
	)
	_check.expect(
		event.state_name() == "QUEUED",
		"Gating: a refused walk changed the state to %s." % event.state_name()
	)
	_notes.append("gating: IDLE refuses ring+walk, precondition queues, queued refuses the walk")


## N-ENTRY-DELAY + N-ENTRY-NO-BAG-DEPENDENCY: the wait is a story delay the pause
## menu freezes, the player keeps control through it, and none of it needs the
## schoolbag or any flag the bag step used to write.
func _check_delay_and_no_bag() -> void:
	Harness.clear_session_state(self)
	await _boot()
	if _world == null:
		return
	_precondition_without_bag()
	_sequence._beats.n_entry_delay_seconds = 5.0
	Engine.time_scale = 1.0
	var event := _sequence.get_n_entry()

	var bell: Variant = _sequence.call("_beat_bell")
	await _frames(30)
	_check.expect(
		event.state_name() == "WAITING",
		"Delay: state is %s half a second in, not WAITING." % event.state_name()
	)
	_check.expect(
		not bool(_state.get_flag(StoryFlags.BELL_RUNG, false)),
		"Delay: the bell rang before the delay elapsed."
	)
	var n := _find_n()
	_check.expect(n == null or not n.visible, "Delay: N appeared during the wait.")
	_check.expect(
		_player != null and _player.is_control_enabled(),
		"Delay: the waiting player does not have control (the room must stay explorable)."
	)

	# A pause freezes the wait: nothing may advance while the tree is paused.
	paused = true
	await _frames(60)
	_check.expect(
		event.state_name() == "WAITING" and not bool(_state.get_flag(StoryFlags.BELL_RUNG, false)),
		(
			"Delay: the wait advanced through a pause (state %s, rung %s)."
			% [event.state_name(), str(bool(_state.get_flag(StoryFlags.BELL_RUNG, false)))]
		)
	)
	paused = false

	# Let the remaining story delay run out (scaled up so the run stays quick), with
	# the bell's own dialogue advanced on screen the way the player would.
	Engine.time_scale = 6.0
	_drive_done = false
	_drive(bell)
	var rang := await Harness.wait_until(
		func() -> bool: return bool(_state.get_flag(StoryFlags.BELL_RUNG, false)), 60.0
	)
	_check.expect(rang, "Delay: the bell never rang after sixty seconds of story delay.")
	await _pump_until(func() -> bool: return _drive_done, 60.0, "the bell beat to finish")
	_check.expect(
		event.state_name() == "ENTERING" or event.state_name() == "DONE",
		"Delay: after the ring the state is %s." % event.state_name()
	)

	# The whole run so far has touched neither the bag nor what the bag step wrote:
	# no textbook search, no expired bag wait - the arrival simply does not care.
	_check.expect(
		not bool(_state.get_flag(StoryFlags.TEXTBOOK_MISSING, false)),
		"NoBag: the arrival set textbook_missing; it must never depend on the bag."
	)
	_check.expect(
		_player != null and _player.is_control_enabled(),
		"NoBag: control was taken away during the waiting phase."
	)

	_drive_done = false
	_drive(_sequence.call("_beat_substitute"))
	await _pump_until(
		func() -> bool:
			return bool(_state.get_flag(StoryFlags.CLASS_DISMISSED, false)) and _drive_done,
		180.0,
		"the lesson to run"
	)
	_check.expect(
		bool(_state.get_flag(StoryFlags.N_ARRIVED, false)), "NoBag: n_arrived was not written."
	)
	_check.expect(
		bool(_state.get_flag(StoryFlags.CLASS_DISMISSED, false)), "NoBag: the class never ran."
	)
	n = _find_n()
	_check.expect(n != null and n.visible, "NoBag: N is not in the room after the beat.")
	if n != null:
		var stand := _stand()
		if stand.is_empty():
			_check.fail("NoBag: the classroom lost its NEntryPath.")
		else:
			var at: Vector3 = stand["point"]
			_check.expect(
				n.global_position.distance_to(at) <= AT_STAND_METRES,
				"NoBag: N stopped %.2f m from the stand." % n.global_position.distance_to(at)
			)
	_notes.append(
		"delay: WAITING held with control, paused cleanly, ringed late; no bag flags touched"
	)


## N-ENTRY-ONCE: two callers in flight, a call after the class, and a rebuilt room
## after leaving - one lesson, and N never walks a second time.
func _check_once() -> void:
	Harness.clear_session_state(self)
	await _boot()
	if _world == null:
		return
	_precondition_without_bag()
	_sequence._beats.n_entry_delay_seconds = 0.05
	Engine.time_scale = 8.0
	_drive_done = false
	_drive(_sequence.call("_beat_bell"))
	await _pump_until(
		func() -> bool: return bool(_state.get_flag(StoryFlags.BELL_RUNG, false)) and _drive_done,
		60.0,
		"the bell to ring"
	)
	_check.expect(
		bool(_state.get_flag(StoryFlags.BELL_RUNG, false)), "Once: the bell did not ring."
	)

	var plays := [0]
	var on_conversation := func(id: StringName) -> void:
		if id == &"n_class":
			plays[0] += 1
	_dialogue.conversation_started.connect(on_conversation)

	# Two callers at once: the event's latch lets exactly one entrance run. The
	# winner's lesson advances on screen under a pump; the loser returns at once.
	var first: Variant = _sequence.call("_beat_substitute")
	var second: Variant = _sequence.call("_beat_substitute")
	_drive_done = false
	_drive(first)
	await second
	await _pump_until(
		func() -> bool:
			return bool(_state.get_flag(StoryFlags.CLASS_DISMISSED, false)) and _drive_done,
		180.0,
		"the single lesson to run"
	)
	_check.expect(
		plays[0] == 1, "Once: the lesson ran %d times for two concurrent callers." % plays[0]
	)
	_check.expect(
		_sequence.get_n_entry().state_name() == "DONE",
		"Once: state is %s after the class." % _sequence.get_n_entry().state_name()
	)

	# After the class: nothing to look for.
	await _sequence.call("_beat_substitute")
	_check.expect(
		plays[0] == 1, "Once: a call after the class ran the lesson again (%d)." % plays[0]
	)

	# Leave and come back: the rebuilt room has N at the stand and the same refusal.
	var flags: Array[StringName] = [
		StoryFlags.MET_Q,
		StoryFlags.Q_FIRST_TALK_DONE,
		StoryFlags.EXPECTATION_SKIPPED,
		StoryFlags.BELL_RUNG,
		StoryFlags.N_ARRIVED,
		StoryFlags.CLASS_DISMISSED,
	]
	var where := Vector3.ZERO
	var n := _find_n()
	if n != null:
		where = n.global_position
	await _free_world()
	Harness.clear_session_state(self)
	for flag: StringName in flags:
		_state.set_flag(flag, true)
	await _boot()
	if _world == null:
		return
	n = _find_n()
	_check.expect(n != null and n.visible, "Once: the rebuilt room lost N.")
	var rebuilt_plays := [0]
	_dialogue.conversation_started.connect(
		func(id: StringName) -> void:
			if id == &"n_class":
				rebuilt_plays[0] += 1
	)
	await _sequence.call("_beat_substitute")
	_check.expect(rebuilt_plays[0] == 0, "Once: the rebuilt room ran the lesson again.")
	if n != null:
		_check.expect(
			n.global_position.distance_to(where) < 0.001,
			(
				"Once: N moved %.2f m on a repeat in the rebuilt room."
				% n.global_position.distance_to(where)
			)
		)
	_notes.append(
		"once: concurrent callers, a post-class call and a rebuilt room all gave one lesson"
	)


## N-ENTRY-INTERRUPTION-SAFETY: an inspection owns the room when the entrance wants
## to begin - it waits with N unplaced and the latch held, then finishes exactly once.
func _check_interruption_safety() -> void:
	Harness.clear_session_state(self)
	await _boot()
	if _world == null:
		return
	_precondition_without_bag()
	_sequence._beats.n_entry_delay_seconds = 0.05
	Engine.time_scale = 8.0
	_drive_done = false
	_drive(_sequence.call("_beat_bell"))
	await _pump_until(
		func() -> bool: return bool(_state.get_flag(StoryFlags.BELL_RUNG, false)) and _drive_done,
		60.0,
		"the bell to ring"
	)
	_check.expect(
		bool(_state.get_flag(StoryFlags.BELL_RUNG, false)), "Interruption: the bell did not ring."
	)

	var plays := [0]
	_dialogue.conversation_started.connect(
		func(id: StringName) -> void:
			if id == &"n_class":
				plays[0] += 1
	)

	# An open inspection: the same busy state a conversation or a check produces.
	_check.expect(
		_dialogue.present_inspection(&"classroom_clock"),
		"Interruption: the clock inspection would not open."
	)
	var entrance: Variant = _sequence.call("_beat_substitute")
	var latched := await Harness.wait_until(
		func() -> bool: return _sequence.get_n_entry().is_arrival_running(), 10.0
	)
	_check.expect(
		latched, "Interruption: the entrance never latched while the inspection owned the room."
	)
	_check.expect(_dialogue.is_busy(), "Interruption: the inspection closed by itself.")
	var n := _find_n()
	_check.expect(
		n == null or not n.visible, "Interruption: N was placed while an inspection owned the room."
	)
	_check.expect(
		_sequence.get_n_entry().is_arrival_running(),
		"Interruption: the entrance was not latched while it waited."
	)
	_check.expect(
		not bool(_state.get_flag(StoryFlags.N_ARRIVED, false)),
		"Interruption: n_arrived was written during the open inspection."
	)

	# Close it the way the player would.
	var closed := await Harness.wait_until(
		func() -> bool:
			if _dialogue.is_busy():
				_dialogue.advance_presentation()
			return not _dialogue.is_busy(),
		15.0
	)
	_check.expect(closed, "Interruption: the inspection would not close.")

	_drive_done = false
	_drive(entrance)
	await _pump_until(
		func() -> bool:
			return bool(_state.get_flag(StoryFlags.CLASS_DISMISSED, false)) and _drive_done,
		180.0,
		"the resumed entrance to finish"
	)
	_check.expect(
		bool(_state.get_flag(StoryFlags.N_ARRIVED, false)),
		"Interruption: the entrance did not resume."
	)
	_check.expect(plays[0] == 1, "Interruption: the lesson ran %d times." % plays[0])
	n = _find_n()
	_check.expect(
		n != null and n.visible, "Interruption: N is not in the room after the resumed entrance."
	)
	if n != null:
		var stand := _stand()
		if not stand.is_empty():
			var at: Vector3 = stand["point"]
			_check.expect(
				n.global_position.distance_to(at) <= AT_STAND_METRES,
				"Interruption: N stopped %.2f m from the stand." % n.global_position.distance_to(at)
			)
	_notes.append(
		"interruption: an open inspection held the entrance at the lock, then it ran once"
	)


# --- Helpers ----------------------------------------------------------------


## N-ENTRY-STATES: the mid-lesson window reads ENTERING - not DONE - until the
## lesson's own dismissal, a cancelled wait blocks every begin from either
## direction of the wall, and a save taken after the walk but before the
## dismissal resumes into exactly one lesson with the entrance never replaying.
func _check_states_and_resume() -> void:
	# --- cancel() without the escape flag: the phase alone has to be a wall.
	Harness.clear_session_state(self)
	await _boot()
	if _world == null:
		return
	_precondition_without_bag()
	var entry := _sequence.get_n_entry()
	_check.expect(entry != null, "States: the sequence exposes no NEntryEvent.")
	if entry == null:
		return
	_check.expect(entry.begin_waiting(), "States: the wait could not queue.")
	_check.expect(
		entry.state_name() == "WAITING",
		"States: the queued wait reads %s." % entry.state_name()
	)
	entry.cancel()
	_check.expect(
		entry.state_name() == "CANCELLED",
		"States: cancel() without the escape flag reads %s." % entry.state_name()
	)
	_check.expect(not entry.begin_waiting(), "States: a cancelled wait re-queued itself.")
	_check.expect(not entry.begin_entering(), "States: a cancelled wait began entering.")
	_check.expect(not entry.try_begin_arrival(), "States: a cancelled wait began the walk.")

	# --- The real mid-lesson window: state read synchronously at the lesson's
	# first line, before the dismissal effect many nodes later. The old phase
	# DONE write (mark_done at n_arrived) made exactly this read DONE.
	Harness.clear_session_state(self)
	await _boot()
	if _world == null:
		return
	_precondition_without_bag()
	_sequence._beats.n_entry_delay_seconds = 0.05
	Engine.time_scale = 8.0
	_drive_done = false
	_drive(_sequence.call("_beat_bell"))
	await _pump_until(
		func() -> bool: return bool(_state.get_flag(StoryFlags.BELL_RUNG, false)) and _drive_done,
		60.0,
		"the bell to ring"
	)
	_check.expect(
		bool(_state.get_flag(StoryFlags.BELL_RUNG, false)), "States: the bell did not ring."
	)
	var mid_state := [""]
	var lesson := [0]
	_dialogue.conversation_started.connect(
		func(id: StringName) -> void:
			if id == &"n_class":
				lesson[0] += 1
				mid_state[0] = _sequence.get_n_entry().state_name()
	)
	_drive_done = false
	_drive(_sequence.call("_beat_substitute"))
	await _pump_until(
		func() -> bool:
			return bool(_state.get_flag(StoryFlags.CLASS_DISMISSED, false)) and _drive_done,
		180.0,
		"the lesson to run"
	)
	_check.expect(lesson[0] == 1, "States: the lesson started %d times." % lesson[0])
	_check.expect(
		mid_state[0] == "ENTERING",
		"States: mid-lesson reads %s, not ENTERING." % mid_state[0]
	)
	_check.expect(
		_sequence.get_n_entry().state_name() == "DONE",
		"States: after the dismissal reads %s, not DONE."
		% _sequence.get_n_entry().state_name()
	)

	# --- A save made after the walk (N arrived, lesson not finished) resumes
	# into that same lesson exactly once: no entrance replay, no second walk.
	Harness.clear_session_state(self)
	for flag: StringName in [
		StoryFlags.MET_Q,
		StoryFlags.Q_FIRST_TALK_DONE,
		StoryFlags.EXPECTATION_SKIPPED,
		StoryFlags.BELL_RUNG,
		StoryFlags.N_ARRIVED,
	]:
		_state.set_flag(flag, true)
	await _boot()
	if _world == null:
		return
	var n := _find_n()
	var where := Vector3.ZERO
	if n != null:
		where = n.global_position
	_check.expect(
		_sequence.get_n_entry().state_name() == "ENTERING",
		"States: the restored room reads %s, not ENTERING."
		% _sequence.get_n_entry().state_name()
	)
	var resumed := [0]
	var walks := [0]
	_dialogue.conversation_started.connect(
		func(id: StringName) -> void:
			if id == &"n_class":
				resumed[0] += 1
			elif id == &"n_walks_in":
				walks[0] += 1
	)
	_drive_done = false
	_drive(_sequence.call("_beat_substitute"))
	await _pump_until(
		func() -> bool:
			return bool(_state.get_flag(StoryFlags.CLASS_DISMISSED, false)),
		180.0,
		"the resumed lesson to end"
	)
	_check.expect(resumed[0] == 1, "States: the restored room ran the lesson %d times." % resumed[0])
	_check.expect(walks[0] == 0, "States: the restored room walked N in again.")
	_check.expect(
		_sequence.get_n_entry().state_name() == "DONE",
		"States: the resumed room reads %s, not DONE." % _sequence.get_n_entry().state_name()
	)
	_check.expect(
		not _sequence.get_n_entry().try_begin_arrival(),
		"States: the finished lesson allowed a second entrance."
	)
	n = _find_n()
	if n != null:
		_check.expect(
			n.global_position.distance_to(where) < 0.001,
			"States: N moved %.2f m in the restored room."
			% n.global_position.distance_to(where)
		)
	_notes.append(
		"states: a cancelled wait is a wall, mid-lesson reads ENTERING, a mid-lesson save resumes one lesson"
	)


## Only Q's conversation and the expectation beat behind it - deliberately none of
## the flags the schoolbag step used to write.
func _precondition_without_bag() -> void:
	for flag: StringName in [
		StoryFlags.MET_Q,
		StoryFlags.Q_FIRST_TALK_DONE,
		StoryFlags.EXPECTATION_SKIPPED,
	]:
		_state.set_flag(flag, true)


func _find_n() -> NpcActor:
	if _host == null:
		return null
	var room := _host.get_current()
	if room == null:
		return null
	return room.find_actor(&"n")


## N's stand in the current room (the end of her entry path), or {} without one.
func _stand() -> Dictionary:
	if _host == null:
		return {}
	var room := _host.get_current()
	if room == null:
		return {}
	var points := room.get_waypoint_path(&"NEntryPath")
	if points.is_empty():
		return {}
	return {"point": points[points.size() - 1]}


## Awaits a coroutine off to the side and flags it done, so a pump can keep the
## dialogue that coroutine is waiting on moving at the same time.
func _drive(coroutine: Variant) -> void:
	await coroutine
	_drive_done = true
