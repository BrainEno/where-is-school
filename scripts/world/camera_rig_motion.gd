class_name CameraRigMotion
extends RefCounted
## Smooth follow damping, subtle deadzone, wheel zoom and drag look-ahead pan for `CameraRig`.
##
## Kept as a dedicated helper so `CameraRig` stays focused on framing composition, zones
## and shots while player-facing camera feel (inertia, deadzone, zoom, look-ahead) lives
## in one cohesive unit.

## Seconds for the follow anchor to close ~95% of a step (0 disables damping).
var follow_smooth_seconds: float = 0.28
## Horizontal deadzone radius (metres) around the current anchor for idle micro-nudges.
var follow_deadzone_radius: float = 0.12
## Minimum and maximum distance multipliers for mouse-wheel zoom.
var zoom_min: float = 0.72
var zoom_max: float = 1.32
## Zoom multiplier change per wheel notch.
var zoom_step: float = 0.10
## Seconds for zoom transitions to settle (~95%).
var zoom_smooth_seconds: float = 0.24
## Maximum horizontal look-ahead pan radius (metres) on the XZ plane.
var max_pan_radius: float = 2.8
## World metres panned per screen pixel dragged (scaled by current zoom).
var pan_sensitivity: float = 0.0065
## Seconds for pan to follow the cursor while dragging.
var pan_smooth_seconds: float = 0.14
## Seconds for pan to glide back to center after release or player movement.
var pan_return_seconds: float = 0.36
## Minimum target displacement in a physics tick that counts as player movement and
## triggers smooth pan return.
const MOVE_RECENTER_THRESHOLD := 0.015

var follow_anchor: Vector3 = Vector3.ZERO
var follow_velocity: Vector3 = Vector3.ZERO
var follow_initialized: bool = false
var _follow_engaged: bool = false
var _last_target_pos: Vector3 = Vector3.ZERO

var zoom_scale: float = 1.0
var zoom_target: float = 1.0
var zoom_velocity: float = 0.0

var pan_offset: Vector3 = Vector3.ZERO
var pan_target: Vector3 = Vector3.ZERO
var pan_velocity: Vector3 = Vector3.ZERO
var pan_dragging: bool = false
var pan_button: int = 0


## Snaps the follow anchor immediately to `target_pos` (boot, teleport, room change)
## and clears any active look-ahead pan.
func snap(target_pos: Vector3, clear_pan_offset: bool = true) -> void:
	follow_anchor = target_pos
	follow_velocity = Vector3.ZERO
	follow_initialized = true
	_follow_engaged = false
	_last_target_pos = target_pos
	if clear_pan_offset:
		clear_pan()


## Advances follow damping, zoom smoothing and look-ahead pan for one physics tick.
func step(target_pos: Vector3, delta: float, allow_pan: bool) -> void:
	if not follow_initialized:
		snap(target_pos, false)
	else:
		if target_pos.distance_to(_last_target_pos) > MOVE_RECENTER_THRESHOLD:
			if pan_dragging or pan_target.length_squared() > 0.000001:
				end_pan()
		_last_target_pos = target_pos
		_step_follow(target_pos, delta)
	_step_zoom(delta)
	if not allow_pan and (pan_dragging or pan_target.length_squared() > 0.000001):
		end_pan()
	_step_pan(delta)


func _step_follow(target_pos: Vector3, delta: float) -> void:
	var dx := target_pos.x - follow_anchor.x
	var dz := target_pos.z - follow_anchor.z
	var h_dist := Vector2(dx, dz).length()
	var desired := target_pos
	if follow_deadzone_radius > 0.0:
		if not _follow_engaged:
			if h_dist <= follow_deadzone_radius:
				desired = Vector3(follow_anchor.x, target_pos.y, follow_anchor.z)
			else:
				_follow_engaged = true
	if follow_smooth_seconds <= 0.0 or delta <= 0.0:
		follow_anchor = desired
		follow_velocity = Vector3.ZERO
		if desired == target_pos:
			_follow_engaged = false
		return
	var sx := smooth_damp_unclamped(follow_anchor.x, desired.x, follow_velocity.x, follow_smooth_seconds, delta)
	var sy := smooth_damp_unclamped(follow_anchor.y, desired.y, follow_velocity.y, follow_smooth_seconds, delta)
	var sz := smooth_damp_unclamped(follow_anchor.z, desired.z, follow_velocity.z, follow_smooth_seconds, delta)
	follow_anchor = Vector3(sx.x, sy.x, sz.x)
	follow_velocity = Vector3(sx.y, sy.y, sz.y)
	if _follow_engaged:
		var rem := Vector2(target_pos.x - follow_anchor.x, target_pos.z - follow_anchor.z).length()
		var vel := Vector2(follow_velocity.x, follow_velocity.z).length()
		if rem < 0.005 and vel < 0.02:
			follow_anchor.x = target_pos.x
			follow_anchor.z = target_pos.z
			follow_velocity.x = 0.0
			follow_velocity.z = 0.0
			_follow_engaged = false


func _step_zoom(delta: float) -> void:
	if zoom_smooth_seconds <= 0.0 or delta <= 0.0:
		zoom_scale = zoom_target
		zoom_velocity = 0.0
		return
	var stepped := smooth_damp_unclamped(zoom_scale, zoom_target, zoom_velocity, zoom_smooth_seconds, delta)
	zoom_scale = clampf(stepped.x, zoom_min, zoom_max)
	zoom_velocity = stepped.y


func _step_pan(delta: float) -> void:
	var seconds := pan_smooth_seconds if pan_dragging else pan_return_seconds
	if seconds <= 0.0 or delta <= 0.0:
		pan_offset = pan_target
		pan_velocity = Vector3.ZERO
		return
	var sx := smooth_damp_unclamped(pan_offset.x, pan_target.x, pan_velocity.x, seconds, delta)
	var sz := smooth_damp_unclamped(pan_offset.z, pan_target.z, pan_velocity.z, seconds, delta)
	pan_offset = Vector3(sx.x, 0.0, sz.x)
	pan_velocity = Vector3(sx.y, 0.0, sz.y)


func nudge_zoom(steps: float) -> void:
	zoom_target = clampf(zoom_target + steps * zoom_step, zoom_min, zoom_max)


func set_zoom(scale: float, immediate: bool = false) -> void:
	zoom_target = clampf(scale, zoom_min, zoom_max)
	if immediate:
		zoom_scale = zoom_target
		zoom_velocity = 0.0


func begin_pan(button: int) -> void:
	pan_dragging = true
	pan_button = button


func end_pan(button: int = 0) -> void:
	if button != 0 and button != pan_button:
		return
	pan_dragging = false
	pan_button = 0
	pan_target = Vector3.ZERO


func add_pan_drag(relative: Vector2, right: Vector3, forward: Vector3) -> void:
	var factor := pan_sensitivity * zoom_scale
	var delta_world := (-right * relative.x + forward * relative.y) * factor
	delta_world.y = 0.0
	pan_target = _clamp_planar(pan_target + delta_world, max_pan_radius)


func clear_pan() -> void:
	pan_dragging = false
	pan_button = 0
	pan_target = Vector3.ZERO
	pan_offset = Vector3.ZERO
	pan_velocity = Vector3.ZERO


## Processes unhandled mouse wheel zoom and right/middle-click look-ahead drag.
## Returns true when the event was consumed.
func handle_unhandled_input(
	event: InputEvent, can_zoom: bool, can_pan: bool, right: Vector3, forward: Vector3
) -> bool:
	if event is InputEventMouseButton:
		var mouse := event as InputEventMouseButton
		if mouse.button_index == MOUSE_BUTTON_WHEEL_UP and mouse.pressed:
			if not can_zoom:
				return false
			nudge_zoom(-maxf(1.0, mouse.factor))
			return true
		if mouse.button_index == MOUSE_BUTTON_WHEEL_DOWN and mouse.pressed:
			if not can_zoom:
				return false
			nudge_zoom(maxf(1.0, mouse.factor))
			return true
		if mouse.button_index == MOUSE_BUTTON_RIGHT or mouse.button_index == MOUSE_BUTTON_MIDDLE:
			if mouse.pressed:
				if not can_pan:
					return false
				begin_pan(mouse.button_index)
				return true
			if pan_dragging and pan_button == mouse.button_index:
				end_pan(mouse.button_index)
				return true
	elif event is InputEventMouseMotion and pan_dragging:
		if not can_pan:
			end_pan()
			return false
		var motion := event as InputEventMouseMotion
		add_pan_drag(motion.relative, right, forward)
		return true
	return false


static func _clamp_planar(vec: Vector3, radius: float) -> Vector3:
	var flat := Vector2(vec.x, vec.z)
	if flat.length() > radius and radius > 0.0:
		flat = flat.normalized() * radius
	return Vector3(flat.x, 0.0, flat.y)


## Cylindrically blends two camera offsets so zone transitions orbit smoothly.
static func blend_offset(from_offset: Vector3, to_offset: Vector3, weight: float) -> Vector3:
	var r0 := Vector2(from_offset.x, from_offset.z).length()
	var r1 := Vector2(to_offset.x, to_offset.z).length()
	var a0 := atan2(from_offset.x, from_offset.z)
	var a1 := atan2(to_offset.x, to_offset.z)
	var radius := lerpf(r0, r1, weight)
	var angle := lerp_angle(a0, a1, weight)
	return Vector3(sin(angle) * radius, lerpf(from_offset.y, to_offset.y, weight), cos(angle) * radius)


## Critically damped step toward `target` (reaches ~95% in `seconds`, never overshoots).
## Returns (value, velocity), clamped to [0, 1] for normalized blend weights.
static func smooth_damp(
	current: float, target: float, velocity: float, seconds: float, delta: float
) -> Vector2:
	var stepped := smooth_damp_unclamped(current, target, velocity, seconds, delta)
	return Vector2(clampf(stepped.x, 0.0, 1.0), stepped.y)


## Critically damped step toward `target` without [0, 1] clamping. Returns (value, velocity).
static func smooth_damp_unclamped(
	current: float, target: float, velocity: float, seconds: float, delta: float
) -> Vector2:
	var smooth_time := maxf(0.0001, seconds * 0.42)
	var omega := 2.0 / smooth_time
	var x := omega * delta
	var decay := 1.0 / (1.0 + x + 0.48 * x * x + 0.235 * x * x * x)
	var change := current - target
	var temp := (velocity + omega * change) * delta
	var next_velocity := (velocity - omega * temp) * decay
	var value := target + (change + temp) * decay
	if (target - current > 0.0) == (value > target):
		value = target
		next_velocity = 0.0
	if absf(value - target) < 0.001 and absf(next_velocity) < 0.02:
		value = target
		next_velocity = 0.0
	return Vector2(value, next_velocity)
