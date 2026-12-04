extends CanvasLayer
## The always-on strip: frame rate, the worst frame, stalls, a trend sparkline and the last
## thing each tool did.
##
## It sits **below** the panel window (layer 78 against the panel's 80) so the window covers it
## instead of the two fighting for the same corner, and it can be hidden in one call for a clean
## capture. It is deliberately thin and monospaced-ish: it is read in a glance while playing,
## not studied.
##
## **Cost.** The strip redraws on a timer that only runs while the strip is visible, and it reads
## values that `DebugMode` already has - it never samples `Performance` itself, and it never
## walks the tree. `DebugMode` measures the strip's own `_process` cost and the performance page
## shows it, because "the debug overlay is causing the stutter" should be answerable.
##
## **What it says about data it cannot get.** A number the engine does not expose is not shown.
## The strip has no "GPU %" or "CPU %" line at all, rather than a plausible-looking zero.

const Palette := preload("res://scripts/theme/palette.gd")
const MenuStyle := preload("res://scripts/ui/menu_style.gd")
const DebugKeys := preload("res://scripts/debug/debug_keys.gd")

const REFRESH_SECONDS := 0.2
const STRIP_HEIGHT := 62.0

var mode: Node = null
var visible_strip := true

var _root: Control
var _panel: PanelContainer
var _lines: Array[Label] = []
var _spark: Control
var _timer: Timer


func _ready() -> void:
	name = "DebugOverlay"
	layer = 78
	process_mode = Node.PROCESS_MODE_ALWAYS
	_root = Control.new()
	_root.name = "Root"
	_root.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_root.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_root)
	_panel = PanelContainer.new()
	_panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var style := StyleBoxFlat.new()
	style.bg_color = Color(Palette.INK, 0.72)
	style.border_color = Color(Palette.EMBER, 0.5)
	style.border_width_bottom = 1
	style.set_content_margin_all(6.0)
	_panel.add_theme_stylebox_override(&"panel", style)
	_root.add_child(_panel)
	var row := HBoxContainer.new()
	row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	row.add_theme_constant_override(&"separation", 10)
	_panel.add_child(row)
	var column := VBoxContainer.new()
	column.mouse_filter = Control.MOUSE_FILTER_IGNORE
	column.add_theme_constant_override(&"separation", 0)
	column.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_child(column)
	for index in 4:
		var label := Label.new()
		label.mouse_filter = Control.MOUSE_FILTER_IGNORE
		label.add_theme_color_override(&"font_color", Palette.PAPER if index == 0 else Palette.MUTED)
		label.add_theme_font_size_override(&"font_size", MenuStyle.BODY_SIZE if index == 0 else MenuStyle.SMALL_SIZE)
		column.add_child(label)
		_lines.append(label)
	_spark = Control.new()
	_spark.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_spark.custom_minimum_size = Vector2(120.0, STRIP_HEIGHT - 12.0)
	_spark.draw.connect(_draw_spark)
	row.add_child(_spark)
	_timer = Timer.new()
	_timer.name = "Refresh"
	_timer.wait_time = REFRESH_SECONDS
	_timer.process_mode = Node.PROCESS_MODE_ALWAYS
	_timer.timeout.connect(refresh)
	add_child(_timer)
	_timer.start(REFRESH_SECONDS)
	set_strip_visible(visible_strip)


func setup(mode_node: Node) -> void:
	mode = mode_node


func set_strip_visible(value: bool) -> void:
	visible_strip = value
	if _root != null:
		_root.visible = value
	if _timer != null and not value:
		_timer.stop()
	elif _timer != null:
		_timer.start(REFRESH_SECONDS)


func is_strip_visible() -> bool:
	return visible_strip and _root != null and _root.visible


func refresh() -> void:
	if mode == null or _lines.is_empty() or not is_strip_visible():
		return
	var summary: Dictionary = mode.call("overlay_text")
	_lines[0].text = String(summary.get("headline", ""))
	_lines[1].text = String(summary.get("frames", ""))
	_lines[2].text = String(summary.get("last", ""))
	_lines[3].text = String(summary.get("keys", ""))
	_spark.queue_redraw()


func _draw_spark() -> void:
	if mode == null:
		return
	var rect := Rect2(Vector2.ZERO, _spark.size)
	_spark.draw_rect(rect, Color(Palette.INK, 0.0), true)
	var trend: Array = mode.call("fps_trend")
	if trend.size() < 2:
		return
	var peak := 1.0
	for value: float in trend:
		peak = maxf(peak, value)
	var step := rect.size.x / float(trend.size() - 1)
	var points := PackedVector2Array()
	for index in trend.size():
		var value := float(trend[index])
		points.append(Vector2(
			rect.size.x - step * float(trend.size() - 1 - index),
			rect.size.y - (value / peak) * rect.size.y
		))
	_spark.draw_polyline(points, Palette.LOOK_GREEN, 1.5, true)
