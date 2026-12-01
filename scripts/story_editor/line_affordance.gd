extends Control
## The unpaused layer of the live story editor (#395): while the mode is on and the
## game is running, 「编辑」 stands on the presented line, a 「+」 after every visible
## option, and a small chip marks the mode - each control one click from the edit it
## names. The live editor owns this layer (a player's package never loads it), asks
## for it to stand up or down every closed frame, and takes the presses back as
## signals; the dialogue panel only reports where its rows are.
##
## This Control is a transparent full-rect band on the editor's CanvasLayer: it never
## eats the game's own input (mouse_filter IGNORE), only its own buttons react. All
## coordinates are canvas-space, the same assumption the paused toolbar fits itself to.

## 「编辑」 on the presented line.
signal line_edit_requested
## 「+」 after the option with this id, asking for the next round under it.
signal round_edit_requested(id: String)

const KeyboardArea := preload("res://scripts/story_editor/keyboard_area.gd")
const MobileLayout := preload("res://scripts/ui/mobile_layout.gd")

## What the layer may show this frame: `&"hidden"` (paused, editing, or no live
## editor), `&"chip"` (the mode is on but no dialogue is addressable), `&"on_line"`
## (the line and its options are on screen and the controls belong on them).
const HIDDEN := &"hidden"
const CHIP := &"chip"
const ON_LINE := &"on_line"

var _chip: Label
var _line: Button
var _rounds: Dictionary[String, Button] = {}


func _ready() -> void:
	set_anchors_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	_chip = Label.new()
	_chip.name = "ModeChip"
	_chip.text = "剧情编辑 · F9"
	_chip.add_theme_color_override(&"font_color", MenuStyle.ACCENT)
	_chip.add_theme_color_override(&"font_outline_color", Color(0.08, 0.07, 0.1, 0.9))
	_chip.add_theme_constant_override(&"outline_size", 4)
	_chip.add_theme_font_size_override(&"font_size", 15)
	_chip.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_chip.hide()
	add_child(_chip)
	_line = _make_button("LineAffordance", "编辑", "编辑当前对白")
	_line.pressed.connect(func() -> void: line_edit_requested.emit())


## Stands the layer up or down for this frame. `panel` is the dialogue panel the
## controls would sit on (its body label and its reported choice rows); the layer
## hands back only button presses, never reaching into how the panel works.
func refresh(panel: DialoguePanel, shown: StringName) -> void:
	_chip.hide()
	_line.hide()
	for button in _rounds.values():
		button.hide()
	if shown == HIDDEN:
		return
	var area := KeyboardArea.usable_rect(self, false)
	var chip_size := _chip.get_combined_minimum_size()
	_chip.size = chip_size
	_chip.position = Vector2(area.end.x - chip_size.x, area.position.y)
	_chip.show()
	if shown != ON_LINE or panel == null:
		return
	_fit_line(panel, area)
	_fit_rounds(panel, area)


func _fit_line(panel: DialoguePanel, area: Rect2) -> void:
	var body := panel.get_body_label()
	if body == null or not body.is_visible_in_tree():
		return
	var size := _line.get_combined_minimum_size()
	_line.size = size
	var rect := body.get_global_rect()
	_line.position = Vector2(
		clampf(rect.end.x - size.x, area.position.x, maxf(area.position.x, area.end.x - size.x)),
		clampf(rect.position.y, area.position.y, maxf(area.position.y, area.end.y - size.y))
	)
	_line.show()


func _fit_rounds(panel: DialoguePanel, area: Rect2) -> void:
	var seen: Dictionary = {}
	for target in panel.presented_choices():
		var id := String(target["id"])
		seen[id] = true
		var button := _rounds.get(id) as Button
		if button == null:
			button = _make_button("RoundAffordance_" + id, "+", "为这个选项接下一轮")
			button.pressed.connect(
				func() -> void: round_edit_requested.emit(id)
			)
			_rounds[id] = button
		var size := button.get_combined_minimum_size()
		button.size = size
		var rect: Rect2 = target["rect"]
		# At the option's own right edge, inside the row: the row already fills the
		# band, and a dev control may sit over the ragged end of wrapped text rather
		# than push the player's layout.
		button.position = Vector2(
			clampf(rect.end.x - size.x - 6.0, area.position.x, maxf(area.position.x, area.end.x - size.x)),
			clampf(
				rect.position.y + (rect.size.y - size.y) * 0.5,
				area.position.y,
				maxf(area.position.y, area.end.y - size.y)
			)
		)
		button.show()
	for id in _rounds.keys():
		if not seen.has(id):
			(_rounds[id] as Button).hide()


func _make_button(id: String, text: String, tooltip: String) -> Button:
	var button := Button.new()
	button.name = id
	button.text = text
	button.tooltip_text = tooltip
	button.focus_mode = Control.FOCUS_NONE
	button.custom_minimum_size = Vector2(52, 30)
	var style := MenuStyle.panel_style()
	style.set_content_margin_all(5.0)
	button.add_theme_stylebox_override(&"normal", style)
	button.add_theme_stylebox_override(&"hover", style)
	button.add_theme_font_size_override(&"font_size", 17)
	button.hide()
	add_child(button)
	if MobileLayout.enabled:
		MobileLayout.enlarge(button)
	return button
