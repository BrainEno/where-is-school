extends "res://scripts/debug/pages/debug_page_base.gd"
## Frame rate and engine counters, from the two owners that actually keep them.
##
## The page reads `DebugMode`'s `FrameWatchdog` (fps average/max/min from a real clock, the
## frame-time histogram, stalls) and `DebugPerformance` (the engine's own `Performance`
## monitors), and it says for every number where it came from. It samples **only while it is
## visible**: `page_entered()` starts the sample timer and `page_exited` (a hide) stops it, so
## a panel left open on another page costs nothing. The counters the engine cannot provide are
## listed with the reason, not filled with an estimate.
##
## The "render cost" line is the measured cost of the overlay itself: `DebugMode` counts the
## overlay's own `_process` microseconds and the panel shows that number beside the frame time,
## because "does the tool affect the frame rate?" should be a measurement, not an assurance.

const FPS_REFRESH_SECONDS := 0.25
const WATCHDOG := preload("res://scripts/debug/frame_watchdog.gd")

var _timer: Timer
var _fps_label: Label
var _trend_label: Label
var _histogram: Control
var _stall_label: Label
var _rows_box: VBoxContainer
var _overlay_cost: Label
var _history: VBoxContainer


func _build() -> void:
	set_header("性能监控")
	var row := row()
	_fps_label = label("", MenuStyle.ENTRY_SIZE, Palette.PAPER)
	_fps_label.name = "Fps"
	row.add_child(_fps_label)
	_trend_label = label("", MenuStyle.SMALL_SIZE, Palette.MUTED)
	row.add_child(_trend_label)
	body().add_child(row)
	body().add_child(label("帧时间直方图（每桶 16.7 ms）", MenuStyle.SMALL_SIZE, Palette.MUTED))
	_histogram = Control.new()
	_histogram.name = "Histogram"
	_histogram.custom_minimum_size.y = 56.0
	_histogram.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_histogram.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_histogram.draw.connect(_draw_histogram)
	body().add_child(_histogram)
	_stall_label = label("", MenuStyle.SMALL_SIZE, Palette.WARN)
	_stall_label.name = "Stalls"
	body().add_child(_stall_label)
	body().add_child(rule())
	body().add_child(label("引擎计数（来源见右列）", MenuStyle.SMALL_SIZE, Palette.MUTED))
	_rows_box = VBoxContainer.new()
	_rows_box.name = "Rows"
	_rows_box.add_theme_constant_override(&"separation", 1)
	body().add_child(_rows_box)
	body().add_child(label("拿不到的数据（不显示数字）", MenuStyle.SMALL_SIZE, Palette.MUTED))
	_history = VBoxContainer.new()
	_history.name = "Unavailable"
	body().add_child(_history)
	_overlay_cost = label("", MenuStyle.SMALL_SIZE, Palette.MUTED)
	_overlay_cost.name = "OverlayCost"
	body().add_child(_overlay_cost)
	_timer = Timer.new()
	_timer.name = "Sample"
	_timer.wait_time = FPS_REFRESH_SECONDS
	_timer.timeout.connect(_sample)
	add_child(_timer)
	_fill_unavailable()


func _fill_unavailable() -> void:
	for row_data: Dictionary in DebugPerformance.unavailable_rows():
		_history.add_child(label("· %s：%s" % [row_data["label"], row_data["reason"]],
			MenuStyle.SMALL_SIZE, Palette.MUTED))


func page_entered() -> void:
	refresh()
	_timer.start(FPS_REFRESH_SECONDS)


func _notification(what: int) -> void:
	if what == NOTIFICATION_VISIBILITY_CHANGED and _timer != null and not is_visible_in_tree():
		_timer.stop()


func _sample() -> void:
	if not is_visible_in_tree() or mode == null:
		_timer.stop()
		return
	var watchdog: Node = mode.get("watchdog")
	if watchdog == null:
		return
	var summary: Dictionary = watchdog.call("summary")
	_fps_label.text = "%d fps（引擎读数）· 窗口平均 %.1f" % [
		int(round(float(summary.get("engine_fps", 0.0)))), float(summary.get("average_fps", 0.0)),
	]
	var sample: Dictionary = mode.call("sample_performance")
	_trend_label.text = "帧 %.1f ms · 最坏 %.1f ms · 平均 %.1f ms" % [
		float(sample.get("frame_ms", 0.0)), float(sample.get("worst_frame_ms", 0.0)),
		float(sample.get("average_frame_ms", 0.0)),
	]
	_stall_label.text = "卡顿（>%.0f 秒）：%d 次 · 抖动帧（>120 ms）：%d 次 · 最长一帧 %.0f ms" % [
		float(summary.get("freeze_threshold_ms", 2000.0)) / 1000.0,
		int(summary.get("stalls", 0)), int(summary.get("hitches", 0)),
		float(summary.get("worst_frame_ms", 0.0)),
	]
	_histogram.queue_redraw()
	_overlay_cost.text = "调试叠层的开销：%.0f µs/帧（本页可见时才采样）" % (
		float(mode.get("overlay_cost_usec"))
	)
	_paint_rows(DebugPerformance.rows(sample))


func refresh() -> void:
	_sample()


func _paint_rows(rows: Array[Dictionary]) -> void:
	for child: Node in _rows_box.get_children():
		child.queue_free()
	for row_data: Dictionary in rows:
		var line_row := HBoxContainer.new()
		var name_label := label(String(row_data["label"]), MenuStyle.SMALL_SIZE, Palette.TEXT)
		name_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		line_row.add_child(name_label)
		line_row.add_child(label(String(row_data["text"]), MenuStyle.SMALL_SIZE, Palette.PAPER))
		var source := label(String(row_data["source"]), MenuStyle.SMALL_SIZE, Palette.MUTED)
		source.custom_minimum_size.x = 72.0
		source.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
		line_row.add_child(source)
		_rows_box.add_child(line_row)


func _draw_histogram() -> void:
	var watchdog: Node = mode.get("watchdog") if mode != null else null
	var rect := Rect2(Vector2.ZERO, _histogram.size)
	_histogram.draw_rect(rect, Palette.INK, true)
	if watchdog == null:
		return
	var buckets: Array = watchdog.call("histogram")
	if buckets.is_empty():
		return
	var peak := 1
	for value: int in buckets:
		peak = maxi(peak, value)
	var bar := rect.size.x / float(buckets.size())
	for index in buckets.size():
		var height := rect.size.y * float(buckets[index]) / float(peak)
		var colour: Color = Palette.LOOK_GREEN if index < 3 else Palette.WARN
		_histogram.draw_rect(
			Rect2(Vector2(bar * index, rect.size.y - height), Vector2(maxf(bar - 1.0, 1.0), height)),
			colour,
			true
		)


## The page the panel hands a `DebugPerformance` instance to, so it does not construct one of
## its own per refresh. `DebugMode` owns it and passes it through `mode`.
const DebugPerformance := preload("res://scripts/debug/debug_performance.gd")
