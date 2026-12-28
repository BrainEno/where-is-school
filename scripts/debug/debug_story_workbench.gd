extends CanvasLayer
## Integrated Developer Workbench Story Editor (F10): chapter/conversation/node
## browser, predecessor & outgoing relation view, live body editing, full choice
## editing (text, add, delete, reorder, jump to target), atomic session patch updates,
## one-click Git-reviewable handoff bundle export, and unified unsaved-edit protection.
##
## Shares one `DraftStore` with F9 `LiveStoryEditor` via `Bootstrap.shared_live_workspace()`.
## Never rewrites `res://` files directly; every mutation passes `DialoguePatch`,
## `DialogueGraph`, and `NativeChapter.compile_pair()` before publishing live.

const LAYER := 51
const Bootstrap := preload("res://scripts/story_editor/bootstrap.gd")
const Patch := preload("res://scripts/story_editor/dialogue_patch.gd")
const Bundle := preload("res://scripts/debug/workbench_patch_bundle.gd")
const WorkbenchUI := preload("res://scripts/debug/debug_story_workbench_ui.gd")
const WorkbenchState := preload("res://scripts/debug/debug_story_workbench_state.gd")
const ConflictPanel := preload("res://scripts/story_editor/live_conflict_panel.gd")

var _store: RefCounted = null
var _connected_store: RefCounted = null
var _bound_controller: DialogueController = null
var _we_bound_provider := false
var _connected_controller: DialogueController = null
var _glossary_overlay_provider: Callable = Callable()
var _conflict_panel: ConflictPanel = null
var _search_matches: Array[Dictionary] = []

var _chapter := ""
var _conversation := ""
var _node := ""
var _body_original := ""
var _body_dirty := false
var _choice_originals: Dictionary = {}
var _choice_order: Array[String] = []
var _choice_tags: Dictionary = {}
var _choice_editors: Dictionary = {}
var _last_patch_path := ""
var _last_patch_error := ""
var _session_patch_path := ""
var _suppress_pickers := false
var _is_saving := false
var _allow_hide := false
var _suppress_visibility := false
var _pending_transition: Dictionary = {}
var _viewport_connected: Viewport = null
var _ui: Dictionary = {}


func _ready() -> void:
	name = "DebugStoryWorkbench"
	layer = LAYER
	visible = false
	_ui = WorkbenchUI.build_panel(self)
	WorkbenchUI.wire_picker_signals(self, _ui)
	_conflict_panel = ConflictPanel.new()
	_conflict_panel.conflict_resolved.connect(_on_conflict_resolved)
	add_child(_conflict_panel)
	_viewport_connected = get_viewport()
	if _viewport_connected != null and not _viewport_connected.size_changed.is_connected(_fit_panel):
		_viewport_connected.size_changed.connect(_fit_panel)
	visibility_changed.connect(_on_visibility_changed)


func _exit_tree() -> void:
	if _viewport_connected != null and is_instance_valid(_viewport_connected):
		if _viewport_connected.size_changed.is_connected(_fit_panel):
			_viewport_connected.size_changed.disconnect(_fit_panel)
	_viewport_connected = null
	cleanup_hooks()


func _input(event: InputEvent) -> void:
	if not visible or not is_confirm_open():
		return
	var key := event as InputEventKey
	if key != null and key.pressed and not key.echo and key.keycode == KEY_ESCAPE:
		get_viewport().set_input_as_handled()
		_on_confirm_cancel()


func set_glossary_overlay_provider(provider: Callable) -> void:
	_glossary_overlay_provider = provider


func set_session_patch_path(path: String) -> void:
	_session_patch_path = path


func set_shown(shown: bool, force: bool = false) -> void:
	if shown:
		visible = true
	elif force:
		_close_unchecked()
	else:
		request_close()


func request_close(on_closed: Callable = Callable()) -> bool:
	if not visible:
		if on_closed.is_valid():
			on_closed.call()
		return true
	return _request_transition("close", "关闭剧情工作台", func() -> void:
		_close_unchecked()
		if on_closed.is_valid():
			on_closed.call()
	)


func _close_unchecked() -> void:
	_pending_transition.clear()
	(_ui["confirm_overlay"] as ColorRect).visible = false
	_allow_hide = true
	visible = false
	_allow_hide = false


func is_shown() -> bool:
	return visible


func is_confirm_open() -> bool:
	return _ui.has("confirm_overlay") and (_ui["confirm_overlay"] as ColorRect).visible


func get_dirty_fields() -> Array[Dictionary]:
	return WorkbenchState.collect_dirty_fields(
		_ui.get("body_edit") as TextEdit, _body_original, _choice_editors, _choice_originals,
		_choice_order, _ui.get("new_choice_row") as Control, _ui.get("new_choice_text") as LineEdit
	)


func has_unsaved_changes() -> bool:
	return not get_dirty_fields().is_empty()


func _on_visibility_changed() -> void:
	if _suppress_visibility:
		return
	if visible:
		_ensure_store_and_hooks()
		_fit_panel()
		if has_unsaved_changes():
			_sync_pickers_to_current()
			_update_dirty_indicators()
		else:
			_chapter = WorkbenchUI.populate_chapters(_ui["chapter_pick"] as OptionButton, _store, _chapter)
			if not _sync_to_live_unchecked():
				_refresh_view()
	else:
		if not _allow_hide and not is_queued_for_deletion() and is_inside_tree() and has_unsaved_changes():
			_suppress_visibility = true
			visible = true
			_suppress_visibility = false
			request_close()
			return
		_pending_transition.clear()
		if _ui.has("confirm_overlay"):
			(_ui["confirm_overlay"] as ColorRect).visible = false
		_disconnect_controller()


func _fit_panel() -> void:
	var vp := get_viewport()
	if vp != null and _ui.has("panel"):
		WorkbenchUI.fit_panel_to_viewport(_ui["panel"] as PanelContainer, vp.get_visible_rect().size)


func cleanup_hooks() -> void:
	_disconnect_controller()
	if _connected_store != null and _connected_store.has_signal("workspace_changed") and _connected_store.is_connected("workspace_changed", _on_workspace_changed):
		_connected_store.disconnect("workspace_changed", _on_workspace_changed)
	_connected_store = null
	if _we_bound_provider and is_instance_valid(_bound_controller):
		_bound_controller.set_author_graph_provider(Callable())
	_we_bound_provider = false
	_bound_controller = null


func _ensure_store_and_hooks() -> void:
	if _store == null:
		_store = Bootstrap.shared_live_workspace()
	if _store != null and _store != _connected_store:
		if _connected_store != null and _connected_store.has_signal("workspace_changed") and _connected_store.is_connected("workspace_changed", _on_workspace_changed):
			_connected_store.disconnect("workspace_changed", _on_workspace_changed)
		_connected_store = _store
		if _store.has_signal("workspace_changed") and not _store.is_connected("workspace_changed", _on_workspace_changed):
			_store.connect("workspace_changed", _on_workspace_changed)
	var ctrl := _controller()
	if ctrl != null and not ctrl._author_graph.is_valid():
		ctrl.set_author_graph_provider(_store.graph_override)
		_bound_controller = ctrl
		_we_bound_provider = true
	if ctrl != null and ctrl != _connected_controller:
		_disconnect_controller()
		_connected_controller = ctrl
		if not ctrl.line_presented.is_connected(_on_live_line_presented):
			ctrl.line_presented.connect(_on_live_line_presented)
		if not ctrl.author_line_refreshed.is_connected(_on_author_line_refreshed):
			ctrl.author_line_refreshed.connect(_on_author_line_refreshed)


func _on_workspace_changed() -> void:
	if not visible or _is_saving or is_confirm_open():
		return
	if has_unsaved_changes():
		WorkbenchState.apply_edit_lock_state(_ui, _store, _choice_editors)
		_update_status_layers()
		_set_notice("检测到外部工作区更新，已保留当前未保存输入。", true)
	else:
		_refresh_view()


func open_conflict_recovery() -> void:
	_ensure_store_and_hooks()
	if _conflict_panel != null:
		_conflict_panel.open_for_store(_store)


func _on_conflict_resolved(action: String, _result: Dictionary) -> void:
	var ctrl := _controller()
	if ctrl != null:
		DialogueAuthorMode.refresh_live_workbench(ctrl)
	_refresh_view()
	_set_notice("安全迁移已完成，编辑已恢复。" if action == "migrate" else "已备份并丢弃冲突草稿，编辑已恢复。", false)


func search_story(query: String, limit: int = 24) -> Array[Dictionary]:
	_ensure_store_and_hooks()
	_search_matches = _store.call("find_fields", query, limit)
	WorkbenchState.populate_search_results(_ui.get("search_results") as ItemList, _ui.get("search_input") as LineEdit, _search_matches, query)
	return _search_matches.duplicate()


func _on_search_result_selected(idx: int) -> void:
	if idx < 0 or idx >= _search_matches.size():
		return
	var m: Dictionary = _search_matches[idx]
	select_address(String(m.get("chapter", "")), String(m.get("conversation", "")), String(m.get("node", "")))


func _disconnect_controller() -> void:
	if is_instance_valid(_connected_controller):
		if _connected_controller.line_presented.is_connected(_on_live_line_presented):
			_connected_controller.line_presented.disconnect(_on_live_line_presented)
		if _connected_controller.author_line_refreshed.is_connected(_on_author_line_refreshed):
			_connected_controller.author_line_refreshed.disconnect(_on_author_line_refreshed)
	_connected_controller = null


func _on_live_line_presented(_line: Dictionary) -> void:
	if not visible or _is_saving or is_confirm_open():
		return
	if has_unsaved_changes():
		_set_notice("游戏已推进到新对白，因存在未保存修改未自动切换；可保存后点「同步当前句」。", true)
		return
	_sync_to_live_unchecked()


func _on_author_line_refreshed() -> void:
	if visible and not _is_saving and not is_confirm_open() and not has_unsaved_changes():
		_refresh_view()


func _controller() -> DialogueController:
	var tree := get_tree()
	return tree.current_scene.get_node_or_null(^"DialogueController") as DialogueController if tree != null and tree.current_scene != null else null


func _live_address() -> Dictionary:
	_ensure_store_and_hooks()
	var ctrl := _controller()
	if ctrl == null or ctrl.get_mode() != DialogueController.Mode.CONVERSATION:
		return {}
	var line := ctrl.get_current_line()
	var conv := String(line.get("conversation_id", ""))
	var nid := String(line.get("node_id", ""))
	var ch := String(_store.call("chapter_for", conv))
	return {} if ch.is_empty() or conv.is_empty() or nid.is_empty() else {"chapter": ch, "conversation": conv, "node": nid}


func _sync_to_live_unchecked() -> bool:
	var addr := _live_address()
	if addr.is_empty():
		return false
	_apply_address_unchecked(String(addr["chapter"]), String(addr["conversation"]), String(addr["node"]))
	return true


## Selects the node currently playing in the live DialogueController (guarded).
func sync_to_live() -> bool:
	var addr := _live_address()
	if addr.is_empty():
		_set_notice("当前没有正在进行的对白，无法同步。", true)
		return false
	var ch := String(addr["chapter"])
	var conv := String(addr["conversation"])
	var nid := String(addr["node"])
	return _request_transition("sync_live", "同步到当前播放对白（%s / %s）" % [conv, nid], func() -> void: _apply_address_unchecked(ch, conv, nid))


## Explicitly selects a chapter / conversation / node in the workbench (guarded).
func select_address(chapter: String, conv: String, node_id: String) -> bool:
	_ensure_store_and_hooks()
	if chapter not in _store.call("chapter_ids") or conv not in _store.call("conversation_ids", chapter):
		return false
	if Patch.find_record(_store.call("nodes_for", chapter, conv), node_id).is_empty():
		return false
	if chapter == _chapter and conv == _conversation and node_id == _node and not has_unsaved_changes():
		_refresh_view()
		return true
	return _request_transition("address", "切换到 %s / %s / %s" % [chapter, conv, node_id], func() -> void: _apply_address_unchecked(chapter, conv, node_id))


func _on_picker_selected(kind: String, idx: int) -> void:
	if _suppress_pickers:
		return
	if kind == "chapter":
		var target := String((_ui["chapter_pick"] as OptionButton).get_item_metadata(idx))
		if target != _chapter:
			_request_transition("chapter", "切换章节至 %s" % target, func() -> void: _apply_address_unchecked(target, "", ""))
	elif kind == "conversation":
		var target := String((_ui["conv_pick"] as OptionButton).get_item_metadata(idx))
		if target != _conversation:
			_request_transition("conversation", "切换会话至 %s" % target, func() -> void: _apply_address_unchecked(_chapter, target, ""))
	elif kind == "node":
		var target := String((_ui["node_pick"] as OptionButton).get_item_metadata(idx))
		if target != _node:
			_request_transition("node", "切换节点至 %s" % target, func() -> void: _apply_address_unchecked(_chapter, _conversation, target))


func _apply_address_unchecked(chapter: String, conv: String, node_id: String) -> void:
	_chapter = chapter
	_conversation = conv
	_node = node_id
	_refresh_view()


func get_node_relations(chapter: String, conv: String, node_id: String) -> Dictionary:
	_ensure_store_and_hooks()
	return WorkbenchState.get_node_relations(_store, chapter, conv, node_id)


func _request_transition(kind: String, label: String, action: Callable, is_undo: bool = false) -> bool:
	if _is_saving or not _pending_transition.is_empty():
		_sync_pickers_to_current()
		return false
	if not has_unsaved_changes():
		action.call()
		return true
	_sync_pickers_to_current()
	_pending_transition = {"kind": kind, "label": label, "action": action, "is_undo": is_undo}
	WorkbenchUI.show_confirm_modal(_ui, WorkbenchState.format_confirm_message(label, get_dirty_fields(), is_undo), is_undo)
	return false


func _on_confirm_save() -> void:
	if _is_saving or _pending_transition.is_empty():
		return
	var pending := _pending_transition
	_pending_transition = {}
	(_ui["confirm_overlay"] as ColorRect).visible = false
	var res := save_all_dirty()
	if not bool(res.get("ok", false)):
		return
	if bool(pending.get("is_undo", false)):
		_set_notice("已先保存当前修改（未执行撤销）；如需回退请再次点击撤销。", false)
		return
	(pending["action"] as Callable).call()


func _on_confirm_discard() -> void:
	if _is_saving or _pending_transition.is_empty():
		return
	var pending := _pending_transition
	_pending_transition = {}
	(_ui["confirm_overlay"] as ColorRect).visible = false
	_clear_unsaved_inputs()
	(pending["action"] as Callable).call()


func _on_confirm_cancel() -> void:
	_pending_transition.clear()
	(_ui["confirm_overlay"] as ColorRect).visible = false
	_sync_pickers_to_current()
	_update_dirty_indicators()
	_set_notice("已取消操作，未保存修改已保留。", false)


func _clear_unsaved_inputs() -> void:
	WorkbenchState.clear_unsaved_inputs(
		_ui.get("body_edit") as TextEdit, _body_original, _choice_editors,
		_choice_originals, _ui.get("new_choice_text") as LineEdit
	)
	_update_dirty_indicators()


## Validates and saves all unsaved body/choice edits atomically before publishing.
func save_all_dirty() -> Dictionary:
	_ensure_store_and_hooks()
	if _is_saving:
		return _fail("正在保存中，请稍候。")
	var dirty := get_dirty_fields()
	if dirty.is_empty():
		if not _last_patch_error.is_empty() and int(_store.call("change_count")) > 0:
			return _finalize_mutation("已重试写入待提交补丁。", {})
		_set_notice("没有未保存的修改。", false)
		return {"ok": true, "saved_count": 0, "patch_path": _last_patch_path, "refreshed": false, "error": ""}
	var target_btn := _ui["new_choice_target"] as OptionButton
	var check := WorkbenchState.validate_dirty_batch(_store, _chapter, _conversation, _node, dirty, target_btn)
	if not bool(check.get("ok", false)):
		return _fail(String(check.get("error", "输入校验未通过。")))
	_is_saving = true
	var res := WorkbenchState.commit_dirty_fields(_store, _chapter, _conversation, _node, dirty, target_btn)
	var saved_keys: Array[String] = res["saved_keys"]
	var saved_count := int(res["saved_count"])
	if not bool(res.get("ok", false)):
		var remaining := WorkbenchState.capture_unsaved_drafts(dirty, saved_keys)
		if saved_count > 0:
			_finalize_mutation("已保存 %d 项，但后续保存失败：" % saved_count, remaining)
		_is_saving = false
		return _fail(String(res.get("error", "")))
	if "new_choice" in saved_keys:
		(_ui["new_choice_text"] as LineEdit).text = ""
	var out := _finalize_mutation("已保存 %d 项修改并实时应用。" % saved_count, {})
	out["saved_count"] = saved_count
	_is_saving = false
	return out


func _run_single(mode: String, choice_id: String, value: Variant, extra: Variant, exclude_keys: Array[String]) -> Dictionary:
	_ensure_store_and_hooks()
	if _is_saving:
		return _fail("正在保存中，请稍候。")
	var preserved := WorkbenchState.capture_unsaved_drafts(get_dirty_fields(), exclude_keys)
	_is_saving = true
	var res := WorkbenchState.apply_single_mutation(_store, mode, _addr(choice_id), value, extra)
	if not bool(res.get("ok", false)):
		_is_saving = false
		var err := String(res.get("error", ""))
		if not err.is_empty():
			_set_notice(err if mode != "body" and mode != "choice_text" else ("未应用：" + err), bool(res.get("warn", true)))
		return {"ok": false, "id": "", "patch_path": _last_patch_path, "refreshed": false, "error": err}
	if mode == "choice_add":
		(_ui["new_choice_text"] as LineEdit).text = ""
	var out := _finalize_mutation(String(res.get("msg", "")), preserved)
	if bool(res.get("warn", false)):
		_set_notice(String(res.get("msg", "")), true)
	out["id"] = String(res.get("id", ""))
	_is_saving = false
	return out


func save_body_text(new_text: String) -> Dictionary: return _run_single("body", "", new_text, "", ["body"])
func save_choice_text(choice_id: String, new_text: String) -> Dictionary: return _run_single("choice_text", choice_id, new_text, "", ["choice:" + choice_id])
func add_choice_live(text: String, target_node: String) -> String: return String(_run_single("choice_add", "", text, target_node, ["new_choice"]).get("id", ""))
func delete_choice_live(choice_id: String) -> bool: return bool(_run_single("choice_delete", "", choice_id, "", ["choice:" + choice_id]).get("ok", false))
func move_choice_live(choice_id: String, delta: int) -> bool: return bool(_run_single("choice_move", "", choice_id, delta, []).get("ok", false))


func jump_to_selected_node() -> bool:
	var ctrl := _controller()
	if ctrl == null or _conversation.is_empty() or _node.is_empty():
		_set_notice("无法跳转：当前场景没有 DialogueController 或未选节点。", true)
		return false
	_ensure_store_and_hooks()
	var ok := bool(ctrl.call("jump_to_node_debug", StringName(_conversation), StringName(_node)))
	_set_notice("已跳转至 %s / %s。" % [_conversation, _node] if ok else "跳转失败：未找到目标节点。", not ok)
	return ok


func jump_to_choice_target(choice_id: String) -> bool:
	_ensure_store_and_hooks()
	var target := String(Patch.find_record(Patch.choices_at(_selected_node()), choice_id).get("next", ""))
	if target.is_empty():
		_set_notice("该选项没有目标节点（可能直接结束会话）。", true)
		return false
	if _controller() == null:
		_set_notice("无法跳转：当前场景没有 DialogueController。", true)
		return false
	return _request_transition("jump_choice", "跳转到选项目标节点 %s" % target, func() -> void: _execute_jump_to_choice_target(target))


func _execute_jump_to_choice_target(target: String) -> void:
	var ctrl := _controller()
	if ctrl == null:
		_set_notice("无法跳转：当前场景没有 DialogueController。", true)
	elif bool(ctrl.call("jump_to_node_debug", StringName(_conversation), StringName(target))):
		_apply_address_unchecked(_chapter, _conversation, target)
		_set_notice("已跳转并定位到目标节点 %s。" % target, false)
	else:
		_set_notice("跳转目标 %s 失败。" % target, true)


func undo_last() -> bool:
	_ensure_store_and_hooks()
	if not bool(_store.call("can_undo")):
		_set_notice("没有可撤销的剧情修改。", false)
		return false
	return _request_transition("undo", "撤销上一次已保存修改", func() -> void: _run_single("undo", "", "", "", []), true)


func export_commit_bundle(target_dir: String = "") -> Dictionary:
	_ensure_store_and_hooks()
	var overlay: RefCounted = _glossary_overlay_provider.call() as RefCounted if _glossary_overlay_provider.is_valid() else null
	var result := Bundle.export_handoff_bundle(_store, overlay, target_dir)
	_set_notice(String(result.get("summary", "")), not bool(result.get("ok", false)))
	_update_status_layers()
	return result


func get_status_summary() -> Dictionary:
	_ensure_store_and_hooks()
	return WorkbenchState.build_status_summary(_store, _chapter, _conversation, _node, _body_dirty, get_dirty_fields(), _last_patch_path, _last_patch_error, is_confirm_open())


func _finalize_mutation(msg: String, preserved_drafts: Dictionary = {}) -> Dictionary:
	var ctrl := _controller()
	var refreshed := DialogueAuthorMode.refresh_live_workbench(ctrl) if ctrl != null else false
	var patch_res := Bundle.write_session_story_patch(_store, _session_patch_path)
	if bool(patch_res.get("ok", false)):
		_last_patch_path = String(patch_res.get("absolute_path", ""))
		_last_patch_error = ""
	else:
		_last_patch_error = String(patch_res.get("error", "写入待提交补丁失败。"))
	_refresh_view(preserved_drafts)
	var tail := "（已刷新当前画面）" if refreshed else "（已写入运行图，下次进入该节点可见）"
	if _last_patch_error.is_empty():
		_set_notice(msg + tail, false)
	else:
		_set_notice("%s（运行时与草稿已写入，但待提交补丁写入失败：%s）" % [msg, _last_patch_error], true)
	return {"ok": _last_patch_error.is_empty(), "patch_path": _last_patch_path, "refreshed": refreshed, "error": _last_patch_error}


func _fail(reason: String) -> Dictionary:
	_set_notice("未应用：" + reason, true)
	return {"ok": false, "patch_path": _last_patch_path, "refreshed": false, "error": reason}


func _addr(choice_id: String = "") -> Dictionary:
	return {"chapter": _chapter, "conversation": _conversation, "node": _node, "choice": choice_id}


func _selected_node() -> Dictionary:
	return {} if _store == null or _chapter.is_empty() or _conversation.is_empty() or _node.is_empty() else Patch.find_record(_store.call("nodes_for", _chapter, _conversation), _node)


func _sync_pickers_to_current() -> void:
	var prev := _suppress_pickers
	_suppress_pickers = true
	WorkbenchUI.select_option_meta(_ui["chapter_pick"] as OptionButton, _chapter)
	WorkbenchUI.select_option_meta(_ui["conv_pick"] as OptionButton, _conversation)
	WorkbenchUI.select_option_meta(_ui["node_pick"] as OptionButton, _node)
	_suppress_pickers = prev


func _refresh_view(preserved_drafts: Dictionary = {}) -> void:
	if _store == null:
		return
	_suppress_pickers = true
	_chapter = WorkbenchUI.populate_chapters(_ui["chapter_pick"] as OptionButton, _store, _chapter)
	var picked := WorkbenchUI.populate_conv_and_nodes(_ui["conv_pick"] as OptionButton, _ui["node_pick"] as OptionButton, _store, _chapter, _conversation, _node)
	_conversation = String(picked["conversation"])
	_node = String(picked["node"])
	_suppress_pickers = false
	var cur := _selected_node()
	(_ui["meta_label"] as Label).text = "章节: %s  ·  会话: %s  ·  节点: %s  ·  说话人: %s" % [_chapter, _conversation, _node, String(cur.get("speaker", "-"))]
	var rel := get_node_relations(_chapter, _conversation, _node)
	var preds: Array = rel["predecessors"]
	var outs: Array = rel["outgoing"]
	(_ui["relations_label"] as Label).text = "前驱 (←): %s\n后续 (→): %s" % ["、".join(preds) if not preds.is_empty() else "（起始节点/无）", "  |  ".join(outs) if not outs.is_empty() else "（无）"]
	_body_original = String(_store.call("editable_text", _chapter, _conversation, _node, ""))
	var body_edit := _ui["body_edit"] as TextEdit
	body_edit.text = _body_original
	var built := WorkbenchUI.rebuild_choices(self, _ui["choices_box"] as VBoxContainer, cur, _ui["new_choice_row"] as Control, _ui["new_choice_target"] as OptionButton, _ui["add_choice_btn"] as Button, _store, _chapter, _conversation, _node, _update_dirty_indicators)
	_choice_editors = built["editors"]
	_choice_originals = built["originals"]
	_choice_order = built["order"]
	_choice_tags = built["tags"]
	WorkbenchState.restore_unsaved_drafts(preserved_drafts, body_edit, _choice_editors, _ui["new_choice_row"] as Control, _ui["new_choice_text"] as LineEdit)
	(_ui["undo_btn"] as Button).disabled = not bool(_store.call("can_undo"))
	_update_dirty_indicators()


func _update_dirty_indicators() -> void:
	var dirty := get_dirty_fields()
	var body_edit := _ui.get("body_edit") as TextEdit
	_body_dirty = body_edit != null and body_edit.text != _body_original
	WorkbenchUI.update_dirty_badges(dirty, _ui["dirty_label"] as Label, _ui["save_all_btn"] as Button, _is_saving, _choice_tags)
	WorkbenchState.apply_edit_lock_state(_ui, _store, _choice_editors)
	_update_status_layers(dirty.size())

func _update_status_layers(dirty_count_override: int = -1) -> void:
	if _store != null:
		var count := dirty_count_override if dirty_count_override >= 0 else get_dirty_fields().size()
		(_ui["status_layers"] as Label).text = WorkbenchState.format_status_layers(_store, count, _last_patch_path, _last_patch_error)

func _copy_patch_path() -> void: WorkbenchUI.copy_patch_path(_ui, _last_patch_path)
func _set_notice(text: String, is_warn: bool = false) -> void: WorkbenchUI.set_notice(_ui, text, is_warn)
