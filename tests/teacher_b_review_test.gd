extends SceneTree
## Import the real GLB, verify skinning, and sample the B-only library on its
## imported skeleton. With --capture, also render the isolated classroom stage.

const Harness := preload("res://tests/test_harness.gd")
const Stage := preload("res://scenes/dev/teacher_b/teacher_b_review.gd")
const REVIEW := preload("res://scenes/dev/teacher_b/teacher_b_review.tscn")
const OUT := "res://builds/teacher-b-review/classroom"

var _check := Harness.Checker.new()


func _initialize() -> void:
	call_deferred("_run")


func _run() -> void:
	Harness.arm_watchdog(self, 120.0, "teacher_b_review_test.gd")
	var stage := REVIEW.instantiate() as Stage
	root.add_child(stage)
	var skeleton := stage.skeleton
	if not _check.expect(skeleton != null, "B's GLB imported with a Skeleton3D"):
		Harness.finish(self, _check.failures, "Teacher B review")
		return
	_check.expect(stage.motion.current_animation == &"teacher_b/idle", "running the dev scene opens on B's moving idle")
	stage.motion.callback_mode_process = AnimationMixer.ANIMATION_CALLBACK_MODE_PROCESS_MANUAL
	stage.show_shot("body")
	var room := stage.get_node("Classroom")
	_check.expect(not room.has_node("Actors") and not room.has_node("Interactables"), "the stage did not add story actors or interactables")
	var anomalies := room.get_node_or_null(^"Anomalies")
	_check.expect(anomalies != null and anomalies.get_script() == null, "the curtain remains scenery and cannot wire story handlers")
	_check.expect(stage.lead.is_bound(), "the review uses the current protagonist wrapper")
	_check.expect(skeleton.get_bone_count() == 29, "29 deform joints imported")
	var bones := CharacterAnimation.resolve_rig(skeleton, true, false)
	_check.expect(bones["missing"].is_empty(), "all shared clip aliases resolve: %s" % [bones["missing"]])
	var parts := _surfaces(stage.teacher, skeleton)
	if not parts.is_empty():
		_check_skin(parts, stage)
	_check_animation(stage.teacher, skeleton)
	if _check.failures.is_empty():
		_check_b_motion(stage, parts)
	stage.show_shot("body")
	if "--capture" in OS.get_cmdline_user_args():
		if _check.expect(DisplayServer.get_name() != "headless", "capture needs a rendered window"):
			await _capture(stage)
			if _check.failures.is_empty():
				await _capture_motion(stage)
	stage.queue_free()
	await process_frame
	Harness.finish(self, _check.failures, "Teacher B: real skin, native idle, short walk and explanation in the dev stage")


func _surfaces(teacher: Node3D, skeleton: Skeleton3D) -> Array[Dictionary]:
	var result: Array[Dictionary] = []
	for child in teacher.find_children("*", "MeshInstance3D", true, false):
		var part := child as MeshInstance3D
		if not _check.expect(part.skin != null and part.get_node_or_null(part.skeleton) == skeleton, "%s uses B's imported skin and skeleton" % part.name):
			continue
		var joints := PackedInt32Array()
		var inverse_binds: Array[Transform3D] = []
		for bind in part.skin.get_bind_count():
			var joint := skeleton.find_bone(part.skin.get_bind_name(bind))
			if part.skin.get_bind_name(bind).is_empty():
				joint = part.skin.get_bind_bone(bind)
			joints.append(joint)
			inverse_binds.append(part.skin.get_bind_pose(bind))
			_check.expect(joint >= 0 and joint < skeleton.get_bone_count(), "valid skin joint %d" % bind)
		for surface in part.mesh.get_surface_count():
			var arrays := part.mesh.surface_get_arrays(surface)
			var points: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
			var weights: PackedFloat32Array = arrays[Mesh.ARRAY_WEIGHTS]
			var indices: PackedInt32Array = arrays[Mesh.ARRAY_BONES]
			if not _check.expect(not points.is_empty() and weights.size() == 4 * points.size() and indices.size() == weights.size(), "%s retains positions and four weights per vertex" % part.name):
				continue
			var original := part.mesh.surface_get_material(surface) as BaseMaterial3D
			if not _check.expect(original != null and original.albedo_texture != null, "%s retains its textured imported material" % part.name):
				continue
			var material := original.resource_name
			result.append({"points": points, "weights": weights, "indices": indices,
				"joints": joints, "inverse": inverse_binds, "material": material})
			var invalid := 0
			var v_step := maxi(1, points.size() / 20000)
			for vertex in range(0, points.size(), v_step):
				var sum_weights := 0.0
				for i in 4:
					var index := 4 * vertex + i
					var w := weights[index]
					sum_weights += w
					if w < 0.0 or (w > 0.0 and (indices[index] < 0 or indices[index] >= joints.size())):
						invalid += 1
				if not is_finite(sum_weights) or absf(sum_weights - 1.0) > .001 or not points[vertex].is_finite():
					invalid += 1
			_check.expect(invalid == 0, "%s has normalized, in-range weights at every sampled vertex" % part.name)
	_check.expect(result.size() == 1, "shipped Teacher B mesh has one skinned draw surface")
	return result


## CPU evaluation of Godot's imported skin, allowed in the headless renderer.
func _posed(part: Dictionary, skeleton: Skeleton3D, stride: int = 1) -> PackedVector3Array:
	var mats: Array[Transform3D] = []
	for bind in part["joints"].size():
		var joint: int = part["joints"][bind]
		mats.append(skeleton.get_bone_global_pose(joint) * part["inverse"][bind])
	var points: PackedVector3Array = part["points"]
	var weights: PackedFloat32Array = part["weights"]
	var indices: PackedInt32Array = part["indices"]
	var out := PackedVector3Array()
	var count := ceili(float(points.size()) / float(stride))
	out.resize(count)
	var out_i := 0
	for vertex in range(0, points.size(), stride):
		var result := Vector3.ZERO
		for i in 4:
			var index := vertex * 4 + i
			if weights[index] > 0.0:
				result += (mats[indices[index]] * points[vertex]) * weights[index]
		out[out_i] = result
		out_i += 1
	return out


func _check_skin(parts: Array[Dictionary], stage: Stage) -> void:
	if not _check.failures.is_empty():
		return
	var skeleton := stage.skeleton
	var rest_error := 0.0
	var floor_y := INF
	var crown_y := -INF
	for part in parts:
		var points: PackedVector3Array = part["points"]
		var stride := maxi(1, points.size() / 8000)
		var baked := _posed(part, skeleton, stride)
		for i in baked.size():
			var pt := points[i * stride]
			floor_y = minf(floor_y, baked[i].y)
			crown_y = maxf(crown_y, baked[i].y)
			rest_error = maxf(rest_error, baked[i].distance_to(pt))
	_check.expect(absf(floor_y) < .005 and absf(crown_y - 1.64) < .015 and rest_error < .001, "1.640 m +Y, soles at zero and inverse binds agree with rest")
	var toe := skeleton.get_bone_global_rest(skeleton.find_bone("Toe_L")).origin
	var ankle := skeleton.get_bone_global_rest(skeleton.find_bone("Foot_L")).origin
	_check.expect(toe.z > ankle.z + .04, "toes confirm +Z forward orientation")
	_check.expect(stage.apply_pose("demonstrate"), "demonstration pose applied")
	var demo_peak := 0.0
	for part in parts:
		var points: PackedVector3Array = part["points"]
		var stride := maxi(1, points.size() / 4000)
		var baked := _posed(part, skeleton, stride)
		for i in baked.size():
			demo_peak = maxf(demo_peak, baked[i].distance_to(points[i * stride]))
	_check.expect(demo_peak > .08, "demonstration pose deforms the upper body and arms (peak %.3f m)" % demo_peak)
	_check.expect(stage.apply_pose("stride"), "stride pose applied")
	var stride_peak := 0.0
	for part in parts:
		var points: PackedVector3Array = part["points"]
		var stride := maxi(1, points.size() / 4000)
		var baked := _posed(part, skeleton, stride)
		for i in baked.size():
			stride_peak = maxf(stride_peak, baked[i].distance_to(points[i * stride]))
	_check.expect(stride_peak > .08, "stride pose deforms the legs and coat (peak %.3f m)" % stride_peak)
	print("::notice title=Teacher B rig::29 bones; 1 textured surface; floor/crown %.5f / %.5f m; rest error %.6f m; demo peak %.3f m; stride peak %.3f m" % [
		floor_y, crown_y, rest_error, demo_peak, stride_peak])
	stage.apply_pose("bind")


func _check_animation(teacher: Node3D, skeleton: Skeleton3D) -> void:
	var player := AnimationPlayer.new()
	teacher.add_child(player)
	var report := CharacterAnimation.bind(teacher, player, false)
	if _check.expect(bool(report.get("ok", false)) and report["missing"].is_empty(), "the project's existing clip library binds to B without an alias fork"):
		var ankle := skeleton.find_bone("Foot_L")
		var before := skeleton.get_bone_global_pose(ankle).origin
		player.callback_mode_process = AnimationMixer.ANIMATION_CALLBACK_MODE_PROCESS_MANUAL
		_check.expect(CharacterAnimation.play(player, "walk"), "the bound walk starts")
		player.seek(.25, true, true)
		skeleton.force_update_all_bone_transforms()
		_check.expect(before.distance_to(skeleton.get_bone_global_pose(ankle).origin) > .04, "walk track changes the imported ankle pose")
	player.free()
	skeleton.reset_bone_poses()


func _sample_motion(stage: Stage, time: float) -> void:
	stage.motion.seek(time, true, true)
	stage.skeleton.force_update_all_bone_transforms()


func _check_b_motion(stage: Stage, _parts: Array[Dictionary]) -> void:
	var player := stage.motion
	var skeleton := stage.skeleton
	_check.expect(player.get_node_or_null(player.root_node) == skeleton, "the B library binds directly to the imported skeleton")
	_check.expect(player.get_animation_list() == PackedStringArray(["teacher_b/explain", "teacher_b/idle", "teacher_b/walk"]), "the dev controls play only the three B-authored clips")
	for name in Stage.CLIPS:
		var animation := player.get_animation("teacher_b/" + name)
		if not _check.expect(animation != null, "native animation %s exists" % name):
			return
		_check.expect(animation.loop_mode == (Animation.LOOP_LINEAR if name == "idle" else Animation.LOOP_NONE), "%s has the intended loop/one-shot setting" % name)
		_check.expect(animation.get_track_count() >= 10, "%s has full-body tracks (%d)" % [name, animation.get_track_count()])
		for track in animation.get_track_count():
			var path := animation.track_get_path(track)
			var bone := path.get_concatenated_subnames()
			if not bone.is_empty():
				_check.expect(skeleton.find_bone(bone) >= 0, "%s track resolves to %s" % [name, path])

	var head := skeleton.find_bone("Head")
	var hand := skeleton.find_bone("Hand_R")
	var foot := skeleton.find_bone("Foot_L")
	_check.expect(stage.play_motion("idle"), "the idle button plays B's own animation")
	_sample_motion(stage, 0.0)
	var idle_head := skeleton.get_bone_pose_rotation(head)
	_sample_motion(stage, minf(1.5, player.current_animation_length * 0.5))
	var idle_moved := idle_head.angle_to(skeleton.get_bone_pose_rotation(head))
	_check.expect(idle_moved > 0.001, "B's idle animates the upper body")

	_check.expect(stage.play_motion("walk"), "B's walk starts in its wide, side-on view")
	_check.expect(stage.shot == "walk", "walk inspection fits the whole path")
	var walk_len := player.current_animation_length
	_sample_motion(stage, 0.0)
	var foot_start := skeleton.get_bone_global_pose(foot).origin
	var foot_range := 0.0
	for i in range(1, 21):
		_sample_motion(stage, walk_len * float(i) / 20.0)
		foot_range = maxf(foot_range, foot_start.distance_to(skeleton.get_bone_global_pose(foot).origin))
	_check.expect(foot_range > .05, "B's native walk moves the feet (range %.3f m)" % foot_range)
	stage.play_motion("walk")
	_sample_motion(stage, maxf(0.0, walk_len - .04))
	stage.motion.advance(.08)
	stage.skeleton.force_update_all_bone_transforms()
	_check.expect(stage.clip_finished and not stage.motion.is_playing(), "the walk finishes cleanly")

	stage.play_motion("explain")
	_sample_motion(stage, 0.0)
	var hand_start := skeleton.get_bone_global_pose(hand).origin
	var hand_range := 0.0
	var explain_len := player.current_animation_length
	for i in range(1, 21):
		_sample_motion(stage, explain_len * float(i) / 20.0)
		hand_range = maxf(hand_range, hand_start.distance_to(skeleton.get_bone_global_pose(hand).origin))
	_check.expect(hand_range > .05, "the explanation clip gestures with the hand (range %.3f m)" % hand_range)

	stage.show_shot("game", true)
	_check.expect(stage.is_lead and not player.is_playing(), "Tab comparison can end B's playback and reveal the lead")
	stage.play_motion("idle")
	_check.expect(not stage.is_lead and stage.game_camera.current, "a B clip plays in the game view without introducing story actors")
	_sample_motion(stage, 1.1)
	player.callback_mode_process = AnimationMixer.ANIMATION_CALLBACK_MODE_PROCESS_IDLE
	_check.expect(player.is_processing_internal(), "playing schedules automatic frames")
	var paused_at := player.current_animation_position
	stage.pause_button.pressed.emit()
	_check.expect(not player.is_playing() and not player.is_processing_internal() and is_equal_approx(player.current_animation_position, paused_at), "pause keeps the current frame and stops automatic updates")
	stage.pause_button.pressed.emit()
	_check.expect(player.is_processing_internal() and is_equal_approx(player.current_animation_position, paused_at), "continue re-enables updates from the paused frame")
	player.callback_mode_process = AnimationMixer.ANIMATION_CALLBACK_MODE_PROCESS_MANUAL
	player.advance(.3)
	_check.expect(player.is_playing() and player.current_animation_position > paused_at, "the resumed clip advances")
	stage.restart_button.pressed.emit()
	_check.expect(player.is_playing() and player.current_animation_position < .01, "restart goes to the first key")
	print("::notice title=Teacher B original motion::walk foot range %.3f m; explanation hand range %.3f m" % [foot_range, hand_range])


func _shoe_probes(parts: Array[Dictionary]) -> Array[Dictionary]:
	var probes: Array[Dictionary] = []
	for part in parts:
		if part["material"] != "b_rubber_and_horn":
			continue
		var source: PackedVector3Array = part["points"]
		for side in [1.0, -1.0]:
			var points := PackedVector3Array()
			var indices := PackedInt32Array()
			var weights := PackedFloat32Array()
			for i in source.size():
				if source[i].x * side <= .05 or source[i].y >= .025:
					continue
				points.append(source[i])
				for j in 4:
					indices.append(part["indices"][i*4+j])
					weights.append(part["weights"][i*4+j])
			if not points.is_empty():
				probes.append({"points": points, "indices": indices, "weights": weights,
					"joints": part["joints"], "inverse": part["inverse"]})
	return probes


func _planted_drift(stage: Stage, probe: Dictionary, interval: Vector2) -> float:
	_sample_motion(stage, interval.x)
	var at_plant := _posed(probe, stage.skeleton)
	var samples := ceili((interval.y - interval.x) * 60.0)
	var drift := 0.0
	for frame in range(1, samples + 1):
		_sample_motion(stage, lerpf(interval.x, interval.y, float(frame) / samples))
		var current := _posed(probe, stage.skeleton)
		for i in current.size():
			drift = maxf(drift, current[i].distance_to(at_plant[i]))
	return drift


func _check_walk(stage: Stage, soles: Array[Dictionary], root_joint: int) -> Vector4:
	var swing_height := Vector2.ZERO
	var lowest := INF
	var length := stage.motion.current_animation_length
	var last_z := INF
	var travel := 0.0
	var monotone := true
	for frame in range(ceili(length * 60.0) + 1):
		_sample_motion(stage, minf(frame / 60.0, length))
		var z := stage.skeleton.get_bone_pose_position(root_joint).z
		if frame == 0:
			travel = z
		monotone = monotone and z <= last_z + .00001
		last_z = z
		for i in soles.size():
			var bottom := INF
			for v in _posed(soles[i], stage.skeleton):
				bottom = minf(bottom, v.y)
			lowest = minf(lowest, bottom)
			swing_height[i] = maxf(swing_height[i], bottom)
	travel -= last_z
	_check.expect(monotone and absf(travel - .90) < .002, "a finite four-step pass travels .90 m toward -Z without snapping back")
	_check.expect(lowest > -.003 and swing_height.x > .042 and swing_height.y > .042, "shoe geometry lifts on both sides and does not go below the floor")
	var stance := [
		[Vector2(0.0, .20), Vector2(.74, 1.44), Vector2(1.98, 2.90)],
		[Vector2(0.0, .82), Vector2(1.36, 2.06), Vector2(2.60, 2.90)],
	]
	var drift := 0.0
	for side in soles.size():
		for interval: Vector2 in stance[side]:
			drift = maxf(drift, _planted_drift(stage, soles[side], interval))
	_check.expect(drift < .004, "planted soles stay in place through all six contact windows (max %.4f m)" % drift)
	# Seeking directly to an animation's endpoint suppresses its finished
	# signal. Let a fresh playback cross the boundary to exercise the UI.
	stage.play_motion("walk")
	_sample_motion(stage, length - .04)
	stage.motion.advance(.08)
	stage.skeleton.force_update_all_bone_transforms()
	var end_z := stage.skeleton.get_bone_pose_position(root_joint).z
	_check.expect(stage.clip_finished and not stage.motion.is_playing() and absf(end_z - last_z) < .002, "the walk finishes and holds its last planted key")
	return Vector4(travel, swing_height.x, swing_height.y, drift)


func _capture(stage: Stage) -> void:
	var output := ProjectSettings.globalize_path(OUT)
	DirAccess.make_dir_recursive_absolute(output)
	stage.get_node("Help").hide()
	for key in ["body", "face", "game", "back", "demonstrate", "stride"]:
		for lead in ([false, true] if key in ["body", "face", "game"] else [false]):
			stage.show_shot(key, lead)
			var subject: Node3D = stage.lead if lead else stage.teacher
			await RenderingServer.frame_post_draw
			var image := root.get_texture().get_image()
			subject.hide()
			await RenderingServer.frame_post_draw
			var room_only := root.get_texture().get_image()
			subject.show()
			var id := ("lead_" if lead else "b_") + String(key)
			var changed := 0
			for y in range(0, image.get_height(), 3):
				for x in range(0, image.get_width(), 3):
					var a := image.get_pixel(x, y)
					var b := room_only.get_pixel(x, y)
					if absf(a.r-b.r) + absf(a.g-b.g) + absf(a.b-b.b) > .09:
						changed += 1
			_check.expect(changed > 120, "%s shows the subject rather than just the room (%d samples)" % [id, changed])
			_check.expect(image.save_png(output.path_join(id + ".png")) == OK, "saved %s" % id)
			print("%s: %dx%d; %d changed samples" % [id, image.get_width(), image.get_height(), changed])


func _capture_motion(stage: Stage) -> void:
	var output := ProjectSettings.globalize_path("res://builds/teacher-b-review/motion")
	for name: String in Stage.CLIPS:
		stage.show_shot("body")
		stage.play_motion(name)
		var folder := output.path_join(name)
		DirAccess.make_dir_recursive_absolute(folder)
		var length := stage.motion.current_animation_length
		var saved := true
		var frames := ceili(length * 12.0)
		for i in frames:
			_sample_motion(stage, minf(i / 12.0, length))
			await RenderingServer.frame_post_draw
			var image := root.get_texture().get_image()
			image.resize(560, 360, Image.INTERPOLATE_LANCZOS)
			saved = (image.save_png(folder.path_join("%03d.png" % i)) == OK) and saved
		_check.expect(saved, "saved %d rendered frames of B's %s" % [frames, name])
