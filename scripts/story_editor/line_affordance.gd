extends Control
## The unpaused layer of the live story editor (#395): while the mode is on and the
## game is running, 「编辑」 stands on the presented line, a 「+」 after every visible
## option, and a small chip marks the mode - each control one click from the edit it
## names. The live editor owns this layer (a player's package never loads it) and asks
## it to stand up or down whenever the thing it depends on changes; the layer takes the
## presses back as signals, and the dialogue panel only reports where its rows are.
##
## This Control is a transparent full-rect band on the editor's CanvasLayer: it never
## eats the game's own input (mouse_filter IGNORE), only its own buttons react. All
## coordinates are canvas-space, because `Desktop`, the editor, and the panel are all
## Controls on a bare window (no layer offset, no stretch transform) - the animation
## below is the only transform on screen.
##
## **Placing a control must not disturb the control.** A press and its release arrive in
## different frames, and `BaseButton` cancels its press attempt on
## `NOTIFICATION_VISIBILITY_CHANGED` (#395): a layer that hid and re-showed every button
## each frame therefore showed a hand that pressed and released normally a button that
## never fired. So `refresh()` only writes when something it depends on changed, and the
## per-frame path (`sync()`) does a handful of `is_visible_in_tree()` calls and nothing
## else. A real mouse press also puts the hovered control's pointer over the pointer, so
## the hidden control must not be in the way of the visible one either.

## 「编辑」 on the presented line.
signal line_edit_requested
## 「+」 after the option with this id, asking for the next round under it.
signal round_edit_requested(id: String)
## The chip, the line control or an option control appeared, moved or went away; the
## editor counts these to prove the layer is not churning its own nodes every frame.
signal layout_changed

const KeyboardArea := preload("res://scripts/story_editor/keyboard_area.gd")
const MobileLayout := preload("res://scripts/ui/mobile_layout.gd")

## What the layer may show: `&"hidden"` (paused, editing, or no live editor),
## `&"chip"` (the mode is on but no dialogue is addressable), `&"on_line"`
## (the line and its options are on screen and the controls belong on them).
const HIDDEN := &"hidden"
const CHIP := &"chip"
const ON_LINE := &"on_line"

var _chip: Label
var _line: Button
var _rounds: Dictionary[String, Button] = {}
var _shown: StringName = &""
## Where the line control was last put, and the text it was put for: a line rewritten in
## place (the editor's own apply) keeps the button where the words are, a new line does not.
var _line_key := ""
var _line_position := Vector2.INF
var _area := Rect2()
var _round_keys: Dictionary[String, String] = {}
var _refresh_count := 0


func _ready() -> void:
	set_anchors_preset(Control.PRESET_FULL_RECT)
	# Left at the default filter: a button inside an IGNORE parent is still reachable
	# (the engine walks children before it tests the parent), but an IGNORE root also
	# makes this layer invisible to `Control`'s own root bookkeeping on some paths.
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


## Stands the layer up or down. `panel` is the dialogue panel the controls would sit on
## (its body label and its reported choice rows); the layer hands back only button
## presses, never reaching into how the panel works.
func refresh(panel: DialoguePanel, shown: StringName) -> void:
	_shown = shown
	if shown == HIDDEN:
		_stand_down()
		return
	var area := KeyboardArea.usable_rect(self, false)
	_area = area
	_place_chip(area)
	if shown != ON_LINE or panel == null:
		_hide_line()
		_hide_rounds()
		return
	_fit_line(panel, area)
	_fit_rounds(panel, area)


## The per-frame call: notices a change the editor cannot be told about - the panel's own
## line changing, an option row appearing or settling, the window resizing - and stands
## the controls down when the thing they name is gone. No-op in the common case: nothing
## here writes to a control that is already where it belongs.
func sync(panel: DialoguePanel, shown: StringName) -> bool:
	if shown == _shown and shown != HIDDEN and not _stale(panel):
		return false
	refresh(panel, shown)
	return true


## How many times this layer has actually re-placed its controls. Read by the editor's
## tests to prove a closed editor is not rebuilding its own UI every frame.
func refresh_count() -> int:
	return _refresh_count


func presented_line_key(panel: DialoguePanel) -> String:
	var body := panel.get_body_label() if panel != null else null
	if body == null:
		return ""
	return "%s|%d|%d" % [body.text, int(body.size.x), int(body.size.y)]


func presented_rounds_key(panel: DialoguePanel) -> String:
	if panel == null:
		return ""
	var parts := PackedStringArray()
	for target in panel.presented_choices():
		var rect: Rect2 = target["rect"]
		parts.append("%s@%d,%d,%d,%d" % [String(target["id"]), int(rect.position.x),
			int(rect.position.y), int(rect.size.x), int(rect.size.y)])
	return "|".join(parts)


func _stale(panel: DialoguePanel) -> bool:
	if not is_inside_tree() or not is_visible_in_tree():
		return true
	if _line_key != presented_line_key(panel):
		return true
	if _round_keys.size() > 0 and _area != KeyboardArea.usable_rect(self, false):
		return true
	return false


func _stand_down() -> void:
	_hide_line()
	_hide_rounds()
	if _chip.visible:
		_chip.hide()
		layout_changed.emit()


func _place_chip(area: Rect2) -> void:
	var chip_size := _chip.get_combined_minimum_size()
	var wanted := Vector2(area.end.x - chip_size.x, area.position.y)
	if _chip.visible and _chip.size == chip_size and _chip.position == wanted:
		return
	_chip.size = chip_size
	_chip.position = wanted
	_chip.show()
	layout_changed.emit()


func _fit_line(panel: DialoguePanel, area: Rect2) -> void:
	var body := panel.get_body_label()
	if body == null or not body.is_visible_in_tree():
		_hide_line()
		return
	var size := _line.get_combined_minimum_size()
	var rect := body.get_global_rect()
	var wanted := Vector2(
		clampf(rect.end.x - size.x, area.position.x, maxf(area.position.x, area.end.x - size.x)),
		clampf(rect.position.y, area.position.y, maxf(area.position.y, area.end.y - size.y))
	)
	var key := presented_line_key(panel)
	if _line.visible and _line.size == size and _line.position == wanted and _line_key == key:
		return
	# Already on screen: move it, never hide it. A hidden button has dropped the press the
	# hand is holding, and the next release would be a press of nothing (#395).
	_line.size = size
	_line.position = wanted
	_line_key = key
	if not _line.visible:
		_line.show()
	layout_changed.emit()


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
		var rect: Rect2 = target["rect"]
		# At the option's own right edge, inside the row: the row already fills the
		# band, and a dev control may sit over the ragged end of wrapped text rather
		# than push the player's layout.
		var wanted := Vector2(
			clampf(rect.end.x - size.x - 6.0, area.position.x, maxf(area.position.x, area.end.x - size.x)),
			clampf(
				rect.position.y + (rect.size.y - size.y) * 0.5,
				area.position.y,
				maxf(area.position.y, area.end.y - size.y)
			)
		)
		var key := "%d,%d,%d,%d" % [int(rect.position.x), int(rect.position.y),
			int(rect.size.x), int(rect.size.y)]
		if button.visible and button.size == size and button.position == wanted \
				and _round_keys.get(id, "") == key:
			continue
		button.size = size
		button.position = wanted
		_round_keys[id] = key
		if not button.visible:
			button.show()
		layout_changed.emit()
	_hide_rounds(seen)


func _hide_line() -> void:
	_line_key = ""
	if not _line.visible:
		return
	_line.hide()
	layout_changed.emit()


func _hide_rounds(keep: Dictionary = {}) -> void:
	for id in _rounds.keys():
		if keep.has(id):
			continue
		var button := _rounds[id] as Button
		_round_keys.erase(id)
		if button.visible:
			button.hide()
			layout_changed.emit()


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
