extends Node
## Recording what the game is doing, with this engine's limits stated where a developer meets
## them.
##
## **What Godot 4.7.2 can and cannot do here** (checked against the engine's class reference at
## `4.7.2-stable`, not assumed):
##
## * `MovieWriter` is a **command-line mode**. The engine writes a movie from the first frame to
##   exit when it is started with `--write-movie <path>`; `Engine.get_write_movie_path()` is the
##   only API it exposes (`""` when the engine was not started that way). There is no
##   `start_recording()`/`stop_recording()` and no public way to attach a writer to a running
##   session. It is also non-real-time: it forces a fixed `delta` so frames are paced evenly,
##   which changes the very timing a flicker or a physics glitch is evidence of.
## * `AudioEffectCapture` records a **bus mix**, and only when the engine started with
##   `--audio-driver Dummy` (its class documentation says so); there is no public capture of the
##   audio the player hears. Audio for an in-session clip is therefore not available, and the
##   probe below says so instead of producing a silent file that implies otherwise.
## * `Viewport.get_texture().get_image()` is a **synchronous GPU→CPU read-back** of a finished
##   frame. It is the honest primitive used here, at a bounded rate, with its measured cost
##   reported per take so nobody has to guess what recording did to the frame time.
##
## **So a take is:** a real, frame-stepped, silent clip of what the game drew, as an **animated
## GIF**, plus its report. A take writes:
##
##     user://dev/recordings/take-<stamp>/
##         clip.gif      the clip (GIF89a, 216-colour palette, looping, no audio)
##         frames/       the stills, one PNG per recorded frame
##         take.json     schema `where-is-school/debug-recording` v1: start/end, length, the fps
##                       asked for, the fps actually achieved, read-back/encode/GIF costs, the
##                       world at both ends, and any failure
##
## **Memory.** A frame is quantised to one palette index per pixel *when it is captured* (four
## bytes per pixel become one), so a 30-second take at 640x360 costs ~7 MB instead of ~28 MB,
## and the GIF is assembled from those indices with no second full-size copy of any frame.
##
## **Recording must survive the panel.** This node lives on `DebugMode`, not on the panel:
## closing the panel, switching page or opening the story editor does not stop a take. Only the
## record key, the caps, a failure or a window close end it, and the report is written before
## the recorder reports itself idle.
##
## **Why it is capped.** `MAX_SECONDS` and `MAX_FRAMES` bound a take so a forgotten key press
## cannot fill a disk; the panel shows the countdown and the recorder stops itself at the cap,
## writing the clip it has. The GIF encoder refuses a take that would exceed its own pixel
## budget, and that refusal is reported with the number, not a silent truncation.

signal started(path: String)
signal stopped(report: Dictionary)
signal state_changed
## One frame was captured; the overlay updates its counter from this, not from polling.
signal frame_captured(index: int)

const Workspace := preload("res://scripts/story_editor/author_workspace.gd")
const GifWriter := preload("res://scripts/debug/gif_writer.gd")
const Snapshot := preload("res://scripts/debug/debug_world_snapshot.gd")

const DEFAULT_FPS := 20
const MAX_SECONDS := 30.0
const MAX_FRAMES := 720
const MIN_FPS := 5
const MAX_FPS := 30
## A clip is downscaled to this width: full-resolution GIF frames are enormous, and a bug report
## does not need them. Height follows the aspect ratio, rounded to even.
const MAX_WIDTH := 640
const STATE_IDLE := &"idle"
const STATE_RECORDING := &"recording"
const STATE_WRITING := &"writing"
const STATE_FAILED := &"failed"

var state: StringName = STATE_IDLE
## The folder this take is writing into, absolute, while recording or after a take.
var output_dir := ""
var output_file := ""
var frame_count := 0
var seconds: float = 0.0
var fps: int = DEFAULT_FPS
## Measured cost of the last read-back and quantise, in milliseconds, for the panel.
var readback_ms: float = 0.0
var encode_ms: float = 0.0
var last_error: String = ""
## The world at the moment recording started and when it stopped, for the take's report.
var start_world: Dictionary = {}
var last_report: Dictionary = {}

var _viewport: Viewport = null
var _timer: Timer = null
var _started_usec := 0
var _encoder: GifWriter.Encoder = null
var _index_frames: Array[PackedByteArray] = []
var _size := Vector2i.ZERO
var _budget_ms: float = 0.0
var _slow_frames := 0
var _world: Node = null


func _init() -> void:
	name = "DebugRecorder"
	process_mode = Node.PROCESS_MODE_ALWAYS
	_timer = Timer.new()
	_timer.name = "Tick"
	_timer.one_shot = false
	_timer.wait_time = 1.0 / float(DEFAULT_FPS)
	_timer.process_mode = Node.PROCESS_MODE_ALWAYS
	_timer.timeout.connect(_on_tick)
	add_child(_timer)


## The frame rate a developer may choose before a take. Above 30 fps the synchronous read-back
## alone is a visible stutter, and a recorder that makes the bug worse is not evidence.
func set_fps(value: int) -> void:
	fps = clampi(value, MIN_FPS, MAX_FPS)
	if _timer != null:
		_timer.wait_time = 1.0 / float(fps)


func is_recording() -> bool:
	return state == STATE_RECORDING


func is_busy() -> bool:
	return state == STATE_RECORDING or state == STATE_WRITING


## Seconds left before the cap, for the panel. `0` when not recording.
func seconds_left() -> float:
	if not is_recording():
		return 0.0
	return maxf(MAX_SECONDS - float(Time.get_ticks_usec() - _started_usec) / 1000000.0, 0.0)


## Starts a take. `viewport` is read on every tick; `world` is snapshotted at the start and at
## the end, because a recording is about what the game did, not about re-reading the world
## twenty times a second.
func start(viewport: Viewport, world: Node = null) -> Dictionary:
	if is_busy():
		return {"ok": false, "note": "已经在录了。"}
	if viewport == null:
		return _fail("no_viewport", "没有可录的窗口。")
	var texture := viewport.get_texture()
	if texture == null:
		return _fail("no_texture", "窗口还没有画面可以录。")
	var size := texture.get_size()
	if size.x <= 0 or size.y <= 0:
		return _fail("no_texture", "窗口的画面尺寸是空的。")
	# A texture that exists is not yet a picture. Under the headless display server the
	# viewport still hands back a ViewportTexture, and every read of it comes back empty - so a
	# take that started on this test would run to its cap, throw every frame away in `_capture`
	# and leave a directory with no clip in it. The only honest check is to read one frame now,
	# before a directory is made and before the record key can be said to have worked.
	var probe: Image = texture.get_image()
	if probe == null or probe.is_empty():
		return _fail("no_texture", "窗口的画面还读不出来（这个显示驱动没有画面）。")
	var clip_size := Vector2i(mini(size.x, MAX_WIDTH),
		int(round(float(size.y) * float(mini(size.x, MAX_WIDTH)) / float(size.x))))
	clip_size.y = maxi(clip_size.y - (clip_size.y % 2), 2)
	var directory := _prepare_directory()
	if not bool(directory.get("ok", false)):
		return _fail("no_directory", "录制目录建不出来（错误 %d）。" % int(directory.get("error", FAILED)))
	output_dir = String(directory["path"])
	output_file = ""
	var frames_dir := output_dir.path_join("frames")
	var made := DirAccess.make_dir_recursive_absolute(frames_dir)
	if made != OK and not DirAccess.dir_exists_absolute(frames_dir):
		return _fail("no_directory", "录制的帧目录建不出来（错误 %d）。" % made)
	_viewport = viewport
	_world = world
	_size = clip_size
	_index_frames.clear()
	_encoder = GifWriter.Encoder.new(clip_size.x, clip_size.y, fps)
	frame_count = 0
	seconds = 0.0
	readback_ms = 0.0
	encode_ms = 0.0
	_budget_ms = 0.0
	_slow_frames = 0
	last_error = ""
	last_report = {}
	start_world = Snapshot.capture(world)
	_started_usec = Time.get_ticks_usec()
	state = STATE_RECORDING
	_timer.start(1.0 / float(fps))
	started.emit(output_dir)
	state_changed.emit()
	return {"ok": true, "path": output_dir, "note": ""}


## Ends the take and writes the clip. A take of zero frames is not an error to shout about - a
## key pressed twice quickly - so it stops cleanly and says so.
func stop(world: Node = null) -> Dictionary:
	if state != STATE_RECORDING:
		return {"ok": false, "note": "没有在录。"}
	_timer.stop()
	seconds = float(Time.get_ticks_usec() - _started_usec) / 1000000.0
	state = STATE_WRITING
	state_changed.emit()
	var report := {
		"schema": "where-is-school/debug-recording",
		"version": 1,
		"started_iso": Workspace.iso_time(int(Time.get_unix_time_from_system()) - int(seconds)),
		"seconds": seconds,
		"requested_fps": fps,
		"achieved_fps": float(frame_count) / maxf(seconds, 0.001),
		"frames": frame_count,
		"width": _size.x,
		"height": _size.y,
		"readback_ms": readback_ms,
		"quantise_ms": encode_ms,
		"slow_frames": _slow_frames,
		"format": "gif",
		"audio": false,
		"gif_encode_seconds": 0.0,
		"gif_bytes": 0,
		"output": "",
		"start_world": start_world,
		"end_world": Snapshot.capture(world if world != null else _world),
		"note": "",
	}
	var written := _write_take(report)
	report["note"] = String(written.get("note", ""))
	report["ok"] = bool(written.get("ok", false))
	last_report = report
	if bool(written.get("ok", false)):
		state = STATE_IDLE
	else:
		state = STATE_FAILED
		last_error = String(report["note"])
	_index_frames.clear()
	_encoder = null
	state_changed.emit()
	stopped.emit(report)
	return {"ok": bool(written.get("ok", false)), "path": output_file,
		"note": String(report["note"]), "folder": output_dir, "report": report}


## Loads frames into a take that was not captured from a viewport: the seam a test uses to
## exercise the writing path (`_write_take`) on a machine with no rendered screen, and the seam a
## future offline re-encode would use. Only a take that is not recording accepts them, and the
## frame size and count are checked against the same caps `_on_tick` obeys, so a caller cannot
## build a take the live path could not.
##
## Returns `""` when the frames were loaded, or the reason they were not.
func load_frames(frames: Array[Image], clip_size: Vector2i, clips_per_second: int) -> String:
	if is_busy():
		return "正在录制，不能换帧。"
	if frames.is_empty():
		return "没有帧。"
	if clip_size.x <= 0 or clip_size.y <= 0:
		return "帧尺寸无效。"
	if frames.size() > MAX_FRAMES:
		return "帧数超过上限 %d。" % MAX_FRAMES
	var indices: Array[PackedByteArray] = []
	for image: Image in frames:
		if image == null or image.is_empty():
			return "有一帧是空的。"
		var sized := image
		if image.get_width() != clip_size.x or image.get_height() != clip_size.y:
			sized = image.duplicate()
			sized.resize(clip_size.x, clip_size.y, Image.INTERPOLATE_BILINEAR)
		indices.append(GifWriter.quantise(sized))
	_size = clip_size
	set_fps(clips_per_second)
	_encoder = GifWriter.Encoder.new(clip_size.x, clip_size.y, fps)
	for frame: PackedByteArray in indices:
		var refused := _encoder.add_indices(frame)
		if not refused.is_empty():
			_encoder = null
			return refused
	# The take's own directory is made here because a take without one has nowhere to write; a
	# loaded take is still a take, reported the same way.
	if output_dir.is_empty():
		var directory := _prepare_directory()
		if not bool(directory.get("ok", false)):
			return "录制目录建不出来（错误 %d）。" % int(directory.get("error", FAILED))
		output_dir = String(directory["path"])
	var frames_dir := output_dir.path_join("frames")
	var made := DirAccess.make_dir_recursive_absolute(frames_dir)
	if made != OK and not DirAccess.dir_exists_absolute(frames_dir):
		return "录制的帧目录建不出来（错误 %d）。" % made
	_index_frames = indices
	frame_count = indices.size()
	seconds = float(indices.size()) / float(fps)
	state = STATE_IDLE
	return ""


## Writes a take that `load_frames()` filled. Separate from `stop()` on purpose: `stop()` ends a
## live capture, and a loaded take never had one - but both end in the same `_write_take()` and
## the same report, which is what makes the test's clip indistinguishable from a recorded one.
func write_loaded_take(world: Node = null) -> Dictionary:
	if _encoder == null or frame_count == 0:
		return {"ok": false, "note": "没有装好的帧。"}
	var report := {
		"schema": "where-is-school/debug-recording", "version": 1,
		"started_iso": Workspace.iso_time(int(Time.get_unix_time_from_system()) - int(seconds)),
		"seconds": seconds, "requested_fps": fps,
		"achieved_fps": float(frame_count) / maxf(seconds, 0.001),
		"frames": frame_count, "width": _size.x, "height": _size.y,
		"readback_ms": 0.0, "quantise_ms": 0.0, "slow_frames": 0,
		"format": "gif", "audio": false, "gif_encode_seconds": 0.0, "gif_bytes": 0,
		"output": "", "start_world": start_world, "end_world": Snapshot.capture(world),
		"note": "", "loaded": true,
	}
	var written := _write_take(report)
	report["ok"] = bool(written.get("ok", false))
	report["note"] = String(written.get("note", ""))
	last_report = report
	if bool(written.get("ok", false)):
		state = STATE_IDLE
		output_file = String(written.get("path", output_file))
	else:
		state = STATE_FAILED
		last_error = report["note"]
	_index_frames.clear()
	_encoder = null
	stopped.emit(report)
	return {"ok": report["ok"], "path": output_file, "note": report["note"],
		"folder": output_dir, "report": report}


## The media this build can actually produce, for the panel and for a report. Written from the
## engine's documented behaviour, and worded so a developer knows what they are getting before
## they press the key.
func probe() -> Dictionary:
	return {
		"format": "gif",
		"fps_default": DEFAULT_FPS,
		"fps_min": MIN_FPS,
		"fps_max": MAX_FPS,
		"max_seconds": MAX_SECONDS,
		"max_frames": MAX_FRAMES,
		"max_width": MAX_WIDTH,
		"audio": false,
		"audio_reason": "运行时取不到音频输出；AudioEffectCapture 只在 --audio-driver Dummy 下工作。",
		"movie_writer": {
			"available": false,
			"engine_started_in_movie_mode": not Engine.get_write_movie_path().is_empty(),
			"path": Engine.get_write_movie_path(),
			"reason": "MovieWriter 只能由 --write-movie 在启动时开启，且固定每帧 delta（非实时）。",
		},
		"readback": "Viewport.get_texture().get_image() 同步读回；每帧有成本，见录制报告。",
	}


func report_line() -> String:
	match state:
		STATE_RECORDING:
			return "● 录制中 %s · %d 帧 · 还剩 %ds" % [
				_duration_text(), frame_count, int(ceil(seconds_left())),
			]
		STATE_WRITING:
			return "正在写入录制…"
		STATE_FAILED:
			return "录制失败：%s" % last_error
	if output_file.is_empty():
		return ""
	return "上一条：%s（%d 帧）" % [output_file.get_file(), int(last_report.get("frames", 0))]


func _duration_text() -> String:
	var length := float(Time.get_ticks_usec() - _started_usec) / 1000000.0
	return "%02d:%02d" % [int(length) / 60, int(length) % 60]


func _on_tick() -> void:
	# The state guard makes a timer that fired while `stop()` was already running harmless, and
	# a take that hit a cap stops exactly once.
	if state != STATE_RECORDING or not is_instance_valid(_viewport):
		return
	if frame_count >= MAX_FRAMES or seconds_left() <= 0.0 or (_encoder != null and _encoder.is_full()):
		stop(_world)
		return
	var read_started := Time.get_ticks_usec()
	var texture := _viewport.get_texture()
	var image: Image = texture.get_image() if texture != null else null
	if image == null or image.is_empty():
		readback_ms = float(Time.get_ticks_usec() - read_started) / 1000.0
		return
	# One downscale per frame, to the clip size decided at start, then straight to indices.
	if image.get_width() != _size.x or image.get_height() != _size.y:
		image.resize(_size.x, _size.y, Image.INTERPOLATE_BILINEAR)
	image.convert(Image.FORMAT_RGBA8)
	var readback_done := Time.get_ticks_usec()
	var indices := GifWriter.quantise(image)
	# The packed RGBA image is dropped here: only the one-byte-per-pixel copy is kept, and the
	# still is written from the same quantised data when the take ends.
	encode_ms = float(Time.get_ticks_usec() - readback_done) / 1000.0
	readback_ms = float(readback_done - read_started) / 1000.0
	var refused := _encoder.add_indices(indices)
	if not refused.is_empty():
		stop(_world)
		return
	_index_frames.append(indices)
	frame_count += 1
	var budget := 1000.0 / float(fps)
	_budget_ms = readback_ms + encode_ms
	if _budget_ms > budget:
		_slow_frames += 1
	frame_captured.emit(frame_count)


## Writes the stills, the clip and the report, in that order, and says exactly how far it got
## when a later step fails. The clip is refused rather than replaced if `clip.gif` already
## exists: two takes into one folder would otherwise make the report describe one file and the
## folder hold another.
func _write_take(report: Dictionary) -> Dictionary:
	if frame_count == 0:
		var empty_note := "没有录到帧，这次没有文件。"
		_write_report(report, empty_note)
		return {"ok": false, "note": empty_note}
	var gif_path := output_dir.path_join("clip.gif")
	if FileAccess.file_exists(gif_path):
		var taken := "这个目录已经有 clip.gif，这次没有覆盖它。"
		_write_report(report, taken)
		return {"ok": false, "note": taken}
	var stills := _write_stills(report)
	var gif := _encoder.finish()
	report["gif_encode_seconds"] = float(gif.get("seconds", 0.0))
	if not bool(gif.get("ok", false)):
		var gif_note := String(gif.get("note", "GIF 编码失败。"))
		var note: String = gif_note if stills.is_empty() else gif_note + "（静帧已写出）"
		_write_report(report, note)
		return {"ok": false, "note": note}
	var bytes: PackedByteArray = gif["bytes"]
	report["gif_bytes"] = bytes.size()
	var error := Workspace.write_atomic(gif_path, bytes)
	if error != OK:
		var failed := "录制写不进磁盘（错误 %d）。" % error
		_write_report(report, failed)
		return {"ok": false, "note": failed}
	output_file = gif_path
	_write_report(report, stills)
	return {"ok": true, "note": stills}


## The PNG stills. They are built from the quantised indices rather than from kept RGBA frames:
## the same palette the GIF uses, so what a reader sees in a still is what they see in the clip.
func _write_stills(report: Dictionary) -> String:
	var failed := 0
	for index in _index_frames.size():
		var image := GifWriter.indices_to_image(_index_frames[index], _size.x, _size.y)
		if image == null:
			failed += 1
			continue
		var path := output_dir.path_join("frames").path_join("frame-%05d.png" % (index + 1))
		if image.save_png(path) != OK:
			failed += 1
	report["stills"] = _index_frames.size() - failed
	if failed == 0:
		return ""
	return "%d 张静帧没有写成；GIF 仍然完整。" % failed


func _write_report(report: Dictionary, note: String) -> void:
	report["note"] = note
	# The report is what a bug report quotes, so it has to name the file it describes. Set here,
	# last, because `output_file` is only assigned once the clip has actually landed - the field
	# stays empty on the failure paths that never wrote one, which is the honest answer.
	report["output"] = output_file
	var text := JSON.stringify(report, "\t", false, true) + "\n"
	var error := Workspace.write_text(output_dir.path_join("take.json"), text)
	if error != OK and note.is_empty():
		last_error = "录制的说明文件没写成（错误 %d）。" % error


func _prepare_directory() -> Dictionary:
	var base := Workspace.ensure("recordings")
	if not bool(base.get("ok", false)):
		return base
	var stem := "%s%s" % [Workspace.RECORDING_PREFIX, Workspace.timestamp()]
	var candidate := String(base["path"]).path_join(stem)
	var index := 1
	while DirAccess.dir_exists_absolute(candidate):
		index += 1
		candidate = String(base["path"]).path_join("%s-%02d" % [stem, index])
	var error := DirAccess.make_dir_recursive_absolute(candidate)
	if error != OK and not DirAccess.dir_exists_absolute(candidate):
		return {"ok": false, "path": "", "error": error}
	return {"ok": true, "path": candidate, "error": OK}


func _fail(reason: String, note: String) -> Dictionary:
	state = STATE_FAILED
	last_error = note
	return {"ok": false, "reason": reason, "note": note}


func _notification(what: int) -> void:
	# A take must be finished, not abandoned, when the window closes or the app is paused: the
	# file is the point and the frames are already in memory. Closing is not something this node
	# can veto, so this is the last moment it can write them.
	if what in [NOTIFICATION_WM_CLOSE_REQUEST, NOTIFICATION_APPLICATION_PAUSED] and is_recording():
		stop(_world)
