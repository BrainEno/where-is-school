class_name DialogueAudioChoreographer
extends Node
## Procedural Disco-style dialogue, skill-check, passive-voice, and world-bark
## audio choreographer built with zero external sample files.
##
## Follows the exact architectural guarantees of `CueAudio`:
## - Every sound is deterministically synthesized into a mono 16-bit 22050 Hz
##   AudioStreamWAV at startup (no external files, no import sidecars).
## - Quiet by construction (subtle editorial feedback beneath room tone).
## - Rate-limited cadence ticks so typewriter playback never floods voices.
## - Clean `NOTIFICATION_PREDELETE` teardown via `AudioRelease.stop_all` and
##   `AudioRelease.wait_for_mix()` so headless tests exit with zero leaks.

const SAMPLE_RATE := 22050
const VOICES_PER_KIND := 2

const KIND_TYPEWRITER_NPC := &"typewriter_npc"
const KIND_TYPEWRITER_VOICE := &"typewriter_voice"
const KIND_TYPEWRITER_NARRATION := &"typewriter_narration"
const KIND_CHOICE_HOVER := &"choice_hover"
const KIND_CHOICE_SELECT := &"choice_select"
const KIND_CHOICE_LOCKED := &"choice_locked"
const KIND_DICE_RATTLE := &"dice_rattle"
const KIND_DICE_LOCK := &"dice_lock"
const KIND_CHECK_PASS := &"check_pass"
const KIND_CHECK_FAIL := &"check_fail"
const KIND_CHECK_CRIT_PASS := &"check_crit_pass"
const KIND_CHECK_CRIT_FAIL := &"check_crit_fail"
const KIND_PASSIVE_CHIME := &"passive_chime"
const KIND_BARK_WHISPER := &"bark_whisper"

const ALL_KINDS: Array[StringName] = [
	KIND_TYPEWRITER_NPC,
	KIND_TYPEWRITER_VOICE,
	KIND_TYPEWRITER_NARRATION,
	KIND_CHOICE_HOVER,
	KIND_CHOICE_SELECT,
	KIND_CHOICE_LOCKED,
	KIND_DICE_RATTLE,
	KIND_DICE_LOCK,
	KIND_CHECK_PASS,
	KIND_CHECK_FAIL,
	KIND_CHECK_CRIT_PASS,
	KIND_CHECK_CRIT_FAIL,
	KIND_PASSIVE_CHIME,
	KIND_BARK_WHISPER,
]

const VOLUME_DB: Dictionary = {
	KIND_TYPEWRITER_NPC: -28.0,
	KIND_TYPEWRITER_VOICE: -26.0,
	KIND_TYPEWRITER_NARRATION: -30.0,
	KIND_CHOICE_HOVER: -29.0,
	KIND_CHOICE_SELECT: -21.0,
	KIND_CHOICE_LOCKED: -22.0,
	KIND_DICE_RATTLE: -22.0,
	KIND_DICE_LOCK: -19.0,
	KIND_CHECK_PASS: -18.0,
	KIND_CHECK_FAIL: -18.0,
	KIND_CHECK_CRIT_PASS: -16.0,
	KIND_CHECK_CRIT_FAIL: -16.0,
	KIND_PASSIVE_CHIME: -22.0,
	KIND_BARK_WHISPER: -26.0,
}

const MIN_TICK_INTERVAL_MSEC := 45
const MIN_HOVER_INTERVAL_MSEC := 90

var _streams: Dictionary = {}
var _players: Dictionary = {}
var _counts: Dictionary = {}
var _built: bool = false
var _silent: bool = false
var _gain_db: float = 0.0
var _last_tick_msec: int = -1000000
var _last_hover_msec: int = -1000000


func _ready() -> void:
	_build()


func _notification(what: int) -> void:
	if what != NOTIFICATION_PREDELETE:
		return
	var voices: Array = []
	for kind: StringName in _players.keys():
		voices.append_array(_players[kind] as Array)
	if AudioRelease.stop_all(voices) > 0:
		AudioRelease.wait_for_mix()


func _build() -> void:
	if _built:
		return
	_built = true
	_streams[KIND_TYPEWRITER_NPC] = _synth_tone(640.0, 0.028, 0.008, 0.25, 0.14)
	_streams[KIND_TYPEWRITER_VOICE] = _synth_tone(480.0, 0.036, 0.012, 0.45, 0.16)
	_streams[KIND_TYPEWRITER_NARRATION] = _synth_tone(520.0, 0.024, 0.007, 0.15, 0.11)
	_streams[KIND_CHOICE_HOVER] = _synth_tone(1060.0, 0.040, 0.010, 0.20, 0.08)
	_streams[KIND_CHOICE_SELECT] = _synth_chord([440.0, 660.0], 0.11, 0.035, 0.18)
	_streams[KIND_CHOICE_LOCKED] = _synth_noise_thud(150.0, 0.16, 0.05, 0.20)
	_streams[KIND_DICE_RATTLE] = _synth_noise_thud(380.0, 0.08, 0.022, 0.16)
	_streams[KIND_DICE_LOCK] = _synth_tone(780.0, 0.075, 0.018, 0.35, 0.20)
	_streams[KIND_CHECK_PASS] = _synth_chord([392.0, 493.88, 587.33], 0.32, 0.11, 0.20)
	_streams[KIND_CHECK_FAIL] = _synth_chord([293.66, 311.13, 220.0], 0.36, 0.13, 0.20)
	_streams[KIND_CHECK_CRIT_PASS] = _synth_chord([392.0, 493.88, 587.33, 783.99], 0.48, 0.16, 0.24)
	_streams[KIND_CHECK_CRIT_FAIL] = _synth_chord([196.0, 207.65, 146.83], 0.50, 0.18, 0.24)
	_streams[KIND_PASSIVE_CHIME] = _synth_chord([523.25, 783.99], 0.28, 0.10, 0.15)
	_streams[KIND_BARK_WHISPER] = _synth_tone(700.0, 0.065, 0.020, 0.28, 0.12)

	var target_bus: StringName = &"SFX" if AudioServer.get_bus_index(&"SFX") != -1 else &"Master"
	for kind: StringName in ALL_KINDS:
		_counts[kind] = 0
		var voices: Array[AudioStreamPlayer] = []
		for i in VOICES_PER_KIND:
			var player := AudioStreamPlayer.new()
			player.name = "%s_%d" % [String(kind), i]
			player.stream = _streams[kind]
			player.volume_db = float(VOLUME_DB.get(kind, -24.0)) + _gain_db
			player.bus = target_bus
			add_child(player)
			voices.append(player)
		_players[kind] = voices


func play(kind: StringName, pitch_scale: float = 1.0) -> bool:
	_build()
	if _silent or not _streams.has(kind):
		return false
	var now := Time.get_ticks_msec()
	if kind in [KIND_TYPEWRITER_NPC, KIND_TYPEWRITER_VOICE, KIND_TYPEWRITER_NARRATION]:
		if now - _last_tick_msec < MIN_TICK_INTERVAL_MSEC:
			return false
		_last_tick_msec = now
	elif kind == KIND_CHOICE_HOVER:
		if now - _last_hover_msec < MIN_HOVER_INTERVAL_MSEC:
			return false
		_last_hover_msec = now

	_counts[kind] = int(_counts.get(kind, 0)) + 1
	var voices: Array = _players.get(kind, [])
	var clamped_pitch := clampf(pitch_scale, 0.72, 1.38)
	for voice: AudioStreamPlayer in voices:
		if not voice.playing:
			voice.pitch_scale = clamped_pitch
			if is_inside_tree():
				voice.play()
			return true
	if not voices.is_empty():
		var first: AudioStreamPlayer = voices[0]
		first.pitch_scale = clamped_pitch
		if is_inside_tree():
			first.play()
	return true


## Plays a speaker-aware typewriter cadence tick with subtle deterministic pitch
## color per speaker id so voices feel distinct without becoming noisy.
func play_typewriter_tick(entry_type: int, speaker_id: StringName = &"") -> bool:
	var kind := KIND_TYPEWRITER_NPC
	if entry_type in [
		NarrativeStream.EntryType.CONSCIOUSNESS_VOICE,
		NarrativeStream.EntryType.INNER_MONOLOGUE,
	]:
		kind = KIND_TYPEWRITER_VOICE
	elif entry_type in [
		NarrativeStream.EntryType.NARRATION,
		NarrativeStream.EntryType.OBSERVATION,
	]:
		kind = KIND_TYPEWRITER_NARRATION
	var pitch := pitch_for_speaker(speaker_id)
	return play(kind, pitch)


## Plays the appropriate check-resolution chord (normal pass/fail or critical).
func play_check_outcome(result: Dictionary) -> bool:
	var crit := CheckDifficultyTier.detect_crit_from_result(result)
	if crit == CheckDifficultyTier.CritKind.CRITICAL_SUCCESS:
		return play(KIND_CHECK_CRIT_PASS)
	if crit == CheckDifficultyTier.CritKind.CRITICAL_FAILURE:
		return play(KIND_CHECK_CRIT_FAIL)
	if bool(result.get("success", false)):
		return play(KIND_CHECK_PASS)
	return play(KIND_CHECK_FAIL)


func play_choice_hover() -> bool:
	return play(KIND_CHOICE_HOVER)


func play_choice_select() -> bool:
	return play(KIND_CHOICE_SELECT)


func play_choice_locked() -> bool:
	return play(KIND_CHOICE_LOCKED)


func play_dice_rattle() -> bool:
	return play(KIND_DICE_RATTLE)


func play_dice_lock(die_index: int = 0) -> bool:
	return play(KIND_DICE_LOCK, 1.0 + float(die_index) * 0.12)


func play_passive_chime() -> bool:
	return play(KIND_PASSIVE_CHIME)


func play_bark_whisper() -> bool:
	return play(KIND_BARK_WHISPER)


static func pitch_for_speaker(speaker_id: StringName) -> float:
	var raw := String(speaker_id).strip_edges()
	if raw.is_empty():
		return 1.0
	var h := absi(raw.hash()) % 17
	return 0.88 + float(h) * 0.015


func set_silent(value: bool) -> void:
	_silent = value
	if not value:
		return
	stop_all_voices()


func stop_all_voices() -> void:
	for kind: StringName in _players.keys():
		for voice: AudioStreamPlayer in (_players[kind] as Array):
			voice.stop()


func is_silent() -> bool:
	return _silent


func set_gain_db(value: float) -> void:
	_gain_db = clampf(value, -80.0, 0.0)
	for kind: StringName in _players.keys():
		for voice: AudioStreamPlayer in (_players[kind] as Array):
			voice.volume_db = float(VOLUME_DB.get(kind, -24.0)) + _gain_db


func get_gain_db() -> float:
	return _gain_db


func stream_for(kind: StringName) -> AudioStreamWAV:
	_build()
	return _streams.get(kind, null) as AudioStreamWAV


func get_play_count(kind: StringName) -> int:
	return int(_counts.get(kind, 0))


func get_total_plays() -> int:
	var total := 0
	for kind: StringName in ALL_KINDS:
		total += get_play_count(kind)
	return total


func reset_counts() -> void:
	for kind: StringName in ALL_KINDS:
		_counts[kind] = 0
	_last_tick_msec = -1000000
	_last_hover_msec = -1000000


func _synth_tone(
	frequency: float,
	duration: float,
	decay: float,
	partial: float,
	peak: float
) -> AudioStreamWAV:
	var total := maxi(1, int(duration * float(SAMPLE_RATE)))
	var samples := PackedFloat32Array()
	samples.resize(total)
	var norm := 1.0 / (1.0 + partial)
	for i in total:
		var t := float(i) / float(SAMPLE_RATE)
		var env := exp(-t / decay)
		if t < 0.002:
			env *= t / 0.002
		var val := sin(TAU * frequency * t) + partial * sin(TAU * frequency * 2.0 * t + 0.5)
		samples[i] = val * norm * env * peak
	return _encode_wav(samples)


func _synth_chord(
	frequencies: Array[float], duration: float, decay: float, peak: float
) -> AudioStreamWAV:
	var total := maxi(1, int(duration * float(SAMPLE_RATE)))
	var samples := PackedFloat32Array()
	samples.resize(total)
	var count := maxi(1, frequencies.size())
	var norm := 1.0 / float(count)
	for i in total:
		var t := float(i) / float(SAMPLE_RATE)
		var env := exp(-t / decay)
		if t < 0.005:
			env *= t / 0.005
		var sum := 0.0
		for f: float in frequencies:
			sum += sin(TAU * f * t)
		samples[i] = sum * norm * env * peak
	return _encode_wav(samples)


func _synth_noise_thud(
	frequency: float, duration: float, decay: float, peak: float
) -> AudioStreamWAV:
	var total := maxi(1, int(duration * float(SAMPLE_RATE)))
	var samples := PackedFloat32Array()
	samples.resize(total)
	var lcg := 13371
	for i in total:
		var t := float(i) / float(SAMPLE_RATE)
		var env := exp(-t / decay)
		if t < 0.003:
			env *= t / 0.003
		lcg = (lcg * 1103515245 + 12345) & 0x7FFFFFFF
		var noise := float(lcg % 20001) / 10000.0 - 1.0
		var body := sin(TAU * frequency * t)
		samples[i] = (0.65 * body + 0.35 * noise) * env * peak
	return _encode_wav(samples)


func _encode_wav(samples: PackedFloat32Array) -> AudioStreamWAV:
	var data := PackedByteArray()
	data.resize(samples.size() * 2)
	for i in samples.size():
		data.encode_s16(i * 2, int(roundf(clampf(samples[i], -1.0, 1.0) * 32767.0)))
	var wav := AudioStreamWAV.new()
	wav.format = AudioStreamWAV.FORMAT_16_BITS
	wav.mix_rate = SAMPLE_RATE
	wav.stereo = false
	wav.data = data
	return wav


static func sync_with_settings(
	choreographer: DialogueAudioChoreographer,
	settings: Object,
	preview_only: bool,
	key: StringName
) -> void:
	if choreographer == null or not is_instance_valid(choreographer):
		return
	if not (key in [&"all", &"volume_sfx", &"volume_master"]):
		return
	var master_pct := int(settings.call("get_volume", &"master"))
	var sfx_pct := int(settings.call("get_volume", &"sfx"))
	var muted := (
		preview_only
		or DisplayServer.get_name() == "headless"
		or master_pct <= 0
		or sfx_pct <= 0
	)
	choreographer.set_silent(muted)
	if not muted and AudioServer.get_bus_index(&"SFX") == -1:
		choreographer.set_gain_db(linear_to_db(float(sfx_pct) / 100.0))

