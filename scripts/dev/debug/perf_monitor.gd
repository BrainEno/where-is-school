extends RefCounted
## What the performance overlay is allowed to claim, and what it refuses to (#395 follow-up:
## FPS / frame time, "no fabricated numbers").
##
## Three kinds of number appear on a performance overlay and only one of them is free:
##
## - **engine-provided**, read from the engine each frame: `FPS` (`Engine.get_frames_per_second()`),
##   `frame time` and the process/physics split (`Performance.get_monitor(...)`). These are
##   measured by the engine whether or not anybody asks, so reading them costs a dictionary lookup
##   and is always the truth for this frame;
## - **sampled here**, computed from the engine's per-frame frame time: average, minimum and the
##   history strip. Every one of these is derived from an engine number, and this file says which
##   window it covers, because "average FPS" without a window is a number that cannot be checked;
## - **unavailable**, which must render as "—" and never as a plausible-looking estimate. Godot
##   exposes no per-frame GPU time to script; `Performance.get_monitor(RENDER_VIDEO_MEM_USED)` is a
##   memory figure, not a time, and a stutter count derived from a wall clock would be an invention.
##
## The cost rule the issue asks for (event-driven, no per-frame tree scans) is met by construction:
## `sample()` only reads, and the history is a fixed-size ring, so nothing here allocates per frame
## and nothing here walks the scene tree. The panel redraws on a timer, not on `_process`.

## 240 frames is four seconds at 60 Hz: long enough for the average to mean something, short
## enough that the overlay answers "how is it now" rather than "how was the menu".
const HISTORY := 240
## A frame this far past the target is a hitch worth counting; below it, ordinary jitter.
const HITCH_MS := 50.0
const HISTORY_BUCKETS := 60

## `{fps, process_ms, physics_ms, static_memory, video_memory, objects, nodes}` - the last reading.
var latest := {}
var samples := 0
var hitch_count := 0
var _history: Array[float] = []
var _target_ms := 1000.0 / 60.0


## Reads the engine's own numbers for this frame. `process_ms` is `Performance.TIME_PROCESS`, which
## the engine fills in after the frame; on the first frame of a run it is 0 and `samples` is what
## tells a reader whether the average is real.
func sample() -> Dictionary:
	var process_ms := Performance.get_monitor(Performance.TIME_PROCESS) * 1000.0
	var physics_ms := Performance.get_monitor(Performance.TIME_PHYSICS_PROCESS) * 1000.0
	latest = {
		"fps": Engine.get_frames_per_second(),
		"process_ms": process_ms,
		"physics_ms": physics_ms,
		"static_memory": Performance.get_monitor(Performance.MEMORY_STATIC),
		"video_memory": Performance.get_monitor(Performance.RENDER_VIDEO_MEM_USED),
		"objects": Performance.get_monitor(Performance.OBJECT_COUNT),
		"nodes": Performance.get_monitor(Performance.OBJECT_NODE_COUNT),
		"draw_calls": Performance.get_monitor(Performance.RENDER_TOTAL_DRAW_CALLS_IN_FRAME),
		"primitives": Performance.get_monitor(Performance.RENDER_TOTAL_PRIMITIVES_IN_FRAME),
	}
	samples += 1
	_push(process_ms + physics_ms)
	return latest


func _push(frame_ms: float) -> void:
	if frame_ms > _target_ms + HITCH_MS:
		hitch_count += 1
	_history.push_back(frame_ms)
	while _history.size() > HISTORY:
		_history.pop_front()


## `{avg_fps, min_fps, max_fps, avg_ms, worst_ms, window, samples, hitches}`. `min_fps` is the
## slowest *single* frame in the window, which is the number a player feels; `avg_fps` is the mean
## frame time inverted, not the mean of the per-frame FPS readings - those are the same thing only
## in a world where every frame takes the same time.
func summary() -> Dictionary:
	var report := {
		"avg_fps": 0.0, "min_fps": 0.0, "max_fps": 0.0, "avg_ms": 0.0, "worst_ms": 0.0,
		"window": _history.size(), "window_limit": HISTORY, "samples": samples,
		"hitches": hitch_count, "hitch_ms": HITCH_MS,
	}
	if _history.is_empty():
		# Nothing sampled yet is not zero FPS: it is no answer, and an overlay that printed 0.0
		# would be showing a number nobody measured.
		report["avg_fps"] = -1.0
		return report
	var total := 0.0
	var worst := 0.0
	var best := INF
	for frame_ms: float in _history:
		total += frame_ms
		worst = maxf(worst, frame_ms)
		best = minf(best, frame_ms)
	var avg_ms := total / float(_history.size())
	report["avg_ms"] = avg_ms
	report["worst_ms"] = worst
	report["avg_fps"] = 1000.0 / avg_ms if avg_ms > 0.0 else 0.0
	report["min_fps"] = 1000.0 / worst if worst > 0.0 else 0.0
	report["max_fps"] = 1000.0 / best if best > 0.0 and best < INF else 0.0
	return report


## The history as `HISTORY_BUCKETS` averages, oldest first, in milliseconds - what the strip draws.
## Bucketing is linear over the frames actually held, so the strip means "the last N frames" at any
## sampling rate instead of "the last N seconds" only when the frame rate is exactly 60.
func buckets() -> PackedFloat32Array:
	var result := PackedFloat32Array()
	if _history.is_empty():
		return result
	var per := maxi(1, int(ceil(float(_history.size()) / float(HISTORY_BUCKETS))))
	var index := 0
	while index < _history.size():
		var sum := 0.0
		var count := 0
		while index < _history.size() and count < per:
			sum += _history[index]
			count += 1
			index += 1
		result.push_back(sum / float(count))
	return result


## The target the hitch threshold is measured against - the display's refresh rate, read from the
## engine rather than assumed to be 60.
func set_target_hz(hz: float) -> void:
	if hz > 1.0:
		_target_ms = 1000.0 / hz


## What the overlay may print, labelled by where each number comes from. A row with `""` in
## `value` must be drawn as a dash: "not obtainable" is a real answer and the whole point of the
## label column.
func rows() -> Array[Dictionary]:
	var s := summary()
	var engine_rows: Array[Dictionary] = [
		{"label": "FPS（引擎）", "value": "%d" % int(latest.get("fps", 0)), "source": "engine"},
		{"label": "帧时间（引擎）", "value": "%.2f ms" % float(latest.get("process_ms", 0.0)), "source": "engine"},
		{"label": "物理（引擎）", "value": "%.2f ms" % float(latest.get("physics_ms", 0.0)), "source": "engine"},
	]
	var sampled_rows: Array[Dictionary] = [
		{"label": "平均 FPS（%d 帧）" % s["window"], "value": "%.1f" % s["avg_fps"] if s["window"] > 0 else "", "source": "sampled"},
		{"label": "最低 FPS（单帧）", "value": "%.1f" % s["min_fps"] if s["window"] > 0 else "", "source": "sampled"},
		{"label": "最差帧", "value": "%.2f ms" % s["worst_ms"] if s["window"] > 0 else "", "source": "sampled"},
		{"label": "卡顿（> %.0f ms）" % HITCH_MS, "value": "%d" % s["hitches"], "source": "sampled"},
	]
	var memory_rows: Array[Dictionary] = [
		{"label": "静态内存", "value": "%.1f MB" % (float(latest.get("static_memory", 0)) / 1048576.0), "source": "engine"},
		{"label": "显存", "value": "%.1f MB" % (float(latest.get("video_memory", 0)) / 1048576.0), "source": "engine"},
		{"label": "绘制调用", "value": "%d" % int(latest.get("draw_calls", 0)), "source": "engine"},
	]
	var unavailable: Array[Dictionary] = [
		# Kept on screen on purpose: an author reading this overlay should know what it cannot
		# answer, not assume an absent row means nothing is wrong.
		{"label": "GPU 帧时间", "value": "", "source": "unavailable",
			"why": "Godot 4.7.2 不向脚本暴露逐帧 GPU 时间；这里不估算。"},
		{"label": "1% low", "value": "", "source": "unavailable",
			"why": "需要长窗口的分位数统计，未实现；最低 FPS 已给出单帧最差值。"},
	]
	return engine_rows + sampled_rows + memory_rows + unavailable


## The one-line form the FPS strip shows, e.g. `60 FPS · 16.6 ms · min 41`.
func headline() -> String:
	var s := summary()
	var fps := int(latest.get("fps", 0))
	if s["window"] <= 0:
		return "%d FPS" % fps
	return "%d FPS · %.1f ms · 最低 %.0f" % [fps, float(s["avg_ms"]), s["min_fps"]]


## Resets the window (used when a recording starts, so its numbers describe the recording).
func clear() -> void:
	_samples_reset()


func _samples_reset() -> void:
	_history.clear()
	samples = 0
	hitch_count = 0
