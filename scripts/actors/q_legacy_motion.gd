extends Node
## Adds the offline-baked legacy motion library (rest-relative semantic retarget of the
## historical authored Q clips, see `tools/q_rig_migration.py`) to the imported model's
## source AnimationPlayer before CharacterVisualAnimation binds its production library.
## The clips arrive as `legacy_motion/Q_Legacy_*` and are exposed as `legacy_*` actions by
## the wrapper's `authored_clip_layers`; production states stay on the calibrated clips.

const LEGACY_LIBRARY: AnimationLibrary = preload("res://assets/characters/q/q_legacy_motion.tres")
const LEGACY_LIBRARY_NAME := &"legacy_motion"

func _ready() -> void:
	var model := get_parent().get_node_or_null(^"Model") as Node3D
	if model == null:
		push_error("QLegacyMotion: Q/Model is missing.")
		return
	var source: AnimationPlayer = null
	for candidate in model.find_children("*", "AnimationPlayer", true, false):
		source = candidate as AnimationPlayer
		break
	if source == null:
		push_error("QLegacyMotion: imported Q has no source AnimationPlayer.")
		return
	if source.has_animation_library(LEGACY_LIBRARY_NAME):
		return
	var error := source.add_animation_library(LEGACY_LIBRARY_NAME, LEGACY_LIBRARY)
	if error != OK:
		push_error("QLegacyMotion: could not attach the legacy motion library (error %d)." % error)
