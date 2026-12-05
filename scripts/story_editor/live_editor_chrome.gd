extends RefCounted
const MobileLayout := preload("res://scripts/ui/mobile_layout.gd")

## The paused editing form's chrome: the toolbar rows, the status line and the inline
## body. Split from `live_editor.gd` for the file-size gate (#395); it knows nothing
## about editing - every action it wires is handed in by the editor as a `Callable`,
## and it hands the built controls back the same way.


## Builds the toolbar into `root`. `actions` maps a stable button id to the editor's
## own callable (`"EditLine"`, `"ApplyLine"`, ...). Returns the toolbar, its status
## label and the id -> Button map `_notice` drives.
static func build_toolbar(root: Control, actions: Dictionary) -> Dictionary:
	var toolbar := PanelContainer.new()
	toolbar.name = "AuthorBar"
	var style := MenuStyle.panel_style()
	for side in [SIDE_LEFT, SIDE_RIGHT, SIDE_TOP, SIDE_BOTTOM]:
		style.set_content_margin(side, 8.0)
	toolbar.add_theme_stylebox_override(&"panel", style)
	root.add_child(toolbar)
	var column := VBoxContainer.new()
	toolbar.add_child(column)
	var row := HFlowContainer.new()
	column.add_child(row)
	var mark := Label.new()
	mark.text = "现场编辑 · 作者进度"
	mark.add_theme_color_override(&"font_color", MenuStyle.ACCENT)
	row.add_child(mark)
	var buttons: Dictionary[String, Button] = {}
	_button(row, buttons, "EditLine", "改当前句", actions["EditLine"])
	_button(row, buttons, "PreviousLine", "上一句", actions["PreviousLine"])
	_button(row, buttons, "SimplifiedChinese", "切到简中", actions["SimplifiedChinese"])
	_button(row, buttons, "NativeInput", "系统输入法", actions["NativeInput"])
	_button(row, buttons, "ApplyLine", "应用改字", actions["ApplyLine"])
	_button(row, buttons, "KeepLine", "保留输入", actions["KeepLine"])
	_button(row, buttons, "ResumeInput", "继续未应用输入", actions["ResumeInput"])
	_button(row, buttons, "DiscardInput", "放弃输入", actions["DiscardInput"])
	_button(row, buttons, "ExportChapter", "导出整章", actions["ExportChapter"])
	_button(row, buttons, "ContinueGame", "继续游戏", actions["ContinueGame"])
	var status := Label.new()
	status.name = "Status"
	status.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	status.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	status.max_lines_visible = 3
	status.add_theme_color_override(&"font_color", MenuStyle.PAGE_TEXT)
	column.add_child(status)
	return {"toolbar": toolbar, "status": status, "buttons": buttons}


## Builds the inline body (the original dialogue box turned into an editor) into `root,
## wired to the editor's `_changed`.
static func build_body(root: Control, text_changed: Callable) -> TextEdit:
	var body := TextEdit.new()
	body.name = "InlineBody"
	body.wrap_mode = TextEdit.LINE_WRAPPING_BOUNDARY
	body.editable = not OS.has_feature("ios")
	body.placeholder_text = "在原对白框内输入正文"
	var style := StyleBoxFlat.new()
	style.bg_color = Color("fff8e8")
	style.border_color = MenuStyle.EMBER
	style.set_border_width_all(1)
	style.set_content_margin_all(5.0)
	for state in [&"normal", &"focus", &"read_only"]:
		body.add_theme_stylebox_override(state, style)
	for state in [&"font_color", &"font_readonly_color", &"caret_color"]:
		body.add_theme_color_override(state, Color("211c2c"))
	body.text_changed.connect(text_changed)
	root.add_child(body)
	body.hide()
	return body


## A one-line preview of longer text for the round form's labels: the same
## truncation everywhere a target or option is named.
static func snippet(text: String) -> String:
	var plain := text.replace("\n", " ")
	return plain.left(28) + ("…" if plain.length() > 28 else "")


static func _button(row: Container, buttons: Dictionary, id: String, text: String, action: Callable) -> void:
	var button := Button.new()
	button.name = id
	button.text = text
	button.custom_minimum_size.y = 34.0
	button.pressed.connect(action)
	row.add_child(button)
	buttons[id] = button
	if MobileLayout.enabled:
		MobileLayout.enlarge(button)
