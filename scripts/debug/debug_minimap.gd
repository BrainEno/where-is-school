extends CanvasLayer
## Developer Workbench Spatial Diagnostic Minimap (F10): top-down local-coordinate
## schematic displaying building/landmark footprints and orientations, exits, spawns,
## stairs/ladders, interactables, player facing arrow + collision radius, camera
## heading cone, compass cardinals, live coordinates, FPS, and click-to-locate node
## inspection. Reads live nodes through `MinimapSnapshot` and `DebugMinimapSpatial`
## only while visible.

signal node_selected(node: Node)
signal inspect_node_requested(node: Node)

const MapCanvas := preload("res://scripts/debug/debug_minimap_canvas.gd")
const Spatial := preload("res://scripts/debug/debug_minimap_spatial.gd")
const LAYER := 49
const REFRESH_SECONDS := 0.4
const BOX_HALF_WIDTH := 174.0

var _box: PanelContainer
var _map: MapCanvas
var _title: Label
var _coords: Label
var _fps: Label
var _nearest: Label
var _legend: Label
var _selected_label: Label
var _locate_button: Button
var _hint: Label
var _timer: Timer

var _exit_count := 0
var _nearest_id := ""
var _nearest_distance := -1.0
var _interactable_count := 0
var _nearest_interactable_id := ""
var _nearest_interactable_distance := -1.0
var _spawn_count := 0
var _building_count := 0
var _player_marker_valid := false
var _player_marker := Vector3.ZERO
var _player_yaw_deg := 0.0
var _camera_yaw_deg := 0.0
var _selected_node: Node = null
var _selected_info: Dictionary = {}
var _cached_location_id := 0


func _ready() -> void:
	name = "DebugMinimap"
	layer = LAYER
	visible = false
	_box = PanelContainer.new()
	_box.name = "MapBox"
	var style := MenuStyle.panel_style()
	style.set_content_margin_all(7.0)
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
	column.add_theme_constant_override(&"separation", 3)
	_box.add_child(column)
	_title = Label.new()
	_title.name = "TitleLabel"
	_title.add_theme_color_override(&"font_color", Palette.DEBUG_TITLE)
	_title.add_theme_font_size_override(&"font_size", 13)
	column.add_child(_title)
	_map = MapCanvas.new()
	_map.name = "Map"
	_map.custom_minimum_size = Vector2(332.0, 178.0)
	_map.mouse_filter = Control.MOUSE_FILTER_STOP
	_map.canvas_clicked.connect(select_at_canvas_point)
	column.add_child(_map)
	_coords = Label.new()
	_coords.name = "CoordsLabel"
	_coords.add_theme_font_size_override(&"font_size", 12)
	_coords.add_theme_color_override(&"font_color", Palette.DEBUG_TITLE)
	column.add_child(_coords)
	_fps = Label.new()
	_fps.name = "FpsLabel"
	_fps.add_theme_font_size_override(&"font_size", 11)
	_fps.add_theme_color_override(&"font_color", Palette.LOOK_GREEN)
	_fps.text = "帧率 %d FPS" % Engine.get_frames_per_second()
	column.add_child(_fps)
	_nearest = Label.new()
	_nearest.name = "NearestLabel"
	_nearest.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_nearest.custom_minimum_size = Vector2(332.0, 0.0)
	_nearest.add_theme_font_size_override(&"font_size", 11)
	column.add_child(_nearest)
	_legend = Label.new()
	_legend.name = "LegendLabel"
	_legend.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_legend.custom_minimum_size = Vector2(332.0, 0.0)
	_legend.add_theme_font_size_override(&"font_size", 10)
	_legend.add_theme_color_override(&"font_color", Palette.LOOK_GREEN)
	column.add_child(_legend)
	var sel_row := HBoxContainer.new()
	sel_row.add_theme_constant_override(&"separation", 4)
	column.add_child(sel_row)
	_selected_label = Label.new()
	_selected_label.name = "SelectedNodeLabel"
	_selected_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_selected_label.autowrap_mode = TextServer.AUTOWRAP_OFF
	_selected_label.clip_text = true
	_selected_label.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	_selected_label.custom_minimum_size = Vector2(246.0, 0.0)
	_selected_label.max_lines_visible = 2
	_selected_label.add_theme_font_size_override(&"font_size", 10)
	_selected_label.add_theme_color_override(&"font_color", Palette.ACCENT)
	_selected_label.text = "点击地图上的建筑/出口/物件可定位节点"
	sel_row.add_child(_selected_label)
	_locate_button = Button.new()
	_locate_button.name = "LocateInspectorButton"
	_locate_button.text = "定位检视"
	_locate_button.disabled = true
	_locate_button.add_theme_font_size_override(&"font_size", 10)
	_locate_button.pressed.connect(func() -> void:
		if is_instance_valid(_selected_node):
			inspect_node_requested.emit(_selected_node)
	)
	sel_row.add_child(_locate_button)
	_hint = Label.new()
	_hint.name = "HintLabel"
	_hint.add_theme_font_size_override(&"font_size", 10)
	_hint.add_theme_color_override(&"font_color", Palette.MUTED)
	_hint.text = "左键点地图定位 · 画面右键复制地点与坐标"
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


func box_rect() -> Rect2:
	return _box.get_global_rect()


func map_rect() -> Rect2:
	return _map.get_global_rect()


func exit_count() -> int:
	return _exit_count


func building_count() -> int:
	return _building_count


func interactable_count() -> int:
	return _interactable_count


func spawn_count() -> int:
	return _spawn_count


func has_player_marker() -> bool:
	return _player_marker_valid


func player_marker_position() -> Vector3:
	return _player_marker


func player_heading_deg() -> float:
	return _player_yaw_deg


func camera_heading_deg() -> float:
	return _camera_yaw_deg


func nearest_exit_id() -> String:
	return _nearest_id


func nearest_exit_distance() -> float:
	return _nearest_distance


func nearest_interactable_id() -> String:
	return _nearest_interactable_id


func selected_node_info() -> Dictionary:
	return _selected_info


func is_refreshing() -> bool:
	return not _timer.is_stopped()


func legend_text() -> String:
	return _legend.text if _legend != null else ""


func title_text() -> String:
	return _title.text if _title != null else ""


func redraw_count() -> int:
	return _map.redraws


func point_count() -> int:
	return _map.points.size()


func coords_text() -> String:
	return _coords.text if _coords != null else ""


func fps_text() -> String:
	return _fps.text if _fps != null else ""


func compass_text() -> String:
	return "".join(_map.compass) if _map != null else ""


func toast_half_width() -> float:
	return BOX_HALF_WIDTH + 16.0


func select_building_by_name(name_substr: String) -> bool:
	var needle := name_substr.strip_edges().to_lower()
	for b: Dictionary in _map.buildings:
		var bname := String(b.get("name", ""))
		var label := String(b.get("label", ""))
		if needle in bname.to_lower() or needle in label.to_lower():
			_select_target(b.get("node") as Node, b.get("center", Vector2.ZERO), label if not label.is_empty() else bname)
			return true
	return false


func select_at_canvas_point(local_pos: Vector2) -> Dictionary:
	var best_node: Node = null
	var best_pos := Vector2.ZERO
	var best_label := ""
	var best_dist := 12.0
	for pt: Dictionary in _map.points:
		if String(pt.get("kind", "")) != "exit":
			continue
		var wp := Vector2(float(pt["x"]), float(pt["z"]))
		var d := _map.world_to_screen(wp).distance_to(local_pos)
		if d < best_dist:
			best_dist = d
			best_node = pt.get("node") as Node
			best_pos = wp
			best_label = "出口 %s" % String(pt.get("id", ""))
	if best_node == null:
		for it: Dictionary in _map.interactables:
			var wp: Vector2 = it["pos"]
			var d := _map.world_to_screen(wp).distance_to(local_pos)
			if d < best_dist:
				best_dist = d
				best_node = it.get("node") as Node
				best_pos = wp
				best_label = "交互 %s" % String(it.get("id", ""))
	if best_node == null:
		var world_click := _map.screen_to_world(local_pos)
		var best_area := INF
		for b: Dictionary in _map.buildings:
			var poly: PackedVector2Array = b.get("poly", PackedVector2Array())
			if poly.size() >= 3 and Geometry2D.is_point_in_polygon(world_click, poly):
				var area := float(b.get("area", INF))
				if area < best_area:
					best_area = area
					best_node = b.get("node") as Node
					best_pos = b.get("center", world_click)
					var lbl := String(b.get("label", ""))
					best_label = lbl if not lbl.is_empty() else String(b.get("name", ""))
	if best_node == null:
		_clear_selection()
		return {}
	return _select_target(best_node, best_pos, best_label)


func _select_target(node: Node, pos_xz: Vector2, label: String) -> Dictionary:
	if node == null or not is_instance_valid(node):
		_clear_selection()
		return {}
	_selected_node = node
	_selected_info = Spatial.describe_node_spatial(node)
	_selected_info["display_label"] = label
	_map.has_selection = true
	_map.selected_name = String(node.name)
	_map.selected_pos = pos_xz
	var pos3: Vector3 = _selected_info.get("position", Vector3.ZERO)
	var rot3: Vector3 = _selected_info.get("rotation_deg", Vector3.ZERO)
	_selected_label.text = "已选 %s · %s\n(%.1f, %.1f, %.1f) rotY=%.0f° · %s" % [
		label,
		String(_selected_info.get("node_path", "")).get_file(),
		pos3.x, pos3.y, pos3.z, rot3.y,
		String(_selected_info.get("collision", "")),
	]
	_locate_button.disabled = false
	_apply_box_height()
	_map.queue_redraw()
	node_selected.emit(node)
	return _selected_info


func _clear_selection() -> void:
	_selected_node = null
	_selected_info = {}
	_map.has_selection = false
	_map.selected_name = ""
	if _selected_label != null:
		_selected_label.text = "点击地图上的建筑/出口/物件可定位节点"
	if _locate_button != null:
		_locate_button.disabled = true
	_apply_box_height()
	_map.queue_redraw()


func _apply_box_height() -> void:
	if _box != null:
		_box.offset_bottom = _box.offset_top + _box.get_minimum_size().y


func _on_visibility_changed() -> void:
	if visible:
		_timer.start()
		_refresh()
	else:
		_timer.stop()


func _refresh() -> void:
	if not visible:
		return
	var scene := get_tree().current_scene if get_tree() != null else null
	if scene == null:
		_title.text = "方位示意图（局部坐标）"
		_coords.text = "场景不可用"
		_fps.text = "帧率 %d FPS" % Engine.get_frames_per_second()
		_apply_box_height()
		return
	var host := MinimapSnapshot.resolve_location_host(scene)
	var location := MinimapSnapshot.get_current_location(host)
	var loc_inst := location.get_instance_id() if location != null else 0
	if loc_inst != _cached_location_id:
		_cached_location_id = loc_inst
		_selected_node = null
		_selected_info = {}
		_map.has_selection = false
		_map.selected_name = ""
		_selected_label.text = "点击地图上的建筑/出口/物件可定位节点"
		_locate_button.disabled = true
	var player_info := MinimapSnapshot.sample_player(scene)
	_player_marker_valid = bool(player_info.get("valid", false))
	var feet: Vector3 = player_info.get("position", Vector3.ZERO)
	_player_yaw_deg = float(player_info.get("yaw_deg", 0.0))
	_map.player_forward = player_info.get("forward_xz", Vector2(0.0, -1.0))
	_map.player_radius = float(player_info.get("capsule_radius", 0.35))
	var cam_info := MinimapSnapshot.sample_camera(get_viewport())
	_map.has_camera = bool(cam_info.get("valid", false))
	_map.camera_forward = cam_info.get("forward_xz", Vector2(0.0, -1.0))
	_camera_yaw_deg = float(cam_info.get("yaw_deg", 0.0))
	var ctx := Spatial.describe_location_context(location, feet)
	var raw_id := String(ctx.get("location_id", ""))
	var loc_id := raw_id if not raw_id.is_empty() else "<无地点>"
	var extra_ctx := ""
	if not String(ctx.get("floor", "")).is_empty():
		extra_ctx += " · " + String(ctx["floor"])
	if not String(ctx.get("room", "")).is_empty():
		extra_ctx += " · " + String(ctx["room"])
	_title.text = "方位示意图 · %s%s（局部坐标）" % [loc_id, extra_ctx]
	var points: Array[Dictionary] = []
	if _player_marker_valid:
		_player_marker = feet
		var dir_code := MinimapSnapshot.cardinal_code(_player_yaw_deg)
		_coords.text = "主角(局部) X=%.2f Y=%.2f Z=%.2f · %s %.0f°" % [
			feet.x, feet.y, feet.z, dir_code, _player_yaw_deg
		]
		points.append({"x": feet.x, "z": feet.z, "kind": "player"})
	else:
		_coords.text = "主角节点不可用"
	var cam_dir := MinimapSnapshot.cardinal_code(_camera_yaw_deg)
	_fps.text = "帧率 %d FPS · 镜头 %s %.0f°" % [
		Engine.get_frames_per_second(), cam_dir, _camera_yaw_deg
	]
	_map.buildings = Spatial.collect_buildings(location)
	_building_count = _map.buildings.size()
	_map.spawns = Spatial.collect_spawns(location)
	_spawn_count = _map.spawns.size()
	_map.stairs = Spatial.collect_stairs(location)
	var int_info := Spatial.collect_interactables(location, feet, _player_marker_valid)
	_map.interactables = int_info["items"]
	_interactable_count = int(int_info["count"])
	_nearest_interactable_id = String(int_info["nearest_id"])
	_nearest_interactable_distance = float(int_info["nearest_distance"])
	var exit_info := MinimapSnapshot.collect_exits(location, feet, _player_marker_valid)
	_exit_count = int(exit_info.get("count", 0))
	_nearest_id = String(exit_info.get("nearest_id", ""))
	_nearest_distance = float(exit_info.get("nearest_distance", -1.0))
	var exit_nodes: Dictionary = {}
	if location != null:
		for item: Interactable in location.get_interactables():
			if item is LocationExit:
				exit_nodes[String(item.interact_id)] = item
	for exit_item: Dictionary in exit_info.get("exits", []):
		var spot: Vector2 = exit_item.get("pos", Vector2.ZERO)
		var eid := String(exit_item.get("id", ""))
		points.append({
			"x": spot.x, "z": spot.y, "kind": "exit", "id": eid,
			"n": int(exit_item.get("n", 0)), "nearest": bool(exit_item.get("nearest", false)),
			"node": exit_nodes.get(eid),
		})
	_map.points = points
	var near_text := ""
	if _exit_count == 0:
		near_text = "无出口节点"
		_legend.text = "出口：无 · 建筑 %d · 交互 %d" % [_building_count, _interactable_count]
	elif not _player_marker_valid:
		near_text = "主角不可用，未测最近出口"
		_legend.text = _legend_for(points)
	else:
		near_text = "最近出口 %s · %.1f m" % [_nearest_id, _nearest_distance]
		_legend.text = _legend_for(points)
	if not _nearest_interactable_id.is_empty() and _nearest_interactable_distance >= 0.0:
		near_text += " | 最近交互 %s %.1fm" % [_nearest_interactable_id, _nearest_interactable_distance]
	_nearest.text = near_text
	_apply_box_height()
	_map.queue_redraw()


func _legend_for(points: Array[Dictionary]) -> String:
	var entries: Array[String] = []
	for point: Dictionary in points:
		if String(point.get("kind", "")) == "exit":
			entries.append("%d %s" % [int(point.get("n", 0)), String(point.get("id", ""))])
	return "出口 %d：" % _exit_count + " · ".join(entries) + " | 建筑 %d · 出生 %d" % [_building_count, _spawn_count]
