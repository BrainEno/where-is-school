extends Node
## The stills fallback, driven by a launch argument instead of a key (#395).
##
## Why this exists as well as the panel's F3: the panel's own capture loop can only run where a
## person is pressing keys, and the evidence that "the fallback writes real consecutive frames"
## has to be reproducible in a windowed CI run. `--debug-stills <dir>` starts the capture at boot,
## writes one real frame per drawn frame, and stops after `--debug-stills-frames <n>`.
##
## This file is what makes the honest comparison in the report possible: the same animated scene is
## recorded once by the engine's MovieWriter and once by this loop, and the two outputs are measured
## with the same decoder (`tools/debug_mode_capture.py`).
##
## It takes frames exactly the way the panel does - inside `frame_post_draw`, from the viewport's
## texture - so what is proven about this loop is proven about the panel's.

const Recorder := preload("res://scripts/dev/debug/recorder.gd")
const Screenshot := preload("res://scripts/dev/debug/screenshot.gd")

const ARGUMENT := "--debug-stills"
const FRAMES_ARGUMENT := "--debug-stills-frames"

var _recorder: Recorder
var _directory := ""
var _limit := 120
var _written := 0
var _done := false


func _ready() -> void:
	var args := OS.get_cmdline_user_args()
	var index := args.find(ARGUMENT)
	if index < 0 or index + 1 >= args.size():
		queue_free()
		return
	_directory = args[index + 1]
	var limit_index := args.find(FRAMES_ARGUMENT)
	if limit_index >= 0 and limit_index + 1 < args.size():
		_limit = maxi(1, int(args[limit_index + 1]))
	_recorder = Recorder.new()
	var started := _recorder.begin_frame_sequence("stills runner")
	if started.is_empty():
		print("DebugStills: could not start: ", _recorder.last_error)
		get_tree().quit(2)
		return
	print("DebugStills: capturing %d frames into %s" % [_limit, started])
	_capture()


func _capture() -> void:
	while _written < _limit and not _done:
		await RenderingServer.frame_post_draw
		if DisplayServer.get_name() == "headless":
			print("DebugStills: headless run has no drawn frames; stopping at %d" % _written)
			break
		var image := Screenshot.frame_image(get_viewport())
		if image == null:
			continue
		if not _recorder.add_frame(image):
			print("DebugStills: ", _recorder.last_error)
			break
		_written += 1
	var result: Dictionary = _recorder.end_frame_sequence()
	print("DebugStills: wrote %d frames to %s (video=false)" % [int(result["frames"]), String(result["directory"])])
	_done = true
	get_tree().quit(0 if int(result["frames"]) == _limit else 1)
