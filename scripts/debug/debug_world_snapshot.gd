extends RefCounted
## What the game can say about itself at one moment - the facts an evidence report is made
## of, and the facts the overlay prints.
##
## Every field is read from the running world through the owner that already keeps it; none
## of it is guessed, and a missing owner produces an explicit `""` or `null` rather than a
## plausible-looking value:
##
## | Field            | Owner                                                        |
## |------------------|--------------------------------------------------------------|
## | location, room   | `LocationHost.get_current()` → `LocationRoot.location_id`      |
## | player position  | `Player`'s `global_position`, when it is a `Node3D`            |
## | camera transform | `Camera3D.global_transform`, and the rig's own framing state   |
## | dialogue node    | `DialogueRuntime.get_current_node_id()` + conversation id      |
## | flags            | `GameState.get_snapshot()` - story flags only, never the save   |
## | interactables    | `LocationRoot.get_interactables()`                             |
## | outline target   | `InteractionController.get_current_target()`                   |
## | chapter          | the running dialogue's graph chapter, from `DialogueController` |
##
## Nothing here writes. `capture()` only reads, which is what makes it safe to call from a
## key that is supposed to mark a problem without changing the state it is describing.

const SNAPSHOT_VERSION := 1


## One reading of the world. `world` is `main.tscn`'s root (or anything with the same known
## children); a missing child is reported, not invented.
static func capture(world: Node, extra: Dictionary = {}) -> Dictionary:
	var report := {
		"version": SNAPSHOT_VERSION,
		"at_unix": int(Time.get_unix_time_from_system()),
		"at_iso": _iso_time(),
		"location_id": "",
		"location_name": "",
		"chapter": "",
		"conversation": "",
		"node_id": "",
		"choice_count": 0,
		"objective_key": "",
		"player": {},
		"camera": {},
		"flags": {},
		"targets": [],
		"target": "",
		"fps": {},
	}
	if world == null:
		report["missing"] = "world"
		return report
	var host := world.get_node_or_null(^"LocationHost")
	if host != null and host.has_method("get_current"):
		var location: Variant = host.call("get_current")
		if location != null and is_instance_valid(location):
			report["location_id"] = _property_text(location, "location_id")
			report["location_name"] = _place_name(_property_text(location, "location_id"))
			report["targets"] = _targets(location)
	var player := world.get_node_or_null(^"Player")
	if player is Node3D:
		var body := player as Node3D
		report["player"] = {
			"position": body.global_position,
			"rotation_y": body.global_rotation.y,
		}
	var camera := world.get_node_or_null(^"CameraRig/Camera3D")
	if camera is Camera3D:
		var eye := (camera as Camera3D).global_transform
		report["camera"] = {
			"position": eye.origin,
			"forward": -eye.basis.z,
			"fov": (camera as Camera3D).fov,
		}
	var controller := world.get_node_or_null(^"DialogueController")
	if controller != null and controller.has_method("get_runtime"):
		var runtime: Variant = controller.call("get_runtime")
		if runtime != null and is_instance_valid(runtime):
			report["conversation"] = String(runtime.call("get_active_conversation_id"))
			report["node_id"] = String(runtime.call("get_current_node_id"))
			if runtime.has_method("is_active") and bool(runtime.call("is_active")):
				var choices: Array = runtime.call("get_available_choice_ids")
				report["choice_count"] = choices.size()
			if runtime.has_method("get_current_line"):
				var line: Dictionary = runtime.call("get_current_line")
				report["line_speaker"] = String(line.get("speaker_id", ""))
		report["chapter"] = _chapter_of(controller, String(report["conversation"]))
	var state: Node = world.get_tree().root.get_node_or_null(^"GameState") if world.is_inside_tree() else null
	if state != null and state.has_method("get_snapshot"):
		var snapshot: Variant = state.call("get_snapshot")
		if snapshot is Dictionary:
			# Story flags are the snapshot itself (`GameState.get_snapshot()`); the save's
			# payload is never read or copied into a report.
			var flags: Dictionary = (snapshot as Dictionary).duplicate(true)
			report["flags"] = flags
			report["objective_key"] = String(flags.get(StoryFlags.OBJECTIVE_KEY, ""))
	var interaction := world.get_node_or_null(^"Player/InteractionController")
	if interaction != null and interaction.has_method("get_current_target"):
		var target: Variant = interaction.call("get_current_target")
		if target != null and is_instance_valid(target):
			report["target"] = _property_text(target, "interact_id")
	for key: Variant in extra:
		if not report.has(key):
			report[key] = extra[key]
	return report


static func _chapter_of(controller: Node, conversation: String) -> String:
	if conversation.is_empty() or not controller.has_method("get_dialogue_library"):
		return ""
	var library: Variant = controller.call("get_dialogue_library")
	if library == null or not is_instance_valid(library):
		return ""
	var graph: Variant = library.call("get_graph", StringName(conversation))
	if graph != null and is_instance_valid(graph):
		return _property_text(graph, "chapter")
	return ""


## The interactables the current room really has, with the ids their owner already holds.
## This is not a scene-tree scan: `LocationRoot.get_interactables()` is the room's own list.
## A node's own script property as text. `Object.get()` takes no default and answers null for a
## missing property, which `String()` refuses - so the null is handled here, once.
static func _property_text(object: Object, property: String) -> String:
	if object == null:
		return ""
	var value: Variant = object.get(property)
	return "" if value == null else String(value)


static func _targets(location: Variant) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	if location == null or not location.has_method("get_interactables"):
		return out
	for node: Variant in location.call("get_interactables"):
		var item := node as Node
		if item == null or not is_instance_valid(item):
			continue
		out.append({
			"id": _property_text(item, "interact_id"),
			"node": String(item.name),
			"inspection": _property_text(item, "inspection_id"),
			"prompt_key": _property_text(item, "prompt_key"),
			"speaker": _property_text(item, "speaker_id"),
			"route": _property_text(item, "conversation_route"),
			"enabled": bool(item.get("interaction_enabled")),
			"parent": String(item.get_parent().name) if item.get_parent() != null else "",
		})
	return out


## `place.<id>` in the player's language, or the id itself when the table has no row.
static func _place_name(location_id: String) -> String:
	if location_id.is_empty():
		return ""
	var key := "place.%s" % location_id
	var text := L10n.t(key)
	return location_id if text.is_empty() or text == key else text


static func _iso_time() -> String:
	var zone := Time.get_time_zone_from_system()
	var moment := Time.get_datetime_dict_from_unix_time(
		int(Time.get_unix_time_from_system()) + int(zone.get("bias", 0)) * 60
	)
	return "%04d-%02d-%02dT%02d:%02d:%02d" % [
		int(moment["year"]), int(moment["month"]), int(moment["day"]),
		int(moment["hour"]), int(moment["minute"]), int(moment["second"]),
	]


## The one line an overlay prints for a snapshot, kept short on purpose: the full report is
## the JSON file, not the game's screen.
static func short_line(report: Dictionary) -> String:
	var place := String(report.get("location_name", ""))
	if place.is_empty():
		place = String(report.get("location_id", "")) if not String(report.get("location_id", "")).is_empty() else "—"
	var chapter := String(report.get("chapter", ""))
	var node_id := String(report.get("node_id", ""))
	var where := place
	if not chapter.is_empty():
		where += " · %s" % chapter
	if not node_id.is_empty():
		where += "/%s" % node_id
	return where
