class_name NarrativeStream
extends RefCounted
## Unified chronological literary narrative stream.
##
## Every narrative utterance in the game — narration, NPC dialogue, protagonist
## inner monologue, consciousness/personality voices, environmental observations,
## system events, skill checks, check outcomes, and player choices — appends
## into this single append-only stream with a monotonic sequence number and
## stable content identity.
##
## Both the runtime right-side Narrative Panel and the in-engine Narrative Editor
## Preview read this exact data contract.

signal entry_appended(entry: Dictionary)
signal entry_updated(index: int, entry: Dictionary)
signal stream_cleared
signal stream_restored(count: int)

enum EntryType {
	NARRATION,
	DIALOGUE,
	INNER_MONOLOGUE,
	CONSCIOUSNESS_VOICE,
	OBSERVATION,
	SYSTEM_EVENT,
	SKILL_CHECK,
	SKILL_CHECK_RESULT,
	CHOICE_RECORD,
}

const MAX_PERSISTED_ENTRIES := 200

const _TYPE_TO_ID: Dictionary = {
	EntryType.NARRATION: "narration",
	EntryType.DIALOGUE: "dialogue",
	EntryType.INNER_MONOLOGUE: "inner_monologue",
	EntryType.CONSCIOUSNESS_VOICE: "consciousness_voice",
	EntryType.OBSERVATION: "observation",
	EntryType.SYSTEM_EVENT: "system_event",
	EntryType.SKILL_CHECK: "skill_check",
	EntryType.SKILL_CHECK_RESULT: "skill_check_result",
	EntryType.CHOICE_RECORD: "choice_record",
}

const _ID_TO_TYPE: Dictionary = {
	"narration": EntryType.NARRATION,
	"dialogue": EntryType.DIALOGUE,
	"inner_monologue": EntryType.INNER_MONOLOGUE,
	"consciousness_voice": EntryType.CONSCIOUSNESS_VOICE,
	"observation": EntryType.OBSERVATION,
	"system_event": EntryType.SYSTEM_EVENT,
	"skill_check": EntryType.SKILL_CHECK,
	"skill_check_result": EntryType.SKILL_CHECK_RESULT,
	"choice_record": EntryType.CHOICE_RECORD,
}

const _STYLE_BY_TYPE: Dictionary = {
	EntryType.NARRATION: "literary_narration",
	EntryType.DIALOGUE: "npc_dialogue",
	EntryType.INNER_MONOLOGUE: "inner_monologue",
	EntryType.CONSCIOUSNESS_VOICE: "consciousness_voice",
	EntryType.OBSERVATION: "observation",
	EntryType.SYSTEM_EVENT: "system_event",
	EntryType.SKILL_CHECK: "skill_check",
	EntryType.SKILL_CHECK_RESULT: "skill_check_result",
	EntryType.CHOICE_RECORD: "choice_record",
}

var _entries: Array[Dictionary] = []
var _next_seq: int = 0


static func type_to_id(entry_type: int) -> String:
	return String(_TYPE_TO_ID.get(entry_type, "narration"))


static func type_from_id(type_id: String) -> int:
	return int(_ID_TO_TYPE.get(type_id.strip_edges().to_lower(), EntryType.NARRATION))


static func default_style_for(entry_type: int) -> String:
	return String(_STYLE_BY_TYPE.get(entry_type, "literary_narration"))


## Classifies a composed dialogue/inspection line dictionary into a NarrativeStream.EntryType.
static func classify_line(line: Dictionary, abilities: InnerAbilities = null) -> int:
	if line.has("entry_type"):
		var raw_type: Variant = line["entry_type"]
		if raw_type is int and _TYPE_TO_ID.has(int(raw_type)):
			return int(raw_type)
		if raw_type is String and _ID_TO_TYPE.has(String(raw_type)):
			return int(_ID_TO_TYPE[String(raw_type)])

	var tags: PackedStringArray = line.get("tags", PackedStringArray())
	for tag in tags:
		var lower := tag.to_lower()
		if lower == "narration" or lower == "narrator":
			return EntryType.NARRATION
		if lower == "inner_monologue" or lower == "monologue":
			return EntryType.INNER_MONOLOGUE
		if lower == "observation" or lower == "inspection":
			return EntryType.OBSERVATION
		if lower == "system" or lower == "system_event":
			return EntryType.SYSTEM_EVENT
		if lower == "dialogue" or lower == "spoken":
			return EntryType.DIALOGUE

	var speaker_id := StringName(String(line.get("speaker_id", "")))
	if abilities != null and abilities.get_ability_for_speaker(speaker_id) != null:
		return EntryType.CONSCIOUSNESS_VOICE
	if String(speaker_id).begins_with("voice_"):
		return EntryType.CONSCIOUSNESS_VOICE
	if not String(line.get("inspection_id", "")).is_empty():
		return EntryType.OBSERVATION
	if speaker_id == &"" or speaker_id == &"narrator" or speaker_id == &"narration":
		return EntryType.NARRATION
	if bool(line.get("subjective", false)):
		return EntryType.INNER_MONOLOGUE
	if speaker_id == &"protagonist" or speaker_id == &"self":
		var trimmed := String(line.get("text", "")).strip_edges()
		if trimmed.length() >= 2 and (
			(trimmed.begins_with("（") and trimmed.ends_with("）"))
			or (trimmed.begins_with("(") and trimmed.ends_with(")"))
		):
			return EntryType.NARRATION
	return EntryType.DIALOGUE


func size() -> int:
	return _entries.size()


func is_empty() -> bool:
	return _entries.is_empty()


func get_entries() -> Array[Dictionary]:
	var copy: Array[Dictionary] = []
	for entry in _entries:
		copy.append(entry.duplicate(true))
	return copy


func get_entry(index: int) -> Dictionary:
	if index < 0 or index >= _entries.size():
		return {}
	return _entries[index].duplicate(true)


func get_last_entry() -> Dictionary:
	if _entries.is_empty():
		return {}
	return _entries[_entries.size() - 1].duplicate(true)


func get_entry_by_id(entry_id: String) -> Dictionary:
	for entry in _entries:
		if String(entry.get("entry_id", "")) == entry_id:
			return entry.duplicate(true)
	return {}


func clear() -> void:
	_entries.clear()
	_next_seq = 0
	stream_cleared.emit()


## Appends a pre-built structured entry and assigns its monotonic sequence & entry_id.
func append_entry(data: Dictionary) -> Dictionary:
	var entry_type := int(data.get("entry_type", EntryType.NARRATION))
	if not _TYPE_TO_ID.has(entry_type):
		entry_type = EntryType.NARRATION
	var seq := _next_seq
	_next_seq += 1
	var identity := String(data.get("identity", ""))
	var source_event_id := String(data.get("source_event_id", ""))
	if identity.is_empty():
		identity = source_event_id if not source_event_id.is_empty() else "stream:%d" % seq
	var entry_id := String(data.get("entry_id", ""))
	if entry_id.is_empty() or _has_entry_id(entry_id):
		entry_id = "ns_%04d_%s" % [seq, type_to_id(entry_type)]

	var entry: Dictionary = {
		"entry_id": entry_id,
		"identity": identity,
		"entry_type": entry_type,
		"entry_type_id": type_to_id(entry_type),
		"speaker_id": StringName(String(data.get("speaker_id", ""))),
		"speaker_display_name": String(data.get("speaker_display_name", "")),
		"speaker_role": String(data.get("speaker_role", "")),
		"accent_color": data.get("accent_color", Palette.ACCENT),
		"content_key": String(data.get("content_key", "")),
		"content": String(data.get("content", "")),
		"title": String(data.get("title", "")),
		"subjective": bool(data.get("subjective", false)),
		"narrative_sequence": seq,
		"presentation_style": String(data.get("presentation_style", default_style_for(entry_type))),
		"source_event_id": source_event_id,
		"related_check_id": String(data.get("related_check_id", "")),
		"metadata": (data.get("metadata", {}) as Dictionary).duplicate(true),
	}
	_entries.append(entry)
	entry_appended.emit(entry.duplicate(true))
	return entry.duplicate(true)


## Normalizes a composed runtime/inspection line into a NarrativeStream entry payload.
static func build_entry_from_line(
	line: Dictionary,
	descriptor: Dictionary = {},
	abilities: InnerAbilities = null
) -> Dictionary:
	var entry_type := classify_line(line, abilities)
	var conv_id := String(line.get("conversation_id", ""))
	var node_id := String(line.get("node_id", ""))
	var insp_id := String(line.get("inspection_id", ""))
	var variant := String(line.get("variant", ""))
	var source_event := ""
	if not conv_id.is_empty() and not node_id.is_empty():
		source_event = "%s/%s" % [conv_id, node_id]
	elif not insp_id.is_empty():
		source_event = "inspection:%s/%s" % [insp_id, variant if not variant.is_empty() else "first"]

	var identity := String(descriptor.get("identity", ""))
	if identity.is_empty() and not source_event.is_empty():
		identity = ("conv:%s" % source_event) if not conv_id.is_empty() else source_event

	var metadata: Dictionary = {
		"conversation_id": conv_id,
		"node_id": node_id,
		"inspection_id": insp_id,
		"variant": variant,
		"tags": Array(line.get("tags", PackedStringArray())),
	}
	if not descriptor.is_empty():
		metadata["descriptor"] = descriptor.duplicate(true)

	var speaker_display := String(line.get("speaker_name", ""))
	var speaker_id := StringName(String(line.get("speaker_id", "")))
	var speaker_role := String(line.get("speaker_role", ""))
	if not String(speaker_id).is_empty() and L10n.has_key("name.%s" % String(speaker_id)):
		speaker_display = L10n.t("name.%s" % String(speaker_id))
	if not String(speaker_id).is_empty() and L10n.has_key("role.%s" % String(speaker_id)):
		speaker_role = L10n.t("role.%s" % String(speaker_id))
	if abilities != null:
		var voice_name := abilities.get_name_for_speaker(speaker_id)
		if not voice_name.is_empty():
			speaker_display = voice_name

	return {
		"identity": identity,
		"entry_type": entry_type,
		"speaker_id": speaker_id,
		"speaker_display_name": speaker_display,
		"speaker_role": speaker_role,
		"accent_color": line.get("accent_color", Palette.ACCENT),
		"content_key": source_event,
		"content": String(line.get("text", "")),
		"title": String(line.get("title", "")),
		"subjective": bool(line.get("subjective", false)),
		"source_event_id": source_event,
		"metadata": metadata,
	}


## Appends a composed runtime/inspection line into the stream.
func append_from_line(
	line: Dictionary,
	descriptor: Dictionary = {},
	abilities: InnerAbilities = null
) -> Dictionary:
	return append_entry(build_entry_from_line(line, descriptor, abilities))


## Appends a skill check resolution card (dice, ability, difficulty, modifiers, verdict).
func append_skill_check(
	ability_id: StringName,
	ability_name: String,
	result: Dictionary,
	check_meta: Dictionary = {}
) -> Dictionary:
	var check_key := String(result.get("key", ""))
	var check_type := String(result.get("check_type", check_meta.get("check_type", "red")))
	var success := bool(result.get("success", false))
	var summary := CheckResolver.describe(result)
	var meta := check_meta.duplicate(true)
	meta["result"] = result.duplicate(true)
	meta["check_type"] = check_type
	meta["success"] = success
	meta["reused"] = bool(result.get("reused", false))
	return append_entry({
		"identity": "check:%s:%d" % [check_key, _next_seq],
		"entry_type": EntryType.SKILL_CHECK_RESULT,
		"speaker_id": StringName("voice_%s" % String(ability_id)),
		"speaker_display_name": ability_name if not ability_name.is_empty() else String(ability_id),
		"content_key": check_key,
		"content": summary,
		"source_event_id": check_key,
		"related_check_id": check_key,
		"metadata": meta,
	})


## Appends the player's chosen dialogue option into the chronological stream.
func append_choice_record(
	choice_text: String,
	choice_id: StringName,
	source_event_id: String = "",
	metadata: Dictionary = {}
) -> Dictionary:
	var meta := metadata.duplicate(true)
	meta["choice_id"] = String(choice_id)
	return append_entry({
		"identity": "choice:%s:%s:%d" % [source_event_id, String(choice_id), _next_seq],
		"entry_type": EntryType.CHOICE_RECORD,
		"speaker_id": &"protagonist",
		"speaker_display_name": L10n.t("name.protagonist") if L10n.has_key("name.protagonist") else "",
		"content_key": "%s#%s" % [source_event_id, String(choice_id)],
		"content": choice_text,
		"source_event_id": source_event_id,
		"metadata": meta,
	})


## Appends a lightweight system / world feedback entry into the stream.
func append_system_event(
	text: String,
	content_key: String = "",
	source_event_id: String = "",
	metadata: Dictionary = {}
) -> Dictionary:
	return append_entry({
		"identity": "sys:%s:%d" % [content_key if not content_key.is_empty() else "event", _next_seq],
		"entry_type": EntryType.SYSTEM_EVENT,
		"speaker_id": &"system",
		"speaker_display_name": "",
		"content_key": content_key,
		"content": text,
		"source_event_id": source_event_id,
		"metadata": metadata,
	})


## Updates the tail entry if its content identity matches (used on locale switches).
func update_last_by_identity(identity: String, updates: Dictionary) -> bool:
	if _entries.is_empty() or identity.is_empty():
		return false
	var idx := _entries.size() - 1
	if String(_entries[idx].get("identity", "")) != identity:
		return false
	for key: Variant in updates.keys():
		_entries[idx][key] = updates[key]
	entry_updated.emit(idx, _entries[idx].duplicate(true))
	return true


## Updates the stored content of an entry by `entry_id` (used by live author editing).
func update_entry_content(entry_id: String, text: String) -> bool:
	if entry_id.is_empty():
		return false
	for idx in range(_entries.size() - 1, -1, -1):
		if String(_entries[idx].get("entry_id", "")) == entry_id:
			_entries[idx]["content"] = text
			entry_updated.emit(idx, _entries[idx].duplicate(true))
			return true
	return false


## Re-renders every stream entry whose descriptor can be resolved in the active locale.
func re_render_all(resolver: Callable, abilities: InnerAbilities = null) -> void:
	if not resolver.is_valid():
		return
	for idx in _entries.size():
		var entry: Dictionary = _entries[idx]
		var meta: Dictionary = entry.get("metadata", {})
		var descriptor: Variant = meta.get("descriptor", null)
		if descriptor is Dictionary and not (descriptor as Dictionary).is_empty():
			var rendered: Variant = resolver.call(descriptor)
			if rendered is Dictionary and not (rendered as Dictionary).is_empty():
				var line: Dictionary = rendered
				entry["content"] = String(line.get("text", entry["content"]))
				entry["title"] = String(line.get("title", entry.get("title", "")))
				var speaker_id := StringName(String(line.get("speaker_id", entry.get("speaker_id", ""))))
				var speaker_display := String(line.get("speaker_name", entry.get("speaker_display_name", "")))
				var speaker_role := String(line.get("speaker_role", entry.get("speaker_role", "")))
				if not String(speaker_id).is_empty() and L10n.has_key("name.%s" % String(speaker_id)):
					speaker_display = L10n.t("name.%s" % String(speaker_id))
				if not String(speaker_id).is_empty() and L10n.has_key("role.%s" % String(speaker_id)):
					speaker_role = L10n.t("role.%s" % String(speaker_id))
				if abilities != null:
					var voice_name := abilities.get_name_for_speaker(speaker_id)
					if not voice_name.is_empty():
						speaker_display = voice_name
				entry["speaker_display_name"] = speaker_display
				entry["speaker_role"] = speaker_role
				_entries[idx] = entry
				entry_updated.emit(idx, entry.duplicate(true))
		elif int(entry.get("entry_type", -1)) == EntryType.SKILL_CHECK_RESULT and abilities != null:
			var res: Dictionary = meta.get("result", {})
			var ability_id := StringName(String(res.get("ability", "")))
			if abilities.has_ability(ability_id):
				entry["speaker_display_name"] = abilities.get_ability(ability_id).display_name
				_entries[idx] = entry
				entry_updated.emit(idx, entry.duplicate(true))


## Serializes up to MAX_PERSISTED_ENTRIES most recent entries for SaveManager.
func to_snapshot() -> Array:
	var start := maxi(0, _entries.size() - MAX_PERSISTED_ENTRIES)
	var out: Array = []
	for idx in range(start, _entries.size()):
		var e: Dictionary = _entries[idx]
		var color: Color = e.get("accent_color", Palette.ACCENT)
		out.append({
			"entry_id": String(e.get("entry_id", "")),
			"identity": String(e.get("identity", "")),
			"entry_type": String(e.get("entry_type_id", "narration")),
			"speaker_id": String(e.get("speaker_id", "")),
			"speaker_display_name": String(e.get("speaker_display_name", "")),
			"speaker_role": String(e.get("speaker_role", "")),
			"accent_hex": color.to_html(true),
			"content_key": String(e.get("content_key", "")),
			"content": String(e.get("content", "")),
			"title": String(e.get("title", "")),
			"subjective": bool(e.get("subjective", false)),
			"narrative_sequence": int(e.get("narrative_sequence", idx)),
			"presentation_style": String(e.get("presentation_style", "literary_narration")),
			"source_event_id": String(e.get("source_event_id", "")),
			"related_check_id": String(e.get("related_check_id", "")),
			"metadata": (e.get("metadata", {}) as Dictionary).duplicate(true),
		})
	return out


## Restores stream entries from a saved snapshot array. Malformed items are skipped cleanly.
## Legacy `"source"`/`"badge"` fields from older saves are silently ignored.
func restore_snapshot(raw: Variant) -> Dictionary:
	if raw == null:
		clear()
		stream_restored.emit(0)
		return {"ok": true, "restored": 0, "rejected": []}
	if not (raw is Array):
		clear()
		stream_restored.emit(0)
		return {"ok": false, "restored": 0, "rejected": ["'stream' is not an array"]}
	var incoming: Array[Dictionary] = []
	var rejected: Array[String] = []
	var seen_ids: Dictionary = {}
	var max_seq := -1
	for item: Variant in raw:
		if not (item is Dictionary):
			rejected.append("stream entry is not an object")
			continue
		var d: Dictionary = item
		var entry_type := type_from_id(String(d.get("entry_type", "narration")))
		var raw_seq := int(d.get("narrative_sequence", max_seq + 1))
		var seq := maxi(raw_seq, max_seq + 1)
		max_seq = seq
		var entry_id := String(d.get("entry_id", "")).strip_edges()
		if entry_id.is_empty():
			entry_id = "ns_%04d_%s" % [seq, type_to_id(entry_type)]
		if seen_ids.has(entry_id):
			rejected.append("stream entry_id '%s' appears twice" % entry_id)
			continue
		seen_ids[entry_id] = true
		var accent := Palette.ACCENT
		var hex := String(d.get("accent_hex", ""))
		if not hex.is_empty() and Color.html_is_valid(hex):
			accent = Color.html(hex)
		incoming.append({
			"entry_id": entry_id,
			"identity": String(d.get("identity", "stream:%d" % seq)),
			"entry_type": entry_type,
			"entry_type_id": type_to_id(entry_type),
			"speaker_id": StringName(String(d.get("speaker_id", ""))),
			"speaker_display_name": String(d.get("speaker_display_name", "")),
			"speaker_role": String(d.get("speaker_role", "")),
			"accent_color": accent,
			"content_key": String(d.get("content_key", "")),
			"content": String(d.get("content", "")),
			"title": String(d.get("title", "")),
			"subjective": bool(d.get("subjective", false)),
			"narrative_sequence": seq,
			"presentation_style": String(d.get("presentation_style", default_style_for(entry_type))),
			"source_event_id": String(d.get("source_event_id", "")),
			"related_check_id": String(d.get("related_check_id", "")),
			"metadata": (d.get("metadata", {}) as Dictionary).duplicate(true) if d.get("metadata") is Dictionary else {},
		})
	_entries = incoming
	_next_seq = max_seq + 1
	stream_restored.emit(_entries.size())
	return {"ok": true, "restored": _entries.size(), "rejected": rejected}


func _has_entry_id(entry_id: String) -> bool:
	for entry in _entries:
		if String(entry.get("entry_id", "")) == entry_id:
			return true
	return false
