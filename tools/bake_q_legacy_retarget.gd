extends SceneTree
## Deterministically bake the five bone-only legacy Q clips onto the new 29-bone rig.
## Q_Face_Test is intentionally excluded: its Q_Head morph target does not exist on the
## new topology. The new model keeps its own Blink/Mouth native morph animations.

const Retarget = preload("res://scripts/actors/animation_retarget.gd")
const OLD_MODEL := "res://assets/models/q/new-Q.glb"
const NEW_MODEL := "res://assets/models/q/q_new.gltf"
const OUTPUT := "res://assets/characters/q/q_legacy_retarget.tres"
const CLIPS := [
	"Q_Casual_Hand_Gesture",
	"Q_Head_Movement",
	"Q_Idle_Breathing",
	"Q_Pose_Preview",
	"Q_Slight_Body_Lean",
]
const EXPECTED_MAPPED_BONES := 19

func _initialize() -> void:
	call_deferred("_run")

func _find(root_node: Node, type_name: String) -> Node:
	for candidate in root_node.find_children("*", type_name, true, false):
		return candidate
	return null

func _run() -> void:
	var old_packed := load(OLD_MODEL) as PackedScene
	var new_packed := load(NEW_MODEL) as PackedScene
	assert(old_packed != null and new_packed != null, "old and new Q models must both import")
	var old_root := old_packed.instantiate()
	var new_root := new_packed.instantiate()
	root.add_child(old_root)
	root.add_child(new_root)
	await process_frame

	var source := _find(old_root, "Skeleton3D") as Skeleton3D
	var target := _find(new_root, "Skeleton3D") as Skeleton3D
	var source_player := _find(old_root, "AnimationPlayer") as AnimationPlayer
	assert(source != null and target != null and source_player != null,
		"legacy source skeleton/player or new target skeleton missing")

	var mapping := Retarget.map_bones(source, target)
	assert(mapping.pairs.size() == EXPECTED_MAPPED_BONES,
		"semantic rig mapping changed: expected %d, got %d" % [EXPECTED_MAPPED_BONES, mapping.pairs.size()])
	for clip: String in CLIPS:
		assert(source_player.has_animation(clip), "legacy Q is missing required clip: " + clip)
		assert(source_player.get_animation(clip).get_track_count() > 0,
			"legacy Q clip has no source tracks: " + clip)

	var report := Retarget.bake(
		source,
		source_player,
		target,
		CLIPS,
		30.0,
		NodePath(new_root.get_path_to(target))
	)
	assert(report.library != null and report.clips.size() == CLIPS.size(),
		"not all legacy Q clips were baked")
	for clip: String in CLIPS:
		var info: Dictionary = report.clips[clip]
		assert(int(info.get("tracks", 0)) == EXPECTED_MAPPED_BONES,
			"clip does not reset every mapped bone: " + clip)
		print("Q_LEGACY_BAKE ", clip, " ", info)

	var error := ResourceSaver.save(report.library, OUTPUT)
	assert(error == OK, "failed to save retarget library: %d" % error)
	print("Q_LEGACY_RETARGET_PASS mapped=%d clips=%d output=%s" % [
		mapping.pairs.size(), CLIPS.size(), OUTPUT
	])
	quit(0)
