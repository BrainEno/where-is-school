class_name DialogueContinueCue
extends Control
## Disco-inspired tactile Continue / End action cue drawn at the foot of the
## dialogue reading stream when awaiting player advance (no choices active).
##
## Uses pure procedural `_draw()` geometry (a sharp double-chevron mark and
## understated editorial underline) so it introduces zero external assets and
## zero new Unicode characters into the font subset.

signal cue_pressed

enum CueMode {
	HIDDEN,
	ADVANCE,
	REVEAL_NOW,
	END_CONVERSATION,
}

const CUE_HEIGHT := 28.0
const PULSE_SPEED := 3.2

var _mode: CueMode = CueMode.HIDDEN
var _hovered: bool = false
var _phase: float = 0.0
var _label_text: String = ""
var _accent_color: Color = Palette.RED_INK


func _init() -> void:
	custom_minimum_size = Vector2(120.0, CUE_HEIGHT)
	size_flags_horizontal = Control.SIZE_EXPAND_FILL
	mouse_filter = Control.MOUSE_FILTER_STOP
	mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	visible = false


func _ready() -> void:
	mouse_entered.connect(_on_mouse_entered)
	mouse_exited.connect(_on_mouse_exited)
	set_process(false)


func set_mode(mode: CueMode, label_override: String = "", accent: Color = Palette.RED_INK) -> void:
	_mode = mode
	_accent_color = accent
	if mode == CueMode.HIDDEN:
		visible = false
		_hovered = false
		set_process(false)
		queue_redraw()
		return
	_label_text = label_override if not label_override.is_empty() else _default_label(mode)
	visible = true
	set_process(DisplayServer.get_name() != "headless")
	queue_redraw()


func get_mode() -> CueMode:
	return _mode


func get_label_text() -> String:
	return _label_text


func is_cue_active() -> bool:
	return _mode != CueMode.HIDDEN and visible


func step_pulse(delta: float) -> void:
	if _mode == CueMode.HIDDEN:
		return
	_phase = fmod(_phase + maxf(delta, 0.0) * PULSE_SPEED, TAU)
	queue_redraw()


func _process(delta: float) -> void:
	step_pulse(delta)


func _gui_input(event: InputEvent) -> void:
	if _mode == CueMode.HIDDEN:
		return
	if event is InputEventMouseButton:
		var mb := event as InputEventMouseButton
		if mb.button_index == MOUSE_BUTTON_LEFT and mb.pressed:
			cue_pressed.emit()
			accept_event()


func _on_mouse_entered() -> void:
	_hovered = true
	queue_redraw()


func _on_mouse_exited() -> void:
	_hovered = false
	queue_redraw()


func _draw() -> void:
	if _mode == CueMode.HIDDEN:
		return
	var col := Palette.RED_INK_LIT if _hovered else _accent_color
	var bob := sin(_phase) * 2.2
	var rule_y := size.y - 3.0

	# Editorial baseline rule
	var rule_alpha := 0.72 if _hovered else 0.34
	draw_line(Vector2(0.0, rule_y), Vector2(size.x, rule_y), Color(col, rule_alpha), 1.5)

	# Tactile chevron / end-square mark on the left
	var mark_x := 8.0 + (2.0 if _hovered else 0.0)
	var mid_y := size.y * 0.46
	if _mode == CueMode.END_CONVERSATION:
		var sq := Rect2(Vector2(mark_x, mid_y - 4.0), Vector2(8.0, 8.0))
		draw_rect(sq, col, true)
	else:
		var tip_x := mark_x + 7.0 + maxf(0.0, bob * 0.45)
		var pts := PackedVector2Array([
			Vector2(mark_x, mid_y - 5.0),
			Vector2(tip_x, mid_y),
			Vector2(mark_x, mid_y + 5.0),
		])
		draw_polyline(pts, col, 2.0, true)
		if _mode == CueMode.REVEAL_NOW:
			var pts2 := PackedVector2Array([
				Vector2(mark_x + 5.0, mid_y - 5.0),
				Vector2(tip_x + 5.0, mid_y),
				Vector2(mark_x + 5.0, mid_y + 5.0),
			])
			draw_polyline(pts2, Color(col, 0.7), 1.8, true)

	# Draw concise label using active theme font
	var font := get_theme_default_font()
	if font != null and not _label_text.is_empty():
		var font_size := 13
		var text_pos := Vector2(mark_x + 18.0, mid_y + 4.5)
		draw_string(font, text_pos, _label_text, HORIZONTAL_ALIGNMENT_LEFT, -1, font_size, col)


static func _default_label(mode: CueMode) -> String:
	match mode:
		CueMode.ADVANCE:
			return L10n.t("dialogue.hint.advance") if L10n.has_key("dialogue.hint.advance") else "CONTINUE"
		CueMode.REVEAL_NOW:
			return L10n.t("dialogue.hint.skip") if L10n.has_key("dialogue.hint.skip") else "REVEAL"
		CueMode.END_CONVERSATION:
			return L10n.t("dialogue.hint.end") if L10n.has_key("dialogue.hint.end") else "END"
		_:
			return ""
