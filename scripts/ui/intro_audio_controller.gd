extends RefCounted
## Audio playback and `IntroSFX` low-pass filter management for `IntroScene`.
## Preload-only helper (no `class_name`), extracted to keep `intro_scene.gd` under
## the repository's 600-line script ceiling.

const INTRO_BUS := &"IntroSFX"
const FALLBACK_AUDIO_DIR := "res://assets/audio/intro/"
const AUDIO_NODE_MAP := {
	&"thud_and_slam": "ThudAndSlam",
	&"marbles_rolling": "MarblesRolling",
	&"chair_and_sweep": "ChairAndSweep",
	&"tinnitus_fade_in": "Tinnitus",
	&"door_slam_and_heels": "DoorSlamAndHeels",
	&"wake_up_knock_loop": "WakeUpKnock",
}

var _owner: Node = null
var _lowpass_muffle_hz: float = 500.0
var _lowpass_open_hz: float = 20500.0
var _lowpass_tween_seconds: float = 0.9

var _audio_players: Dictionary = {}
var _audio_target_db: Dictionary = {}
var _lowpass_bus_index: int = -1
var _lowpass_effect_index: int = -1
var _lowpass_effect: AudioEffectLowPassFilter = null
var _lowpass_tween: Tween = null
var _tinnitus_tween: Tween = null
var _audio_stopped: bool = false


func _init(owner: Node) -> void:
	_owner = owner


func configure(muffle_hz: float, open_hz: float, tween_seconds: float) -> void:
	_lowpass_muffle_hz = muffle_hz
	_lowpass_open_hz = open_hz
	_lowpass_tween_seconds = tween_seconds


func setup() -> void:
	bind_players()
	setup_lowpass()
	silence_music()


func bind_players() -> void:
	_audio_players.clear()
	_audio_target_db.clear()
	if _owner == null:
		return
	var container := _owner.get_node_or_null(^"Audio")
	var target_bus := _resolve_intro_bus()
	for event_name: StringName in AUDIO_NODE_MAP:
		var node_name := String(AUDIO_NODE_MAP[event_name])
		var player: AudioStreamPlayer = null
		if container != null:
			player = container.get_node_or_null(NodePath(node_name)) as AudioStreamPlayer
		if player == null:
			player = AudioStreamPlayer.new()
			player.name = node_name
			if container != null:
				container.add_child(player)
			else:
				_owner.add_child(player)
		if player.bus == &"Master" or AudioServer.get_bus_index(player.bus) == -1:
			player.bus = target_bus
		if player.stream == null:
			var auto_stream := _find_convention_stream(event_name)
			if auto_stream != null:
				player.stream = auto_stream
		_audio_players[event_name] = player
		_audio_target_db[event_name] = player.volume_db


func setup_lowpass() -> void:
	_lowpass_bus_index = AudioServer.get_bus_index(INTRO_BUS)
	if _lowpass_bus_index == -1:
		var fallback := AudioServer.get_bus_index(&"SFX")
		_lowpass_bus_index = fallback if fallback != -1 else 0
	var count := AudioServer.get_bus_effect_count(_lowpass_bus_index)
	for idx in count:
		var fx := AudioServer.get_bus_effect(_lowpass_bus_index, idx)
		if fx is AudioEffectLowPassFilter:
			_lowpass_effect_index = idx
			_lowpass_effect = fx as AudioEffectLowPassFilter
			break
	if _lowpass_effect == null:
		_lowpass_effect = AudioEffectLowPassFilter.new()
		_lowpass_effect.cutoff_hz = _lowpass_open_hz
		_lowpass_effect.resonance = 0.5
		AudioServer.add_bus_effect(_lowpass_bus_index, _lowpass_effect)
		_lowpass_effect_index = AudioServer.get_bus_effect_count(_lowpass_bus_index) - 1
	_lowpass_effect.cutoff_hz = _lowpass_open_hz
	AudioServer.set_bus_effect_enabled(_lowpass_bus_index, _lowpass_effect_index, false)


func trigger(event_name: StringName) -> void:
	if event_name == &"muffle_audio_lowpass":
		apply_lowpass_muffle()
		return
	var player := _audio_players.get(event_name) as AudioStreamPlayer
	if player == null or player.stream == null:
		return
	if event_name == &"tinnitus_fade_in":
		_kill_tween(_tinnitus_tween)
		var target_db := float(_audio_target_db.get(event_name, -10.0))
		player.volume_db = -42.0
		player.play()
		if _owner != null and _owner.is_inside_tree():
			_tinnitus_tween = _owner.create_tween()
			_tinnitus_tween.tween_property(player, "volume_db", target_db, 2.2)
	else:
		player.volume_db = float(_audio_target_db.get(event_name, 0.0))
		player.play()


func apply_lowpass_muffle() -> void:
	if _lowpass_bus_index == -1 or _lowpass_effect_index == -1 or _lowpass_effect == null:
		setup_lowpass()
	if _lowpass_effect == null:
		return
	AudioServer.set_bus_effect_enabled(_lowpass_bus_index, _lowpass_effect_index, true)
	_kill_tween(_lowpass_tween)
	var target_hz := clampf(_lowpass_muffle_hz, 400.0, 600.0)
	if _owner != null and _owner.is_inside_tree():
		_lowpass_tween = _owner.create_tween()
		_lowpass_tween.set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_OUT)
		_lowpass_tween.tween_property(
			_lowpass_effect, "cutoff_hz", target_hz, maxf(0.05, _lowpass_tween_seconds)
		)
	else:
		_lowpass_effect.cutoff_hz = target_hz


func restore_lowpass_immediate() -> void:
	_kill_tween(_lowpass_tween)
	if _lowpass_effect != null:
		_lowpass_effect.cutoff_hz = _lowpass_open_hz
	if _lowpass_bus_index != -1 and _lowpass_effect_index != -1:
		if _lowpass_bus_index < AudioServer.get_bus_count() \
				and _lowpass_effect_index < AudioServer.get_bus_effect_count(_lowpass_bus_index):
			AudioServer.set_bus_effect_enabled(_lowpass_bus_index, _lowpass_effect_index, false)


func silence_music() -> void:
	if _owner == null:
		return
	var music := _owner.get_node_or_null(^"/root/Music")
	if music != null and music.has_method("stop"):
		music.call("stop", false)


func stop_all() -> void:
	if _audio_stopped:
		return
	_audio_stopped = true
	var players: Array = _audio_players.values()
	if AudioRelease.stop_all(players) > 0:
		AudioRelease.wait_for_mix()


func kill_tweens() -> void:
	_kill_tween(_lowpass_tween)
	_kill_tween(_tinnitus_tween)


func get_player(event_name: StringName) -> AudioStreamPlayer:
	return _audio_players.get(event_name) as AudioStreamPlayer


func get_lowpass_cutoff_hz() -> float:
	if _lowpass_effect != null:
		return _lowpass_effect.cutoff_hz
	return _lowpass_open_hz


func is_lowpass_enabled() -> bool:
	if _lowpass_bus_index != -1 and _lowpass_effect_index != -1:
		return AudioServer.is_bus_effect_enabled(_lowpass_bus_index, _lowpass_effect_index)
	return false


func _resolve_intro_bus() -> StringName:
	if AudioServer.get_bus_index(INTRO_BUS) != -1:
		return INTRO_BUS
	if AudioServer.get_bus_index(&"SFX") != -1:
		return &"SFX"
	return &"Master"


func _find_convention_stream(event_name: StringName) -> AudioStream:
	var stem := String(event_name)
	for ext: String in ["ogg", "wav"]:
		var path := "%s%s.%s" % [FALLBACK_AUDIO_DIR, stem, ext]
		if ResourceLoader.exists(path):
			return load(path) as AudioStream
	return null


static func _kill_tween(tween: Tween) -> void:
	if tween != null and tween.is_valid():
		tween.kill()
