extends CanvasLayer
## Integrated Developer Workbench Story Editor (F10): chapter/conversation/node
## browser, predecessor & outgoing relation view, live body editing, full choice
## editing (text, add, delete, reorder, jump to target), atomic session patch updates,
## and one-click Git-reviewable handoff bundle export.
##
## Shares one `DraftStore` with F9 `LiveStoryEditor` via `Bootstrap.shared_live_workspace()`.
## Never rewrites `res://` files directly; every mutation passes `DialoguePatch`,
## `DialogueGraph`, and `NativeChapter.compile_pair()` before publishing live.

const LAYER := 48
const Bootstrap := preload("res://scripts/story_editor/bootstrap.gd")
const Patch := preload("res://scripts/story_editor/dialogue_patch.gd")
const Bundle := preload("res://scripts/debug/workbench_patch_bundle.gd")
const WorkbenchUI := preload("res://scripts/debug/debug_story_workbench_ui.gd")

var _store: RefCounted = null
var _bound_controller: DialogueController = null
var _we_bound_provider := false
var _connected_controller: DialogueController = null
var _glossary_overlay_provider: Callable = Callable()

var _chapter := ""
var _conversation := ""
var _node := ""
var _body_original := ""
var _body_dirty := false
var _last_patch_path := ""
var _suppress_pickers := false

var _panel: PanelContainer
var _chapter_pick: OptionButton
var _conv_pick: OptionButton
var _node_pick: OptionButton
var _meta_label: Label
var _relations_label: Label
var _body_edit: TextEdit
var _dirty_label: Label
var _save_body_btn: Button
var _choices_box: VBoxContainer
var _new_choice_row: HBoxContainer
var _new_choice_text: LineEdit
var _new_choice_target: OptionButton
var _add_choice_btn: Button
var _status_layers: Label
var _notice_label: Label
var _undo_btn: Button
var _choice_editors: Dictionary = {}


func _ready() -> void:
	name = "DebugStoryWorkbench"
	layer = LAYER
	visible = false
	_build_ui()
	visibility_changed.connect(_on_visibility_changed)


func _exit_tree() -> void:
	cleanup_hooks()


func set_glossary_overlay_provider(provider: Callable) -> void:
	_glossary_overlay_provider = provider


func set_shown(shown: bool) -> void:
	visible = shown


func is_shown() -> bool:
	return visible


func _on_visibility_changed() -> void:
	if visible:
		_ensure_store_and_hooks()
		_populate_chapters()
		if not sync_to_live():
			_refresh_view()
	else:
		_disconnect_controller()


func cleanup_hooks() -> void:
	_disconnect_controller()
	if _we_bound_provider and is_instance_valid(_bound_controller):
		_bound_controller.set_author_graph_provider(Callable())
	_we_bound_provider = false
	_bound_controller = null


func _ensure_store_and_hooks() -> void:
	if _store == null:
		_store = Bootstrap.shared_live_workspace()
	var ctrl := _controller()
	if ctrl != null and ctrl != _bound_controller:
		if not ctrl._author_graph.is_valid():
			ctrl.set_author_graph_provider(_store.graph_override)
			_bound_controller = ctrl
			_we_bound_provider = true
	if ctrl != null and ctrl != _connected_controller:
		_disconnect_controller()
		_connected_controller = ctrl
		if not ctrl.line_presented.is_connected(_on_live_line_presented):
			ctrl.line_presented.connect(_on_live_line_presented)


func _disconnect_controller() -> void:
	if is_instance_valid(_connected_controller):
		if _connected_controller.line_presented.is_connected(_on_live_line_presented):
			_connected_controller.line_presented.disconnect(_on_live_line_presented)
	_connected_controller = null


func _on_live_line_presented(_line: Dictionary) -> void:
	if visible and not _body_dirty:
		sync_to_live()


func _controller() -> DialogueController:
	var tree := get_tree()
	if tree == null or tree.current_scene == null:
		return null
	return tree.current_scene.get_node_or_null(^"DialogueController") as DialogueController


## Selects the node currently playing in the live DialogueController.
func sync_to_live() -> bool:
	_ensure_store_and_hooks()
	var ctrl := _controller()
	if ctrl == null or ctrl.get_mode() != DialogueController.Mode.CONVERSATION:
		return false
	var line := ctrl.get_current_line()
	var conv := String(line.get("conversation_id", ""))
	var nid := String(line.get("node_id", ""))
	var ch := String(_store.call("chapter_for", conv))
	if ch.is_empty() or conv.is_empty() or nid.is_empty():
		return false
	return select_address(ch, conv, nid)


## Explicitly selects a chapter / conversation / node in the workbench.
func select_address(chapter: String, conv: String, node_id: String) -> bool:
	_ensure_store_and_hooks()
	var ch_ids: Array = _store.call("chapter_ids")
	if chapter not in ch_ids:
		return false
	var conv_ids: Array = _store.call("conversation_ids", chapter)
	if conv not in conv_ids:
		return false
	var rows: Array = _store.call("nodes_for", chapter, conv)
	if Patch.find_record(rows, node_id).is_empty():
		return false
	_chapter = chapter
	_conversation = conv
	_node = node_id
	_refresh_view()
	return true


## Returns predecessor and outgoing links for a node inside its conversation.
func get_node_relations(chapter: String, conv: String, node_id: String) -> Dictionary:
	_ensure_store_and_hooks()
	var rows: Array = _store.call("nodes_for", chapter, conv)
	var predecessors: Array[String] = []
	var outgoing: Array[String] = []
	var cur := Patch.find_record(rows, node_id)
	for i in rows.size():
		var row: Dictionary = rows[i]
		var rid := String(row.get("id", ""))
		var next_val: Variant = Patch.continuation(rows, row)
		if next_val is String and next_val == node_id and Patch.choices_at(row).is_empty():
			_append_unique(predecessors, "%s (next)" % rid)
		for opt: Dictionary in Patch.choices_at(row):
			if String(opt.get("next", "")) == node_id:
				_append_unique(predecessors, "%s[%s]" % [rid, String(opt.get("id", ""))])
		var chk: Variant = row.get("check")
		if chk is Dictionary:
			if String((chk as Dictionary).get("success_next", "")) == node_id:
				_append_unique(predecessors, "%s (检定成功)" % rid)
			if String((chk as Dictionary).get("failure_next", "")) == node_id:
				_append_unique(predecessors, "%s (检定失败)" % rid)
	if not cur.is_empty():
		var choices := Patch.choices_at(cur)
		if not choices.is_empty():
			for opt: Dictionary in choices:
				outgoing.append("[%s] → %s" % [String(opt.get("id", "")), String(opt.get("next", "结束"))])
		else:
			var direct: Variant = Patch.continuation(rows, cur)
			outgoing.append(String(direct) if direct is String and not direct.is_empty() else "（会话结束）")
		var cur_chk: Variant = cur.get("check")
		if cur_chk is Dictionary:
			outgoing.append("检定成功 → %s" % String((cur_chk as Dictionary).get("success_next", "结束")))
			outgoing.append("检定失败 → %s" % String((cur_chk as Dictionary).get("failure_next", "结束")))
	return {"predecessors": predecessors, "outgoing": outgoing}


## Validates, persists, refreshes live dialogue, and updates the session patch JSON.
func save_body_text(new_text: String) -> Dictionary:
	_ensure_store_and_hooks()
	if _chapter.is_empty() or _conversation.is_empty() or _node.is_empty():
		return _fail("请先选择一个有效节点。")
	if L10n.current != Patch.LOCALE:
		return _fail("剧情主稿只编辑简中（zh-CN）；请先切回简体中文再保存。")
	var addr := _addr()
	var before := String(_store.call("live_body_anchor", addr))
	var ok := bool(_store.call("apply_live_text", addr, before, new_text))
	if not ok:
		return _fail(String(_store.get("error")))
	return _after_mutation("正文已保存并实时应用。")


## Saves one choice's wording, persists draft, updates live game and session patch.
func save_choice_text(choice_id: String, new_text: String) -> Dictionary:
	_ensure_store_and_hooks()
	if L10n.current != Patch.LOCALE:
		return _fail("剧情主稿只编辑简中（zh-CN）；请先切回简体中文再保存。")
	var addr := _addr(choice_id)
	var before := String(_store.call("editable_text", _chapter, _conversation, _node, choice_id))
	var ok := bool(_store.call("apply_live_choice_text", addr, before, new_text))
	if not ok:
		return _fail(String(_store.get("error")))
	return _after_mutation("选项 %s 已保存并实时应用。" % choice_id)


func add_choice_live(text: String, target_node: String) -> String:
	_ensure_store_and_hooks()
	if L10n.current != Patch.LOCALE:
		_set_notice("剧情主稿只编辑简中（zh-CN）；请先切回简体中文再新增。")
		return ""
	var cid := String(_store.call("apply_live_choice_add", _addr(), text, target_node))
	if cid.is_empty():
		_set_notice("新增失败：" + String(_store.get("error")))
		return ""
	_after_mutation("已新增选项 %s 并实时应用。" % cid)
	return cid


func delete_choice_live(choice_id: String) -> bool:
	_ensure_store_and_hooks()
	if not bool(_store.call("apply_live_choice_delete", _addr(), choice_id)):
		_set_notice("删除失败：" + String(_store.get("error")))
		return false
	_after_mutation("已删除选项 %s 并实时应用。" % choice_id)
	return true


func move_choice_live(choice_id: String, delta: int) -> bool:
	_ensure_store_and_hooks()
	if not bool(_store.call("apply_live_choice_move", _addr(), choice_id, delta)):
		var err := String(_store.get("error"))
		if not err.is_empty():
			_set_notice("调整顺序失败：" + err)
		return false
	_after_mutation("已调整选项 %s 顺序并实时应用。" % choice_id)
	return true


func jump_to_selected_node() -> bool:
	var ctrl := _controller()
	if ctrl == null or _conversation.is_empty() or _node.is_empty():
		_set_notice("无法跳转：当前场景没有 DialogueController 或未选节点。")
		return false
	_ensure_store_and_hooks()
	var ok := bool(ctrl.call("jump_to_node_debug", StringName(_conversation), StringName(_node)))
	_set_notice("已跳转至 %s / %s。" % [_conversation, _node] if ok else "跳转失败：未找到目标节点。")
	return ok


func jump_to_choice_target(choice_id: String) -> bool:
	_ensure_store_and_hooks()
	var node := _selected_node()
	var opt := Patch.find_record(Patch.choices_at(node), choice_id)
	var target := String(opt.get("next", ""))
	if target.is_empty():
		_set_notice("该选项没有目标节点（可能直接结束会话）。")
		return false
	var ctrl := _controller()
	if ctrl == null:
		_set_notice("无法跳转：当前场景没有 DialogueController。")
		return false
	var ok := bool(ctrl.call("jump_to_node_debug", StringName(_conversation), StringName(target)))
	if ok:
		select_address(_chapter, _conversation, target)
		_set_notice("已跳转并定位到目标节点 %s。" % target)
	else:
		_set_notice("跳转目标 %s 失败。" % target)
	return ok


func undo_last() -> bool:
	_ensure_store_and_hooks()
	if not bool(_store.call("undo")):
		_set_notice("没有可撤销的剧情修改。")
		return false
	_store.call("save_editor_state")
	_after_mutation("已撤销上一次修改。")
	return true


func export_commit_bundle(target_dir: String = "") -> Dictionary:
	_ensure_store_and_hooks()
	var overlay: RefCounted = null
	if _glossary_overlay_provider.is_valid():
		overlay = _glossary_overlay_provider.call() as RefCounted
	var result := Bundle.export_handoff_bundle(_store, overlay, target_dir)
	_set_notice(String(result.get("summary", "")))
	_update_status_layers()
	return result


func get_status_summary() -> Dictionary:
	_ensure_store_and_hooks()
	return {
		"chapter": _chapter,
		"conversation": _conversation,
		"node": _node,
		"body_dirty": _body_dirty,
		"applied_changes": int(_store.call("change_count")),
		"journal_sequence": Bundle.journal_sequence(_store),
		"pending_en": Bundle.pending_en_count(_store),
		"patch_path": _last_patch_path,
		"modified_chapters": Bundle.applied_chapter_ids(_store),
	}


func _after_mutation(msg: String) -> Dictionary:
	var ctrl := _controller()
	var refreshed := false
	if ctrl != null:
		refreshed = DialogueAuthorMode.refresh_live_workbench(ctrl)
	var patch_res := Bundle.write_session_story_patch(_store)
	if bool(patch_res.get("ok", false)):
		_last_patch_path = String(patch_res.get("absolute_path", ""))
	else:
		msg += "（补丁写入异常：%s）" % String(patch_res.get("error", ""))
	_body_dirty = false
	_refresh_view()
	var tail := "（已刷新当前画面）" if refreshed else "（已写入运行图，下次进入该节点可见）"
	_set_notice(msg + tail)
	return {"ok": bool(patch_res.get("ok", false)), "patch_path": _last_patch_path, "refreshed": refreshed, "error": ""}


func _fail(reason: String) -> Dictionary:
	_set_notice("未应用：" + reason)
	return {"ok": false, "patch_path": _last_patch_path, "refreshed": false, "error": reason}


func _addr(choice_id: String = "") -> Dictionary:
	return {"chapter": _chapter, "conversation": _conversation, "node": _node, "choice": choice_id}


func _selected_node() -> Dictionary:
	if _store == null or _chapter.is_empty() or _conversation.is_empty() or _node.is_empty():
		return {}
	return Patch.find_record(_store.call("nodes_for", _chapter, _conversation), _node)


func _populate_chapters() -> void:
	var prev := _suppress_pickers
	_suppress_pickers = true
	_chapter_pick.clear()
	var chapters: Array = _store.call("chapter_ids")
	for ch: Variant in chapters:
		_chapter_pick.add_item(String(ch))
		_chapter_pick.set_item_metadata(_chapter_pick.item_count - 1, String(ch))
	if _chapter not in chapters and not chapters.is_empty():
		_chapter = String(chapters[0])
	_select_option_meta(_chapter_pick, _chapter)
	_suppress_pickers = prev


func _refresh_view() -> void:
	if _store == null:
		return
	_suppress_pickers = true
	_populate_chapters()
	_conv_pick.clear()
	var convs: Array = _store.call("conversation_ids", _chapter)
	for c: Variant in convs:
		_conv_pick.add_item(String(c))
		_conv_pick.set_item_metadata(_conv_pick.item_count - 1, String(c))
	if _conversation not in convs:
		_conversation = String(convs[0]) if not convs.is_empty() else ""
	_select_option_meta(_conv_pick, _conversation)
	_node_pick.clear()
	var rows: Array = _store.call("nodes_for", _chapter, _conversation)
	for i in rows.size():
		var row: Dictionary = rows[i]
		var nid := String(row.get("id", ""))
		var snip := String(row.get("text", "")).replace("\n", " ").left(20)
		_node_pick.add_item("%d. %s · %s" % [i + 1, nid, snip])
		_node_pick.set_item_metadata(_node_pick.item_count - 1, nid)
	if Patch.find_record(rows, _node).is_empty():
		_node = String(rows[0].get("id", "")) if not rows.is_empty() else ""
	_select_option_meta(_node_pick, _node)
	_suppress_pickers = false

	var cur := _selected_node()
	var speaker := String(cur.get("speaker", "-"))
	_meta_label.text = "章节: %s  ·  会话: %s  ·  节点: %s  ·  说话人: %s" % [
		_chapter, _conversation, _node, speaker
	]
	var rel := get_node_relations(_chapter, _conversation, _node)
	var preds: Array = rel["predecessors"]
	var outs: Array = rel["outgoing"]
	_relations_label.text = "前驱 (←): %s\n后续 (→): %s" % [
		"、".join(preds) if not preds.is_empty() else "（起始节点/无）",
		"  |  ".join(outs) if not outs.is_empty() else "（无）",
	]
	_body_original = String(_store.call("editable_text", _chapter, _conversation, _node, ""))
	_body_edit.text = _body_original
	_body_dirty = false
	_dirty_label.text = "已同步运行时"
	_rebuild_choices(cur)
	_undo_btn.disabled = not bool(_store.call("can_undo"))
	_update_status_layers()


func _rebuild_choices(cur: Dictionary) -> void:
	for child in _choices_box.get_children():
		child.free()
	_choice_editors.clear()
	var choices := Patch.choices_at(cur)
	var can_struct := Patch.can_add_choice(cur)
	if choices.is_empty():
		var empty := Label.new()
		empty.text = "当前节点没有选项。"
		empty.add_theme_font_size_override(&"font_size", 12)
		empty.add_theme_color_override(&"font_color", Palette.MUTED)
		_choices_box.add_child(empty)
	for i in choices.size():
		var opt: Dictionary = choices[i]
		var cid := String(opt.get("id", ""))
		var target := String(opt.get("next", ""))
		var row := HBoxContainer.new()
		row.add_theme_constant_override(&"separation", 4)
		var tag := Label.new()
		tag.text = "[%d] %s → %s" % [i, cid, target if not target.is_empty() else "结束"]
		tag.custom_minimum_size = Vector2(180, 0)
		tag.add_theme_font_size_override(&"font_size", 11)
		tag.add_theme_color_override(&"font_color", Palette.ACCENT)
		row.add_child(tag)
		var edit := LineEdit.new()
		edit.name = "ChoiceText_%s" % cid
		edit.text = String(opt.get("text", ""))
		edit.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		row.add_child(edit)
		_choice_editors[cid] = edit
		var save_btn := WorkbenchUI.mini_btn("存", func() -> void: save_choice_text(cid, edit.text))
		row.add_child(save_btn)
		var jump_btn := WorkbenchUI.mini_btn("跳转", func() -> void: jump_to_choice_target(cid))
		jump_btn.disabled = target.is_empty()
		row.add_child(jump_btn)
		var up_btn := WorkbenchUI.mini_btn("↑", func() -> void: move_choice_live(cid, -1))
		up_btn.disabled = not can_struct or i == 0
		row.add_child(up_btn)
		var dn_btn := WorkbenchUI.mini_btn("↓", func() -> void: move_choice_live(cid, 1))
		dn_btn.disabled = not can_struct or i >= choices.size() - 1
		row.add_child(dn_btn)
		var del_btn := WorkbenchUI.mini_btn("删", func() -> void: delete_choice_live(cid))
		del_btn.disabled = not can_struct or choices.size() <= 1
		row.add_child(del_btn)
		_choices_box.add_child(row)

	_new_choice_row.visible = can_struct
	if can_struct:
		_new_choice_target.clear()
		var targets: Array = _store.call("choice_targets", _chapter, _conversation, _node)
		for t: Dictionary in targets:
			var tid := String(t.get("id", ""))
			var snip := String(t.get("text", "")).replace("\n", " ").left(18)
			_new_choice_target.add_item("%s · %s" % [tid, snip])
			_new_choice_target.set_item_metadata(_new_choice_target.item_count - 1, tid)
		_add_choice_btn.disabled = targets.is_empty()


func _update_status_layers() -> void:
	if _store == null:
		return
	var changes := int(_store.call("change_count"))
	var seq := Bundle.journal_sequence(_store)
	var pend_en := Bundle.pending_en_count(_store)
	var patch_str := _last_patch_path if not _last_patch_path.is_empty() else "（保存后自动生成）"
	_status_layers.text = (
		"① 未保存输入：%s  |  ② 运行时已应用/本地草稿：%d 项（序列 #%d · 待译 EN %d 项）\n"
		+ "③ 待提交补丁：%s\n"
		+ "④ 正式源码（res://）：未直接改写（需通过审阅工具 / Agent 提交）"
	) % ["有" if _body_dirty else "无", changes, seq, pend_en, patch_str]


func _copy_patch_path() -> void:
	if _last_patch_path.is_empty():
		_set_notice("尚未生成补丁文件；先保存一次修改。")
	elif DisplayServer.get_name() == "headless":
		_set_notice("无剪贴板（headless）：%s" % _last_patch_path)
	else:
		DisplayServer.clipboard_set(_last_patch_path)
		_set_notice("已复制：%s" % _last_patch_path)


func _set_notice(text: String) -> void:
	if _notice_label != null:
		_notice_label.text = text


func _select_option_meta(btn: OptionButton, want: String) -> void:
	for i in btn.item_count:
		if String(btn.get_item_metadata(i)) == want:
			btn.select(i)
			return
	if btn.item_count > 0:
		btn.select(0)


func _append_unique(arr: Array[String], val: String) -> void:
	if val not in arr:
		arr.append(val)


func _build_ui() -> void:
	var refs := WorkbenchUI.build_panel(self)
	_panel = refs["panel"]
	_chapter_pick = refs["chapter_pick"]
	_conv_pick = refs["conv_pick"]
	_node_pick = refs["node_pick"]
	_meta_label = refs["meta_label"]
	_relations_label = refs["relations_label"]
	_body_edit = refs["body_edit"]
	_dirty_label = refs["dirty_label"]
	_save_body_btn = refs["save_body_btn"]
	_choices_box = refs["choices_box"]
	_new_choice_row = refs["new_choice_row"]
	_new_choice_text = refs["new_choice_text"]
	_new_choice_target = refs["new_choice_target"]
	_add_choice_btn = refs["add_choice_btn"]
	_status_layers = refs["status_layers"]
	_notice_label = refs["notice_label"]
	_undo_btn = refs["undo_btn"]

	_chapter_pick.item_selected.connect(func(idx: int) -> void:
		if _suppress_pickers:
			return
		_chapter = String(_chapter_pick.get_item_metadata(idx))
		_conversation = ""
		_node = ""
		_refresh_view()
	)
	_conv_pick.item_selected.connect(func(idx: int) -> void:
		if _suppress_pickers:
			return
		_conversation = String(_conv_pick.get_item_metadata(idx))
		_node = ""
		_refresh_view()
	)
	_node_pick.item_selected.connect(func(idx: int) -> void:
		if _suppress_pickers:
			return
		_node = String(_node_pick.get_item_metadata(idx))
		_refresh_view()
	)
	_body_edit.text_changed.connect(func() -> void:
		_body_dirty = _body_edit.text != _body_original
		_dirty_label.text = "未保存修改" if _body_dirty else "已同步运行时"
		_dirty_label.add_theme_color_override(&"font_color", Palette.WARN if _body_dirty else Palette.LOOK_GREEN)
		_update_status_layers()
	)
