class_name DialoguePanelLayout
extends RefCounted
## Two-pass band layout, notebook paper rule alignment, choice windowing,
## and layout diagnostics for DialoguePanel.

const MobileLayout := preload("res://scripts/ui/mobile_layout.gd")


static func settle_layout(panel: DialoguePanel) -> void:
	var viewport_size := panel.get_viewport_rect().size
	if viewport_size.x <= 1.0 or viewport_size.y <= 1.0:
		return
	var safe := MobileLayout.safe_rect(panel)
	if panel._preview_bounds.has_area():
		safe = safe.intersection(panel._preview_bounds)
	var margin := minf(safe.size.x * 0.022, 34.0)
	var foot := 24.0 + viewport_size.y - safe.end.y if panel._preview_bounds.has_area() else 24.0
	if panel._touch_footer != null:
		margin = MobileLayout.EDGE
		foot = viewport_size.y - safe.end.y + MobileLayout.EDGE
	var grow := maxf(panel._text_scale, 1.0)
	var has_stream := panel._stream_view != null and panel._stream_view.visible
	# Right-side persistent literary reading column: 38%-44% of screen width on desktop,
	# leaving the left 3D world open for exploration and interaction.
	var width_ratio := 0.40 * grow
	width_ratio = clampf(width_ratio, 0.36, 0.50)
	var width := clampf(safe.size.x * width_ratio, 460.0, 680.0 * grow)
	width = minf(width, safe.size.x - margin * 2.0)
	var right := safe.end.x - margin
	var left := maxf(safe.position.x + margin, right - width)
	var height_ratio := 0.89 if has_stream else 0.88
	if grow > 1.0:
		height_ratio = minf(height_ratio + (grow - 1.0) * 0.18, 0.935)
	var max_height := safe.size.y * height_ratio
	if panel._touch_footer != null:
		width = safe.size.x - margin * 2.0
		left = safe.position.x + margin
		max_height = safe.size.y * 0.84
	var portrait_plan := panel._plan_portrait(width)

	if panel._layout_stage == 0:
		var retained_height := minf(panel.size.y, max_height)
		panel.offset_left = left
		panel.offset_right = left + width
		panel.offset_bottom = -foot
		panel.offset_top = -foot - retained_height
		panel._body_label.fit_content = panel._touch_footer == null and not panel.preview_only
		panel._body_label.size_flags_vertical = (
			Control.SIZE_FILL if (has_stream and panel._body_label.fit_content)
			else Control.SIZE_EXPAND_FILL
		)
		if not panel.preview_only:
			panel._body_label.scroll_active = false
		panel._body_label.custom_minimum_size = Vector2(0.0, 0.0)
		for row: Control in panel._choice_rows:
			row.visible = true
		panel._place_portrait(portrait_plan)
		panel._fit_speaker_width(width)
		panel._layout_stage = 1
		panel._layout_dirty = true
		return

	var needed: float = panel._frame.get_combined_minimum_size().y
	var body_height := panel._body_label.get_combined_minimum_size().y
	if panel._touch_footer != null or panel.preview_only:
		var content_height := float(panel._body_label.get_content_height())
		needed += maxf(0.0, content_height - body_height)
		body_height = maxf(content_height, body_height)
	var scrolling := needed > max_height + 0.5
	var target_min := maxf(panel.min_height, safe.size.y * 0.82) if has_stream else panel.min_height
	var height := max_height if scrolling else clampf(needed, target_min, max_height)
	panel.offset_top = -foot - height
	if panel.preview_only:
		panel._body_label.scroll_active = scrolling
	if scrolling:
		panel._body_label.fit_content = false
		panel._body_label.scroll_active = true
	panel._body_label.custom_minimum_size = Vector2(0.0, 0.0)
	var was_windowed := panel._choice_window_count > 0
	panel._choice_window_count = 0
	if scrolling and not panel._choice_buttons.is_empty():
		fit_choice_window(panel, needed, max_height, body_height)
	panel._body_label.size_flags_vertical = (
		Control.SIZE_FILL if (has_stream and panel._body_label.fit_content)
		else Control.SIZE_EXPAND_FILL
	)
	if panel._touch_footer == null and (was_windowed or panel._choice_window_count > 0):
		panel._hint_label.text = panel._hint_text()
	panel._place_portrait(portrait_plan)
	panel._fit_speaker_width(width)
	panel._layout_stage = 0
	panel._layout_dirty = false
	panel._fit_mode_bar()
	panel._refresh_touch_footer()
	rule_paper(panel)
	if panel._stream_view != null and panel._stream_view.visible and not panel._stream_view.is_user_scrolled_up():
		panel._stream_view.call_deferred(&"_scroll_to_bottom")
	panel.layout_settled.emit()


static func rule_paper(panel: DialoguePanel) -> void:
	if panel._paper == null:
		return
	var font := panel._body_label.get_theme_font(&"normal_font")
	if font == null:
		return
	var pitch := font.get_height(panel.body_size) + float(panel._body_label.get_theme_constant(&"line_separation"))
	var top := panel._body_label.global_position.y - panel.global_position.y
	panel._paper.set_rules(top + font.get_ascent(panel.body_size) + 3.0, pitch)


static func fit_choice_window(
	panel: DialoguePanel, needed: float, max_height: float, body_height: float
) -> void:
	var choices_height := panel._choices_container.get_combined_minimum_size().y
	var body_floor := roundf(float(panel.body_size) * 1.45 + 10.0)
	var other := needed - choices_height - body_height
	var room := max_height - other - body_floor
	if room >= choices_height:
		return
	var heights: Array[float] = []
	for row: Control in panel._choice_rows:
		heights.append(row.get_combined_minimum_size().y)
	var gap := float(panel._choices_container.get_theme_constant(&"separation"))
	var total := heights.size()
	var start := clampi(panel._choice_window_start, 0, total - 1)
	var target := panel._choice_window_target if panel._choice_window_target >= 0 else panel._choice_cursor
	if target >= 0 and target < start:
		start = target
	var count := window_count(heights, gap, start, room)
	if target >= 0 and target >= start + count:
		start = target
		var used := heights[target]
		while start > 0 and used + gap + heights[start - 1] <= room:
			start -= 1
			used += gap + heights[start]
		count = target - start + 1
	panel._choice_window_start = start
	panel._choice_window_count = count
	var shown := 0.0
	for index in total:
		var inside := index >= start and index < start + count
		panel._choice_rows[index].visible = inside
		if inside:
			shown += heights[index] + (gap if index > start else 0.0)
	if body_height <= max_height - other - shown:
		panel._body_label.fit_content = panel._touch_footer == null
		panel._body_label.scroll_active = false
		panel._body_label.custom_minimum_size = Vector2(0.0, 0.0)
	else:
		panel._body_label.custom_minimum_size = Vector2(0.0, body_floor)


static func window_count(heights: Array[float], gap: float, start: int, room: float) -> int:
	var used := 0.0
	var count := 0
	for index in range(start, heights.size()):
		var extra := heights[index] + (gap if count > 0 else 0.0)
		if count > 0 and used + extra > room:
			break
		used += extra
		count += 1
	return maxi(count, 1)


static func get_layout_report(panel: DialoguePanel) -> Dictionary:
	var rect := panel.get_global_rect()
	var body_rect := panel._body_label.get_global_rect()
	return {
		"viewport": panel.get_viewport_rect().size,
		"panel_rect": rect,
		"body_rect": body_rect,
		"body_content_height": panel._body_label.get_content_height(),
		"body_scrolling": panel._body_label.scroll_active,
		"body_font_size": panel._body_label.get_theme_font_size("normal_font_size"),
		"speaker_font_size": panel._speaker_label.get_theme_font_size("font_size"),
		"choice_count": panel._choice_buttons.size(),
		"choices_windowed": panel._choice_window_count > 0,
		"choice_font_size": panel.choice_size,
		"dialogue_font": DialoguePanel.DIALOGUE_FONT.resource_path,
		"body_font_path": font_path(panel._body_label.get_theme_font("normal_font")),
		"speaker_font_path": font_path(panel._speaker_label.get_theme_font("font")),
		"covers_width": rect.size.x / maxf(panel.get_viewport_rect().size.x, 1.0),
		"covers_height": rect.size.y / maxf(panel.get_viewport_rect().size.y, 1.0),
	}


static func font_path(font: Font) -> String:
	var current := font
	while current is FontVariation:
		current = (current as FontVariation).base_font
	return current.resource_path if current != null else ""
