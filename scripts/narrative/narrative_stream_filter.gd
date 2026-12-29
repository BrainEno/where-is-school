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


static func _bar_t(key: String, fallback: String) -> String:
	return L10n.t(key) if L10n.has_key(key) else fallback


## Builds the hidden-by-default StreamFilterBar UI attached to `owner` and returns control refs.
static func build_filter_bar(
	owner: Control, on_control_changed: Callable, on_search_changed: Callable, on_clear: Callable
) -> Dictionary:
	var bar := HBoxContainer.new()
	bar.name = "StreamFilterBar"
	bar.visible = false
	bar.anchor_left = 0.0
	bar.anchor_right = 1.0
	bar.anchor_top = 0.0
	bar.anchor_bottom = 0.0
	bar.offset_top = 0.0
	bar.offset_bottom = 30.0
	bar.add_theme_constant_override(&"separation", 6)

	var category := OptionButton.new()
	category.name = "FilterCategory"
	category.focus_mode = Control.FOCUS_NONE
	category.add_theme_font_size_override(&"font_size", 13)
	category.item_selected.connect(on_control_changed)
	bar.add_child(category)

	var speaker := OptionButton.new()
	speaker.name = "FilterSpeaker"
	speaker.focus_mode = Control.FOCUS_NONE
	speaker.add_theme_font_size_override(&"font_size", 13)
	speaker.item_selected.connect(on_control_changed)
	bar.add_child(speaker)

	var search := LineEdit.new()
	search.name = "FilterSearch"
	search.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	search.add_theme_font_size_override(&"font_size", 13)
	search.text_changed.connect(on_search_changed)
	bar.add_child(search)

	var clear_btn := Button.new()
	clear_btn.name = "FilterClear"
	clear_btn.focus_mode = Control.FOCUS_NONE
	clear_btn.add_theme_font_size_override(&"font_size", 13)
	clear_btn.pressed.connect(on_clear)
	bar.add_child(clear_btn)

	owner.add_child(bar)
	var refs := {
		"bar": bar,
		"category": category,
		"speaker": speaker,
		"search": search,
		"clear": clear_btn,
		"speaker_ids": [&""],
	}
	refresh_bar_labels(refs)
	return refs


static func refresh_bar_labels(refs: Dictionary) -> void:
	var category := refs.get("category") as OptionButton
	if category != null:
		var prev_sel := maxi(category.selected, 0)
		category.clear()
		for cat: int in [
			Category.ALL,
			Category.DIALOGUE,
			Category.NARRATION,
			Category.VOICES,
			Category.CHECKS,
			Category.CHOICES,
			Category.SYSTEM,
		]:
			category.add_item(category_label(cat as Category), cat)
		category.select(clampi(prev_sel, 0, category.item_count - 1))
	var speaker := refs.get("speaker") as OptionButton
	if speaker != null and speaker.item_count > 0:
		speaker.set_item_text(0, _bar_t("ui.narrative_filter_speaker_all", "All speakers"))
	var search := refs.get("search") as LineEdit
	if search != null:
		search.placeholder_text = _bar_t("ui.narrative_filter_search", "Search log...")
	var clear_btn := refs.get("clear") as Button
	if clear_btn != null:
		clear_btn.text = _bar_t("ui.narrative_filter_clear", "Clear")


static func refresh_bar_speakers(refs: Dictionary, entries: Array[Dictionary]) -> void:
	var speaker := refs.get("speaker") as OptionButton
	if speaker == null:
		return
	var speaker_ids: Array = refs.get("speaker_ids", [&""])
	var selected_id := &""
	if speaker.selected > 0 and speaker.selected < speaker_ids.size():
		selected_id = StringName(speaker_ids[speaker.selected])
	speaker.clear()
	speaker_ids = [&""]
	speaker.add_item(_bar_t("ui.narrative_filter_speaker_all", "All speakers"), 0)
	var restore_idx := 0
	for entry: Dictionary in list_speakers(entries):
		var sid := StringName(String(entry.get("speaker_id", "")))
		var label := String(entry.get("display_name", String(sid)))
		var idx := speaker_ids.size()
		speaker_ids.append(sid)
		speaker.add_item(label, idx)
		if sid == selected_id:
			restore_idx = idx
	refs["speaker_ids"] = speaker_ids
	speaker.select(restore_idx)


static func query_from_bar(refs: Dictionary) -> FilterQuery:
	var query := FilterQuery.new()
	var category := refs.get("category") as OptionButton
	if category != null and category.selected >= 0:
		query.category = category.get_item_id(category.selected) as Category
	var speaker := refs.get("speaker") as OptionButton
	var speaker_ids: Array = refs.get("speaker_ids", [])
	if speaker != null and speaker.selected > 0 and speaker.selected < speaker_ids.size():
		query.speaker_id = StringName(speaker_ids[speaker.selected])
	var search := refs.get("search") as LineEdit
	if search != null:
		query.search_text = search.text
	return query


static func reset_bar_controls(refs: Dictionary) -> void:
	var category := refs.get("category") as OptionButton
	if category != null and category.item_count > 0:
		category.select(0)
	var speaker := refs.get("speaker") as OptionButton
	if speaker != null and speaker.item_count > 0:
		speaker.select(0)
	var search := refs.get("search") as LineEdit
	if search != null and not search.text.is_empty():
		search.text = ""


static func set_bar_visible(
	refs: Dictionary, scroll: ScrollContainer, entries: Array[Dictionary], shown: bool
) -> void:
	var bar := refs.get("bar") as HBoxContainer
	if bar == null:
		return
	bar.visible = shown
	if scroll != null:
		scroll.offset_top = 34.0 if shown else 0.0
	if shown:
		refresh_bar_speakers(refs, entries)
		refresh_bar_labels(refs)


static func build_new_pill(owner: Control, on_jump_bottom: Callable) -> Button:
	var pill := Button.new()
	pill.name = "NewEntriesPill"
	pill.text = _bar_t("ui.narrative_new_entries", "↓ New entries")
	pill.focus_mode = Control.FOCUS_NONE
	pill.visible = false
	pill.anchor_left = 1.0
	pill.anchor_right = 1.0
	pill.anchor_top = 1.0
	pill.anchor_bottom = 1.0
	pill.offset_left = -140.0
	pill.offset_right = -16.0
	pill.offset_top = -34.0
	pill.offset_bottom = -6.0
	pill.add_theme_font_size_override(&"font_size", 13)
	pill.add_theme_color_override(&"font_color", Palette.PAPER)
	pill.add_theme_color_override(&"font_hover_color", Palette.PAGE_LIT)
	var pill_style := StyleBoxFlat.new()
	pill_style.bg_color = Palette.STREAM_NEW_PILL_BG
	pill_style.set_corner_radius_all(12)
	pill_style.set_content_margin_all(4.0)
	pill_style.content_margin_left = 12.0
	pill_style.content_margin_right = 12.0
	for state_name: StringName in [&"normal", &"hover", &"pressed"]:
		pill.add_theme_stylebox_override(state_name, pill_style)
	pill.pressed.connect(on_jump_bottom)
	owner.add_child(pill)
	return pill


