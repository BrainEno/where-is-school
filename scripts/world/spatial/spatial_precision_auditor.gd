class_name SpatialPrecisionAuditor
extends RefCounted
## Runtime and test-time spatial and camera precision auditor (issues #558-#563).
##
## Inspects instantiated Godot location scenes, CameraZone nodes, CameraRig
## configurations, CameraOccluderFader alignment, and player-collidable
## StaticBody3D BoxShape3D solids without mutating scene state.

const DEFAULT_CAMERA_OFFSET := Vector3(3.4, 6.4, 3.4)
const DEFAULT_TARGET_HEIGHT := 0.9
const MAX_SAFE_AZIMUTH_DELTA_DEG := 85.0
const MIN_CEILING_CLEARANCE_M := 0.25
const OVERLAP_EPSILON_M := 0.01
const PLAYER_COLLISION_MASK := 37
const MIN_OVERLAP_VOLUME_M3 := 0.5


class AuditFinding extends RefCounted:
	var severity: String = "error"
	var category: String = ""
	var node_path: String = ""
	var message: String = ""
	var metrics: Dictionary = {}

	func _init(
		p_severity: String,
		p_category: String,
		p_node_path: String,
		p_message: String,
		p_metrics: Dictionary = {}
	) -> void:
		severity = p_severity
		category = p_category
		node_path = p_node_path
		message = p_message
		metrics = p_metrics.duplicate(true)

	func to_dict() -> Dictionary:
		return {
			"severity": severity,
			"category": category,
			"node_path": node_path,
			"message": message,
			"metrics": metrics.duplicate(true),
		}


class AuditReport extends RefCounted:
	var scene_name: String = ""
	var findings: Array[AuditFinding] = []
	var stats: Dictionary = {}

	func _init(p_scene_name: String = "") -> void:
		scene_name = p_scene_name

	func add_error(category: String, node_path: String, message: String, metrics: Dictionary = {}) -> void:
		findings.append(AuditFinding.new("error", category, node_path, message, metrics))

	func add_warning(category: String, node_path: String, message: String, metrics: Dictionary = {}) -> void:
		findings.append(AuditFinding.new("warning", category, node_path, message, metrics))

	func error_count() -> int:
		var count := 0
		for item: AuditFinding in findings:
			if item.severity == "error":
				count += 1
		return count

	func warning_count() -> int:
		var count := 0
		for item: AuditFinding in findings:
			if item.severity == "warning":
				count += 1
		return count

	func is_clean() -> bool:
		return error_count() == 0

	func error_messages() -> PackedStringArray:
		var out := PackedStringArray()
		for item: AuditFinding in findings:
			if item.severity == "error":
				out.append("[%s] %s: %s" % [item.category, item.node_path, item.message])
		return out

	func to_dict() -> Dictionary:
		var serialized: Array[Dictionary] = []
		for item: AuditFinding in findings:
			serialized.append(item.to_dict())
		return {
			"scene_name": scene_name,
			"error_count": error_count(),
			"warning_count": warning_count(),
			"stats": stats.duplicate(true),
			"findings": serialized,
		}


## Runs all applicable spatial and camera precision checks on an instantiated
## location root node.
static func audit_scene(
	scene_root: Node3D,
	default_offset: Vector3 = DEFAULT_CAMERA_OFFSET,
	target_height: float = DEFAULT_TARGET_HEIGHT
) -> AuditReport:
	var report := AuditReport.new(scene_root.name if scene_root != null else "<null>")
	if scene_root == null:
		report.add_error("scene", "<null>", "Scene root is null.")
		return report

	var zone_stats := audit_camera_zones(scene_root, report, default_offset, target_height)
	var floor_stats := audit_floor_elevation(scene_root, report)
	var overlap_stats := audit_box_overlaps(scene_root, report)
	var spawn_stats := audit_spawn_and_exit_clearance(scene_root, report)

	report.stats = {
		"camera_zones": zone_stats,
		"floor_elevation": floor_stats,
		"box_overlaps": overlap_stats,
		"spawn_clearance": spawn_stats,
	}
	return report


## Audits all CameraZone nodes in `scene_root` for zenith singularity risk,
## horizontal azimuth discontinuity (camera reversal), and ceiling penetration.
static func audit_camera_zones(
	scene_root: Node3D,
	report: AuditReport,
	default_offset: Vector3 = DEFAULT_CAMERA_OFFSET,
	target_height: float = DEFAULT_TARGET_HEIGHT
) -> Dictionary:
	var zones: Array[Node3D] = []
	_collect_camera_zones(scene_root, zones)
	var evaluated := 0
	var max_azimuth_delta := 0.0

	for zone: Node3D in zones:
		evaluated += 1
		var offset_var: Variant = zone.get("camera_offset")
		if not (offset_var is Vector3):
			continue
		var zone_offset: Vector3 = offset_var
		var path_str := String(scene_root.get_path_to(zone))
		var ceiling_y := _estimate_overhead_slab_y(scene_root, zone.global_position)
		var zone_eval := CameraPrecisionMath.evaluate_zone_safety(
			zone.global_position.y,
			zone_offset,
			default_offset,
			ceiling_y,
			MIN_CEILING_CLEARANCE_M,
			MAX_SAFE_AZIMUTH_DELTA_DEG,
			target_height
		)
		var az_delta := float(zone_eval.get("azimuth_delta_deg", 0.0))
		if not is_nan(az_delta):
			max_azimuth_delta = maxf(max_azimuth_delta, az_delta)

		var zone_errors: PackedStringArray = zone_eval.get("errors", PackedStringArray())
		if not bool(zone_eval.get("ok", true)):
			for err_msg: String in zone_errors:
				var category := "camera_zone"
				if "ceiling" in err_msg:
					category = "camera_zone_ceiling"
				elif "azimuth" in err_msg:
					category = "camera_zone_azimuth"
				elif "collinear" in err_msg or "horizontal radius" in err_msg:
					category = "camera_zone_zenith"
				report.add_error(category, path_str, err_msg, zone_eval)

	return {
		"zone_count": evaluated,
		"max_azimuth_delta_deg": max_azimuth_delta,
	}


## Audits primary floor elevation and coordinate origin sanity for the scene.
static func audit_floor_elevation(scene_root: Node3D, report: AuditReport) -> Dictionary:
	var floor_bodies: Array[Dictionary] = []
	_collect_floor_candidates(scene_root, floor_bodies)
	var min_top_y := INF
	var max_top_y := -INF
	var primary_floor_name := ""
	var primary_top_y := 0.0
	var primary_center := Vector3.ZERO
	var largest_area := -1.0

	for entry: Dictionary in floor_bodies:
		var top_y := float(entry["top_y"])
		var area := float(entry["area"])
		min_top_y = minf(min_top_y, top_y)
		max_top_y = maxf(max_top_y, top_y)
		if area > largest_area:
			largest_area = area
			primary_floor_name = String(entry["name"])
			primary_top_y = top_y
			primary_center = entry["center"] as Vector3

	if floor_bodies.is_empty():
		return {
			"floor_count": 0,
			"primary_floor": "",
			"primary_top_y": 0.0,
		}

	if scene_root.name == "Gym":
		if absf(primary_top_y) > 0.02:
			report.add_error(
				"coordinate_origin",
				primary_floor_name,
				"Gym primary floor top Y is %.3f m; expected normalized Y = 0.000 m." % primary_top_y,
				{"top_y": primary_top_y, "center": primary_center}
			)
		if Vector2(primary_center.x, primary_center.z).length() > 1.0:
			report.add_error(
				"coordinate_origin",
				primary_floor_name,
				"Gym primary floor center %s is not normalized near world origin (0, 0)." % str(primary_center),
				{"center": primary_center}
			)

	return {
		"floor_count": floor_bodies.size(),
		"primary_floor": primary_floor_name,
		"primary_top_y": primary_top_y,
		"primary_center": primary_center,
		"min_top_y": min_top_y,
		"max_top_y": max_top_y,
	}


## Audits player-collidable StaticBody3D BoxShape3D pairs for deep solid overlap.
static func audit_box_overlaps(scene_root: Node3D, report: AuditReport) -> Dictionary:
	var boxes: Array[Dictionary] = []
	_collect_collidable_boxes(scene_root, boxes)
	var pair_count := 0
	var overlap_count := 0

	for i in range(boxes.size()):
		var box_a: Dictionary = boxes[i]
		var aabb_a: AABB = box_a["aabb"]
		for j in range(i + 1, boxes.size()):
			var box_b: Dictionary = boxes[j]
			if box_a["body"] == box_b["body"]:
				continue
			pair_count += 1
			var aabb_b: AABB = box_b["aabb"]
			if not aabb_a.intersects(aabb_b):
				continue
			var inter := aabb_a.intersection(aabb_b)
			if inter.size.x <= OVERLAP_EPSILON_M or inter.size.y <= OVERLAP_EPSILON_M or inter.size.z <= OVERLAP_EPSILON_M:
				continue
			var approx_vol := inter.size.x * inter.size.y * inter.size.z
			if approx_vol <= MIN_OVERLAP_VOLUME_M3:
				continue
			if not _obb_boxes_overlap(box_a, box_b):
				continue
			var seam_reason := _architectural_seam_reason(String(box_a["name"]), String(box_b["name"]))
			if not seam_reason.is_empty():
				report.add_warning(
					"architectural_seam",
					"%s x %s" % [String(box_a["name"]), String(box_b["name"])],
					"%s (AABB %.3f m^3)." % [seam_reason, approx_vol],
					{
						"body_a": String(box_a["name"]),
						"body_b": String(box_b["name"]),
						"aabb_volume_m3": approx_vol,
					}
				)
				continue
			overlap_count += 1
			report.add_error(
				"solid_overlap",
				"%s x %s" % [String(box_a["name"]), String(box_b["name"])],
				"Player-collidable solids overlap (AABB intersection %.3f m^3)." % approx_vol,
				{
					"body_a": String(box_a["name"]),
					"body_b": String(box_b["name"]),
					"aabb_volume_m3": approx_vol,
				}
			)

	return {
		"box_count": boxes.size(),
		"pairs_tested": pair_count,
		"overlap_count": overlap_count,
	}


## Audits Marker3D spawn points against player-collidable solids to confirm no
## spawn is buried inside solid geometry.
static func audit_spawn_and_exit_clearance(scene_root: Node3D, report: AuditReport) -> Dictionary:
	var boxes: Array[Dictionary] = []
	_collect_collidable_boxes(scene_root, boxes)
	var spawns: Array[Marker3D] = []
	_collect_spawn_markers(scene_root, spawns)
	var buried := 0

	for marker: Marker3D in spawns:
		var probe := marker.global_position + Vector3(0.0, 0.5, 0.0)
		for box_info: Dictionary in boxes:
			var aabb: AABB = box_info["aabb"]
			if aabb.grow(-0.10).has_point(probe):
				if _point_inside_obb(probe, box_info, 0.10):
					buried += 1
					report.add_error(
						"spawn_buried",
						String(scene_root.get_path_to(marker)),
						"Spawn marker '%s' torso probe %s lies inside solid '%s'."
						% [marker.name, str(probe), String(box_info["name"])],
						{"probe": probe, "solid": String(box_info["name"])}
					)
					break

	return {
		"spawn_count": spawns.size(),
		"buried_count": buried,
	}


## Audits synchronization between CameraRig.target_height and
## CameraOccluderFader.target_eye_height (issue #562).
static func audit_occluder_alignment(
	camera_rig: Node,
	occluder_fader: Node,
	report: AuditReport
) -> bool:
	if camera_rig == null or occluder_fader == null:
		report.add_error("occluder_alignment", "CameraRig/CameraOccluderFader", "Missing rig or fader node.")
		return false
	var rig_height := float(camera_rig.get("target_height"))
	var fader_height := float(occluder_fader.get("target_eye_height"))
	var delta := absf(rig_height - fader_height)
	if delta > 0.001:
		report.add_error(
			"occluder_alignment",
			"CameraOccluderFader",
			"target_eye_height (%.3f m) disagrees with CameraRig.target_height (%.3f m)."
			% [fader_height, rig_height],
			{"rig_height": rig_height, "fader_height": fader_height, "delta": delta}
		)
		return false
	return true


## Audits CameraRig focus composition and zenith safety invariants.
static func audit_camera_rig_invariants(camera_rig: Node, report: AuditReport) -> bool:
	if camera_rig == null:
		report.add_error("camera_rig", "<null>", "CameraRig is null.")
		return false
	var base_var: Variant = camera_rig.get("offset")
	if not (base_var is Vector3):
		report.add_error("camera_rig", camera_rig.name, "CameraRig has no Vector3 offset.")
		return false
	var base_offset: Vector3 = base_var
	var test_basis := CameraPrecisionMath.safe_look_at_basis(
		base_offset,
		Vector3(0.0, DEFAULT_TARGET_HEIGHT, 0.0)
	)
	if not CameraPrecisionMath.is_right_handed_orthonormal(test_basis):
		report.add_error(
			"camera_rig_basis",
			camera_rig.name,
			"CameraRig default look-at basis is not right-handed orthonormal (err=%.6f)."
			% CameraPrecisionMath.basis_orthonormality_error(test_basis)
		)
		return false
	return true


static func _collect_camera_zones(node: Node, out: Array[Node3D]) -> void:
	if node is Node3D and node.get_script() != null:
		var script_path := String((node.get_script() as Script).resource_path)
		if script_path.ends_with("camera_zone.gd"):
			out.append(node as Node3D)
	for child: Node in node.get_children():
		_collect_camera_zones(child, out)


static func _collect_spawn_markers(node: Node, out: Array[Marker3D]) -> void:
	if node is Marker3D:
		var parent := node.get_parent()
		if parent != null and parent.name == "Spawns":
			out.append(node as Marker3D)
	for child: Node in node.get_children():
		_collect_spawn_markers(child, out)


static func _collect_floor_candidates(node: Node, out: Array[Dictionary]) -> void:
	if node is StaticBody3D:
		var body := node as StaticBody3D
		if (body.collision_layer & PLAYER_COLLISION_MASK) != 0:
			var lower_name := body.name.to_lower()
			if "floor" in lower_name or "ground" in lower_name or "slab" in lower_name:
				for child: Node in body.get_children():
					if child is CollisionShape3D:
						var shape := (child as CollisionShape3D).shape
						if shape is BoxShape3D:
							var box := shape as BoxShape3D
							if box.size.y <= 0.6 and box.size.x >= 4.0 and box.size.z >= 4.0:
								var gpos := (child as CollisionShape3D).global_position
								out.append({
									"name": body.name,
									"top_y": gpos.y + box.size.y * 0.5,
									"center": gpos,
									"area": box.size.x * box.size.z,
								})
	for child: Node in node.get_children():
		_collect_floor_candidates(child, out)


static func _collect_collidable_boxes(node: Node, out: Array[Dictionary]) -> void:
	if node is StaticBody3D:
		var body := node as StaticBody3D
		if (body.collision_layer & PLAYER_COLLISION_MASK) != 0:
			for child: Node in body.get_children():
				if child is CollisionShape3D:
					var cs := child as CollisionShape3D
					if cs.disabled or not (cs.shape is BoxShape3D):
						continue
					var box := cs.shape as BoxShape3D
					var xform := cs.global_transform
					var half := box.size * 0.5
					var aabb := _world_aabb_of_obb(xform, half)
					out.append({
						"body": body,
						"name": body.name,
						"transform": xform,
						"half": half,
						"aabb": aabb,
					})
	for child: Node in node.get_children():
		_collect_collidable_boxes(child, out)


static func _estimate_overhead_slab_y(scene_root: Node3D, zone_pos: Vector3) -> float:
	var boxes: Array[Dictionary] = []
	_collect_collidable_boxes(scene_root, boxes)
	var nearest_ceiling_y := INF
	for box_info: Dictionary in boxes:
		var aabb: AABB = box_info["aabb"]
		if zone_pos.x < aabb.position.x or zone_pos.x > aabb.end.x:
			continue
		if zone_pos.z < aabb.position.z or zone_pos.z > aabb.end.z:
			continue
		var bottom_y := aabb.position.y
		if bottom_y > zone_pos.y + 1.5 and bottom_y < nearest_ceiling_y:
			nearest_ceiling_y = bottom_y
	return nearest_ceiling_y


static func _world_aabb_of_obb(xform: Transform3D, half: Vector3) -> AABB:
	var b := xform.basis
	var extent := Vector3(
		absf(b.x.x) * half.x + absf(b.y.x) * half.y + absf(b.z.x) * half.z,
		absf(b.x.y) * half.x + absf(b.y.y) * half.y + absf(b.z.y) * half.z,
		absf(b.x.z) * half.x + absf(b.y.z) * half.y + absf(b.z.z) * half.z
	)
	return AABB(xform.origin - extent, extent * 2.0)


static func _point_inside_obb(point: Vector3, box_info: Dictionary, margin: float) -> bool:
	var xform: Transform3D = box_info["transform"]
	var half: Vector3 = box_info["half"]
	var local_p := xform.affine_inverse() * point
	return (
		absf(local_p.x) < maxf(0.0, half.x - margin)
		and absf(local_p.y) < maxf(0.0, half.y - margin)
		and absf(local_p.z) < maxf(0.0, half.z - margin)
	)


static func _architectural_seam_reason(name_a: String, name_b: String) -> String:
	var a := name_a.to_lower()
	var b := name_b.to_lower()
	var is_ramp_a := "ramp" in a
	var is_ramp_b := "ramp" in b
	var is_ground_a := "ground" in a or "road" in a or "pavement" in a
	var is_ground_b := "ground" in b or "road" in b or "pavement" in b
	if (is_ramp_a and is_ground_b) or (is_ramp_b and is_ground_a):
		return "Walkable tilted ramp toe anchored into ground slab"
	var is_header_a := a == "header"
	var is_header_b := b == "header"
	var is_bay_a := a.begins_with("bay")
	var is_bay_b := b.begins_with("bay")
	if (is_header_a and is_bay_b) or (is_header_b and is_bay_a):
		return "Instanced doorway header framed into structural wall bay"
	return ""


static func _obb_boxes_overlap(box_a: Dictionary, box_b: Dictionary) -> bool:
	var xa: Transform3D = box_a["transform"]
	var xb: Transform3D = box_b["transform"]
	var ha: Vector3 = box_a["half"]
	var hb: Vector3 = box_b["half"]
	var axes_a: Array[Vector3] = [xa.basis.x.normalized(), xa.basis.y.normalized(), xa.basis.z.normalized()]
	var axes_b: Array[Vector3] = [xb.basis.x.normalized(), xb.basis.y.normalized(), xb.basis.z.normalized()]
	var delta := xb.origin - xa.origin

	var test_axes: Array[Vector3] = []
	for a: Vector3 in axes_a:
		test_axes.append(a)
	for b: Vector3 in axes_b:
		test_axes.append(b)
	for a: Vector3 in axes_a:
		for b: Vector3 in axes_b:
			var cross := a.cross(b)
			if cross.length_squared() > 1e-6:
				test_axes.append(cross.normalized())

	for axis: Vector3 in test_axes:
		var ra := (
			absf(axis.dot(axes_a[0])) * ha.x
			+ absf(axis.dot(axes_a[1])) * ha.y
			+ absf(axis.dot(axes_a[2])) * ha.z
		)
		var rb := (
			absf(axis.dot(axes_b[0])) * hb.x
			+ absf(axis.dot(axes_b[1])) * hb.y
			+ absf(axis.dot(axes_b[2])) * hb.z
		)
		var dist := absf(delta.dot(axis))
		if dist >= ra + rb - OVERLAP_EPSILON_M:
			return false
	return true
