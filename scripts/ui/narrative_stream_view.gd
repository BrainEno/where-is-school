class_name NarrativeStreamView
extends Control
## Single unified scrolling narrative timeline inside the right-side Narrative Panel.
##
## Both historical entries and the currently active line render ONCE inside this view
## via `NarrativeEntryRenderer` (shared with the Narrative Editor Preview). Direct
## standalone `DialoguePanel.show_line()` calls render via a temporary ephemeral node
## without duplicating widgets or polluting `NarrativeStream`.

signal scroll_changed

const BOTTOM_THRESHOLD_PX := 28.0
const ENTRY_SLIDE_MIN := 12.0
const ENTRY_SLIDE_MAX := 22.0
const ENTRY_ANIM_MIN := 0.20
const ENTRY_ANIM_MAX := 0.28
const SCROLL_ANIM_MIN := 0.20
const SCROLL_ANIM_MAX := 0.38

var _stream: NarrativeStream = null
var _scroll: ScrollContainer = null
var _list: VBoxContainer = null
var _new_pill: Button = null
var _empty_label: Label = null
var _rendered_nodes: Array[Control] = []
var _rendered_ids: Dictionary = {}
var _entries_cache: Array[Dictionary] = []
var _node_by_id: Dictionary = {}
var _active_entry_id: String = ""
var _ephemeral_node: Control = null
var _ephemeral_entry: Dictionary = {}
var _hide_empty_placeholder: bool = false
var _user_scrolled_up: bool = false
var _programmatic_scroll: bool = false
var _pending_animated_scroll: bool = false
var _body_size: int = 24
var _speaker_size: int = 18
var _title_size: int = 18
var _meta_size: int = 13
var _body_font: Font = null
var _animate_entries: bool = true
var _scroll_tween: Tween = null
var _entry_tweens: Array[Tween] = []
var _active_filter: NarrativeStreamFilter.FilterQuery = null
var _filter_ui: Dictionary = {}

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
	var vbar := _scroll.get_v_scroll_bar()
	var hbar := _scroll.get_h_scroll_bar()
	if vbar != null:
		vbar.mouse_filter = Control.MOUSE_FILTER_IGNORE
		vbar.value_changed.connect(_on_scroll_value_changed)
		vbar.changed.connect(_on_vbar_changed)
	if hbar != null:
		hbar.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_scroll)

	_list = VBoxContainer.new()
	_list.name = "StreamList"
	_list.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_list.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_list.alignment = BoxContainer.ALIGNMENT_BEGIN
	_list.add_theme_constant_override(&"separation", 4)
	_list.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_list.sort_children.connect(func() -> void: scroll_changed.emit())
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
	_new_pill = NarrativeStreamFilter.build_new_pill(self, jump_to_bottom)
	_filter_ui = NarrativeStreamFilter.build_filter_bar(
		self, _on_filter_control_changed, _on_filter_search_changed, clear_filter
	)

func set_filter_bar_visible(shown: bool) -> void:
	NarrativeStreamFilter.set_bar_visible(_filter_ui, _scroll, _entries_cache, shown)

func is_filter_bar_visible() -> bool:
	var bar := get_filter_bar()
	return bar != null and bar.visible

func get_filter_bar() -> HBoxContainer: return _filter_ui.get("bar") as HBoxContainer
func _on_filter_control_changed(_index: int) -> void: _apply_filter_from_controls()
func _on_filter_search_changed(_new_text: String) -> void: _apply_filter_from_controls()
func _apply_filter_from_controls() -> void:
	var query := NarrativeStreamFilter.query_from_bar(_filter_ui)
	if query.is_default(): clear_filter()
	else: apply_filter(query)

func bind_stream(stream: NarrativeStream) -> void:
	if _stream == stream:
		return
	_disconnect_stream()
	_stream = stream
	if _stream != null:
		_stream.stream_cleared.connect(rebuild_from_stream)
		_stream.stream_restored.connect(_on_stream_restored)
		_stream.entry_appended.connect(append_entry)
		_stream.entry_updated.connect(_on_stream_entry_updated)
	rebuild_from_stream()

func _exit_tree() -> void:
	finish_animations()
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
	if _stream.entry_updated.is_connected(_on_stream_entry_updated):
		_stream.entry_updated.disconnect(_on_stream_entry_updated)

func _on_stream_restored(_count: int) -> void:
	rebuild_from_stream()

func _on_stream_entry_updated(_index: int, entry: Dictionary) -> void:
	var eid := String(entry.get("entry_id", ""))
	if eid.is_empty() or not _node_by_id.has(eid):
		rebuild_from_stream()
		return
	var node := _node_by_id[eid] as Control
	if not is_instance_valid(node):
		rebuild_from_stream()
		return
	for i in _entries_cache.size():
		if String(_entries_cache[i].get("entry_id", "")) == eid:
			_entries_cache[i] = entry
			break
	var body := node.find_child("EntryBody", true, false) as RichTextLabel
	if body != null:
		body.text = String(entry.get("content", ""))
	var speaker := node.find_child("EntrySpeaker", true, false) as Label
	if speaker != null:
		speaker.text = String(entry.get("speaker_display_name", speaker.text))
	var title := node.find_child("EntryTitle", true, false) as Label
	if title != null:
		title.text = String(entry.get("title", "")).strip_edges()

func set_body_font(font: Font) -> void:
	if _body_font == font:
		return
	_body_font = font
	if not _rendered_nodes.is_empty() or is_ephemeral():
		_rebuild_all()

func set_type_sizes(body_px: int, speaker_px: int, meta_px: int, title_px: int = -1) -> void:
	var t_px := maxi(title_px if title_px >= 0 else maxi(body_px - 4, 15), 13)
	var b_px := maxi(body_px, 13)
	var s_px := maxi(speaker_px, 12)
	var m_px := maxi(meta_px, 10)
	var changed := _body_size != b_px or _speaker_size != s_px or _meta_size != m_px or _title_size != t_px
	_body_size = b_px
	_speaker_size = s_px
	_meta_size = m_px
	_title_size = t_px
	if changed and (not _rendered_nodes.is_empty() or is_ephemeral()):
		_rebuild_all()

func set_animation_enabled(enabled: bool) -> void:
	_animate_entries = enabled
	if not enabled:
		finish_animations()

func refresh_static_text() -> void:
	if _new_pill != null:
		_new_pill.text = _t("ui.narrative_new_entries", "↓ New entries")
	if _empty_label != null:
		_empty_label.text = _t("ui.narrative_idle_empty", "The page is still blank.")
	NarrativeStreamFilter.refresh_bar_labels(_filter_ui)

func set_hide_empty_placeholder(hidden: bool) -> void:
	_hide_empty_placeholder = hidden
	if _empty_label != null and _hide_empty_placeholder:
		_empty_label.visible = false

func has_entry_id(entry_id: String) -> bool:
	return not entry_id.is_empty() and _node_by_id.has(entry_id) and is_instance_valid(_node_by_id[entry_id])

func activate_entry(entry_id: String) -> void:
	clear_ephemeral_entry()
	var prev_id := _active_entry_id
	_active_entry_id = entry_id
	if not prev_id.is_empty() and prev_id != entry_id and _node_by_id.has(prev_id):
		NarrativeEntryRenderer.set_current_emphasis(_node_by_id[prev_id] as Control, false)
	if not entry_id.is_empty() and _node_by_id.has(entry_id):
		NarrativeEntryRenderer.set_current_emphasis(_node_by_id[entry_id] as Control, true)
	if not entry_id.is_empty() and not _user_scrolled_up:
		_pending_animated_scroll = true
		call_deferred(&"_scroll_to_bottom", true)

func show_ephemeral_entry(entry: Dictionary) -> void:
	finish_animations()
	_kill_ephemeral_node()
	_ephemeral_entry = entry.duplicate(true)
	for node in _rendered_nodes:
		if is_instance_valid(node):
			node.visible = false
	if _empty_label != null:
		_empty_label.visible = false
	if _new_pill != null:
		_new_pill.visible = false
	_user_scrolled_up = false
	_ephemeral_node = NarrativeEntryRenderer.build_entry_control(
		_ephemeral_entry, _body_size, _speaker_size, _meta_size,
		true, false, {}, _body_font, _title_size
	)
	_list.add_child(_ephemeral_node)
	_apply_scroll(0.0, true)

func clear_ephemeral_entry() -> void:
	if _ephemeral_node == null and _ephemeral_entry.is_empty():
		return
	_kill_ephemeral_node()
	_ephemeral_entry = {}
	for node in _rendered_nodes:
		if is_instance_valid(node):
			node.visible = true
	if _empty_label != null:
		_empty_label.visible = _rendered_nodes.is_empty() and not _hide_empty_placeholder

func is_ephemeral() -> bool:
	return _ephemeral_node != null and is_instance_valid(_ephemeral_node)
func _kill_ephemeral_node() -> void:
	if _ephemeral_node != null and is_instance_valid(_ephemeral_node):
		if _ephemeral_node.get_parent() == _list:
			_list.remove_child(_ephemeral_node)
		_ephemeral_node.queue_free()
	_ephemeral_node = null
func has_visible_entries() -> bool: return get_visible_rendered_count() > 0
func get_visible_rendered_count() -> int:
	if is_ephemeral(): return 1
	var count := 0
	for node in _rendered_nodes:
		if is_instance_valid(node) and node.visible: count += 1
	return count
func get_last_visible_entry() -> Dictionary:
	return _ephemeral_entry if is_ephemeral() else (_entries_cache[-1] if not _entries_cache.is_empty() else {})
func get_active_node() -> Control:
	if is_ephemeral(): return _ephemeral_node
	if not _active_entry_id.is_empty() and _node_by_id.has(_active_entry_id) and is_instance_valid(_node_by_id[_active_entry_id]):
		return _node_by_id[_active_entry_id] as Control
	return _last_visible_node()
func get_active_body_label() -> RichTextLabel:
	var n := get_active_node()
	return n.find_child("EntryBody", true, false) as RichTextLabel if n != null else null
func get_active_speaker_label() -> Label:
	var n := get_active_node()
	return n.find_child("EntrySpeaker", true, false) as Label if n != null else null
func get_active_group_speaker_label() -> Label:
	var h := _active_speaker_group_node()
	return h.find_child("EntrySpeaker", true, false) as Label if h != null else null
func get_active_title_label() -> Label:
	var n := get_active_node()
	return n.find_child("EntryTitle", true, false) as Label if n != null else null
func get_active_speaker_group_top_y() -> float:
	var h := _active_speaker_group_node()
	return h.global_position.y if h != null and is_instance_valid(h) else NAN
func _active_speaker_group_node() -> Control:
	if is_ephemeral(): return _ephemeral_node
	var idx := _active_entry_index()
	if idx < 0: return _last_visible_node()
	while idx > 0 and NarrativeEntryRenderer.continues_speaker(_entries_cache[idx - 1], _entries_cache[idx]):
		idx -= 1
	return _rendered_nodes[idx] if idx < _rendered_nodes.size() and is_instance_valid(_rendered_nodes[idx]) else _last_visible_node()
func _active_entry_index() -> int:
	if not _active_entry_id.is_empty():
		for i in range(_entries_cache.size() - 1, -1, -1):
			if String(_entries_cache[i].get("entry_id", "")) == _active_entry_id: return i
	return _entries_cache.size() - 1

func get_content_height() -> float:
	if _list == null:
		return 0.0
	var gap := float(_list.get_theme_constant(&"separation"))
	var total := 0.0
	var visible_count := 0
	for child in _list.get_children():
		var ctrl := child as Control
		if ctrl == null or not ctrl.visible:
			continue
		var child_h := ctrl.get_combined_minimum_size().y
		var body := ctrl.find_child("EntryBody", true, false) as RichTextLabel
		if body != null:
			child_h += maxf(0.0, float(body.get_content_height()) - body.get_combined_minimum_size().y)
		total += child_h
		visible_count += 1
	return total + (gap * float(visible_count - 1) if visible_count > 1 else 0.0)

func is_scrolling() -> bool:
	return _scroll != null and get_content_height() > _scroll.size.y + 2.0

func _mount_entry_node(entry: Dictionary, prev_entry: Dictionary, is_current: bool) -> Control:
	var eid := String(entry.get("entry_id", ""))
	var suppress := NarrativeEntryRenderer.continues_speaker(prev_entry, entry)
	var node := NarrativeEntryRenderer.build_entry_control(
		entry, _body_size, _speaker_size, _meta_size,
		is_current, suppress, prev_entry, _body_font, _title_size
	)
	if is_ephemeral():
		node.visible = false
	_list.add_child(node)
	_rendered_nodes.append(node)
	_entries_cache.append(entry)
	if not eid.is_empty():
		_rendered_ids[eid] = true
		_node_by_id[eid] = node
	return node

func append_entry(entry: Dictionary) -> void:
	var eid := String(entry.get("entry_id", ""))
	if not eid.is_empty() and _rendered_ids.has(eid):
		return
	var prev_entry := _entries_cache[_entries_cache.size() - 1] if not _entries_cache.is_empty() else {}
	if _empty_label != null:
		_empty_label.visible = false
	var last_visible := _last_visible_node()
	if last_visible != null:
		NarrativeEntryRenderer.set_current_emphasis(last_visible, false)
	var node := _mount_entry_node(entry, prev_entry, true)
	if _active_filter != null and not _active_filter.is_default():
		node.visible = NarrativeStreamFilter.matches_entry(entry, _active_filter) and not is_ephemeral()
	if is_filter_bar_visible():
		NarrativeStreamFilter.refresh_bar_speakers(_filter_ui, _entries_cache)
	_apply_recency_dimming()
	if is_ephemeral():
		return
	_animate_new_node(node)
	if _user_scrolled_up:
		_new_pill.visible = true
	else:
		_pending_animated_scroll = true
		call_deferred(&"_scroll_to_bottom", true)

func rebuild_from_stream() -> void:
	finish_animations()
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
		if _empty_label != null and not is_ephemeral():
			_empty_label.visible = not _hide_empty_placeholder
		_new_pill.visible = false
		_user_scrolled_up = false
		return
	var entries := _stream.get_entries()
	if _empty_label != null:
		_empty_label.visible = false
	var active_idx := entries.size() - 1
	if not _active_entry_id.is_empty():
		for i in range(entries.size() - 1, -1, -1):
			if String(entries[i].get("entry_id", "")) == _active_entry_id:
				active_idx = i
				break
	var prev_entry: Dictionary = {}
	for i in entries.size():
		_mount_entry_node(entries[i], prev_entry, i == active_idx)
		prev_entry = entries[i]
	if is_filter_bar_visible():
		NarrativeStreamFilter.refresh_bar_speakers(_filter_ui, _entries_cache)
	if _active_filter != null and not _active_filter.is_default():
		NarrativeStreamFilter.apply_filter_to_nodes(_rendered_nodes, _entries_cache, _active_filter, is_ephemeral())
	if is_ephemeral():
		return
	if was_scrolled_up:
		call_deferred(&"_restore_scroll", saved_scroll)
	else:
		call_deferred(&"_scroll_to_bottom", false)

func _rebuild_all() -> void:
	var saved_eph := _ephemeral_entry.duplicate(true)
	var was_eph := is_ephemeral()
	rebuild_from_stream()
	if was_eph and not saved_eph.is_empty():
		show_ephemeral_entry(saved_eph)

func reset_on_close() -> void:
	finish_animations()
	clear_ephemeral_entry()
	_active_entry_id = ""
	var last := _last_visible_node()
	if last != null:
		NarrativeEntryRenderer.set_current_emphasis(last, false)
	_user_scrolled_up = false
	if _new_pill != null:
		_new_pill.visible = false

func _last_visible_node() -> Control:
	for i in range(_rendered_nodes.size() - 1, -1, -1):
		var node := _rendered_nodes[i]
		if is_instance_valid(node) and node.visible:
			return node
	return null

func jump_to_bottom() -> void:
	_cancel_scroll_tween()
	_user_scrolled_up = false
	if _new_pill != null:
		_new_pill.visible = false
	_scroll_to_bottom(true)

func scroll_to_bottom_if_following() -> void:
	if not _user_scrolled_up and not is_ephemeral():
		_scroll_to_bottom(false)

func scroll_by_delta(delta_px: float) -> void:
	var vbar := _scroll.get_v_scroll_bar() if _scroll != null else null
	if vbar == null:
		return
	_cancel_scroll_tween()
	var target := clampf(vbar.value + delta_px, 0.0, maxf(0.0, vbar.max_value - vbar.page))
	_apply_scroll(target, false)
	_on_scroll_value_changed(target)

func on_touch_scroll(value: float) -> void:
	_cancel_scroll_tween()
	_on_scroll_value_changed(value)

func scroll_up_for_test(target_scroll: int) -> void:
	if _scroll == null:
		return
	_cancel_scroll_tween()
	var target := float(maxi(0, target_scroll))
	_apply_scroll(target, false)
	_on_scroll_value_changed(target)

func is_user_scrolled_up() -> bool:
	return _user_scrolled_up

func has_unread_pill() -> bool:
	return _new_pill != null and _new_pill.visible

func get_rendered_count() -> int:
	return _rendered_nodes.size()

func apply_filter(query: NarrativeStreamFilter.FilterQuery) -> int:
	_active_filter = query
	return NarrativeStreamFilter.apply_filter_to_nodes(_rendered_nodes, _entries_cache, query, is_ephemeral())
func clear_filter() -> void:
	_active_filter = null
	NarrativeStreamFilter.reset_bar_controls(_filter_ui)
	NarrativeStreamFilter.apply_filter_to_nodes(_rendered_nodes, _entries_cache, null, is_ephemeral())
func get_active_filter() -> NarrativeStreamFilter.FilterQuery: return _active_filter
func _apply_recency_dimming() -> void:
	NarrativeStreamFilter.apply_recency_to_nodes(_rendered_nodes, _active_entry_index())

func get_scroll_container() -> ScrollContainer:
	return _scroll

func finish_animations() -> void:
	_pending_animated_scroll = false
	_cancel_scroll_tween()
	for tw in _entry_tweens:
		if tw != null and tw.is_valid():
			tw.kill()
	_entry_tweens.clear()
	for node in _rendered_nodes:
		if not is_instance_valid(node):
			continue
		var inner := node.find_child("EntryInner", false, false) as Control
		if inner != null:
			inner.modulate.a = 1.0
			var style := (node as PanelContainer).get_theme_stylebox(&"panel") as StyleBoxFlat if node is PanelContainer else null
			if style != null:
				inner.position.y = style.content_margin_top
		else:
			node.modulate.a = 1.0
	if not _user_scrolled_up and not is_ephemeral():
		_scroll_to_bottom(false)

func _should_animate() -> bool:
	return _animate_entries and DisplayServer.get_name() != "headless" and is_inside_tree()

func _animate_new_node(node: Control) -> void:
	if not _should_animate() or node == null or not is_instance_valid(node):
		return
	for i in range(_entry_tweens.size() - 1, -1, -1):
		if _entry_tweens[i] == null or not _entry_tweens[i].is_valid():
			_entry_tweens.remove_at(i)
	var body := node.find_child("EntryBody", true, false) as RichTextLabel
	var chars := body.get_total_character_count() if body != null else 24
	var et := int(node.get_meta(&"entry_type", NarrativeStream.EntryType.DIALOGUE))
	var is_calm := et in [NarrativeStream.EntryType.NARRATION, NarrativeStream.EntryType.OBSERVATION]
	var t_len := clampf(float(chars) / 140.0, 0.0, 1.0)
	var slide := lerpf(18.0 if is_calm else ENTRY_SLIDE_MIN, ENTRY_SLIDE_MAX, t_len)
	var dur := lerpf(0.26 if is_calm else ENTRY_ANIM_MIN, ENTRY_ANIM_MAX, t_len)
	var inner := node.find_child("EntryInner", false, false) as Control
	var style := (node as PanelContainer).get_theme_stylebox(&"panel") as StyleBoxFlat if node is PanelContainer else null
	if inner == null or style == null:
		node.modulate.a = 0.0
		var fade_tw := create_tween().set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)
		fade_tw.tween_property(node, "modulate:a", 1.0, dur)
		_entry_tweens.append(fade_tw)
		return
	var base_y := style.content_margin_top
	inner.modulate.a = 0.0
	inner.position.y = base_y + slide
	var tw := create_tween().set_parallel(true).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)
	tw.tween_property(inner, "modulate:a", 1.0, dur)
	tw.tween_method(func(off: float) -> void:
		if is_instance_valid(inner): inner.position.y = base_y + off, slide, 0.0, dur)
	_entry_tweens.append(tw)

func _cancel_scroll_tween() -> void:
	if _scroll_tween != null and _scroll_tween.is_valid():
		_scroll_tween.kill()
	_scroll_tween = null

func _apply_scroll(val: float, programmatic: bool) -> void:
	var vbar := _scroll.get_v_scroll_bar() if _scroll != null else null
	if vbar == null:
		return
	_programmatic_scroll = programmatic
	_scroll.scroll_vertical = int(roundf(val))
	vbar.value = val
	_programmatic_scroll = false
	scroll_changed.emit()

func _scroll_to_bottom(animated: bool = false) -> void:
	_pending_animated_scroll = false
	var vbar := _scroll.get_v_scroll_bar() if _scroll != null else null
	if vbar == null:
		return
	var start_val := vbar.value
	_cancel_scroll_tween()
	var max_scroll := maxf(0.0, vbar.max_value - vbar.page)
	var delta_px := absf(max_scroll - start_val)
	if animated and _should_animate() and delta_px > 2.0:
		var dur := clampf(0.18 + delta_px / 900.0, SCROLL_ANIM_MIN, SCROLL_ANIM_MAX)
		_scroll_tween = create_tween().set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)
		_scroll_tween.tween_method(func(t: float) -> void:
			if _user_scrolled_up:
				_cancel_scroll_tween()
				return
			var live_max := maxf(0.0, vbar.max_value - vbar.page)
			_apply_scroll(lerpf(start_val, ceilf(live_max), t), true), 0.0, 1.0, dur)
		return
	_apply_scroll(ceilf(max_scroll), true)

func _on_vbar_changed() -> void:
	if _user_scrolled_up or is_ephemeral() or _pending_animated_scroll or (_scroll_tween != null and _scroll_tween.is_valid()):
		return
	var vbar := _scroll.get_v_scroll_bar() if _scroll != null else null
	if vbar != null and maxf(0.0, vbar.max_value - vbar.page) - vbar.value > 0.5:
		_apply_scroll(ceilf(maxf(0.0, vbar.max_value - vbar.page)), true)

func _restore_scroll(value: int) -> void:
	var vbar := _scroll.get_v_scroll_bar() if _scroll != null else null
	if vbar == null:
		return
	_cancel_scroll_tween()
	_apply_scroll(clampf(float(value), 0.0, maxf(0.0, vbar.max_value - vbar.page)), true)

func _on_scroll_value_changed(value: float) -> void:
	if _programmatic_scroll or _scroll == null:
		return
	scroll_changed.emit()
	var vbar := _scroll.get_v_scroll_bar()
	if vbar == null:
		return
	var max_scroll := maxf(0.0, vbar.max_value - vbar.page)
	_user_scrolled_up = not (max_scroll <= 1.0 or max_scroll - value <= BOTTOM_THRESHOLD_PX)
	if not _user_scrolled_up:
		_new_pill.visible = false

static func _t(key: String, fallback: String) -> String: return L10n.t(key) if L10n.has_key(key) else fallback
