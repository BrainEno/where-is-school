extends SceneTree
## Headless tests for DialogueAudioChoreographer: procedural WAV synthesis for
## all 14 cue kinds, speaker-aware pitch determinism, check-outcome routing,
## mute/gain clamping, and clean zero-leak teardown.

var _failures: Array[String] = []


func _assert(cond: bool, msg: String) -> void:
	if not cond:
		_failures.append(msg)
		push_error("FAIL: " + msg)


func _initialize() -> void:
	call_deferred("_run")


func _run() -> void:
	_test_all_streams_synthesized()
	_test_check_outcome_and_speaker_routing()
	_test_mute_and_gain_clamping()
	await _test_live_ui_audio_wiring_and_inner_monologue()
	if _failures.is_empty():
		print("PASS: dialogue_audio_choreographer_test")
		quit(0)
	else:
		print("dialogue_audio_choreographer_test: FAIL (%d)" % _failures.size())
		quit(1)


func _test_all_streams_synthesized() -> void:
	var audio := DialogueAudioChoreographer.new()
	for kind: StringName in DialogueAudioChoreographer.ALL_KINDS:
		var wav := audio.stream_for(kind)
		_assert(wav != null, "stream synthesized for %s" % String(kind))
		if wav == null:
			continue
		_assert(wav.format == AudioStreamWAV.FORMAT_16_BITS, "%s uses 16-bit PCM" % String(kind))
		_assert(wav.mix_rate == DialogueAudioChoreographer.SAMPLE_RATE, "%s uses 22050 Hz" % String(kind))
		_assert(not wav.stereo, "%s is mono" % String(kind))
		_assert(wav.data.size() >= 64, "%s has non-empty PCM payload" % String(kind))
	audio.free()


func _test_check_outcome_and_speaker_routing() -> void:
	var audio := DialogueAudioChoreographer.new()
	# Keep out of tree so headless audio mixer does not stall while still testing routing/counts.
	_assert(
		audio.play_check_outcome({"dice": [6, 6], "success": true}),
		"crit pass plays"
	)
	_assert(
		audio.get_play_count(DialogueAudioChoreographer.KIND_CHECK_CRIT_PASS) == 1,
		"[6,6] routes to KIND_CHECK_CRIT_PASS"
	)

	_assert(
		audio.play_check_outcome({"dice": [1, 1], "success": false}),
		"crit fail plays"
	)
	_assert(
		audio.get_play_count(DialogueAudioChoreographer.KIND_CHECK_CRIT_FAIL) == 1,
		"[1,1] routes to KIND_CHECK_CRIT_FAIL"
	)

	_assert(
		audio.play_check_outcome({"dice": [4, 5], "success": true}),
		"normal pass plays"
	)
	_assert(
		audio.get_play_count(DialogueAudioChoreographer.KIND_CHECK_PASS) == 1,
		"[4,5] pass routes to KIND_CHECK_PASS"
	)

	_assert(
		audio.play_check_outcome({"dice": [2, 3], "success": false}),
		"normal fail plays"
	)
	_assert(
		audio.get_play_count(DialogueAudioChoreographer.KIND_CHECK_FAIL) == 1,
		"[2,3] fail routes to KIND_CHECK_FAIL"
	)

	_assert(audio.play_choice_select(), "choice select plays")
	_assert(audio.play_choice_locked(), "choice locked plays")
	_assert(audio.play_dice_rattle(), "dice rattle plays")
	_assert(audio.play_dice_lock(0), "dice lock 0 plays")
	_assert(audio.play_dice_lock(1), "dice lock 1 plays")
	_assert(audio.play_passive_chime(), "passive chime plays")
	_assert(audio.play_bark_whisper(), "bark whisper plays")
	_assert(audio.get_total_plays() >= 11, "total plays tracks all triggered cues")

	# Speaker pitch determinism
	var p1 := DialogueAudioChoreographer.pitch_for_speaker(&"voice_scrutiny")
	var p2 := DialogueAudioChoreographer.pitch_for_speaker(&"voice_scrutiny")
	_assert(is_equal_approx(p1, p2), "pitch_for_speaker is deterministic")
	_assert(p1 >= 0.85 and p1 <= 1.25, "pitch_for_speaker stays in musical range")

	# Typewriter tick rate limit: first plays, immediate second is suppressed
	audio.reset_counts()
	_assert(
		audio.play_typewriter_tick(NarrativeStream.EntryType.CONSCIOUSNESS_VOICE, &"voice_echo"),
		"first typewriter tick plays"
	)
	_assert(
		not audio.play_typewriter_tick(NarrativeStream.EntryType.CONSCIOUSNESS_VOICE, &"voice_echo"),
		"immediate second typewriter tick is rate-limited"
	)
	audio.free()


func _test_mute_and_gain_clamping() -> void:
	var audio := DialogueAudioChoreographer.new()
	audio.set_silent(true)
	_assert(audio.is_silent(), "is_silent reports true")
	_assert(not audio.play_choice_select(), "muted choreographer refuses playback")
	audio.set_silent(false)
	_assert(audio.play_choice_select(), "unmuted choreographer resumes playback")

	audio.set_gain_db(12.0)
	_assert(is_equal_approx(audio.get_gain_db(), 0.0), "gain_db clamps at 0 dB ceiling")
	audio.set_gain_db(-120.0)
	_assert(is_equal_approx(audio.get_gain_db(), -80.0), "gain_db clamps at -80 dB floor")
	audio.free()


func _test_live_ui_audio_wiring_and_inner_monologue() -> void:
	# 1. CheckOverlay wires CheckDiceAnimator roll_started -> dice_rattle and die_locked -> dice_lock
	var overlay: Control = preload("res://scenes/ui/check_overlay.tscn").instantiate()
	var audio := DialogueAudioChoreographer.new()
	root.add_child(overlay)
	await process_frame
	overlay.set_audio_choreographer(audio)
	var animator: CheckDiceAnimator = overlay._dice_animator
	_assert(animator != null, "CheckOverlay initializes CheckDiceAnimator")
	if animator != null:
		animator.roll_started.emit()
		animator.die_locked.emit(0, 4)
		animator.die_locked.emit(1, 5)
	_assert(
		audio.get_play_count(DialogueAudioChoreographer.KIND_DICE_RATTLE) == 1,
		"CheckOverlay plays KIND_DICE_RATTLE on dice animator roll_started"
	)
	_assert(
		audio.get_play_count(DialogueAudioChoreographer.KIND_DICE_LOCK) == 2,
		"CheckOverlay plays KIND_DICE_LOCK on dice animator die_locked"
	)
	root.remove_child(overlay)
	overlay.free()
	audio.free()

	# 2. DialoguePanel choice hover/select/locked wiring, INNER_MONOLOGUE mood routing, and close() stop_all_voices
	var panel: Control = preload("res://scenes/ui/dialogue_panel.tscn").instantiate()
	root.add_child(panel)
	await process_frame

	var p_audio: DialogueAudioChoreographer = panel.get_audio_choreographer()
	var p_mood: PortraitMoodDirector = panel.get_portrait_mood_director()
	_assert(p_audio != null, "DialoguePanel creates DialogueAudioChoreographer")
	_assert(p_mood != null, "DialoguePanel creates PortraitMoodDirector")

	if p_audio != null:
		# DialoguePanel defaults to silent under headless DisplayServer; unmute for routing verification
		p_audio.set_silent(false)
		p_audio.reset_counts()
		panel._on_choice_hovered()
		_assert(
			p_audio.get_play_count(DialogueAudioChoreographer.KIND_CHOICE_HOVER) == 1,
			"DialoguePanel._on_choice_hovered plays KIND_CHOICE_HOVER"
		)
		panel._play_choice_select_audio()
		_assert(
			p_audio.get_play_count(DialogueAudioChoreographer.KIND_CHOICE_SELECT) == 1,
			"DialoguePanel._play_choice_select_audio plays KIND_CHOICE_SELECT"
		)
		var locked_click := InputEventMouseButton.new()
		locked_click.button_index = MOUSE_BUTTON_LEFT
		locked_click.pressed = true
		panel._on_locked_choice_gui_input(locked_click)
		_assert(
			p_audio.get_play_count(DialogueAudioChoreographer.KIND_CHOICE_LOCKED) == 1,
			"DialoguePanel._on_locked_choice_gui_input plays KIND_CHOICE_LOCKED"
		)

	# Verify INNER_MONOLOGUE routes to Mood.SUBJECTIVE without misclassifying as CONSCIOUSNESS_VOICE
	panel.show_line({
		"speaker_id": &"protagonist",
		"speaker_name": "You",
		"text": "I forgot my umbrella again.",
		"entry_type": NarrativeStream.EntryType.INNER_MONOLOGUE,
	})
	_assert(
		panel._reveal_entry_type == NarrativeStream.EntryType.INNER_MONOLOGUE,
		"INNER_MONOLOGUE preserves EntryType.INNER_MONOLOGUE"
	)
	if p_mood != null:
		_assert(
			p_mood.get_mood() == PortraitMoodDirector.Mood.SUBJECTIVE,
			"INNER_MONOLOGUE routes portrait mood to Mood.SUBJECTIVE"
		)

	# Verify CONSCIOUSNESS_VOICE still routes to Mood.VOICE_INTRUSION
	panel.show_line({
		"speaker_id": &"voice_scrutiny",
		"speaker_name": "Scrutiny",
		"text": "Notice the chalk dust.",
		"entry_type": NarrativeStream.EntryType.CONSCIOUSNESS_VOICE,
	})
	if p_mood != null:
		_assert(
			p_mood.get_mood() == PortraitMoodDirector.Mood.INNER_VOICE,
			"CONSCIOUSNESS_VOICE routes portrait mood to Mood.INNER_VOICE"
		)

	# Verify plain NPC DIALOGUE routes to Mood.SPEAKING and NARRATION to Mood.NEUTRAL
	panel.show_line({
		"speaker_id": &"q",
		"speaker_name": "Q",
		"text": "Morning.",
		"entry_type": NarrativeStream.EntryType.DIALOGUE,
	})
	if p_mood != null:
		_assert(
			p_mood.get_mood() == PortraitMoodDirector.Mood.SPEAKING,
			"NPC DIALOGUE routes portrait mood to Mood.SPEAKING"
		)

	panel.show_line({
		"speaker_id": &"",
		"speaker_name": "",
		"text": "Rain taps against the window.",
		"entry_type": NarrativeStream.EntryType.NARRATION,
	})
	if p_mood != null:
		_assert(
			p_mood.get_mood() == PortraitMoodDirector.Mood.NEUTRAL,
			"NARRATION routes portrait mood to Mood.NEUTRAL"
		)

	panel.close()
	root.remove_child(panel)
	panel.free()

