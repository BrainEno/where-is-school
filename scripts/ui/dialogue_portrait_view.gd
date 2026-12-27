class_name DialoguePortraitView
extends RefCounted
## Identity portrait resolution, outer-left placement, speaker-switch crossfade,
## and diagnostics for DialoguePanel.

const PORTRAIT_GAP_PX := 8.0
const PORTRAIT_PAD_Y := 12.0
const PORTRAIT_FADE_SEC := 0.16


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

	var entry_type := NarrativeStream.classify_line(line)
	if entry_type != NarrativeStream.EntryType.DIALOGUE:
		return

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


static func plan_portrait(
	panel: DialoguePanel,
	band_width: float,
	band_left: float,
	safe_rect: Rect2
) -> Dictionary:
	if panel._portrait_texture == null or panel._portrait_profile == null:
		return {}
	var texture_size := panel._portrait_texture.get_size()
	if texture_size.x < 1.0 or texture_size.y < 1.0:
		return {}
	var available_left := band_left - safe_rect.position.x - PORTRAIT_GAP_PX
	if panel._touch_footer != null:
		available_left = 0.0
	if available_left < panel.portrait_min_width:
		_mark_no_room(panel, available_left, band_width)
		return {}
	var style := panel._frame.get_theme_stylebox(&"panel")
	var column_left := style.get_margin(SIDE_LEFT) if style != null else 0.0
	var column_right := style.get_margin(SIDE_RIGHT) if style != null else 0.0
	var column := maxf(band_width - column_left - column_right, 1.0)
	var viewport_size := panel.get_viewport_rect().size
	var target_height := clampf(viewport_size.y * 0.125, 76.0, 168.0)
	var width := target_height * texture_size.x / texture_size.y
	var max_width := minf(
		column * panel.portrait_max_column_ratio,
		minf(viewport_size.x * 0.10, available_left)
	)
	if width > max_width:
		target_height *= max_width / width
		width = max_width
	if width < panel.portrait_min_width:
		_mark_no_room(panel, width, band_width)
		return {}
	if panel._portrait_status == "no_room":
		panel._portrait_status = "ok"
		panel._portrait_message = ""
	var x := -width - PORTRAIT_GAP_PX
	var y := _aligned_y(panel, target_height)
	return {"rect": Rect2(x, y, width, target_height)}


static func _mark_no_room(panel: DialoguePanel, available: float, band_width: float) -> void:
	if panel._portrait_status != "no_room":
		panel._portrait_status = "no_room"
		panel._portrait_message = (
			"Character '%s': only %.0f px beside the %.0f px band are left for the portrait; it is not shown."
			% [String(panel._portrait_profile.character_id), maxf(available, 0.0), band_width]
		)
		warn_portrait(panel, panel._portrait_message)


static func _aligned_y(panel: DialoguePanel, portrait_height: float) -> float:
	var max_y := maxf(PORTRAIT_PAD_Y, panel.size.y - portrait_height - PORTRAIT_PAD_Y)
	if panel._stream_view == null:
		return PORTRAIT_PAD_Y
	var group_top_global := panel._stream_view.get_active_speaker_group_top_y()
	if is_nan(group_top_global):
		return PORTRAIT_PAD_Y
	var local_y := group_top_global - panel.global_position.y
	return clampf(local_y, PORTRAIT_PAD_Y, max_y)


static func reposition_portrait(panel: DialoguePanel) -> void:
	if panel._portrait == null or not panel._portrait.visible:
		return
	panel._portrait.position.y = _aligned_y(panel, panel._portrait.size.y)


static func _ensure_ghost(panel: DialoguePanel) -> TextureRect:
	if panel._portrait_ghost != null and is_instance_valid(panel._portrait_ghost):
		return panel._portrait_ghost
	var ghost := TextureRect.new()
	ghost.name = "PortraitGhost"
	ghost.visible = false
	ghost.mouse_filter = Control.MOUSE_FILTER_IGNORE
	ghost.texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS
	ghost.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	ghost.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_COVERED
	if panel._portrait != null and panel._portrait.material != null:
		ghost.material = panel._portrait.material.duplicate()
	panel.add_child(ghost)
	if panel._portrait != null:
		panel.move_child(ghost, panel._portrait.get_index())
	panel._portrait_ghost = ghost
	return ghost


static func _fade_out_ghost(panel: DialoguePanel) -> void:
	if panel._portrait == null or not panel._portrait.visible or panel._portrait.texture == null:
		return
	var ghost := _ensure_ghost(panel)
	_kill_ghost_tween(panel)
	ghost.texture = panel._portrait.texture
	ghost.position = panel._portrait.position
	ghost.size = panel._portrait.size
	ghost.modulate.a = panel._portrait.modulate.a
	var src_fade := panel._portrait.material as ShaderMaterial
	var dst_fade := ghost.material as ShaderMaterial
	if src_fade != null and dst_fade != null:
		dst_fade.set_shader_parameter("fade_left", src_fade.get_shader_parameter("fade_left"))
		dst_fade.set_shader_parameter("fade_right", src_fade.get_shader_parameter("fade_right"))
		dst_fade.set_shader_parameter("fade_top", src_fade.get_shader_parameter("fade_top"))
	ghost.visible = true
	panel._portrait_ghost_tween = panel.create_tween().set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)
	panel._portrait_ghost_tween.tween_property(ghost, "modulate:a", 0.0, 0.14)
	panel._portrait_ghost_tween.tween_callback(func() -> void:
		if is_instance_valid(ghost):
			ghost.visible = false
			ghost.texture = null
			ghost.modulate.a = 1.0)


static func place_portrait(panel: DialoguePanel, plan: Dictionary) -> void:
	var animate := DisplayServer.get_name() != "headless" and not panel.instant_reveal and panel.is_inside_tree()
	if plan.is_empty():
		if animate and panel._portrait.visible and panel._portrait.texture != null:
			_fade_out_ghost(panel)
		else:
			_kill_ghost_tween(panel)
			if panel._portrait_ghost != null and is_instance_valid(panel._portrait_ghost):
				panel._portrait_ghost.visible = false
				panel._portrait_ghost.texture = null
		_kill_portrait_tween(panel)
		panel._portrait.visible = false
		panel._portrait.texture = null
		panel._portrait.modulate.a = 1.0
		panel._portrait_shown_speaker = ""
		return
	var rect: Rect2 = plan["rect"]
	var had_portrait := panel._portrait.visible and panel._portrait.texture != null and not panel._portrait_shown_speaker.is_empty()
	var switching := panel._portrait_shown_speaker != panel._portrait_speaker or not panel._portrait.visible
	if switching and animate and had_portrait:
		_fade_out_ghost(panel)
	panel._portrait.texture = panel._portrait_texture
	panel._portrait.size = rect.size
	var fade := panel._portrait.material as ShaderMaterial
	if fade != null:
		fade.set_shader_parameter("fade_left", panel.portrait_inner_fade)
		fade.set_shader_parameter("fade_right", 0.0)
		fade.set_shader_parameter("fade_top", panel.portrait_top_fade)
	panel._portrait.visible = true
	if switching:
		panel._portrait_shown_speaker = panel._portrait_speaker
		_kill_portrait_tween(panel)
		if animate:
			panel._portrait.modulate.a = 0.0
			panel._portrait.position = Vector2(rect.position.x, rect.position.y + 6.0)
			panel._portrait_tween = panel.create_tween().set_parallel(true).set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)
			var delay := 0.04 if had_portrait else 0.0
			panel._portrait_tween.tween_property(panel._portrait, "modulate:a", 1.0, 0.22).set_delay(delay)
			panel._portrait_tween.tween_property(panel._portrait, "position:y", rect.position.y, 0.22).set_delay(delay)
		else:
			panel._portrait.position = rect.position
			panel._portrait.modulate.a = 1.0
	else:
		panel._portrait.position.x = rect.position.x
		if panel._portrait_tween == null or not panel._portrait_tween.is_valid():
			panel._portrait.position.y = rect.position.y


static func finish_portrait_animation(panel: DialoguePanel) -> void:
	_kill_portrait_tween(panel)
	_kill_ghost_tween(panel)
	if panel._portrait_ghost != null and is_instance_valid(panel._portrait_ghost):
		panel._portrait_ghost.visible = false
		panel._portrait_ghost.texture = null
		panel._portrait_ghost.modulate.a = 1.0
	if panel._portrait != null and panel._portrait.visible:
		panel._portrait.modulate.a = 1.0
		panel._portrait.position.y = _aligned_y(panel, panel._portrait.size.y)


static func _kill_portrait_tween(panel: DialoguePanel) -> void:
	if panel._portrait_tween != null and panel._portrait_tween.is_valid():
		panel._portrait_tween.kill()
	panel._portrait_tween = null


static func _kill_ghost_tween(panel: DialoguePanel) -> void:
	if panel._portrait_ghost_tween != null and panel._portrait_ghost_tween.is_valid():
		panel._portrait_ghost_tween.kill()
	panel._portrait_ghost_tween = null


static func clear_portrait(panel: DialoguePanel) -> void:
	panel._portrait_texture = null
	panel._portrait_profile = null
	panel._portrait_status = "none"
	panel._portrait_message = ""
	panel._portrait_speaker = ""
	panel._portrait_source_size = Vector2.ZERO
	finish_portrait_animation(panel)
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
		"slot_width": panel._portrait.size.x if shown else 0.0,
		"source_size": panel._portrait_source_size,
		"mouse_filter": panel._portrait.mouse_filter if panel._portrait != null else -1,
	}


static func warn_portrait(panel: DialoguePanel, message: String) -> void:
	if message.is_empty() or panel._portrait_warned.has(message):
		return
	panel._portrait_warned[message] = true
	push_warning("DialoguePanel portrait: %s" % message)
