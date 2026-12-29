extends SceneTree
## Positive and negative fixture tests for SpatialPrecisionAuditor &
## SpatialIntegrityValidator (issues #558-#563).
##
## Proves that every audit rule actually fires on synthetic defects (solid
## overlap, buried spawn, CameraZone azimuth reversal, CameraZone ceiling
## breach, zenith CameraZone, occluder eye-height drift, and 0.02 m blueprint
## overlap) while passing clean flush/rotated geometry without false positives.

const TestHarness := preload("res://tests/test_harness.gd")
const CameraZoneScript := preload("res://scripts/world/camera_zone.gd")


func _initialize() -> void:
	TestHarness.arm_watchdog(self, 30.0, "spatial_precision_auditor_test")
	call_deferred("_run")


func _run() -> void:
	await process_frame
	var checker := TestHarness.Checker.new()

	TestHarness.stage = "clean_room_passes"
	_test_clean_room_passes(checker)

	TestHarness.stage = "flush_and_rotated_obb_no_false_positive"
	_test_flush_and_rotated_obb_no_false_positive(checker)

	TestHarness.stage = "overlapping_solids_caught"
	_test_overlapping_solids_caught(checker)

	TestHarness.stage = "buried_spawn_caught"
	_test_buried_spawn_caught(checker)

	TestHarness.stage = "camera_zone_defects_caught"
	_test_camera_zone_defects_caught(checker)

	TestHarness.stage = "occluder_mismatch_caught"
	_test_occluder_mismatch_caught(checker)

	TestHarness.stage = "blueprint_tightened_epsilon_catches_2cm_overlap"
	_test_blueprint_tightened_epsilon_catches_2cm_overlap(checker)

	TestHarness.finish(
		self,
		checker.failures,
		"SpatialPrecisionAuditor and SpatialIntegrityValidator passed all positive and negative fixture checks."
	)


func _make_box_body(
	body_name: String,
	pos: Vector3,
	box_size: Vector3,
	rot_deg: Vector3 = Vector3.ZERO,
	layer: int = 1
) -> StaticBody3D:
	var body := StaticBody3D.new()
	body.name = body_name
	body.position = pos
	body.rotation_degrees = rot_deg
	body.collision_layer = layer
	var shape := BoxShape3D.new()
	shape.size = box_size
	var cs := CollisionShape3D.new()
	cs.name = "CollisionShape3D"
	cs.shape = shape
	body.add_child(cs)
	return body


func _test_clean_room_passes(checker: TestHarness.Checker) -> void:
	var room := Node3D.new()
	room.name = "SyntheticCleanRoom"
	root.add_child(room)

	room.add_child(_make_box_body("RoomFloor", Vector3(0.0, -0.1, 0.0), Vector3(12.0, 0.2, 12.0)))
	room.add_child(_make_box_body("WallNorth", Vector3(0.0, 1.5, -6.2), Vector3(12.0, 3.0, 0.4)))
	room.add_child(_make_box_body("WallSouth", Vector3(0.0, 1.5, 6.2), Vector3(12.0, 3.0, 0.4)))

	var spawns := Node3D.new()
	spawns.name = "Spawns"
	room.add_child(spawns)
	var marker := Marker3D.new()
	marker.name = "Default"
	marker.position = Vector3(0.0, 0.0, 0.0)
	spawns.add_child(marker)

	var zone := Area3D.new()
	zone.name = "SafeZone"
	zone.set_script(CameraZoneScript)
	zone.position = Vector3(0.0, 0.0, 0.0)
	zone.set("camera_offset", Vector3(3.0, 5.0, 3.2))
	room.add_child(zone)

	var report := SpatialPrecisionAuditor.audit_scene(room)
	checker.expect(
		report.is_clean(),
		"Clean synthetic room should pass with 0 errors: %s" % "; ".join(report.error_messages())
	)
	var serialized := report.to_dict()
	checker.expect(
		int(serialized.get("error_count", -1)) == 0,
		"Serialized clean AuditReport must report error_count == 0."
	)
	room.queue_free()


func _test_flush_and_rotated_obb_no_false_positive(checker: TestHarness.Checker) -> void:
	var room := Node3D.new()
	room.name = "SyntheticObbRoom"
	root.add_child(room)

	# Two flush-touching boxes (x in [-2, 0] and [0, 2]) must NOT trigger overlap.
	room.add_child(_make_box_body("FlushA", Vector3(-1.0, 1.0, 0.0), Vector3(2.0, 2.0, 2.0)))
	room.add_child(_make_box_body("FlushB", Vector3(1.0, 1.0, 0.0), Vector3(2.0, 2.0, 2.0)))

	# Two parallel 45-degree rotated slabs whose AABBs overlap substantially but whose
	# true oriented bounding boxes are cleanly separated by > 0.3 m.
	room.add_child(
		_make_box_body("DiagonalA", Vector3(10.0, 1.0, 0.0), Vector3(6.0, 2.0, 0.4), Vector3(0.0, 45.0, 0.0))
	)
	room.add_child(
		_make_box_body("DiagonalB", Vector3(11.0, 1.0, 1.0), Vector3(6.0, 2.0, 0.4), Vector3(0.0, 45.0, 0.0))
	)

	var report := SpatialPrecisionAuditor.audit_scene(room)
	checker.expect(
		report.is_clean(),
		"Flush boxes and separated 45-deg OBBs must not produce false overlap errors: %s"
		% "; ".join(report.error_messages())
	)
	room.queue_free()


func _test_overlapping_solids_caught(checker: TestHarness.Checker) -> void:
	var room := Node3D.new()
	room.name = "SyntheticOverlapRoom"
	root.add_child(room)

	# Deep 2x2x2 = 8 m^3 penetration between two player-collidable bodies.
	room.add_child(_make_box_body("WallA", Vector3(0.0, 1.0, 0.0), Vector3(4.0, 2.0, 2.0)))
	room.add_child(_make_box_body("WallB", Vector3(1.0, 1.0, 0.0), Vector3(4.0, 2.0, 2.0)))

	var report := SpatialPrecisionAuditor.audit_scene(room)
	checker.expect(
		not report.is_clean(),
		"Deep solid overlap must be flagged by SpatialPrecisionAuditor."
	)
	var found_overlap := false
	for item: SpatialPrecisionAuditor.AuditFinding in report.findings:
		if item.category == "solid_overlap":
			found_overlap = true
	checker.expect(found_overlap, "Audit report must include a 'solid_overlap' finding.")
	room.queue_free()


func _test_buried_spawn_caught(checker: TestHarness.Checker) -> void:
	var room := Node3D.new()
	room.name = "SyntheticBuriedSpawn"
	root.add_child(room)

	room.add_child(_make_box_body("SolidPillar", Vector3(0.0, 1.0, 0.0), Vector3(2.0, 2.0, 2.0)))
	var spawns := Node3D.new()
	spawns.name = "Spawns"
	room.add_child(spawns)
	var bad_spawn := Marker3D.new()
	bad_spawn.name = "BadSpawn"
	bad_spawn.position = Vector3(0.0, 0.0, 0.0)
	spawns.add_child(bad_spawn)

	var report := SpatialPrecisionAuditor.audit_scene(room)
	var found_buried := false
	for item: SpatialPrecisionAuditor.AuditFinding in report.findings:
		if item.category == "spawn_buried":
			found_buried = true
	checker.expect(found_buried, "Buried spawn marker inside SolidPillar must trigger 'spawn_buried'.")
	room.queue_free()


func _test_camera_zone_defects_caught(checker: TestHarness.Checker) -> void:
	var room := Node3D.new()
	room.name = "SyntheticBadZones"
	root.add_child(room)

	# Overhead ceiling slab at Y = 3.0 (bottom at 2.8).
	room.add_child(_make_box_body("CeilingSlab", Vector3(0.0, 3.0, 0.0), Vector3(20.0, 0.4, 20.0)))

	# 1. Reversed azimuth + ceiling breach zone.
	var reversed_zone := Area3D.new()
	reversed_zone.name = "ReversedAndHighZone"
	reversed_zone.set_script(CameraZoneScript)
	reversed_zone.position = Vector3(0.0, 0.0, 0.0)
	reversed_zone.set("camera_offset", Vector3(-3.0, 3.5, -3.0))
	room.add_child(reversed_zone)

	# 2. Near-zenith zone.
	var zenith_zone := Area3D.new()
	zenith_zone.name = "ZenithZone"
	zenith_zone.set_script(CameraZoneScript)
	zenith_zone.position = Vector3(4.0, 0.0, 0.0)
	zenith_zone.set("camera_offset", Vector3(0.0, 1.2, 0.0))
	room.add_child(zenith_zone)

	var report := SpatialPrecisionAuditor.audit_scene(room)
	var categories := {}
	for item: SpatialPrecisionAuditor.AuditFinding in report.findings:
		categories[item.category] = true

	checker.expect(
		categories.has("camera_zone_azimuth"),
		"Reversed 180-deg CameraZone must trigger 'camera_zone_azimuth'."
	)
	checker.expect(
		categories.has("camera_zone_ceiling"),
		"CameraZone breaching overhead slab must trigger 'camera_zone_ceiling'."
	)
	checker.expect(
		categories.has("camera_zone_zenith"),
		"Vertical zenith CameraZone must trigger 'camera_zone_zenith'."
	)
	room.queue_free()


func _test_occluder_mismatch_caught(checker: TestHarness.Checker) -> void:
	var fake_rig := Node.new()
	fake_rig.set_meta("dummy", true)
	var rig: Node3D = preload("res://scripts/world/camera_rig.gd").new()
	var fader: Node = preload("res://scripts/world/camera_occluder_fader.gd").new()
	fader.set("target_eye_height", 1.1)

	var report := SpatialPrecisionAuditor.AuditReport.new("MismatchCheck")
	var ok := SpatialPrecisionAuditor.audit_occluder_alignment(rig, fader, report)
	checker.expect(not ok, "Mismatched target_eye_height (1.1 vs 0.9) must fail occluder alignment audit.")
	checker.expect(report.error_count() == 1, "Mismatch audit must emit exactly 1 error.")

	fake_rig.free()
	rig.free()
	fader.free()


func _test_blueprint_tightened_epsilon_catches_2cm_overlap(checker: TestHarness.Checker) -> void:
	var bp := CampusBlueprintData.new()
	bp.floors = [
		{
			"floor_id": "F01",
			"elevation_m": 0.0,
			"rooms": [
				{
					"room_id": "room_a",
					"footprint": {"x": 0.0, "z": 0.0, "w": 4.0, "d": 4.0},
				},
				{
					"room_id": "room_b",
					# 0.02 m overlap on X and 4.0 m on Z: caught by 0.01 m epsilon,
					# would have slipped past legacy 0.05 m epsilon!
					"footprint": {"x": 3.98, "z": 0.0, "w": 4.0, "d": 4.0},
				},
			],
			"corridors": [],
		}
	]
	bp.stair_links = []
	var errors := SpatialIntegrityValidator.validate(bp)
	checker.expect(
		not errors.is_empty(),
		"Tightened 0.01 m OVERLAP_EPSILON must reject a 0.02 m room overlap."
	)
