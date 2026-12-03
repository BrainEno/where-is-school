extends RefCounted
## Where the live editor's own pieces sit while it owns the screen (#395): the
## toolbar across the usable area, the in-place text over the line it replaces, the
## round form beside them. The placement only writes when the facts changed -
## `Control.set_position`/`set_size` never early-out (each write runs a full
## minimum-size recomputation) and a same-value theme override still notifies and
## re-lays-out, so a frame where none of it differs costs a few reads and nothing
## else. The toolbar's own minimum is part of the facts because that is what a
## status notice changes.

const KeyboardArea := preload("res://scripts/story_editor/keyboard_area.gd")
const MobileLayout := preload("res://scripts/ui/mobile_layout.gd")

var _state: Array = []


## Places `root`'s children - `toolbar`, `body` (the inline text), `form` (the round
## editor) - against `panel`'s presented line, or does nothing when the area, the
## line's rectangle, the visible pieces and the toolbar's minimum all still say what
## they said last frame.
func fit(root: Control, toolbar: Control, body: Control, form: Control, panel: DialoguePanel) -> void:
	var area := KeyboardArea.usable_rect(root, true)
	var body_shown := body.visible
	var body_bounds := Rect2()
	var body_font := -1
	if body_shown:
		var source := panel.get_body_label()
		body_bounds = source.get_global_rect().intersection(area)
		body_font = source.get_theme_font_size(&"normal_font_size")
	var next_state := [
		area, body_shown, body_bounds, body_font, form.visible,
		toolbar.get_combined_minimum_size()
	]
	if next_state == _state:
		return
	_state = next_state
	toolbar.position = area.position
	toolbar.size = Vector2(area.size.x, 0.0)
	if body_shown:
		body.position = body_bounds.position
		body.size = body_bounds.size
		if body.get_theme_font_size(&"font_size") != body_font:
			body.add_theme_font_size_override(&"font_size", body_font)
	if form.visible:
		var top := toolbar.position.y + toolbar.size.y + 8.0
		var width := minf(
			area.size.x, maxf(400.0, area.size.x * (0.61 if MobileLayout.enabled else 0.39))
		)
		form.position = Vector2(area.end.x - width, top)
		form.size = Vector2(width, maxf(0.0, area.end.y - top))
