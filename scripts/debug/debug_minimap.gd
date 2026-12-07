extends CanvasLayer
## The location minimap (debug mode's 方位示意图): a small top-down schematic of the
## current place - every `LocationExit` as a numbered green dot, the nearest one
## ringed in orange, the player as a yellow marker with a crosshair - with the four
## cardinals 东南西北 painted on the canvas, the exact physical coordinates and the
## frame rate under the map, and a legend that names every exit, refreshed from a
## timer that runs only while the layer is on screen. Purpose-built for the stuck or
## vanished player: the coordinates say where the body IS, the schematic says which
## door it is standing between. Every value is read from the nodes that own it; a
## fact the world does not have is printed as unavailable, never invented.
##
## Layout: a CanvasLayer has no layout pass, so the panel's offsets alone would leave
## a zero-height rect - `_apply_box_height()` sizes the box from its own minimum
## after every content change, and the box sits top-center (the strip owns top-left,
## the panel top-right, the perf strip bottom-left of it, the copy toast directly
## below it) so no debug surface overlaps another at any tested resolution.
##
## The tree is walked fresh on every tick while visible: a location swap can never
## leave a freed exit on screen, and the exit list is the current place's by
## construction. Absent from a player's package with the rest of `scripts/debug/`.

const LAYER := 49
const REFRESH_SECONDS := 0.4
const BOX_HALF_WIDTH := 158.0

var _box: PanelContainer
var _map: MapCanvas
var _title: Label
var _coords: Label
var _fps: Label
var _nearest: Label
var _legend: Label
var _hint: Label
var _timer: Timer

## Facts of the last refresh, read by the tests through the accessors below - never
## invented, never cached across a location swap.
var _exit_count := 0
var _nearest_id := ""
var _nearest_distance := -1.0
var _player_marker_valid := false
var _player_marker := Vector3.ZERO


## The drawable surface: points arrive from `_refresh()` as world-space X/Z pairs
## with a kind, and `_draw()` fits them into the box. `redraws` counts real draws so
## a test can prove the canvas painted, not just that data was staged.
class MapCanvas extends Control:
	var points: Array[Dictionary] = []
	var redraws := 0
	## The four cardinals painted on the last draw, in order 北南西东 - read by the
	## tests so a missing compass is a failing assertion, not a silent regression.
	var compass := PackedStringArray()

	func _draw() -> void:
		redraws += 1
		var area := Rect2(Vector2.ZERO, size)
		draw_rect(area, Color(0.03, 0.03, 0.05, 0.72), true)
		draw_rect(area, Color(0.45, 0.6, 0.8, 0.5), false, 1.0)
		var font := get_theme_default_font()
		# The world axes run straight onto the canvas (X right, Z down). The classroom
		# opens on its west wall and the sun comes in from -X (captured at character
		# capture: SHADE_SPOT sits on the -X side), so -X is 西, +X is 东; the top
		# edge (-Z) is 北 and the bottom (+Z) is 南. Painted before the point check so
		# an empty room still says which way is which.
		compass.clear()
		_cardinal(font, Vector2(size.x * 0.5 - 6.0, 15.0), "北", Color(1.0, 0.86, 0.45))
		_cardinal(font, Vector2(size.x * 0.5 - 6.0, size.y - 4.0), "南", Color(0.62, 0.8, 0.98))
		_cardinal(font, Vector2(5.0, size.y * 0.5), "西", Color(0.62, 0.8, 0.98))
		_cardinal(font, Vector2(size.x - 17.0, size.y * 0.5), "东", Color(0.62, 0.8, 0.98))
		if points.is_empty():
			draw_string(
				font, Vector2(10.0, size.y * 0.5 + 5.0),
				"没有可绘制的点位", HORIZONTAL_ALIGNMENT_LEFT, -1, 13, Color(0.8, 0.8, 0.85)
			)
			return
		var min_x: float = points[0]["x"]
		var max_x: float = points[0]["x"]
		var min_z: float = points[0]["z"]
		var max_z: float = points[0]["z"]
		for point: Dictionary in points:
			var px: float = point["x"]
			var pz: float = point["z"]
			min_x = minf(min_x, px)
			max_x = maxf(max_x, px)
			min_z = minf(min_z, pz)
			max_z = maxf(max_z, pz)
		var centre := Vector2((min_x + max_x) * 0.5, (min_z + max_z) * 0.5)
		var span := maxf(maxf(max_x - min_x, max_z - min_z), 2.0) * 1.35
		var scale := minf(size.x, size.y) / span
		var to_screen := func(world: Vector2) -> Vector2:
			return Vector2(size.x, size.y) * 0.5 + (world - centre) * scale
		var origin: Vector2 = to_screen.call(Vector2.ZERO)
		if origin.x > 4.0 and origin.x < size.x - 4.0:
			draw_line(Vector2(origin.x, 0.0), Vector2(origin.x, size.y), Color(1, 1, 1, 0.12), 1.0)
		if origin.y > 4.0 and origin.y < size.y - 4.0:
			draw_line(Vector2(0.0, origin.y), Vector2(size.x, origin.y), Color(1, 1, 1, 0.12), 1.0)
		for point: Dictionary in points:
			var screen: Vector2 = to_screen.call(Vector2(point["x"], point["z"]))
			if String(point.get("kind", "")) == "player":
				draw_circle(screen, 6.0, Color(1.0, 0.82, 0.25))
				draw_line(screen + Vector2(-9.0, 0.0), screen + Vector2(9.0, 0.0), Color(1.0, 0.82, 0.25), 1.0)
				draw_line(screen + Vector2(0.0, -9.0), screen + Vector2(0.0, 9.0), Color(1.0, 0.82, 0.25), 1.0)
				draw_string(
					font, screen + Vector2(10.0, -6.0), "主角", HORIZONTAL_ALIGNMENT_LEFT, -1, 13,
					Color(1.0, 0.86, 0.4)
				)
				continue
			var nearest := bool(point.get("nearest", false))
			var radius := 7.0 if nearest else 4.5
			var fill := Color(1.0, 0.55, 0.2) if nearest else Color(0.35, 0.85, 0.5)
			if nearest:
				draw_circle(screen, radius + 3.0, Color(1.0, 0.55, 0.2, 0.35))
			draw_circle(screen, radius, fill)
			var number := str(int(point.get("n", 0)))
			draw_string(
				font, screen + Vector2(radius + 3.0, -4.0), number, HORIZONTAL_ALIGNMENT_LEFT, -1, 12,
				Color(1.0, 0.75, 0.5) if nearest else Color(0.75, 0.95, 0.8)
			)

	func _cardinal(font: Font, at: Vector2, letter: String, color: Color) -> void:
		draw_string(font, at, letter, HORIZONTAL_ALIGNMENT_LEFT, -1, 13, color)
		compass.append(letter)


func _ready() -> void:
	name = "DebugMinimap"
	layer = LAYER
	visible = false
	_box = PanelContainer.new()
	_box.name = "MapBox"
	var style := MenuStyle.panel_style()
	style.set_content_margin_all(8.0)
	_box.add_theme_stylebox_override(&"panel", style)
	_box.anchor_left = 0.5
	_box.anchor_right = 0.5
	_box.anchor_top = 0.0
	_box.anchor_bottom = 0.0
	_box.offset_left = -BOX_HALF_WIDTH
	_box.offset_right = BOX_HALF_WIDTH
	_box.offset_top = 8.0
	_box.offset_bottom = 8.0
	add_child(_box)
	var column := VBoxContainer.new()
	column.name = "MinimapColumn"
	column.add_theme_constant_override(&"separation", 4)
	_box.add_child(column)
	_title = Label.new()
	_title.name = "TitleLabel"
	_title.add_theme_color_override(&"font_color", Palette.DEBUG_TITLE)
	_title.add_theme_font_size_override(&"font_size", 15)
	column.add_child(_title)
	_map = MapCanvas.new()
	_map.name = "Map"
	_map.custom_minimum_size = Vector2(300.0, 150.0)
	_map.mouse_filter = Control.MOUSE_FILTER_IGNORE
	column.add_child(_map)
	_coords = Label.new()
	_coords.name = "CoordsLabel"
	_coords.add_theme_font_size_override(&"font_size", 15)
	_coords.add_theme_color_override(&"font_color", Color(0.95, 0.9, 0.7))
	column.add_child(_coords)
	_fps = Label.new()
	_fps.name = "FpsLabel"
	_fps.add_theme_font_size_override(&"font_size", 13)
	_fps.add_theme_color_override(&"font_color", Color(0.6, 0.9, 0.7))
	# Seeded here because the refresh timer only runs while the layer is visible and
	# the mode now opens with the schematic on - the first tick corrects the value.
	_fps.text = "帧率 %d FPS" % Engine.get_frames_per_second()
	column.add_child(_fps)
	_nearest = Label.new()
	_nearest.name = "NearestLabel"
	_nearest.add_theme_font_size_override(&"font_size", 13)
	column.add_child(_nearest)
	_legend = Label.new()
	_legend.name = "LegendLabel"
	_legend.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_legend.add_theme_font_size_override(&"font_size", 11)
	_legend.add_theme_color_override(&"font_color", Color(0.7, 0.9, 0.75))
	column.add_child(_legend)
	_hint = Label.new()
	_hint.name = "HintLabel"
	_hint.add_theme_font_size_override(&"font_size", 12)
	_hint.add_theme_color_override(&"font_color", Color(0.65, 0.75, 0.85))
	_hint.text = "游戏画面右键单击：展示并复制地点与坐标"
	column.add_child(_hint)
	_timer = Timer.new()
	_timer.name = "RefreshTimer"
	_timer.wait_time = REFRESH_SECONDS
	add_child(_timer)
	_timer.timeout.connect(_refresh)
	visibility_changed.connect(_on_visibility_changed)
	_apply_box_height()
	_refresh()


func set_shown(shown: bool) -> void:
	visible = shown


func toggle() -> void:
	visible = not visible


func is_shown() -> bool:
	return visible


## The panel's real on-screen rectangle - the layout fact a test asserts on, not the
## offsets that were configured.
func box_rect() -> Rect2:
	return _box.get_global_rect()


## The canvas's real on-screen rectangle.
func map_rect() -> Rect2:
	return _map.get_global_rect()


## How many `LocationExit` nodes the current place has, as discovered this refresh.
func exit_count() -> int:
	return _exit_count


## Whether a player point was plotted (a real Player node was found).
func has_player_marker() -> bool:
	return _player_marker_valid


## Where the player marker was plotted, in world space.
func player_marker_position() -> Vector3:
	return _player_marker


## The nearest exit's id, or "" when the place has no exits or no player to measure from.
func nearest_exit_id() -> String:
	return _nearest_id


## The nearest exit's horizontal distance in metres, or -1 when there is none.
func nearest_exit_distance() -> float:
	return _nearest_distance


## Whether the refresh timer is running (it runs only while the layer is visible).
func is_refreshing() -> bool:
	return not _timer.is_stopped()


## The legend naming every exit of the current place.
func legend_text() -> String:
	return _legend.text if _legend != null else ""


## The header line carrying the current location id.
func title_text() -> String:
	return _title.text if _title != null else ""


## How many times the canvas has actually painted.
func redraw_count() -> int:
	return _map.redraws


## How many points the schematic would draw right now - the player at minimum, plus
## one per `LocationExit` of the current place. Kept for the earlier assertion.
func point_count() -> int:
	return _map.points.size()


## The coordinate line as text - the same read-only handle style as `point_count()`,
## so a test asserts on the fact instead of a node path.
func coords_text() -> String:
	return _coords.text if _coords != null else ""


## The frame-rate line under the coordinates.
func fps_text() -> String:
	return _fps.text if _fps != null else ""


## The four cardinals the canvas painted on its last draw (北南西东 in map order).
func compass_text() -> String:
	return "".join(_map.compass) if _map != null else ""


## The copy-toast's half-width: this box's column plus a margin, so the toast sits
## top-center directly below the box - never over the panel (right), the strip
## (left) or the box itself, at any resolution where the box clears the panel.
func toast_half_width() -> float:
	return BOX_HALF_WIDTH + 16.0


## PanelContainer under a CanvasLayer never gets a layout pass of its own: the
## offsets above would leave a zero-height rect no child could draw in. Size the box
## from its own minimum instead, after every content change.
func _apply_box_height() -> void:
	_box.offset_bottom = _box.offset_top + _box.get_minimum_size().y


func _on_visibility_changed() -> void:
	if visible:
		_timer.start()
		_refresh()
	else:
		_timer.stop()


## Reads the world once per tick: place, body, exits - every value straight from
## the nodes that own it, nothing cached across a location swap.
func _refresh() -> void:
	if not visible:
		return
	_fps.text = "帧率 %d FPS" % Engine.get_frames_per_second()
	var scene := get_tree().current_scene if get_tree() != null else null
	if scene == null:
		_title.text = "方位示意图（局部坐标）"
		_coords.text = "场景不可用"
		_apply_box_height()
		return
	var host := scene.get_node_or_null(^"LocationHost")
	var location: Node = null
	if host != null and host.has_method("get_current"):
		location = host.call("get_current")
	var location_id := String(location.get("location_id")) if location != null else "<无地点>"
	if location_id.is_empty():
		location_id = "<无地点>"
	# 标题与坐标都写明"局部"：每个地点是一套独立坐标系（舞台制），
	# 跨地点比较 XYZ 会得出"两个空间叠在同一坐标"的错觉（见排查报告）。
	_title.text = "方位示意图 · %s（局部坐标）" % location_id
	var player := scene.get_node_or_null(^"Player") as Node3D
	var points: Array[Dictionary] = []
	_exit_count = 0
	_nearest_id = ""
	_nearest_distance = -1.0
	_player_marker_valid = player != null
	if player != null:
		var feet := player.global_position
		_player_marker = feet
		_coords.text = "主角(局部) X=%.2f  Y=%.2f  Z=%.2f" % [feet.x, feet.y, feet.z]
		points.append({"x": feet.x, "z": feet.z, "kind": "player"})
	else:
		_coords.text = "主角节点不可用"
	var nearest_index := -1
	if location != null:
		for child: Node in location.find_children("*", "", true, false):
			if not (child is LocationExit) or not (child is Node3D):
				continue
			var exit := child as LocationExit
			var spot: Vector3 = (child as Node3D).global_position
			_exit_count += 1
			points.append({
				"x": spot.x,
				"z": spot.z,
				"kind": "exit",
				"id": String(exit.interact_id),
				"n": _exit_count,
			})
			if player != null:
				var body := player.global_position
				var gap := Vector2(body.x - spot.x, body.z - spot.z).length()
				if _nearest_distance < 0.0 or gap < _nearest_distance:
					_nearest_distance = gap
					_nearest_id = String(exit.interact_id)
					nearest_index = points.size() - 1
	if nearest_index >= 0:
		points[nearest_index]["nearest"] = true
	_map.points = points
	if _exit_count == 0:
		_nearest.text = "本地点没有出口节点"
		_legend.text = "出口：无（本地点没有出口节点）"
	elif player == null:
		_nearest.text = "主角不可用，未测最近出口"
		_legend.text = _legend_for(points)
	else:
		_nearest.text = "最近出口 %s · %.1f m" % [_nearest_id, _nearest_distance]
		_legend.text = _legend_for(points)
	_apply_box_height()
	_map.queue_redraw()


func _legend_for(points: Array[Dictionary]) -> String:
	var entries: Array[String] = []
	for point: Dictionary in points:
		if String(point.get("kind", "")) == "exit":
			entries.append("%d %s" % [int(point.get("n", 0)), String(point.get("id", ""))])
	return "出口 %d 个：" % _exit_count + " · ".join(entries)
