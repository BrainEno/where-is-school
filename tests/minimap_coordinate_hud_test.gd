extends SceneTree
## Real-scene verification of `MinimapCoordinateHud` and `MinimapSnapshot`.
##
## Boots the real `scenes/main/main.tscn`, real `LocationHost`, real `Player`, and
## real `Camera3D` (no debug-sample injection) and verifies:
## A. Real runtime location/player/camera sampling and no-location / no-camera safety.
## B. Real location switch (`classroom` -> `corridor`) clearing stale trail/markers/footprints.
## C. N/S/E/W compass, yaw facing, oriented structural footprints, typed exits, zoom,
##    and dirty-only redraw throttling.
## D. `M`/`F3` toggles, dialogue hide/restore, `en`/`zh-CN` locale switch, and
##    viewport bounds fit across 1280x720, 1600x900, and 1920x1080.
## E. Clipboard report payload with and without an active `Camera3D`.

const Harness = preload("res://tests/test_harness.gd")
const MAIN_SCENE := "res://scenes/main/main.tscn"
const CLASSROOM_SCENE := "res://scenes/locations/classroom/classroom.tscn"
const CORRIDOR_SCENE := "res://scenes/locations/corridor/corridor.tscn"

var _checker := Harness.Checker.new()
var _checks: int = 0


func _initialize() -> void:
	Harness.arm_watchdog(self, 120.0, "minimap_coordinate_hud_test.gd")
	call_deferred("_run")


func _run() -> void:
	Harness.ensure_state_autoloads(self)
	Harness.clear_session_state(self)
	Harness.ensure_autoload(self, "Loc", "res://scripts/i18n/loc.gd")
	L10n.load_tables()
	L10n.set_locale("en")

	await _verify_orphan_no_location()

	var main := (load(MAIN_SCENE) as PackedScene).instantiate()
	root.add_child(main)
	current_scene = main
	await _frames(4)

	var host := main.get_node_or_null(^"LocationHost") as LocationHost
	var player := main.get_node_or_null(^"Player") as Node3D
	var game_ui := main.get_node_or_null(^"GameUI")
	var hud: MinimapCoordinateHud = (
		game_ui.get_node_or_null(^"%MinimapHud") as MinimapCoordinateHud
		if game_ui != null
		else null
	)
	_check(host != null, "A2: main scene must have real LocationHost")
	_check(player != null, "A2: main scene must have real Player")
	_check(hud != null, "A2: GameUI must have real MinimapCoordinateHud")
	if host == null or player == null or hud == null:
		_finish()
		return

	if host.get_current() == null or String(host.get_current().location_id) != "classroom":
		var entered := host.load_location(CLASSROOM_SCENE, &"", player, &"classroom")
		_check(entered, "A2: LocationHost.load_location(classroom) must succeed")
		await _frames(3)

	hud.set_dialogue_open(false)
	hud.set_map_open(true)
	hud.refresh_now()
	await _frames(2)

	await _verify_runtime_and_camera(hud, player)
	await _verify_geometry_compass_and_perf(hud, player)
	await _verify_location_switch(hud, host, player)
	await _verify_controls_locale_and_layout(hud)
	_finish()


func _verify_orphan_no_location() -> void:
	var orphan := MinimapCoordinateHud.new()
	root.add_child(orphan)
	await _frames(2)
	orphan.set_map_open(true)
	orphan.refresh_now()
	_check(not orphan.has_location(), "A1: no location -> has_location() must be false")
	_check(orphan.get_location_id() == "", "A1: no location -> location_id must be empty")
	_check(
		orphan.format_coordinate_report().contains("loc=none"),
		"A1: no location report must use loc=none, got: %s" % orphan.format_coordinate_report()
	)
	_check(
		orphan.get_coord_text().contains("No location"),
		"A1: no location label must show localized fallback"
	)
	orphan.queue_free()
	await _frames(2)


func _verify_runtime_and_camera(hud: MinimapCoordinateHud, player: Node3D) -> void:
	_check(hud.has_location(), "A2: classroom loaded -> has_location() must be true")
	_check(
		hud.get_location_id() == "classroom",
		"A2: expected location_id classroom, got %s" % hud.get_location_id()
	)
	var expected_x := "%.2f" % player.global_position.x
	var expected_z := "%.2f" % player.global_position.z
	var report := hud.format_coordinate_report()
	_check(report.contains("loc=classroom"), "A2: report must include loc=classroom")
	_check(
		report.contains(expected_x) and report.contains(expected_z),
		"A2: report must match real Player coordinates (%s, %s): %s"
		% [expected_x, expected_z, report]
	)

	var cam := root.get_camera_3d()
	_check(cam != null, "A3: main scene should have an active Camera3D")
	var clip_with_cam := hud.copy_coordinates()
	_check(
		clip_with_cam.begins_with("[WhereIsSchool] loc=classroom ")
		and clip_with_cam.contains(" cam=("),
		"E1: clipboard payload with active camera must include cam=(...): %s" % clip_with_cam
	)
	if cam != null:
		cam.current = false
		await _frames(2)
		hud.refresh_now()
		var clip_no_cam := hud.copy_coordinates()
		_check(
			not clip_no_cam.contains(" cam=("),
			"E2: payload without active camera must omit cam=(...): %s" % clip_no_cam
		)
		cam.current = true
		await _frames(2)
		hud.refresh_now()


func _verify_geometry_compass_and_perf(hud: MinimapCoordinateHud, player: Node3D) -> void:
	_check(
		hud.get_footprint_count() > 0,
		"C1: classroom must yield structural footprints (>0), got %d" % hud.get_footprint_count()
	)
	_check(
		hud.get_exit_marker_count() > 0,
		"C1: classroom must yield typed LocationExit markers (>0), got %d"
		% hud.get_exit_marker_count()
	)
	_check(
		"".join(hud.get_compass_labels()) == "NSEW",
		"C1: English compass must paint NSEW, got %s" % "".join(hud.get_compass_labels())
	)

	var orig_rot := player.rotation
	var yaw_cases := [
		[0.0, "facing=N("],
		[-PI * 0.5, "facing=E("],
		[PI, "facing=S("],
		[PI * 0.5, "facing=W("],
	]
	for case_item: Array in yaw_cases:
		player.rotation = Vector3(0.0, float(case_item[0]), 0.0)
		hud.refresh_now()
		var yaw_rep := hud.format_coordinate_report()
		_check(
			yaw_rep.contains(String(case_item[1])),
			"C2: expected %s in %s" % [String(case_item[1]), yaw_rep]
		)
	player.rotation = orig_rot
	hud.refresh_now()
	await _frames(2)

	var redraws_before_zoom := hud.get_redraw_count()
	_check(is_equal_approx(hud.get_world_radius(), 12.0), "C3: default zoom must be 12m")
	hud.cycle_zoom()
	_check(is_equal_approx(hud.get_world_radius(), 24.0), "C3: second zoom must be 24m")
	hud.cycle_zoom()
	_check(is_equal_approx(hud.get_world_radius(), 48.0), "C3: third zoom must be 48m")
	hud.cycle_zoom()
	_check(is_equal_approx(hud.get_world_radius(), 12.0), "C3: zoom must wrap to 12m")
	await _frames(2)
	_check(hud.get_redraw_count() > redraws_before_zoom, "C3: zoom change must trigger redraw")

	await _frames(2)
	var idle_before := hud.get_redraw_count()
	for _i in range(12):
		await process_frame
	var idle_after := hud.get_redraw_count()
	_check(
		idle_after == idle_before,
		"C4: idle frames must not trigger redundant redraws (%d -> %d)" % [idle_before, idle_after]
	)


func _verify_location_switch(
	hud: MinimapCoordinateHud, host: LocationHost, player: Node3D
) -> void:
	var start_pos := player.global_position
	player.global_position = start_pos + Vector3(0.8, 0.0, 0.0)
	hud.refresh_now()
	player.global_position = start_pos + Vector3(1.6, 0.0, 0.0)
	hud.refresh_now()
	_check(
		hud.get_trail_point_count() >= 2,
		"B1: moving player must accumulate trail (>=2), got %d" % hud.get_trail_point_count()
	)

	var swapped := host.load_location(CORRIDOR_SCENE, &"", player, &"corridor")
	_check(swapped, "B2: LocationHost.load_location(corridor) must succeed")
	await _frames(4)
	_check(
		hud.get_location_id() == "corridor",
		"B2: HUD must switch to corridor on location_entered, got %s" % hud.get_location_id()
	)
	_check(
		hud.get_trail_point_count() <= 1,
		"B2: location switch must clear old trail (<=1), got %d" % hud.get_trail_point_count()
	)
	_check(hud.get_exit_marker_count() > 0, "B2: corridor must populate fresh exit markers")
	_check(hud.get_footprint_count() > 0, "B2: corridor must populate fresh structural footprints")


func _verify_controls_locale_and_layout(hud: MinimapCoordinateHud) -> void:
	_send_key(hud, KEY_M)
	_check(not hud.is_map_open(), "D1: KEY_M must close open minimap")
	_send_key(hud, KEY_F3)
	_check(hud.is_map_open(), "D1: KEY_F3 must reopen minimap")
	hud.set_dialogue_open(true)
	_check(not hud.visible, "D2: dialogue open must hide minimap HUD")
	_send_key(hud, KEY_M)
	_check(hud.is_map_open(), "D2: KEY_M must be ignored while dialogue is open")
	hud.set_dialogue_open(false)
	_check(hud.visible and hud.is_map_open(), "D2: closing dialogue must restore minimap")

	var loc := root.get_node_or_null(^"Loc")
	_check(loc != null, "D3: Loc autoload must exist for locale switching")
	if loc != null:
		loc.call("set_locale", "zh-CN")
		await _frames(2)
		_check(
			"".join(hud.get_compass_labels()) == "北南东西",
			"D3: zh-CN compass must paint 北南东西, got %s" % "".join(hud.get_compass_labels())
		)
		loc.call("set_locale", "en")
		await _frames(2)
		_check(
			"".join(hud.get_compass_labels()) == "NSEW",
			"D3: switching back to en must paint NSEW, got %s" % "".join(hud.get_compass_labels())
		)

	for vp_size: Vector2i in [Vector2i(1280, 720), Vector2i(1600, 900), Vector2i(1920, 1080)]:
		root.size = vp_size
		await _frames(3)
		var vp_rect := Rect2(Vector2.ZERO, Vector2(vp_size))
		var panel_rect := hud.get_panel_rect()
		var toggle_rect := hud.get_toggle_rect()
		_check(
			vp_rect.encloses(panel_rect),
			"D4: panel rect %s must fit inside %s" % [panel_rect, vp_size]
		)
		_check(
			vp_rect.encloses(toggle_rect),
			"D4: toggle rect %s must fit inside %s" % [toggle_rect, vp_size]
		)


func _send_key(hud: MinimapCoordinateHud, code: Key) -> void:
	var ev := InputEventKey.new()
	ev.keycode = code
	ev.pressed = true
	ev.echo = false
	hud._unhandled_input(ev)


func _frames(count: int) -> void:
	for _i in range(count):
		await process_frame


func _check(cond: bool, msg: String) -> void:
	_checks += 1
	_checker.expect(cond, msg)


func _finish() -> void:
	if _checker.failures.is_empty():
		print("PASS: minimap_coordinate_hud_test (%d checks)" % _checks)
		quit(0)
	else:
		for err: String in _checker.failures:
			printerr("FAIL: " + err)
		quit(1)
