class_name RhizomeRoomHooks
extends RefCounted
## Lightweight runtime dispatcher attaching prologue rhizome controllers when
## the player enters relevant rooms (#534, #535).

const BullyPresenceScript = preload("res://scripts/world/bully_presence.gd")
const NameFlow = preload("res://scripts/narrative/name_identity_flow.gd")


static func on_location_entered(location: LocationRoot, _spawn: StringName, owner: Node) -> void:
	if location == null or owner == null:
		return
	var state := owner.get_node_or_null(^"/root/GameState")
	if state == null:
		return
	if location.location_id == &"corridor":
		BullyPresenceScript.attach_to_corridor(location, state)
	elif location.location_id == &"archive":
		NameFlow.evaluate_archive_entrance(state)
