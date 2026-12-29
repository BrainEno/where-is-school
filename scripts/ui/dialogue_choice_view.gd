class_name DialogueChoiceView
extends RefCounted
## Choice row construction, cursor/window management, choice styles, and touch
## reading footer for DialoguePanel.

const MobileLayout := preload("res://scripts/ui/mobile_layout.gd")


static func set_choices(panel: DialoguePanel, choices: Array) -> void:
	panel._shown_choices = choices.duplicate()
	for row: Control in panel._choice_rows:
		panel._choices_container.remove_child(row)
		row.queue_free()
	panel._choice_rows.clear()
	panel._choice_buttons.clear()
	panel._choice_cursor = -1
	panel._choice_window_start = 0
	panel._choice_window_count = 0
	panel._choice_window_target = -1
	panel._choices_container.hide()
	panel._choice_rule.visible = false
	if choices.is_empty():
		refresh_touch_footer(panel)
		panel._queue_fit()
		return

	var unlocked_num := 0
	for index in choices.size():
		var choice: Dictionary = choices[index]
		var locked := bool(choice.get("locked", false))
		var action_index := int(choice.get("index", index))
		var button := Button.new()
		button.name = "Choice%d" % (index + 1)
		if locked:
			var lock_tag := L10n.t("ui.narrative_choice_locked") if L10n.has_key("ui.narrative_choice_locked") else "LOCKED"
			var reason := String(choice.get("lock_reason", "")).strip_edges()
			var suffix := "  [%s: %s]" % [lock_tag, reason] if not reason.is_empty() else "  [%s]" % lock_tag
			button.text = "×  %s%s" % [String(choice.get("text", "")), suffix]
			button.disabled = true
			button.mouse_filter = Control.MOUSE_FILTER_STOP
			button.gui_input.connect(panel._on_locked_choice_gui_input)
		else:
			unlocked_num += 1
			var base_label := "%d.  %s" % [unlocked_num, String(choice.get("text", ""))]
			var raw_preview: Variant = choice.get("check_preview", null)
			if raw_preview is Dictionary and bool((raw_preview as Dictionary).get("has_check", false)):
				var preview: Dictionary = raw_preview
				var badge := String(preview.get("badge_text", "")).strip_edges()
				button.text = "%s  %s" % [base_label, badge] if not badge.is_empty() else base_label
				button.tooltip_text = String(preview.get("tooltip_text", ""))
				button.set_meta(&"check_preview", preview)
			else:
				button.text = base_label
			button.mouse_filter = Control.MOUSE_FILTER_STOP
		button.alignment = HORIZONTAL_ALIGNMENT_LEFT
		button.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		button.focus_mode = Control.FOCUS_NONE
		button.add_theme_font_size_override("font_size", panel.choice_size)
		button.add_theme_font_override("font", panel._dialogue_font())
		button.add_theme_constant_override("outline_size", 0)
		button.custom_minimum_size = Vector2(0.0, panel._choice_min_height())
		button.set_meta(&"chosen_before", bool(choice.get("chosen_before", false)))
		button.set_meta(&"locked", locked)
		if locked:
			button.add_theme_color_override("font_color", Palette.STREAM_CHOICE_LOCKED)
			button.add_theme_color_override("font_disabled_color", Palette.STREAM_CHOICE_LOCKED)
		else:
			apply_choice_colors(button)
		button.add_theme_stylebox_override("normal", panel._style_normal)
		button.add_theme_stylebox_override("hover", panel._style_hover)
		button.add_theme_stylebox_override("pressed", panel._style_pressed)
		button.add_theme_stylebox_override("hover_pressed", panel._style_pressed)
		button.add_theme_stylebox_override("focus", panel._style_normal)
		button.add_theme_stylebox_override("disabled", panel._style_normal)
		if not locked:
			button.mouse_entered.connect(panel._on_choice_hovered)
			button.pressed.connect(panel._on_choice_button_pressed.bind(action_index))
		var row := choice_row(panel, button, String(choice.get("choice_id", "")))
		panel._choices_container.add_child(row)
		panel._choice_rows.append(row)
		if not locked:
			panel._choice_buttons.append(button)
	panel._choices_container.show()
	panel._choice_rule.visible = true
	if MenuStyle.using_gamepad(panel):
		set_choice_cursor(panel, 0)
	if panel._revealing:
		panel.complete_reveal()
	panel.refresh_static_text()
	panel._update_hint_visibility()
	panel._queue_fit()
	panel.choices_presented.emit()


static func choice_row(panel: DialoguePanel, button: Button, choice_id: String) -> Control:
	if not panel._edit_choice.is_valid():
		return button
	var row := HBoxContainer.new()
	row.name = String(button.name) + "AuthorRow"
	row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	button.mouse_filter = Control.MOUSE_FILTER_IGNORE
	button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_child(button)
	if not choice_id.is_empty():
		var disabled := bool(panel.get_meta(&"_author_disabled", false))
		var reason := String(panel.get_meta(&"_author_disabled_reason", ""))
		var edit := Button.new()
		edit.name = "EditChoice"
		edit.text = panel._edit_choice_label
		edit.disabled = disabled
		edit.tooltip_text = reason if disabled else "为这个选项接入下一轮对白"
		edit.add_theme_font_size_override(&"font_size", 15)
		var style := MenuStyle.panel_style()
		style.set_content_margin_all(4.0)
		edit.add_theme_stylebox_override(&"normal", style)
		edit.custom_minimum_size = Vector2(72, 30)
		edit.pressed.connect(panel._edit_choice.bind(choice_id))
		row.add_child(edit)
		if MobileLayout.enabled:
			MobileLayout.enlarge(edit)
		if panel._edit_choice_text.is_valid():
			var wording := Button.new()
			wording.name = "ChoiceTextEdit"
			wording.text = panel._edit_choice_text_label
			wording.disabled = disabled
			wording.tooltip_text = reason if disabled else "修改这个选项的文字"
			wording.add_theme_font_size_override(&"font_size", 15)
			var text_style := MenuStyle.panel_style()
			text_style.set_content_margin_all(4.0)
			wording.add_theme_stylebox_override(&"normal", text_style)
			wording.custom_minimum_size = Vector2(84, 30)
			wording.pressed.connect(panel._edit_choice_text.bind(choice_id))
			row.add_child(wording)
			if MobileLayout.enabled:
				MobileLayout.enlarge(wording)
	return row


static func presented_choices(panel: DialoguePanel) -> Array[Dictionary]:
	var presented: Array[Dictionary] = []
	if not panel.is_visible_in_tree():
		return presented
	for index in panel._choice_buttons.size():
		var button := panel._choice_buttons[index]
		if button == null or not button.is_visible_in_tree():
			continue
		var id := ""
		if index < panel._shown_choices.size():
			id = String((panel._shown_choices[index] as Dictionary).get("choice_id", ""))
		if not id.is_empty():
			presented.append({"id": id, "rect": button.get_global_rect()})
	return presented


static func set_choice_cursor(panel: DialoguePanel, index: int) -> void:
	if panel._choice_buttons.is_empty():
		panel._choice_cursor = -1
		return
	var prev_cursor := panel._choice_cursor
	panel._choice_cursor = clampi(index, 0, panel._choice_buttons.size() - 1)
	if prev_cursor >= 0 and panel._choice_cursor != prev_cursor:
		panel._on_choice_hovered()
	for i in panel._choice_buttons.size():
		var button := panel._choice_buttons[i]
		if not is_instance_valid(button):
			continue
		var marked := i == panel._choice_cursor
		button.add_theme_stylebox_override("normal", panel._style_hover if marked else panel._style_normal)
		var color := DialoguePanel.CHOICE_LIT if marked else choice_rest_color(button)
		button.add_theme_color_override("font_color", color)
	if panel._choice_window_count > 0:
		reveal_choice(panel, panel._choice_cursor)


static func reveal_choice(panel: DialoguePanel, index: int) -> void:
	if index < 0 or index >= panel._choice_buttons.size():
		return
	panel._choice_window_target = index
	if panel._choice_window_count <= 0:
		panel._queue_fit()
		return
	if index < panel._choice_window_start:
		panel._choice_window_start = index
	elif index >= panel._choice_window_start + panel._choice_window_count:
		panel._choice_window_start = index - panel._choice_window_count + 1
	panel._queue_fit()


static func build_choice_styles(panel: DialoguePanel) -> void:
	panel._style_normal.content_margin_left = 10.0
	panel._style_normal.content_margin_right = 6.0
	panel._style_normal.content_margin_top = 4.0
	panel._style_normal.content_margin_bottom = 4.0
	panel._style_hover.bg_color = Color(DialoguePanel.CHOICE_COLOR, 0.08)
	panel._style_hover.border_width_left = 2
	panel._style_hover.border_color = Color(DialoguePanel.CHOICE_COLOR, 0.75)
	panel._style_hover.content_margin_left = 10.0
	panel._style_hover.content_margin_right = 6.0
	panel._style_hover.content_margin_top = 4.0
	panel._style_hover.content_margin_bottom = 4.0
	panel._style_pressed.bg_color = Color(DialoguePanel.CHOICE_COLOR, 0.14)
	panel._style_pressed.border_width_left = 2
	panel._style_pressed.border_color = Color(DialoguePanel.CHOICE_LIT, 0.85)
	panel._style_pressed.content_margin_left = 10.0
	panel._style_pressed.content_margin_right = 6.0
	panel._style_pressed.content_margin_top = 4.0
	panel._style_pressed.content_margin_bottom = 4.0


static func apply_choice_colors(button: Button) -> void:
	button.add_theme_color_override("font_color", choice_rest_color(button))
	button.add_theme_color_override("font_hover_color", DialoguePanel.CHOICE_LIT)
	button.add_theme_color_override("font_pressed_color", DialoguePanel.CHOICE_LIT)
	button.add_theme_color_override("font_hover_pressed_color", DialoguePanel.CHOICE_LIT)
	button.add_theme_color_override("font_focus_color", DialoguePanel.CHOICE_LIT)


static func choice_rest_color(button: Button) -> Color:
	return DialoguePanel.CHOICE_SEEN if bool(button.get_meta(&"chosen_before", false)) else DialoguePanel.CHOICE_COLOR


static func build_touch_footer(panel: DialoguePanel) -> void:
	panel._touch_footer = HBoxContainer.new()
	panel._touch_footer.name = "TouchReading"
	panel._touch_footer.add_theme_constant_override(&"separation", 10)
	panel._hint_label.get_parent().add_child(panel._touch_footer)
	if not panel.preview_only:
		touch_button(panel, &"auto", func() -> void: panel.auto_toggle_requested.emit())
		touch_button(panel, &"skip", func() -> void: panel.skip_requested.emit())
		touch_button(panel, &"log", func() -> void: panel.backlog_requested.emit())
	panel._touch_page = Label.new()
	panel._touch_page.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	panel._touch_page.mouse_filter = Control.MOUSE_FILTER_IGNORE
	panel._touch_page.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	panel._touch_page.add_theme_color_override(&"font_color", Palette.RED_INK)
	panel._touch_footer.add_child(panel._touch_page)
	touch_button(panel, &"previous", func() -> void: panel.reveal_choice(panel._choice_window_start - 1))
	touch_button(panel, &"next", func() -> void: panel.reveal_choice(panel._choice_window_start + panel._choice_window_count))
	touch_button(panel, &"continue", panel._request_advance)
	panel._hint_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	refresh_touch_footer(panel)


static func touch_button(panel: DialoguePanel, id: StringName, action: Callable) -> void:
	var button := Button.new()
	button.name = String(id).capitalize()
	button.focus_mode = Control.FOCUS_NONE
	button.add_theme_font_override(&"font", panel._dialogue_font())
	button.add_theme_font_size_override(&"font_size", 28)
	button.add_theme_color_override(&"font_color", Palette.RED_INK)
	button.add_theme_color_override(&"font_pressed_color", Palette.RED_INK_LIT)
	button.add_theme_stylebox_override(&"normal", panel._style_normal)
	button.add_theme_stylebox_override(&"hover", panel._style_hover)
	button.add_theme_stylebox_override(&"pressed", panel._style_pressed)
	button.add_theme_stylebox_override(&"disabled", panel._style_normal)
	button.pressed.connect(action)
	panel._touch_footer.add_child(button)
	panel._touch_buttons[id] = button
	MobileLayout.enlarge(button)


static func refresh_touch_footer(panel: DialoguePanel) -> void:
	if panel._touch_footer == null:
		return
	panel._touch_buttons[&"continue"].text = L10n.t("ui.dialogue_touch_continue")
	var author := panel._edit_line.is_valid()
	panel._touch_buttons[&"continue"].visible = not author and not panel.has_choices()
	if not panel.preview_only:
		for id in [&"auto", &"skip", &"log"]:
			panel._touch_buttons[id].visible = not author
		panel._touch_buttons[&"auto"].text = L10n.t("ui.dialogue_mode_auto")
		panel._touch_buttons[&"skip"].text = L10n.t("ui.dialogue_mode_skip")
		panel._touch_buttons[&"log"].text = L10n.t("settings.action.backlog")
		panel._touch_buttons[&"auto"].add_theme_color_override(
			&"font_color", Palette.RED_INK_LIT if panel._playback_mode == DialoguePlayback.Mode.AUTO else Palette.RED_INK
		)
		panel._touch_buttons[&"skip"].add_theme_color_override(
			&"font_color", Palette.RED_INK_LIT if panel._playback_mode == DialoguePlayback.Mode.SKIP else Palette.RED_INK
		)
	panel._touch_buttons[&"previous"].text = "‹"
	panel._touch_buttons[&"next"].text = "›"
	var paged := panel._choice_window_count > 0
	panel._touch_buttons[&"previous"].visible = paged
	panel._touch_buttons[&"next"].visible = paged
	panel._touch_page.text = "" if not paged else "%d–%d / %d" % [
		panel._choice_window_start + 1, panel._choice_window_start + panel._choice_window_count, panel._choice_buttons.size(),
	]
	panel._touch_page.add_theme_font_size_override(&"font_size", UiTextScale.scaled(17, panel._text_scale))
	panel._touch_buttons[&"previous"].disabled = panel._choice_window_start <= 0 or panel._choice_window_count == 0
	panel._touch_buttons[&"next"].disabled = panel._choice_window_count == 0 \
		or panel._choice_window_start + panel._choice_window_count >= panel._choice_buttons.size()
