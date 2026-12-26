extends Node
## Session-wide narrative knowledge log.
##
## GameState owns small gameplay flags. This node owns what the protagonist
## knows and how they know it (observed / reported / recalled / imagined), so a
## character's claim or a private fantasy can never be stored as fact.
##
## Entries are append-only and de-duplicated by entry_id: re-reading the same
## prop does not create a second record and revisiting a scene stays consistent.
## `to_snapshot()`/`restore_snapshot()` are the data shape `SaveManager` writes and
## reads (ADR 0005); a restore validates every entry with the same rules `record()`
## uses, so a save is never a second, more permissive way in.
const StereotypeLedger = preload("res://scripts/narrative/stereotype_ledger.gd")

const OfflineDiagnostics := preload("res://scripts/autoload/diagnostics.gd")

signal entry_recorded(entry: NarrativeEntry)
signal entries_cleared
## Emitted after a restore, with how many entries the file produced. The restored
## entries are already in the log when this fires, so a listener can rebuild a view
## without diffing.
signal entries_restored(count: int)
signal stereotype_changed(npc_id: StringName, entry_id: StringName, state: String)

var _entries: Array[NarrativeEntry] = []
var _by_id: Dictionary = {}
var _stereotypes: Dictionary = {}
var _stereotype_ledger := StereotypeLedger.new()
var _stream := NarrativeStream.new()


func get_stream() -> NarrativeStream:
	return _stream


## Records an entry. Returns false when the id already exists or the data is
## invalid, so callers can react instead of assuming success.
func record(
	entry_id: StringName,
	source: int,
	speaker_id: StringName,
	text: String
) -> bool:
	var problem := validate(entry_id, source, text)
	if not problem.is_empty():
		OfflineDiagnostics.note("state.knowledge_write_refused")
		push_error("NarrativeState.record: %s." % problem)
		return false
	if _by_id.has(entry_id):
		return false

	var entry := NarrativeEntry.new(entry_id, source, speaker_id, text)
	_entries.append(entry)
	_by_id[entry_id] = entry
	entry_recorded.emit(entry)
	return true


func has_entry(entry_id: StringName) -> bool:
	return _by_id.has(entry_id)


func get_entry(entry_id: StringName) -> NarrativeEntry:
	return _by_id.get(entry_id, null)


func get_entries() -> Array[NarrativeEntry]:
	return _entries.duplicate()


func get_entries_for_source(source: int) -> Array[NarrativeEntry]:
	var result: Array[NarrativeEntry] = []
	for entry in _entries:
		if entry.source == source:
			result.append(entry)
	return result


func count_for_source(source: int) -> int:
	var total := 0
	for entry in _entries:
		if entry.source == source:
			total += 1
	return total


func to_snapshot() -> Dictionary:
	var serialized: Array = []
	for entry in _entries:
		serialized.append(entry.to_dict())
	var snap := {"entries": serialized}
	if not _stereotypes.is_empty():
		snap["stereotypes"] = get_stereotypes_snapshot()
	if not _stream.is_empty():
		snap["stream"] = _stream.to_snapshot()
	return snap


## The rules `record()` applies, as a sentence. Shared with the save reader so
## stored knowledge and live knowledge cannot drift apart.
func validate(entry_id: StringName, source: int, text: String) -> String:
	if String(entry_id).strip_edges().is_empty():
		return "an entry has no identifier"
	if text.strip_edges().is_empty():
		return "entry '%s' has no text" % entry_id
	if NarrativeEntry.source_to_id(source).is_empty():
		return "entry '%s' has unknown source %d" % [entry_id, source]
	return ""


## Replaces the log with the entries a snapshot describes.
##
## Structural problems (no `entries` array) are refused and change nothing. A single
## entry that cannot be trusted is *rejected on its own* - never downgraded to
## `observed` - reported in `rejected`, and the rest of the file still loads: one bad
## line in a save must not cost the player the run (ADR 0005 §5).
##
## Returns `{ok, restored, rejected}`.
func restore_snapshot(snapshot: Dictionary) -> Dictionary:
	var serialized: Variant = snapshot.get("entries", null)
	if serialized == null:
		serialized = []
	if not (serialized is Array):
		var detail := "'entries' is not an array"
		OfflineDiagnostics.note("state.restore_refused")
		push_error("NarrativeState.restore_snapshot: %s; the log is unchanged." % detail)
		return {"ok": false, "restored": 0, "rejected": [detail]}

	var incoming: Array[NarrativeEntry] = []
	var rejected: Array[String] = []
	var seen: Dictionary = {}
	for item: Variant in serialized:
		if not (item is Dictionary):
			rejected.append("an entry is not an object")
			continue
		var parsed := NarrativeEntry.parse_dict(item)
		if parsed["ok"] != true:
			rejected.append(String(parsed["detail"]))
			continue
		var entry: NarrativeEntry = parsed["entry"]
		if seen.has(entry.entry_id):
			rejected.append("entry '%s' appears twice" % entry.entry_id)
			continue
		seen[entry.entry_id] = true
		incoming.append(entry)

	_entries.clear()
	_by_id.clear()
	for entry in incoming:
		_entries.append(entry)
		_by_id[entry.entry_id] = entry
	if not rejected.is_empty():
		OfflineDiagnostics.note("state.knowledge_refused", {"count": rejected.size()})
	for problem in rejected:
		push_error("NarrativeState.restore_snapshot: rejected %s." % problem)
	_restore_stereotypes(snapshot.get("stereotypes", null), rejected)
	var stream_restore := _stream.restore_snapshot(snapshot.get("stream", null))
	if stream_restore.get("rejected", []) is Array:
		for problem: Variant in stream_restore["rejected"]:
			rejected.append(String(problem))
	entries_restored.emit(_entries.size())
	return {"ok": true, "restored": _entries.size(), "rejected": rejected}


func clear() -> void:
	_entries.clear()
	_by_id.clear()
	_stereotypes.clear()
	_stream.clear()
	entries_cleared.emit()


## Records a subjective impression for `npc_id` (#533). Idempotent by (npc_id, entry_id).
func add_stereotype(npc_id: StringName, entry_id: StringName, text_key: String = "") -> bool:
	var npc_key := String(npc_id).strip_edges()
	var id_key := String(entry_id).strip_edges()
	if npc_key.is_empty() or id_key.is_empty():
		return false
	var resolved_key := _stereotype_ledger.resolve_text_key(entry_id, text_key)
	var bucket: Array = _stereotypes.get(npc_key, [])
	for existing: Variant in bucket:
		if existing is Dictionary and String((existing as Dictionary).get("id", "")) == id_key:
			return false
	bucket.append({
		"id": id_key,
		"npc_id": npc_key,
		"text_key": resolved_key,
		"state": StereotypeLedger.STATE_ACTIVE,
		"replaced_by": "",
	})
	_stereotypes[npc_key] = bucket
	stereotype_changed.emit(npc_id, entry_id, StereotypeLedger.STATE_ACTIVE)
	return true


## Strikes an existing subjective impression (retained with strikethrough) and optionally
## appends a replacement impression under the same NPC (#533).
func strike_stereotype(
	npc_id: StringName,
	entry_id: StringName,
	replacement_id: StringName = &"",
	replacement_text_key: String = ""
) -> bool:
	var npc_key := String(npc_id).strip_edges()
	var id_key := String(entry_id).strip_edges()
	if not _stereotypes.has(npc_key):
		return false
	var bucket: Array = _stereotypes[npc_key]
	var updated := false
	for idx in bucket.size():
		var item := bucket[idx] as Dictionary
		if String(item.get("id", "")) == id_key:
			if String(item.get("state", "")) == StereotypeLedger.STATE_STRUCK:
				return false
			item["state"] = StereotypeLedger.STATE_STRUCK
			var rep_key := String(replacement_id).strip_edges()
			if not rep_key.is_empty():
				var rep_exists := false
				for other: Variant in bucket:
					if other is Dictionary and String((other as Dictionary).get("id", "")) == rep_key:
						rep_exists = true
						break
				if rep_exists:
					item["replaced_by"] = rep_key
			bucket[idx] = item
			updated = true
			break
	if not updated:
		return false
	_stereotypes[npc_key] = bucket
	stereotype_changed.emit(npc_id, entry_id, StereotypeLedger.STATE_STRUCK)
	if not String(replacement_id).is_empty():
		add_stereotype(npc_id, replacement_id, replacement_text_key)
	return true


func get_stereotypes(npc_id: StringName = &"") -> Array[Dictionary]:
	var result: Array[Dictionary] = []
	if not String(npc_id).is_empty():
		for item: Variant in _stereotypes.get(String(npc_id), []):
			if item is Dictionary:
				result.append((item as Dictionary).duplicate(true))
		return result
	for npc_key: Variant in _stereotypes.keys():
		for item: Variant in _stereotypes[npc_key]:
			if item is Dictionary:
				result.append((item as Dictionary).duplicate(true))
	return result


func get_stereotype_npc_ids() -> Array[StringName]:
	var ids: Array[StringName] = []
	for npc_key: Variant in _stereotypes.keys():
		ids.append(StringName(String(npc_key)))
	return ids


func get_stereotypes_snapshot() -> Dictionary:
	return _stereotypes.duplicate(true)


func _restore_stereotypes(raw: Variant, rejected: Array[String]) -> void:
	_stereotypes.clear()
	if raw == null:
		return
	if not (raw is Dictionary):
		rejected.append("'stereotypes' is not an object")
		return
	var raw_dict := raw as Dictionary
	for npc_key: Variant in raw_dict.keys():
		var list_raw: Variant = raw_dict[npc_key]
		if not (list_raw is Array):
			rejected.append("stereotypes for '%s' is not an array" % String(npc_key))
			continue
		var cleaned: Array = []
		var seen_ids: Dictionary = {}
		for item: Variant in list_raw:
			if not (item is Dictionary):
				rejected.append("a stereotype entry is not an object")
				continue
			var parsed := StereotypeLedger.normalize_entry(item as Dictionary)
			if parsed["ok"] != true:
				rejected.append(String(parsed["detail"]))
				continue
			var entry: Dictionary = parsed["entry"]
			if seen_ids.has(entry["id"]):
				continue
			seen_ids[entry["id"]] = true
			cleaned.append(entry)
		if not cleaned.is_empty():
			_stereotypes[String(npc_key)] = cleaned
