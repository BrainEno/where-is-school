extends RefCounted
## Conflict inspection, diff formatting, raw backup/export, validated safe migration,
## and confirmed discard helpers for `DraftStore`. Never overwrites newer shipped
## story content or clears a conflicted draft without explicit author confirmation.

const Patch := preload("res://scripts/story_editor/dialogue_patch.gd")
const Journal := preload("res://scripts/story_editor/draft_journal.gd")
const NativeChapter := preload("res://scripts/story_editor/native_chapter.gd")


static func inspect(
	base_chapters: Dictionary,
	unapplied: Dictionary,
	journal_dir: String,
	live_buffer: Dictionary,
	buffer: Dictionary,
	blocked_msg: String = ""
) -> Dictionary:
	var slot_paths := _existing_slot_paths(journal_dir)
	var abs_slots: Array[String] = []
	for p: String in slot_paths:
		abs_slots.append(ProjectSettings.globalize_path(p))
	var valid_env := Patch.valid_envelope(unapplied)
	var items: Array[Dictionary] = []
	var affected: Array[String] = []
	var clean: Array[String] = []
	var applicable_count := 0
	var conflict_count := 0
	if valid_env:
		var chapters: Dictionary = unapplied.get("chapters", {})
		var chapter_keys: Array = chapters.keys()
		chapter_keys.sort()
		for ch_var: Variant in chapter_keys:
			var ch := String(ch_var)
			var entry: Variant = chapters[ch_var]
			var replay := _replay_chapter(base_chapters.get(ch, {}), ch, entry)
			var ch_conflict := false
			for item: Dictionary in replay["items"]:
				items.append(item)
				if String(item["status"]) == "applicable":
					applicable_count += 1
				else:
					conflict_count += 1
					ch_conflict = true
			if ch_conflict:
				affected.append(ch)
			else:
				clean.append(ch)
	var has_conflict := not blocked_msg.is_empty() or conflict_count > 0
	return {
		"has_conflict": has_conflict,
		"blocked_reason": blocked_msg,
		"journal_dir": journal_dir,
		"journal_abs_dir": ProjectSettings.globalize_path(journal_dir),
		"journal_files": abs_slots,
		"envelope_valid": valid_env,
		"total_ops": items.size(),
		"applicable_count": applicable_count,
		"conflict_count": conflict_count,
		"applied_count": 0 if not blocked_msg.is_empty() else applicable_count,
		"chapters_affected": affected,
		"chapters_clean": clean,
		"has_live_buffer": not live_buffer.is_empty(),
		"live_buffer_address": (
			(live_buffer["address"] as Dictionary).duplicate(true)
			if live_buffer.get("address") is Dictionary else {}
		),
		"has_drawer_buffer": not buffer.is_empty(),
		"items": items,
	}


static func build_safe_migration_entries(
	base_chapters: Dictionary, sources: Dictionary, is_live: bool, unapplied: Dictionary
) -> Dictionary:
	if not Patch.valid_envelope(unapplied):
		return {"ok": false, "entries": {}, "migrated_count": 0, "skipped_items": [], "error": "原草稿格式无效，无法安全迁移。"}
	var kept_entries := {}
	var skipped: Array[Dictionary] = []
	var migrated_count := 0
	var chapters: Dictionary = unapplied.get("chapters", {})
	var keys: Array = chapters.keys()
	keys.sort()
	for ch_var: Variant in keys:
		var ch := String(ch_var)
		if not base_chapters.has(ch):
			skipped.append({"chapter": ch, "conversation": "?", "node": "?", "choice": "", "kind": "chapter", "reason": "未知章节：%s" % ch})
			continue
		var replay := _replay_chapter(base_chapters[ch], ch, chapters[ch_var])
		var kept_ops: Array = replay["kept_ops"]
		for item: Dictionary in replay["items"]:
			if String(item["status"]) != "applicable":
				skipped.append(item)
		if kept_ops.is_empty():
			continue
		var entry := {"base": Patch.digest(base_chapters[ch]), "ops": kept_ops}
		var result := Patch.apply_chapter(base_chapters[ch], ch, entry)
		if result.has("error"):
			return {"ok": false, "entries": {}, "migrated_count": 0, "skipped_items": skipped, "error": "迁移校验失败：%s" % String(result["error"])}
		if is_live:
			var pair := NativeChapter.compile_pair(result["data"], result["graph"], sources.get(ch, {}))
			if pair.has("error"):
				return {"ok": false, "entries": {}, "migrated_count": 0, "skipped_items": skipped, "error": "双语镜像校验失败：%s" % String(pair["error"])}
		kept_entries[ch] = entry
		migrated_count += kept_ops.size()
	if migrated_count <= 0:
		return {"ok": false, "entries": {}, "migrated_count": 0, "skipped_items": skipped, "error": "没有可安全迁移的操作；请先导出原草稿后再确认丢弃冲突草稿。"}
	return {"ok": true, "entries": kept_entries, "migrated_count": migrated_count, "skipped_items": skipped, "error": ""}


static func backup_journal_files(journal_dir: String) -> Dictionary:
	var slots := _existing_slot_paths(journal_dir)
	var stamp := Time.get_datetime_string_from_system(true).replace(":", "-")
	var backup_dir := journal_dir.path_join("conflict_backups/backup_%s_%d" % [stamp, Time.get_ticks_usec() % 100000])
	var abs_dir := ProjectSettings.globalize_path(backup_dir)
	var copied: Array[String] = []
	for slot_path: String in slots:
		var text := FileAccess.get_file_as_string(slot_path)
		var dst := backup_dir.path_join(slot_path.get_file())
		var err := Journal.write_checked(dst, text)
		if err != OK:
			return {"ok": false, "dir": backup_dir, "absolute_dir": abs_dir, "files": copied, "error": "备份原草稿失败（错误 %d）。" % err}
		copied.append(ProjectSettings.globalize_path(dst))
	if slots.is_empty():
		var mk_err := DirAccess.make_dir_recursive_absolute(abs_dir)
		if mk_err != OK and not DirAccess.dir_exists_absolute(abs_dir):
			return {"ok": false, "dir": backup_dir, "absolute_dir": abs_dir, "files": copied, "error": "创建备份目录失败：%s" % error_string(mk_err)}
	return {"ok": true, "dir": backup_dir, "absolute_dir": abs_dir, "files": copied, "error": ""}


static func export_raw_conflict_json(store: RefCounted, custom_path: String = "") -> Dictionary:
	var json_text := String(store.call("export_json"))
	var target := custom_path.strip_edges()
	if target.is_empty():
		var stamp := Time.get_datetime_string_from_system(true).replace(":", "-")
		var nonce := Patch.new_id().right(8)
		target = String(store.call("journal_directory")).path_join("conflict_exports/conflict_draft_%s_%s.json" % [stamp, nonce])
	elif not _is_safe_export_path(target):
		return {"ok": false, "path": "", "absolute_path": "", "digest": "", "op_count": 0, "error": "导出路径必须位于项目目录之外，且以 .json 结尾。"}
	var err := Journal.write_checked(target, json_text)
	if err != OK:
		return {"ok": false, "path": "", "absolute_path": "", "digest": "", "op_count": 0, "error": "导出原冲突草稿失败（错误 %d）。" % err}
	var read_back := FileAccess.get_file_as_string(target)
	var parsed: Variant = JSON.parse_string(read_back)
	if not (parsed is Dictionary) or (not Patch.valid_envelope(parsed as Dictionary) and (parsed as Dictionary).is_empty()):
		return {"ok": false, "path": target, "absolute_path": ProjectSettings.globalize_path(target), "digest": "", "op_count": 0, "error": "导出文件校验失败：无法重新解析 JSON。"}
	var op_count := _count_ops(parsed as Dictionary)
	return {"ok": true, "path": target, "absolute_path": ProjectSettings.globalize_path(target), "digest": json_text.sha256_text(), "op_count": op_count, "error": ""}


static func apply_safe_migration(store: RefCounted, confirmed: bool) -> Dictionary:
	if not confirmed:
		return {"ok": false, "migrated_count": 0, "skipped_items": [], "backup_dir": "", "export_path": "", "error": "需要作者明确确认后才能执行安全迁移。"}
	if String(store.get("blocked")).is_empty():
		return {"ok": false, "migrated_count": 0, "skipped_items": [], "backup_dir": "", "export_path": "", "error": "当前工作区没有需要迁移的草稿冲突。"}
	var unapplied: Dictionary = store.get("_unapplied")
	if not Patch.valid_envelope(unapplied):
		return {"ok": false, "migrated_count": 0, "skipped_items": [], "backup_dir": "", "export_path": "", "error": "原草稿格式无效，无法执行安全迁移。"}
	var candidate := build_safe_migration_entries(store.get("_base"), store.get("_sources"), bool(store.call("is_live")), unapplied)
	if not bool(candidate["ok"]):
		return {"ok": false, "migrated_count": 0, "skipped_items": candidate["skipped_items"], "backup_dir": "", "export_path": "", "error": String(candidate["error"])}
	var backup := backup_journal_files(String(store.call("journal_directory")))
	if not bool(backup["ok"]):
		return {"ok": false, "migrated_count": 0, "skipped_items": candidate["skipped_items"], "backup_dir": "", "export_path": "", "error": String(backup["error"])}
	var exported := export_raw_conflict_json(store)
	if not bool(exported["ok"]):
		return {"ok": false, "migrated_count": 0, "skipped_items": candidate["skipped_items"], "backup_dir": String(backup["absolute_dir"]), "export_path": "", "error": "迁移前自动导出失败：" + String(exported["error"])}
	if not bool(store.call("_apply_recovery_entries", candidate["entries"], true)):
		return {"ok": false, "migrated_count": 0, "skipped_items": candidate["skipped_items"], "backup_dir": String(backup["absolute_dir"]), "export_path": String(exported["absolute_path"]), "error": String(store.get("error"))}
	store.set("last_conflict_export_path", String(exported["absolute_path"]))
	return {"ok": true, "migrated_count": int(candidate["migrated_count"]), "skipped_items": candidate["skipped_items"], "backup_dir": String(backup["absolute_dir"]), "export_path": String(exported["absolute_path"]), "error": ""}


static func discard_conflict_draft(store: RefCounted, confirmed: bool, keep_buffers: bool = true) -> Dictionary:
	if not confirmed:
		return {"ok": false, "backup_dir": "", "error": "需要作者明确确认后才能丢弃冲突草稿。"}
	var unapplied: Dictionary = store.get("_unapplied")
	if String(store.get("blocked")).is_empty() and unapplied.is_empty():
		return {"ok": false, "backup_dir": "", "error": "当前工作区没有需要处理的冲突草稿。"}
	var backup := backup_journal_files(String(store.call("journal_directory")))
	if not bool(backup["ok"]):
		return {"ok": false, "backup_dir": "", "error": String(backup["error"])}
	var journal: Journal = store.get("_journal") as Journal
	if journal != null and not journal.problem.is_empty():
		journal.reset_after_backup()
	if not bool(store.call("_apply_recovery_entries", {}, keep_buffers)):
		return {"ok": false, "backup_dir": String(backup["absolute_dir"]), "error": String(store.get("error"))}
	return {"ok": true, "backup_dir": String(backup["absolute_dir"]), "error": ""}


static func format_diff_text(report: Dictionary) -> String:
	var lines: Array[String] = []
	var items: Array = report.get("items", [])
	if items.is_empty():
		return "未解析出可逐项列出的操作（原草稿可能已损坏或格式不受支持）。原文件已保留，可先导出或检查备份。"
	for i in items.size():
		var item: Dictionary = items[i]
		var status := "[可迁移]" if String(item.get("status", "")) == "applicable" else "[冲突]"
		var target := "%s / %s / %s" % [String(item.get("chapter", "?")), String(item.get("conversation", "?")), String(item.get("node", "?"))]
		var ch_id := String(item.get("choice", ""))
		if not ch_id.is_empty():
			target += " / %s" % ch_id
		lines.append("%d. %s [%s] %s" % [i + 1, status, String(item.get("kind", "?")), target])
		if not String(item.get("reason", "")).is_empty():
			lines.append("   原因：%s" % String(item["reason"]))
		if not String(item.get("draft_summary", "")).is_empty():
			lines.append("   旧草稿：%s" % String(item["draft_summary"]))
		if not String(item.get("current_summary", "")).is_empty():
			lines.append("   当前游戏：%s" % String(item["current_summary"]))
	return "\n".join(lines)


static func _replay_chapter(base_data: Dictionary, chapter: String, entry: Variant) -> Dictionary:
	var items: Array[Dictionary] = []
	var kept_ops: Array = []
	if base_data.is_empty() or not (entry is Dictionary):
		items.append({"chapter": chapter, "conversation": "?", "node": "?", "choice": "", "kind": "chapter", "status": "conflict", "reason": "草稿引用了未知章节或格式无效。", "draft_summary": str(entry).left(120), "current_summary": "不存在该章节"})
		return {"items": items, "kept_ops": kept_ops}
	var ops: Variant = (entry as Dictionary).get("ops")
	if not (ops is Array) or (ops as Array).is_empty():
		items.append({"chapter": chapter, "conversation": "?", "node": "?", "choice": "", "kind": "chapter", "status": "conflict", "reason": "章节修改列表为空。", "draft_summary": "", "current_summary": ""})
		return {"items": items, "kept_ops": kept_ops}
	var working := base_data.duplicate(true)
	var followups := Patch.Followups.new()
	for raw_op: Variant in ops as Array:
		if not (raw_op is Dictionary):
			items.append({"chapter": chapter, "conversation": "?", "node": "?", "choice": "", "kind": "invalid", "status": "conflict", "reason": "修改操作格式无效。", "draft_summary": str(raw_op).left(120), "current_summary": ""})
			continue
		var op: Dictionary = raw_op
		var conv_id := String(op.get("conversation", "?"))
		var node_id := String(op.get("node", "?"))
		var choice_id := String(op.get("choice", ""))
		var kind := String(op.get("kind", "?"))
		var cur_sum := _summarize_current(working, conv_id, node_id, choice_id, kind, followups)
		var draft_sum := _summarize_op(op)
		var trial := working.duplicate(true)
		var trial_f := _clone_followups(followups)
		var err := Patch._apply_op(trial, op, trial_f)
		if err.is_empty():
			var graph_err := _validate_op_graph(trial, chapter, op)
			if not graph_err.is_empty():
				err = graph_err
		if err.is_empty():
			working = trial
			followups = trial_f
			kept_ops.append(op.duplicate(true))
			items.append({"chapter": chapter, "conversation": conv_id, "node": node_id, "choice": choice_id, "kind": kind, "status": "applicable", "reason": "", "draft_summary": draft_sum, "current_summary": cur_sum})
		else:
			items.append({"chapter": chapter, "conversation": conv_id, "node": node_id, "choice": choice_id, "kind": kind, "status": "conflict", "reason": err, "draft_summary": draft_sum, "current_summary": cur_sum})
	return {"items": items, "kept_ops": kept_ops}


static func _validate_op_graph(candidate: Dictionary, chapter: String, op: Dictionary) -> String:
	var kind := String(op.get("kind", ""))
	if kind not in ["choice", "choice_delete", "choice_reorder", "insert", "followup", "round"]:
		return ""
	var graph := DialogueGraph.load_from_data(candidate, "conflict-check:%s" % chapter)
	if not graph.is_valid():
		return "分支未应用：%s" % "; ".join(graph.errors)
	var conv := graph.get_conversation(StringName(String(op.get("conversation", ""))))
	if conv == null:
		return ""
	if kind == "choice":
		var nxt := String(op.get("next", ""))
		if DialogueGraph.reachable_nodes(conv, StringName(nxt)).has(StringName(String(op.get("node", "")))):
			return "新选项不能绕回这个选择点。"
	elif kind == "round":
		var tail_id := String((op["lines"] as Array).back()["id"])
		for ch: Dictionary in op.get("choices", []):
			if DialogueGraph.reachable_nodes(conv, StringName(String(ch["next"]))).has(StringName(tail_id)):
				return "新选项不能绕回这个选择点。"
	return ""


static func _summarize_current(
	data: Dictionary, conv_id: String, node_id: String, choice_id: String, kind: String, followups: Patch.Followups
) -> String:
	var nodes: Array = Patch.get_conversation(data, conv_id).get("nodes", [])
	var node := Patch.find_record(nodes, node_id)
	if node.is_empty():
		return "节点不存在"
	if kind == "text":
		var slot := node if choice_id.is_empty() else Patch.find_record(Patch.choices_at(node), choice_id)
		return "选项不存在" if slot.is_empty() else ("文本=\"%s\"" % _clip(String(slot.get("text", ""))))
	if kind in ["followup", "round"]:
		var option := Patch.find_record(Patch.choices_at(node), choice_id)
		if option.is_empty():
			return "选项 %s 不存在" % choice_id
		var edge := Patch.followup_edge(nodes, option, followups.tail(conv_id, node_id, choice_id))
		return "选项 %s → next=%s（文本=\"%s\"）" % [choice_id, str(edge.get("next", "无")), _clip(String(option.get("text", "")))]
	if kind == "insert":
		return "原去向 next=%s" % str(Patch.continuation(nodes, node))
	var chs: Array = []
	for opt: Dictionary in Patch.choices_at(node):
		chs.append("%s→%s" % [String(opt.get("id", "")), str(opt.get("next", ""))])
	return "当前选项：[%s]" % ", ".join(chs)


static func _summarize_op(op: Dictionary) -> String:
	var kind := String(op.get("kind", ""))
	if kind == "text":
		return "原值=\"%s\" → 新值=\"%s\"" % [_clip(String(op.get("before", ""))), _clip(String(op.get("text", "")))]
	if kind in ["followup", "round"]:
		var lines_arr: Array = op.get("lines", []) if op.get("lines") is Array else []
		var first_line := _clip(String((lines_arr[0] as Dictionary).get("text", ""))) if not lines_arr.is_empty() and lines_arr[0] is Dictionary else ""
		return "原去向=%s · 接 %d 句（首句=\"%s\"）" % [str(op.get("before", "")), lines_arr.size(), first_line]
	if kind == "insert":
		var reply: Dictionary = op.get("reply", {}) if op.get("reply") is Dictionary else {}
		return "原去向=%s · 插句=\"%s\"" % [str(op.get("before", "")), _clip(String(reply.get("text", "")))]
	if kind == "choice":
		return "新增选项=\"%s\" → %s" % [_clip(String(op.get("text", ""))), str(op.get("next", ""))]
	if kind == "choice_delete":
		return "删除选项 %s" % String(op.get("choice", ""))
	if kind == "choice_reorder":
		return "移动选项 %s 到索引 %s" % [String(op.get("choice", "")), str(op.get("to_index", ""))]
	return kind


static func _clone_followups(src: Patch.Followups) -> Patch.Followups:
	var dst := Patch.Followups.new()
	dst.routes = src.routes.duplicate(true)
	dst.owners = src.owners.duplicate(true)
	dst.placeholders = src.placeholders.duplicate(true)
	return dst


static func _existing_slot_paths(journal_dir: String) -> Array[String]:
	var out: Array[String] = []
	for index in 2:
		var path := journal_dir.path_join("draft-%d.json" % index)
		if FileAccess.file_exists(path):
			out.append(path)
	return out


static func _is_safe_export_path(path: String) -> bool:
	if not path.is_absolute_path() or path.begins_with("res://") or path.get_extension().to_lower() != "json":
		return false
	var absolute := ProjectSettings.globalize_path(path).replace("\\", "/").simplify_path()
	var project := ProjectSettings.globalize_path("res://").replace("\\", "/").trim_suffix("/")
	if OS.has_feature("windows") or OS.has_feature("macos"):
		absolute = absolute.to_lower()
		project = project.to_lower()
	return not absolute.begins_with(project + "/")


static func _count_ops(draft: Dictionary) -> int:
	var total := 0
	var chapters: Variant = draft.get("chapters")
	if chapters is Dictionary:
		for ch: Variant in (chapters as Dictionary).values():
			if ch is Dictionary and (ch as Dictionary).get("ops") is Array:
				total += ((ch as Dictionary)["ops"] as Array).size()
	return total


static func _clip(text: String, limit: int = 36) -> String:
	var plain := text.replace("\n", " ").strip_edges()
	return plain.left(limit) + ("…" if plain.length() > limit else "")
