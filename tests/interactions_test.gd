extends SceneTree
## The prologue's interaction points, checked through what they do:
## INTERACTION-COVERAGE, INTERACTION-PROMPT-CONSISTENCY and INTERACTION-REPEAT-SAFETY.
##
## The real main scene, the real classroom, activated through
## `InteractionController` - every assertion reads the line, the prompt, the flag or
## the conversation the game itself produced:
##
## 1. **Coverage.** The points this task added or re-routed - the clock, the empty
##    desk, the stationery, Q's waiting-phase talk, the blackboard and lectern stage
##    swaps, and the classmate after dismissal - each deliver their concrete effect.
## 2. **Prompt consistency.** Every interactable resolves a non-empty prompt; a
##    faced target shows its inspection's prompt; opening a dialogue clears it and
##    closing restores it; walking away clears it; a story flag (the class ending)
##    updates the door's prompt in place.
## 3. **Repeat safety.** Re-reading an inspection shows the short repeat, not the
##    first read, and the flag is written once; Q's waiting talk can run twice and
##    still hands control back cleanly both times.

const Harness = preload("res://tests/test_harness.gd")
const MAIN := "res://scenes/main/main.tscn"
const SETTINGS_SCRIPT := "res://scripts/autoload/settings_manager.gd"
const SESSION_SCRIPT := "res://scripts/ui/game_session.gd"

## Every interactable the classroom scene authors (from classroom.tscn).
const CLASSROOM_INTERACTABLES: Array[StringName] = [
	&"blackboard", &"chair_sit", &"classroom_door", &"clock", &"curtain",
	&"empty_desk", &"front_desk", &"own_desk", &"projector_screen", &"q_talk",
	&"rear_door", &"schoolbag", &"set_square", &"stationery", &"student_talk",
	&"timetable", &"window",
]

var _check := Harness.Checker.new()
var _notes: Array[String] = []
var _state: Node = null
var _narrative: Node = null
var _world: Node = null
var _sequence: OpeningSequence = null
var _dialogue: DialogueController = null
var _host: LocationHost = null
var _player: PlayerController = null
var _interaction: InteractionController = null
var _ui: GameUI = null
var _started: Array[StringName] = []


func _initialize() -> void:
	Harness.arm_watchdog(self, 240.0, "interactions_test.gd")
	call_deferred("_run")


func _run() -> void:
	var autoloads := Harness.ensure_state_autoloads(self)
	_state = autoloads["game_state"]
	_narrative = autoloads["narrative_state"]
	if _state == null or _narrative == null:
		Harness.finish(self, ["State autoloads are unavailable."], "")
		return
	Harness.clear_session_state(self)
	var settings := Harness.ensure_autoload(self, "Settings", SETTINGS_SCRIPT)
	Harness.ensure_autoload(self, "Session", SESSION_SCRIPT)
	if settings != null:
		settings.call("reset_to_defaults")
	Engine.time_scale = 4.0

	await _boot()
	if _world == null:
		return
	_dialogue.conversation_started.connect(
		func(id: StringName) -> void: _started.append(id)
	)

	await _check_coverage()
	await _check_prompt_consistency()
	await _check_repeat_safety()
	await _check_inspection_popup()

	Engine.time_scale = 1.0
	await _free_world()
	Harness.clear_session_state(self)
	print("::notice title=Interactions::%s" % " | ".join(_notes))
	Harness.finish(
		self, _check.failures,
		"The new interaction points all deliver, prompts follow target, dialogue and "
		+ "story state, and repeats stay short."
	)


# --- Cases ------------------------------------------------------------------


## INTERACTION-COVERAGE: seven points across the five required kinds, each with the
## concrete feedback the task demands (a line, a record, a routed conversation, a
## stage swap).
func _check_coverage() -> void:
	# 1. Environment/space observation: the wall clock.
	await _expect_inspection(
		&"clock", &"classroom_clock", &"saw_clock_nine", "coverage: clock"
	)
	# 2. Information gap / memory fragment: the empty desk in the last row.
	await _expect_inspection(
		&"empty_desk", &"classroom_empty_desk", &"saw_empty_desk", "coverage: empty desk"
	)
	if not _narrative.has_entry(&"recall_empty_desk"):
		_check.fail("coverage: the empty desk's recall fragment was not recorded.")
	# 3. Classroom object / study environment: the stationery on the protagonist's desk.
	await _expect_inspection(
		&"stationery", &"classroom_stationery", &"saw_stationery", "coverage: stationery"
	)

	# 4. Q relationship: the waiting-phase conversation, routed from flags alone
	#    (no textbook, no bag, no bell - the router's q_waiting rule).
	_state.set_flag(StoryFlags.MET_Q, true)
	_state.set_flag(StoryFlags.Q_FIRST_TALK_DONE, true)
	_state.set_flag(StoryFlags.EXPECTATION_SKIPPED, true)
	_started.clear()
	var q := _find(&"q_talk")
	_check.expect(q != null, "coverage: the classroom lost q_talk.")
	if q != null:
		_interaction.request_activation(q)
		await _wait_closed()
	_check.expect(
		_started.has(&"q_waiting"),
		"coverage: q_talk did not route to q_waiting (got %s)." % str(_started)
	)

	# 5. Later-plot state, not forced: the blackboard switches its reading after N
	#    dismisses the class - same hotspot, new text, no second interactable.
	var board := _find(&"blackboard")
	_check.expect(board != null, "coverage: the classroom lost the blackboard.")
	if board != null:
		_check.expect(
			board.inspection_id == &"classroom_blackboard",
			"coverage: before dismissal the blackboard reads %s." % String(board.inspection_id)
		)
		_state.set_flag(StoryFlags.CLASS_DISMISSED, true)
		await _frames(4)
		_check.expect(
			board.inspection_id == &"classroom_blackboard_after",
			"coverage: after dismissal the blackboard still reads %s."
				% String(board.inspection_id)
		)
		await _present(&"blackboard")
		_check.expect(
			_dialogue.get_current_line().get("text", "") != "",
			"coverage: the dismissed blackboard's new line would not present."
		)
		await _close_presentations()

	# 6. The lectern's reading follows N's arrival the same way.
	_state.set_flag(StoryFlags.N_ARRIVED, true)
	await _frames(4)
	var lectern := _find(&"front_desk")
	_check.expect(lectern != null, "coverage: the classroom lost the lectern.")
	if lectern != null:
		_check.expect(
			lectern.inspection_id == &"classroom_lectern_after",
			"coverage: with N arrived the lectern still reads %s."
				% String(lectern.inspection_id)
		)

	# 7. The classmate after dismissal: the router's CLASS_DISMISSED rule.
	_started.clear()
	var student := _find(&"student_talk")
	_check.expect(student != null, "coverage: the classroom lost student_talk.")
	if student != null:
		_interaction.request_activation(student)
		await _wait_closed()
	_check.expect(
		_started.has(&"student_after_lesson"),
		"coverage: student_talk did not route to student_after_lesson (got %s)."
			% str(_started)
	)
	_notes.append("coverage: clock, empty desk, stationery, q_waiting, two stage swaps, student_after_lesson")


## INTERACTION-PROMPT-CONSISTENCY: every prompt resolves; the shown line follows the
## target, the dialogue state, distance, and the story.
func _check_prompt_consistency() -> void:
	# Every authored interactable names a prompt (an inspection's or its own).
	for id: StringName in CLASSROOM_INTERACTABLES:
		var node := _find(id)
		if node == null:
			_check.fail("Prompt: the classroom lost '%s'." % String(id))
			continue
		var shown := _dialogue.get_interact_prompt(node)
		if shown.strip_edges().is_empty():
			_check.fail("Prompt: '%s' resolves an empty prompt." % String(id))

	# Facing the clock shows exactly that inspection's prompt.
	var clock := _find(&"clock")
	if clock != null and await _face_until(clock):
		_interaction.mouse_targeting = false
		await _frames(6)
		_check.expect(
			_interaction.get_current_target() == clock,
			"Prompt: facing the clock selected %s."
				% _name_of(_interaction.get_current_target())
		)
		var library: InspectionLibrary = _dialogue.get_inspection_library()
		var entry := library.get_inspection(&"classroom_clock")
		var expected := entry.prompt if entry != null else ""
		var hud_text := _ui.hud.get_prompt_text() if _ui != null and _ui.hud != null else ""
		_check.expect(
			not expected.is_empty() and hud_text.ends_with(expected),
			"Prompt: facing the clock shows '%s', not its inspection prompt '%s'."
				% [hud_text, expected]
		)
		var clock_cue := hud_text

		# A dialogue clears the cue; closing it restores the same target's cue.
		_dialogue.present_inspection(&"classroom_stationery")
		await _frames(4)
		_check.expect(
			_ui.hud.get_prompt_text().is_empty(),
			"Prompt: an open inspection left the cue '%s' on screen."
				% _ui.hud.get_prompt_text()
		)
		await _close_presentations()
		await _frames(6)
		_check.expect(
			_interaction.get_current_target() == clock
				and _ui.hud.get_prompt_text().ends_with(expected),
			"Prompt: after closing, target %s cue '%s'."
				% [_name_of(_interaction.get_current_target()), _ui.hud.get_prompt_text()]
		)

		# Leaving reach clears it.
		_player.teleport(Transform3D(Basis.IDENTITY, Vector3(0.0, 0.0, 0.25)))
		await _frames(8)
		_check.expect(
			_interaction.get_current_target() != clock,
			"Prompt: walking away kept the clock as the target."
		)
		_check.expect(
			_ui.hud.get_prompt_text() != clock_cue,
			"Prompt: walking away left the clock's cue '%s' on screen."
				% _ui.hud.get_prompt_text()
		)

	# The class ending updates the door's prompt in place: same target, new line.
	# Coverage already set the flag, so put the door back to its lesson-time reading
	# first and watch the change happen live.
	var door := _find(&"classroom_door")
	if door != null and await _face_until(door):
		_interaction.mouse_targeting = false
		_state.set_flag(StoryFlags.CLASS_DISMISSED, false)
		await _frames(8)
		var before := _ui.hud.get_prompt_text()
		_check.expect(not before.is_empty(), "Prompt: the closed door shows no prompt.")
		_state.set_flag(StoryFlags.CLASS_DISMISSED, true)
		# The exit updates itself and the director re-emits the target on the next
		# frame, so the cue must follow without the player moving.
		await _frames(8)
		var after := _ui.hud.get_prompt_text()
		_check.expect(
			not after.is_empty() and after != before,
			"Prompt: the door's cue did not follow the class ending ('%s' -> '%s')."
				% [before, after]
		)
	_notes.append("prompts: all %d resolve; cue follows target, dialogue, distance and the door's flag" % CLASSROOM_INTERACTABLES.size())


## INTERACTION-REPEAT-SAFETY: a second read is the short repeat (and the seen flag
## lands once), and Q's waiting talk can run twice without sticking.
func _check_repeat_safety() -> void:
	var clock := _find(&"clock")
	if clock == null:
		_check.fail("Repeat: the classroom lost the clock.")
		return

	# First read: the full line, and the seen flag is written.
	_check.expect(await _present(&"clock"), "Repeat: the clock would not present the first time.")
	var first_text := String(_dialogue.get_current_line().get("text", ""))
	_check.expect(not first_text.is_empty(), "Repeat: the first clock read is empty.")
	await _close_presentations()
	_check.expect(
		bool(_state.get_flag(StoryFlags.inspection_seen_flag(&"classroom_clock"), false)),
		"Repeat: the clock's seen flag was not written."
	)

	# Second read: the short repeat variant, and the repeat line the library
	# authored - not the full first-read text again.
	_check.expect(await _present(&"clock"), "Repeat: the clock would not present the second time.")
	var line := _dialogue.get_current_line()
	_check.expect(
		String(line.get("variant", "")) == "repeat",
		"Repeat: the second clock read is '%s', not the repeat variant."
			% String(line.get("variant", ""))
	)
	var library: InspectionLibrary = _dialogue.get_inspection_library()
	var entry := library.get_inspection(&"classroom_clock")
	var second_text := String(line.get("text", ""))
	_check.expect(
		entry != null and not String(entry.repeat_text).is_empty()
			and second_text == String(entry.repeat_text)
			and second_text != String(entry.text),
		"Repeat: the second clock read is not the authored repeat line."
	)
	await _close_presentations()

	# The schoolbag, the task's original repeat offender, behaves the same way.
	var bag := _find(&"schoolbag")
	if bag != null:
		_check.expect(await _present(&"schoolbag"), "Repeat: the schoolbag would not present.")
		await _close_presentations()
		_check.expect(await _present(&"schoolbag"), "Repeat: the schoolbag would not re-present.")
		_check.expect(
			String(_dialogue.get_current_line().get("variant", "")) == "repeat",
			"Repeat: the second bag read is not the repeat variant."
		)
		await _close_presentations()
	else:
		_check.fail("Repeat: the classroom lost the schoolbag.")

	# Q's waiting talk is short and repeatable: twice, and control comes back both
	# times - no stuck beat, no ever-growing dialogue.
	_state.set_flag(StoryFlags.MET_Q, true)
	_state.set_flag(StoryFlags.EXPECTATION_SKIPPED, true)
	_state.set_flag(StoryFlags.CLASS_DISMISSED, false)
	# The bag read two steps up writes textbook_missing (its whole point); the
	# waiting-phase route needs the run to look like it never happened.
	_state.set_flag(StoryFlags.TEXTBOOK_MISSING, false)
	var q := _find(&"q_talk")
	if q == null:
		_check.fail("Repeat: the classroom lost q_talk.")
		return
	for attempt in 2:
		_started.clear()
		_interaction.request_activation(q)
		await _wait_closed()
		if not _started.has(&"q_waiting"):
			_check.fail(
				"Repeat: attempt %d did not play q_waiting (got %s)." % [attempt + 1, str(_started)]
			)
			break
		await _frames(4)
		if _player == null or not _player.is_control_enabled():
			_check.fail("Repeat: attempt %d did not hand control back." % (attempt + 1))
			break
	_notes.append("repeat: clock and bag show their short repeat; q_waiting ran twice with control back")


## INSPECTION-POPUP: verifies non-pollution of NarrativeStream, in-place locale refresh,
## emulated-mouse deduplication, viewport clamping for off-screen anchors, and control return.
func _check_inspection_popup() -> void:
	var popup := _ui.inspection_popup
	if popup == null:
		_check.fail("popup: GameUI.inspection_popup is null.")
		return
	var stream_before := _dialogue.get_narrative_stream().get_entries().size()
	var backlog_before := _ui.backlog.get_entry_count()
	var bag := _find(&"schoolbag")
	var anchor: Variant = bag.global_position if bag != null else Vector3(0.0, 0.0, 0.0)
	var inspection_id: StringName = bag.inspection_id if bag != null else &"classroom_clock"
	_check.expect(
		_dialogue.present_inspection(inspection_id, anchor),
		"popup: could not present schoolbag inspection."
	)
	await _frames(3)
	_check.expect(
		popup.visible and not _ui.dialogue_panel.visible,
		"popup: inspection did not open InspectionPopup exclusively."
	)
	_check.expect(
		_dialogue.get_narrative_stream().get_entries().size() == stream_before,
		"popup: object inspection polluted NarrativeStream."
	)
	_check.expect(
		_ui.backlog.get_entry_count() == backlog_before + 1,
		"popup: object inspection did not record exactly one backlog entry."
	)
	var prev_locale := L10n.current
	var other_locale := "en" if prev_locale == "zh-CN" else "zh-CN"
	var before_text := popup.get_body_text()
	L10n.set_locale(other_locale)
	_dialogue.apply_locale(other_locale)
	await _frames(2)
	var after_text := popup.get_body_text()
	_check.expect(
		not after_text.is_empty() and after_text != before_text,
		"popup: locale switch did not refresh InspectionPopup body in place."
	)
	_check.expect(
		_ui.backlog.get_entry_count() == backlog_before + 1,
		"popup: locale switch duplicated a backlog entry."
	)
	L10n.set_locale(prev_locale)
	_dialogue.apply_locale(prev_locale)
	await _frames(2)

	# Emulated mouse-from-touch must be ignored so a single tap cannot double-advance.
	var emulated := InputEventMouseButton.new()
	emulated.button_index = MOUSE_BUTTON_LEFT
	emulated.pressed = true
	emulated.device = InputEvent.DEVICE_ID_EMULATION
	popup._gui_input(emulated)
	await _frames(2)
	_check.expect(
		popup.visible and _dialogue.is_busy(),
		"popup: emulated mouse event closed the popup instead of being deduplicated."
	)

	# Far behind-camera / off-screen anchor must still clamp inside the viewport.
	var prev_size := root.size
	root.size = Vector2i(1280, 720)
	popup.show_line({"title": "Test", "text": "Behind camera fallback"}, Vector3(9999.0, 9999.0, 9999.0))
	await _frames(3)
	var vp := popup.get_viewport_rect().size
	var rect := popup.get_card_rect()
	_check.expect(
		rect.position.x >= 0.0 and rect.position.y >= 0.0
		and rect.end.x <= vp.x + 1.0 and rect.end.y <= vp.y + 1.0,
		"popup: off-screen anchor card rect %s escaped viewport %s." % [str(rect), str(vp)]
	)
	root.size = prev_size

	# A real click closes the popup and returns control to the player.
	var click := InputEventMouseButton.new()
	click.button_index = MOUSE_BUTTON_LEFT
	click.pressed = true
	popup._gui_input(click)
	await _frames(4)
	_check.expect(
		not popup.visible and not _dialogue.is_busy(),
		"popup: left click did not close the inspection popup."
	)
	_check.expect(
		_player != null and _player.is_control_enabled(),
		"popup: closing the inspection popup did not restore player control."
	)
	_notes.append("popup: stream clean, locale refresh in-place, touch dedup, viewport clamp, control restored")


# --- Helpers ----------------------------------------------------------------


## Presents an inspection and closes it; asserts the id that was shown by reading
## back the entry the library resolved (the presented line comes from that entry).
func _expect_inspection(
	interact_id: StringName, inspection_id: StringName, record_id: StringName, label: String
) -> void:
	var node := _find(interact_id)
	if node == null:
		_check.fail("%s: the classroom lost '%s'." % [label, String(interact_id)])
		return
	if node.inspection_id != inspection_id:
		_check.fail(
			"%s: '%s' reads %s, not %s." % [label, String(interact_id), String(node.inspection_id), String(inspection_id)]
		)
		return
	if not await _present(interact_id):
		_check.fail("%s: the inspection would not present." % label)
		return
	var text := String(_dialogue.get_current_line().get("text", ""))
	if text.strip_edges().is_empty():
		_check.fail("%s: presented an empty line." % label)
	_check.expect(
		_ui.inspection_popup != null and _ui.inspection_popup.visible,
		"%s: object inspection did not open the floating InspectionPopup." % label
	)
	_check.expect(
		not _ui.dialogue_panel.visible,
		"%s: object inspection unexpectedly opened the full right-hand DialoguePanel." % label
	)
	if _ui.inspection_popup != null:
		_check.expect(
			_ui.inspection_popup.get_body_text() == text,
			"%s: InspectionPopup body '%s' did not match presented text."
				% [label, _ui.inspection_popup.get_body_text()]
		)
	await _close_presentations()
	_check.expect(
		_ui.inspection_popup == null or not _ui.inspection_popup.visible,
		"%s: InspectionPopup stayed visible after closing." % label
	)
	if not _narrative.has_entry(record_id):
		_check.fail("%s: the narrative never recorded '%s'." % [label, String(record_id)])


func _present(interact_id: StringName) -> bool:
	var node := _find(interact_id)
	if node == null or String(node.inspection_id).is_empty():
		return false
	return _dialogue.present_inspection(node.inspection_id)


func _close_presentations() -> void:
	var guard := 0
	while _dialogue.is_busy() and guard < 80:
		_dialogue.advance_presentation()
		await _frames(2)
		guard += 1
	if _dialogue.is_busy():
		_check.fail("A presentation would not close.")


## Advances whatever activation started (a conversation runs line by line under the
## player's own advance) until it finishes.
func _wait_closed() -> void:
	var guard := 0
	while _dialogue.is_busy() and guard < 600:
		if _dialogue.has_pending_choices():
			_dialogue.select_choice(0)
		else:
			_dialogue.advance_presentation()
		await _frames(3)
		guard += 1
	if _dialogue.is_busy():
		_check.fail("A conversation would not finish.")


## Stands somewhere the interaction sensor can actually reach `target`, facing it
## with the pointer out of the way, and keeps trying spots until the facing
## resolver picks it - physical overlap, not just horizontal distance.
func _face_until(target: Interactable) -> bool:
	_interaction.mouse_targeting = false
	var map := _player.navigation_agent.get_navigation_map()
	var origin := target.global_position
	for radius: float in [1.0, 1.4, 1.8, 2.2]:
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
			_player.teleport(Transform3D(
				Basis(Vector3.UP, yaw), Vector3(snapped.x, snapped.y + 0.05, snapped.z)
			))
			for step in 12:
				await _frames(2)
				if _interaction.get_current_target() == target:
					return true
	return false


func _find(interact_id: StringName) -> Interactable:
	if _host == null:
		return null
	var room := _host.get_current()
	if room == null:
		return null
	return room.find_interactable(interact_id)


func _name_of(node: Variant) -> String:
	var interactable := node as Interactable
	return String(interactable.interact_id) if interactable != null else "nothing"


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
	_ui = _world.get_node(^"GameUI") as GameUI
	if _player != null:
		_interaction = _player.get_node_or_null(^"InteractionController") as InteractionController
	if _host == null or _player == null or _dialogue == null or _ui == null:
		Harness.finish(self, ["Main did not expose the nodes interactions_test needs."], "")
		_world = null
		return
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
	_ui = null




## Real frames, so the count is wall-clock time whether or not time is scaled.
func _frames(count: int) -> void:
	for i in count:
		await process_frame
