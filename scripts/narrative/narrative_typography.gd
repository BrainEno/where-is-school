class_name NarrativeTypography
extends RefCounted
## Editorial typography, pacing, recency dimming, and structural rhythm helpers
## for the Disco-style vertical narrative reading stream.
##
## Design invariant:
## Never mutates or wraps `EntryBody.text` with BBCode, preserving exact string
## equality with authored prose (required by `DialoguePanelInput.show_line`
## stream reuse and live author text editing). All styling is expressed through
## layout margins, alpha/ink modulation, reading-time cadence, and read-only
## span inspection.

enum SpanKind {
	PLAIN,
	QUOTED_SPEECH,
	STAGE_DIRECTION,
	EMPHASIS_DASH,
}

const MIN_HISTORY_ALPHA := 0.54
const MAX_HISTORY_ALPHA := 0.88
const RECENCY_FALLOFF_ENTRIES := 8

## Average reading speeds used for auto-pace / rhythm estimation.
const CJK_CHARS_PER_SECOND := 7.5
const LATIN_WORDS_PER_SECOND := 3.8
const MIN_READ_SECONDS := 1.1
const MAX_READ_SECONDS := 18.0


## Computes a smooth Disco-style recency alpha curve based on distance from the
## active tail entry (`distance_from_tail == 0` is the live entry -> 1.0).
static func recency_alpha(distance_from_tail: int) -> float:
	if distance_from_tail <= 0:
		return 1.0
	var t := clampf(
		float(distance_from_tail - 1) / float(maxi(RECENCY_FALLOFF_ENTRIES - 1, 1)),
		0.0,
		1.0
	)
	var eased := t * t * (3.0 - 2.0 * t)
	return lerpf(MAX_HISTORY_ALPHA, MIN_HISTORY_ALPHA, eased)


## Computes the ink color for prose or narration at a given distance from the
## stream tail, blending between live ink and archival history ink.
static func recency_ink(entry_type: int, distance_from_tail: int) -> Color:
	var is_narration := entry_type in [
		NarrativeStream.EntryType.NARRATION,
		NarrativeStream.EntryType.OBSERVATION,
	]
	var live_col := Palette.STREAM_NARRATION_INK if is_narration else Palette.STREAM_BODY_INK
	if distance_from_tail <= 0:
		return live_col
	var hist_col := (
		Palette.STREAM_NARRATION_HISTORY_INK if is_narration else Palette.STREAM_HISTORY_INK
	)
	var t := clampf(float(distance_from_tail) / float(RECENCY_FALLOFF_ENTRIES), 0.0, 1.0)
	return live_col.lerp(hist_col, clampf(0.45 + t * 0.55, 0.0, 1.0))


## Computes vertical spacing before an entry based on the transition from the
## preceding entry (speaker turn change, check card, narration block, or same turn).
static func top_spacing_for(prev_entry: Dictionary, curr_entry: Dictionary) -> float:
	if prev_entry.is_empty():
		return 4.0
	var prev_type := int(prev_entry.get("entry_type", NarrativeStream.EntryType.NARRATION))
	var curr_type := int(curr_entry.get("entry_type", NarrativeStream.EntryType.NARRATION))

	if needs_scene_divider(prev_entry, curr_entry):
		return 20.0
	if curr_type in [
		NarrativeStream.EntryType.SKILL_CHECK,
		NarrativeStream.EntryType.SKILL_CHECK_RESULT,
	]:
		return 14.0
	if prev_type in [
		NarrativeStream.EntryType.SKILL_CHECK,
		NarrativeStream.EntryType.SKILL_CHECK_RESULT,
	]:
		return 12.0
	if curr_type == NarrativeStream.EntryType.CHOICE_RECORD:
		return 10.0
	if NarrativeEntryRenderer.continues_speaker(prev_entry, curr_entry):
		return 2.0
	if prev_type == curr_type and curr_type in [
		NarrativeStream.EntryType.NARRATION,
		NarrativeStream.EntryType.OBSERVATION,
	]:
		return 5.0
	if curr_type == NarrativeStream.EntryType.CONSCIOUSNESS_VOICE:
		return 10.0
	return 12.0


## True when two consecutive stream entries belong to different conversations or
## inspection contexts and warrant a subtle editorial scene break.
static func needs_scene_divider(prev_entry: Dictionary, curr_entry: Dictionary) -> bool:
	if prev_entry.is_empty() or curr_entry.is_empty():
		return false
	var prev_ctx := scene_context_key(prev_entry)
	var curr_ctx := scene_context_key(curr_entry)
	if prev_ctx.is_empty() or curr_ctx.is_empty():
		return false
	return prev_ctx != curr_ctx


## Extracts a stable conversation/inspection grouping key for an entry.
static func scene_context_key(entry: Dictionary) -> String:
	var meta_raw: Variant = entry.get("metadata", {})
	if meta_raw is Dictionary:
		var meta: Dictionary = meta_raw
		var conv := String(meta.get("conversation_id", "")).strip_edges()
		if not conv.is_empty():
			return "conv:%s" % conv
		var insp := String(meta.get("inspection_id", "")).strip_edges()
		if not insp.is_empty():
			return "insp:%s" % insp
	var src := String(entry.get("source_event_id", "")).strip_edges()
	if src.is_empty():
		return ""
	var slash := src.find("/")
	if slash > 0:
		return src.substr(0, slash)
	return src


## Estimates comfortable human reading time in seconds for mixed CJK + Latin text.
static func estimate_reading_seconds(text: String) -> float:
	var clean := text.strip_edges()
	if clean.is_empty():
		return MIN_READ_SECONDS
	var cjk_count := 0
	var latin_chars := 0
	var punctuation_pauses := 0.0
	for i in clean.length():
		var code := clean.unicode_at(i)
		if _is_cjk_codepoint(code):
			cjk_count += 1
		elif _is_latin_alnum(code):
			latin_chars += 1
		elif _is_sentence_pause(code):
			punctuation_pauses += 0.22
		elif _is_clause_pause(code):
			punctuation_pauses += 0.10
	var latin_words := float(latin_chars) / 5.0
	var raw_seconds := (
		float(cjk_count) / CJK_CHARS_PER_SECOND
		+ latin_words / LATIN_WORDS_PER_SECOND
		+ punctuation_pauses
	)
	return clampf(raw_seconds, MIN_READ_SECONDS, MAX_READ_SECONDS)


## Computes per-character typewriter reveal delay multiplier for expressive pacing
## (short breath after commas, longer beat after sentence-ending punctuation).
static func cadence_multiplier_for_char(text: String, char_index: int) -> float:
	if char_index < 0 or char_index >= text.length():
		return 1.0
	var code := text.unicode_at(char_index)
	if _is_sentence_pause(code):
		return 4.2
	if _is_clause_pause(code):
		return 2.1
	if code == 10: # newline
		return 3.5
	return 1.0


## Returns the typewriter pause duration in seconds after a single punctuation
## character, shared by `DialoguePanelInput.tick_reveal` so reveal pacing and
## typography stay on one punctuation table.
static func punctuation_pause_seconds(ch: String) -> float:
	if ch.is_empty():
		return 0.0
	var code := ch.unicode_at(0)
	if code == 0x2026 or code == 0x2014: # ellipsis / em-dash
		return 0.055
	if _is_sentence_pause(code):
		return 0.075
	if _is_clause_pause(code):
		return 0.030
	return 0.0


## Read-only structural span analyzer: identifies quoted speech and parenthetical
## stage directions without modifying the input text.
static func analyze_spans(text: String) -> Array[Dictionary]:
	var spans: Array[Dictionary] = []
	if text.is_empty():
		return spans
	var n := text.length()
	var idx := 0
	var plain_start := 0

	while idx < n:
		var code := text.unicode_at(idx)
		var close_code := _matching_delimiter(code)
		if close_code > 0:
			var end_idx := _find_closing(text, idx + 1, close_code)
			if end_idx > idx:
				if idx > plain_start:
					spans.append(_make_span(SpanKind.PLAIN, text, plain_start, idx))
				var kind := (
					SpanKind.STAGE_DIRECTION
					if code == 40 or code == 0xFF08
					else SpanKind.QUOTED_SPEECH
				)
				spans.append(_make_span(kind, text, idx, end_idx + 1))
				idx = end_idx + 1
				plain_start = idx
				continue
		idx += 1

	if plain_start < n:
		spans.append(_make_span(SpanKind.PLAIN, text, plain_start, n))
	return spans


## Returns true if the entire line is wrapped in a single stage-direction parenthetical.
static func is_pure_stage_direction(text: String) -> bool:
	var trimmed := text.strip_edges()
	if trimmed.length() < 2:
		return false
	var first := trimmed.unicode_at(0)
	var last := trimmed.unicode_at(trimmed.length() - 1)
	return (first == 40 and last == 41) or (first == 0xFF08 and last == 0xFF09)


## Returns a compact typography layout profile for a given viewport width and scale.
static func layout_metrics(viewport_width: float, text_scale: float = 1.0) -> Dictionary:
	var clamped_scale := clampf(text_scale, 0.85, 1.45)
	var narrow := viewport_width < 960.0
	var body_size := roundi((20.0 if narrow else 23.0) * clamped_scale)
	var speaker_size := roundi((15.0 if narrow else 17.0) * clamped_scale)
	var meta_size := roundi((12.0 if narrow else 13.0) * clamped_scale)
	var line_sep := roundi((5.0 if narrow else 6.0) * clamped_scale)
	return {
		"body_size": body_size,
		"speaker_size": speaker_size,
		"meta_size": meta_size,
		"line_separation": line_sep,
		"narrow": narrow,
	}


static func _make_span(kind: SpanKind, text: String, start_i: int, end_i: int) -> Dictionary:
	return {
		"kind": kind,
		"start": start_i,
		"end": end_i,
		"text": text.substr(start_i, end_i - start_i),
	}


static func _matching_delimiter(code: int) -> int:
	match code:
		34: # '"'
			return 34
		40: # '('
			return 41
		0x201C: # left double quotation mark
			return 0x201D
		0x300C: # CJK corner bracket open
			return 0x300D
		0xFF08: # fullwidth left parenthesis
			return 0xFF09
		_:
			return -1


static func _find_closing(text: String, from_idx: int, close_code: int) -> int:
	for i in range(from_idx, text.length()):
		if text.unicode_at(i) == close_code:
			return i
	return -1


static func _is_cjk_codepoint(code: int) -> bool:
	return (
		(code >= 0x4E00 and code <= 0x9FFF)
		or (code >= 0x3400 and code <= 0x4DBF)
		or (code >= 0x3040 and code <= 0x30FF)
	)


static func _is_latin_alnum(code: int) -> bool:
	return (
		(code >= 48 and code <= 57)
		or (code >= 65 and code <= 90)
		or (code >= 97 and code <= 122)
	)


static func _is_sentence_pause(code: int) -> bool:
	return code in [46, 33, 63, 0x3002, 0xFF01, 0xFF1F, 0x2026]


static func _is_clause_pause(code: int) -> bool:
	return code in [44, 59, 58, 0xFF0C, 0x3001, 0xFF1B, 0xFF1A]
