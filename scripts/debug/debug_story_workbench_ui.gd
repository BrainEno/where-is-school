extends RefCounted
## UI construction helper extracted from `DebugStoryWorkbench` so both scripts stay
## well below the 600-line GDScript quality limit. Uses `Palette.*` tokens exclusively.

const Patch := preload("res://scripts/story_editor/dialogue_patch.gd")
const Bundle := preload("res://scripts/debug/workbench_patch_bundle.gd")


static func build_panel(wb: CanvasLayer) -> Dictionary:
	var panel := PanelContainer.new()
	panel.name = "StoryWorkbenchPanel"
	panel.position = Vector2(16, 48)
	panel.custom_minimum_size = Vector2(760, 580)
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
	header.add_child(header_btn("CloseWorkbenchButton", "关闭", func() -> void: wb.call("request_close")))

	var conflict_banner := PanelContainer.new()
	conflict_banner.name = "ConflictBanner"
	var cb_style := MenuStyle.panel_style()
	cb_style.set_content_margin_all(6.0)
	conflict_banner.add_theme_stylebox_override(&"panel", cb_style)
	conflict_banner.hide()
	col.add_child(conflict_banner)
	var cb_row := HBoxContainer.new()
	cb_row.add_theme_constant_override(&"separation", 6)
	conflict_banner.add_child(cb_row)
	var conflict_label := Label.new()
	conflict_label.name = "WorkbenchConflictLabel"
	conflict_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	conflict_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	conflict_label.add_theme_font_size_override(&"font_size", 11)
	conflict_label.add_theme_color_override(&"font_color", Palette.WARN)
	cb_row.add_child(conflict_label)
	var resolve_conflict_btn := header_btn("WorkbenchResolveConflictButton", "处理草稿冲突", func() -> void: wb.call("open_conflict_recovery"))
	resolve_conflict_btn.add_theme_color_override(&"font_color", Palette.WARN)
	cb_row.add_child(resolve_conflict_btn)

	var pick_row := HBoxContainer.new()
	pick_row.add_theme_constant_override(&"separation", 6)
	col.add_child(pick_row)
	var chapter_pick := picker("ChapterPick", 110.0)
	pick_row.add_child(chapter_pick)
	var conv_pick := picker("ConversationPick", 150.0)
	pick_row.add_child(conv_pick)
	var node_pick := picker("NodePick", 180.0)
	node_pick.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	pick_row.add_child(node_pick)

	var search_row := HBoxContainer.new()
	search_row.add_theme_constant_override(&"separation", 4)
	col.add_child(search_row)
	var search_input := LineEdit.new()
	search_input.name = "WorkbenchSearchInput"
	search_input.placeholder_text = "搜索节点 ID / 对白 / 选项 / 说话人…"
	search_input.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	search_input.add_theme_font_size_override(&"font_size", 12)
	search_input.text_changed.connect(func(q: String) -> void: wb.call("search_story", q))
	search_row.add_child(search_input)
	search_row.add_child(header_btn("WorkbenchSearchClearButton", "清除", func() -> void:
		search_input.text = ""
		wb.call("search_story", "")
	))
	var search_results := ItemList.new()
	search_results.name = "WorkbenchSearchResults"
	search_results.custom_minimum_size = Vector2(0, 82)
	search_results.add_theme_font_size_override(&"font_size", 11)
	search_results.hide()
	search_results.item_selected.connect(func(idx: int) -> void: wb.call("_on_search_result_selected", idx))
	col.add_child(search_results)

	var meta_label := Label.new()
	meta_label.name = "MetaLabel"
	meta_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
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
	body_head.add_theme_constant_override(&"separation", 6)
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
	var save_all_btn := header_btn("SaveAllButton", "保存全部", func() -> void: wb.call("save_all_dirty"))
	save_all_btn.disabled = true
	body_head.add_child(save_all_btn)
	var save_body_btn := header_btn("SaveBodyButton", "保存并立即应用", func() -> void: wb.call("save_body_text", body_edit.text))
	body_head.add_child(save_body_btn)

	body_edit.name = "BodyEdit"
	body_edit.custom_minimum_size = Vector2(0, 88)
	body_edit.wrap_mode = TextEdit.LINE_WRAPPING_BOUNDARY
	col.add_child(body_edit)

	var ch_lbl := Label.new()
	ch_lbl.text = "选项（即时修改 / 跳转目标 / 增删重排）"
	ch_lbl.add_theme_font_size_override(&"font_size", 12)
	col.add_child(ch_lbl)

	var scroll := ScrollContainer.new()
	scroll.name = "ChoicesScroll"
	scroll.custom_minimum_size = Vector2(0, 116)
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

	var confirm := build_confirm_overlay(wb)
	return {
		"panel": panel,
		"conflict_banner": conflict_banner,
		"conflict_label": conflict_label,
		"resolve_conflict_btn": resolve_conflict_btn,
		"chapter_pick": chapter_pick,
		"conv_pick": conv_pick,
		"node_pick": node_pick,
		"search_input": search_input,
		"search_results": search_results,
		"meta_label": meta_label,
		"relations_label": relations_label,
		"body_edit": body_edit,
		"dirty_label": dirty_label,
		"save_all_btn": save_all_btn,
		"save_body_btn": save_body_btn,
		"choices_box": choices_box,
		"new_choice_row": new_choice_row,
		"new_choice_text": new_choice_text,
		"new_choice_target": new_choice_target,
		"add_choice_btn": add_choice_btn,
		"status_layers": status_layers,
		"notice_label": notice_label,
		"undo_btn": undo_btn,
		"confirm_overlay": confirm["overlay"],
		"confirm_panel": confirm["panel"],
		"confirm_title": confirm["title"],
		"confirm_message": confirm["message"],
		"confirm_save_btn": confirm["save_btn"],
		"confirm_discard_btn": confirm["discard_btn"],
		"confirm_cancel_btn": confirm["cancel_btn"],
	}


## Fits the workbench panel cleanly beside the right-hand DebugPanel at 1280x720 and 1600x900.
static func fit_panel_to_viewport(panel: PanelContainer, viewport_size: Vector2) -> void:
	if panel == null:
		return
	var safe_w := minf(780.0, maxf(620.0, viewport_size.x - 420.0))
	var safe_h := clampf(viewport_size.y - 68.0, 480.0, 660.0)
	var top := 44.0 if viewport_size.y <= 760.0 else 52.0
	panel.position = Vector2(16.0, top)
	panel.custom_minimum_size = Vector2(safe_w, safe_h)
	panel.size = Vector2(safe_w, safe_h)


static func build_confirm_overlay(wb: CanvasLayer) -> Dictionary:
	var overlay := ColorRect.new()
	overlay.name = "UnsavedConfirmOverlay"
	overlay.color = Color(Palette.INK, 0.72)
	overlay.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	overlay.mouse_filter = Control.MOUSE_FILTER_STOP
	overlay.visible = false
	wb.add_child(overlay)

	var center := CenterContainer.new()
	center.name = "ConfirmCenter"
	center.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	center.mouse_filter = Control.MOUSE_FILTER_STOP
	overlay.add_child(center)

	var panel := PanelContainer.new()
	panel.name = "UnsavedConfirmPanel"
	panel.custom_minimum_size = Vector2(460, 0)
	panel.clip_contents = true
	var style := MenuStyle.panel_style()
	style.set_content_margin_all(14.0)
	panel.add_theme_stylebox_override(&"panel", style)
	panel.mouse_filter = Control.MOUSE_FILTER_STOP
	center.add_child(panel)

	var col := VBoxContainer.new()
	col.add_theme_constant_override(&"separation", 10)
	panel.add_child(col)

	var title := Label.new()
	title.name = "ConfirmTitleLabel"
	title.text = "存在未保存的剧情修改"
	title.add_theme_font_size_override(&"font_size", 14)
	title.add_theme_color_override(&"font_color", Palette.DEBUG_TITLE)
	col.add_child(title)

	var message := Label.new()
	message.name = "ConfirmMessageLabel"
	message.custom_minimum_size = Vector2(432, 0)
	message.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	message.add_theme_font_size_override(&"font_size", 12)
	message.add_theme_color_override(&"font_color", Palette.TEXT)
	col.add_child(message)

	var btn_row := HBoxContainer.new()
	btn_row.add_theme_constant_override(&"separation", 8)
	btn_row.alignment = BoxContainer.ALIGNMENT_END
	col.add_child(btn_row)

	var save_btn := header_btn("ConfirmSaveButton", "保存并继续", func() -> void: wb.call("_on_confirm_save"))
	var discard_btn := header_btn("ConfirmDiscardButton", "放弃修改并继续", func() -> void: wb.call("_on_confirm_discard"))
	var cancel_btn := header_btn("ConfirmCancelButton", "取消", func() -> void: wb.call("_on_confirm_cancel"))
	btn_row.add_child(save_btn)
	btn_row.add_child(discard_btn)
	btn_row.add_child(cancel_btn)

	return {
		"overlay": overlay,
		"panel": panel,
		"title": title,
		"message": message,
		"save_btn": save_btn,
		"discard_btn": discard_btn,
		"cancel_btn": cancel_btn,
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
	btn.fit_to_longest_item = false
	btn.clip_text = true
	btn.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	btn.add_theme_font_size_override(&"font_size", 12)
	return btn


static func select_option_meta(btn: OptionButton, want: String) -> void:
	for i in btn.item_count:
		if String(btn.get_item_metadata(i)) == want:
			btn.select(i)
			return
	if btn.item_count > 0:
		btn.select(0)


static func populate_chapters(
	chapter_pick: OptionButton, store: RefCounted, current_chapter: String
) -> String:
	chapter_pick.clear()
	var chapters: Array = store.call("chapter_ids")
	for ch: Variant in chapters:
		chapter_pick.add_item(String(ch))
		chapter_pick.set_item_metadata(chapter_pick.item_count - 1, String(ch))
	var chosen := current_chapter
	if chosen not in chapters and not chapters.is_empty():
		chosen = String(chapters[0])
	select_option_meta(chapter_pick, chosen)
	return chosen


static func populate_conv_and_nodes(
	conv_pick: OptionButton,
	node_pick: OptionButton,
	store: RefCounted,
	chapter: String,
	current_conv: String,
	current_node: String
) -> Dictionary:
	conv_pick.clear()
	var convs: Array = store.call("conversation_ids", chapter)
	for c: Variant in convs:
		conv_pick.add_item(String(c))
		conv_pick.set_item_metadata(conv_pick.item_count - 1, String(c))
	var conv := current_conv
	if conv not in convs:
		conv = String(convs[0]) if not convs.is_empty() else ""
	select_option_meta(conv_pick, conv)
	node_pick.clear()
	var rows: Array = store.call("nodes_for", chapter, conv)
	for i in rows.size():
		var row: Dictionary = rows[i]
		var nid := String(row.get("id", ""))
		var snip := String(row.get("text", "")).replace("\n", " ").left(20)
		node_pick.add_item("%d. %s · %s" % [i + 1, nid, snip])
		node_pick.set_item_metadata(node_pick.item_count - 1, nid)
	var node := current_node
	if Patch.find_record(rows, node).is_empty():
		node = String(rows[0].get("id", "")) if not rows.is_empty() else ""
	select_option_meta(node_pick, node)
	return {"conversation": conv, "node": node}


static func rebuild_choices(
	wb: CanvasLayer,
	choices_box: VBoxContainer,
	cur: Dictionary,
	new_choice_row: Control,
	new_choice_target: OptionButton,
	add_choice_btn: Button,
	store: RefCounted,
	chapter: String,
	conv: String,
	node: String,
	on_changed: Callable
) -> Dictionary:
	for child in choices_box.get_children():
		child.free()
	var editors: Dictionary = {}
	var originals: Dictionary = {}
	var order: Array[String] = []
	var tags: Dictionary = {}
	var choices: Array = Patch.choices_at(cur)
	var can_struct := bool(Patch.can_add_choice(cur))
	if choices.is_empty():
		var empty := Label.new()
		empty.text = "当前节点没有选项。"
		empty.add_theme_font_size_override(&"font_size", 12)
		empty.add_theme_color_override(&"font_color", Palette.MUTED)
		choices_box.add_child(empty)
	for i in choices.size():
		var opt: Dictionary = choices[i]
		var cid := String(opt.get("id", ""))
		var target := String(opt.get("next", ""))
		var base_text := String(opt.get("text", ""))
		var row := HBoxContainer.new()
		row.add_theme_constant_override(&"separation", 4)
		var tag := Label.new()
		var base_tag := "[%d] %s → %s" % [i, cid, target if not target.is_empty() else "结束"]
		tag.text = base_tag
		tag.set_meta(&"base_text", base_tag)
		tag.custom_minimum_size = Vector2(180, 0)
		tag.add_theme_font_size_override(&"font_size", 11)
		tag.add_theme_color_override(&"font_color", Palette.ACCENT)
		row.add_child(tag)
		var edit := LineEdit.new()
		edit.name = "ChoiceText_%s" % cid
		edit.text = base_text
		edit.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		edit.text_changed.connect(func(_t: String) -> void: on_changed.call())
		row.add_child(edit)
		editors[cid] = edit
		originals[cid] = base_text
		order.append(cid)
		tags[cid] = tag
		row.add_child(mini_btn("存", func() -> void: wb.call("save_choice_text", cid, edit.text)))
		var jump_btn := mini_btn("跳转", func() -> void: wb.call("jump_to_choice_target", cid))
		jump_btn.disabled = target.is_empty()
		row.add_child(jump_btn)
		var up_btn := mini_btn("↑", func() -> void: wb.call("move_choice_live", cid, -1))
		up_btn.disabled = not can_struct or i == 0
		row.add_child(up_btn)
		var dn_btn := mini_btn("↓", func() -> void: wb.call("move_choice_live", cid, 1))
		dn_btn.disabled = not can_struct or i >= choices.size() - 1
		row.add_child(dn_btn)
		var del_btn := mini_btn("删", func() -> void: wb.call("delete_choice_live", cid))
		del_btn.disabled = not can_struct or choices.size() <= 1
		row.add_child(del_btn)
		choices_box.add_child(row)
	new_choice_row.visible = can_struct
	if can_struct:
		new_choice_target.clear()
		var targets: Array = store.call("choice_targets", chapter, conv, node)
		for t: Dictionary in targets:
			var tid := String(t.get("id", ""))
			new_choice_target.add_item("%s · %s" % [tid, String(t.get("text", "")).replace("\n", " ").left(18)])
			new_choice_target.set_item_metadata(new_choice_target.item_count - 1, tid)
		add_choice_btn.disabled = targets.is_empty()
	return {"editors": editors, "originals": originals, "order": order, "tags": tags}


static func update_dirty_badges(
	dirty_fields: Array[Dictionary],
	dirty_label: Label,
	save_all_btn: Button,
	is_saving: bool,
	choice_tags: Dictionary
) -> void:
	var dirty_keys: Dictionary = {}
	for f: Dictionary in dirty_fields:
		dirty_keys[String(f.get("key", ""))] = true
	if dirty_label != null:
		dirty_label.text = "已同步运行时" if dirty_fields.is_empty() else ("未保存修改（%d 项）" % dirty_fields.size())
		dirty_label.add_theme_color_override(&"font_color", Palette.WARN if not dirty_fields.is_empty() else Palette.LOOK_GREEN)
	if save_all_btn != null:
		save_all_btn.disabled = dirty_fields.is_empty() or is_saving
	for key: Variant in choice_tags.keys():
		var cid := String(key)
		var tag := choice_tags[cid] as Label
		if tag == null or not is_instance_valid(tag):
			continue
		var base_tag := String(tag.get_meta(&"base_text", tag.text))
		var is_dirty := dirty_keys.has("choice:" + cid)
		tag.text = ("* " + base_tag) if is_dirty else base_tag
		tag.tooltip_text = base_tag + ("（未保存）" if is_dirty else "")
		tag.add_theme_color_override(&"font_color", Palette.WARN if is_dirty else Palette.ACCENT)


static func show_confirm_modal(ui: Dictionary, message: String, is_undo: bool) -> void:
	(ui["confirm_title"] as Label).text = "存在未保存的剧情修改"
	(ui["confirm_message"] as Label).text = message
	(ui["confirm_save_btn"] as Button).text = "先保存（不撤销）" if is_undo else "保存并继续"
	(ui["confirm_discard_btn"] as Button).text = "放弃修改并撤销" if is_undo else "放弃修改并继续"
	(ui["confirm_overlay"] as ColorRect).visible = true


static func set_notice(ui: Dictionary, text: String, is_warn: bool = false) -> void:
	var lbl := ui.get("notice_label") as Label
	if lbl != null:
		lbl.text = text
		lbl.add_theme_color_override(&"font_color", Palette.WARN if is_warn else Palette.LOOK_GREEN)


static func copy_patch_path(ui: Dictionary, last_patch_path: String) -> void:
	if last_patch_path.is_empty():
		set_notice(ui, "尚未生成补丁文件；先保存一次修改。", false)
	elif DisplayServer.get_name() == "headless":
		set_notice(ui, "无剪贴板（headless）：%s" % last_patch_path, false)
	else:
		DisplayServer.clipboard_set(last_patch_path)
		set_notice(ui, "已复制：%s" % last_patch_path, false)


static func wire_picker_signals(wb: CanvasLayer, ui: Dictionary) -> void:
	(ui["chapter_pick"] as OptionButton).item_selected.connect(func(idx: int) -> void: wb.call("_on_picker_selected", "chapter", idx))
	(ui["conv_pick"] as OptionButton).item_selected.connect(func(idx: int) -> void: wb.call("_on_picker_selected", "conversation", idx))
	(ui["node_pick"] as OptionButton).item_selected.connect(func(idx: int) -> void: wb.call("_on_picker_selected", "node", idx))
	(ui["body_edit"] as TextEdit).text_changed.connect(func() -> void: wb.call("_update_dirty_indicators"))
	(ui["new_choice_text"] as LineEdit).text_changed.connect(func(_t: String) -> void: wb.call("_update_dirty_indicators"))
