class_name SettingsControlsBuilder
extends RefCounted
## Chrome construction, row builders, and explicit modal focus-grid linking
## for SettingsPanel.

const MobileLayout := preload("res://scripts/ui/mobile_layout.gd")
const HandheldStyle := preload("res://scripts/ui/handheld_style.gd")
const StoryEditorEntry := preload("res://scripts/ui/story_editor_entry.gd")
const OfflineDiagnostics := preload("res://scripts/autoload/diagnostics.gd")


static func build_chrome(panel: SettingsPanel) -> void:
	panel.theme = MenuStyle.page_theme()
	panel.add_child(MenuStyle.backdrop())
	var margin := MarginContainer.new()
	margin.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	margin.mouse_filter = Control.MOUSE_FILTER_IGNORE
	for side: String in ["left", "right", "top", "bottom"]:
		margin.add_theme_constant_override("margin_%s" % side, int(SettingsPanel.OUTER_MARGIN))
	panel.add_child(margin)
	panel._outer = margin
	var center := CenterContainer.new()
	center.mouse_filter = Control.MOUSE_FILTER_IGNORE
	margin.add_child(center)
	panel._panel = PanelContainer.new()
	panel._panel.name = "Panel"
	panel._panel.add_theme_stylebox_override(&"panel", MenuStyle.sheet_style())
	center.add_child(panel._panel)
	var column := VBoxContainer.new()
	column.add_theme_constant_override(&"separation", 12)
	panel._panel.add_child(column)
	panel._title = MenuStyle.serif_label("", MenuStyle.TITLE_SIZE, 1.0, MenuStyle.PAPER, 0.6, 3)
	panel._title.name = "Title"
	column.add_child(panel._title)
	column.add_child(MenuStyle.rule(56.0))
	panel._scroll = ScrollContainer.new()
	panel._scroll.name = "Scroll"
	panel._scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	panel._scroll.follow_focus = true
	panel._scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	column.add_child(panel._scroll)
	panel._rows = VBoxContainer.new()
	panel._rows.name = "Rows"
	panel._rows.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	panel._rows.add_theme_constant_override(&"separation", 8)
	panel._scroll.add_child(panel._rows)
	panel._status = MenuStyle.paragraph("", MenuStyle.SMALL_SIZE, 1.0, MenuStyle.MUTED)
	column.add_child(panel._status)
	var footer := HBoxContainer.new()
	column.add_child(footer)
	panel._back = MenuStyle.page_entry("", MenuStyle.BODY_SIZE, 1.0)
	panel._back.name = "Back"
	panel._back.autowrap_mode = TextServer.AUTOWRAP_OFF
	panel._back.pressed.connect(panel.close)
	footer.add_child(panel._back)
	panel._done = MenuStyle.page_entry("", MenuStyle.BODY_SIZE, 1.0)
	panel._done.name = "Done"
	panel._done.autowrap_mode = TextServer.AUTOWRAP_OFF
	panel._done.add_theme_color_override(&"font_color", MenuStyle.EMBER)
	panel._done.pressed.connect(panel._on_done_pressed)
	footer.add_child(panel._done)
	panel._done.visible = MobileLayout.enabled
	if MobileLayout.enabled:
		for button: Button in [panel._back, panel._done]:
			button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			button.alignment = HORIZONTAL_ALIGNMENT_CENTER
			HandheldStyle.apply(button, button == panel._done)


static func rebuild(panel: SettingsPanel, keep_scroll: bool = true) -> void:
	panel._rebuild_queued = false
	var focused := panel._focused_id()
	if not keep_scroll:
		panel._focus_after_rebuild = &""
	elif String(panel._focus_after_rebuild).is_empty():
		panel._focus_after_rebuild = focused
	var scroll_y := panel._scroll.scroll_vertical if keep_scroll else 0
	panel._factor = MenuStyle.menu_text_scale(panel)
	for child in panel._rows.get_children():
		panel._rows.remove_child(child)
		child.queue_free()
	panel._controls.clear()
	panel._title.text = L10n.t("settings.title")
	panel._back.text = L10n.t("menu.back")
	if panel._done != null:
		panel._done.text = L10n.t("settings.touch_confirm")

	heading(panel, "settings.section.text", true)
	choice_row(panel, &"text_size", "settings.text_size", panel._text_size_options(), panel._current(&"text_size"))
	choice_row(panel, &"text_speed", "settings.text_speed", panel._text_speed_options(), panel._current(&"text_speed"))
	choice_row(panel, &"auto_speed", "settings.auto_speed", panel._auto_speed_options(), panel._current(&"auto_speed"))
	choice_row(panel, &"skip_scope", "settings.skip_scope", panel._skip_scope_options(), panel._current(&"skip_scope"))
	clear_read_log_row(panel)
	if MobileLayout.enabled:
		authoring_rows(panel)
	heading(panel, "settings.section.sound")
	for key: StringName in [&"master", &"music", &"sfx"]:
		volume_row(panel, key)
	heading(panel, "settings.section.display")
	if not MobileLayout.enabled:
		choice_row(panel, &"ui_scale", "settings.ui_scale", panel._ui_scale_options(), panel._current(&"ui_scale"))
		choice_row(panel, &"fullscreen", "settings.fullscreen", panel._on_off_options(), panel._current(&"fullscreen"))
	choice_row(panel, &"language", "settings.language", panel._language_options(), panel._current(&"language"))
	diagnostics_rows(panel)
	heading(panel, "settings.section.controls")
	if MobileLayout.enabled:
		var touch_help := MenuStyle.paragraph(L10n.t("settings.touch_controls"), MenuStyle.BODY_SIZE, panel._factor)
		touch_help.name = "TouchControlsHelp"
		panel._rows.add_child(touch_help)
	if not MobileLayout.enabled or InputHint.device(panel) != InputHint.DEVICE_TOUCH:
		choice_row(panel, &"sprint_mode", "settings.sprint_mode", panel._sprint_mode_options(), panel._current(&"sprint_mode"))
		binding_header(panel)
		for action: StringName in panel._rebindable():
			binding_row(panel, action)
		var restore := MenuStyle.entry_button(
			L10n.t("settings.restore_bindings"), MenuStyle.BODY_SIZE, panel._factor
		)
		restore.name = "RestoreBindings"
		MenuStyle.style_form_entry(restore)
		restore.autowrap_mode = TextServer.AUTOWRAP_OFF
		restore.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
		var before_restore := Control.new()
		before_restore.custom_minimum_size = Vector2(0.0, 6.0)
		panel._rows.add_child(before_restore)
		restore.pressed.connect(panel._on_restore_pressed)
		panel._rows.add_child(restore)
		panel._controls[&"restore_bindings"] = restore
	if not MobileLayout.enabled:
		authoring_rows(panel)

	UiTextScale.apply(panel, panel._factor)
	if MobileLayout.enabled:
		MobileLayout.setup_scroll(panel._scroll)
	link_focus(panel)
	panel._refresh_status_hint()
	panel._fit()
	if MobileLayout.enabled:
		panel._scroll.set_deferred(&"scroll_vertical", scroll_y)
	if panel.visible and not String(panel._focus_after_rebuild).is_empty():
		var target := panel._focus_after_rebuild
		panel.call_deferred("focus_row", target)
	panel._focus_after_rebuild = StringName()


static func link_focus(panel: SettingsPanel) -> void:
	var grid: Array[Array] = []
	var rows: Array[StringName] = [&"text_size", &"text_speed", &"auto_speed", &"skip_scope", &"clear_read_log"]
	if MobileLayout.enabled:
		rows.append(&"story_editor")
	rows.append_array([
		&"volume_master", &"volume_music", &"volume_sfx", &"ui_scale", &"fullscreen", &"language",
		&"open_logs", &"export_diagnostics", &"sprint_mode",
	])
	for id: StringName in rows:
		var single := _focusable(panel.get_row_control(id))
		if single != null:
			grid.append([single, single])
	for action: StringName in panel._rebindable():
		var keys := _focusable(panel.get_row_control(panel._bind_id(action, &"keyboard")))
		var pad := _focusable(panel.get_row_control(panel._bind_id(action, &"gamepad")))
		if keys != null or pad != null:
			grid.append([keys, pad])
	rows.assign([&"restore_bindings"])
	if not MobileLayout.enabled:
		rows.append(&"story_editor")
	rows.append_array([&"back", &"done"])
	for id: StringName in rows:
		var single := _focusable(panel.get_row_control(id))
		if single != null:
			grid.append([single, single])
	for row in grid.size():
		var cells: Array = grid[row]
		for column in 2:
			var control := cells[column] as Control
			if control == null or (column == 1 and cells[0] == control):
				continue
			var left := control
			var right := control
			if column == 1 and cells[0] != null:
				left = cells[0] as Control
			if column == 0 and cells[1] != null:
				right = cells[1] as Control
			control.focus_neighbor_left = control.get_path_to(left)
			control.focus_neighbor_right = control.get_path_to(right)
			control.focus_neighbor_top = control.get_path_to(_grid_step(grid, row, column, -1))
			control.focus_neighbor_bottom = control.get_path_to(_grid_step(grid, row, column, 1))
	if grid.is_empty():
		return
	var first := grid[0][0] as Control
	var last := grid[grid.size() - 1][0] as Control
	first.focus_previous = first.get_path_to(last)
	last.focus_next = last.get_path_to(first)


static func _grid_step(grid: Array[Array], row: int, column: int, step: int) -> Control:
	var at := row + step
	while at >= 0 and at < grid.size():
		var cell := grid[at][column] as Control
		if cell != null:
			return cell
		at += step
	return grid[row][column] as Control


static func _focusable(control: Control) -> Control:
	if control == null or not control.visible or control.focus_mode == Control.FOCUS_NONE:
		return null
	return control


static func heading(panel: SettingsPanel, key: String, first: bool = false) -> void:
	if not first:
		var gap := Control.new()
		gap.custom_minimum_size = Vector2(0.0, 14.0)
		gap.mouse_filter = Control.MOUSE_FILTER_IGNORE
		panel._rows.add_child(gap)
	var item := MenuStyle.label(L10n.t(key), MenuStyle.BODY_SIZE, panel._factor, MenuStyle.EMBER)
	item.name = "Section_%s" % key.get_slice(".", 2)
	panel._rows.add_child(item)
	var line := MenuStyle.rule(0.0, Color(MenuStyle.PAPER, 0.14), 1.0)
	line.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	panel._rows.add_child(line)


static func row(panel: SettingsPanel, label_key: String) -> HBoxContainer:
	var hbox := HBoxContainer.new()
	hbox.add_theme_constant_override(&"separation", 16)
	panel._rows.add_child(hbox)
	var caption := MenuStyle.paragraph(
		L10n.t(label_key), MenuStyle.BODY_SIZE, panel._factor, MenuStyle.PAGE_TEXT
	)
	caption.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	caption.size_flags_stretch_ratio = 1.0
	hbox.add_child(caption)
	return hbox


static func choice_row(
	panel: SettingsPanel, id: StringName, label_key: String, options: Array, current: int
) -> void:
	var hbox := row(panel, label_key)
	var button := MenuStyle.entry_button("", MenuStyle.BODY_SIZE, panel._factor)
	button.name = String(id)
	MenuStyle.style_form_entry(button)
	button.alignment = HORIZONTAL_ALIGNMENT_CENTER
	button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	button.size_flags_stretch_ratio = 1.0
	button.set_meta(&"options", options)
	button.set_meta(&"index", clampi(current, 0, maxi(options.size() - 1, 0)))
	panel._show_choice(button)
	button.pressed.connect(panel._cycle.bind(id, 1))
	button.gui_input.connect(panel._on_choice_input.bind(id))
	hbox.add_child(button)
	panel._controls[id] = button


static func volume_row(panel: SettingsPanel, key: StringName) -> void:
	var id := StringName("volume_%s" % key)
	var hbox := row(panel, "settings.volume_%s" % key)
	var holder := HBoxContainer.new()
	holder.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	holder.add_theme_constant_override(&"separation", 12)
	hbox.add_child(holder)
	var slider := HSlider.new()
	slider.name = String(id)
	slider.min_value = 0.0
	slider.max_value = 100.0
	slider.step = 5.0
	slider.focus_mode = Control.FOCUS_ALL
	slider.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	slider.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	slider.custom_minimum_size = Vector2(120.0, 24.0)
	slider.value = float(panel._volume(key))
	MenuStyle.style_slider(slider)
	holder.add_child(slider)
	var readout := MenuStyle.label(
		"%d%%" % panel._volume(key), MenuStyle.BODY_SIZE, panel._factor, MenuStyle.PAGE_TEXT
	)
	readout.custom_minimum_size = Vector2(56.0 * panel._factor, 0.0)
	readout.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	holder.add_child(readout)
	slider.value_changed.connect(panel._on_volume_changed.bind(key, readout))
	panel._controls[id] = slider


static func binding_header(panel: SettingsPanel) -> void:
	var hbox := HBoxContainer.new()
	hbox.add_theme_constant_override(&"separation", 16)
	panel._rows.add_child(hbox)
	var spacer := MenuStyle.paragraph("", MenuStyle.SMALL_SIZE, panel._factor)
	hbox.add_child(spacer)
	for key: String in ["settings.column_keyboard", "settings.column_gamepad"]:
		var head := MenuStyle.label(L10n.t(key), MenuStyle.SMALL_SIZE, panel._factor, MenuStyle.MUTED)
		head.custom_minimum_size = Vector2(panel._binding_width(), 0.0)
		head.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		hbox.add_child(head)


static func binding_row(panel: SettingsPanel, action: StringName) -> void:
	var hbox := HBoxContainer.new()
	hbox.add_theme_constant_override(&"separation", 16)
	panel._rows.add_child(hbox)
	var caption := MenuStyle.paragraph(
		panel._action_name(action), MenuStyle.BODY_SIZE, panel._factor, MenuStyle.PAGE_TEXT
	)
	caption.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	hbox.add_child(caption)
	for device: StringName in [&"keyboard", &"gamepad"]:
		var id := panel._bind_id(action, device)
		var button := MenuStyle.entry_button(
			panel._binding_text(action, device), MenuStyle.BODY_SIZE, panel._factor
		)
		button.name = String(id)
		MenuStyle.style_form_entry(button)
		button.alignment = HORIZONTAL_ALIGNMENT_CENTER
		button.autowrap_mode = TextServer.AUTOWRAP_OFF
		button.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
		button.clip_text = true
		button.custom_minimum_size = Vector2(panel._binding_width(), 0.0)
		var settings := panel._settings()
		if settings != null and not bool(settings.call("can_rebind", action, device)):
			button.disabled = true
			button.focus_mode = Control.FOCUS_NONE
		else:
			button.pressed.connect(panel.start_capture.bind(action, device))
		hbox.add_child(button)
		panel._controls[id] = button


static func clear_read_log_row(panel: SettingsPanel) -> void:
	var button := MenuStyle.entry_button("", MenuStyle.BODY_SIZE, panel._factor)
	button.name = "ClearReadLog"
	MenuStyle.style_form_entry(button)
	button.autowrap_mode = TextServer.AUTOWRAP_OFF
	button.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	button.pressed.connect(panel._on_clear_read_log_pressed)
	button.focus_exited.connect(panel._disarm_clear_read_log)
	panel._rows.add_child(button)
	panel._controls[&"clear_read_log"] = button
	panel._refresh_clear_read_log()


static func authoring_rows(panel: SettingsPanel) -> void:
	if not StoryEditorEntry.available(panel.get_tree().root):
		return
	heading(panel, "settings.section.authoring")
	choice_row(panel, &"story_editor", "settings.story_editor", panel._on_off_options(), panel._current(&"story_editor"))
	panel._rows.add_child(MenuStyle.paragraph(
		L10n.t("settings.story_editor_note"), MenuStyle.SMALL_SIZE, panel._factor, MenuStyle.MUTED
	))


static func diagnostics_rows(panel: SettingsPanel) -> void:
	heading(panel, "settings.section.diagnostics")
	panel._rows.add_child(MenuStyle.paragraph(
		L10n.t("settings.diagnostics_note"), MenuStyle.SMALL_SIZE, panel._factor, MenuStyle.MUTED
	))
	panel._rows.add_child(MenuStyle.paragraph(
		L10n.t("settings.diagnostics_folder", {"path": ProjectSettings.globalize_path(OfflineDiagnostics.LOG_DIR)}),
		MenuStyle.SMALL_SIZE, panel._factor, MenuStyle.MUTED
	))
	if not MobileLayout.enabled:
		diagnostics_button(panel, &"open_logs", "settings.open_logs", panel._on_open_logs)
	diagnostics_button(panel, &"export_diagnostics", "settings.export_diagnostics", panel._on_export_diagnostics)


static func diagnostics_button(
	panel: SettingsPanel, id: StringName, label: String, action: Callable
) -> void:
	var button := MenuStyle.entry_button(L10n.t(label), MenuStyle.BODY_SIZE, panel._factor)
	button.name = String(id)
	MenuStyle.style_form_entry(button)
	button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	button.pressed.connect(action)
	panel._rows.add_child(button)
	panel._controls[id] = button


static func fit(panel: SettingsPanel) -> void:
	if panel._panel == null or panel._scroll == null:
		return
	var view := MobileLayout.safe_rect(panel).size
	if MobileLayout.enabled:
		MobileLayout.inset(panel._outer)
		MobileLayout.enlarge(panel._back)
		MobileLayout.enlarge(panel._done)
		for control: Control in panel._controls.values():
			MobileLayout.enlarge(control)
	var width := minf(view.x - SettingsPanel.OUTER_MARGIN * 2.0, SettingsPanel.PANEL_MAX_WIDTH * maxf(panel._factor, 1.0))
	var height := view.y - SettingsPanel.OUTER_MARGIN * 2.0
	if MobileLayout.enabled:
		width = minf(width, SettingsPanel.MOBILE_PANEL_WIDTH * maxf(panel._factor, 1.0))
		height = minf(height, view.y * 0.83)
	panel._panel.custom_minimum_size = Vector2(maxf(width, 320.0), maxf(height, 240.0))


static func refresh_status_hint(panel: SettingsPanel) -> void:
	if panel._status == null or panel.is_capturing():
		return
	panel._status.add_theme_color_override(&"font_color",
		MenuStyle.WARN if panel._story_feedback.begins_with("settings.save_failed") \
			or panel._story_feedback.begins_with("settings.locale_save_failed") \
			or panel._story_feedback == "settings.session_only_note" else MenuStyle.MUTED)
	if not panel._story_feedback.is_empty():
		panel._status.text = L10n.t(panel._story_feedback, panel._story_feedback_args)
		return
	var pad := MenuStyle.using_gamepad(panel)
	var keys := {
		"confirm": MenuStyle.key(panel, &"ui_accept"),
		"cancel": MenuStyle.key(panel, &"ui_cancel"),
	}
	var touch := MobileLayout.enabled and InputHint.device(panel) == InputHint.DEVICE_TOUCH
	panel._status.text = L10n.t("settings.hint_touch", keys) if touch else \
		L10n.t("settings.hint_pad" if pad else "settings.hint_keyboard", keys)
