class_name InspectionPopup
extends Control
## Lightweight floating description card for inspecting world objects and props.
##
## Unlike full character conversations (which open the right-hand `DialoguePanel`),
## clicking a prop such as a schoolbag, desk, clock, or locked door pops up a concise
## floating card anchored near the object in screen space (or bottom-center when no
## 3D anchor is supplied) and dismisses on a single click or key press.

const MobileLayout := preload("res://scripts/ui/mobile_layout.gd")

signal advance_requested
signal backlog_requested

const SERIF_FONT: FontFile = preload("res://assets/fonts/NotoSerifSC-Regular.otf")
const CARD_MAX_WIDTH := 460.0
const CARD_MIN_WIDTH := 280.0
const VIEWPORT_MARGIN := 24.0
const ANCHOR_WORLD_Y_OFFSET := 0.85
const ANCHOR_SCREEN_GAP := 24.0
const FALLBACK_BOTTOM_MARGIN := 96.0
const OFF_SCREEN_GRACE := 80.0
const TITLE_BASE_SIZE := 15
const BODY_BASE_SIZE := 18
const HINT_BASE_SIZE := 12

var _card: PanelContainer = null
var _title_label: Label = null
var _body_label: Label = null
var _hint_label: Label = null
var _current_line: Dictionary = {}
var _world_anchor: Variant = null
var _text_scale := 1.0
var _layout_dirty := true
var _last_vp_size := Vector2.ZERO
var _last_advance_frame := -1


func _ready() -> void:
	set_anchors_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_STOP
	visible = false
	_build_card()
	_connect_settings()
	refresh_static_text()


func _exit_tree() -> void:
	var settings := get_node_or_null(^"/root/Settings")
	if settings != null and settings.is_connected("setting_changed", _on_setting_changed):
		settings.disconnect("setting_changed", _on_setting_changed)


func show_line(line: Dictionary, world_anchor: Variant = null, _instant: bool = false) -> void:
	_current_line = line.duplicate()
	_world_anchor = world_anchor
	var title := String(line.get("title", "")).strip_edges()
	if title.is_empty():
		title = String(line.get("speaker_name", "")).strip_edges()
	if _title_label != null:
		_title_label.text = title
		_title_label.visible = not title.is_empty()
	if _body_label != null:
		_body_label.text = String(line.get("text", ""))
	refresh_static_text()
	_layout_dirty = true
	visible = true
	_reposition_card()
	call_deferred("_reposition_card")


func close() -> void:
	visible = false
	_current_line = {}
	_world_anchor = null
	_layout_dirty = true


func is_open() -> bool:
	return visible


func is_revealing() -> bool:
	return false


func complete_reveal() -> void:
	pass


func get_title_text() -> String:
	return _title_label.text if _title_label != null else ""


func get_body_text() -> String:
	return _body_label.text if _body_label != null else ""


func get_card_rect() -> Rect2:
	if _card == null:
		return Rect2()
	return Rect2(_card.position, _card.size)


func refresh_static_text() -> void:
	if _hint_label == null:
		return
	var hint := ""
	if DisplayServer.is_touchscreen_available() or MobileLayout.enabled:
		hint = L10n.t("ui.dialogue_touch_continue")
	else:
		var advance_key := MenuStyle.key(self, &"dialogue_advance")
		hint = "%s  [%s]" % [L10n.t("menu.continue"), advance_key]
	_hint_label.text = hint
	_layout_dirty = true


func _process(_delta: float) -> void:
	if not visible:
		return
	var vp := get_viewport_rect().size
	if _layout_dirty or vp != _last_vp_size or _world_anchor is Vector3:
		_reposition_card()


func _gui_input(event: InputEvent) -> void:
	if not visible or _is_blocked_by_modal():
		return
	if MobileLayout.is_emulated_mouse(event):
		accept_event()
		return
	if event is InputEventMouseButton:
		var mouse := event as InputEventMouseButton
		if mouse.pressed and not mouse.is_echo() and mouse.button_index == MOUSE_BUTTON_LEFT:
			accept_event()
			_emit_advance()
	elif event is InputEventScreenTouch:
		var touch := event as InputEventScreenTouch
		if touch.pressed:
			accept_event()
			_emit_advance()


func _unhandled_input(event: InputEvent) -> void:
	if not visible or _is_blocked_by_modal():
		return
	if MobileLayout.enabled and (MobileLayout.is_emulated_mouse(event) or event is InputEventScreenTouch):
		get_viewport().set_input_as_handled()
		return
	if event.is_echo():
		return
	if InputMap.has_action(&"backlog") and event.is_action_pressed(&"backlog"):
		get_viewport().set_input_as_handled()
		backlog_requested.emit()
		return
	if (
		event.is_action_pressed(&"dialogue_advance")
		or event.is_action_pressed(&"interact")
		or event.is_action_pressed(&"ui_accept")
		or (InputMap.has_action(&"cancel") and event.is_action_pressed(&"cancel"))
		or event.is_action_pressed(&"ui_cancel")
	):
		get_viewport().set_input_as_handled()
		_emit_advance()


func _emit_advance() -> void:
	var frame := Engine.get_process_frames()
	if frame == _last_advance_frame:
		return
	_last_advance_frame = frame
	advance_requested.emit()


func _is_blocked_by_modal() -> bool:
	var tree := get_tree()
	if tree != null and tree.paused:
		return true
	var parent_node := get_parent()
	if parent_node != null:
		var backlog := parent_node.get_node_or_null(^"BacklogPanel") as Control
		if backlog != null and backlog.visible:
			return true
	return false


func _build_card() -> void:
	_card = PanelContainer.new()
	_card.name = "InspectionCard"
	_card.mouse_filter = Control.MOUSE_FILTER_PASS

	var style := StyleBoxFlat.new()
	style.bg_color = Palette.PANEL
	style.border_color = Palette.ACCENT
	style.border_width_left = 3
	style.border_width_top = 1
	style.border_width_right = 1
	style.border_width_bottom = 1
	style.corner_radius_top_left = 2
	style.corner_radius_top_right = 2
	style.corner_radius_bottom_left = 2
	style.corner_radius_bottom_right = 2
	style.shadow_color = Palette.INK
	style.shadow_size = 10
	style.shadow_offset = Vector2(0, 4)
	_card.add_theme_stylebox_override("panel", style)
	add_child(_card)

	var margin := MarginContainer.new()
	margin.mouse_filter = Control.MOUSE_FILTER_PASS
	margin.add_theme_constant_override("margin_left", 18)
	margin.add_theme_constant_override("margin_right", 18)
	margin.add_theme_constant_override("margin_top", 14)
	margin.add_theme_constant_override("margin_bottom", 12)
	_card.add_child(margin)

	var vbox := VBoxContainer.new()
	vbox.mouse_filter = Control.MOUSE_FILTER_PASS
	vbox.add_theme_constant_override("separation", 8)
	margin.add_child(vbox)

	var text_scale := UiTextScale.current(self)

	_title_label = Label.new()
	_title_label.name = "TitleLabel"
	_title_label.mouse_filter = Control.MOUSE_FILTER_PASS
	_title_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_title_label.add_theme_font_override("font", SERIF_FONT)
	_title_label.add_theme_color_override("font_color", Palette.ACCENT)
	UiTextScale.set_base(_title_label, TITLE_BASE_SIZE, text_scale)
	vbox.add_child(_title_label)

	_body_label = Label.new()
	_body_label.name = "BodyLabel"
	_body_label.mouse_filter = Control.MOUSE_FILTER_PASS
	_body_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_body_label.add_theme_font_override("font", SERIF_FONT)
	_body_label.add_theme_color_override("font_color", Palette.PAPER)
	_body_label.add_theme_constant_override("line_spacing", 5)
	UiTextScale.set_base(_body_label, BODY_BASE_SIZE, text_scale)
	vbox.add_child(_body_label)

	_hint_label = Label.new()
	_hint_label.name = "HintLabel"
	_hint_label.mouse_filter = Control.MOUSE_FILTER_PASS
	_hint_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	_hint_label.add_theme_font_override("font", SERIF_FONT)
	_hint_label.add_theme_color_override("font_color", Palette.MUTED)
	UiTextScale.set_base(_hint_label, HINT_BASE_SIZE, text_scale)
	vbox.add_child(_hint_label)


func _reposition_card() -> void:
	if _card == null:
		return
	var vp := get_viewport_rect().size
	if vp.x <= 1.0 or vp.y <= 1.0:
		return
	var safe := MobileLayout.safe_rect(self)
	if safe.size.x <= 1.0 or safe.size.y <= 1.0:
		safe = Rect2(Vector2.ZERO, vp)

	if _layout_dirty or vp != _last_vp_size:
		_last_vp_size = vp
		var avail_w := maxf(120.0, safe.size.x - VIEWPORT_MARGIN * 2.0)
		var scaled_max := CARD_MAX_WIDTH * clampf(_text_scale, 1.0, 1.3)
		var max_w := minf(scaled_max, avail_w)
		var min_w := minf(CARD_MIN_WIDTH, max_w)
		_card.custom_minimum_size = Vector2(min_w, 0.0)
		_card.size = Vector2(max_w, 0.0)
		_card.reset_size()
		if _card.size.x > max_w:
			_card.size.x = max_w
		var card_min := _card.get_combined_minimum_size()
		var card_w := clampf(maxf(card_min.x, _card.size.x), min_w, max_w)
		var card_h := maxf(card_min.y, _card.size.y)
		_card.size = Vector2(card_w, card_h)
		_layout_dirty = false

	var card_size := _card.size
	var min_x := safe.position.x + VIEWPORT_MARGIN
	var max_x := maxf(min_x, safe.end.x - card_size.x - VIEWPORT_MARGIN)
	var min_y := safe.position.y + VIEWPORT_MARGIN
	var max_y := maxf(min_y, safe.end.y - card_size.y - VIEWPORT_MARGIN)

	var target_pos := Vector2(
		safe.position.x + (safe.size.x - card_size.x) * 0.5,
		safe.end.y - card_size.y - FALLBACK_BOTTOM_MARGIN
	)
	if _world_anchor is Vector3:
		var viewport := get_viewport()
		var camera := viewport.get_camera_3d() if viewport != null else null
		if camera != null:
			var anchor_3d := (_world_anchor as Vector3) + Vector3(0.0, ANCHOR_WORLD_Y_OFFSET, 0.0)
			if not camera.is_position_behind(anchor_3d):
				var projected := camera.unproject_position(anchor_3d)
				var visible_bounds := Rect2(Vector2.ZERO, vp).grow(OFF_SCREEN_GRACE)
				if visible_bounds.has_point(projected):
					var above_y := projected.y - card_size.y - ANCHOR_SCREEN_GAP
					var chosen_y := above_y if above_y >= min_y else projected.y + ANCHOR_SCREEN_GAP
					target_pos = Vector2(projected.x - card_size.x * 0.5, chosen_y)

	target_pos.x = clampf(target_pos.x, min_x, max_x)
	target_pos.y = clampf(target_pos.y, min_y, max_y)
	_card.position = target_pos


func _connect_settings() -> void:
	var settings := get_node_or_null(^"/root/Settings")
	if settings == null:
		return
	if not settings.is_connected("setting_changed", _on_setting_changed):
		settings.connect("setting_changed", _on_setting_changed)
	_on_setting_changed(&"all")


func _on_setting_changed(key: StringName) -> void:
	if key != &"all" and not UiTextScale.is_text_size_key(key):
		return
	_text_scale = UiTextScale.current(self)
	UiTextScale.apply(_card, _text_scale)
	_layout_dirty = true
	if visible:
		_reposition_card()
