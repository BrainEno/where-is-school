extends ColorRect
## Reusable conflict recovery modal shared by F9 `LiveStoryEditor` and F10
## `DebugStoryWorkbench`. Shows exact per-op diffs, raw journal locations,
## applied-vs-unapplied counts, raw JSON export while blocked, validated safe
## migration, and 2-step confirmed discard without auto-overwriting story data.

signal conflict_resolved(action: String, result: Dictionary)
signal closed

const Conflict := preload("res://scripts/story_editor/draft_conflict.gd")

var _store: RefCounted
var _on_save_as: Callable = Callable()
var _report: Dictionary = {}
var _pending_action := ""

var _panel: PanelContainer
var _title_lbl: Label
var _reason_lbl: Label
var _summary_lbl: Label
var _diff_box: TextEdit
var _feedback_lbl: Label
var _export_btn: Button
var _save_as_btn: Button
var _migrate_btn: Button
var _discard_btn: Button
var _close_btn: Button
var _confirm_bar: PanelContainer
var _confirm_prompt: Label
var _confirm_exec_btn: Button
var _confirm_cancel_btn: Button
var _vp_connected: Viewport = null


func _init() -> void:
	name = "LiveConflictPanel"
	color = Color(Palette.INK, 0.72)
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_STOP
	visible = false


func _ready() -> void:
	_build_ui()
	_vp_connected = get_viewport()
	if _vp_connected != null and not _vp_connected.size_changed.is_connected(_fit_panel):
		_vp_connected.size_changed.connect(_fit_panel)


func _exit_tree() -> void:
	if _vp_connected != null and is_instance_valid(_vp_connected):
		if _vp_connected.size_changed.is_connected(_fit_panel):
			_vp_connected.size_changed.disconnect(_fit_panel)
	_vp_connected = null


func bind_store(store: RefCounted, on_save_as: Callable = Callable()) -> void:
	_store = store
	_on_save_as = on_save_as
	if _save_as_btn != null:
		_save_as_btn.visible = _on_save_as.is_valid()


func open_for_store(store: RefCounted = null, on_save_as: Callable = Callable()) -> void:
	if store != null:
		_store = store
	if on_save_as.is_valid():
		_on_save_as = on_save_as
	_pending_action = ""
	if _confirm_bar != null:
		_confirm_bar.hide()
	if _save_as_btn != null:
		_save_as_btn.visible = _on_save_as.is_valid()
	refresh()
	show()
	_fit_panel()
	if _export_btn != null:
		_export_btn.grab_focus.call_deferred()


func close_panel() -> void:
	_pending_action = ""
	if _confirm_bar != null:
		_confirm_bar.hide()
	if visible:
		hide()
		closed.emit()


func refresh() -> void:
	if _store == null or _summary_lbl == null:
		return
	_report = _store.call("conflict_report")
	var reason := String(_report.get("blocked_reason", ""))
	if reason.is_empty():
		_reason_lbl.text = "当前工作区没有未解决的冲突。"
		_reason_lbl.add_theme_color_override(&"font_color", Palette.LOOK_GREEN)
	else:
		_reason_lbl.text = reason
		_reason_lbl.add_theme_color_override(&"font_color", Palette.WARN)
	var files: Array = _report.get("journal_files", [])
	var files_text := "、".join(files) if not files.is_empty() else "（未找到槽位文件）"
	var buf_parts: Array[String] = []
	if bool(_report.get("has_live_buffer", false)):
		buf_parts.append("F9 未应用输入")
	if bool(_report.get("has_drawer_buffer", false)):
		buf_parts.append("抽屉草稿缓冲")
	var buf_note := "、".join(buf_parts) if not buf_parts.is_empty() else "无"
	_summary_lbl.text = (
		"原草稿目录：%s\n槽位文件：%s\n"
		+ "共 %d 项未应用操作（已应用：%d · 可安全迁移：%d · 冲突：%d） · 已保留缓冲：%s"
	) % [
		String(_report.get("journal_abs_dir", "")),
		files_text,
		int(_report.get("total_ops", 0)),
		int(_report.get("applied_count", 0)),
		int(_report.get("applicable_count", 0)),
		int(_report.get("conflict_count", 0)),
		buf_note,
	]
	_diff_box.text = Conflict.format_diff_text(_report)
	var has_conflict := bool(_report.get("has_conflict", false))
	var migratable := int(_report.get("applicable_count", 0))
	_export_btn.disabled = not bool(_store.call("has_exportable_changes"))
	_save_as_btn.disabled = _export_btn.disabled
	_migrate_btn.disabled = not has_conflict or migratable <= 0
	_migrate_btn.tooltip_text = (
		"仅迁移校验通过的 %d 项，跳过冲突项并自动备份原草稿" % migratable
		if migratable > 0 else "当前没有可通过校验的可迁移操作"
	)
	_discard_btn.disabled = not has_conflict
	if _feedback_lbl.text.is_empty():
		var last_exp := String(_store.get("last_conflict_export_path"))
		if not last_exp.is_empty():
			_set_feedback("最近已导出原冲突草稿：%s" % last_exp, false)


func get_report() -> Dictionary:
	return _report


func export_raw_conflict(custom_path: String = "") -> Dictionary:
	if _store == null:
		return {"ok": false, "error": "工作区未初始化。"}
	var res: Dictionary = _store.call("export_conflict_draft", custom_path)
	if bool(res.get("ok", false)):
		_set_feedback(
			"已导出原冲突草稿（%d 项操作，已重新解析校验）：%s"
			% [int(res.get("op_count", 0)), String(res.get("absolute_path", ""))],
			false
		)
	else:
		_set_feedback(String(res.get("error", "导出失败。")), true)
	return res


func _input(event: InputEvent) -> void:
	if not visible:
		return
	var key := event as InputEventKey
	if key != null and key.pressed and not key.echo and key.keycode == KEY_ESCAPE:
		get_viewport().set_input_as_handled()
		if _confirm_bar != null and _confirm_bar.visible:
			_cancel_confirm()
		else:
			close_panel()


func _request_migrate() -> void:
	var mig := int(_report.get("applicable_count", 0))
	var conf := int(_report.get("conflict_count", 0))
	if mig <= 0:
		_set_feedback("没有可安全迁移的操作；请先导出原草稿后再丢弃。", true)
		return
	_pending_action = "migrate"
	_confirm_prompt.text = (
		"确认执行安全迁移？\n将先自动备份原槽位并导出原冲突 JSON，然后应用 %d 项可迁移操作，跳过 %d 项冲突操作（不会覆盖新剧情）。"
		% [mig, conf]
	)
	_confirm_exec_btn.text = "确认迁移"
	_confirm_bar.show()


func _request_discard() -> void:
	_pending_action = "discard"
	_confirm_prompt.text = (
		"确认丢弃冲突草稿？\n将先自动备份原 draft-*.json 槽位到 conflict_backups/，再解锁编辑（保留已恢复的输入缓冲）。"
	)
	_confirm_exec_btn.text = "确认丢弃并解锁"
	_confirm_bar.show()


func _cancel_confirm() -> void:
	_pending_action = ""
	_confirm_bar.hide()
	_set_feedback("已取消操作，原草稿保持不变。", false)


func _execute_confirm() -> void:
	if _store == null or _pending_action.is_empty():
		return
	var action := _pending_action
	_pending_action = ""
	_confirm_bar.hide()
	var res: Dictionary = (
		_store.call("apply_safe_migration", true) if action == "migrate"
		else _store.call("discard_conflict_draft", true, true)
	)
	if not bool(res.get("ok", false)):
		_set_feedback(String(res.get("error", "操作失败，原草稿未改变。")), true)
		refresh()
		return
	var msg := (
		"安全迁移完成：已应用 %d 项，跳过 %d 项。备份：%s"
		% [int(res.get("migrated_count", 0)), (res.get("skipped_items", []) as Array).size(), String(res.get("backup_dir", ""))]
		if action == "migrate"
		else "已丢弃冲突草稿并解锁编辑。原文件已备份至：%s" % String(res.get("backup_dir", ""))
	)
	_set_feedback(msg, false)
	refresh()
	conflict_resolved.emit(action, res)
	close_panel()


func _set_feedback(text: String, is_warn: bool) -> void:
	if _feedback_lbl != null:
		_feedback_lbl.text = text
		_feedback_lbl.add_theme_color_override(&"font_color", Palette.WARN if is_warn else Palette.LOOK_GREEN)


func _fit_panel() -> void:
	if _panel == null or get_viewport() == null:
		return
	var vp := get_viewport().get_visible_rect().size
	var w := clampf(vp.x - 96.0, 560.0, 860.0)
	var h := clampf(vp.y - 84.0, 440.0, 660.0)
	_panel.custom_minimum_size = Vector2(w, h)
	_panel.size = Vector2(w, h)


func _build_ui() -> void:
	var center := CenterContainer.new()
	center.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	center.mouse_filter = Control.MOUSE_FILTER_STOP
	add_child(center)
	_panel = PanelContainer.new()
	_panel.name = "ConflictDialogPanel"
	_panel.clip_contents = true
	var style := MenuStyle.panel_style()
	style.set_content_margin_all(12.0)
	_panel.add_theme_stylebox_override(&"panel", style)
	_panel.mouse_filter = Control.MOUSE_FILTER_STOP
	center.add_child(_panel)
	var col := VBoxContainer.new()
	col.add_theme_constant_override(&"separation", 7)
	_panel.add_child(col)
	_title_lbl = Label.new()
	_title_lbl.name = "ConflictTitleLabel"
	_title_lbl.text = "旧草稿冲突处理"
	_title_lbl.add_theme_font_size_override(&"font_size", 16)
	_title_lbl.add_theme_color_override(&"font_color", Palette.DEBUG_TITLE)
	col.add_child(_title_lbl)
	_reason_lbl = _wrap_label("ConflictReasonLabel", 13, Palette.WARN)
	col.add_child(_reason_lbl)
	_summary_lbl = _wrap_label("ConflictSummaryLabel", 12, Palette.TEXT)
	col.add_child(_summary_lbl)
	_diff_box = TextEdit.new()
	_diff_box.name = "ConflictDiffBox"
	_diff_box.editable = false
	_diff_box.wrap_mode = TextEdit.LINE_WRAPPING_BOUNDARY
	_diff_box.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_diff_box.add_theme_font_size_override(&"font_size", 12)
	col.add_child(_diff_box)
	_feedback_lbl = _wrap_label("ConflictFeedbackLabel", 12, Palette.LOOK_GREEN)
	col.add_child(_feedback_lbl)
	_confirm_bar = PanelContainer.new()
	_confirm_bar.name = "ConflictConfirmBar"
	var cbar_style := MenuStyle.panel_style()
	cbar_style.set_content_margin_all(8.0)
	_confirm_bar.add_theme_stylebox_override(&"panel", cbar_style)
	_confirm_bar.hide()
	col.add_child(_confirm_bar)
	var c_row := HBoxContainer.new()
	c_row.add_theme_constant_override(&"separation", 8)
	_confirm_bar.add_child(c_row)
	_confirm_prompt = _wrap_label("ConflictConfirmPrompt", 12, Palette.WARN)
	_confirm_prompt.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	c_row.add_child(_confirm_prompt)
	_confirm_exec_btn = _btn("ConfirmConflictActionButton", "确认执行", _execute_confirm)
	_confirm_cancel_btn = _btn("CancelConflictActionButton", "取消", _cancel_confirm)
	c_row.add_child(_confirm_exec_btn)
	c_row.add_child(_confirm_cancel_btn)
	var actions := HFlowContainer.new()
	actions.add_theme_constant_override(&"h_separation", 8)
	actions.add_theme_constant_override(&"v_separation", 6)
	col.add_child(actions)
	_export_btn = _btn("ExportConflictJsonButton", "导出原冲突草稿 (JSON)", func() -> void: export_raw_conflict())
	_save_as_btn = _btn("SaveAsConflictButton", "另存为…", func() -> void:
		if _on_save_as.is_valid():
			_on_save_as.call()
	)
	_save_as_btn.visible = _on_save_as.is_valid()
	_migrate_btn = _btn("MigrateConflictButton", "安全迁移可应用项", _request_migrate)
	_discard_btn = _btn("DiscardConflictButton", "丢弃冲突草稿", _request_discard)
	_close_btn = _btn("CloseConflictPanelButton", "关闭", close_panel)
	actions.add_child(_export_btn)
	actions.add_child(_save_as_btn)
	actions.add_child(_migrate_btn)
	actions.add_child(_discard_btn)
	actions.add_child(_close_btn)


func _wrap_label(node_name: String, font_size: int, tint: Color) -> Label:
	var lbl := Label.new()
	lbl.name = node_name
	lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	lbl.add_theme_font_size_override(&"font_size", font_size)
	lbl.add_theme_color_override(&"font_color", tint)
	return lbl


func _btn(node_name: String, caption: String, action: Callable) -> Button:
	var b := Button.new()
	b.name = node_name
	b.text = caption
	b.custom_minimum_size.y = 32.0
	b.add_theme_font_size_override(&"font_size", 12)
	b.pressed.connect(action)
	return b
