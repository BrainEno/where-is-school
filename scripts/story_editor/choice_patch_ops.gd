extends RefCounted
## Live choice mutation helpers extracted from `draft_store.gd` so the store stays
## well under the 600-line cap while keeping every edit on the same `_commit` +
## `NativeChapter.compile_pair()` validation and journal persistence path.

const Patch := preload("res://scripts/story_editor/dialogue_patch.gd")


static func add_live_choice(
	store: Variant, address: Dictionary, text: String, target: String, clear_live_buffer: bool = true
) -> String:
	var chapter := String(address.get("chapter", ""))
	var conversation := String(address.get("conversation", ""))
	var node_id := String(address.get("node", ""))
	var node := Patch.find_record(store.nodes_for(chapter, conversation), node_id)
	if node.is_empty() or not Patch.can_add_choice(node):
		store.error = "当前节点不是可新增选项的纯选择点。"
		return ""
	var id := Patch.new_id()
	var op := {
		"kind": "choice",
		"conversation": conversation,
		"node": node_id,
		"before": Patch.choice_signature(node),
		"id": id,
		"text": text,
		"next": target,
		"reply": null,
	}
	return id if bool(store._commit(chapter, op, true, clear_live_buffer)) else ""


static func delete_live_choice(
	store: Variant, address: Dictionary, choice_id: String, clear_live_buffer: bool = true
) -> bool:
	var chapter := String(address.get("chapter", ""))
	var conversation := String(address.get("conversation", ""))
	var node_id := String(address.get("node", ""))
	var node := Patch.find_record(store.nodes_for(chapter, conversation), node_id)
	if node.is_empty() or not Patch.can_add_choice(node):
		store.error = "当前节点不支持删除选项。"
		return false
	var op := {
		"kind": "choice_delete",
		"conversation": conversation,
		"node": node_id,
		"choice": choice_id,
		"before": Patch.choice_signature(node),
	}
	return bool(store._commit(chapter, op, true, clear_live_buffer))


static func move_live_choice(
	store: Variant, address: Dictionary, choice_id: String, delta: int, clear_live_buffer: bool = true
) -> bool:
	var chapter := String(address.get("chapter", ""))
	var conversation := String(address.get("conversation", ""))
	var node_id := String(address.get("node", ""))
	var node := Patch.find_record(store.nodes_for(chapter, conversation), node_id)
	if node.is_empty() or not Patch.can_add_choice(node):
		store.error = "当前节点不支持重排选项。"
		return false
	var choices := Patch.choices_at(node)
	var cur := -1
	for i in choices.size():
		if choices[i] is Dictionary and choices[i].get("id") == choice_id:
			cur = i
			break
	if cur < 0:
		store.error = "找不到要移动的选项。"
		return false
	var target_index := cur + delta
	if target_index < 0 or target_index >= choices.size():
		return false
	var op := {
		"kind": "choice_reorder",
		"conversation": conversation,
		"node": node_id,
		"choice": choice_id,
		"to_index": target_index,
		"before": Patch.choice_signature(node),
	}
	return bool(store._commit(chapter, op, true, clear_live_buffer))


## Search the validated draft, including new lines and choices. Results carry IDs, not
## a menu index or a copy of the whole field, so a jump always opens the real field.
static func find_fields(store: Variant, query: String, limit: int) -> Array[Dictionary]:
	var found: Array[Dictionary] = []
	var needle := query.strip_edges().to_lower()
	if needle.is_empty() or limit <= 0:
		return found
	for chapter: String in store.chapter_ids():
		for conversation: String in store.conversation_ids(chapter):
			for row: Dictionary in store.nodes_for(chapter, conversation):
				var node: String = row["id"]
				var text: String = row.get("text", "")
				var keys := "%s %s %s %s" % [chapter, conversation, node, row["speaker"]]
				if keys.to_lower().contains(needle) or text.to_lower().contains(needle):
					found.append(_match_field(chapter, conversation, node, "", text, needle))
					if found.size() >= limit:
						return found
				for option: Dictionary in Patch.choices_at(row):
					var id: String = option["id"]
					text = option["text"]
					if id.to_lower().contains(needle) or text.to_lower().contains(needle):
						found.append(_match_field(chapter, conversation, node, id, text, needle))
						if found.size() >= limit:
							return found
	return found


static func _match_field(
	chapter: String, conversation: String, node: String, choice: String, text: String, needle: String
) -> Dictionary:
	var plain := text.replace("\n", " ")
	var offset := maxi(0, plain.to_lower().find(needle) - 8)
	var excerpt := plain.substr(offset, 34)
	return {"chapter": chapter, "conversation": conversation, "node": node, "choice": choice,
		"sample": ("…" if offset > 0 else "") + excerpt}


static func round_anchor(store: Variant, address: Dictionary) -> Dictionary:
	var chapter: String = address["chapter"]
	var conversation: String = address["conversation"]
	var node: String = address["node"]
	var choice: String = address["choice"]
	var option: Dictionary = store._text_slot(chapter, conversation, node, choice)
	var followups: Patch.Followups = store._followups.get(chapter)
	var tail := followups.tail(conversation, node, choice) if followups != null else ""
	var edge := Patch.followup_edge(store.nodes_for(chapter, conversation), option, tail)
	if choice.is_empty() or option.is_empty() or not edge.get("next") is String or edge["next"].is_empty():
		return {}
	return {"guard": Patch.option_signature(option), "after": tail, "before": edge["next"]}


static func apply_live_round(store: Variant, address: Dictionary, anchor: Dictionary, values: Dictionary) -> bool:
	if anchor.is_empty() or anchor != round_anchor(store, address):
		store.error = "选项的去向已改变，或已接入带选项的下一轮。没有覆盖连接。"
		return false
	var lines: Array[Dictionary] = []
	var choices: Array[Dictionary] = []
	if not values.get("lines") is Array or not values.get("choices") is Array:
		store.error = "后续表单格式无效。"
		return false
	for row: Variant in values["lines"]:
		if not row is Dictionary:
			store.error = "后续对白格式无效。"
			return false
		lines.append({"id": Patch.new_id(), "speaker": row.get("speaker"), "text": row.get("text"), "placeholder": false})
	for row: Variant in values["choices"]:
		if not row is Dictionary:
			store.error = "新选项格式无效。"
			return false
		choices.append({"id": Patch.new_id(), "text": row.get("text"), "next": row.get("next")})
	var operation := anchor.merged({"kind": "round", "conversation": address["conversation"],
		"node": address["node"], "choice": address["choice"], "lines": lines, "choices": choices})
	return bool(store._commit(address["chapter"], operation, true))


static func choice_targets(store: Variant, chapter: String, conversation: String, hub: String) -> Array:
	var graph: DialogueGraph = store.graph_for(chapter)
	var entry := graph.get_conversation(StringName(conversation)) if graph != null else null
	if entry == null:
		return []
	var followups: Patch.Followups = store._followups.get(chapter)
	var targets := []
	for row: Dictionary in store.nodes_for(chapter, conversation):
		if followups != null and followups.owns_line(conversation, row["id"]):
			continue
		var reachable := DialogueGraph.reachable_nodes(entry, StringName(row["id"]))
		if not reachable.has(StringName(hub)):
			targets.append(row)
	return targets
