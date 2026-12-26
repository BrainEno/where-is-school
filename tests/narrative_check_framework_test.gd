extends SceneTree
## Automated test for the upgraded Narrative Check Framework:
## Passive / Active / White / Red checks, retry policies, exact 2d6 probability %,
## deterministic forced dice & forced outcome overrides, locked choices & condition traces.

var _failures: Array[String] = []


func _assert(cond: bool, msg: String) -> void:
	if not cond:
		_failures.append(msg)
		push_error("FAIL: " + msg)


func _initialize() -> void:
	call_deferred("_run")


func _run() -> void:
	_test_probability_and_overrides()
	_test_exhaustive_2d6_probabilities()
	_test_white_and_red_retry_policies()
	_test_locked_choices_and_condition_trace()
	await _test_debug_override_cleanup_on_exit()
	CheckResolver.clear_global_overrides()
	if _failures.is_empty():
		print("PASS: narrative_check_framework_test")
		quit(0)
	else:
		print("narrative_check_framework_test: FAIL (%d)" % _failures.size())
		quit(1)


func _test_probability_and_overrides() -> void:
	# 2d6 >= 7 has 21/36 = 58%
	_assert(CheckResolver.probability_percent(0, 7, 0) == 58, "2d6 >= 7 probability == 58%")
	_assert(CheckResolver.probability_percent(0, 12, 0) == 3, "2d6 >= 12 probability == 3%")
	_assert(CheckResolver.probability_percent(5, 7, 0) == 100, "2d6 + 5 >= 7 probability == 100%")

	_assert(CheckResolver.resolve_check_type({"kind": "hidden"}) == "passive", "hidden -> passive")
	_assert(CheckResolver.resolve_check_type({"repeatable": true}) == "white", "repeatable -> white")
	_assert(CheckResolver.resolve_check_type({"check_type": "white"}) == "white", "explicit white")
	_assert(CheckResolver.resolve_check_type({}) == "red", "default visible -> red")

	var resolver := CheckResolver.new(42)
	# Forced dice override
	resolver.set_forced_dice([6, 5])
	var r1 := resolver.roll(&"insight", 2, 11, 0, "test/k1")
	_assert(bool(r1["success"]) == true, "forced dice [6,5] + 2 >= 11 passes")
	_assert(r1["dice"] == [6, 5], "forced dice faces preserved")

	# Forced outcome failure overrides high ability
	resolver.set_forced_outcome("failure")
	var r2 := resolver.roll(&"insight", 6, 8, 0, "test/k2")
	_assert(bool(r2["success"]) == false, "forced failure overrides high ability")

	# Forced outcome success overrides low ability
	resolver.set_forced_outcome("success")
	var r3 := resolver.roll(&"insight", 0, 14, 0, "test/k3")
	_assert(bool(r3["success"]) == true, "forced success overrides low ability")
	resolver.clear_overrides()
	_assert(not resolver.has_overrides(), "clear_overrides resets state")


func _test_white_and_red_retry_policies() -> void:
	var no_flags := func(_f: StringName) -> bool: return false
	var has_clue := func(f: StringName) -> bool: return f == &"found_clue"
	var prior_fail := {"success": false, "ability_value": 2}

	var red := {"check_type": "red", "retry_policy": "never"}
	_assert(not DialogueRuntimeHelper.can_retry_recorded_check(red, prior_fail, 5, no_flags), "red check cannot retry")

	var white_inc := {"check_type": "white", "retry_policy": "on_ability_increase"}
	_assert(not DialogueRuntimeHelper.can_retry_recorded_check(white_inc, prior_fail, 2, no_flags), "white blocked before ability increase")
	_assert(DialogueRuntimeHelper.can_retry_recorded_check(white_inc, prior_fail, 3, no_flags), "white unlocks on ability increase")

	var white_flag := {"check_type": "white", "retry_policy": "on_flag", "retry_flag": "found_clue"}
	_assert(not DialogueRuntimeHelper.can_retry_recorded_check(white_flag, prior_fail, 2, no_flags), "white on_flag blocked without flag")
	_assert(DialogueRuntimeHelper.can_retry_recorded_check(white_flag, prior_fail, 2, has_clue), "white on_flag unlocks with flag")
	var consumed_fail := {"success": false, "ability_value": 2, "retry_flag_consumed": true}
	_assert(
		not DialogueRuntimeHelper.can_retry_recorded_check(white_flag, consumed_fail, 2, has_clue),
		"white on_flag does not allow infinite rerolls once consumed"
	)


func _test_exhaustive_2d6_probabilities() -> void:
	for needed in range(1, 15):
		var wins := 0
		for d1 in range(1, 7):
			for d2 in range(1, 7):
				if d1 + d2 >= needed:
					wins += 1
		var expected := roundi(float(wins) * 100.0 / 36.0)
		var actual := CheckResolver.probability_percent(0, needed, 0)
		_assert(actual == expected, "2d6 probability for needed=%d expected %d got %d" % [needed, expected, actual])


func _test_debug_override_cleanup_on_exit() -> void:
	var dbg_script := load("res://scripts/debug/debug_narrative.gd")
	var dbg: Node = dbg_script.new()
	root.add_child(dbg)
	await process_frame
	dbg.call("force_check_success")
	_assert(CheckResolver.has_global_overrides(), "debug narrative sets global override")
	dbg.queue_free()
	await process_frame
	await process_frame
	_assert(not CheckResolver.has_global_overrides(), "debug narrative clears global override on exit_tree")


func _test_locked_choices_and_condition_trace() -> void:
	var n := DialogueGraph.DialogueNode.new()
	n.node_id = &"root"
	n.speaker_id = &"narrator"
	n.text = "A locked door stands ahead."

	var c1 := DialogueGraph.DialogueChoice.new()
	c1.choice_id = &"open_door"
	c1.text = "Unlock with brass key"
	c1.next_id = &"end_open"
	c1.requires = {&"has_brass_key": true}
	c1.show_when_locked = true
	c1.lock_reason = "Requires brass key"

	var c2 := DialogueGraph.DialogueChoice.new()
	c2.choice_id = &"walk_away"
	c2.text = "Step back"
	c2.next_id = &"end_back"

	n.choices = [c1, c2]
	var state := {}
	var lookup := func(k: StringName, d: Variant) -> Variant: return state.get(k, d)
	var is_set := func(k: StringName) -> bool: return bool(state.get(k, false))

	var presented := DialogueRuntimeHelper.build_presented_choices(&"branch_test", n, lookup, is_set)
	_assert(presented.size() == 2, "show_when_locked keeps locked choice visible")
	_assert(bool(presented[0]["locked"]) == true, "choice 0 is locked")
	_assert(String(presented[0]["lock_reason"]) == "Requires brass key", "lock reason propagated")
	_assert(bool(presented[1]["locked"]) == false, "choice 1 is unlocked")

	var inspected := DialogueRuntimeHelper.inspect_choices(&"branch_test", n, lookup, is_set)
	_assert(inspected.size() == 2, "inspect_choices returns all choices")
	var trace: Dictionary = inspected[0]["trace"]
	_assert(not bool(trace["passed"]) and (trace["failed"] as Array).size() == 1, "condition trace reports failed key")
