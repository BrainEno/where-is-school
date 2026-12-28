class_name WorldBarkSystem
extends Control
## Non-blocking Disco-style floating world barks anchored to 3D world positions
## or live Node3D actors (NPC chatter, ambient narration whispers, inner-voice
## murmurs, environmental cues).
##
## Features:
## - 3D-to-2D projection via active Camera3D with behind-camera culling
## - Safe viewport margin clamping so barks never clip off screen edges
## - Iterative vertical overlap relaxation so stacked barks stay legible
## - Priority-based eviction when exceeding MAX_CONCURRENT_BARKS
## - Smooth fade-in, hold (auto-scaled by CJK+Latin reading time), and fade-out
## - Deterministic `step_for_test(delta)` and pure projection helpers for headless tests

signal bark_shown(bark_id: String, kind: int)
signal bark_expired(bark_id: String)

enum BarkKind {
	NPC_BARK,
	NARRATION_FLOAT,
	INNER_VOICE_WHISPER,
	AMBIENT_CUE,
}

const MAX_CONCURRENT_BARKS := 4
const FADE_IN_SECONDS := 0.18
const FADE_OUT_SECONDS := 0.35
const MIN_HOLD_SECONDS := 1.6
const MAX_HOLD_SECONDS := 7.0
const SAFE_MARGIN := 18.0
const OVERLAP_GAP := 8.0
const DEFAULT_VERTICAL_OFFSET := 1.95
const DEFAULT_MAX_WIDTH := 280.0


class BarkEntry extends RefCounted:
	var bark_id: String = ""
	var kind: BarkKind = BarkKind.NPC_BARK
	var speaker_label: String = ""
	var text: String = ""
	var accent_color: Color = Palette.PAPER
	var anchor_node: Node3D = null
	var world_position: Vector3 = Vector3.ZERO
	var vertical_offset: float = DEFAULT_VERTICAL_OFFSET
	var priority: int = 0
	var elapsed: float = 0.0
	var hold_duration: float = 2.6
	var total_duration: float = 3.13
	var screen_rect: Rect2 = Rect2()
	var visible_on_screen: bool = false
	var alpha: float = 0.0
	var control: PanelContainer = null

	func current_world_pos() -> Vector3:
		if anchor_node != null and is_instance_valid(anchor_node) and anchor_node.is_inside_tree():
			return anchor_node.global_position + Vector3(0.0, vertical_offset, 0.0)
		return world_position + Vector3(0.0, vertical_offset, 0.0)

	func compute_alpha() -> float:
		if elapsed < 0.0 or elapsed >= total_duration:
			return 0.0
		if elapsed < FADE_IN_SECONDS:
			return clampf(elapsed / FADE_IN_SECONDS, 0.0, 1.0)
		var fade_out_start := total_duration - FADE_OUT_SECONDS
		if elapsed > fade_out_start:
			return clampf((total_duration - elapsed) / FADE_OUT_SECONDS, 0.0, 1.0)
		return 1.0


var _barks: Array[BarkEntry] = []
var _next_id: int = 0
var _camera_override: Camera3D = null
var _viewport_size_override: Vector2 = Vector2.ZERO


func _init() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)


func _ready() -> void:
	set_process(false)


func set_camera_override(camera: Camera3D) -> void:
	_camera_override = camera


func set_viewport_size_override(vp_size: Vector2) -> void:
	_viewport_size_override = vp_size


## Spawns a floating world bark anchored to a 3D node or fixed world position.
## Returns the assigned bark_id, or empty string if text is blank.
func show_bark(
	text: String,
	anchor: Variant,
	kind: BarkKind = BarkKind.NPC_BARK,
	speaker_label: String = "",
	accent_color: Color = Palette.PAPER,
	duration_override: float = 0.0,
	priority: int = 0,
	vertical_offset: float = DEFAULT_VERTICAL_OFFSET
) -> String:
	var clean_text := text.strip_edges()
	if clean_text.is_empty():
		return ""

	var entry := BarkEntry.new()
	_next_id += 1
	entry.bark_id = "bark_%04d" % _next_id
	entry.kind = kind
	entry.speaker_label = speaker_label.strip_edges()
	entry.text = clean_text
	entry.accent_color = accent_color
	entry.priority = priority
	entry.vertical_offset = vertical_offset

	if anchor is Node3D:
		entry.anchor_node = anchor as Node3D
		if entry.anchor_node.is_inside_tree():
			entry.world_position = entry.anchor_node.global_position
	elif anchor is Vector3:
		entry.world_position = anchor as Vector3

	var hold := (
		duration_override
		if duration_override > 0.0
		else clampf(
			NarrativeTypography.estimate_reading_seconds(clean_text),
			MIN_HOLD_SECONDS,
			MAX_HOLD_SECONDS
		)
	)
	entry.hold_duration = hold
	entry.total_duration = FADE_IN_SECONDS + hold + FADE_OUT_SECONDS

	_evict_if_full(entry.priority)
	entry.control = _build_bark_control(entry)
	add_child(entry.control)
	_barks.append(entry)
	_update_layout()
	set_process(DisplayServer.get_name() != "headless")
	bark_shown.emit(entry.bark_id, int(kind))
	return entry.bark_id


func dismiss_bark(bark_id: String) -> bool:
	for idx in range(_barks.size() - 1, -1, -1):
		if _barks[idx].bark_id == bark_id:
			_remove_bark_at(idx)
			return true
	return false


func clear_all() -> void:
	for idx in range(_barks.size() - 1, -1, -1):
		_remove_bark_at(idx)
	set_process(false)


func get_active_count() -> int:
	return _barks.size()


func get_active_barks() -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for entry: BarkEntry in _barks:
		out.append({
			"bark_id": entry.bark_id,
			"kind": int(entry.kind),
			"speaker_label": entry.speaker_label,
			"text": entry.text,
			"priority": entry.priority,
			"elapsed": entry.elapsed,
			"total_duration": entry.total_duration,
			"alpha": entry.alpha,
			"visible_on_screen": entry.visible_on_screen,
			"screen_rect": entry.screen_rect,
		})
	return out


## Deterministic tick for headless tests and `_process`.
func step_for_test(delta: float) -> void:
	var dt := maxf(delta, 0.0)
	for idx in range(_barks.size() - 1, -1, -1):
		var entry := _barks[idx]
		entry.elapsed += dt
		if entry.elapsed >= entry.total_duration:
			_remove_bark_at(idx)
			continue
		entry.alpha = entry.compute_alpha()
	_update_layout()
	if _barks.is_empty():
		set_process(false)


func _process(delta: float) -> void:
	step_for_test(delta)


## Pure overlap relaxation: pushes overlapping rects upward in order so no two
## simultaneous barks cover each other, then clamps inside safe viewport bounds.
static func relax_rects(
	rects: Array[Rect2], viewport_size: Vector2, margin: float = SAFE_MARGIN
) -> Array[Rect2]:
	var result: Array[Rect2] = []
	for r: Rect2 in rects:
		result.append(clamp_rect_to_viewport(r, viewport_size, margin))

	for _pass in 4:
		var moved := false
		for i in result.size():
			for j in range(i + 1, result.size()):
				var a := result[i]
				var b := result[j]
				if a.intersects(b):
					var push := (b.position.y + b.size.y) - a.position.y + OVERLAP_GAP
					if a.position.y <= b.position.y:
						a.position.y -= push * 0.5
						b.position.y += push * 0.5
					else:
						a.position.y += push * 0.5
						b.position.y -= push * 0.5
					result[i] = clamp_rect_to_viewport(a, viewport_size, margin)
					result[j] = clamp_rect_to_viewport(b, viewport_size, margin)
					moved = true
		if not moved:
			break
	return result


static func clamp_rect_to_viewport(
	rect: Rect2, viewport_size: Vector2, margin: float = SAFE_MARGIN
) -> Rect2:
	if viewport_size.x <= 0.0 or viewport_size.y <= 0.0:
		return rect
	var max_x := maxf(margin, viewport_size.x - rect.size.x - margin)
	var max_y := maxf(margin, viewport_size.y - rect.size.y - margin)
	var pos := Vector2(
		clampf(rect.position.x, margin, max_x),
		clampf(rect.position.y, margin, max_y)
	)
	return Rect2(pos, rect.size)


func _update_layout() -> void:
	if _barks.is_empty():
		return
	var vp_size := _resolve_viewport_size()
	var cam := _resolve_camera()
	var visible_indices: Array[int] = []
	var candidate_rects: Array[Rect2] = []

	for idx in _barks.size():
		var entry := _barks[idx]
		var card_size := _estimate_card_size(entry)
		var screen_pos := Vector2(vp_size.x * 0.5, vp_size.y * 0.35)
		var on_screen := true

		if cam != null and is_instance_valid(cam):
			var world_p := entry.current_world_pos()
			if cam.is_position_behind(world_p):
				on_screen = false
			else:
				screen_pos = cam.unproject_position(world_p)
		entry.visible_on_screen = on_screen
		if entry.control != null and is_instance_valid(entry.control):
			entry.control.visible = on_screen
			entry.control.modulate = Color(1.0, 1.0, 1.0, entry.alpha)

		if on_screen:
			var top_left := Vector2(screen_pos.x - card_size.x * 0.5, screen_pos.y - card_size.y)
			visible_indices.append(idx)
			candidate_rects.append(Rect2(top_left, card_size))

	var relaxed := relax_rects(candidate_rects, vp_size, SAFE_MARGIN)
	for k in visible_indices.size():
		var b_idx := visible_indices[k]
		var final_rect := relaxed[k]
		var entry := _barks[b_idx]
		entry.screen_rect = final_rect
		if entry.control != null and is_instance_valid(entry.control):
			entry.control.position = final_rect.position
			entry.control.size = final_rect.size


func _evict_if_full(incoming_priority: int) -> void:
	while _barks.size() >= MAX_CONCURRENT_BARKS:
		var victim_idx := 0
		var lowest_prio := _barks[0].priority
		for i in range(1, _barks.size()):
			if _barks[i].priority < lowest_prio:
				lowest_prio = _barks[i].priority
				victim_idx = i
		if incoming_priority < lowest_prio and _barks.size() >= MAX_CONCURRENT_BARKS:
			# Still evict oldest equal/lower priority slot to keep screen bounded.
			victim_idx = 0
		_remove_bark_at(victim_idx)


func _remove_bark_at(idx: int) -> void:
	var entry := _barks[idx]
	_barks.remove_at(idx)
	if entry.control != null and is_instance_valid(entry.control):
		entry.control.queue_free()
	bark_expired.emit(entry.bark_id)


func _build_bark_control(entry: BarkEntry) -> PanelContainer:
	var panel := PanelContainer.new()
	panel.name = entry.bark_id
	panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	panel.custom_minimum_size = Vector2(120.0, 34.0)

	var style := StyleBoxFlat.new()
	style.bg_color = Palette.BARK_BG
	style.border_color = _border_color_for(entry)
	style.border_width_left = 3
	style.border_width_top = 1
	style.border_width_right = 1
	style.border_width_bottom = 1
	style.content_margin_left = 10.0
	style.content_margin_right = 10.0
	style.content_margin_top = 6.0
	style.content_margin_bottom = 6.0
	panel.add_theme_stylebox_override(&"panel", style)

	var vbox := VBoxContainer.new()
	vbox.add_theme_constant_override(&"separation", 2)
	vbox.mouse_filter = Control.MOUSE_FILTER_IGNORE
	panel.add_child(vbox)

	if not entry.speaker_label.is_empty():
		var speaker := Label.new()
		speaker.text = entry.speaker_label
		speaker.uppercase = true
		speaker.add_theme_font_size_override(&"font_size", 11)
		speaker.add_theme_color_override(&"font_color", entry.accent_color)
		speaker.mouse_filter = Control.MOUSE_FILTER_IGNORE
		vbox.add_child(speaker)

	var body := Label.new()
	body.text = entry.text
	body.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	body.custom_minimum_size = Vector2(minf(DEFAULT_MAX_WIDTH, 220.0), 0.0)
	body.add_theme_font_size_override(&"font_size", 13)
	body.add_theme_color_override(&"font_color", Palette.PAGE_TEXT)
	body.mouse_filter = Control.MOUSE_FILTER_IGNORE
	vbox.add_child(body)

	return panel


func _border_color_for(entry: BarkEntry) -> Color:
	match entry.kind:
		BarkKind.INNER_VOICE_WHISPER:
			return Palette.EMBLEM_RING
		BarkKind.NARRATION_FLOAT:
			return Palette.BARK_BORDER
		BarkKind.AMBIENT_CUE:
			return Palette.CALLOUT_VISITED
		_:
			return entry.accent_color


func _estimate_card_size(entry: BarkEntry) -> Vector2:
	if entry.control != null and is_instance_valid(entry.control):
		var min_sz := entry.control.get_combined_minimum_size()
		if min_sz.x > 1.0 and min_sz.y > 1.0:
			return Vector2(minf(min_sz.x, DEFAULT_MAX_WIDTH), min_sz.y)
	var est_lines := maxi(1, ceili(float(entry.text.length()) / 24.0))
	var h := 20.0 + float(est_lines) * 18.0 + (16.0 if not entry.speaker_label.is_empty() else 0.0)
	return Vector2(DEFAULT_MAX_WIDTH, h)


func _resolve_camera() -> Camera3D:
	if _camera_override != null and is_instance_valid(_camera_override):
		return _camera_override
	var vp := get_viewport()
	return vp.get_camera_3d() if vp != null else null


func _resolve_viewport_size() -> Vector2:
	if _viewport_size_override.x > 0.0 and _viewport_size_override.y > 0.0:
		return _viewport_size_override
	var vp := get_viewport()
	if vp != null:
		return vp.get_visible_rect().size
	return Vector2(1280.0, 720.0)
