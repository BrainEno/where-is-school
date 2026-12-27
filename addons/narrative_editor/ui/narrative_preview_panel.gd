@tool
extends VBoxContainer
## Editor-only live Narrative Preview panel that renders the active node/sequence
## using the EXACT same runtime `NarrativeEntryRenderer` as the in-game right-side
## Narrative Panel. Supports bilingual switching, check success/failure simulation,
## choice preview, and one-click node graph quick-jump.

signal jump_requested(node_index: int)
signal locale_changed(locale: String)

var _locale: String = "zh-CN"
var _sim_mode: String = "none" # "none" | "success" | "failure"
var _last_payload: Dictionary = {}
var _last_nav: Dictionary = {}

var _locale_picker: OptionButton = null
var _sim_pass_btn: Button = null
var _sim_fail_btn: Button = null
var _sim_clear_btn: Button = null
var _nav_box: HFlowContainer = null
var _paper_panel: PanelContainer = null
var _stream_scroll: ScrollContainer = null
var _stream_list: VBoxContainer = null
var _meta_label: Label = null


func _ready() -> void:
	name = "NarrativePreviewPanel"
	size_flags_horizontal = Control.SIZE_EXPAND_FILL
	size_flags_vertical = Control.SIZE_EXPAND_FILL
	add_theme_constant_override(&"separation", 6)
	_build_ui()


func _build_ui() -> void:
	var bar := HBoxContainer.new()
	bar.name = "PreviewControls"
	bar.add_theme_constant_override(&"separation", 6)
	add_child(bar)

	var loc_lbl := Label.new()
	loc_lbl.text = "预览语言"
	bar.add_child(loc_lbl)

	_locale_picker = OptionButton.new()
	_locale_picker.name = "PreviewLocale"
	_locale_picker.add_item("简体中文", 0)
	_locale_picker.add_item("English", 1)
	_locale_picker.select(0)
	_locale_picker.item_selected.connect(_on_locale_selected)
	bar.add_child(_locale_picker)

	_sim_pass_btn = Button.new()
	_sim_pass_btn.name = "SimPassButton"
	_sim_pass_btn.text = "模拟成功"
	_sim_pass_btn.tooltip_text = "模拟当前检定成功（使用运行时检定卡片渲染器）"
	_sim_pass_btn.pressed.connect(func() -> void: simulate_check_outcome("success"))
	bar.add_child(_sim_pass_btn)

	_sim_fail_btn = Button.new()
	_sim_fail_btn.name = "SimFailButton"
	_sim_fail_btn.text = "模拟失败"
	_sim_fail_btn.tooltip_text = "模拟当前检定失败（使用运行时检定卡片渲染器）"
	_sim_fail_btn.pressed.connect(func() -> void: simulate_check_outcome("failure"))
	bar.add_child(_sim_fail_btn)

	_sim_clear_btn = Button.new()
	_sim_clear_btn.name = "SimClearButton"
	_sim_clear_btn.text = "重置"
	_sim_clear_btn.pressed.connect(func() -> void: simulate_check_outcome("none"))
	bar.add_child(_sim_clear_btn)

	_meta_label = Label.new()
	_meta_label.name = "PreviewMeta"
	_meta_label.add_theme_font_size_override(&"font_size", 12)
	_meta_label.add_theme_color_override(&"font_color", Palette.NOTEBOOK_MUTED)
	add_child(_meta_label)

	_nav_box = HFlowContainer.new()
	_nav_box.name = "QuickJumpBar"
	_nav_box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	add_child(_nav_box)

	_paper_panel = PanelContainer.new()
	_paper_panel.name = "NotebookPaperPreview"
	_paper_panel.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_paper_panel.size_flags_vertical = Control.SIZE_EXPAND_FILL
	var paper_style := StyleBoxFlat.new()
	paper_style.bg_color = Palette.NOTEBOOK_PAPER
	paper_style.border_color = Palette.STREAM_DIVIDER
	paper_style.border_width_left = 3
	paper_style.border_width_top = 1
	paper_style.border_width_right = 1
	paper_style.border_width_bottom = 1
	paper_style.content_margin_left = 14.0
	paper_style.content_margin_right = 14.0
	paper_style.content_margin_top = 12.0
	paper_style.content_margin_bottom = 12.0
	_paper_panel.add_theme_stylebox_override(&"panel", paper_style)
	add_child(_paper_panel)

	_stream_scroll = ScrollContainer.new()
	_stream_scroll.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_stream_scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_stream_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	_paper_panel.add_child(_stream_scroll)

	_stream_list = VBoxContainer.new()
	_stream_list.name = "PreviewStreamList"
	_stream_list.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_stream_list.add_theme_constant_override(&"separation", 10)
	_stream_scroll.add_child(_stream_list)


func get_preview_locale() -> String:
	return _locale


func set_preview_locale(locale: String) -> void:
	_locale = locale
	if _locale_picker != null:
		_locale_picker.select(1 if locale == "en" else 0)
	locale_changed.emit(_locale)


func simulate_check_outcome(mode: String) -> void:
	_sim_mode = mode
	_render_stream()


func get_rendered_entry_count() -> int:
	return _stream_list.get_child_count() if _stream_list != null else 0


## Updates the preview panel from `NarrativeStore.preview_payload()` and `node_navigation_links()`.
func update_preview(payload: Dictionary, nav: Dictionary = {}) -> void:
	_last_payload = payload
	_last_nav = nav
	var has_check := not (payload.get("check", {}) as Dictionary).is_empty()
	if _sim_pass_btn != null:
		_sim_pass_btn.disabled = false
		_sim_fail_btn.disabled = false
		_sim_clear_btn.disabled = _sim_mode == "none"
	if _meta_label != null:
		var type_lbl := String(nav.get("entry_type_label", ""))
		var check_hint := " · 含检定节点" if has_check else ""
		_meta_label.text = (
			"运行时共享渲染器预览（NarrativeEntryRenderer）%s%s"
			% [(" · " + type_lbl) if not type_lbl.is_empty() else "", check_hint]
		)
	_rebuild_nav_buttons()
	_render_stream()


func _on_locale_selected(index: int) -> void:
	_locale = "en" if index == 1 else "zh-CN"
	locale_changed.emit(_locale)


func _rebuild_nav_buttons() -> void:
	if _nav_box == null:
		return
	for child in _nav_box.get_children():
		_nav_box.remove_child(child)
		child.queue_free()
	var preds: Array = _last_nav.get("predecessors", [])
	for p: Variant in preds:
		if p is Dictionary:
			_add_jump_button(String((p as Dictionary).get("label", "")), int((p as Dictionary).get("node_index", -1)))
	var succs: Array = _last_nav.get("successors", [])
	for s: Variant in succs:
		if s is Dictionary:
			_add_jump_button(String((s as Dictionary).get("label", "")), int((s as Dictionary).get("node_index", -1)))


func _add_jump_button(label_text: String, target_index: int) -> void:
	if target_index < 0:
		return
	var btn := Button.new()
	btn.text = label_text
	btn.add_theme_font_size_override(&"font_size", 12)
	btn.pressed.connect(func() -> void: jump_requested.emit(target_index))
	_nav_box.add_child(btn)


func _render_stream() -> void:
	if _stream_list == null:
		return
	for child in _stream_list.get_children():
		_stream_list.remove_child(child)
		child.queue_free()
	var entries: Array = _last_payload.get("entries", [])
	var prev_entry: Dictionary = {}
	for i in entries.size():
		if not (entries[i] is Dictionary):
			continue
		var curr_entry := entries[i] as Dictionary
		var is_last := (i == entries.size() - 1) and _sim_mode == "none"
		var suppress := NarrativeEntryRenderer.continues_speaker(prev_entry, curr_entry)
		var ctrl := NarrativeEntryRenderer.build_entry_control(
			curr_entry, 16, 14, 11, is_last, suppress, prev_entry
		)
		_stream_list.add_child(ctrl)
		prev_entry = curr_entry

	var check_dict: Dictionary = _last_payload.get("check", {})
	if not check_dict.is_empty() or _sim_mode != "none":
		_append_simulated_check(check_dict)

	var choices: Array = _last_payload.get("choices", [])
	if not choices.is_empty():
		_append_choices_preview(choices)


func _append_simulated_check(check_dict: Dictionary) -> void:
	var ability := String(check_dict.get("ability", "insight"))
	var difficulty := int(check_dict.get("difficulty", 10))
	var check_type := String(check_dict.get("check_type", "red"))
	var ability_val := 3
	var success := _sim_mode != "failure"
	var dice := [5, 4] if success else [1, 2]
	var total := int(dice[0]) + int(dice[1]) + ability_val
	var check_entry := {
		"entry_id": "preview_check_%s" % ability,
		"entry_type": NarrativeStream.EntryType.SKILL_CHECK_RESULT,
		"speaker_id": "voice_%s" % ability,
		"speaker_display_name": ability.to_upper(),
		"content": "",
		"metadata": {
			"check_type": check_type,
			"success": success,
			"result": {
				"ability": ability,
				"ability_value": ability_val,
				"dice": dice,
				"die": int(dice[0]) + int(dice[1]),
				"modifier": 0,
				"total": total,
				"difficulty": difficulty,
				"check_type": check_type,
				"chance_percent": CheckResolver.probability_percent(ability_val, difficulty, 0),
				"success": success,
				"modifier_sources": [],
			},
		},
	}
	var card := NarrativeEntryRenderer.build_entry_control(check_entry, 16, 14, 11, true)
	_stream_list.add_child(card)
	var branch_key := "success_entry" if success else "failure_entry"
	var branch_entry: Variant = _last_payload.get(branch_key, {})
	if branch_entry is Dictionary and not (branch_entry as Dictionary).is_empty():
		var outcome_ctrl := NarrativeEntryRenderer.build_entry_control(branch_entry as Dictionary, 16, 14, 11, true)
		_stream_list.add_child(outcome_ctrl)


func _append_choices_preview(choices: Array) -> void:
	var sep := ColorRect.new()
	sep.custom_minimum_size = Vector2(0, 1)
	sep.color = Palette.STREAM_DIVIDER
	_stream_list.add_child(sep)
	for i in choices.size():
		if not (choices[i] is Dictionary):
			continue
		var c: Dictionary = choices[i] as Dictionary
		var locked := bool(c.get("locked", false))
		var reason := String(c.get("lock_reason", ""))
		var suffix := ""
		if locked:
			suffix = "  [条件限制%s]" % ((" · " + reason) if not reason.is_empty() else "")
		var lbl := Label.new()
		lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		lbl.text = "%d. %s%s" % [i + 1, String(c.get("text", "")), suffix]
		lbl.add_theme_font_size_override(&"font_size", 15)
		lbl.add_theme_color_override(
			&"font_color", Palette.STREAM_CHOICE_LOCKED if locked else Palette.RED_INK
		)
		_stream_list.add_child(lbl)
