class_name DialogueAuthorMode
extends RefCounted
## Live author-editing refresh, rewind, and backlog re-rendering helpers for
## DialogueController.


static func refresh_author_dialogue(c: DialogueController) -> bool:
	if not c._author_editing or not c.get_tree().paused or c._mode != DialogueController.Mode.CONVERSATION:
		return false
	if not c._runtime.rebind_graph(c._graph_for(c._runtime.get_active_conversation_id()), false):
		return false
	var line := c._runtime.get_current_line()
	if line.get("text") != c._current_line.get("text"):
		c._current_line = line
		var descriptor := c._descriptor(line)
		c._history.update_last(descriptor)
		if c._backlog != null:
			c._backlog.replace_last(descriptor)
		c._panel.update_author_body(String(line["text"]))
		c._remember_line(line, String(descriptor["identity"]))
	var choices := c._describe_choices(c._runtime.get_current_choices())
	if choices != c._current_choices:
		c._current_choices = choices
		c._panel.set_choices(choices)
	c.author_line_refreshed.emit()
	return true


## Refreshes the currently displayed conversation line and choices from the live author
## graph provider without requiring the game tree to be paused or re-running effects.
static func refresh_live_workbench(c: DialogueController) -> bool:
	if c == null or c._mode != DialogueController.Mode.CONVERSATION:
		return false
	if c._runtime == null or not c._runtime.is_active() or not c._author_graph.is_valid():
		return false
	var graph := c._graph_for(c._runtime.get_active_conversation_id())
	if not c._runtime.rebind_graph(graph, false):
		return false
	var line := c._runtime.get_current_line()
	if not line.is_empty() and line.get("text") != c._current_line.get("text"):
		c._current_line = line
		var descriptor := c._descriptor(line)
		c._history.update_last(descriptor)
		if c._backlog != null:
			c._backlog.replace_last(descriptor)
		c._panel.update_author_body(String(line["text"]), true)
		c._remember_line(line, String(descriptor["identity"]))
	var choices := c._describe_choices(c._runtime.get_current_choices())
	if choices != c._current_choices:
		c._current_choices = choices
		c._panel.set_choices(choices)
	c.author_line_refreshed.emit()
	return true


static func author_go_back(c: DialogueController) -> String:
	if not c._author_editing or not c.is_inside_tree() or c.get_tree() == null:
		return "现在不能回到上一句。"
	if not c.get_tree().paused or c._mode != DialogueController.Mode.CONVERSATION:
		return "现在不能回到上一句。"
	if c._runtime == null or not c._runtime.is_active():
		return "现在不能回到上一句。"
	var target := author_back_target(c._history, c._runtime)
	if target.is_empty():
		return "这是本会话呈现过的第一句，前面没有可回的对白。"
	if not c._runtime.reseat_author(StringName(String(target["node_id"]))):
		return "上一句现在进不去（前置条件已不再满足）。"
	var target_identity := DialogueHistory.identify(target)
	while c._history.size() > 0:
		var newest := c._history.entries()
		var last: Dictionary = newest[newest.size() - 1]
		if DialogueHistory.identify(last) == target_identity:
			break
		c._history.pop_last()
	c._current_line = c._runtime.get_current_line()
	if c._current_line.is_empty():
		return "上一句没有可显示的文本。"
	var descriptor := c._descriptor(c._current_line)
	c._history.update_last(descriptor)
	c._remember_line(c._current_line, String(descriptor.get("identity", "")))
	if c._panel.has_method("set_active_stream_entry"):
		c._panel.set_active_stream_entry("")
	c._panel.show_line(c._current_line, true)
	c._current_choices = c._describe_choices(c._runtime.get_current_choices())
	c._panel.set_choices(c._current_choices)
	if c._backlog != null:
		c._backlog.rebuild()
	var was_subjective := c._subjective
	var is_subjective := bool(c._current_line.get("subjective", false))
	if is_subjective != was_subjective:
		c._subjective = is_subjective
		c.subjective_changed.emit(c._subjective)
	return ""


static func author_back_target(history: DialogueHistory, runtime: DialogueRuntime) -> Dictionary:
	var entries := history.entries()
	if entries.size() < 2:
		return {}
	var conversation := String(runtime.get_active_conversation_id())
	for index in range(entries.size() - 2, -1, -1):
		var entry: Dictionary = entries[index]
		if (
			String(entry.get("conversation_id", "")) == conversation
			and not String(entry.get("node_id", "")).is_empty()
		):
			return entry
	return {}


static func render_entry(c: DialogueController, descriptor: Dictionary) -> Dictionary:
	var conversation_id := StringName(String(descriptor.get("conversation_id", "")))
	var node_id := StringName(String(descriptor.get("node_id", "")))
	if not String(conversation_id).is_empty() and c._library != null:
		var graph := c._graph_for(conversation_id)
		if graph != null:
			var conversation := graph.get_conversation(conversation_id)
			if conversation != null:
				var node: DialogueGraph.DialogueNode = conversation.nodes.get(node_id, null)
				if node != null:
					return DialogueRuntime.compose_line(
						conversation, node, c._characters, c._abilities
					)
	var inspection_id := StringName(String(descriptor.get("inspection_id", "")))
	if not String(inspection_id).is_empty() and c._inspections != null:
		var inspection := c._inspections.get_inspection(inspection_id)
		if inspection != null:
			return c._compose_inspection(inspection, String(descriptor.get("variant", "first")))
	return descriptor.duplicate(true)
