class_name CameraRig
extends Node3D
## The camera as an object of its own, instead of a child of the player.
##
## The rig owns the camera, offset, telephoto field of view, roll, smooth follow damping
## (`CameraRigMotion`), wheel zoom and drag look-ahead pan. It follows the target's
## *position* (never rotation) once per physics frame, while `snap()` jumps immediately on
## boot, teleport and room transitions.
##
## A beat can borrow framing via `frame_point` / `release_frame`, and `CameraFocusDirector`
## drives composable `CameraShot` focus layers (plus 3D dialogue inserts) with critically
## damped springs. Movement axes (`planar_right` / `planar_forward`) always read the
## default framing so focus shots never turn controls.

## What the rig frames. The player, in the game scene.
@export var target_path: NodePath = ^"../Player"
## Where the camera sits, relative to the target, in world axes.
## Pulled back proportionally with the 37 deg telephoto lens to keep diorama scale.
@export var offset: Vector3 = Vector3(5.87, 11.04, 5.87)
## The one field of view in the project. Any other `fov` is a bug.
@export_range(24.0, 90.0, 1.0) var fov: float = 37.0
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
## How many times the roll has been taken over. A `settle_roll()` tween captures this and
## stops writing once it changes, which is how `set_roll()` and `clear_framing()` take the
## roll back from a glide that is still running - without killing the tween, because a
## killed tween never emits `finished` and the call awaiting it would hang.
var _roll_generation := 0
## Where a beat wants the view centred, and how far the view has moved there from the
## target (0 = on the target, the normal state; 1 = on the point).
var _frame_point := Vector3.ZERO
var _frame_weight := 0.0
## The newest glide's tween, or null once it has arrived or been cut. Older glides keep
## running to their own end so the call awaiting them is released, but they stop writing
## (`_frame_generation`), which is why a superseded glide cannot fight the new one.
var _frame_tween: Tween = null
var _frame_generation := 0
## Each layer holds a subject, shot, last look point and spring state. Inserts also keep
## their resolved anchor, optional bone binding and last eye offset, so a removed subject
## fades from the last pose instead of snapping to the interaction sphere.
var _focus_layers: Array[Dictionary] = []
var _active_zone: CameraZone = null
var _zone_from_offset: Vector3 = Vector3.ZERO
var _zone_to_offset: Vector3 = Vector3.ZERO
var _zone_weight: float = 1.0
var _zone_velocity: float = 0.0
var _zone_seconds: float = 0.65
var _zone_initialized: bool = false


func _ready() -> void:
	_sync_motion_config()
	_zone_from_offset = offset
	_zone_to_offset = offset
	_zone_weight = 1.0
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
	if _motion.handle_unhandled_input(
		event, _can_player_adjust_camera(), _can_player_adjust_camera(), planar_right(), planar_forward()
	):
		get_viewport().set_input_as_handled()


func _can_player_adjust_camera() -> bool:
	if _target == null or _frame_weight > 0.0 or get_focus_weight() > 0.05:
		return false
	if _target.has_method(&"is_control_enabled") and not bool(_target.call(&"is_control_enabled")):
		return false
	return true


## What the rig follows (the player in the game). Scenery that has no collider - and so
## is invisible to the occluder fader - can ask whose view it might be blocking.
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
	_apply_pose()


func _apply_pose() -> void:
	if _target == null or camera == null:
		return
	var anchor := _motion.follow_anchor if _motion.follow_initialized else _target.global_position
	var base_offset := _effective_offset()
	var lens := fov
	var aim := target_height
	var total := 0.0
	for layer: Dictionary in _focus_layers:
		total += float(layer["weight"])
	var free_weight := clampf(1.0 - maxf(minf(total, 1.0), _frame_weight), 0.0, 1.0)
	anchor += _motion.pan_offset * free_weight
	var effective_zoom := lerpf(_motion.zoom_scale, 1.0, minf(total, 1.0))
	var zoomed_offset := base_offset * effective_zoom
	var camera_offset := zoomed_offset
	if total > 0.0:
		# Cross-fading layers can briefly add up past 1; they then share the full move.
		var share := 1.0 / maxf(total, 1.0)
		var base_anchor := anchor
		for layer: Dictionary in _focus_layers:
			var weight := float(layer["weight"]) * share
			if weight <= 0.0:
				continue
			var shot := layer["shot"] as CameraShot
			var point := _focus_point(layer, base_anchor)
			var insert := layer.has("insert_anchor")
			var centre := point if insert else base_anchor.lerp(point, shot.subject_mix)
			var eye_offset: Vector3 = layer["insert_offset"] if insert else _shot_offset(shot)
			anchor += (centre - base_anchor) * weight
			camera_offset += (eye_offset - zoomed_offset) * weight
			lens += (shot.fov - fov) * weight
			if shot.look_height >= 0.0:
				aim += (shot.look_height - target_height) * weight
	if _frame_weight > 0.0:
		anchor = anchor.lerp(_frame_point, _frame_weight)
	global_position = anchor
	camera.position = camera_offset
	camera.fov = lens
	camera.look_at(anchor + Vector3(0.0, aim, 0.0), Vector3.UP)
	if not is_zero_approx(_roll_degrees):
		camera.rotate_object_local(Vector3(0.0, 0.0, 1.0), deg_to_rad(_roll_degrees))
	if is_inside_tree():
		get_tree().call_group(&"floor_cutaway", &"sync_cutaway")


func _physics_process(delta: float) -> void:
	# The body moves in its own `_physics_process`, which runs first because the rig
	# is a later sibling. Following here therefore reads this frame's position, not
	# the previous one, and the rendered frame is the one the player is standing in.
	_step_zone(delta)
	_step_focus(delta)
	if _target != null:
		_motion.step(_target.global_position, delta, _can_player_adjust_camera())
	_apply_pose()


## Roll in degrees around the view axis, used by the wake beat.
func set_roll(degrees: float) -> void:
	# Whoever sets the roll owns it: a settle still gliding towards the old angle must not
	# keep pushing the view back towards it, which is what left a doorway taken during a
	# staged fall visibly tilted for the rest of the minute.
	_roll_generation += 1
	_roll_degrees = degrees
	snap()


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
		# A roll somebody else took over mid-glide is not written again: the tween still
		# runs to its end (so this coroutine is released), it just stops being the owner.
		if generation != _roll_generation:
			return
		_roll_degrees = degrees
		snap()
	, _roll_degrees, 0.0, duration)
	await tween.finished


## Glides the view off the target until it is centred on `point` (a floor point; the
## usual `target_height` is added), over `duration` seconds. Awaitable. The target is
## still followed underneath, so the view comes back to wherever it is now.
func frame_point(point: Vector3, duration: float) -> void:
	_frame_point = point
	await _glide_frame(1.0, duration)


## Gives the view back to the target. Awaitable; 0 seconds is a cut.
func release_frame(duration: float) -> void:
	await _glide_frame(0.0, duration)


## 0 while the camera is on its target, 1 while a beat holds it on a point.
func get_frame_weight() -> float:
	return _frame_weight


## True while a glide between the target and a framed point is running (`frame_point` or
## `release_frame` still on its way). A framed point that has arrived reads false.
func is_frame_gliding() -> bool:
	return _frame_tween != null and _frame_tween.is_valid()


## Everything a room change owns, put back at once: the framed point, every focus layer
## and the roll, which are all shots taken in the room the player is leaving. `duration`
## is 0 for the cut a doorway deserves; a beat that is still inside the old room can ask
## for a glide. Callers holding the focus layers (`CameraFocusDirector`) clear their own
## record first; this only touches the rig's half.
func clear_framing(duration: float = 0.0) -> void:
	_focus_layers.clear()
	_motion.clear_pan()
	snap_zone()
	_roll_generation += 1
	_roll_degrees = 0.0
	await _glide_frame(0.0, duration)


func _glide_frame(weight: float, duration: float) -> void:
	# Superseding a glide is a generation bump, not a `Tween.kill()`. A killed tween never
	# emits `finished`, so the call awaiting the superseded glide - `ExitWatch`, a staged
	# fall, any beat that framed a point - would stay suspended for the rest of the
	# session, and a beat that never resumes never releases the player's lock. The old
	# tween is therefore left to finish on its own and merely stops writing.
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
	# Only the newest glide clears the handle; an older one finishing later must not hide
	# a glide that is still running.
	if _frame_tween == tween:
		_frame_tween = null


func _set_frame_weight(weight: float) -> void:
	_frame_weight = clampf(weight, 0.0, 1.0)
	snap()


## The horizontal axis the camera shows as "right" in the default framing, which is the
## axis player movement is expressed in (a focus swing does not turn it). Falls back to
## world axes when the rig has no camera, so a scene that instantiates the player without
## one still moves.
func planar_right() -> Vector3:
	if camera == null:
		return Vector3.RIGHT
	var right := _default_basis().x
	right.y = 0.0
	return right.normalized()


## The horizontal axis the camera shows as "forward" (away from the viewer), in the
## default framing.
func planar_forward() -> Vector3:
	if camera == null:
		return Vector3.FORWARD
	var forward := -_default_basis().z
	forward.y = 0.0
	return forward.normalized()


## The camera's orientation with no focus and no framed point: looking from `offset` at
## the eye, with the current roll.
func _default_basis() -> Basis:
	var active_offset := _effective_offset()
	var look := Vector3(0.0, target_height, 0.0) - active_offset
	var view := Basis.looking_at(look, Vector3.UP)
	if not is_zero_approx(_roll_degrees):
		view = view * Basis(Vector3(0.0, 0.0, 1.0), deg_to_rad(_roll_degrees))
	return global_basis * view


# --- Focus on important interactions ---------------------------------------------------


## Glides to a shot and cross-fades any other layers. A missing insert anchor leaves the
## current shot alone and returns false, so the director can use the ordinary framing.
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
	return true


## Resolve the bone once when the shot is requested, not by walking the model every tick.
## Its local aim is derived from the model-space rest point, so head axes don't have to be
## guessed in a shot resource and the point follows rotations as well as translations.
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


## Glides the view back to the default framing.
func release_focus() -> void:
	for layer: Dictionary in _focus_layers:
		layer["target"] = 0.0


## Back to the default framing at once (a location change: nothing to glide from).
func clear_focus() -> void:
	_focus_layers.clear()
	snap_zone()
	snap()


## Immediately matches the highest-priority `CameraZone` containing the target (no glide).
func snap_zone() -> void:
	if not _zone_initialized:
		_zone_initialized = true
	var best := _find_active_zone()
	var target_offset := best.camera_offset if best != null else offset
	_active_zone = best
	_zone_from_offset = target_offset
	_zone_to_offset = target_offset
	_zone_weight = 1.0
	_zone_velocity = 0.0


## The camera zone currently containing the target, or null when using default framing.
func get_active_zone() -> CameraZone:
	return _active_zone


## The active camera offset after blending with any `CameraZone` (before focus shots).
func get_effective_offset() -> Vector3:
	return _effective_offset()


func _effective_offset() -> Vector3:
	if not _zone_initialized:
		return offset
	if _active_zone == null and _zone_weight >= 1.0:
		return offset
	return CameraRigMotion.blend_offset(_zone_from_offset, _zone_to_offset, _zone_weight)


func _reset_zone() -> void:
	_active_zone = null
	_zone_from_offset = offset
	_zone_to_offset = offset
	_zone_weight = 1.0
	_zone_velocity = 0.0


func _find_active_zone() -> CameraZone:
	if _target == null or not is_inside_tree():
		return null
	var best: CameraZone = null
	var pos := _target.global_position
	for node: Node in get_tree().get_nodes_in_group(&"camera_zone"):
		var zone := node as CameraZone
		if zone == null or not zone.is_visible_in_tree():
			continue
		if not zone.contains_point(pos):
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
		if best != null:
			_zone_seconds = best.transition_seconds
		elif previous != null:
			_zone_seconds = previous.transition_seconds
		else:
			_zone_seconds = 0.65
		_active_zone = best
		_zone_weight = 0.0
		_zone_velocity = 0.0
	elif _active_zone == null:
		_zone_to_offset = offset
	if _zone_weight < 1.0 and delta > 0.0:
		var stepped := CameraRigMotion.smooth_damp(_zone_weight, 1.0, _zone_velocity, _zone_seconds, delta)
		_zone_weight = stepped.x
		_zone_velocity = stepped.y


## How far the view is in a focus: 0 = the default framing, 1 = fully in a shot.
func get_focus_weight() -> float:
	var total := 0.0
	for layer: Dictionary in _focus_layers:
		total += float(layer["weight"])
	return minf(total, 1.0)


## The subject the view is gliding to or holding (null while none, or while releasing).
func get_focus_subject() -> Node3D:
	for layer: Dictionary in _focus_layers:
		if float(layer["target"]) > 0.0 and _has_live_subject(layer):
			return layer["subject"] as Node3D
	return null


## The authored backdrop of the insert being approached or held. It is allowed to
## occlude the followed body in this composition, but it is still solid to movement and LOS.
func get_insert_backdrop() -> Node3D:
	for layer: Dictionary in _focus_layers:
		var backdrop: Variant = layer.get("insert_backdrop")
		if float(layer["target"]) > 0.0 and is_instance_valid(backdrop) \
				and backdrop.is_inside_tree() and _has_live_subject(layer):
			return backdrop as Node3D
	return null


## The lens the camera is drawing with right now (`fov` unless a shot narrows it).
func get_effective_fov() -> float:
	return camera.fov if camera != null else fov


func _step_focus(delta: float) -> void:
	if _focus_layers.is_empty() or delta <= 0.0:
		return
	var kept: Array[Dictionary] = []
	for layer: Dictionary in _focus_layers:
		var shot := layer["shot"] as CameraShot
		if not _has_live_subject(layer):
			# A detached or freed subject fades from the last point in its old room.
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


## A regular shot rests on the player's floor. An insert aims at its full 3D point.
## Remember the pose so a released or detached subject can glide back without a jump.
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
	# Both wide shots and inserts give snap() a centre and an eye offset. Evade the
	# normal eye-height lift here so the lens really looks at the local aim point.
	var height := Vector3.UP * target_height
	layer["point"] = aim - height
	layer["insert_offset"] = anchor.global_basis.orthonormalized() * shot.insert_eye_offset + height


## The camera's offset from the view centre under a shot.
func _shot_offset(shot: CameraShot) -> Vector3:
	var swung := offset.rotated(Vector3.UP, deg_to_rad(shot.yaw_degrees)) * shot.distance_scale
	swung.y *= shot.height_scale
	return swung
