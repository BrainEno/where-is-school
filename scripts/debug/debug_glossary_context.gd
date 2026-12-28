extends RefCounted
## Location-context resolver for `DebugGlossary`.
##
## Walks the active `LocationRoot` on demand to discover locale keys used by the
## current place (`place.<id>`, `objective.*`, nearby prompts, building/prop keys,
## and `dialogue_id` hints) so the glossary can prioritize and describe them without
## hardcoding a duplicate list of rooms or mutating any shipped locale file.

const Spatial := preload("res://scripts/debug/debug_minimap_spatial.gd")


## Returns `{location_id, location_name, buildings, keys, key_contexts}`.
static func collect_location_context(scene: Node) -> Dictionary:
	var result := {
		"location_id": "",
		"location_name": "",
		"buildings": [] as Array[String],
		"keys": [] as Array[String],
		"key_contexts": {} as Dictionary,
	}
	if scene == null or not is_instance_valid(scene):
		return result
	var host := MinimapSnapshot.resolve_location_host(scene)
	var location := MinimapSnapshot.get_current_location(host)
	if location == null or not is_instance_valid(location):
		return result
	var loc_id := MinimapSnapshot.get_location_id(location)
	result["location_id"] = loc_id
	var place_key := "place." + loc_id
	result["location_name"] = L10n.t(place_key) if not loc_id.is_empty() and L10n.has_key(place_key) else loc_id

	var key_contexts: Dictionary = {}
	var key_list: Array[String] = []
	if not loc_id.is_empty() and L10n.has_key(place_key):
		_record_key(key_list, key_contexts, place_key, location, "当前地点名")
	var loc_suffix := loc_id
	for k: String in L10n.keys(L10n.current):
		if k.begins_with("place.") and k == place_key:
			_record_key(key_list, key_contexts, k, location, "当前地点名")
		elif not loc_suffix.is_empty() and (
			k == "objective." + loc_suffix
			or k.begins_with("objective." + loc_suffix + "_")
			or k.begins_with("objective." + loc_suffix + ".")
			or k.begins_with("place." + loc_suffix + ".")
		):
			_record_key(key_list, key_contexts, k, location, "地点/目标相关键")

	var buildings: Array[String] = []
	for b: Dictionary in Spatial.collect_buildings(location):
		var lbl := String(b.get("label", ""))
		var bname := String(b.get("name", ""))
		if not lbl.is_empty() and lbl not in buildings:
			buildings.append(lbl)
		var bnode := b.get("node") as Node
		if bnode != null and not bname.is_empty():
			var lower_name := bname.to_lower()
			for k: String in L10n.keys(L10n.current):
				if k.begins_with("prompt.") and lower_name in k.to_lower():
					_record_key(key_list, key_contexts, k, bnode, "建筑 %s" % (lbl if not lbl.is_empty() else bname))
	result["buildings"] = buildings

	for item: Interactable in location.get_interactables():
		if item == null or not is_instance_valid(item):
			continue
		var desc := "交互 %s" % (String(item.interact_id) if not String(item.interact_id).is_empty() else String(item.name))
		if not item.prompt_key.is_empty():
			_record_key(key_list, key_contexts, item.prompt_key, item, desc)
		var ov := String(item.get_prompt_override())
		if not ov.is_empty():
			_record_key(key_list, key_contexts, ov, item, desc + " (覆盖)")
		if item is LocationExit:
			var target_id := String((item as LocationExit).destination_id)
			var t_key := "place." + target_id
			if not target_id.is_empty() and L10n.has_key(t_key):
				_record_key(key_list, key_contexts, t_key, item, "出口目的地 %s" % String(item.interact_id))

	var game_state := scene.get_tree().root.get_node_or_null(^"GameState") if scene.get_tree() != null else null
	if game_state != null and game_state.has_method("get_flag"):
		var obj_key := String(game_state.call("get_flag", StoryFlags.OBJECTIVE_KEY, ""))
		if not obj_key.is_empty():
			_record_key(key_list, key_contexts, obj_key, location, "当前目标条")

	key_list.sort()
	result["keys"] = key_list
	result["key_contexts"] = key_contexts
	return result


static func _record_key(
	keys: Array[String], contexts: Dictionary, key: String, node: Node, role: String
) -> void:
	if key.is_empty():
		return
	if key not in keys:
		keys.append(key)
	var list: Array = contexts.get(key, [])
	var info := Spatial.describe_node_spatial(node)
	var entry := "%s · %s (%s)" % [role, String(info.get("node_path", "")), String(info.get("resource_path", ""))]
	if entry not in list:
		list.append(entry)
	contexts[key] = list


static func format_key_context(key: String, context: Dictionary) -> String:
	if key.is_empty():
		return ""
	var map: Dictionary = context.get("key_contexts", {})
	var loc_id := String(context.get("location_id", ""))
	if map.has(key):
		var entries: Array = map[key]
		return "本地点关联（%s）：\n%s" % [loc_id, "\n".join(entries.slice(0, 3))]
	return "关联节点：未在当前地点（%s）直接引用" % (loc_id if not loc_id.is_empty() else "无")
