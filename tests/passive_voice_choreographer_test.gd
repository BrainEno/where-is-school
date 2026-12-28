extends SceneTree
## Headless tests for PassiveVoiceChoreographer (budgets, cooldowns, arbitration,
## passive whispers) and PortraitMoodDirector (mood states, check flashes, emblems).

var _failures: Array[String] = []


func _assert(cond: bool, msg: String) -> void:
	if not cond:
		_failures.append(msg)
		push_error("FAIL: " + msg)


func _initialize() -> void:
	call_deferred("_run")


func _run() -> void:
	_test_passive_whisper_threshold_and_cooldowns()
	_test_voice_session_budget_exhaustion()
	_test_build_stream_entry_format()
	_test_portrait_mood_director_states_and_flash()
	if _failures.is_empty():
		print("PASS: passive_voice_choreographer_test")
		quit(0)
	else:
		print("passive_voice_choreographer_test: FAIL (%d)" % _failures.size())
		quit(1)


func _test_passive_whisper_threshold_and_cooldowns() -> void:
	var abilities := InnerAbilities.load_all()
	_assert(abilities.is_valid(), "InnerAbilities loaded")
	var ids := abilities.get_ability_ids()
	_assert(not ids.is_empty(), "at least one inner ability registered")
	var first_id := ids[0]
	var first_val := abilities.get_value(first_id)

	var state: Node = preload("res://scripts/autoload/game_state.gd").new()
	var dir := PassiveVoiceChoreographer.new(abilities, state, 4.0, 12.0)

	# Too hard for passive threshold (ability + 6 < difficulty)
	var fail_w := dir.evaluate_passive_whisper(first_id, first_val + 9, "Should not fire.", "room/a")
	_assert(fail_w.is_empty(), "passive whisper fails when difficulty exceeds ability + 6")

	# Passing threshold fires and records
	var pass_w := dir.evaluate_passive_whisper(first_id, first_val + 6, "Notice the loose tile.", "room/b")
	_assert(not pass_w.is_empty(), "passive whisper fires at exact threshold")
	_assert(dir.get_voice_session_count(first_id) == 1, "voice session count increments to 1")
	_assert(dir.get_history().size() == 1, "history records 1 passive interjection")

	# Global cooldown blocks immediate second whisper even for another voice
	var second_id := ids[1] if ids.size() > 1 else first_id
	var blocked_global := dir.evaluate_passive_whisper(
		second_id, abilities.get_value(second_id) + 5, "Too soon.", "room/c"
	)
	_assert(blocked_global.is_empty(), "global cooldown blocks rapid back-to-back whispers")

	# Step past global cooldown (5s) -> first_id still on per-voice cooldown (12s), second_id allowed
	dir.step_time(5.0)
	var blocked_voice := dir.evaluate_passive_whisper(
		first_id, first_val + 5, "Same voice too soon.", "room/d"
	)
	_assert(blocked_voice.is_empty(), "per-voice cooldown blocks same voice at 5s")
	if ids.size() > 1:
		var ok_second := dir.evaluate_passive_whisper(
			second_id, abilities.get_value(second_id) + 5, "Second voice chimes in.", "room/e"
		)
		_assert(not ok_second.is_empty(), "different voice fires after global cooldown clears")

	state.free()


func _test_voice_session_budget_exhaustion() -> void:
	var abilities := InnerAbilities.load_all()
	var state: Node = preload("res://scripts/autoload/game_state.gd").new()
	var target_id := abilities.get_ability_ids()[0]
	var data := abilities.get_ability(target_id)
	var max_budget := data.max_passive
	_assert(max_budget >= 1, "target ability has positive max_passive budget")

	var dir := PassiveVoiceChoreographer.new(abilities, state, 0.0, 0.0)
	for i in max_budget:
		var w := dir.evaluate_passive_whisper(target_id, 1, "Line %d" % i, "src/%d" % i)
		_assert(not w.is_empty(), "whisper %d within budget succeeds" % i)

	_assert(dir.get_remaining_budget(target_id) == 0, "remaining budget reaches 0")
	var over := dir.evaluate_passive_whisper(target_id, 1, "Over budget", "src/over")
	_assert(over.is_empty(), "whisper past max_passive budget is suppressed")

	dir.reset_session()
	_assert(dir.get_remaining_budget(target_id) == max_budget, "reset_session restores budget")
	state.free()


func _test_build_stream_entry_format() -> void:
	var whisper := {
		"ability_id": &"scrutiny",
		"ability_name": "Scrutiny",
		"speaker_id": &"voice_scrutiny",
		"difficulty": 10,
		"tier_label": "Medium",
		"margin": 2,
		"text": "The chalk dust is fresh.",
		"source_event_id": "classroom/board",
	}
	var entry := PassiveVoiceChoreographer.build_stream_entry(whisper)
	_assert(
		int(entry["entry_type"]) == NarrativeStream.EntryType.CONSCIOUSNESS_VOICE,
		"passive whisper builds CONSCIOUSNESS_VOICE entry"
	)
	_assert(
		String(entry["speaker_display_name"]).contains("PASSIVE"),
		"passive heading includes PASSIVE tag"
	)
	_assert(String(entry["content"]) == "The chalk dust is fresh.", "content preserved verbatim")


func _test_portrait_mood_director_states_and_flash() -> void:
	var director := PortraitMoodDirector.new()
	var transitions: Array[int] = []
	director.mood_changed.connect(func(mood: int, _vid: StringName) -> void:
		transitions.append(mood)
	)

	_assert(director.get_mood() == PortraitMoodDirector.Mood.NEUTRAL, "starts NEUTRAL")

	director.apply_line_context(&"q", false, false, Palette.ACCENT)
	_assert(director.get_mood() == PortraitMoodDirector.Mood.SPEAKING, "NPC line -> SPEAKING")

	director.apply_line_context(&"voice_scrutiny", true, false, Palette.EMBLEM_RING)
	_assert(director.get_mood() == PortraitMoodDirector.Mood.INNER_VOICE, "voice line -> INNER_VOICE")
	_assert(director.get_voice_id() == &"scrutiny", "extracts voice_id == scrutiny")

	director.apply_line_context(&"protagonist", false, true, Palette.RED_INK)
	_assert(director.get_mood() == PortraitMoodDirector.Mood.SUBJECTIVE, "subjective line -> SUBJECTIVE")

	director.apply_check_result({"ability": &"insight", "dice": [6, 6], "success": true})
	_assert(director.get_mood() == PortraitMoodDirector.Mood.CRIT_SUCCESS, "[6,6] -> CRIT_SUCCESS")
	_assert(director.is_flash_active(), "check result activates mood flash")

	director.step_visual(1.2)
	_assert(not director.is_flash_active(), "flash decays after FLASH_DURATION")
	_assert(
		director.get_mood() == PortraitMoodDirector.Mood.INNER_VOICE,
		"post-flash settles back to INNER_VOICE for active voice_id"
	)

	director.apply_check_result({"ability": &"echo", "dice": [1, 1], "success": false})
	_assert(director.get_mood() == PortraitMoodDirector.Mood.CRIT_FAILURE, "[1,1] -> CRIT_FAILURE")

	director.clear_mood()
	_assert(director.get_mood() == PortraitMoodDirector.Mood.NEUTRAL, "clear_mood resets to NEUTRAL")
	_assert(transitions.size() >= 5, "mood_changed emitted across transitions")
	director.free()
