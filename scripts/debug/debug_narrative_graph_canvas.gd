extends Control
## Interactive 2D canvas for Narrative Debugger 2.0 (`scripts/debug/`).
## Renders real dialogue nodes, four edge types (next, choice, check_success,
## check_failure), cycle back-edges, coverage/audit states, zoom, pan, search
## dimming, and click hit-testing. Uses `Palette.*` tokens exclusively.

signal node_clicked(node_id: String)
signal node_double_clicked(node_id: String)
signal zoom_changed(zoom: float)

const MIN_ZOOM := 0.35
const MAX_ZOOM := 1.80
const ZOOM_STEP := 0.15

var _snapshot: Dictionary = {}
var _zoom := 1.0
var _pan := Vector2.ZERO
var _selected_id := ""
var _hovered_id := ""
var _search_query := ""
var _search_matches: Dictionary = {}
var _panning := false
var _pan_anchor := Vector2.ZERO
var _pan_start := Vector2.ZERO
var _pending_fit := false


func _ready() -> void:
	name = "NarrativeGraphCanvas"
	clip_contents = true
	mouse_filter = Control.MOUSE_FILTER_STOP
	focus_mode = Control.FOCUS_CLICK
	size_flags_horizontal = Control.SIZE_EXPAND_FILL
	size_flags_vertical = Control.SIZE_EXPAND_FILL
	custom_minimum_size = Vector2(300, 220)
	resized.connect(_on_resized)


func _on_resized() -> void:
	if _pending_fit and size.x > 16.0 and size.y > 16.0:
		_apply_fit_all()


func set_graph(snapshot: Dictionary) -> void:
	_snapshot = snapshot
	if not _selected_id.is_empty() and not (_snapshot.get("nodes", {}) as Dictionary).has(_selected_id):
		_selected_id = ""
	if not _search_query.is_empty():
		_recompute_search()
	queue_redraw()


func select_node(node_id: String, center_on: bool = false) -> void:
	_selected_id = node_id
	if center_on and not node_id.is_empty():
		_pending_fit = false
		center_on_node(node_id)
	queue_redraw()


func get_selected_node_id() -> String:
	return _selected_id


func get_zoom() -> float:
	return _zoom


func set_zoom_level(z: float, anchor_local: Vector2 = Vector2(-1, -1)) -> void:
	_pending_fit = false
	var target_zoom := clampf(z, MIN_ZOOM, MAX_ZOOM)
	if is_equal_approx(target_zoom, _zoom):
		return
	var pivot := anchor_local if anchor_local.x >= 0.0 else size * 0.5
	var world_pivot := (pivot - _pan) / _zoom
	_zoom = target_zoom
	_pan = pivot - world_pivot * _zoom
	zoom_changed.emit(_zoom)
	queue_redraw()


func zoom_in() -> void:
	set_zoom_level(_zoom + ZOOM_STEP)


func zoom_out() -> void:
	set_zoom_level(_zoom - ZOOM_STEP)


func reset_view() -> void:
	_pending_fit = false
	_zoom = 1.0
	_pan = Vector2.ZERO
	zoom_changed.emit(_zoom)
	queue_redraw()


func fit_all() -> void:
	_pending_fit = true
	_apply_fit_all()


func _apply_fit_all() -> void:
	var bounds: Rect2 = _snapshot.get("bounds", Rect2(0, 0, 320, 200))
	if bounds.size.x <= 1.0 or bounds.size.y <= 1.0 or size.x <= 16.0 or size.y <= 16.0:
		return
	var pad := 24.0
	var zx := (size.x - pad * 2.0) / bounds.size.x
	var zy := (size.y - pad * 2.0) / bounds.size.y
	_zoom = clampf(minf(zx, zy), MIN_ZOOM, 1.15)
	_pan = (size - bounds.size * _zoom) * 0.5 - bounds.position * _zoom
	zoom_changed.emit(_zoom)
	queue_redraw()


func center_on_node(node_id: String) -> void:
	var nodes: Dictionary = _snapshot.get("nodes", {})
	if not nodes.has(node_id):
		return
	var rect: Rect2 = (nodes[node_id] as Dictionary).get("rect", Rect2())
	_pan = size * 0.5 - rect.get_center() * _zoom
	queue_redraw()


func set_search_query(query: String) -> Array[String]:
	_search_query = query.strip_edges().to_lower()
	return _recompute_search()


func node_screen_rect(node_id: String) -> Rect2:
	var nodes: Dictionary = _snapshot.get("nodes", {})
	if not nodes.has(node_id):
		return Rect2()
	var r: Rect2 = (nodes[node_id] as Dictionary).get("rect", Rect2())
	return Rect2(r.position * _zoom + _pan, r.size * _zoom)


func hit_test(local_pos: Vector2) -> String:
	var world_pos := (local_pos - _pan) / _zoom
	var nodes: Dictionary = _snapshot.get("nodes", {})
	var order: Array = _snapshot.get("node_order", [])
	for i in range(order.size() - 1, -1, -1):
		var nid := String(order[i])
		var info: Dictionary = nodes.get(nid, {})
		var r: Rect2 = info.get("rect", Rect2())
		if r.has_point(world_pos):
			return nid
	return ""


func _recompute_search() -> Array[String]:
	_search_matches.clear()
	var matches: Array[String] = []
	if _search_query.is_empty():
		queue_redraw()
		return matches
	var nodes: Dictionary = _snapshot.get("nodes", {})
	for nid_var: Variant in _snapshot.get("node_order", []):
		var nid := String(nid_var)
		var info: Dictionary = nodes.get(nid, {})
		var hay := (
			"%s %s %s" % [nid, String(info.get("speaker", "")), String(info.get("text", ""))]
		).to_lower()
		if hay.contains(_search_query):
			_search_matches[nid] = true
			matches.append(nid)
	queue_redraw()
	return matches


func _gui_input(event: InputEvent) -> void:
	if event is InputEventMouseButton:
		var mb := event as InputEventMouseButton
		if mb.button_index == MOUSE_BUTTON_WHEEL_UP and mb.pressed:
			set_zoom_level(_zoom + ZOOM_STEP, mb.position)
			accept_event()
		elif mb.button_index == MOUSE_BUTTON_WHEEL_DOWN and mb.pressed:
			set_zoom_level(_zoom - ZOOM_STEP, mb.position)
			accept_event()
		elif mb.button_index == MOUSE_BUTTON_MIDDLE or mb.button_index == MOUSE_BUTTON_RIGHT:
			_pending_fit = false
			_panning = mb.pressed
			_pan_anchor = mb.position
			_pan_start = _pan
			accept_event()
		elif mb.button_index == MOUSE_BUTTON_LEFT:
			if mb.pressed:
				var hit := hit_test(mb.position)
				if not hit.is_empty():
					_selected_id = hit
					queue_redraw()
					if mb.double_click:
						node_double_clicked.emit(hit)
					else:
						node_clicked.emit(hit)
				else:
					_pending_fit = false
					_panning = true
					_pan_anchor = mb.position
					_pan_start = _pan
			else:
				_panning = false
			accept_event()
	elif event is InputEventMouseMotion:
		var mm := event as InputEventMouseMotion
		if _panning:
			_pan = _pan_start + (mm.position - _pan_anchor)
			queue_redraw()
			accept_event()
		else:
			var hit := hit_test(mm.position)
			if hit != _hovered_id:
				_hovered_id = hit
				_update_tooltip(hit)
				queue_redraw()


func _update_tooltip(nid: String) -> void:
	if nid.is_empty():
		tooltip_text = ""
		return
	var info: Dictionary = (_snapshot.get("nodes", {}) as Dictionary).get(nid, {})
	if info.is_empty():
		tooltip_text = ""
		return
	var preview := String(info.get("text", "")).replace("\n", " ").left(80)
	tooltip_text = "%s (%s)\n%s\n状态：%s" % [
		nid, String(info.get("speaker", "")), preview, String(info.get("status", "")),
	]


func _draw() -> void:
	draw_rect(Rect2(Vector2.ZERO, size), Color(Palette.INK, 0.94), true)
	_draw_grid()
	var nodes: Dictionary = _snapshot.get("nodes", {})
	var order: Array = _snapshot.get("node_order", [])
	if order.is_empty():
		var font := get_theme_default_font()
		draw_string(font, Vector2(24, 42), "请选择对话以查看剧情关系图。", HORIZONTAL_ALIGNMENT_LEFT, -1, 14, Palette.MUTED)
		return
	var font := get_theme_default_font()
	var back_idx := 0
	for edge_var: Variant in _snapshot.get("edges", []):
		var edge: Dictionary = edge_var
		if bool(edge.get("is_back_edge", false)):
			_draw_edge(font, edge, nodes, back_idx)
			back_idx += 1
		else:
			_draw_edge(font, edge, nodes, -1)
	for nid_var: Variant in order:
		var nid := String(nid_var)
		var info: Dictionary = nodes.get(nid, {})
		if not info.is_empty():
			_draw_node(font, info)


func _draw_grid() -> void:
	var step := maxf(24.0, 48.0 * _zoom)
	var ox := fposmod(_pan.x, step)
	var oy := fposmod(_pan.y, step)
	var dot_col := Color(Palette.MUTED, 0.14)
	var x := ox
	while x < size.x:
		var y := oy
		while y < size.y:
			draw_rect(Rect2(Vector2(x, y), Vector2(2, 2)), dot_col, true)
			y += step
		x += step


func _edge_color(kind: String, broken: bool, is_back: bool) -> Color:
	if broken:
		return Palette.EMBER
	if is_back:
		return Color(Palette.WARN, 0.84)
	match kind:
		"choice":
			return Color(Palette.DEBUG_TITLE, 0.86)
		"check_success":
			return Color(Palette.LOOK_GREEN, 0.90)
		"check_failure":
			return Color(Palette.EMBER, 0.90)
		_:
			return Color(Palette.ACCENT, 0.72)


func _draw_edge(font: Font, edge: Dictionary, nodes: Dictionary, back_idx: int) -> void:
	var from_id := String(edge.get("from", ""))
	var to_id := String(edge.get("to", ""))
	if not nodes.has(from_id):
		return
	var r_from := _screen_rect((nodes[from_id] as Dictionary).get("rect", Rect2()))
	var kind := String(edge.get("kind", "next"))
	var broken := bool(edge.get("broken", false))
	var ends := bool(edge.get("ends_conversation", false))
	var is_back := bool(edge.get("is_back_edge", false))
	var focused := (from_id == _selected_id or to_id == _selected_id or from_id == _hovered_id or to_id == _hovered_id)
	var col := _edge_color(kind, broken, is_back)
	if not _search_query.is_empty() and not _search_matches.has(from_id) and not _search_matches.has(to_id):
		col = Color(col, 0.20)
	elif bool(edge.get("implicit", false)) and not focused:
		col = Color(col, 0.56)
	var width := (2.6 if focused else 1.6) if not bool(edge.get("implicit", false)) else (2.0 if focused else 1.2)
	if broken or ends or not nodes.has(to_id):
		var start_p := Vector2(r_from.end.x, r_from.position.y + r_from.size.y * (0.35 if kind == "check_success" else (0.68 if kind == "check_failure" else 0.5)))
		var stub := start_p + Vector2(28.0 * _zoom, 0.0)
		draw_line(start_p, stub, col, width, true)
		var tag := "[终]" if ends else ("[缺失:%s]" % (to_id if not to_id.is_empty() else "空"))
		if _zoom >= 0.55:
			var fs := maxi(9, int(round(10.0 * _zoom)))
			var tw := font.get_string_size(tag, HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x + 8.0
			var box := Rect2(stub + Vector2(2, -9.0 * _zoom), Vector2(tw, 17.0 * _zoom))
			draw_rect(box, Color(Palette.INK, 0.90), true)
			draw_rect(box, col, false, 1.0)
			draw_string(font, box.position + Vector2(4, box.size.y - 4.0 * _zoom), tag, HORIZONTAL_ALIGNMENT_LEFT, tw - 4.0, fs, col)
		return
	var r_to := _screen_rect((nodes[to_id] as Dictionary).get("rect", Rect2()))
	if is_back:
		_draw_back_edge(font, r_from, r_to, from_id == to_id, back_idx, col, width)
		return
	var p0 := Vector2(r_from.end.x, r_from.get_center().y)
	var p3 := Vector2(r_to.position.x, r_to.get_center().y)
	if kind == "check_success":
		p0.y = r_from.position.y + r_from.size.y * 0.30
	elif kind == "check_failure":
		p0.y = r_from.position.y + r_from.size.y * 0.72
	var ctrl_dx := maxf(24.0 * _zoom, absf(p3.x - p0.x) * 0.42)
	var p1 := p0 + Vector2(ctrl_dx, 0.0)
	var p2 := p3 - Vector2(ctrl_dx, 0.0)
	var pts := PackedVector2Array()
	for s in 17:
		var t := float(s) / 16.0
		pts.append(_cubic_bezier(p0, p1, p2, p3, t))
	draw_polyline(pts, col, width, true)
	var dir := (pts[pts.size() - 1] - pts[pts.size() - 2]).normalized()
	_draw_arrow(p3, dir, col, maxf(6.0, 8.0 * _zoom))
	if _zoom >= 0.65 and (kind == "check_success" or kind == "check_failure"):
		var lbl := "成功" if kind == "check_success" else "失败"
		var mid := pts[6]
		var fs := maxi(9, int(round(10.0 * _zoom)))
		draw_string(font, mid + Vector2(-10, -4), lbl, HORIZONTAL_ALIGNMENT_LEFT, 48, fs, col)


func _draw_back_edge(font: Font, r_from: Rect2, r_to: Rect2, self_loop: bool, idx: int, col: Color, width: float) -> void:
	var arch_up := (idx % 2 == 0)
	var lift := (34.0 + float(idx % 4) * 14.0) * _zoom
	var p0 := Vector2(r_from.get_center().x + (16.0 * _zoom if self_loop else 0.0), r_from.position.y if arch_up else r_from.end.y)
	var p2 := Vector2(r_to.get_center().x - (16.0 * _zoom if self_loop else 0.0), r_to.position.y if arch_up else r_to.end.y)
	var mid := Vector2((p0.x + p2.x) * 0.5, (minf(p0.y, p2.y) - lift) if arch_up else (maxf(p0.y, p2.y) + lift))
	var pts := PackedVector2Array()
	for s in 17:
		var t := float(s) / 16.0
		pts.append(_quad_bezier(p0, mid, p2, t))
	draw_polyline(pts, col, width, true)
	var dir := (pts[pts.size() - 1] - pts[pts.size() - 2]).normalized()
	_draw_arrow(p2, dir, col, maxf(5.5, 7.5 * _zoom))
	if _zoom >= 0.60:
		draw_string(font, mid + Vector2(-6, 4), "环", HORIZONTAL_ALIGNMENT_LEFT, 24, maxi(10, int(round(11.0 * _zoom))), col)


func _draw_arrow(tip: Vector2, dir: Vector2, col: Color, sz: float) -> void:
	if dir.length_squared() < 0.001:
		dir = Vector2.RIGHT
	var perp := Vector2(-dir.y, dir.x)
	draw_colored_polygon(PackedVector2Array([tip, tip - dir * sz + perp * sz * 0.45, tip - dir * sz - perp * sz * 0.45]), col)


func _draw_node(font: Font, info: Dictionary) -> void:
	var nid := String(info.get("id", ""))
	var r := _screen_rect(info.get("rect", Rect2()))
	if not Rect2(Vector2(-40, -40), size + Vector2(80, 80)).intersects(r):
		return
	var status := String(info.get("status", "unvisited"))
	var colors := _status_colors(status)
	var dim := 0.28 if (not _search_query.is_empty() and not _search_matches.has(nid)) else 1.0
	var fill := Color(colors["fill"], (colors["fill"] as Color).a * dim)
	var border := Color(colors["border"], (colors["border"] as Color).a * dim)
	var bw: float = float(colors["width"])
	draw_rect(r, fill, true)
	draw_rect(r, border, false, bw)
	if nid == _selected_id:
		draw_rect(r.grow(3.0), Palette.PAGE_LIT, false, 2.0)
	elif not _search_query.is_empty() and _search_matches.has(nid):
		draw_rect(r.grow(2.5), Palette.DEBUG_TITLE, false, 1.8)
	elif nid == _hovered_id:
		draw_rect(r.grow(1.5), Color(Palette.PAGE_TEXT, 0.72), false, 1.4)

	var pad := maxf(5.0, 7.0 * _zoom)
	var inner_w := maxf(10.0, r.size.x - pad * 2.0)
	var fs_title := clampi(int(round(12.0 * _zoom)), 9, 15)
	var fs_sub := clampi(int(round(10.0 * _zoom)), 8, 13)
	var text_col := Color(Palette.PAGE_TEXT if status != "unvisited" else Palette.TEXT, 0.96 * dim)
	var muted_col := Color(Palette.MUTED, 0.92 * dim)
	var badges := _node_badges(info)
	var max_chars := maxi(6, int(floor(inner_w / maxf(5.5, float(fs_title) * 0.62))))
	var badge_room := badges.length() * 2
	var shown_id := nid if (nid.length() + badge_room + 1 <= max_chars) else (nid.left(maxi(4, max_chars - badge_room - 2)) + "…")
	var title_txt := shown_id if badges.is_empty() else "%s %s" % [shown_id, badges]
	if _zoom >= 0.72:
		draw_string(font, Vector2(r.position.x + pad, r.position.y + r.size.y * 0.24), title_txt, HORIZONTAL_ALIGNMENT_LEFT, inner_w, fs_title, text_col)
		var meta := "%s · %s" % [String(info.get("speaker", "")), String(colors["label"])]
		draw_string(font, Vector2(r.position.x + pad, r.position.y + r.size.y * 0.46), meta.left(28), HORIZONTAL_ALIGNMENT_LEFT, inner_w, fs_sub, Color(colors["border"], dim))
		var preview := String(info.get("preview", "")).left(18)
		draw_string(font, Vector2(r.position.x + pad, r.position.y + r.size.y * 0.70), preview, HORIZONTAL_ALIGNMENT_LEFT, inner_w, fs_sub, text_col)
		var target := "→ " + String(info.get("target_summary", "")).left(22)
		draw_string(font, Vector2(r.position.x + pad, r.position.y + r.size.y * 0.91), target, HORIZONTAL_ALIGNMENT_LEFT, inner_w, fs_sub, muted_col)
	else:
		draw_string(font, Vector2(r.position.x + pad, r.position.y + r.size.y * 0.42), title_txt, HORIZONTAL_ALIGNMENT_LEFT, inner_w, fs_title, text_col)
		var meta_sm := "%s · %s" % [String(info.get("speaker", "")), String(colors["label"])]
		draw_string(font, Vector2(r.position.x + pad, r.position.y + r.size.y * 0.80), meta_sm.left(24), HORIZONTAL_ALIGNMENT_LEFT, inner_w, fs_sub, Color(colors["border"], dim))


func _status_colors(status: String) -> Dictionary:
	match status:
		"active":
			return {"fill": Color(Palette.OCHRE, 0.30), "border": Palette.DEBUG_TITLE, "width": 2.5, "label": "当前"}
		"anomaly":
			return {"fill": Color(Palette.BRICK, 0.36), "border": Palette.EMBER, "width": 2.5, "label": "异常"}
		"uncovered":
			return {"fill": Color(Palette.WARN, 0.14), "border": Palette.WARN, "width": 2.0, "label": "未覆盖"}
		"visited":
			return {"fill": Color(Palette.LOOK_GREEN, 0.12), "border": Palette.LOOK_GREEN, "width": 1.8, "label": "已访"}
		_:
			return {"fill": Color(Palette.SHEET, 0.92), "border": Color(Palette.MUTED, 0.65), "width": 1.2, "label": "未访"}


func _node_badges(info: Dictionary) -> String:
	var parts: Array[String] = []
	if bool(info.get("is_entry", false)):
		parts.append("[入]")
	if bool(info.get("has_check", false)):
		parts.append("[检]")
	var cc := int(info.get("choice_count", 0))
	if cc > 0:
		parts.append("[%d选]" % cc)
	if bool(info.get("in_cycle", false)):
		parts.append("[环]")
	if bool(info.get("ends_here", false)):
		parts.append("[终]")
	return "".join(parts)


func _screen_rect(world_rect: Rect2) -> Rect2:
	return Rect2(world_rect.position * _zoom + _pan, world_rect.size * _zoom)


static func _cubic_bezier(p0: Vector2, p1: Vector2, p2: Vector2, p3: Vector2, t: float) -> Vector2:
	var u := 1.0 - t
	return p0 * (u * u * u) + p1 * (3.0 * u * u * t) + p2 * (3.0 * u * t * t) + p3 * (t * t * t)


static func _quad_bezier(p0: Vector2, p1: Vector2, p2: Vector2, t: float) -> Vector2:
	var u := 1.0 - t
	return p0 * (u * u) + p1 * (2.0 * u * t) + p2 * (t * t)
