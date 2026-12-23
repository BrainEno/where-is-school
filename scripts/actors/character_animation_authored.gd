class_name CharacterAnimationAuthored
extends RefCounted
## Authored animation layer adoption, pose-reset completion, and rig summary formatting
## for CharacterAnimation.


static func adopt_authored_layers(
	model_root: Node3D,
	player: AnimationPlayer,
	clip_name: String,
	layer_names: PackedStringArray,
	profile: CharacterMotionProfile = null,
	faces_negative_z: bool = false
) -> Dictionary:
	var failed := {"ok": false, "clip": clip_name, "layers": layer_names}
	var library: AnimationLibrary = null
	if player.has_animation_library(CharacterAnimation.LIBRARY_NAME):
		library = player.get_animation_library(CharacterAnimation.LIBRARY_NAME)
	if library == null or not library.has_animation("idle"):
		failed["reason"] = "'%s' is not bound on this player; call bind() first" % clip_name
		return failed
	if layer_names.is_empty():
		failed["reason"] = "no layers were named"
		return failed
	var skeletons := CharacterAnimation.skeletons_in(model_root)
	if skeletons.is_empty():
		failed["reason"] = "the model has no Skeleton3D"
		return failed
	var skeleton := skeletons[0]
	var source := authored_player(model_root, player)
	if source == null:
		failed["reason"] = "the model carries no AnimationPlayer of its own"
		return failed
	var source_root := source.get_node_or_null(source.root_node)
	var layers: Array[Animation] = []
	var layer_tracks: Array[Dictionary] = []
	var start := INF
	var finish := -INF
	var ignored := 0
	for layer_name in layer_names:
		if not source.has_animation(layer_name):
			failed["reason"] = "the model has no clip named '%s'" % layer_name
			return failed
		var layer := source.get_animation(layer_name)
		var tracks := {}
		for track in layer.get_track_count():
			var path := layer.track_get_path(track)
			var target: Node = null
			if source_root != null:
				target = source_root.get_node_or_null(NodePath(path.get_concatenated_names()))
			var bone := String(path.get_concatenated_subnames())
			if (
				layer.track_get_type(track) != Animation.TYPE_ROTATION_3D
				or target != skeleton
				or skeleton.find_bone(bone) < 0
				or layer.track_get_key_count(track) == 0
			):
				ignored += 1
				continue
			tracks[bone] = track
			start = minf(start, layer.track_get_key_time(track, 0))
			finish = maxf(finish, layer.track_get_key_time(track, layer.track_get_key_count(track) - 1))
		if tracks.is_empty():
			failed["reason"] = "'%s' moves no bone of %s" % [layer_name, skeleton.name]
			return failed
		layers.append(layer)
		layer_tracks.append(tracks)
	var source_span := finish - start
	var tempo := profile.tempo_for(clip_name) if profile != null else 1.0
	var length := maxf(source_span * tempo, 1.0 / CharacterAnimation.AUTHORED_SAMPLE_RATE)
	var skeleton_path := String(model_root.get_path_to(skeleton))
	var written: Array[String] = []
	var bound := library.get_animation(clip_name if library.has_animation(clip_name) else "idle")
	var rig := CharacterAnimation.resolve_rig(skeleton, true, faces_negative_z)
	var canonical_for := {}
	for canonical: String in rig["resolved"]:
		canonical_for[rig["resolved"][canonical]] = canonical
	for track in bound.get_track_count():
		written.append(String(bound.track_get_path(track).get_concatenated_subnames()))
	var authored: Array[String] = []
	for tracks: Dictionary in layer_tracks:
		for bone: String in tracks:
			if not authored.has(bone):
				authored.append(bone)
			if not written.has(bone):
				written.append(bone)
	var samples := maxi(int(round(length * CharacterAnimation.AUTHORED_SAMPLE_RATE)), 1)
	var animation := Animation.new()
	animation.length = length
	animation.loop_mode = Animation.LOOP_LINEAR
	for bone: String in written:
		var bone_index := skeleton.find_bone(bone)
		var rest := skeleton.get_bone_rest(bone_index).basis.get_rotation_quaternion()
		var track := animation.add_track(Animation.TYPE_ROTATION_3D)
		animation.track_set_path(track, NodePath("%s:%s" % [skeleton_path, bone]))
		var posture := Vector3.ZERO
		if profile != null and canonical_for.has(bone):
			posture = profile.posture_for(String(canonical_for[bone]))
		var frame := CharacterAnimation.semantic_frame(skeleton, bone_index, faces_negative_z)
		var calibrated := (
			rest * frame * CharacterAnimation.offset_rotation(posture) * frame.inverse()
		).normalized()
		if not authored.has(bone):
			animation.rotation_track_insert_key(track, 0.0, calibrated)
			animation.rotation_track_insert_key(track, length, calibrated)
			continue
		var inverse_rest := rest.inverse()
		for sample in samples + 1:
			var time := length * float(sample) / float(samples)
			var pose := calibrated
			for index in layers.size():
				var tracks: Dictionary = layer_tracks[index]
				if not tracks.has(bone):
					continue
				var source_time := start + source_span * float(sample) / float(samples)
				var keyed := layers[index].rotation_track_interpolate(int(tracks[bone]), source_time)
				pose = pose * (inverse_rest * keyed)
			animation.rotation_track_insert_key(track, time, pose.normalized())
	if library.has_animation(clip_name):
		library.remove_animation(clip_name)
	library.add_animation(clip_name, animation)
	return {
		"ok": true,
		"clip": clip_name,
		"layers": layer_names,
		"bones": authored,
		"held": written.size() - authored.size(),
		"length": length,
		"samples": samples + 1,
		"ignored_tracks": ignored,
	}


static func complete_pose_resets(model_root: Node3D, player: AnimationPlayer) -> void:
	if not player.has_animation_library(CharacterAnimation.LIBRARY_NAME):
		return
	var skeletons := CharacterAnimation.skeletons_in(model_root)
	if skeletons.is_empty():
		return
	var skeleton := skeletons[0]
	var library := player.get_animation_library(CharacterAnimation.LIBRARY_NAME)
	var paths: Array[NodePath] = []
	for clip in library.get_animation_list():
		var animation := library.get_animation(clip)
		for track in animation.get_track_count():
			var path := animation.track_get_path(track)
			if animation.track_get_type(track) == Animation.TYPE_ROTATION_3D and not paths.has(path):
				paths.append(path)
	for clip in library.get_animation_list():
		var animation := library.get_animation(clip)
		for path in paths:
			if animation.find_track(path, Animation.TYPE_ROTATION_3D) >= 0:
				continue
			var index := skeleton.find_bone(String(path.get_concatenated_subnames()))
			if index < 0:
				push_error("CharacterAnimation: authored reset points at missing bone '%s'." % path)
				continue
			var rest := skeleton.get_bone_rest(index).basis.get_rotation_quaternion()
			var track := animation.add_track(Animation.TYPE_ROTATION_3D)
			animation.track_set_path(track, path)
			animation.rotation_track_insert_key(track, 0.0, rest)
			animation.rotation_track_insert_key(track, animation.length, rest)


static func authored_player(model_root: Node, player: AnimationPlayer) -> AnimationPlayer:
	for node in model_root.find_children("*", "AnimationPlayer", true, false):
		if node != player:
			return node as AnimationPlayer
	return null


static func describe(report: Dictionary) -> String:
	if not bool(report.get("ok", false)):
		return "not bound: %s" % String(report.get("reason", "unknown"))
	var resolved: Dictionary = report["resolved"]
	var missing: Array = report["missing"]
	var clips: Dictionary = report["clips"]
	var parts: PackedStringArray = []
	for clip_name in clips:
		var info: Dictionary = clips[clip_name]
		parts.append(
			"%s %d/%d tracks %.1fs%s"
			% [
				clip_name,
				int(info["tracks"]),
				int(info["requested"]),
				float(info["length"]),
				"" if bool(info.get("loops", true)) else " once",
			]
		)
	var posed: Array = report.get("posed", [])
	var mirrored: Array = report.get("mirrored", [])
	var twists: Dictionary = report.get("twist_degrees", {})
	var widest := 0.0
	for canonical in twists:
		widest = maxf(widest, absf(float(twists[canonical])))
	return (
		"%d bone(s) resolved, %d not on this rig (%s), held at their modelled pose: %s, "
		% [
			resolved.size(),
			missing.size(),
			", ".join(PackedStringArray(missing)) if not missing.is_empty() else "none",
			", ".join(PackedStringArray(posed)) if not posed.is_empty() else "none",
		]
		+ "sides mirrored: %s, local axes twisted up to %.1f°, motion profile: %s | %s" % [
			", ".join(PackedStringArray(mirrored)) if not mirrored.is_empty() else "none",
			widest,
			String(report.get("profile", "")) if not String(report.get("profile", "")).is_empty() else "none",
			" | ".join(parts),
		]
	)


static func profiled_keys(
	clip_name: String,
	spec: Dictionary,
	canonical: String,
	profile: CharacterMotionProfile
) -> Array:
	var tracks: Dictionary = spec["tracks"]
	var base: Array = tracks.get(canonical, [])
	if profile == null:
		return base
	base = profile.base_keys(clip_name, canonical, base)
	var layer := profile.layer_keys(clip_name, canonical)
	var posture := profile.posture_for(canonical)
	if base.is_empty() and layer.is_empty() and posture.is_zero_approx():
		return []
	var length := float(spec["length"])
	var times: Array[float] = [0.0, length]
	for key: Array in base:
		if not times.has(float(key[0])):
			times.append(float(key[0]))
	for key: Array in layer:
		var time := clampf(float(key[0]), 0.0, length)
		if not times.has(time):
			times.append(time)
	times.sort()
	var amplitude := profile.amplitude_for(clip_name, canonical)
	var keys: Array = []
	for time: float in times:
		var weight := profile.posture_weight_at(clip_name, time / length if length > 0.0 else 0.0)
		var offset := (
			CharacterMotionProfile.sample(base, time) * amplitude
			+ CharacterMotionProfile.sample(layer, time)
			+ posture * weight
		)
		keys.append([time, offset])
	return keys


static func posed_limbs(skeleton: Skeleton3D, resolved: Dictionary) -> Array[String]:
	var posed: Array[String] = []
	for canonical: String in CharacterAnimation.HANGING_LIMBS:
		if not resolved.has(canonical):
			continue
		var index := skeleton.find_bone(String(resolved[canonical]))
		var along := skeleton.get_bone_global_rest(index).basis.y.normalized()
		if along.dot(Vector3.DOWN) < CharacterAnimation.HANGING_MIN_COS:
			posed.append(canonical)
	return posed


static func animated_bones(resolved: Dictionary, specs: Dictionary) -> Array[String]:
	var wanted := {}
	for clip_name in specs:
		var tracks: Dictionary = specs[clip_name]["tracks"]
		for canonical in tracks:
			wanted[canonical] = true
	var ordered: Array[String] = []
	for canonical: String in CharacterAnimation.BONE_ALIASES:
		if wanted.has(canonical) and resolved.has(canonical):
			ordered.append(canonical)
	return ordered
