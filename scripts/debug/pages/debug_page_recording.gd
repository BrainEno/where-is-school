extends "res://scripts/debug/pages/debug_page_base.gd"
## Starting, watching and stopping a recording, with the format stated honestly.
##
## The recorder itself is `DebugRecorder`, which belongs to `DebugMode` and keeps running
## whatever this page does - closing the panel, switching tabs or opening the story editor does
## not stop a take. This page only reads and calls it, and its own timer exists to show the
## elapsed time while it is visible; it stops the moment the page is hidden.
##
## The page shows the format probe's result before the first press: GIF, at most 30 fps, no
## audio, and why (the engine's movie writer is a command-line mode and its audio capture only
## works under a dummy driver). A developer who needs audio is pointed at the documented
## alternative rather than allowed to press a button that pretends.

const DebugRecorder := preload("res://scripts/debug/debug_recorder.gd")

var _state_label: Label
var _detail_label: Label
var _open_folder: Label
var _fps_box: OptionButton
var _last_label: Label
var _timer_seconds := Timer.new()


func _build() -> void:
	set_header("游戏画面录制")
	_state_label = label("未在录制", MenuStyle.ENTRY_SIZE, Palette.PAPER)
	_state_label.name = "State"
	body().add_child(_state_label)
	_detail_label = label("", MenuStyle.SMALL_SIZE, Palette.MUTED)
	body().add_child(_detail_label)
	var row := row()
	row.add_child(button("开始 / 结束录制", func() -> void: _toggle()))
	_fps_box = OptionButton.new()
	_fps_box.name = "Fps"
	for value in [10, 15, 20, 24, 30]:
		_fps_box.add_item("%d fps" % value)
	_fps_box.selected = 2
	_fps_box.item_selected.connect(func(index: int) -> void:
		var values := [10, 15, 20, 24, 30]
		mode.call("set_recording_fps", values[index]))
	row.add_child(_fps_box)
	body().add_child(row)
	_open_folder = label("", MenuStyle.SMALL_SIZE, Palette.MUTED)
	body().add_child(_open_folder)
	body().add_child(rule())
	body().add_child(label("这个构建能录什么", MenuStyle.SMALL_SIZE, Palette.MUTED))
	_last_label = label("", MenuStyle.SMALL_SIZE, Palette.TEXT)
	_last_label.name = "Last"
	body().add_child(_last_label)
	_timer_seconds.name = "Refresh"
	_timer_seconds.wait_time = 0.5
	_timer_seconds.timeout.connect(refresh)
	add_child(_timer_seconds)


func page_entered() -> void:
	refresh()
	_timer_seconds.start()


func _notification(what: int) -> void:
	if what == NOTIFICATION_VISIBILITY_CHANGED and _timer_seconds != null \
			and not is_visible_in_tree():
		_timer_seconds.stop()


func refresh() -> void:
	if mode == null:
		return
	var recorder: Node = mode.get("recorder")
	var probe: Dictionary = mode.call("recording_probe")
	if recorder == null:
		_state_label.text = "没有录制器。"
		return
	var state := String(recorder.get("state", ""))
	var line := String(recorder.call("report_line"))
	if state == "recording":
		_state_label.text = line
		_detail_label.text = "读回 %.1f ms · 编码 %.1f ms（每帧）" % [
			float(recorder.get("readback_ms")), float(recorder.get("encode_ms")),
		]
	elif state == "writing":
		_state_label.text = "正在把帧写成文件…"
		_detail_label.text = "帧还在内存里，写完之后才报告路径。"
	elif state == "failed":
		_state_label.text = "上一条录制失败"
		_detail_label.text = String(recorder.get("last_error", ""))
	else:
		_state_label.text = "未在录制"
		_detail_label.text = ""
	_open_folder.text = "输出目录：%s" % String(mode.call("recording_root"))
	var movie: Dictionary = probe.get("movie_writer", {})
	_last_label.text = (
		"格式：%s · 最高 %d fps · 音频：%s\nMovieWriter：不可用。%s（Engine.get_write_movie_path() = \"%s\"）"
		% [
			String(probe.get("format", "?")), int(probe.get("fps_max", 0)),
			"无（" + String(probe.get("audio_reason", "")) + "）",
			String(movie.get("reason", "")), String(movie.get("path", "")),
		]
	)


func _toggle() -> void:
	if mode == null:
		return
	var result: Dictionary = mode.call("toggle_recording")
	set_footer(String(result.get("note", "")))
	refresh()
