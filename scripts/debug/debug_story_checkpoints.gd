extends RefCounted
## Developer story-test checkpoints built exclusively from verified runtime locations,
## spawn markers, conversation/node IDs, and `StoryFlags` constants. Never writes to
## save files or `res://`.

const GraphModel := preload("res://scripts/debug/debug_narrative_graph_model.gd")

const CHECKPOINTS: Array[Dictionary] = [
	{
		"id": "prologue_start",
		"label": "序章开始（教室）",
		"location_id": &"classroom",
		"spawn": &"PlayerStart",
		"flags": {},
		"conversation": "",
		"node_id": "",
	},
	{
		"id": "q_wake",
		"label": "Q 的对话（q_wake / q_1）",
		"location_id": &"classroom",
		"spawn": &"PlayerStart",
		"flags": {},
		"conversation": "q_wake",
		"node_id": "q_1",
	},
	{
		"id": "n_class",
		"label": "N 的课堂（n_class / n_1）",
		"location_id": &"classroom",
		"spawn": &"PlayerStart",
		"flags": {
			&"met_q": true,
			&"q_first_talk_done": true,
			&"bell_rung": true,
			&"n_arrived": true,
		},
		"conversation": "n_class",
		"node_id": "n_1",
	},
	{
		"id": "after_dismissal",
		"label": "下课之后（q_after_dismissal / q_ad_1）",
		"location_id": &"classroom",
		"spawn": &"PlayerStart",
		"flags": {
			&"met_q": true,
			&"q_first_talk_done": true,
			&"bell_rung": true,
			&"n_arrived": true,
			&"class_dismissed": true,
		},
		"conversation": "q_after_dismissal",
		"node_id": "q_ad_1",
	},
	{
		"id": "playground",
		"label": "操场（playground / FromAlley）",
		"location_id": &"playground",
		"spawn": &"FromAlley",
		"flags": {
			&"class_dismissed": true,
			&"left_classroom": true,
			&"left_school": true,
			&"playground_arrived": true,
		},
		"conversation": "",
		"node_id": "",
	},
	{
		"id": "site_interior",
		"label": "建造中的大楼（site_interior / FromPorch）",
		"location_id": &"site_interior",
		"spawn": &"FromPorch",
		"flags": {
			&"class_dismissed": true,
			&"left_classroom": true,
			&"left_school": true,
			&"playground_arrived": true,
		},
		"conversation": "",
		"node_id": "",
	},
	{
		"id": "container_yard",
		"label": "集装箱堆场（container_yard / FromPlayground）",
		"location_id": &"container_yard",
		"spawn": &"FromPlayground",
		"flags": {
			&"class_dismissed": true,
			&"left_classroom": true,
			&"left_school": true,
			&"playground_arrived": true,
		},
		"conversation": "",
		"node_id": "",
	},
]


static func list_checkpoints() -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for cp: Dictionary in CHECKPOINTS:
		out.append(cp.duplicate(true))
	return out


static func find_checkpoint(checkpoint_id: String) -> Dictionary:
	for cp: Dictionary in CHECKPOINTS:
		if String(cp["id"]) == checkpoint_id:
			return cp.duplicate(true)
	return {}


## Applies a verified dev checkpoint: optional flag reset, optional knowledge wipe,
## location swap via `LocationHost.load_location()`, and optional dialogue jump.
static func apply_checkpoint(
	scene: Node,
	tree: SceneTree,
	checkpoint_id: String,
	reset_flags: bool,
	keep_knowledge: bool
) -> Dictionary:
	var cp := find_checkpoint(checkpoint_id)
	if cp.is_empty():
		return {"ok": false, "message": "未找到检查点：%s" % checkpoint_id}
	if scene == null or tree == null:
		return {"ok": false, "message": "当前没有可用场景。"}
	var host := scene.get_node_or_null(^"LocationHost")
	var player := scene.get_node_or_null(^"Player") as Node3D
	if host == null or player == null:
		return {"ok": false, "message": "缺少 LocationHost 或 Player，无法跳转。"}
	var catalog := LocationCatalog.load_all()
	var loc_id: StringName = cp["location_id"]
	var entry := catalog.get_entry(loc_id) if catalog != null else null
	if entry == null:
		return {"ok": false, "message": "locations.json 中找不到地点：%s" % String(loc_id)}

	var ctrl := scene.get_node_or_null(^"DialogueController")
	if ctrl is DialogueController:
		var dctrl := ctrl as DialogueController
		var rt := dctrl.get_runtime()
		if rt != null and rt.is_active():
			rt.abort_debug()
		if dctrl.is_busy():
			DialoguePresentationHelper.close_presentation(dctrl)

	var game_state := tree.root.get_node_or_null(^"GameState")
	if game_state != null:
		if reset_flags and game_state.has_method("clear"):
			game_state.call("clear")
		var flags: Dictionary = cp.get("flags", {})
		for flag_key: Variant in flags.keys():
			game_state.call("set_flag", StringName(flag_key), flags[flag_key])

	var narrative := tree.root.get_node_or_null(^"NarrativeState")
	if not keep_knowledge and narrative != null and narrative.has_method("clear"):
		narrative.call("clear")

	var spawn: StringName = cp["spawn"]
	var ok := bool(host.call("load_location", entry.scene, spawn, player, loc_id))
	if not ok:
		return {"ok": false, "message": "加载地点 %s (%s) 失败。" % [String(loc_id), String(spawn)]}
	if game_state != null and game_state.has_method("set_flag"):
		game_state.call("set_flag", StoryFlags.CURRENT_LOCATION, loc_id)

	var conv := String(cp.get("conversation", ""))
	var nid := String(cp.get("node_id", ""))
	if not conv.is_empty() and not nid.is_empty():
		if ctrl == null or not ctrl.has_method("jump_to_node_debug"):
			return {"ok": false, "message": "地点已切换，但缺少 DialogueController，未能跳转对白 %s/%s。" % [conv, nid]}
		var jumped := bool(ctrl.call("jump_to_node_debug", StringName(conv), StringName(nid)))
		if not jumped:
			return {"ok": false, "message": "地点已切换，但跳转对白 %s/%s 失败。" % [conv, nid]}
	return {"ok": true, "message": "已进入检查点：%s" % String(cp["label"])}


## Reloads the active location at its current spawn marker without writing saves.
static func reset_current_location(scene: Node) -> Dictionary:
	if scene == null:
		return {"ok": false, "message": "当前没有可用场景。"}
	var host := scene.get_node_or_null(^"LocationHost")
	var player := scene.get_node_or_null(^"Player") as Node3D
	if host == null or player == null:
		return {"ok": false, "message": "缺少 LocationHost 或 Player。"}
	var current: LocationRoot = host.call("get_current")
	if current == null or String(current.scene_file_path).is_empty():
		return {"ok": false, "message": "当前地点没有可重载的场景路径。"}
	var spawn: StringName = host.call("get_current_spawn")
	var ok := bool(host.call("load_location", current.scene_file_path, spawn, player, current.location_id))
	return {
		"ok": ok,
		"message": (
			"已重置当前地点：%s（%s，未写存档）" % [String(current.location_id), String(spawn)]
			if ok
			else "重置地点 %s 失败。" % String(current.location_id)
		),
	}


static func collect_chapter_conversations(ctrl: Node) -> Dictionary:
	var by_chapter: Dictionary = {}
	if ctrl == null or not ctrl.has_method("get_dialogue_library"):
		return by_chapter
	var lib: Variant = ctrl.call("get_dialogue_library")
	if lib == null or not lib.has_method("get_conversation_ids"):
		return by_chapter
	for cid_var: Variant in lib.call("get_conversation_ids"):
		var cid := StringName(cid_var)
		var graph: Variant = lib.call("get_graph", cid) if lib.has_method("get_graph") else null
		var ch := String(graph.get("chapter")) if graph != null else "default"
		if ch.is_empty():
			ch = "default"
		var list: Array = by_chapter.get(ch, [])
		list.append(String(cid))
		by_chapter[ch] = list
	for ch: String in by_chapter.keys():
		(by_chapter[ch] as Array).sort()
	return by_chapter


static func list_nodes_for_conversation(ctrl: Node, conv_id: String) -> Array[String]:
	var out: Array[String] = []
	if ctrl == null or conv_id.is_empty() or not ctrl.has_method("get_dialogue_library"):
		return out
	var lib: Variant = ctrl.call("get_dialogue_library")
	if lib == null:
		return out
	var cid := StringName(conv_id)
	var conv: Variant = lib.call("get_conversation", cid) if lib.has_method("get_conversation") else null
	if conv == null and lib.has_method("get_graph"):
		var graph: Variant = lib.call("get_graph", cid)
		if graph != null and graph.get("conversations") is Dictionary:
			conv = (graph.get("conversations") as Dictionary).get(cid, null)
	if conv != null and conv.get("nodes") is Dictionary:
		for nid: Variant in (conv.get("nodes") as Dictionary).keys():
			out.append(String(nid))
		out.sort()
	return out


## Audits all loaded DialogueGraphs using the unified 8-rule GraphModel auditor.
static func audit_graphs(ctrl: Node) -> Dictionary:
	var report := {
		"conversations": 0,
		"unreachable": [],
		"broken_links": [],
		"no_predecessors": [],
		"dead_end_anomalies": [],
		"cycles": [],
		"self_loops": [],
		"missing_check_targets": [],
		"broken_choice_targets": [],
		"choices_without_followup": [],
	}
	if ctrl == null or not ctrl.has_method("get_dialogue_library"):
		return report
	var lib: Variant = ctrl.call("get_dialogue_library")
	if lib == null or not lib.has_method("get_conversation_ids"):
		return report
	var conv_ids: Array = lib.call("get_conversation_ids")
	report["conversations"] = conv_ids.size()
	for cid_var: Variant in conv_ids:
		var cid := StringName(cid_var)
		var resolved: Dictionary = GraphModel.resolve_live_conversation(ctrl, String(cid))
		var conv: Object = resolved.get("conversation") as Object
		var raw_nodes: Dictionary = resolved.get("raw_nodes", {}) if resolved.get("raw_nodes") is Dictionary else {}
		if conv != null:
			audit_one_graph(String(cid), conv, report, raw_nodes)
	return report


static func audit_one_graph(
	conv_id: String, graph: Object, report: Dictionary, raw_nodes: Dictionary = {}
) -> void:
	if graph == null:
		return
	var audit: Dictionary = GraphModel.audit_conversation(graph, "", raw_nodes)
	var nodes_raw: Variant = graph.get("nodes")
	var nodes: Dictionary = nodes_raw if nodes_raw is Dictionary else {}
	for item: Dictionary in audit.get("broken_links", []):
		var nid := String(item.get("node_id", ""))
		var node: Object = nodes.get(StringName(nid), nodes.get(nid, null)) as Object
		var target := ""
		if node != null:
			var msg := String(item.get("message", ""))
			if msg.contains("'") and msg.find("'") != msg.rfind("'"):
				var end_q := msg.rfind("'")
				var start_q := msg.rfind("'", end_q - 1)
				if start_q >= 0 and end_q > start_q:
					target = msg.substr(start_q + 1, end_q - start_q - 1)
		(report["broken_links"] as Array).append(
			"%s/%s -> %s" % [conv_id, nid, target] if not target.is_empty() else "%s/%s: %s" % [conv_id, nid, String(item.get("message", ""))]
		)
	for item: Dictionary in audit.get("unreachable", []):
		(report["unreachable"] as Array).append("%s/%s" % [conv_id, String(item.get("node_id", ""))])
	for key: String in [
		"no_predecessors", "dead_end_anomalies", "cycles", "self_loops",
		"missing_check_targets", "broken_choice_targets", "choices_without_followup",
	]:
		if not report.has(key):
			continue
		for item: Dictionary in audit.get(key, []):
			(report[key] as Array).append(
				"%s/%s: %s" % [conv_id, String(item.get("node_id", "")), String(item.get("message", ""))]
			)
