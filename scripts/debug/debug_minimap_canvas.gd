extends Control
## Interactive top-down canvas extracted from `DebugMinimap` so both scripts stay
## well below the 600-line GDScript quality limit. Draws building/landmark footprints,
## orientation ticks, spawns, stairs/ladders, interactables, exits, camera cone,
## player capsule ring + heading arrow, and click selection marker using `Palette.*`.

signal canvas_clicked(local_pos: Vector2)

var points: Array[Dictionary] = []
var buildings: Array[Dictionary] = []
var spawns: Array[Dictionary] = []
var stairs: Array[Dictionary] = []
var interactables: Array[Dictionary] = []
var player_forward := Vector2(0.0, -1.0)
var player_radius := 0.35
var has_camera := false
var camera_forward := Vector2(0.0, -1.0)
var selected_name := ""
var selected_pos := Vector2.ZERO
var has_selection := false
var redraws := 0
var compass := PackedStringArray()
var _last_centre := Vector2.ZERO
var _last_scale := 1.0


func _gui_input(event: InputEvent) -> void:
	var mb := event as InputEventMouseButton
	if mb != null and mb.pressed and mb.button_index == MOUSE_BUTTON_LEFT:
		canvas_clicked.emit(mb.position)
		accept_event()


func world_to_screen(world: Vector2) -> Vector2:
	return size * 0.5 + (world - _last_centre) * _last_scale


func screen_to_world(local_pos: Vector2) -> Vector2:
	if _last_scale <= 0.0001:
		return _last_centre
	return _last_centre + (local_pos - size * 0.5) / _last_scale


func _compute_transform() -> bool:
	var min_x := INF
	var max_x := -INF
	var min_z := INF
	var max_z := -INF
	var any := false
	for pt: Dictionary in points:
		min_x = minf(min_x, float(pt["x"]))
		max_x = maxf(max_x, float(pt["x"]))
		min_z = minf(min_z, float(pt["z"]))
		max_z = maxf(max_z, float(pt["z"]))
		any = true
	for b: Dictionary in buildings:
		var poly: PackedVector2Array = b.get("poly", PackedVector2Array())
		for v: Vector2 in poly:
			min_x = minf(min_x, v.x)
			max_x = maxf(max_x, v.x)
			min_z = minf(min_z, v.y)
			max_z = maxf(max_z, v.y)
			any = true
	for s: Dictionary in spawns:
		var sp: Vector2 = s["pos"]
		min_x = minf(min_x, sp.x)
		max_x = maxf(max_x, sp.x)
		min_z = minf(min_z, sp.y)
		max_z = maxf(max_z, sp.y)
		any = true
	if not any:
		return false
	_last_centre = Vector2((min_x + max_x) * 0.5, (min_z + max_z) * 0.5)
	var span := maxf(maxf(max_x - min_x, max_z - min_z), 4.0) * 1.24
	_last_scale = minf(size.x, size.y) / span
	return true


func _draw() -> void:
	redraws += 1
	draw_rect(Rect2(Vector2.ZERO, size), Color(Palette.INK, 0.88), true)
	draw_rect(Rect2(Vector2.ZERO, size), Color(Palette.STREAM_WHITE_CHECK, 0.72), false, 1.0)
	var font := get_theme_default_font()
	compass.clear()
	_cardinal(font, Vector2(size.x * 0.5 - 6.0, 14.0), "北", Palette.DEBUG_TITLE)
	_cardinal(font, Vector2(size.x * 0.5 - 6.0, size.y - 4.0), "南", Palette.DEBUG_STRIP)
	_cardinal(font, Vector2(4.0, size.y * 0.5), "西", Palette.DEBUG_STRIP)
	_cardinal(font, Vector2(size.x - 16.0, size.y * 0.5), "东", Palette.DEBUG_STRIP)
	if not _compute_transform():
		draw_string(
			font, Vector2(10.0, size.y * 0.5 + 5.0),
			"没有可绘制的点位", HORIZONTAL_ALIGNMENT_LEFT, -1, 12, Palette.MUTED
		)
		return
	var origin := world_to_screen(Vector2.ZERO)
	if origin.x > 4.0 and origin.x < size.x - 4.0:
		draw_line(Vector2(origin.x, 0.0), Vector2(origin.x, size.y), Color(Palette.PAPER, 0.10), 1.0)
	if origin.y > 4.0 and origin.y < size.y - 4.0:
		draw_line(Vector2(0.0, origin.y), Vector2(size.x, origin.y), Color(Palette.PAPER, 0.10), 1.0)
	_draw_buildings(font)
	_draw_markers(font)
	_draw_player(font)


func _draw_buildings(font: Font) -> void:
	for b: Dictionary in buildings:
		var poly: PackedVector2Array = b.get("poly", PackedVector2Array())
		if poly.size() < 3:
			continue
		var screen_poly := PackedVector2Array()
		for pt: Vector2 in poly:
			screen_poly.append(world_to_screen(pt))
		var kind := String(b.get("kind", "structure"))
		var is_sel := has_selection and String(b.get("name", "")) == selected_name
		var fill := Color(Palette.DEBUG_TITLE, 0.30) if is_sel else (
			Color(Palette.STREAM_WHITE_CHECK, 0.42) if kind == "building"
			else Color(Palette.MUTED, 0.24)
		)
		var edge := Palette.DEBUG_TITLE if is_sel else (
			Color(Palette.PAPER, 0.65) if kind == "building"
			else Color(Palette.MUTED, 0.45)
		)
		draw_colored_polygon(screen_poly, fill)
		var ring := screen_poly.duplicate()
		ring.append(screen_poly[0])
		draw_polyline(ring, edge, 1.8 if is_sel else 1.0)
		var label := String(b.get("label", ""))
		if not label.is_empty():
			var c := world_to_screen(b.get("center", Vector2.ZERO))
			var fwd: Vector2 = b.get("forward_xz", Vector2(0.0, -1.0))
			draw_line(c, c + fwd * 8.0, Color(Palette.ACCENT, 0.72), 1.2)
			draw_string_outline(font, c + Vector2(-14.0, 4.0), label, HORIZONTAL_ALIGNMENT_LEFT, -1, 10, 2, Palette.INK)
			draw_string(font, c + Vector2(-14.0, 4.0), label, HORIZONTAL_ALIGNMENT_LEFT, -1, 10, Palette.DEBUG_STRIP)


func _draw_markers(font: Font) -> void:
	for sp: Dictionary in spawns:
		var sc := world_to_screen(sp["pos"])
		var dia := PackedVector2Array([
			sc + Vector2(0, -3.5), sc + Vector2(3.5, 0),
			sc + Vector2(0, 3.5), sc + Vector2(-3.5, 0),
		])
		draw_colored_polygon(dia, Color(Palette.STREAM_WHITE_CHECK, 0.9))
	for st: Dictionary in stairs:
		var sc := world_to_screen(st["pos"])
		draw_rect(Rect2(sc - Vector2(3.0, 3.0), Vector2(6.0, 6.0)), Palette.WARN, true)
	for it: Dictionary in interactables:
		var sc := world_to_screen(it["pos"])
		var is_near := bool(it.get("nearest", false))
		if is_near:
			draw_circle(sc, 5.2, Color(Palette.PAPER, 0.30))
		draw_circle(sc, 2.8, Palette.PAPER if is_near else Color(Palette.ACCENT, 0.78))
	for point: Dictionary in points:
		if String(point.get("kind", "")) != "exit":
			continue
		var sc := world_to_screen(Vector2(point["x"], point["z"]))
		var nearest := bool(point.get("nearest", false))
		var radius := 6.0 if nearest else 4.2
		var fill := Palette.EMBER if nearest else Palette.LOOK_GREEN
		if nearest:
			draw_circle(sc, radius + 3.0, Color(Palette.EMBER, 0.35))
		draw_circle(sc, radius, fill)
		draw_string(
			font, sc + Vector2(radius + 2.0, -3.0), str(int(point.get("n", 0))),
			HORIZONTAL_ALIGNMENT_LEFT, -1, 10, Palette.WARN if nearest else Palette.LOOK_GREEN
		)


func _draw_player(font: Font) -> void:
	for point: Dictionary in points:
		if String(point.get("kind", "")) != "player":
			continue
		var sc := world_to_screen(Vector2(point["x"], point["z"]))
		if has_camera:
			var cf := camera_forward
			var cr := Vector2(-cf.y, cf.x)
			var cone := PackedVector2Array([sc, sc + cf * 22.0 - cr * 9.0, sc + cf * 22.0 + cr * 9.0])
			draw_colored_polygon(cone, Color(Palette.DEBUG_STRIP, 0.16))
		var r_px := maxf(3.0, player_radius * _last_scale)
		draw_arc(sc, r_px, 0.0, TAU, 16, Color(Palette.DEBUG_TITLE, 0.55), 1.0)
		var right := Vector2(-player_forward.y, player_forward.x)
		var tip := sc + player_forward * 10.0
		var lpt := sc - player_forward * 4.5 - right * 4.5
		var rpt := sc - player_forward * 4.5 + right * 4.5
		draw_colored_polygon(PackedVector2Array([tip, lpt, rpt]), Palette.DEBUG_TITLE)
		draw_circle(sc, 3.5, Palette.DEBUG_TITLE)
		draw_string(font, sc + Vector2(8.0, -5.0), "主角", HORIZONTAL_ALIGNMENT_LEFT, -1, 11, Palette.DEBUG_TITLE)
	if has_selection:
		var sel_sc := world_to_screen(selected_pos)
		draw_arc(sel_sc, 9.0, 0.0, TAU, 18, Palette.DEBUG_TITLE, 1.4)


func _cardinal(font: Font, at: Vector2, letter: String, color: Color) -> void:
	draw_string(font, at, letter, HORIZONTAL_ALIGNMENT_LEFT, -1, 12, color)
	compass.append(letter)
