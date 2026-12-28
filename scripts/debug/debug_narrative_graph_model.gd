extends RefCounted
## Real-data dialogue graph snapshot builder, deterministic layered layout engine,
## and live runtime state collector for Narrative Debugger 2.0 (`scripts/debug/`).
## Edge extraction and 8-rule structural auditing live in `debug_narrative_graph_audit.gd`.

const Patch := preload("res://scripts/story_editor/dialogue_patch.gd")
const GraphAudit := preload("res://scripts/debug/debug_narrative_graph_audit.gd")
const Bootstrap := preload("res://scripts/story_editor/bootstrap.gd")

const NODE_W := 228.0
const NODE_H := 96.0
const COL_GAP := 68.0
const ROW_GAP := 26.0
const PAD := 36.0
const LOOP_PAD := 52.0

static var _raw_cache: Dictionary = {}


static func build_snapshot(conv: Object, opts: Dictionary = {}) -> Dictionary:
	if conv == null:
		return _empty_snapshot(String(opts.get("chapter", "")), String(opts.get("conversation_id", "")))
	var nodes_raw: Variant = conv.get("nodes")
	var nodes_dict: Dictionary = nodes_raw if nodes_raw is Dictionary else {}
	var order := GraphAudit.ordered_node_ids(conv, nodes_dict)
	var has_file_order := GraphAudit.has_file_order(conv)
	var conv_id := String(opts.get("conversation_id", String(conv.get("conversation_id"))))
	var chapter := String(opts.get("chapter", ""))
	var default_entry := String(conv.get("start_id"))
	if default_entry.is_empty() and not order.is_empty():
		default_entry = order[0]
	var entry_id := String(opts.get("entry_id", default_entry)).strip_edges()
	if entry_id.is_empty():
		entry_id = default_entry
	var raw_nodes: Dictionary = opts.get("raw_nodes", {}) if opts.get("raw_nodes") is Dictionary else {}

	var extracted := GraphAudit.extract_edges(nodes_dict, order, has_file_order, raw_nodes)
	var edges: Array[Dictionary] = extracted["edges"]
	var adj: Dictionary = extracted["adj"]
	var pred_map: Dictionary = extracted["pred"]
	var audit := GraphAudit.run_audit(conv_id, entry_id, nodes_dict, order, has_file_order, edges, adj, pred_map)

	var active_conv := String(opts.get("active_conv", ""))
	var active_node := String(opts.get("active_node", ""))
	var visited_map: Dictionary = opts.get("visited_nodes", {}) if opts.get("visited_nodes") is Dictionary else {}
	var chosen_map: Dictionary = opts.get("chosen_choices", {}) if opts.get("chosen_choices") is Dictionary else {}
	var resolved_checks: Dictionary = (
		opts.get("resolved_checks", {}) if opts.get("resolved_checks") is Dictionary else {}
	)
	var anomaly_nodes: Dictionary = audit["anomaly_nodes"]
	var cycle_nodes: Dictionary = audit["cycle_nodes"]

	for edge: Dictionary in edges:
		var from_id := String(edge["from"])
		var to_id := String(edge["to"])
		var kind := String(edge["kind"])
		if kind == "choice":
			edge["covered"] = chosen_map.has("%s::%s" % [from_id, String(edge.get("choice_id", ""))])
		elif kind == "check_success" or kind == "check_failure":
			edge["covered"] = (
				(not to_id.is_empty() and visited_map.has(to_id))
				or _check_branch_resolved(resolved_checks.get(from_id, {}), kind)
			)
		else:
			edge["covered"] = visited_map.has(from_id) and (to_id.is_empty() or visited_map.has(to_id))

	var layout := _compute_layout(order, entry_id, adj, pred_map, audit["reached"])
	var layers: Dictionary = layout["layers"]
	for edge: Dictionary in edges:
		var from_id := String(edge["from"])
		var to_id := String(edge["to"])
		if to_id.is_empty() or not layers.has(to_id):
			edge["is_back_edge"] = false
		else:
			edge["is_back_edge"] = (from_id == to_id) or (int(layers[to_id]) <= int(layers.get(from_id, 0)))

	var node_map: Dictionary = {}
	var node_list: Array[Dictionary] = []
	var uncovered_count := 0
	var visited_count := 0
	for nid: String in order:
		var obj: Object = GraphAudit.get_node_obj(nodes_dict, nid)
		var is_active := (active_conv == conv_id and active_node == nid and not conv_id.is_empty())
		var is_visited := visited_map.has(nid) or is_active
		if is_visited:
			visited_count += 1
		var is_anomaly := anomaly_nodes.has(nid)
		var in_cycle := cycle_nodes.has(nid)
		var has_uncovered := _has_uncovered_branch(nid, obj, edges, pred_map, visited_map, is_visited)
		if has_uncovered:
			uncovered_count += 1
		var tags := _build_state_tags(is_active, is_visited, is_anomaly, has_uncovered, in_cycle, nid == entry_id)
		var status := _primary_status(is_active, is_visited, is_anomaly, has_uncovered, pred_map, visited_map, nid)
		var info := _build_node_info(
			nid, obj, layout["rects"][nid], int(layers.get(nid, 0)),
			status, tags, is_active, is_visited, is_anomaly, in_cycle, has_uncovered,
			nid == entry_id, edges, pred_map, audit["node_findings"].get(nid, []),
			resolved_checks.get(nid, {}), chosen_map
		)
		node_map[nid] = info
		node_list.append(info)

	return {
		"chapter": chapter, "conversation_id": conv_id, "default_entry_id": default_entry,
		"entry_id": entry_id, "node_order": order, "nodes": node_map, "node_list": node_list,
		"edges": edges, "audit": audit, "bounds": layout["bounds"],
		"active_node_id": active_node if active_conv == conv_id else "",
		"data_source": String(opts.get("data_source", "shipped")),
		"data_source_label": String(opts.get("data_source_label", "数据来源：游戏原始剧情")),
		"chapter_has_conflict": bool(opts.get("chapter_has_conflict", false)),
		"conflict_reason": String(opts.get("conflict_reason", "")),
		"stats": {
			"nodes": order.size(), "edges": edges.size(), "visited": visited_count,
			"uncovered": uncovered_count, "errors": int(audit["error_count"]),
			"warnings": int(audit["warning_count"]), "cycles": int(audit["cycle_count"]),
		},
	}


static func audit_conversation(conv: Object, entry_id: String = "", raw_nodes: Dictionary = {}) -> Dictionary:
	return GraphAudit.audit_conversation(conv, entry_id, raw_nodes)


static func resolve_live_conversation(
	ctrl: Node, conv_id: String, store_override: RefCounted = null
) -> Dictionary:
	if ctrl == null or conv_id.is_empty():
		return {
			"conversation": null, "chapter": "", "raw_nodes": {},
			"data_source": "shipped", "chapter_changes": 0,
			"chapter_has_conflict": false, "conflict_chapters": [], "conflict_reason": "",
		}
	var cid := StringName(conv_id)
	var chapter := ""
	var lib: Variant = ctrl.call("get_dialogue_library") if ctrl.has_method("get_dialogue_library") else null
	var shipped_graph: Variant = lib.call("get_graph", cid) if lib != null and lib.has_method("get_graph") else null
	if shipped_graph != null:
		chapter = String(shipped_graph.get("chapter"))
	var store: RefCounted = store_override if store_override != null else Bootstrap.shared_live_workspace()
	var blocked_msg := String(store.get("blocked")) if store != null else ""
	var data_source := "shipped"
	var chapter_changes := 0
	var chapter_has_conflict := false
	var conflict_chapters: Array = []
	var graph: Variant = shipped_graph
	if not blocked_msg.is_empty():
		data_source = "conflict_fallback"
		var report: Dictionary = store.call("conflict_report")
		conflict_chapters = report.get("chapters_affected", [])
		chapter_has_conflict = chapter in conflict_chapters
	else:
		if ctrl.has_method("_graph_for"):
			var live_graph: Variant = ctrl.call("_graph_for", cid)
			if live_graph != null:
				graph = live_graph
		if store != null and not chapter.is_empty() and bool(store.call("has_chapter_draft", chapter)):
			var override_graph: Variant = store.call("graph_override", chapter, L10n.current)
			if override_graph != null:
				graph = override_graph
			data_source = "live_draft"
			chapter_changes = int(store.call("chapter_change_count", chapter))
	var conv: Object = null
	if graph != null and graph.has_method("get_conversation"):
		conv = graph.call("get_conversation", cid) as Object
	if conv == null and graph != null and graph.get("conversations") is Dictionary:
		conv = (graph.get("conversations") as Dictionary).get(cid, null) as Object
	if conv == null and lib != null and lib.has_method("get_conversation"):
		conv = lib.call("get_conversation", cid) as Object
	return {
		"conversation": conv, "chapter": chapter,
		"raw_nodes": _load_raw_nodes(chapter, conv_id, L10n.current),
		"data_source": data_source, "chapter_changes": chapter_changes,
		"chapter_has_conflict": chapter_has_conflict,
		"conflict_chapters": conflict_chapters,
		"conflict_reason": blocked_msg,
	}


static func format_data_source_banner(resolved: Dictionary) -> Dictionary:
	var src := String(resolved.get("data_source", "shipped"))
	if src == "conflict_fallback":
		var suffix := " · 本章存在冲突" if bool(resolved.get("chapter_has_conflict", false)) else ""
		return {
			"text": "[警告] 数据来源：存在未解决冲突的工作区（已回退显示游戏原始剧情%s）" % suffix,
			"is_warn": true,
			"is_draft": false,
			"has_conflict": true,
		}
	if src == "live_draft":
		return {
			"text": "数据来源：已应用的本地剧情草稿（本章 %d 项修改）" % int(resolved.get("chapter_changes", 0)),
			"is_warn": false,
			"is_draft": true,
			"has_conflict": false,
		}
	return {
		"text": "数据来源：游戏原始剧情",
		"is_warn": false,
		"is_draft": false,
		"has_conflict": false,
	}


static func collect_runtime_context(ctrl: Node, conv_id: String, conv: Object) -> Dictionary:
	var ctx := {
		"active_conv": "", "active_node": "", "visited_nodes": {},
		"chosen_choices": {}, "resolved_checks": {},
	}
	if ctrl == null or conv_id.is_empty():
		return ctx
	var runtime: Variant = ctrl.call("get_runtime") if ctrl.has_method("get_runtime") else null
	if runtime != null and bool(runtime.call("is_active")):
		ctx["active_conv"] = String(runtime.call("get_active_conversation_id"))
		ctx["active_node"] = String(runtime.call("get_current_node_id"))
	var visited: Dictionary = ctx["visited_nodes"]
	var prefix := "conv:%s/" % conv_id
	var hist: Variant = ctrl.get("_history")
	if hist != null and hist.has_method("identities"):
		for ident: String in hist.call("identities"):
			if ident.begins_with(prefix):
				visited[ident.substr(prefix.length())] = true
	var tree := ctrl.get_tree()
	var ns := tree.root.get_node_or_null(^"NarrativeState") if tree != null else null
	if ns != null and ns.has_method("get_stream"):
		var stream: NarrativeStream = ns.call("get_stream") as NarrativeStream
		if stream != null:
			for entry: Dictionary in stream.get_entries():
				var src := String(entry.get("source_event_id", ""))
				if src.begins_with(prefix):
					visited[src.substr(prefix.length())] = true
	var read_log: ReadLog = ctrl.call("get_read_log") as ReadLog if ctrl.has_method("get_read_log") else null
	if read_log == null:
		read_log = ReadLog.shared()
	var gs := tree.root.get_node_or_null(^"GameState") if tree != null else null
	if conv != null and conv.get("nodes") is Dictionary:
		var nodes_dict: Dictionary = conv.get("nodes")
		var chosen: Dictionary = ctx["chosen_choices"]
		var resolved: Dictionary = ctx["resolved_checks"]
		var cid_name := StringName(conv_id)
		for nid_var: Variant in nodes_dict.keys():
			var nid := String(nid_var)
			var node: Object = nodes_dict[nid_var] as Object
			if node == null:
				continue
			if read_log != null and read_log.is_read(prefix + nid, L10n.current, String(node.get("text"))):
				visited[nid] = true
			var choices: Variant = node.get("choices")
			if read_log != null and choices is Array:
				for ch: Variant in choices:
					var choice_id := StringName(ch.get("choice_id"))
					if read_log.has_chosen(ReadLog.choice_identity(cid_name, StringName(nid), choice_id)):
						chosen["%s::%s" % [nid, String(choice_id)]] = true
			var chk: Variant = node.get("check")
			if gs != null and chk is Dictionary and not (chk as Dictionary).is_empty():
				var rec: Variant = gs.call("get_flag", StoryFlags.check_record_flag(cid_name, StringName(nid)), {})
				if rec is Dictionary and not (rec as Dictionary).is_empty():
					resolved[nid] = rec
	return ctx


static func _compute_layout(
	order: Array[String], entry_id: String, adj: Dictionary, pred: Dictionary, reached: Dictionary
) -> Dictionary:
	var layers: Dictionary = {}
	var max_layer := 0
	if not entry_id.is_empty() and entry_id in order:
		var q: Array[String] = [entry_id]
		layers[entry_id] = 0
		while not q.is_empty():
			var cur: String = q.pop_front()
			var d := int(layers[cur])
			max_layer = maxi(max_layer, d)
			for nxt: String in adj.get(cur, []):
				if not layers.has(nxt):
					layers[nxt] = d + 1
					q.append(nxt)
	var unreached_layer := max_layer + 1 if not layers.is_empty() else 0
	for nid: String in order:
		if not reached.has(nid) and not layers.has(nid):
			layers[nid] = unreached_layer
	var buckets: Dictionary = {}
	var order_idx: Dictionary = {}
	for i in order.size():
		order_idx[order[i]] = i
		var l := int(layers.get(order[i], 0))
		var col: Array = buckets.get(l, [])
		col.append(order[i])
		buckets[l] = col
	var rects: Dictionary = {}
	var prev_row: Dictionary = {}
	var layer_keys: Array = buckets.keys()
	layer_keys.sort()
	var max_x := 0.0
	var max_y := 0.0
	for l_var: Variant in layer_keys:
		var l := int(l_var)
		var col: Array = buckets[l]
		col.sort_custom(func(a: String, b: String) -> bool:
			var ba := _barycenter(a, pred, prev_row, int(order_idx.get(a, 0)))
			var bb := _barycenter(b, pred, prev_row, int(order_idx.get(b, 0)))
			return ba < bb if not is_equal_approx(ba, bb) else int(order_idx[a]) < int(order_idx[b])
		)
		for row in col.size():
			var nid := String(col[row])
			prev_row[nid] = float(row)
			var pos := Vector2(PAD + float(l) * (NODE_W + COL_GAP), PAD + LOOP_PAD + float(row) * (NODE_H + ROW_GAP))
			rects[nid] = Rect2(pos, Vector2(NODE_W, NODE_H))
			max_x = maxf(max_x, pos.x + NODE_W)
			max_y = maxf(max_y, pos.y + NODE_H)
	return {"layers": layers, "rects": rects, "bounds": Rect2(Vector2.ZERO, Vector2(max_x + PAD, max_y + PAD + LOOP_PAD))}


static func _barycenter(nid: String, pred: Dictionary, prev_row: Dictionary, fallback: int) -> float:
	var total := 0.0
	var count := 0
	for p: String in pred.get(nid, []):
		if prev_row.has(p):
			total += float(prev_row[p])
			count += 1
	return total / float(count) if count > 0 else float(fallback)


static func _check_branch_resolved(rec: Variant, kind: String) -> bool:
	if not (rec is Dictionary) or (rec as Dictionary).is_empty():
		return false
	var passed := bool((rec as Dictionary).get("passed", false))
	return (kind == "check_success" and passed) or (kind == "check_failure" and not passed)


static func _has_uncovered_branch(
	nid: String, node: Object, edges: Array[Dictionary], pred: Dictionary, visited: Dictionary, is_visited: bool
) -> bool:
	if node == null:
		return false
	var has_choice_or_check := (
		(node.get("choices") is Array and not (node.get("choices") as Array).is_empty())
		or (node.get("check") is Dictionary and not (node.get("check") as Dictionary).is_empty())
	)
	if has_choice_or_check:
		for e: Dictionary in edges:
			if String(e["from"]) == nid and not bool(e["broken"]) and not bool(e["ends_conversation"]) and not bool(e["covered"]):
				return true
	if not is_visited:
		for p: String in pred.get(nid, []):
			if visited.has(p):
				return true
	return false


static func _build_state_tags(
	is_active: bool, is_visited: bool, is_anomaly: bool, has_uncovered: bool, in_cycle: bool, is_entry: bool
) -> Array[String]:
	var tags: Array[String] = []
	if is_entry:
		tags.append("entry")
	if is_active:
		tags.append("active")
	if is_anomaly:
		tags.append("anomaly")
	if has_uncovered:
		tags.append("uncovered")
	tags.append("visited" if is_visited else "unvisited")
	if in_cycle:
		tags.append("cycle")
	return tags


static func _primary_status(
	is_active: bool, is_visited: bool, is_anomaly: bool, has_uncovered: bool,
	pred: Dictionary, visited: Dictionary, nid: String
) -> String:
	if is_active:
		return "active"
	if is_anomaly:
		return "anomaly"
	var pred_visited := false
	for p: String in pred.get(nid, []):
		if visited.has(p):
			pred_visited = true
			break
	if has_uncovered and (is_visited or pred_visited):
		return "uncovered"
	return "visited" if is_visited else "unvisited"


static func _build_node_info(
	nid: String, obj: Object, rect: Rect2, layer: int, status: String, tags: Array[String],
	is_active: bool, is_visited: bool, is_anomaly: bool, in_cycle: bool, has_uncovered: bool,
	is_entry: bool, edges: Array[Dictionary], pred: Dictionary, findings: Array,
	check_rec: Variant, chosen_map: Dictionary
) -> Dictionary:
	var speaker := String(obj.get("speaker_id")) if obj != null else ""
	var text := String(obj.get("text")) if obj != null else ""
	var choices_raw: Array = obj.get("choices") if obj != null and obj.get("choices") is Array else []
	var chk: Dictionary = obj.get("check") if obj != null and obj.get("check") is Dictionary else {}
	var ends_here := bool(obj.get("ends_here")) if obj != null else false
	var outgoing: Array[Dictionary] = []
	var targets: Array[String] = []
	for e: Dictionary in edges:
		if String(e["from"]) == nid:
			outgoing.append(e)
			targets.append("结束" if bool(e["ends_conversation"]) else (String(e["to"]) if not String(e["to"]).is_empty() else "缺失"))
	var choices_info: Array[Dictionary] = []
	for ch: Variant in choices_raw:
		var cid := String(ch.get("choice_id"))
		choices_info.append({
			"id": cid, "text": String(ch.get("text")), "next": String(ch.get("next_id")),
			"covered": chosen_map.has("%s::%s" % [nid, cid]),
			"once": bool(ch.get("once")), "show_when_locked": bool(ch.get("show_when_locked")),
		})
	return {
		"id": nid, "speaker": speaker, "text": text, "preview": text.replace("\n", " ").strip_edges().left(26),
		"choice_count": choices_raw.size(), "has_check": not chk.is_empty(),
		"check": chk.duplicate(true), "check_record": check_rec if check_rec is Dictionary else {},
		"ends_here": ends_here, "is_entry": is_entry, "layer": layer, "rect": rect,
		"status": status, "state_tags": tags, "is_active": is_active, "is_visited": is_visited,
		"is_anomaly": is_anomaly, "in_cycle": in_cycle, "has_uncovered_branch": has_uncovered,
		"outgoing": outgoing, "target_summary": ", ".join(targets) if not targets.is_empty() else ("结束" if ends_here else "无"),
		"predecessors": (pred.get(nid, []) as Array).duplicate(), "choices": choices_info,
		"requires": (obj.get("requires") as Dictionary).duplicate(true) if obj != null and obj.get("requires") is Dictionary else {},
		"all_flags": (obj.get("all_flags") as Array).duplicate() if obj != null and obj.get("all_flags") is Array else [],
		"not_flags": (obj.get("not_flags") as Array).duplicate() if obj != null and obj.get("not_flags") is Array else [],
		"findings": findings,
	}


static func _load_raw_nodes(chapter: String, conv_id: String, locale: String) -> Dictionary:
	if chapter.is_empty() or conv_id.is_empty():
		return {}
	var key := "%s|%s" % [locale, chapter]
	if not _raw_cache.has(key):
		var data := Patch.read_json(DialogueLibrary.chapter_path(locale, chapter))
		_raw_cache[key] = data.get("conversations", {}) if data.get("conversations") is Dictionary else {}
	var conv_raw: Variant = (_raw_cache[key] as Dictionary).get(conv_id, {})
	var out: Dictionary = {}
	if conv_raw is Dictionary and (conv_raw as Dictionary).get("nodes") is Array:
		for row: Variant in (conv_raw as Dictionary)["nodes"]:
			if row is Dictionary and row.has("id"):
				out[String(row["id"])] = row
	return out


static func _empty_snapshot(chapter: String, conv_id: String) -> Dictionary:
	return {
		"chapter": chapter, "conversation_id": conv_id, "default_entry_id": "", "entry_id": "",
		"node_order": [], "nodes": {}, "node_list": [], "edges": [], "audit": GraphAudit.empty_audit(""),
		"bounds": Rect2(0, 0, 320, 200), "active_node_id": "",
		"stats": {"nodes": 0, "edges": 0, "visited": 0, "uncovered": 0, "errors": 0, "warnings": 0, "cycles": 0},
	}
