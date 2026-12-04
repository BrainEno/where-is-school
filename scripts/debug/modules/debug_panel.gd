class_name DebugPanel
extends Control
## The Developer Debug Mode's main panel: a tabbed surface over the debug modules.
##
## Built entirely in code so no scene file is required. Each tab maps to a module
## owned by `DebugMode`. The panel opens when Debug Mode is entered and hides when
## it is closed; modules stay alive (their state survives) while the panel is hidden.

const TABS := [
	{ "id": "story",      "label": "剧情编辑" },
	{ "id": "screenshot", "label": "截图" },
	{ "id": "recording",  "label": "录制" },
	{ "id": "performance", "label": "性能" },
	{ "id": "world",      "label": "世界检查" },
	{ "id": "glossary",   "label": "术语表" },
	{ "id": "scene",      "label": "场景导航" },
	{ "id": "evidence",   "label": "调试证据" },
]

var _debug_mode: Object = null
var _tab_buttons: Dictionary = {}
var _content: Control = null
var _current_tab: String = ""
var _title: Label = null
var _close_button: Button = null

func _ready() -> void:
	name = "DebugPanel"
	set_anchors_and_offsets_preset(Control.PRESET_CENTER)
	offset_left = -400.0
	offset_top = -300.0
	offset_right = 400.0
	offset_bottom = 300.0
	hide()
	_build_ui()
	hide()

func _build_ui() -> void:
	var theme := Theme.new()
	theme.default_font_size = 14
	self.theme = theme

	var root := VBoxContainer.new()
	root.name = "Root"
	root.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	add_child(root)

	# Header.
	var header := HBoxContainer.new()
	header.name = "Header"
	header.add_theme_constant_override("separation", 8)
	root.add_child(header)

	_title = Label.new()
	_title.name = "Title"
	_title.text = "开发者调试模式"
	_title.add_theme_color_override("font_color", Color(0.776, 0.733, 0.643, 1.0))
	header.add_child(_title)

	var spacer := Control.new()
	spacer.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	header.add_child(spacer)

	_close_button = Button.new()
	_close_button.name = "Close"
	_close_button.text = "关闭调试模式"
	_close_button.pressed.connect(_on_close)
	header.add_child(_close_button)

	# Tab bar.
	var tab_bar := HBoxContainer.new()
	tab_bar.name = "TabBar"
	tab_bar.add_theme_constant_override("separation", 4)
	root.add_child(tab_bar)

	for tab in TABS:
		var button := Button.new()
		button.name = "Tab_%s" % tab["id"]
		button.text = tab["label"]
		button.custom_minimum_size = Vector2(110.0, 32.0)
		button.pressed.connect(_make_tab_callable(tab["id"]))
		tab_bar.add_child(button)
		_tab_buttons[tab["id"]] = button

	# Content area.
	var scroll := ScrollContainer.new()
	scroll.name = "Scroll"
	scroll.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	scroll.fit_content = true
	root.add_child(scroll)

	_content = VBoxContainer.new()
	_content.name = "Content"
	_content.add_theme_constant_override("separation", 8)
	scroll.add_child(_content)

	# Start on the first tab.
	if TABS.size() > 0:
		_show_tab(TABS[0]["id"])

func set_debug_mode(debug_mode: Object) -> void:
	_debug_mode = debug_mode

## Open a module's tab from outside the panel (e.g. DebugMode.set_module).
func show_module(module: String) -> void:
	if _debug_mode != null and not _debug_mode.is_active():
		return
	show()
	_show_tab(module)

## Close a module's tab from outside the panel. Hiding one tab keeps the panel
## open on the remaining tabs; the whole panel is closed by DebugMode itself.
func hide_module(module: String) -> void:
	pass

func _make_tab_callable(tab_id: String) -> Callable:
	return Callable(self, "_show_tab").bind(tab_id)

func _show_tab(tab_id: String) -> void:
	_current_tab = tab_id
	for tid, button in _tab_buttons:
		button.set_pressed(tid == tab_id)
	_clear_content()
	var module := _module_for_tab(tab_id)
	_build_module_ui(module, tab_id)

func _module_for_tab(tab_id: String) -> Object:
	if _debug_mode == null:
		return null
	var modules := _debug_mode.get("modules")
	if modules is Dictionary and modules.has(tab_id):
		return modules[tab_id]
	return null

func _clear_content() -> void:
	for child in _content.get_children():
		child.queue_free()

func _build_module_ui(module: Object, tab_id: String) -> void:
	if module == null:
		var label := Label.new()
		label.text = "模块不可用：%s" % tab_id
		_content.add_child(label)
		return

	match tab_id:
		"story": _build_story_ui(module)
		"screenshot": _build_screenshot_ui(module)
		"recording": _build_recording_ui(module)
		"performance": _build_performance_ui(module)
		"world": _build_world_ui(module)
		"glossary": _build_glossary_ui(module)
		"scene": _build_scene_ui(module)
		"evidence": _build_evidence_ui(module)
		_: _build_generic_ui(module)

## ---------- per-module UI builders ----------

func _button_row(items: Array[Dictionary]) -> HBoxContainer:
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 6)
	for item in items:
		var button := Button.new()
		button.name = item.get("id", "btn")
		button.text = item.get("label", "Button")
		if item.has("disabled") and item["disabled"]:
			button.disabled = true
		if item.has("on_pressed"):
			button.pressed.connect(item["on_pressed"])
		row.add_child(button)
	return row

func _label(text: String, bold: bool = false) -> Label:
	var label := Label.new()
	label.text = text
	label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	if bold:
		label.add_theme_color_override("font_color", Color(0.86, 0.835, 0.776, 1.0))
	return label

func _build_story_ui(module: Object) -> void:
	_content.add_child(_label("原位对白编辑", true))
	var can := false
	if module.has_method("available"):
		can = bool(module.call("available"))
	_content.add_child(_label("可用：%s" % ["是" if can else "否"]))
	var editing := module.has_method("is_editing") and bool(module.call("is_editing"))
	_content.add_child(_label("编辑中：%s" % ["是" if editing else "否"]))
	var items = [
		{ "id": "open", "label": "打开编辑器", "disabled": not can or editing,
		  "on_pressed": Callable(module, "open") },
		{ "id": "close", "label": "关闭编辑器", "disabled": not editing,
		  "on_pressed": Callable(module, "close") },
	]
	_content.add_child(_button_row(items))

func _build_screenshot_ui(module: Object) -> void:
	_content.add_child(_label("一键截图", true))
	_content.add_child(_label("截取当前游戏画面，保存到 user://debug/screenshots/。"))
	var include := CheckBox.new()
	include.name = "IncludeOverlay"
	include.text = "包含调试覆盖层"
	include.pressed = true
	_content.add_child(include)
	var items = [
		{ "id": "capture", "label": "截图", "on_pressed": Callable(self, "_do_capture").bind(include) },
	]
	_content.add_child(_button_row(items))
	_content.add_child(_label("提示：截图与问题记录会自动关联，并在「调试证据」中列出。"))

func _do_capture(include_checkbox: CheckBox) -> void:
	var module := _module_for_tab("screenshot")
	if module == null or not module.has_method("capture"):
		return
	module.call("capture", include_checkbox.pressed)

func _build_recording_ui(module: Object) -> void:
	_content.add_child(_label("游戏画面录制", true))
	_content.add_child(_label("按帧截取画面序列并写入 manifest.json，可用 FFmpeg 合成视频。"))
	var recording := module.has_method("is_recording") and bool(module.call("is_recording"))
	_content.add_child(_label("状态：%s" % ["录制中" if recording else "空闲"]))
	var notes := LineEdit.new()
	notes.name = "Notes"
	notes.placeholder_text = "问题描述（可选）"
	_content.add_child(notes)
	var items = []
	if recording:
		items.append({ "id": "stop", "label": "停止录制", "on_pressed": Callable(module, "stop") })
	else:
		items.append({ "id": "start", "label": "开始录制", "on_pressed": Callable(self, "_do_start_recording").bind(notes) })
	_content.add_child(_button_row(items))

func _do_start_recording(notes: LineEdit) -> void:
	var module := _module_for_tab("recording")
	if module == null or not module.has_method("start"):
		return
	module.call("start", notes.text)

func _build_performance_ui(module: Object) -> void:
	_content.add_child(_label("性能监控", true))
	var enabled := module.has_method("is_enabled") and bool(module.call("is_enabled"))
	_content.add_child(_label("状态：%s" % ["开启" if enabled else "关闭"]))
	var items = [
		{ "id": "toggle", "label": "切换显示", "on_pressed": Callable(self, "_toggle_perf").bind(module) },
	]
	_content.add_child(_button_row(items))
	var summary := ""
	if module.has_method("summary"):
		summary = module.call("summary")
	var info := Label.new()
	info.name = "PerfInfo"
	info.text = summary
	_content.add_child(info)

func _toggle_perf(module: Object) -> void:
	if module.has_method("set_enabled"):
		module.call("set_enabled", not module.call("is_enabled"))

func _build_world_ui(module: Object) -> void:
	_content.add_child(_label("世界检查", true))
	var loc := ""
	if module.has_method("current_location_id"):
		loc = module.call("current_location_id")
	_content.add_child(_label("当前位置：%s" % loc))
	if module.has_method("list_interactables"):
		var interactables := module.call("list_interactables")
		_content.add_child(_label("可交互物：%d" % interactables.size()))
		var items = [
			{ "id": "refresh", "label": "刷新列表", "on_pressed": Callable(self, "_refresh_world").bind(module) },
		]
		_content.add_child(_button_row(items))
	if module.has_method("selected"):
		_content.add_child(_label("选中：%s" % module.call("selected")))

func _refresh_world(module: Object) -> void:
	_show_tab("world")

func _build_glossary_ui(module: Object) -> void:
	_content.add_child(_label("术语表编辑", true))
	if module.has_method("discover_world_terms"):
		module.call("discover_world_terms")
	var ks := module.keys() if module.has_method("keys") else []
	_content.add_child(_label("术语条目：%d" % ks.size()))
	var items = [
		{ "id": "save", "label": "保存修改", "disabled": not (module.has_method("has_unsaved") and module.call("has_unsaved")),
		  "on_pressed": Callable(module, "save") },
		{ "id": "restore", "label": "恢复原始", "on_pressed": Callable(module, "restore") },
	]
	_content.add_child(_button_row(items))
	_content.add_child(_label("修改写入 user://debug/glossary_overrides.json，不改动 res:// 或存档。"))

func _build_scene_ui(module: Object) -> void:
	_content.add_child(_label("场景导航", true))
	var loc := ""
	if module.has_method("current_location"):
		loc = module.call("current_location")
	_content.add_child(_label("当前场景：%s" % loc))
	if module.has_method("list_locations"):
		var locations := module.call("list_locations")
		_content.add_child(_label("已定义场景：%d" % locations.size()))
	var items = [
		{ "id": "refresh", "label": "刷新", "on_pressed": Callable(self, "_refresh_scene").bind(module) },
	]
	_content.add_child(_button_row(items))

func _refresh_scene(module: Object) -> void:
	_show_tab("scene")

func _build_evidence_ui(module: Object) -> void:
	_content.add_child(_label("调试证据", true))
	if module.has_method("list"):
		var items := module.call("list")
		_content.add_child(_label("证据记录：%d" % items.size()))
	var clear_items = [
		{ "id": "clear", "label": "清空证据", "on_pressed": Callable(module, "clear") },
	]
	_content.add_child(_button_row(clear_items))

func _build_generic_ui(module: Object) -> void:
	_content.add_child(_label("模块：无内置控制面板"))

func _on_close() -> void:
	if _debug_mode != null and _debug_mode.has_method("exit_debug_mode"):
		_debug_mode.call("exit_debug_mode")

func refresh() -> void:
	if not _current_tab.is_empty():
		_show_tab(_current_tab)

func hide_panel() -> void:
	hide()
