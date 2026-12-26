class_name NarrativeStreamView
extends Control
## Unified scrolling history stream view inside the right-side Narrative Panel.
##
## Renders chronological NarrativeStream entries using `NarrativeEntryRenderer`
## (the exact same renderer used by the Narrative Editor Preview).
##
## Smart auto-scroll contract:
## - Automatically scrolls to the bottom when new entries arrive while the player
##   is reading at the bottom.
## - Never yanks scroll position back if the player scrolled up to read history;
##   instead reveals a lightweight "New entries" pill button that jumps to the end.
## - Preserves scroll position across choice updates, locale switches, and rebuilds.

const BOTTOM_THRESHOLD_PX := 28.0

var _stream: NarrativeStream = null
var _scroll: ScrollContainer = null
var _list: VBoxContainer = null
var _new_pill: Button = null
var _empty_label: Label = null
var _rendered_nodes: Array[Control] = []
var _rendered_ids: Dictionary = {}
var _entries_cache: Array[Dictionary] = []
var _node_by_id: Dictionary = {}
var _excluded_entry_id: String = ""
var _hide_empty_placeholder: bool = false
var _user_scrolled_up: bool = false
var _programmatic_scroll: bool = false
var _body_size: int = 18
var _speaker_size: int = 15
var _meta_size: int = 12


func _init() -> void:
	name = "NarrativeStreamView"
	size_flags_horizontal = Control.SIZE_EXPAND_FILL
	size_flags_vertical = Control.SIZE_EXPAND_FILL
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	_build_ui()


func _build_ui() -> void:
	_scroll = ScrollContainer.new()
	_scroll.name = "StreamScroll"
	_scroll.anchor_right = 1.0
	_scroll.anchor_bottom = 1.0
	_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	_scroll.vertical_scroll_mode = ScrollContainer.SCROLL_MODE_AUTO
	_scroll.follow_focus = false
	_scroll.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var vbar_init := _scroll.get_v_scroll_bar()
	if vbar_init != null:
		vbar_init.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var hbar_init := _scroll.get_h_scroll_bar()
	if hbar_init != null:
		hbar_init.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_scroll)

	_list = VBoxContainer.new()
	_list.name = "StreamList"
	_list.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_list.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_list.alignment = BoxContainer.ALIGNMENT_END
	_list.add_theme_constant_override(&"separation", 6)
	_list.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_scroll.add_child(_list)

	_empty_label = Label.new()
	_empty_label.name = "StreamEmptyLabel"
	_empty_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_empty_label.add_theme_font_override(&"font", NarrativeEntryRenderer.SERIF_FONT)
	_empty_label.add_theme_font_size_override(&"font_size", 15)
	_empty_label.add_theme_color_override(&"font_color", Palette.NOTEBOOK_MUTED)
	_empty_label.text = _t("ui.narrative_idle_empty", "The page is still blank.")
	_empty_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_list.add_child(_empty_label)

	_new_pill = Button.new()
	_new_pill.name = "NewEntriesPill"
	_new_pill.text = _t("ui.narrative_new_entries", "↓ New entries")
	_new_pill.focus_mode = Control.FOCUS_NONE
	_new_pill.visible = false
	_new_pill.anchor_left = 0.5
	_new_pill.anchor_right = 0.5
	_new_pill.anchor_top = 1.0
	_new_pill.anchor_bottom = 1.0
	_new_pill.offset_left = -74.0
	_new_pill.offset_right = 74.0
	_new_pill.offset_top = -34.0
	_new_pill.offset_bottom = -6.0
	_new_pill.add_theme_font_size_override(&"font_size", 13)
	_new_pill.add_theme_color_override(&"font_color", Palette.PAPER)
	_new_pill.add_theme_color_override(&"font_hover_color", Palette.PAGE_LIT)
	var pill_style := StyleBoxFlat.new()
	pill_style.bg_color = Palette.STREAM_NEW_PILL_BG
	pill_style.corner_radius_top_left = 12
	pill_style.corner_radius_top_right = 12
	pill_style.corner_radius_bottom_left = 12
	pill_style.corner_radius_bottom_right = 12
	pill_style.content_margin_left = 12.0
	pill_style.content_margin_right = 12.0
	pill_style.content_margin_top = 4.0
	pill_style.content_margin_bottom = 4.0
	_new_pill.add_theme_stylebox_override(&"normal", pill_style)
	_new_pill.add_theme_stylebox_override(&"hover", pill_style)
	_new_pill.add_theme_stylebox_override(&"pressed", pill_style)
	_new_pill.pressed.connect(jump_to_bottom)
	add_child(_new_pill)

	var vbar := _scroll.get_v_scroll_bar()
	if vbar != null:
		vbar.value_changed.connect(_on_scroll_value_changed)


func bind_stream(stream: NarrativeStream) -> void:
	if _stream == stream:
		return
	_disconnect_stream()
	_stream = stream
	if _stream != null:
		if not _stream.stream_cleared.is_connected(rebuild_from_stream):
			_stream.stream_cleared.connect(rebuild_from_stream)
		if not _stream.stream_restored.is_connected(_on_stream_restored):
			_stream.stream_restored.connect(_on_stream_restored)
		if not _stream.entry_appended.is_connected(append_entry):
			_stream.entry_appended.connect(append_entry)
	rebuild_from_stream()


func _exit_tree() -> void:
	_disconnect_stream()


func _disconnect_stream() -> void:
	if _stream == null:
		return
	if _stream.stream_cleared.is_connected(rebuild_from_stream):
		_stream.stream_cleared.disconnect(rebuild_from_stream)
	if _stream.stream_restored.is_connected(_on_stream_restored):
		_stream.stream_restored.disconnect(_on_stream_restored)
	if _stream.entry_appended.is_connected(append_entry):
		_stream.entry_appended.disconnect(append_entry)


func _on_stream_restored(_count: int) -> void:
	rebuild_from_stream()


func set_type_sizes(body_px: int, speaker_px: int, meta_px: int) -> void:
	var changed := (
		_body_size != body_px or _speaker_size != speaker_px or _meta_size != meta_px
	)
	_body_size = maxi(body_px, 13)
	_speaker_size = maxi(speaker_px, 12)
	_meta_size = maxi(meta_px, 10)
	if changed and not _rendered_nodes.is_empty():
		rebuild_from_stream()


func refresh_static_text() -> void:
	if _new_pill != null:
		_new_pill.text = _t("ui.narrative_new_entries", "↓ New entries")
	if _empty_label != null:
		_empty_label.text = _t("ui.narrative_idle_empty", "The page is still blank.")


func set_hide_empty_placeholder(hidden: bool) -> void:
	_hide_empty_placeholder = hidden
	if _empty_label != null and _hide_empty_placeholder:
		_empty_label.visible = false


func set_excluded_entry_id(entry_id: String) -> void:
	if _excluded_entry_id == entry_id:
		return
	_excluded_entry_id = entry_id
	rebuild_from_stream()


func has_visible_entries() -> bool:
	return get_visible_rendered_count() > 0


func get_visible_rendered_count() -> int:
	var count := 0
	for node in _rendered_nodes:
		if is_instance_valid(node) and node.visible:
			count += 1
	return count


func get_last_visible_entry() -> Dictionary:
	for i in range(_entries_cache.size() - 1, -1, -1):
		var eid := String(_entries_cache[i].get("entry_id", ""))
		if eid.is_empty() or eid != _excluded_entry_id:
			return _entries_cache[i]
	return {}


func append_entry(entry: Dictionary) -> void:
	var eid := String(entry.get("entry_id", ""))
	if not eid.is_empty() and _rendered_ids.has(eid):
		return
	var prev_entry := get_last_visible_entry()
	var is_excluded := not eid.is_empty() and eid == _excluded_entry_id
	if _empty_label != null and not is_excluded:
		_empty_label.visible = false
	var last_visible := _last_visible_node()
	if not is_excluded and last_visible != null:
		NarrativeEntryRenderer.set_current_emphasis(last_visible, false)
	var suppress := (not is_excluded) and NarrativeEntryRenderer.continues_speaker(prev_entry, entry)
	var node := NarrativeEntryRenderer.build_entry_control(
		entry, _body_size, _speaker_size, _meta_size, not is_excluded, suppress
	)
	node.visible = not is_excluded
	_list.add_child(node)
	_rendered_nodes.append(node)
	_entries_cache.append(entry)
	if not eid.is_empty():
		_rendered_ids[eid] = true
		_node_by_id[eid] = node
	if _user_scrolled_up and not is_excluded:
		_new_pill.visible = true
	elif not is_excluded:
		call_deferred(&"_scroll_to_bottom")


func rebuild_from_stream() -> void:
	var saved_scroll := _scroll.scroll_vertical if _scroll != null else 0
	var was_scrolled_up := _user_scrolled_up
	for node in _rendered_nodes:
		if is_instance_valid(node):
			_list.remove_child(node)
			node.queue_free()
	_rendered_nodes.clear()
	_rendered_ids.clear()
	_entries_cache.clear()
	_node_by_id.clear()

	if _stream == null or _stream.is_empty():
		if _empty_label != null:
			_empty_label.visible = not _hide_empty_placeholder
		_new_pill.visible = false
		_user_scrolled_up = false
		return

	var entries := _stream.get_entries()
	var last_visible_idx := -1
	for i in entries.size():
		var cid := String(entries[i].get("entry_id", ""))
		if cid.is_empty() or cid != _excluded_entry_id:
			last_visible_idx = i
	if _empty_label != null:
		_empty_label.visible = (last_visible_idx < 0) and (not _hide_empty_placeholder)
	var prev_visible: Dictionary = {}
	for i in entries.size():
		var entry := entries[i]
		var eid := String(entry.get("entry_id", ""))
		var is_excluded := not eid.is_empty() and eid == _excluded_entry_id
		var suppress := (not is_excluded) and NarrativeEntryRenderer.continues_speaker(prev_visible, entry)
		var node := NarrativeEntryRenderer.build_entry_control(
			entry, _body_size, _speaker_size, _meta_size, i == last_visible_idx, suppress
		)
		node.visible = not is_excluded
		_list.add_child(node)
		_rendered_nodes.append(node)
		_entries_cache.append(entry)
		if not eid.is_empty():
			_rendered_ids[eid] = true
			_node_by_id[eid] = node
		if not is_excluded:
			prev_visible = entry

	if was_scrolled_up:
		call_deferred(&"_restore_scroll", saved_scroll)
	else:
		call_deferred(&"_scroll_to_bottom")


func _last_visible_node() -> Control:
	for i in range(_rendered_nodes.size() - 1, -1, -1):
		var node := _rendered_nodes[i]
		if is_instance_valid(node) and node.visible:
			return node
	return null


func jump_to_bottom() -> void:
	_user_scrolled_up = false
	if _new_pill != null:
		_new_pill.visible = false
	_scroll_to_bottom()


func scroll_by_delta(delta_px: float) -> void:
	if _scroll == null:
		return
	var vbar := _scroll.get_v_scroll_bar()
	if vbar == null:
		return
	var max_scroll := maxf(0.0, vbar.max_value - vbar.page)
	var target := clampf(vbar.value + delta_px, 0.0, max_scroll)
	_programmatic_scroll = false
	_scroll.scroll_vertical = int(roundf(target))
	vbar.value = target
	_on_scroll_value_changed(target)


func scroll_up_for_test(target_scroll: int) -> void:
	if _scroll == null:
		return
	var vbar := _scroll.get_v_scroll_bar()
	if vbar == null:
		return
	_programmatic_scroll = false
	_scroll.scroll_vertical = maxi(0, target_scroll)
	vbar.value = float(_scroll.scroll_vertical)
	_on_scroll_value_changed(vbar.value)


func is_user_scrolled_up() -> bool:
	return _user_scrolled_up


func has_unread_pill() -> bool:
	return _new_pill != null and _new_pill.visible


func get_rendered_count() -> int:
	return _rendered_nodes.size()


func get_scroll_container() -> ScrollContainer:
	return _scroll


func _scroll_to_bottom() -> void:
	if _scroll == null:
		return
	var vbar := _scroll.get_v_scroll_bar()
	if vbar == null:
		return
	_programmatic_scroll = true
	var max_scroll := maxf(0.0, vbar.max_value - vbar.page)
	_scroll.scroll_vertical = int(ceilf(max_scroll))
	vbar.value = max_scroll
	_programmatic_scroll = false


func _restore_scroll(value: int) -> void:
	if _scroll == null:
		return
	var vbar := _scroll.get_v_scroll_bar()
	if vbar == null:
		return
	_programmatic_scroll = true
	var max_scroll := maxf(0.0, vbar.max_value - vbar.page)
	var clamped := clampf(float(value), 0.0, max_scroll)
	_scroll.scroll_vertical = int(clamped)
	vbar.value = clamped
	_programmatic_scroll = false


func _on_scroll_value_changed(value: float) -> void:
	if _programmatic_scroll or _scroll == null:
		return
	var vbar := _scroll.get_v_scroll_bar()
	if vbar == null:
		return
	var max_scroll := maxf(0.0, vbar.max_value - vbar.page)
	if max_scroll <= 1.0:
		_user_scrolled_up = false
		_new_pill.visible = false
		return
	var distance_from_bottom := max_scroll - value
	if distance_from_bottom > BOTTOM_THRESHOLD_PX:
		_user_scrolled_up = true
	else:
		_user_scrolled_up = false
		_new_pill.visible = false


static func _t(key: String, fallback: String) -> String:
	return L10n.t(key) if L10n.has_key(key) else fallback
