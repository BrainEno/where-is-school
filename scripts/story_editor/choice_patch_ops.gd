extends RefCounted
## Live choice mutation helpers extracted from `draft_store.gd` so the store stays
## well under the 600-line cap while keeping every edit on the same `_commit` +
## `NativeChapter.compile_pair()` validation and journal persistence path.

const Patch := preload("res://scripts/story_editor/dialogue_patch.gd")


static func add_live_choice(store: Variant, address: Dictionary, text: String, target: String) -> String:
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
	return id if bool(store._commit(chapter, op, true)) else ""


static func delete_live_choice(store: Variant, address: Dictionary, choice_id: String) -> bool:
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
	return bool(store._commit(chapter, op, true))


static func move_live_choice(store: Variant, address: Dictionary, choice_id: String, delta: int) -> bool:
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
	return bool(store._commit(chapter, op, true))
