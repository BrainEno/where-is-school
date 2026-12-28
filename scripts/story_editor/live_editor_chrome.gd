extends RefCounted
const MobileLayout := preload("res://scripts/ui/mobile_layout.gd")

## The paused editing form's chrome: the toolbar rows, the status line and the inline
## body. Split from `live_editor.gd` for the file-size gate (#395); it knows nothing
## about editing - every action it wires is handed in by the editor as a `Callable`,
## and it hands the built controls back the same way.


const Patch := preload("res://scripts/story_editor/dialogue_patch.gd")


static func build_toolbar(root: Control, actions: Dictionary) -> Dictionary:
	var toolbar := PanelContainer.new()
	toolbar.name = "AuthorBar"
	var style := MenuStyle.panel_style()
	for side in [SIDE_LEFT, SIDE_RIGHT, SIDE_TOP, SIDE_BOTTOM]:
		style.set_content_margin(side, 8.0)
	toolbar.add_theme_stylebox_override(&"panel", style)
	root.add_child(toolbar)
	var column := VBoxContainer.new()
	toolbar.add_child(column)
	var row := HFlowContainer.new()
	column.add_child(row)
	var mark := Label.new()
	mark.text = "现场编辑 · 作者进度"
	mark.add_theme_color_override(&"font_color", MenuStyle.ACCENT)
	row.add_child(mark)
	var buttons: Dictionary[String, Button] = {}
	_button(row, buttons, "EditLine", "编辑对白", actions["EditLine"])
	_button(row, buttons, "PreviousLine", "上一句", actions["PreviousLine"])
	_button(row, buttons, "SimplifiedChinese", "切到简中", actions["SimplifiedChinese"])
	_button(row, buttons, "ResolveConflict", "处理草稿冲突", actions["ResolveConflict"])
	_button(row, buttons, "ExportConflict", "导出原草稿", actions["ExportConflict"])
	_button(row, buttons, "NativeInput", "系统输入法", actions["NativeInput"])
	_button(row, buttons, "ApplyLine", "应用改字", actions["ApplyLine"])
	_button(row, buttons, "KeepLine", "保留输入", actions["KeepLine"])
	_button(row, buttons, "ResumeInput", "继续未应用输入", actions["ResumeInput"])
	_button(row, buttons, "DiscardInput", "放弃输入", actions["DiscardInput"])
	_button(row, buttons, "ExportChapter", "导出整章", actions["ExportChapter"])
	_button(row, buttons, "ContinueGame", "继续游戏", actions["ContinueGame"])
	buttons["ResolveConflict"].add_theme_color_override(&"font_color", Palette.WARN)
	var status := Label.new()
	status.name = "Status"
	status.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	status.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	status.max_lines_visible = 3
	status.add_theme_color_override(&"font_color", MenuStyle.PAGE_TEXT)
	column.add_child(status)
	return {"toolbar": toolbar, "status": status, "buttons": buttons}


static func edit_gate(store: RefCounted, form: Dictionary, address: Dictionary, locale: String) -> Dictionary:
	var blocked_msg := String(store.get("blocked")) if store != null else ""
	var is_blocked := not blocked_msg.is_empty()
	var wrong_locale := locale != Patch.LOCALE
	var disabled := is_blocked or not form.is_empty()
	var reason := ""
	if is_blocked:
		reason = "旧草稿存在冲突，已锁定编辑；请点「处理草稿冲突」查看、导出或恢复。"
	elif not form.is_empty():
		reason = "请先应用、保留或放弃当前输入。"
	var saved: Dictionary = store.get("live_buffer") if store != null and store.get("live_buffer") is Dictionary else {}
	var buf_addr: Dictionary = (saved.get("address") as Dictionary).duplicate(true) if saved.get("address") is Dictionary else {}
	return {
		"blocked": is_blocked,
		"disabled": disabled,
		"reason": reason,
		"wrong_locale": wrong_locale,
		"address": address.duplicate(true),
		"buffer_address": buf_addr,
		"buffer_kind": String(saved.get("kind", "")),
	}


static func apply_toolbar_state(
	buttons: Dictionary, status: Label, store: RefCounted, form: Dictionary, locale: String, note: String
) -> Dictionary:
	var chinese := locale == Patch.LOCALE
	var writing := not form.is_empty()
	var body: bool = form.get("kind") in ["body", "choice_text"]
	var blocked_msg := String(store.get("blocked"))
	var is_blocked := not blocked_msg.is_empty()
	var buffered := not (store.get("live_buffer") as Dictionary).is_empty()
	buttons["SimplifiedChinese"].visible = not chinese and not writing and not is_blocked
	buttons["EditLine"].visible = chinese and not writing
	buttons["EditLine"].disabled = is_blocked
	buttons["EditLine"].tooltip_text = "旧草稿存在冲突，请先处理冲突" if is_blocked else "编辑当前对白"
	buttons["PreviousLine"].visible = chinese and not writing and not is_blocked
	buttons["ResolveConflict"].visible = is_blocked and not writing
	buttons["ExportConflict"].visible = is_blocked and not writing
	buttons["ExportConflict"].disabled = not bool(store.call("has_exportable_changes"))
	buttons["ApplyLine"].visible = body
	buttons["KeepLine"].visible = body
	buttons["NativeInput"].visible = body and OS.has_feature("ios")
	buttons["ResumeInput"].visible = buffered and not writing and not is_blocked
	buttons["DiscardInput"].visible = body or (buffered and not writing and not is_blocked)
	buttons["ExportChapter"].disabled = is_blocked
	buttons["ExportChapter"].tooltip_text = "存在未解决的草稿冲突，请用「导出原草稿」" if is_blocked else "导出当前章双语候选包"
	var text := note
	if text.is_empty():
		if is_blocked:
			text = blocked_msg
		elif chinese:
			text = "双击原对白框改字；选项旁「改选项文字」改选项文案、「接下一轮」接入下一轮对白。"
		else:
			text = "现场只编辑简中主稿。英文保留现有译文，先切到简中再改。"
	status.text = text
	status.tooltip_text = text
	return {"disabled": is_blocked or not chinese or writing, "reason": "旧草稿存在冲突，请先处理冲突。" if is_blocked else ("现场只编辑简中主稿；请先切回简体中文。" if not chinese else ("请先应用、保留或放弃当前输入。" if writing else ""))}


static func build_body(root: Control, text_changed: Callable) -> TextEdit:
	var body := TextEdit.new()
	body.name = "InlineBody"
	body.wrap_mode = TextEdit.LINE_WRAPPING_BOUNDARY
	body.editable = not OS.has_feature("ios")
	body.placeholder_text = "在原对白框内输入正文"
	var style := StyleBoxFlat.new()
	style.bg_color = Color("fff8e8")
	style.border_color = MenuStyle.EMBER
	style.set_border_width_all(1)
	style.set_content_margin_all(5.0)
	for state in [&"normal", &"focus", &"read_only"]:
		body.add_theme_stylebox_override(state, style)
	for state in [&"font_color", &"font_readonly_color", &"caret_color"]:
		body.add_theme_color_override(state, Color("211c2c"))
	body.text_changed.connect(text_changed)
	root.add_child(body)
	body.hide()
	return body


static func format_export_conflict_note(res: Dictionary) -> String:
	if bool(res.get("ok", false)):
		return "已导出原冲突草稿（%d 项操作）：%s" % [int(res.get("op_count", 0)), String(res.get("absolute_path", ""))]
	return String(res.get("error", "导出原冲突草稿失败。"))


static func make_live_theme(base_font: Font) -> Theme:
	var theme := Theme.new()
	theme.default_font = base_font
	theme.default_font_size = 18
	return theme


static func snippet(text: String) -> String:
	var plain := text.replace("\n", " ")
	return plain.left(28) + ("…" if plain.length() > 28 else "")


static func connect_world_signals(ed: Node, panel: DialoguePanel, controller: DialogueController, ui: GameUI, pause: Node, cb: Callable) -> void:
	panel.layout_settled.connect(cb)
	panel.visibility_changed.connect(cb)
	panel.line_shown.connect(cb)
	panel.choices_presented.connect(cb)
	controller.line_presented.connect(cb.unbind(1))
	controller.author_line_refreshed.connect(cb)
	controller.conversation_finished.connect(cb.unbind(1))
	ui.fade.visibility_changed.connect(cb)
	ui.backlog.visibility_changed.connect(cb)
	ui.end_card.visibility_changed.connect(cb)
	ui.check_overlay.visibility_changed.connect(cb)
	if pause != null and pause.has_signal("opened"):
		pause.opened.connect(cb)
		pause.closed.connect(cb)
	ed.get_viewport().size_changed.connect(cb)


static func _button(row: Container, buttons: Dictionary, id: String, text: String, action: Callable) -> void:
	var button := Button.new()
	button.name = id
	button.text = text
	button.custom_minimum_size.y = 34.0
	button.pressed.connect(action)
	row.add_child(button)
	buttons[id] = button
	if MobileLayout.enabled:
		MobileLayout.enlarge(button)
