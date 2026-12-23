class_name PlayerSeatHandler
extends RefCounted
## Encapsulates PlayerController's seated wake pose, sit-down, and stand-up transitions
## so PlayerController stays focused on locomotion and input.

const SeatMotion = preload("res://scripts/actors/player/classroom_seat_motion.gd")

var _player: PlayerController = null
var wake_seated: bool = false
var getting_up: bool = false
var sitting_down: bool = false
var _get_up_elapsed: float = 0.0
var _get_up_tilt: float = 0.0
var _get_up_height: float = 0.0
var _get_up_animated: bool = false
var _sit_elapsed: float = 0.0
var _seat_motion: SeatMotion = null


func _init(player: PlayerController) -> void:
	_player = player


func is_seat_transition_active() -> bool:
	return getting_up or sitting_down


func set_wake_pose(amount: float) -> void:
	if _player.visual == null:
		return
	var clamped := clampf(amount, 0.0, 1.0)
	if clamped < PlayerController.SEATED_WAKE_POSE:
		abandon_seat_transition()
	var seated := clamped >= PlayerController.SEATED_WAKE_POSE
	set_wake_seated(seated)
	if seated and _seat_motion == null:
		attach_wake_seat()
	if _seat_motion != null:
		var slump := inverse_lerp(PlayerController.SEATED_WAKE_POSE, 1.0, clamped)
		_seat_motion.set_seated_pivot(deg_to_rad(_player.wake_tilt_degrees) * slump)
	else:
		_player.visual.rotation_degrees.x = _player.wake_tilt_degrees * clamped
		_player.visual.position = Vector3.UP * (
			PlayerController.STANDING_HIP_HEIGHT
			- PlayerController.SEATED_HIP_DROP * clampf(clamped / PlayerController.SEATED_WAKE_POSE, 0.0, 1.0)
		)


func settle_wake_seated_pose(duration: float) -> Tween:
	if _player.visual == null:
		return null
	set_wake_seated(true)
	if _seat_motion == null:
		attach_wake_seat()
	if _seat_motion == null:
		_player.visual.position.y = PlayerController.STANDING_HIP_HEIGHT - PlayerController.SEATED_HIP_DROP
	var target_tilt := 0.0 if _seat_motion != null else _player.wake_tilt_degrees * PlayerController.SEATED_WAKE_POSE
	if duration <= 0.0:
		_player.visual.rotation_degrees.x = target_tilt
		return null
	var tween := _player.create_tween().set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_IN_OUT)
	tween.tween_property(_player.visual, "rotation_degrees:x", target_tilt, duration)
	return tween


func attach_wake_seat() -> void:
	var animator: CharacterVisualAnimation = _player.get_character_animator()
	if _player.visual == null or animator == null:
		return
	for node in _player.get_tree().get_nodes_in_group(PlayerController.SEATED_CHAIR_GROUP):
		var chair := node as PushableChair
		if chair == null or not chair.is_seatable() or chair.is_pushed_back():
			continue
		if _player.global_position.distance_to(chair.home_mark()) > 0.12:
			continue
		_seat_motion = SeatMotion.new(chair, _player.visual, animator, PlayerController.STANDING_HIP_HEIGHT)
		_player.face_toward(-chair.global_basis.z)
		var tilt := maxf(0.0, _player.visual.rotation_degrees.x * 2.0 - _player.wake_tilt_degrees)
		_seat_motion.set_seated_pivot(deg_to_rad(tilt))
		return


func plant_seated_feet() -> void:
	if wake_seated and not is_seat_transition_active() and _seat_motion != null \
			and is_instance_valid(_seat_motion.chair):
		_seat_motion.plant_seated()


func sit_down(chair: PushableChair) -> bool:
	var animator: CharacterVisualAnimation = _player.get_character_animator()
	if wake_seated or is_seat_transition_active() or _player.visual == null or animator == null:
		return false
	if chair == null or not chair.is_seatable() or _player.global_position.distance_to(chair.home_mark()) > 0.025:
		return false
	if _player.get_facing_direction().dot(-chair.global_basis.z) < 0.995:
		return false
	sitting_down = true
	_sit_elapsed = 0.0
	_seat_motion = SeatMotion.new(chair, _player.visual, animator, PlayerController.STANDING_HIP_HEIGHT)
	_seat_motion.start()
	_seat_motion.sample_sit(0.0)
	return true


func update_sit_down(delta: float) -> void:
	_sit_elapsed += delta
	var progress := clampf(_sit_elapsed / SeatMotion.SIT_SECONDS, 0.0, 1.0)
	_seat_motion.sample_sit(progress)
	if progress >= 1.0:
		_seat_motion.chair.snap_home()
		set_wake_seated(true)
		sitting_down = false
		_player.get_character_animator().release_sampled_action()


func begin_get_up_from_seat() -> void:
	if not wake_seated or is_seat_transition_active():
		return
	getting_up = true
	_get_up_elapsed = 0.0
	_get_up_tilt = _player.visual.rotation.x if _player.visual != null else 0.0
	_get_up_height = _player.visual.position.y if _player.visual != null else PlayerController.STANDING_HIP_HEIGHT
	var animator: CharacterVisualAnimation = _player.get_character_animator()
	if _seat_motion != null:
		_seat_motion.start()
		_seat_motion.sample_stand(0.0)
		set_wake_seated(false)
	else:
		set_wake_seated(false)
		_get_up_animated = animator != null and animator.play_action("get_up", PlayerController.WAKE_GET_UP_SECONDS)


func update_get_up_pose(delta: float) -> void:
	_get_up_elapsed += delta
	var animator: CharacterVisualAnimation = _player.get_character_animator()
	if _seat_motion != null:
		var progress := clampf(_get_up_elapsed / SeatMotion.STAND_SECONDS, 0.0, 1.0)
		_seat_motion.sample_stand(progress)
		if progress >= 1.0:
			_seat_motion.chair.snap_back()
			_seat_motion = null
			finish_get_up()
			animator.release_sampled_action()
		return
	var progress := clampf(_get_up_elapsed / PlayerController.WAKE_GET_UP_SECONDS, 0.0, 1.0)
	if _get_up_animated and animator != null:
		progress = animator.get_action_progress()
	if _player.visual != null:
		var weight := 0.5 - cos(PI * progress) * 0.5
		_player.visual.rotation.x = lerpf(_get_up_tilt, 0.0, weight)
		_player.visual.position.y = lerpf(
			_get_up_height, PlayerController.STANDING_HIP_HEIGHT, hip_rise_weight(progress)
		)
	if progress >= 1.0:
		finish_get_up()


static func hip_rise_weight(progress: float) -> float:
	var keys := PlayerController.HIP_RISE_KEYS
	for index in range(keys.size() - 1):
		var a := keys[index]
		var b := keys[index + 1]
		if progress <= b.x:
			return lerpf(a.y, b.y, smoothstep(a.x, b.x, progress))
	return 1.0


func on_get_up_action_finished(clip_name: StringName) -> void:
	if getting_up and clip_name == &"get_up":
		finish_get_up()


func finish_get_up() -> void:
	if _player.visual != null:
		_player.visual.rotation.x = 0.0
		_player.visual.position = Vector3.UP * PlayerController.STANDING_HIP_HEIGHT
	getting_up = false
	_get_up_animated = false


func abandon_seat_transition() -> void:
	var animator: CharacterVisualAnimation = _player.get_character_animator()
	if _seat_motion != null:
		var chair := _seat_motion.chair
		if is_instance_valid(chair) and is_seat_transition_active():
			if chair.is_pushed_back():
				chair.snap_back()
			else:
				chair.snap_home()
		_seat_motion = null
		set_wake_seated(false)
		if animator != null:
			animator.release_sampled_action()
		finish_get_up()
	elif is_seat_transition_active():
		finish_get_up()
	sitting_down = false


func set_wake_seated(seated: bool) -> void:
	if seated == wake_seated:
		return
	wake_seated = seated
	var animator: CharacterVisualAnimation = _player.get_character_animator()
	if animator != null:
		animator.set_seated(seated)
	elif _player.visual != null:
		for child in _player.visual.get_children():
			if child.has_method("set_seated"):
				child.call("set_seated", seated)
				break
