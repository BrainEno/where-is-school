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

## 「编辑对白」 on the presented line.
signal line_edit_requested
## 「接下一轮」 after the option with this id, asking for the next round under it.
signal round_edit_requested(id: String)
## 「改选项文字」 on the option with this id, asking for the option's own words.
signal choice_text_edit_requested(id: String)
## 「处理草稿冲突」 shown when the workspace is blocked by a stale or corrupt draft.
signal conflict_resolve_requested

const KeyboardArea := preload("res://scripts/story_editor/keyboard_area.gd")
const MobileLayout := preload("res://scripts/ui/mobile_layout.gd")

## What the layer may show this frame: `&"hidden"` (paused, editing, or no live
## editor), `&"chip"` (the mode is on but no dialogue is addressable), `&"on_line"`
## (the line and its options are on screen and the controls belong on them).
const HIDDEN := &"hidden"
const CHIP := &"chip"
const ON_LINE := &"on_line"

var _chip: Label
var _conflict_btn: Button
var _line: Button
var _rounds: Dictionary[String, Button] = {}
var _choice_texts: Dictionary[String, Button] = {}
## Evidence counters for the tests (#395): `polls` is how often the closed editor
## asked whether anything moved, `applies` how often anything actually had to.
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
	_chip.add_theme_color_override(&"font_outline_color", Color(Palette.INK, 0.9))
	_chip.add_theme_constant_override(&"outline_size", 4)
	_chip.add_theme_font_size_override(&"font_size", 15)
	_chip.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_chip.hide()
	add_child(_chip)
	_conflict_btn = _make_button("ConflictAffordance", "处理草稿冲突", "检测到旧草稿冲突，点击查看详情、导出原草稿或恢复编辑")
	_conflict_btn.add_theme_color_override(&"font_color", Palette.WARN)
	_conflict_btn.pressed.connect(func() -> void: conflict_resolve_requested.emit())
	_line = _make_button("LineAffordance", "编辑对白", "编辑当前对白")
	_line.pressed.connect(func() -> void: line_edit_requested.emit())


func refresh(panel: DialoguePanel, shown: StringName, gate: Dictionary = {}) -> void:
	_apply(_snapshot(panel, shown, gate))


func sync(panel: DialoguePanel, shown: StringName, gate: Dictionary = {}) -> void:
	polls += 1
	var snap := _snapshot(panel, shown, gate)
	if snap == _applied:
		return
	_apply(snap)


func _snapshot(panel: DialoguePanel, shown: StringName, gate: Dictionary) -> Dictionary:
	if shown == HIDDEN:
		return {"shown": shown}
	var snap := {"shown": shown, "area": KeyboardArea.usable_rect(self, false), "gate": gate.duplicate(true)}
	if shown != ON_LINE or panel == null:
		return snap
	var body := panel.get_body_label()
	snap["body"] = body.get_global_rect() if body != null and body.is_visible_in_tree() else null
	snap["choices"] = panel.presented_choices()
	return snap


func _apply(snap: Dictionary) -> void:
	_applied = snap
	var shown: StringName = snap.get("shown", HIDDEN)
	var gate: Dictionary = snap.get("gate", {})
	var is_blocked := bool(gate.get("blocked", false))
	var global_disabled := bool(gate.get("disabled", false))
	var global_reason := String(gate.get("reason", ""))
	var wrong_locale := bool(gate.get("wrong_locale", false))
	var en_tip := "当前为英文；点击打开现场编辑并点「切到简中」后再改"
	var buf_addr: Variant = gate.get("buffer_address", {})
	var buf_kind := String(gate.get("buffer_kind", ""))
	var cur_addr: Variant = gate.get("address", {})
	var moved := false
	var want_chip := shown != HIDDEN
	if _chip.visible != want_chip:
		_chip.visible = want_chip
		moved = true
	var chip_text := "剧情编辑 · 冲突锁定 · F9" if is_blocked else "剧情编辑 · F9"
	if _chip.text != chip_text:
		_chip.text = chip_text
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
		var want_conflict := is_blocked
		if _conflict_btn.visible != want_conflict:
			_conflict_btn.visible = want_conflict
			moved = true
		if want_conflict:
			var c_size := _conflict_btn.get_combined_minimum_size()
			var c_pos := Vector2(
				clampf(chip_position.x - c_size.x - 8.0, chip_area.position.x, maxf(chip_area.position.x, chip_area.end.x - c_size.x)),
				chip_area.position.y
			)
			if _conflict_btn.size != c_size:
				_conflict_btn.size = c_size
				moved = true
			if _conflict_btn.position != c_pos:
				_conflict_btn.position = c_pos
				moved = true
	elif _conflict_btn.visible:
		_conflict_btn.hide()
		moved = true

	var body: Variant = snap.get("body")
	var want_line := shown == ON_LINE and body is Rect2
	if _line.visible != want_line:
		_line.visible = want_line
		moved = true
	if want_line:
		moved = _set_btn_gate(_line, _target_disabled(global_disabled, global_reason, cur_addr, "", "body", buf_addr, buf_kind), en_tip if wrong_locale else "编辑当前对白") or moved
		var line_area: Rect2 = snap["area"]
		var line_rect := body as Rect2
		var line_size := _line.get_combined_minimum_size()
		var line_position := Vector2(
			clampf(line_rect.end.x - line_size.x, line_area.position.x, maxf(line_area.position.x, line_area.end.x - line_size.x)),
			clampf(line_rect.position.y - line_size.y - 2.0, line_area.position.y, maxf(line_area.position.y, line_area.end.y - line_size.y))
		)
		if _line.size != line_size:
			_line.size = line_size
			moved = true
		if _line.position != line_position:
			_line.position = line_position
			moved = true

	var seen: Dictionary = {}
	if shown == ON_LINE:
		var round_area: Rect2 = snap["area"]
		for target: Dictionary in snap.get("choices", []):
			var id := String(target["id"])
			seen[id] = true
			var round_button := _rounds.get(id) as Button
			if round_button == null:
				round_button = _make_button("RoundAffordance_" + id, "接下一轮", "为这个选项接入下一轮对白")
				round_button.pressed.connect(func() -> void: round_edit_requested.emit(id))
				_rounds[id] = round_button
			if not round_button.visible:
				round_button.visible = true
				moved = true
			moved = _set_btn_gate(round_button, _target_disabled(global_disabled, global_reason, cur_addr, id, "round", buf_addr, buf_kind), en_tip if wrong_locale else "为这个选项接入下一轮对白") or moved
			var round_size := round_button.get_combined_minimum_size()
			var choice_rect: Rect2 = target["rect"]
			var round_position := Vector2(
				clampf(choice_rect.end.x - round_size.x - 6.0, round_area.position.x, maxf(round_area.position.x, round_area.end.x - round_size.x)),
				clampf(choice_rect.position.y + (choice_rect.size.y - round_size.y) * 0.5, round_area.position.y, maxf(round_area.position.y, round_area.end.y - round_size.y))
			)
			if round_button.size != round_size:
				round_button.size = round_size
				moved = true
			if round_button.position != round_position:
				round_button.position = round_position
				moved = true
			var wording := _choice_texts.get(id) as Button
			if wording == null:
				wording = _make_button("ChoiceTextAffordance_" + id, "改选项文字", "修改这个选项的文字")
				wording.pressed.connect(func() -> void: choice_text_edit_requested.emit(id))
				_choice_texts[id] = wording
			if not wording.visible:
				wording.visible = true
				moved = true
			moved = _set_btn_gate(wording, _target_disabled(global_disabled, global_reason, cur_addr, id, "choice_text", buf_addr, buf_kind), en_tip if wrong_locale else "修改这个选项的文字") or moved
			var wording_size := wording.get_combined_minimum_size()
			var wording_position := Vector2(
				clampf(round_position.x - wording_size.x - 4.0, round_area.position.x, maxf(round_area.position.x, round_area.end.x - wording_size.x)),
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


static func _target_disabled(
	global_disabled: bool, global_reason: String, cur_addr: Variant, choice_id: String,
	kind: String, buf_addr: Variant, buf_kind: String
) -> Dictionary:
	if global_disabled:
		return {"disabled": true, "reason": global_reason}
	if buf_addr is Dictionary and not (buf_addr as Dictionary).is_empty() and cur_addr is Dictionary and not (cur_addr as Dictionary).is_empty():
		var expected := (cur_addr as Dictionary).duplicate()
		expected["choice"] = choice_id
		if expected != buf_addr or (not buf_kind.is_empty() and buf_kind != kind):
			return {"disabled": true, "reason": "另一处有未应用输入；请先继续或放弃该输入。"}
	return {"disabled": false, "reason": ""}


static func _set_btn_gate(btn: Button, gate: Dictionary, default_tip: String) -> bool:
	var want_disabled := bool(gate.get("disabled", false))
	var want_tip := String(gate.get("reason", "")) if want_disabled else default_tip
	var changed := false
	if btn.disabled != want_disabled:
		btn.disabled = want_disabled
		changed = true
	if btn.tooltip_text != want_tip:
		btn.tooltip_text = want_tip
		changed = true
	return changed


func _make_button(id: String, text: String, tooltip: String) -> Button:
	var button := Button.new()
	button.name = id
	button.text = text
	button.tooltip_text = tooltip
	button.focus_mode = Control.FOCUS_NONE
	button.custom_minimum_size = Vector2(52, 28)
	var style := MenuStyle.panel_style()
	style.set_content_margin_all(4.0)
	button.add_theme_stylebox_override(&"normal", style)
	button.add_theme_stylebox_override(&"hover", style)
	button.add_theme_font_size_override(&"font_size", 14)
	button.hide()
	add_child(button)
	if MobileLayout.enabled:
		MobileLayout.enlarge(button)
	return button
