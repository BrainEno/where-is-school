extends RefCounted
## Author workspace: immutable shipped chapters, an operation log, and validated graphs.
## All mutations build a candidate first. The live path also proves bilingual parity
## and writes the journal before publishing a replacement to the same game session.

const Patch := preload("res://scripts/story_editor/dialogue_patch.gd")
const Journal := preload("res://scripts/story_editor/draft_journal.gd")
const NativeChapter := preload("res://scripts/story_editor/native_chapter.gd")
const ChoiceOps := preload("res://scripts/story_editor/choice_patch_ops.gd")
const Conflict := preload("res://scripts/story_editor/draft_conflict.gd")
const UNDO_LIMIT := 24
# Leave space for escaped journal/bridge envelopes and a separate unfinished field.
const LOG_LIMIT := 640 * 1024

signal workspace_changed

var _base := {}
var _chapters_by_conversation := {}
var _graphs := {}
var _original_graphs := {}
var _entries := {}
var _data := {}
var _followups := {}
var _undo: Array[Dictionary] = []
var _journal: Journal
var _unapplied := {}
var _live: bool
var _sources := {}
var _mirrors := {}
var live_buffer := {}
var blocked := ""
var error := ""
var buffer := {}
var exported_digest := ""
var revision := 0
var last_conflict_export_path := ""


func _init(directory: String = "", live: bool = false) -> void:
	_journal = Journal.new(Journal.DIRECTORY if directory.is_empty() else directory)
	_live = live


func load_workspace() -> void:
	for chapter: String in DialogueLibrary.CHAPTERS:
		var path := DialogueLibrary.chapter_path(Patch.LOCALE, chapter)
		var data: Dictionary
		if _live:
			var zh := NativeChapter.read_source(path)
			var en := NativeChapter.read_source(DialogueLibrary.chapter_path(NativeChapter.ENGLISH, chapter))
			if zh.is_empty() or en.is_empty():
				blocked = "无法读取双语基础章节：%s" % chapter
				return
			_sources[chapter] = {Patch.LOCALE: zh, NativeChapter.ENGLISH: en}
			data = zh["data"]
		else:
			data = Patch.read_json(path)
		var graph := DialogueGraph.load_from_data(data, chapter)
		if not graph.is_valid() or graph.chapter != chapter or graph.locale != Patch.LOCALE:
			blocked = "无法读取游戏对白：%s" % chapter
			return
		_base[chapter] = data
		_graphs[chapter] = graph
		_original_graphs[chapter] = graph
		for id: StringName in graph.get_conversation_ids():
			_chapters_by_conversation[String(id)] = chapter
	var saved: Dictionary = _journal.recover()
	if not _journal.problem.is_empty():
		blocked = _journal.problem
		return
	if saved.is_empty():
		return
	# Restore buffered inputs and export digest BEFORE validating `_unapplied` so a
	# stale-draft conflict never silently drops the author's unsaved typing (#549+).
	if saved.get("buffer") is Dictionary:
		buffer = saved["buffer"]
	if saved.get("live_buffer") is Dictionary:
		live_buffer = saved["live_buffer"]
	if saved.get("exported") is String:
		exported_digest = saved["exported"]
	_unapplied = saved["draft"]
	if not Patch.valid_envelope(_unapplied) or not _install(_unapplied["chapters"]):
		blocked = "旧草稿未应用。可以先导出原草稿到电脑核对。%s" % error
		return
	_unapplied = {}


## Whether this workspace validates bilingual candidate chapters (the live editor's) or
## only the Chinese master (the drawer's). The bootstrap keeps the workspace across an
## F9 cycle and has to know it is still handing out the right shape (#395).
func is_live() -> bool:
	return _live


func chapter_for(conversation: String) -> String:
	return _chapters_by_conversation.get(conversation, "")


## Everything this workspace holds, as values: the base chapters it loaded, the operation
## log it published, the graphs it validated, the chapters it left un-applied and the one
## kept input. A load that ended in `blocked` still carries its base chapters, which is
## how the blocked state survives being carried into the next install (#395).
func snapshot() -> Dictionary:
	return {
		"base": _base.duplicate(true),
		"by_conversation": _chapters_by_conversation.duplicate(true),
		"graphs": _graphs.duplicate(true),
		"original": _original_graphs.duplicate(true),
		"entries": _entries.duplicate(true),
		"data": _data.duplicate(true),
		"followups": _followups.duplicate(true),
		"sources": _sources.duplicate(true),
		"mirrors": _mirrors.duplicate(true),
		"unapplied": _unapplied.duplicate(true),
		"buffer": buffer.duplicate(true),
		"live_buffer": live_buffer.duplicate(true),
		"exported": exported_digest,
		"blocked": blocked,
		"error": error,
		"journal_sequence": _journal.sequence(),
		"journal_digest": _journal.digest(),
	}


## Adopts `snapshot()` from another workspace without re-reading or re-validating
## anything: the graphs in it were already proved when they were built. Used to hand the
## running session's author workspace to the next install of the live editor, so an F9
## cycle neither reloads every chapter nor forgets an applied edit or a kept input.
func restore(held: Dictionary) -> void:
	_base = held.get("base", {}).duplicate(true)
	_chapters_by_conversation = held.get("by_conversation", {}).duplicate(true)
	_graphs = held.get("graphs", {}).duplicate(true)
	_original_graphs = held.get("original", {}).duplicate(true)
	_entries = held.get("entries", {}).duplicate(true)
	_data = held.get("data", {}).duplicate(true)
	_followups = held.get("followups", {}).duplicate(true)
	_sources = held.get("sources", {}).duplicate(true)
	_mirrors = held.get("mirrors", {}).duplicate(true)
	_unapplied = held.get("unapplied", {}).duplicate(true)
	buffer = held.get("buffer", {}).duplicate(true)
	live_buffer = held.get("live_buffer", {}).duplicate(true)
	exported_digest = String(held.get("exported", ""))
	blocked = String(held.get("blocked", ""))
	error = String(held.get("error", ""))
	_journal.restore(String(held.get("journal_digest", "")), int(held.get("journal_sequence", 0)))


func chapter_ids() -> Array:
	return _base.keys()


func conversation_ids(chapter: String) -> Array:
	var data: Dictionary = _base.get(chapter, {})
	return data.get("conversations", {}).keys()


func nodes_for(chapter: String, conversation: String) -> Array:
	return Patch.get_conversation(_data.get(chapter, _base.get(chapter, {})), conversation).get("nodes", [])


func graph_for(chapter: String, original: bool = false) -> DialogueGraph:
	return (_original_graphs if original else _graphs).get(chapter)


func find_fields(query: String, limit: int) -> Array[Dictionary]:
	return ChoiceOps.find_fields(self, query, limit)


func choice_targets(chapter: String, conversation: String, hub: String) -> Array:
	return ChoiceOps.choice_targets(self, chapter, conversation, hub)


func change_count() -> int:
	var total := 0
	for entry: Dictionary in _entries.values():
		total += entry["ops"].size()
	return total


func has_exportable_changes() -> bool:
	return not _entries.is_empty() or Patch.valid_envelope(_unapplied)


func can_undo() -> bool:
	return blocked.is_empty() and not _undo.is_empty()


func _text_slot(chapter: String, conversation: String, node: String, choice: String) -> Dictionary:
	var slot := Patch.find_record(nodes_for(chapter, conversation), node)
	return slot if choice.is_empty() else Patch.find_record(Patch.choices_at(slot), choice)


func first_followup(chapter: String, conversation: String, hub: String, choice: String) -> String:
	var followups: Patch.Followups = _followups.get(chapter)
	return followups.first(conversation, hub, choice) if followups != null else ""


func is_placeholder(chapter: String, conversation: String, node: String) -> bool:
	var followups: Patch.Followups = _followups.get(chapter)
	return followups != null and followups.is_placeholder(conversation, node)


func placeholder_count() -> int:
	var count := 0
	for followups: Patch.Followups in _followups.values():
		count += followups.placeholders.size()
	return count


func editable_text(chapter: String, conversation: String, node: String, choice: String) -> String:
	if choice.is_empty() and is_placeholder(chapter, conversation, node):
		return "" # The prompt/note is never prefilled as if it were an authored line.
	return _text_slot(chapter, conversation, node, choice).get("text", "")


func set_text(chapter: String, conversation: String, node: String, choice: String, value: String) -> bool:
	var slot := _text_slot(chapter, conversation, node, choice)
	if slot.is_empty():
		error = "找不到这个字段。"
		return false
	var before: String = slot.get("text", "")
	if choice.is_empty() and is_placeholder(chapter, conversation, node) and value.begins_with(Patch.PLACEHOLDER):
		error = "请填写正文，不要保留占位标记。"
		return false
	if before == value:
		return true
	if not Patch.authored_text(value):
		error = "请输入 1–8000 字符，不能只留空白。"
		return false
	return _commit(chapter, {"kind": "text", "conversation": conversation, "node": node,
		"choice": choice, "before": before, "text": value})


func insert_line(chapter: String, conversation: String, anchor: String, speaker: String, text: String) -> String:
	var nodes := nodes_for(chapter, conversation)
	var target: Variant = Patch.continuation(nodes, Patch.find_record(nodes, anchor))
	var id := Patch.new_id()
	var reply := {"id": id, "speaker": speaker, "text": text, "next": target}
	var ok := _commit(chapter, {"kind": "insert", "conversation": conversation, "node": anchor,
		"before": target, "reply": reply})
	return id if ok else ""


func add_choice(chapter: String, conversation: String, anchor: String, text: String,
			target: Variant, reply_speaker: String = "", reply_text: String = "") -> String:
	var id := Patch.new_id()
	var reply: Variant = null
	if not reply_speaker.is_empty():
		reply = {"id": Patch.new_id(), "speaker": reply_speaker, "text": reply_text, "next": target}
		target = reply["id"]
	var node := Patch.find_record(nodes_for(chapter, conversation), anchor)
	var ok := _commit(chapter, {"kind": "choice", "conversation": conversation, "node": anchor,
		"before": Patch.choice_signature(node), "id": id, "text": text, "next": target, "reply": reply})
	return id if ok else ""


func append_followup(chapter: String, conversation: String, node: String, choice: String, lines: Array) -> String:
	if lines.is_empty() or lines.size() > Patch.MAX_ROUND_LINES:
		error = "每轮后续需要 1–12 句。"
		return ""
	var followups: Patch.Followups = _followups.get(chapter)
	var tail := followups.tail(conversation, node, choice) if followups != null else ""
	var nodes := nodes_for(chapter, conversation)
	var option := Patch.find_record(Patch.choices_at(Patch.find_record(nodes, node)), choice)
	var edge := Patch.followup_edge(nodes, option, tail)
	if option.is_empty() or not edge.has("next"):
		error = "先选中一个已有选项。"
		return ""
	var draft_lines: Array[Dictionary] = []
	for line: Variant in lines:
		if not line is Dictionary:
			error = "后续对白格式无效。"
			return ""
		draft_lines.append({"id": Patch.new_id(), "speaker": line.get("speaker"),
			"text": line.get("text"), "placeholder": line.get("placeholder", false)})
	var applied := _commit(chapter, {"kind": "followup", "conversation": conversation,
		"node": node, "choice": choice, "guard": Patch.option_signature(option),
		"after": tail, "before": edge["next"], "lines": draft_lines})
	return draft_lines[0]["id"] if applied else ""


## Confirm a completed form against the same guard/validation path as imported drafts.
## Keep a follow-up's option selected so another round can be appended immediately.
func apply_structure(mode: String, chapter: String, conversation: String, node: String,
		choice: String, values: Dictionary) -> Dictionary:
	match mode:
		"insert":
			var id := insert_line(chapter, conversation, node, values["speaker"], values["text"])
			return {} if id.is_empty() else {"node": id, "choice": ""}
		"choice":
			var id := ""
			var target: Variant = values["target"]
			if values["new_reply"]:
				id = add_choice(chapter, conversation, node, values["text"],
					null if target == "" else target, values["speaker"], values["reply"])
			else:
				id = add_choice(chapter, conversation, node, values["text"], target)
			return {} if id.is_empty() else {"node": node, "choice": id}
		"followup":
			var first := append_followup(chapter, conversation, node, choice, values["lines"])
			return {} if first.is_empty() else {"node": node, "choice": choice}
	return {}


## Only the isolated author process asks for these overrides. Unchanged chapters still
## come from DialogueLibrary, as do the other game's lookups of shipped content.
func graph_override(chapter: String, locale: String) -> DialogueGraph:
	if not _live or not blocked.is_empty() or not _data.has(chapter):
		return null
	if locale == Patch.LOCALE:
		return _graphs[chapter]
	if locale == NativeChapter.ENGLISH:
		return _mirrors[chapter]["graph"]
	return null


func save_live_buffer(values: Dictionary) -> bool:
	if not _live or not blocked.is_empty() or not _save_state(_entries, values):
		return false
	live_buffer = values.duplicate(true)
	revision += 1
	workspace_changed.emit()
	return true


func live_body_anchor(address: Dictionary) -> String:
	return _text_slot(address["chapter"], address["conversation"], address["node"], "").get("text", "")


func apply_live_text(address: Dictionary, before: String, text: String, clear_live_buffer: bool = true) -> bool:
	var slot := _text_slot(address["chapter"], address["conversation"], address["node"], "")
	if slot.is_empty() or slot.get("text") != before:
		error = "当前原文已改变；保留输入，没有覆盖。"
		return false
	return _commit(address["chapter"], {"kind": "text", "conversation": address["conversation"],
		"node": address["node"], "choice": "", "before": before, "text": text}, true, clear_live_buffer)


## The live path for an option's own words (the line's own words go through
## `apply_live_text`): the same guard - the slot must still hold what the author saw,
## or the write refuses instead of overwriting a change made elsewhere.
func apply_live_choice_text(address: Dictionary, before: String, text: String, clear_live_buffer: bool = true) -> bool:
	var slot := _text_slot(address["chapter"], address["conversation"], address["node"], address["choice"])
	if slot.is_empty() or slot.get("text") != before:
		error = "当前原文已改变；保留输入，没有覆盖。"
		return false
	return _commit(address["chapter"], {"kind": "text", "conversation": address["conversation"],
		"node": address["node"], "choice": address["choice"], "before": before, "text": text}, true, clear_live_buffer)


func apply_live_choice_add(address: Dictionary, text: String, target: String, clear_live_buffer: bool = true) -> String:
	return ChoiceOps.add_live_choice(self, address, text, target, clear_live_buffer)


func apply_live_choice_delete(address: Dictionary, choice_id: String, clear_live_buffer: bool = true) -> bool:
	return ChoiceOps.delete_live_choice(self, address, choice_id, clear_live_buffer)


func apply_live_choice_move(address: Dictionary, choice_id: String, delta: int, clear_live_buffer: bool = true) -> bool:
	return ChoiceOps.move_live_choice(self, address, choice_id, delta, clear_live_buffer)


func round_anchor(address: Dictionary) -> Dictionary:
	return ChoiceOps.round_anchor(self, address)


func apply_live_round(address: Dictionary, anchor: Dictionary, values: Dictionary) -> bool:
	return ChoiceOps.apply_live_round(self, address, anchor, values)


func export_chapter(chapter: String) -> Dictionary:
	if not _live or not blocked.is_empty() or not _data.has(chapter) or _data[chapter] == _base[chapter]:
		return {"error": "这一章还没有可导出的已应用修改。"}
	var followups: Patch.Followups = _followups.get(chapter)
	if followups != null and not followups.placeholders.is_empty():
		return {"error": "这一章仍有占位对白，请先补写。可从草稿抽屉导出原草稿。"}
	return NativeChapter.files(chapter, _data[chapter], _mirrors[chapter], _sources[chapter])


func journal_directory() -> String:
	return _journal.directory()


func has_conflict() -> bool:
	return not blocked.is_empty()


func has_chapter_draft(chapter: String) -> bool:
	return blocked.is_empty() and _data.has(chapter)


func chapter_change_count(chapter: String) -> int:
	var entry: Variant = _entries.get(chapter)
	return (entry["ops"] as Array).size() if entry is Dictionary and entry.get("ops") is Array else 0


func conflict_report() -> Dictionary:
	return Conflict.inspect(_base, _unapplied, _journal.directory(), live_buffer, buffer, blocked)


func export_conflict_draft(custom_path: String = "") -> Dictionary:
	var res := Conflict.export_raw_conflict_json(self, custom_path)
	if bool(res.get("ok", false)):
		last_conflict_export_path = String(res.get("absolute_path", ""))
	return res


func apply_safe_migration(confirmed: bool) -> Dictionary:
	return Conflict.apply_safe_migration(self, confirmed)


func discard_conflict_draft(confirmed: bool, keep_buffers: bool = true) -> Dictionary:
	return Conflict.discard_conflict_draft(self, confirmed, keep_buffers)


func _apply_recovery_entries(entries: Dictionary, keep_buffers: bool) -> bool:
	error = ""
	var prev_blocked := blocked
	var prev_buffer := buffer.duplicate(true)
	var prev_live := live_buffer.duplicate(true)
	var prev_unapplied := _unapplied.duplicate(true)
	var prev_undo := _undo.duplicate(true)
	blocked = ""
	_unapplied = {}
	_undo.clear()
	if not keep_buffers:
		buffer = {}
		live_buffer = {}
	if not _install(entries, _live, not keep_buffers):
		blocked = prev_blocked
		buffer = prev_buffer
		live_buffer = prev_live
		_unapplied = prev_unapplied
		_undo = prev_undo
		return false
	if not _live and not _save_state(_entries, live_buffer):
		blocked = prev_blocked
		_unapplied = prev_unapplied
		_undo = prev_undo
		return false
	return true


func _commit(chapter: String, operation: Dictionary, persist_live: bool = false, clear_live_buffer: bool = true) -> bool:
	error = ""
	if not blocked.is_empty() or not _base.has(chapter) or (persist_live and not _live):
		error = "修改目标不可用。"
		return false
	var all := _entries.duplicate(true)
	var entry: Dictionary = all.get(chapter, {"base": Patch.digest(_base[chapter]), "ops": []})
	entry.erase("result")
	var ops: Array = entry["ops"]
	var previous: Dictionary = ops.back() if not ops.is_empty() else {}
	if operation["kind"] == "text" and previous.get("kind") == "text" \
			and previous["conversation"] == operation["conversation"] and previous["node"] == operation["node"] \
			and previous["choice"] == operation["choice"]:
		operation["before"] = previous["before"]
		ops.pop_back()
	if operation["kind"] != "text" or operation["before"] != operation["text"]:
		ops.append(operation)
	if ops.is_empty():
		all.erase(chapter)
	else:
		all[chapter] = entry
	if JSON.stringify(all).to_utf8_buffer().size() > LOG_LIMIT:
		error = "草稿已到容量上限，请先导出。"
		return false
	var before := _entries
	if not _install(all, persist_live, clear_live_buffer):
		return false
	_remember_undo(before)
	return true


func _remember_undo(before: Dictionary) -> void:
	_undo.push_back(before)
	if _undo.size() > UNDO_LIMIT:
		_undo.pop_front()


func _install(entries: Dictionary, persist_live: bool = false, clear_live_buffer: bool = true) -> bool:
	var parsed := {}
	var installed := entries.duplicate(true)
	for chapter: Variant in installed:
		if not _base.has(chapter) or not installed[chapter] is Dictionary:
			error = "草稿引用了未知章节。"
			return false
		var entry: Dictionary = installed[chapter]
		var result := Patch.apply_chapter(_base[chapter], chapter, entry)
		if result.has("error"):
			error = result["error"]
			return false
		var followups: Patch.Followups = result.get("followups")
		if followups == null or followups.placeholders.is_empty():
			entry["result"] = Patch.digest(result["data"])
		else:
			entry.erase("result") # An unfinished chapter cannot be treated as published.
		if _live:
			var pair := NativeChapter.compile_pair(result["data"], result["graph"], _sources[chapter])
			if pair.has("error"):
				error = pair["error"]
				return false
			result["mirror"] = pair
		parsed[chapter] = result
	# A failed write cannot publish even a valid new edge. Keep the last accepted
	# graph and the un-applied input intact; the author can try again.
	var next_live_buffer: Dictionary = {} if clear_live_buffer else live_buffer
	if persist_live and not _save_state(installed, next_live_buffer):
		error = save_problem()
		return false
	for chapter: String in _data.keys():
		if not parsed.has(chapter):
			_graphs[chapter] = _original_graphs[chapter]
	_data.clear()
	_followups.clear()
	_mirrors.clear()
	for chapter: String in parsed:
		_data[chapter] = parsed[chapter]["data"]
		_graphs[chapter] = parsed[chapter]["graph"]
		if _live:
			_mirrors[chapter] = parsed[chapter]["mirror"]
		if parsed[chapter].has("followups"):
			_followups[chapter] = parsed[chapter]["followups"]
	_entries = installed
	if persist_live and clear_live_buffer:
		live_buffer = {}
	revision += 1
	workspace_changed.emit()
	return true


func undo() -> bool:
	if not can_undo() or not _install(_undo.back(), false, false):
		return false
	_undo.pop_back()
	return true


func reset() -> bool:
	if blocked.is_empty() and not _entries.is_empty():
		var before := _entries
		if _install({}, false, true):
			_remember_undo(before)
			buffer = {}
			live_buffer = {}
			return true
	return false


func portable_draft() -> Dictionary:
	if not _unapplied.is_empty():
		return _unapplied
	return _envelope(_entries)


func _envelope(entries: Dictionary) -> Dictionary:
	return {"format": Patch.FORMAT, "version": Patch.VERSION, "locale": Patch.LOCALE,
		"base_commit": ProjectSettings.get_setting("authoring/base_commit", "local"), "chapters": entries}


func save_editor_state() -> bool:
	return blocked.is_empty() and _save_state(_entries, live_buffer)


func _save_state(entries: Dictionary, input: Dictionary) -> bool:
	return _journal.save({"draft": _envelope(entries), "buffer": buffer, "live_buffer": input, "exported": exported_digest})


func recovery_notice() -> String:
	return _journal.recovery_notice


func has_save_error() -> bool:
	return _journal.last_error != OK


func save_problem() -> String:
	if _journal.last_error == ERR_INVALID_PARAMETER:
		return "草稿超出本机保存上限。"
	return "草稿未写入本机（错误 %d）。" % _journal.last_error


func export_json() -> String:
	return JSON.stringify(portable_draft(), "", true, true) + "\n"


func is_unexported() -> bool:
	return has_exportable_changes() and export_json().sha256_text() != exported_digest
