extends CanvasLayer
## Upgraded Narrative Debugger 2.0 for Developer Debug Mode (F10).
##
## Directly inspects and drives the live DialogueLibrary, DialogueController,
## DialogueRuntime, NarrativeStream, InnerAbilities, and CheckResolver with zero
## duplicate logic. Categorizes the visual story relationship graph & branch
## audit (Tab 0), read-only narrative stream (Tab 1), and mutating debug-sandbox
## controls (Tab 2). Editing always delegates to `DebugStoryWorkbench`.

signal open_in_workbench_requested(chapter: String, conversation_id: String, node_id: String)
signal node_selected(chapter: String, conversation_id: String, node_id: String)
signal resolve_conflict_requested

const LAYER := 50
const Checkpoints := preload("res://scripts/debug/debug_story_checkpoints.gd")
const GraphModel := preload("res://scripts/debug/debug_narrative_graph_model.gd")
const GraphTabScript := preload("res://scripts/debug/debug_narrative_graph_tab.gd")
const NarrativeUI := preload("res://scripts/debug/debug_narrative_ui.gd")
const Bootstrap := preload("res://scripts/story_editor/bootstrap.gd")

var _panel: PanelContainer
var _tabs: TabContainer
var _graph_tab: GraphTabScript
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
var _viewport_connected: Viewport = null
var _connected_ctrl: Node = null
var _connected_store: RefCounted = null


func _ready() -> void:
	name = "DebugNarrative"
	layer = LAYER
	visible = false
	_build_ui()
	_viewport_connected = get_viewport()
	if _viewport_connected != null and not _viewport_connected.size_changed.is_connected(_fit_panel):
		_viewport_connected.size_changed.connect(_fit_panel)
	visibility_changed.connect(_on_visibility_changed)


func _exit_tree() -> void:
	if _viewport_connected != null and is_instance_valid(_viewport_connected):
		if _viewport_connected.size_changed.is_connected(_fit_panel):
			_viewport_connected.size_changed.disconnect(_fit_panel)
	_viewport_connected = null
	_disconnect_controller()
	CheckResolver.clear_global_overrides()


func set_shown(shown: bool) -> void:
	visible = shown


func is_shown() -> bool:
	return visible


func get_graph_tab() -> Control:
	return _graph_tab


func inspect_conversation_graph(chapter: String, conv_id: String, entry_id: String = "") -> bool:
	if _graph_tab == null:
		return false
	if _tabs != null:
		_tabs.current_tab = 0
	return _graph_tab.select_conversation(chapter, conv_id, entry_id)


func audit_conversation(conv_id: String, entry_id: String = "") -> Dictionary:
	var resolved := GraphModel.resolve_live_conversation(_get_dialogue_controller(), conv_id)
	return GraphModel.audit_conversation(
		resolved.get("conversation") as Object, entry_id, resolved.get("raw_nodes", {})
	)


func _on_visibility_changed() -> void:
	if visible:
		_fit_panel()
		_connect_controller()
		refresh()
	else:
		_disconnect_controller()


func _fit_panel() -> void:
	var vp := get_viewport()
	if vp != null and _panel != null:
		NarrativeUI.fit_panel_to_viewport(_panel, vp.get_visible_rect().size)


func _connect_controller() -> void:
	var store: RefCounted = Bootstrap.shared_live_workspace()
	if store != null and store != _connected_store:
		if _connected_store != null and _connected_store.has_signal("workspace_changed") and _connected_store.is_connected("workspace_changed", _on_live_author_refresh):
			_connected_store.disconnect("workspace_changed", _on_live_author_refresh)
		_connected_store = store
		if store.has_signal("workspace_changed") and not store.is_connected("workspace_changed", _on_live_author_refresh):
			store.connect("workspace_changed", _on_live_author_refresh)
	var ctrl := _get_dialogue_controller()
	if ctrl == _connected_ctrl:
		return
	if is_instance_valid(_connected_ctrl):
		if _connected_ctrl.has_signal("line_presented") and _connected_ctrl.is_connected("line_presented", _on_live_changed):
			_connected_ctrl.disconnect("line_presented", _on_live_changed)
		if _connected_ctrl.has_signal("author_line_refreshed") and _connected_ctrl.is_connected("author_line_refreshed", _on_live_author_refresh):
			_connected_ctrl.disconnect("author_line_refreshed", _on_live_author_refresh)
	_connected_ctrl = ctrl
	if ctrl == null:
		return
	if ctrl.has_signal("line_presented") and not ctrl.is_connected("line_presented", _on_live_changed):
		ctrl.connect("line_presented", _on_live_changed)
	if ctrl.has_signal("author_line_refreshed") and not ctrl.is_connected("author_line_refreshed", _on_live_author_refresh):
		ctrl.connect("author_line_refreshed", _on_live_author_refresh)


func _disconnect_controller() -> void:
	if _connected_store != null and _connected_store.has_signal("workspace_changed") and _connected_store.is_connected("workspace_changed", _on_live_author_refresh):
		_connected_store.disconnect("workspace_changed", _on_live_author_refresh)
	_connected_store = null
	if is_instance_valid(_connected_ctrl):
		if _connected_ctrl.has_signal("line_presented") and _connected_ctrl.is_connected("line_presented", _on_live_changed):
			_connected_ctrl.disconnect("line_presented", _on_live_changed)
		if _connected_ctrl.has_signal("author_line_refreshed") and _connected_ctrl.is_connected("author_line_refreshed", _on_live_author_refresh):
			_connected_ctrl.disconnect("author_line_refreshed", _on_live_author_refresh)
	_connected_ctrl = null


func _on_live_changed(_line: Dictionary) -> void:
	if visible:
		refresh()


func _on_live_author_refresh() -> void:
	if visible:
		refresh()


## Refreshes the read-only narrative snapshot and graph highlights from live runtime systems.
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
			if _stream_list != null:
				_stream_list.add_item("#%d [%s] %s: %s" % [seq, type_name, speaker, snippet])
	_update_summary()
	_update_override_status()
	_refresh_pickers()
	if _graph_tab != null:
		_graph_tab.refresh_from_live(true)


func list_checkpoints() -> Array[Dictionary]:
	return Checkpoints.list_checkpoints()


func jump_checkpoint(
	checkpoint_id: String, reset_flags: bool = false, keep_knowledge: bool = true
) -> bool:
	var scene := get_tree().current_scene if get_tree() != null else null
	var res := Checkpoints.apply_checkpoint(scene, get_tree(), checkpoint_id, reset_flags, keep_knowledge)
	_set_status(String(res.get("message", "")))
	refresh()
	return bool(res.get("ok", false))


func reset_current_location() -> bool:
	var scene := get_tree().current_scene if get_tree() != null else null
	var res := Checkpoints.reset_current_location(scene)
	_set_status(String(res.get("message", "")))
	refresh()
	return bool(res.get("ok", false))


func force_check_success() -> void:
	CheckResolver.set_global_forced_outcome("success")
	_update_override_status()


func force_check_failure() -> void:
	CheckResolver.set_global_forced_outcome("failure")
	_update_override_status()


func inject_fixed_dice(d1: int, d2: int) -> void:
	CheckResolver.set_global_forced_dice([clampi(d1, 1, 6), clampi(d2, 1, 6)])
	_update_override_status()


func clear_check_overrides() -> void:
	CheckResolver.clear_global_overrides()
	_update_override_status()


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


func reset_narrative_stream() -> void:
	var stream := _get_stream()
	if stream != null:
		stream.clear()
	_set_status("已清空当前运行时的 NarrativeStream（未写入存档）。")
	refresh()


func audit_dialogue_graphs() -> Dictionary:
	var ctrl := _get_dialogue_controller()
	if ctrl == null or not ctrl.has_method("get_dialogue_library"):
		if _audit_box != null:
			_audit_box.text = "当前场景未挂载 DialogueController，无法审计对话图。"
		return {"conversations": 0, "unreachable": [], "broken_links": [], "cycles": []}
	var report := Checkpoints.audit_graphs(ctrl)
	if _audit_box != null:
		_audit_box.text = NarrativeUI.format_audit_summary(report)
	return report


func _audit_one_graph(conv_id: String, graph: Object, report: Dictionary) -> void:
	Checkpoints.audit_one_graph(conv_id, graph, report)


func _update_summary() -> void:
	if _detail_box == null:
		return
	var lines: Array[String] = ["=== 叙事流与当前状态（只读） ===", "叙事流条目数：%d" % _cached_entries.size()]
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
					var tag := "可用" if bool(cd.get("unlocked", false)) else "锁定"
					lines.append("  [%s] %s → %s" % [tag, String(cd.get("id", "")), String(cd.get("next", ""))])
					for tr: Variant in cd.get("trace", []):
						if tr is Dictionary:
							var td: Dictionary = tr
							lines.append("     条件 %s: 期望=%s 实际=%s (%s)" % [
								String(td.get("key", "")), str(td.get("expected", "")),
								str(td.get("actual", "")), "通过" if bool(td.get("passed", false)) else "未通过",
							])
		else:
			lines.append("当前对话：空闲")
	var abilities := get_node_or_null(^"/root/InnerAbilities")
	if abilities != null and abilities.has_method("get_value"):
		lines.append("\n=== 角色内在属性 ===")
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
	return narrative.call("get_stream") as NarrativeStream if narrative != null and narrative.has_method("get_stream") else null


func _get_dialogue_controller() -> Node:
	var tree := get_tree()
	return tree.current_scene.get_node_or_null(^"DialogueController") if tree != null and tree.current_scene != null else null


func _build_ui() -> void:
	_graph_tab = GraphTabScript.new()
	_graph_tab.bind_controller_provider(_get_dialogue_controller)
	_graph_tab.open_in_workbench_requested.connect(func(ch: String, conv: String, nid: String) -> void:
		open_in_workbench_requested.emit(ch, conv, nid)
	)
	_graph_tab.node_selected_for_sync.connect(func(ch: String, conv: String, nid: String) -> void:
		node_selected.emit(ch, conv, nid)
	)
	_graph_tab.jump_to_node_requested.connect(func(conv: String, nid: String) -> void:
		jump_to_node(conv, nid)
	)
	_graph_tab.resolve_conflict_requested.connect(func() -> void:
		resolve_conflict_requested.emit()
	)
	_graph_tab.status_message.connect(_set_status)
	var ui := NarrativeUI.build_shell(self, _graph_tab)
	_panel = ui["panel"] as PanelContainer
	_tabs = ui["tabs"] as TabContainer
	_stream_list = ui["stream_list"] as ItemList
	_detail_box = ui["detail_box"] as TextEdit
	_status_label = ui["status_label"] as Label
	_override_label = ui["override_label"] as Label
	_d1_spin = ui["d1_spin"] as SpinBox
	_d2_spin = ui["d2_spin"] as SpinBox
	_chapter_pick = ui["chapter_pick"] as OptionButton
	_conv_pick = ui["conv_pick"] as OptionButton
	_node_pick = ui["node_pick"] as OptionButton
	_conv_input = ui["conv_input"] as LineEdit
	_node_input = ui["node_input"] as LineEdit
	_checkpoint_pick = ui["checkpoint_pick"] as OptionButton
	_reset_flags_check = ui["reset_flags_check"] as CheckButton
	_keep_knowledge_check = ui["keep_knowledge_check"] as CheckButton
	_choice_spin = ui["choice_spin"] as SpinBox
	_audit_box = ui["audit_box"] as TextEdit


func _on_chapter_picked() -> void:
	if not _suppress_pickers:
		_suppress_pickers = true
		_fill_conv_picker()
		_suppress_pickers = false


func _on_conv_picked() -> void:
	if not _suppress_pickers:
		_suppress_pickers = true
		_fill_node_picker()
		_suppress_pickers = false


func _replay_picked_node() -> void:
	jump_to_node(_selected_meta(_conv_pick), _selected_meta(_node_pick))


func _apply_picked_checkpoint() -> void:
	jump_checkpoint(_selected_meta(_checkpoint_pick), _reset_flags_check.button_pressed, _keep_knowledge_check.button_pressed)


func _refresh_pickers() -> void:
	if _chapter_pick == null or _conv_pick == null or _node_pick == null:
		return
	_chapter_convs = Checkpoints.collect_chapter_conversations(_get_dialogue_controller())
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
	var prev_c := _selected_meta(_conv_pick)
	_conv_pick.clear()
	for c: Variant in _chapter_convs.get(_selected_meta(_chapter_pick), []):
		_conv_pick.add_item(String(c))
		_conv_pick.set_item_metadata(_conv_pick.item_count - 1, String(c))
	_select_meta(_conv_pick, prev_c)
	_fill_node_picker()


func _fill_node_picker() -> void:
	var prev_n := _selected_meta(_node_pick)
	_node_pick.clear()
	for nid: String in Checkpoints.list_nodes_for_conversation(_get_dialogue_controller(), _selected_meta(_conv_pick)):
		_node_pick.add_item(nid)
		_node_pick.set_item_metadata(_node_pick.item_count - 1, nid)
	_select_meta(_node_pick, prev_n)


static func _selected_meta(btn: OptionButton) -> String:
	return String(btn.get_item_metadata(btn.selected)) if btn != null and btn.item_count > 0 and btn.selected >= 0 else ""


static func _select_meta(btn: OptionButton, want: String) -> void:
	for i in btn.item_count:
		if String(btn.get_item_metadata(i)) == want:
			btn.select(i)
			return
	if btn.item_count > 0:
		btn.select(0)
