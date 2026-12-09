extends Node3D

## Isolation acceptance test for the new (ComfyUI-generated, Blender-rigged) Q inside
## the real project. Every stage records an explicit pass/fail; any failure is
## collected, printed as QTEST_FAILED and exits non-zero. QTEST_DONE + exit 0 only
## when every check passed. Morphs are driven only through the model's own
## animations (project morph single-writer contract). Does not replace shipped Q.

const CA = preload("res://scripts/actors/character_animation.gd")
# Screenshots go to the per-user Godot data dir (portable, no machine-specific paths).
# Override with a user arg, e.g.:
#   godot --path . res://scenes/dev/q_new_test/q_test.tscn -- --out=D:/tmp/qshots
var shot_dir := "user://q_new_test_shots"

const EXPECTED_BONES: Array[StringName] = [
	&"Root", &"Pelvis", &"Spine", &"Spine_01", &"Spine_02", &"Chest",
	&"Clavicle_L", &"UpperArm_L", &"Forearm_L", &"Hand_L", &"Fingers_L",
	&"Clavicle_R", &"UpperArm_R", &"Forearm_R", &"Hand_R", &"Fingers_R",
	&"Neck", &"Head", &"Eye_L", &"Eye_R", &"Jaw",
	&"Thigh_L", &"Shin_L", &"Foot_L", &"Toe_L",
	&"Thigh_R", &"Shin_R", &"Foot_R", &"Toe_R",
]
const REQUIRED_NATIVE: Array[StringName] = [
	&"Q_Idle_Breathing", &"Q_Walk", &"Q_Jog", &"Q_Sit_Idle", &"Q_Stand_Up",
	&"Q_Talk_Gesture", &"Q_Turn_Beat", &"Q_Blink", &"Q_Talk_Mouth",
]
const REQUIRED_CANONICAL: Array[StringName] = [
	&"char/idle", &"char/walk", &"char/jog", &"char/sit_idle", &"char/get_up", &"char/talk",
]
const REQUIRED_BLENDSHAPES: Array[StringName] = [&"Blink_L", &"Blink_R", &"Brow_Raise", &"Mouth_Open"]

# Minimum bone displacements (metres) that count as "actually animated".
const MIN_WALK_MOVE_M := 0.05
const MIN_SIT_MOVE_M := 0.20
const MIN_RETARGET_MOVE_M := 0.05

var _cam: Camera3D
var _skel: Skeleton3D
var _native: AnimationPlayer
var _model: Node3D
var _failures: Array[String] = []


func _check(cond: bool, label: String) -> bool:
	if cond:
		print("QCHECK PASS ", label)
	else:
		_failures.append(label)
		print("QCHECK FAIL ", label)
	return cond


func _finish() -> void:
	if _failures.is_empty():
		print("PASS: q_new_imported")
		print("QTEST_DONE")
		get_tree().quit(0)
	else:
		for f in _failures:
			print("TEST FAILURE: ", f)
		print("QTEST_FAILED count=", _failures.size())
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
	var img = get_viewport().get_texture().get_image()
	var path = shot_dir + "/" + name + ".png"
	var dir_abs = ProjectSettings.globalize_path(shot_dir)
	var derr = DirAccess.make_dir_recursive_absolute(dir_abs)
	var serr = img.save_png(path)
	var ok = derr == OK and serr == OK
	if ok:
		print("SHOT ", path)
	else:
		print("SHOT_FAIL ", path, " dir_err=", derr, " save_err=", serr)
	return _check(ok, "screenshot " + name)


func _aim(pos: Vector3, target: Vector3, fov: float = 42.0) -> void:
	_cam.position = pos
	_cam.fov = fov
	_cam.look_at(target, Vector3.UP)
	_cam.current = true


func _seek(player: AnimationPlayer, anim: StringName, t: float, label: String) -> bool:
	if not player.has_animation(anim):
		return _check(false, label + ": animation present (" + String(anim) + ")")
	player.stop()
	player.play(anim)
	player.seek(t, true)
	return _check(player.current_animation == anim and player.current_animation_length > 0.0,
		label + ": playing " + String(anim))


## Seek and freeze: measurements must not depend on how far playback advances
## during the next (machine-speed-dependent) frame.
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

	var packed = load("res://scenes/dev/q_new_test/q_new.glb") as PackedScene
	if not _check(packed != null, "q_new.glb loads as PackedScene"):
		_finish()
		return
	_model = packed.instantiate() as Node3D
	_check(_model != null, "model instantiates")
	if _model == null:
		_finish()
		return
	_model.name = "QNew"
	add_child(_model)
	_skel = _find(_model, "Skeleton3D") as Skeleton3D
	_native = _find(_model, "AnimationPlayer") as AnimationPlayer
	if not _check(_skel != null, "Skeleton3D present"):
		_finish()
		return
	if not _check(_native != null, "native AnimationPlayer present"):
		_finish()
		return

	# --- skeleton shape ---
	_check(_skel.get_bone_count() == EXPECTED_BONES.size(),
		"bone count == 29 (got %d)" % _skel.get_bone_count())
	for bone in EXPECTED_BONES:
		_check(_skel.find_bone(bone) >= 0, "bone present: " + String(bone))

	# --- blend shape declarations on the mesh ---
	var mi = _find(_model, "MeshInstance3D") as MeshInstance3D
	_check(mi != null and mi.mesh != null, "MeshInstance3D with mesh present")
	if mi != null and mi.mesh != null:
		var shape_names: Array[String] = []
		for b in mi.mesh.get_blend_shape_count():
			shape_names.append(String(mi.mesh.get_blend_shape_name(b)))
		for shape in REQUIRED_BLENDSHAPES:
			_check(shape_names.has(String(shape)), "mesh blend shape declared: " + String(shape))

	# --- real project binder ---
	var bound := AnimationPlayer.new()
	bound.name = "BoundPlayer"
	_model.add_child(bound)
	var report: Dictionary = CA.bind(_model, bound)
	print("QTEST bind_describe=", CA.describe(report))
	_check(bool(report.get("ok", false)), "CharacterAnimation.bind returns ok")
	var bound_anims = bound.get_animation_list()
	for anim in REQUIRED_CANONICAL:
		_check(bound_anims.has(anim), "canonical animation bound: " + String(anim))

	# --- native animations exist, are playable, and carry morph tracks ---
	for anim in REQUIRED_NATIVE:
		_check(_native.has_animation(anim), "native animation present: " + String(anim))
	for pair in [[&"Q_Blink", &"Blink"], [&"Q_Talk_Mouth", &"Mouth"]]:
		var paths = _blend_shape_track_paths(pair[0])
		_check(not paths.is_empty(),
			"%s has blend-shape track(s): %s" % [String(pair[0]), str(paths)])
		var any_named = false
		for p in paths:
			if p.contains(pair[1]):
				any_named = true
		_check(any_named, "%s tracks reference %s (paths=%s)" % [String(pair[0]), String(pair[1]), str(paths)])

	var shin_rest = _bone_pos("Shin_L")

	# --- rest views ---
	_aim(Vector3(0, 0.95, 3.4), Vector3(0, 0.9, 0))
	await _shot("01_rest_front")
	_aim(Vector3(3.4, 0.95, 0), Vector3(0, 0.9, 0))
	await _shot("02_rest_side")
	_aim(Vector3(0, 0.95, -3.4), Vector3(0, 0.9, 0))
	await _shot("03_rest_back")

	# --- native actions: playback + measured motion ---
	_seek(_native, "Q_Idle_Breathing", 1.0, "native idle")
	_aim(Vector3(0, 0.95, 3.4), Vector3(0, 0.9, 0))
	await _shot("04_idle_front")

	_seek_paused(_native, "Q_Walk", 0.0)
	var w0 = _bone_pos("Shin_L")
	_seek_paused(_native, "Q_Walk", 0.25)
	var native_walk_move = w0.distance_to(_bone_pos("Shin_L"))
	print("QTEST native_walk shin_move_m=", snapped(native_walk_move, 0.001))
	_check(native_walk_move > MIN_WALK_MOVE_M,
		"native walk shin displacement > %.2f m (got %.3f)" % [MIN_WALK_MOVE_M, native_walk_move])
	_aim(Vector3(3.4, 0.95, 0), Vector3(0, 0.9, 0))
	await _shot("05_walk_side")

	_seek(_native, "Q_Jog", 0.2, "native jog")
	await _shot("06_jog_side")

	_seek(_native, "Q_Sit_Idle", 0.6, "native sit")
	_seek_paused(_native, "Q_Sit_Idle", 0.6)
	var sit_move = shin_rest.distance_to(_bone_pos("Shin_L"))
	print("QTEST native_sit shin_move_m=", snapped(sit_move, 0.001))
	_check(sit_move > MIN_SIT_MOVE_M,
		"native sit shin displacement > %.2f m (got %.3f)" % [MIN_SIT_MOVE_M, sit_move])
	_aim(Vector3(3.4, 0.95, 0), Vector3(0, 0.9, 0))
	await _shot("07_sit_side")

	_seek(_native, "Q_Stand_Up", 0.75, "native stand")
	await _shot("08_stand_mid_side")
	_seek(_native, "Q_Talk_Gesture", 0.9, "native talk gesture")
	_aim(Vector3(0, 0.95, 3.4), Vector3(0, 0.9, 0))
	await _shot("09_talk_front")

	# --- face close-ups via the model's own morph animations only ---
	_native.stop()
	_aim(Vector3(0, 1.62, 0.85), Vector3(0, 1.58, 0), 38.0)
	await _shot("10_face_rest")
	_seek(_native, "Q_Blink", 0.9, "native blink (peak)")
	await _shot("11_face_blink")
	_seek(_native, "Q_Talk_Mouth", 0.6, "native talk mouth")
	await _shot("12_face_mouth")
	_native.stop()

	# --- bound (canonical) walk through the real binder ---
	_native.stop()
	_check(bound.has_animation("char/walk"), "bound walk present")
	_seek_paused(bound, "char/walk", 0.0)
	var p0 = _bone_pos("Shin_L")
	_seek_paused(bound, "char/walk", 0.25)
	var bound_move = p0.distance_to(_bone_pos("Shin_L"))
	print("QTEST bound_walk shin_move_m=", snapped(bound_move, 0.001))
	_check(bound_move > MIN_WALK_MOVE_M,
		"bound walk shin displacement > %.2f m (got %.3f)" % [MIN_WALK_MOVE_M, bound_move])

	# --- retarget legacy Q actions onto the new skeleton ---
	var old_packed = load("res://assets/models/q/new-Q.glb") as PackedScene
	_check(old_packed != null, "legacy Q model loads for retarget")
	if old_packed != null:
		var old_inst = old_packed.instantiate()
		var old_player = _find(old_inst, "AnimationPlayer") as AnimationPlayer
		_check(old_player != null, "legacy Q AnimationPlayer present")
		if old_player != null:
			var lib = AnimationLibrary.new()
			var lib_ok = true
			for old_name in ["Q_Casual_Hand_Gesture", "Q_Head_Movement", "Q_Idle_Breathing"]:
				if not old_player.has_animation(old_name):
					lib_ok = _check(false, "legacy animation present: " + old_name) and lib_ok
					continue
				var a = old_player.get_animation(old_name) as Animation
				lib_ok = _check(a != null and a.get_track_count() > 0,
					"legacy animation has tracks: " + old_name) and lib_ok
				if a != null:
					lib.add_animation(old_name, a.duplicate(true))
			if lib_ok:
				bound.add_animation_library("old", lib)
				_check(bound.has_animation("old/Q_Casual_Hand_Gesture"), "retarget library added")
				_seek_paused(bound, "old/Q_Casual_Hand_Gesture", 0.0)
				var f0 = _bone_pos("Forearm_R")
				var h0 = _bone_pos("Hand_R")
				_seek_paused(bound, "old/Q_Casual_Hand_Gesture", 0.8)
				var fmove = f0.distance_to(_bone_pos("Forearm_R"))
				var hmove = h0.distance_to(_bone_pos("Hand_R"))
				print("QTEST retarget_gesture forearm_move_m=", snapped(fmove, 0.001),
					" hand_move_m=", snapped(hmove, 0.001))
				_check(fmove > MIN_RETARGET_MOVE_M,
					"retarget gesture forearm displacement > %.2f m (got %.3f)" % [MIN_RETARGET_MOVE_M, fmove])
				_check(hmove > MIN_RETARGET_MOVE_M,
					"retarget gesture hand displacement > %.2f m (got %.3f)" % [MIN_RETARGET_MOVE_M, hmove])
				_aim(Vector3(1.6, 1.1, 2.2), Vector3(0, 0.95, 0))
				await _shot("13_retarget_gesture")

	_finish()
