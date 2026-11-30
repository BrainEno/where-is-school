class_name NEntryEvent
extends RefCounted
## The substitute teacher's arrival as one event with an explicit state machine.
##
## The prologue used to express N's entrance as two flag-gated steps (`bell`,
## `substitute`) whose order happened to sit behind the schoolbag wait: a player who
## never opened the bag held the whole arrival chain hostage for the fallback's 95
## seconds. This object is the single owner of the arrival's *rules* - when it may be
## queued, how the delay runs, when the walk-in may start, what completes it, and
## what cancels it - so the steps above it stay thin and the tests can ask the event
## itself what is going on.
##
## States, and the flags that prove them after a reload (the in-memory phase only
## refines a run that is live; a boot derives everything from the story again):
##
## - `IDLE`      the precondition is not met: Q's key conversation has not finished.
## - `QUEUED`    the precondition is met and the event is scheduled - the step table
##               points at the bell step, but the delay has not started yet.
## - `WAITING`   the story delay is running; the player keeps full control and the
##               room stays explorable. Proven live only; a reload restarts the delay.
## - `ENTERING`  the entrance performance is under way: the bell has rung, N is
##               walking in, or a resumed room has her at the lectern with the
##               lesson still to run. `n_arrived` is written when she takes her place.
## - `DONE`      `class_dismissed`: N came in, taught, and let the class go - the
##               substitute step's own completion, so a resumed "arrived, not
##               dismissed" room still runs its lesson exactly once.
## - `CANCELLED` the class was skipped through the rear door (`skipped_class`), or
##               this session's phase was cancelled; the event never fires again
##               on this run.
##
## The rules, in one place:
##
## - *time*      the delay is story time through the director's `wait_seconds()`, so
##               the pause menu stops it; it never counts through a pause.
## - *cancel*    a skip aborts the delay and every later transition refuses to run.
## - *complete*  `class_dismissed` is the only completion - the lesson's own end,
##               written by the conversation that dismisses the class. `n_arrived`
##               ends the entrance, not the event: with the lesson still to run the
##               state stays `ENTERING`. The arrival flag itself is written once,
##               by the entrance.
## - *repeat*    every transition is guarded by the flags above and by an in-flight
##               latch, so a second call while the entrance runs - or a re-entered
##               room, or a resumed save - never produces a second entrance.

enum State { IDLE, QUEUED, WAITING, ENTERING, DONE, CANCELLED }

## Human-readable names, for test failures and debug output.
const STATE_NAMES: Dictionary = {
	State.IDLE: "IDLE",
	State.QUEUED: "QUEUED",
	State.WAITING: "WAITING",
	State.ENTERING: "ENTERING",
	State.DONE: "DONE",
	State.CANCELLED: "CANCELLED",
}

var _game_state: Node = null
## The live phase while a run is actually waiting or entering; `IDLE` means "derive
## everything from the flags", which is what a boot does.
var _phase := State.IDLE
## True from the moment an entrance starts until it finishes or aborts: the latch
## that makes a repeated call a no-op instead of a second walk.
var _arrival_running := false


func _init(game_state: Node) -> void:
	_game_state = game_state


func _flag(flag: StringName) -> bool:
	return _game_state != null and bool(_game_state.get_flag(flag, false))


## True while Q's key conversation and the beat that follows it are behind the
## player. Read from the step table, so "the precondition" is exactly "the prologue
## has reached the waiting phase" and cannot drift from the steps themselves.
func precondition_met() -> bool:
	if _flag(StoryFlags.SKIPPED_CLASS):
		return false
	return PrologueSteps.is_done(&"q_wake", _has_flag) \
		and PrologueSteps.is_done(&"expectation", _has_flag)


## The state the story is in right now (see the enum docs above).
func state() -> State:
	# One wall, two directions: the story's escape flag and this session's
	# cancelled phase. `cancel()` can be called before any flag exists, and a
	# restored room carries the flag without the phase - either one refuses
	# every transition below.
	if _flag(StoryFlags.SKIPPED_CLASS) or _phase == State.CANCELLED:
		return State.CANCELLED
	# Done is the lesson's own end: the dismissal the conversation writes.
	# `n_arrived` only ends the entrance - N at the lectern with the lesson
	# still to run is ENTERING, from a live run and from a save alike, so
	# that lesson can finish (exactly once) instead of reading finished.
	if _flag(StoryFlags.CLASS_DISMISSED):
		return State.DONE
	if _phase == State.ENTERING or _flag(StoryFlags.BELL_RUNG) \
		or _flag(StoryFlags.N_ARRIVED):
		# The ring ends the waiting phase even if some other caller rang while the
		# delay was running; a resumed room with N already at the lectern is the
		# same performance partway through - the lesson still has to run.
		return State.ENTERING
	if _phase == State.WAITING:
		return State.WAITING
	if precondition_met():
		return State.QUEUED
	return State.IDLE


func state_name() -> String:
	return String(STATE_NAMES.get(state(), "?"))


## Arms the waiting phase. Refused (false, nothing changes) without the
## precondition, after a skip, or while the event is already waiting, entering or
## done - this is the gating every caller of the delay goes through.
func begin_waiting() -> bool:
	if state() != State.QUEUED:
		return false
	_phase = State.WAITING
	return true


## The delay is over and the entrance starts. Only from `WAITING`.
func begin_entering() -> bool:
	if state() != State.WAITING:
		return false
	_phase = State.ENTERING
	return true


## The class was skipped while the event was queued or waiting: one wall from
## two directions - this session's phase here, the story's escape flag wherever
## the skip is recorded. `state()` reads both, so a cancel that only has the
## phase and a restored room that only has the flag land in the same place.
## Refused once the lesson is over: there is nothing left to cancel.
func cancel() -> void:
	if state() == State.DONE:
		return
	_phase = State.CANCELLED


## Latch for the entrance body: false when an entrance is already running, when the
## story has not rung the bell yet (the event is still `QUEUED`/`WAITING` - the
## entrance cannot be pulled forward past its delay), without the precondition, or
## when the event is already finished or cancelled. The caller releases with
## `end_arrival()` on every path out.
func try_begin_arrival() -> bool:
	var current := state()
	if _arrival_running or current == State.DONE or current == State.CANCELLED:
		return false
	if not precondition_met() or current == State.QUEUED or current == State.WAITING:
		return false
	_arrival_running = true
	return true


func end_arrival() -> void:
	_arrival_running = false


func is_arrival_running() -> bool:
	return _arrival_running


## Drops the in-memory phase, e.g. when a test replaces the story wholesale; the
## next `state()` derives from the flags again.
func reset_phase() -> void:
	_phase = State.IDLE
	_arrival_running = false


func _has_flag(flag: StringName) -> bool:
	return _flag(flag)
