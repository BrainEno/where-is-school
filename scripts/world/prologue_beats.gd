class_name PrologueBeats
extends RefCounted
## The authored beats of the biology-class prologue: waking up, Q coming over, the
## imagined lesson, the waiting phase before the second bell, the bell and the
## substitute teacher.
##
## Split out of `OpeningSequence` (issue #223). The director still decides *which* beat
## runs (`PrologueSteps`, from the story flags), holds the beat lock, plays conversations
## and owns the story clock; every wait here goes through `wait_seconds()` on it, so the
## pause menu stops the beats as it stops everything else. The director keeps its
## `_beat_*` entry points as one-line calls into this object, because they are what the
## headless tests drive.
##
## Each beat checks its own flag first and returns when the story says it already
## happened: a resumed game never sees a beat twice.
##
## N's arrival is one event with explicit states; the rules live in `NEntryEvent`
## (`n_entry()`), and the `bell` / `substitute` beats below are its two halves: the
## waiting phase ends by ringing, the entrance finishes by walking N in.

const WAKE_FADE_SECONDS := 3.0
const WAKE_SETTLE_SECONDS := 2.0
const EXPECTATION_LEAD_IN := 0.8
const EXPECTATION_DISCLAIMER_SECONDS := 2.8
## What the imagined lesson records when it reaches its recollection (`expected_b`, `rec_1`).
const RECOLLECTION_ENTRY: StringName = &"recall_set_square_sound"
const BELL_LEAD_IN := 6.0
## How much of the bell the player hears alone before Q says anything about it.
##
## `assets/audio/bell_second.wav` is 7.4 s: the four-note phrase, then the corridor's quieter
## answer. Speaking at 1.0 s cut the phrase in half and made the bell read as an alert sound;
## this lands on the second phrase, which is when someone in the room would talk over it.
## `tests/bell_sound_test.py` pins the buffer length this assumes.
const BELL_SPEAK_AFTER_SECONDS := 4.6
## The waiting phase: story seconds between Q's conversation ending and the second
## bell ringing, during which the room is the player's to explore. This is the event's
## delay (`NEntryEvent.WAITING`), not a gate on any content - the schoolbag, the
## inspections, Q himself all stay available the whole time, and nothing the player
## does or fails to do shortens or lengthens it. `OpeningSequence` exposes it as a
## pacing knob for tests and capture runs.
const N_ENTRY_DELAY_SECONDS := 30.0
## How often a flag wait looks again, in story seconds.
const FLAG_POLL_SECONDS := 0.25

## The `OpeningSequence` (untyped, as `LocationFlow`'s host is).
var _director: Node = null
var _ui: GameUI = null
var _player: PlayerController = null
var _locations: LocationHost = null
var _bell_audio: AudioStreamPlayer = null
var _wake_audio: AudioStreamPlayer = null
var _flow: LocationFlow = null
var _game_state: Node = null
## Held for the life of the beats: the walk awaits, and a temporary RefCounted could be
## freed while its coroutine is suspended.
var _q_approach := QIntroApproach.new()
## The arrival event's state machine (created once the story state is known below).
var _n_entry: NEntryEvent = null
## Story seconds of the waiting phase. A var, not the const, so a headless test or a
## capture run can compress the pacing without touching the authored default.
var n_entry_delay_seconds: float = N_ENTRY_DELAY_SECONDS
## True when the classroom was entered through the intro climax white-flash transition.
var _intro_flash_handoff: bool = false


func _init(director: Node, ui: GameUI, player: PlayerController, locations: LocationHost,
		bell_audio: AudioStreamPlayer, wake_audio: AudioStreamPlayer, flow: LocationFlow,
		game_state: Node) -> void:
	_director = director
	_ui = ui
	_player = player
	_locations = locations
	_bell_audio = bell_audio
	_wake_audio = wake_audio
	_flow = flow
	_game_state = game_state
	_n_entry = NEntryEvent.new(game_state)


## The arrival event's state machine, for the director (and its tests) to query.
func n_entry() -> NEntryEvent:
	return _n_entry


## Marks whether `wake()` and `q_wake()` should hand off from the intro white flash.
func set_intro_flash_handoff(enabled: bool) -> void:
	_intro_flash_handoff = enabled


## Configures the wake initial fade and pose, consuming `Session`'s intro flash flag when present.
func prepare_wake(session: Node) -> void:
	var from_flash := session != null and session.has_method("consume_intro_flash") \
		and bool(session.call("consume_intro_flash"))
	_intro_flash_handoff = from_flash
	if from_flash:
		_ui.fade.set_opaque_white()
	else:
		_ui.fade.set_opaque()
	_player.set_wake_pose(1.0)
	_player.set_camera_roll(_player.wake_camera_roll)


func _hud() -> GameHud:
	return _ui.hud if _ui != null else null


func _has_flag(flag: StringName) -> bool:
	return bool(_game_state.get_flag(flag, false))


## Waits until `flag` is set or `limit_seconds` of story time have passed. Also stops when
## the player has skipped class: nothing the prologue waits for can happen after that.
func wait_for_flag(flag: StringName, limit_seconds: float) -> void:
	var elapsed := 0.0
	while elapsed < limit_seconds:
		if _has_flag(flag) or _has_flag(StoryFlags.SKIPPED_CLASS):
			return
		await _director.wait_seconds(FLAG_POLL_SECONDS)
		elapsed += FLAG_POLL_SECONDS


## Q's one reminder after the player searches the schoolbag (`q_after_bag`), fired from
## the director's flag handler when the bag's *seen* flag lands - a real read, not a
## fixture setting `textbook_missing` by hand - the way the old bag step used to play it.
## The guards are
## the old step's: Q's first talk finished, the shared reply not already said, no skip,
## no lesson in progress, and the slice still running. `b_introduced` / `slice_finished`
## come from the director because Q's presence and the end card live there. A restored
## session never lands here: a flag already set at boot emits no change.
func maybe_q_after_bag(b_introduced: bool, slice_finished: bool) -> void:
	if not b_introduced or _has_flag(StoryFlags.Q_BOOK_TALK_DONE):
		return
	if _has_flag(StoryFlags.SKIPPED_CLASS) or _has_flag(StoryFlags.CLASS_DISMISSED) \
			or _has_flag(StoryFlags.N_ARRIVED) or slice_finished:
		return
	# Awaitable body, fired without awaiting: the beat waits for whatever dialogue is
	# on screen first.
	await _director.begin_beat()
	# Re-check under the lock: the talk may have happened while we waited for it,
	# and the lesson may have started.
	if _has_flag(StoryFlags.Q_BOOK_TALK_DONE) or _has_flag(StoryFlags.SKIPPED_CLASS) \
			or _has_flag(StoryFlags.CLASS_DISMISSED) or _has_flag(StoryFlags.N_ARRIVED):
		_director.end_beat()
		return
	await _director.play_conversation(&"q_after_bag")
	_director.end_beat()


## Beat A: wake up. Fade in and settle into an upright seated pose; the first deliberate
## movement is what starts the existing get-up transition.
func wake() -> void:
	_wake_audio.play()
	if _intro_flash_handoff:
		_ui.fade.fade_from_white(0.3)
		_player.settle_wake_seated_pose(0.6)
		_player.settle_camera_roll(0.6)
		if _hud() != null:
			_hud().set_objective("objective.get_bearings")
		return
	await _ui.fade.fade_from_black(WAKE_FADE_SECONDS)
	var pose_tween := _player.settle_wake_seated_pose(WAKE_SETTLE_SECONDS)
	_player.settle_camera_roll(WAKE_SETTLE_SECONDS)
	if pose_tween != null:
		await pose_tween.finished
	await _director.wait_seconds(0.4)
	_director.allow_player_control()
	if _hud() != null:
		_hud().set_objective("objective.get_bearings")


## Beat B: Q comes over before speaking. The room owns Q's initial placement and
## may provide a QOpeningTalk marker for the final composition (#159). This beat
## never changes the protagonist's wake/seat pose, camera or location (#121).
func q_wake() -> void:
	if _has_flag(StoryFlags.MET_Q):
		_intro_flash_handoff = false
		return
	var from_flash := _intro_flash_handoff
	_intro_flash_handoff = false
	# Hold the existing beat lock during the approach as well as during dialogue:
	# an early E/click must not start a second q_wake while Q is coming over.
	await _director.begin_beat()
	if _has_flag(StoryFlags.MET_Q):
		if from_flash:
			_director.allow_player_control()
		_director.end_beat()
		return
	var arrived := false
	if from_flash:
		arrived = _q_approach.place_at_landing(_locations.get_current(), _player)
		if not arrived:
			arrived = await _q_approach.run(_locations.get_current(), _player, _director)
	else:
		await _director.wait_seconds(0.9)
		arrived = await _q_approach.run(_locations.get_current(), _player, _director)
	if arrived:
		await _director.play_conversation(&"q_wake")
	# The player chose to picture B when Q described her (`q_b_looks`, `imagine_b`):
	# the imagined lesson starts the moment Q's talk ends, inside the same beat. The choice
	# sits in `q_wake` after Q has described B, so it already implies the #171 order; it
	# does not wait on `q_first_talk_done`, which another listener of the same
	# `conversation_finished` emission writes.
	if _has_flag(StoryFlags.IMAGINE_B_CHOSEN) and not _has_flag(StoryFlags.EXPECTATION_PLAYED):
		await _imagine_b()
	if from_flash:
		_director.allow_player_control()
	_director.end_beat()


## The schoolbag beat is gone from the step list: the bag is optional room content
## and never gates the lesson (see `PrologueSteps.STEPS`). Q's one reminder after a
## search (`q_after_bag`) now plays from the director's `textbook_missing` watcher,
## the moment the player actually finds the bag empty - in the same beat, with the
## same guards this beat used to hold.


## Beat E: expectation, clearly framed as imagination. It plays only when the player
## chose to picture B after Q described her, and normally that already happened at the
## end of the Q beat. This step is the fallback for a run that stopped in between (a Q talk
## started from the room rather than the approach, or a reload): it plays the scene once
## if it was chosen and never played. Otherwise the step is recorded as skipped
## (`expectation_skipped`), so it stays closed for the rest of the run.
func expectation() -> void:
	if _has_flag(StoryFlags.EXPECTATION_PLAYED):
		return
	# B speaks in this scene, so it also waits for Q to have told the player about the
	# lesson first (#171). A Q talk that never finished passes the scene over.
	if not _has_flag(StoryFlags.IMAGINE_B_CHOSEN) or not _director.is_b_introduced():
		_game_state.set_flag(StoryFlags.EXPECTATION_SKIPPED, true)
		return
	await _director.wait_seconds(EXPECTATION_LEAD_IN)
	await _director.begin_beat()
	await _imagine_b()
	_director.end_beat()


## The imagined lesson itself, inside a beat the caller holds: the title card, the
## subjective conversation (whose hubs always offer a way out), the disclaimer.
func _imagine_b() -> void:
	var score := _director.get_node_or_null(^"ScoreDirector") as ScoreDirector
	if score != null:
		score.set_imagining(true)
	_ui.overlay.show_localized_overlay("overlay.expect_title", "overlay.expect_body")
	await _director.wait_seconds(0.7)
	await _director.play_conversation(&"expected_b")
	# Every hub offers a way out of the fantasy; leaving before the recollection
	# (`rec_1`) means the set-square sound was never remembered.
	var narrative := _director.get_node_or_null(^"/root/NarrativeState")
	if narrative != null and not narrative.has_entry(RECOLLECTION_ENTRY):
		_game_state.set_flag(StoryFlags.EXPECTATION_LEFT_EARLY, true)
	_ui.overlay.show_localized_overlay("overlay.deny_title", "overlay.deny_body")
	await _director.wait_seconds(EXPECTATION_DISCLAIMER_SECONDS)
	await _ui.overlay.hide_overlay()
	_game_state.set_flag(StoryFlags.EXPECTATION_PLAYED, true)
	if is_instance_valid(score):
		score.set_imagining(false)


## The waiting phase, then the ring - the first half of N's arrival event. The delay
## is the event's `WAITING` state: the player keeps control, the room stays
## explorable, and neither the schoolbag nor any other side activity can end it
## early. A skip cancels the event outright.
func bell() -> void:
	if _has_flag(StoryFlags.BELL_RUNG) or _has_flag(StoryFlags.SKIPPED_CLASS):
		return
	# QUEUED -> WAITING. Refused when Q's conversation is not behind the player, so
	# a direct call cannot ring the bell - and so cannot bring N in - out of order;
	# also refused while another caller already owns the delay.
	if not _n_entry.begin_waiting():
		return
	# Story time, pause-safe (`wait_for_flag` polls the story clock and stops on a
	# skip). `BELL_RUNG` is only ever written by the ring below, so the wait lasts
	# the whole delay; the flag argument keeps it on the one shared helper.
	await wait_for_flag(StoryFlags.BELL_RUNG, n_entry_delay_seconds)
	if _has_flag(StoryFlags.SKIPPED_CLASS):
		_n_entry.cancel()
		return
	if _has_flag(StoryFlags.BELL_RUNG):
		# Another caller rang while the delay ran; the ring is done, phase or not.
		return
	# WAITING -> ENTERING: the entrance performance starts with the bell.
	if not _n_entry.begin_entering():
		return
	await _director.begin_beat()
	# The rear door may have been taken while this call waited for the lock.
	if _has_flag(StoryFlags.SKIPPED_CLASS):
		_n_entry.cancel()
		_director.end_beat()
		return
	_game_state.set_flag(StoryFlags.BELL_RUNG, true)
	_bell_audio.play()
	_hud().set_objective("objective.bell")
	# Q speaks into the bell's tail rather than over its head. The phrase is 7.4 s long -
	# four struck bars, then the corridor answering - so the wait is most of it: long enough
	# that the player hears a bell and not an alarm, short enough that nobody is left standing
	# in a silent room wondering whether the beat stalled.
	await _director.wait_seconds(BELL_SPEAK_AFTER_SECONDS)
	await _director.play_conversation(&"bell_moment")
	_director.end_beat()


func substitute() -> void:
	# The class is already dismissed: N's lesson is over, and the player may not even be
	# in the room N is in any more. Nothing to look for. The same once they skipped it.
	if _has_flag(StoryFlags.CLASS_DISMISSED) or _has_flag(StoryFlags.SKIPPED_CLASS):
		return
	# One event, one entrance (`NEntryEvent`): the latch refuses a second caller while
	# this one runs, an entrance pulled forward before the bell rang, a run without Q's
	# conversation behind it, and a repeat after the story finished or cancelled it.
	if not _n_entry.try_begin_arrival():
		return
	var location := _locations.get_current()
	if location == null:
		push_error("OpeningSequence: no location loaded for the substitute beat.")
		_n_entry.end_arrival()
		return
	var actor := location.find_actor(NPresence.ACTOR_ID)
	if actor == null:
		push_error("OpeningSequence: the classroom has no actor with npc_id 'n'.")
		_n_entry.end_arrival()
		return
	var points := location.get_waypoint_path(NPresence.ENTRY_PATH)
	if points.size() < 2:
		push_error("OpeningSequence: 'NEntryPath' needs at least two markers.")
		_n_entry.end_arrival()
		return

	# A resumed game may already have walked N in; the flag says so, and walking the
	# same path again would put a second N at the front of the room. `NPresence` has
	# already put that N at the lectern, when the room was entered.
	if not _has_flag(StoryFlags.N_ARRIVED):
		await _director.begin_beat()
		# The rear door may have been taken while this call waited for the lock.
		if _has_flag(StoryFlags.SKIPPED_CLASS):
			_n_entry.cancel()
			_director.end_beat()
			_n_entry.end_arrival()
			return
		actor.place_at(points[0], points[1])
		_director.end_beat()

		await actor.walk_along(points.slice(1))
		# N walks in while the player still has the controls; the rear door may have been
		# taken meanwhile, and N's class must not start in the corridor.
		if _has_flag(StoryFlags.SKIPPED_CLASS):
			_n_entry.cancel()
			_n_entry.end_arrival()
			return

	await _director.begin_beat()
	if _has_flag(StoryFlags.SKIPPED_CLASS):
		_n_entry.cancel()
		_director.end_beat()
		_n_entry.end_arrival()
		return
	_game_state.set_flag(StoryFlags.N_ARRIVED, true)
	await _director.wait_seconds(0.4)
	await _director.play_conversation(&"n_class")
	_director.end_beat()
	_flow.update_exit_prompt()
	_n_entry.end_arrival()

