class_name GameplayRecorder
extends RefCounted
## Gameplay recording for the Developer Debug Mode.
##
## Godot 4.7.2 has no built-in runtime video encoder (MovieWriter is editor-only),
## and copying the full viewport to CPU every frame to encode would stall the game.
## Instead this recorder captures a throttled frame sequence (PNG) plus a
## `manifest.json` (timestamps, scene, FPS, per-frame notes). The frames can be
## assembled into MP4 with FFmpeg or any sequence tool; the manifest is the
## shareable evidence record. No external dependency is required.
##
## Output goes to `user://debug/recordings/<session>/`, never to the player's save.

const DIR := "user://debug/recordings/"
const MANIFEST := "manifest.json"
## Default capture cadence: 10 frames per second keeps file size and main-thread
## cost low while still showing flicker, animation jitter and UI misplacement.
const DEFAULT_FPS_CAP := 10
var evidence_bus: Object = null

var _recording := false
var _session_dir := ""
var _frame_index := 0
var _last_capture_time := 0.0
var _capture_interval := 0.0
var _start_time := 0.0
var _notes := ""
var _manifest_frames := []

func _init() -> void:
	DirAccess.make_dir(DIR)

func set_evidence_bus(bus: Object) -> void:
	evidence_bus = bus

## Whether a recording is in progress.
func is_recording() -> bool:
	return _recording

## The session directory, or "" when idle.
func session_dir() -> String:
	return _session_dir

## Seconds between captured frames (1.0 / desired_fps).
func capture_interval() -> float:
	return _capture_interval

## Start recording. `notes` is a free-form developer description attached to the
## manifest. `fps_cap` throttles captures to bound main-thread and disk cost.
func start(notes: String = "", fps_cap: float = DEFAULT_FPS_CAP) -> String:
	if _recording:
		push_warning("GameplayRecorder: already recording")
		return ""
	var now := Time.get_datetime_dict_from_system()
	var stamp := "%04d%02d%02d_%02d%02d%02d" % [
		now.year, now.month, now.day, now.hour, now.minute, now.second
	]
	_session_dir = DIR + "recording_" + stamp + "/"
	DirAccess.make_dir(_session_dir)
	_recording = true
	_frame_index = 0
	_last_capture_time = 0.0
	_start_time = Time.get_ticks_msec()
	_notes = notes
	_capture_interval = 1.0 / maxf(fps_cap, 1.0)
	_manifest_frames = []
	print("GameplayRecorder: started %s" % _session_dir)
	return _session_dir

## Stop recording, write the manifest, and report evidence.
func stop() -> Dictionary:
	if not _recording:
		return {}
	var report := {
		"session": _session_dir,
		"frames": _frame_index,
		"duration_ms": Time.get_ticks_msec() - _start_time,
		"path": _session_dir + MANIFEST,
	}
	var error := _write_manifest()
	if error != OK:
		report["error"] = "failed to write manifest (%d)" % error
		_push_warning(report["error"])
	_recording = false
	_report_evidence("recording", report["path"], report)
	print("GameplayRecorder: stopped, %d frames" % report["frames"])
	return report

## Call once per frame from `DebugMode._process`. Captures a frame when the cadence
## is due while recording is active.
func _process(delta: float) -> void:
	if not _recording:
		return
	if Time.get_ticks_msec() - _last_capture_time < _capture_interval * 1000.0:
		return
	var viewport := get_viewport()
	var texture := viewport.get_texture()
	if texture == null:
		return
	var image := texture.get_image()
	if image == null:
		return
	var path := _session_dir + "frame_%06d.png" % _frame_index
	if image.save_png(path) != OK:
		push_warning("GameplayRecorder: failed to write %s" % path)
		return
	var world := get_tree().current_scene
	var room := ""
	if world != null:
		var host := world.get_node_or_null("LocationHost")
		if host != null and host.has_method("get_current"):
			var current := host.call("get_current")
			if current != null:
				room = String(current.get("location_id", ""))
	_manifest_frames.append({
		"index": _frame_index,
		"file": "frame_%06d.png" % _frame_index,
		"time_ms": Time.get_ticks_msec() - _start_time,
		"fps": Engine.get_frames_per_second(),
		"room": room,
	})
	_frame_index += 1
	_last_capture_time = Time.get_ticks_msec()

## Add a free-form note to the in-progress recording (e.g. "flicker begins here").
func add_note(note: String) -> void:
	if not _recording:
		return
	if not _notes.is_empty():
		_notes += "\n"
	_notes += "[%d ms] %s" % [Time.get_ticks_msec() - _start_time, note]

func _write_manifest() -> Error:
	var manifest := {
		"format": "where-is-school/debug-recording",
		"version": 1,
		"started_ms": _start_time,
		"stopped_ms": Time.get_ticks_msec(),
		"duration_ms": Time.get_ticks_msec() - _start_time,
		"notes": _notes,
		"frames": _manifest_frames,
	}
	var file := FileAccess.open(_session_dir + MANIFEST, FileAccess.WRITE)
	if file == null:
		return ERR_CANT_OPEN
	file.store_string(JSON.stringify(manifest, "", true, true))
	file.close()
	return OK

func _report_evidence(kind: String, path: String, report: Dictionary) -> void:
	if evidence_bus == null or not evidence_bus.has_method("add"):
		return
	evidence_bus.call("add", kind, path, {
		"session": _session_dir,
		"frames": report.get("frames", 0),
		"duration_ms": report.get("duration_ms", 0),
		"notes": _notes,
	})
