class_name MinimapCoordinateHud
extends Control
## Toggleable top-down N/S/E/W minimap and live coordinate readout with clipboard copy.
##
## Enabled by default in debug builds (`OS.is_debug_build()`) so spatial/geometry issues
## can be pinpointed with exact world coordinates and cardinal heading, and freely
## toggleable on or off at runtime via the HUD chip or M / F3.

const MAP_SIZE := 156.0
const MAP_WORLD_RADIUS := 16.0
const PANEL_WIDTH := 228.0
const MARGIN_TOP := 14.0
const MARGIN_RIGHT := 14.0
const COPY_FEEDBACK_SECONDS := 1.6
const TRAIL_MAX_POINTS := 48
const TRAIL_MIN_STEP := 0.45

const COLOR_PAPER := Color(0.937, 0.906, 0.839, 0.92)
const COLOR_INK := Color(0.082, 0.075, 0.090, 0.95)
const COLOR_INK_FAINT := Color(0.082, 0.075, 0.090, 0.16)
const COLOR_ROSE := Color(0.800, 0.275, 0.341, 0.95)
const COLOR_EXIT := Color(0.180, 0.380, 0.360, 0.92)
const COLOR_NPC := Color(0.720, 0.440, 0.160, 0.92)

var _map_open: bool = false
var _dialogue_open: bool = false
var _copy_feedback_left: float = 0.0

var _location_id: String = "unknown"
var _player_pos: Vector3 = Vector3.ZERO
var _player_yaw_deg: float = 0.0
var _player_forward_xz: Vector2 = Vector2(0.0, -1.0)
var _trail: Array[Vector2] = []
var _markers: Array[Dictionary] = []

var _toggle_button: Button = null
var _panel: PanelContainer = null
var _title_label: Label = null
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


## Hide the minimap while dialogue is open so the reading band stays uncluttered.
func set_dialogue_open(open: bool) -> void:
	_dialogue_open = open
	_apply_visibility()


## Formats the current location, world coordinates, and cardinal heading for bug reports.
func format_coordinate_report() -> String:
	var cardinal := _cardinal_code(_player_yaw_deg)
	return "[WhereIsSchool] loc=%s pos=(%.2f, %.2f, %.2f) facing=%s(%.0fdeg)" % [
		_location_id,
		_player_pos.x,
		_player_pos.y,
		_player_pos.z,
		cardinal,
		_player_yaw_deg,
	]


## Copies the formatted coordinate string to the system clipboard and returns it.
func copy_coordinates() -> String:
	var payload := format_coordinate_report()
	DisplayServer.clipboard_set(payload)
	_copy_feedback_left = COPY_FEEDBACK_SECONDS
	_refresh_copy_button_text()
	return payload


## Overrides sampled coordinates directly (used by headless verification tests).
func set_debug_sample(loc_id: String, pos: Vector3, yaw_deg: float) -> void:
	_location_id = loc_id
	_player_pos = pos
	_player_yaw_deg = fposmod(yaw_deg, 360.0)
	var rad := deg_to_rad(_player_yaw_deg)
	_player_forward_xz = Vector2(sin(rad), -cos(rad)).normalized()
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
	container.offset_bottom = MARGIN_TOP + 320.0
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
	style.bg_color = COLOR_PAPER
	style.border_color = COLOR_INK
	style.set_border_width_all(2)
	style.set_corner_radius_all(3)
	style.set_content_margin_all(10)
	_panel.add_theme_stylebox_override(&"panel", style)
	container.add_child(_panel)

	var vbox := VBoxContainer.new()
	vbox.add_theme_constant_override(&"separation", 6)
	_panel.add_child(vbox)

	_title_label = Label.new()
	_title_label.name = "MinimapTitle"
	_title_label.add_theme_color_override(&"font_color", COLOR_INK)
	_title_label.add_theme_font_size_override(&"font_size", 13)
	_title_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	vbox.add_child(_title_label)

	var center := CenterContainer.new()
	vbox.add_child(center)

	_map_canvas = Control.new()
	_map_canvas.name = "MinimapCanvas"
	_map_canvas.custom_minimum_size = Vector2(MAP_SIZE, MAP_SIZE)
	_map_canvas.draw.connect(_on_canvas_draw)
	center.add_child(_map_canvas)

	_coord_label = Label.new()
	_coord_label.name = "CoordinateReadout"
	_coord_label.add_theme_color_override(&"font_color", COLOR_INK)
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
	_refresh_copy_button_text()
	_update_coord_label()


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

	var host := main.get_node_or_null(^"LocationHost")
	if host != null and host.has_method("get_current_location"):
		var current := host.call("get_current_location") as Node
		if current != null:
			var next_id := str(current.get("location_id"))
			if next_id.is_empty():
				next_id = current.name
			if next_id != _location_id:
				_location_id = next_id
				_trail.clear()
			_collect_markers(current)


func _collect_markers(location: Node) -> void:
	_markers.clear()
	for child in location.find_children("*", "Node3D", true, false):
		var node := child as Node3D
		if node == null or not node.visible:
			continue
		var cls := node.get_class()
		var script_obj: Variant = node.get_script()
		var script_path := str(script_obj.resource_path) if script_obj is Script else ""
		if script_path.find("exit") >= 0 or node.name.to_lower().find("door") >= 0:
			_markers.append({"pos": Vector2(node.global_position.x, node.global_position.z), "kind": &"exit"})
		elif script_path.find("interactable") >= 0 or cls == "Marker3D":
			if node.name.begins_with("Spawn"):
				continue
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
	var radius := minf(s.x, s.y) * 0.5 - 4.0
	var scale_px := radius / MAP_WORLD_RADIUS

	# Paper ground & crimson-rose lower wash strip
	_map_canvas.draw_rect(Rect2(Vector2.ZERO, s), COLOR_PAPER)
	_map_canvas.draw_rect(Rect2(0.0, s.y * 0.80, s.x, s.y * 0.20), Color(0.800, 0.275, 0.341, 0.16))
	_map_canvas.draw_rect(Rect2(Vector2.ZERO, s), COLOR_INK, false, 1.5)

	# Subtle 4 m world grid aligned to world origin
	var px := _player_pos.x
	var pz := _player_pos.z
	var step := 4.0
	var start_x := floorf((px - MAP_WORLD_RADIUS) / step) * step
	var wx := start_x
	while wx <= px + MAP_WORLD_RADIUS:
		var sx := center.x + (wx - px) * scale_px
		if sx > 2.0 and sx < s.x - 2.0:
			_map_canvas.draw_line(Vector2(sx, 2.0), Vector2(sx, s.y - 2.0), COLOR_INK_FAINT, 1.0)
		wx += step
	var start_z := floorf((pz - MAP_WORLD_RADIUS) / step) * step
	var wz := start_z
	while wz <= pz + MAP_WORLD_RADIUS:
		var sy := center.y + (wz - pz) * scale_px
		if sy > 2.0 and sy < s.y - 2.0:
			_map_canvas.draw_line(Vector2(2.0, sy), Vector2(s.x - 2.0, sy), COLOR_INK_FAINT, 1.0)
		wz += step

	# Player breadcrumb trail
	if _trail.size() >= 2:
		var pts := PackedVector2Array()
		for p in _trail:
			var pt := center + (p - Vector2(px, pz)) * scale_px
			pts.append(pt)
		_map_canvas.draw_polyline(pts, Color(0.082, 0.075, 0.090, 0.42), 1.5)

	# Nearby exits & points of interest
	for marker in _markers:
		var mpos := marker.get("pos", Vector2.ZERO) as Vector2
		var rel := (mpos - Vector2(px, pz)) * scale_px
		if absf(rel.x) > radius - 4.0 or absf(rel.y) > radius - 4.0:
			continue
		var col := COLOR_EXIT if marker.get("kind") == &"exit" else COLOR_NPC
		_map_canvas.draw_circle(center + rel, 3.2, col)

	# Player position & facing arrow (crimson-rose fill + sumi-ink outline)
	var fwd := _player_forward_xz
	var right := Vector2(-fwd.y, fwd.x)
	var tip := center + fwd * 9.0
	var left_pt := center - fwd * 5.0 - right * 5.5
	var right_pt := center - fwd * 5.0 + right * 5.5
	var arrow := PackedVector2Array([tip, left_pt, right_pt])
	_map_canvas.draw_colored_polygon(arrow, COLOR_ROSE)
	_map_canvas.draw_polyline(PackedVector2Array([tip, left_pt, right_pt, tip]), COLOR_INK, 1.5)

	# N / S / E / W compass labels
	var font := get_theme_default_font()
	var fsize := 12
	var n_txt := L10n.t("hud.minimap.north")
	var s_txt := L10n.t("hud.minimap.south")
	var e_txt := L10n.t("hud.minimap.east")
	var w_txt := L10n.t("hud.minimap.west")
	_map_canvas.draw_string(font, Vector2(center.x - 5.0, 14.0), n_txt, HORIZONTAL_ALIGNMENT_CENTER, -1, fsize, COLOR_ROSE)
	_map_canvas.draw_string(font, Vector2(center.x - 5.0, s.y - 4.0), s_txt, HORIZONTAL_ALIGNMENT_CENTER, -1, fsize, COLOR_INK)
	_map_canvas.draw_string(font, Vector2(s.x - 16.0, center.y + 4.0), e_txt, HORIZONTAL_ALIGNMENT_LEFT, -1, fsize, COLOR_INK)
	_map_canvas.draw_string(font, Vector2(4.0, center.y + 4.0), w_txt, HORIZONTAL_ALIGNMENT_LEFT, -1, fsize, COLOR_INK)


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
	var a := L10n.t(keys[code.substr(0, 1)])
	var b := L10n.t(keys[code.substr(1, 1)])
	return a + b
