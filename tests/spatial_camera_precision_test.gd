extends SceneTree
## End-to-end integration tests for spatial & camera precision (issues #558-#563).
##
## Verifies real runtime nodes (CameraRig, CameraOccluderFader, PlayerController)
## and real shipped scenes (corridor, gym, classroom, front_yard, street, alley,
## container_yard, playground) plus CampusBlueprintData integrity at 0.01 m epsilon.

const TestHarness := preload("res://tests/test_harness.gd")
const CameraRigScript := preload("res://scripts/world/camera_rig.gd")
const OccluderFaderScript := preload("res://scripts/world/camera_occluder_fader.gd")
const PlayerControllerScript := preload("res://scripts/actors/player/player_controller.gd")

const KEY_LOCATIONS: Array[String] = [
	"res://scenes/locations/corridor/corridor.tscn",
	"res://scenes/locations/gym/gym.tscn",
	"res://scenes/locations/classroom/classroom.tscn",
	"res://scenes/locations/front_yard/front_yard.tscn",
	"res://scenes/locations/street/street.tscn",
	"res://scenes/locations/alley/alley.tscn",
	"res://scenes/locations/container_yard/container_yard.tscn",
	"res://scenes/locations/playground/playground.tscn",
]


func _initialize() -> void:
	TestHarness.arm_watchdog(self, 90.0, "spatial_camera_precision_test")
	call_deferred("_run")


func _run() -> void:
	await process_frame
	var checker := TestHarness.Checker.new()

	TestHarness.stage = "occluder_eye_height_sync"
	_test_occluder_eye_height_sync(checker)

	TestHarness.stage = "camera_rig_focus_stack_and_zenith"
	_test_camera_rig_focus_stack_and_zenith(checker)

	TestHarness.stage = "player_controller_basis_latch_wiring"
	_test_player_controller_basis_latch_wiring(checker)

	TestHarness.stage = "corridor_north_stair_lower_zone"
	_test_corridor_north_stair_lower_zone(checker)

	TestHarness.stage = "gym_coordinate_origin_normalization"
	_test_gym_coordinate_origin_normalization(checker)

	TestHarness.stage = "real_scenes_spatial_precision_audit"
	_test_real_scenes_spatial_precision_audit(checker)

	TestHarness.stage = "blueprint_tightened_epsilon"
	_test_blueprint_tightened_epsilon(checker)

	TestHarness.finish(
		self,
		checker.failures,
		"All spatial and camera precision integration checks (#558-#563) passed on real runtime nodes and shipped scenes."
	)


func _test_occluder_eye_height_sync(checker: TestHarness.Checker) -> void:
	var rig: Node3D = CameraRigScript.new()
	var fader: Node = OccluderFaderScript.new()
	var report := SpatialPrecisionAuditor.AuditReport.new("RuntimeSync")
	var ok := SpatialPrecisionAuditor.audit_occluder_alignment(rig, fader, report)
	checker.expect(ok, "CameraOccluderFader.target_eye_height must equal CameraRig.target_height (#562).")
	checker.expect(
		absf(float(rig.get("target_height")) - 0.9) < 0.001,
		"CameraRig.target_height must remain 0.9 m."
	)
	checker.expect(
		absf(float(fader.get("target_eye_height")) - 0.9) < 0.001,
		"CameraOccluderFader.target_eye_height must equal 0.9 m."
	)
	rig.free()
	fader.free()


func _test_camera_rig_focus_stack_and_zenith(checker: TestHarness.Checker) -> void:
	var host := Node3D.new()
	root.add_child(host)
	var target := Node3D.new()
	target.name = "Player"
	target.position = Vector3(1.0, 0.0, -2.0)
	host.add_child(target)

	var rig: Node3D = CameraRigScript.new()
	rig.name = "CameraRig"
	rig.set("target_path", NodePath("../Player"))
	var cam := Camera3D.new()
	cam.name = "Camera3D"
	rig.add_child(cam)
	cam.owner = rig
	cam.unique_name_in_owner = true
	host.add_child(rig)

	var base_offset: Vector3 = rig.get("offset")
	var report := SpatialPrecisionAuditor.AuditReport.new("CameraRigInvariants")
	checker.expect(
		SpatialPrecisionAuditor.audit_camera_rig_invariants(rig, report),
		"CameraRig default look-at basis must be right-handed orthonormal."
	)

	# Verify exact convex focus-layer composition with two concurrent shots.
	var offset_a := base_offset + Vector3(-0.8, -1.5, -0.6)
	var offset_b := base_offset + Vector3(0.4, -0.5, 0.4)
	var layers: Array[Dictionary] = [
		{"weight": 1.0, "centre": target.position, "eye_offset": offset_a, "fov": 50.0, "look_height": 1.1},
		{"weight": 1.0, "centre": target.position, "eye_offset": offset_b, "fov": 54.0, "look_height": 1.3},
	]
	var composed := CameraPrecisionMath.compose_focus_layers(
		target.position, base_offset, 60.0, 0.9, layers
	)
	var expected := (offset_a + offset_b) * 0.5
	checker.expect(
		(composed["camera_offset"] as Vector3).distance_to(expected) < 1e-4,
		"Stacked focus composition must blend convexly without static-offset drift (#559)."
	)

	# Verify CameraRig survives exact zenith offset without basis collapse.
	rig.set("offset", Vector3(0.0, 6.4, 0.0))
	rig.global_position = target.global_position + Vector3(0.0, 0.9 + 6.4, 0.0)
	CameraPrecisionMath.apply_safe_look_at(rig, target.global_position + Vector3(0.0, 0.9, 0.0))
	checker.expect(
		CameraPrecisionMath.is_right_handed_orthonormal(rig.global_basis),
		"CameraRig driven to exact zenith must maintain a right-handed orthonormal basis (#559)."
	)

	# Verify azimuth helper on CameraRig returns expected NW look direction.
	rig.set("offset", base_offset)
	if rig.has_method("get_look_azimuth_degrees"):
		var az := float(rig.call("get_look_azimuth_degrees"))
		checker.expect(
			absf(az - 315.0) < 1.0,
			"CameraRig.get_look_azimuth_degrees() should report ~315 deg for default offset (got %.2f)." % az
		)

	host.queue_free()


func _test_player_controller_basis_latch_wiring(checker: TestHarness.Checker) -> void:
	var player: CharacterBody3D = PlayerControllerScript.new()
	var pivot := Node3D.new()
	pivot.name = "VisualPivot"
	player.add_child(pivot)
	pivot.owner = player
	pivot.unique_name_in_owner = true
	var visual := Node3D.new()
	visual.name = "Visual"
	pivot.add_child(visual)
	visual.owner = player
	visual.unique_name_in_owner = true
	var nav := NavigationAgent3D.new()
	nav.name = "NavigationAgent3D"
	player.add_child(nav)
	nav.owner = player
	nav.unique_name_in_owner = true
	root.add_child(player)
	checker.expect(
		player.has_method("get_camera_basis_latch"),
		"PlayerController must expose get_camera_basis_latch() (#558)."
	)
	checker.expect(
		player.has_method("reset_camera_basis_latch"),
		"PlayerController must expose reset_camera_basis_latch() (#558)."
	)
	var latch_var: Variant = player.call("get_camera_basis_latch")
	checker.expect(
		latch_var is CameraBasisLatch,
		"PlayerController.get_camera_basis_latch() must return a CameraBasisLatch instance."
	)
	if latch_var is CameraBasisLatch:
		var latch := latch_var as CameraBasisLatch
		var start_axes := CameraPrecisionMath.planar_axes_from_basis(Basis(Vector3.UP, 0.0))
		var rot_axes := CameraPrecisionMath.planar_axes_from_basis(Basis(Vector3.UP, deg_to_rad(90.0)))
		latch.resolve_direction(Vector2(0.0, -1.0), start_axes["right"] as Vector3, start_axes["forward"] as Vector3, 0.016)
		latch.resolve_direction(Vector2(0.0, -1.0), rot_axes["right"] as Vector3, rot_axes["forward"] as Vector3, 0.016)
		checker.expect(latch.is_latched(), "Latch should engage on movement across 90-deg basis jump.")
		player.call("set_control_enabled", false)
		checker.expect(
			not latch.is_latched(),
			"PlayerController.set_control_enabled(false) must reset the CameraBasisLatch."
		)
	player.queue_free()


func _test_corridor_north_stair_lower_zone(checker: TestHarness.Checker) -> void:
	var packed: PackedScene = load("res://scenes/locations/corridor/corridor.tscn")
	checker.expect(packed != null, "corridor.tscn must load.")
	if packed == null:
		return
	var scene: Node3D = packed.instantiate() as Node3D
	root.add_child(scene)

	var zone: Node3D = scene.get_node_or_null(^"NorthStairLowerCameraZone") as Node3D
	checker.expect(zone != null, "corridor.tscn must contain NorthStairLowerCameraZone.")
	if zone != null:
		var offset: Vector3 = zone.get("camera_offset")
		checker.expect(
			offset.distance_to(Vector3(2.2, 2.7, 2.8)) < 0.01,
			"NorthStairLowerCameraZone.camera_offset must be Vector3(2.2, 2.7, 2.8) (got %s)." % str(offset)
		)
		var box_size: Vector3 = zone.get("box_size")
		var floor_y := zone.global_position.y - box_size.y * 0.5
		var cam_world_y := floor_y + offset.y
		checker.expect(
			cam_world_y < -0.35,
			"NorthStairLowerCameraZone camera world Y (%.2f m) must clear F01 floor slab (-0.30 m) (#558)."
			% cam_world_y
		)
		var default_az := CameraPrecisionMath.look_azimuth_degrees(Vector3(3.4, 6.4, 3.4))
		var zone_az := CameraPrecisionMath.look_azimuth_degrees(offset)
		var delta := CameraPrecisionMath.angular_delta_degrees(default_az, zone_az)
		checker.expect(
			delta < 15.0,
			"NorthStairLowerCameraZone azimuth delta (%.2f deg) must be < 15 deg (#558)." % delta
		)

	var report := SpatialPrecisionAuditor.audit_scene(scene)
	checker.expect(
		report.is_clean(),
		"corridor.tscn SpatialPrecisionAuditor must be clean: %s" % "; ".join(report.error_messages())
	)
	scene.queue_free()


func _test_gym_coordinate_origin_normalization(checker: TestHarness.Checker) -> void:
	var packed: PackedScene = load("res://scenes/locations/gym/gym.tscn")
	checker.expect(packed != null, "gym.tscn must load.")
	if packed == null:
		return
	var gym: Node3D = packed.instantiate() as Node3D
	root.add_child(gym)

	var floor_body: Node3D = gym.get_node_or_null(^"GymFloor") as Node3D
	checker.expect(floor_body != null, "gym.tscn must contain GymFloor.")
	if floor_body != null:
		checker.expect(
			absf(floor_body.global_position.x) < 0.05 and absf(floor_body.global_position.z) < 0.05,
			"GymFloor XZ center must be normalized to (0, 0) (got %s) (#560)." % str(floor_body.global_position)
		)
		checker.expect(
			absf(floor_body.global_position.y - (-0.15)) < 0.02,
			"GymFloor center Y must be -0.15 m so top surface is 0.00 m (got %.3f) (#560)."
			% floor_body.global_position.y
		)

	var spawn: Node3D = gym.get_node_or_null(^"SpawnPoints/FromFrontYard") as Node3D
	checker.expect(spawn != null, "gym.tscn must contain SpawnPoints/FromFrontYard.")
	if spawn != null:
		checker.expect(
			absf(spawn.global_position.y) < 0.05,
			"Gym FromFrontYard spawn must stand at normalized Y = 0.00 m (got %.3f)." % spawn.global_position.y
		)

	var report := SpatialPrecisionAuditor.audit_scene(gym)
	checker.expect(
		report.is_clean(),
		"gym.tscn SpatialPrecisionAuditor must pass cleanly: %s" % "; ".join(report.error_messages())
	)
	gym.queue_free()


func _test_real_scenes_spatial_precision_audit(checker: TestHarness.Checker) -> void:
	for scene_path: String in KEY_LOCATIONS:
		var packed: PackedScene = load(scene_path)
		checker.expect(packed != null, "Location scene '%s' must load." % scene_path)
		if packed == null:
			continue
		var instance: Node3D = packed.instantiate() as Node3D
		root.add_child(instance)
		var report := SpatialPrecisionAuditor.audit_scene(instance)
		checker.expect(
			report.is_clean(),
			"Scene '%s' failed SpatialPrecisionAuditor: %s"
			% [scene_path, "; ".join(report.error_messages())]
		)
		var overlap_stats: Dictionary = report.stats.get("box_overlaps", {})
		checker.expect(
			int(overlap_stats.get("overlap_count", -1)) == 0,
			"Scene '%s' must have 0 player-collidable overlaps (#561)." % scene_path
		)
		var spawn_stats: Dictionary = report.stats.get("spawn_clearance", {})
		checker.expect(
			int(spawn_stats.get("buried_count", -1)) == 0,
			"Scene '%s' must have 0 buried spawn markers (#561)." % scene_path
		)
		instance.queue_free()


func _test_blueprint_tightened_epsilon(checker: TestHarness.Checker) -> void:
	checker.expect(
		SpatialIntegrityValidator.OVERLAP_EPSILON <= 0.01 + 1e-6,
		"SpatialIntegrityValidator.OVERLAP_EPSILON must be <= 0.01 m (got %.4f) (#563)."
		% SpatialIntegrityValidator.OVERLAP_EPSILON
	)
	var blueprint := CampusBlueprintData.load_from_file()
	var errors := SpatialIntegrityValidator.validate(blueprint)
	checker.expect(
		errors.is_empty(),
		"CampusBlueprintData must pass tightened 0.01 m overlap validation: %s" % "; ".join(errors)
	)
