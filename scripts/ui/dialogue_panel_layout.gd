class_name DialoguePanelLayout
extends RefCounted
## Two-pass content-driven band layout, notebook paper rule alignment, choice windowing,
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
	# Right-side literary reading column on desktop, leaving the left 3D world open.
	var width_ratio := clampf(0.40 * grow, 0.36, 0.50)
	var width := clampf(safe.size.x * width_ratio, 460.0, 680.0 * grow)
	width = minf(width, safe.size.x - margin * 2.0)
	var right := safe.end.x - margin
	var left := maxf(safe.position.x + margin, right - width)
	var height_ratio := minf(0.86 + maxf(grow - 1.0, 0.0) * 0.16, 0.935)
	var max_height := safe.size.y * height_ratio
	if panel._touch_footer != null:
		width = safe.size.x - margin * 2.0
		left = safe.position.x + margin
		max_height = safe.size.y * (0.72 if panel._text_scale > 1.45 else 0.56)

	if panel._layout_stage == 0:
		var retained_height := clampf(panel.size.y, panel.min_height, max_height)
		panel.offset_left = left
		panel.offset_right = left + width
		panel.offset_bottom = -foot
		panel.offset_top = -foot - retained_height
		var stage0_scroll := panel.get_stream_scroll()
		if stage0_scroll != null:
			stage0_scroll.vertical_scroll_mode = ScrollContainer.SCROLL_MODE_SHOW_NEVER
		if panel._stream_view != null:
			panel._stream_view.custom_minimum_size = Vector2.ZERO
		for row: Control in panel._choice_rows:
			row.visible = true
		var pre_plan := panel._plan_portrait(width, left, safe)
		panel._place_portrait(pre_plan)
		panel._layout_stage = 1
		panel._layout_dirty = true
		return

	var stream_h := panel._stream_view.get_content_height() if panel._stream_view != null else 0.0
	var chrome_h := _chrome_height(panel)
	var needed := chrome_h + stream_h
	var scrolling := needed > max_height + 2.0
	var stage1_scroll := panel.get_stream_scroll()
	if stage1_scroll != null:
		stage1_scroll.vertical_scroll_mode = (
			ScrollContainer.SCROLL_MODE_AUTO if scrolling else ScrollContainer.SCROLL_MODE_SHOW_NEVER
		)
	var height := max_height if scrolling else clampf(needed, panel.min_height, max_height)
	panel.offset_top = -foot - height
	var was_windowed := panel._choice_window_count > 0
	panel._choice_window_count = 0
	if scrolling and not panel._choice_buttons.is_empty():
		fit_choice_window(panel, needed, max_height, stream_h)
	elif panel._stream_view != null:
		panel._stream_view.custom_minimum_size = Vector2.ZERO
	if panel._touch_footer == null and (was_windowed or panel._choice_window_count > 0):
		panel._hint_label.text = panel._hint_text()
	var portrait_plan := panel._plan_portrait(width, left, safe)
	panel._place_portrait(portrait_plan)
	panel._layout_stage = 0
	panel._layout_dirty = false
	panel._fit_mode_bar()
	panel._refresh_touch_footer()
	rule_paper(panel)
	if panel._stream_view != null and not panel.preview_only:
		panel._stream_view.call_deferred(&"scroll_to_bottom_if_following")
	panel.layout_settled.emit()


static func _chrome_height(panel: DialoguePanel) -> float:
	var total := 0.0
	var style := panel._frame.get_theme_stylebox(&"panel")
	if style != null:
		total += style.get_margin(SIDE_TOP) + style.get_margin(SIDE_BOTTOM)
	var sep := float(panel._content.get_theme_constant(&"separation"))
	var visible_count := 0
	for child in panel._content.get_children():
		var ctrl := child as Control
		if ctrl == null or not ctrl.visible:
			continue
		visible_count += 1
		if ctrl != panel._stream_view:
			total += ctrl.get_combined_minimum_size().y
	if visible_count > 1:
		total += sep * float(visible_count - 1)
	return total


static func rule_paper(panel: DialoguePanel) -> void:
	if panel._paper == null:
		return
	var body := panel.get_body_label()
	var font: Font = body.get_theme_font(&"normal_font") if body != null else panel._dialogue_font()
	if font == null:
		return
	var sep := float(body.get_theme_constant(&"line_separation")) if body != null else 6.0
	var pitch := font.get_height(panel.body_size) + sep
	var style := panel._frame.get_theme_stylebox(&"panel")
	var fallback_top := style.get_margin(SIDE_TOP) if style != null else 12.0
	var top := (body.global_position.y - panel.global_position.y) if body != null else fallback_top
	panel._paper.set_rules(top + font.get_ascent(panel.body_size) + 3.0, pitch)


static func fit_choice_window(
	panel: DialoguePanel, needed: float, max_height: float, stream_height: float
) -> void:
	var choices_height := panel._choices_container.get_combined_minimum_size().y
	var body_floor := roundf(float(panel.body_size) * 2.2 + 24.0)
	var other := needed - choices_height - stream_height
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
	if panel._stream_view != null:
		if stream_height <= max_height - other - shown:
			panel._stream_view.custom_minimum_size = Vector2.ZERO
		else:
			panel._stream_view.custom_minimum_size = Vector2(0.0, body_floor)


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
	var scroll := panel.get_stream_scroll()
	var body_rect := scroll.get_global_rect() if scroll != null else Rect2()
	var body := panel.get_body_label()
	var speaker := panel._stream_view.get_active_group_speaker_label() if panel._stream_view != null else null
	var body_font: Font = body.get_theme_font("normal_font") if body != null else panel._dialogue_font()
	var speaker_font: Font = speaker.get_theme_font("font") if speaker != null else panel._dialogue_font()
	return {
		"viewport": panel.get_viewport_rect().size,
		"panel_rect": rect,
		"body_rect": body_rect,
		"body_content_height": panel._stream_view.get_content_height() if panel._stream_view != null else 0.0,
		"body_scrolling": panel._stream_view != null and panel._stream_view.is_scrolling(),
		"body_font_size": body.get_theme_font_size("normal_font_size") if body != null else panel.body_size,
		"speaker_font_size": speaker.get_theme_font_size("font_size") if speaker != null else panel.speaker_size,
		"choice_count": panel._choice_buttons.size(),
		"choices_windowed": panel._choice_window_count > 0,
		"choice_font_size": panel.choice_size,
		"dialogue_font": DialoguePanel.DIALOGUE_FONT.resource_path,
		"body_font_path": font_path(body_font),
		"speaker_font_path": font_path(speaker_font),
		"covers_width": rect.size.x / maxf(panel.get_viewport_rect().size.x, 1.0),
		"covers_height": rect.size.y / maxf(panel.get_viewport_rect().size.y, 1.0),
	}


static func font_path(font: Font) -> String:
	var current := font
	while current is FontVariation:
		current = (current as FontVariation).base_font
	return current.resource_path if current != null else ""
