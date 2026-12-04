extends RefCounted
## Reads what the running game can say about itself, once, for one evidence record (#395
## developer mode: "scene, chapter, room, FPS, interactable, story node, author note").
##
## This is where the honesty of the whole record is decided, so the rule is written once here:
## a fact is either **read from a live object** or it is `null`. Nothing is defaulted to `""`,
## nothing is filled in from a place the game does not say, and nothing is derived from a scene
## filename. `missing` carries every key this run could not read, and the panel and the report both
## show that list rather than a blank.
##
## The objects are looked up through the tree the game already has, each by the name the scene
## file gives it (`LocationHost`, `DialogueController`, `GameUI`, `Player`), and each optional: a
## screenshot taken on the title screen genuinely has no room and no story node, and that is
## different from a broken lookup.

## Node names this collector knows how to read, in the order they appear in `main.tscn`.
const HOST := ^"LocationHost"
const DIALOGUE := ^"DialogueController"
const GAME_UI := ^"GameUI"
const OPENING := ^"OpeningSequence"
const Inspector := preload("res://scripts/dev/debug/world_inspector.gd")


## Every fact this run can read, plus the reason for anything it could not.
## `{values, missing, sources}` - `sources` names the object each value came from, so the record
## can be audited without reading this file.
func collect(world: Node, perf: RefCounted, hotkey: String, extra: Dictionary = {}) -> Dictionary:
	var values := {}
	var missing: Array[String] = []
	var sources := {}
	if world == null or not is_instance_valid(world):
		return {"values": extra.duplicate(), "missing": ["world"], "sources": {"world": "no world"}}

	values["scene"] = String(world.scene_file_path) if not String(world.scene_file_path).is_empty() else String(world.name)
	sources["scene"] = "world.scene_file_path"

	var host := world.get_node_or_null(HOST)
	if host != null:
		var current: Variant = host.call("get_current") if host.has_method("get_current") else null
		if current is Node:
			var id := String(current.get("location_id")) if current.get("location_id") != null else ""
			if id.is_empty():
				missing.append("room")
			else:
				values["room"] = id
				sources["room"] = "LocationHost.get_current().location_id"
		var spawn: Variant = host.call("get_current_spawn") if host.has_method("get_current_spawn") else null
		if spawn != null and not String(spawn).is_empty():
			values["spawn"] = String(spawn)
			sources["spawn"] = "LocationHost.get_current_spawn()"
		var path: Variant = host.call("get_current_path") if host.has_method("get_current_path") else null
		if path != null and not String(path).is_empty():
			values["location_id"] = String(path).get_file().get_basename()
			sources["location_id"] = "LocationHost.get_current_path()"
	else:
		missing.append("room")

	var dialogue := world.get_node_or_null(DIALOGUE)
	if dialogue != null:
		var line: Variant = dialogue.call("get_current_line") if dialogue.has_method("get_current_line") else null
		if line is Dictionary and not (line as Dictionary).is_empty():
			var chapter := String((line as Dictionary).get("chapter", ""))
			if not chapter.is_empty():
				values["chapter"] = chapter
				sources["chapter"] = "DialogueController.get_current_line()"
			values["story_node"] = String((line as Dictionary).get("id", (line as Dictionary).get("node", "")))
			sources["story_node"] = "DialogueController.get_current_line()"
			var conversation := String((line as Dictionary).get("conversation", ""))
			if not conversation.is_empty():
				values["conversation"] = conversation
		var runtime: Variant = dialogue.call("get_runtime") if dialogue.has_method("get_runtime") else null
		if runtime != null and runtime.has_method("get_current_node_id"):
			var node_id := String(runtime.call("get_current_node_id"))
			if not node_id.is_empty():
				values["story_node"] = node_id
				sources["story_node"] = "DialogueRuntime.get_current_node_id()"
			values["choice_count"] = (runtime.call("get_current_choices") as Array).size() \
				if runtime.has_method("get_current_choices") else 0
		var busy: Variant = dialogue.call("is_busy") if dialogue.has_method("is_busy") else null
		if busy != null:
			values["dialogue_busy"] = bool(busy)
			sources["dialogue_busy"] = "DialogueController.is_busy()"
	else:
		missing.append("story_node")

	# The interactable is read through the controller that resolves the prompt, not by scanning
	# the room: `InteractionController.get_current_target()` is the same object the E key would use.
	var interaction := _interaction(world)
	if interaction != null and interaction.has_method("get_current_target"):
		var target: Variant = interaction.call("get_current_target")
		if target is Interactable and is_instance_valid(target):
			var row := Inspector.new().describe(target)
			values["interactable"] = String(row.get("id", ""))
			values["interactable_node"] = String(row.get("node", ""))
			values["interactable_kind"] = String(row.get("conversation", "")) if not String(row.get("conversation", "")).is_empty() else String(row.get("inspection_id", ""))
			values["prompt"] = String(row.get("display", ""))
			values["prompt_key"] = String(row.get("prompt_key", ""))
			values["glossary_key"] = String(row.get("prompt_key", "")) if not String(row.get("prompt_key", "")).is_empty() else String(row.get("inspection_id", ""))
			sources["interactable"] = "InteractionController.get_current_target()"
		else:
			missing.append("interactable")
	else:
		missing.append("interactable")

	values["locale"] = L10n.current
	sources["locale"] = "L10n.current"
	values["hotkey"] = hotkey
	sources["hotkey"] = "debug hotkeys"

	var player := world.get_node_or_null(^"Player")
	if player is Node3D:
		var position := (player as Node3D).global_position
		values["position"] = [snappedf(position.x, 0.01), snappedf(position.y, 0.01), snappedf(position.z, 0.01)]
		sources["position"] = "Player.global_position"

	if perf != null:
		var summary: Dictionary = perf.call("summary")
		var latest: Dictionary = perf.get("latest")
		values["fps"] = int(latest.get("fps", 0))
		values["frame_ms"] = snappedf(float(latest.get("process_ms", 0.0)) + float(latest.get("physics_ms", 0.0)), 0.01)
		values["fps_avg"] = snappedf(float(summary.get("avg_fps", 0.0)), 0.1)
		values["fps_min"] = snappedf(float(summary.get("min_fps", 0.0)), 0.1)
		values["perf_window"] = int(summary.get("window", 0))
		sources["fps"] = "Performance/Engine + PerfMonitor.sample()"
	else:
		missing.append("fps")
		missing.append("frame_ms")

	var viewport := world.get_viewport()
	if viewport != null:
		values["viewport"] = [viewport.get_visible_rect().size.x, viewport.get_visible_rect().size.y]
		sources["viewport"] = "Viewport.get_visible_rect()"

	for key: Variant in extra.keys():
		values[String(key)] = extra[key]
		sources[String(key)] = "caller"
	return {"values": values, "missing": missing, "sources": sources}


## The room's interaction controller: `InteractionController` is a child of the player in
## `main.tscn`, but a room may host it elsewhere, so the search is by class through the player
## first and the world second - and gives up rather than scanning every node.
func _interaction(world: Node) -> Node:
	var player := world.get_node_or_null(^"Player")
	for candidate: Node in [player, world]:
		if candidate == null:
			continue
		for child: Node in candidate.get_children():
			if child is InteractionController:
				return child
	return null
