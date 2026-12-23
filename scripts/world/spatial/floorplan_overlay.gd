class_name FloorplanOverlay
extends Control
## Multi-floor architectural floorplan renderer driven by `CampusBlueprintData`.
## Draws each storey (`01`, `02`, `03`) with corridors, rooms, stair shafts, and
## active-location highlight using only `Palette` colour tokens.

const FLOOR_PADDING := 20.0
const HEADER_HEIGHT := 26.0
const MIN_SCALE := 2.0

var _blueprint: CampusBlueprintData = null
var _active_floor_id: String = "02"
var _active_room_id: String = ""
var _player_world_xz: Vector2 = Vector2.ZERO
var _show_player_marker: bool = false


func set_blueprint(blueprint: CampusBlueprintData) -> void:
	_blueprint = blueprint
	if _blueprint != null and _blueprint.get_floor(_active_floor_id).is_empty() and not _blueprint.floors.is_empty():
		_active_floor_id = String(_blueprint.floors[0].get("floor_id", "02"))
	queue_redraw()


func set_active_floor(floor_id: String) -> void:
	if _blueprint != null and not _blueprint.get_floor(floor_id).is_empty():
		_active_floor_id = floor_id
		queue_redraw()


func get_active_floor() -> String:
	return _active_floor_id


func cycle_floor(delta: int = 1) -> String:
	if _blueprint == null or _blueprint.floors.is_empty():
		return _active_floor_id
	var idx := 0
	for i in range(_blueprint.floors.size()):
		if String(_blueprint.floors[i].get("floor_id", "")) == _active_floor_id:
			idx = i
			break
	var next_idx := posmod(idx + delta, _blueprint.floors.size())
	_active_floor_id = String(_blueprint.floors[next_idx].get("floor_id", _active_floor_id))
	queue_redraw()
	return _active_floor_id


func set_active_room(room_id: String) -> void:
	_active_room_id = room_id
	if _blueprint != null and not room_id.is_empty():
		var room := _blueprint.get_room(room_id)
		var fid := String(room.get("floor", ""))
		if not fid.is_empty():
			_active_floor_id = fid
	queue_redraw()


func set_player_position(world_pos: Vector3) -> void:
	_player_world_xz = Vector2(world_pos.x, world_pos.z)
	_show_player_marker = true
	queue_redraw()


func _draw() -> void:
	var canvas_rect := Rect2(Vector2.ZERO, size)
	draw_rect(canvas_rect, Palette.PANEL, true)
	draw_rect(canvas_rect, Palette.ACCENT, false, 1.5)
	if _blueprint == null or not _blueprint.is_valid():
		return

	var bounds := _blueprint.get_floor_bounds(_active_floor_id)
	if bounds.size.x <= 0.0 or bounds.size.y <= 0.0:
		return

	var draw_area := Rect2(
		Vector2(FLOOR_PADDING, HEADER_HEIGHT + FLOOR_PADDING),
		Vector2(
			maxf(1.0, size.x - FLOOR_PADDING * 2.0),
			maxf(1.0, size.y - HEADER_HEIGHT - FLOOR_PADDING * 2.0)
		)
	)
	var scale_x := draw_area.size.x / bounds.size.x
	var scale_y := draw_area.size.y / bounds.size.y
	var px_scale := maxf(MIN_SCALE, minf(scale_x, scale_y))
	var used_size := bounds.size * px_scale
	var origin := draw_area.position + (draw_area.size - used_size) * 0.5

	for corridor: Dictionary in _blueprint.get_corridors_on_floor(_active_floor_id):
		var rect := _project_rect(
			CampusBlueprintData.rect_from_dict(corridor.get("footprint", {})),
			bounds.position,
			origin,
			px_scale
		)
		draw_rect(rect, Palette.INK_WASH, true)
		draw_rect(rect, Palette.MUTED, false, 1.0)

	for room: Dictionary in _blueprint.get_rooms_on_floor(_active_floor_id):
		var rid := String(room.get("room_id", ""))
		var rect := _project_rect(
			CampusBlueprintData.rect_from_dict(room.get("footprint", {})),
			bounds.position,
			origin,
			px_scale
		)
		var is_active := rid == _active_room_id
		var fill := Palette.BRICK if is_active else Palette.SHEET
		var stroke := Palette.EMBER if is_active else Palette.ACCENT
		draw_rect(rect, fill, true)
		draw_rect(rect, stroke, false, 2.0 if is_active else 1.0)

	for stair: Dictionary in _blueprint.stair_links:
		var touches_from := String(stair.get("from_floor", "")) == _active_floor_id
		var touches_to := String(stair.get("to_floor", "")) == _active_floor_id
		if not touches_from and not touches_to:
			continue
		var srect := CampusBlueprintData.rect_from_dict(stair.get("footprint", {}))
		var pt := _project_point(srect.get_center(), bounds.position, origin, px_scale)
		draw_circle(pt, 4.0, Palette.OCHRE)

	if _show_player_marker:
		var p_pt := _project_point(_player_world_xz, bounds.position, origin, px_scale)
		draw_circle(p_pt, 4.5, Palette.LOOK_GREEN)


func _project_rect(world_rect: Rect2, min_world: Vector2, origin: Vector2, px_scale: float) -> Rect2:
	var pos := origin + (world_rect.position - min_world) * px_scale
	return Rect2(pos, world_rect.size * px_scale)


func _project_point(world_pt: Vector2, min_world: Vector2, origin: Vector2, px_scale: float) -> Vector2:
	return origin + (world_pt - min_world) * px_scale
