extends SceneTree
## Headless verification of the multi-floor campus architectural blueprint,
## spatial connectivity graph, runtime overlap validator, and floorplan overlay.

const Harness = preload("res://tests/test_harness.gd")
const BlueprintDataScript = preload("res://scripts/world/spatial/campus_blueprint_data.gd")
const SpatialGraphScript = preload("res://scripts/world/spatial/spatial_graph.gd")
const ValidatorScript = preload("res://scripts/world/spatial/spatial_integrity_validator.gd")
const FloorplanOverlayScript = preload("res://scripts/world/spatial/floorplan_overlay.gd")


func _initialize() -> void:
	Harness.arm_watchdog(self, 60.0, "school_spatial_architecture_test.gd")
	_run.call_deferred()


func _run() -> void:
	var failures: Array[String] = []

	Harness.stage = "load campus blueprint"
	var bp: CampusBlueprintData = BlueprintDataScript.load_from_file()
	if not bp.is_valid():
		failures.append("CampusBlueprintData failed to load: %s" % bp.get_load_error())
		Harness.finish(self, failures, "")
		return

	if bp.floors.size() != 3:
		failures.append("Expected 3 floors in campus blueprint, got %d." % bp.floors.size())

	var all_rooms := bp.get_all_rooms()
	if all_rooms.size() < 20:
		failures.append("Expected at least 20 rooms/bays in campus blueprint, got %d." % all_rooms.size())

	Harness.stage = "validate zero-overlap spatial integrity"
	var integrity_errors: PackedStringArray = ValidatorScript.validate(bp)
	for err: String in integrity_errors:
		failures.append("SpatialIntegrityValidator: %s" % err)

	Harness.stage = "verify spatial graph routing across floors"
	var graph: SpatialGraph = SpatialGraphScript.from_blueprint(bp)
	var cross_floor_path := graph.find_path("laboratory", "principal_office")
	if cross_floor_path.is_empty():
		failures.append("SpatialGraph found no path from laboratory (01) to principal_office (03).")
	var end_restroom_path := graph.find_path("restroom_02", "restroom_03")
	if end_restroom_path.is_empty():
		failures.append("SpatialGraph found no path from restroom_02 (02) to restroom_03 (03).")

	Harness.stage = "verify floorplan overlay rendering and floor cycling"
	var overlay: FloorplanOverlay = FloorplanOverlayScript.new()
	overlay.size = Vector2(360, 240)
	root.add_child(overlay)
	overlay.set_blueprint(bp)
	overlay.set_active_room("archive")
	if overlay.get_active_floor() != "01":
		failures.append("Expected archive to select floor 01, got %s." % overlay.get_active_floor())
	var next_floor := overlay.cycle_floor(1)
	if next_floor != "02":
		failures.append("Expected cycling floor +1 from 01 to reach 02, got %s." % next_floor)
	overlay.set_player_position(Vector3(0.0, 0.0, -28.0))
	await process_frame
	overlay.queue_free()
	await process_frame

	Harness.finish(
		self,
		failures,
		"campus blueprint (%d floors, %d rooms), spatial graph routing, zero-overlap validator and floorplan overlay verified."
		% [bp.floors.size(), all_rooms.size()],
	)
