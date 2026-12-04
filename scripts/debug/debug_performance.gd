extends RefCounted
## What Godot 4.7.2 can actually tell a tool about performance, and what it only looks
## like it can.
##
## The Debug Mode panel shows a value only when it is one of three things, and says which:
##
## | Column     | Source                                                        |
## |------------|---------------------------------------------------------------|
## | 引擎提供   | `Performance.get_monitor()` - the engine's own counter         |
## | 本项目采样 | sampled here from a clock, a counter or an engine allocator    |
## | 不可靠     | cannot be got reliably; shown as unavailable, never as a number |
##
## The third row is the important one. There is **no portable CPU or GPU percentage** in
## this engine's public API: `Performance` has no process/GPU utilisation monitor, and
## `OS.get_process_*` only exists for a handful of platforms with different meanings. A
## tool that prints "CPU 42%" from its own frame time is inventing the number, so this one
## does not: it measures **frame time** (which is what a developer actually feels) and
## labels it as such. Memory is the same story in reverse - `OS.get_static_memory_usage()`
## and `Performance.MEMORY_STATIC` are real engine allocator numbers and are reported as the
## engine's, while the operating system's resident set is not available.
##
## Nothing here runs on a timer. `sample()` is called by the panel while it is visible and by
## an evidence capture, and `on_rendered_frame()` by the panel while it is visible. That is
## the whole cost, and it stops when the panel closes.

## How many samples the panel keeps for its "over the last N seconds" line.
const HISTORY := 24

## The monitor constants this build reads, with the unit that is true for 4.7.2. Read once
## so a missing monitor is one `has()` answer in one place.
const MONITORS := {
	"process_ms": [Performance.TIME_PROCESS, "ms", "引擎提供"],
	"physics_ms": [Performance.TIME_PHYSICS_PROCESS, "ms", "引擎提供"],
	"navigation_ms": [Performance.TIME_NAVIGATION_PROCESS, "ms", "引擎提供"],
	"objects": [Performance.OBJECT_COUNT, "", "引擎提供"],
	"resources": [Performance.OBJECT_RESOURCE_COUNT, "", "引擎提供"],
	"nodes": [Performance.OBJECT_NODE_COUNT, "", "引擎提供"],
	"orphan_nodes": [Performance.OBJECT_ORPHAN_NODE_COUNT, "", "引擎提供"],
	"draw_calls": [Performance.RENDER_TOTAL_DRAW_CALLS_IN_FRAME, "", "引擎提供"],
	"primitives": [Performance.RENDER_TOTAL_PRIMITIVES_IN_FRAME, "", "引擎提供"],
	"video_memory": [Performance.RENDER_VIDEO_MEM_USED, "bytes", "引擎提供"],
	"texture_memory": [Performance.RENDER_TEXTURE_MEM_USED, "bytes", "引擎提供"],
	"buffer_memory": [Performance.RENDER_BUFFER_MEM_USED, "bytes", "引擎提供"],
	"static_memory": [Performance.MEMORY_STATIC, "bytes", "引擎提供"],
	"static_memory_max": [Performance.MEMORY_STATIC_MAX, "bytes", "引擎提供"],
	"audio_latency": [Performance.AUDIO_OUTPUT_LATENCY, "ms", "引擎提供"],
}
## Counters the engine cannot give, with the reason a developer reads instead of a number.
const UNAVAILABLE := {
	"cpu_percent": "公共 API 没有 CPU 占用率；帧时间才是这里能测准的数。",
	"gpu_percent": "公共 API 没有 GPU 占用率。",
	"resident_memory": "拿不到进程的常驻内存；引擎分配器内存见「静态内存」。",
	"script_frame_ms": "单个脚本的耗时没有可靠来源；整帧见「处理」。",
	"disk_io": "没有可用的磁盘 I/O 计数。",
}

var _history: Array[float] = []
var _drawn_frames := 0
var _last_draw_calls := 0
var _last_primitives := 0
var _last_draw_change_usec := 0
var _seconds_per_draw: float = 0.0
var _last_sample_usec := 0


## Reads the engine's counters now and folds the frame time into the history. Called by the
## panel while it is open and by a report at the moment of a capture - never by a timer and
## never per frame from somewhere else.
func sample() -> Dictionary:
	var now := Time.get_ticks_usec()
	var frame_ms := 0.0
	if _last_sample_usec > 0:
		frame_ms = float(now - _last_sample_usec) / 1000.0
		_history.append(frame_ms)
		while _history.size() > HISTORY:
			_history.pop_front()
	_last_sample_usec = now
	var values := {}
	for key: String in MONITORS:
		var row: Array = MONITORS[key]
		values[key] = {
			"value": Performance.get_monitor(row[0]),
			"unit": row[1],
			"source": row[2],
		}
	return {
		"frame_ms": frame_ms,
		"average_frame_ms": average_frame_ms(),
		"worst_frame_ms": worst_frame_ms(),
		"values": values,
		"unavailable": UNAVAILABLE.duplicate(),
		"seconds_per_draw": seconds_per_draw(),
		"drawn_frames": _drawn_frames,
	}


## Hooked to `RenderingServer.frame_post_draw` while the panel is visible, so "how often a
## frame is really drawn in a second" is a measured count rather than a guess from
## `Engine.get_frames_per_second()`. The connection is made and broken by the panel.
func on_rendered_frame() -> void:
	_drawn_frames += 1
	var now := Time.get_ticks_usec()
	var draws := int(Performance.get_monitor(Performance.RENDER_TOTAL_DRAW_CALLS_IN_FRAME))
	var primitives := int(Performance.get_monitor(Performance.RENDER_TOTAL_PRIMITIVES_IN_FRAME))
	if draws == _last_draw_calls and primitives == _last_primitives and _last_draw_change_usec > 0:
		return
	if _last_draw_change_usec > 0 and _last_draw_calls > 0:
		# A draw-call count that changes this rarely is the signature of a renderer that is
		# not drawing each frame (a paused world, a static view): the interval between
		# changes is the only honest answer to "how often is this really drawn".
		_seconds_per_draw = float(now - _last_draw_change_usec) / 1000000.0
	_last_draw_calls = draws
	_last_primitives = primitives
	_last_draw_change_usec = now


func seconds_per_draw() -> float:
	return _seconds_per_draw


func drawn_frames() -> int:
	return _drawn_frames


## Forgets the history; a recording or a report starts its own span with this.
func reset() -> void:
	_history.clear()
	_drawn_frames = 0
	_seconds_per_draw = 0.0
	_last_sample_usec = 0
	_last_draw_change_usec = 0


func average_frame_ms() -> float:
	if _history.is_empty():
		return 0.0
	var total := 0.0
	for value: float in _history:
		total += value
	return total / float(_history.size())


func worst_frame_ms() -> float:
	var worst := 0.0
	for value: float in _history:
		worst = maxf(worst, value)
	return worst


## The last `HISTORY` frame times, oldest first.
func history() -> Array[float]:
	return _history.duplicate()


## One formatted line a panel or a report can print: "处理 16.7 ms · 物理 0.4 ms · 节点 4210".
static func describe(sample: Dictionary) -> String:
	var parts := PackedStringArray()
	parts.append("帧 %.1f ms" % float(sample.get("frame_ms", 0.0)))
	var values: Dictionary = sample.get("values", {})
	for key: String in ["process_ms", "physics_ms", "nodes", "draw_calls"]:
		var row: Dictionary = values.get(key, {})
		if row.is_empty():
			continue
		var value := float(row.get("value", 0.0))
		var unit: String = row.get("unit", "")
		# `.get()` returns Variant, which `:=` cannot take a type from.
		var names := {"process_ms": "处理", "physics_ms": "物理", "nodes": "节点",
			"draw_calls": "绘制"}
		var name: String = String(names.get(key, key))
		parts.append("%s %s%s" % [name, _number(value), unit])
	return " · ".join(parts)


## The panel's whole table as printable lines, each saying where its number came from.
static func rows(sample: Dictionary) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	var values: Dictionary = sample.get("values", {})
	var order: Array[String] = [
		"process_ms", "physics_ms", "navigation_ms", "objects", "resources", "nodes",
		"orphan_nodes", "draw_calls", "primitives", "video_memory", "texture_memory",
		"buffer_memory", "static_memory", "static_memory_max", "audio_latency",
	]
	for key: String in order:
		var row: Dictionary = values.get(key, {})
		if row.is_empty():
			continue
		var value := float(row.get("value", 0.0))
		out.append({
			"label": _label(key),
			"text": _number(value) + String(row.get("unit", "")),
			"source": String(row.get("source", "")),
			"value": value,
		})
	return out


static func unavailable_rows() -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for key: String in UNAVAILABLE:
		out.append({"label": _label(key), "reason": UNAVAILABLE[key]})
	return out


static func _label(key: String) -> String:
	return {
		"process_ms": "处理（帧）", "physics_ms": "物理", "navigation_ms": "导航",
		"objects": "对象", "resources": "资源", "nodes": "节点", "orphan_nodes": "孤立节点",
		"draw_calls": "绘制调用", "primitives": "图元", "video_memory": "显存",
		"texture_memory": "纹理内存", "buffer_memory": "缓冲内存",
		"static_memory": "静态内存", "static_memory_max": "静态内存上限",
		"audio_latency": "音频延迟", "cpu_percent": "CPU 占用", "gpu_percent": "GPU 占用",
		"resident_memory": "常驻内存", "script_frame_ms": "脚本耗时", "disk_io": "磁盘 I/O",
		"frame_ms": "帧时间",
	}.get(key, key)


static func _number(value: float) -> String:
	var magnitude := absf(value)
	if magnitude >= 1024.0 * 1024.0 * 1024.0:
		return "%.1fG" % (value / (1024.0 * 1024.0 * 1024.0))
	if magnitude >= 1024.0 * 1024.0:
		return "%.1fM" % (value / (1024.0 * 1024.0))
	if magnitude >= 1024.0:
		return "%.1fK" % (value / 1024.0)
	if magnitude >= 10.0:
		return "%d" % int(round(value))
	return "%.2f" % value
