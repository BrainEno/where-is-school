class_name NarrativeStreamFilter
extends RefCounted
## Filtering, search, scene bucketing, and session telemetry over NarrativeStream.
##
## Powers Disco-style transcript inspection: players and QA tools can filter the
## chronicle by category (Dialogue, Narration, Voices, Skill Checks, Choices,
## System), narrow to a specific speaker, search case-insensitively with
## surrounding context excerpts, and inspect conversation/scene chapters.

enum Category {
	ALL,
	DIALOGUE,
	NARRATION,
	VOICES,
	CHECKS,
	CHOICES,
	SYSTEM,
}

const CATEGORY_LABELS: Dictionary = {
	Category.ALL: "All",
	Category.DIALOGUE: "Dialogue",
	Category.NARRATION: "Narration",
	Category.VOICES: "Voices",
	Category.CHECKS: "Checks",
	Category.CHOICES: "Choices",
	Category.SYSTEM: "System",
}

const DEFAULT_EXCERPT_RADIUS := 36


class FilterQuery extends RefCounted:
	var category: Category = Category.ALL
	var speaker_id: StringName = &""
	var search_text: String = ""
	var subjective_only: bool = false
	var scene_key: String = ""
	var max_results: int = 0

	func is_default() -> bool:
		return (
			category == Category.ALL
			and String(speaker_id).is_empty()
			and search_text.strip_edges().is_empty()
			and not subjective_only
			and scene_key.strip_edges().is_empty()
			and max_results <= 0
		)


const CATEGORY_L10N_KEYS: Dictionary = {
	Category.ALL: "ui.narrative_filter_all",
	Category.DIALOGUE: "ui.narrative_filter_dialogue",
	Category.NARRATION: "ui.narrative_filter_narration",
	Category.VOICES: "ui.narrative_filter_voices",
	Category.CHECKS: "ui.narrative_filter_checks",
	Category.CHOICES: "ui.narrative_filter_choices",
	Category.SYSTEM: "ui.narrative_filter_system",
}

static func category_label(category: Category) -> String:
	var key := String(CATEGORY_L10N_KEYS.get(category, "ui.narrative_filter_all"))
	if L10n.has_key(key):
		return L10n.t(key)
	return String(CATEGORY_LABELS.get(category, "All"))


## Maps a NarrativeStream.EntryType integer into its high-level filter Category.
static func category_for_entry_type(entry_type: int) -> Category:
	match entry_type:
		NarrativeStream.EntryType.DIALOGUE:
			return Category.DIALOGUE
		NarrativeStream.EntryType.NARRATION, NarrativeStream.EntryType.OBSERVATION:
			return Category.NARRATION
		NarrativeStream.EntryType.CONSCIOUSNESS_VOICE, NarrativeStream.EntryType.INNER_MONOLOGUE:
			return Category.VOICES
		NarrativeStream.EntryType.SKILL_CHECK, NarrativeStream.EntryType.SKILL_CHECK_RESULT:
			return Category.CHECKS
		NarrativeStream.EntryType.CHOICE_RECORD:
			return Category.CHOICES
		NarrativeStream.EntryType.SYSTEM_EVENT:
			return Category.SYSTEM
		_:
			return Category.NARRATION


## Returns true if a single NarrativeStream entry matches `query`.
static func matches_entry(entry: Dictionary, query: FilterQuery) -> bool:
	if query == null or query.is_default():
		return true
	if query.category != Category.ALL:
		var etype := int(entry.get("entry_type", NarrativeStream.EntryType.NARRATION))
		if category_for_entry_type(etype) != query.category:
			return false
	if not String(query.speaker_id).is_empty():
		var sid := StringName(String(entry.get("speaker_id", "")))
		if sid != query.speaker_id:
			return false
	if query.subjective_only and not bool(entry.get("subjective", false)):
		return false
	var clean_scene := query.scene_key.strip_edges()
	if not clean_scene.is_empty():
		if NarrativeTypography.scene_context_key(entry) != clean_scene:
			return false
	var needle := query.search_text.strip_edges().to_lower()
	if not needle.is_empty():
		if not _entry_contains_text(entry, needle):
			return false
	return true


## Filters an array of stream entries according to `query`, preserving chronological order.
static func filter_entries(entries: Array[Dictionary], query: FilterQuery) -> Array[Dictionary]:
	var result: Array[Dictionary] = []
	for entry: Dictionary in entries:
		if matches_entry(entry, query):
			result.append(entry)
			if query != null and query.max_results > 0 and result.size() >= query.max_results:
				break
	return result


## Convenience wrapper operating directly on a NarrativeStream instance.
static func query_stream(stream: NarrativeStream, query: FilterQuery) -> Array[Dictionary]:
	if stream == null:
		return []
	return filter_entries(stream.get_entries(), query)


## Case-insensitive substring search returning structured hit records with
## index, entry_id, speaker, match offset, and a trimmed context excerpt.
static func search_with_excerpts(
	entries: Array[Dictionary],
	search_text: String,
	excerpt_radius: int = DEFAULT_EXCERPT_RADIUS
) -> Array[Dictionary]:
	var hits: Array[Dictionary] = []
	var needle := search_text.strip_edges().to_lower()
	if needle.is_empty():
		return hits
	var radius := maxi(excerpt_radius, 8)
	for idx in entries.size():
		var entry: Dictionary = entries[idx]
		var content := String(entry.get("content", ""))
		var pos := content.to_lower().find(needle)
		var field := "content"
		var haystack := content
		if pos < 0:
			var speaker := String(entry.get("speaker_display_name", ""))
			pos = speaker.to_lower().find(needle)
			if pos >= 0:
				field = "speaker"
				haystack = speaker
		if pos < 0:
			var title := String(entry.get("title", ""))
			pos = title.to_lower().find(needle)
			if pos >= 0:
				field = "title"
				haystack = title
		if pos < 0:
			continue
		hits.append({
			"index": idx,
			"entry_id": String(entry.get("entry_id", "")),
			"speaker_display_name": String(entry.get("speaker_display_name", "")),
			"field": field,
			"match_start": pos,
			"match_length": needle.length(),
			"excerpt": _build_excerpt(haystack, pos, needle.length(), radius),
			"scene_key": NarrativeTypography.scene_context_key(entry),
		})
	return hits


## Groups chronological entries into contiguous scene buckets (one bucket per
## conversation or inspection segment).
static func bucket_by_scene(entries: Array[Dictionary]) -> Array[Dictionary]:
	var buckets: Array[Dictionary] = []
	var current_key := ""
	var current_bucket: Dictionary = {}
	for entry: Dictionary in entries:
		var key := NarrativeTypography.scene_context_key(entry)
		if key.is_empty():
			key = "general"
		if current_bucket.is_empty() or key != current_key:
			if not current_bucket.is_empty():
				buckets.append(current_bucket)
			current_key = key
			current_bucket = {
				"scene_key": key,
				"start_sequence": int(entry.get("narrative_sequence", 0)),
				"end_sequence": int(entry.get("narrative_sequence", 0)),
				"entries": [entry],
			}
		else:
			var bucket_entries: Array = current_bucket["entries"]
			bucket_entries.append(entry)
			current_bucket["end_sequence"] = int(entry.get("narrative_sequence", 0))
	if not current_bucket.is_empty():
		buckets.append(current_bucket)
	return buckets


## Returns sorted unique speakers appearing in `entries` with line counts.
static func list_speakers(entries: Array[Dictionary]) -> Array[Dictionary]:
	var counts: Dictionary = {}
	var names: Dictionary = {}
	for entry: Dictionary in entries:
		var sid := String(entry.get("speaker_id", "")).strip_edges()
		if sid.is_empty():
			continue
		counts[sid] = int(counts.get(sid, 0)) + 1
		if not names.has(sid):
			var disp := String(entry.get("speaker_display_name", "")).strip_edges()
			names[sid] = disp if not disp.is_empty() else sid
	var out: Array[Dictionary] = []
	var keys: Array = counts.keys()
	keys.sort()
	for sid_var: Variant in keys:
		var sid := String(sid_var)
		out.append({
			"speaker_id": StringName(sid),
			"display_name": String(names.get(sid, sid)),
			"count": int(counts[sid]),
		})
	return out


## Computes session narrative telemetry (counts by category, check pass rate,
## estimated total reading time, distinct scenes, and voice interjections).
static func summarize_telemetry(entries: Array[Dictionary]) -> Dictionary:
	var by_category: Dictionary = {
		"dialogue": 0,
		"narration": 0,
		"voices": 0,
		"checks": 0,
		"choices": 0,
		"system": 0,
	}
	var checks_total := 0
	var checks_passed := 0
	var total_read_seconds := 0.0
	var scenes: Dictionary = {}

	for entry: Dictionary in entries:
		var etype := int(entry.get("entry_type", NarrativeStream.EntryType.NARRATION))
		var cat := category_for_entry_type(etype)
		match cat:
			Category.DIALOGUE:
				by_category["dialogue"] = int(by_category["dialogue"]) + 1
			Category.NARRATION:
				by_category["narration"] = int(by_category["narration"]) + 1
			Category.VOICES:
				by_category["voices"] = int(by_category["voices"]) + 1
			Category.CHECKS:
				by_category["checks"] = int(by_category["checks"]) + 1
				checks_total += 1
				var meta: Dictionary = entry.get("metadata", {})
				if bool(meta.get("success", false)):
					checks_passed += 1
			Category.CHOICES:
				by_category["choices"] = int(by_category["choices"]) + 1
			Category.SYSTEM:
				by_category["system"] = int(by_category["system"]) + 1

		total_read_seconds += NarrativeTypography.estimate_reading_seconds(
			String(entry.get("content", ""))
		)
		var skey := NarrativeTypography.scene_context_key(entry)
		if not skey.is_empty():
			scenes[skey] = true

	var pass_rate := (
		roundi(float(checks_passed) * 100.0 / float(checks_total))
		if checks_total > 0
		else 0
	)
	return {
		"total_entries": entries.size(),
		"by_category": by_category,
		"checks_total": checks_total,
		"checks_passed": checks_passed,
		"check_pass_rate": pass_rate,
		"distinct_scenes": scenes.size(),
		"estimated_read_seconds": snappedf(total_read_seconds, 0.1),
	}


## Applies a FilterQuery in place to parallel rendered Control nodes and returns the visible count.
static func apply_filter_to_nodes(
	nodes: Array[Control],
	entries: Array[Dictionary],
	query: FilterQuery,
	hide_all: bool = false
) -> int:
	var visible_count := 0
	for i in nodes.size():
		var node := nodes[i]
		if not is_instance_valid(node):
			continue
		var matched := (
			not hide_all
			and i < entries.size()
			and matches_entry(entries[i], query)
		)
		node.visible = matched
		if matched:
			visible_count += 1
	return visible_count


## Applies Disco recency alpha dimming across rendered stream nodes relative to `active_idx`.
static func apply_recency_to_nodes(nodes: Array[Control], active_idx: int) -> void:
	var count := nodes.size()
	if count <= 1:
		return
	var anchor := active_idx if active_idx >= 0 else count - 1
	for i in count:
		var node := nodes[i]
		if is_instance_valid(node):
			node.modulate.a = NarrativeTypography.recency_alpha(maxi(0, anchor - i))


static func _entry_contains_text(entry: Dictionary, needle_lower: String) -> bool:
	if String(entry.get("content", "")).to_lower().contains(needle_lower):
		return true
	if String(entry.get("speaker_display_name", "")).to_lower().contains(needle_lower):
		return true
	if String(entry.get("title", "")).to_lower().contains(needle_lower):
		return true
	return false


static func _build_excerpt(text: String, pos: int, match_len: int, radius: int) -> String:
	var start_i := maxi(0, pos - radius)
	var end_i := mini(text.length(), pos + match_len + radius)
	var slice := text.substr(start_i, end_i - start_i).strip_edges()
	var prefix := "..." if start_i > 0 else ""
	var suffix := "..." if end_i < text.length() else ""
	return "%s%s%s" % [prefix, slice, suffix]
