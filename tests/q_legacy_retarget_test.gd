extends SceneTree
## Production wrapper test for the five legacy Q clips baked onto the new 29-bone rig.

const CLIPS := {
	"legacy_hand_gesture": {"bone": "Forearm_R", "minimum_degrees": 30.0},
	"head_movement": {"bone": "Head", "minimum_degrees": 12.0},
	"body_lean": {"bone": "Chest", "minimum_degrees": 8.0},
	"legacy_idle": {"bone": "Chest", "minimum_degrees": 1.0},
}

func _initialize() -> void:
	call_deferred("_run")

func _run() -> void:
	var packed := load("res://scenes/environment/characters/q.tscn") as PackedScene
	assert(packed != null, "production Q wrapper must load")
	var q := packed.instantiate() as CharacterVisualAnimation
	assert(q != null, "production Q wrapper must use CharacterVisualAnimation")
	root.add_child(q)
	await process_frame
	assert(q.is_bound(), "production Q must bind")
	var skeleton := q.get_skeleton()
	var player := q.get_animation_player()
	assert(skeleton.get_bone_count() == 29, "new Q skeleton must remain 29 bones")
	for clip: String in CLIPS:
		var full := "char/" + clip
		assert(player.has_animation(full), "missing retargeted production clip " + full)
		var animation := player.get_animation(full)
		assert(animation.get_track_count() == 23,
			"retargeted clip must reset the complete production pose: " + clip)
		var bone := String(CLIPS[clip].bone)
		var index := skeleton.find_bone(bone)
		assert(index >= 0, "target bone missing: " + bone)
		player.play(full, 0.0)
		var first := Quaternion.IDENTITY
		var span := 0.0
		for sample in 33:
			player.seek(animation.length * float(sample) / 32.0, true)
			skeleton.force_update_all_bone_transforms()
			var pose := skeleton.get_bone_pose_rotation(index)
			if sample == 0:
				first = pose
			span = maxf(span, rad_to_deg(first.angle_to(pose)))
		assert(span >= float(CLIPS[clip].minimum_degrees),
			"%s moved only %.1f degrees on %s" % [clip, span, bone])
		print("Q_LEGACY_RUNTIME ", clip, " ", bone, " span_deg=", snapped(span, 0.1))
		player.stop()
	assert(player.has_animation("char/pose_preview"), "legacy pose preview was not retained")
	assert(player.get_animation("char/pose_preview").get_track_count() == 23,
		"legacy pose preview must reset the full target pose")
	# The native merged-finger gesture must remain available; the retargeted legacy
	# animation deliberately maps the 19 shared semantic bones, not 30 independent digits.
	assert(player.has_animation("char/hand_gesture"), "native merged-finger gesture was lost")
	var finger := skeleton.find_bone("Fingers_R")
	assert(finger >= 0, "new Q merged right-finger control missing")
	player.play("char/hand_gesture", 0.0)
	var finger_start := skeleton.get_bone_pose_rotation(finger)
	var finger_span := 0.0
	var native := player.get_animation("char/hand_gesture")
	for sample in 33:
		player.seek(native.length * float(sample) / 32.0, true)
		finger_span = maxf(finger_span, rad_to_deg(finger_start.angle_to(skeleton.get_bone_pose_rotation(finger))))
	assert(finger_span > 3.0, "native Q gesture no longer drives merged fingers")
	print("Q_LEGACY_RUNTIME_PASS mapped_bones=19 legacy_clips=5 native_finger_span=", snapped(finger_span, 0.1))
	quit(0)
