extends "res://scripts/debug/pages/debug_page_base.gd"
## The terminology editor: see every name the game shows, retitle one, and know it is live.
##
## This page edits **both** real data sets through one draft: `data/locale/<locale>.json`'s
## `strings` (via `L10n.override`) and each chapter's inspection `title`/`prompt` (via
## `InspectionLibrary.override`). The edit is *live* the moment it is saved - the next line of
## dialogue and the next inspection prompt render it - because the whole point of a terminology
## tool is answering "would this read better?" while looking at the scene it appears in.
##
## The three things a page like this gets wrong, and how each is handled:
##
## * **The shipped files.** They are never written. `GlossaryEditor` publishes through the
##   libraries' override seams and keeps the draft in `user://dev/glossary/`; the tables on disk
##   stay byte-identical, which `tests/glossary_editor_test.gd` asserts after every operation.
## * **A save that fails.** `set_text()` rolls the live text back to what it was, so the panel
##   never shows a name the game is not using.
## * **An edit nobody asked for.** Nothing saves on typing; the field saves on Enter or the save
##   button, and a rejection is shown beside the field as the reason, not a modal.
##
## Reference lines are printed under the field ("used by 4 dialogue lines, 1 scene"), from
## `GlossaryEditor.references()`, so renaming a room can be judged by what still says its old
## name.

const GlossaryEditor := preload("res://scripts/debug/glossary_editor.gd")
const L10n := preload("res://scripts/i18n/l10n.gd")
const MAX_ROWS := 200

var _editor: GlossaryEditor = null
var _filter: LineEdit
var _list: VBoxContainer
var _detail: VBoxContainer
var _summary: Label
var _rows: Array[Dictionary] = []
var _selected := ""
var _only_edited := false
var _locale_box: OptionButton


func _build() -> void:
	set_header("术语表")
	var row := row()
	_filter = field("筛选：key / 当前文字")
	_filter.name = "Filter"
	_filter.text_changed.connect(func(_text: String) -> void: _fill_list())
	row.add_child(_filter)
	_locale_box = OptionButton.new()
	_locale_box.name = "Locale"
	for locale: String in L10n.locales:
		_locale_box.add_item(locale)
	_locale_box.selected = maxi(L10n.locales.find(L10n.current), 0)
	_locale_box.item_selected.connect(func(_index: int) -> void:
		_fill_list()
		_show_detail())
	row.add_child(_locale_box)
	var edited := CheckBox.new()
	edited.text = "只看改过的"
	edited.add_theme_color_override(&"font_color", Palette.MUTED)
	edited.toggled.connect(func(on: bool) -> void:
		_only_edited = on
		_fill_list())
	row.add_child(edited)
	row.add_child(button("全部还原", func() -> void: _revert()))
	body().add_child(row)
	_summary = label("", MenuStyle.SMALL_SIZE, Palette.MUTED)
	body().add_child(_summary)
	var split := HSplitContainer.new()
	split.custom_minimum_size.y = 220.0
	split.size_flags_vertical = Control.SIZE_EXPAND_FILL
	body().add_child(split)
	var scroll := ScrollContainer.new()
	scroll.custom_minimum_size.x = 300.0
	split.add_child(scroll)
	_list = VBoxContainer.new()
	_list.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scroll.add_child(_list)
	var detail_scroll := ScrollContainer.new()
	detail_scroll.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	split.add_child(detail_scroll)
	_detail = VBoxContainer.new()
	_detail.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	detail_scroll.add_child(_detail)


func page_entered() -> void:
	if _editor == null:
		_editor = mode.call("glossary")
	refresh()


func refresh() -> void:
	if _editor == null:
		return
	var audit: Dictionary = _editor.call("audit")
	_summary.text = "%d 个 key · 改了 %d 个 · 没被用到 %d 个" % [
		int(audit.get("total", 0)), _editor.call("edited_keys").size(),
		(audit.get("unused", []) as Array).size(),
	]
	set_footer("只改运行里的显示，不写 data/；草稿在 %s。" % String(_editor.call("draft_path")))
	_rows = _editor.call("entries", _current_locale())
	_fill_list()
	_show_detail()


func _current_locale() -> String:
	return L10n.locales[_locale_box.selected]


func _fill_list() -> void:
	if _editor == null:
		return
	for child: Node in _list.get_children():
		child.queue_free()
	var needle := _filter.text.strip_edges().to_lower()
	var shown := 0
	for entry: Dictionary in _rows:
		if _only_edited and not bool(entry.get("edited", false)):
			continue
		var key := String(entry.get("key", ""))
		var text_value := String(entry.get("shown", ""))
		if not needle.is_empty() and needle not in key.to_lower() and needle not in text_value.to_lower():
			continue
		if shown >= MAX_ROWS:
			_list.add_child(label("（还有更多，请缩小筛选）", MenuStyle.SMALL_SIZE, Palette.MUTED))
			break
		var button_row := button(text_value if not text_value.is_empty() else key, func() -> void:
			_selected = key
			_show_detail())
		button_row.alignment = HORIZONTAL_ALIGNMENT_LEFT
		button_row.add_theme_color_override(
			&"font_color", Palette.EMBER if bool(entry.get("edited", false)) else Palette.TEXT
		)
		_list.add_child(button_row)
		shown += 1
	if shown == 0:
		_list.add_child(label("（没有匹配的条目）", MenuStyle.SMALL_SIZE, Palette.MUTED))


func _show_detail() -> void:
	for child: Node in _detail.get_children():
		child.queue_free()
	if _selected.is_empty():
		_detail.add_child(label("选一个条目来改它的名字。", MenuStyle.SMALL_SIZE, Palette.MUTED))
		return
	var locale := _current_locale()
	var key := _selected
	var shown: String = _editor.call("text", key, locale)
	var shipped: String = _editor.call("shipped", key, locale)
	_detail.add_child(label(key, MenuStyle.SMALL_SIZE, Palette.MUTED))
	_detail.add_child(label("现在显示：%s" % shown, MenuStyle.SMALL_SIZE, Palette.PAPER))
	if shown != shipped:
		_detail.add_child(label("原本是：%s" % shipped, MenuStyle.SMALL_SIZE, Palette.MUTED))
	var edit := field("新的 %s 文字" % locale)
	edit.name = "Edit"
	edit.text = shown
	var problem := label("", MenuStyle.SMALL_SIZE, Palette.WARN)
	var save := button("保存到草稿", func() -> void: _save(key, locale, edit.text, problem))
	edit.text_submitted.connect(func(text_value: String) -> void: _save(key, locale, text_value, problem))
	var row_box := row()
	row_box.add_child(save)
	row_box.add_child(button("还原这一条", func() -> void: _restore(key, locale)))
	_detail.add_child(edit)
	_detail.add_child(row_box)
	_detail.add_child(problem)
	var refs: Array = _editor.call("references", key)
	_detail.add_child(label(
		"用在哪里：%s" % ("、".join(refs) if not refs.is_empty() else "没有找到引用"),
		MenuStyle.SMALL_SIZE, Palette.MUTED
	))


func _save(key: String, locale: String, value: String, problem: Label) -> void:
	var result := int(_editor.call("set_text", key, locale, value))
	if result == OK:
		problem.text = ""
		problem.add_theme_color_override(&"font_color", Palette.LOOK_GREEN)
		problem.text = "已生效。"
	else:
		problem.add_theme_color_override(&"font_color", Palette.WARN)
		problem.text = "没有保存：%s" % String(_editor.get("draft_error", ""))
	refresh()


func _restore(key: String, locale: String) -> void:
	_editor.call("restore", key, locale)
	refresh()


func _revert() -> void:
	if _editor.call("revert_all"):
		set_footer("所有改动已撤销，草稿已删除。")
	else:
		set_footer("撤销了，但草稿文件没删掉（它已经不再生效）。")
	refresh()
