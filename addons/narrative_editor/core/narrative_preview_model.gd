extends RefCounted
## Editor-only helper that builds structured navigation links, live NarrativeStream
## preview sequences, and bilingual parity reports from NarrativeStore's live docs.

const JsonText := preload("res://addons/narrative_editor/core/narrative_json_text.gd")


## Structured navigation graph links (predecessors, successors, choices, check branches)
## for quick-jump buttons in the upgraded Narrative Editor dock.
static func node_navigation_links(
	structure_root: Dictionary, conversation_id: String, node_index: int
) -> Dictionary:
	var result := {
		"predecessors": [],
		"successors": [],
		"has_check": false,
		"check": {},
		"entry_type_label": "旁白",
	}
	var conv := _conversation_dict(structure_root, conversation_id)
	var nodes: Variant = conv.get("nodes", null)
	if not (nodes is Array):
		return result
	var node_list: Array = nodes
	if node_index < 0 or node_index >= node_list.size():
		return result
	var id_to_index: Dictionary = {}
	for i in node_list.size():
		if node_list[i] is Dictionary:
			id_to_index[String((node_list[i] as Dictionary).get("id", ""))] = i
	var current: Dictionary = node_list[node_index] as Dictionary
	var current_id := String(current.get("id", ""))
	result["entry_type_label"] = _classify_node_label(current, bool(conv.get("subjective", false)))

	var preds: Array[Dictionary] = []
	for i in node_list.size():
		if not (node_list[i] is Dictionary):
			continue
		var other: Dictionary = node_list[i] as Dictionary
		var other_id := String(other.get("id", ""))
		if _node_targets_id(other, current_id):
			preds.append({"node_id": other_id, "node_index": i, "label": "← %s" % other_id})
	result["predecessors"] = preds

	var succs: Array[Dictionary] = []
	var next_id := _as_str(current.get("next", ""))
	if not next_id.is_empty() and id_to_index.has(next_id):
		succs.append({
			"node_id": next_id,
			"node_index": int(id_to_index[next_id]),
			"kind": "next",
			"label": "下一步 → %s" % next_id,
		})
	var check_raw: Variant = current.get("check", null)
	if check_raw is Dictionary:
		var check_dict: Dictionary = check_raw
		result["has_check"] = true
		result["check"] = check_dict.duplicate(true)
		var pass_id := _as_str(check_dict.get("success_next", ""))
		if not pass_id.is_empty() and id_to_index.has(pass_id):
			succs.append({
				"node_id": pass_id,
				"node_index": int(id_to_index[pass_id]),
				"kind": "check_success",
				"label": "检定成功 → %s" % pass_id,
			})
		var fail_id := _as_str(check_dict.get("failure_next", ""))
		if not fail_id.is_empty() and id_to_index.has(fail_id):
			succs.append({
				"node_id": fail_id,
				"node_index": int(id_to_index[fail_id]),
				"kind": "check_failure",
				"label": "检定失败 → %s" % fail_id,
			})
	var choices_raw: Variant = current.get("choices", [])
	if choices_raw is Array:
		for ci in (choices_raw as Array).size():
			var c: Variant = (choices_raw as Array)[ci]
			if not (c is Dictionary):
				continue
			var cid := _as_str((c as Dictionary).get("id", "choice_%d" % ci))
			var cnext := _as_str((c as Dictionary).get("next", ""))
			if not cnext.is_empty() and id_to_index.has(cnext):
				succs.append({
					"node_id": cnext,
					"node_index": int(id_to_index[cnext]),
					"kind": "choice",
					"label": "选项[%s] → %s" % [cid, cnext],
				})
	result["successors"] = succs
	return result


## Builds NarrativeStream-compatible entries for the editor's live preview panel,
## using live unsaved edits in `locale`.
static func preview_dialogue(
	docs: Dictionary,
	structure_root: Dictionary,
	conversation_id: String,
	up_to_index: int,
	locale: String
) -> Dictionary:
	var out := {"entries": [], "choices": [], "check": {}, "success_entry": {}, "failure_entry": {}}
	var conv := _conversation_dict(structure_root, conversation_id)
	var nodes: Variant = conv.get("nodes", null)
	if not (nodes is Array):
		return out
	var node_list: Array = nodes
	if node_list.is_empty():
		return out
	var target_idx := clampi(up_to_index, 0, node_list.size() - 1)
	var defaults := {
		"default_source": String(conv.get("default_source", "observed")),
		"subjective": bool(conv.get("subjective", false)),
	}
	var start_idx := maxi(0, target_idx - 3)
	var id_to_index: Dictionary = {}
	for i in node_list.size():
		if node_list[i] is Dictionary:
			id_to_index[String((node_list[i] as Dictionary).get("id", ""))] = i
	var entries: Array[Dictionary] = []
	for i in range(start_idx, target_idx + 1):
		if node_list[i] is Dictionary:
			entries.append(
				_build_preview_entry(docs, conversation_id, i, node_list[i] as Dictionary, defaults, locale)
			)
	out["entries"] = entries

	var cur: Dictionary = node_list[target_idx] as Dictionary
	var choices_out: Array[Dictionary] = []
	var choices_raw: Variant = cur.get("choices", [])
	if choices_raw is Array:
		for ci in (choices_raw as Array).size():
			var c: Variant = (choices_raw as Array)[ci]
			if not (c is Dictionary):
				continue
			var cd: Dictionary = c
			var ctext := _effective(
				docs,
				["conversations", conversation_id, "nodes", target_idx, "choices", ci, "text"],
				locale,
				""
			)
			choices_out.append({
				"id": String(cd.get("id", "")),
				"text": ctext,
				"next": String(cd.get("next", "")),
				"locked": cd.has("conditions"),
				"lock_reason": String(cd.get("lock_reason", "")),
			})
	out["choices"] = choices_out

	var check_raw: Variant = cur.get("check", null)
	if check_raw is Dictionary:
		var cd: Dictionary = check_raw
		out["check"] = cd.duplicate(true)
		var s_next := String(cd.get("success_next", ""))
		if id_to_index.has(s_next):
			var si := int(id_to_index[s_next])
			out["success_entry"] = _build_preview_entry(
				docs, conversation_id, si, node_list[si] as Dictionary, defaults, locale
			)
		var f_next := String(cd.get("failure_next", ""))
		if id_to_index.has(f_next):
			var fi := int(id_to_index[f_next])
			out["failure_entry"] = _build_preview_entry(
				docs, conversation_id, fi, node_list[fi] as Dictionary, defaults, locale
			)
	return out


## Builds a preview payload for an inspection item.
static func preview_inspection(
	docs: Dictionary, structure_root: Dictionary, inspection_id: String, locale: String
) -> Dictionary:
	var entry_raw: Variant = structure_root.get(inspection_id, null)
	if not (entry_raw is Dictionary):
		return {"entries": [], "choices": [], "check": {}}
	var data: Dictionary = entry_raw
	var title := _effective(docs, [inspection_id, "title"], locale, "")
	var text := _effective(docs, [inspection_id, "text"], locale, "")
	var speaker := String(data.get("speaker", "protagonist"))
	var entries: Array[Dictionary] = [{
		"entry_id": "preview_insp_%s" % inspection_id,
		"entry_type": NarrativeStream.EntryType.OBSERVATION,
		"speaker_id": speaker,
		"speaker_display_name": speaker.to_upper(),
		"speaker_role": "",
		"content": text,
		"title": title,
		"source_event_id": "inspection/%s" % inspection_id,
		"subjective": false,
		"accent_color": Palette.ACCENT,
		"badge": "",
		"metadata": {},
	}]
	return {"entries": entries, "choices": [], "check": {}}


## Builds a preview payload for an inner ability voice.
static func preview_ability(
	docs: Dictionary, structure_root: Dictionary, ability_id: String, locale: String
) -> Dictionary:
	var abilities: Variant = structure_root.get("abilities", null)
	if not (abilities is Dictionary) or not (abilities as Dictionary).has(ability_id):
		return {"entries": [], "choices": [], "check": {}}
	var name_text := _effective(docs, ["abilities", ability_id, "name"], locale, ability_id)
	var desc_text := _effective(docs, ["abilities", ability_id, "description"], locale, "")
	var entries: Array[Dictionary] = [{
		"entry_id": "preview_ability_%s" % ability_id,
		"entry_type": NarrativeStream.EntryType.CONSCIOUSNESS_VOICE,
		"speaker_id": "voice_%s" % ability_id,
		"speaker_display_name": name_text,
		"speaker_role": "",
		"content": desc_text,
		"title": "",
		"source_event_id": "ability/%s" % ability_id,
		"subjective": false,
		"accent_color": Palette.RED_INK,
		"badge": "",
		"metadata": {},
	}]
	return {"entries": entries, "choices": [], "check": {}}


## Scans fields for missing bilingual translations and empty required content.
static func bilingual_parity_report(fields: Array[Dictionary], locales: Array[String]) -> Dictionary:
	var missing: Array[String] = []
	for field: Dictionary in fields:
		var values: Dictionary = field.get("values", {})
		var label := String(field.get("label", ""))
		var is_required := bool(field.get("required", false)) or (
			not bool(field.get("optional", false))
			and (label.contains("台词") or label.contains("正文") or label.contains("选项") or label == "text")
		)
		var has_any := false
		var empty_locales: Array[String] = []
		for loc: String in locales:
			if not String(values.get(loc, "")).strip_edges().is_empty():
				has_any = true
			else:
				empty_locales.append(loc)
		if has_any and not empty_locales.is_empty():
			missing.append("%s 缺少 %s" % [label, ",".join(PackedStringArray(empty_locales))])
		elif is_required and not has_any and not empty_locales.is_empty():
			missing.append("%s 内容为空（%s）" % [label, ",".join(PackedStringArray(empty_locales))])
	return {"missing_count": missing.size(), "missing_items": missing}


static func _conversation_dict(structure_root: Dictionary, conversation_id: String) -> Dictionary:
	var convs: Variant = structure_root.get("conversations", null)
	if convs is Dictionary and (convs as Dictionary).get(conversation_id) is Dictionary:
		return (convs as Dictionary)[conversation_id] as Dictionary
	return {}


static func _as_str(v: Variant) -> String:
	return "" if v == null else String(v)


static func _node_targets_id(node: Dictionary, target_id: String) -> bool:
	if target_id.is_empty():
		return false
	if _as_str(node.get("next", "")) == target_id:
		return true
	var check_raw: Variant = node.get("check", null)
	if check_raw is Dictionary:
		if _as_str((check_raw as Dictionary).get("success_next", "")) == target_id:
			return true
		if _as_str((check_raw as Dictionary).get("failure_next", "")) == target_id:
			return true
	var choices_raw: Variant = node.get("choices", [])
	if choices_raw is Array:
		for c: Variant in (choices_raw as Array):
			if c is Dictionary and _as_str((c as Dictionary).get("next", "")) == target_id:
				return true
	return false


static func _classify_node_label(node: Dictionary, subjective: bool) -> String:
	var speaker := String(node.get("speaker", ""))
	if speaker.is_empty() or speaker == "narrator":
		return "旁白"
	if speaker.begins_with("voice_"):
		return "人格/意识声音"
	if speaker == "protagonist" and subjective:
		return "主角内心独白"
	if speaker == "protagonist":
		return "主角对白/自述"
	return "NPC 对白"


static func _effective(docs: Dictionary, address: Array, locale: String, fallback: String) -> String:
	var doc: Variant = docs.get(locale, null)
	if doc == null:
		return fallback
	return (doc as JsonText).effective_string(address, fallback)


static func _build_preview_entry(
	docs: Dictionary,
	conversation_id: String,
	node_index: int,
	node: Dictionary,
	defaults: Dictionary,
	locale: String
) -> Dictionary:
	var speaker := String(node.get("speaker", ""))
	var node_id := String(node.get("id", ""))
	var text := _effective(docs, ["conversations", conversation_id, "nodes", node_index, "text"], locale, "")
	var source := String(node.get("source", String(defaults.get("default_source", "observed"))))
	var subjective := bool(defaults.get("subjective", false))
	var line := {
		"conversation_id": conversation_id,
		"node_id": node_id,
		"speaker_id": speaker,
		"speaker": speaker,
		"text": text,
		"source": source,
		"subjective": subjective,
		"entry_type": String(node.get("entry_type", "")),
	}
	var entry_type := NarrativeStream.classify_line(line)
	return {
		"entry_id": "preview_%s_%s" % [conversation_id, node_id],
		"entry_type": entry_type,
		"speaker_id": speaker,
		"speaker_display_name": speaker.to_upper() if not speaker.is_empty() else "",
		"speaker_role": "",
		"content": text,
		"title": "",
		"source_event_id": "%s/%s" % [conversation_id, node_id],
		"subjective": subjective,
		"accent_color": Palette.RED_INK if speaker.begins_with("voice_") else Palette.ACCENT,
		"badge": "",
		"metadata": {},
	}
