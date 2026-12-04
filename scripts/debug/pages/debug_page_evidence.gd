extends "res://scripts/debug/pages/debug_page_base.gd"
## Screenshots, problem marks and the reports they become.
##
## One page for the three things a developer does about a visible bug: **capture** it (one
## file), **mark** it (a file plus a report with the world, the frame rate and a description),
## and **read the marks already made** (the folder list). The page never takes its own
## picture: `DebugMode` owns the capture service, the overlay hiding and the write join, so a
## key and this button produce the same file through the same path, which is what makes the
## button trustworthy.
##
## The description field is plain text; an empty description is allowed and recorded as empty,
## because a mark with a good picture and no words is still useful, and refusing it would make
## the developer write something to get the evidence.

var _shot_label: Label
var _note: TextEdit
var _marks: VBoxContainer
var _include_overlay: CheckBox


func _build() -> void:
	set_header("截图与问题记录")
	var row := row()
	row.add_child(button("截图", func() -> void: _capture()))
	row.add_child(button("标记问题", func() -> void: _mark()))
	_include_overlay = CheckBox.new()
	_include_overlay.name = "IncludeOverlay"
	_include_overlay.text = "截图包含调试叠层"
	_include_overlay.add_theme_color_override(&"font_color", Palette.MUTED)
	_include_overlay.add_theme_font_size_override(&"font_size", MenuStyle.SMALL_SIZE)
	row.add_child(_include_overlay)
	body().add_child(row)
	_shot_label = label("还没有截图。", MenuStyle.SMALL_SIZE, Palette.MUTED)
	_shot_label.name = "ShotStatus"
	body().add_child(_shot_label)
	body().add_child(rule())
	body().add_child(label("问题说明（写进标记的报告）", MenuStyle.SMALL_SIZE, Palette.MUTED))
	_note = multiline_field("例：走到走廊时这面墙闪了一下")
	_note.name = "Note"
	body().add_child(_note)
	body().add_child(rule())
	body().add_child(label("已有标记", MenuStyle.SMALL_SIZE, Palette.MUTED))
	_marks = VBoxContainer.new()
	_marks.name = "Marks"
	body().add_child(_marks)


func page_entered() -> void:
	refresh()


func refresh() -> void:
	if mode == null:
		return
	set_footer("截图与标记都写进 %s，不会碰存档。" % String(mode.call("evidence_root")))
	var last: Dictionary = mode.call("last_capture")
	if last.is_empty():
		_shot_label.text = "还没有截图。"
	else:
		_shot_label.text = _describe_shot(last)
	_load_marks()


func _describe_shot(last: Dictionary) -> String:
	if bool(last.get("ok", false)):
		var size: Vector2i = last.get("size", Vector2i.ZERO)
		return "已保存：%s（%dx%d，%d KB）" % [
			String(last.get("path", "")), size.x, size.y, int(last.get("bytes", 0)) / 1024,
		]
	return "截图失败：%s" % String(last.get("note", "未知原因"))


func _load_marks() -> void:
	for child: Node in _marks.get_children():
		child.queue_free()
	var marks: Array = mode.call("evidence_list")
	if marks.is_empty():
		_marks.add_child(label("（还没有标记）", MenuStyle.SMALL_SIZE, Palette.MUTED))
		return
	for mark: Dictionary in marks:
		var text := "%s · %s · %s" % [
			String(mark.get("at_iso", "")), String(mark.get("place", "")),
			String(mark.get("note", "")) if not String(mark.get("note", "")).is_empty() else "（没有说明）",
		]
		_marks.add_child(label(text, MenuStyle.SMALL_SIZE, Palette.TEXT))


func _capture() -> void:
	if mode == null:
		return
	var result: Dictionary = mode.call("capture_screenshot", _include_overlay.button_pressed)
	set_footer(String(result.get("note", "")))
	_shot_label.text = _describe_shot(result)


func _mark() -> void:
	if mode == null:
		return
	var result: Dictionary = mode.call("mark_problem", _note.text)
	set_footer(String(result.get("note", "")))
	if bool(result.get("ok", false)) and _note.text.strip_edges().is_empty():
		set_footer("标记已保存（没有写说明）：%s" % String(result.get("folder", "")))
	_note.text = ""
	refresh()
