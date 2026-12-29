class_name CameraPrecisionMath
extends RefCounted
## Pure, deterministic camera math primitives for `CameraRig`, `CameraBasisLatch`,
## and `SpatialPrecisionAuditor`.
##
## Centralizes:
## - Collinearity/zenith-safe look-at construction (issue #562),
## - Exact `CameraZone` + `CameraShot` layer composition anchored on `base_offset`
##   rather than the static default offset (issue #558),
## - Cylindrical offset interpolation with degenerate-radius protection,
## - Horizontal azimuth, shortest signed angular delta, and right-handed basis
##   orthonormality diagnostics,
## - `CameraZone` floor-clearance and azimuth-reversal safety auditing (issue #559).

const MIN_LOOK_DISTANCE := 0.0001
const COLLINEAR_DOT_LIMIT := 0.999
const MIN_PLANAR_LENGTH_SQ := 0.000001
const DEFAULT_ORTHONORMAL_TOLERANCE := 0.0005
const DEFAULT_CEILING_CLEARANCE := 0.30
const DEFAULT_MAX_AZIMUTH_DELTA_DEGREES := 60.0


## Computes a right-handed orthonormal `Basis` looking from `eye` toward `target`,
## switching cleanly to an orthogonal fallback up vector whenever the view ray is
## nearly collinear with `up` (for example, straight-down zenith framing).
static func safe_look_at_basis(eye: Vector3, target: Vector3, up: Vector3 = Vector3.UP) -> Basis:
	var delta := target - eye
	if delta.length_squared() < MIN_LOOK_DISTANCE * MIN_LOOK_DISTANCE:
		return Basis.IDENTITY
	var forward := delta.normalized()
	var safe_up := up.normalized() if up.length_squared() > MIN_PLANAR_LENGTH_SQ else Vector3.UP
	if absf(forward.dot(safe_up)) > COLLINEAR_DOT_LIMIT:
		safe_up = _fallback_up_for_forward(forward)
	return Basis.looking_at(forward, safe_up).orthonormalized()


## Applies a zenith-safe look-at transform to `node` in global space.
## Returns true when the requested `up` vector was usable directly, or false when a
## collinearity or zero-distance fallback had to be engaged.
static func apply_safe_look_at(node: Node3D, target: Vector3, up: Vector3 = Vector3.UP) -> bool:
	if node == null:
		return false
	var eye := node.global_position
	var delta := target - eye
	if delta.length_squared() < MIN_LOOK_DISTANCE * MIN_LOOK_DISTANCE:
		return false
	var forward := delta.normalized()
	var safe_up := up.normalized() if up.length_squared() > MIN_PLANAR_LENGTH_SQ else Vector3.UP
	var used_primary_up := true
	if absf(forward.dot(safe_up)) > COLLINEAR_DOT_LIMIT:
		safe_up = _fallback_up_for_forward(forward)
		used_primary_up = false
	node.global_basis = Basis.looking_at(forward, safe_up).orthonormalized()
	return used_primary_up


## Chooses a deterministic fallback up vector orthogonal to a near-vertical view ray.
static func _fallback_up_for_forward(forward: Vector3) -> Vector3:
	if absf(forward.dot(Vector3.FORWARD)) <= COLLINEAR_DOT_LIMIT:
		return Vector3.FORWARD
	return Vector3.RIGHT


## Computes the camera offset for a `CameraShot` relative to the *active* base offset
## (which already includes any active `CameraZone` blend), rather than the static
## default `CameraRig.offset` (issue #558).
static func compose_shot_offset(
	base_offset: Vector3,
	yaw_degrees: float,
	distance_scale: float,
	height_scale: float
) -> Vector3:
	var swung := base_offset.rotated(Vector3.UP, deg_to_rad(yaw_degrees)) * distance_scale
	swung.y *= height_scale
	return swung


## Composes one or more weighted focus/insert layers on top of the active zone base pose.
## Each entry in `layers` must provide:
## - `weight`: float in [0, 1]
## - `centre`: Vector3 (resolved target anchor for this layer)
## - `eye_offset`: Vector3 (resolved camera offset for this layer)
## - `fov`: float
## - `look_height`: float (< 0 means inherit `base_aim`)
##
## Guarantees exact endpoint fidelity:
## - total weight == 0  -> exact `(base_anchor, base_offset, base_fov, base_aim)`
## - single layer weight == 1 -> exact `(centre, eye_offset, fov, look_height)`
## - overlapping layers -> convex blend with zero static-offset drift.
static func compose_focus_layers(
	base_anchor: Vector3,
	base_offset: Vector3,
	base_fov: float,
	base_aim: float,
	layers: Array[Dictionary]
) -> Dictionary:
	var anchor := base_anchor
	var camera_offset := base_offset
	var lens := base_fov
	var aim := base_aim
	var total := 0.0
	for layer: Dictionary in layers:
		total += maxf(0.0, float(layer.get("weight", 0.0)))
	if total > 0.0:
		var share := 1.0 / maxf(total, 1.0)
		for layer: Dictionary in layers:
			var weight := maxf(0.0, float(layer.get("weight", 0.0))) * share
			if weight <= 0.0:
				continue
			var centre: Vector3 = layer.get("centre", base_anchor)
			var eye_offset: Vector3 = layer.get("eye_offset", base_offset)
			var layer_fov := float(layer.get("fov", base_fov))
			var layer_aim := float(layer.get("look_height", -1.0))
			anchor += (centre - base_anchor) * weight
			camera_offset += (eye_offset - base_offset) * weight
			lens += (layer_fov - base_fov) * weight
			if layer_aim >= 0.0:
				aim += (layer_aim - base_aim) * weight
	return {
		"anchor": anchor,
		"camera_offset": camera_offset,
		"fov": lens,
		"aim": aim,
		"total_weight": minf(total, 1.0),
	}


## Blends two camera offsets in cylindrical coordinates (planar radius + shortest azimuth
## angle + linear height). Falls back to linear XZ interpolation if either offset sits on
## the vertical axis (`radius < 1e-4`), avoiding arbitrary `atan2(0, 0)` azimuth jumps.
static func blend_offset_cylindrical(from_offset: Vector3, to_offset: Vector3, weight: float) -> Vector3:
	var t := clampf(weight, 0.0, 1.0)
	var r0 := Vector2(from_offset.x, from_offset.z).length()
	var r1 := Vector2(to_offset.x, to_offset.z).length()
	var y := lerpf(from_offset.y, to_offset.y, t)
	if r0 < MIN_LOOK_DISTANCE or r1 < MIN_LOOK_DISTANCE:
		return Vector3(
			lerpf(from_offset.x, to_offset.x, t),
			y,
			lerpf(from_offset.z, to_offset.z, t)
		)
	var a0 := atan2(from_offset.x, from_offset.z)
	var a1 := atan2(to_offset.x, to_offset.z)
	var radius := lerpf(r0, r1, t)
	var angle := lerp_angle(a0, a1, t)
	return Vector3(sin(angle) * radius, y, cos(angle) * radius)


## Horizontal compass azimuth in [0, 360) degrees of a camera's look direction from `offset_vec`
## toward the origin (0° = -Z North, 90° = +X East, 180° = +Z South, 270° = -X West).
## Returns NaN if the horizontal projection is degenerate (pure vertical offset).
static func look_azimuth_degrees(offset_vec: Vector3) -> float:
	var look_x := -offset_vec.x
	var look_z := -offset_vec.z
	if look_x * look_x + look_z * look_z < MIN_PLANAR_LENGTH_SQ:
		return NAN
	var deg := rad_to_deg(atan2(look_x, -look_z))
	return fposmod(deg, 360.0)


## Wraps an angle in degrees into (-180, 180].
static func wrap_degrees_signed(degrees: float) -> float:
	var wrapped := fposmod(degrees + 180.0, 360.0) - 180.0
	if is_equal_approx(wrapped, -180.0):
		return 180.0
	return wrapped


## Shortest unsigned angular difference in [0, 180] degrees between two angles.
static func angular_delta_degrees(deg_a: float, deg_b: float) -> float:
	if is_nan(deg_a) or is_nan(deg_b):
		return 0.0
	return absf(wrap_degrees_signed(deg_b - deg_a))


## Extracts safe horizontal movement axes (`right`, `forward`) from a camera basis.
## Guarantees unit-length orthogonal XZ vectors even if the camera looks straight down.
static func planar_axes_from_basis(view_basis: Basis) -> Dictionary:
	var right := Vector3(view_basis.x.x, 0.0, view_basis.x.z)
	var forward := Vector3(-view_basis.z.x, 0.0, -view_basis.z.z)
	if right.length_squared() < MIN_PLANAR_LENGTH_SQ and forward.length_squared() < MIN_PLANAR_LENGTH_SQ:
		return {"right": Vector3.RIGHT, "forward": Vector3.FORWARD}
	if right.length_squared() < MIN_PLANAR_LENGTH_SQ:
		forward = forward.normalized()
		right = forward.cross(Vector3.UP).normalized()
	elif forward.length_squared() < MIN_PLANAR_LENGTH_SQ:
		right = right.normalized()
		forward = Vector3.UP.cross(right).normalized()
	else:
		forward = forward.normalized()
		right = forward.cross(Vector3.UP).normalized()
	return {"right": right, "forward": forward}


## Maximum element-wise deviation of `b.transposed() * b` from `Basis.IDENTITY`.
static func basis_orthonormality_error(b: Basis) -> float:
	var gram := b.transposed() * b
	var err := 0.0
	err = maxf(err, absf(gram.x.x - 1.0))
	err = maxf(err, absf(gram.y.y - 1.0))
	err = maxf(err, absf(gram.z.z - 1.0))
	err = maxf(err, absf(gram.x.y))
	err = maxf(err, absf(gram.x.z))
	err = maxf(err, absf(gram.y.x))
	err = maxf(err, absf(gram.y.z))
	err = maxf(err, absf(gram.z.x))
	err = maxf(err, absf(gram.z.y))
	return err


## True when `b` is finite, orthonormal within `tolerance`, and right-handed (`det > 0`).
static func is_right_handed_orthonormal(b: Basis, tolerance: float = DEFAULT_ORTHONORMAL_TOLERANCE) -> bool:
	if not b.is_finite():
		return false
	if absf(b.determinant() - 1.0) > tolerance:
		return false
	return basis_orthonormality_error(b) <= tolerance


## Evaluates whether a `CameraZone` offset is safe with respect to:
## 1. Floor/ceiling clearance (`camera_world_y <= ceiling_y - clearance`),
## 2. Azimuth discontinuity against `default_offset` (`<= max_azimuth_delta_deg`),
## 3. Non-zenith look angle (`|dir.dot(UP)| <= COLLINEAR_DOT_LIMIT`).
static func evaluate_zone_safety(
	zone_floor_y: float,
	zone_offset: Vector3,
	default_offset: Vector3,
	ceiling_y: float = INF,
	ceiling_clearance: float = DEFAULT_CEILING_CLEARANCE,
	max_azimuth_delta_deg: float = DEFAULT_MAX_AZIMUTH_DELTA_DEGREES,
	target_height: float = 0.9
) -> Dictionary:
	var errors := PackedStringArray()
	var camera_y := zone_floor_y + zone_offset.y
	if not is_inf(ceiling_y):
		var max_safe_y := ceiling_y - ceiling_clearance
		if camera_y > max_safe_y:
			errors.append(
				"Camera world Y %.2fm exceeds safe ceiling limit %.2fm (ceiling %.2fm - clearance %.2fm)."
				% [camera_y, max_safe_y, ceiling_y, ceiling_clearance]
			)
	var default_az := look_azimuth_degrees(default_offset)
	var zone_az := look_azimuth_degrees(zone_offset)
	var az_delta := angular_delta_degrees(default_az, zone_az)
	if is_nan(zone_az):
		errors.append("Camera zone offset %s has degenerate zero horizontal radius." % str(zone_offset))
	elif az_delta > max_azimuth_delta_deg:
		errors.append(
			"Camera zone azimuth %.2f deg deviates %.2f deg from default %.2f deg (limit %.2f deg)."
			% [zone_az, az_delta, default_az, max_azimuth_delta_deg]
		)
	var look_vec := Vector3(0.0, target_height, 0.0) - zone_offset
	var vertical_dot := 1.0
	if look_vec.length_squared() >= MIN_LOOK_DISTANCE * MIN_LOOK_DISTANCE:
		vertical_dot = absf(look_vec.normalized().dot(Vector3.UP))
	if vertical_dot > COLLINEAR_DOT_LIMIT:
		errors.append("Camera zone look ray is near-collinear with Vector3.UP (|dot|=%.5f)." % vertical_dot)
	return {
		"ok": errors.is_empty(),
		"camera_y": camera_y,
		"default_azimuth_deg": default_az,
		"zone_azimuth_deg": zone_az,
		"azimuth_delta_deg": az_delta,
		"vertical_dot": vertical_dot,
		"errors": errors,
	}
