class_name GameSessionHelpers
extends RefCounted
## Stateless snapshot, world-binding, quarantine, and report helpers for GameSession.
## Extracted so GameSession focuses on the new-game transaction and scene flow.


static func blank_report(
	fallback_save_path: String,
	fallback_broken_path: String,
	world_scene: String
) -> Dictionary:
	return {
		"ok": false,
		"reason": "",
		"detail": "",
		"steps": PackedStringArray(),
		"rollback": PackedStringArray(),
		"had_save": false,
		"had_world": false,
		"staged_path": "",
		"staged_removed": false,
		"save_path": fallback_save_path,
		"broken_path": fallback_broken_path,
		"recovery_path": "",
		"leftovers": [],
		"scene": "",
		"scene_error": 0,
		"world_scene": world_scene,
		"save_left": false,
		"leftover_flags": 0,
		"leftover_entries": 0,
		"kept_quarantine": false,
		"quarantine_lost": false,
		"strays_removed": [],
	}


static func find_world(tree: SceneTree) -> Node:
	if tree.current_scene != null:
		return tree.current_scene if is_world(tree.current_scene) else null
	for child in tree.root.get_children():
		if is_world(child):
			return child
	return null


static func is_world(node: Node) -> bool:
	return node != null and node.get_node_or_null(^"OpeningSequence") != null


static func silence_world(world: Node, save: Node) -> void:
	if world != null and is_instance_valid(world):
		var director := world.get_node_or_null(^"OpeningSequence")
		if director != null and "autosave_enabled" in director:
			director.set("autosave_enabled", false)
	if save != null and save.has_method("unbind_world"):
		save.call("unbind_world")


static func restore_world(world: Node, save: Node, autosave: bool = true) -> void:
	if world == null or not is_instance_valid(world):
		return
	var director := world.get_node_or_null(^"OpeningSequence")
	if director != null and "autosave_enabled" in director:
		director.set("autosave_enabled", autosave)
	if save != null and save.has_method("bind_world"):
		save.call("bind_world", world)


static func snapshot_session(owner: Node) -> Dictionary:
	var snapshot := {"flags": {}, "entries": []}
	var game_state := owner.get_node_or_null(^"/root/GameState")
	if game_state != null:
		snapshot["flags"] = (game_state.call("get_snapshot") as Dictionary).duplicate(true)
	var narrative := owner.get_node_or_null(^"/root/NarrativeState")
	if narrative != null:
		var serialized: Dictionary = narrative.call("to_snapshot")
		snapshot["entries"] = (serialized.get("entries", []) as Array).duplicate(true)
	return snapshot


static func restore_session(owner: Node, snapshot: Dictionary) -> bool:
	var restored := true
	var game_state := owner.get_node_or_null(^"/root/GameState")
	if game_state != null:
		game_state.call("replace_snapshot", (snapshot.get("flags", {}) as Dictionary).duplicate(true))
	var narrative := owner.get_node_or_null(^"/root/NarrativeState")
	if narrative != null:
		var result: Dictionary = narrative.call(
			"restore_snapshot", {"entries": (snapshot.get("entries", []) as Array).duplicate(true)}
		)
		restored = result.get("ok", false) == true
	return restored


static func clear_session(owner: Node) -> void:
	var game_state := owner.get_node_or_null(^"/root/GameState")
	if game_state != null:
		game_state.call("clear")
	var narrative := owner.get_node_or_null(^"/root/NarrativeState")
	if narrative != null:
		narrative.call("clear")
	release_held_inputs()


static func leftovers(
	owner: Node,
	save: Node,
	quarantine_before: PackedByteArray,
	fallback_broken_path: String
) -> Dictionary:
	var found := {
		"save": false,
		"flags": 0,
		"entries": 0,
		"quarantine_kept": false,
		"quarantine_lost": false,
	}
	if save != null and save.has_method("has_save"):
		found["save"] = bool(save.call("has_save"))
	var game_state := owner.get_node_or_null(^"/root/GameState")
	if game_state != null:
		found["flags"] = (game_state.call("get_snapshot") as Dictionary).size()
	var narrative := owner.get_node_or_null(^"/root/NarrativeState")
	if narrative != null:
		found["entries"] = (narrative.call("get_entries") as Array).size()

	var after := read_quarantine(save, fallback_broken_path)
	found["quarantine_kept"] = not after.is_empty()
	if quarantine_before.is_empty():
		found["quarantine_lost"] = false
	else:
		found["quarantine_lost"] = after != quarantine_before
		found["quarantine_kept"] = not found["quarantine_lost"]
	return found


static func read_quarantine(save: Node, fallback_broken_path: String) -> PackedByteArray:
	var path := save_constant(save, "BROKEN_PATH", fallback_broken_path)
	if not FileAccess.file_exists(path):
		return PackedByteArray()
	return FileAccess.get_file_as_bytes(path)


static func save_constant(save: Node, const_name: String, fallback: String) -> String:
	if save == null:
		return fallback
	var script := save.get_script() as Script
	if script == null:
		return fallback
	var constants := script.get_script_constant_map()
	if constants.has(const_name):
		return String(constants[const_name])
	return fallback


static func release_held_inputs() -> void:
	for action: StringName in InputMap.get_actions():
		if Input.is_action_pressed(action):
			Input.action_release(action)


static func perform_rollback(
	owner: Node,
	report: Dictionary,
	save: Node,
	world: Node,
	snapshot: Dictionary,
	reason: String,
	title_scene: String,
	go_to_title: Callable
) -> PackedStringArray:
	var tree := owner.get_tree()
	var rollback: PackedStringArray = []
	if not restore_session(owner, snapshot):
		push_error("Session: the session could not be put back after '%s'." % reason)
		rollback.append("state_restore_failed")
	else:
		rollback.append("state_restored")

	var staged_path := String(report.get("staged_path", ""))
	if save != null and not staged_path.is_empty():
		var restored: Dictionary = save.call("restore_staged", staged_path)
		report["recovery_path"] = String(restored.get("path", ""))
		if bool(restored.get("ok", false)):
			rollback.append("save_restored")
			var kept: Array = []
			for path: Variant in report.get("leftovers", []):
				if String(path) != staged_path:
					kept.append(path)
			report["leftovers"] = kept
		else:
			report["recovery_path"] = staged_path
			rollback.append("save_restore_failed")
			push_error(
				"Session: the staged save could not be put back: %s"
				% String(restored.get("detail", ""))
			)

	if world != null and is_instance_valid(world):
		restore_world(world, save)
		rollback.append("world_restored")

	if save != null and save.has_method("suspend_writes"):
		save.call("suspend_writes", false)
	rollback.append("writes_released")

	if tree.current_scene != null and tree.current_scene.scene_file_path == title_scene:
		rollback.append("stayed_on_title")
	elif world != null and is_instance_valid(world) and tree.current_scene == world:
		rollback.append("stayed_in_world")
	else:
		var error := int(go_to_title.call(title_scene, "the title screen"))
		report["scene_error"] = error
		rollback.append("title_entered" if error == OK else "title_failed")
	return rollback


static func scene_id(scene: String, main_scene: String, intro_scene: String, title_scene: String) -> String:
	if scene == main_scene:
		return "world"
	if scene == intro_scene:
		return "intro"
	if scene == title_scene:
		return "title"
	return "other"
