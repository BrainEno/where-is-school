extends CanvasLayer
## The location minimap (debug mode's 方位示意图): a small top-down schematic of the
## current place - every `LocationExit` as a green dot, the player as a yellow marker
## with a crosshair - under the exact physical coordinates, refreshed from a timer
## that runs only while the layer is on screen. Purpose-built for the stuck or
## vanished player: the coordinates say where the body IS, the schematic says which
## door it is standing between. Every value is read from the nodes that own it; a
## fact the world does not have is printed as unavailable, never invented.
##
## The layer sits top-center (the strip owns top-left, the panel top-right) and is
## absent from a player's package with the rest of `scripts/debug/`. The tree walk
## runs once per tick while visible - a debug tool's cost, paid only when a
## developer is looking at it, and it can never hold a freed exit from a swapped
## location the way a cache would.

const LAYER := 49
const REFRESH_SECONDS := 0.4

var _box: PanelContainer
var _map: MapCanvas
var _title: Label
var _coords: Label
var _nearest: Label
var _hint: Label
var _timer: Timer


## The drawable surface: points arrive from `_refresh()` as world-space X/Z pairs
## with a kind, and `_draw()` fits them into the box. `points` is also the test's
## read-only handle (`point_count()`); a player point is added only when a real
## Player node was found.
class MapCanvas extends Control:
	var points: Array[Dictionary] = []

	func _draw() -> void:
		var area := Rect2(Vector2.ZERO, size)
		draw_rect(area, Color(0.03, 0.03, 0.05, 0.72), true)
		draw_rect(area, Color(0.45, 0.6, 0.8, 0.5), false, 1.0)
		var font := get_theme_default_font()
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
			else:
				draw_circle(screen, 4.0, Color(0.35, 0.85, 0.5))
				if bool(point.get("nearest", false)):
					draw_string(
						font, screen + Vector2(6.0, -6.0), String(point.get("id", "")),
						HORIZONTAL_ALIGNMENT_LEFT, -1, 12, Color(0.7, 0.95, 0.75)
					)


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
	_box.offset_left = -158.0
	_box.offset_right = 158.0
	_box.offset_top = 8.0
	_box.offset_bottom = 8.0
	add_child(_box)
	var column := VBoxContainer.new()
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
	_nearest = Label.new()
	_nearest.name = "NearestLabel"
	_nearest.add_theme_font_size_override(&"font_size", 13)
	column.add_child(_nearest)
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
	_refresh()


func set_shown(shown: bool) -> void:
	visible = shown


func toggle() -> void:
	visible = not visible


func is_shown() -> bool:
	return visible


## How many points the schematic would draw right now - the player at minimum, plus
## one per `LocationExit` of the current place. A test's read-only handle.
func point_count() -> int:
	return _map.points.size()


## The coordinate line as text - the same read-only handle style as `point_count()`,
## so a test asserts on the fact instead of a node path.
func coords_text() -> String:
	return _coords.text if _coords != null else ""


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
	var scene := get_tree().current_scene if get_tree() != null else null
	if scene == null:
		_title.text = "方位示意图"
		_coords.text = "场景不可用"
		return
	var host := scene.get_node_or_null(^"LocationHost")
	var location: Node = null
	if host != null and host.has_method("get_current"):
		location = host.call("get_current")
	var location_id := String(location.get("location_id")) if location != null else "<无地点>"
	if location_id == "<无地点>" or location_id.is_empty():
		location_id = "<无地点>"
	_title.text = "方位示意图 · %s" % location_id
	var player := scene.get_node_or_null(^"Player") as Node3D
	var points: Array[Dictionary] = []
	var nearest_id := ""
	var nearest_distance := INF
	var nearest_index := -1
	if player != null:
		var feet := player.global_position
		_coords.text = "主角 X=%.2f  Y=%.2f  Z=%.2f" % [feet.x, feet.y, feet.z]
		points.append({"x": feet.x, "z": feet.z, "kind": "player"})
	else:
		_coords.text = "主角节点不可用"
	if location != null:
		for child: Node in location.find_children("*", "", true, false):
			if not (child is LocationExit) or not (child is Node3D):
				continue
			var exit := child as LocationExit
			var spot: Vector3 = (child as Node3D).global_position
			points.append({"x": spot.x, "z": spot.z, "kind": "exit", "id": String(exit.interact_id)})
			if player != null:
				var body := player.global_position
				var gap := Vector2(body.x - spot.x, body.z - spot.z).length()
				if gap < nearest_distance:
					nearest_distance = gap
					nearest_id = String(exit.interact_id)
					nearest_index = points.size() - 1
	if nearest_index >= 0:
		points[nearest_index]["nearest"] = true
	_map.points = points
	if points.filter(func(p: Dictionary) -> bool: return String(p["kind"]) == "exit").is_empty():
		_nearest.text = "本地点没有出口节点"
	elif player == null:
		_nearest.text = "主角不可用，未测最近出口"
	else:
		_nearest.text = "最近出口 %s · %.1f m" % [nearest_id, nearest_distance]
	_map.queue_redraw()
