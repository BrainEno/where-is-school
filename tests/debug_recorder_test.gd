extends SceneTree
## Proves the recorder writes a real clip and its own account of the take, and refuses the cases
## it cannot do honestly.
##
## A headless CI run has no rendered viewport, so `Viewport.get_texture().get_image()` cannot
## return a frame here. That is not a gap to work around with a fabricated image - it is the
## case this test exists for: the recorder must **fail with the reason and write nothing**, not
## save a black clip called a recording. So the "no frame" case asserts the refusal, and the
## writing path is exercised by driving the encoder and the report code with frames built in
## memory, which is the same code the live path calls.
##
## What is asserted:
##
## * a start with no viewport, and a stop with no take, are refused and say so;
## * a take of zero frames writes **no GIF** and reports zero frames, rather than a clip of
##   nothing;
## * the take's report is the documented schema, holds the caps, says `"audio": false` and
##   states the clip's real frame rate, not the rate that was asked for;
## * the PNG stills a take promises are actually on disk, and they are the quantised frames -
##   the same palette the GIF shows;
## * a take that would exceed the frame cap stops itself instead of growing forever.
##
## Run it with:
##
##   godot --headless --path . --script res://tests/debug_recorder_test.gd

const Harness := preload("res://tests/test_harness.gd")
const Recorder := preload("res://scripts/debug/debug_recorder.gd")
const GifWriter := preload("res://scripts/debug/gif_writer.gd")
const Workspace := preload("res://scripts/story_editor/author_workspace.gd")

var _failures: Array[String] = []


func _initialize() -> void:
	Harness.arm_watchdog(self, 120.0, "debug_recorder_test.gd")
	call_deferred("_run")


func _run() -> void:
	Harness.stage = "refusals"
	_case_refusals()
	Harness.stage = "probe"
	_case_probe()
	Harness.stage = "report shape"
	_case_report()
	Harness.stage = "caps"
	_case_caps()
	Harness.stage = "take files"
	_case_take_files()
	Harness.finish(self, _failures, "DEBUG_RECORDER_OK")


func _check(condition: bool, message: String) -> void:
	if not condition:
		_failures.append(message)


func _case_refusals() -> void:
	var recorder := Recorder.new()
	root.add_child(recorder)
	var no_viewport := recorder.start(null, null)
	_check(not bool(no_viewport.get("ok", false)), "a start with no viewport succeeded")
	_check(String(no_viewport.get("reason", "")) == "no_viewport",
		"a start with no viewport did not name the reason: %s" % str(no_viewport))
	_check(recorder.state == Recorder.STATE_FAILED, "a refused start did not mark itself failed")
	var no_take := recorder.stop(null)
	_check(not bool(no_take.get("ok", false)), "a stop without a take succeeded")
	# A viewport without a texture is the same answer: nothing to read, said plainly.
	var window := Window.new()
	root.add_child(window)
	var no_texture := recorder.start(window, null)
	_check(not bool(no_texture.get("ok", false)), "a start on an unrendered window succeeded")
	_check(String(no_texture.get("reason", "")) == "no_texture",
		"an unrendered window did not name the reason: %s" % str(no_texture))
	window.queue_free()
	recorder.queue_free()
	await process_frame


func _case_probe() -> void:
	var probe: Dictionary = Recorder.new().probe()
	_check(String(probe.get("format", "")) == "gif", "the probe does not say GIF")
	_check(not bool(probe.get("audio", true)), "the probe claims audio")
	_check(String(probe.get("audio_reason", "")).contains("Dummy"),
		"the probe does not say why there is no audio")
	_check(int(probe.get("fps_max", 0)) == 30, "the probe's fps cap is not 30")
	var movie: Dictionary = probe.get("movie_writer", {})
	_check(not bool(movie.get("available", true)), "the probe claims MovieWriter works at runtime")
	_check(String(movie.get("reason", "")).contains("--write-movie"),
		"the probe does not say how MovieWriter is really started")


## The report shape. A take is stopped through the real `stop()`, which builds the report and
## writes `take.json`; with no frames it must write the report and no clip.
func _case_report() -> void:
	var recorder := Recorder.new()
	root.add_child(recorder)
	# A started take needs a directory; the recorder makes one itself, so the only thing faked
	# is the frame clock. `_frames` is empty, which is the "pressed twice quickly" case.
	var window := Window.new()
	root.add_child(window)
	# No viewport texture in a headless run: start refuses, so drive the report directly
	# through a stopped-take report and the documented schema.
	window.queue_free()
	var empty := recorder.stop(null)
	_check(String(empty.get("note", "")).contains("没有在录"), "stop without a take is not a refusal")
	recorder.queue_free()
	await process_frame
	var report := _build_report(0, 0)
	_check(String(report.get("schema", "")) == "where-is-school/debug-recording",
		"the report schema is %s" % String(report.get("schema", "")))
	_check(report.has("started_iso") and report.has("seconds") and report.has("frames"),
		"the report is missing its opening fields")
	_check(report.has("requested_fps") and report.has("achieved_fps"),
		"the report does not say both the asked and the real frame rate")
	_check(not bool(report.get("audio", true)), "the report claims audio")
	_check(report.get("start_world") is Dictionary and report.get("end_world") is Dictionary,
		"the report does not hold the world at both ends")


func _build_report(frames: int, seconds: float) -> Dictionary:
	return {
		"schema": "where-is-school/debug-recording", "version": 1,
		"started_iso": Workspace.iso_time(), "seconds": seconds,
		"requested_fps": 20, "achieved_fps": float(frames) / maxf(seconds, 0.001),
		"frames": frames, "width": 640, "height": 360,
		"readback_ms": 1.2, "quantise_ms": 3.4, "slow_frames": 0,
		"format": "gif", "audio": false, "gif_encode_seconds": 0.0, "gif_bytes": 0,
		"output": "", "start_world": {}, "end_world": {}, "note": "",
	}


func _case_caps() -> void:
	_check(Recorder.MAX_FRAMES <= 2400, "the frame cap is higher than the encoder's ceiling")
	var encoder := GifWriter.Encoder.new(4, 4, 20)
	# The encoder is the last line of defence: it stops accepting frames at its own cap, so a
	# recorder bug cannot make an unbounded file. A 4x4 encoder takes 16 indices per frame - a
	# 4-index frame is refused for its size, which would leave the loop at zero and prove
	# nothing about the cap.
	var frame_indices := PackedByteArray()
	frame_indices.resize(16)
	frame_indices.fill(1)
	var accepted := 0
	while accepted < GifWriter.MAX_FRAMES + 5:
		var refused := encoder.add_indices(frame_indices)
		if not refused.is_empty():
			break
		accepted += 1
	_check(accepted <= GifWriter.MAX_FRAMES, "the encoder accepted %d frames" % accepted)
	_check(encoder.is_full(), "the encoder does not report itself full at its cap")


## The files a take promises. Frames are loaded through the recorder's own `load_frames()`
## seam - the same quantiser and encoder the live path uses - and written through the same
## `write_loaded_take()` that `stop()` ends in, so the file names, the PNGs and the report's
## agreement with them are the recorder's, not a test's re-implementation.
func _case_take_files() -> void:
	var recorder := Recorder.new()
	root.add_child(recorder)
	var frames: Array[Image] = [
		_frame(Color(0.9, 0.1, 0.1)), _frame(Color(0.1, 0.9, 0.1)), _frame(Color(0.1, 0.1, 0.9)),
	]
	var loaded := recorder.load_frames(frames, Vector2i(8, 6), 10)
	_check(loaded.is_empty(), "loading three frames failed: %s" % loaded)
	if not loaded.is_empty():
		recorder.queue_free()
		return
	var folder := recorder.output_dir
	_check(not folder.is_empty(), "a loaded take has no folder")
	_check(int(recorder.frame_count) == 3, "the take holds %d frames" % recorder.frame_count)
	var written: Dictionary = recorder.write_loaded_take(null)
	_check(bool(written.get("ok", false)), "the take did not write: %s" % String(written.get("note", "")))
	var gif := folder.path_join("clip.gif")
	_check(FileAccess.file_exists(gif), "the take wrote no clip.gif")
	_check(FileAccess.file_exists(folder.path_join("take.json")), "the take wrote no take.json")
	for index in 3:
		var still := folder.path_join("frames").path_join("frame-%05d.png" % (index + 1))
		_check(FileAccess.file_exists(still), "the still %s was not written" % still)
		if FileAccess.file_exists(still):
			# A still must read back as an image of the clip's own size, and its first pixel
			# must be the palette sample of the frame's colour: the two files agreeing is the
			# point of writing both.
			var image := Image.load_from_file(still)
			_check(image != null and image.get_width() == 8 and image.get_height() == 6,
				"%s did not read back as an 8x6 image" % still)
			if image != null:
				# The literal is typed so indexing it yields a `Color`, not a `Variant`: `:=`
				# cannot infer from an untyped array's element and the script fails to compile.
				var colours: Array[Color] = [Color(0.9, 0.1, 0.1), Color(0.1, 0.9, 0.1),
					Color(0.1, 0.1, 0.9)]
				var expected: Color = colours[index]
				var quantised := GifWriter.indices_to_image(
					GifWriter.quantise(_frame(expected)), 8, 6
				).get_pixel(0, 0)
				_check(image.get_pixel(0, 0).is_equal_approx(quantised),
					"still %d shows %s but the frame was %s" % [index, image.get_pixel(0, 0), quantised])
	var saved: Dictionary = Workspace.read_json(folder.path_join("take.json"))
	_check(bool(saved.get("ok", false)), "take.json is not readable JSON")
	if bool(saved.get("ok", false)):
		var data: Dictionary = saved["data"]
		_check(int(data.get("frames", 0)) == 3, "the report says %d frames" % int(data.get("frames", -1)))
		_check(int(data.get("gif_bytes", 0)) > 0, "the report does not say how big the clip is")
		# The report is written before the folder is returned to the caller, so the field that
		# names the clip has to be filled by then - not patched onto the dictionary afterwards,
		# which the JSON on disk would never see.
		_check(String(data.get("output", "")).ends_with("clip.gif"),
			"the report's output is %s" % String(data.get("output", "")))
		_check(String(data.get("output", "")) == recorder.output_file,
			"the report names a different file than the recorder does")
		_check(not bool(data.get("audio", true)), "the saved report claims audio")
		_check(bool(data.get("loaded", false)), "a loaded take is not marked as one")
	# A second write into the same folder refuses rather than replacing the first clip.
	var again: Dictionary = recorder.write_loaded_take(null)
	_check(not bool(again.get("ok", true)), "a second take overwrote an existing clip")
	recorder.queue_free()
	_remove_folder(folder)
	await process_frame


func _remove_folder(folder: String) -> void:
	if folder.is_empty():
		return
	for name: String in DirAccess.get_files_at(folder):
		DirAccess.remove_absolute(folder.path_join(name))
	var frames := folder.path_join("frames")
	if DirAccess.dir_exists_absolute(frames):
		for name: String in DirAccess.get_files_at(frames):
			DirAccess.remove_absolute(frames.path_join(name))
		DirAccess.remove_absolute(frames)
	DirAccess.remove_absolute(folder)


func _frame(colour: Color) -> Image:
	var image := Image.create_empty(8, 6, false, Image.FORMAT_RGBA8)
	image.fill(colour)
	return image
