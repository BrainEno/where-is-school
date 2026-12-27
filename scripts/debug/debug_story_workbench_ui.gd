extends RefCounted
## UI construction helper extracted from `DebugStoryWorkbench` so both scripts stay
## well below the 600-line GDScript quality limit. Uses `Palette.*` tokens exclusively.


static func build_panel(wb: CanvasLayer) -> Dictionary:
	var panel := PanelContainer.new()
	panel.name = "StoryWorkbenchPanel"
	panel.position = Vector2(18, 52)
	panel.custom_minimum_size = Vector2(760, 610)
	panel.clip_contents = true
	var style := MenuStyle.panel_style()
	style.set_content_margin_all(10.0)
	panel.add_theme_stylebox_override(&"panel", style)
	panel.mouse_filter = Control.MOUSE_FILTER_STOP
	wb.add_child(panel)

	var col := VBoxContainer.new()
	col.add_theme_constant_override(&"separation", 5)
	panel.add_child(col)

	var header := HBoxContainer.new()
	col.add_child(header)
	var title := Label.new()
	title.text = "剧情工作台（Story Workbench）"
	title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	title.add_theme_color_override(&"font_color", Palette.DEBUG_TITLE)
	header.add_child(title)
	header.add_child(header_btn("SyncLiveButton", "同步当前句", func() -> void: wb.call("sync_to_live")))
	header.add_child(header_btn("JumpSelectedButton", "跳至此节点", func() -> void: wb.call("jump_to_selected_node")))
	var undo_btn := header_btn("UndoButton", "撤销", func() -> void: wb.call("undo_last"))
	header.add_child(undo_btn)
	header.add_child(header_btn("CloseWorkbenchButton", "关闭", func() -> void: wb.call("set_shown", false)))

	var pick_row := HBoxContainer.new()
	pick_row.add_theme_constant_override(&"separation", 6)
	col.add_child(pick_row)
	var chapter_pick := picker("ChapterPick", 130.0)
	pick_row.add_child(chapter_pick)
	var conv_pick := picker("ConversationPick", 190.0)
	pick_row.add_child(conv_pick)
	var node_pick := picker("NodePick", 260.0)
	node_pick.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	pick_row.add_child(node_pick)

	var meta_label := Label.new()
	meta_label.name = "MetaLabel"
	meta_label.add_theme_font_size_override(&"font_size", 12)
	meta_label.add_theme_color_override(&"font_color", Palette.DEBUG_STRIP)
	col.add_child(meta_label)

	var relations_label := Label.new()
	relations_label.name = "RelationsLabel"
	relations_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	relations_label.add_theme_font_size_override(&"font_size", 11)
	relations_label.add_theme_color_override(&"font_color", Palette.ACCENT)
	col.add_child(relations_label)

	var body_head := HBoxContainer.new()
	col.add_child(body_head)
	var body_lbl := Label.new()
	body_lbl.text = "当前对白（简中主稿）"
	body_lbl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	body_lbl.add_theme_font_size_override(&"font_size", 12)
	body_head.add_child(body_lbl)
	var dirty_label := Label.new()
	dirty_label.name = "DirtyBadge"
	dirty_label.add_theme_font_size_override(&"font_size", 11)
	dirty_label.add_theme_color_override(&"font_color", Palette.LOOK_GREEN)
	body_head.add_child(dirty_label)
	var body_edit := TextEdit.new()
	var save_body_btn := header_btn("SaveBodyButton", "保存并立即应用", func() -> void: wb.call("save_body_text", body_edit.text))
	body_head.add_child(save_body_btn)

	body_edit.name = "BodyEdit"
	body_edit.custom_minimum_size = Vector2(0, 110)
	body_edit.wrap_mode = TextEdit.LINE_WRAPPING_BOUNDARY
	col.add_child(body_edit)

	var ch_lbl := Label.new()
	ch_lbl.text = "选项（即时修改 / 跳转目标 / 增删重排）"
	ch_lbl.add_theme_font_size_override(&"font_size", 12)
	col.add_child(ch_lbl)

	var scroll := ScrollContainer.new()
	scroll.custom_minimum_size = Vector2(0, 150)
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	col.add_child(scroll)
	var choices_box := VBoxContainer.new()
	choices_box.name = "ChoicesBox"
	choices_box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	choices_box.add_theme_constant_override(&"separation", 4)
	scroll.add_child(choices_box)

	var new_choice_row := HBoxContainer.new()
	new_choice_row.add_theme_constant_override(&"separation", 4)
	col.add_child(new_choice_row)
	var new_choice_text := LineEdit.new()
	new_choice_text.name = "NewChoiceText"
	new_choice_text.placeholder_text = "新选项文案…"
	new_choice_text.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	new_choice_row.add_child(new_choice_text)
	var new_choice_target := picker("NewChoiceTarget", 180.0)
	new_choice_row.add_child(new_choice_target)
	var add_choice_btn := header_btn("AddChoiceButton", "新增选项", func() -> void:
		if new_choice_target.item_count == 0:
			return
		var tid := String(new_choice_target.get_item_metadata(new_choice_target.selected))
		if not String(wb.call("add_choice_live", new_choice_text.text, tid)).is_empty():
			new_choice_text.text = ""
	)
	new_choice_row.add_child(add_choice_btn)

	col.add_child(HSeparator.new())
	var status_layers := Label.new()
	status_layers.name = "StatusLayers"
	status_layers.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	status_layers.add_theme_font_size_override(&"font_size", 11)
	status_layers.add_theme_color_override(&"font_color", Palette.TEXT)
	col.add_child(status_layers)

	var export_row := HBoxContainer.new()
	col.add_child(export_row)
	export_row.add_child(header_btn("ExportBundleButton", "一键导出待提交修改包", func() -> void: wb.call("export_commit_bundle")))
	export_row.add_child(header_btn("CopyPatchPathButton", "复制补丁路径", func() -> void: wb.call("_copy_patch_path")))
	var notice_label := Label.new()
	notice_label.name = "WorkbenchNotice"
	notice_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	notice_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	notice_label.add_theme_font_size_override(&"font_size", 11)
	notice_label.add_theme_color_override(&"font_color", Palette.LOOK_GREEN)
	notice_label.text = "就绪"
	export_row.add_child(notice_label)

	return {
		"panel": panel,
		"chapter_pick": chapter_pick,
		"conv_pick": conv_pick,
		"node_pick": node_pick,
		"meta_label": meta_label,
		"relations_label": relations_label,
		"body_edit": body_edit,
		"dirty_label": dirty_label,
		"save_body_btn": save_body_btn,
		"choices_box": choices_box,
		"new_choice_row": new_choice_row,
		"new_choice_text": new_choice_text,
		"new_choice_target": new_choice_target,
		"add_choice_btn": add_choice_btn,
		"status_layers": status_layers,
		"notice_label": notice_label,
		"undo_btn": undo_btn,
	}


static func header_btn(node_name: String, text: String, action: Callable) -> Button:
	var btn := Button.new()
	btn.name = node_name
	btn.text = text
	btn.add_theme_font_size_override(&"font_size", 12)
	btn.pressed.connect(action)
	return btn


static func mini_btn(label: String, action: Callable) -> Button:
	var btn := Button.new()
	btn.text = label
	btn.add_theme_font_size_override(&"font_size", 11)
	btn.pressed.connect(action)
	return btn


static func picker(node_name: String, min_w: float) -> OptionButton:
	var btn := OptionButton.new()
	btn.name = node_name
	btn.custom_minimum_size = Vector2(min_w, 0)
	btn.clip_text = true
	btn.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	btn.add_theme_font_size_override(&"font_size", 12)
	return btn
