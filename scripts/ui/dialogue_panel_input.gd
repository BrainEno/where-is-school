class_name DialoguePanelInput
extends RefCounted
## Input routing (mouse, touch drag, keyboard, gamepad) and line/author presentation
## helpers for DialoguePanel.

const MobileLayout := preload("res://scripts/ui/mobile_layout.gd")


static func show_line(panel: DialoguePanel, line: Dictionary, keep_state: bool = false) -> void:
	var was_complete := not panel._revealing
	panel._line = line
	panel.show()
	panel._move_to_front()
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
	var safe := MobileLayout.safe_rect(panel)
	if panel._preview_bounds.has_area():
		safe = safe.intersection(panel._preview_bounds)
	panel._place_portrait(panel._plan_portrait(maxf(panel.size.x, 460.0), panel.offset_left, safe))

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
	if body != null:
		if keep_state and was_complete:
			body.visible_characters = -1
			panel._reveal_progress = float(body.text.length())
			panel._revealing = false
		elif panel.instant_reveal:
			body.visible_characters = -1
			panel._reveal_progress = float(body.text.length())
			panel._revealing = false
		else:
			body.visible_characters = 0
			panel._reveal_progress = 0.0
			panel._revealing = body.text.length() > 0
	else:
		panel._reveal_progress = 0.0
		panel._revealing = false

	panel.refresh_static_text()
	panel._update_hint_visibility()
	panel._queue_fit()


static func set_author_controls(
	panel: DialoguePanel,
	edit_line: Callable,
	edit_choice: Callable,
	caption: String,
	edit_choice_text: Callable,
	text_caption: String,
) -> void:
	if edit_line.is_valid() == panel._edit_line.is_valid():
		return
	if edit_line.is_valid():
		panel._play_process_mode = panel.process_mode
		panel.process_mode = Node.PROCESS_MODE_ALWAYS
	else:
		panel.process_mode = panel._play_process_mode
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
			panel.choice_selected.emit(index)
		elif is_pressed(panel, event, [&"ui_up", &"move_forward"]):
			panel.get_viewport().set_input_as_handled()
			panel._move_choice_cursor(-1)
		elif is_pressed(panel, event, [&"ui_down", &"move_back"]):
			panel.get_viewport().set_input_as_handled()
			panel._move_choice_cursor(1)
		elif panel._choice_cursor >= 0 and is_pressed(panel, event, [&"dialogue_advance", &"ui_accept"]):
			panel.get_viewport().set_input_as_handled()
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
	panel._reveal_progress = float(text.length())
	panel._revealing = false
	return true
