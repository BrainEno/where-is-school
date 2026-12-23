class_name DialogueInspectionHelper
extends RefCounted
## Stateless inspection-line composition, prompt resolution, and effect application
## helpers for DialogueController.


static func first_read_changes_state(inspection: InspectionLibrary.InspectionData) -> bool:
	for entry: Variant in inspection.effects:
		var effect := entry as Dictionary
		if effect != null and String(effect.get("type", "")) == "set_flag":
			return true
	return false


static func observation_text(
	inspection: InspectionLibrary.InspectionData,
	already_seen: bool
) -> String:
	if already_seen and not inspection.repeat_text.is_empty():
		return inspection.repeat_text
	return inspection.text


static func role_text(speaker_id: StringName, characters: CharacterDirectory) -> String:
	if String(speaker_id).is_empty():
		return ""
	var key := "role.%s" % String(speaker_id)
	if L10n.has_key(key):
		return L10n.t(key)
	if characters != null:
		return characters.get_short_role(speaker_id)
	return ""


static func build_inspection_line(
	inspection: InspectionLibrary.InspectionData,
	text: String,
	characters: CharacterDirectory
) -> Dictionary:
	var speaker_name := "You"
	var accent := Palette.ACCENT
	if characters != null:
		speaker_name = characters.get_display_name(inspection.speaker_id)
		accent = characters.get_accent_color(inspection.speaker_id)
	return {
		"conversation_id": &"",
		"node_id": &"",
		"speaker_id": inspection.speaker_id,
		"speaker_name": speaker_name,
		"speaker_role": role_text(inspection.speaker_id, characters),
		"accent_color": accent,
		"title": inspection.title,
		"text": text,
		"source": inspection.source,
		"badge": NarrativeEntry.badge_key_for(inspection.source),
		"subjective": false,
		"tags": PackedStringArray(),
		"inspection_id": inspection.inspection_id,
	}


static func compose_inspection(
	inspection: InspectionLibrary.InspectionData,
	variant: String,
	characters: CharacterDirectory
) -> Dictionary:
	var chosen := variant if not variant.is_empty() else "first"
	var text := inspection.text
	var badge_source := inspection.source
	if chosen == "repeat":
		text = observation_text(inspection, true)
	elif chosen == "recall":
		text = inspection.recall_text
		badge_source = NarrativeEntry.Source.RECALLED
	var line := build_inspection_line(inspection, text, characters)
	line["variant"] = chosen
	line["source"] = int(badge_source)
	line["badge"] = NarrativeEntry.badge_key_for(badge_source)
	if chosen == "recall":
		line["title"] = String(inspection.title)
	return line


static func build_inspection_queue(
	inspection: InspectionLibrary.InspectionData,
	inspection_id: StringName,
	already_seen: bool,
	characters: CharacterDirectory
) -> Array[Dictionary]:
	var queue: Array[Dictionary] = []
	var observation := build_inspection_line(
		inspection, observation_text(inspection, already_seen), characters
	)
	if not already_seen:
		observation["effects"] = inspection.effects
		observation["set_flag"] = StoryFlags.inspection_seen_flag(inspection_id)
		if not String(inspection.record_entry_id).is_empty():
			observation["record"] = {
				"entry_id": inspection.record_entry_id,
				"source": inspection.record_source,
				"speaker": inspection.speaker_id,
				"text": inspection.record_text,
			}
		if not inspection.recall_text.is_empty():
			var recall := build_inspection_line(inspection, inspection.recall_text, characters)
			recall["source"] = int(NarrativeEntry.Source.RECALLED)
			recall["badge"] = NarrativeEntry.badge_key_for(NarrativeEntry.Source.RECALLED)
			recall["title"] = String(inspection.title)
			recall["variant"] = "recall"
			recall["record"] = {
				"entry_id": inspection.recall_entry_id,
				"source": int(NarrativeEntry.Source.RECALLED),
				"speaker": inspection.speaker_id,
				"text": inspection.recall_text,
			}
			queue.append(recall)
	observation["variant"] = "repeat" if already_seen else "first"
	queue.push_front(observation)
	return queue


static func descriptor(line: Dictionary) -> Dictionary:
	var entry := line.duplicate(true)
	entry["identity"] = DialogueHistory.identify(line)
	for key in ["effects", "record", "set_flag"]:
		entry.erase(key)
	return entry


static func apply_inspection_effect(game_state: Node, effect: Dictionary) -> void:
	match String(effect.get("type", "")):
		"set_flag":
			game_state.set_flag(
				StringName(String(effect.get("flag", ""))), effect.get("value", true)
			)
		"set_objective":
			game_state.set_flag(StoryFlags.OBJECTIVE_KEY, String(effect.get("key", "")))
		_:
			push_error(
				"DialogueController: unsupported inspection effect '%s'." % effect.get("type", "")
			)


static func get_interact_prompt(
	interactable: Interactable,
	inspections: InspectionLibrary,
	characters: CharacterDirectory
) -> String:
	if interactable == null:
		return ""
	var override_key := interactable.get_prompt_override()
	if not override_key.is_empty():
		var resolved := resolve_prompt_key(override_key, interactable, characters)
		if not resolved.is_empty():
			return resolved
	if not String(interactable.inspection_id).is_empty() and inspections != null:
		var inspection := inspections.get_inspection(interactable.inspection_id)
		if inspection != null and not inspection.prompt.is_empty():
			return inspection.prompt
	if not interactable.prompt_key.is_empty():
		var resolved := resolve_prompt_key(interactable.prompt_key, interactable, characters)
		if not resolved.is_empty():
			return resolved
	return interactable.get_prompt()


static func resolve_prompt_key(
	key: String,
	interactable: Interactable,
	characters: CharacterDirectory
) -> String:
	if not L10n.has_key(key):
		return ""
	var args := {}
	if not String(interactable.speaker_id).is_empty():
		args["name"] = characters.get_display_name(interactable.speaker_id) \
			if characters != null else String(interactable.speaker_id)
	return L10n.t(key, args)
