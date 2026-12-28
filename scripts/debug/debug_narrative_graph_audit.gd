extends RefCounted
## Edge extraction and 8-rule structural conversation auditor for Narrative
## Debugger 2.0 (`scripts/debug/`). Extracted from `debug_narrative_graph_model.gd`
## to keep both modules cohesive and well below the 600-line GDScript limit.

const Patch := preload("res://scripts/story_editor/dialogue_patch.gd")


static func audit_conversation(conv: Object, entry_id: String = "", raw_nodes: Dictionary = {}) -> Dictionary:
	if conv == null:
		return empty_audit("")
	var nodes_raw: Variant = conv.get("nodes")
	var nodes_dict: Dictionary = nodes_raw if nodes_raw is Dictionary else {}
	var order := ordered_node_ids(conv, nodes_dict)
	var has_order := has_file_order(conv)
	var conv_id := String(conv.get("conversation_id"))
	var eff_entry := entry_id.strip_edges()
	if eff_entry.is_empty():
		eff_entry = String(conv.get("start_id"))
	if eff_entry.is_empty() and not order.is_empty():
		eff_entry = order[0]
	var extracted := extract_edges(nodes_dict, order, has_order, raw_nodes)
	return run_audit(
		conv_id, eff_entry, nodes_dict, order, has_order,
		extracted["edges"], extracted["adj"], extracted["pred"]
	)


static func ordered_node_ids(conv: Object, nodes_dict: Dictionary) -> Array[String]:
	var order: Array[String] = []
	var seen: Dictionary = {}
	var raw_order: Variant = conv.get("order")
	if raw_order is Array:
		for nid_var: Variant in raw_order:
			var nid := String(nid_var)
			if not seen.has(nid) and has_node_key(nodes_dict, nid):
				seen[nid] = true
				order.append(nid)
	var extra: Array[String] = []
	for key: Variant in nodes_dict.keys():
		var nid := String(key)
		if not seen.has(nid):
			extra.append(nid)
	extra.sort()
	order.append_array(extra)
	return order


static func has_file_order(conv: Object) -> bool:
	var raw_order: Variant = conv.get("order")
	return raw_order is Array and not (raw_order as Array).is_empty()


static func has_node_key(nodes_dict: Dictionary, nid: String) -> bool:
	return nodes_dict.has(StringName(nid)) or nodes_dict.has(nid)


static func get_node_obj(nodes_dict: Dictionary, nid: String) -> Object:
	if nodes_dict.has(StringName(nid)):
		return nodes_dict[StringName(nid)] as Object
	if nodes_dict.has(nid):
		return nodes_dict[nid] as Object
	return null


static func extract_edges(
	nodes_dict: Dictionary, order: Array[String], has_order: bool, raw_nodes: Dictionary
) -> Dictionary:
	var edges: Array[Dictionary] = []
	var adj: Dictionary = {}
	var pred: Dictionary = {}
	for nid: String in order:
		adj[nid] = []
		pred[nid] = []
	for i in order.size():
		var nid := order[i]
		var node := get_node_obj(nodes_dict, nid)
		if node == null:
			continue
		var choices_raw: Variant = node.get("choices")
		var choices: Array = choices_raw if choices_raw is Array else []
		var check_raw: Variant = node.get("check")
		var chk: Dictionary = check_raw if check_raw is Dictionary else {}
		if not choices.is_empty():
			for ch: Variant in choices:
				var cid := String(ch.get("choice_id"))
				var ctext := String(ch.get("text")).strip_edges().replace("\n", " ")
				var target := String(ch.get("next_id")).strip_edges()
				var broken := target.is_empty() or not has_node_key(nodes_dict, target)
				var short_lbl := "[%s] %s" % [cid, ctext.left(12)] if not ctext.is_empty() else "[%s]" % cid
				_add_edge(edges, adj, pred, {
					"from": nid, "to": target, "kind": "choice", "choice_id": cid,
					"label": short_lbl, "broken": broken, "implicit": false,
					"ends_conversation": false, "covered": false, "is_back_edge": false,
				})
		elif not chk.is_empty():
			var raw_chk: Variant = (raw_nodes.get(nid, {}) as Dictionary).get("check", null)
			var raw_chk_d: Dictionary = raw_chk if raw_chk is Dictionary else {}
			for branch: String in ["success", "failure"]:
				var parsed := _parse_check_branch(branch, chk, raw_chk_d)
				var target := String(parsed["target"])
				var ends := bool(parsed["ends"])
				var broken := bool(parsed["broken"])
				if not ends and not target.is_empty() and not has_node_key(nodes_dict, target):
					broken = true
				var kind := "check_success" if branch == "success" else "check_failure"
				var zh := "成功" if branch == "success" else "失败"
				_add_edge(edges, adj, pred, {
					"from": nid, "to": target, "kind": kind, "choice_id": "",
					"label": ("%s→结束" % zh) if ends else ("%s→%s" % [zh, target] if broken else zh),
					"broken": broken, "missing_key": bool(parsed["missing"]),
					"implicit": false, "ends_conversation": ends,
					"covered": false, "is_back_edge": false,
				})
		else:
			var ends_here := bool(node.get("ends_here"))
			var next_id := String(node.get("next_id")).strip_edges()
			if not ends_here:
				if not next_id.is_empty():
					_add_edge(edges, adj, pred, {
						"from": nid, "to": next_id, "kind": "next", "choice_id": "",
						"label": "next", "broken": not has_node_key(nodes_dict, next_id),
						"implicit": false, "ends_conversation": false,
						"covered": false, "is_back_edge": false,
					})
				elif has_order and i + 1 < order.size():
					_add_edge(edges, adj, pred, {
						"from": nid, "to": order[i + 1], "kind": "next", "choice_id": "",
						"label": "顺延", "broken": false, "implicit": true,
						"ends_conversation": false, "covered": false, "is_back_edge": false,
					})
	return {"edges": edges, "adj": adj, "pred": pred}


static func run_audit(
	_conv_id: String, entry_id: String, nodes_dict: Dictionary, order: Array[String],
	has_order: bool, edges: Array[Dictionary], adj: Dictionary, pred: Dictionary
) -> Dictionary:
	var audit := empty_audit(entry_id)
	if order.is_empty():
		return audit
	var reached: Dictionary = {}
	if not entry_id.is_empty() and has_node_key(nodes_dict, entry_id):
		var q: Array[String] = [entry_id]
		reached[entry_id] = true
		while not q.is_empty():
			var cur: String = q.pop_front()
			for nxt: String in adj.get(cur, []):
				if not reached.has(nxt):
					reached[nxt] = true
					q.append(nxt)
	elif not entry_id.is_empty():
		_record_finding(audit, "broken_links", "error", entry_id, "入口节点 '%s' 不存在。" % entry_id)
	audit["reached"] = reached

	var out_edges: Dictionary = {}
	for e: Dictionary in edges:
		var f := String(e["from"])
		var list: Array = out_edges.get(f, [])
		list.append(e)
		out_edges[f] = list

	for nid: String in order:
		var node := get_node_obj(nodes_dict, nid)
		if node == null:
			continue
		if nid != entry_id and (pred.get(nid, []) as Array).is_empty():
			_record_finding(audit, "no_predecessors", "warning", nid, "非入口节点没有前驱连线。")
		if not reached.has(nid):
			_record_finding(audit, "unreachable", "error", nid, "从入口 '%s' 无法到达。" % entry_id)
		_audit_node_exits(audit, nid, node, nodes_dict, has_order, out_edges.get(nid, []))

	_detect_cycles(audit, order, nodes_dict, adj)
	return audit


static func _audit_node_exits(
	audit: Dictionary, nid: String, node: Object, nodes_dict: Dictionary, has_order: bool, node_out: Array
) -> void:
	var choices: Array = node.get("choices") if node.get("choices") is Array else []
	var chk: Dictionary = node.get("check") if node.get("check") is Dictionary else {}
	if not choices.is_empty():
		var valid_choice_count := 0
		for e: Dictionary in node_out:
			if String(e["kind"]) != "choice":
				continue
			var t := String(e["to"])
			var cid := String(e["choice_id"])
			if bool(e["broken"]):
				var reason := "目标为空" if t.is_empty() else "目标 '%s' 不存在" % t
				_record_finding(audit, "broken_choice_targets", "error", nid, "选项 [%s] %s。" % [cid, reason])
				_record_finding(audit, "broken_links", "error", nid, "选项 [%s] -> '%s' 断链。" % [cid, t])
				_record_finding(audit, "choices_without_followup", "error", nid, "选项 [%s] 没有有效后续内容。" % cid)
			else:
				valid_choice_count += 1
				if not _has_valid_followup(get_node_obj(nodes_dict, t)):
					_record_finding(
						audit, "choices_without_followup", "warning", nid,
						"选项 [%s] 指向节点 '%s' 缺少有效正文或为占位内容。" % [cid, t]
					)
		if valid_choice_count == 0:
			_record_finding(audit, "dead_end_anomalies", "error", nid, "所有选项都指向无效目标，形成死端。")
	elif not chk.is_empty():
		for e: Dictionary in node_out:
			if bool(e["broken"]):
				var t := String(e["to"])
				var label := "成功" if String(e["kind"]) == "check_success" else "失败"
				var msg := (
					"检定%s分支缺少目标定义。" % label
					if bool(e.get("missing_key", false))
					else "检定%s分支指向不存在节点 '%s'。" % [label, t]
				)
				_record_finding(audit, "missing_check_targets", "error", nid, msg)
				if not t.is_empty():
					_record_finding(audit, "broken_links", "error", nid, "检定%s -> '%s' 断链。" % [label, t])
	else:
		for e: Dictionary in node_out:
			if bool(e["broken"]):
				_record_finding(audit, "broken_links", "error", nid, "next 指向不存在节点 '%s'。" % String(e["to"]))
		if not bool(node.get("ends_here")) and node_out.is_empty():
			var hint := "文件末尾或无后续节点且未显式声明 next: null。" if has_order else "没有 next、选项或结束标记。"
			_record_finding(audit, "dead_end_anomalies", "error", nid, "异常无出口：%s" % hint)


static func _parse_check_branch(branch: String, chk: Dictionary, raw_chk: Dictionary) -> Dictionary:
	var fallback := branch + "_next"
	if not raw_chk.is_empty():
		if not raw_chk.has(branch):
			return {"target": "", "ends": false, "broken": true, "missing": true}
		if raw_chk[branch] == null:
			return {"target": "", "ends": true, "broken": false, "missing": false}
		var raw_t := String(raw_chk[branch]).strip_edges()
		if raw_t.is_empty():
			return {"target": "", "ends": false, "broken": true, "missing": true}
		return {"target": raw_t, "ends": false, "broken": false, "missing": false}
	var key := branch if chk.has(branch) else (fallback if chk.has(fallback) else "")
	if key.is_empty():
		return {"target": "", "ends": false, "broken": true, "missing": true}
	var val: Variant = chk[key]
	if val == null:
		return {"target": "", "ends": true, "broken": false, "missing": false}
	var text := String(val).strip_edges()
	if text.is_empty():
		# Parsed JSON explicit null becomes StringName(&""); plain "" means empty string.
		if typeof(val) == TYPE_STRING_NAME:
			return {"target": "", "ends": true, "broken": false, "missing": false}
		return {"target": "", "ends": false, "broken": true, "missing": true}
	return {"target": text, "ends": false, "broken": false, "missing": false}


static func _add_edge(edges: Array[Dictionary], adj: Dictionary, pred: Dictionary, edge: Dictionary) -> void:
	edges.append(edge)
	var from_id := String(edge["from"])
	var to_id := String(edge["to"])
	if not bool(edge["broken"]) and not bool(edge["ends_conversation"]) and not to_id.is_empty():
		if adj.has(from_id) and to_id not in (adj[from_id] as Array):
			(adj[from_id] as Array).append(to_id)
		if pred.has(to_id) and from_id not in (pred[to_id] as Array):
			(pred[to_id] as Array).append(from_id)


static func _has_valid_followup(target_node: Object) -> bool:
	if target_node == null:
		return false
	var txt := String(target_node.get("text")).strip_edges()
	var choices: Array = target_node.get("choices") if target_node.get("choices") is Array else []
	var chk: Dictionary = target_node.get("check") if target_node.get("check") is Dictionary else {}
	if txt.begins_with(Patch.PLACEHOLDER):
		return false
	return not txt.is_empty() or not choices.is_empty() or not chk.is_empty()


static func _detect_cycles(audit: Dictionary, order: Array[String], nodes_dict: Dictionary, adj: Dictionary) -> void:
	var cycle_nodes: Dictionary = audit["cycle_nodes"]
	for nid: String in order:
		if nid in (adj.get(nid, []) as Array):
			cycle_nodes[nid] = true
			_record_finding(audit, "self_loops", "warning", nid, "自循环：节点 '%s' 指向自身（不视为致命错误）。" % nid)
			_record_finding(audit, "cycles", "warning", nid, "自循环：%s → %s" % [nid, nid])
	var st := {"index": 0, "stack": [], "on_stack": {}, "indices": {}, "low": {}, "sccs": []}
	for nid: String in order:
		if not (st["indices"] as Dictionary).has(nid):
			_tarjan(nid, adj, st)
	for scc: Array in st["sccs"]:
		if scc.size() <= 1:
			continue
		scc.sort()
		var interactive := false
		for nid: String in scc:
			cycle_nodes[nid] = true
			var obj := get_node_obj(nodes_dict, nid)
			if obj != null:
				var has_ch := obj.get("choices") is Array and not (obj.get("choices") as Array).is_empty()
				var has_chk := obj.get("check") is Dictionary and not (obj.get("check") as Dictionary).is_empty()
				if has_ch or has_chk:
					interactive = true
			for t: String in adj.get(nid, []):
				if t not in scc:
					interactive = true
		var sev := "info" if interactive else "warning"
		var preview := " → ".join(scc.slice(0, 6)) + (" …" if scc.size() > 6 else "")
		var note := "合法交互循环（含分支/退出）" if interactive else "无分支纯 next 循环"
		_record_finding(audit, "cycles", sev, String(scc[0]), "%s（%d 节点）：%s" % [note, scc.size(), preview])
	audit["cycle_count"] = (audit["cycles"] as Array).size()


static func _tarjan(v: String, adj: Dictionary, st: Dictionary) -> void:
	var idx := int(st["index"])
	st["index"] = idx + 1
	st["indices"][v] = idx
	st["low"][v] = idx
	(st["stack"] as Array).append(v)
	st["on_stack"][v] = true
	for w: String in adj.get(v, []):
		if not (st["indices"] as Dictionary).has(w):
			_tarjan(w, adj, st)
			st["low"][v] = mini(int(st["low"][v]), int(st["low"][w]))
		elif bool(st["on_stack"].get(w, false)):
			st["low"][v] = mini(int(st["low"][v]), int(st["indices"][w]))
	if int(st["low"][v]) == int(st["indices"][v]):
		var comp: Array[String] = []
		while true:
			var w: String = (st["stack"] as Array).pop_back()
			st["on_stack"][w] = false
			comp.append(w)
			if w == v:
				break
		(st["sccs"] as Array).append(comp)


static func _record_finding(audit: Dictionary, cat: String, sev: String, nid: String, msg: String) -> void:
	var item := {"category": cat, "severity": sev, "node_id": nid, "message": msg}
	(audit[cat] as Array).append(item)
	(audit["findings"] as Array).append(item)
	var nf: Dictionary = audit["node_findings"]
	var list: Array = nf.get(nid, [])
	list.append(item)
	nf[nid] = list
	if sev == "error":
		audit["error_count"] = int(audit["error_count"]) + 1
		var an: Dictionary = audit["anomaly_nodes"]
		var reasons: Array = an.get(nid, [])
		reasons.append(msg)
		an[nid] = reasons
	elif sev == "warning" and cat != "cycles" and cat != "self_loops":
		audit["warning_count"] = int(audit["warning_count"]) + 1


static func empty_audit(entry_id: String) -> Dictionary:
	return {
		"entry_id": entry_id, "broken_links": [], "no_predecessors": [], "unreachable": [],
		"dead_end_anomalies": [], "cycles": [], "self_loops": [], "missing_check_targets": [],
		"broken_choice_targets": [], "choices_without_followup": [], "findings": [],
		"node_findings": {}, "anomaly_nodes": {}, "cycle_nodes": {}, "reached": {},
		"error_count": 0, "warning_count": 0, "cycle_count": 0,
	}
