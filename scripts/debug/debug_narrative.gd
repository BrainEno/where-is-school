extends CanvasLayer
## Upgraded Narrative Debugger for Developer Debug Mode (F10).
##
## Directly inspects and drives the live NarrativeStream, DialogueController,
## DialogueRuntime, InnerAbilities, and CheckResolver with zero duplicate logic.
## Read-only inspection and mutating debug-sandbox controls are separated into
## distinct tabs so developers always know what touches live state.

const LAYER := 49
const Checkpoints := preload("res://scripts/debug/debug_story_checkpoints.gd")

var _panel: PanelContainer
var _tabs: TabContainer
var _stream_list: ItemList
var _detail_box: TextEdit
var _status_label: Label
var _override_label: Label
var _d1_spin: SpinBox
var _d2_spin: SpinBox
var _conv_input: LineEdit
var _node_input: LineEdit
var _chapter_pick: OptionButton
var _conv_pick: OptionButton
var _node_pick: OptionButton
var _checkpoint_pick: OptionButton
var _reset_flags_check: CheckButton
var _keep_knowledge_check: CheckButton
var _choice_spin: SpinBox
var _audit_box: TextEdit
var _cached_entries: Array[Dictionary] = []
var _suppress_pickers := false
var _chapter_convs: Dictionary = {}


func _ready() -> void:
	name = "DebugNarrative"
	layer = LAYER
	visible = false
	_build_ui()
	visibility_changed.connect(_on_visibility_changed)


func _exit_tree() -> void:
	CheckResolver.clear_global_overrides()


func set_shown(shown: bool) -> void:
	visible = shown


func is_shown() -> bool:
	return visible


func _on_visibility_changed() -> void:
	if visible:
		refresh()


## Refreshes the read-only narrative snapshot from live runtime systems.
func refresh() -> void:
	_cached_entries.clear()
	if _stream_list != null:
		_stream_list.clear()
	var stream := _get_stream()
	if stream != null:
		_cached_entries = stream.get_entries()
		for i in _cached_entries.size():
			var e: Dictionary = _cached_entries[i]
			var seq := int(e.get("narrative_sequence", i + 1))
			var type_name := NarrativeStream.type_to_id(int(e.get("entry_type", 0)))
			var speaker := String(e.get("speaker_display_name", e.get("speaker_id", "")))
			var snippet := String(e.get("content", "")).replace("\n", " ").left(42)
			var label := "#%d [%s] %s: %s" % [seq, type_name, speaker, snippet]
			if _stream_list != null:
				_stream_list.add_item(label)
	_update_summary()
	_update_override_status()
	_refresh_pickers()


## Returns all verified developer story checkpoints.
func list_checkpoints() -> Array[Dictionary]:
	return Checkpoints.list_checkpoints()


## Applies a developer checkpoint with explicit flag-reset and knowledge-retention toggles.
func jump_checkpoint(
	checkpoint_id: String, reset_flags: bool = false, keep_knowledge: bool = true
) -> bool:
	var scene := get_tree().current_scene if get_tree() != null else null
	var res := Checkpoints.apply_checkpoint(scene, get_tree(), checkpoint_id, reset_flags, keep_knowledge)
	_set_status(String(res.get("message", "")))
	refresh()
	return bool(res.get("ok", false))


## Reloads the current location at its active spawn point without touching saves.
func reset_current_location() -> bool:
	var scene := get_tree().current_scene if get_tree() != null else null
	var res := Checkpoints.reset_current_location(scene)
	_set_status(String(res.get("message", "")))
	refresh()
	return bool(res.get("ok", false))


## Debug sandbox: force all subsequent CheckResolver checks to succeed.
func force_check_success() -> void:
	CheckResolver.set_global_forced_outcome("success")
	_update_override_status()


## Debug sandbox: force all subsequent CheckResolver checks to fail.
func force_check_failure() -> void:
	CheckResolver.set_global_forced_outcome("failure")
	_update_override_status()


## Debug sandbox: inject fixed 2d6 faces into CheckResolver.
func inject_fixed_dice(d1: int, d2: int) -> void:
	CheckResolver.set_global_forced_dice([clampi(d1, 1, 6), clampi(d2, 1, 6)])
	_update_override_status()


## Debug sandbox: clear all forced dice / forced outcome overrides.
func clear_check_overrides() -> void:
	CheckResolver.clear_global_overrides()
	_update_override_status()


## Debug sandbox: jump directly to a conversation + node_id in DialogueController.
func jump_to_node(conversation_id: String, node_id: String) -> bool:
	var ctrl := _get_dialogue_controller()
	if ctrl == null or not ctrl.has_method("jump_to_node_debug"):
		_set_status("当前场景没有活跃的 DialogueController。")
		return false
	var ok := bool(ctrl.call("jump_to_node_debug", StringName(conversation_id), StringName(node_id)))
	_set_status(
		"已跳转至 %s / %s" % [conversation_id, node_id] if ok else "跳转失败：未找到 %s / %s" % [conversation_id, node_id]
	)
	refresh()
	return ok


## Debug sandbox: programmatically pick a choice index on the active DialogueController.
func simulate_choice(choice_index: int) -> bool:
	var ctrl := _get_dialogue_controller()
	if ctrl == null:
		_set_status("无法模拟选择：DialogueController 不可用。")
		return false
	if ctrl.has_method("select_choice"):
		ctrl.call("select_choice", choice_index)
	elif ctrl.has_method("choose"):
		ctrl.call("choose", choice_index)
	else:
		_set_status("无法模拟选择：DialogueController 缺少选择方法。")
		return false
	_set_status("已模拟选择索引 #%d。" % choice_index)
	refresh()
	return true


## Debug sandbox: clear the runtime NarrativeStream (does not write save files).
func reset_narrative_stream() -> void:
	var stream := _get_stream()
	if stream != null:
		stream.clear()
	_set_status("已清空当前运行时的 NarrativeStream（未写入存档）。")
	refresh()


## Audits all loaded DialogueGraphs for unreachable nodes and broken branch links.
func audit_dialogue_graphs() -> Dictionary:
	var ctrl := _get_dialogue_controller()
	if ctrl == null or not ctrl.has_method("get_dialogue_library"):
		if _audit_box != null:
			_audit_box.text = "当前场景未挂载 DialogueController，无法审计对话图。"
		return {"conversations": 0, "unreachable": [], "broken_links": []}
	var report := Checkpoints.audit_graphs(ctrl)
	var lines: Array[String] = [
		"已审计对话：%d 组" % int(report["conversations"]),
		"不可达节点：%d 个" % (report["unreachable"] as Array).size(),
		"断链目标：%d 处" % (report["broken_links"] as Array).size(),
	]
	for item: Variant in report["broken_links"]:
		lines.append("  [断链] " + String(item))
	for item: Variant in report["unreachable"]:
		lines.append("  [不可达] " + String(item))
	if _audit_box != null:
		_audit_box.text = "\n".join(lines)
	return report


func _audit_one_graph(conv_id: String, graph: Object, report: Dictionary) -> void:
	Checkpoints.audit_one_graph(conv_id, graph, report)


func _update_summary() -> void:
	if _detail_box == null:
		return
	var lines: Array[String] = []
	lines.append("=== 叙事流与当前状态（只读） ===")
	lines.append("叙事流条目数：%d" % _cached_entries.size())
	var ctrl := _get_dialogue_controller()
	if ctrl != null and ctrl.has_method("get_runtime"):
		var runtime: Variant = ctrl.call("get_runtime")
		if runtime != null and bool(runtime.call("is_active")):
			var conv := String(runtime.call("get_active_conversation_id"))
			var nid := String(runtime.call("get_current_node_id"))
			lines.append("当前对话：%s / %s" % [conv, nid])
			if _conv_input != null and _conv_input.text.is_empty():
				_conv_input.text = conv
			if _node_input != null and _node_input.text.is_empty():
				_node_input.text = nid
			var inspected: Array = runtime.call("inspect_current_choices")
			lines.append("当前节点选项数：%d" % inspected.size())
			for c: Variant in inspected:
				if c is Dictionary:
					var cd: Dictionary = c
					var status_tag := "可用" if bool(cd.get("unlocked", false)) else "锁定"
					lines.append("  [%s] %s → %s" % [status_tag, String(cd.get("id", "")), String(cd.get("next", ""))])
					for tr: Variant in cd.get("trace", []):
						if tr is Dictionary:
							var td: Dictionary = tr
							lines.append(
								"     条件 %s: 期望=%s 实际=%s (%s)"
								% [
									String(td.get("key", "")),
									str(td.get("expected", "")),
									str(td.get("actual", "")),
									"通过" if bool(td.get("passed", false)) else "未通过",
								]
							)
		else:
			lines.append("当前对话：空闲")
	var abilities := get_node_or_null(^"/root/InnerAbilities")
	if abilities != null and abilities.has_method("get_value"):
		lines.append("")
		lines.append("=== 角色内在属性 ===")
		for ab: String in ["insight", "scrutiny", "echo", "imagination", "inference", "resonance"]:
			lines.append("  %s = %d" % [ab, int(abilities.call("get_value", StringName(ab)))])
	_detail_box.text = "\n".join(lines)


func _on_stream_item_selected(index: int) -> void:
	if index < 0 or index >= _cached_entries.size() or _detail_box == null:
		return
	var e: Dictionary = _cached_entries[index]
	var lines: Array[String] = [
		"entry_id: %s" % String(e.get("entry_id", "")),
		"sequence: %d" % int(e.get("narrative_sequence", 0)),
		"type: %s" % NarrativeStream.type_to_id(int(e.get("entry_type", 0))),
		"speaker: %s (%s)" % [String(e.get("speaker_display_name", "")), String(e.get("speaker_id", ""))],
		"source_event_id: %s" % String(e.get("source_event_id", "")),
		"content:\n%s" % String(e.get("content", "")),
	]
	if not (e.get("metadata", {}) as Dictionary).is_empty():
		lines.append("metadata: %s" % str(e.get("metadata", {})))
	_detail_box.text = "\n".join(lines)


func _update_override_status() -> void:
	if _override_label == null:
		return
	if not CheckResolver.has_global_overrides():
		_override_label.text = "当前检定覆盖：无（正常随机 2d6）"
		return
	var parts: Array[String] = []
	var outcome := CheckResolver.get_global_forced_outcome()
	if outcome == "success":
		parts.append("强制成功")
	elif outcome == "failure":
		parts.append("强制失败")
	var dice := CheckResolver.get_global_forced_dice()
	if dice.size() >= 2:
		parts.append("固定骰点 [%d, %d]" % [dice[0], dice[1]])
	_override_label.text = "当前检定覆盖：" + " · ".join(parts)


func _set_status(msg: String) -> void:
	if _status_label != null:
		_status_label.text = msg


func _get_stream() -> NarrativeStream:
	var narrative := get_node_or_null(^"/root/NarrativeState")
	if narrative != null and narrative.has_method("get_stream"):
		return narrative.call("get_stream") as NarrativeStream
	return null


func _get_dialogue_controller() -> Node:
	var tree := get_tree()
	if tree == null or tree.current_scene == null:
		return null
	return tree.current_scene.get_node_or_null(^"DialogueController")


func _build_ui() -> void:
	_panel = PanelContainer.new()
	_panel.name = "NarrativeDebuggerPanel"
	_panel.position = Vector2(44, 72)
	_panel.custom_minimum_size = Vector2(620, 560)
	_panel.clip_contents = true
	_panel.mouse_filter = Control.MOUSE_FILTER_STOP
	add_child(_panel)

	var root := VBoxContainer.new()
	root.add_theme_constant_override(&"separation", 6)
	_panel.add_child(root)

	var header := HBoxContainer.new()
	root.add_child(header)
	var title := Label.new()
	title.text = "叙事系统调试器（Narrative Debugger）"
	title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	title.add_theme_color_override(&"font_color", Palette.DEBUG_TITLE)
	header.add_child(title)
	var refresh_btn := Button.new()
	refresh_btn.name = "RefreshNarrativeDebug"
	refresh_btn.text = "刷新"
	refresh_btn.pressed.connect(refresh)
	header.add_child(refresh_btn)
	var close_btn := Button.new()
	close_btn.text = "关闭"
	close_btn.pressed.connect(func() -> void: set_shown(false))
	header.add_child(close_btn)

	_tabs = TabContainer.new()
	_tabs.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_tabs.size_flags_vertical = Control.SIZE_EXPAND_FILL
	root.add_child(_tabs)

	_build_inspect_tab()
	_build_sandbox_tab()

	_status_label = Label.new()
	_status_label.name = "NarrativeDebugStatus"
	_status_label.text = "就绪"
	_status_label.add_theme_color_override(&"font_color", Palette.DEBUG_STRIP)
	root.add_child(_status_label)


func _build_inspect_tab() -> void:
	var tab := VBoxContainer.new()
	tab.name = "叙事流与节点（只读）"
	tab.add_theme_constant_override(&"separation", 6)
	_tabs.add_child(tab)

	_stream_list = ItemList.new()
	_stream_list.name = "NarrativeStreamList"
	_stream_list.custom_minimum_size = Vector2(0, 210)
	_stream_list.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_stream_list.item_selected.connect(_on_stream_item_selected)
	tab.add_child(_stream_list)

	_detail_box = TextEdit.new()
	_detail_box.name = "NarrativeDetailBox"
	_detail_box.editable = false
	_detail_box.custom_minimum_size = Vector2(0, 220)
	_detail_box.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_detail_box.wrap_mode = TextEdit.LINE_WRAPPING_BOUNDARY
	tab.add_child(_detail_box)


func _refresh_pickers() -> void:
	if _chapter_pick == null or _conv_pick == null or _node_pick == null:
		return
	var ctrl := _get_dialogue_controller()
	_chapter_convs = Checkpoints.collect_chapter_conversations(ctrl)
	var chapters: Array = _chapter_convs.keys()
	chapters.sort()
	_suppress_pickers = true
	var prev_ch := _selected_meta(_chapter_pick)
	_chapter_pick.clear()
	for ch: Variant in chapters:
		_chapter_pick.add_item(String(ch))
		_chapter_pick.set_item_metadata(_chapter_pick.item_count - 1, String(ch))
	_select_meta(_chapter_pick, prev_ch)
	_fill_conv_picker()
	_suppress_pickers = false


func _fill_conv_picker() -> void:
	var ch := _selected_meta(_chapter_pick)
	var prev_c := _selected_meta(_conv_pick)
	_conv_pick.clear()
	var convs: Array = _chapter_convs.get(ch, [])
	for c: Variant in convs:
		_conv_pick.add_item(String(c))
		_conv_pick.set_item_metadata(_conv_pick.item_count - 1, String(c))
	_select_meta(_conv_pick, prev_c)
	_fill_node_picker()


func _fill_node_picker() -> void:
	var conv := _selected_meta(_conv_pick)
	var prev_n := _selected_meta(_node_pick)
	_node_pick.clear()
	for nid: String in Checkpoints.list_nodes_for_conversation(_get_dialogue_controller(), conv):
		_node_pick.add_item(nid)
		_node_pick.set_item_metadata(_node_pick.item_count - 1, nid)
	_select_meta(_node_pick, prev_n)


func _selected_meta(btn: OptionButton) -> String:
	if btn == null or btn.item_count == 0 or btn.selected < 0:
		return ""
	return String(btn.get_item_metadata(btn.selected))


func _select_meta(btn: OptionButton, want: String) -> void:
	for i in btn.item_count:
		if String(btn.get_item_metadata(i)) == want:
			btn.select(i)
			return
	if btn.item_count > 0:
		btn.select(0)


func _build_sandbox_tab() -> void:
	var scroll := ScrollContainer.new()
	scroll.name = "检定覆盖与跳转（调试沙盒）"
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	scroll.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_tabs.add_child(scroll)
	var tab := VBoxContainer.new()
	tab.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	tab.add_theme_constant_override(&"separation", 6)
	scroll.add_child(tab)

	_override_label = Label.new()
	_override_label.name = "CheckOverrideLabel"
	_override_label.text = "当前检定覆盖：无（正常随机 2d6）"
	tab.add_child(_override_label)

	var check_row := HBoxContainer.new()
	tab.add_child(check_row)
	for pair: Array in [
		["ForcePassButton", "强制检定成功", force_check_success],
		["ForceFailButton", "强制检定失败", force_check_failure],
		["ClearOverrideButton", "清除覆盖", clear_check_overrides],
	]:
		var btn := Button.new()
		btn.name = pair[0]
		btn.text = pair[1]
		btn.pressed.connect(pair[2])
		check_row.add_child(btn)

	var dice_row := HBoxContainer.new()
	tab.add_child(dice_row)
	var dice_lbl := Label.new()
	dice_lbl.text = "固定 2d6："
	dice_row.add_child(dice_lbl)
	_d1_spin = _die_spin()
	dice_row.add_child(_d1_spin)
	_d2_spin = _die_spin()
	dice_row.add_child(_d2_spin)
	var inject_btn := Button.new()
	inject_btn.name = "InjectDiceButton"
	inject_btn.text = "注入固定骰点"
	inject_btn.pressed.connect(func() -> void: inject_fixed_dice(int(_d1_spin.value), int(_d2_spin.value)))
	dice_row.add_child(inject_btn)

	var cascade_row := HBoxContainer.new()
	tab.add_child(cascade_row)
	_chapter_pick = _clipped_option("ChapterPick", 96)
	_chapter_pick.item_selected.connect(func(_i: int) -> void:
		if not _suppress_pickers:
			_suppress_pickers = true
			_fill_conv_picker()
			_suppress_pickers = false
	)
	cascade_row.add_child(_chapter_pick)
	_conv_pick = _clipped_option("ConversationPick", 120)
	_conv_pick.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_conv_pick.item_selected.connect(func(_i: int) -> void:
		if not _suppress_pickers:
			_suppress_pickers = true
			_fill_node_picker()
			_suppress_pickers = false
	)
	cascade_row.add_child(_conv_pick)
	_node_pick = _clipped_option("NodePick", 104)
	cascade_row.add_child(_node_pick)
	var replay_btn := Button.new()
	replay_btn.name = "ReplayNodeButton"
	replay_btn.text = "从该节点重播"
	replay_btn.pressed.connect(func() -> void: jump_to_node(_selected_meta(_conv_pick), _selected_meta(_node_pick)))
	cascade_row.add_child(replay_btn)

	var jump_row := HBoxContainer.new()
	tab.add_child(jump_row)
	_conv_input = LineEdit.new()
	_conv_input.placeholder_text = "对话 ID"
	_conv_input.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	jump_row.add_child(_conv_input)
	_node_input = LineEdit.new()
	_node_input.placeholder_text = "节点 ID"
	_node_input.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	jump_row.add_child(_node_input)
	var jump_btn := Button.new()
	jump_btn.name = "JumpNodeButton"
	jump_btn.text = "跳转节点"
	jump_btn.pressed.connect(func() -> void: jump_to_node(_conv_input.text.strip_edges(), _node_input.text.strip_edges()))
	jump_row.add_child(jump_btn)

	var cp_row := HBoxContainer.new()
	tab.add_child(cp_row)
	_checkpoint_pick = _clipped_option("CheckpointPick", 180)
	_checkpoint_pick.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	for cp: Dictionary in Checkpoints.list_checkpoints():
		_checkpoint_pick.add_item(String(cp["label"]))
		_checkpoint_pick.set_item_metadata(_checkpoint_pick.item_count - 1, String(cp["id"]))
	cp_row.add_child(_checkpoint_pick)
	var apply_cp_btn := Button.new()
	apply_cp_btn.name = "ApplyCheckpointButton"
	apply_cp_btn.text = "前往检查点"
	apply_cp_btn.pressed.connect(func() -> void:
		jump_checkpoint(_selected_meta(_checkpoint_pick), _reset_flags_check.button_pressed, _keep_knowledge_check.button_pressed)
	)
	cp_row.add_child(apply_cp_btn)

	var cp_opt_row := HBoxContainer.new()
	tab.add_child(cp_opt_row)
	_reset_flags_check = CheckButton.new()
	_reset_flags_check.name = "ResetFlagsCheck"
	_reset_flags_check.text = "重置 Flag"
	_reset_flags_check.button_pressed = false
	cp_opt_row.add_child(_reset_flags_check)
	_keep_knowledge_check = CheckButton.new()
	_keep_knowledge_check.name = "KeepKnowledgeCheck"
	_keep_knowledge_check.text = "保留术语与知识"
	_keep_knowledge_check.button_pressed = true
	cp_opt_row.add_child(_keep_knowledge_check)
	var reset_loc_btn := Button.new()
	reset_loc_btn.name = "ResetLocationButton"
	reset_loc_btn.text = "重置当前地点"
	reset_loc_btn.pressed.connect(reset_current_location)
	cp_opt_row.add_child(reset_loc_btn)

	var sim_row := HBoxContainer.new()
	tab.add_child(sim_row)
	_choice_spin = SpinBox.new()
	_choice_spin.min_value = 0
	_choice_spin.max_value = 12
	_choice_spin.value = 0
	sim_row.add_child(_choice_spin)
	var sim_btn := Button.new()
	sim_btn.text = "模拟选项"
	sim_btn.pressed.connect(func() -> void: simulate_choice(int(_choice_spin.value)))
	sim_row.add_child(sim_btn)
	var reset_btn := Button.new()
	reset_btn.text = "重置叙事流"
	reset_btn.pressed.connect(reset_narrative_stream)
	sim_row.add_child(reset_btn)
	var audit_btn := Button.new()
	audit_btn.name = "AuditGraphsButton"
	audit_btn.text = "检查剧情图完整性"
	audit_btn.pressed.connect(audit_dialogue_graphs)
	sim_row.add_child(audit_btn)

	_audit_box = TextEdit.new()
	_audit_box.name = "GraphAuditBox"
	_audit_box.editable = false
	_audit_box.custom_minimum_size = Vector2(0, 120)
	_audit_box.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_audit_box.wrap_mode = TextEdit.LINE_WRAPPING_BOUNDARY
	tab.add_child(_audit_box)


func _die_spin() -> SpinBox:
	var spin := SpinBox.new()
	spin.min_value = 1
	spin.max_value = 6
	spin.value = 6
	return spin


func _clipped_option(node_name: String, min_w: float) -> OptionButton:
	var btn := OptionButton.new()
	btn.name = node_name
	btn.custom_minimum_size = Vector2(min_w, 0)
	btn.clip_text = true
	btn.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	return btn
