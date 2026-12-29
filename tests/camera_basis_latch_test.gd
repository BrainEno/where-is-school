extends SceneTree
## Unit tests for CameraBasisLatch (issue #558).
##
## Verifies that player horizontal WASD/stick movement stays latched to the
## pre-transition camera basis while moving across a CameraZone rotation,
## releases cleanly on idle timeout or intentional steering change (>= 55 deg),
## and never produces NaN or degenerate basis vectors.

const TestHarness := preload("res://tests/test_harness.gd")

const EPS := 1e-3


func _initialize() -> void:
	TestHarness.arm_watchdog(self, 30.0, "camera_basis_latch_test")
	var checker := TestHarness.Checker.new()

	TestHarness.stage = "initial_capture_and_passthrough"
	_test_initial_capture_and_passthrough(checker)

	TestHarness.stage = "latch_holds_across_camera_rotation"
	_test_latch_holds_across_camera_rotation(checker)

	TestHarness.stage = "latch_releases_on_idle_timeout"
	_test_latch_releases_on_idle_timeout(checker)

	TestHarness.stage = "latch_realigns_on_steering_change"
	_test_latch_realigns_on_steering_change(checker)

	TestHarness.stage = "latch_reset_and_debug_snapshot"
	_test_latch_reset_and_debug_snapshot(checker)

	TestHarness.stage = "rapid_oscillation_and_degenerate_inputs"
	_test_rapid_oscillation_and_degenerate_inputs(checker)

	TestHarness.finish(
		self,
		checker.failures,
		"CameraBasisLatch passed all capture, rotation-stability, idle release, steering realign, reset, and edge-case checks."
	)


func _planar_for_yaw(yaw_deg: float) -> Dictionary:
	return CameraPrecisionMath.planar_axes_from_basis(Basis(Vector3.UP, deg_to_rad(yaw_deg)))


func _test_initial_capture_and_passthrough(checker: TestHarness.Checker) -> void:
	var latch := CameraBasisLatch.new()
	checker.expect(not latch.is_latched(), "New CameraBasisLatch must start unlatched.")

	var live := _planar_for_yaw(45.0)
	var live_right: Vector3 = live["right"]
	var live_forward: Vector3 = live["forward"]

	# Zero input returns Vector3.ZERO and stays unlatched.
	var idle_dir := latch.resolve_direction(Vector2.ZERO, live_right, live_forward, 0.016)
	checker.expect(idle_dir.length() < EPS, "Idle input must resolve to Vector3.ZERO.")
	checker.expect(not latch.is_latched(), "Idle input must keep latch unlatched.")

	# Pressing W (0, -1) captures the live camera basis and resolves along live_forward.
	var move_dir := latch.resolve_direction(Vector2(0.0, -1.0), live_right, live_forward, 0.016)
	checker.expect(latch.is_latched(), "Active movement input must capture the camera basis.")
	checker.expect(
		move_dir.dot(live_forward) > 0.999,
		"Initial W movement must align with live camera planar forward."
	)
	checker.expect(
		latch.get_divergence_degrees() < 0.01,
		"Divergence immediately after capture must be 0 deg."
	)


func _test_latch_holds_across_camera_rotation(checker: TestHarness.Checker) -> void:
	var latch := CameraBasisLatch.new()
	var input_up := Vector2(0.0, -1.0)
	var start_axes := _planar_for_yaw(0.0)
	var start_right: Vector3 = start_axes["right"]
	var start_forward: Vector3 = start_axes["forward"]

	# Capture basis at 0 deg.
	var initial_dir := latch.resolve_direction(input_up, start_right, start_forward, 0.016)
	checker.expect(initial_dir.dot(start_forward) > 0.999, "Initial heading should match 0 deg forward.")

	# Simulate a sharp 90-degree CameraZone rotation while player holds W.
	var rot_axes := _planar_for_yaw(90.0)
	var after_dir := latch.resolve_direction(
		input_up,
		rot_axes["right"] as Vector3,
		rot_axes["forward"] as Vector3,
		0.016
	)
	checker.expect(latch.is_latched(), "Latch must remain active across 90-deg camera rotation.")
	checker.expect(
		after_dir.dot(start_forward) > 0.999,
		"Held W must keep moving along pre-transition forward instead of snapping 90 deg."
	)
	checker.expect(
		absf(latch.get_divergence_degrees() - 90.0) < 0.5,
		"Divergence should accurately report ~90 deg (got %.2f)." % latch.get_divergence_degrees()
	)

	# Hold W for 15 more frames across continued rotation -> must remain rock-steady.
	for step in range(15):
		var step_axes := _planar_for_yaw(90.0 + float(step) * 2.0)
		var held_dir := latch.resolve_direction(
			input_up,
			step_axes["right"] as Vector3,
			step_axes["forward"] as Vector3,
			0.016
		)
		checker.expect(
			held_dir.dot(start_forward) > 0.999,
			"Held movement frame %d must stay locked to pre-transition forward." % step
		)


func _test_latch_releases_on_idle_timeout(checker: TestHarness.Checker) -> void:
	var latch := CameraBasisLatch.new()
	var input_up := Vector2(0.0, -1.0)
	var start_axes := _planar_for_yaw(0.0)
	var rot_axes := _planar_for_yaw(80.0)
	var rot_right: Vector3 = rot_axes["right"]
	var rot_forward: Vector3 = rot_axes["forward"]

	latch.resolve_direction(input_up, start_axes["right"] as Vector3, start_axes["forward"] as Vector3, 0.016)
	latch.resolve_direction(input_up, rot_right, rot_forward, 0.016)
	checker.expect(latch.is_latched(), "Latch must be active before idle timeout test.")

	# Brief idle blip (0.04 s) stays latched.
	latch.resolve_direction(Vector2.ZERO, rot_right, rot_forward, 0.04)
	checker.expect(latch.is_latched(), "Brief 40ms idle blip should not prematurely drop the latch.")

	# Sustained idle beyond idle_release_seconds drops the latch.
	for _i in range(25):
		latch.resolve_direction(Vector2.ZERO, rot_right, rot_forward, 0.02)
	checker.expect(
		not latch.is_latched(),
		"Sustained idle duration must release the latch."
	)

	# Next W press must re-capture the new live 80-deg basis.
	var resumed := latch.resolve_direction(input_up, rot_right, rot_forward, 0.016)
	checker.expect(
		resumed.dot(rot_forward) > 0.999,
		"After idle release, resumed W must align with the new 80-deg camera forward."
	)


func _test_latch_realigns_on_steering_change(checker: TestHarness.Checker) -> void:
	var latch := CameraBasisLatch.new()
	var start_axes := _planar_for_yaw(0.0)
	var rot_axes := _planar_for_yaw(85.0)
	var rot_right: Vector3 = rot_axes["right"]
	var rot_forward: Vector3 = rot_axes["forward"]

	# Capture at 0 deg, then rotate camera to 85 deg while holding W.
	latch.resolve_direction(Vector2(0.0, -1.0), start_axes["right"] as Vector3, start_axes["forward"] as Vector3, 0.016)
	latch.resolve_direction(Vector2(0.0, -1.0), rot_right, rot_forward, 0.016)
	checker.expect(latch.get_divergence_degrees() > 80.0, "Latch should hold 0-deg basis with >80 deg divergence.")

	# Minor 20-deg steering nudge must KEEP the old latched basis (divergence still > 80 deg).
	var slight_turn := Vector2(sin(deg_to_rad(20.0)), -cos(deg_to_rad(20.0)))
	latch.resolve_direction(slight_turn, rot_right, rot_forward, 0.016)
	checker.expect(
		latch.get_divergence_degrees() > 80.0,
		"Minor 20-deg steering adjustment must not re-latch to the new camera."
	)

	# Intentional 90-deg steering change (pressing D = (1, 0)) must re-latch onto live 85-deg camera!
	var steered_dir := latch.resolve_direction(Vector2(1.0, 0.0), rot_right, rot_forward, 0.016)
	checker.expect(
		latch.get_divergence_degrees() < 0.5,
		"Intentional 90-deg steering change must re-latch onto live camera (divergence %.2f)."
		% latch.get_divergence_degrees()
	)
	checker.expect(
		steered_dir.dot(rot_right) > 0.999,
		"After steering re-latch, pressing D must move along live rotated camera right."
	)


func _test_latch_reset_and_debug_snapshot(checker: TestHarness.Checker) -> void:
	var latch := CameraBasisLatch.new()
	var start_axes := _planar_for_yaw(0.0)
	var rot_axes := _planar_for_yaw(110.0)

	latch.resolve_direction(Vector2(0.0, -1.0), start_axes["right"] as Vector3, start_axes["forward"] as Vector3, 0.016)
	latch.resolve_direction(Vector2(0.0, -1.0), rot_axes["right"] as Vector3, rot_axes["forward"] as Vector3, 0.016)
	var snap := latch.get_debug_snapshot()
	checker.expect(bool(snap.get("latched", false)), "Debug snapshot must report latched = true.")

	latch.reset()
	checker.expect(not latch.is_latched(), "reset() must immediately clear latched state.")
	var after_reset := latch.resolve_direction(
		Vector2(0.0, -1.0),
		rot_axes["right"] as Vector3,
		rot_axes["forward"] as Vector3,
		0.016
	)
	checker.expect(
		after_reset.dot(rot_axes["forward"] as Vector3) > 0.999,
		"Post-reset movement must immediately adopt live rotated camera forward."
	)


func _test_rapid_oscillation_and_degenerate_inputs(checker: TestHarness.Checker) -> void:
	var latch := CameraBasisLatch.new()
	var input_up := Vector2(0.0, -1.0)
	var axes_a := _planar_for_yaw(15.0)
	var axes_b := _planar_for_yaw(75.0)
	var expected_fwd: Vector3 = axes_a["forward"]

	latch.resolve_direction(input_up, axes_a["right"] as Vector3, expected_fwd, 0.016)
	for i in range(20):
		var cur := axes_b if (i % 2 == 0) else axes_a
		var dir := latch.resolve_direction(input_up, cur["right"] as Vector3, cur["forward"] as Vector3, 0.016)
		checker.expect(
			is_finite(dir.x) and is_finite(dir.z) and absf(dir.length() - 1.0) < EPS,
			"Oscillation frame %d must return finite unit vector." % i
		)
		checker.expect(
			dir.dot(expected_fwd) > 0.99,
			"Rapid boundary oscillation while holding W must hold original basis steady."
		)

	# Degenerate zero live basis vectors and sub-deadzone input must never produce NaN.
	var zero_out := latch.resolve_direction(Vector2(0.001, -0.001), Vector3.ZERO, Vector3.ZERO, 0.0)
	checker.expect(
		is_finite(zero_out.x) and is_finite(zero_out.y) and is_finite(zero_out.z),
		"Degenerate inputs must always yield finite vectors."
	)
