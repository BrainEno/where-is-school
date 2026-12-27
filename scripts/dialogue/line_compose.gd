extends RefCounted
## Builds the presentation dictionary for one node of one conversation.
##
## Static and free of runtime state on purpose: the backlog rebuilds past lines from
## their content ids after a language switch, and it has to produce exactly what the
## live runtime produced, including the translated speaker name and the inner-voice
## override. Two implementations would drift apart at the first content edit.
##
## `DialogueRuntime.compose_line()` forwards here, so every existing caller keeps
## one implementation to call.


static func line(
	conversation: DialogueGraph.Conversation,
	node: DialogueGraph.DialogueNode,
	characters: CharacterDirectory,
	abilities: InnerAbilities
) -> Dictionary:
	var speaker_id := node.speaker_id
	var speaker_name := String(speaker_id)
	var speaker_role := ""
	var accent_color := Color.WHITE
	if characters != null:
		speaker_name = characters.get_localized_name(speaker_id)
		speaker_role = characters.get_short_role(speaker_id)
		accent_color = characters.get_accent_color(speaker_id)
	elif L10n.has_key("name.%s" % String(speaker_id)):
		speaker_name = L10n.t("name.%s" % String(speaker_id))
	if not String(speaker_id).is_empty() and L10n.has_key("role.%s" % String(speaker_id)):
		speaker_role = L10n.t("role.%s" % String(speaker_id))
	# Inner voices are not people: their name is the translated ability name, not
	# a fixed string in a character resource.
	if abilities != null:
		var voice_name := abilities.get_name_for_speaker(speaker_id)
		if not voice_name.is_empty():
			speaker_name = voice_name
	var composed := {
		"conversation_id": conversation.conversation_id,
		"node_id": node.node_id,
		"speaker_id": speaker_id,
		"speaker_name": speaker_name,
		"speaker_role": speaker_role,
		"accent_color": accent_color,
		"title": "",
		"text": node.text,
		"subjective": conversation.subjective,
		"tags": node.tags,
	}
	if not node.entry_type.is_empty():
		composed["entry_type"] = node.entry_type
	elif (speaker_id == &"protagonist" or speaker_id == &"self") and not _has_entry_type_tag(node.tags):
		if conversation.subjective:
			composed["entry_type"] = "inner_monologue"
		elif _is_solo_narration_conversation(conversation, abilities) or _is_stage_direction(node.text):
			composed["entry_type"] = "narration"
		else:
			composed["entry_type"] = "dialogue"
	return composed


static func _has_entry_type_tag(tags: PackedStringArray) -> bool:
	for tag in tags:
		var lower := tag.to_lower()
		if lower in [
			"narration", "narrator", "inner_monologue", "monologue",
			"observation", "inspection", "system", "system_event",
			"dialogue", "spoken",
		]:
			return true
	return false


static func _is_solo_narration_conversation(
	conversation: DialogueGraph.Conversation,
	abilities: InnerAbilities
) -> bool:
	for node_variant: Variant in conversation.nodes.values():
		var conv_node := node_variant as DialogueGraph.DialogueNode
		if conv_node == null:
			continue
		var sid := conv_node.speaker_id
		if sid in [&"", &"narrator", &"narration", &"protagonist", &"self"]:
			continue
		if abilities != null and abilities.get_ability_for_speaker(sid) != null:
			continue
		if String(sid).begins_with("voice_"):
			continue
		return false
	return true


static func _is_stage_direction(text: String) -> bool:
	var trimmed := text.strip_edges()
	if trimmed.length() < 2:
		return false
	return (trimmed.begins_with("（") and trimmed.ends_with("）")) \
		or (trimmed.begins_with("(") and trimmed.ends_with(")"))
