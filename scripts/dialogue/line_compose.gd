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
	var source_value: int = conversation.default_source
	if node.source >= 0:
		source_value = node.source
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
		"source": source_value,
		"badge": NarrativeEntry.badge_key_for(source_value),
		"subjective": conversation.subjective,
		"tags": node.tags,
	}
	if not node.entry_type.is_empty():
		composed["entry_type"] = node.entry_type
	return composed
