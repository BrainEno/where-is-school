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
