extends SceneTree
## Verifies the toggleable N/S/E/W minimap, zoom cycling, and coordinate copy HUD.

const Harness = preload("res://tests/test_harness.gd")

var _failures: Array[String] = []


func _initialize() -> void:
	Harness.arm_watchdog(self, 45.0, "minimap_coordinate_hud_test.gd")
	call_deferred("_run")


func _run() -> void:
	Harness.ensure_autoload(self, "Loc", "res://scripts/i18n/loc.gd")
	L10n.load_tables()
	L10n.set_locale("en")

	var hud := MinimapCoordinateHud.new()
	root.add_child(hud)
	await process_frame
	await process_frame

	# 1. Default visibility matches debug build state
	if hud.is_map_open() != OS.is_debug_build():
		_failures.append("Expected default is_map_open() == OS.is_debug_build().")

	# 2. Explicit toggle ON / OFF and zoom radius cycling
	hud.set_map_open(true)
	await process_frame
	if not hud.is_map_open():
		_failures.append("set_map_open(true) did not open minimap.")
	var r0 := hud.get_world_radius()
	hud.cycle_zoom()
	if is_equal_approx(hud.get_world_radius(), r0):
		_failures.append("cycle_zoom() did not change minimap radius.")
	hud.toggle_map()
	await process_frame
	if hud.is_map_open():
		_failures.append("toggle_map() did not close minimap.")
	hud.toggle_map()
	await process_frame
	if not hud.is_map_open():
		_failures.append("toggle_map() did not re-open minimap.")

	# 3. Coordinate formatting & clipboard copy across N / E / S / W + camera XYZ
	hud.set_debug_sample("classroom", Vector3(1.25, 0.0, -2.50), 0.0, Vector3(4.5, 6.0, 1.0))
	var report_n := hud.copy_coordinates()
	var expected_n := "[WhereIsSchool] loc=classroom pos=(1.25, 0.00, -2.50) facing=N(0deg) cam=(4.50, 6.00, 1.00)"
	if report_n != expected_n:
		_failures.append("Unexpected north coordinate report: " + report_n)

	hud.set_debug_sample("corridor", Vector3(-4.5, 3.2, 8.75), 90.0)
	if hud.format_coordinate_report().find("facing=E(90deg)") < 0:
		_failures.append("Expected east heading in report.")

	hud.set_debug_sample("playground", Vector3(0.0, 0.0, 0.0), 180.0)
	if hud.format_coordinate_report().find("facing=S(180deg)") < 0:
		_failures.append("Expected south heading in report.")

	hud.set_debug_sample("playground", Vector3(0.0, 0.0, 0.0), 270.0)
	if hud.format_coordinate_report().find("facing=W(270deg)") < 0:
		_failures.append("Expected west heading in report.")

	# 4. Localization switch to zh-CN updates compass labels
	L10n.set_locale("zh-CN")
	hud.set_debug_sample("classroom", Vector3(2.0, 0.0, -1.0), 0.0)
	await process_frame
	var readout := hud.find_child("CoordinateReadout", true, false) as Label
	if readout == null or readout.text.find("北") < 0:
		_failures.append("Expected Chinese compass label in CoordinateReadout.")

	# 5. Dialogue visibility suppresses the minimap cleanly
	hud.set_dialogue_open(true)
	if hud.visible:
		_failures.append("Minimap HUD should hide when dialogue is open.")
	hud.set_dialogue_open(false)
	if not hud.visible:
		_failures.append("Minimap HUD should restore when dialogue closes.")

	hud.queue_free()
	Harness.finish(self, _failures, "MINIMAP_COORDINATE_HUD_OK")
