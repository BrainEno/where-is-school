class_name DialoguePortraitView
extends RefCounted
## Identity portrait resolution, layout planning, placement, and diagnostics
## for DialoguePanel.


static func warm_portrait_resources(panel: DialoguePanel) -> void:
	var directory := CharacterDirectory.load_cached()
	for character_id: StringName in directory.get_ids():
		var profile := directory.get_profile(character_id)
		if profile != null and profile.has_portrait():
			panel._portrait_resolution_cache[profile.get_instance_id()] = profile.resolve_portrait()


static func resolve_profile_portrait(panel: DialoguePanel, profile: CharacterProfile) -> Dictionary:
	var profile_id := profile.get_instance_id()
	if panel._portrait_resolution_cache.has(profile_id):
		var cached: Dictionary = panel._portrait_resolution_cache[profile_id]
		return cached
	return profile.resolve_portrait()


static func resolve_portrait(panel: DialoguePanel, line: Dictionary) -> void:
	panel._portrait_texture = null
	panel._portrait_profile = null
	panel._portrait_status = "none"
	panel._portrait_message = ""
	panel._portrait_source_size = Vector2.ZERO
	panel._portrait_speaker = String(line.get("speaker_id", ""))

	var profile := portrait_profile_for(line)
	if profile == null:
		return
	var resolved := resolve_profile_portrait(panel, profile)
	panel._portrait_status = String(resolved.get("status", "none"))
	panel._portrait_message = String(resolved.get("message", ""))
	panel._portrait_source_size = resolved.get("source_size", Vector2.ZERO)
	if panel._portrait_status == "ok":
		panel._portrait_texture = resolved.get("texture", null)
		panel._portrait_profile = profile
	elif panel._portrait_status != "none":
		warn_portrait(panel, panel._portrait_message)


static func portrait_profile_for(line: Dictionary) -> CharacterProfile:
	var injected: Variant = line.get("portrait_profile", null)
	if injected is CharacterProfile:
		return injected as CharacterProfile
	var speaker_id := StringName(String(line.get("speaker_id", "")))
	if speaker_id == &"":
		return null
	return CharacterDirectory.load_cached().get_profile(speaker_id)


static func plan_portrait(panel: DialoguePanel, band_width: float) -> Dictionary:
	if panel._portrait_texture == null or panel._portrait_profile == null:
		return {}
	var texture_size := panel._portrait_texture.get_size()
	if texture_size.x < 1.0 or texture_size.y < 1.0:
		return {}
	var style := panel._frame.get_theme_stylebox(&"panel")
	var column_left := style.get_margin(SIDE_LEFT) if style != null else 0.0
	var column := band_width - column_left - (style.get_margin(SIDE_RIGHT) if style != null else 0.0)
	var row_bottom := header_row_top(panel, style) + panel._header_row.get_combined_minimum_size().y
	var overhang := minf(panel.portrait_overhang_max, maxf(-panel._wash.offset_top, 0.0))
	var height := clampf(
		panel.get_viewport_rect().size.y * panel.portrait_screen_ratio, row_bottom, row_bottom + overhang
	)
	var width := height * texture_size.x / texture_size.y
	var max_width := column * panel.portrait_max_column_ratio
	if width > max_width:
		height *= max_width / width
		width = max_width
	if width < panel.portrait_min_width:
		if panel._portrait_status != "no_room":
			panel._portrait_status = "no_room"
			panel._portrait_message = (
				"Character '%s': only %.0f px of the %.0f px band are left for the portrait; it is not shown."
				% [String(panel._portrait_profile.character_id), maxf(width, 0.0), band_width]
			)
			warn_portrait(panel, panel._portrait_message)
		return {}
	if panel._portrait_status == "no_room":
		panel._portrait_status = "ok"
		panel._portrait_message = ""
	return {"rect": Rect2(column_left, row_bottom - height, width, height)}


static func fit_speaker_width(panel: DialoguePanel, band_width: float) -> void:
	var font := panel._speaker_label.get_theme_font(&"font")
	var text := panel._speaker_label.text.to_upper()
	var natural := 0.0
	if font != null and not text.is_empty():
		natural = ceilf(font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, panel.speaker_size).x)
		natural += 2.0
	var style := panel._frame.get_theme_stylebox(&"panel")
	var room := band_width
	if style != null:
		room -= style.get_margin(SIDE_LEFT) + style.get_margin(SIDE_RIGHT)
	var gap := float(panel._header_row.get_theme_constant(&"separation"))
	for child in panel._header_row.get_children():
		var control := child as Control
		if control != null and control != panel._speaker_label and control.visible:
			room -= control.get_combined_minimum_size().x + gap
	panel._speaker_label.custom_minimum_size.x = clampf(natural, 0.0, maxf(floorf(room) - 2.0, 0.0))


static func header_row_top(panel: DialoguePanel, style: StyleBox) -> float:
	var top := style.get_margin(SIDE_TOP) if style != null else 0.0
	var gap := float(panel._content.get_theme_constant(&"separation"))
	for child in panel._content.get_children():
		if child == panel._header_row:
			break
		var control := child as Control
		if control != null and control.visible:
			top += control.get_combined_minimum_size().y + gap
	return top


static func place_portrait(panel: DialoguePanel, plan: Dictionary) -> void:
	if plan.is_empty():
		panel._portrait.visible = false
		panel._portrait.texture = null
		panel._portrait_slot.visible = false
		panel._portrait_slot.custom_minimum_size = Vector2.ZERO
		return
	var rect: Rect2 = plan["rect"]
	panel._portrait.texture = panel._portrait_texture
	panel._portrait.position = rect.position
	panel._portrait.size = rect.size
	panel._portrait_slot.custom_minimum_size = Vector2(ceilf(rect.size.x), 0.0)
	panel._portrait_slot.visible = true
	var fade := panel._portrait.material as ShaderMaterial
	if fade != null:
		fade.set_shader_parameter("fade_left", 0.0)
		fade.set_shader_parameter("fade_right", panel.portrait_inner_fade)
		fade.set_shader_parameter("fade_top", panel.portrait_top_fade)
	panel._portrait.visible = true


static func clear_portrait(panel: DialoguePanel) -> void:
	panel._portrait_texture = null
	panel._portrait_profile = null
	panel._portrait_status = "none"
	panel._portrait_message = ""
	panel._portrait_speaker = ""
	panel._portrait_source_size = Vector2.ZERO
	if panel._portrait != null:
		place_portrait(panel, {})


static func get_portrait_report(panel: DialoguePanel) -> Dictionary:
	var shown := panel._portrait != null and panel._portrait.visible and panel.visible
	return {
		"status": panel._portrait_status,
		"message": panel._portrait_message,
		"speaker_id": panel._portrait_speaker,
		"visible": shown,
		"rect": panel._portrait.get_global_rect() if shown else Rect2(),
		"side": "left" if shown else "",
		"slot_width": panel._portrait_slot.custom_minimum_size.x if shown else 0.0,
		"source_size": panel._portrait_source_size,
		"mouse_filter": panel._portrait.mouse_filter if panel._portrait != null else -1,
	}


static func warn_portrait(panel: DialoguePanel, message: String) -> void:
	if message.is_empty() or panel._portrait_warned.has(message):
		return
	panel._portrait_warned[message] = true
	push_warning("DialoguePanel portrait: %s" % message)
