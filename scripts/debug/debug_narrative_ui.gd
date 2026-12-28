extends RefCounted
## Static UI construction and formatting helper extracted from `DebugNarrative`
## so every script under `scripts/debug/` stays cohesive and well below the
## 600-line GDScript limit. Uses `Palette.*` tokens exclusively.


static func build_shell(owner: CanvasLayer, graph_tab: Control) -> Dictionary:
	var panel := PanelContainer.new()
	panel.name = "NarrativeDebuggerPanel"
	panel.position = Vector2(16.0, 48.0)
	panel.custom_minimum_size = Vector2(640.0, 500.0)
	panel.clip_contents = true
	var style := MenuStyle.panel_style()
	style.set_content_margin_all(8.0)
	panel.add_theme_stylebox_override(&"panel", style)
	panel.mouse_filter = Control.MOUSE_FILTER_STOP
	owner.add_child(panel)

	var root := VBoxContainer.new()
	root.add_theme_constant_override(&"separation", 5)
	panel.add_child(root)

	var header := HBoxContainer.new()
	root.add_child(header)
	var title := Label.new()
	title.text = "叙事系统调试器（Narrative Debugger 2.0）"
	title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	title.add_theme_font_size_override(&"font_size", 14)
	title.add_theme_color_override(&"font_color", Palette.DEBUG_TITLE)
	header.add_child(title)
	header.add_child(_btn("RefreshNarrativeDebug", "刷新", func() -> void: owner.call("refresh")))
	header.add_child(_btn("CloseNarrativeDebug", "关闭", func() -> void: owner.call("set_shown", false)))

	var tabs := TabContainer.new()
	tabs.name = "NarrativeDebuggerTabs"
	tabs.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	tabs.size_flags_vertical = Control.SIZE_EXPAND_FILL
	tabs.add_theme_font_size_override(&"font_size", 12)
	root.add_child(tabs)
	tabs.add_child(graph_tab)

	var inspect := _build_inspect_tab(owner, tabs)
	var sandbox := _build_sandbox_tab(owner, tabs)

	var status_label := Label.new()
	status_label.name = "NarrativeDebugStatus"
	status_label.text = "就绪"
	status_label.add_theme_font_size_override(&"font_size", 11)
	status_label.add_theme_color_override(&"font_color", Palette.DEBUG_STRIP)
	root.add_child(status_label)

	var out := {
		"panel": panel, "tabs": tabs, "status_label": status_label,
		"stream_list": inspect["stream_list"], "detail_box": inspect["detail_box"],
	}
	for k: String in sandbox.keys():
		out[k] = sandbox[k]
	return out


static func fit_panel_to_viewport(panel: PanelContainer, viewport_size: Vector2) -> void:
	if panel == null:
		return
	var safe_w := minf(1140.0, maxf(660.0, viewport_size.x - 420.0))
	var safe_h := clampf(viewport_size.y - 68.0, 500.0, 816.0)
	var top := 44.0 if viewport_size.y <= 760.0 else 52.0
	panel.anchor_left = 0.0
	panel.anchor_top = 0.0
	panel.anchor_right = 0.0
	panel.anchor_bottom = 0.0
	panel.position = Vector2(16.0, top)
	panel.custom_minimum_size = Vector2(safe_w, safe_h)
	panel.size = Vector2(safe_w, safe_h)
	panel.call_deferred(&"reset_size")
	panel.call_deferred(&"set_size", Vector2(safe_w, safe_h))


static func clipped_option(node_name: String, min_w: float) -> OptionButton:
	var btn := OptionButton.new()
	btn.name = node_name
	btn.custom_minimum_size = Vector2(min_w, 0)
	btn.fit_to_longest_item = false
	btn.clip_text = true
	btn.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	btn.add_theme_font_size_override(&"font_size", 12)
	return btn


static func format_audit_summary(report: Dictionary) -> String:
	var lines: Array[String] = [
		"已审计对话：%d 组" % int(report.get("conversations", 0)),
		"不可达节点：%d 个" % (report.get("unreachable", []) as Array).size(),
		"断链目标：%d 处" % (report.get("broken_links", []) as Array).size(),
		"循环提示：%d 处（非错误）" % (report.get("cycles", []) as Array).size(),
	]
	for item: Variant in report.get("broken_links", []):
		lines.append("  [断链] " + String(item))
	for item: Variant in report.get("unreachable", []):
		lines.append("  [不可达] " + String(item))
	for item: Variant in report.get("cycles", []):
		lines.append("  [循环提示] " + String(item))
	return "\n".join(lines)


static func _build_inspect_tab(owner: CanvasLayer, tabs: TabContainer) -> Dictionary:
	var tab := VBoxContainer.new()
	tab.name = "叙事流与节点（只读）"
	tab.add_theme_constant_override(&"separation", 5)
	tabs.add_child(tab)
	var stream_list := ItemList.new()
	stream_list.name = "NarrativeStreamList"
	stream_list.custom_minimum_size = Vector2(0, 140)
	stream_list.size_flags_vertical = Control.SIZE_EXPAND_FILL
	stream_list.add_theme_font_size_override(&"font_size", 12)
	stream_list.item_selected.connect(func(idx: int) -> void: owner.call("_on_stream_item_selected", idx))
	tab.add_child(stream_list)
	var detail_box := TextEdit.new()
	detail_box.name = "NarrativeDetailBox"
	detail_box.editable = false
	detail_box.custom_minimum_size = Vector2(0, 140)
	detail_box.size_flags_vertical = Control.SIZE_EXPAND_FILL
	detail_box.add_theme_font_size_override(&"font_size", 12)
	detail_box.wrap_mode = TextEdit.LINE_WRAPPING_BOUNDARY
	tab.add_child(detail_box)
	return {"stream_list": stream_list, "detail_box": detail_box}


static func _build_sandbox_tab(owner: CanvasLayer, tabs: TabContainer) -> Dictionary:
	var scroll := ScrollContainer.new()
	scroll.name = "检定覆盖与跳转（调试沙盒）"
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	scroll.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	tabs.add_child(scroll)
	var tab := VBoxContainer.new()
	tab.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	tab.add_theme_constant_override(&"separation", 6)
	scroll.add_child(tab)

	var override_label := Label.new()
	override_label.name = "CheckOverrideLabel"
	override_label.text = "当前检定覆盖：无（正常随机 2d6）"
	override_label.add_theme_font_size_override(&"font_size", 12)
	tab.add_child(override_label)

	var check_row := _hrow(tab)
	check_row.add_child(_btn("ForcePassButton", "强制检定成功", func() -> void: owner.call("force_check_success")))
	check_row.add_child(_btn("ForceFailButton", "强制检定失败", func() -> void: owner.call("force_check_failure")))
	check_row.add_child(_btn("ClearOverrideButton", "清除覆盖", func() -> void: owner.call("clear_check_overrides")))

	var dice_row := _hrow(tab)
	var dice_lbl := Label.new()
	dice_lbl.text = "固定 2d6："
	dice_lbl.add_theme_font_size_override(&"font_size", 12)
	dice_row.add_child(dice_lbl)
	var d1_spin := _die_spin()
	var d2_spin := _die_spin()
	dice_row.add_child(d1_spin)
	dice_row.add_child(d2_spin)
	dice_row.add_child(_btn("InjectDiceButton", "注入固定骰点", func() -> void:
		owner.call("inject_fixed_dice", int(d1_spin.value), int(d2_spin.value))
	))

	var cascade_row := _hrow(tab)
	var chapter_pick := clipped_option("ChapterPick", 96.0)
	chapter_pick.item_selected.connect(func(_i: int) -> void: owner.call("_on_chapter_picked"))
	cascade_row.add_child(chapter_pick)
	var conv_pick := clipped_option("ConversationPick", 120.0)
	conv_pick.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	conv_pick.item_selected.connect(func(_i: int) -> void: owner.call("_on_conv_picked"))
	cascade_row.add_child(conv_pick)
	var node_pick := clipped_option("NodePick", 104.0)
	cascade_row.add_child(node_pick)
	cascade_row.add_child(_btn("ReplayNodeButton", "从该节点重播", func() -> void: owner.call("_replay_picked_node")))

	var jump_row := _hrow(tab)
	var conv_input := LineEdit.new()
	conv_input.placeholder_text = "对话 ID"
	conv_input.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	conv_input.add_theme_font_size_override(&"font_size", 12)
	jump_row.add_child(conv_input)
	var node_input := LineEdit.new()
	node_input.placeholder_text = "节点 ID"
	node_input.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	node_input.add_theme_font_size_override(&"font_size", 12)
	jump_row.add_child(node_input)
	jump_row.add_child(_btn("JumpNodeButton", "跳转节点", func() -> void:
		owner.call("jump_to_node", conv_input.text.strip_edges(), node_input.text.strip_edges())
	))

	var cp_row := _hrow(tab)
	var checkpoint_pick := clipped_option("CheckpointPick", 180.0)
	checkpoint_pick.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	for cp: Dictionary in owner.call("list_checkpoints"):
		checkpoint_pick.add_item(String(cp["label"]))
		checkpoint_pick.set_item_metadata(checkpoint_pick.item_count - 1, String(cp["id"]))
	cp_row.add_child(checkpoint_pick)
	cp_row.add_child(_btn("ApplyCheckpointButton", "前往检查点", func() -> void: owner.call("_apply_picked_checkpoint")))

	var cp_opt_row := _hrow(tab)
	var reset_flags_check := _check("ResetFlagsCheck", "重置 Flag", false)
	var keep_knowledge_check := _check("KeepKnowledgeCheck", "保留术语与知识", true)
	cp_opt_row.add_child(reset_flags_check)
	cp_opt_row.add_child(keep_knowledge_check)
	cp_opt_row.add_child(_btn("ResetLocationButton", "重置当前地点", func() -> void: owner.call("reset_current_location")))

	var sim_row := _hrow(tab)
	var choice_spin := SpinBox.new()
	choice_spin.min_value = 0
	choice_spin.max_value = 12
	choice_spin.value = 0
	sim_row.add_child(choice_spin)
	sim_row.add_child(_btn("SimulateChoiceButton", "模拟选项", func() -> void: owner.call("simulate_choice", int(choice_spin.value))))
	sim_row.add_child(_btn("ResetStreamButton", "重置叙事流", func() -> void: owner.call("reset_narrative_stream")))
	sim_row.add_child(_btn("AuditGraphsButton", "检查剧情图完整性", func() -> void: owner.call("audit_dialogue_graphs")))

	var audit_box := TextEdit.new()
	audit_box.name = "GraphAuditBox"
	audit_box.editable = false
	audit_box.custom_minimum_size = Vector2(0, 120)
	audit_box.size_flags_vertical = Control.SIZE_EXPAND_FILL
	audit_box.add_theme_font_size_override(&"font_size", 12)
	audit_box.wrap_mode = TextEdit.LINE_WRAPPING_BOUNDARY
	tab.add_child(audit_box)

	return {
		"override_label": override_label, "d1_spin": d1_spin, "d2_spin": d2_spin,
		"chapter_pick": chapter_pick, "conv_pick": conv_pick, "node_pick": node_pick,
		"conv_input": conv_input, "node_input": node_input, "checkpoint_pick": checkpoint_pick,
		"reset_flags_check": reset_flags_check, "keep_knowledge_check": keep_knowledge_check,
		"choice_spin": choice_spin, "audit_box": audit_box,
	}


static func _hrow(parent: Control) -> HBoxContainer:
	var row := HBoxContainer.new()
	row.add_theme_constant_override(&"separation", 4)
	parent.add_child(row)
	return row


static func _btn(node_name: String, text: String, cb: Callable) -> Button:
	var b := Button.new()
	b.name = node_name
	b.text = text
	b.add_theme_font_size_override(&"font_size", 12)
	b.pressed.connect(cb)
	return b


static func _check(node_name: String, text: String, pressed_init: bool) -> CheckButton:
	var c := CheckButton.new()
	c.name = node_name
	c.text = text
	c.button_pressed = pressed_init
	c.add_theme_font_size_override(&"font_size", 12)
	return c


static func _die_spin() -> SpinBox:
	var spin := SpinBox.new()
	spin.min_value = 1
	spin.max_value = 6
	spin.value = 6
	return spin
