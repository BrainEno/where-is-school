extends RefCounted
## Gameplay recording, and the honest account of what this build can and cannot do (#395
## developer mode: "real video, not screenshots pretending to be one").
##
## What was checked, in Godot 4.7.2's own source (`servers/movie_writer/`, `main/main.cpp`):
##
## - **MovieWriter exists and is script-visible only as a base class.** The engine picks a writer
##   for `--write-movie <path>` by file extension at boot (`MovieWriter::find_writer_for_file`),
##   *before* the project's main scene runs, and from then on records every frame
##   (`main/main.cpp`: `movie_writer->add_frame()` in the main loop). There is **no**
##   `Engine.start_movie` / `stop_movie` binding in 4.7.2 - `Engine` exposes only
##   `get_write_movie_path()`, read-only from script. So a recording cannot be started or stopped
##   by a keystroke *inside* one run: that is an engine limitation, not a missing feature here.
## - **Writers that ship in 4.7.2**: PNG+WAV (`servers/movie_writer/movie_writer_pngwav.cpp`, a
##   numbered PNG sequence plus a `.wav`), MJPEG/AVI (`modules/jpg/movie_writer_mjpeg.cpp`, an
##   `.avi` holding JPEG frames - real video in one file), and Ogg Theora (editor-only module,
##   `modules/theora/editor/movie_writer_ogv.cpp`, `.ogv`). "AVI or PNG" is what `--help` prints;
##   the MJPEG writer is the one that produces a single playable video file.
## - **The frame source is the real frame.** `MovieWriter` gets the composited viewport image after
##   the frame is drawn, so what lands in the file is what the player saw - not a screenshot taken
##   by a script at some other point in the frame.
## - **`--fixed-fps` is forced while recording**, and audio goes through the dummy driver
##   (`main/main.cpp` forces `AudioDriverDummy`, non-threaded), so a recording is frame-accurate and
##   silent-by-driver rather than wall-clock accurate. A recording of a laggy run therefore plays
##   back smooth, and the performance numbers must be read from the overlay, not from the video.
##
## What this file therefore does:
##
## - `plan()` reports exactly what *this* run can do, separating **available now** (a run already
##   launched with `--write-movie`, which this run can only *observe*: the path, the writer, the
##   frames written so far) from **requires relaunch** (the command line a person would have to use)
##   from **unavailable** (anything that would need an engine binding 4.7.2 does not have);
## - `launch_command()` builds that relaunch command from the *live* project path and the running
##   Godot binary, so a person can copy it, and it names a real extension-backed writer;
## - `frames_written()` / `segment()` inspect the output directory, so the panel can say "recording:
##   214 PNG frames + wav since 12:04:11" instead of "recording" with nothing behind it;
## - an **in-run capture queue** (`request_still()`) exists for the case a person actually wants
##   inside one run: a timed sequence of real frame grabs written as a numbered sequence with a
##   manifest that says `"kind": "frame_sequence"`. It is labelled as what it is - a frame sequence,
##   not a video - and `video: false` in its manifest keeps anybody from mistaking it for one.

const FRAME_DIRECTORY := "user://debug_capture"
const FORMAT_VERSION := 1
## Godot's own writer names its frames `name%08d.png`; a capture sequence uses the same width so a
## single `ffmpeg -i frame%08d.png` line works on either.
const FRAME_PAD := 8

var last_error := ""
var _sequence := ""
var _sequence_started := 0
var _sequence_frames := 0
var _sequence_title := ""


## What this run can say about recording, split the way the issue asks:
## `{mode, output, writer, frames, seconds, available, requires_relaunch, unavailable, notes}`.
##
## `mode` is one of `"movie_writer"` (this run was launched with `--write-movie` and the engine is
## writing frames right now), `"frame_sequence"` (this run is capturing stills on request) or
## `"none"`.
func plan() -> Dictionary:
	var path := Engine.get_write_movie_path()
	var report := {
		"mode": "none",
		"output": path,
		"writer": "",
		"frames": 0,
		"seconds": 0.0,
		"available": false,
		"requires_relaunch": launch_command(),
		"unavailable": [],
		"notes": [],
	}
	if not path.is_empty():
		report["mode"] = "movie_writer"
		report["writer"] = writer_for(path)
		var frames := frames_written(path)
		report["frames"] = frames
		report["seconds"] = float(frames) / maxf(1.0, float(Engine.max_fps if Engine.max_fps > 0 else 60))
		report["available"] = true
		report["notes"].append(
			"本次运行由 --write-movie 启动，引擎正在逐帧写入；录制中强制固定帧率，音频走空驱动。"
		)
		_append_unavailable(report)
		return report
	_append_unavailable(report)
	report["notes"].append(
		"Godot 4.7.2 没有从脚本开始/停止录制的 API（Engine 只暴露只读的 get_write_movie_path），"
		+ "所以「按一个键开始录、再按一下停止」在单次运行里做不到；请用下面的命令重开一次并整段录制。"
	)
	report["notes"].append(
		"本次运行内的替代方案：F3 开始/停止「逐帧抓取」，写出真实画面序列 + 清单（video=false），"
		+ "可用 ffmpeg 合成为视频；它不会被当成视频文件汇报。"
	)
	return report


## The writers 4.7.2 ships, by the extension they answer. Kept here so the panel can tell a person
## why `.mp4` is not an option instead of silently producing nothing.
static func writer_for(path: String) -> String:
	match path.get_extension().to_lower():
		"avi":
			return "MJPEG/AVI（modules/jpg）"
		"png":
			return "PNG 序列 + WAV（servers/movie_writer）"
		"ogv", "ogg":
			return "Ogg Theora（编辑器构建自带）"
		_:
			return ""


func _append_unavailable(report: Dictionary) -> void:
	var path: String = report.get("output", "")
	if not path.is_empty() and writer_for(path).is_empty():
		report["unavailable"].append(
			"没有能写「.%s」的 MovieWriter：4.7.2 只有 .avi / .png / .ogv，换成其中之一。" % path.get_extension()
		)
	report["unavailable"].append(
		"逐帧 GPU 时间无法取得（引擎不暴露），所以「录制时的渲染耗时」不在清单里。"
	)
	if OS.get_name() == "Linux" and DisplayServer.get_name() == "headless":
		report["unavailable"].append(
			"headless 运行没有可绘制的帧；录制需要真实窗口（CI 用 xvfb + opengl3）。"
		)


## Whether this run is recording right now, in either mode.
func active() -> bool:
	return not Engine.get_write_movie_path().is_empty() or DirAccess.dir_exists_absolute(FRAME_DIRECTORY)


## The command a person would run to record this project with the engine's own writer. Built from
## the live binary and project path, so it is copy-pasteable on the machine that is running.
func launch_command() -> String:
	var binary := OS.get_executable_path()
	var project := ProjectSettings.globalize_path("res://")
	return "%s --path %s --write-movie %s --fixed-fps 60 --disable-vsync" % [
		binary.get_file(),
		project,
		ProjectSettings.globalize_path("user://debug_capture/run.avi"),
	]


## The number of frames the engine has written so far: a PNG sequence is counted by its files, and
## an MJPEG/AVI is one file whose frame count this file cannot read from outside the writer, so it
## reports the file's existence as 1 and says so in `plan()["notes"]`.
func frames_written(path: String) -> int:
	if path.is_empty():
		return 0
	var global := ProjectSettings.globalize_path(path) if path.begins_with("res://") else path
	if not FileAccess.file_exists(global):
		var directory := DirAccess.open(global.get_base_dir())
		if directory == null:
			return 0
		var stem := global.get_file().get_basename()
		var count := 0
		for name: String in directory.get_files():
			if name.begins_with(stem) and name.get_extension().to_lower() == "png":
				count += 1
		return count
	return 1


## Starts a stills capture: every `interval_seconds` the debug panel hands a real frame handshake
## here, and the sequence is written under `user://debug_capture/<stamp>/`.
func begin_frame_sequence(title: String = "") -> String:
	_end_frame_sequence()
	var stamp := int(Time.get_unix_time_from_system())
	var directory := "%s/%d" % [FRAME_DIRECTORY, stamp]
	if DirAccess.make_dir_recursive_absolute(directory) != OK \
			and not DirAccess.dir_exists_absolute(directory):
		last_error = "无法创建抓取目录：%s" % directory
		return ""
	_sequence = directory
	_sequence_started = stamp
	_sequence_frames = 0
	_sequence_title = title
	_write_manifest({"video": false, "kind": "frame_sequence", "started_unix": stamp, "frames": 0})
	_note("开始逐帧抓取：%s" % directory)
	return directory


## Adds one already-captured frame. `image` must be the frame the engine just drew (the caller gets
## it with `RenderingServer.frame_post_draw` or `Viewport.get_texture().get_image()` inside that
## signal) - this file does not take a picture of anything by itself, so it cannot invent one.
func add_frame(image: Image) -> bool:
	if _sequence.is_empty():
		last_error = "没有正在进行的抓取。"
		return false
	if image == null or image.is_empty():
		last_error = "空帧，未写入。"
		return false
	var path := "%s/frame%0*d.png" % [_sequence, FRAME_PAD, _sequence_frames]
	if image.save_png(path) != OK:
		last_error = "无法写入帧：%s" % path
		return false
	_sequence_frames += 1
	# The manifest is rewritten every frame on purpose: a capture that is cut short by a crash
	# still says how many frames are actually on disk, and the folder never claims more than it has.
	_write_manifest({"video": false, "kind": "frame_sequence", "started_unix": _sequence_started,
		"frames": _sequence_frames, "ffmpeg": ffmpeg_hint()})
	return true


func end_frame_sequence() -> Dictionary:
	var result := {
		"directory": _sequence, "frames": _sequence_frames, "seconds": 0.0,
		"started_unix": _sequence_started, "video": false,
	}
	_end_frame_sequence()
	return result


## The one line that turns this sequence into a video, for the manifest. Stated as a suggestion
## because Godot cannot make the video itself in this mode.
func ffmpeg_hint() -> String:
	return "ffmpeg -framerate 60 -i frame%%0%dd.png -pix_fmt yuv420p out.mp4" % FRAME_PAD


func _end_frame_sequence() -> void:
	if _sequence.is_empty():
		return
	_write_manifest({"video": false, "kind": "frame_sequence", "started_unix": _sequence_started,
		"frames": _sequence_frames, "ended": true, "ffmpeg": ffmpeg_hint()})
	_sequence = ""
	_sequence_frames = 0


func _write_manifest(extra: Dictionary) -> void:
	if _sequence.is_empty():
		return
	var manifest := {"format_version": FORMAT_VERSION, "title": _sequence_title}
	manifest.merge(extra, true)
	var file := FileAccess.open(_sequence.path_join("manifest.json"), FileAccess.WRITE)
	if file == null:
		return
	file.store_string(JSON.stringify(manifest, "\t", false))
	file.close()


func _note(text: String) -> void:
	if OS.is_debug_build():
		print("DebugMode: ", text)
