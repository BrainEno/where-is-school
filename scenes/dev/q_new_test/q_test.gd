extends Node3D

## Isolation test for the new (ComfyUI-generated, Blender-rigged) Q inside the real
## project: loads q_new.glb, binds it with the project's own CharacterAnimation,
## plays its native actions, retargets two legacy Q actions onto it and captures
## screenshots + numeric bone measurements. Does not replace the shipped Q.

const CA = preload("res://scripts/actors/character_animation.gd")
# Screenshots go to the per-user Godot data dir (portable, no machine-specific paths).
# Override with the q_new_out command-line user arg, e.g.:
#   godot --path . res://scenes/dev/q_new_test/q_test.tscn -- --out=D:/tmp/qshots
var shot_dir := "user://q_new_test_shots"

var _cam: Camera3D
var _skel: Skeleton3D
var _native: AnimationPlayer
var _model: Node3D


func _find(node: Node, type_name: String) -> Node:
	if node.is_class(type_name):
		return node
	for c in node.get_children():
		var r = _find(c, type_name)
		if r:
			return r
	return null


func _shot(name: String) -> void:
	await get_tree().process_frame
	await get_tree().process_frame
	var img = get_viewport().get_texture().get_image()
	var path = shot_dir + "/" + name + ".png"
	var dir_abs = ProjectSettings.globalize_path(shot_dir)
	DirAccess.make_dir_recursive_absolute(dir_abs)
	img.save_png(path)
	print("SHOT ", path)


func _aim(pos: Vector3, target: Vector3, fov: float = 42.0) -> void:
	_cam.position = pos
	_cam.fov = fov
	_cam.look_at(target, Vector3.UP)
	_cam.current = true


func _seek(player: AnimationPlayer, anim: StringName, t: float) -> void:
	player.stop()
	player.play(anim)
	player.seek(t, true)


func _bs_index(mi: MeshInstance3D, shape_name: StringName) -> int:
	for b in mi.mesh.get_blend_shape_count():
		if mi.mesh.get_blend_shape_name(b) == shape_name:
			return b
	return -1


func _bone_pos(bone: StringName) -> Vector3:
	return _skel.get_bone_global_pose(_skel.find_bone(bone)).origin


func _ready() -> void:
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--out="):
			shot_dir = arg.trim_prefix("--out=")
	_cam = get_node("Camera3D") as Camera3D
	var packed = load("res://scenes/dev/q_new_test/q_new.glb") as PackedScene
	_model = packed.instantiate() as Node3D
	_model.name = "QNew"
	add_child(_model)
	_skel = _find(_model, "Skeleton3D") as Skeleton3D
	_native = _find(_model, "AnimationPlayer") as AnimationPlayer
	print("QTEST bones=", _skel.get_bone_count(), " native_anims=", _native.get_animation_list())

	# --- real project binder (canonical clips) ---
	var bound := AnimationPlayer.new()
	bound.name = "BoundPlayer"
	_model.add_child(bound)
	var report: Dictionary = CA.bind(_model, bound)
	print("QTEST bind_ok=", report.get("ok", false))
	print("QTEST bind_describe=", CA.describe(report))
	print("QTEST bound_anims=", bound.get_animation_list())

	# --- rest views ---
	_aim(Vector3(0, 0.95, 3.4), Vector3(0, 0.9, 0))
	await _shot("01_rest_front")
	_aim(Vector3(3.4, 0.95, 0), Vector3(0, 0.9, 0))
	await _shot("02_rest_side")
	_aim(Vector3(0, 0.95, -3.4), Vector3(0, 0.9, 0))
	await _shot("03_rest_back")

	# --- native actions ---
	_seek(_native, "Q_Idle_Breathing", 1.0)
	_aim(Vector3(0, 0.95, 3.4), Vector3(0, 0.9, 0))
	await _shot("04_idle_front")
	_seek(_native, "Q_Walk", 0.25)
	_aim(Vector3(3.4, 0.95, 0), Vector3(0, 0.9, 0))
	await _shot("05_walk_side")
	_seek(_native, "Q_Jog", 0.2)
	await _shot("06_jog_side")
	_seek(_native, "Q_Sit_Idle", 0.6)
	await _shot("07_sit_side")
	_seek(_native, "Q_Stand_Up", 0.75)
	await _shot("08_stand_mid_side")
	_seek(_native, "Q_Talk_Gesture", 0.9)
	_aim(Vector3(0, 0.95, 3.4), Vector3(0, 0.9, 0))
	await _shot("09_talk_front")

	# --- face close-ups (blend shapes) ---
	var mi = _find(_model, "MeshInstance3D") as MeshInstance3D
	_native.stop()
	for b in mi.mesh.get_blend_shape_count():
		mi.set_blend_shape_value(b, 0.0)
	_aim(Vector3(0, 1.62, 0.85), Vector3(0, 1.58, 0), 38.0)
	await _shot("10_face_rest")
	mi.set_blend_shape_value(_bs_index(mi, &"Blink_L"), 1.0)
	mi.set_blend_shape_value(_bs_index(mi, &"Blink_R"), 1.0)
	await _shot("11_face_blink")
	mi.set_blend_shape_value(_bs_index(mi, &"Blink_L"), 0.0)
	mi.set_blend_shape_value(_bs_index(mi, &"Blink_R"), 0.0)
	mi.set_blend_shape_value(_bs_index(mi, &"Mouth_Open"), 0.9)
	mi.set_blend_shape_value(_bs_index(mi, &"Brow_Raise"), 0.4)
	await _shot("12_face_mouth")
	for b in mi.mesh.get_blend_shape_count():
		mi.set_blend_shape_value(b, 0.0)

	# --- bound (canonical) walk: numeric check through the real binder ---
	_native.stop()
	bound.play("char/walk")
	bound.seek(0.0, true)
	var p0 = _bone_pos("Shin_L")
	bound.seek(0.25, true)
	await get_tree().process_frame
	print("QTEST bound_walk shin_move_m=", snapped(p0.distance_to(_bone_pos("Shin_L")), 0.001))

	# --- retarget legacy Q actions onto the new skeleton ---
	var old_packed = load("res://assets/models/q/new-Q.glb") as PackedScene
	var old_inst = old_packed.instantiate()
	var old_player = _find(old_inst, "AnimationPlayer") as AnimationPlayer
	var lib = AnimationLibrary.new()
	for old_name in ["Q_Casual_Hand_Gesture", "Q_Head_Movement", "Q_Idle_Breathing"]:
		var a = old_player.get_animation(old_name) as Animation
		print("RETARGET ", old_name, " tracks=", a.get_track_count(), " first_path=", a.track_get_path(0))
		lib.add_animation(old_name, a.duplicate(true))
	bound.add_animation_library("old", lib)
	bound.play("old/Q_Casual_Hand_Gesture")
	bound.seek(0.0, true)
	await get_tree().process_frame
	var f0 = _bone_pos("Forearm_R")
	var h0 = _bone_pos("Hand_R")
	bound.seek(0.8, true)
	await get_tree().process_frame
	print("QTEST retarget_gesture forearm_move_m=", snapped(f0.distance_to(_bone_pos("Forearm_R")), 0.001),
		" hand_move_m=", snapped(h0.distance_to(_bone_pos("Hand_R")), 0.001))
	_aim(Vector3(1.6, 1.1, 2.2), Vector3(0, 0.95, 0))
	await _shot("13_retarget_gesture")

	print("QTEST_DONE")
	get_tree().quit(0)
