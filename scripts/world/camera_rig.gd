class_name CameraRig
extends Node3D
## The camera as an object of its own, instead of a child of the player.
##
## The rig owns the camera, offset, telephoto field of view, roll, scene `CameraZone`
## blends (offset + optional `fov_override`), `CameraShot` focus layers (plus 3D dialogue
## inserts), and `frame_point` glides. Player-facing camera feel (smooth follow damping,
## deadzone, wheel zoom and look-ahead drag pan) is delegated to `CameraRigMotion`.
##
## Movement axes (`planar_right` / `planar_forward`) always read the default framing so
## focus shots never turn controls.

## What the rig frames. The player, in the game scene.
@export var target_path: NodePath = ^"../Player"
## Where the camera sits, relative to the target, in world axes.
## Pulled back proportionally with the 48 deg telephoto lens to keep diorama scale and clear interior sightlines.
@export var offset: Vector3 = Vector3(4.32, 7.94, 4.32)
## The one field of view in the project. Any other `fov` is a bug.
@export_range(24.0, 90.0, 1.0) var fov: float = 48.0
## Height above the target's origin the camera looks at.
@export var target_height: float = 0.9

@export_group("Feel")
## Seconds for follow damping to close ~95% of a step (0 disables damping).
@export_range(0.0, 1.0, 0.02) var follow_smooth_seconds: float = 0.28
## Horizontal deadzone radius (metres) around the current anchor for idle micro-nudges.
@export_range(0.0, 0.5, 0.01) var follow_deadzone_radius: float = 0.12
## Minimum and maximum distance multipliers for mouse-wheel zoom.
@export_range(0.5, 1.0, 0.02) var zoom_min: float = 0.72
@export_range(1.0, 2.0, 0.02) var zoom_max: float = 1.32
## Maximum horizontal look-ahead pan radius (metres) on the XZ plane.
@export_range(0.0, 6.0, 0.1) var max_pan_radius: float = 2.8

@onready var camera: Camera3D = %Camera3D

var _target: Node3D = null
var _motion := CameraRigMotion.new()
var _roll_degrees: float = 0.0
var _roll_generation := 0
var _frame_point := Vector3.ZERO
var _frame_weight := 0.0
var _frame_tween: Tween = null
var _frame_generation := 0
var _focus_layers: Array[Dictionary] = []
var _active_zone: CameraZone = null
var _zone_from_offset: Vector3 = Vector3.ZERO
var _zone_to_offset: Vector3 = Vector3.ZERO
var _zone_from_fov: float = 48.0
var _zone_to_fov: float = 48.0
var _zone_weight: float = 1.0
var _zone_velocity: float = 0.0
var _zone_seconds: float = 0.65
var _zone_initialized: bool = false


func _ready() -> void:
	_sync_motion_config()
	_reset_zone()
	_zone_initialized = true
	_target = get_node_or_null(target_path) as Node3D
	if _target == null:
		push_error("CameraRig: target_path '%s' did not resolve." % target_path)
	if camera == null:
		push_error("CameraRig: no Camera3D child; the rig cannot frame anything.")
		return
	snap()


func _sync_motion_config() -> void:
	_motion.follow_smooth_seconds = follow_smooth_seconds
	_motion.follow_deadzone_radius = follow_deadzone_radius
	_motion.zoom_min = zoom_min
	_motion.zoom_max = zoom_max
	_motion.max_pan_radius = max_pan_radius


func _notification(what: int) -> void:
	if what in [NOTIFICATION_APPLICATION_FOCUS_OUT, NOTIFICATION_APPLICATION_PAUSED, NOTIFICATION_PAUSED]:
		_motion.end_pan()


func _unhandled_input(event: InputEvent) -> void:
	if _target == null or camera == null:
		return
	var allowed := _can_player_adjust_camera()
	if _motion.handle_unhandled_input(event, allowed, allowed, planar_right(), planar_forward()):
		get_viewport().set_input_as_handled()


func _can_player_adjust_camera() -> bool:
	if _target == null or _frame_weight > 0.0 or get_focus_weight() > 0.05:
		return false
	if _target.has_method(&"is_control_enabled") and not bool(_target.call(&"is_control_enabled")):
		return false
	return true


## What the rig follows (the player in the game).
func get_target() -> Node3D:
	return _target


func get_zoom_scale() -> float:
	return _motion.zoom_scale


func get_zoom_target() -> float:
	return _motion.zoom_target


func set_zoom_scale(scale: float, immediate: bool = false) -> void:
	_motion.set_zoom(scale, immediate)
	if immediate:
		_apply_pose()


func get_pan_offset() -> Vector3:
	return _motion.pan_offset


func is_panning() -> bool:
	return _motion.pan_dragging


## Puts the rig on the target immediately (boot, teleport, room change) and clears any
## active look-ahead pan so the camera never spends a frame behind a wall the player left.
func snap() -> void:
	if _target == null or camera == null:
		return
	_motion.snap(_target.global_position, true)
	snap_zone()
	_apply_pose()


func _apply_pose() -> void:
	if _target == null or camera == null:
		return
	var anchor := _motion.follow_anchor if _motion.follow_initialized else _target.global_position
	var base_offset := _effective_offset()
	var base_fov := _effective_fov()
	var total := 0.0
	for layer: Dictionary in _focus_layers:
		total += float(layer["weight"])
	var free_weight := clampf(1.0 - maxf(minf(total, 1.0), _frame_weight), 0.0, 1.0)
	anchor += _motion.pan_offset * free_weight
	var effective_zoom := lerpf(_motion.zoom_scale, 1.0, minf(total, 1.0))
	var zoomed_offset := base_offset * effective_zoom
	var resolved_layers: Array[Dictionary] = []
	for layer: Dictionary in _focus_layers:
		var weight := float(layer["weight"])
		if weight <= 0.0:
			continue
		var shot := layer["shot"] as CameraShot
		var point := _focus_point(layer, anchor)
		var insert := layer.has("insert_anchor")
		var centre := point if insert else anchor.lerp(point, shot.subject_mix)
		var eye_offset: Vector3 = layer["insert_offset"] if insert else _shot_offset(shot, base_offset)
		resolved_layers.append({
			"weight": weight,
			"centre": centre,
			"eye_offset": eye_offset,
			"fov": shot.fov,
			"look_height": shot.look_height,
		})
	var composed := CameraPrecisionMath.compose_focus_layers(
		anchor, zoomed_offset, base_fov, target_height, resolved_layers
	)
	anchor = composed["anchor"]
	var camera_offset: Vector3 = composed["camera_offset"]
	var lens := float(composed["fov"])
	var aim := float(composed["aim"])
	if _frame_weight > 0.0:
		anchor = anchor.lerp(_frame_point, _frame_weight)
	global_position = anchor
	camera.position = camera_offset
	camera.fov = lens
	CameraPrecisionMath.apply_safe_look_at(camera, anchor + Vector3(0.0, aim, 0.0), Vector3.UP)
	if not is_zero_approx(_roll_degrees):
		camera.rotate_object_local(Vector3(0.0, 0.0, 1.0), deg_to_rad(_roll_degrees))
	if is_inside_tree():
		get_tree().call_group(&"floor_cutaway", &"sync_cutaway")


func _physics_process(delta: float) -> void:
	_sync_motion_config()
	_step_zone(delta)
	_step_focus(delta)
	if _target != null:
		_motion.step(_target.global_position, delta, _can_player_adjust_camera())
	_apply_pose()


## Roll in degrees around the view axis, used by the wake beat.
func set_roll(degrees: float) -> void:
	_roll_generation += 1
	_roll_degrees = degrees
	_apply_pose()


func get_roll() -> float:
	return _roll_degrees


## Unwinds the roll over `duration` seconds.
func settle_roll(duration: float) -> void:
	if duration <= 0.0 or is_zero_approx(_roll_degrees) or not is_inside_tree():
		set_roll(0.0)
		return
	_roll_generation += 1
	var generation := _roll_generation
	var tween := create_tween()
	tween.tween_method(func(degrees: float) -> void:
		if generation != _roll_generation:
			return
		_roll_degrees = degrees
		_apply_pose()
	, _roll_degrees, 0.0, duration)
	await tween.finished


## Glides the view off the target until it is centred on `point`, over `duration` seconds.
func frame_point(point: Vector3, duration: float) -> void:
	_frame_point = point
	_motion.end_pan()
	await _glide_frame(1.0, duration)


## Gives the view back to the target. Awaitable; 0 seconds is a cut.
func release_frame(duration: float) -> void:
	await _glide_frame(0.0, duration)


func get_frame_weight() -> float:
	return _frame_weight


func is_frame_gliding() -> bool:
	return _frame_tween != null and _frame_tween.is_valid()


## Resets framed point, focus layers, roll, pan and active zone on a room change.
func clear_framing(duration: float = 0.0) -> void:
	_focus_layers.clear()
	_motion.clear_pan()
	snap_zone()
	_roll_generation += 1
	_roll_degrees = 0.0
	await _glide_frame(0.0, duration)


func _glide_frame(weight: float, duration: float) -> void:
	_frame_generation += 1
	var generation := _frame_generation
	if duration <= 0.0 or not is_inside_tree():
		_frame_tween = null
		_set_frame_weight(weight)
		return
	var tween := create_tween()
	_frame_tween = tween
	tween.set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_IN_OUT)
	tween.tween_method(func(value: float) -> void:
		if generation != _frame_generation:
			return
		_set_frame_weight(value)
	, _frame_weight, weight, duration)
	await tween.finished
	if _frame_tween == tween:
		_frame_tween = null


func _set_frame_weight(weight: float) -> void:
	_frame_weight = clampf(weight, 0.0, 1.0)
	_apply_pose()


func planar_right() -> Vector3:
	if camera == null:
		return Vector3.RIGHT
	return CameraPrecisionMath.planar_axes_from_basis(_default_basis())["right"]


func planar_forward() -> Vector3:
	if camera == null:
		return Vector3.FORWARD
	return CameraPrecisionMath.planar_axes_from_basis(_default_basis())["forward"]


## Current horizontal look azimuth in degrees [0, 360) for the active effective offset.
func get_look_azimuth_degrees() -> float:
	return CameraPrecisionMath.look_azimuth_degrees(_effective_offset())


## The camera's orientation with no focus and no framed point: looking from `offset` at
## the eye, with the current roll. Uses `CameraPrecisionMath.safe_look_at_basis` to guard
## against vertical collinearity / zenith singularities (issue #562).
func _default_basis() -> Basis:
	var active_offset := _effective_offset()
	var view := CameraPrecisionMath.safe_look_at_basis(
		active_offset, Vector3(0.0, target_height, 0.0), Vector3.UP
	)
	if not is_zero_approx(_roll_degrees):
		view = view * Basis(Vector3(0.0, 0.0, 1.0), deg_to_rad(_roll_degrees))
	return global_basis * view


# --- Focus on important interactions ---------------------------------------------------


func focus_on(subject: Node3D, shot: CameraShot) -> bool:
	if not is_instance_valid(subject) or shot == null:
		release_focus()
		return false
	if not subject.is_inside_tree():
		return false
	var requested: Dictionary = {}
	for layer: Dictionary in _focus_layers:
		if layer["subject"] == subject and layer["shot"] == shot and _has_live_subject(layer):
			requested = layer
			break
	if requested.is_empty():
		requested = {"subject": subject, "shot": shot, "point": subject.global_position,
			"weight": 0.0, "velocity": 0.0, "target": 1.0}
		if not shot.insert_anchor_path.is_empty() and not _bind_insert(requested, subject, shot):
			push_warning("CameraRig: could not bind insert '%s' on '%s'." % [shot.resource_path, subject.name])
			return false
		_focus_layers.append(requested)
	for layer: Dictionary in _focus_layers:
		layer["target"] = 1.0 if is_same(layer, requested) else 0.0
	_motion.end_pan()
	return true


func _bind_insert(layer: Dictionary, subject: Node3D, shot: CameraShot) -> bool:
	var anchor := subject.get_node_or_null(shot.insert_anchor_path) as Node3D
	if anchor == null or not anchor.is_visible_in_tree() or shot.insert_eye_offset.length() <= 0.08:
		return false
	layer["insert_anchor"] = anchor
	if not shot.insert_backdrop_path.is_empty():
		layer["insert_backdrop"] = subject.get_node_or_null(shot.insert_backdrop_path) as Node3D
	if not shot.insert_bone.is_empty():
		var skeletons := CharacterAnimation.skeletons_in(anchor)
		if skeletons.size() != 1:
			return false
		var skeleton := skeletons[0]
		var bone := skeleton.find_bone(shot.insert_bone)
		if bone < 0:
			return false
		layer["insert_skeleton"] = skeleton
		layer["insert_bone"] = bone
		var rest_point := skeleton.to_local(anchor.to_global(shot.insert_aim))
		layer["insert_rest_point"] = skeleton.get_bone_global_rest(bone).affine_inverse() * rest_point
	_sample_insert(layer, shot)
	return true


func release_focus() -> void:
	for layer: Dictionary in _focus_layers:
		layer["target"] = 0.0


func clear_focus() -> void:
	_focus_layers.clear()
	_motion.clear_pan()
	snap_zone()
	snap()


# --- Camera zones ----------------------------------------------------------------------


func snap_zone() -> void:
	_zone_initialized = true
	var best := _find_active_zone()
	var target_offset := best.camera_offset if best != null else offset
	var target_fov := best.effective_fov(fov) if best != null else fov
	_active_zone = best
	_zone_from_offset = target_offset
	_zone_to_offset = target_offset
	_zone_from_fov = target_fov
	_zone_to_fov = target_fov
	_zone_weight = 1.0
	_zone_velocity = 0.0


func get_active_zone() -> CameraZone:
	return _active_zone


func get_effective_offset() -> Vector3:
	return _effective_offset()


func _effective_offset() -> Vector3:
	if not _zone_initialized or (_active_zone == null and _zone_weight >= 1.0):
		return offset
	return _blend_offset(_zone_from_offset, _zone_to_offset, _zone_weight)


func _effective_fov() -> float:
	if not _zone_initialized or (_active_zone == null and _zone_weight >= 1.0):
		return fov
	return lerpf(_zone_from_fov, _zone_to_fov, _zone_weight)


static func _blend_offset(from_offset: Vector3, to_offset: Vector3, weight: float) -> Vector3:
	return CameraPrecisionMath.blend_offset_cylindrical(from_offset, to_offset, weight)
func _reset_zone() -> void:
	_active_zone = null
	_zone_from_offset = offset
	_zone_to_offset = offset
	_zone_from_fov = fov
	_zone_to_fov = fov
	_zone_weight = 1.0
	_zone_velocity = 0.0


func _find_active_zone() -> CameraZone:
	if _target == null or not is_inside_tree():
		return null
	var best: CameraZone = null
	var pos := _target.global_position
	for node: Node in get_tree().get_nodes_in_group(&"camera_zone"):
		var zone := node as CameraZone
		if zone == null or not zone.is_visible_in_tree() or not zone.contains_point(pos):
			continue
		if best == null or zone.priority > best.priority:
			best = zone
	return best


func _step_zone(delta: float) -> void:
	if _target == null or not is_inside_tree():
		return
	if not _zone_initialized:
		_reset_zone()
		_zone_initialized = true
	var best := _find_active_zone()
	if best != _active_zone:
		var previous := _active_zone
		_zone_from_offset = _effective_offset()
		_zone_to_offset = best.camera_offset if best != null else offset
		_zone_from_fov = _effective_fov()
		_zone_to_fov = best.effective_fov(fov) if best != null else fov
		_zone_seconds = best.transition_seconds if best != null else (
			previous.transition_seconds if previous != null else 0.65
		)
		_active_zone = best
		_zone_weight = 0.0
		_zone_velocity = 0.0
	elif _active_zone == null:
		_zone_to_offset = offset
		_zone_to_fov = fov
	if _zone_weight < 1.0 and delta > 0.0:
		var stepped := CameraRigMotion.smooth_damp(_zone_weight, 1.0, _zone_velocity, _zone_seconds, delta)
		_zone_weight = stepped.x
		_zone_velocity = stepped.y


func get_focus_weight() -> float:
	var total := 0.0
	for layer: Dictionary in _focus_layers:
		total += float(layer["weight"])
	return minf(total, 1.0)


func get_focus_subject() -> Node3D:
	for layer: Dictionary in _focus_layers:
		if float(layer["target"]) > 0.0 and _has_live_subject(layer):
			return layer["subject"] as Node3D
	return null


func get_insert_backdrop() -> Node3D:
	for layer: Dictionary in _focus_layers:
		var backdrop: Variant = layer.get("insert_backdrop")
		if float(layer["target"]) > 0.0 and is_instance_valid(backdrop) \
				and backdrop.is_inside_tree() and _has_live_subject(layer):
			return backdrop as Node3D
	return null


func get_effective_fov() -> float:
	return camera.fov if camera != null else _effective_fov()


func _step_focus(delta: float) -> void:
	if _focus_layers.is_empty() or delta <= 0.0:
		return
	var kept: Array[Dictionary] = []
	for layer: Dictionary in _focus_layers:
		var shot := layer["shot"] as CameraShot
		if not _has_live_subject(layer):
			layer["target"] = 0.0
		var target := float(layer["target"])
		var seconds := shot.glide_seconds if target > 0.0 else shot.release_seconds
		var stepped := CameraRigMotion.smooth_damp(float(layer["weight"]), target, float(layer["velocity"]), seconds, delta)
		layer["weight"] = stepped.x
		layer["velocity"] = stepped.y
		if target > 0.0 or stepped.x > 0.0:
			kept.append(layer)
	_focus_layers = kept


func _has_live_subject(layer: Dictionary) -> bool:
	if not is_instance_valid(layer["subject"]) or not layer["subject"].is_inside_tree():
		return false
	if layer.has("insert_anchor"):
		if not is_instance_valid(layer["insert_anchor"]) or not layer["insert_anchor"].is_visible_in_tree():
			return false
		if layer.has("insert_skeleton"):
			return is_instance_valid(layer["insert_skeleton"]) and layer["insert_skeleton"].is_inside_tree()
	return true


func _focus_point(layer: Dictionary, base_anchor: Vector3) -> Vector3:
	var shot := layer["shot"] as CameraShot
	if layer.has("insert_anchor"):
		if _has_live_subject(layer):
			_sample_insert(layer, shot)
		return layer["point"]
	if _has_live_subject(layer):
		var subject := layer["subject"] as Node3D
		layer["point"] = subject.global_position + shot.look_offset
	var point: Vector3 = layer["point"]
	point.y = base_anchor.y
	return point


func _sample_insert(layer: Dictionary, shot: CameraShot) -> void:
	var anchor := layer["insert_anchor"] as Node3D
	var aim := anchor.to_global(shot.insert_aim)
	if layer.has("insert_skeleton"):
		var skeleton := layer["insert_skeleton"] as Skeleton3D
		var pose := skeleton.get_bone_global_pose(layer["insert_bone"])
		aim = skeleton.to_global(pose * layer["insert_rest_point"])
	var height := Vector3.UP * target_height
	layer["point"] = aim - height
	layer["insert_offset"] = anchor.global_basis.orthonormalized() * shot.insert_eye_offset + height


## The camera's offset from the view centre under a shot, relative to the active base
## offset (including any active `CameraZone` blend) rather than the static default `offset`
## (issue #558).
func _shot_offset(shot: CameraShot, base_offset: Vector3 = Vector3.INF) -> Vector3:
	var anchor_offset := _effective_offset() if base_offset == Vector3.INF else base_offset
	return CameraPrecisionMath.compose_shot_offset(
		anchor_offset, shot.yaw_degrees, shot.distance_scale, shot.height_scale
	)
