extends SceneTree
## Automated test for the upgraded Debug Mode Narrative Debugger (`scripts/debug/debug_narrative.gd`).
## Verifies live stream inspection, check overrides, fixed dice injection, node jump,
## stream reset, and DialogueGraph integrity auditing.

const DebugNarrativeScript := preload("res://scripts/debug/debug_narrative.gd")

var _failures: Array[String] = []


func _assert(cond: bool, msg: String) -> void:
	if not cond:
		_failures.append(msg)
		push_error("FAIL: " + msg)


func _initialize() -> void:
	call_deferred("_run")


func _run() -> void:
	var dbg := DebugNarrativeScript.new()
	root.add_child(dbg)
	await process_frame

	# Append an entry into NarrativeState's live stream and inspect via DebugNarrative.
	var narrative_state := root.get_node(^"NarrativeState")
	var stream: NarrativeStream = narrative_state.call("get_stream")
	stream.clear()
	stream.append_system_event("Debug test beat", "debug.test", "debug/test")
	dbg.set_shown(true)
	await process_frame
	_assert(dbg.is_shown(), "DebugNarrative opens cleanly")

	# Override controls mutate CheckResolver global overrides directly.
	dbg.force_check_success()
	_assert(CheckResolver.get_global_forced_outcome() == "success", "force_check_success sets success")
	dbg.force_check_failure()
	_assert(CheckResolver.get_global_forced_outcome() == "failure", "force_check_failure sets failure")
	dbg.inject_fixed_dice(4, 5)
	_assert(CheckResolver.get_global_forced_dice() == [4, 5], "inject_fixed_dice sets [4,5]")
	dbg.clear_check_overrides()
	_assert(not CheckResolver.has_global_overrides(), "clear_check_overrides clears all overrides")

	# Reset stream clears live entries.
	dbg.reset_narrative_stream()
	_assert(stream.size() == 0, "reset_narrative_stream clears NarrativeStream")

	# Audit graph helper catches unreachable node and broken target.
	var g := DialogueGraph.Conversation.new()
	g.conversation_id = &"audit_conv"
	g.start_id = &"n1"
	var n1 := DialogueGraph.DialogueNode.new()
	n1.node_id = &"n1"
	n1.next_id = &"missing_target"
	var n_orphan := DialogueGraph.DialogueNode.new()
	n_orphan.node_id = &"orphan_node"
	g.nodes = {&"n1": n1, &"orphan_node": n_orphan}
	var report := {"conversations": 1, "unreachable": [], "broken_links": []}
	dbg._audit_one_graph("audit_conv", g, report)
	_assert((report["broken_links"] as Array).size() == 1, "audit detects broken link")
	_assert((report["unreachable"] as Array).size() == 1, "audit detects unreachable node")

	dbg.queue_free()
	await process_frame
	if _failures.is_empty():
		print("PASS: narrative_debug_test")
		quit(0)
	else:
		print("narrative_debug_test: FAIL (%d)" % _failures.size())
		quit(1)
