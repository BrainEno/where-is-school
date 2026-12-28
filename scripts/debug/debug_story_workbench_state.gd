extends RefCounted
## Pure state-tracking, draft-preservation, batch pre-validation, confirmation
## copy, and node-relation helpers for `DebugStoryWorkbench` (`scripts/debug/`).
## Extracted to keep `debug_story_workbench.gd` well below the 600-line limit.

const Patch := preload("res://scripts/story_editor/dialogue_patch.gd")
const Bundle := preload("res://scripts/debug/workbench_patch_bundle.gd")


## Compares live UI controls directly against their loaded originals so unsaved
## edits are never missed even if a programmatic test skips `text_changed`.
static func collect_dirty_fields(
	body_edit: TextEdit,
	body_original: String,
	choice_editors: Dictionary,
	choice_originals: Dictionary,
	choice_order: Array[String],
	new_choice_row: Control,
	new_choice_text: LineEdit,
	extra_fields: Dictionary = {}
) -> Array[Dictionary]:
	var dirty: Array[Dictionary] = []
	if body_edit != null and body_edit.text != body_original:
		dirty.append({
			"key": "body",
			"kind": "body",
			"choice_id": "",
			"label": "对白正文",
			"original": body_original,
			"current": body_edit.text,
		})
	var seen_choices: Dictionary = {}
	for cid: String in choice_order:
		seen_choices[cid] = true
		var entry := _dirty_choice_entry(cid, choice_editors, choice_originals)
		if not entry.is_empty():
			dirty.append(entry)
	var remaining: Array[String] = []
	for key: Variant in choice_editors.keys():
		var cid := String(key)
		if not seen_choices.has(cid):
			remaining.append(cid)
	remaining.sort()
	for cid: String in remaining:
		var entry := _dirty_choice_entry(cid, choice_editors, choice_originals)
		if not entry.is_empty():
			dirty.append(entry)
	if (
		new_choice_row != null
		and new_choice_row.visible
		and new_choice_text != null
		and not new_choice_text.text.strip_edges().is_empty()
	):
		dirty.append({
			"key": "new_choice",
			"kind": "new_choice",
			"choice_id": "",
			"label": "新增选项输入框",
			"original": "",
			"current": new_choice_text.text,
		})
	var extra_keys: Array[String] = []
	for key: Variant in extra_fields.keys():
		extra_keys.append(String(key))
	extra_keys.sort()
	for key: String in extra_keys:
		var spec: Variant = extra_fields[key]
		if not (spec is Dictionary):
			continue
		var ctrl: Variant = (spec as Dictionary).get("control")
		var orig := String((spec as Dictionary).get("original", ""))
		var lbl := String((spec as Dictionary).get("label", key))
		var cur := _control_text(ctrl)
		if cur != orig:
			dirty.append({
				"key": key,
				"kind": "extra",
				"choice_id": "",
				"label": lbl,
				"original": orig,
				"current": cur,
			})
	return dirty


static func _dirty_choice_entry(
	cid: String, choice_editors: Dictionary, choice_originals: Dictionary
) -> Dictionary:
	var edit := choice_editors.get(cid) as LineEdit
	if edit == null or not is_instance_valid(edit):
		return {}
	var orig := String(choice_originals.get(cid, ""))
	if edit.text == orig:
		return {}
	return {
		"key": "choice:" + cid,
		"kind": "choice",
		"choice_id": cid,
		"label": "选项 %s" % cid,
		"original": orig,
		"current": edit.text,
	}


static func _control_text(ctrl: Variant) -> String:
	if ctrl is TextEdit:
		return (ctrl as TextEdit).text
	if ctrl is LineEdit:
		return (ctrl as LineEdit).text
	return ""


## Captures unsaved field contents so a single-field save or choice reorder/add/delete
## can rebuild UI rows without wiping unrelated user input.
static func capture_unsaved_drafts(
	dirty_fields: Array[Dictionary], exclude_keys: Array[String] = []
) -> Dictionary:
	var excluded: Dictionary = {}
	for k: String in exclude_keys:
		excluded[k] = true
	var body_draft: Variant = null
	var choice_drafts: Dictionary = {}
	var new_choice_draft := ""
	for field: Dictionary in dirty_fields:
		var key := String(field.get("key", ""))
		if excluded.has(key):
			continue
		var kind := String(field.get("kind", ""))
		if kind == "body":
			body_draft = String(field.get("current", ""))
		elif kind == "choice":
			choice_drafts[String(field.get("choice_id", ""))] = String(field.get("current", ""))
		elif kind == "new_choice":
			new_choice_draft = String(field.get("current", ""))
	return {
		"body": body_draft,
		"choices": choice_drafts,
		"new_choice": new_choice_draft,
	}


## Re-applies preserved unsaved input onto rebuilt editor controls.
static func restore_unsaved_drafts(
	drafts: Dictionary,
	body_edit: TextEdit,
	choice_editors: Dictionary,
	new_choice_row: Control,
	new_choice_text: LineEdit
) -> void:
	if drafts.is_empty():
		return
	var body_draft: Variant = drafts.get("body")
	if body_draft is String and body_edit != null:
		body_edit.text = body_draft
	var choice_drafts: Variant = drafts.get("choices")
	if choice_drafts is Dictionary:
		for key: Variant in (choice_drafts as Dictionary).keys():
			var cid := String(key)
			var edit := choice_editors.get(cid) as LineEdit
			if edit != null and is_instance_valid(edit):
				edit.text = String((choice_drafts as Dictionary)[key])
	var new_draft := String(drafts.get("new_choice", ""))
	if (
		not new_draft.is_empty()
		and new_choice_row != null
		and new_choice_row.visible
		and new_choice_text != null
	):
		new_choice_text.text = new_draft


## Pre-validates every dirty field before committing any mutation so invalid
## text in one field never leaves a partial batch written to the draft store.
static func validate_dirty_batch(
	store: RefCounted,
	chapter: String,
	conv: String,
	node: String,
	dirty_fields: Array[Dictionary],
	new_choice_target: OptionButton
) -> Dictionary:
	if chapter.is_empty() or conv.is_empty() or node.is_empty():
		return {"ok": false, "error": "请先选择一个有效节点。"}
	if L10n.current != Patch.LOCALE:
		return {"ok": false, "error": "剧情主稿只编辑简中（zh-CN）；请先切回简体中文再保存。"}
	if store == null:
		return {"ok": false, "error": "工作区未初始化。"}
	var blocked := String(store.get("blocked"))
	if not blocked.is_empty():
		return {"ok": false, "error": blocked}
	for field: Dictionary in dirty_fields:
		var kind := String(field.get("kind", ""))
		var current := String(field.get("current", ""))
		if kind == "body":
			if bool(store.call("is_placeholder", chapter, conv, node)) and current.begins_with(Patch.PLACEHOLDER):
				return {"ok": false, "error": "对白正文请填写内容，不要保留占位标记。"}
			if not Patch.authored_text(current):
				return {"ok": false, "error": "对白正文需输入 1–8000 字符，不能只留空白。"}
		elif kind == "choice":
			var cid := String(field.get("choice_id", ""))
			if not Patch.authored_text(current):
				return {"ok": false, "error": "选项 %s 需输入 1–8000 字符，不能只留空白。" % cid}
		elif kind == "new_choice":
			if not Patch.authored_text(current):
				return {"ok": false, "error": "新增选项需输入 1–8000 字符，不能只留空白。"}
			if (
				new_choice_target == null
				or new_choice_target.item_count == 0
				or new_choice_target.selected < 0
			):
				return {"ok": false, "error": "新增选项没有可用目标节点。"}
	return {"ok": true, "error": ""}


static func format_dirty_badge(dirty_fields: Array[Dictionary]) -> String:
	if dirty_fields.is_empty():
		return "已同步运行时"
	return "未保存修改（%d 项）" % dirty_fields.size()


static func format_confirm_message(
	action_label: String, dirty_fields: Array[Dictionary], is_undo: bool
) -> String:
	var labels: Array[String] = []
	for i in mini(dirty_fields.size(), 6):
		labels.append("· " + String(dirty_fields[i].get("label", "")))
	if dirty_fields.size() > 6:
		labels.append("…等共 %d 项" % dirty_fields.size())
	var body := "即将执行：%s\n\n以下内容尚未保存：\n%s\n\n" % [action_label, "\n".join(labels)]
	if is_undo:
		body += "撤销会回滚已保存历史并重新加载当前节点；请选择先保存当前修改、放弃修改并撤销，或取消返回。"
	else:
		body += "请选择保存全部修改并继续、放弃未保存修改并继续，或取消返回当前编辑界面。"
	return body


## Returns predecessor and outgoing links for a node inside its conversation.
static func get_node_relations(
	store: RefCounted, chapter: String, conv: String, node_id: String
) -> Dictionary:
	var rows: Array = store.call("nodes_for", chapter, conv)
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
			var chk_d: Dictionary = chk
			var succ := String(chk_d.get("success", chk_d.get("success_next", "")) if chk_d.get("success", chk_d.get("success_next", null)) != null else "")
			var fail := String(chk_d.get("failure", chk_d.get("failure_next", "")) if chk_d.get("failure", chk_d.get("failure_next", null)) != null else "")
			if succ == node_id:
				_append_unique(predecessors, "%s (检定成功)" % rid)
			if fail == node_id:
				_append_unique(predecessors, "%s (检定失败)" % rid)
	if not cur.is_empty():
		var choices := Patch.choices_at(cur)
		var cur_chk: Variant = cur.get("check")
		if not choices.is_empty():
			for opt: Dictionary in choices:
				outgoing.append("[%s] → %s" % [String(opt.get("id", "")), String(opt.get("next", "结束"))])
		elif cur_chk is Dictionary:
			var cd: Dictionary = cur_chk
			var succ_raw: Variant = cd.get("success", cd.get("success_next", null))
			var fail_raw: Variant = cd.get("failure", cd.get("failure_next", null))
			var succ_lbl := String(succ_raw) if succ_raw != null and not String(succ_raw).is_empty() else "结束"
			var fail_lbl := String(fail_raw) if fail_raw != null and not String(fail_raw).is_empty() else "结束"
			outgoing.append("检定成功 → %s" % succ_lbl)
			outgoing.append("检定失败 → %s" % fail_lbl)
		else:
			var direct: Variant = Patch.continuation(rows, cur)
			outgoing.append(String(direct) if direct is String and not direct.is_empty() else "（会话结束）")
	return {"predecessors": predecessors, "outgoing": outgoing}


static func _append_unique(arr: Array[String], val: String) -> void:
	if val not in arr:
		arr.append(val)


## Commits a pre-validated list of dirty fields sequentially, stopping on the first
## store refusal so remaining fields can be preserved by the caller.
static func commit_dirty_fields(
	store: RefCounted,
	chapter: String,
	conv: String,
	node: String,
	dirty_fields: Array[Dictionary],
	new_choice_target: OptionButton
) -> Dictionary:
	var saved_keys: Array[String] = []
	var saved_count := 0
	for field: Dictionary in dirty_fields:
		var kind := String(field.get("kind", ""))
		var current := String(field.get("current", ""))
		var ok := false
		if kind == "body":
			var addr_b := {"chapter": chapter, "conversation": conv, "node": node, "choice": ""}
			var before_b := String(store.call("live_body_anchor", addr_b))
			ok = bool(store.call("apply_live_text", addr_b, before_b, current, false))
		elif kind == "choice":
			var cid := String(field.get("choice_id", ""))
			var addr_c := {"chapter": chapter, "conversation": conv, "node": node, "choice": cid}
			var before_c := String(store.call("editable_text", chapter, conv, node, cid))
			ok = bool(store.call("apply_live_choice_text", addr_c, before_c, current, false))
		elif kind == "new_choice":
			var addr_n := {"chapter": chapter, "conversation": conv, "node": node, "choice": ""}
			var tid := String(new_choice_target.get_item_metadata(new_choice_target.selected))
			ok = not String(store.call("apply_live_choice_add", addr_n, current, tid, false)).is_empty()
		if not ok:
			return {
				"ok": false,
				"saved_keys": saved_keys,
				"saved_count": saved_count,
				"error": String(store.get("error")),
			}
		saved_keys.append(String(field.get("key", "")))
		saved_count += 1
	return {"ok": true, "saved_keys": saved_keys, "saved_count": saved_count, "error": ""}


## Executes a single validated mutation against the shared `DraftStore`.
static func apply_single_mutation(
	store: RefCounted, mode: String, addr: Dictionary, value: Variant = "", extra: Variant = ""
) -> Dictionary:
	var ch := String(addr.get("chapter", ""))
	var conv := String(addr.get("conversation", ""))
	var nid := String(addr.get("node", ""))
	var cid := String(addr.get("choice", ""))
	if mode == "body":
		if ch.is_empty() or conv.is_empty() or nid.is_empty():
			return {"ok": false, "id": "", "error": "请先选择一个有效节点。", "warn": true, "msg": ""}
		if L10n.current != Patch.LOCALE:
			return {"ok": false, "id": "", "error": "剧情主稿只编辑简中（zh-CN）；请先切回简体中文再保存。", "warn": true, "msg": ""}
		var before_b := String(store.call("live_body_anchor", addr))
		if not bool(store.call("apply_live_text", addr, before_b, String(value), false)):
			return {"ok": false, "id": "", "error": String(store.get("error")), "warn": true, "msg": ""}
		return {"ok": true, "id": "", "error": "", "warn": false, "msg": "正文已保存并实时应用。"}
	if mode == "choice_text":
		if L10n.current != Patch.LOCALE:
			return {"ok": false, "id": "", "error": "剧情主稿只编辑简中（zh-CN）；请先切回简体中文再保存。", "warn": true, "msg": ""}
		var before_c := String(store.call("editable_text", ch, conv, nid, cid))
		if not bool(store.call("apply_live_choice_text", addr, before_c, String(value), false)):
			return {"ok": false, "id": "", "error": String(store.get("error")), "warn": true, "msg": ""}
		return {"ok": true, "id": cid, "error": "", "warn": false, "msg": "选项 %s 已保存并实时应用。" % cid}
	if mode == "choice_add":
		if L10n.current != Patch.LOCALE:
			return {"ok": false, "id": "", "error": "剧情主稿只编辑简中（zh-CN）；请先切回简体中文再新增。", "warn": true, "msg": ""}
		var new_id := String(store.call("apply_live_choice_add", addr, String(value), String(extra), false))
		if new_id.is_empty():
			return {"ok": false, "id": "", "error": "新增失败：" + String(store.get("error")), "warn": true, "msg": ""}
		return {"ok": true, "id": new_id, "error": "", "warn": false, "msg": "已新增选项 %s 并实时应用。" % new_id}
	if mode == "choice_delete":
		if not bool(store.call("apply_live_choice_delete", addr, String(value), false)):
			return {"ok": false, "id": "", "error": "删除失败：" + String(store.get("error")), "warn": true, "msg": ""}
		return {"ok": true, "id": String(value), "error": "", "warn": false, "msg": "已删除选项 %s 并实时应用。" % String(value)}
	if mode == "choice_move":
		if not bool(store.call("apply_live_choice_move", addr, String(value), int(extra), false)):
			var err := String(store.get("error"))
			return {"ok": false, "id": "", "error": ("调整顺序失败：" + err) if not err.is_empty() else "", "warn": not err.is_empty(), "msg": ""}
		return {"ok": true, "id": String(value), "error": "", "warn": false, "msg": "已调整选项 %s 顺序并实时应用。" % String(value)}
	if mode == "undo":
		if not bool(store.call("undo")):
			return {"ok": false, "id": "", "error": "没有可撤销的剧情修改。", "warn": false, "msg": ""}
		var saved := bool(store.call("save_editor_state"))
		var note := "已撤销上一次修改。" if saved else ("已撤销上一次修改。（草稿日志保存失败：%s）" % String(store.call("save_problem")))
		return {"ok": true, "id": "", "error": "", "warn": not saved, "msg": note}
	return {"ok": false, "id": "", "error": "未知操作：%s" % mode, "warn": true, "msg": ""}


static func build_status_summary(
	store: RefCounted,
	chapter: String,
	conv: String,
	node: String,
	body_dirty: bool,
	dirty: Array[Dictionary],
	patch_path: String,
	patch_error: String,
	confirm_open: bool
) -> Dictionary:
	var dirty_choices: Array[String] = []
	for f: Dictionary in dirty:
		if String(f.get("kind", "")) == "choice":
			dirty_choices.append(String(f.get("choice_id", "")))
	var blocked := String(store.get("blocked"))
	return {
		"chapter": chapter, "conversation": conv, "node": node,
		"body_dirty": body_dirty, "has_unsaved": not dirty.is_empty(),
		"dirty_count": dirty.size(), "dirty_choices": dirty_choices,
		"applied_changes": int(store.call("change_count")),
		"journal_sequence": int(Bundle.journal_sequence(store)),
		"pending_en": int(Bundle.pending_en_count(store)),
		"patch_path": patch_path, "patch_error": patch_error,
		"confirm_open": confirm_open,
		"modified_chapters": Bundle.applied_chapter_ids(store),
		"blocked": blocked,
		"has_conflict": not blocked.is_empty(),
		"exported_digest": String(store.get("exported_digest")),
		"is_unexported": bool(store.call("is_unexported")),
	}


static func clear_unsaved_inputs(
	body_edit: TextEdit,
	body_original: String,
	choice_editors: Dictionary,
	choice_originals: Dictionary,
	new_choice_text: LineEdit
) -> void:
	if body_edit != null:
		body_edit.text = body_original
	for key: Variant in choice_editors.keys():
		var cid := String(key)
		var edit := choice_editors[cid] as LineEdit
		if edit != null and is_instance_valid(edit):
			edit.text = String(choice_originals.get(cid, ""))
	if new_choice_text != null:
		new_choice_text.text = ""


static func populate_search_results(
	list: ItemList, search_input: LineEdit, matches: Array[Dictionary], query_override: String = ""
) -> void:
	if search_input != null and not query_override.is_empty() and search_input.text != query_override:
		search_input.text = query_override
	if list == null:
		return
	list.clear()
	var query := (query_override if not query_override.is_empty() else (search_input.text if search_input != null else "")).strip_edges()
	if query.is_empty():
		list.hide()
		return
	if matches.is_empty():
		list.add_item("未找到匹配「%s」的节点或选项。" % query)
		list.set_item_disabled(0, true)
		list.show()
		return
	for m: Dictionary in matches:
		var ch_id := String(m.get("choice", ""))
		var kind_lbl := ("选项 %s" % ch_id) if not ch_id.is_empty() else "正文"
		var line := "[%s / %s / %s] (%s) %s" % [
			String(m.get("chapter", "")), String(m.get("conversation", "")),
			String(m.get("node", "")), kind_lbl, String(m.get("sample", "")),
		]
		var idx := list.add_item(line)
		list.set_item_tooltip(idx, line)
	list.show()


static func apply_edit_lock_state(ui: Dictionary, store: RefCounted, choice_editors: Dictionary) -> void:
	var blocked_msg := String(store.get("blocked")) if store != null else ""
	var is_blocked := not blocked_msg.is_empty()
	var wrong_locale := L10n.current != Patch.LOCALE
	var locked := is_blocked or wrong_locale
	var reason := blocked_msg if is_blocked else ("剧情主稿只编辑简中（zh-CN）；请先切回简体中文再编辑。" if wrong_locale else "")
	var banner := ui.get("conflict_banner") as Control
	if banner != null:
		banner.visible = is_blocked
	var c_lbl := ui.get("conflict_label") as Label
	if c_lbl != null and is_blocked:
		c_lbl.text = "旧草稿冲突已锁定编辑：" + blocked_msg
	var body_edit := ui.get("body_edit") as TextEdit
	if body_edit != null:
		body_edit.editable = not locked
		body_edit.tooltip_text = reason if locked else ""
	var save_body := ui.get("save_body_btn") as Button
	if save_body != null:
		save_body.disabled = locked
		save_body.tooltip_text = reason if locked else "保存当前对白并立即应用到运行时"
	var save_all := ui.get("save_all_btn") as Button
	if save_all != null and locked:
		save_all.disabled = true
		save_all.tooltip_text = reason
	var new_text := ui.get("new_choice_text") as LineEdit
	if new_text != null:
		new_text.editable = not locked
		new_text.tooltip_text = reason if locked else ""
	var add_btn := ui.get("add_choice_btn") as Button
	if add_btn != null and locked:
		add_btn.disabled = true
		add_btn.tooltip_text = reason
	var undo_btn := ui.get("undo_btn") as Button
	if undo_btn != null and locked:
		undo_btn.disabled = true
		undo_btn.tooltip_text = reason
	for key: Variant in choice_editors.keys():
		var edit := choice_editors[key] as LineEdit
		if edit == null or not is_instance_valid(edit):
			continue
		edit.editable = not locked
		edit.tooltip_text = reason if locked else ""
		var row := edit.get_parent()
		if row == null:
			continue
		for child: Node in row.get_children():
			var b := child as Button
			if b != null and b.text in ["存", "↑", "↓", "删"] and locked:
				b.disabled = true
				b.tooltip_text = reason


static func format_status_layers(
	store: RefCounted, dirty_count: int, last_patch_path: String, last_patch_error: String
) -> String:
	var blocked := String(store.get("blocked"))
	var live_buf_note := "（含 F9 未应用输入）" if store.get("live_buffer") is Dictionary and not (store.get("live_buffer") as Dictionary).is_empty() else ""
	var layer2 := (
		"存在未解决冲突（运行时已回退至游戏原始剧情；请点击「处理草稿冲突」）"
		if not blocked.is_empty()
		else ("已应用 %d 项（序列 #%d · 待译 EN %d 项）" % [
			int(store.call("change_count")),
			int(Bundle.journal_sequence(store)),
			int(Bundle.pending_en_count(store)),
		])
	)
	var exp_state := " · 未导出" if bool(store.call("is_unexported")) else (" · 已导出" if not String(store.get("exported_digest")).is_empty() else "")
	var patch_str := (
		("写入失败：%s" % last_patch_error) if not last_patch_error.is_empty()
		else (last_patch_path if not last_patch_path.is_empty() else "（保存后自动生成）")
	)
	return (
		"① 未保存输入：%s%s  |  ② 运行时与本地草稿：%s\n"
		+ "③ 已导出/待提交补丁：%s%s\n"
		+ "④ 正式源码（res://）：未直接改写（尚未合入 Git 正式文件）"
	) % [
		("有（%d 项）" % dirty_count) if dirty_count > 0 else "无",
		live_buf_note,
		layer2,
		patch_str,
		exp_state,
	]
