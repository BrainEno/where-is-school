class_name DialogueGraphValidator
extends RefCounted
## Static structural and subjective-scene validator for `DialogueGraph`.
## Extracted from `DialogueGraph` to keep parsing and graph-integrity verification
## as separate, focused modules.


static func validate_conversation(
	conversation: DialogueGraph.Conversation,
	path: String,
	errors: Array[String],
	factual_sources: Array[String],
	imagination_abilities: Array[StringName],
) -> void:
	var label := "%s: conversation '%s'" % [path, conversation.conversation_id]

	if conversation.nodes.is_empty():
		errors.append("%s has no valid nodes." % label)
		return

	if String(conversation.start_id).is_empty():
		conversation.start_id = conversation.order[0]
	elif not conversation.nodes.has(conversation.start_id):
		errors.append("%s start node '%s' does not exist." % [label, conversation.start_id])
	else:
		var first: DialogueGraph.DialogueNode = conversation.nodes[conversation.start_id]
		if not (first.requires.is_empty() and first.all_flags.is_empty()
				and first.not_flags.is_empty()):
			errors.append(
				("%s: the start node '%s' is conditional, so the conversation can "
				+ "begin by showing nothing. Move the conditions to the second node "
				+ "and let the first one always present a line.")
				% [label, conversation.start_id]
			)

	for node_id in conversation.order:
		var node: DialogueGraph.DialogueNode = conversation.nodes[node_id]
		var node_label := "%s/%s" % [label, node_id]
		if not String(node.next_id).is_empty() and not conversation.nodes.has(node.next_id):
			errors.append("%s: next node '%s' does not exist." % [node_label, node.next_id])
		for choice: DialogueGraph.DialogueChoice in node.choices:
			if not conversation.nodes.has(choice.next_id):
				errors.append(
					"%s: choice '%s' points at missing node '%s'."
					% [node_label, choice.choice_id, choice.next_id]
				)
		if not node.choices.is_empty() and not String(node.next_id).is_empty():
			errors.append("%s: a node cannot have both choices and 'next'." % node_label)
		if not node.check.is_empty():
			if not node.choices.is_empty():
				errors.append("%s: a check node cannot also offer choices." % node_label)
			if not String(node.next_id).is_empty() or node.ends_here:
				errors.append(
					"%s: a check node continues to success/failure, so it cannot have 'next'."
					% node_label
				)
			for target: StringName in node.check_targets:
				if not conversation.nodes.has(target):
					errors.append(
						"%s: check continues to missing node '%s'." % [node_label, target]
					)
		if node.ends_here and not node.choices.is_empty():
			errors.append("%s: a node with choices must not also end the conversation." % node_label)
		if conversation.subjective:
			_validate_subjective_node(node, node_label, errors, factual_sources, imagination_abilities)

	_check_last_node_terminates(conversation, label, errors)
	_validate_no_linear_cycle(conversation, label, errors)
	_report_unreachable(conversation, label, errors)


static func _check_last_node_terminates(
	conversation: DialogueGraph.Conversation, label: String, errors: Array[String]
) -> void:
	var last_id: StringName = conversation.order[conversation.order.size() - 1]
	var last: DialogueGraph.DialogueNode = conversation.nodes[last_id]
	if last.choices.is_empty() and last.check.is_empty() and not last.ends_here \
			and String(last.next_id).is_empty():
		errors.append(
			"%s/%s: the last node of a file cannot fall through; add \"next\": null or choices."
			% [label, last_id]
		)


static func _validate_subjective_node(
	node: DialogueGraph.DialogueNode,
	node_label: String,
	errors: Array[String],
	factual_sources: Array[String],
	imagination_abilities: Array[StringName],
) -> void:
	for effect: Dictionary in node.effects:
		var type_name := String(effect.get("type", ""))
		if type_name == "set_flag":
			errors.append(
				"%s: subjective conversations cannot set flag '%s'."
				% [node_label, String(effect.get("flag", ""))]
			)
		elif type_name == "set_objective":
			errors.append("%s: subjective conversations cannot change the objective." % node_label)
		elif type_name == "record" and String(effect.get("source", "")) in factual_sources:
			errors.append(
				"%s: subjective conversations cannot record '%s' knowledge (entry '%s')."
				% [node_label, String(effect.get("source", "")), String(effect.get("entry_id", ""))]
			)
	if not node.check.is_empty() and not (StringName(String(node.check.get("ability", ""))) in imagination_abilities):
		errors.append(
			(
				"%s: subjective conversations cannot carry a check; its result would be written"
				+ " to story state. Only %s may be rolled inside an imagined scene."
			)
			% [node_label, str(imagination_abilities)]
		)
	for choice: DialogueGraph.DialogueChoice in node.choices:
		if choice.once:
			errors.append(
				"%s: choice '%s' is marked 'once' inside a subjective conversation; the 'once' bookkeeping is a story flag."
				% [node_label, choice.choice_id]
			)
		for effect: Dictionary in choice.effects:
			var type_name := String(effect.get("type", ""))
			if type_name == "set_flag" or type_name == "set_objective":
				errors.append(
					"%s: choice '%s' belongs to a subjective conversation and cannot change story state."
					% [node_label, choice.choice_id]
				)
			elif type_name == "record" and String(effect.get("source", "")) in factual_sources:
				errors.append(
					"%s: choice '%s' cannot record '%s' knowledge inside a subjective conversation."
					% [node_label, choice.choice_id, String(effect.get("source", ""))]
				)


static func _validate_no_linear_cycle(
	conversation: DialogueGraph.Conversation, label: String, errors: Array[String]
) -> void:
	for start_id: StringName in conversation.order:
		var seen: Dictionary = {}
		var current: StringName = start_id
		var steps := 0
		var limit := conversation.order.size() + 1
		while conversation.nodes.has(current) and steps <= limit:
			if seen.has(current):
				var message := "%s: 'next' chain loops through '%s'." % [label, current]
				if not errors.has(message):
					errors.append(message)
				break
			seen[current] = true
			var node: DialogueGraph.DialogueNode = conversation.nodes[current]
			if node.ends_here or not node.choices.is_empty() or not node.check.is_empty():
				break
			if not String(node.next_id).is_empty():
				current = node.next_id
			else:
				var order_index := conversation.order.find(current)
				if order_index < 0 or order_index + 1 >= conversation.order.size():
					break
				current = conversation.order[order_index + 1]
			steps += 1


static func reachable_nodes(conversation: DialogueGraph.Conversation, start: StringName) -> Dictionary:
	var reached: Dictionary = {}
	var queue: Array[StringName] = [start]
	while not queue.is_empty():
		var current: StringName = queue.pop_back()
		if reached.has(current) or not conversation.nodes.has(current):
			continue
		reached[current] = true
		var node: DialogueGraph.DialogueNode = conversation.nodes[current]
		for choice: DialogueGraph.DialogueChoice in node.choices:
			queue.append(choice.next_id)
		for target: StringName in node.check_targets:
			queue.append(target)
		if not node.choices.is_empty() or not node.check.is_empty():
			continue
		if node.ends_here:
			continue
		if not String(node.next_id).is_empty():
			queue.append(node.next_id)
		else:
			var order_index := conversation.order.find(current)
			if order_index >= 0 and order_index + 1 < conversation.order.size():
				queue.append(conversation.order[order_index + 1])
	return reached


static func _report_unreachable(
	conversation: DialogueGraph.Conversation, label: String, errors: Array[String]
) -> void:
	var reached := reachable_nodes(conversation, conversation.start_id)
	for node_id: StringName in conversation.order:
		if not reached.has(node_id):
			errors.append(
				"%s/%s: unreachable node (nothing leads here from start '%s')."
				% [label, node_id, conversation.start_id]
			)
