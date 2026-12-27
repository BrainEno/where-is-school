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

	# Checkpoints & fast-forward on a real Main scene.
	var cps: Array = dbg.list_checkpoints()
	_assert(cps.size() == 7, "list_checkpoints returns 7 verified checkpoints (got %d)" % cps.size())
	var main_packed := load("res://scenes/main/main.tscn") as PackedScene
	var world := main_packed.instantiate()
	var opening := world.get_node(^"OpeningSequence") as OpeningSequence
	opening.autostart = false
	root.add_child(world)
	current_scene = world
	opening.allow_player_control()
	world.get_node(^"InnerVoiceDirector").set_process(false)
	await process_frame
	await process_frame

	var gs := root.get_node(^"GameState")
	gs.call("set_flag", &"dev_stale_flag", true)
	narrative_state.call("record", &"dev_keep_entry", &"protagonist", "Checkpoint fixture note.")
	_assert(dbg.jump_checkpoint("playground", true, true), "jump_checkpoint(playground) succeeds")
	await process_frame
	_assert(not bool(gs.call("has_flag", &"dev_stale_flag")), "reset_flags clears stale flag")
	_assert(bool(narrative_state.call("has_entry", &"dev_keep_entry")), "keep_knowledge preserves entry")
	_assert(gs.call("get_flag", StoryFlags.CURRENT_LOCATION) == &"playground", "CURRENT_LOCATION updated to playground")

	_assert(dbg.jump_checkpoint("n_class", true, false), "jump_checkpoint(n_class) succeeds")
	await process_frame
	_assert(not bool(narrative_state.call("has_entry", &"dev_keep_entry")), "keep_knowledge=false clears entries")
	_assert(bool(gs.call("get_flag", StoryFlags.N_ARRIVED, false)), "n_class checkpoint sets N_ARRIVED")
	var dctrl := world.get_node(^"DialogueController") as DialogueController
	_assert(
		dctrl.get_runtime().is_active() and dctrl.get_runtime().get_active_conversation_id() == &"n_class",
		"n_class checkpoint starts n_class dialogue"
	)
	_assert(dbg.reset_current_location(), "reset_current_location reloads active scene")
	await process_frame
	dbg.refresh()
	var ch_pick := dbg.find_child("ChapterPick", true, false) as OptionButton
	var cv_pick := dbg.find_child("ConversationPick", true, false) as OptionButton
	var nd_pick := dbg.find_child("NodePick", true, false) as OptionButton
	_assert(
		ch_pick != null and ch_pick.item_count > 0
			and cv_pick != null and cv_pick.item_count > 0
			and nd_pick != null and nd_pick.item_count > 0,
		"cascading pickers populate from live DialogueLibrary"
	)
	var live_audit: Dictionary = dbg.audit_dialogue_graphs()
	_assert(int(live_audit.get("conversations", 0)) > 0, "audit_dialogue_graphs scans live conversations")
	if dctrl.get_runtime().is_active():
		dctrl.get_runtime().abort_debug()
	if dctrl.is_busy():
		DialoguePresentationHelper.close_presentation(dctrl)
	world.queue_free()
	await process_frame

	dbg.queue_free()
	await process_frame
	if _failures.is_empty():
		print("PASS: narrative_debug_test")
		quit(0)
	else:
		print("narrative_debug_test: FAIL (%d)" % _failures.size())
		quit(1)
