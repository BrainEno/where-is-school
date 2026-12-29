class_name HighlightOverlay
extends Control
## Screen-space overlay that reveals every visible interactable and exit in the
## current room while the player holds `highlight_interactables` (Tab by default).
##
## * Inspectable objects show a small `Palette.LOOK_GREEN` ring.
## * People (`uses_talk_cue()` / named speakers) show a speech bubble using `TalkBubble` geometry.
## * Doors/stairs (`LocationExit`) show a compact labelled pill.
##
## Labels and icons relax via `HighlightLayout.resolve_overlaps` so neighbouring
## props never pile on top of each other, and draw a faint leader line back to
## their true anchor whenever they are pushed aside. Smooth fade-in/out on hold
## and release keeps the reveal calm; holding Tab while dialogue or another modal
## holds control yields to `backlog` and fades out immediately.

const GROUP := &"highlight_overlay"
const ACTION := &"highlight_interactables"
const REFERENCE_HEIGHT := 900.0
const FADE_IN_SECONDS := 0.14
const FADE_OUT_SECONDS := 0.18
const SCAN_INTERVAL_SECONDS := 0.15
const VIEWPORT_MARGIN := 32.0
const RING_RADIUS := 9.0
const RING_STROKE := 2.2
const RING_HALO := 4.0
const DOT_RADIUS := 2.6
const BADGE_PAD_X := 9.0
const BADGE_PAD_Y := 4.0
const BADGE_FONT_SIZE := 13
const BADGE_CORNER_RADIUS := 4.0
const PULSE_SECONDS := 1.8
const LEADER_MIN_DISTANCE := 10.0

@export var player_path: NodePath = ^"../../Player"
@export var location_host_path: NodePath = ^"../../LocationHost"
@export var dialogue_panel_path: NodePath = ^"../../GameUI/DialoguePanel"
@export var game_ui_path: NodePath = ^"../../GameUI"
@export var pause_menu_path: NodePath = ^"../../PauseMenu"
@export_flags_3d_physics var occluder_mask: int = 9

var _player: PlayerController = null
var _location_host: Node = null
var _dialogue_panel: Control = null
var _game_ui: Node = null
var _pause_menu: Node = null
var _exit_style: StyleBoxFlat = null
var _target_active := false
var _override_active := false
var _has_override := false
var _opacity := 0.0
var _time := 0.0
var _scan_timer := 0.0
var _candidates: Array[Interactable] = []
var _items: Array[Dictionary] = []


func _init() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_to_group(GROUP)


func _ready() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_player = get_node_or_null(player_path) as PlayerController
	_location_host = get_node_or_null(location_host_path)
	_dialogue_panel = get_node_or_null(dialogue_panel_path) as Control
	_game_ui = get_node_or_null(game_ui_path)
	_pause_menu = get_node_or_null(pause_menu_path)
	_exit_style = StyleBoxFlat.new()
	if _location_host != null and _location_host.has_signal("location_entered"):
		_location_host.location_entered.connect(_on_location_entered)
	set_process(true)


func _notification(what: int) -> void:
	if what in [NOTIFICATION_APPLICATION_FOCUS_OUT, NOTIFICATION_APPLICATION_PAUSED, NOTIFICATION_PAUSED]:
		_target_active = false
		_has_override = false


## Test seam: force the overlay on or off without simulating a held keyboard key.
func set_active_override(active: bool) -> void:
	_has_override = true
	_override_active = active


func clear_active_override() -> void:
	_has_override = false
	_override_active = false


func is_highlight_active() -> bool:
	return _target_active


func get_opacity() -> float:
	return _opacity


func get_item_count() -> int:
	return _items.size()


func get_items() -> Array[Dictionary]:
	return _items.duplicate(true)


## Forces an immediate candidate rescan and screen-space layout refresh.
func refresh_now() -> void:
	_collect_candidates()
	_rebuild_items()
	queue_redraw()


func _on_location_entered(_location_root: Node = null, _spawn_name: StringName = &"") -> void:
	_candidates.clear()
	_items.clear()
	_scan_timer = 0.0
	queue_redraw()


func _can_show() -> bool:
	var tree := get_tree()
	if tree != null and tree.paused:
		return false
	if _pause_menu != null and is_instance_valid(_pause_menu):
		if _pause_menu.has_method("is_open") and bool(_pause_menu.call("is_open")):
			return false
	if _dialogue_panel != null and is_instance_valid(_dialogue_panel) and _dialogue_panel.visible:
		return false
	if _is_game_ui_blocked():
		return false
	var viewport := get_viewport()
	if viewport != null:
		var focus := viewport.gui_get_focus_owner()
		if focus is LineEdit or focus is TextEdit:
			return false
	if _player != null and is_instance_valid(_player) and not _player.is_control_enabled():
		return false
	return true


func _is_game_ui_blocked() -> bool:
	if _game_ui == null or not is_instance_valid(_game_ui):
		return false
	var backlog := _game_ui.get_node_or_null(^"BacklogPanel")
	if backlog != null and backlog.has_method("is_open") and bool(backlog.call("is_open")):
		return true
	if backlog is CanvasItem and (backlog as CanvasItem).visible:
		return true
	for child_name: String in ["EndCard", "FadeLayer", "CheckOverlay", "InspectionPopup", "CustomNameModal"]:
		var node := _game_ui.get_node_or_null(NodePath(child_name)) as CanvasItem
		if node != null and node.visible:
			return true
	return false


func _process(delta: float) -> void:
	_time += delta
	var held := _override_active if _has_override else Input.is_action_pressed(ACTION)
	_target_active = held and _can_show()
	var prev_opacity := _opacity
	if _target_active:
		_opacity = move_toward(_opacity, 1.0, delta / maxf(FADE_IN_SECONDS, 0.01))
	else:
		_opacity = move_toward(_opacity, 0.0, delta / maxf(FADE_OUT_SECONDS, 0.01))

	if _opacity <= 0.001 and not _target_active:
		if prev_opacity > 0.001 or not _items.is_empty():
			_items.clear()
			queue_redraw()
		return

	_scan_timer -= delta
	if _scan_timer <= 0.0 or _candidates.is_empty():
		_scan_timer = SCAN_INTERVAL_SECONDS
		_collect_candidates()
	_rebuild_items()
	queue_redraw()


func _collect_candidates() -> void:
	_candidates.clear()
	var root := _search_root()
	if root == null:
		return
	var stack: Array[Node] = [root]
	while not stack.is_empty():
		var node: Node = stack.pop_back()
		var item := node as Interactable
		if item != null:
			if item.is_visible_in_tree() and item.can_interact():
				_candidates.append(item)
		for child in node.get_children():
			stack.append(child)


func _search_root() -> Node:
	if _location_host != null and is_instance_valid(_location_host):
		if _location_host.has_method("get_current"):
			var current := _location_host.call("get_current") as Node
			if current != null:
				return current
		return _location_host
	return get_parent().get_parent() if get_parent() != null else null


func _rebuild_items() -> void:
	_items.clear()
	var viewport := get_viewport()
	if viewport == null:
		return
	var camera := viewport.get_camera_3d()
	if camera == null:
		return
	var vp_size := viewport.get_visible_rect().size
	if vp_size.x <= 1.0 or vp_size.y <= 1.0:
		return
	var unit := vp_size.y / REFERENCE_HEIGHT
	var font := get_theme_default_font()
	var font_size := maxi(10, int(round(BADGE_FONT_SIZE * unit)))
	var cull_rect := Rect2(Vector2.ZERO, vp_size).grow(VIEWPORT_MARGIN)
	var player_node: Node3D = _player if is_instance_valid(_player) else null
	for target in _candidates:
		if not is_instance_valid(target) or not target.is_inside_tree():
			continue
		if not target.is_visible_in_tree() or not target.can_interact():
			continue
		var world_pos := HighlightLayout.world_anchor(target)
		if camera.is_position_behind(world_pos):
			continue
		var screen_pos := camera.unproject_position(world_pos)
		if not cull_rect.has_point(screen_pos):
			continue
		if player_node != null and occluder_mask != 0:
			if not InteractionVisibility.is_seen_by_camera(self, player_node, occluder_mask, target):
				continue
		var kind := HighlightLayout.classify(target)
		var label := ""
		var badge_size := Vector2(RING_RADIUS * 2.4 * unit, RING_RADIUS * 2.4 * unit)
		if kind == HighlightLayout.Kind.TALK:
			badge_size = Vector2(
				(TalkBubble.BODY_WIDTH + 6.0) * unit,
				(TalkBubble.BODY_HEIGHT + TalkBubble.TAIL_GAP_Y + 4.0) * unit
			)
		elif kind == HighlightLayout.Kind.EXIT:
			label = HighlightLayout.exit_label(target)
			var text_size := font.get_string_size(
				label, HORIZONTAL_ALIGNMENT_LEFT, -1, font_size
			) if font != null else Vector2(64.0 * unit, font_size)
			badge_size = Vector2(
				text_size.x + BADGE_PAD_X * 2.0 * unit,
				text_size.y + BADGE_PAD_Y * 2.0 * unit
			)
		_items.append({
			"id": String(target.interact_id),
			"kind": kind,
			"label": label,
			"anchor": screen_pos,
			"pos": screen_pos,
			"size": badge_size,
		})
	HighlightLayout.resolve_overlaps(_items, vp_size, 6.0 * unit, 14.0 * unit)


func _draw() -> void:
	if _opacity <= 0.001 or _items.is_empty():
		return
	var vp_size := get_viewport_rect().size
	var unit := vp_size.y / REFERENCE_HEIGHT
	var pulse := 0.5 + 0.5 * sin(_time * TAU / PULSE_SECONDS)
	var font := get_theme_default_font()
	var font_size := maxi(10, int(round(BADGE_FONT_SIZE * unit)))
	for item in _items:
		var pos: Vector2 = item["pos"]
		var anchor: Vector2 = item["anchor"]
		var kind: int = item["kind"]
		if pos.distance_to(anchor) > LEADER_MIN_DISTANCE * unit:
			draw_line(
				anchor, pos,
				Color(Palette.ACCENT, 0.45 * _opacity),
				maxf(1.0, 1.2 * unit), true
			)
			draw_circle(anchor, 2.2 * unit, Color(Palette.ACCENT, 0.65 * _opacity))
		match kind:
			HighlightLayout.Kind.OBJECT:
				_draw_object_ring(pos, unit, pulse)
			HighlightLayout.Kind.TALK:
				_draw_talk_bubble(pos, unit)
			HighlightLayout.Kind.EXIT:
				_draw_exit_badge(pos, item["size"], String(item["label"]), font, font_size, unit)


func _draw_object_ring(pos: Vector2, unit: float, pulse: float) -> void:
	var radius := (RING_RADIUS + pulse * 1.4) * unit
	draw_arc(pos, radius, 0.0, TAU, 24, Color(Palette.INK, 0.65 * _opacity), RING_HALO * unit, true)
	draw_arc(pos, radius, 0.0, TAU, 24, Color(Palette.LOOK_GREEN, 0.92 * _opacity), RING_STROKE * unit, true)
	draw_circle(pos, DOT_RADIUS * unit, Color(Palette.PAPER, 0.92 * _opacity))


func _draw_talk_bubble(pos: Vector2, unit: float) -> void:
	var tail_anchor := pos + Vector2(0.0, (TalkBubble.BODY_HEIGHT * 0.5 + TalkBubble.TAIL_GAP_Y * 0.5) * unit)
	var mirrored := pos.x + TalkBubble.BODY_WIDTH * unit > get_viewport_rect().size.x - TalkBubble.SCREEN_MARGIN * unit
	var pts := TalkBubble.shape_points(tail_anchor, unit, mirrored)
	draw_colored_polygon(pts, Color(Palette.PAPER, 0.96 * _opacity))
	var closed := PackedVector2Array(pts)
	closed.append(pts[0])
	draw_polyline(closed, Color(Palette.INK, 0.72 * _opacity), TalkBubble.HALO_WIDTH * unit, true)
	draw_polyline(closed, Color(Palette.LOOK_GREEN, 0.95 * _opacity), TalkBubble.EDGE_WIDTH * unit, true)
	for dot in TalkBubble.dot_centres(tail_anchor, unit, mirrored):
		draw_circle(dot, TalkBubble.DOT_RADIUS * unit, Color(Palette.INK, 0.85 * _opacity))


func _draw_exit_badge(
	pos: Vector2,
	badge_size: Vector2,
	text: String,
	font: Font,
	font_size: int,
	unit: float
) -> void:
	var rect := Rect2(pos - badge_size * 0.5, badge_size)
	if _exit_style == null:
		_exit_style = StyleBoxFlat.new()
	var style := _exit_style
	style.bg_color = Color(Palette.PANEL, 0.88 * _opacity)
	style.border_color = Color(Palette.EMBER, 0.92 * _opacity)
	var bw := maxi(1, int(round(1.5 * unit)))
	style.border_width_left = bw
	style.border_width_top = bw
	style.border_width_right = bw
	style.border_width_bottom = bw
	var cr := int(round(BADGE_CORNER_RADIUS * unit))
	style.corner_radius_top_left = cr
	style.corner_radius_top_right = cr
	style.corner_radius_bottom_right = cr
	style.corner_radius_bottom_left = cr
	draw_style_box(style, rect)
	if font != null and not text.is_empty():
		var ascent := font.get_ascent(font_size)
		var text_size := font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, font_size)
		var baseline := Vector2(
			rect.position.x + (rect.size.x - text_size.x) * 0.5,
			rect.position.y + (rect.size.y - text_size.y) * 0.5 + ascent
		)
		draw_string(font, baseline, text, HORIZONTAL_ALIGNMENT_LEFT, -1, font_size, Color(Palette.PAPER, _opacity))
