extends Control
## The shared shell of one Debug Mode page.
##
## Every page is a `VBoxContainer` with a scrollable body: a title/status line the page owns,
## a list or a form it builds, and a footer of actions. The base class exists so the pages do
## not each re-implement the same layout and so a page's *refresh* has one shape:
##
## * `refresh()` reads `mode` (the `DebugMode` node) and redraws what it shows. It is called
##   when the page is entered and when `DebugMode` says the state it depends on changed -
##   never per frame.
## * `page_entered()` is a page's chance to load something lazily (a glossary table, a scene
##   catalog) the first time it is opened, which is what keeps a debug tool from paying for
##   pages nobody looks at.
##
## A page never reaches into the scene tree for game state: everything it needs is read
## through `mode`, which is the one owner that knows the world, the tools and the settings.

const Palette := preload("res://scripts/theme/palette.gd")
const MenuStyle := preload("res://scripts/ui/menu_style.gd")
const MobileLayout := preload("res://scripts/ui/mobile_layout.gd")

var mode: Node = null
var _column: VBoxContainer
var _scroll: ScrollContainer
var _header: Label
var _footer: Label


func setup(mode_node: Node) -> void:
	mode = mode_node


func _ready() -> void:
	# The page is a container child, so its size comes from its parent; a full-rect anchor here
	# would be overwritten on the next layout pass and is not set.
	size_flags_horizontal = Control.SIZE_EXPAND_FILL
	size_flags_vertical = Control.SIZE_EXPAND_FILL
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	var root := VBoxContainer.new()
	root.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	root.size_flags_vertical = Control.SIZE_EXPAND_FILL
	root.add_theme_constant_override(&"separation", 6)
	add_child(root)
	_header = _label("", MenuStyle.ENTRY_SIZE, Palette.PAPER)
	_header.name = "Header"
	root.add_child(_header)
	_scroll = ScrollContainer.new()
	_scroll.name = "Scroll"
	_scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	MobileLayout.setup_scroll(_scroll)
	root.add_child(_scroll)
	var margin := MarginContainer.new()
	margin.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	for side in [SIDE_LEFT, SIDE_RIGHT, SIDE_TOP, SIDE_BOTTOM]:
		margin.add_theme_constant_override("margin_" + _side(side), 2)
	_scroll.add_child(margin)
	_column = VBoxContainer.new()
	_column.name = "Column"
	_column.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_column.add_theme_constant_override(&"separation", 4)
	margin.add_child(_column)
	_footer = _label("", MenuStyle.SMALL_SIZE, Palette.MUTED)
	_footer.name = "Footer"
	_footer.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_footer.max_lines_visible = 3
	root.add_child(_footer)
	_build()


## A page's own widgets. Called once, from `_ready()`; everything it shows is filled by
## `refresh()` so the constructor stays free of game state.
func _build() -> void:
	pass


func refresh() -> void:
	pass


func page_entered() -> void:
	refresh()


## A property of a tool node as text. `Object.get()` takes no default and answers null for a
## missing property, and `String()` refuses a null - a panel that draws every refresh must not
## throw because one optional field is absent.
func text_of(object: Object, property: String) -> String:
	if object == null:
		return ""
	var value: Variant = object.get(property)
	return "" if value == null else String(value)


func set_header(text: String) -> void:
	if _header != null:
		_header.text = text


func set_footer(text: String) -> void:
	if _footer != null:
		_footer.text = text


## Clears the scrollable body so a refresh can rebuild it. A page that rebuilds on every
## refresh would be wasteful; the pages that do call this only on entering or a filter change.
func clear_body() -> void:
	for child: Node in _column.get_children():
		_column.remove_child(child)
		child.queue_free()


func body() -> VBoxContainer:
	return _column


func line(text: String, size: int = MenuStyle.SMALL_SIZE, color: Color = Palette.TEXT) -> Label:
	return _label(text, size, color)


func label(text: String, size: int = MenuStyle.SMALL_SIZE, color: Color = Palette.TEXT) -> Label:
	return _label(text, size, color)


func button(text: String, action: Callable) -> Button:
	var node := Button.new()
	node.text = text
	node.focus_mode = Control.FOCUS_NONE
	node.custom_minimum_size.y = 30.0
	if MobileLayout.enabled:
		MobileLayout.enlarge(node)
	node.pressed.connect(action)
	return node


func row() -> HFlowContainer:
	var hbox := HFlowContainer.new()
	hbox.add_theme_constant_override(&"h_separation", 6)
	hbox.add_theme_constant_override(&"v_separation", 2)
	return hbox


func field(placeholder: String = "") -> LineEdit:
	var edit := LineEdit.new()
	edit.placeholder_text = placeholder
	edit.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	edit.custom_minimum_size.y = 30.0
	edit.add_theme_stylebox_override(&"normal", _input_style(Palette.MUTED))
	edit.add_theme_stylebox_override(&"focus", _input_style(Palette.EMBER))
	edit.add_theme_color_override(&"font_color", Palette.PAPER)
	edit.add_theme_color_override(&"font_placeholder_color", Palette.MUTED)
	return edit


func multiline_field(placeholder: String = "") -> TextEdit:
	var edit := TextEdit.new()
	edit.placeholder_text = placeholder
	edit.custom_minimum_size.y = 70.0
	edit.wrap_mode = TextEdit.LINE_WRAPPING_BOUNDARY
	edit.add_theme_color_override(&"font_color", Palette.PAPER)
	edit.add_theme_stylebox_override(&"normal", _input_style(Palette.MUTED))
	edit.add_theme_stylebox_override(&"focus", _input_style(Palette.EMBER))
	return edit


func rule() -> ColorRect:
	var node := MenuStyle.rule(400.0, Palette.EMBER, 1.0)
	node.custom_minimum_size.y = 1.0
	return node


func _input_style(border: Color) -> StyleBoxFlat:
	var style := StyleBoxFlat.new()
	style.bg_color = Palette.INK
	style.border_color = border
	style.set_border_width_all(1)
	style.set_content_margin_all(5.0)
	return style


func _label(text: String, size: int, color: Color) -> Label:
	var node := Label.new()
	node.text = text
	node.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	node.add_theme_color_override(&"font_color", color)
	node.add_theme_font_size_override(&"font_size", size)
	return node


func _side(side: int) -> String:
	match side:
		SIDE_LEFT:
			return "left"
		SIDE_RIGHT:
			return "right"
		SIDE_TOP:
			return "top"
	return "bottom"
