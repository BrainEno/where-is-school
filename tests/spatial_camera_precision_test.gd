extends SceneTree
## High-precision automated acceptance gate for spatial coordinates, collision hygiene,
## spawn grounding, and camera orientation math.
##
## Coordinate Axiom (Godot 4 Right-Handed Y-Up):
##   +X = East (90 deg), +Y = Up, -Z = North (0 deg), +Z = South (180 deg), 1 unit = 1.000 m.
##
## Hard Precision Thresholds:
##   - Spatial position / origin / grounding / blueprint overlap: <= 0.01 m (1 cm)
##   - Camera aim vector / signed roll / compass yaw / rotation:  <= 1.0 deg

const Harness = preload("res://tests/test_harness.gd")

const POS_EPS: float = 0.01
const ANG_EPS_DEG: float = 1.0
const SCALE_EPS: float = 0.0005
const SINGULARITY_DOT_MAX: float = 0.999

var _failures: Array[String] = []
var _checked_scenes: int = 0
var _checked_spawns: int = 0
var _checked_shots: int = 0
var _checked_zones: int = 0


func _initialize() -> void:
	Harness.arm_watchdog(self, 180.0, "spatial_camera_precision_test.gd")
	call_deferred("_run")


func _run() -> void:
	_verify_coordinate_axioms()
	_verify_blueprint_1cm_integrity()
	await _verify_camera_rig_edge_cases()
	await _verify_all_location_scenes()

	var summary := (
		"spatial & camera precision gate passed (<= %.2fm, <= %.1f deg; scenes=%d, spawns=%d, shots=%d, zones=%d)."
		% [POS_EPS, ANG_EPS_DEG, _checked_scenes, _checked_spawns, _checked_shots, _checked_zones]
	)
	Harness.finish(self, _failures, summary)


# --- Assertion & Math Helpers ------------------------------------------------


func _expect(cond: bool, msg: String) -> void:
	if not cond:
		_failures.append(msg)


func _assert_le(val: float, limit: float, label: String) -> void:
	if is_nan(val) or is_inf(val) or val > limit + 1e-4:
		_failures.append("%s: actual=%.5f > limit=%.5f" % [label, val, limit])


func _wrap_deg(d: float) -> float:
	return fposmod(d + 180.0, 360.0) - 180.0


func _compass_yaw_deg(fwd: Vector3) -> float:
	# Godot Right-Handed: -Z = North (0 deg), +X = East (90 deg), +Z = South (180 deg), -X = West (270 deg)
	var h := Vector2(fwd.x, fwd.z)
	if h.length_squared() < 1e-8:
		return 0.0
	h = h.normalized()
	return fposmod(rad_to_deg(atan2(h.x, -h.y)), 360.0)


func _signed_roll_deg(b: Basis) -> float:
	# CameraRig rotates around local +Z (b.z), which is opposite to forward (-b.z).
	var axis_z := b.z.normalized()
	var ref_up := Vector3.UP - axis_z * Vector3.UP.dot(axis_z)
	if ref_up.length_squared() < 1e-6:
		return 0.0
	ref_up = ref_up.normalized()
	var act_up := b.y.normalized()
	var sin_r := ref_up.cross(act_up).dot(axis_z)
	var cos_r := ref_up.dot(act_up)
	return rad_to_deg(atan2(sin_r, cos_r))


func _verify_camera_pose(
	cam: Camera3D,
	expected_pos: Vector3,
	expected_aim: Vector3,
	expected_roll_deg: float,
	tag: String
) -> void:
	var pos_err := cam.global_position.distance_to(expected_pos)
	_assert_le(pos_err, POS_EPS, "%s [CAM-01 pos]" % tag)

	var b := cam.global_transform.basis
	_assert_le(absf(b.determinant() - 1.0), 1e-3, "%s [CAM-03 det]" % tag)
	_assert_le(absf(b.x.length() - 1.0), 1e-3, "%s [CAM-03 |x|]" % tag)
	_assert_le(absf(b.y.length() - 1.0), 1e-3, "%s [CAM-03 |y|]" % tag)
	_assert_le(absf(b.z.length() - 1.0), 1e-3, "%s [CAM-03 |z|]" % tag)

	var exp_fwd := (expected_aim - expected_pos).normalized()
	_assert_le(absf(exp_fwd.dot(Vector3.UP)), SINGULARITY_DOT_MAX, "%s [CAM-06 singularity]" % tag)

	var act_fwd := (-b.z).normalized()
	var aim_err_deg := rad_to_deg(acos(clampf(act_fwd.dot(exp_fwd), -1.0, 1.0)))
	_assert_le(aim_err_deg, ANG_EPS_DEG, "%s [CAM-02 aim_angle]" % tag)

	var roll_err := absf(_wrap_deg(_signed_roll_deg(b) - expected_roll_deg))
	_assert_le(roll_err, ANG_EPS_DEG, "%s [CAM-04 roll]" % tag)

	var yaw_err := absf(_wrap_deg(_compass_yaw_deg(act_fwd) - _compass_yaw_deg(exp_fwd)))
	_assert_le(yaw_err, ANG_EPS_DEG, "%s [CAM-05 compass_yaw]" % tag)


# --- 1. Coordinate Axioms & Blueprint 1cm Integrity --------------------------


func _verify_coordinate_axioms() -> void:
	_assert_le((Vector3.RIGHT.cross(Vector3.UP) - Vector3.BACK).length(), 1e-5, "[AXIOM] Right-Handed +X x +Y == +Z")
	_assert_le(absf(_wrap_deg(_compass_yaw_deg(Vector3.FORWARD) - 0.0)), ANG_EPS_DEG, "[AXIOM] -Z == North (0 deg)")
	_assert_le(absf(_wrap_deg(_compass_yaw_deg(Vector3.RIGHT) - 90.0)), ANG_EPS_DEG, "[AXIOM] +X == East (90 deg)")
	_assert_le(absf(_wrap_deg(_compass_yaw_deg(Vector3.BACK) - 180.0)), ANG_EPS_DEG, "[AXIOM] +Z == South (180 deg)")
	_assert_le(absf(_wrap_deg(_compass_yaw_deg(Vector3.LEFT) - 270.0)), ANG_EPS_DEG, "[AXIOM] -X == West (270 deg)")


func _verify_blueprint_1cm_integrity() -> void:
	_assert_le(SpatialIntegrityValidator.OVERLAP_EPSILON, POS_EPS, "[SPA-01] SpatialIntegrityValidator.OVERLAP_EPSILON")
	var bp := CampusBlueprintData.load_from_file()
	var errors := SpatialIntegrityValidator.validate(bp)
	for err in errors:
		_failures.append("[SPA-01 blueprint] " + err)


# --- 2. Camera Rig, Shots, Zone Blending, Singularity & Control Latch --------


func _verify_camera_rig_edge_cases() -> void:
	var host := Node3D.new()
	host.name = "CameraPrecisionHost"
	root.add_child(host)

	var target := Node3D.new()
	target.name = "Target"
	var anchor := Vector3(1.5, 0.0, -2.5)
	target.position = anchor
	host.add_child(target)

	var rig := CameraRig.new()
	rig.name = "CameraRig"
	rig.target_path = ^"../Target"
	var cam := Camera3D.new()
	cam.name = "Camera3D"
	cam.unique_name_in_owner = true
	rig.add_child(cam)
	cam.owner = rig
	host.add_child(rig)
	rig.camera = cam
	await process_frame

	# CAM-01~05: Default rig framing (315 deg NW, pitch -48.838 deg, roll 0 deg)
	rig.snap()
	_verify_camera_pose(
		cam,
		anchor + rig.offset,
		anchor + Vector3(0.0, rig.target_height, 0.0),
		0.0,
		"DefaultRig"
	)

	# CAM-09: CameraOccluderFader eye height aligned with CameraRig.target_height (<= 1 cm)
	var fader := CameraOccluderFader.new()
	_assert_le(absf(fader.target_eye_height - rig.target_height), POS_EPS, "[CAM-09] OccluderFader target_eye_height sync")
	fader.free()

	# CAM-04: Roll wrap-around edge cases (-179.5, 0.0, +15.0, +179.5)
	for r_deg in [-179.5, 0.0, 15.0, 179.5]:
		rig.set_roll(r_deg)
		rig.snap()
		_verify_camera_pose(
			cam,
			anchor + rig.offset,
			anchor + Vector3(0.0, rig.target_height, 0.0),
			r_deg,
			"RollEdge(%.1f)" % r_deg
		)
	rig.set_roll(0.0)
	rig.snap()

	# CAM-06: Zenith / Nadir collinearity singularity guard (must not NaN or degenerate)
	var orig_offset := rig.offset
	for extreme_offset in [Vector3(0.0, 6.0, 0.0), Vector3(0.0, -4.0, 0.0)]:
		rig.offset = extreme_offset
		rig._reset_zone()
		rig.snap()
		_assert_le(cam.global_position.distance_to(anchor + extreme_offset), POS_EPS, "[CAM-06] Singularity pos")
		_assert_le(absf(cam.global_transform.basis.determinant() - 1.0), 1e-3, "[CAM-06] Singularity det")
		_expect(cam.global_transform.basis.is_finite(), "[CAM-06] Singularity basis must be finite")
	rig.offset = orig_offset
	rig._reset_zone()
	rig.snap()

	# CAM-07: Active CameraZone + ALL 19 CameraShots (weight=0.5 & 1.0) + multi-layer crossfade + insert
	var zone := CameraZone.new()
	zone.name = "TestCameraZone"
	zone.position = anchor
	zone.box_size = Vector3(6.0, 6.0, 6.0)
	zone.camera_offset = Vector3(-1.6, 4.4, -1.1)
	zone.transition_seconds = 0.25
	host.add_child(zone)
	await process_frame

	# Drive zone to weight=1.0
	rig._step_zone(0.016)
	rig._zone_weight = 1.0
	rig.snap()
	var zone_base: Vector3 = rig._effective_offset()
	_verify_camera_pose(
		cam,
		anchor + zone_base,
		anchor + Vector3(0.0, rig.target_height, 0.0),
		0.0,
		"ActiveZoneOnly"
	)

	var subject := Node3D.new()
	subject.name = "ShotSubject"
	subject.position = anchor + Vector3(1.2, 0.0, -1.5)
	host.add_child(subject)

	var shot_paths := _collect_ext("res://assets/camera/shots", ".tres")
	_expect(shot_paths.size() >= 15, "[CAM-07] Expected >= 15 CameraShot resources, found %d" % shot_paths.size())
	for sp in shot_paths:
		var shot := load(sp) as CameraShot
		if shot == null:
			continue
		_checked_shots += 1
		var shot_off: Vector3 = rig._shot_offset(shot)
		var shot_aim_h: float = shot.look_height if shot.look_height >= 0.0 else rig.target_height
		var subject_pt := subject.global_position + shot.look_offset
		subject_pt.y = anchor.y
		var full_centre := anchor.lerp(subject_pt, shot.subject_mix)

		for w: float in [0.5, 1.0]:
			rig._focus_layers = [{
				"subject": subject,
				"shot": shot,
				"point": subject_pt,
				"weight": w,
				"velocity": 0.0,
				"target": w,
			}]
			rig.snap()
			var exp_anchor: Vector3 = anchor + (full_centre - anchor) * w
			var exp_off: Vector3 = zone_base + (shot_off - zone_base) * w
			var exp_aim_h: float = rig.target_height + (shot_aim_h - rig.target_height) * w
			_verify_camera_pose(
				cam,
				exp_anchor + exp_off,
				exp_anchor + Vector3(0.0, exp_aim_h, 0.0),
				0.0,
				"Zone+Shot:%s(w=%.1f)" % [sp.get_file(), w]
			)

	# Multi-layer cross-fade (total weight = 1.6 > 1.0) inside active CameraZone
	if shot_paths.size() >= 2:
		var shot_a := load(shot_paths[0]) as CameraShot
		var shot_b := load(shot_paths[1]) as CameraShot
		if shot_a != null and shot_b != null:
			var pt_a := subject.global_position + shot_a.look_offset
			pt_a.y = anchor.y
			var pt_b := subject.global_position + shot_b.look_offset
			pt_b.y = anchor.y
			rig._focus_layers = [
				{"subject": subject, "shot": shot_a, "point": pt_a, "weight": 0.8, "velocity": 0.0, "target": 1.0},
				{"subject": subject, "shot": shot_b, "point": pt_b, "weight": 0.8, "velocity": 0.0, "target": 0.0},
			]
			rig.snap()
			var exp_anchor := anchor + (anchor.lerp(pt_a, shot_a.subject_mix) - anchor) * 0.5 + (anchor.lerp(pt_b, shot_b.subject_mix) - anchor) * 0.5
			var exp_off := zone_base + (rig._shot_offset(shot_a) - zone_base) * 0.5 + (rig._shot_offset(shot_b) - zone_base) * 0.5
			var ah_a := shot_a.look_height if shot_a.look_height >= 0.0 else rig.target_height
			var ah_b := shot_b.look_height if shot_b.look_height >= 0.0 else rig.target_height
			var exp_aim_h := rig.target_height + (ah_a - rig.target_height) * 0.5 + (ah_b - rig.target_height) * 0.5
			_verify_camera_pose(
				cam,
				exp_anchor + exp_off,
				exp_anchor + Vector3(0.0, exp_aim_h, 0.0),
				0.0,
				"Zone+MultiLayerCrossfade"
			)

	# Insert shot inside active CameraZone (weight = 1.0 -> exact insert_offset, zero zone drift)
	var insert_shot := CameraShot.new()
	insert_shot.fov = 45.0
	var insert_eye := Vector3(0.8, 1.4, 1.9)
	var insert_aim := subject.global_position + Vector3(0.0, 1.2, 0.0)
	var lift := Vector3.UP * rig.target_height
	rig._focus_layers = [{
		"subject": subject,
		"shot": insert_shot,
		"point": insert_aim - lift,
		"insert_anchor": subject,
		"insert_offset": insert_eye + lift,
		"weight": 1.0,
		"velocity": 0.0,
		"target": 1.0,
	}]
	# Override _focus_point side-effect by keeping insert_aim local = (0, 1.2, 0) and insert_eye_offset = insert_eye
	insert_shot.insert_aim = Vector3(0.0, 1.2, 0.0)
	insert_shot.insert_eye_offset = insert_eye
	rig.snap()
	_verify_camera_pose(
		cam,
		insert_aim + insert_eye,
		insert_aim,
		0.0,
		"Zone+InsertShot"
	)
	rig._focus_layers.clear()

	# CAM-08: Control Basis Latch prevents mid-walk WASD flip when crossing into a rotated CameraZone
	target.global_position = Vector3(50.0, 0.0, 50.0) # Outside zone
	rig._reset_zone()
	rig._step_zone(0.016)
	rig.snap()
	var fwd_before := rig.planar_forward()
	rig.set_movement_input_active(true)
	target.global_position = anchor # Cross into zone while holding movement key
	rig._step_zone(0.016)
	rig._zone_weight = 1.0
	rig.snap()
	_expect(rig.is_control_basis_latched(), "[CAM-08] Control basis must latch when entering zone with active input")
	var fwd_during := rig.planar_forward()
	var flip_during := rad_to_deg(acos(clampf(fwd_before.dot(fwd_during), -1.0, 1.0)))
	_assert_le(flip_during, ANG_EPS_DEG, "[CAM-08] Latched planar_forward must not rotate while key is held")
	# Release input -> latch releases and adopts new zone basis
	rig.set_movement_input_active(false)
	_expect(not rig.is_control_basis_latched(), "[CAM-08] Control basis latch must release when input stops")

	host.queue_free()
	await process_frame


# --- 3. All Location Scenes: Origin, Scale, CameraZone Clearance & Raycast Grounding ---


func _verify_all_location_scenes() -> void:
	var scenes := _collect_ext("res://scenes/locations", ".tscn")
	_expect(scenes.size() >= 20, "[SPA-02] Expected >= 20 location scenes, found %d" % scenes.size())

	for path in scenes:
		# Skip sub-props/helper scenes not intended as standalone locations if they lack LocationRoot
		var packed := load(path) as PackedScene
		if packed == null:
			_failures.append("[SPA-02] Failed to load scene: %s" % path)
			continue
		var inst := packed.instantiate() as Node3D
		if inst == null:
			continue
		_checked_scenes += 1
		root.add_child(inst)
		await _physics_frames(2)

		# SPA-02: Root origin (<= 1 cm), rotation (<= 1 deg), unit scale
		_assert_le(inst.position.length(), POS_EPS, "%s [SPA-02 root_pos]" % path)
		_assert_le(rad_to_deg(inst.quaternion.get_angle()), ANG_EPS_DEG, "%s [SPA-02 root_rot]" % path)
		_assert_le((inst.scale - Vector3.ONE).length(), SCALE_EPS, "%s [SPA-02 root_scale]" % path)

		# Check all StaticBody3D collider scales and CameraZone safety
		_audit_node_tree(inst, path)

		# SPA-03: Physics-space downward raycast grounding for every spawn_point
		_verify_spawns_grounded(inst, path)

		root.remove_child(inst)
		inst.queue_free()
		await process_frame


func _audit_node_tree(node: Node, scene_path: String) -> void:
	if node is CollisionShape3D and node.get_parent() is StaticBody3D:
		var cs := node as CollisionShape3D
		var sc := cs.global_transform.basis.get_scale()
		_assert_le((sc - Vector3.ONE).length(), SCALE_EPS, "%s :: %s [SPA-02 collider_scale]" % [scene_path, cs.get_parent().name])

	if node is CameraZone:
		_checked_zones += 1
		var zone := node as CameraZone
		var look := Vector3(0.0, 0.9, 0.0) - zone.camera_offset
		_expect(look.length() > 0.5, "%s :: %s [CAM-10] camera_offset too short" % [scene_path, zone.name])
		if look.length() > 0.01:
			_assert_le(absf(look.normalized().dot(Vector3.UP)), SINGULARITY_DOT_MAX, "%s :: %s [CAM-10 singularity]" % [scene_path, zone.name])
		# Floor 01 camera zones must not push the camera up into Floor 02 (Y >= 0.0 m) when player is at Y = -3.40 m
		if zone.global_position.y < -0.5:
			var f01_cam_y := -3.40 + zone.camera_offset.y
			_expect(f01_cam_y < -0.05, "%s :: %s [CAM-10 F01 ceiling intrusion] cam_y=%.2fm >= 0.0m" % [scene_path, zone.name, f01_cam_y])

	for child in node.get_children():
		_audit_node_tree(child, scene_path)


func _verify_spawns_grounded(scene_root: Node3D, scene_path: String) -> void:
	var space := scene_root.get_world_3d().direct_space_state
	if space == null:
		return
	var spawns: Array[Marker3D] = []
	_collect_spawns(scene_root, spawns)
	for sp in spawns:
		_checked_spawns += 1
		var p := sp.global_position
		var query := PhysicsRayQueryParameters3D.create(p + Vector3(0.0, 0.45, 0.0), p - Vector3(0.0, 1.5, 0.0))
		query.collide_with_areas = false
		query.collide_with_bodies = true
		var hit := space.intersect_ray(query)
		if hit.is_empty():
			_failures.append("%s :: %s [SPA-03] Spawn at %s has no floor collider below it." % [scene_path, sp.name, str(p)])
		else:
			var hit_y := (hit["position"] as Vector3).y
			var dy := absf(p.y - hit_y)
			_assert_le(dy, POS_EPS, "%s :: %s [SPA-03 spawn_ground_y] spawn=%.3f hit=%.3f" % [scene_path, sp.name, p.y, hit_y])


func _collect_spawns(node: Node, out: Array[Marker3D]) -> void:
	if node is Marker3D and node.is_in_group(&"spawn_point"):
		out.append(node as Marker3D)
	for child in node.get_children():
		_collect_spawns(child, out)


func _collect_ext(dir_path: String, ext: String) -> PackedStringArray:
	var res := PackedStringArray()
	var d := DirAccess.open(dir_path)
	if d == null:
		return res
	d.list_dir_begin()
	var name := d.get_next()
	while name != "":
		if not name.begins_with("."):
			var full := dir_path.path_join(name)
			if d.current_is_dir():
				res.append_array(_collect_ext(full, ext))
			elif name.ends_with(ext):
				res.append(full)
		name = d.get_next()
	d.list_dir_end()
	return res


func _physics_frames(count: int) -> void:
	for _i in count:
		await physics_frame
