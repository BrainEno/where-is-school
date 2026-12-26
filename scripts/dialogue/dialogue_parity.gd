class_name DialogueParity
extends RefCounted
## Compares the same chapter in two languages.
##
## Translation must never change the shape of a conversation: same conversations,
## same node ids in the same order (order matters, because a node without `next`
## falls through to the next one in the file), same choices, same jump targets,
## same effects. Only human-readable text may differ. Every difference is
## reported with the file, conversation and node id.

## Fields that are prose and must differ per language.
const TEXTUAL_NODE_FIELDS: Array[String] = ["text"]
const TEXTUAL_CHOICE_FIELDS: Array[String] = ["text"]


static func compare(reference: DialogueGraph, other: DialogueGraph) -> Array[String]:
	var problems: Array[String] = []
	if reference == null or other == null:
		problems.append("DialogueParity: a missing graph cannot be compared.")
		return problems
	var other_label := "%s (%s)" % [other.source_path, other.locale]

	if reference.chapter != other.chapter:
		problems.append(
			"%s: chapter '%s' does not match '%s' in %s."
			% [other_label, other.chapter, reference.chapter, reference.source_path]
		)

	for conversation_id: StringName in reference.get_conversation_ids():
		if not other.has_conversation(conversation_id):
			problems.append(
				"%s: conversation '%s' is missing (present in %s)."
				% [other_label, conversation_id, reference.source_path]
			)
	for conversation_id: StringName in other.get_conversation_ids():
		if not reference.has_conversation(conversation_id):
			problems.append(
				"%s: conversation '%s' does not exist in the other language."
				% [other_label, conversation_id]
			)

	for conversation_id: StringName in reference.get_conversation_ids():
		if not other.has_conversation(conversation_id):
			continue
		_compare_conversation(
			reference.get_conversation(conversation_id),
			other.get_conversation(conversation_id),
			other_label,
			problems
		)
	return problems


static func _compare_conversation(
	reference: DialogueGraph.Conversation,
	other: DialogueGraph.Conversation,
	other_label: String,
	problems: Array[String]
) -> void:
	var label := "%s: conversation '%s'" % [other_label, reference.conversation_id]
	if String(reference.start_id) != String(other.start_id):
		problems.append(
			"%s: start node is '%s' but should be '%s'." % [label, other.start_id, reference.start_id]
		)
	if reference.subjective != other.subjective:
		problems.append("%s: 'subjective' differs between languages." % label)
	if reference.default_source != other.default_source:
		problems.append("%s: default_source differs between languages." % label)

	if reference.order.size() != other.order.size():
		problems.append(
			"%s: has %d node(s) but the other language has %d."
			% [label, other.order.size(), reference.order.size()]
		)
	for index in min(reference.order.size(), other.order.size()):
		if reference.order[index] != other.order[index]:
			problems.append(
				"%s: node #%d is '%s' but the other language has '%s' (order matters: "
				% [label, index, other.order[index], reference.order[index]]
				+ "nodes without 'next' fall through in file order)."
			)

	for node_id: StringName in reference.order:
		var reference_node: DialogueGraph.DialogueNode = reference.nodes[node_id]
		var other_node: DialogueGraph.DialogueNode = other.nodes.get(node_id, null)
		var node_label := "%s/%s" % [label, node_id]
		if other_node == null:
			problems.append("%s: node is missing in the other language." % node_label)
			continue
		_compare_node(reference_node, other_node, node_label, problems)


static func _compare_node(
	reference: DialogueGraph.DialogueNode,
	other: DialogueGraph.DialogueNode,
	node_label: String,
	problems: Array[String]
) -> void:
	if other.text.strip_edges().is_empty():
		problems.append("%s: missing translation (empty text)." % node_label)
	elif String(reference.text).strip_edges().is_empty() and not other.text.is_empty():
		problems.append("%s: has text that the reference language does not have." % node_label)
	if String(reference.speaker_id) != String(other.speaker_id):
		problems.append(
			"%s: speaker is '%s' but should be '%s'." % [node_label, other.speaker_id, reference.speaker_id]
		)
	if reference.source != other.source:
		problems.append("%s: narrative source tag differs between languages." % node_label)
	if String(reference.next_id) != String(other.next_id) or reference.ends_here != other.ends_here:
		problems.append("%s: jump target differs between languages." % node_label)
	if reference.entry_type != other.entry_type:
		problems.append("%s: entry_type differs between languages." % node_label)
	if reference.tags != other.tags:
		problems.append("%s: tags differ between languages." % node_label)
	_compare_check(reference.check, other.check, node_label, problems)

	_compare_effects(reference.effects, other.effects, node_label, problems)
	_compare_conditions(
		reference.requires,
		reference.all_flags,
		reference.not_flags,
		other.requires,
		other.all_flags,
		other.not_flags,
		node_label,
		problems
	)

	if reference.choices.size() != other.choices.size():
		problems.append(
			"%s: has %d choice(s) but should have %d."
			% [node_label, other.choices.size(), reference.choices.size()]
		)
	for index in min(reference.choices.size(), other.choices.size()):
		var reference_choice: DialogueGraph.DialogueChoice = reference.choices[index]
		var other_choice: DialogueGraph.DialogueChoice = other.choices[index]
		var choice_label := "%s choice '%s'" % [node_label, reference_choice.choice_id]
		if reference_choice.choice_id != other_choice.choice_id:
			problems.append(
				"%s: choice #%d has id '%s' but should be '%s'."
				% [node_label, index, other_choice.choice_id, reference_choice.choice_id]
			)
		if other_choice.text.strip_edges().is_empty():
			problems.append("%s: missing translation (empty choice text)." % choice_label)
		if String(reference_choice.next_id) != String(other_choice.next_id):
			problems.append("%s: jump target differs between languages." % choice_label)
		if reference_choice.once != other_choice.once:
			problems.append("%s: 'once' differs between languages." % choice_label)
		if reference_choice.show_when_locked != other_choice.show_when_locked:
			problems.append("%s: 'show_when_locked' differs between languages." % choice_label)
		_compare_effects(reference_choice.effects, other_choice.effects, choice_label, problems)
		# A choice that is gated in one language and open in the other lets the
		# player reach a branch the translation cannot show. Compare the gate
		# itself, not only the number of choices.
		_compare_conditions(
			reference_choice.requires,
			reference_choice.all_flags,
			reference_choice.not_flags,
			other_choice.requires,
			other_choice.all_flags,
			other_choice.not_flags,
			choice_label,
			problems
		)


## A check is behaviour: which voice, how hard, and what happens either way. Only
## the prose around it may be translated.
static func _compare_check(
	reference: Dictionary, other: Dictionary, node_label: String, problems: Array[String]
) -> void:
	if reference.is_empty() != other.is_empty():
		problems.append("%s: one language has a check here and the other does not." % node_label)
		return
	if reference.is_empty():
		return
	for field: String in [
		"ability", "difficulty", "kind", "success", "failure", "repeatable",
		"check_type", "retry_policy", "retry_flag"
	]:
		if str(reference.get(field, "<none>")) != str(other.get(field, "<none>")):
			problems.append(
				"%s: check field '%s' is '%s' but should be '%s'."
				% [
					node_label,
					field,
					str(other.get(field, "<none>")),
					str(reference.get(field, "<none>")),
				]
			)
	var reference_modifiers: Array = reference.get("modifiers", [])
	var other_modifiers: Array = other.get("modifiers", [])
	if _describe_modifiers(reference_modifiers) != _describe_modifiers(other_modifiers):
		problems.append(
			"%s: check modifiers differ between languages (%s vs %s)."
			% [
				node_label,
				_describe_modifiers(other_modifiers),
				_describe_modifiers(reference_modifiers),
			]
		)


static func _describe_modifiers(modifiers: Array) -> String:
	if modifiers.is_empty():
		return "none"
	var parts := PackedStringArray()
	for entry: Variant in modifiers:
		if entry is Dictionary:
			var data: Dictionary = entry
			parts.append("%s=%d" % [String(data.get("flag", "")), int(data.get("value", 0))])
	return ", ".join(parts)


## The same condition block is used by nodes and by choices, so it is compared in
## one place: a translator may change wording, never which gate the player has to
## pass to see a line or take an option.
static func _compare_conditions(
	reference_requires: Dictionary,
	reference_all: Array[StringName],
	reference_not: Array[StringName],
	other_requires: Dictionary,
	other_all: Array[StringName],
	other_not: Array[StringName],
	label: String,
	problems: Array[String]
) -> void:
	if reference_requires != other_requires:
		problems.append(
			"%s: conditions.requires differ between languages (%s vs %s)."
			% [label, _describe_requires(other_requires), _describe_requires(reference_requires)]
		)
	# Flag order carries no meaning, so compare the sets: a translator who reorders
	# a list must not be accused of changing the gate.
	if _sorted_flags(reference_all) != _sorted_flags(other_all):
		problems.append(
			"%s: conditions.all_flags differ between languages (%s vs %s)."
			% [label, _describe_flags(other_all), _describe_flags(reference_all)]
		)
	if _sorted_flags(reference_not) != _sorted_flags(other_not):
		problems.append(
			"%s: conditions.not_flags differ between languages (%s vs %s)."
			% [label, _describe_flags(other_not), _describe_flags(reference_not)]
		)


static func _sorted_flags(flags: Array[StringName]) -> PackedStringArray:
	var names := PackedStringArray()
	for flag: StringName in flags:
		names.append(String(flag))
	names.sort()
	return names


static func _describe_requires(requires: Dictionary) -> String:
	if requires.is_empty():
		return "none"
	var parts := PackedStringArray()
	for flag: Variant in requires.keys():
		parts.append("%s=%s" % [String(flag), str(requires[flag])])
	return ", ".join(parts)


static func _describe_flags(flags: Array[StringName]) -> String:
	if flags.is_empty():
		return "none"
	var parts := PackedStringArray()
	for flag: StringName in flags:
		parts.append(String(flag))
	return ", ".join(parts)


## Effects are behaviour, not prose: flag names, objective keys and entry ids
## must be identical in both languages.
static func _compare_effects(
	reference: Array, other: Array, label: String, problems: Array[String]
) -> void:
	if reference.size() != other.size():
		problems.append(
			"%s: has %d effect(s) but should have %d." % [label, other.size(), reference.size()]
		)
	for index in min(reference.size(), other.size()):
		var reference_effect: Dictionary = reference[index]
		var other_effect: Dictionary = other[index]
		for field: String in ["type", "flag", "value", "key", "entry_id", "source", "speaker"]:
			if not reference_effect.has(field) and not other_effect.has(field):
				continue
			if str(reference_effect.get(field, "<none>")) != str(other_effect.get(field, "<none>")):
				problems.append(
					"%s: effect #%d field '%s' is '%s' but should be '%s'."
					% [
						label,
						index,
						field,
						str(other_effect.get(field, "<none>")),
						str(reference_effect.get(field, "<none>")),
					]
				)


## Inspection content parity: same ids, same structure and effects, different prose.
static func compare_inspections(
	reference: InspectionLibrary,
	other: InspectionLibrary,
	reference_locale: String,
	other_locale: String
) -> Array[String]:
	var problems: Array[String] = []
	for inspection_id: StringName in reference.get_ids():
		var reference_data: InspectionLibrary.InspectionData = reference.get_inspection(inspection_id)
		var other_data: InspectionLibrary.InspectionData = other.get_inspection(inspection_id)
		var label := "inspection '%s' (%s)" % [inspection_id, other_locale]
		if other_data == null:
			problems.append("%s: missing in %s." % [label, reference_locale])
			continue
		if other_data.text.strip_edges().is_empty():
			problems.append("%s: missing translation (empty observation text)." % label)
		if not reference_data.repeat_text.is_empty() and other_data.repeat_text.strip_edges().is_empty():
			problems.append("%s: missing translation (empty repeat text)." % label)
		if reference_data.source != other_data.source:
			problems.append("%s: narrative source tag differs between languages." % label)
		if String(reference_data.speaker_id) != String(other_data.speaker_id):
			problems.append("%s: speaker differs between languages." % label)
		if String(reference_data.record_entry_id) != String(other_data.record_entry_id):
			problems.append("%s: record entry id differs between languages." % label)
		if reference_data.record_source != other_data.record_source:
			problems.append("%s: record source differs between languages." % label)
		if String(reference_data.recall_entry_id) != String(other_data.recall_entry_id):
			problems.append("%s: recall entry id differs between languages." % label)
		if reference_data.recall_text.is_empty() != other_data.recall_text.is_empty():
			problems.append("%s: one language has a recollection line and the other does not." % label)
		if reference_data.effects.size() != other_data.effects.size():
			problems.append("%s: effect count differs between languages." % label)
		else:
			_compare_effects(reference_data.effects, other_data.effects, label, problems)
	for inspection_id: StringName in other.get_ids():
		if not reference.has_inspection(inspection_id):
			problems.append(
				"inspection '%s' (%s): does not exist in %s."
				% [inspection_id, other_locale, reference_locale]
			)
	return problems
