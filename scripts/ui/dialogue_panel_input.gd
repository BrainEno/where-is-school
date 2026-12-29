class_name DialoguePanelInput
extends RefCounted
## Input routing (mouse, touch drag, keyboard, gamepad) and line/author presentation
## helpers for DialoguePanel.

const MobileLayout := preload("res://scripts/ui/mobile_layout.gd")


static func show_line(panel: DialoguePanel, line: Dictionary, keep_state: bool = false) -> void:
	var prev_body := panel.get_body_label()
	var prev_total := panel._reveal_total_chars if panel._reveal_total_chars > 0 else (prev_body.get_total_character_count() if prev_body != null else 0)
	var prev_ratio := clampf(panel._reveal_progress / maxf(float(prev_total), 1.0), 0.0, 1.0) if prev_total > 0 else 0.0
	var was_complete := not panel.is_revealing()
	panel._line = line
	panel._reveal_entry_type = NarrativeStream.classify_line(line)
	panel.show()
	panel._move_to_front()
	var canvas := DialoguePanelLayout.apply_canvas_geometry(panel)
	panel.line_shown.emit()

	panel._accent = panel._accent_for(line)
	panel._apply_accent(panel._accent)

	if panel._stream_view != null:
		var reuse_stream := false
		if not panel._active_stream_entry_id.is_empty() \
				and panel._stream_view.has_entry_id(panel._active_stream_entry_id):
			var candidate := panel._stream_view._node_by_id.get(panel._active_stream_entry_id) as Control
			var candidate_body := candidate.find_child("EntryBody", true, false) as RichTextLabel if candidate != null else null
			reuse_stream = candidate_body != null and candidate_body.text == String(line.get("text", ""))
		if reuse_stream:
			panel._stream_view.activate_entry(panel._active_stream_entry_id)
		else:
			var entry := NarrativeStream.build_entry_from_line(line)
			panel._stream_view.show_ephemeral_entry(entry)
		panel._stream_view.visible = true

	panel._resolve_portrait(line)
	if panel._portrait_mood != null and is_instance_valid(panel._portrait_mood):
		var speaker_id := StringName(String(line.get("speaker_id", "")))
		var is_voice := panel._reveal_entry_type == NarrativeStream.EntryType.CONSCIOUSNESS_VOICE
		var is_subj := (
			bool(line.get("subjective", false))
			or panel._reveal_entry_type == NarrativeStream.EntryType.INNER_MONOLOGUE
		)
		panel._portrait_mood.apply_line_context(speaker_id, is_voice, is_subj, panel._accent)
	var safe: Rect2 = canvas["safe"] if not canvas.is_empty() else MobileLayout.safe_rect(panel)
	if canvas.is_empty() and panel._preview_bounds.has_area():
		safe = safe.intersection(panel._preview_bounds)
	var plan_w: float = canvas["width"] if not canvas.is_empty() else maxf(panel.size.x, 460.0)
	var plan_l: float = canvas["left"] if not canvas.is_empty() else panel.offset_left
	panel._place_portrait(panel._plan_portrait(plan_w, plan_l, safe))

	var body := panel.get_body_label()
	if body != null and MobileLayout.enabled:
		body.visible_characters_behavior = TextServer.VC_CHARS_AFTER_SHAPING
	panel._preview_scroll = -1.0
	if panel.preview_only or panel._touch_footer != null:
		panel._body_touch = -1
		var scroll := panel.get_stream_scroll()
		if scroll != null and (panel._stream_view == null or panel._stream_view.is_ephemeral()):
			scroll.get_v_scroll_bar().value = 0.0
			scroll.scroll_vertical = 0
	panel.set_choices([])
	panel._reveal_pause = 0.0
	panel._reveal_enter_timer = 0.0
	var total := body.get_total_character_count() if body != null else 0
	panel._reveal_total_chars = total
	if body == null or total <= 0:
		panel._reveal_progress = 0.0
		panel._reveal_state = DialoguePanel.RevealState.READY_TO_ADVANCE
		panel._revealing = false
	elif (keep_state and was_complete) or panel.instant_reveal:
		body.visible_characters = -1
		panel._reveal_progress = float(total)
		panel._reveal_state = DialoguePanel.RevealState.READY_TO_ADVANCE
		panel._revealing = false
	elif keep_state and not was_complete:
		var mapped := clampi(int(roundf(prev_ratio * float(total))), 1, maxi(total - 1, 1))
		body.visible_characters = mapped
		panel._reveal_progress = float(mapped)
		panel._reveal_state = DialoguePanel.RevealState.REVEALING
		panel._revealing = true
	else:
		body.visible_characters = 0
		panel._reveal_progress = 0.0
		panel._revealing = true
		if DisplayServer.get_name() != "headless" and panel.characters_per_second > 0.0:
			panel._reveal_state = DialoguePanel.RevealState.ENTERING
			panel._reveal_enter_timer = 0.08
		else:
			panel._reveal_state = DialoguePanel.RevealState.REVEALING

	panel.refresh_static_text()
	panel._update_hint_visibility()
	panel._queue_fit()


static func reveal_speed_multiplier(entry_type: int, char_count: int) -> float:
	var length_t := clampf((float(char_count) - 24.0) / 96.0, 0.0, 1.0)
	match entry_type:
		NarrativeStream.EntryType.NARRATION, NarrativeStream.EntryType.OBSERVATION:
			return lerpf(0.86, 1.04, length_t)
		NarrativeStream.EntryType.CONSCIOUSNESS_VOICE, NarrativeStream.EntryType.INNER_MONOLOGUE:
			return lerpf(0.94, 1.08, length_t)
		_:
			if char_count <= 18:
				return 1.10
			return lerpf(1.0, 1.18, length_t)


static func punctuation_pause(ch: String) -> float:
	return NarrativeTypography.punctuation_pause_seconds(ch)


static func tick_reveal(panel: DialoguePanel, delta: float) -> void:
	if not panel.is_revealing() or panel._edit_line.is_valid():
		return
	var body := panel.get_body_label()
	if body == null:
		panel._reveal_state = DialoguePanel.RevealState.READY_TO_ADVANCE
		panel._revealing = false
		return
	var total := body.get_total_character_count()
	if total <= 0:
		panel._reveal_state = DialoguePanel.RevealState.READY_TO_ADVANCE
		panel._revealing = false
		return
	if panel._reveal_state == DialoguePanel.RevealState.ENTERING:
		panel._reveal_enter_timer = maxf(0.0, panel._reveal_enter_timer - delta)
		if panel._reveal_enter_timer <= 0.0:
			panel._reveal_state = DialoguePanel.RevealState.REVEALING
	if panel.characters_per_second <= 0.0:
		return
	var fast := not MobileLayout.enabled and Input.is_action_pressed("dialogue_advance")
	var direction := panel.skip_multiplier if fast else 1.0
	if fast:
		panel._reveal_pause = 0.0
	elif panel._reveal_pause > 0.0:
		panel._reveal_pause = maxf(0.0, panel._reveal_pause - delta)
		if panel._reveal_pause > 0.0:
			return
	var prev_shown := maxi(body.visible_characters, 0)
	var enter_ramp := 0.72 if panel._reveal_state == DialoguePanel.RevealState.ENTERING else 1.0
	var rate := panel.characters_per_second * reveal_speed_multiplier(panel._reveal_entry_type, total) * enter_ramp * direction
	panel._reveal_progress += rate * delta
	var next_shown := mini(int(panel._reveal_progress), total)
	if next_shown > prev_shown:
		body.visible_characters = next_shown
		if panel._audio_choreographer != null and is_instance_valid(panel._audio_choreographer):
			panel._audio_choreographer.play_typewriter_tick(
				panel._reveal_entry_type, StringName(String(panel._line.get("speaker_id", "")))
			)
		if not fast and next_shown < total:
			var parsed := body.get_parsed_text()
			if next_shown - 1 < parsed.length():
				var pause := punctuation_pause(parsed.substr(next_shown - 1, 1))
				if pause > 0.0:
					panel._reveal_pause = pause
					panel._reveal_progress = float(next_shown)
	if body.visible_characters >= total:
		body.visible_characters = -1
		panel._reveal_state = DialoguePanel.RevealState.READY_TO_ADVANCE
		panel._revealing = false
		panel._reveal_pause = 0.0


static func complete_reveal(panel: DialoguePanel) -> void:
	if panel._stream_view != null:
		panel._stream_view.finish_animations()
	DialoguePortraitView.finish_portrait_animation(panel)
	panel._reveal_pause = 0.0
	panel._reveal_enter_timer = 0.0
	if not panel.is_revealing():
		return
	var body := panel.get_body_label()
	if body != null:
		body.visible_characters = -1
		panel._reveal_progress = float(body.get_total_character_count())
	panel._reveal_state = DialoguePanel.RevealState.READY_TO_ADVANCE
	panel._revealing = false


static func request_advance(panel: DialoguePanel) -> void:
	if panel._edit_line.is_valid() or panel.has_choices():
		return
	if panel.is_revealing():
		complete_reveal(panel)
		return
	if panel._reveal_state == DialoguePanel.RevealState.TRANSITIONING:
		return
	panel._reveal_state = DialoguePanel.RevealState.TRANSITIONING
	panel.advance_requested.emit()
	if panel._reveal_state == DialoguePanel.RevealState.TRANSITIONING:
		panel._reveal_state = DialoguePanel.RevealState.READY_TO_ADVANCE


static func set_author_controls(
	panel: DialoguePanel,
	edit_line: Callable,
	edit_choice: Callable,
	caption: String,
	edit_choice_text: Callable,
	text_caption: String,
) -> void:
	if (
		edit_line.is_valid() == panel._edit_line.is_valid()
		and panel._edit_choice_label == caption
		and panel._edit_choice_text_label == text_caption
	):
		return
	if edit_line.is_valid():
		panel._play_process_mode = panel.process_mode
		panel.process_mode = Node.PROCESS_MODE_ALWAYS
	else:
		panel.process_mode = panel._play_process_mode
		panel.set_meta(&"_author_disabled", false)
		panel.set_meta(&"_author_disabled_reason", "")
	panel._edit_line = edit_line
	panel._edit_choice = edit_choice
	panel._edit_choice_label = caption
	panel._edit_choice_text = edit_choice_text
	panel._edit_choice_text_label = text_caption
	var cursor := panel._choice_cursor
	var start := panel._choice_window_start
	panel.set_choices(panel._shown_choices)
	panel._choice_window_start = start
	if cursor >= 0:
		panel._set_choice_cursor(cursor)
	panel.refresh_static_text()


## Updates disabled state and tooltip on paused author choice buttons in place
## without rebuilding rows or stealing focus.
static func set_author_controls_disabled(
	panel: DialoguePanel, disabled: bool, reason: String = ""
) -> void:
	panel.set_meta(&"_author_disabled", disabled)
	panel.set_meta(&"_author_disabled_reason", reason)
	for row: Control in panel._choice_rows:
		if row == null or not is_instance_valid(row):
			continue
		var edit := row.get_node_or_null(^"EditChoice") as Button
		if edit != null:
			edit.disabled = disabled
			edit.tooltip_text = reason if disabled else "为这个选项接入下一轮对白"
		var wording := row.get_node_or_null(^"ChoiceTextEdit") as Button
		if wording != null:
			wording.disabled = disabled
			wording.tooltip_text = reason if disabled else "修改这个选项的文字"


static func handle_gui_input(panel: DialoguePanel, event: InputEvent) -> void:
	if MobileLayout.enabled and touch_reading(panel, event):
		panel.accept_event()
		return
	var mouse := event as InputEventMouseButton
	if mouse != null and mouse.pressed and panel._stream_view != null and panel._stream_view.visible:
		if panel._stream_view.get_global_rect().has_point(panel.get_global_transform() * mouse.position):
			if mouse.button_index == MOUSE_BUTTON_WHEEL_UP:
				panel._stream_view.scroll_by_delta(-48.0)
				panel.accept_event()
				return
			if mouse.button_index == MOUSE_BUTTON_WHEEL_DOWN:
				panel._stream_view.scroll_by_delta(48.0)
				panel.accept_event()
				return
	if mouse != null and mouse.pressed and panel._choice_window_count > 0 and (
		mouse.button_index == MOUSE_BUTTON_WHEEL_UP or mouse.button_index == MOUSE_BUTTON_WHEEL_DOWN
	):
		panel.accept_event()
		if mouse.button_index == MOUSE_BUTTON_WHEEL_UP:
			panel.reveal_choice(panel._choice_window_start - 1)
		else:
			panel.reveal_choice(panel._choice_window_start + panel._choice_window_count)
		return
	if mouse == null or mouse.button_index != MOUSE_BUTTON_LEFT or not mouse.pressed:
		return
	panel.accept_event()
	if panel._edit_line.is_valid():
		if mouse.double_click:
			panel._edit_line.call()
		return
	if panel._stream_view != null and panel._stream_view.is_user_scrolled_up():
		panel._stream_view.jump_to_bottom()
		return
	if not panel.has_choices():
		panel._request_advance()


static func touch_reading(panel: DialoguePanel, event: InputEvent) -> bool:
	if event is InputEventScreenTouch:
		var touch := event as InputEventScreenTouch
		var pt := panel.get_global_transform() * touch.position
		if touch.pressed and panel._body_touch < 0:
			var scroll := panel.get_stream_scroll()
			if scroll != null and scroll.is_visible_in_tree() \
					and scroll.get_global_rect().has_point(pt):
				panel._body_touch = touch.index
		elif not touch.pressed and touch.index == panel._body_touch:
			panel._body_touch = -1
		return true
	if event is InputEventScreenDrag:
		var drag := event as InputEventScreenDrag
		if drag.index == panel._body_touch:
			var scroll := panel.get_stream_scroll()
			if scroll != null:
				var vbar := scroll.get_v_scroll_bar()
				var max_scroll := maxf(0.0, vbar.max_value - vbar.page)
				var target := clampf(vbar.value - drag.relative.y, 0.0, max_scroll)
				vbar.value = target
				scroll.scroll_vertical = int(roundf(target))
				if panel._stream_view != null:
					panel._stream_view.on_touch_scroll(target)
		return true
	return MobileLayout.is_emulated_mouse(event)


static func handle_unhandled_input(panel: DialoguePanel, event: InputEvent) -> void:
	if not panel.visible or panel._edit_line.is_valid():
		return
	if MobileLayout.enabled and (MobileLayout.is_emulated_mouse(event) or event is InputEventScreenTouch):
		panel.get_viewport().set_input_as_handled()
		return

	if event.is_action_pressed("backlog"):
		panel.get_viewport().set_input_as_handled()
		panel.backlog_requested.emit()
		return

	if is_pressed(panel, event, [&"dialogue_auto"]):
		panel.get_viewport().set_input_as_handled()
		panel.auto_toggle_requested.emit()
		return
	if is_pressed(panel, event, [&"dialogue_skip"]):
		panel.get_viewport().set_input_as_handled()
		panel.skip_requested.emit()
		return

	if event is InputEventMouseButton:
		var mouse := event as InputEventMouseButton
		if mouse.button_index == MOUSE_BUTTON_LEFT and mouse.pressed:
			panel.get_viewport().set_input_as_handled()
		return

	if panel.has_choices():
		var index := digit_from_event(event)
		if index >= 0 and index < panel._choice_buttons.size():
			panel.get_viewport().set_input_as_handled()
			panel._play_choice_select_audio()
			panel.choice_selected.emit(index)
		elif is_pressed(panel, event, [&"ui_up", &"move_forward"]):
			panel.get_viewport().set_input_as_handled()
			panel._move_choice_cursor(-1)
		elif is_pressed(panel, event, [&"ui_down", &"move_back"]):
			panel.get_viewport().set_input_as_handled()
			panel._move_choice_cursor(1)
		elif panel._choice_cursor >= 0 and is_pressed(panel, event, [&"dialogue_advance", &"ui_accept"]):
			panel.get_viewport().set_input_as_handled()
			panel._play_choice_select_audio()
			panel.choice_selected.emit(panel._choice_cursor)
		return

	if event.is_action_pressed("dialogue_advance"):
		panel.get_viewport().set_input_as_handled()
		panel._request_advance()


static func is_pressed(panel: DialoguePanel, event: InputEvent, actions: Array) -> bool:
	if event is InputEventKey and (event as InputEventKey).echo:
		return false
	for action: StringName in actions:
		if not InputMap.has_action(action) or not event.is_action_pressed(action):
			continue
		if event is InputEventJoypadMotion:
			var frame := Engine.get_process_frames()
			if not Input.is_action_just_pressed(action) or frame == panel._stick_frame:
				return false
			panel._stick_frame = frame
		return true
	return false


static func digit_from_event(event: InputEvent) -> int:
	var key_event := event as InputEventKey
	if key_event == null or not key_event.pressed or key_event.echo:
		return -1
	var code := key_event.physical_keycode
	if code >= KEY_1 and code <= KEY_9:
		return int(code - KEY_1)
	return -1


static func initialize(panel: DialoguePanel) -> void:
	panel.hide()
	panel._choices_container.hide()
	panel._hint_label.hide()
	panel._remember_base_type()
	if panel._portrait.material != null:
		panel._portrait.material = panel._portrait.material.duplicate()
	panel._portrait_mood = PortraitMoodDirector.new()
	panel._portrait_mood.name = "PortraitMoodDirector"
	panel._portrait.add_child(panel._portrait_mood)
	panel._audio_choreographer = DialogueAudioChoreographer.new()
	panel._audio_choreographer.name = "DialogueAudioChoreographer"
	panel._audio_choreographer.set_silent(panel.preview_only or DisplayServer.get_name() == "headless")
	panel.add_child(panel._audio_choreographer)
	panel._stream_view = NarrativeStreamView.new()
	panel._stream_view.set_hide_empty_placeholder(true)
	panel._stream_view.visible = true
	panel._stream_view.scroll_changed.connect(panel._on_stream_scroll_changed)
	panel._content.add_child(panel._stream_view)
	panel._content.move_child(panel._stream_view, 0)
	if panel._narrative_stream != null:
		panel._stream_view.bind_stream(panel._narrative_stream)
		if not panel._active_stream_entry_id.is_empty():
			panel._stream_view.activate_entry(panel._active_stream_entry_id)
	panel._apply_type()
	panel._connect_settings()
	panel.refresh_static_text()
	MobileLayout.watch(panel, panel._on_viewport_resized)
	panel._build_choice_styles()
	panel._choices_container.add_theme_constant_override("separation", 2)
	panel._make_band_clickable()
	if MobileLayout.enabled:
		panel._build_touch_footer()
		var loc := panel.get_node_or_null(^"/root/Loc")
		if loc != null:
			loc.connect(&"locale_changed", panel._refresh_touch_footer.unbind(1))
		panel.set_text_scale(UiTextScale.current(panel))
	elif not panel.preview_only:
		panel._build_mode_bar()
	panel._warm_portrait_resources()
	panel._queue_fit()


static func set_text_scale(panel: DialoguePanel, factor: float) -> void:
	panel._remember_base_type()
	panel._text_scale = maxf(factor, 0.5)
	panel.speaker_size = UiTextScale.scaled(int(panel._base_type["speaker"]), panel._text_scale)
	panel.role_size = UiTextScale.scaled(int(panel._base_type["role"]), panel._text_scale)
	panel.title_size = UiTextScale.scaled(int(panel._base_type["title"]), panel._text_scale)
	panel.body_size = UiTextScale.scaled(int(panel._base_type["body"]), panel._text_scale)
	panel.choice_size = UiTextScale.scaled(int(panel._base_type["choice"]), panel._text_scale)
	panel.hint_size = UiTextScale.scaled(int(panel._base_type["hint"]), panel._text_scale)
	if panel._hint_label == null:
		return
	panel._apply_type()
	for button in panel._choice_buttons:
		if is_instance_valid(button):
			button.add_theme_font_size_override("font_size", panel.choice_size)
			button.custom_minimum_size = Vector2(0.0, panel._choice_min_height())
	for button: Button in panel._touch_buttons.values():
		button.add_theme_font_size_override(&"font_size", UiTextScale.scaled(22, panel._text_scale))
	panel._queue_fit()


static func update_preview_text(panel: DialoguePanel, text: String, choices: PackedStringArray) -> void:
	if not panel.preview_only or choices.size() != panel._choice_buttons.size():
		return
	var scroll := panel.get_stream_scroll()
	var position := scroll.get_v_scroll_bar().value if scroll != null else 0.0
	var changed := replace_body_text(panel, text)
	for index in choices.size():
		var label := "%d.  %s" % [index + 1, choices[index]]
		if panel._choice_buttons[index].text != label:
			panel._choice_buttons[index].text = label
			changed = true
	if changed:
		if panel._preview_scroll < 0.0 and position > 0.0:
			panel._preview_scroll = position
		panel._queue_fit()


static func replace_body_text(panel: DialoguePanel, text: String) -> bool:
	var body := panel.get_body_label()
	if body == null or body.text == text:
		return false
	var scroll := panel.get_stream_scroll()
	var position := scroll.get_v_scroll_bar().value if scroll != null else 0.0
	if panel._preview_scroll < 0.0 and position > 0.0:
		panel._preview_scroll = position
	panel._line["text"] = text
	body.text = text
	body.visible_characters = -1
	panel._reveal_progress = float(body.get_total_character_count())
	panel._reveal_state = DialoguePanel.RevealState.READY_TO_ADVANCE
	panel._revealing = false
	return true


static func notify_check_resolved(panel: DialoguePanel, result: Dictionary) -> void:
	if panel._portrait_mood != null and is_instance_valid(panel._portrait_mood):
		panel._portrait_mood.apply_check_result(result)
	if panel._audio_choreographer != null and is_instance_valid(panel._audio_choreographer):
		panel._audio_choreographer.play_check_outcome(result)


static func close_panel(panel: DialoguePanel) -> void:
	panel.hide()
	panel._body_touch = -1
	panel._line = {}
	panel._revealing = false
	panel._reveal_state = DialoguePanel.RevealState.IDLE
	panel._reveal_pause = 0.0
	panel._reveal_enter_timer = 0.0
	panel._active_stream_entry_id = ""
	if panel._stream_view != null:
		panel._stream_view.reset_on_close()
	panel.set_choices([])
	if panel._portrait_mood != null and is_instance_valid(panel._portrait_mood):
		panel._portrait_mood.clear_mood()
	if panel._audio_choreographer != null and is_instance_valid(panel._audio_choreographer):
		panel._audio_choreographer.stop_all_voices()
	panel._clear_portrait()

