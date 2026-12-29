class_name CameraBasisLatch
extends RefCounted
## Stabilizes camera-relative movement controls across `CameraZone` transitions (issue #559).
##
## Without latching, holding W while crossing a `CameraZone` whose azimuth differs from the
## previous framing smoothly or abruptly rotates `planar_right()` / `planar_forward()` beneath
## the player's fingers, steering them sideways or even straight back out of the zone.
##
## Lifecycle:
## 1. While directional input is zero (idle), the latch tracks the live camera basis directly.
## 2. The moment directional input becomes non-zero, the latch captures the current
##    `(planar_right, planar_forward)` and the initial input direction.
## 3. While the player continues holding roughly the same input direction, `resolve_direction()`
##    evaluates movement against the latched basis — so any `CameraZone` swing happening
##    mid-stride never twists their heading.
## 4. The latch releases cleanly when:
##    - Input returns to zero for `idle_release_seconds` (or immediately if `idle_release_seconds <= 0`),
##    - The player deliberately steers their input vector by more than `realign_angle_degrees`
##      from the direction held when the latch engaged,
##    - `reset()` is called (room teleport, `snap_zone()`, dialogue lock, or path takeover).

const DEFAULT_RETAIN_ANGLE_DEGREES := 55.0
const DEFAULT_IDLE_RELEASE_SECONDS := 0.08
const INPUT_DEADZONE := 0.05

var realign_angle_degrees: float = DEFAULT_RETAIN_ANGLE_DEGREES
var idle_release_seconds: float = DEFAULT_IDLE_RELEASE_SECONDS

var _latched: bool = false
var _latched_right: Vector3 = Vector3.RIGHT
var _latched_forward: Vector3 = Vector3.FORWARD
var _latched_input_dir: Vector2 = Vector2.ZERO
var _idle_elapsed: float = 0.0
var _last_live_right: Vector3 = Vector3.RIGHT
var _last_live_forward: Vector3 = Vector3.FORWARD


func _init(
	p_realign_angle_degrees: float = DEFAULT_RETAIN_ANGLE_DEGREES,
	p_idle_release_seconds: float = DEFAULT_IDLE_RELEASE_SECONDS
) -> void:
	realign_angle_degrees = maxf(5.0, p_realign_angle_degrees)
	idle_release_seconds = maxf(0.0, p_idle_release_seconds)


## Clears any latched basis immediately. Call on scene transitions, teleports,
## `CameraRig.snap_zone()`, or when manual control is disabled.
func reset() -> void:
	_latched = false
	_latched_input_dir = Vector2.ZERO
	_idle_elapsed = 0.0


## True while movement is currently evaluated against a latched camera basis.
func is_latched() -> bool:
	return _latched


## Returns the currently active planar basis (`{"right": Vector3, "forward": Vector3}`).
func get_active_basis() -> Dictionary:
	if _latched:
		return {"right": _latched_right, "forward": _latched_forward}
	return {"right": _last_live_right, "forward": _last_live_forward}


## Angular divergence (degrees) between the latched forward axis and the live camera
## forward axis. Returns 0 when unlatched.
func get_divergence_degrees() -> float:
	if not _latched:
		return 0.0
	var live_f := _normalize_planar(_last_live_forward, Vector3.FORWARD)
	var latched_f := _normalize_planar(_latched_forward, Vector3.FORWARD)
	return rad_to_deg(acos(clampf(live_f.dot(latched_f), -1.0, 1.0)))


## Updates latch state for this physics tick and converts `input_vector` (standard
## `Input.get_vector(left, right, forward, back)` layout) into a normalized world-space
## movement direction (or `Vector3.ZERO` when idle).
func resolve_direction(
	input_vector: Vector2,
	live_right: Vector3,
	live_forward: Vector3,
	delta: float = 0.0
) -> Vector3:
	_last_live_right = _normalize_planar(live_right, Vector3.RIGHT)
	_last_live_forward = _normalize_planar(live_forward, Vector3.FORWARD)

	if input_vector.length() <= INPUT_DEADZONE:
		if _latched:
			_idle_elapsed += maxf(0.0, delta)
			if _idle_elapsed >= idle_release_seconds:
				reset()
		return Vector3.ZERO

	_idle_elapsed = 0.0
	var input_dir := input_vector.normalized()
	if not _latched:
		_capture(input_dir)
	else:
		var steer_angle := rad_to_deg(acos(clampf(_latched_input_dir.dot(input_dir), -1.0, 1.0)))
		if steer_angle >= realign_angle_degrees:
			# The player intentionally changed stick/WASD heading: re-latch on the live camera.
			_capture(input_dir)

	var basis_right := _latched_right if _latched else _last_live_right
	var basis_forward := _latched_forward if _latched else _last_live_forward
	var direction := basis_right * input_vector.x + basis_forward * -input_vector.y
	if direction.length_squared() > 0.0001:
		return direction.normalized()
	return Vector3.ZERO


## Returns a diagnostic snapshot for tests and telemetry.
func get_debug_snapshot() -> Dictionary:
	return {
		"latched": _latched,
		"latched_right": _latched_right,
		"latched_forward": _latched_forward,
		"live_right": _last_live_right,
		"live_forward": _last_live_forward,
		"divergence_degrees": get_divergence_degrees(),
		"idle_elapsed": _idle_elapsed,
	}


func _capture(input_dir: Vector2) -> void:
	_latched = true
	_latched_right = _last_live_right
	_latched_forward = _last_live_forward
	_latched_input_dir = input_dir
	_idle_elapsed = 0.0


static func _normalize_planar(vec: Vector3, fallback: Vector3) -> Vector3:
	var flat := Vector3(vec.x, 0.0, vec.z)
	if flat.length_squared() < CameraPrecisionMath.MIN_PLANAR_LENGTH_SQ:
		return fallback
	return flat.normalized()
