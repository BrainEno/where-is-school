extends Control
## 「渲染配置」底部面板：五份 Profile、三个质量档、材质预设、当前设备能力。
##
## 数据全部来自 `RenderingConfigModel`（只读）。这个面板**不改资源**：它的用处是让人在编辑器里
## 一眼看清「这套画面由什么组成、当前机器能兑现哪些」，而不是提供一个批量改数的入口。
## 改数值请打开对应的 `.tres`，那里每个字段都有注释。
##
## 页面用 `show_tab("profiles" | "quality" | "presets" | "capabilities")` 切换；截图脚本用同一
## 入口拍两页（`tests/capture_rendering_showcase.gd -- --group=editor`）。
##
## 与 `capture_editor_dock.gd` 一样，这个类在编辑器外也能实例化：不调用任何编辑器 API，
## 只读 `res://assets/rendering/`。因此它可以在普通窗口里被真实地拍下来。

const Model := preload("res://addons/expressionist_rendering/core/rendering_config_model.gd")

const TAB_NAMES := ["profiles", "quality", "presets", "capabilities"]
const TAB_TITLES := {"profiles": "Profile", "quality": "质量档", "presets": "人物预设", "capabilities": "能力"}

var _model: RenderingConfigModel = Model.new()
var _tabs: TabContainer = null
var _current := "profiles"


func _ready() -> void:
	name = "RenderingConfigDock"
	custom_minimum_size = Vector2(0, 260)
	_build()


func _build() -> void:
	var margin := MarginContainer.new()
	margin.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	margin.add_theme_constant_override("margin_left", 12)
	margin.add_theme_constant_override("margin_top", 8)
	margin.add_theme_constant_override("margin_right", 12)
	margin.add_theme_constant_override("margin_bottom", 8)
	add_child(margin)
	var column := VBoxContainer.new()
	margin.add_child(column)
	var title := Label.new()
	title.text = "表现主义渲染框架 — 配置总览（只读）"
	title.add_theme_font_size_override("font_size", 16)
	column.add_child(title)
	var hint := Label.new()
	hint.text = "改数值请打开 assets/rendering/profiles/*.tres；这里只显示组成与当前设备能力。"
	hint.add_theme_font_size_override("font_size", 12)
	column.add_child(hint)
	_tabs = TabContainer.new()
	_tabs.size_flags_vertical = Control.SIZE_EXPAND_FILL
	column.add_child(_tabs)
	_tabs.add_child(_profile_page())
	_tabs.add_child(_quality_page())
	_tabs.add_child(_preset_page())
	_tabs.add_child(_capability_page())
	_tabs.current_tab = 0


func show_tab(tab: String) -> void:
	_current = tab if TAB_NAMES.has(tab) else "profiles"
	if _tabs != null:
		_tabs.current_tab = TAB_NAMES.find(_current)


func current_tab() -> String:
	return _current


###### 页面

func _profile_page() -> Control:
	var scroll := ScrollContainer.new()
	scroll.name = TAB_TITLES["profiles"]
	var column := VBoxContainer.new()
	column.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scroll.add_child(column)
	for row: Dictionary in _model.profile_rows():
		var box := VBoxContainer.new()
		var head := Label.new()
		head.text = "%s  ·  %s" % [String(row["name"]), String(row["id"])]
		head.add_theme_font_size_override("font_size", 14)
		box.add_child(head)
		var detail := Label.new()
		detail.text = "模块：%s ｜ 需 Forward+：%s" % [
			String(row["modules"]) if not String(row["modules"]).is_empty() else "（无）",
			String(row["capabilities"]) if not String(row["capabilities"]).is_empty() else "无",
		]
		detail.add_theme_font_size_override("font_size", 12)
		box.add_child(detail)
		if not String(row["intent"]).is_empty():
			var intent := Label.new()
			intent.text = String(row["intent"])
			intent.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
			intent.add_theme_font_size_override("font_size", 12)
			box.add_child(intent)
		column.add_child(box)
		column.add_child(HSeparator.new())
	return scroll


func _quality_page() -> Control:
	var column := VBoxContainer.new()
	column.name = TAB_TITLES["quality"]
	for row: Dictionary in _model.quality_rows():
		var label := Label.new()
		label.text = "%s  ·  %s\n渲染缩放 %s ｜ 阴影图集 %s ｜ %s" % [
			String(row["name"]), String(row["id"]), String(row["scale"]), String(row["shadow"]), String(row["effects"]),
		]
		label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		label.add_theme_font_size_override("font_size", 12)
		column.add_child(label)
		column.add_child(HSeparator.new())
	return column


func _preset_page() -> Control:
	var column := VBoxContainer.new()
	column.name = TAB_TITLES["presets"]
	var intro := Label.new()
	intro.text = "按部位共享：所有角色用同一份预设，不是每人一套 shader。"
	intro.add_theme_font_size_override("font_size", 12)
	column.add_child(intro)
	for row: Dictionary in _model.preset_rows():
		var label := Label.new()
		label.text = "%s ｜ %s ｜ %s" % [String(row["part"]), String(row["name"]), String(row["id"])]
		label.add_theme_font_size_override("font_size", 12)
		column.add_child(label)
	return column


func _capability_page() -> Control:
	var column := VBoxContainer.new()
	column.name = TAB_TITLES["capabilities"]
	var method := Label.new()
	method.text = _model.method_line()
	method.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	method.add_theme_font_size_override("font_size", 12)
	column.add_child(method)
	column.add_child(HSeparator.new())
	for row: Dictionary in _model.capability_rows():
		var label := Label.new()
		label.text = "%s  %s" % ["可用" if bool(row["supported"]) else "不可用", String(row["capability"])]
		label.add_theme_font_size_override("font_size", 12)
		column.add_child(label)
	var note := Label.new()
	note.text = "不可用的能力在运行时会被 enforce_capabilities() 关掉并记进 describe()[\"support_notes\"]，不会静默失败。"
	note.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	note.add_theme_font_size_override("font_size", 12)
	column.add_child(HSeparator.new())
	column.add_child(note)
	return column
