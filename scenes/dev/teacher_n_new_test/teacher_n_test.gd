extends Node3D

## Isolation acceptance test for the new (ComfyUI-generated, Blender-rigged) Teacher N.
## Verifies 29-bone skeleton, 4 blend shapes, CharacterAnimation.bind() canonical clips,
## all 9 native animations (including morph tracks), measured bone displacements, and renders.

const CA = preload("res://scripts/actors/character_animation.gd")
var shot_dir := "user://teacher_n_new_test_shots"

const EXPECTED_BONES: Array[StringName] = [
	&"Root", &"Pelvis", &"Spine", &"Spine_01", &"Spine_02", &"Chest",
	&"Clavicle_L", &"UpperArm_L", &"Forearm_L", &"Hand_L", &"Fingers_L",
	&"Clavicle_R", &"UpperArm_R", &"Forearm_R", &"Hand_R", &"Fingers_R",
	&"Neck", &"Head", &"Eye_L", &"Eye_R", &"Jaw",
	&"Thigh_L", &"Shin_L", &"Foot_L", &"Toe_L",
	&"Thigh_R", &"Shin_R", &"Foot_R", &"Toe_R",
]
const REQUIRED_NATIVE: Array[StringName] = [
	&"TN_Idle_Breathing", &"TN_Walk", &"TN_Jog", &"TN_Sit_Idle", &"TN_Stand_Up",
	&"TN_Talk_Gesture", &"TN_Turn_Beat", &"TN_Blink", &"TN_Talk_Mouth",
]
const REQUIRED_CANONICAL: Array[StringName] = [
	&"char/idle", &"char/walk", &"char/jog", &"char/sit_idle", &"char/get_up", &"char/talk",
]
const REQUIRED_BLENDSHAPES: Array[StringName] = [&"Blink_L", &"Blink_R", &"Brow_Raise", &"Mouth_Open"]

const MIN_WALK_MOVE_M := 0.05
const MIN_SIT_MOVE_M := 0.20

var _cam: Camera3D
var _skel: Skeleton3D
var _native: AnimationPlayer
var _model: Node3D
var _failures: Array[String] = []


func _check(cond: bool, label: String) -> bool:
	if cond:
		print("TNCHECK PASS ", label)
	else:
		_failures.append(label)
		print("TNCHECK FAIL ", label)
	return cond


func _finish() -> void:
	if _failures.is_empty():
		print("PASS: teacher_n_new_imported")
		print("TNTEST_DONE")
		get_tree().quit(0)
	else:
		for f in _failures:
			print("TEST FAILURE: ", f)
		print("TNTEST_FAILED count=", _failures.size())
		get_tree().quit(1)


func _find(node: Node, type_name: String) -> Node:
	if node.is_class(type_name):
		return node
	for c in node.get_children():
		var r = _find(c, type_name)
		if r:
			return r
	return null


func _shot(name: String) -> bool:
	await get_tree().process_frame
	await get_tree().process_frame
	if DisplayServer.get_name() == "headless":
		return true
	var tex = get_viewport().get_texture()
	var img = tex.get_image() if tex != null else null
	if img == null:
		return true
	var path = shot_dir + "/" + name + ".png"
	var dir_abs = ProjectSettings.globalize_path(shot_dir)
	var derr = DirAccess.make_dir_recursive_absolute(dir_abs)
	var serr = img.save_png(path)
	return _check(derr == OK and serr == OK, "screenshot " + name)


func _aim(pos: Vector3, target: Vector3, fov: float = 42.0) -> void:
	_cam.position = pos
	_cam.fov = fov
	_cam.look_at(target, Vector3.UP)
	_cam.current = true


func _seek_paused(player: AnimationPlayer, anim: StringName, t: float) -> void:
	player.stop()
	player.play(anim)
	player.seek(t, true)
	player.pause()


func _bone_pos(bone: StringName) -> Vector3:
	return _skel.get_bone_global_pose(_skel.find_bone(bone)).origin


func _blend_shape_track_paths(anim_name: StringName) -> Array[String]:
	var out: Array[String] = []
	if not _native.has_animation(anim_name):
		return out
	var anim = _native.get_animation(anim_name)
	for t in anim.get_track_count():
		var p = String(anim.track_get_path(t))
		if int(anim.track_get_type(t)) == Animation.TYPE_BLEND_SHAPE or p.contains("blend"):
			out.append(p)
	return out


func _ready() -> void:
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--out="):
			shot_dir = arg.trim_prefix("--out=")
	_cam = get_node("Camera3D") as Camera3D
	_check(_cam != null, "camera present")

	var packed = load("res://scenes/dev/teacher_n_new_test/teacher_n_new.glb") as PackedScene
	if not _check(packed != null, "teacher_n_new.glb loads as PackedScene"):
		_finish()
		return
	_model = packed.instantiate() as Node3D
	if not _check(_model != null, "model instantiates"):
		_finish()
		return
	_model.name = "TeacherNNew"
	add_child(_model)
	_skel = _find(_model, "Skeleton3D") as Skeleton3D
	_native = _find(_model, "AnimationPlayer") as AnimationPlayer
	if not _check(_skel != null and _native != null, "Skeleton3D and AnimationPlayer present"):
		_finish()
		return

	_check(_skel.get_bone_count() == EXPECTED_BONES.size(),
		"bone count == 29 (got %d)" % _skel.get_bone_count())
	for bone in EXPECTED_BONES:
		_check(_skel.find_bone(bone) >= 0, "bone present: " + String(bone))

	var mi = _find(_model, "MeshInstance3D") as MeshInstance3D
	if _check(mi != null and mi.mesh != null, "MeshInstance3D with mesh present"):
		var shape_names: Array[String] = []
		for b in mi.mesh.get_blend_shape_count():
			shape_names.append(String(mi.mesh.get_blend_shape_name(b)))
		for shape in REQUIRED_BLENDSHAPES:
			_check(shape_names.has(String(shape)), "mesh blend shape declared: " + String(shape))

	var bound := AnimationPlayer.new()
	bound.name = "BoundPlayer"
	_model.add_child(bound)
	var report: Dictionary = CA.bind(_model, bound)
	print("TNTEST bind_describe=", CA.describe(report))
	_check(bool(report.get("ok", false)), "CharacterAnimation.bind returns ok")
	var bound_anims = bound.get_animation_list()
	for anim in REQUIRED_CANONICAL:
		_check(bound_anims.has(anim), "canonical animation bound: " + String(anim))

	for anim in REQUIRED_NATIVE:
		_check(_native.has_animation(anim), "native animation present: " + String(anim))
	for pair in [[&"TN_Blink", &"Blink"], [&"TN_Talk_Mouth", &"Mouth"]]:
		var paths = _blend_shape_track_paths(pair[0])
		_check(not paths.is_empty(), "%s has blend-shape track(s)" % String(pair[0]))

	var shin_rest = _bone_pos("Shin_L")
	_aim(Vector3(0, 0.88, 3.1), Vector3(0, 0.85, 0))
	await _shot("01_rest_front")

	_seek_paused(_native, "TN_Walk", 0.0)
	var w0 = _bone_pos("Shin_L")
	_seek_paused(_native, "TN_Walk", 0.25)
	var native_walk_move = w0.distance_to(_bone_pos("Shin_L"))
	print("TNTEST native_walk shin_move_m=", snapped(native_walk_move, 0.001))
	_check(native_walk_move > MIN_WALK_MOVE_M,
		"native walk shin displacement > %.2f m (got %.3f)" % [MIN_WALK_MOVE_M, native_walk_move])
	_aim(Vector3(3.1, 0.88, 0), Vector3(0, 0.85, 0))
	await _shot("02_walk_side")

	_seek_paused(_native, "TN_Sit_Idle", 0.6)
	var sit_move = shin_rest.distance_to(_bone_pos("Shin_L"))
	print("TNTEST native_sit shin_move_m=", snapped(sit_move, 0.001))
	_check(sit_move > MIN_SIT_MOVE_M,
		"native sit shin displacement > %.2f m (got %.3f)" % [MIN_SIT_MOVE_M, sit_move])
	await _shot("03_sit_side")

	_seek_paused(_native, "TN_Talk_Gesture", 0.6)
	_aim(Vector3(0, 0.88, 3.1), Vector3(0, 0.85, 0))
	await _shot("04_talk_front")

	_native.stop()
	_seek_paused(bound, "char/walk", 0.0)
	var p0 = _bone_pos("Shin_L")
	_seek_paused(bound, "char/walk", 0.25)
	var bound_move = p0.distance_to(_bone_pos("Shin_L"))
	print("TNTEST bound_walk shin_move_m=", snapped(bound_move, 0.001))
	_check(bound_move > MIN_WALK_MOVE_M,
		"bound walk shin displacement > %.2f m (got %.3f)" % [MIN_WALK_MOVE_M, bound_move])

	_finish()
