class_name CheckDiceAnimator
extends Control
## Procedural tactile 2d6 dice roll control for visible skill checks.
##
## Renders two warm paper-and-ink dice with authentic pip geometry via `_draw()`,
## using zero external textures or Unicode glyphs (keeping font subset checks safe).
##
## Lifecycle:
##   IDLE -> TUMBLING -> DIE_1_LOCKED -> SETTLED
##
## Headless / reused-check safety:
## When running under `headless` DisplayServer or when `instant = true` (e.g. a
## reused recorded check), `play_roll()` settles synchronously in the same call
## so existing CheckOverlay tests see final faces and settled state immediately.

signal roll_started
signal die_locked(die_index: int, face_value: int)
signal roll_settled(faces: Array[int], success: bool, crit_kind: int)

enum Phase {
	IDLE,
	TUMBLING,
	DIE_1_LOCKED,
	SETTLED,
}

const DIE_SIZE := 42.0
const DIE_GAP := 14.0
const CORNER_RADIUS := 6.0
const PIP_RADIUS := 3.4
const TUMBLE_DURATION := 0.34
const LOCK_STAGGER := 0.22
const FLIP_INTERVAL := 0.055
const CRIT_PULSE_DURATION := 0.65

var _phase: Phase = Phase.IDLE
var _target_faces: Array[int] = [1, 1]
var _display_faces: Array[int] = [1, 1]
var _success: bool = false
var _crit_kind: CheckDifficultyTier.CritKind = CheckDifficultyTier.CritKind.NONE
var _elapsed: float = 0.0
var _flip_accum: float = 0.0
var _pulse_time: float = 0.0
var _die1_bounce: float = 0.0
var _die2_bounce: float = 0.0
var _shake_offset: Vector2 = Vector2.ZERO
var _rng: RandomNumberGenerator = RandomNumberGenerator.new()


func _init() -> void:
	custom_minimum_size = Vector2(DIE_SIZE * 2.0 + DIE_GAP + 16.0, DIE_SIZE + 14.0)
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	_rng.seed = 20260410


func _ready() -> void:
	set_process(false)


## Starts a 2d6 roll animation toward `faces`. Settles immediately if `instant` is
## true or when running headless so automated tests never stall on animation timers.
func play_roll(
	faces: Array,
	success: bool,
	instant: bool = false,
	seed_override: int = -1
) -> void:
	_target_faces = _sanitize_faces(faces)
	_success = success
	_crit_kind = CheckDifficultyTier.detect_crit_from_result({"dice": _target_faces, "success": _success})
	_elapsed = 0.0
	_flip_accum = 0.0
	_pulse_time = 0.0
	_die1_bounce = 0.0
	_die2_bounce = 0.0
	_shake_offset = Vector2.ZERO

	if seed_override >= 0:
		_rng.seed = seed_override

	if instant or DisplayServer.get_name() == "headless":
		_display_faces = _target_faces.duplicate()
		_phase = Phase.SETTLED
		set_process(false)
		queue_redraw()
		roll_settled.emit(_target_faces.duplicate(), _success, int(_crit_kind))
		return

	_display_faces = [_rng.randi_range(1, 6), _rng.randi_range(1, 6)]
	_phase = Phase.TUMBLING
	set_process(true)
	queue_redraw()
	roll_started.emit()


## Deterministic test hook: runs the animated state machine even in headless mode.
func play_roll_animated_for_test(
	faces: Array, success: bool, seed_override: int = 42
) -> void:
	_target_faces = _sanitize_faces(faces)
	_success = success
	_crit_kind = CheckDifficultyTier.detect_crit_from_result({"dice": _target_faces, "success": _success})
	_elapsed = 0.0
	_flip_accum = 0.0
	_pulse_time = 0.0
	_die1_bounce = 0.0
	_die2_bounce = 0.0
	_shake_offset = Vector2.ZERO
	_rng.seed = seed_override
	_display_faces = [_rng.randi_range(1, 6), _rng.randi_range(1, 6)]
	_phase = Phase.TUMBLING
	queue_redraw()
	roll_started.emit()


func reset() -> void:
	_phase = Phase.IDLE
	_target_faces = [1, 1]
	_display_faces = [1, 1]
	_success = false
	_crit_kind = CheckDifficultyTier.CritKind.NONE
	_elapsed = 0.0
	_pulse_time = 0.0
	_die1_bounce = 0.0
	_die2_bounce = 0.0
	_shake_offset = Vector2.ZERO
	set_process(false)
	queue_redraw()


func force_settle() -> void:
	if _phase == Phase.IDLE or _phase == Phase.SETTLED:
		return
	if _phase == Phase.TUMBLING:
		_display_faces[0] = _target_faces[0]
		die_locked.emit(0, _target_faces[0])
	_display_faces[1] = _target_faces[1]
	die_locked.emit(1, _target_faces[1])
	_phase = Phase.SETTLED
	_shake_offset = Vector2.ZERO
	set_process(false)
	queue_redraw()
	roll_settled.emit(_target_faces.duplicate(), _success, int(_crit_kind))


func get_phase() -> Phase:
	return _phase


func is_settled() -> bool:
	return _phase == Phase.SETTLED


func get_display_faces() -> Array[int]:
	return _display_faces.duplicate()


func get_target_faces() -> Array[int]:
	return _target_faces.duplicate()


func get_crit_kind() -> CheckDifficultyTier.CritKind:
	return _crit_kind


## Advances the animation by `delta` seconds. Called from `_process` or directly in tests.
func step_animation(delta: float) -> void:
	if _phase == Phase.IDLE:
		return
	var dt := maxf(delta, 0.0)
	_elapsed += dt
	_flip_accum += dt

	if _phase == Phase.TUMBLING:
		if _flip_accum >= FLIP_INTERVAL:
			_flip_accum = 0.0
			_display_faces[0] = _rng.randi_range(1, 6)
			_display_faces[1] = _rng.randi_range(1, 6)
		var jitter := 2.4 * (1.0 - clampf(_elapsed / TUMBLE_DURATION, 0.0, 1.0))
		_shake_offset = Vector2(
			sin(_elapsed * 48.0) * jitter,
			cos(_elapsed * 53.0) * jitter * 0.65
		)
		if _elapsed >= TUMBLE_DURATION:
			_display_faces[0] = _target_faces[0]
			_die1_bounce = 1.0
			_phase = Phase.DIE_1_LOCKED
			die_locked.emit(0, _target_faces[0])
		queue_redraw()
		return

	if _phase == Phase.DIE_1_LOCKED:
		_die1_bounce = maxf(0.0, _die1_bounce - dt * 5.0)
		if _flip_accum >= FLIP_INTERVAL:
			_flip_accum = 0.0
			_display_faces[1] = _rng.randi_range(1, 6)
		var phase_t := _elapsed - TUMBLE_DURATION
		var jitter := 1.8 * (1.0 - clampf(phase_t / LOCK_STAGGER, 0.0, 1.0))
		_shake_offset = Vector2(sin(_elapsed * 42.0) * jitter, 0.0)
		if phase_t >= LOCK_STAGGER:
			_display_faces[1] = _target_faces[1]
			_die2_bounce = 1.0
			_shake_offset = Vector2.ZERO
			_phase = Phase.SETTLED
			_pulse_time = CRIT_PULSE_DURATION
			die_locked.emit(1, _target_faces[1])
			roll_settled.emit(_target_faces.duplicate(), _success, int(_crit_kind))
		queue_redraw()
		return

	if _phase == Phase.SETTLED:
		_die1_bounce = maxf(0.0, _die1_bounce - dt * 5.0)
		_die2_bounce = maxf(0.0, _die2_bounce - dt * 5.0)
		if _pulse_time > 0.0:
			_pulse_time = maxf(0.0, _pulse_time - dt)
			queue_redraw()
		elif _die1_bounce <= 0.0 and _die2_bounce <= 0.0:
			set_process(false)


func _process(delta: float) -> void:
	step_animation(delta)


func _draw() -> void:
	if _phase == Phase.IDLE:
		return
	var total_w := DIE_SIZE * 2.0 + DIE_GAP
	var start_x := maxf((size.x - total_w) * 0.5, 4.0)
	var base_y := maxf((size.y - DIE_SIZE) * 0.5, 4.0)

	var d1_locked := _phase == Phase.DIE_1_LOCKED or _phase == Phase.SETTLED
	var d2_locked := _phase == Phase.SETTLED

	var offset_1 := Vector2.ZERO if d1_locked else _shake_offset
	offset_1.y -= sin(_die1_bounce * PI) * 5.0
	var offset_2 := Vector2.ZERO if d2_locked else _shake_offset
	offset_2.y -= sin(_die2_bounce * PI) * 5.0

	var rect_1 := Rect2(Vector2(start_x, base_y) + offset_1, Vector2(DIE_SIZE, DIE_SIZE))
	var rect_2 := Rect2(
		Vector2(start_x + DIE_SIZE + DIE_GAP, base_y) + offset_2,
		Vector2(DIE_SIZE, DIE_SIZE)
	)
	_draw_die(rect_1, _display_faces[0], d1_locked)
	_draw_die(rect_2, _display_faces[1], d2_locked)


func _draw_die(rect: Rect2, face: int, locked: bool) -> void:
	var border_col := Palette.DICE_BORDER
	var pip_col := Palette.DICE_PIP_INK
	if _phase == Phase.SETTLED:
		if _crit_kind == CheckDifficultyTier.CritKind.CRITICAL_SUCCESS:
			border_col = Palette.CRIT_GOLD
			pip_col = Palette.CRIT_GOLD
		elif _crit_kind == CheckDifficultyTier.CritKind.CRITICAL_FAILURE:
			border_col = Palette.CRIT_CRIMSON
			pip_col = Palette.CRIT_CRIMSON
		elif _success:
			border_col = Palette.STREAM_CHECK_PASS
		else:
			border_col = Palette.STREAM_CHECK_FAIL

	# Subtle paper drop shadow
	var shadow_rect := Rect2(rect.position + Vector2(2.0, 2.5), rect.size)
	draw_rect(shadow_rect, Color(Palette.INK, 0.28), true)

	# Crit pulse halo on settled crit
	if _phase == Phase.SETTLED and _crit_kind != CheckDifficultyTier.CritKind.NONE and _pulse_time > 0.0:
		var pulse_alpha := clampf(_pulse_time / CRIT_PULSE_DURATION, 0.0, 1.0) * 0.45
		var halo_grow := (1.0 - clampf(_pulse_time / CRIT_PULSE_DURATION, 0.0, 1.0)) * 5.0
		var halo_rect := rect.grow(2.0 + halo_grow)
		draw_rect(halo_rect, Color(border_col, pulse_alpha), false, 2.0)

	# Die face body + crisp border
	var bg_alpha := 1.0 if locked else 0.90
	draw_rect(rect, Color(Palette.DICE_PAPER, bg_alpha), true)
	draw_rect(rect, border_col, false, 2.0 if locked else 1.4)

	# Standard 6-sided die pip coordinates in normalized [0..1] space.
	for norm_pos: Vector2 in _pip_positions_for(face):
		var center := rect.position + Vector2(norm_pos.x * rect.size.x, norm_pos.y * rect.size.y)
		draw_circle(center, PIP_RADIUS, pip_col)


static func _pip_positions_for(face: int) -> Array[Vector2]:
	var lo := 0.27
	var mid := 0.50
	var hi := 0.73
	match clampi(face, 1, 6):
		1:
			return [Vector2(mid, mid)]
		2:
			return [Vector2(lo, lo), Vector2(hi, hi)]
		3:
			return [Vector2(lo, lo), Vector2(mid, mid), Vector2(hi, hi)]
		4:
			return [Vector2(lo, lo), Vector2(hi, lo), Vector2(lo, hi), Vector2(hi, hi)]
		5:
			return [
				Vector2(lo, lo),
				Vector2(hi, lo),
				Vector2(mid, mid),
				Vector2(lo, hi),
				Vector2(hi, hi),
			]
		_:
			return [
				Vector2(lo, lo),
				Vector2(hi, lo),
				Vector2(lo, mid),
				Vector2(hi, mid),
				Vector2(lo, hi),
				Vector2(hi, hi),
			]


static func _sanitize_faces(faces: Array) -> Array[int]:
	var clean: Array[int] = [1, 1]
	if faces.size() >= 1:
		clean[0] = clampi(int(faces[0]), 1, 6)
	if faces.size() >= 2:
		clean[1] = clampi(int(faces[1]), 1, 6)
	return clean
