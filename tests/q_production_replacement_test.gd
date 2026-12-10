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
	var exit_code := 0
	if _failures.is_empty():
		print("PASS: q_new_imported")
		print("QTEST_DONE")
	else:
		for f in _failures:
			print("TEST FAILURE: ", f)
		print("QTEST_FAILED count=", _failures.size())
		exit_code = 1
	# Release rendered instances before renderer teardown; keep CI's ERROR gate meaningful.
	for child in get_children():
		child.queue_free()
	_model = null
	_native = null
	_skel = null
	_cam = null
	await get_tree().process_frame
	await get_tree().process_frame
	await RenderingServer.frame_post_draw
	get_tree().quit(exit_code)


func _find(node: Node, type_name: String) -> Node:
	if node.is_class(type_name):
		return node
	for c in node.get_children():
		var r = _find(c, type_name)
		if r:
			return r
	return null


func _shot(name: String) -> bool:
	if DisplayServer.get_name() == "headless":
		print("SHOT_SKIP headless renderer: ", name)
		return true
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

	var packed = load("res://assets/models/q/q_new.gltf") as PackedScene
	if not _check(packed != null, "q_new.gltf loads as PackedScene"):
		await _finish()
		return
	_model = packed.instantiate() as Node3D
	_check(_model != null, "model instantiates")
	if _model == null:
		await _finish()
		return
	_model.name = "QNew"
	add_child(_model)
	_skel = _find(_model, "Skeleton3D") as Skeleton3D
	_native = _find(_model, "AnimationPlayer") as AnimationPlayer
	if not _check(_skel != null, "Skeleton3D present"):
		await _finish()
		return
	if not _check(_native != null, "native AnimationPlayer present"):
		await _finish()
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

	# --- production Q wrapper integration ---
	var production_scene := load("res://scenes/environment/characters/q.tscn") as PackedScene
	_check(production_scene != null, "production q.tscn loads")
	if production_scene != null:
		_model.visible = false
		var production_q := production_scene.instantiate()
		add_child(production_q)
		await get_tree().process_frame
		_aim(Vector3(0, 0.95, 3.4), Vector3(0, 0.9, 0))
		await _shot("14_production_q_front")
		var visual := production_q as CharacterVisualAnimation
		_check(visual != null and visual._bound, "production Q CharacterVisualAnimation binds")
		if visual != null:
			var authored: Dictionary = visual._bind_report.get("authored_clips", {})
			for clip in ["idle", "walk", "jog", "sit_idle", "sit_talk", "get_up",
                "wave", "talk", "head_movement", "hand_gesture", "body_lean", "pose_preview",
				"legacy_idle", "legacy_hand_gesture"]:
				_check(bool(authored.get(clip, {}).get("ok", false)),
					"production Q authored clip adopted: " + clip)
			var production_player := visual.get_animation_player()
			var production_skeleton := visual.get_skeleton()
			var forearm_index := production_skeleton.find_bone("Forearm_R")
			_check(production_player.has_animation("char/legacy_hand_gesture"),
				"production Q legacy hand gesture is playable")
			if forearm_index >= 0 and production_player.has_animation("char/legacy_hand_gesture"):
				production_player.play("char/legacy_hand_gesture")
				production_player.seek(0.0, true)
				production_skeleton.force_update_all_bone_transforms()
				var first_rotation := production_skeleton.get_bone_pose_rotation(forearm_index)
				var legacy_span := 0.0
				var legacy_animation := production_player.get_animation("char/legacy_hand_gesture")
				for sample in 33:
					production_player.seek(legacy_animation.length * float(sample) / 32.0, true)
					production_skeleton.force_update_all_bone_transforms()
					legacy_span = maxf(legacy_span, rad_to_deg(first_rotation.angle_to(
						production_skeleton.get_bone_pose_rotation(forearm_index))))
				_check(legacy_span > 30.0,
					"production Q legacy gesture forearm motion > 30 degrees (got %.1f)" % legacy_span)
				print("QTEST production_legacy_hand_gesture forearm_span_deg=", snapped(legacy_span, 0.1))
				_aim(Vector3(0, 0.95, 3.4), Vector3(0, 0.9, 0))
				await _shot("15_production_legacy_hand_gesture")
				production_player.stop()
		var look := production_q.get_node_or_null("Look") as CharacterLookApplier
		_check(look != null, "production Q CharacterLookApplier present")
		if look != null:
			var look_report := look.get_report()
			_check(int(look_report.get("surfaces", 0)) > 0, "production Q look sees model surfaces")
			_check(int(look_report.get("replaced", 0)) == 4, "production Q paints all four atlas surfaces")
			_check((look_report.get("detail_maps", []) as Array).size() == 4,
				"production Q applies albedo/normal maps on all four surfaces")
			_check((look_report.get("rebuilt_meshes", []) as Array).size() == 1,
				"production Q rest-coordinate rebuild preserves its morph mesh")
			var face := look.get_composed_face()
			for shape in ["Blink_L", "Blink_R", "Brow_Raise", "Mouth_Open"]:
				_check(face.has(shape), "production Q look recognizes morph: " + shape)
			_check(look.set_face_state(&"listening", 0.0), "production Q listening face state accepted")
			_check(is_equal_approx(float(look.get_composed_face().get("Brow_Raise", 0.0)), 0.14),
				"production Q listening face state maps to Brow_Raise")

	await _finish()\n