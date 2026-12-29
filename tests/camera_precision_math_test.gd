extends SceneTree
## Unit tests for CameraPrecisionMath (issues #558, #559, #563).
##
## Verifies zenith-safe look-at basis construction, exact additive focus-layer
## offset composition anchored on base_offset, cylindrical offset blending,
## azimuth wraparound math, planar basis projection, and CameraZone safety
## evaluation.

const TestHarness := preload("res://tests/test_harness.gd")

const DEFAULT_OFFSET := Vector3(3.4, 6.4, 3.4)
const EPS := 1e-4


func _initialize() -> void:
	TestHarness.arm_watchdog(self, 30.0, "camera_precision_math_test")
	call_deferred("_run")


func _run() -> void:
	await process_frame
	var checker := TestHarness.Checker.new()

	TestHarness.stage = "safe_look_at_basis"
	_test_safe_look_at_basis(checker)

	TestHarness.stage = "apply_safe_look_at"
	_test_apply_safe_look_at(checker)

	TestHarness.stage = "focus_layer_composition"
	_test_focus_layer_composition(checker)

	TestHarness.stage = "cylindrical_blend"
	_test_cylindrical_blend(checker)

	TestHarness.stage = "azimuth_and_angles"
	_test_azimuth_and_angles(checker)

	TestHarness.stage = "planar_axes"
	_test_planar_axes(checker)

	TestHarness.stage = "zone_safety_evaluation"
	_test_zone_safety_evaluation(checker)

	TestHarness.finish(
		self,
		checker.failures,
		"CameraPrecisionMath passed all zenith, composition, cylindrical blend, azimuth, and zone safety checks."
	)


func _test_safe_look_at_basis(checker: TestHarness.Checker) -> void:
	var target := Vector3(0.0, 0.9, 0.0)
	var normal_eye := target + DEFAULT_OFFSET
	var normal_basis := CameraPrecisionMath.safe_look_at_basis(normal_eye, target)
	checker.expect(
		CameraPrecisionMath.is_right_handed_orthonormal(normal_basis),
		"Normal look-at basis should be right-handed orthonormal (err=%.6f)."
		% CameraPrecisionMath.basis_orthonormality_error(normal_basis)
	)
	var expected_fwd := (target - normal_eye).normalized()
	var actual_fwd := -normal_basis.z.normalized()
	checker.expect(
		actual_fwd.dot(expected_fwd) > 0.9999,
		"Normal look-at -Z axis should align with target direction."
	)

	# Exact zenith (+Y straight above target) must not produce NaN or collapse.
	var zenith_eye := target + Vector3(0.0, 8.0, 0.0)
	var zenith_basis := CameraPrecisionMath.safe_look_at_basis(zenith_eye, target)
	checker.expect(
		CameraPrecisionMath.is_right_handed_orthonormal(zenith_basis),
		"Exact zenith (+Y) basis must remain right-handed orthonormal."
	)
	checker.expect(
		(-zenith_basis.z).dot(Vector3.DOWN) > 0.999,
		"Exact zenith basis -Z should point straight down."
	)

	# Exact nadir (-Y straight below target) must also stay orthonormal.
	var nadir_eye := target + Vector3(0.0, -8.0, 0.0)
	var nadir_basis := CameraPrecisionMath.safe_look_at_basis(nadir_eye, target)
	checker.expect(
		CameraPrecisionMath.is_right_handed_orthonormal(nadir_basis),
		"Exact nadir (-Y) basis must remain right-handed orthonormal."
	)
	checker.expect(
		(-nadir_basis.z).dot(Vector3.UP) > 0.999,
		"Exact nadir basis -Z should point straight up."
	)

	# Near-zenith epsilon cone across multiple magnitudes.
	for tiny: float in [1e-6, 1e-4, 1e-3, 1e-2]:
		var near_eye := target + Vector3(tiny, 6.0, -tiny * 0.5)
		var near_basis := CameraPrecisionMath.safe_look_at_basis(near_eye, target)
		checker.expect(
			CameraPrecisionMath.is_right_handed_orthonormal(near_basis),
			"Near-zenith offset (%.6f) must remain right-handed orthonormal." % tiny
		)
		checker.expect(
			is_finite(near_basis.x.x) and is_finite(near_basis.y.y) and is_finite(near_basis.z.z),
			"Near-zenith basis components must all be finite."
		)

	# Zero-distance eye == target must return a valid orthonormal fallback basis.
	var zero_basis := CameraPrecisionMath.safe_look_at_basis(target, target)
	checker.expect(
		CameraPrecisionMath.is_right_handed_orthonormal(zero_basis),
		"Zero-distance look-at must return a valid right-handed orthonormal basis."
	)

	# Custom fallback_up at zenith must orient the camera Y axis predictably.
	var custom_up := Vector3(-1.0, 0.0, -1.0).normalized()
	var custom_zenith := CameraPrecisionMath.safe_look_at_basis(zenith_eye, target, custom_up)
	checker.expect(
		CameraPrecisionMath.is_right_handed_orthonormal(custom_zenith),
		"Custom fallback_up zenith basis must be right-handed orthonormal."
	)
	checker.expect(
		custom_zenith.y.dot(custom_up) > 0.99,
		"Custom fallback_up should define the screen-up direction at zenith."
	)


func _test_apply_safe_look_at(checker: TestHarness.Checker) -> void:
	var probe := Node3D.new()
	root.add_child(probe)
	var target := Vector3(4.0, 1.2, -3.0)
	var eye := target + Vector3(0.0, 5.5, 0.0)
	probe.global_position = eye
	CameraPrecisionMath.apply_safe_look_at(probe, target)

	checker.expect(
		probe.global_position.distance_to(eye) < EPS,
		"apply_safe_look_at must preserve node global_position."
	)
	checker.expect(
		CameraPrecisionMath.is_right_handed_orthonormal(probe.global_basis),
		"apply_safe_look_at must leave node with right-handed orthonormal global_basis."
	)
	checker.expect(
		(-probe.global_basis.z).dot(Vector3.DOWN) > 0.999,
		"apply_safe_look_at at zenith must aim -Z straight down."
	)

	# Diagonal framing check.
	var diag_eye := target + DEFAULT_OFFSET
	probe.global_position = diag_eye
	CameraPrecisionMath.apply_safe_look_at(probe, target)
	var expected_dir := (target - diag_eye).normalized()
	checker.expect(
		(-probe.global_basis.z).dot(expected_dir) > 0.9999,
		"apply_safe_look_at diagonal must aim -Z directly at target."
	)

	probe.queue_free()


func _test_focus_layer_composition(checker: TestHarness.Checker) -> void:
	var base_anchor := Vector3(1.0, 0.0, -2.0)
	var base := Vector3(3.4, 6.4, 3.4)
	var base_fov := 60.0
	var base_aim := 0.9

	# compose_shot_offset rotates base_offset around Y and applies distance/height scales.
	var identity_shot := CameraPrecisionMath.compose_shot_offset(base, 0.0, 1.0, 1.0)
	checker.expect(
		identity_shot.distance_to(base) < EPS,
		"compose_shot_offset(0 deg, 1.0, 1.0) must return exact base_offset."
	)
	var scaled_shot := CameraPrecisionMath.compose_shot_offset(base, 15.0, 0.75, 0.8)
	var expected_scaled := base.rotated(Vector3.UP, deg_to_rad(15.0)) * 0.75
	expected_scaled.y *= 0.8
	checker.expect(
		scaled_shot.distance_to(expected_scaled) < EPS,
		"compose_shot_offset must compose rotation, distance scale, and height scale on base_offset."
	)

	# Empty layer array returns exact base pose.
	var empty_layers: Array[Dictionary] = []
	var empty_res := CameraPrecisionMath.compose_focus_layers(base_anchor, base, base_fov, base_aim, empty_layers)
	checker.expect(
		(empty_res["anchor"] as Vector3).distance_to(base_anchor) < EPS
		and (empty_res["camera_offset"] as Vector3).distance_to(base) < EPS
		and absf(float(empty_res["fov"]) - base_fov) < EPS,
		"compose_focus_layers with empty stack must return exact base pose."
	)

	# Single full-weight layer produces exact target endpoint.
	var target_a := Vector3(3.0, 0.5, 1.0)
	var offset_a := Vector3(2.2, 4.0, 2.5)
	var one_layer: Array[Dictionary] = [{
		"weight": 1.0,
		"centre": target_a,
		"eye_offset": offset_a,
		"fov": 45.0,
		"look_height": 1.3,
	}]
	var one_res := CameraPrecisionMath.compose_focus_layers(base_anchor, base, base_fov, base_aim, one_layer)
	checker.expect(
		(one_res["anchor"] as Vector3).distance_to(target_a) < EPS
		and (one_res["camera_offset"] as Vector3).distance_to(offset_a) < EPS
		and absf(float(one_res["fov"]) - 45.0) < EPS
		and absf(float(one_res["aim"]) - 1.3) < EPS,
		"Single full-weight layer must reach exact endpoint without static-offset drift."
	)

	# Two overlapping full-weight layers must form a convex midpoint (weight normalized by total).
	var target_b := Vector3(-1.0, 0.5, 3.0)
	var offset_b := Vector3(4.2, 5.0, 3.5)
	var two_layers: Array[Dictionary] = [
		{"weight": 1.0, "centre": target_a, "eye_offset": offset_a, "fov": 40.0, "look_height": 1.1},
		{"weight": 1.0, "centre": target_b, "eye_offset": offset_b, "fov": 50.0, "look_height": 1.5},
	]
	var two_res := CameraPrecisionMath.compose_focus_layers(base_anchor, base, base_fov, base_aim, two_layers)
	var expected_mid_anchor := (target_a + target_b) * 0.5
	var expected_mid_offset := (offset_a + offset_b) * 0.5
	checker.expect(
		(two_res["anchor"] as Vector3).distance_to(expected_mid_anchor) < EPS,
		"Two overlapping full-weight layers must blend anchor convexly to midpoint."
	)
	checker.expect(
		(two_res["camera_offset"] as Vector3).distance_to(expected_mid_offset) < EPS,
		"Two overlapping full-weight layers must blend offset convexly without overshoot."
	)
	checker.expect(
		absf(float(two_res["fov"]) - 45.0) < EPS and absf(float(two_res["aim"]) - 1.3) < EPS,
		"Two overlapping full-weight layers must blend fov and aim to exact midpoint."
	)

	# Partial weight 0.5 layer with negative look_height inherits base_aim.
	var half_layer: Array[Dictionary] = [{
		"weight": 0.5,
		"centre": target_a,
		"eye_offset": offset_a,
		"fov": 40.0,
		"look_height": -1.0,
	}]
	var half_res := CameraPrecisionMath.compose_focus_layers(base_anchor, base, base_fov, base_aim, half_layer)
	checker.expect(
		(half_res["camera_offset"] as Vector3).distance_to(base.lerp(offset_a, 0.5)) < EPS,
		"Half-weight focus layer must interpolate halfway between base_offset and layer eye_offset."
	)
	checker.expect(
		absf(float(half_res["aim"]) - base_aim) < EPS,
		"Negative layer look_height must inherit base_aim."
	)


func _test_cylindrical_blend(checker: TestHarness.Checker) -> void:
	var a := Vector3(3.4, 6.4, 3.4)
	var b := Vector3(2.2, 2.7, 2.8)

	# Endpoints exact.
	var at_0 := CameraPrecisionMath.blend_offset_cylindrical(a, b, 0.0)
	var at_1 := CameraPrecisionMath.blend_offset_cylindrical(a, b, 1.0)
	checker.expect(
		at_0.distance_to(a) < EPS,
		"Cylindrical blend at t=0 must match start offset."
	)
	checker.expect(
		at_1.distance_to(b) < EPS,
		"Cylindrical blend at t=1 must match end offset."
	)

	# Midpoint preserves cylindrical radius and Y monotonicity.
	var mid := CameraPrecisionMath.blend_offset_cylindrical(a, b, 0.5)
	var ra := Vector2(a.x, a.z).length()
	var rb := Vector2(b.x, b.z).length()
	var rmid := Vector2(mid.x, mid.z).length()
	checker.expect(
		absf(rmid - (ra + rb) * 0.5) < 0.01,
		"Cylindrical blend midpoint radius (%.4f) should match mean radius (%.4f)."
		% [rmid, (ra + rb) * 0.5]
	)
	checker.expect(
		absf(mid.y - (a.y + b.y) * 0.5) < EPS,
		"Cylindrical blend Y must interpolate linearly."
	)

	# 90-degree arc maintains constant radius instead of dipping inward like linear lerp.
	var east := Vector3(5.0, 4.0, 0.0)
	var south := Vector3(0.0, 4.0, 5.0)
	var arc_mid := CameraPrecisionMath.blend_offset_cylindrical(east, south, 0.5)
	var arc_radius := Vector2(arc_mid.x, arc_mid.z).length()
	checker.expect(
		absf(arc_radius - 5.0) < 0.01,
		"90-deg cylindrical blend must preserve constant radius 5.0 (got %.4f)." % arc_radius
	)

	# Degenerate zero-planar endpoint falls back safely without NaN.
	var zenith := Vector3(0.0, 8.0, 0.0)
	var degen_mid := CameraPrecisionMath.blend_offset_cylindrical(a, zenith, 0.5)
	checker.expect(
		is_finite(degen_mid.x) and is_finite(degen_mid.y) and is_finite(degen_mid.z),
		"Cylindrical blend to zenith must stay finite."
	)
	checker.expect(
		degen_mid.distance_to(a.lerp(zenith, 0.5)) < 0.01,
		"Degenerate cylindrical blend should fall back to linear lerp."
	)


func _test_azimuth_and_angles(checker: TestHarness.Checker) -> void:
	# Default SE camera (+X, +Z) looks NW (-X, -Z) -> compass azimuth 315 deg (N=0, E=90, S=180, W=270).
	var default_az := CameraPrecisionMath.look_azimuth_degrees(DEFAULT_OFFSET)
	checker.expect(
		absf(default_az - 315.0) < 0.01,
		"Default offset (3.4, 6.4, 3.4) should have compass look azimuth 315 deg (got %.2f)." % default_az
	)

	# Fixed NorthStairLowerCameraZone (2.2, 2.7, 2.8) should be within 10 deg of default.
	var fixed_zone_az := CameraPrecisionMath.look_azimuth_degrees(Vector3(2.2, 2.7, 2.8))
	var fixed_delta := CameraPrecisionMath.angular_delta_degrees(default_az, fixed_zone_az)
	checker.expect(
		fixed_delta < 10.0,
		"Fixed NorthStairLowerCameraZone azimuth delta should be < 10 deg (got %.2f)." % fixed_delta
	)

	# Legacy broken NorthStairLowerCameraZone (-1.6, 4.4, -1.1) was ~169.5 deg reversal.
	var legacy_zone_az := CameraPrecisionMath.look_azimuth_degrees(Vector3(-1.6, 4.4, -1.1))
	var legacy_delta := CameraPrecisionMath.angular_delta_degrees(default_az, legacy_zone_az)
	checker.expect(
		legacy_delta > 160.0,
		"Legacy broken zone offset (-1.6, 4.4, -1.1) must register as > 160 deg reversal (got %.2f)." % legacy_delta
	)

	# Signed angle wrapping across 0/360 and +-180.
	checker.expect(
		absf(CameraPrecisionMath.wrap_degrees_signed(370.0) - 10.0) < EPS,
		"wrap_degrees_signed(370) should equal 10."
	)
	checker.expect(
		absf(CameraPrecisionMath.wrap_degrees_signed(-190.0) - 170.0) < EPS,
		"wrap_degrees_signed(-190) should equal 170."
	)
	checker.expect(
		absf(CameraPrecisionMath.angular_delta_degrees(355.0, 5.0) - 10.0) < EPS,
		"angular_delta_degrees(355, 5) should wrap shortest path to 10 deg."
	)
	checker.expect(
		absf(CameraPrecisionMath.angular_delta_degrees(10.0, 190.0) - 180.0) < EPS,
		"angular_delta_degrees(10, 190) should equal 180 deg."
	)


func _test_planar_axes(checker: TestHarness.Checker) -> void:
	var target := Vector3(0.0, 0.9, 0.0)
	var basis := CameraPrecisionMath.safe_look_at_basis(target + DEFAULT_OFFSET, target)
	var axes := CameraPrecisionMath.planar_axes_from_basis(basis)
	var fwd: Vector3 = axes["forward"]
	var right: Vector3 = axes["right"]

	checker.expect(
		absf(fwd.y) < EPS and absf(right.y) < EPS,
		"Planar axes must lie strictly on the XZ plane (y == 0)."
	)
	checker.expect(
		absf(fwd.length() - 1.0) < EPS and absf(right.length() - 1.0) < EPS,
		"Planar axes must be unit length."
	)
	checker.expect(
		absf(fwd.dot(right)) < EPS,
		"Planar forward and right axes must be mutually orthogonal."
	)
	checker.expect(
		right.cross(fwd).y > 0.99,
		"Planar right x forward should point +Y (Godot right-handed XZ control basis: +X x -Z = +Y)."
	)

	# Zenith basis must still produce valid unit orthogonal planar axes.
	var zenith_basis := CameraPrecisionMath.safe_look_at_basis(target + Vector3(0.0, 8.0, 0.0), target)
	var zenith_axes := CameraPrecisionMath.planar_axes_from_basis(zenith_basis)
	var zf: Vector3 = zenith_axes["forward"]
	var zr: Vector3 = zenith_axes["right"]
	checker.expect(
		absf(zf.length() - 1.0) < EPS and absf(zr.length() - 1.0) < EPS and absf(zf.dot(zr)) < EPS,
		"Planar axes from zenith basis must remain unit orthogonal."
	)


func _test_zone_safety_evaluation(checker: TestHarness.Checker) -> void:
	# Fixed NorthStairLowerCameraZone: floor Y=-3.4, offset.y=2.7 -> camY=-0.70 < F01 (-0.30).
	var safe_eval := CameraPrecisionMath.evaluate_zone_safety(
		-3.4,
		Vector3(2.2, 2.7, 2.8),
		DEFAULT_OFFSET,
		-0.3,
		0.25,
		85.0,
		0.9
	)
	checker.expect(
		bool(safe_eval.get("ok", false)),
		"Fixed NorthStairLowerCameraZone must pass evaluate_zone_safety."
	)
	checker.expect(
		float(safe_eval.get("azimuth_delta_deg", 999.0)) < 10.0,
		"Fixed NorthStairLowerCameraZone must have < 10 deg azimuth delta."
	)
	checker.expect(
		float(safe_eval.get("camera_y", 999.0)) < -0.55,
		"Fixed NorthStairLowerCameraZone camera_y must clear F01 slab (-0.30 m) by > 0.25 m."
	)

	# Legacy broken zone: floor Y=-3.4, offset (-1.6, 4.4, -1.1) -> camY=+1.0 > F01 (-0.30) AND 169.5 deg flip.
	var broken_eval := CameraPrecisionMath.evaluate_zone_safety(
		-3.4,
		Vector3(-1.6, 4.4, -1.1),
		DEFAULT_OFFSET,
		-0.3,
		0.25,
		85.0,
		0.9
	)
	checker.expect(
		not bool(broken_eval.get("ok", true)),
		"Legacy broken zone must fail evaluate_zone_safety."
	)
	checker.expect(
		float(broken_eval.get("azimuth_delta_deg", 0.0)) > 160.0,
		"Legacy broken zone must report > 160 deg azimuth delta."
	)
	checker.expect(
		float(broken_eval.get("camera_y", -999.0)) > -0.3,
		"Legacy broken zone must report camera_y breaching F01 ceiling slab."
	)

	# Near-zenith zone must be flagged.
	var zenith_eval := CameraPrecisionMath.evaluate_zone_safety(
		0.0,
		Vector3(0.0, 5.0, 0.0),
		DEFAULT_OFFSET,
		INF,
		0.25,
		85.0,
		0.9
	)
	checker.expect(
		not bool(zenith_eval.get("ok", true)),
		"Vertical zenith CameraZone offset must fail evaluate_zone_safety."
	)
