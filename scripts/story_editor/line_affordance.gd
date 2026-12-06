extends Control
## The unpaused layer of the live story editor (#395): while the mode is on and the
## game is running, 「编辑」 stands on the presented line, a 「+」 after every visible
## option, and a small chip marks the mode - each control one click from the edit it
## names. The live editor owns this layer (a player's package never loads it), syncs
## it against the presented line from the closed editor's per-frame question, and
## takes the presses back as signals; the dialogue panel only reports where its rows
## are. Standing the layer up or down only ever touches what actually changed: Godot
## clears a button's press state and the viewport's mouse focus on every hide
## (`BaseButton`/`NOTIFICATION_VISIBILITY_CHANGED`, `Viewport::_gui_hide_control`),
## so a control that must stay up is never hidden - hiding it mid-press is what made
## a real click on 「编辑」 do nothing while the button sat visibly on the line.
##
## This Control is a transparent full-rect band on the editor's CanvasLayer: it never
## eats the game's own input (mouse_filter IGNORE), only its own buttons react. All
## coordinates are canvas-space, the same assumption the paused toolbar fits itself to.

## 「编辑」 on the presented line.
signal line_edit_requested
## 「+」 after the option with this id, asking for the next round under it.
signal round_edit_requested(id: String)
## 「改」 on the option with this id, asking for the option's own words.
signal choice_text_edit_requested(id: String)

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
var _choice_texts: Dictionary[String, Button] = {}
## Evidence counters for the tests (#395): `polls` is how often the closed editor
## asked whether anything moved, `applies` how often anything actually had to.
## On a steady frame only the polls grow - the layer is on-demand, and the cost of
## a closed frame is a few reads instead of a hide/show of every control.
var polls := 0
var applies := 0
var _applied: Dictionary = {}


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


## Stands the layer up or down for this frame (forced). The transitions - open,
## close, release - call it; it still applies only the differences, so a control
## that must stay up is never hidden and back. `panel` is the dialogue panel the
## controls would sit on (its body label and its reported choice rows); the layer
## hands back only button presses, never reaching into how the panel works.
func refresh(panel: DialoguePanel, shown: StringName) -> void:
	_apply(_snapshot(panel, shown))


## The closed editor's per-frame question, and only a question: a cheap snapshot of
## the facts that could move the controls - the layer's state, the presented line's
## body, the option rows, the usable area - compared with the one last applied.
## Nothing changed means nothing is touched: no hide, no show, no layout, and no
## press dropped. This is what the steady frame costs (#395).
func sync(panel: DialoguePanel, shown: StringName) -> void:
	polls += 1
	var snap := _snapshot(panel, shown)
	if snap == _applied:
		return
	_apply(snap)


## The facts the placement reads, as one comparable value. Everything that could
## move a control is in here: a state change, a line change (the body appearing,
## moving, or going), the option rows appearing or going, and a viewport/safe-area
## resize. Text inside a line is not - the controls sit on the body's rectangle,
## not on its words.
func _snapshot(panel: DialoguePanel, shown: StringName) -> Dictionary:
	if shown == HIDDEN:
		return {"shown": shown}
	var snap := {"shown": shown, "area": KeyboardArea.usable_rect(self, false)}
	if shown != ON_LINE or panel == null:
		return snap
	var body := panel.get_body_label()
	snap["body"] = body.get_global_rect() if body != null and body.is_visible_in_tree() else null
	snap["choices"] = panel.presented_choices()
	return snap


## Applies `snap` as the layer's state, touching only the controls whose desired
## visibility or placement differs from what they have now. `applies` counts the
## frames where something really moved.
func _apply(snap: Dictionary) -> void:
	_applied = snap
	var shown: StringName = snap.get("shown", HIDDEN)
	var moved := false
	# The mode mark: everything but the hidden layer owns it.
	var want_chip := shown != HIDDEN
	if _chip.visible != want_chip:
		_chip.visible = want_chip
		moved = true
	if want_chip:
		var chip_area: Rect2 = snap["area"]
		var chip_size := _chip.get_combined_minimum_size()
		var chip_position := Vector2(chip_area.end.x - chip_size.x, chip_area.position.y)
		if _chip.size != chip_size:
			_chip.size = chip_size
			moved = true
		if _chip.position != chip_position:
			_chip.position = chip_position
			moved = true
	# 「编辑」: only on a body that is really on screen, only while the layer is on
	# the line - and never hidden while it should stay up, which is the press itself.
	var body: Variant = snap.get("body")
	var want_line := shown == ON_LINE and body is Rect2
	if _line.visible != want_line:
		_line.visible = want_line
		moved = true
	if want_line:
		var line_area: Rect2 = snap["area"]
		var line_rect := body as Rect2
		var line_size := _line.get_combined_minimum_size()
		var line_position := Vector2(
			clampf(
				line_rect.end.x - line_size.x,
				line_area.position.x,
				maxf(line_area.position.x, line_area.end.x - line_size.x)
			),
			clampf(
				line_rect.position.y,
				line_area.position.y,
				maxf(line_area.position.y, line_area.end.y - line_size.y)
			)
		)
		if _line.size != line_size:
			_line.size = line_size
			moved = true
		if _line.position != line_position:
			_line.position = line_position
			moved = true
	# 「+」 rows: one per option the panel reports while on the line, and only those.
	var seen: Dictionary = {}
	if shown == ON_LINE:
		var round_area: Rect2 = snap["area"]
		for target: Dictionary in snap.get("choices", []):
			var id := String(target["id"])
			seen[id] = true
			var round_button := _rounds.get(id) as Button
			if round_button == null:
				round_button = _make_button("RoundAffordance_" + id, "+", "为这个选项接下一轮")
				round_button.pressed.connect(
					func() -> void: round_edit_requested.emit(id)
				)
				_rounds[id] = round_button
			if not round_button.visible:
				round_button.visible = true
				moved = true
			var round_size := round_button.get_combined_minimum_size()
			var choice_rect: Rect2 = target["rect"]
			# At the option's own right edge, inside the row: the row already fills the
			# band, and a dev control may sit over the ragged end of wrapped text rather
			# than push the player's layout.
			var round_position := Vector2(
				clampf(
					choice_rect.end.x - round_size.x - 6.0,
					round_area.position.x,
					maxf(round_area.position.x, round_area.end.x - round_size.x)
				),
				clampf(
					choice_rect.position.y + (choice_rect.size.y - round_size.y) * 0.5,
					round_area.position.y,
					maxf(round_area.position.y, round_area.end.y - round_size.y)
				)
			)
			if round_button.size != round_size:
				round_button.size = round_size
				moved = true
			if round_button.position != round_position:
				round_button.position = round_position
				moved = true
			# 「改」: the option's own words, one step left of the "+". Same row, same
			# standing-up rules - a second control the snapshot already accounts for.
			var wording := _choice_texts.get(id) as Button
			if wording == null:
				wording = _make_button("ChoiceTextAffordance_" + id, "改", "改这个选项的文字")
				wording.pressed.connect(
					func() -> void: choice_text_edit_requested.emit(id)
				)
				_choice_texts[id] = wording
			if not wording.visible:
				wording.visible = true
				moved = true
			var wording_size := wording.get_combined_minimum_size()
			var wording_position := Vector2(
				clampf(
					round_position.x - wording_size.x - 4.0,
					round_area.position.x,
					maxf(round_area.position.x, round_area.end.x - wording_size.x)
				),
				round_position.y
			)
			if wording.size != wording_size:
				wording.size = wording_size
				moved = true
			if wording.position != wording_position:
				wording.position = wording_position
				moved = true
	for id in _rounds.keys():
		var stale := _rounds[id] as Button
		if not seen.has(id) and stale.visible:
			stale.hide()
			moved = true
	for id in _choice_texts.keys():
		var stale_wording := _choice_texts[id] as Button
		if not seen.has(id) and stale_wording.visible:
			stale_wording.hide()
			moved = true
	if moved:
		applies += 1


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
