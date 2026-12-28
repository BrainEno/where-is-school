extends SceneTree
## Automated tests for Narrative Debugger 2.0: real-corpus story graph snapshots,
## all 8 structural audit rules (including non-error cycle classification), live
## runtime state tracking, canvas click/double-click/zoom/search interactions,
## DebugStoryWorkbench linkage & PR #548 unsaved-edit protection, and responsive
## 1280x720 / 1600x900 bounds. Requires isolated `XDG_DATA_HOME` and `-- --dev-run`.

const Harness := preload("res://tests/test_harness.gd")
const Main := preload("res://scenes/main/main.tscn")
const Entry := preload("res://scripts/ui/debug_entry.gd")
const StoryEntry := preload("res://scripts/ui/story_editor_entry.gd")
const Patch := preload("res://scripts/story_editor/dialogue_patch.gd")
const GraphModel := preload("res://scripts/debug/debug_narrative_graph_model.gd")

var _check := Harness.Checker.new()
var _world: Node
var _settings: Node
var _session: Node
var _manager: Node
var _dbg: CanvasLayer
var _wb: CanvasLayer
var _prev_locale := ""


func _initialize() -> void:
	Harness.arm_watchdog(self, 180.0, "debug_narrative_graph_test.gd")
	call_deferred("_run")


func _run() -> void:
	if not _check.expect(
		OS.get_environment("XDG_DATA_HOME").is_absolute_path()
			and OS.get_user_data_dir().begins_with(OS.get_environment("XDG_DATA_HOME") + "/"),
		"Use an isolated test data directory"
	):
		Harness.finish(self, _check.failures, "")
		return
	Harness.ensure_state_autoloads(self)
	Harness.clear_session_state(self)
	_settings = Harness.ensure_autoload(self, "Settings", "res://scripts/autoload/settings_manager.gd")
	_session = Harness.ensure_autoload(self, "Session", "res://scripts/ui/game_session.gd")
	StoryEntry.window_forced = 1
	StoryEntry.debug_run = true

	_test_synthetic_audit_rules()

	await _boot_world()
	_prev_locale = L10n.current
	var dctrl := _world.get_node_or_null(^"DialogueController") as DialogueController
	L10n.set_locale("zh-CN")
	if dctrl != null:
		dctrl.apply_locale("zh-CN")

	_press(Entry.key_for(&"panel"))
	var installed := await Harness.wait_until(func() -> bool: return Entry.installed(root) != null, 4.0)
	if not _check.expect(installed, "F10 did not install DebugMode"):
		await _teardown()
		Harness.finish(self, _check.failures, "")
		return
	_manager = Entry.installed(root)
	_dbg = _manager.get_node_or_null(^"DebugNarrative") as CanvasLayer
	_wb = _manager.get_node_or_null(^"DebugStoryWorkbench") as CanvasLayer
	if not _check.expect(_dbg != null and _wb != null, "DebugNarrative or DebugStoryWorkbench missing"):
		await _teardown()
		Harness.finish(self, _check.failures, "")
		return

	_dbg.call("set_shown", true)
	await process_frame
	await process_frame

	await _test_real_corpus_graphs(dctrl)
	await _test_live_states_and_linkage(dctrl)
	await _test_responsive_bounds()

	await _teardown()
	Harness.finish(self, _check.failures, "debug_narrative_graph_test")


func _test_synthetic_audit_rules() -> void:
	Harness.stage = "verify all 8 structural audit rules on synthetic fixtures"
	# 1. Broken next, 0-predecessor orphan, unreachable, dead-end anomaly.
	var c1 := _make_conv("syn_basic", "n1", ["n1", "orphan"])
	var n1 := _make_node("n1", "Line one", &"narrator", &"missing_next")
	var orphan := _make_node("orphan", "Orphan line", &"narrator", &"")
	c1.nodes = {&"n1": n1, &"orphan": orphan}
	var a1: Dictionary = GraphModel.audit_conversation(c1)
	_check.expect((a1["broken_links"] as Array).size() == 1, "broken next not detected")
	_check.expect((a1["no_predecessors"] as Array).size() == 1, "no_predecessors not detected")
	_check.expect((a1["unreachable"] as Array).size() == 1, "unreachable not detected")
	_check.expect((a1["dead_end_anomalies"] as Array).size() == 1, "dead_end_anomaly not detected")

	# 2. Self-loop and linear next-only cycle must NOT count as errors.
	var c2_self := _make_conv("syn_self", "s1", ["s1"])
	c2_self.nodes = {&"s1": _make_node("s1", "Self", &"narrator", &"s1")}
	var a2_self: Dictionary = GraphModel.audit_conversation(c2_self)
	_check.expect((a2_self["self_loops"] as Array).size() == 1, "self_loop not detected")
	_check.expect(int(a2_self["error_count"]) == 0, "self-loop produced error_count=%d" % int(a2_self["error_count"]))
	_check.expect(not (a2_self["anomaly_nodes"] as Dictionary).has("s1"), "self-loop wrongly flagged as anomaly")

	var c2_cyc := _make_conv("syn_cycles", "a", ["a", "b"])
	c2_cyc.nodes = {
		&"a": _make_node("a", "A", &"narrator", &"b"),
		&"b": _make_node("b", "B", &"narrator", &"a"),
	}
	var a2: Dictionary = GraphModel.audit_conversation(c2_cyc)
	_check.expect((a2["cycles"] as Array).size() == 1, "expected 1 SCC cycle (got %d)" % (a2["cycles"] as Array).size())
	_check.expect(int(a2["error_count"]) == 0, "next-only cycle produced error_count=%d" % int(a2["error_count"]))
	for cy: Dictionary in a2["cycles"]:
		_check.expect(String(cy["severity"]) == "warning", "non-interactive cycle should be warning")
	_check.expect(not (a2["anomaly_nodes"] as Dictionary).has("a"), "cycle node wrongly flagged as anomaly")

	# 3. Interactive choice loop gets severity=info and 0 errors.
	var c3 := _make_conv("syn_hub", "hub", ["hub", "branch", "end_n"])
	var hub := _make_node("hub", "Hub", &"q", &"")
	hub.choices = [_make_choice("loop_opt", "Ask again", &"branch"), _make_choice("exit_opt", "Leave", &"end_n")]
	var branch := _make_node("branch", "Branch", &"q", &"hub")
	var end_n := _make_node("end_n", "Done", &"q", &"")
	end_n.ends_here = true
	c3.nodes = {&"hub": hub, &"branch": branch, &"end_n": end_n}
	var a3: Dictionary = GraphModel.audit_conversation(c3)
	_check.expect(int(a3["error_count"]) == 0, "interactive loop produced error_count=%d" % int(a3["error_count"]))
	_check.expect((a3["cycles"] as Array).size() == 1, "interactive loop not detected")
	if not (a3["cycles"] as Array).is_empty():
		_check.expect(String(a3["cycles"][0]["severity"]) == "info", "interactive loop should be info")

	# 4. Missing check target key + non-existent check target.
	var c4 := _make_conv("syn_check", "chk", ["chk"])
	var chk_n := _make_node("chk", "Roll", &"protagonist", &"")
	chk_n.check = {"ability": &"scrutiny", "difficulty": 8, "success": &"missing_ok"}
	c4.nodes = {&"chk": chk_n}
	var a4: Dictionary = GraphModel.audit_conversation(c4)
	_check.expect((a4["missing_check_targets"] as Array).size() == 2, "expected 2 missing_check_targets")

	# 5. Broken choice targets + empty target node + placeholder follow-up.
	var c5 := _make_conv("syn_choices", "ch_root", ["ch_root", "empty_tgt", "ph_tgt"])
	var ch_root := _make_node("ch_root", "Pick", &"q", &"")
	ch_root.choices = [
		_make_choice("c_empty", "Empty next", &""),
		_make_choice("c_missing", "Missing next", &"nope"),
		_make_choice("c_blank", "Blank node", &"empty_tgt"),
		_make_choice("c_ph", "Placeholder node", &"ph_tgt"),
	]
	var empty_tgt := _make_node("empty_tgt", "   ", &"q", &"")
	empty_tgt.ends_here = true
	var ph_tgt := _make_node("ph_tgt", Patch.PLACEHOLDER + " todo", &"q", &"")
	ph_tgt.ends_here = true
	c5.nodes = {&"ch_root": ch_root, &"empty_tgt": empty_tgt, &"ph_tgt": ph_tgt}
	var a5: Dictionary = GraphModel.audit_conversation(c5)
	_check.expect((a5["broken_choice_targets"] as Array).size() == 2, "broken_choice_targets count mismatch")
	_check.expect((a5["choices_without_followup"] as Array).size() == 4, "choices_without_followup count mismatch")

	# 6. Custom entry recomputes unreachable nodes accurately.
	var a_custom: Dictionary = GraphModel.audit_conversation(c3, "branch")
	_check.expect((a_custom["unreachable"] as Array).is_empty(), "hub loop from branch should reach all nodes")
	var c6 := _make_conv("syn_linear", "l1", ["l1", "l2", "l3"])
	c6.nodes = {
		&"l1": _make_node("l1", "One", &"q", &"l2"),
		&"l2": _make_node("l2", "Two", &"q", &"l3"),
		&"l3": _make_node("l3", "Three", &"q", &""),
	}
	(c6.nodes[&"l3"] as DialogueGraph.DialogueNode).ends_here = true
	var a6: Dictionary = GraphModel.audit_conversation(c6, "l2")
	_check.expect((a6["unreachable"] as Array).size() == 1 and String(a6["unreachable"][0]["node_id"]) == "l1", "custom entry did not flag l1 unreachable")


func _test_real_corpus_graphs(_dctrl: DialogueController) -> void:
	Harness.stage = "verify real corpus graphs and whole-corpus audit"
	var graph_tab: Control = _dbg.call("get_graph_tab")
	_check.expect(bool(_dbg.call("inspect_conversation_graph", "playground", "pg_shed")), "failed to load pg_shed")
	await process_frame
	var pg_snap: Dictionary = graph_tab.call("get_snapshot")
	var pg_stats: Dictionary = pg_snap["stats"]
	_check.expect(int(pg_stats["nodes"]) == 13, "pg_shed expected 13 nodes, got %d" % int(pg_stats["nodes"]))
	_check.expect(int(pg_stats["errors"]) == 0, "pg_shed expected 0 audit errors, got %d" % int(pg_stats["errors"]))
	var check_edges := 0
	for e: Dictionary in pg_snap["edges"]:
		if String(e["kind"]) in ["check_success", "check_failure"]:
			check_edges += 1
	_check.expect(check_edges == 4, "pg_shed expected 4 check branch edges, got %d" % check_edges)

	# Legitimate hub cycle in q_after_dismissal.
	var qad_audit: Dictionary = _dbg.call("audit_conversation", "q_after_dismissal")
	_check.expect(int(qad_audit["error_count"]) == 0, "q_after_dismissal expected 0 errors")
	_check.expect(int(qad_audit["cycle_count"]) >= 1, "q_after_dismissal expected >=1 cycle")

	# Explicit null check targets in classroom_rear_door_borrow.
	var rdb_audit: Dictionary = _dbg.call("audit_conversation", "classroom_rear_door_borrow")
	_check.expect(int(rdb_audit["error_count"]) == 0, "classroom_rear_door_borrow expected 0 errors")
	_check.expect((rdb_audit["missing_check_targets"] as Array).is_empty(), "explicit null check reported missing")

	# Largest 53-node conversation: layout non-overlap, search, zoom, fit, cycle.
	_check.expect(bool(_dbg.call("inspect_conversation_graph", "prologue", "expected_b")), "failed to load expected_b")
	await process_frame
	var eb_snap: Dictionary = graph_tab.call("get_snapshot")
	_check.expect(int(eb_snap["stats"]["nodes"]) == 53, "expected_b expected 53 nodes")
	_check.expect(int(eb_snap["stats"]["errors"]) == 0, "expected_b expected 0 errors")
	_check.expect(int(eb_snap["stats"]["cycles"]) == 0, "expected_b is a DAG and should report 0 cycles")
	var rects: Array[Rect2] = []
	for info: Dictionary in eb_snap["node_list"]:
		rects.append(info["rect"] as Rect2)
	var overlaps := 0
	for i in rects.size():
		for j in range(i + 1, rects.size()):
			if rects[i].intersects(rects[j]):
				overlaps += 1
	_check.expect(overlaps == 0, "expected_b layout has %d overlapping node rects" % overlaps)
	var matches: Array = graph_tab.call("search_nodes", "e3_whimsy")
	_check.expect("e3_whimsy" in matches, "search_nodes did not find e3_whimsy")
	var canvas: Control = graph_tab.call("get_graph_canvas")
	canvas.call("fit_all")
	var z0 := float(canvas.call("get_zoom"))
	canvas.call("zoom_in")
	_check.expect(float(canvas.call("get_zoom")) > z0, "zoom_in did not increase zoom")
	canvas.call("zoom_out")
	_check.expect(is_equal_approx(float(canvas.call("get_zoom")), z0), "zoom_out did not restore zoom")

	# Whole-corpus audit across all loaded conversations.
	var report: Dictionary = _dbg.call("audit_dialogue_graphs")
	_check.expect(int(report["conversations"]) >= 50, "expected >=50 conversations")
	_check.expect((report["broken_links"] as Array).is_empty(), "live corpus broken_links: %s" % str(report["broken_links"]))
	_check.expect((report["unreachable"] as Array).is_empty(), "live corpus unreachable: %s" % str(report["unreachable"]))


func _test_live_states_and_linkage(dctrl: DialogueController) -> void:
	Harness.stage = "verify live node states, canvas click linkage, and PR #548 unsaved-edit guard"
	var graph_tab: Control = _dbg.call("get_graph_tab")
	var canvas: Control = graph_tab.call("get_graph_canvas")
	_check.expect(bool(_dbg.call("jump_to_node", "pg_shed", "ps_boundary_check")), "jump to pg_shed/ps_boundary_check failed")
	await process_frame
	_check.expect(bool(graph_tab.call("sync_to_live_runtime")), "sync_to_live_runtime failed")
	await process_frame
	var pg_snap: Dictionary = graph_tab.call("get_snapshot")
	_check.expect(String(pg_snap.get("conversation_id", "")) == "pg_shed", "sync did not switch graph to pg_shed")

	# Switch explicitly to q_wake to test deterministic active -> visited -> click -> workbench -> dirty guard.
	_check.expect(bool(_dbg.call("jump_to_node", "q_wake", "q_1")), "jump to q_wake/q_1 failed")
	await process_frame
	_check.expect(bool(graph_tab.call("sync_to_live_runtime")), "sync_to_live_runtime q_wake failed")
	await process_frame
	var q_snap: Dictionary = graph_tab.call("get_snapshot")
	_check.expect(String(q_snap["nodes"]["q_1"]["status"]) == "active", "q_1 should be active")
	_check.expect(not bool(q_snap["nodes"]["p_who"]["is_visited"]), "p_who should start not visited")
	_check.expect(String(q_snap["nodes"]["p_who"]["status"]) == "uncovered", "p_who should be uncovered next branch after active q_1")
	_check.expect(String(q_snap["nodes"]["q_3"]["status"]) == "unvisited", "q_3 should start unvisited")
	dctrl.advance_presentation()
	await process_frame
	q_snap = graph_tab.call("get_snapshot")
	_check.expect(String(q_snap["nodes"]["p_who"]["status"]) == "active", "line_presented did not update p_who to active")
	_check.expect(bool(q_snap["nodes"]["q_1"]["is_visited"]), "q_1 should be marked visited after advance")
	_check.expect(String(q_snap["nodes"]["q_1"]["status"]) == "visited", "q_1 should transition to visited")

	# Real click on q_3 node card syncs DebugStoryWorkbench.
	graph_tab.call("select_node", "q_3", true)
	await process_frame
	_send_canvas_click(canvas, (canvas.call("node_screen_rect", "q_3") as Rect2).get_center(), false)
	await process_frame
	_check.expect(String(_wb.get("_node")) == "q_3", "canvas click did not sync workbench to q_3")

	# OpenWorkbenchButton opens DebugStoryWorkbench on q_3.
	var open_btn := _find_node(_dbg, "OpenWorkbenchButton") as Button
	_check.expect(open_btn != null, "OpenWorkbenchButton missing")
	if open_btn != null:
		open_btn.pressed.emit()
		await process_frame
	_check.expect(bool(_wb.call("is_shown")), "OpenWorkbenchButton did not open DebugStoryWorkbench")
	_check.expect(String(_wb.get("_node")) == "q_3", "DebugStoryWorkbench did not open on q_3")

	# Dirty BodyEdit -> click q_1 on canvas -> PR #548 unsaved-edit confirmation modal triggers.
	var body_edit := _find_node(_wb, "BodyEdit") as TextEdit
	body_edit.text = "未保存的测试正文修改"
	body_edit.text_changed.emit()
	await process_frame
	graph_tab.call("select_node", "q_1", true)
	await process_frame
	_send_canvas_click(canvas, (canvas.call("node_screen_rect", "q_1") as Rect2).get_center(), false)
	await process_frame
	_check.expect(bool(_wb.call("is_confirm_open")), "unsaved-edit confirm modal did not open on graph node click")
	_check.expect(body_edit.text == "未保存的测试正文修改", "unsaved text lost on graph node click")
	(_find_node(_wb, "ConfirmCancelButton") as Button).pressed.emit()
	await process_frame
	_check.expect(not bool(_wb.call("is_confirm_open")), "cancel did not close confirm modal")
	_check.expect(body_edit.text == "未保存的测试正文修改", "cancel did not keep unsaved text")

	# Double-click test after discarding cleanly.
	_wb.call("set_shown", false, true)
	body_edit.text = String(_wb.get("_body_original"))
	body_edit.text_changed.emit()
	await process_frame
	_send_canvas_click(canvas, (canvas.call("node_screen_rect", "q_1") as Rect2).get_center(), true)
	await process_frame
	_check.expect(bool(_wb.call("is_shown")) and String(_wb.get("_node")) == "q_1", "double-click did not open workbench on q_1")
	_wb.call("set_shown", false, true)

	# GraphJumpRuntimeButton jumps runtime to selected node.
	var jump_btn := _find_node(_dbg, "GraphJumpRuntimeButton") as Button
	jump_btn.pressed.emit()
	await process_frame
	_check.expect(String(dctrl.get_runtime().get_current_node_id()) == "q_1", "GraphJumpRuntimeButton did not jump runtime to q_1")


func _test_responsive_bounds() -> void:
	Harness.stage = "verify NarrativeDebuggerPanel bounds at 1280x720 and 1600x900"
	var dbg_panel := _find_node(_dbg, "NarrativeDebuggerPanel") as Control
	var right_panel := _find_node(_manager, "PanelBox") as Control
	_check.expect(dbg_panel != null and right_panel != null, "debug panels missing")
	if dbg_panel == null or right_panel == null:
		return
	for res: Vector2i in [Vector2i(1280, 720), Vector2i(1600, 900)]:
		root.size = res
		_dbg.call("inspect_conversation_graph", "playground", "pg_shed")
		var tab: Control = _dbg.call("get_graph_tab")
		tab.call("select_node", "ps_boundary_check", false)
		_dbg.call("_fit_panel")
		await process_frame
		await process_frame
		await process_frame
		var pr := dbg_panel.get_global_rect()
		var rr := right_panel.get_global_rect()
		_check.expect(
			pr.position.x >= 0.0 and pr.position.y >= 0.0 and pr.end.x <= float(res.x) and pr.end.y <= float(res.y),
			"NarrativeDebuggerPanel overflows %s: %s" % [res, pr]
		)
		_check.expect(not pr.intersects(rr), "NarrativeDebuggerPanel overlaps DebugPanel at %s: %s vs %s" % [res, pr, rr])


func _send_canvas_click(canvas: Control, pos: Vector2, double_click: bool) -> void:
	var ev := InputEventMouseButton.new()
	ev.button_index = MOUSE_BUTTON_LEFT
	ev.pressed = true
	ev.double_click = double_click
	ev.position = pos
	ev.global_position = pos
	canvas.call("_gui_input", ev)


func _make_conv(cid: String, start: String, order_ids: Array) -> DialogueGraph.Conversation:
	var c := DialogueGraph.Conversation.new()
	c.conversation_id = StringName(cid)
	c.start_id = StringName(start)
	for id: String in order_ids:
		c.order.append(StringName(id))
	return c


func _make_node(nid: String, text: String, speaker: StringName, next_id: StringName) -> DialogueGraph.DialogueNode:
	var n := DialogueGraph.DialogueNode.new()
	n.node_id = StringName(nid)
	n.text = text
	n.speaker_id = speaker
	n.next_id = next_id
	return n


func _make_choice(cid: String, text: String, next_id: StringName) -> DialogueGraph.DialogueChoice:
	var ch := DialogueGraph.DialogueChoice.new()
	ch.choice_id = StringName(cid)
	ch.text = text
	ch.next_id = next_id
	return ch


func _boot_world() -> void:
	_world = Main.instantiate()
	var opening := _world.get_node_or_null(^"OpeningSequence") as OpeningSequence
	if opening != null:
		opening.autostart = false
	root.add_child(_world)
	current_scene = _world
	if opening != null:
		opening.allow_player_control()
	var voice := _world.get_node_or_null(^"InnerVoiceDirector")
	if voice != null:
		voice.set_process(false)
	await process_frame
	await process_frame


func _teardown() -> void:
	if is_instance_valid(_world):
		var dctrl := _world.get_node_or_null(^"DialogueController") as DialogueController
		if dctrl != null:
			if dctrl.get_runtime() != null and dctrl.get_runtime().is_active():
				dctrl.get_runtime().abort_debug()
			if dctrl.is_busy():
				DialoguePresentationHelper.close_presentation(dctrl)
	if is_instance_valid(_wb):
		_wb.call("set_shown", false, true)
	if is_instance_valid(_dbg):
		_dbg.call("set_shown", false)
	if is_instance_valid(_manager):
		_manager.queue_free()
		await process_frame
	if is_instance_valid(_world):
		_world.queue_free()
		await process_frame
	if not _prev_locale.is_empty():
		L10n.set_locale(_prev_locale)
	StoryEntry.window_forced = 0
	StoryEntry.debug_run = false
	await process_frame


func _press(keycode: Key) -> void:
	var ev := InputEventKey.new()
	ev.keycode = keycode
	ev.physical_keycode = keycode
	ev.pressed = true
	root.push_input(ev)


func _find_node(scope: Node, node_name: String) -> Node:
	return scope.find_child(node_name, true, false) if scope != null else null
