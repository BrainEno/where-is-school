extends CanvasLayer

const DebugGroups := preload("res://scripts/debug/debug_evidence.gd")
## The performance monitor (Phase D): one small foldable strip at the top left, under
## the information line, that never covers the story text and never eats a click the
## game meant to have (the panel passes the mouse through; only the fold button and
## the switch in the main panel are controls). Every number carries its source - the
## engine's own monitors, samples this node took while it was visible, or an honest
## "not available" where the engine offers no such value. Nothing is sampled unless
## the mode is on and this strip is showing; hiding it stops the timer and the per
## frame bookkeeping, and shutdown frees all of it.

const HISTORY_SIZE := 120
const SPARK_WIDTH := 32

var _box: PanelContainer
var _fold_button: Button
var _headline: Label
var _table: Label
var _spark: Label
var _timer: Timer
## Frame times in milliseconds, oldest at `_oldest`, written through a cursor so a
## sample costs one store - never a shift of the whole ring.
var _samples := PackedFloat32Array()
var _sample_count: int = 0
var _oldest: int = 0
var _folded: bool = false


func _ready() -> void:
	name = "DebugPerf"
	add_to_group(DebugGroups.HUD_GROUP)
	layer = 44
	visible = false
	_samples.resize(HISTORY_SIZE)
	_build_ui()
	_timer = Timer.new()
	_timer.name = "PerfTimer"
	_timer.wait_time = 0.5
	add_child(_timer)
	_timer.timeout.connect(_refresh)
	set_process(false)


## Whether the strip is on the screen (and therefore sampling).
func is_shown() -> bool:
	return visible


## The samples currently held - tests read this to prove sampling stops when hidden.
func sample_count() -> int:
	return _sample_count


## Whether the per-frame sampler is running right now.
func is_sampling() -> bool:
	return is_processing()


func set_shown(shown: bool) -> void:
	if visible == shown:
		return
	visible = shown
	set_process(shown)
	if shown:
		_timer.start()
		_refresh()
	else:
		_timer.stop()


func toggle() -> void:
	set_shown(not visible)


## The fold collapses the table to the headline; the samples keep coming either way,
## so unfolding shows a history that did not pause while nobody looked.
func set_folded(folded: bool) -> void:
	_folded = folded
	_table.visible = not folded
	_spark.visible = not folded
	_fold_button.text = "▶ 性能" if folded else "▼ 性能"
	_refresh()


func _build_ui() -> void:
	_box = PanelContainer.new()
	_box.name = "PerfBox"
	_box.position = Vector2(12, 36)
	# The strip itself never blocks the game; only its fold button is a control.
	_box.mouse_filter = Control.MOUSE_FILTER_PASS
	add_child(_box)
	var column := VBoxContainer.new()
	_box.add_child(column)
	var row := HBoxContainer.new()
	column.add_child(row)
	_fold_button = Button.new()
	_fold_button.name = "Fold"
	_fold_button.flat = true
	_fold_button.focus_mode = Control.FOCUS_NONE
	_fold_button.text = "▼ 性能"
	_fold_button.pressed.connect(func() -> void: set_folded(not _folded))
	row.add_child(_fold_button)
	_headline = Label.new()
	_headline.name = "Headline"
	_headline.add_theme_color_override(&"font_color", Palette.DEBUG_STRIP)
	_headline.add_theme_color_override(&"font_shadow_color", Color(0, 0, 0, 0.8))
	row.add_child(_headline)
	_table = Label.new()
	_table.name = "Table"
	_table.add_theme_color_override(&"font_color", Color(0.85, 0.9, 0.98, 0.95))
	_table.add_theme_color_override(&"font_shadow_color", Color(0, 0, 0, 0.8))
	_table.add_theme_constant_override(&"shadow_offset_x", 1)
	column.add_child(_table)
	_spark = Label.new()
	_spark.name = "History"
	_spark.add_theme_color_override(&"font_color", Color(0.7, 0.85, 0.7, 0.95))
	_spark.add_theme_color_override(&"font_shadow_color", Color(0, 0, 0, 0.8))
	_spark.add_theme_constant_override(&"shadow_offset_x", 1)
	column.add_child(_spark)
	_refresh()


func _process(delta: float) -> void:
	# One store per frame, only while the strip is on screen. This is the "sampled"
	# half of the numbers below; the engine's monitors are read on the timer instead.
	var slot := (_oldest + _sample_count) % HISTORY_SIZE if _sample_count < HISTORY_SIZE else _oldest
	_samples[slot] = delta * 1000.0
	if _sample_count < HISTORY_SIZE:
		_sample_count += 1
	else:
		_oldest = (_oldest + 1) % HISTORY_SIZE


func _refresh() -> void:
	if not visible:
		return
	var fps := int(Performance.get_monitor(Performance.TIME_FPS))
	var average := _stat_average()
	var headline := "%d FPS" % fps
	if average > 0.0:
		headline += " · %.1f ms" % average
	_headline.text = headline
	if _folded:
		return
	var process_ms := Performance.get_monitor(Performance.TIME_PROCESS) * 1000.0
	var physics_ms := Performance.get_monitor(Performance.TIME_PHYSICS_PROCESS) * 1000.0
	var memory_mb := Performance.get_monitor(Performance.MEMORY_STATIC) / 1048576.0
	var objects := int(Performance.get_monitor(Performance.OBJECT_COUNT))
	var nodes := int(Performance.get_monitor(Performance.OBJECT_NODE_COUNT))
	var draw_calls := int(Performance.get_monitor(Performance.RENDER_TOTAL_DRAW_CALLS_IN_FRAME))
	# Sampled FPS: the average and the worst frame of the history, as frames per second.
	var fps_average := 1000.0 / average if average > 0.0 else 0.0
	var fps_low := 1000.0 / _stat_max() if _stat_max() > 0.0 else 0.0
	_table.text = (
		"FPS %d（引擎） · 平均 %.1f · 最低 %.1f（均为采样）\n" % [fps, fps_average, fps_low]
		+ "帧时间 采样 avg %.1f · min %.1f · max %.1f ms\n" % [average, _stat_min(), _stat_max()]
		+ "处理 %.1f ms（引擎） · 物理 %.1f ms（引擎）\n" % [process_ms, physics_ms]
		+ "内存 %.1f MB（引擎，静态） · 对象 %d · 节点 %d（引擎）\n" % [memory_mb, objects, nodes]
		+ "绘制调用 %d（引擎，本帧）\n" % draw_calls
		+ "GPU 帧时间 —（不可得：引擎不提供这个数，不猜）"
	)
	_spark.text = "历史 %d 帧（采样） %s" % [_sample_count, _sparkline()]


func _stat_average() -> float:
	if _sample_count == 0:
		return 0.0
	var total := 0.0
	for index in _sample_count:
		total += _samples[(_oldest + index) % HISTORY_SIZE]
	return total / float(_sample_count)


func _stat_min() -> float:
	if _sample_count == 0:
		return 0.0
	var best := INF
	for index in _sample_count:
		best = minf(best, _samples[(_oldest + index) % HISTORY_SIZE])
	return best


func _stat_max() -> float:
	if _sample_count == 0:
		return 0.0
	var worst := 0.0
	for index in _sample_count:
		worst = maxf(worst, _samples[(_oldest + index) % HISTORY_SIZE])
	return worst


## The ring as one text row: each cell is the average of a bucket of samples, drawn
## from the ramp by height. Text, not a texture - nothing is allocated per frame.
func _sparkline() -> String:
	if _sample_count == 0:
		return "—"
	var ramp := "▁▂▃▄▅▆▇█"
	var cells: Array[String] = []
	var bucket := ceili(float(_sample_count) / float(SPARK_WIDTH))
	var index := 0
	while index < _sample_count and cells.size() < SPARK_WIDTH:
		var total := 0.0
		var taken := 0
		while taken < bucket and index < _sample_count:
			total += _samples[(_oldest + index) % HISTORY_SIZE]
			taken += 1
			index += 1
		var value := total / float(maxi(taken, 1))
		# The ramp spans 4-24 ms: below 4 ms is the floor cell, above 24 the ceiling.
		var step := int(clampf(floorf((value - 4.0) / 2.5), 0.0, float(ramp.length() - 1)))
		cells.append(ramp[step])
	return "".join(cells)
