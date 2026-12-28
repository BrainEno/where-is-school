extends VBoxContainer
## Categorized "剧情关系图与分支诊断" tab embedded in `DebugNarrative`.
## Connects `DebugNarrativeGraphModel`, `DebugNarrativeGraphCanvas`, a selected-node
## inspector with workbench/runtime jump actions, and a clickable 8-rule audit panel.
## Never builds a second editor: editing always delegates to `DebugStoryWorkbench`.

signal open_in_workbench_requested(chapter: String, conv_id: String, node_id: String)
signal node_selected_for_sync(chapter: String, conv_id: String, node_id: String)
signal jump_to_node_requested(conv_id: String, node_id: String)
signal resolve_conflict_requested
signal status_message(msg: String)

const GraphModel := preload("res://scripts/debug/debug_narrative_graph_model.gd")
const GraphCanvasScript := preload("res://scripts/debug/debug_narrative_graph_canvas.gd")
const Checkpoints := preload("res://scripts/debug/debug_story_checkpoints.gd")

const CATEGORY_LABELS := {
	"broken_links": "断链",
	"no_predecessors": "无前驱",
	"unreachable": "不可达",
	"dead_end_anomalies": "无出口",
	"missing_check_targets": "检定缺目标",
	"broken_choice_targets": "选项失效",
	"choices_without_followup": "选项无有效后续",
	"self_loops": "自循环",
	"cycles": "循环提示",
}

var _controller_provider: Callable = Callable()
var _chapter_convs: Dictionary = {}
var _chapter := ""
var _conv_id := ""
var _entry_id := ""
var _selected_node_id := ""
var _snapshot: Dictionary = {}
var _search_matches: Array[String] = []
var _search_idx := -1
var _audit_items: Array[Dictionary] = []
var _suppress_pickers := false

var _chapter_pick: OptionButton
var _conv_pick: OptionButton
var _entry_pick: OptionButton
var _search_input: LineEdit
var _search_count_lbl: Label
var _data_source_lbl: Label
var _resolve_conflict_btn: Button
var _zoom_lbl: Label
var _canvas: GraphCanvasScript
var _side_tabs: TabContainer
var _node_header_lbl: Label
var _open_wb_btn: Button
var _jump_btn: Button
var _detail_box: TextEdit
var _audit_summary_lbl: Label
var _audit_list: ItemList
var _audit_detail_lbl: Label


func _init() -> void:
	name = "剧情关系图（分支与审计）"
	size_flags_horizontal = Control.SIZE_EXPAND_FILL
	size_flags_vertical = Control.SIZE_EXPAND_FILL
	add_theme_constant_override(&"separation", 5)


func _ready() -> void:
	_build_ui()


func bind_controller_provider(provider: Callable) -> void: _controller_provider = provider
func get_graph_canvas() -> Control: return _canvas
func get_snapshot() -> Dictionary: return _snapshot
func get_audit() -> Dictionary: return _snapshot.get("audit", {}) if _snapshot.get("audit") is Dictionary else {}


func refresh_from_live(preserve_selection: bool = true) -> void:
	var ctrl := _controller()
	_chapter_convs = Checkpoints.collect_chapter_conversations(ctrl)
	var prev_ch := _chapter if preserve_selection else ""
	var prev_conv := _conv_id if preserve_selection else ""
	var prev_entry := _entry_id if preserve_selection else ""
	var prev_node := _selected_node_id if preserve_selection else ""
	var chapters: Array = _chapter_convs.keys()
	chapters.sort()
	_suppress_pickers = true
	if _chapter_pick != null:
		_chapter_pick.clear()
		for ch_var: Variant in chapters:
			_chapter_pick.add_item(String(ch_var))
			_chapter_pick.set_item_metadata(_chapter_pick.item_count - 1, String(ch_var))
		_select_meta(_chapter_pick, prev_ch)
		_chapter = _selected_meta(_chapter_pick)
		_fill_conv_picker(prev_conv)
		_conv_id = _selected_meta(_conv_pick)
	_suppress_pickers = false
	if _conv_id.is_empty():
		_snapshot = GraphModel.build_snapshot(null, {"chapter": _chapter})
		_apply_snapshot("", false)
		return
	_rebuild_graph(prev_entry if prev_conv == _conv_id else "", prev_node if prev_conv == _conv_id else "", false)


func select_conversation(chapter: String, conv_id: String, entry_id: String = "") -> bool:
	var ctrl := _controller()
	_chapter_convs = Checkpoints.collect_chapter_conversations(ctrl)
	var ch := chapter
	if ch.is_empty():
		for k: Variant in _chapter_convs.keys():
			if conv_id in (_chapter_convs[k] as Array):
				ch = String(k)
				break
	if not _chapter_convs.has(ch) or not (conv_id in (_chapter_convs[ch] as Array)):
		return false
	_suppress_pickers = true
	if _chapter_pick != null:
		_chapter_pick.clear()
		var chapters: Array = _chapter_convs.keys()
		chapters.sort()
		for k_var: Variant in chapters:
			_chapter_pick.add_item(String(k_var))
			_chapter_pick.set_item_metadata(_chapter_pick.item_count - 1, String(k_var))
		_select_meta(_chapter_pick, ch)
	var changed := (conv_id != _conv_id or ch != _chapter)
	_chapter = ch
	_fill_conv_picker(conv_id)
	_conv_id = conv_id
	_suppress_pickers = false
	if changed:
		_clear_search()
	_rebuild_graph(entry_id, "", true)
	return true


func select_node(node_id: String, center_on: bool = false) -> bool:
	var nodes: Dictionary = _snapshot.get("nodes", {})
	if node_id.is_empty() or not nodes.has(node_id):
		return false
	_selected_node_id = node_id
	if _canvas != null:
		_canvas.select_node(node_id, center_on)
	_render_selected_node()
	return true


func search_nodes(query: String) -> Array[String]:
	if _search_input != null and _search_input.text != query:
		_search_input.text = query
	if _canvas == null:
		return []
	_search_matches = _canvas.set_search_query(query)
	_search_idx = 0 if not _search_matches.is_empty() else -1
	_update_search_label()
	if not _search_matches.is_empty():
		select_node(_search_matches[0], true)
	return _search_matches.duplicate()


func sync_to_live_runtime() -> bool:
	var ctrl := _controller()
	if ctrl == null or not ctrl.has_method("get_runtime"):
		status_message.emit("当前场景没有活跃的 DialogueController。")
		return false
	var runtime: Variant = ctrl.call("get_runtime")
	if runtime == null or not bool(runtime.call("is_active")):
		status_message.emit("当前没有进行中的对话，保持所选关系图。")
		return false
	var conv := String(runtime.call("get_active_conversation_id"))
	var nid := String(runtime.call("get_current_node_id"))
	if not select_conversation("", conv, ""):
		return false
	select_node(nid, true)
	status_message.emit("已定位当前播放节点：%s / %s" % [conv, nid])
	return true


func request_open_selected_in_workbench() -> bool:
	if _chapter.is_empty() or _conv_id.is_empty() or _selected_node_id.is_empty():
		return false
	open_in_workbench_requested.emit(_chapter, _conv_id, _selected_node_id)
	return true


func request_jump_selected_runtime() -> bool:
	if _conv_id.is_empty() or _selected_node_id.is_empty():
		return false
	jump_to_node_requested.emit(_conv_id, _selected_node_id)
	return true


func _controller() -> Node:
	return _controller_provider.call() as Node if _controller_provider.is_valid() else null


func _rebuild_graph(entry_override: String, keep_node: String, fit_view: bool) -> void:
	var ctrl := _controller()
	var resolved := GraphModel.resolve_live_conversation(ctrl, _conv_id)
	var conv: Object = resolved.get("conversation") as Object
	if not String(resolved.get("chapter", "")).is_empty():
		_chapter = String(resolved["chapter"])
	var raw_nodes: Dictionary = resolved.get("raw_nodes", {}) if resolved.get("raw_nodes") is Dictionary else {}
	var ctx := GraphModel.collect_runtime_context(ctrl, _conv_id, conv)
	var banner := GraphModel.format_data_source_banner(resolved)
	var opts := {
		"chapter": _chapter, "conversation_id": _conv_id, "raw_nodes": raw_nodes,
		"active_conv": ctx["active_conv"], "active_node": ctx["active_node"],
		"visited_nodes": ctx["visited_nodes"], "chosen_choices": ctx["chosen_choices"],
		"resolved_checks": ctx["resolved_checks"],
		"data_source": String(resolved.get("data_source", "shipped")),
		"data_source_label": String(banner["text"]),
		"chapter_has_conflict": bool(resolved.get("chapter_has_conflict", false)),
		"conflict_reason": String(resolved.get("conflict_reason", "")),
	}
	if not entry_override.is_empty():
		opts["entry_id"] = entry_override
	_snapshot = GraphModel.build_snapshot(conv, opts)
	_apply_source_banner(banner)
	_entry_id = String(_snapshot.get("entry_id", ""))
	_suppress_pickers = true
	_fill_entry_picker(_snapshot.get("node_order", []), _entry_id)
	_suppress_pickers = false
	var target_node := keep_node
	var nodes: Dictionary = _snapshot.get("nodes", {})
	if target_node.is_empty() or not nodes.has(target_node):
		var active_nid := String(_snapshot.get("active_node_id", ""))
		target_node = active_nid if not active_nid.is_empty() and nodes.has(active_nid) else _entry_id
	_apply_snapshot(target_node, fit_view)


func _apply_source_banner(banner: Dictionary) -> void:
	if _data_source_lbl != null:
		_data_source_lbl.text = String(banner["text"])
		var tint := Palette.WARN if bool(banner["is_warn"]) else (Palette.LOOK_GREEN if bool(banner["is_draft"]) else Palette.DEBUG_STRIP)
		_data_source_lbl.add_theme_color_override(&"font_color", tint)
	if _resolve_conflict_btn != null:
		_resolve_conflict_btn.visible = bool(banner["has_conflict"])


func _apply_snapshot(target_node: String, fit_view: bool) -> void:
	_selected_node_id = target_node
	if _canvas != null:
		_canvas.set_graph(_snapshot)
		if fit_view:
			_canvas.fit_all()
		_canvas.select_node(target_node, false)
	if _search_input != null and not _search_input.text.strip_edges().is_empty():
		_search_matches = _canvas.set_search_query(_search_input.text) if _canvas != null else []
		_update_search_label()
	_render_selected_node()
	_render_audit_panel()


func _render_selected_node() -> void:
	if _detail_box == null or _node_header_lbl == null:
		return
	var nodes: Dictionary = _snapshot.get("nodes", {})
	var has_node := not _selected_node_id.is_empty() and nodes.has(_selected_node_id)
	if _open_wb_btn != null:
		_open_wb_btn.disabled = not has_node
	if _jump_btn != null:
		_jump_btn.disabled = not has_node
	if not has_node:
		_node_header_lbl.text = "未选择节点"
		_detail_box.text = "点击左侧图中的任意节点查看详情、分支状态和结构审计结果。"
		return
	var info: Dictionary = nodes[_selected_node_id]
	var tags := ", ".join(info.get("state_tags", []))
	_node_header_lbl.text = "%s  [%s]" % [_selected_node_id, tags]
	var lines: Array[String] = [
		"对话：%s / %s" % [_chapter, _conv_id],
		"说话人：%s" % String(info.get("speaker", "")),
		"状态：%s（%s）" % [String(info.get("status", "")), tags],
		"",
		"正文：",
		String(info.get("text", "")),
	]
	var req: Dictionary = info.get("requires", {})
	var all_f: Array = info.get("all_flags", [])
	var not_f: Array = info.get("not_flags", [])
	if not req.is_empty() or not all_f.is_empty() or not not_f.is_empty():
		lines.append("\n条件：requires=%s all=%s not=%s" % [str(req), str(all_f), str(not_f)])
	var chk: Dictionary = info.get("check", {})
	if not chk.is_empty():
		var rec: Dictionary = info.get("check_record", {})
		var rec_str := "未检定" if rec.is_empty() else ("成功" if bool(rec.get("passed", false)) else "失败")
		lines.append(
			"\n检定：%s 难度=%s 类型=%s（%s）"
			% [String(chk.get("ability", "")), str(chk.get("difficulty", "")), String(chk.get("check_type", chk.get("kind", ""))), rec_str]
		)
	var choices: Array = info.get("choices", [])
	if not choices.is_empty():
		lines.append("\n选项（%d）：" % choices.size())
		for ch: Dictionary in choices:
			var cov := "已选" if bool(ch.get("covered", false)) else "未选"
			lines.append("  [%s] %s → %s（%s）" % [String(ch["id"]), String(ch["text"]).left(28), String(ch["next"]), cov])
	var preds: Array = info.get("predecessors", [])
	lines.append("\n前驱：%s" % (", ".join(preds) if not preds.is_empty() else "无"))
	lines.append("去向：%s" % String(info.get("target_summary", "")))
	var findings: Array = info.get("findings", [])
	if not findings.is_empty():
		lines.append("\n节点审计（%d）：" % findings.size())
		for f: Dictionary in findings:
			var cat := String(CATEGORY_LABELS.get(String(f.get("category", "")), String(f.get("category", ""))))
			lines.append("  [%s] %s" % [cat, String(f.get("message", ""))])
	_detail_box.text = "\n".join(lines)


func _render_audit_panel() -> void:
	if _audit_list == null or _audit_summary_lbl == null:
		return
	_audit_list.clear()
	_audit_items.clear()
	var stats: Dictionary = _snapshot.get("stats", {})
	_audit_summary_lbl.text = "错误 %d · 警告 %d · 循环 %d（非错误）· 未覆盖 %d" % [
		int(stats.get("errors", 0)), int(stats.get("warnings", 0)),
		int(stats.get("cycles", 0)), int(stats.get("uncovered", 0)),
	]
	var audit: Dictionary = get_audit()
	var findings: Array = audit.get("findings", [])
	if findings.is_empty():
		_audit_list.add_item("当前入口下未发现结构异常。")
		if _audit_detail_lbl != null:
			_audit_detail_lbl.text = "当前入口下未发现结构异常。"
		return
	for f: Dictionary in findings:
		var cat := String(f.get("category", ""))
		var lbl := String(CATEGORY_LABELS.get(cat, cat))
		var nid := String(f.get("node_id", ""))
		var full_txt := "[%s] %s — %s" % [lbl, nid, String(f.get("message", ""))]
		_audit_items.append(f)
		var idx := _audit_list.add_item(full_txt)
		_audit_list.set_item_tooltip(idx, full_txt)
	if _audit_detail_lbl != null:
		var first_f: Dictionary = findings[0]
		var first_cat := String(CATEGORY_LABELS.get(String(first_f.get("category", "")), String(first_f.get("category", ""))))
		_audit_detail_lbl.text = "[%s] %s — %s" % [first_cat, String(first_f.get("node_id", "")), String(first_f.get("message", ""))]


func _build_ui() -> void:
	var row1 := HBoxContainer.new()
	row1.add_theme_constant_override(&"separation", 4)
	add_child(row1)
	_chapter_pick = _opt("GraphChapterPick", 92.0)
	_chapter_pick.item_selected.connect(func(_i: int) -> void:
		if not _suppress_pickers:
			_chapter = _selected_meta(_chapter_pick)
			_suppress_pickers = true
			_fill_conv_picker("")
			_conv_id = _selected_meta(_conv_pick)
			_suppress_pickers = false
			_clear_search()
			_rebuild_graph("", "", true)
	)
	row1.add_child(_chapter_pick)
	_conv_pick = _opt("GraphConversationPick", 140.0)
	_conv_pick.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_conv_pick.item_selected.connect(func(_i: int) -> void:
		if not _suppress_pickers:
			_conv_id = _selected_meta(_conv_pick)
			_clear_search()
			_rebuild_graph("", "", true)
	)
	row1.add_child(_conv_pick)
	var entry_lbl := Label.new()
	entry_lbl.text = "入口"
	entry_lbl.add_theme_font_size_override(&"font_size", 11)
	row1.add_child(entry_lbl)
	_entry_pick = _opt("GraphEntryPick", 118.0)
	_entry_pick.item_selected.connect(func(_i: int) -> void:
		if not _suppress_pickers:
			_rebuild_graph(_selected_meta(_entry_pick), _selected_node_id, false)
	)
	row1.add_child(_entry_pick)
	row1.add_child(_btn("GraphSyncLiveButton", "定位当前", func() -> void: sync_to_live_runtime()))

	var row2 := HBoxContainer.new()
	row2.add_theme_constant_override(&"separation", 4)
	add_child(row2)
	_search_input = LineEdit.new()
	_search_input.name = "GraphSearchInput"
	_search_input.placeholder_text = "搜索节点 ID / 说话人 / 台词…"
	_search_input.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_search_input.add_theme_font_size_override(&"font_size", 12)
	_search_input.text_changed.connect(func(q: String) -> void: search_nodes(q))
	row2.add_child(_search_input)
	row2.add_child(_btn("GraphSearchNextButton", "下个匹配", _step_search))
	_search_count_lbl = Label.new()
	_search_count_lbl.name = "GraphSearchCountLabel"
	_search_count_lbl.custom_minimum_size = Vector2(38, 0)
	_search_count_lbl.add_theme_font_size_override(&"font_size", 11)
	row2.add_child(_search_count_lbl)
	row2.add_child(_btn("GraphZoomOutButton", "-", func() -> void: _canvas.zoom_out()))
	_zoom_lbl = Label.new()
	_zoom_lbl.name = "GraphZoomLabel"
	_zoom_lbl.text = "100%"
	_zoom_lbl.custom_minimum_size = Vector2(40, 0)
	_zoom_lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_zoom_lbl.add_theme_font_size_override(&"font_size", 11)
	row2.add_child(_zoom_lbl)
	row2.add_child(_btn("GraphZoomInButton", "+", func() -> void: _canvas.zoom_in()))
	row2.add_child(_btn("GraphFitButton", "适配", func() -> void: _canvas.fit_all()))
	row2.add_child(_btn("GraphFocusActiveButton", "当前", func() -> void:
		var aid := String(_snapshot.get("active_node_id", ""))
		if not aid.is_empty():
			select_node(aid, true)
	))
	row2.add_child(_btn("GraphAuditButton", "审计", func() -> void:
		_rebuild_graph(_entry_id, _selected_node_id, false)
		if _side_tabs != null:
			_side_tabs.current_tab = 1
	))

	var legend := Label.new()
	legend.text = "节点：黄=当前 绿=已访 灰=未访 橙=未覆盖 红=异常  |  连线：米=next 黄=选项 绿/红=检定成败 橙弧=循环[环]"
	legend.add_theme_font_size_override(&"font_size", 11)
	legend.add_theme_color_override(&"font_color", Palette.MUTED)
	add_child(legend)
	var src_row := HBoxContainer.new()
	src_row.name = "GraphDataSourceBar"
	src_row.add_theme_constant_override(&"separation", 6)
	add_child(src_row)
	_data_source_lbl = Label.new()
	_data_source_lbl.name = "GraphDataSourceLabel"
	_data_source_lbl.text = "数据来源：游戏原始剧情"
	_data_source_lbl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_data_source_lbl.add_theme_font_size_override(&"font_size", 11)
	_data_source_lbl.add_theme_color_override(&"font_color", Palette.DEBUG_STRIP)
	src_row.add_child(_data_source_lbl)
	_resolve_conflict_btn = _btn("GraphResolveConflictButton", "处理草稿冲突", func() -> void: resolve_conflict_requested.emit())
	_resolve_conflict_btn.add_theme_color_override(&"font_color", Palette.WARN)
	_resolve_conflict_btn.hide()
	src_row.add_child(_resolve_conflict_btn)

	var split := HSplitContainer.new()
	split.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	split.size_flags_vertical = Control.SIZE_EXPAND_FILL
	add_child(split)

	_canvas = GraphCanvasScript.new()
	_canvas.node_clicked.connect(_on_canvas_node_clicked)
	_canvas.node_double_clicked.connect(func(nid: String) -> void:
		_selected_node_id = nid
		_render_selected_node()
		request_open_selected_in_workbench()
	)
	_canvas.zoom_changed.connect(func(z: float) -> void:
		if _zoom_lbl != null:
			_zoom_lbl.text = "%d%%" % int(round(z * 100.0))
	)
	split.add_child(_canvas)

	_side_tabs = TabContainer.new()
	_side_tabs.name = "GraphSideTabs"
	_side_tabs.custom_minimum_size = Vector2(288, 0)
	_side_tabs.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_side_tabs.add_theme_font_size_override(&"font_size", 12)
	split.add_child(_side_tabs)

	var insp := VBoxContainer.new()
	insp.name = "节点详情"
	insp.add_theme_constant_override(&"separation", 4)
	_side_tabs.add_child(insp)
	_node_header_lbl = Label.new()
	_node_header_lbl.name = "GraphNodeHeader"
	_node_header_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_node_header_lbl.custom_minimum_size = Vector2(260, 0)
	_node_header_lbl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_node_header_lbl.add_theme_font_size_override(&"font_size", 12)
	_node_header_lbl.add_theme_color_override(&"font_color", Palette.DEBUG_TITLE)
	insp.add_child(_node_header_lbl)
	var act_row := HBoxContainer.new()
	act_row.add_theme_constant_override(&"separation", 4)
	insp.add_child(act_row)
	_open_wb_btn = _btn("OpenWorkbenchButton", "在工作台编辑", func() -> void: request_open_selected_in_workbench())
	_jump_btn = _btn("GraphJumpRuntimeButton", "跳至运行时", func() -> void: request_jump_selected_runtime())
	act_row.add_child(_open_wb_btn)
	act_row.add_child(_jump_btn)
	_detail_box = TextEdit.new()
	_detail_box.name = "NodeDetailBox"
	_detail_box.editable = false
	_detail_box.wrap_mode = TextEdit.LINE_WRAPPING_BOUNDARY
	_detail_box.add_theme_font_size_override(&"font_size", 12)
	_detail_box.size_flags_vertical = Control.SIZE_EXPAND_FILL
	insp.add_child(_detail_box)

	var audit_tab := VBoxContainer.new()
	audit_tab.name = "结构审计"
	audit_tab.add_theme_constant_override(&"separation", 4)
	_side_tabs.add_child(audit_tab)
	_audit_summary_lbl = Label.new()
	_audit_summary_lbl.name = "GraphAuditSummaryLabel"
	_audit_summary_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_audit_summary_lbl.custom_minimum_size = Vector2(260, 0)
	_audit_summary_lbl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_audit_summary_lbl.add_theme_font_size_override(&"font_size", 11)
	_audit_summary_lbl.add_theme_color_override(&"font_color", Palette.DEBUG_STRIP)
	audit_tab.add_child(_audit_summary_lbl)
	_audit_list = ItemList.new()
	_audit_list.name = "GraphAuditList"
	_audit_list.add_theme_font_size_override(&"font_size", 12)
	_audit_list.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_audit_list.item_selected.connect(func(idx: int) -> void:
		if idx >= 0 and idx < _audit_items.size():
			var f: Dictionary = _audit_items[idx]
			if _audit_detail_lbl != null:
				var cat := String(CATEGORY_LABELS.get(String(f.get("category", "")), String(f.get("category", ""))))
				_audit_detail_lbl.text = "[%s] %s — %s" % [cat, String(f.get("node_id", "")), String(f.get("message", ""))]
			select_node(String(f.get("node_id", "")), true)
	)
	audit_tab.add_child(_audit_list)
	_audit_detail_lbl = Label.new()
	_audit_detail_lbl.name = "GraphAuditDetailLabel"
	_audit_detail_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_audit_detail_lbl.custom_minimum_size = Vector2(260, 44)
	_audit_detail_lbl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_audit_detail_lbl.add_theme_font_size_override(&"font_size", 11)
	_audit_detail_lbl.add_theme_color_override(&"font_color", Palette.TEXT)
	audit_tab.add_child(_audit_detail_lbl)


func _clear_search() -> void:
	if _search_input != null:
		_search_input.text = ""
	_search_matches.clear()
	_search_idx = -1
	if _canvas != null:
		_canvas.set_search_query("")
	_update_search_label()


func _on_canvas_node_clicked(nid: String) -> void:
	_selected_node_id = nid
	_render_selected_node()
	if not _chapter.is_empty() and not _conv_id.is_empty() and not nid.is_empty():
		node_selected_for_sync.emit(_chapter, _conv_id, nid)


func _step_search() -> void:
	if _search_matches.is_empty():
		return
	_search_idx = (_search_idx + 1) % _search_matches.size()
	_update_search_label()
	select_node(_search_matches[_search_idx], true)


func _update_search_label() -> void:
	if _search_count_lbl != null:
		_search_count_lbl.text = "" if _search_matches.is_empty() else "%d/%d" % [_search_idx + 1, _search_matches.size()]


func _fill_conv_picker(prefer: String) -> void:
	_conv_pick.clear()
	for c_var: Variant in _chapter_convs.get(_chapter, []):
		_conv_pick.add_item(String(c_var))
		_conv_pick.set_item_metadata(_conv_pick.item_count - 1, String(c_var))
	_select_meta(_conv_pick, prefer)


func _fill_entry_picker(order: Array, prefer: String) -> void:
	if _entry_pick == null:
		return
	_entry_pick.clear()
	for nid_var: Variant in order:
		_entry_pick.add_item(String(nid_var))
		_entry_pick.set_item_metadata(_entry_pick.item_count - 1, String(nid_var))
	_select_meta(_entry_pick, prefer)


static func _selected_meta(btn: OptionButton) -> String:
	return String(btn.get_item_metadata(btn.selected)) if btn != null and btn.item_count > 0 and btn.selected >= 0 else ""


static func _select_meta(btn: OptionButton, want: String) -> void:
	for i in btn.item_count:
		if String(btn.get_item_metadata(i)) == want:
			btn.select(i)
			return
	if btn.item_count > 0:
		btn.select(0)


static func _opt(node_name: String, min_w: float) -> OptionButton:
	var btn := OptionButton.new()
	btn.name = node_name
	btn.custom_minimum_size = Vector2(min_w, 0)
	btn.fit_to_longest_item = false
	btn.clip_text = true
	btn.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	btn.add_theme_font_size_override(&"font_size", 12)
	return btn


static func _btn(node_name: String, text: String, cb: Callable) -> Button:
	var b := Button.new()
	b.name = node_name
	b.text = text
	b.add_theme_font_size_override(&"font_size", 12)
	b.pressed.connect(cb)
	return b
