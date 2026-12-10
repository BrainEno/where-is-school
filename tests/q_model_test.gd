extends SceneTree
## Approved Q: real imported rig, native motion, reset completeness and live dialogue.
## Run with the pinned standard engine, not a file-format-only substitute:
## godot --headless --path . --script res://tests/q_model_test.gd

const Harness = preload("res://tests/test_harness.gd")
const MODEL := "res://assets/models/q/q_new.gltf"
const WRAPPER := "res://scenes/environment/characters/q.tscn"
const FINGER_CONTROLS := ["Fingers_L", "Fingers_R"]
const SOURCE_CLIPS := ["Q_Idle_Breathing", "Q_Walk", "Q_Jog", "Q_Sit_Idle",
	"Q_Stand_Up", "Q_Talk_Gesture", "Q_Turn_Beat", "Q_Blink", "Q_Talk_Mouth"]
const BOUND_CLIPS := ["idle", "walk", "jog", "sit_idle", "sit_talk", "get_up", "wave", "talk",
	"head_movement", "hand_gesture", "body_lean", "pose_preview", "legacy_idle", "legacy_hand_gesture"]

var _failures: Array[String] = []
var _notes: PackedStringArray = []


# Sample the rendered pose before Skeleton3D restores the unmodified FK pose.
class TextbookProbe extends RefCounted:
	var book: Node3D
	var rig: Skeleton3D
	var wrists: Array[Marker3D] = []
	var hands := PackedInt32Array()
	var head: int
	var rest: Basis
	var pitch := 0.0
	var high := Vector3(-INF, -INF, -INF)
	var low := Vector3(INF, INF, INF)
	var max_wrist_gap := 0.0
	var samples := 0

	func _init(q: CharacterVisualAnimation) -> void:
		book = q.get_node_or_null(^"BiologyTextbook") as Node3D
		rig = q.get_skeleton()
		if book == null or rig == null:
			return
		wrists.assign([book.get_node(^"LeftLeaf/Wrist"), book.get_node(^"RightLeaf/Wrist")])
		hands = PackedInt32Array([rig.find_bone("Hand_R"), rig.find_bone("Hand_L")])
		head = rig.find_bone("Head")
		rest = rig.get_bone_global_rest(head).basis.inverse()
		rig.skeleton_updated.connect(_sample)

	func showing() -> bool:
		return (is_instance_valid(rig) and rig.is_inside_tree()
			and is_instance_valid(book) and book.is_inside_tree() and book.is_visible_in_tree())

	func _sample() -> void:
		if not showing():
			return
		var frame := (rig.get_bone_global_pose(head).basis * rest).orthonormalized()
		pitch = rad_to_deg(asin(clampf(-frame.z.y, -1.0, 1.0)))
		var values := Vector3(pitch, rad_to_deg(atan2(frame.x.y, frame.x.x)), book.position.x)
		high = high.max(values)
		low = low.min(values)
		samples += 1
		for i in wrists.size():
			var position := rig.to_global(rig.get_bone_global_pose(hands[i]).origin)
			max_wrist_gap = maxf(max_wrist_gap, position.distance_to(wrists[i].global_position))

	func sways_over_a_phrase() -> bool:
		var travel := high - low
		return samples >= 8 and travel.x > 7.0 and travel.y > 12.0 and travel.z > 0.025


func _initialize() -> void:
	Harness.arm_watchdog(self, 180.0, "q_model_test.gd")
	call_deferred("_run")


func _run() -> void:
	Harness.ensure_state_autoloads(self)
	Harness.clear_session_state(self)
	Harness.stage = "Q production wrapper"
	var packed := load(WRAPPER) as PackedScene
	var q := packed.instantiate() as CharacterVisualAnimation if packed != null else null
	if q == null:
		Harness.finish(self, ["Q wrapper cannot be instantiated."], "")
		return
	root.add_child(q)
	await process_frame
	if not q.is_bound() or q.get_skeleton() == null:
		Harness.finish(self, ["New Q failed to bind its production animator."], "")
		return
	q.set_process(false)
	_check_import(q)
	_check_bound_library(q)
	_check_motion_and_resets(q)
	q.queue_free()
	await process_frame

	Harness.stage = "Q native diagnostics in the existing preview"
	await _check_preview()
	Harness.stage = "Q in main.tscn"
	await _check_game_integration()
	for note in _notes:
		print("Q_MODEL_NOTE: %s" % note)
	Harness.clear_session_state(self)
	Harness.finish(self, _failures, "new Q has a 29-joint rig, native full-body actions, "
		+ "merged-finger controls, four face morphs, cross-state resets and speaker-driven dialogue.")


func _check_import(q: CharacterVisualAnimation) -> void:
	var model := q.get_node("Model") as Node3D
	_expect(model.scene_file_path == MODEL, "Q/Model does not instance the split production GLTF.")
	_expect(model.transform.is_equal_approx(Transform3D.IDENTITY), "Q has a hidden scale/yaw/ground correction.")
	var skeleton := q.get_skeleton()
	_expect(skeleton.get_bone_count() == 29, "New Q must import all 29 joints.")
	_expect(String(q.get_path_to(skeleton)) == "Model/Q_Armature/Skeleton3D", "Imported Q skeleton path changed.")
	for bone: String in ["Root", "Pelvis", "Spine", "Chest", "Neck", "Head",
		"Clavicle_L", "Clavicle_R", "UpperArm_L", "UpperArm_R",
		"Forearm_L", "Forearm_R", "Hand_L", "Hand_R", "Fingers_L", "Fingers_R",
		"Eye_L", "Eye_R", "Jaw", "Thigh_L", "Thigh_R", "Shin_L", "Shin_R"]:
		_expect(skeleton.find_bone(bone) >= 0, "Q is missing required joint '%s'." % bone)
	var meshes := model.find_children("*", "MeshInstance3D", true, false)
	_expect(meshes.size() == 1, "Split Q should import as one mesh node with four primitives.")
	for node in meshes:
		var mesh := node as MeshInstance3D
		_expect(mesh.skin != null and mesh.get_node_or_null(mesh.skeleton) == skeleton,
			"Q mesh '%s' lost its skin/skeleton binding." % mesh.name)
		_expect(mesh.mesh.get_surface_count() == 4, "Q's four split primitives were not preserved.")
		_expect(mesh.mesh.get_blend_shape_count() == 4, "Q's four face morphs were lost.")
		for surface in mesh.mesh.get_surface_count():
			_expect(mesh.get_active_material(surface) != null,
				"Q surface %d lost its authored material." % surface)
		for shape: String in ["Blink_L", "Blink_R", "Brow_Raise", "Mouth_Open"]:
			var shape_found := false
			for shape_index in mesh.mesh.get_blend_shape_count():
				shape_found = shape_found or mesh.mesh.get_blend_shape_name(shape_index) == shape
			_expect(shape_found, "Q lost face morph '%s'." % shape)
		if mesh.skin != null:
			for bind in mesh.skin.get_bind_count():
				var bone := skeleton.find_bone(String(mesh.skin.get_bind_name(bind)))
				_expect(bone >= 0, "A named Q skin bind points at a missing bone.")
	for finger_control: String in FINGER_CONTROLS:
		_expect(skeleton.find_bone(finger_control) >= 0,
			"Q is missing its merged finger control '%s'." % finger_control)
	var source := model.find_child("AnimationPlayer", true, false) as AnimationPlayer
	_expect(source != null, "The nine supplied Q actions did not import.")
	if source != null:
		_expect(source.autoplay.is_empty() and not source.is_playing(), "Imported and bound Q players would fight.")
		for clip: String in SOURCE_CLIPS:
			_expect(source.has_animation(clip), "Q lost the supplied action '%s'." % clip)
			if source.has_animation(clip):
				_check_paths(source, source.get_animation(clip), true)
	var look := q.get_node("Look") as CharacterLookApplier
	var report := look.get_report()
	_expect(int(report.get("surfaces", 0)) == 4, "Q look must account for all four split surfaces.")
	_expect(int(report.get("replaced", 0)) == 4, "Q look must paint all four atlas surfaces.")
	_expect((report.get("detail_maps", []) as Array).size() == 4,
		"Q albedo/normal detail maps must be applied to all four surfaces.")
	_expect((report.get("rebuilt_meshes", []) as Array).size() == 1,
		"Q blend-shape mesh must receive rest coordinates without losing morph targets.")
	_expect(q.get_node("InteractionAnchor").position.is_equal_approx(Vector3(0, 1.2, 0)),
		"Q's interaction anchor contract changed.")
	_notes.append("import: 29 joints / 4 split primitives / 4 face morphs / 9 native actions / source albedo and normal textures retained under painted shader")

func _check_bound_library(q: CharacterVisualAnimation) -> void:
	var report := q.get_bind_report()
	_expect((report.get("missing", []) as Array).is_empty(), "New Q must resolve every semantic bone.")
	_expect((report.get("posed", []) as Array).is_empty(), "A new Q limb was frozen by the posed-limb guard.")
	_expect((report.get("mirrored", []) as Array).size() == 7, "Q's anatomical sides were not resolved by rest position.")
	var adopted: Dictionary = report.get("authored_clips", {})
	_expect(adopted.size() == 14, "Q did not adopt all fourteen native/retargeted action layers.")
	for clip: String in adopted:
		var info: Dictionary = adopted[clip]
		_expect(bool(info.get("ok", false)) and int(info.get("ignored_tracks", -1)) == 0,
			"Q native clip '%s' dropped a track: %s" % [clip, str(info)])
	var player := q.get_animation_player()
	var expected_paths: Array[String] = []
	for clip: String in BOUND_CLIPS:
		var full := "char/%s" % clip
		_expect(player.has_animation(full), "Q lost runtime action '%s'." % full)
		if not player.has_animation(full):
			continue
		var animation := player.get_animation(full)
		_check_paths(player, animation, false)
		var paths: Array[String] = []
		for track in animation.get_track_count():
			paths.append(String(animation.track_get_path(track)))
		paths.sort()
		if expected_paths.is_empty():
			expected_paths = paths
		_expect(paths == expected_paths, "Q '%s' does not reset the full animated bone set." % clip)
	_notes.append("bound: %d clips, %d reset-complete bone tracks each; no frozen limbs" % [
		BOUND_CLIPS.size(), expected_paths.size()])


func _check_paths(player: AnimationPlayer, animation: Animation, allow_face: bool) -> void:
	var anim_root := player.get_node(player.root_node)
	for track in animation.get_track_count():
		var path := animation.track_get_path(track)
		var node := anim_root.get_node_or_null(NodePath(path.get_concatenated_names()))
		var sub := String(path.get_concatenated_subnames())
		var valid := false
		if node is Skeleton3D and animation.track_get_type(track) == Animation.TYPE_ROTATION_3D:
			valid = (node as Skeleton3D).find_bone(sub) >= 0
		elif allow_face and node is MeshInstance3D and animation.track_get_type(track) == Animation.TYPE_BLEND_SHAPE:
			valid = (node as MeshInstance3D).find_blend_shape_by_name(StringName(sub)) >= 0
		_expect(valid, "Invalid/non-bone Q track '%s' in '%s'." % [path, animation.resource_name])


func _check_motion_and_resets(q: CharacterVisualAnimation) -> void:
	var skeleton := q.get_skeleton()
	var player := q.get_animation_player()
	var transform_before := q.transform
	for clip: String in BOUND_CLIPS:
		if not player.has_animation("char/%s" % clip):
			continue
		player.play("char/%s" % clip, 0.0)
		var animation := player.get_animation("char/%s" % clip)
		for sample in 17:
			player.seek(animation.length * float(sample) / 16.0, true)
			for index in skeleton.get_bone_count():
				var pose := skeleton.get_bone_pose(index)
				_expect(pose.is_finite(), "Q '%s' produces a non-finite bone pose." % clip)
				_expect(pose.origin.distance_to(skeleton.get_bone_rest(index).origin) < 0.001,
					"Q '%s' stretches/translates a bone." % clip)
				_expect(pose.basis.get_scale().is_equal_approx(Vector3.ONE), "Q motion scales a bone.")
		_expect(q.transform.is_equal_approx(transform_before), "Q animation moved the controller's visual transform.")
	for side: String in ["L", "R"]:
		_expect(_rotation_span(q, "walk", "Forearm_%s" % side) > 4.0,
			"Q's %s forearm no longer swings during locomotion." % side)
		_expect(skeleton.find_bone("Fingers_%s" % side) >= 0,
			"Q lost its merged finger control on side %s." % side)
	_expect(_rotation_span(q, "talk", "Hand_R") > 2.0,
		"Q's native talk gesture no longer moves the right hand.")
	_expect(_rotation_span(q, "head_movement", "Head") > 12.0,
		"Q's authored head turn was lost.")
	_expect(_rotation_span(q, "hand_gesture", "Fingers_R") > 3.0,
		"Q's merged right-finger control is not driven by its native gesture.")
	_expect(_rotation_span(q, "idle", "Chest") > 0.5, "Q's breathing is a static pose.")
	_expect(_rotation_span(q, "legacy_hand_gesture", "Forearm_R") > 30.0,
		"Q's legacy right-hand gesture was not retargeted onto the new rig.")
	_expect(_rotation_span(q, "head_movement", "Head") > 12.0,
		"Q's legacy head movement was not retargeted.")
	_expect(_rotation_span(q, "body_lean", "Chest") > 8.0,
		"Q's legacy body lean was not retargeted.")
	_expect(_rotation_span(q, "legacy_idle", "Chest") > 1.0,
		"Q's legacy breathing was not retargeted.")
	# The replacement has no supplied static pose-preview action. Its preview key
	# intentionally maps to Q_Turn_Beat; verify that this action moves the head and
	# that switching back to walk clears that head pose.
	var head_index := skeleton.find_bone("Head")
	var head_rest := skeleton.get_bone_rest(head_index).basis.get_rotation_quaternion()
	player.play("char/head_movement", 0.0)
	var turn_animation := player.get_animation("char/head_movement")
	var max_turn_from_rest := 0.0
	for sample in 17:
		player.seek(turn_animation.length * float(sample) / 16.0, true)
		max_turn_from_rest = maxf(max_turn_from_rest,
			rad_to_deg(skeleton.get_bone_pose_rotation(head_index).angle_to(head_rest)))
	_expect(max_turn_from_rest > 10.0,
		"Q_Turn_Beat did not leave a measurable head pose.")
	player.play("char/walk", 0.0)
	player.seek(0.3, true)
	var switched_pose := skeleton.get_bone_pose_rotation(head_index)
	player.stop()
	player.play("char/walk", 0.0)
	player.seek(0.3, true)
	var fresh_walk_pose := skeleton.get_bone_pose_rotation(head_index)
	_expect(rad_to_deg(switched_pose.angle_to(fresh_walk_pose)) < 0.1,
		"Q retained a head turn after switching back to walk.")
	for finger_control: String in FINGER_CONTROLS:
		var index := skeleton.find_bone(finger_control)
		var switched := skeleton.get_bone_pose_rotation(index)
		player.stop()
		player.play("char/walk", 0.0)
		player.seek(0.3, true)
		var fresh := skeleton.get_bone_pose_rotation(index)
		_expect(rad_to_deg(switched.angle_to(fresh)) < 0.1,
			"Q retained a merged finger pose after switching to walk.")
	player.pause()
	_notes.append("motion: both forearms, right hand, subtle merged-finger motion, breathing and head turn move; controls reset between states")

func _rotation_span(q: CharacterVisualAnimation, clip: String, bone: String) -> float:
	var player := q.get_animation_player()
	var skeleton := q.get_skeleton()
	var index := skeleton.find_bone(bone)
	if index < 0 or not player.has_animation("char/%s" % clip):
		return 0.0
	player.play("char/%s" % clip, 0.0)
	var length := player.get_animation("char/%s" % clip).length
	player.seek(0.0, true)
	var first := skeleton.get_bone_pose_rotation(index)
	var span := 0.0
	for sample in 33:
		player.seek(length * float(sample) / 32.0, true)
		span = maxf(span, rad_to_deg(first.angle_to(skeleton.get_bone_pose_rotation(index))))
	return span


## Exercise the actual existing preview, including face ownership and safe rebind.
func _check_preview() -> void:
	var packed := load("res://scenes/dev/animation_retarget_test/animation_preview.tscn") as PackedScene
	var preview := packed.instantiate()
	root.add_child(preview)
	await _frames(2)
	var q := preview.get_node("Q") as CharacterVisualAnimation
	var bound := q.get_animation_player()
	var source := q.get_node("Model").find_child("AnimationPlayer", true, false) as AnimationPlayer
	var head: MeshInstance3D = null
	for candidate in q.get_node("Model").find_children("*", "MeshInstance3D", true, false):
		var candidate_mesh := candidate as MeshInstance3D
		if candidate_mesh.mesh.get_blend_shape_count() > 0:
			head = candidate_mesh
			break
	var look := q.get_node("Look") as CharacterLookApplier
	var values := PackedFloat32Array()
	for index in head.mesh.get_blend_shape_count():
		values.append(head.get_blend_shape_value(index))
	preview.call("_play", "face_test")
	_expect(source.is_playing() and source.current_animation == "Q_Talk_Mouth",
		"The preview did not play Q's supplied facial diagnostic.")
	_expect(not look.is_processing(), "Q's blink writer competes with the explicit facial diagnostic.")
	var face := source.get_animation("Q_Talk_Mouth")
	var moved := 0.0
	for sample in 17:
		source.seek(face.length * float(sample) / 16.0, true)
		for index in values.size():
			moved = maxf(moved, absf(head.get_blend_shape_value(index) - values[index]))
	_expect(moved > 0.2, "Q's preserved face diagnostic does not move its real imported morphs.")
	preview.call("_play", "walk")
	_expect(not source.is_playing() and look.is_processing(), "Leaving the face diagnostic did not restore writer ownership.")
	for index in values.size():
		_expect(is_equal_approx(head.get_blend_shape_value(index), values[index]),
			"Leaving the face diagnostic stranded a Q facial morph.")
	for clip: String in ["head_movement", "hand_gesture", "body_lean", "pose_preview", "legacy_idle", "legacy_hand_gesture"]:
		preview.call("_play", clip)
		_expect(bound.current_animation == "char/%s" % clip, "The preview cannot select Q's '%s'." % clip)
	preview.call("_bind_all")
	preview.call("_bind_all")
	preview.call("_play", "idle")
	_expect(is_instance_valid(bound) and bound == q.get_animation_player(), "Preview rebind destroyed Q's production-owned player.")
	_expect(bound.get_animation_library(&"char").get_animation_list().size() == BOUND_CLIPS.size(),
		"Preview rebind lost a native Q action.")
	_notes.append("preview: Q_Talk_Mouth morph diagnostic plays; blink/values restored and Q player survives repeated rebind")
	preview.queue_free()
	await _frames(2)


func _check_game_integration() -> void:
	var packed := load("res://scenes/main/main.tscn") as PackedScene
	var main := packed.instantiate()
	main.get_node("OpeningSequence").set("autostart", false)
	root.add_child(main)
	main.get_node("InnerVoiceDirector").set_process(false)
	await _frames(4)
	var host := main.get_node("LocationHost") as LocationHost
	var actor := host.get_current().find_actor(&"q")
	var q := actor.get_character_animator() if actor != null else null
	if q == null:
		_failures.append("The real classroom did not instantiate Q.")
		main.queue_free()
		return
	_expect((q.get_node("Model") as Node3D).scene_file_path == MODEL, "Classroom uses an obsolete Q model.")
	var controller := main.get_node("DialogueController") as DialogueController
	var bridge := main.get_node_or_null("CharacterDialogueAnimation") as CharacterDialogueAnimation
	_expect(bridge != null, "main.tscn has no dialogue animation bridge.")
	var book_check := TextbookProbe.new(q)
	_expect(book_check.book != null and not book_check.showing(),
		"Q should have a textbook ready offstage, not raised on his first line.")
	var actor_pose := actor.transform
	# Real dialogue, not a fabricated line dictionary: drive the same presentation
	# API as the director/UI, then observe who is actually speaking on each line.
	_expect(controller.play_conversation(&"q_wake"), "The real Q opening conversation did not start.")
	await _frames(2)
	var observed_q := false
	var observed_other := false
	var reached_recitation := false
	var reached_reply := false
	for line in 128:
		if not controller.is_busy():
			break
		var current := controller.get_current_line()
		var speaking := String(current.get("speaker_id", "")) == "q" and not bool(current.get("subjective", false))
		await _frames(2)
		_expect(q.is_talking() == speaking, "The Q speech request disagrees with the visible dialogue speaker.")
		match String(current.get("node_id", "")):
			"p_ecosystem_question":
				reached_recitation = true
				await _check_recitation(book_check, controller)
			"q_ecosystem":
				reached_reply = true
				await _check_reply(book_check, "Q's first reply over the book")
		if speaking:
			observed_q = true
			_expect(q.get_current_clip() == "talk", "Q's visible dialogue did not enter its native talk clip.")
			q.report_velocity(Vector3.RIGHT * 1.5)
			_expect(q.get_current_clip() == "walk", "Talking prevented Q from walking.")
			q.clear_reported_velocity()
			_expect(q.get_current_clip() == "talk", "Stopping did not resume the current speech state.")
		else:
			observed_other = true
			_expect(q.get_current_clip() == "idle", "Q keeps gesturing through another speaker's line.")
		if controller.has_pending_choices():
			controller.select_choice(0)
		else:
			controller.advance_presentation()
	_expect(observed_q and observed_other, "The dialogue fixture did not exercise both Q and another speaker.")
	_expect(not controller.is_busy(), "The Q conversation did not finish within its traversal bound.")
	_expect(reached_recitation and reached_reply, "The real opening path did not reach both textbook cues.")
	_expect(actor.transform.is_equal_approx(actor_pose), "Reading moved or turned the body that owns Q.")
	await _frames(2)
	_expect(not q.is_talking() and q.get_current_clip() == "idle", "Closing dialogue stranded Q in talk.")
	await _check_textbook_lifecycle(q, book_check, controller)
	var companion := main.get_node("Companion") as CompanionController
	var capsule := companion.get_node("CollisionShape3D") as CollisionShape3D
	_expect(is_equal_approx((capsule.shape as CapsuleShape3D).height, 1.8)
		and is_equal_approx(capsule.position.y, 0.9), "Q companion collider no longer fits the new standing height.")
	var companion_q := companion.get_character_animator()
	_expect(companion_q != null and (companion_q.get_node("Model") as Node3D).scene_file_path == MODEL,
		"The companion does not use the same new Q wrapper.")
	if companion_q == null:
		main.queue_free()
		return
	_expect(companion_q.motion_profile != null and companion_q.motion_profile == q.motion_profile,
		"Classroom and companion Q do not share the same authored motion resource.")
	_expect(not companion_q.is_talking(), "The hidden companion animated during classroom dialogue.")
	_expect(not companion_q.has_node(^"BiologyTextbook"), "The shared companion wrapper installed a classroom book.")
	var player := main.get_node("Player") as PlayerController
	_expect(host.load_location("res://scenes/locations/corridor/corridor.tscn", &"FromClassroom", player),
		"Q speech test could not enter the actual companion location.")
	_expect(not book_check.showing(), "The classroom book survived the room swap.")
	await _frames(6)
	companion.join()
	await _frames(6)
	_expect(companion.is_with_player(), "Q's real companion placement did not become visible.")
	_expect(controller.play_conversation(&"q_after_dismissal"), "The companion conversation did not start.")
	var companion_speaks := false
	for line in 128:
		if not controller.is_busy():
			break
		await _frames(2)
		var current := controller.get_current_line()
		var speaking := String(current.get("speaker_id", "")) == "q" and not bool(current.get("subjective", false))
		_expect(companion_q.is_talking() == speaking, "Visible companion speech does not follow its real dialogue speaker.")
		if speaking:
			companion_speaks = true
			_expect(companion_q.get_current_clip() == "talk", "Visible companion did not play native talk.")
		if controller.has_pending_choices():
			controller.select_choice(0)
		else:
			controller.advance_presentation()
	_expect(companion_speaks and not controller.is_busy(), "Companion speech was not exercised to completion.")
	await _frames(2)
	_expect(not companion_q.is_talking(), "Companion kept a speech request after dialogue closed.")
	_notes.append("main: q_wake and companion dialogue follow real speakers, hidden Q stays silent, talk yields to walk and resumes")
	main.queue_free()
	await _frames(3)


func _frames(count: int) -> void:
	for frame in count:
		await process_frame


func _check_recitation(probe: TextbookProbe, controller: DialogueController) -> void:
	if probe.book == null:
		return
	var settled := await Harness.wait_until(func() -> bool: return probe.showing() and probe.pitch > 29.0, 3.0)
	_expect(settled, "Q did not bow into the book on the protagonist's reading cue.")
	if not settled:
		return
	probe.samples = 0
	probe.high = Vector3(-INF, -INF, -INF)
	probe.low = Vector3(INF, INF, INF)
	var locale := L10n.current
	_expect(controller.apply_locale("en" if locale != "en" else "zh-CN"), "Cannot switch Q's cue language.")
	_expect(String(controller.get_current_line().get("node_id", "")) == "p_ecosystem_question",
		"Changing language replaced the reading cue rather than re-rendering it.")
	var swept := await Harness.wait_until(probe.sways_over_a_phrase, 4.0)
	_expect(swept and probe.low.x > 24.0, "Q did not nod, sway and carry the book in the recitation loop.")
	controller.apply_locale(locale)
	var span := probe.high - probe.low
	_notes.append("real Q recitation: %.1f鎺?pitch span, %.1f鎺?roll span, %.3f m book sway, %.4f m max wrist gap" % [
		span.x, span.y, span.z, probe.max_wrist_gap])


func _check_reply(probe: TextbookProbe, context: String) -> void:
	var lifted := await Harness.wait_until(func() -> bool: return probe.showing() and probe.pitch < 14.0, 3.0)
	_expect(lifted, "%s did not lift his head with the book still supported." % context)


func _check_textbook_lifecycle(q: CharacterVisualAnimation, probe: TextbookProbe, controller: DialogueController) -> void:
	if probe.book == null:
		return
	var studying := func() -> bool: return probe.showing() and probe.pitch > 29.0
	_expect(await Harness.wait_until(studying, 3.0), "Q did not go back to the book after the first talk.")
	_expect(controller.play_conversation(&"q_studying"), "Could not recall Q to answer from his book.")
	_expect(String(controller.get_current_line().get("node_id", "")) == "qs_call" and studying.call(),
		"Q should still be studying while the protagonist calls him.")
	controller.advance_presentation()
	await _check_reply(probe, "Q's interrupted recitation")
	controller.advance_presentation()
	_expect(await Harness.wait_until(studying, 3.0), "Q did not resume study after the interruption.")

	q.report_velocity(Vector3.RIGHT * 1.5)
	_expect(await Harness.wait_until(func() -> bool: return not probe.showing(), 3.0),
		"The book followed Q into his walk with no grip.")
	_expect(q.get_current_clip() == "walk", "Study interrupted normal movement.")
	q.clear_reported_velocity()
	_expect(await Harness.wait_until(studying, 3.0), "Q did not pick up his study again at rest.")
	_expect(probe.max_wrist_gap < 0.009, "At least one rendered wrist drifted away from its cover: %.4f m." % probe.max_wrist_gap)

	var state := root.get_node(^"GameState")
	var snapshot: Dictionary = state.get_snapshot()
	state.set_flag(StoryFlags.CLASS_DISMISSED, true)
	_expect(await Harness.wait_until(func() -> bool: return not probe.showing(), 3.0),
		"Q kept reciting after dismissal.")
	state.replace_snapshot(snapshot)
	_expect(await Harness.wait_until(studying, 3.0), "The restored first-talk flag did not restore Q's book.")


func _expect(condition: bool, message: String) -> void:
	if not condition and not _failures.has(message):
		_failures.append(message)
