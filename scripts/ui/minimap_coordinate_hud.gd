class_name MinimapCoordinateHud
extends Control
## Toggleable top-down N/S/E/W minimap and live coordinate readout with clipboard copy.
##
## Enabled by default in debug builds (`OS.is_debug_build()`) so architectural,
## clipping, or rendering flicker issues can be reported with exact world coordinates,
## cardinal heading, and camera position. Toggleable at any time via M / F3 or HUD button.

const MAP_SIZE := 168.0
const ZOOM_RADII: Array[float] = [12.0, 24.0, 48.0]
const PANEL_WIDTH := 238.0
const MARGIN_TOP := 14.0
const MARGIN_RIGHT := 14.0
const COPY_FEEDBACK_SECONDS := 1.6
const TRAIL_MAX_POINTS := 64
const TRAIL_MIN_STEP := 0.45

const COLOR_BG := Color(0.11, 0.11, 0.12, 0.88)
const COLOR_CANVAS := Color(0.14, 0.145, 0.155, 0.96)
const COLOR_BORDER := Color(0.76, 0.72, 0.64, 0.72)
const COLOR_TEXT := Color(0.92, 0.89, 0.82, 1.0)
const COLOR_GRID := Color(0.85, 0.82, 0.75, 0.12)
const COLOR_FOOTPRINT := Color(0.72, 0.70, 0.65, 0.22)
const COLOR_NORTH := Color(0.90, 0.36, 0.34, 1.0)
const COLOR_PLAYER := Color(0.95, 0.42, 0.32, 1.0)
const COLOR_EXIT := Color(0.32, 0.80, 0.72, 0.95)
const COLOR_POI := Color(0.92, 0.72, 0.32, 0.92)

var _map_open: bool = false
var _dialogue_open: bool = false
var _copy_feedback_left: float = 0.0
var _zoom_index: int = 0

var _location_id: String = "unknown"
var _player_pos: Vector3 = Vector3.ZERO
var _camera_pos: Vector3 = Vector3.ZERO
var _has_camera: bool = false
var _player_yaw_deg: float = 0.0
var _player_forward_xz: Vector2 = Vector2(0.0, -1.0)
var _trail: Array[Vector2] = []
var _markers: Array[Dictionary] = []
var _footprints: Array[Rect2] = []
var _cached_location_instance_id: int = 0

var _toggle_button: Button = null
var _panel: PanelContainer = null
var _title_label: Label = null
var _zoom_button: Button = null
var _map_canvas: Control = null
var _coord_label: Label = null
var _copy_button: Button = null


func _ready() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	_map_open = OS.is_debug_build()
	_build_ui()
	_connect_signals()
	_refresh_texts()
	_apply_visibility()


func _process(delta: float) -> void:
	if _copy_feedback_left > 0.0:
		_copy_feedback_left = maxf(0.0, _copy_feedback_left - delta)
		if _copy_feedback_left <= 0.0:
			_refresh_copy_button_text()
	if not _map_open or _dialogue_open:
		return
	_sample_world_state()
	_update_coord_label()
	if _map_canvas != null:
		_map_canvas.queue_redraw()


func _unhandled_input(event: InputEvent) -> void:
	if _dialogue_open:
		return
	if not (event is InputEventKey):
		return
	var key := event as InputEventKey
	if not key.pressed or key.echo:
		return
	if key.keycode == KEY_M or key.keycode == KEY_F3:
		toggle_map()
		get_viewport().set_input_as_handled()


## Whether the minimap + coordinate panel is currently expanded.
func is_map_open() -> bool:
	return _map_open


## Explicitly expand or collapse the minimap + coordinate panel.
func set_map_open(open: bool) -> void:
	if _map_open == open:
		return
	_map_open = open
	_apply_visibility()
	_refresh_texts()


## Flip the minimap panel open or closed.
func toggle_map() -> void:
	set_map_open(not _map_open)


## Cycle minimap world radius between 12 m, 24 m, and 48 m.
func cycle_zoom() -> void:
	_zoom_index = (_zoom_index + 1) % ZOOM_RADII.size()
	_refresh_zoom_button_text()
	if _map_canvas != null:
		_map_canvas.queue_redraw()


## Current minimap world radius in metres.
func get_world_radius() -> float:
	return ZOOM_RADII[_zoom_index]


## Hide the minimap while dialogue is open so the reading band stays uncluttered.
func set_dialogue_open(open: bool) -> void:
	_dialogue_open = open
	_apply_visibility()


## Formats location, player XYZ, cardinal heading, and optional camera XYZ for bug reports.
func format_coordinate_report() -> String:
	var cardinal := _cardinal_code(_player_yaw_deg)
	var base := "[WhereIsSchool] loc=%s pos=(%.2f, %.2f, %.2f) facing=%s(%.0fdeg)" % [
		_location_id,
		_player_pos.x,
		_player_pos.y,
		_player_pos.z,
		cardinal,
		_player_yaw_deg,
	]
	if _has_camera:
		base += " cam=(%.2f, %.2f, %.2f)" % [_camera_pos.x, _camera_pos.y, _camera_pos.z]
	return base


## Copies the formatted coordinate string to the system clipboard and returns it.
func copy_coordinates() -> String:
	var payload := format_coordinate_report()
	DisplayServer.clipboard_set(payload)
	_copy_feedback_left = COPY_FEEDBACK_SECONDS
	_refresh_copy_button_text()
	return payload


## Overrides sampled coordinates directly (used by headless verification tests).
func set_debug_sample(
	loc_id: String, pos: Vector3, yaw_deg: float, cam_pos: Variant = null
) -> void:
	_location_id = loc_id
	_player_pos = pos
	_player_yaw_deg = fposmod(yaw_deg, 360.0)
	var rad := deg_to_rad(_player_yaw_deg)
	_player_forward_xz = Vector2(sin(rad), -cos(rad)).normalized()
	if cam_pos is Vector3:
		_camera_pos = cam_pos as Vector3
		_has_camera = true
	else:
		_has_camera = false
	_update_coord_label()
	if _map_canvas != null:
		_map_canvas.queue_redraw()


func _build_ui() -> void:
	var container := VBoxContainer.new()
	container.name = "MinimapDock"
	container.anchor_left = 1.0
	container.anchor_right = 1.0
	container.anchor_top = 0.0
	container.anchor_bottom = 0.0
	container.offset_left = -(PANEL_WIDTH + MARGIN_RIGHT)
	container.offset_top = MARGIN_TOP
	container.offset_right = -MARGIN_RIGHT
	container.offset_bottom = MARGIN_TOP + 340.0
	container.grow_horizontal = Control.GROW_DIRECTION_BEGIN
	container.mouse_filter = Control.MOUSE_FILTER_IGNORE
	container.add_theme_constant_override(&"separation", 6)
	add_child(container)

	var toggle_row := HBoxContainer.new()
	toggle_row.alignment = BoxContainer.ALIGNMENT_END
	toggle_row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	container.add_child(toggle_row)

	_toggle_button = Button.new()
	_toggle_button.name = "MinimapToggleButton"
	_toggle_button.focus_mode = Control.FOCUS_NONE
	_toggle_button.add_theme_font_size_override(&"font_size", 13)
	_toggle_button.pressed.connect(toggle_map)
	toggle_row.add_child(_toggle_button)

	_panel = PanelContainer.new()
	_panel.name = "MinimapPanel"
	_panel.custom_minimum_size = Vector2(PANEL_WIDTH, 0.0)
	var style := StyleBoxFlat.new()
	style.bg_color = COLOR_BG
	style.border_color = COLOR_BORDER
	style.set_border_width_all(1)
	style.set_corner_radius_all(4)
	style.set_content_margin_all(10)
	_panel.add_theme_stylebox_override(&"panel", style)
	container.add_child(_panel)

	var vbox := VBoxContainer.new()
	vbox.add_theme_constant_override(&"separation", 6)
	_panel.add_child(vbox)

	var header := HBoxContainer.new()
	header.add_theme_constant_override(&"separation", 6)
	vbox.add_child(header)

	_title_label = Label.new()
	_title_label.name = "MinimapTitle"
	_title_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_title_label.add_theme_color_override(&"font_color", COLOR_TEXT)
	_title_label.add_theme_font_size_override(&"font_size", 13)
	header.add_child(_title_label)

	_zoom_button = Button.new()
	_zoom_button.name = "MinimapZoomButton"
	_zoom_button.focus_mode = Control.FOCUS_NONE
	_zoom_button.add_theme_font_size_override(&"font_size", 11)
	_zoom_button.pressed.connect(cycle_zoom)
	header.add_child(_zoom_button)

	var center := CenterContainer.new()
	vbox.add_child(center)

	_map_canvas = Control.new()
	_map_canvas.name = "MinimapCanvas"
	_map_canvas.custom_minimum_size = Vector2(MAP_SIZE, MAP_SIZE)
	_map_canvas.draw.connect(_on_canvas_draw)
	center.add_child(_map_canvas)

	_coord_label = Label.new()
	_coord_label.name = "CoordinateReadout"
	_coord_label.add_theme_color_override(&"font_color", COLOR_TEXT)
	_coord_label.add_theme_font_size_override(&"font_size", 12)
	_coord_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	vbox.add_child(_coord_label)

	_copy_button = Button.new()
	_copy_button.name = "CopyCoordinatesButton"
	_copy_button.focus_mode = Control.FOCUS_NONE
	_copy_button.add_theme_font_size_override(&"font_size", 13)
	_copy_button.pressed.connect(copy_coordinates)
	vbox.add_child(_copy_button)


func _connect_signals() -> void:
	var loc := get_node_or_null(^"/root/Loc")
	if loc != null and loc.has_signal("locale_changed"):
		loc.connect("locale_changed", _on_locale_changed)


func _on_locale_changed(_locale: String) -> void:
	_refresh_texts()
	if _map_canvas != null:
		_map_canvas.queue_redraw()


func _refresh_texts() -> void:
	if _toggle_button != null:
		var key := "hud.minimap.hide" if _map_open else "hud.minimap.show"
		_toggle_button.text = L10n.t(key)
	if _title_label != null:
		_title_label.text = L10n.t("hud.minimap.title")
	_refresh_zoom_button_text()
	_refresh_copy_button_text()
	_update_coord_label()


func _refresh_zoom_button_text() -> void:
	if _zoom_button != null:
		_zoom_button.text = "%dm" % int(get_world_radius())


func _refresh_copy_button_text() -> void:
	if _copy_button == null:
		return
	var key := "hud.minimap.copied" if _copy_feedback_left > 0.0 else "hud.minimap.copy"
	_copy_button.text = L10n.t(key)


func _apply_visibility() -> void:
	visible = not _dialogue_open
	if _panel != null:
		_panel.visible = _map_open and not _dialogue_open


func _sample_world_state() -> void:
	var main := get_tree().current_scene
	if main == null:
		return
	var player := main.get_node_or_null(^"Player") as Node3D
	if player != null:
		_player_pos = player.global_position
		var fwd := -player.global_basis.z
		var flat := Vector2(fwd.x, fwd.z)
		if flat.length_squared() > 0.0001:
			_player_forward_xz = flat.normalized()
			_player_yaw_deg = fposmod(rad_to_deg(atan2(flat.x, -flat.y)), 360.0)
		var pos_xz := Vector2(_player_pos.x, _player_pos.z)
		if _trail.is_empty() or _trail[-1].distance_to(pos_xz) >= TRAIL_MIN_STEP:
			_trail.append(pos_xz)
			if _trail.size() > TRAIL_MAX_POINTS:
				_trail.pop_front()

	var cam := get_viewport().get_camera_3d()
	if cam != null:
		_camera_pos = cam.global_position
		_has_camera = true
	else:
		_has_camera = false

	var host := main.get_node_or_null(^"LocationHost")
	if host != null and host.has_method("get_current_location"):
		var current := host.call("get_current_location") as Node
		if current != null:
			var next_id := str(current.get("location_id"))
			if next_id.is_empty():
				next_id = current.name
			var inst_id := current.get_instance_id()
			if inst_id != _cached_location_instance_id or next_id != _location_id:
				_cached_location_instance_id = inst_id
				_location_id = next_id
				_trail.clear()
				_cache_location_geometry(current)


func _cache_location_geometry(location: Node) -> void:
	_markers.clear()
	_footprints.clear()
	for child in location.find_children("*", "Node3D", true, false):
		var node := child as Node3D
		if node == null or not node.visible:
			continue
		if node is MeshInstance3D:
			var mi := node as MeshInstance3D
			if mi.mesh != null:
				var aabb := mi.global_transform * mi.mesh.get_aabb()
				if aabb.size.x >= 0.8 and aabb.size.z >= 0.8 and aabb.size.x <= 80.0 and aabb.size.z <= 80.0:
					_footprints.append(Rect2(aabb.position.x, aabb.position.z, aabb.size.x, aabb.size.z))
			continue
		var script_obj: Variant = node.get_script()
		var script_path := str(script_obj.resource_path) if script_obj is Script else ""
		var lower_name := node.name.to_lower()
		if script_path.find("exit") >= 0 or lower_name.find("door") >= 0 or lower_name.find("stair") >= 0:
			_markers.append({"pos": Vector2(node.global_position.x, node.global_position.z), "kind": &"exit"})
		elif script_path.find("interactable") >= 0:
			_markers.append({"pos": Vector2(node.global_position.x, node.global_position.z), "kind": &"poi"})


func _update_coord_label() -> void:
	if _coord_label == null:
		return
	var dir_label := _cardinal_localized(_player_yaw_deg)
	_coord_label.text = "%s\nX: %.2f  Y: %.2f  Z: %.2f\n%s (%.0f%s)" % [
		_location_id,
		_player_pos.x,
		_player_pos.y,
		_player_pos.z,
		dir_label,
		_player_yaw_deg,
		String.chr(176),
	]


func _on_canvas_draw() -> void:
	if _map_canvas == null:
		return
	var s := _map_canvas.size
	var center := s * 0.5
	var world_radius := get_world_radius()
	var radius := minf(s.x, s.y) * 0.5 - 4.0
	var scale_px := radius / world_radius
	var px := _player_pos.x
	var pz := _player_pos.z

	_map_canvas.draw_rect(Rect2(Vector2.ZERO, s), COLOR_CANVAS)
	_draw_grid(s, center, px, pz, world_radius, scale_px)
	_draw_footprints(s, center, px, pz, scale_px)
	_draw_trail_and_markers(center, px, pz, radius, scale_px)
	_draw_player_arrow(center)
	_draw_compass_labels(s, center)
	_map_canvas.draw_rect(Rect2(Vector2.ZERO, s), COLOR_BORDER, false, 1.5)


func _draw_grid(
	s: Vector2, center: Vector2, px: float, pz: float, world_radius: float, scale_px: float
) -> void:
	var step := 4.0 if world_radius <= 24.0 else 8.0
	var wx := floorf((px - world_radius) / step) * step
	while wx <= px + world_radius:
		var sx := center.x + (wx - px) * scale_px
		if sx > 2.0 and sx < s.x - 2.0:
			_map_canvas.draw_line(Vector2(sx, 2.0), Vector2(sx, s.y - 2.0), COLOR_GRID, 1.0)
		wx += step
	var wz := floorf((pz - world_radius) / step) * step
	while wz <= pz + world_radius:
		var sy := center.y + (wz - pz) * scale_px
		if sy > 2.0 and sy < s.y - 2.0:
			_map_canvas.draw_line(Vector2(2.0, sy), Vector2(s.x - 2.0, sy), COLOR_GRID, 1.0)
		wz += step


func _draw_footprints(
	s: Vector2, center: Vector2, px: float, pz: float, scale_px: float
) -> void:
	var clip_rect := Rect2(2.0, 2.0, s.x - 4.0, s.y - 4.0)
	for fp in _footprints:
		var top_left := center + (fp.position - Vector2(px, pz)) * scale_px
		var rect := Rect2(top_left, fp.size * scale_px)
		var clipped := rect.intersection(clip_rect)
		if clipped.size.x > 0.5 and clipped.size.y > 0.5:
			_map_canvas.draw_rect(clipped, COLOR_FOOTPRINT)


func _draw_trail_and_markers(
	center: Vector2, px: float, pz: float, radius: float, scale_px: float
) -> void:
	if _trail.size() >= 2:
		var pts := PackedVector2Array()
		for pt_world in _trail:
			pts.append(center + (pt_world - Vector2(px, pz)) * scale_px)
		_map_canvas.draw_polyline(pts, Color(0.92, 0.89, 0.82, 0.35), 1.5)
	for marker in _markers:
		var mpos := marker.get("pos", Vector2.ZERO) as Vector2
		var rel := (mpos - Vector2(px, pz)) * scale_px
		if absf(rel.x) > radius - 4.0 or absf(rel.y) > radius - 4.0:
			continue
		var col := COLOR_EXIT if marker.get("kind") == &"exit" else COLOR_POI
		_map_canvas.draw_circle(center + rel, 3.2, col)


func _draw_player_arrow(center: Vector2) -> void:
	var fwd := _player_forward_xz
	var right := Vector2(-fwd.y, fwd.x)
	var tip := center + fwd * 9.0
	var left_pt := center - fwd * 5.0 - right * 5.5
	var right_pt := center - fwd * 5.0 + right * 5.5
	var arrow := PackedVector2Array([tip, left_pt, right_pt])
	_map_canvas.draw_colored_polygon(arrow, COLOR_PLAYER)
	_map_canvas.draw_polyline(PackedVector2Array([tip, left_pt, right_pt, tip]), COLOR_TEXT, 1.3)


func _draw_compass_labels(s: Vector2, center: Vector2) -> void:
	var font := get_theme_default_font()
	var fsize := 12
	var n_txt := L10n.t("hud.minimap.north")
	var s_txt := L10n.t("hud.minimap.south")
	var e_txt := L10n.t("hud.minimap.east")
	var w_txt := L10n.t("hud.minimap.west")
	_map_canvas.draw_string(font, Vector2(center.x - 5.0, 14.0), n_txt, HORIZONTAL_ALIGNMENT_CENTER, -1, fsize, COLOR_NORTH)
	_map_canvas.draw_string(font, Vector2(center.x - 5.0, s.y - 4.0), s_txt, HORIZONTAL_ALIGNMENT_CENTER, -1, fsize, COLOR_TEXT)
	_map_canvas.draw_string(font, Vector2(s.x - 16.0, center.y + 4.0), e_txt, HORIZONTAL_ALIGNMENT_LEFT, -1, fsize, COLOR_TEXT)
	_map_canvas.draw_string(font, Vector2(4.0, center.y + 4.0), w_txt, HORIZONTAL_ALIGNMENT_LEFT, -1, fsize, COLOR_TEXT)


func _cardinal_code(yaw_deg: float) -> String:
	var dirs := ["N", "NE", "E", "SE", "S", "SW", "W", "NW"]
	var idx := int(floor((fposmod(yaw_deg + 22.5, 360.0)) / 45.0)) % 8
	return dirs[idx]


func _cardinal_localized(yaw_deg: float) -> String:
	var code := _cardinal_code(yaw_deg)
	var keys := {
		"N": "hud.minimap.north",
		"S": "hud.minimap.south",
		"E": "hud.minimap.east",
		"W": "hud.minimap.west",
	}
	if keys.has(code):
		return L10n.t(keys[code])
	return L10n.t(keys[code.substr(0, 1)]) + L10n.t(keys[code.substr(1, 1)])
