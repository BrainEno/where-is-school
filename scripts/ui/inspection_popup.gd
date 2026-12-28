class_name InspectionPopup
extends Control
## Lightweight floating description card for inspecting world objects and props.
##
## Unlike full character conversations (which open the right-hand `DialoguePanel`),
## clicking a prop such as a schoolbag, desk, clock, or locked door pops up a concise
## floating card anchored near the object in screen space (or bottom-center when no
## 3D anchor is supplied) and dismisses on a single click or key press.

signal advance_requested

const SERIF_FONT: FontFile = preload("res://assets/fonts/NotoSerifSC-Regular.otf")
const CARD_MAX_WIDTH := 460.0
const CARD_MIN_WIDTH := 280.0
const VIEWPORT_MARGIN := 24.0
const ANCHOR_WORLD_Y_OFFSET := 0.85
const ANCHOR_SCREEN_GAP := 24.0
const FALLBACK_BOTTOM_MARGIN := 96.0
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


func _ready() -> void:
	set_anchors_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_STOP
	visible = false
	_build_card()
	_connect_settings()
	refresh_static_text()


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
	visible = true
	_reposition_card()
	call_deferred("_reposition_card")


func close() -> void:
	visible = false
	_current_line = {}
	_world_anchor = null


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


func refresh_static_text() -> void:
	if _hint_label == null:
		return
	var hint := ""
	if DisplayServer.is_touchscreen_available():
		hint = L10n.t("ui.dialogue_touch_continue")
	else:
		var advance_key := MenuStyle.key(self, &"dialogue_advance")
		hint = "%s  [%s]" % [L10n.t("menu.continue"), advance_key]
	_hint_label.text = hint


func _process(_delta: float) -> void:
	if visible:
		_reposition_card()


func _gui_input(event: InputEvent) -> void:
	if not visible:
		return
	if event is InputEventMouseButton:
		var mouse := event as InputEventMouseButton
		if mouse.pressed and mouse.button_index == MOUSE_BUTTON_LEFT:
			accept_event()
			advance_requested.emit()
	elif event is InputEventScreenTouch:
		var touch := event as InputEventScreenTouch
		if touch.pressed:
			accept_event()
			advance_requested.emit()


func _unhandled_input(event: InputEvent) -> void:
	if not visible:
		return
	if (
		event.is_action_pressed(&"dialogue_advance")
		or event.is_action_pressed(&"interact")
		or event.is_action_pressed(&"ui_accept")
		or event.is_action_pressed(&"ui_cancel")
	):
		get_viewport().set_input_as_handled()
		advance_requested.emit()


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
	var max_w := minf(CARD_MAX_WIDTH, maxf(CARD_MIN_WIDTH, vp.x - VIEWPORT_MARGIN * 2.0))
	_card.custom_minimum_size = Vector2(minf(CARD_MIN_WIDTH, max_w), 0.0)
	_card.size = Vector2(max_w, 0.0)
	_card.reset_size()
	if _card.size.x > max_w:
		_card.size.x = max_w
	var card_size := _card.get_combined_minimum_size()
	card_size.x = clampf(maxf(card_size.x, _card.size.x), minf(CARD_MIN_WIDTH, max_w), max_w)
	_card.size = Vector2(card_size.x, card_size.y)

	var target_pos := Vector2(
		(vp.x - card_size.x) * 0.5,
		vp.y - card_size.y - FALLBACK_BOTTOM_MARGIN
	)
	if _world_anchor is Vector3:
		var viewport := get_viewport()
		var camera := viewport.get_camera_3d() if viewport != null else null
		if camera != null:
			var anchor_3d := (_world_anchor as Vector3) + Vector3(0.0, ANCHOR_WORLD_Y_OFFSET, 0.0)
			if not camera.is_position_behind(anchor_3d):
				var projected := camera.unproject_position(anchor_3d)
				var above_y := projected.y - card_size.y - ANCHOR_SCREEN_GAP
				var chosen_y := above_y if above_y >= VIEWPORT_MARGIN else projected.y + ANCHOR_SCREEN_GAP
				target_pos = Vector2(projected.x - card_size.x * 0.5, chosen_y)

	target_pos.x = clampf(target_pos.x, VIEWPORT_MARGIN, maxf(VIEWPORT_MARGIN, vp.x - card_size.x - VIEWPORT_MARGIN))
	target_pos.y = clampf(target_pos.y, VIEWPORT_MARGIN, maxf(VIEWPORT_MARGIN, vp.y - card_size.y - VIEWPORT_MARGIN))
	_card.position = target_pos


func _connect_settings() -> void:
	var settings := get_node_or_null(^"/root/Settings")
	if settings == null:
		return
	if not settings.is_connected("setting_changed", _on_setting_changed):
		settings.connect("setting_changed", _on_setting_changed)
	_on_setting_changed(&"all")


func _on_setting_changed(key: StringName) -> void:
	if key != &"all" and key != &"text_scale":
		return
	var settings := get_node_or_null(^"/root/Settings")
	if settings == null or not settings.has_method("get_text_scale"):
		return
	_text_scale = float(settings.call("get_text_scale"))
	UiTextScale.apply(_card, _text_scale)
	if visible:
		_reposition_card()
