class_name NarrativeEntry
extends RefCounted
## One append-only narrative note recorded in the player's notebook.
##
## Story flags record gameplay bookkeeping; entries record notes the player has
## encountered. Each entry is keyed by a stable `entry_id`, optional `speaker_id`
## for attribution, and plain `text`.

var entry_id: StringName = &""
var speaker_id: StringName = &""
var text: String = ""


func _init(
	p_entry_id: StringName = &"",
	p_speaker_id: StringName = &"",
	p_text: String = ""
) -> void:
	entry_id = p_entry_id
	speaker_id = p_speaker_id
	text = p_text


func to_dict() -> Dictionary:
	return {
		"entry_id": String(entry_id),
		"speaker_id": String(speaker_id),
		"text": text,
	}


## The rules `NarrativeState.record()` applies to live data, applied to stored data.
## Returns `""` when the entry can be trusted, or a sentence naming what is wrong.
static func validate_dict(data: Dictionary) -> String:
	var id_text := String(data.get("entry_id", ""))
	if id_text.strip_edges().is_empty():
		return "an entry has no identifier"
	var body_text := String(data.get("text", ""))
	if body_text.strip_edges().is_empty():
		return "entry '%s' has no text" % id_text
	return ""


## Parses a stored entry. Returns `{ok, entry, detail}`; `entry` is null when the
## data cannot be trusted. Legacy `"source"` fields from older saves are silently ignored.
static func parse_dict(data: Dictionary) -> Dictionary:
	var problem := validate_dict(data)
	if not problem.is_empty():
		return {"ok": false, "entry": null, "detail": problem}
	return {
		"ok": true,
		"entry": NarrativeEntry.new(
			StringName(data.get("entry_id", "")),
			StringName(data.get("speaker_id", "")),
			String(data.get("text", ""))
		),
		"detail": "",
	}
