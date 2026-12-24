extends RefCounted
## UI layout builders split out of narrative_editor_dock.gd (issue #349).

static func _build_ui(dock: Control) -> void:
	var root = VBoxContainer.new()
	root.name = "Root"
	root.set_anchors_preset(Control.PRESET_FULL_RECT)
	root.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	root.size_flags_vertical = Control.SIZE_EXPAND_FILL
	dock.add_child(root)
	root.add_child(_build_toolbar(dock))
	root.add_child(_build_status_strip(dock))
	root.add_child(_build_guard_banner(dock))
	var columns = HSplitContainer.new()
	columns.name = "Columns"
	columns.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	columns.size_flags_vertical = Control.SIZE_EXPAND_FILL
	root.add_child(columns)
	columns.add_child(_build_list_column(dock))
	columns.add_child(_build_editor_column(dock))
	columns.add_child(_build_structure_column(dock))
	root.add_child(_build_message_area(dock))


static func _build_toolbar(dock: Control) -> Control:
	var bar = HBoxContainer.new()
	bar.name = "Toolbar"
	var kind_label = Label.new()
	kind_label.text = "内容"
	bar.add_child(kind_label)
	dock._kind_picker = OptionButton.new()
	for entry: Dictionary in dock.KIND_ENTRIES:
		dock._kind_picker.add_item(String(entry["label"]))
	dock._kind_picker.item_selected.connect(dock._on_kind_picked)
	bar.add_child(dock._kind_picker)

	dock._chapter_label = Label.new()
	dock._chapter_label.text = "章节"
	bar.add_child(dock._chapter_label)
	dock._chapter_picker = OptionButton.new()
	dock._chapter_picker.custom_minimum_size = Vector2(140, 0)
	dock._chapter_picker.item_selected.connect(dock._on_chapter_picked)
	bar.add_child(dock._chapter_picker)

	dock._reload_button = Button.new()
	dock._reload_button.text = "重新载入"
	dock._reload_button.tooltip_text = "重新读取磁盘上的文件；有未保存的修改时会先问一次"
	dock._reload_button.pressed.connect(dock._on_reload_pressed)
	bar.add_child(dock._reload_button)

	dock._search_box = LineEdit.new()
	dock._search_box.placeholder_text = "搜索节点 ID、说话者或中英文文本"
	dock._search_box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	dock._search_box.custom_minimum_size = Vector2(220, 0)
	dock._search_box.text_changed.connect(dock._on_search_changed)
	bar.add_child(dock._search_box)

	dock._validate_button = Button.new()
	dock._validate_button.text = "校验"
	dock._validate_button.tooltip_text = "按保存的规则检查一遍，不写入任何文件"
	dock._validate_button.pressed.connect(dock._on_validate_pressed)
	bar.add_child(dock._validate_button)

	dock._save_button = Button.new()
	dock._save_button.text = "保存"
	dock._save_button.tooltip_text = "写入英文和简体中文两个文件"
	dock._save_button.disabled = true
	dock._save_button.pressed.connect(dock._on_save_pressed)
	bar.add_child(dock._save_button)

	dock._discard_button = Button.new()
	dock._discard_button.text = "放弃修改"
	dock._discard_button.disabled = true
	dock._discard_button.pressed.connect(dock._on_discard_pressed)
	bar.add_child(dock._discard_button)
	return bar


static func _build_status_strip(dock: Control) -> Control:
	var strip = HBoxContainer.new()
	strip.name = "StatusStrip"
	dock._dirty_label = Label.new()
	dock._dirty_label.text = "没有未保存的修改"
	strip.add_child(dock._dirty_label)
	dock._file_label = Label.new()
	dock._file_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	dock._file_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	dock._file_label.add_theme_font_size_override("font_size", 14)
	strip.add_child(dock._file_label)
	return strip


static func _build_guard_banner(dock: Control) -> Control:
	dock._guard_panel = PanelContainer.new()
	dock._guard_panel.name = "UnsavedChanges"
	dock._guard_panel.visible = false
	var row = HBoxContainer.new()
	dock._guard_label = Label.new()
	dock._guard_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_child(dock._guard_label)
	var save_first = Button.new()
	save_first.text = "保存并继续"
	save_first.pressed.connect(dock._on_guard_save)
	row.add_child(save_first)
	var discard_first = Button.new()
	discard_first.text = "放弃修改并继续"
	discard_first.pressed.connect(dock._on_guard_discard)
	row.add_child(discard_first)
	var cancel = Button.new()
	cancel.text = "取消"
	cancel.pressed.connect(dock._on_guard_cancel)
	row.add_child(cancel)
	dock._guard_panel.add_child(row)
	return dock._guard_panel


static func _build_list_column(dock: Control) -> Control:
	var column = VBoxContainer.new()
	column.name = "Lists"
	column.custom_minimum_size = Vector2(300, 0)
	dock._list_title = Label.new()
	dock._list_title.text = "对话"
	column.add_child(dock._list_title)
	dock._id_list = ItemList.new()
	dock._id_list.size_flags_vertical = Control.SIZE_EXPAND_FILL
	dock._id_list.custom_minimum_size = Vector2(0, 180)
	dock._id_list.item_selected.connect(dock._on_id_picked)
	column.add_child(dock._id_list)
	dock._node_title = Label.new()
	dock._node_title.text = "节点"
	column.add_child(dock._node_title)
	dock._node_list = ItemList.new()
	dock._node_list.size_flags_vertical = Control.SIZE_EXPAND_FILL
	dock._node_list.custom_minimum_size = Vector2(0, 180)
	dock._node_list.item_selected.connect(dock._on_node_picked)
	column.add_child(dock._node_list)
	return column


static func _build_editor_column(dock: Control) -> Control:
	var column = VBoxContainer.new()
	column.name = "Editor"
	column.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	column.size_flags_vertical = Control.SIZE_EXPAND_FILL
	dock._editor_scroll = ScrollContainer.new()
	dock._editor_scroll.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	dock._editor_scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	dock._editor_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	column.add_child(dock._editor_scroll)
	dock._editor_box = VBoxContainer.new()
	dock._editor_box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	dock._editor_scroll.add_child(dock._editor_box)
	return column


static func _build_structure_column(dock: Control) -> Control:
	var column = VBoxContainer.new()
	column.name = "Structure"
	column.custom_minimum_size = Vector2(320, 0)
	var title = Label.new()
	title.text = "结构（只读）"
	column.add_child(title)
	dock._structure_box = TextEdit.new()
	dock._structure_box.editable = false
	dock._structure_box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	dock._structure_box.size_flags_vertical = Control.SIZE_EXPAND_FILL
	dock._structure_box.wrap_mode = TextEdit.LINE_WRAPPING_BOUNDARY
	column.add_child(dock._structure_box)
	return column


static func _build_message_area(dock: Control) -> Control:
	var column = VBoxContainer.new()
	column.name = "Messages"
	dock._status_label = Label.new()
	dock._status_label.text = ""
	column.add_child(dock._status_label)
	dock._status_text = TextEdit.new()
	dock._status_text.editable = false
	dock._status_text.custom_minimum_size = Vector2(0, 92)
	dock._status_text.wrap_mode = TextEdit.LINE_WRAPPING_BOUNDARY
	column.add_child(dock._status_text)
	return column


static func _build_readonly_row(dock: Control, label_text: String, value: String) -> Control:
	var row = HBoxContainer.new()
	var label = Label.new()
	label.text = label_text
	label.custom_minimum_size = Vector2(104, 0)
	row.add_child(label)
	var value_label = Label.new()
	value_label.text = value
	value_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	value_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	row.add_child(value_label)
	return row


static func _build_field_block(dock: Control, field: Dictionary) -> Control:
	var block = VBoxContainer.new()
	var caption = Label.new()
	caption.text = String(field.get("label", ""))
	block.add_child(caption)
	var row = HBoxContainer.new()
	row.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var values: Dictionary = field.get("values", {})
	var focus_taken = false
	for locale: String in dock.store.locales:
		var column = VBoxContainer.new()
		column.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		column.custom_minimum_size = Vector2(220, 0)
		var language = Label.new()
		language.text = "English" if locale == dock.store.reference_locale else "简体中文"
		language.add_theme_font_size_override("font_size", 14)
		column.add_child(language)
		var edit = TextEdit.new()
		edit.text = String(values.get(locale, ""))
		edit.wrap_mode = TextEdit.LINE_WRAPPING_BOUNDARY
		edit.custom_minimum_size = Vector2(0, dock.FIELD_HEIGHT)
		edit.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		edit.text_changed.connect(dock._on_field_changed.bind(field, locale, edit))
		column.add_child(edit)
		if not focus_taken and String(field.get("field_id", "")) == dock._pending_focus:
			edit.grab_focus()
			focus_taken = true
		row.add_child(column)
	block.add_child(row)
	return block


static func _show_model(dock: Control, model: Dictionary) -> void:
	_clear_editor(dock)
	dock._model_state = model
	dock._structure_box.text = String(model.get("structure_text", ""))
	var heading = Label.new()
	heading.text = String(model.get("title", ""))
	heading.add_theme_font_size_override("font_size", 20)
	dock._editor_box.add_child(heading)
	for row: Dictionary in model.get("header", []):
		dock._editor_box.add_child(_build_readonly_row(dock, String(row["label"]), String(row["value"])))
	var fields: Array = model.get("fields", [])
	if fields.is_empty():
		var none = Label.new()
		none.text = "这一条没有可以编辑的文本。"
		dock._editor_box.add_child(none)
		dock._pending_focus = ""
		return
	for field: Dictionary in fields:
		dock._editor_box.add_child(_build_field_block(dock, field))
	dock._pending_focus = ""


static func _clear_editor(dock: Control) -> void:
	dock._model_state = {}
	for child in dock._editor_box.get_children():
		dock._editor_box.remove_child(child)
		child.queue_free()


static func _on_search_changed(dock: Control, query: String) -> void:
	if dock._updating:
		return
	if query.strip_edges().is_empty():
		dock._hits.clear()
		dock._fill_id_list()
		dock._set_status("", false)
		dock._status_text.text = ""
		return
	dock._with_guard(
		func() -> void:
			dock._hits = dock.store.search(query)
			for hit: Dictionary in dock._hits:
				hit["label"] = _hit_label(dock, hit)
			dock._fill_id_list()
			dock._set_status("找到 %d 处。" % dock._hits.size(), false)
	)


static func _hit_label(dock: Control, hit: Dictionary) -> String:
	match dock._kind:
		"dialogue":
			return "%s / %s / %s" % [
				String(hit.get("conversation", "")),
				String(hit.get("node_id", "")),
				String(hit.get("field_id", "")),
			]
		"inspections":
			return "%s / %s" % [
				String(hit.get("inspection_id", "")),
				String(hit.get("field_id", "")),
			]
		_:
			return "%s / %s" % [String(hit.get("ability_id", "")), String(hit.get("field_id", ""))]
