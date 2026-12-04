extends CanvasLayer
## Debug Mode's main window: one place for the developer tools, built from small pages.
##
## The window is deliberately *not* one giant script. `DebugMode` owns the lifetime and the
## state; this node owns the presentation of that state and nothing else, and each page is its
## own `Control` in `scripts/debug/pages/`. A page is handed the `DebugMode` node (the single
## source of truth) and the few services it uses, draws itself once, and refreshes only when
## something it shows changed - `DebugMode` tells it, or its own visible list is rebuilt when a
## filter changes. No page walks the scene tree per frame.
##
## **Why a CanvasLayer at layer 80.** The game's UI lives on `main.tscn`'s own layers (the
## dialogue band, the HUD, the fade). The window has to sit above them without joining them, be
## hideable in one call for a clean screenshot, and never take a click meant for the game: the
## root `Control` ignores input, the window itself stops it, and the tab rail and page bodies
## are ordinary Controls. `DebugMode` hides this layer for a capture and restores it, so the
## screenshot path does not depend on which page is open.
##
## **What it does not do.** It does not pause the game, change a story flag, write a save, or
## run anything while it is closed. Every page reads; the only writers are the tools' own
## buttons (glossary save, evidence file, recording start/stop), each of which reports what it
## did in the status line at the bottom.

signal page_changed(page: StringName)

const Palette := preload("res://scripts/theme/palette.gd")
const MenuStyle := preload("res://scripts/ui/menu_style.gd")
const MobileLayout := preload("res://scripts/ui/mobile_layout.gd")
const KeyboardArea := preload("res://scripts/story_editor/keyboard_area.gd")

const PANEL_WIDTH := 760.0
const PANEL_HEIGHT := 520.0
const EDGE := 16.0
const TAB_HEIGHT := 38.0

var _root: Control
var _frame: PanelContainer
var _tabs: HFlowContainer
var _body: Control
var _status: Label
var _tabs_by_page: Dictionary[StringName, Button] = {}
var _pages: Dictionary[StringName, Control] = {}
var _current: StringName = &""
var _mode: Node
var _open := false


## `mode` is the `DebugMode` node: the page controllers read it as their state. Nothing here
## assumes a particular world; a missing owner is a page's own empty state.
func setup(mode: Node) -> void:
	_mode = mode


func _ready() -> void:
	name = "DebugPanel"
	layer = 80
	process_mode = Node.PROCESS_MODE_ALWAYS
	_root = Control.new()
	_root.name = "Root"
	_root.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_root.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_root)
	_build()
	_root.hide()


func _build() -> void:
	_frame = PanelContainer.new()
	_frame.name = "Window"
	var style := MenuStyle.panel_style()
	style.bg_color = Palette.SHEET
	style.border_color = Palette.EMBER
	style.set_border_width_all(1)
	style.set_content_margin_all(10.0)
	_frame.add_theme_stylebox_override(&"panel", style)
	_root.add_child(_frame)
	var column := VBoxContainer.new()
	column.add_theme_constant_override(&"separation", 6)
	_frame.add_child(column)
	var header := HBoxContainer.new()
	column.add_child(header)
	var title := Label.new()
	title.name = "Title"
	title.text = "开发者调试模式"
	title.add_theme_color_override(&"font_color", Palette.PAPER)
	title.add_theme_font_size_override(&"font_size", MenuStyle.ENTRY_SIZE)
	header.add_child(title)
	header.add_child(_spacer())
	_status = Label.new()
	_status.name = "Status"
	_status.text = ""
	_status.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_status.max_lines_visible = 2
	_status.add_theme_color_override(&"font_color", Palette.MUTED)
	_status.add_theme_font_size_override(&"font_size", MenuStyle.SMALL_SIZE)
	_status.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	header.add_child(_status)
	var close := _button("关闭", _close)
	close.name = "Close"
	header.add_child(close)
	_tabs = HFlowContainer.new()
	_tabs.name = "Tabs"
	_tabs.add_theme_constant_override(&"h_separation", 4)
	_tabs.add_theme_constant_override(&"v_separation", 4)
	column.add_child(_tabs)
	# A `MarginContainer` rather than a bare `Control`: it stretches whatever page is in it to the
	# space it was given, which is what lets a page anchor itself full-rect and scroll inside.
	_body = MarginContainer.new()
	_body.name = "Body"
	_body.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_body.mouse_filter = Control.MOUSE_FILTER_PASS
	column.add_child(_body)
	_frame.size = Vector2(PANEL_WIDTH, PANEL_HEIGHT)


func _spacer() -> Control:
	var spacer := Control.new()
	spacer.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	spacer.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return spacer


## Adds a page. `page` is any Control that has `refresh()`; the tab rail is built from the
## order they are added, which is the order the panel lists its tools.
func add_page(id: StringName, label: String, page: Control) -> void:
	if _pages.has(id):
		return
	_pages[id] = page
	page.name = "Page_" + String(id)
	page.hide()
	# Inside a container the size comes from the container, not from anchors; setting both
	# makes the page fight its parent on the first layout pass.
	page.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	page.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_body.add_child(page)
	var tab := _button(label, func() -> void: show_page(id))
	tab.name = "Tab_" + String(id)
	_tabs.add_child(tab)
	_tabs_by_page[id] = tab
	if _current == &"":
		show_page(id)
	elif not _open:
		page.hide()


func show_page(id: StringName) -> void:
	if not _pages.has(id):
		return
	for key: StringName in _pages:
		(_pages[key] as Control).visible = key == id
	for key: StringName in _tabs_by_page:
		var tab := _tabs_by_page[key]
		tab.add_theme_color_override(
			&"font_color", Palette.PAPER if key == id else Palette.MUTED
		)
	_current = id
	var page := _pages[id]
	if page.has_method("page_entered"):
		page.call("page_entered")
	page_changed.emit(id)


func current_page() -> StringName:
	return _current


func set_status(text: String) -> void:
	if _status != null:
		_status.text = text


## Opens the window, or says it is already open. The window is placed by `_fit()` from the
## usable area, so a resized window, a phone's safe-area inset or a raised keyboard all put it
## somewhere a person can reach - and the placement only writes when it changed.
func open() -> void:
	if _open:
		return
	_open = true
	_root.show()
	_fit()
	if _current != &"" and _pages.has(_current):
		var page := _pages[_current]
		if page.has_method("page_entered"):
			page.call("page_entered")


func close() -> void:
	if not _open:
		return
	_open = false
	_root.hide()


func is_open() -> bool:
	return _open


func toggle() -> bool:
	if _open:
		close()
	else:
		open()
	return _open


## Called by `DebugMode` when a shortcut changed and the tab labels should say so; a page that
## shows keys redraws itself on `page_entered`, so this only has to refresh the page in view.
func refresh_current() -> void:
	if _current != &"" and _pages.has(_current):
		var page := _pages[_current]
		if page.has_method("refresh"):
			page.call("refresh")


## Refreshes every page - used after a scene change, where several pages' data is stale at
## once. Pages refresh from the `DebugMode` node, never from the tree.
func refresh_all() -> void:
	for key: StringName in _pages:
		var page := _pages[key]
		if page.has_method("refresh"):
			page.call("refresh")


func _fit() -> void:
	if _frame == null:
		return
	var area := KeyboardArea.usable_rect(_root, _open)
	area = area.grow(-EDGE)
	var width := minf(PANEL_WIDTH, area.size.x)
	var height := minf(PANEL_HEIGHT, area.size.y)
	_frame.size = Vector2(width, height)
	_frame.position = Vector2(
		area.position.x + maxf((area.size.x - width) * 0.5, 0.0),
		area.position.y + maxf((area.size.y - height) * 0.5, 0.0),
	)


func _process(_delta: float) -> void:
	if _open:
		_fit()


func _unhandled_input(event: InputEvent) -> void:
	if not _open:
		return
	if event.is_action_pressed(&"ui_cancel") and not event.is_echo():
		get_viewport().set_input_as_handled()
		close()


func _close() -> void:
	close()


func _button(text: String, action: Callable) -> Button:
	var button := Button.new()
	button.text = text
	button.focus_mode = Control.FOCUS_NONE
	button.custom_minimum_size.y = TAB_HEIGHT
	if MobileLayout.enabled:
		MobileLayout.enlarge(button)
	button.pressed.connect(action)
	return button
