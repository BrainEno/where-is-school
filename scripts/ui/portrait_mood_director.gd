class_name PortraitMoodDirector
extends Control
## Reactive Disco-style portrait frame mood overlay and procedural geometric
## emblem renderer for the protagonist's six inner voices.
##
## Sits non-invasively inside or above the portrait frame (`MOUSE_FILTER_IGNORE`)
## without changing `DialoguePortraitView` geometry or aspect-ratio contracts.
## Draws subtle mood border accents, check-outcome flashes, and bespoke geometric
## emblems for each inner voice (insight, scrutiny, echo, imagination, inference,
## resonance) using pure `_draw()` primitives.

signal mood_changed(mood: int, voice_id: StringName)

enum Mood {
	NEUTRAL,
	SPEAKING,
	INNER_VOICE,
	SUBJECTIVE,
	CHECK_SUCCESS,
	CHECK_FAILURE,
	CRIT_SUCCESS,
	CRIT_FAILURE,
}

const FLASH_DURATION := 0.9
const PULSE_SPEED := 2.4

var _mood: Mood = Mood.NEUTRAL
var _voice_id: StringName = &""
var _accent_color: Color = Palette.EMBLEM_RING
var _flash_remaining: float = 0.0
var _phase: float = 0.0


func _init() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)


func _ready() -> void:
	set_process(false)


## Updates mood based on the active dialogue/stream line.
func apply_line_context(
	speaker_id: StringName,
	is_voice: bool,
	is_subjective: bool,
	accent: Color = Palette.EMBLEM_RING
) -> void:
	_accent_color = accent
	if is_voice:
		_voice_id = _ability_from_speaker(speaker_id)
		_set_mood(Mood.INNER_VOICE)
	elif is_subjective:
		_voice_id = &""
		_set_mood(Mood.SUBJECTIVE)
	elif not String(speaker_id).is_empty():
		_voice_id = &""
		_set_mood(Mood.SPEAKING)
	else:
		_voice_id = &""
		_set_mood(Mood.NEUTRAL)


## Triggers a check-outcome mood flash (pass, fail, critical success, critical failure).
func apply_check_result(result: Dictionary) -> void:
	var crit := CheckDifficultyTier.detect_crit_from_result(result)
	var success := bool(result.get("success", false))
	var ability_id := StringName(String(result.get("ability", "")))
	_voice_id = ability_id
	_flash_remaining = FLASH_DURATION
	if crit == CheckDifficultyTier.CritKind.CRITICAL_SUCCESS:
		_accent_color = Palette.CRIT_GOLD
		_set_mood(Mood.CRIT_SUCCESS)
	elif crit == CheckDifficultyTier.CritKind.CRITICAL_FAILURE:
		_accent_color = Palette.CRIT_CRIMSON
		_set_mood(Mood.CRIT_FAILURE)
	elif success:
		_accent_color = Palette.STREAM_CHECK_PASS
		_set_mood(Mood.CHECK_SUCCESS)
	else:
		_accent_color = Palette.STREAM_CHECK_FAIL
		_set_mood(Mood.CHECK_FAILURE)


func clear_mood() -> void:
	_voice_id = &""
	_flash_remaining = 0.0
	_set_mood(Mood.NEUTRAL)


func get_mood() -> Mood:
	return _mood


func get_voice_id() -> StringName:
	return _voice_id


func get_accent_color() -> Color:
	return _accent_color


func is_flash_active() -> bool:
	return _flash_remaining > 0.0


func step_visual(delta: float) -> void:
	var dt := maxf(delta, 0.0)
	_phase = fmod(_phase + dt * PULSE_SPEED, TAU)
	if _flash_remaining > 0.0:
		_flash_remaining = maxf(0.0, _flash_remaining - dt)
		if _flash_remaining <= 0.0 and _mood in [
			Mood.CHECK_SUCCESS,
			Mood.CHECK_FAILURE,
			Mood.CRIT_SUCCESS,
			Mood.CRIT_FAILURE,
		]:
			_set_mood(Mood.INNER_VOICE if not String(_voice_id).is_empty() else Mood.NEUTRAL)
	queue_redraw()


func _process(delta: float) -> void:
	step_visual(delta)


func _set_mood(next_mood: Mood) -> void:
	if _mood == next_mood and _flash_remaining <= 0.0:
		queue_redraw()
		return
	_mood = next_mood
	var active := _mood != Mood.NEUTRAL
	set_process(active and DisplayServer.get_name() != "headless")
	mood_changed.emit(int(_mood), _voice_id)
	queue_redraw()


func _draw() -> void:
	if _mood == Mood.NEUTRAL or size.x < 8.0 or size.y < 8.0:
		return
	var frame_rect := Rect2(Vector2(2.0, 2.0), size - Vector2(4.0, 4.0))
	var col := _mood_border_color()
	var pulse := 0.85 + 0.15 * sin(_phase)

	# Outer mood frame border
	var border_w := 3.0 if _mood in [Mood.CRIT_SUCCESS, Mood.CRIT_FAILURE] else 2.0
	draw_rect(frame_rect, Color(col, 0.82 * pulse), false, border_w)

	# Subtle corner ticks for literary framing
	_draw_corner_ticks(frame_rect, Color(col, 0.92), 10.0)

	# Flash wash on check resolution
	if _flash_remaining > 0.0:
		var flash_a := clampf(_flash_remaining / FLASH_DURATION, 0.0, 1.0) * 0.22
		draw_rect(frame_rect, Color(col, flash_a), true)

	# Procedural inner-voice geometric emblem in top-right badge area
	if not String(_voice_id).is_empty():
		var radius := minf(size.x, size.y) * 0.11
		radius = clampf(radius, 10.0, 20.0)
		var center := Vector2(size.x - radius - 10.0, radius + 10.0)
		_draw_voice_emblem(center, radius, _voice_id, col)


func _mood_border_color() -> Color:
	match _mood:
		Mood.CRIT_SUCCESS:
			return Palette.CRIT_GOLD
		Mood.CRIT_FAILURE:
			return Palette.CRIT_CRIMSON
		Mood.CHECK_SUCCESS:
			return Palette.STREAM_CHECK_PASS
		Mood.CHECK_FAILURE:
			return Palette.STREAM_CHECK_FAIL
		Mood.SUBJECTIVE:
			return Palette.RED_INK
		Mood.INNER_VOICE:
			return _accent_color
		Mood.SPEAKING:
			return Palette.ACCENT
		_:
			return Palette.NOTEBOOK_MUTED


func _draw_corner_ticks(rect: Rect2, color: Color, length: float) -> void:
	var tl := rect.position
	var tr := Vector2(rect.end.x, rect.position.y)
	var bl := Vector2(rect.position.x, rect.end.y)
	var br := rect.end
	draw_line(tl, tl + Vector2(length, 0.0), color, 2.0)
	draw_line(tl, tl + Vector2(0.0, length), color, 2.0)
	draw_line(tr, tr + Vector2(-length, 0.0), color, 2.0)
	draw_line(tr, tr + Vector2(0.0, length), color, 2.0)
	draw_line(bl, bl + Vector2(length, 0.0), color, 2.0)
	draw_line(bl, bl + Vector2(0.0, -length), color, 2.0)
	draw_line(br, br + Vector2(-length, 0.0), color, 2.0)
	draw_line(br, br + Vector2(0.0, -length), color, 2.0)


func _draw_voice_emblem(
	center: Vector2, radius: float, voice_id: StringName, color: Color
) -> void:
	draw_circle(center, radius, Color(Palette.INK, 0.78))
	draw_arc(center, radius, 0.0, TAU, 24, Color(Palette.EMBLEM_RING, 0.85), 1.5)
	var r := radius * 0.56
	match String(voice_id):
		"insight":
			# Diamond eye
			var pts := PackedVector2Array([
				center + Vector2(-r, 0.0),
				center + Vector2(0.0, -r * 0.65),
				center + Vector2(r, 0.0),
				center + Vector2(0.0, r * 0.65),
				center + Vector2(-r, 0.0),
			])
			draw_polyline(pts, color, 1.6, true)
			draw_circle(center, r * 0.25, color)
		"scrutiny":
			# Crosshair reticle
			draw_arc(center, r * 0.75, 0.0, TAU, 18, color, 1.4)
			draw_line(center + Vector2(-r, 0.0), center + Vector2(r, 0.0), color, 1.2)
			draw_line(center + Vector2(0.0, -r), center + Vector2(0.0, r), color, 1.2)
		"echo":
			# Concentric ripple rings
			draw_arc(center, r * 0.4, 0.0, TAU, 16, color, 1.4)
			draw_arc(center, r * 0.82, 0.0, TAU, 20, Color(color, 0.75), 1.2)
		"imagination":
			# Four-point star
			var star := PackedVector2Array([
				center + Vector2(0.0, -r),
				center + Vector2(r * 0.28, -r * 0.28),
				center + Vector2(r, 0.0),
				center + Vector2(r * 0.28, r * 0.28),
				center + Vector2(0.0, r),
				center + Vector2(-r * 0.28, r * 0.28),
				center + Vector2(-r, 0.0),
				center + Vector2(-r * 0.28, -r * 0.28),
				center + Vector2(0.0, -r),
			])
			draw_polyline(star, color, 1.4, true)
		"inference":
			# Connected triangle nodes
			var a := center + Vector2(0.0, -r * 0.85)
			var b := center + Vector2(-r * 0.8, r * 0.65)
			var c := center + Vector2(r * 0.8, r * 0.65)
			draw_polyline(PackedVector2Array([a, b, c, a]), color, 1.3, true)
			draw_circle(a, 2.0, color)
			draw_circle(b, 2.0, color)
			draw_circle(c, 2.0, color)
		"resonance":
			# Sine wave chord
			var wave := PackedVector2Array()
			for step in 9:
				var t := float(step) / 8.0
				var wx := lerpf(-r, r, t)
				var wy := sin(t * TAU) * r * 0.55
				wave.append(center + Vector2(wx, wy))
			draw_polyline(wave, color, 1.6, true)
		_:
			draw_circle(center, r * 0.45, color)


static func _ability_from_speaker(speaker_id: StringName) -> StringName:
	var raw := String(speaker_id).strip_edges().to_lower()
	if raw.begins_with("voice_"):
		return StringName(raw.substr(6))
	return StringName(raw)
