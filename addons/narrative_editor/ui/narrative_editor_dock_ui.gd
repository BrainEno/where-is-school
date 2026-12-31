extends RefCounted
## Typed UI layout builders split out of narrative_editor_dock.gd (issue #349).

const PreviewPanel := preload("res://addons/narrative_editor/ui/narrative_preview_panel.gd")


## Typed widget handles returned by `build_ui()` so the dock never exposes
## untyped private fields to dynamic mutation.
class Widgets extends RefCounted:
	var kind_picker: OptionButton = null
	var chapter_label: Label = null
	var chapter_picker: OptionButton = null
	var search_box: LineEdit = null
	var reload_button: Button = null
	var save_button: Button = null
	var discard_button: Button = null
	var validate_button: Button = null
	var dirty_label: Label = null
	var parity_label: Label = null
	var file_label: Label = null
	var list_title: Label = null
	var id_list: ItemList = null
	var node_title: Label = null
	var node_list: ItemList = null
	var editor_scroll: ScrollContainer = null
	var editor_box: VBoxContainer = null
	var right_tabs: TabContainer = null
	var preview_panel: Control = null
	var structure_box: TextEdit = null
	var guard_panel: PanelContainer = null
	var guard_label: Label = null
	var live_sync_panel: PanelContainer = null
	var live_sync_label: Label = null
	var follow_live_toggle: CheckButton = null
	var status_label: Label = null
	var status_text: TextEdit = null


static func build_ui(
	parent: Control, kind_entries: Array[Dictionary], callbacks: Dictionary
) -> Widgets:
	var w := Widgets.new()
	var root := VBoxContainer.new()
	root.name = "Root"
	root.set_anchors_preset(Control.PRESET_FULL_RECT)
	root.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	root.size_flags_vertical = Control.SIZE_EXPAND_FILL
	parent.add_child(root)
	root.add_child(_build_toolbar(w, kind_entries, callbacks))
	root.add_child(_build_status_strip(w))
	root.add_child(_build_live_sync_banner(w, callbacks))
	root.add_child(_build_guard_banner(w, callbacks))
	var columns := HSplitContainer.new()
	columns.name = "Columns"
	columns.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	columns.size_flags_vertical = Control.SIZE_EXPAND_FILL
	root.add_child(columns)
	columns.add_child(_build_list_column(w, callbacks))
	columns.add_child(_build_editor_column(w))
	columns.add_child(_build_structure_column(w))
	root.add_child(_build_message_area(w))
	return w


static func _build_toolbar(
	w: Widgets, kind_entries: Array[Dictionary], callbacks: Dictionary
) -> Control:
	var bar := HBoxContainer.new()
	bar.name = "Toolbar"
	var kind_label := Label.new()
	kind_label.text = "内容"
	bar.add_child(kind_label)
	w.kind_picker = OptionButton.new()
	for entry: Dictionary in kind_entries:
		w.kind_picker.add_item(String(entry["label"]))
	w.kind_picker.item_selected.connect(callbacks["on_kind_picked"])
	bar.add_child(w.kind_picker)

	w.chapter_label = Label.new()
	w.chapter_label.text = "章节"
	bar.add_child(w.chapter_label)
	w.chapter_picker = OptionButton.new()
	w.chapter_picker.custom_minimum_size = Vector2(140, 0)
	w.chapter_picker.item_selected.connect(callbacks["on_chapter_picked"])
	bar.add_child(w.chapter_picker)

	w.reload_button = Button.new()
	w.reload_button.text = "重新载入"
	w.reload_button.tooltip_text = "重新读取磁盘上的文件；有未保存的修改时会先问一次"
	w.reload_button.pressed.connect(callbacks["on_reload_pressed"])
	bar.add_child(w.reload_button)

	w.search_box = LineEdit.new()
	w.search_box.placeholder_text = "搜索节点 ID、说话者或中英文文本"
	w.search_box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	w.search_box.custom_minimum_size = Vector2(220, 0)
	w.search_box.text_changed.connect(callbacks["on_search_changed"])
	bar.add_child(w.search_box)

	w.validate_button = Button.new()
	w.validate_button.text = "校验"
	w.validate_button.tooltip_text = "按保存的规则检查一遍，不写入任何文件"
	w.validate_button.pressed.connect(callbacks["on_validate_pressed"])
	bar.add_child(w.validate_button)

	w.save_button = Button.new()
	w.save_button.text = "保存"
	w.save_button.tooltip_text = "写入英文和简体中文两个文件"
	w.save_button.disabled = true
	w.save_button.pressed.connect(callbacks["on_save_pressed"])
	bar.add_child(w.save_button)

	w.discard_button = Button.new()
	w.discard_button.text = "放弃修改"
	w.discard_button.disabled = true
	w.discard_button.pressed.connect(callbacks["on_discard_pressed"])
	bar.add_child(w.discard_button)

	w.follow_live_toggle = CheckButton.new()
	w.follow_live_toggle.name = "FollowLiveToggle"
	w.follow_live_toggle.text = "跟随游戏"
	w.follow_live_toggle.tooltip_text = "开启后，运行游戏推进对白或点击对白时自动跳转到对应节点"
	w.follow_live_toggle.button_pressed = true
	if callbacks.has("on_follow_live_toggled"):
		w.follow_live_toggle.toggled.connect(callbacks["on_follow_live_toggled"])
	bar.add_child(w.follow_live_toggle)
	return bar


static func _build_status_strip(w: Widgets) -> Control:
	var strip := HBoxContainer.new()
	strip.name = "StatusStrip"
	strip.add_theme_constant_override(&"separation", 12)
	w.dirty_label = Label.new()
	w.dirty_label.text = "没有未保存的修改"
	strip.add_child(w.dirty_label)
	w.parity_label = Label.new()
	w.parity_label.name = "BilingualParityLabel"
	w.parity_label.text = "双语检查：完整"
	w.parity_label.add_theme_font_size_override("font_size", 13)
	strip.add_child(w.parity_label)
	w.file_label = Label.new()
	w.file_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	w.file_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	w.file_label.add_theme_font_size_override("font_size", 14)
	strip.add_child(w.file_label)
	return strip


static func _build_live_sync_banner(w: Widgets, callbacks: Dictionary) -> Control:
	w.live_sync_panel = PanelContainer.new()
	w.live_sync_panel.name = "LiveSyncBanner"
	w.live_sync_panel.visible = false
	var row := HBoxContainer.new()
	w.live_sync_label = Label.new()
	w.live_sync_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_child(w.live_sync_label)
	var save_jump := Button.new()
	save_jump.name = "LiveSyncSaveJumpButton"
	save_jump.text = "保存并跳转"
	if callbacks.has("on_live_sync_save_jump"):
		save_jump.pressed.connect(callbacks["on_live_sync_save_jump"])
	row.add_child(save_jump)
	var discard_jump := Button.new()
	discard_jump.name = "LiveSyncDiscardJumpButton"
	discard_jump.text = "放弃并跳转"
	if callbacks.has("on_live_sync_discard_jump"):
		discard_jump.pressed.connect(callbacks["on_live_sync_discard_jump"])
	row.add_child(discard_jump)
	var ignore := Button.new()
	ignore.name = "LiveSyncIgnoreButton"
	ignore.text = "忽略"
	if callbacks.has("on_live_sync_ignore"):
		ignore.pressed.connect(callbacks["on_live_sync_ignore"])
	row.add_child(ignore)
	w.live_sync_panel.add_child(row)
	return w.live_sync_panel


static func _build_guard_banner(w: Widgets, callbacks: Dictionary) -> Control:
	w.guard_panel = PanelContainer.new()
	w.guard_panel.name = "UnsavedChanges"
	w.guard_panel.visible = false
	var row := HBoxContainer.new()
	w.guard_label = Label.new()
	w.guard_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_child(w.guard_label)
	var save_first := Button.new()
	save_first.text = "保存并继续"
	save_first.pressed.connect(callbacks["on_guard_save"])
	row.add_child(save_first)
	var discard_first := Button.new()
	discard_first.text = "放弃修改并继续"
	discard_first.pressed.connect(callbacks["on_guard_discard"])
	row.add_child(discard_first)
	var cancel := Button.new()
	cancel.text = "取消"
	cancel.pressed.connect(callbacks["on_guard_cancel"])
	row.add_child(cancel)
	w.guard_panel.add_child(row)
	return w.guard_panel


static func _build_list_column(w: Widgets, callbacks: Dictionary) -> Control:
	var column := VBoxContainer.new()
	column.name = "Lists"
	column.custom_minimum_size = Vector2(300, 0)
	w.list_title = Label.new()
	w.list_title.text = "对话"
	column.add_child(w.list_title)
	w.id_list = ItemList.new()
	w.id_list.size_flags_vertical = Control.SIZE_EXPAND_FILL
	w.id_list.custom_minimum_size = Vector2(0, 180)
	w.id_list.item_selected.connect(callbacks["on_id_picked"])
	column.add_child(w.id_list)
	w.node_title = Label.new()
	w.node_title.text = "节点"
	column.add_child(w.node_title)
	w.node_list = ItemList.new()
	w.node_list.size_flags_vertical = Control.SIZE_EXPAND_FILL
	w.node_list.custom_minimum_size = Vector2(0, 180)
	w.node_list.item_selected.connect(callbacks["on_node_picked"])
	column.add_child(w.node_list)
	return column


static func _build_editor_column(w: Widgets) -> Control:
	var column := VBoxContainer.new()
	column.name = "Editor"
	column.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	column.size_flags_vertical = Control.SIZE_EXPAND_FILL
	w.editor_scroll = ScrollContainer.new()
	w.editor_scroll.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	w.editor_scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	w.editor_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	column.add_child(w.editor_scroll)
	w.editor_box = VBoxContainer.new()
	w.editor_box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	w.editor_scroll.add_child(w.editor_box)
	return column


static func _build_structure_column(w: Widgets) -> Control:
	var column := VBoxContainer.new()
	column.name = "Structure"
	column.custom_minimum_size = Vector2(380, 0)
	column.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	column.size_flags_vertical = Control.SIZE_EXPAND_FILL

	w.right_tabs = TabContainer.new()
	w.right_tabs.name = "RightTabs"
	w.right_tabs.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	w.right_tabs.size_flags_vertical = Control.SIZE_EXPAND_FILL
	column.add_child(w.right_tabs)

	w.preview_panel = PreviewPanel.new()
	w.preview_panel.name = "叙事预览"
	w.right_tabs.add_child(w.preview_panel)

	var structure_tab := VBoxContainer.new()
	structure_tab.name = "结构（只读）"
	structure_tab.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	structure_tab.size_flags_vertical = Control.SIZE_EXPAND_FILL
	w.structure_box = TextEdit.new()
	w.structure_box.editable = false
	w.structure_box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	w.structure_box.size_flags_vertical = Control.SIZE_EXPAND_FILL
	w.structure_box.wrap_mode = TextEdit.LINE_WRAPPING_BOUNDARY
	structure_tab.add_child(w.structure_box)
	w.right_tabs.add_child(structure_tab)
	return column


static func _build_message_area(w: Widgets) -> Control:
	var column := VBoxContainer.new()
	column.name = "Messages"
	w.status_label = Label.new()
	w.status_label.text = ""
	column.add_child(w.status_label)
	w.status_text = TextEdit.new()
	w.status_text.editable = false
	w.status_text.custom_minimum_size = Vector2(0, 92)
	w.status_text.wrap_mode = TextEdit.LINE_WRAPPING_BOUNDARY
	column.add_child(w.status_text)
	return column


static func build_readonly_row(label_text: String, value: String) -> Control:
	var row := HBoxContainer.new()
	var label := Label.new()
	label.text = label_text
	label.custom_minimum_size = Vector2(104, 0)
	row.add_child(label)
	var value_label := Label.new()
	value_label.text = value
	value_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	value_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	row.add_child(value_label)
	return row


static func build_field_block(
	field: Dictionary,
	locales: PackedStringArray,
	reference_locale: String,
	field_height: int,
	pending_focus: String,
	on_field_changed: Callable
) -> Control:
	var block := VBoxContainer.new()
	var caption := Label.new()
	caption.text = String(field.get("label", ""))
	block.add_child(caption)
	var row := HBoxContainer.new()
	row.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var values: Dictionary = field.get("values", {})
	var focus_taken := false
	for locale: String in locales:
		var column := VBoxContainer.new()
		column.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		column.custom_minimum_size = Vector2(220, 0)
		var language := Label.new()
		language.text = "English" if locale == reference_locale else "简体中文"
		language.add_theme_font_size_override("font_size", 14)
		column.add_child(language)
		var edit := TextEdit.new()
		edit.text = String(values.get(locale, ""))
		edit.wrap_mode = TextEdit.LINE_WRAPPING_BOUNDARY
		edit.custom_minimum_size = Vector2(0, field_height)
		edit.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		edit.text_changed.connect(on_field_changed.bind(field, locale, edit))
		column.add_child(edit)
		if not focus_taken and String(field.get("field_id", "")) == pending_focus:
			edit.grab_focus()
			focus_taken = true
		row.add_child(column)
	block.add_child(row)
	return block


static func show_model(
	w: Widgets,
	model: Dictionary,
	locales: PackedStringArray,
	reference_locale: String,
	field_height: int,
	pending_focus: String,
	on_field_changed: Callable
) -> void:
	clear_editor(w)
	w.structure_box.text = String(model.get("structure_text", ""))
	var heading := Label.new()
	heading.text = String(model.get("title", ""))
	heading.add_theme_font_size_override("font_size", 20)
	w.editor_box.add_child(heading)
	for row: Dictionary in model.get("header", []):
		w.editor_box.add_child(build_readonly_row(String(row["label"]), String(row["value"])))
	var fields: Array = model.get("fields", [])
	if fields.is_empty():
		var none := Label.new()
		none.text = "这一条没有可以编辑的文本。"
		w.editor_box.add_child(none)
		return
	for field: Dictionary in fields:
		w.editor_box.add_child(
			build_field_block(
				field, locales, reference_locale, field_height, pending_focus, on_field_changed
			)
		)


static func clear_editor(w: Widgets) -> void:
	for child in w.editor_box.get_children():
		w.editor_box.remove_child(child)
		child.queue_free()


static func hit_label(kind: String, hit: Dictionary) -> String:
	match kind:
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
