extends Node
## Adds the offline-baked, rest-relative legacy Q clips to the imported model's source player
## before CharacterVisualAnimation (the parent) binds its production AnimationLibrary.

const LEGACY_LIBRARY: AnimationLibrary = preload("res://assets/characters/q/q_legacy_retarget.tres")
const LEGACY_LIBRARY_NAME := &"legacy_retarget"

func _ready() -> void:
	var model := get_parent().get_node_or_null(^"Model") as Node3D
	if model == null:
		push_error("QLegacyAnimationBridge: Q/Model is missing.")
		return
	var source: AnimationPlayer = null
	for candidate in model.find_children("*", "AnimationPlayer", true, false):
		source = candidate as AnimationPlayer
		break
	if source == null:
		push_error("QLegacyAnimationBridge: imported Q has no source AnimationPlayer.")
		return
	if source.has_animation_library(LEGACY_LIBRARY_NAME):
		push_error("QLegacyAnimationBridge: legacy library is already attached.")
		return
	var error := source.add_animation_library(LEGACY_LIBRARY_NAME, LEGACY_LIBRARY)
	if error != OK:
		push_error("QLegacyAnimationBridge: could not attach retargeted Q clips (error %d)." % error)
		return
	print("QLegacyAnimationBridge: attached %d rest-relative legacy clips." % LEGACY_LIBRARY.get_animation_list().size())
