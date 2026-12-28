class_name NarrativeEntryRenderer
extends RefCounted
## Unified literary entry renderer shared by BOTH the runtime right-side Narrative Panel
## and the in-engine Narrative Editor Preview.
##
## Renders each NarrativeStream entry with distinct typographic hierarchy and marginalia
## on warm notebook paper (no chat bubbles, no glossy RPG boxes). All colors come from
## `Palette` to maintain single-source visual consistency.

const SERIF_FONT: FontFile = preload("res://assets/fonts/NotoSerifSC-Regular.otf")


## True when `curr` continues the same speaker turn immediately after `prev`,
## regardless of metadata `title`, so consecutive lines share one speaker heading.
static func continues_speaker(prev: Dictionary, curr: Dictionary) -> bool:
	if prev.is_empty() or curr.is_empty():
		return false
	var prev_type := int(prev.get("entry_type", -1))
	var curr_type := int(curr.get("entry_type", -1))
	if prev_type != curr_type:
		return false
	if not (curr_type in [
		NarrativeStream.EntryType.DIALOGUE,
		NarrativeStream.EntryType.CONSCIOUSNESS_VOICE,
		NarrativeStream.EntryType.INNER_MONOLOGUE,
	]):
		return false
	if bool(prev.get("subjective", false)) != bool(curr.get("subjective", false)):
		return false
	var prev_key := _speaker_group_key(prev)
	var curr_key := _speaker_group_key(curr)
	return not prev_key.is_empty() and prev_key == curr_key


## Returns true only for meaningful non-inspection story/card titles that do not
## duplicate speaker names, ownership labels ("你的..."), prose content, or the prior title.
static func should_display_title(entry: Dictionary, prev_entry: Dictionary = {}) -> bool:
	var entry_type := int(entry.get("entry_type", NarrativeStream.EntryType.NARRATION))
	if entry_type == NarrativeStream.EntryType.OBSERVATION:
		return false
	var meta_variant: Variant = entry.get("metadata", {})
	if meta_variant is Dictionary:
		var insp_id := String((meta_variant as Dictionary).get("inspection_id", "")).strip_edges()
		if not insp_id.is_empty():
			return false
	var title := String(entry.get("title", "")).strip_edges()
	if title.is_empty():
		return false
	var lower_title := title.to_lower()
	var speaker_disp := String(entry.get("speaker_display_name", "")).strip_edges().to_lower()
	if not speaker_disp.is_empty() and lower_title == speaker_disp:
		return false
	if lower_title in ["你", "you"] or lower_title.begins_with("你的") or lower_title.begins_with("your "):
		return false
	var content := String(entry.get("content", "")).strip_edges()
	if not content.is_empty() and (content == title or content.begins_with(title)):
		return false
	if not prev_entry.is_empty() and String(prev_entry.get("title", "")).strip_edges() == title:
		return false
	return true


## Builds a Control node representing one NarrativeStream entry.
## `is_current` highlights the active tail entry vs historical transcript entries.
static func build_entry_control(
	entry: Dictionary,
	body_size: int = 24,
	speaker_size: int = 18,
	meta_size: int = 13,
	is_current: bool = false,
	suppress_speaker_header: bool = false,
	prev_entry: Dictionary = {},
	body_font: Font = null,
	title_size: int = 18
) -> Control:
	var entry_type := int(entry.get("entry_type", NarrativeStream.EntryType.NARRATION))
	match entry_type:
		NarrativeStream.EntryType.SKILL_CHECK, NarrativeStream.EntryType.SKILL_CHECK_RESULT:
			return _build_check_card(entry, speaker_size, meta_size, is_current)
		NarrativeStream.EntryType.CHOICE_RECORD:
			return _build_choice_record(entry, body_size)
		NarrativeStream.EntryType.SYSTEM_EVENT:
			return _build_system_event(entry, meta_size)
		_:
			return _build_prose_entry(
				entry, entry_type, body_size, speaker_size, is_current,
				suppress_speaker_header, prev_entry, body_font, title_size
			)


## Updates a rendered entry's visual emphasis while preserving its category palette.
static func set_current_emphasis(node: Control, is_current: bool) -> void:
	if node == null or not is_instance_valid(node):
		return
	var entry_type := int(node.get_meta(&"entry_type", NarrativeStream.EntryType.DIALOGUE))
	var is_narration := entry_type in [
		NarrativeStream.EntryType.NARRATION,
		NarrativeStream.EntryType.OBSERVATION,
	]
	var is_voice := entry_type in [
		NarrativeStream.EntryType.CONSCIOUSNESS_VOICE,
		NarrativeStream.EntryType.INNER_MONOLOGUE,
	]
	node.modulate = Color(1.0, 1.0, 1.0, 1.0 if is_current else 0.84)
	var body := node.find_child("EntryBody", true, false) as RichTextLabel
	if body != null:
		if not is_current:
			body.visible_characters = -1
		if is_narration:
			body.add_theme_color_override(
				&"default_color",
				Palette.STREAM_NARRATION_INK if is_current else Palette.STREAM_NARRATION_HISTORY_INK
			)
		else:
			body.add_theme_color_override(
				&"default_color",
				Palette.STREAM_BODY_INK if is_current else Palette.STREAM_HISTORY_INK
			)
	var panel := node as PanelContainer
	if panel != null:
		var style := panel.get_theme_stylebox(&"panel") as StyleBoxFlat
		if style != null:
			if is_narration:
				style.border_color = Color(Palette.STREAM_NARRATION_RULE, 0.65 if is_current else 0.38)
			elif is_voice:
				var accent: Color = node.get_meta(&"accent_color", Palette.RED_INK)
				style.border_color = Color(accent, 0.85 if is_current else 0.45)
				style.bg_color = Palette.STREAM_VOICE_BG if is_current else Color(Palette.STREAM_VOICE_BG, 0.16)


static func _build_prose_entry(
	entry: Dictionary,
	entry_type: int,
	body_size: int,
	speaker_size: int,
	is_current: bool,
	suppress_speaker_header: bool,
	prev_entry: Dictionary,
	body_font: Font,
	title_size: int
) -> Control:
	var outer := PanelContainer.new()
	outer.name = String(entry.get("entry_id", "NarrativeEntry"))
	outer.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	outer.mouse_filter = Control.MOUSE_FILTER_IGNORE

	var is_narration := entry_type in [
		NarrativeStream.EntryType.NARRATION,
		NarrativeStream.EntryType.OBSERVATION,
	]
	var prev_is_narration := int(prev_entry.get("entry_type", -1)) in [
		NarrativeStream.EntryType.NARRATION,
		NarrativeStream.EntryType.OBSERVATION,
	]
	var is_voice := entry_type in [
		NarrativeStream.EntryType.CONSCIOUSNESS_VOICE,
		NarrativeStream.EntryType.INNER_MONOLOGUE,
	]
	var accent := _resolve_entry_accent(entry, entry_type)
	outer.set_meta(&"entry_type", entry_type)
	outer.set_meta(&"subjective", bool(entry.get("subjective", false)))
	outer.set_meta(&"accent_color", accent)

	var style := StyleBoxFlat.new()
	if is_narration:
		style.bg_color = Color(Palette.NOTEBOOK_PAPER, 0.0)
		style.border_width_left = 2
		style.border_color = Color(Palette.STREAM_NARRATION_RULE, 0.65 if is_current else 0.38)
		style.content_margin_left = 18.0
		style.content_margin_right = 8.0
		style.content_margin_top = 4.0 if prev_is_narration else 10.0
		style.content_margin_bottom = 5.0
	elif is_voice:
		style.bg_color = Palette.STREAM_VOICE_BG if is_current else Color(Palette.STREAM_VOICE_BG, 0.16)
		style.border_width_left = 3
		style.border_color = Color(accent, 0.85 if is_current else 0.45)
		style.content_margin_left = 14.0
		style.content_margin_right = 10.0
		style.content_margin_top = 6.0
		style.content_margin_bottom = 6.0
	else:
		style.bg_color = Color(Palette.NOTEBOOK_PAPER, 0.0)
		style.border_width_left = 0
		style.content_margin_left = 4.0
		style.content_margin_right = 8.0
		style.content_margin_top = 1.0 if suppress_speaker_header else 11.0
		style.content_margin_bottom = 3.0
	outer.add_theme_stylebox_override(&"panel", style)

	var vbox := VBoxContainer.new()
	vbox.name = "EntryInner"
	vbox.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	vbox.add_theme_constant_override(&"separation", 4)
	vbox.mouse_filter = Control.MOUSE_FILTER_IGNORE
	outer.add_child(vbox)

	var resolved_font: Font = body_font if body_font != null else SERIF_FONT
	var speaker_text := _speaker_heading(entry, entry_type)
	if not suppress_speaker_header and not speaker_text.is_empty():
		var speaker_label := Label.new()
		speaker_label.name = "EntrySpeaker"
		speaker_label.text = speaker_text
		speaker_label.uppercase = true
		speaker_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		speaker_label.clip_text = true
		speaker_label.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
		speaker_label.add_theme_font_override(&"font", _tracked_serif(2, resolved_font))
		speaker_label.add_theme_font_size_override(&"font_size", speaker_size)
		speaker_label.add_theme_color_override(&"font_color", accent)
		speaker_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
		vbox.add_child(speaker_label)

	if should_display_title(entry, prev_entry):
		var title := Label.new()
		title.name = "EntryTitle"
		title.text = String(entry.get("title", "")).strip_edges()
		title.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		title.add_theme_font_override(&"font", resolved_font)
		title.add_theme_font_size_override(&"font_size", maxi(title_size, 14))
		title.add_theme_color_override(&"font_color", Palette.NOTEBOOK_MUTED)
		title.mouse_filter = Control.MOUSE_FILTER_IGNORE
		vbox.add_child(title)

	var body := RichTextLabel.new()
	body.name = "EntryBody"
	body.bbcode_enabled = false
	body.fit_content = true
	body.scroll_active = false
	body.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	body.mouse_filter = Control.MOUSE_FILTER_IGNORE
	body.add_theme_font_override(&"normal_font", resolved_font)
	body.add_theme_font_size_override(&"normal_font_size", body_size)
	body.add_theme_constant_override(&"line_separation", 6)
	body.text = String(entry.get("content", ""))
	vbox.add_child(body)

	set_current_emphasis(outer, is_current)
	return outer


static func _build_check_card(
	entry: Dictionary,
	speaker_size: int,
	meta_size: int,
	is_current: bool
) -> Control:
	var meta: Dictionary = entry.get("metadata", {})
	var result: Dictionary = meta.get("result", {})
	var check_type := String(result.get("check_type", meta.get("check_type", "red")))
	var success := bool(result.get("success", meta.get("success", false)))
	var crit := CheckDifficultyTier.detect_crit_from_result(result)
	var verdict_color := (
		CheckDifficultyTier.crit_color(crit)
		if crit != CheckDifficultyTier.CritKind.NONE
		else (Palette.STREAM_CHECK_PASS if success else Palette.STREAM_CHECK_FAIL)
	)
	var border_color := (
		CheckDifficultyTier.crit_color(crit)
		if crit != CheckDifficultyTier.CritKind.NONE
		else _check_type_color(check_type)
	)

	var card := PanelContainer.new()
	card.name = String(entry.get("entry_id", "SkillCheckEntry"))
	card.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	card.mouse_filter = Control.MOUSE_FILTER_IGNORE
	card.set_meta(&"entry_type", NarrativeStream.EntryType.SKILL_CHECK_RESULT)

	var style := StyleBoxFlat.new()
	style.bg_color = Palette.STREAM_CARD_TINT
	style.border_color = border_color
	style.border_width_left = 4
	style.border_width_top = 1
	style.border_width_bottom = 1
	style.content_margin_left = 14.0
	style.content_margin_right = 12.0
	style.content_margin_top = 10.0
	style.content_margin_bottom = 10.0
	card.add_theme_stylebox_override(&"panel", style)

	var vbox := VBoxContainer.new()
	vbox.add_theme_constant_override(&"separation", 5)
	vbox.mouse_filter = Control.MOUSE_FILTER_IGNORE
	card.add_child(vbox)

	var top := HBoxContainer.new()
	top.add_theme_constant_override(&"separation", 8)
	top.mouse_filter = Control.MOUSE_FILTER_IGNORE
	vbox.add_child(top)

	var ability_label := Label.new()
	var ability_name := String(entry.get("speaker_display_name", String(result.get("ability", ""))))
	ability_label.text = ability_name
	ability_label.uppercase = true
	ability_label.add_theme_font_override(&"font", _tracked_serif(2))
	ability_label.add_theme_font_size_override(&"font_size", speaker_size)
	ability_label.add_theme_color_override(&"font_color", border_color)
	ability_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	top.add_child(ability_label)

	var type_badge := Label.new()
	var difficulty_val := int(result.get("difficulty", 0))
	var tier_short := (
		CheckDifficultyTier.tier_short_label(CheckDifficultyTier.classify_difficulty(difficulty_val))
		if difficulty_val > 0
		else ""
	)
	type_badge.text = (
		"%s / %s" % [_check_type_label(check_type), tier_short]
		if not tier_short.is_empty()
		else _check_type_label(check_type)
	)
	type_badge.size_flags_vertical = Control.SIZE_SHRINK_END
	type_badge.add_theme_font_size_override(&"font_size", maxi(meta_size - 1, 10))
	type_badge.add_theme_color_override(&"font_color", Palette.NOTEBOOK_MUTED)
	type_badge.mouse_filter = Control.MOUSE_FILTER_IGNORE
	top.add_child(type_badge)

	var spacer := Control.new()
	spacer.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	spacer.mouse_filter = Control.MOUSE_FILTER_IGNORE
	top.add_child(spacer)

	var verdict := Label.new()
	verdict.text = _t("ui.narrative_check_pass", "SUCCESS") if success else _t("ui.narrative_check_fail", "FAILURE")
	verdict.add_theme_font_override(&"font", _tracked_serif(2))
	verdict.add_theme_font_size_override(&"font_size", maxi(speaker_size - 1, 13))
	verdict.add_theme_color_override(&"font_color", verdict_color)
	verdict.mouse_filter = Control.MOUSE_FILTER_IGNORE
	top.add_child(verdict)

	var formula := Label.new()
	formula.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	formula.text = _format_check_math(result, ability_name)
	formula.add_theme_font_size_override(&"font_size", maxi(meta_size + 1, 13))
	formula.add_theme_color_override(&"font_color", Palette.STREAM_BODY_INK)
	formula.mouse_filter = Control.MOUSE_FILTER_IGNORE
	vbox.add_child(formula)

	var mod_sources: Array = result.get("modifier_sources", [])
	if not mod_sources.is_empty():
		var parts := PackedStringArray()
		for src: Variant in mod_sources:
			if src is Dictionary:
				var d := src as Dictionary
				var val := int(d.get("value", 0))
				parts.append("%s %s%d" % [String(d.get("flag", "")), "+" if val >= 0 else "", val])
		if not parts.is_empty():
			var mod_label := Label.new()
			mod_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
			mod_label.text = "· " + "   · ".join(parts)
			mod_label.add_theme_font_size_override(&"font_size", maxi(meta_size - 1, 11))
			mod_label.add_theme_color_override(&"font_color", Palette.NOTEBOOK_MUTED)
			mod_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
			vbox.add_child(mod_label)

	set_current_emphasis(card, is_current)
	return card


static func _build_choice_record(entry: Dictionary, body_size: int) -> Control:
	var box := HBoxContainer.new()
	box.name = String(entry.get("entry_id", "ChoiceRecord"))
	box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	box.add_theme_constant_override(&"separation", 8)
	box.mouse_filter = Control.MOUSE_FILTER_IGNORE

	var mark := Label.new()
	mark.text = "→"
	mark.add_theme_font_size_override(&"font_size", maxi(body_size - 3, 14))
	mark.add_theme_color_override(&"font_color", Palette.RED_INK)
	mark.mouse_filter = Control.MOUSE_FILTER_IGNORE
	box.add_child(mark)

	var text_label := Label.new()
	text_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	text_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	text_label.text = String(entry.get("content", ""))
	text_label.add_theme_font_override(&"font", SERIF_FONT)
	text_label.add_theme_font_size_override(&"font_size", maxi(body_size - 3, 15))
	text_label.add_theme_color_override(&"font_color", Color(Palette.RED_INK, 0.86))
	text_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	box.add_child(text_label)
	return box


static func _build_system_event(entry: Dictionary, meta_size: int) -> Control:
	var box := VBoxContainer.new()
	box.name = String(entry.get("entry_id", "SystemEvent"))
	box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	box.add_theme_constant_override(&"separation", 4)
	box.mouse_filter = Control.MOUSE_FILTER_IGNORE

	var rule_top := ColorRect.new()
	rule_top.custom_minimum_size = Vector2(0, 1)
	rule_top.color = Palette.STREAM_DIVIDER
	rule_top.mouse_filter = Control.MOUSE_FILTER_IGNORE
	box.add_child(rule_top)

	var label := Label.new()
	label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	label.text = "—  %s  —" % String(entry.get("content", ""))
	label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	label.add_theme_font_override(&"font", SERIF_FONT)
	label.add_theme_font_size_override(&"font_size", maxi(meta_size + 2, 13))
	label.add_theme_color_override(&"font_color", Palette.STREAM_SYSTEM_INK)
	label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	box.add_child(label)

	var rule_bot := ColorRect.new()
	rule_bot.custom_minimum_size = Vector2(0, 1)
	rule_bot.color = Palette.STREAM_DIVIDER
	rule_bot.mouse_filter = Control.MOUSE_FILTER_IGNORE
	box.add_child(rule_bot)
	return box


static func _format_check_math(result: Dictionary, ability_name: String) -> String:
	var faces: Array = result.get("dice", [])
	var dice_str := ""
	for i in faces.size():
		dice_str += (" + " if i > 0 else "") + "[%d]" % int(faces[i])
	if dice_str.is_empty():
		dice_str = "[%d]" % int(result.get("die", 0))
	var ab_val := int(result.get("ability_value", 0))
	var mod := int(result.get("modifier", 0))
	var total := int(result.get("total", 0))
	var diff := int(result.get("difficulty", 0))
	var chance := int(result.get("chance_percent", CheckResolver.probability_percent(ab_val, diff, mod)))
	var mod_part := "" if mod == 0 else (" %s%d" % ["+" if mod > 0 else "-", absi(mod)])
	return "%s  +  %s %d%s  =  %d  /  %d   (%d%%)" % [dice_str, ability_name, ab_val, mod_part, total, diff, chance]


static func _resolve_entry_accent(entry: Dictionary, entry_type: int) -> Color:
	if bool(entry.get("subjective", false)):
		return Palette.RED_INK
	match entry_type:
		NarrativeStream.EntryType.NARRATION, NarrativeStream.EntryType.OBSERVATION:
			return Palette.STREAM_NARRATION_RULE
		NarrativeStream.EntryType.INNER_MONOLOGUE:
			return Palette.STREAM_SYSTEM_INK
		NarrativeStream.EntryType.CONSCIOUSNESS_VOICE:
			var raw: Variant = entry.get("accent_color", Palette.ACCENT)
			return _darken_for_paper(raw as Color) if raw is Color else Palette.RED_INK
		_:
			var raw_c: Variant = entry.get("accent_color", Palette.ACCENT)
			return _darken_for_paper(raw_c as Color) if raw_c is Color else Palette.NOTEBOOK_MUTED


static func _darken_for_paper(color: Color) -> Color:
	if color.s < 0.04:
		return Palette.STREAM_BODY_INK
	return Color.from_hsv(color.h, clampf(color.s * 1.45 + 0.18, 0.28, 0.78), 0.36, 1.0)


static func _speaker_group_key(entry: Dictionary) -> String:
	var sid := String(entry.get("speaker_id", "")).strip_edges().to_lower()
	if not sid.is_empty():
		return sid
	return String(entry.get("speaker_display_name", "")).strip_edges().to_lower()


static func _speaker_heading(entry: Dictionary, entry_type: int) -> String:
	if entry_type in [
		NarrativeStream.EntryType.NARRATION,
		NarrativeStream.EntryType.OBSERVATION,
	]:
		return ""
	var sid := String(entry.get("speaker_id", "")).strip_edges().to_lower()
	if entry_type == NarrativeStream.EntryType.INNER_MONOLOGUE and sid in [
		"", "protagonist", "self", "narrator", "narration",
	]:
		return ""
	var display := String(entry.get("speaker_display_name", "")).strip_edges()
	if not display.is_empty():
		return display
	if not sid.is_empty() and L10n.has_key("name.%s" % sid):
		return L10n.t("name.%s" % sid)
	return ""


static func _check_type_color(check_type: String) -> Color:
	match check_type:
		"white":
			return Palette.STREAM_WHITE_CHECK
		"passive":
			return Palette.STREAM_PASSIVE_CHECK
		_:
			return Palette.STREAM_RED_CHECK


static func _check_type_label(check_type: String) -> String:
	match check_type:
		"white":
			return _t("ui.narrative_check_white", "WHITE CHECK")
		"passive":
			return _t("ui.narrative_check_passive", "PASSIVE")
		_:
			return _t("ui.narrative_check_red", "RED CHECK")


static func _tracked_serif(spacing: int, base: Font = null) -> FontVariation:
	var v := FontVariation.new()
	v.base_font = base if base != null else SERIF_FONT
	v.spacing_glyph = spacing
	return v


static func _t(key: String, fallback: String) -> String:
	return L10n.t(key) if L10n.has_key(key) else fallback
