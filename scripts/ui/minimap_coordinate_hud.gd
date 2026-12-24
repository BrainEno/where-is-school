class_name MinimapCoordinateHud
extends Control
## Toggleable top-down N/S/E/W minimap and live coordinate readout with clipboard copy.
##
## Samples real runtime nodes through `MinimapSnapshot` (shared with `DebugMinimap`),
## using `LocationHost.get_current()` and `LocationHost.location_entered` so location
## changes clear stale trails, markers, and structural footprints immediately.

const MAP_SIZE := 168.0
const ZOOM_RADII: Array[float] = [12.0, 24.0, 48.0]
const PANEL_WIDTH := 238.0
const MARGIN_TOP := 14.0
const MARGIN_RIGHT := 14.0
const COPY_FEEDBACK_SECONDS := 1.6
const SAMPLE_INTERVAL := 0.10
const TRAIL_MAX_POINTS := 64
const TRAIL_MIN_STEP := 0.45
const POS_EPSILON_SQ := 0.000025
const YAW_EPSILON_DEG := 0.5

var _map_open: bool = false
var _dialogue_open: bool = false
var _copy_feedback_left: float = 0.0
var _sample_accum: float = 0.0
var _zoom_index: int = 0
var _redraw_count: int = 0

var _connected_host: Node = null
var _cached_location_instance_id: int = 0
var _has_location: bool = false
var _location_id: String = ""
var _has_player: bool = false
var _player_pos: Vector3 = Vector3.ZERO
var _camera_pos: Vector3 = Vector3.ZERO
var _has_camera: bool = false
var _player_yaw_deg: float = 0.0
var _player_forward_xz: Vector2 = Vector2(0.0, -1.0)
var _trail: Array[Vector2] = []
var _markers: Array[Dictionary] = []
var _footprints: Array[PackedVector2Array] = []
var _compass_labels: PackedStringArray = PackedStringArray()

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
	if _map_open and not _dialogue_open:
		_sample_world_state(true)


func _exit_tree() -> void:
	_disconnect_host()


func _process(delta: float) -> void:
	if _copy_feedback_left > 0.0:
		_copy_feedback_left = maxf(0.0, _copy_feedback_left - delta)
		if _copy_feedback_left <= 0.0:
			_refresh_copy_button_text()
	if not _map_open or _dialogue_open:
		return
	_sample_accum += delta
	if _sample_accum < SAMPLE_INTERVAL:
		return
	_sample_accum = 0.0
	_sample_world_state(false)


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
	if _map_open and not _dialogue_open:
		_sample_accum = 0.0
		_sample_world_state(true)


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
	if _map_open and not _dialogue_open:
		_sample_accum = 0.0
		_sample_world_state(true)


## Immediately samples the live scene without waiting for the throttle interval.
func refresh_now() -> void:
	_sample_accum = 0.0
	_sample_world_state(true)


func has_location() -> bool: return _has_location
func get_location_id() -> String: return _location_id
func get_footprint_count() -> int: return _footprints.size()
func get_marker_count() -> int: return _markers.size()
func get_trail_point_count() -> int: return _trail.size()
func get_redraw_count() -> int: return _redraw_count
func get_panel_rect() -> Rect2: return _panel.get_global_rect() if _panel != null else Rect2()
func get_toggle_rect() -> Rect2: return _toggle_button.get_global_rect() if _toggle_button != null else Rect2()
func get_coord_text() -> String: return _coord_label.text if _coord_label != null else ""
func get_compass_labels() -> PackedStringArray: return _compass_labels


func get_exit_marker_count() -> int:
	var count := 0
	for marker: Dictionary in _markers:
		if marker.get("kind") == &"exit":
			count += 1
	return count


## Formats location, player XYZ, cardinal heading, and optional camera XYZ for bug reports.
func format_coordinate_report() -> String:
	var loc_token := _location_id if _has_location else "none"
	var cardinal := MinimapSnapshot.cardinal_code(_player_yaw_deg)
	var base := "[WhereIsSchool] loc=%s pos=(%.2f, %.2f, %.2f) facing=%s(%.0fdeg)" % [
		loc_token,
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
	_sample_world_state(false)
	var payload := format_coordinate_report()
	DisplayServer.clipboard_set(payload)
	_copy_feedback_left = COPY_FEEDBACK_SECONDS
	_refresh_copy_button_text()
	return payload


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
	style.bg_color = Color(Palette.INK_WASH, 0.90)
	style.border_color = Color(Palette.MUTED, 0.72)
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
	_title_label.add_theme_color_override(&"font_color", Palette.TEXT)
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
	_coord_label.add_theme_color_override(&"font_color", Palette.TEXT)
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


func _ensure_host_connected(host: Node) -> void:
	if host == _connected_host and is_instance_valid(_connected_host):
		return
	_disconnect_host()
	if host == null or not is_instance_valid(host):
		return
	if host.has_signal("location_entered"):
		var cb := Callable(self, "_on_location_entered")
		if not host.is_connected("location_entered", cb):
			host.connect("location_entered", cb)
		_connected_host = host


func _disconnect_host() -> void:
	if _connected_host != null and is_instance_valid(_connected_host):
		var cb := Callable(self, "_on_location_entered")
		if _connected_host.is_connected("location_entered", cb):
			_connected_host.disconnect("location_entered", cb)
	_connected_host = null


func _on_location_entered(location: LocationRoot, _spawn_id: StringName) -> void:
	var changed := _sync_location(location)
	if changed or (_map_open and not _dialogue_open):
		_sample_world_state(true)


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


func _sample_world_state(force_redraw: bool) -> void:
	var tree := get_tree()
	var scene: Node = tree.current_scene if tree != null else null
	var dirty := force_redraw

	var host := MinimapSnapshot.resolve_location_host(scene)
	_ensure_host_connected(host)
	var current := MinimapSnapshot.get_current_location(host)
	if _sync_location(current):
		dirty = true

	if _sample_player_state(scene):
		dirty = true

	var cam_info := MinimapSnapshot.sample_camera(get_viewport())
	var next_has_cam := bool(cam_info.get("valid", false))
	var next_cam_pos: Vector3 = cam_info.get("position", Vector3.ZERO)
	if next_has_cam != _has_camera or (
		next_has_cam and next_cam_pos.distance_squared_to(_camera_pos) > POS_EPSILON_SQ
	):
		_has_camera = next_has_cam
		_camera_pos = next_cam_pos
		dirty = true

	if dirty:
		_update_coord_label()
		if _map_canvas != null and _map_open and not _dialogue_open:
			_map_canvas.queue_redraw()


func _sample_player_state(scene: Node) -> bool:
	var info := MinimapSnapshot.sample_player(scene)
	var next_valid := bool(info.get("valid", false))
	var next_pos: Vector3 = info.get("position", Vector3.ZERO)
	var next_fwd: Vector2 = info.get("forward_xz", Vector2(0.0, -1.0))
	var next_yaw := float(info.get("yaw_deg", 0.0))
	var changed := next_valid != _has_player
	if next_valid:
		if next_pos.distance_squared_to(_player_pos) > POS_EPSILON_SQ:
			changed = true
		var yaw_diff := absf(fposmod(next_yaw - _player_yaw_deg + 180.0, 360.0) - 180.0)
		if yaw_diff >= YAW_EPSILON_DEG:
			changed = true
	_has_player = next_valid
	_player_pos = next_pos
	_player_forward_xz = next_fwd
	_player_yaw_deg = next_yaw
	if next_valid and _has_location:
		var pos_xz := Vector2(_player_pos.x, _player_pos.z)
		if _trail.is_empty() or _trail[-1].distance_to(pos_xz) >= TRAIL_MIN_STEP:
			_trail.append(pos_xz)
			if _trail.size() > TRAIL_MAX_POINTS:
				_trail.pop_front()
			changed = true
	return changed


func _sync_location(location: LocationRoot) -> bool:
	if location == null or not is_instance_valid(location):
		if not _has_location and _cached_location_instance_id == 0 and _trail.is_empty():
			return false
		_cached_location_instance_id = 0
		_has_location = false
		_location_id = ""
		_trail.clear()
		_markers.clear()
		_footprints.clear()
		return true
	var inst_id := location.get_instance_id()
	var next_id := MinimapSnapshot.get_location_id(location)
	if inst_id == _cached_location_instance_id and next_id == _location_id and _has_location:
		return false
	_cached_location_instance_id = inst_id
	_location_id = next_id
	_has_location = not next_id.is_empty()
	_trail.clear()
	_markers = MinimapSnapshot.collect_markers(location)
	_footprints = MinimapSnapshot.collect_structural_footprints(location)
	return true


func _update_coord_label() -> void:
	if _coord_label == null:
		return
	var loc_display := _location_id if _has_location else L10n.t("hud.minimap.no_location")
	var dir_label := _cardinal_localized(_player_yaw_deg)
	_coord_label.text = "%s\nX: %.2f  Y: %.2f  Z: %.2f\n%s (%.0f%s)" % [
		loc_display,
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
	_redraw_count += 1
	var s := _map_canvas.size
	var center := s * 0.5
	var world_radius := get_world_radius()
	var radius := minf(s.x, s.y) * 0.5 - 4.0
	var scale_px := radius / world_radius
	var px := _player_pos.x
	var pz := _player_pos.z

	_map_canvas.draw_rect(Rect2(Vector2.ZERO, s), Palette.INK)
	_draw_grid(s, center, px, pz, world_radius, scale_px)
	_draw_footprints(s, center, px, pz, scale_px)
	_draw_trail_and_markers(center, px, pz, radius, scale_px)
	_draw_player_arrow(center)
	_draw_compass_labels(s, center)
	_map_canvas.draw_rect(Rect2(Vector2.ZERO, s), Color(Palette.MUTED, 0.72), false, 1.5)


func _draw_grid(
	s: Vector2, center: Vector2, px: float, pz: float, world_radius: float, scale_px: float
) -> void:
	var grid_col := Color(Palette.MUTED, 0.16)
	var step := 4.0 if world_radius <= 24.0 else 8.0
	var wx := floorf((px - world_radius) / step) * step
	while wx <= px + world_radius:
		var sx := center.x + (wx - px) * scale_px
		if sx > 2.0 and sx < s.x - 2.0:
			_map_canvas.draw_line(Vector2(sx, 2.0), Vector2(sx, s.y - 2.0), grid_col, 1.0)
		wx += step
	var wz := floorf((pz - world_radius) / step) * step
	while wz <= pz + world_radius:
		var sy := center.y + (wz - pz) * scale_px
		if sy > 2.0 and sy < s.y - 2.0:
			_map_canvas.draw_line(Vector2(2.0, sy), Vector2(s.x - 2.0, sy), grid_col, 1.0)
		wz += step


func _draw_footprints(
	s: Vector2, center: Vector2, px: float, pz: float, scale_px: float
) -> void:
	var clip_poly := PackedVector2Array([
		Vector2(2.0, 2.0),
		Vector2(s.x - 2.0, 2.0),
		Vector2(s.x - 2.0, s.y - 2.0),
		Vector2(2.0, s.y - 2.0),
	])
	var fill_col := Color(Palette.MUTED, 0.24)
	var edge_col := Color(Palette.PAPER, 0.36)
	var origin := Vector2(px, pz)
	for fp: PackedVector2Array in _footprints:
		var screen_pts := PackedVector2Array()
		for world_pt: Vector2 in fp:
			screen_pts.append(center + (world_pt - origin) * scale_px)
		for clipped: PackedVector2Array in Geometry2D.intersect_polygons(screen_pts, clip_poly):
			if clipped.size() < 3:
				continue
			_map_canvas.draw_colored_polygon(clipped, fill_col)
			var ring := clipped.duplicate()
			ring.append(clipped[0])
			_map_canvas.draw_polyline(ring, edge_col, 1.0)


func _draw_trail_and_markers(
	center: Vector2, px: float, pz: float, radius: float, scale_px: float
) -> void:
	var origin := Vector2(px, pz)
	if _trail.size() >= 2:
		var pts := PackedVector2Array()
		for pt_world: Vector2 in _trail:
			pts.append(center + (pt_world - origin) * scale_px)
		_map_canvas.draw_polyline(pts, Color(Palette.PAPER, 0.40), 1.5)
	for marker: Dictionary in _markers:
		var mpos := marker.get("pos", Vector2.ZERO) as Vector2
		var rel := (mpos - origin) * scale_px
		if absf(rel.x) > radius - 4.0 or absf(rel.y) > radius - 4.0:
			continue
		var col := Palette.LOOK_GREEN if marker.get("kind") == &"exit" else Palette.DEBUG_TITLE
		_map_canvas.draw_circle(center + rel, 3.2, col)


func _draw_player_arrow(center: Vector2) -> void:
	var fwd := _player_forward_xz
	var right := Vector2(-fwd.y, fwd.x)
	var tip := center + fwd * 9.0
	var left_pt := center - fwd * 5.0 - right * 5.5
	var right_pt := center - fwd * 5.0 + right * 5.5
	var arrow := PackedVector2Array([tip, left_pt, right_pt])
	_map_canvas.draw_colored_polygon(arrow, Palette.ACCENT)
	_map_canvas.draw_polyline(PackedVector2Array([tip, left_pt, right_pt, tip]), Palette.TEXT, 1.3)


func _draw_compass_labels(s: Vector2, center: Vector2) -> void:
	var font := get_theme_default_font()
	var fsize := 12
	var n_txt := L10n.t("hud.minimap.north")
	var s_txt := L10n.t("hud.minimap.south")
	var e_txt := L10n.t("hud.minimap.east")
	var w_txt := L10n.t("hud.minimap.west")
	_compass_labels = PackedStringArray([n_txt, s_txt, e_txt, w_txt])
	_map_canvas.draw_string(
		font, Vector2(center.x - 5.0, 14.0), n_txt,
		HORIZONTAL_ALIGNMENT_CENTER, -1, fsize, Palette.EMBER
	)
	_map_canvas.draw_string(
		font, Vector2(center.x - 5.0, s.y - 4.0), s_txt,
		HORIZONTAL_ALIGNMENT_CENTER, -1, fsize, Palette.TEXT
	)
	_map_canvas.draw_string(
		font, Vector2(s.x - 16.0, center.y + 4.0), e_txt,
		HORIZONTAL_ALIGNMENT_LEFT, -1, fsize, Palette.TEXT
	)
	_map_canvas.draw_string(
		font, Vector2(4.0, center.y + 4.0), w_txt,
		HORIZONTAL_ALIGNMENT_LEFT, -1, fsize, Palette.TEXT
	)


func _cardinal_localized(yaw_deg: float) -> String:
	var code := MinimapSnapshot.cardinal_code(yaw_deg)
	var keys := {
		"N": "hud.minimap.north",
		"S": "hud.minimap.south",
		"E": "hud.minimap.east",
		"W": "hud.minimap.west",
	}
	if keys.has(code):
		return L10n.t(keys[code])
	return L10n.t(keys[code.substr(0, 1)]) + L10n.t(keys[code.substr(1, 1)])
