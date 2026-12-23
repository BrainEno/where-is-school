class_name DialoguePanelStyle
extends RefCounted
## Typography, ink/accent styling, localized text helpers, and desktop mode-bar
## management for DialoguePanel.


static func apply_type(panel: DialoguePanel) -> void:
	var serif := dialogue_font(panel)
	panel._speaker_label.add_theme_font_size_override("font_size", panel.speaker_size)
	panel._speaker_label.add_theme_font_override("font", tracked_font(serif, 3))
	panel._speaker_label.uppercase = true
	panel._speaker_label.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	panel._speaker_label.size_flags_horizontal = Control.SIZE_FILL
	panel._role_label.add_theme_font_size_override("font_size", panel.role_size)
	panel._badge_label.add_theme_font_size_override("font_size", panel.badge_size)
	panel._badge_label.add_theme_font_override("font", tracked_font(panel._badge_label.get_theme_font("font"), 2))
	panel._title_label.add_theme_font_size_override("font_size", panel.title_size)
	panel._title_label.add_theme_font_override("font", serif)
	panel._hint_label.add_theme_font_size_override("font_size", panel.hint_size)
	panel._body_label.add_theme_font_size_override("normal_font_size", panel.body_size)
	panel._body_label.add_theme_font_override("normal_font", serif)


static func dialogue_font(panel: DialoguePanel) -> Font:
	if panel._serif != null:
		return panel._serif
	panel._serif = FontVariation.new()
	panel._serif.base_font = DialoguePanel.DIALOGUE_FONT
	var sans := panel._hint_label.get_theme_font("font")
	if sans != null and sans != DialoguePanel.DIALOGUE_FONT:
		var fallback_fonts: Array[Font] = [sans]
		panel._serif.fallbacks = fallback_fonts
	return panel._serif


static func tracked_font(base: Font, amount: int) -> Font:
	if base == null:
		return null
	var variation := FontVariation.new()
	variation.base_font = base
	variation.spacing_glyph = amount
	return variation


static func hint_text(panel: DialoguePanel) -> String:
	var keys := {
		"log": MenuStyle.key(panel, &"backlog"),
		"language": MenuStyle.key(panel, &"toggle_language"),
		"advance": MenuStyle.key(panel, &"dialogue_advance"),
		"count": panel._choice_buttons.size(),
	}
	var pad := MenuStyle.using_gamepad(panel)
	if panel.has_choices():
		var text := L10n.t("ui.dialogue_choose_pad" if pad else "ui.dialogue_choose", keys)
		if panel._choice_window_count > 0:
			text += "    %d-%d / %d" % [
				panel._choice_window_start + 1,
				panel._choice_window_start + panel._choice_window_count,
				panel._choice_buttons.size(),
			]
		return text
	var modes := {
		"auto": MenuStyle.key(panel, &"dialogue_auto"),
		"skip": MenuStyle.key(panel, &"dialogue_skip"),
	}
	if not panel._playback_notice.is_empty():
		return panel._playback_notice
	if panel._playback_mode == DialoguePlayback.Mode.AUTO:
		return L10n.t("ui.dialogue_auto_on_mouse" if panel._on_mouse() else "ui.dialogue_auto_on", modes)
	if panel._playback_mode == DialoguePlayback.Mode.SKIP:
		return L10n.t("ui.dialogue_skip_on_mouse" if panel._on_mouse() else "ui.dialogue_skip_on", modes)
	if panel.preview_only:
		return L10n.t("menu.continue") + "  [" + str(keys["advance"]) + "]"
	if panel._on_mouse():
		return L10n.t("ui.dialogue_continue_mouse", keys)
	return L10n.t("ui.dialogue_continue_pad" if pad else "ui.dialogue_continue", keys)


static func speaker_text(line: Dictionary) -> String:
	var speaker_id := String(line.get("speaker_id", ""))
	if not speaker_id.is_empty() and L10n.has_key("name.%s" % speaker_id):
		return L10n.t("name.%s" % speaker_id)
	return String(line.get("speaker_name", ""))


static func role_text(line: Dictionary) -> String:
	var speaker_id := String(line.get("speaker_id", ""))
	if speaker_id.is_empty():
		return String(line.get("speaker_role", ""))
	if L10n.has_key("role.%s" % speaker_id):
		return L10n.t("role.%s" % speaker_id)
	return String(line.get("speaker_role", ""))


static func badge_text(line: Dictionary) -> String:
	var badge_key := String(line.get("badge", ""))
	if badge_key.is_empty():
		return ""
	return L10n.t(badge_key)


static func speaker_color(line: Dictionary) -> Color:
	if line.get("subjective", false):
		return DialoguePanel.SUBJECTIVE_TINT
	if not line.has("accent_color"):
		return DialoguePanel.SPEAKER_INK
	return ink_for(Color(line["accent_color"]))


static func ink_for(accent: Color) -> Color:
	if accent.s < 0.03:
		return DialoguePanel.SPEAKER_INK
	return Color.from_hsv(accent.h, clampf(accent.s * 1.6 + 0.2, 0.3, 0.75), 0.36, 1.0)


static func accent_for(line: Dictionary) -> Color:
	if line.get("subjective", false):
		return DialoguePanel.SUBJECTIVE_TINT
	var source_value := int(line.get("source", NarrativeEntry.Source.OBSERVED))
	return Palette.source_ink(NarrativeEntry.source_to_id(source_value))


static func apply_accent(panel: DialoguePanel, accent: Color) -> void:
	panel._source_rule.color = Color(accent.r, accent.g, accent.b, 0.55)
	panel._badge_label.add_theme_color_override(
		"font_color", Color(accent.r, accent.g, accent.b, 0.66)
	)
	var style := StyleBoxFlat.new()
	style.bg_color = DialoguePanel.INK
	style.content_margin_left = 36.0
	style.content_margin_top = 16.0
	style.content_margin_right = 32.0
	style.content_margin_bottom = 14.0
	panel._frame.add_theme_stylebox_override("panel", style)
	panel._wash.modulate = Color(1.0, 1.0, 1.0, 0.9)
	panel._body_label.add_theme_color_override("default_color", DialoguePanel.BODY_INK)


static func build_mode_bar(panel: DialoguePanel) -> void:
	panel._mode_bar = DialogueModeBar.new()
	panel._hint_label.add_child(panel._mode_bar)
	panel._hint_label.resized.connect(panel._fit_mode_bar)
	panel._mode_bar.auto_pressed.connect(func() -> void: panel.auto_toggle_requested.emit())
	panel._mode_bar.skip_pressed.connect(func() -> void: panel.skip_requested.emit())
	refresh_mode_bar(panel)


static func refresh_mode_bar(panel: DialoguePanel) -> void:
	DialogueChoiceView.refresh_touch_footer(panel)
	if panel._mode_bar == null:
		return
	if panel._on_mouse():
		panel._mode_bar.set_labels(L10n.t("ui.dialogue_mode_auto"), L10n.t("ui.dialogue_mode_skip"))
	else:
		panel._mode_bar.set_labels(
			L10n.t("ui.dialogue_mode_auto_key", {"key": MenuStyle.key(panel, &"dialogue_auto")}),
			L10n.t("ui.dialogue_mode_skip_key", {"key": MenuStyle.key(panel, &"dialogue_skip")}),
		)
	panel._mode_bar.set_state(
		panel._playback_mode == DialoguePlayback.Mode.AUTO,
		panel._playback_mode == DialoguePlayback.Mode.SKIP,
	)


static func fit_mode_bar(panel: DialoguePanel) -> void:
	if panel._mode_bar == null or panel._hint_label == null:
		return
	var font := panel._hint_label.get_theme_font(&"font")
	var font_size := panel._hint_label.get_theme_font_size(&"font_size")
	panel._mode_bar.set_type(font, font_size)
	var text_width := 0.0
	if font != null:
		text_width = font.get_string_size(
			panel._hint_label.text, HORIZONTAL_ALIGNMENT_LEFT, -1.0, font_size
		).x
	panel._mode_bar.fit_into(panel._hint_label.size, text_width)
