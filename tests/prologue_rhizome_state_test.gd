extends SceneTree
## Verifies #532: PrologueRhizomeState facade, BFantasyBranchMachine 5-branch state
## machine with lightweight imagination check, and ImaginedLesson cue hooks.

const Harness = preload("res://tests/test_harness.gd")
const RhizomeState = preload("res://scripts/narrative/prologue_rhizome_state.gd")
const BFantasy = preload("res://scripts/narrative/b_fantasy_branch_machine.gd")
const ImaginedLessonScript = preload("res://scenes/locations/classroom/imagined_lesson.gd")


func _initialize() -> void:
	Harness.arm_watchdog(self, 60.0, "prologue_rhizome_state_test.gd")
	call_deferred("_run")


func _run() -> void:
	var check := Harness.Checker.new()
	var states := Harness.ensure_state_autoloads(self)
	var gs: Node = states.get("game_state")
	check.expect(gs != null, "GameState autoload missing.")
	if gs == null:
		Harness.finish(self, check.failures, "")
		return

	Harness.stage = "defaults"
	gs.clear()
	check.expect(RhizomeState.get_q_familiarity(gs) == 0, "default q_familiarity should be 0.")
	check.expect(not RhizomeState.is_q_following(gs), "default q_following should be false.")
	check.expect(not RhizomeState.q_will_assist(gs), "default q_will_assist should be false.")
	check.expect(RhizomeState.get_bully_status(gs) == "unmet", "default bully_status should be unmet.")
	check.expect(RhizomeState.get_name_mode(gs) == "unset", "default name_mode should be unset.")
	check.expect(RhizomeState.get_custom_name(gs) == "", "default custom_name should be empty.")
	check.expect(RhizomeState.get_b_fantasy_outcome(gs) == "none", "default b_fantasy_outcome should be none.")
	check.expect(RhizomeState.get_popup_exit_mode(gs) == "none", "default popup_exit_mode should be none.")

	Harness.stage = "mutations_and_validation"
	RhizomeState.set_q_familiarity(gs, 99)
	check.expect(RhizomeState.get_q_familiarity(gs) == 3, "q_familiarity should clamp to 3.")
	check.expect(RhizomeState.q_will_assist(gs), "q_will_assist should be true when familiarity >= 1.")
	RhizomeState.set_q_familiarity(gs, -5)
	check.expect(RhizomeState.get_q_familiarity(gs) == 0, "q_familiarity should clamp to 0.")
	RhizomeState.set_q_following(gs, true)
	check.expect(RhizomeState.q_will_assist(gs), "q_will_assist should be true when q_following is true.")

	check.expect(RhizomeState.set_bully_status(gs, "basketball_duel"), "valid bully_status should succeed.")
	check.expect(not RhizomeState.set_bully_status(gs, "bogus"), "invalid bully_status should be rejected.")
	check.expect(RhizomeState.get_bully_status(gs) == "basketball_duel", "invalid write must not overwrite bully_status.")

	check.expect(RhizomeState.set_name_mode(gs, "custom_fake", "K."), "valid name_mode should succeed.")
	check.expect(not RhizomeState.set_name_mode(gs, "invalid_mode"), "invalid name_mode should be rejected.")
	check.expect(RhizomeState.get_custom_name(gs) == "K.", "custom_name should persist.")

	check.expect(RhizomeState.set_popup_exit_mode(gs, "refused_10"), "valid popup_exit_mode should succeed.")
	check.expect(not RhizomeState.set_popup_exit_mode(gs, "nope"), "invalid popup_exit_mode should be rejected.")

	Harness.stage = "b_fantasy_branches"
	var branches := BFantasy.list_branches()
	check.expect(branches.size() == 5, "BFantasy should expose 5 branches, got %d." % branches.size())
	var low_chance := BFantasy.compute_imagination_chance(1, 8)
	var high_chance := BFantasy.compute_imagination_chance(10, 8)
	check.expect(high_chance > low_chance, "Higher imagination should yield higher probability.")

	var seen_outcomes: Array[String] = []
	for branch_id in BFantasy.BRANCH_ORDER:
		var res := BFantasy.resolve_branch(branch_id, gs, 8, 0.05)
		check.expect(bool(res.get("ok", false)), "Branch %s should resolve ok." % branch_id)
		var outcome := String(res.get("outcome", ""))
		check.expect(RhizomeState.get_b_fantasy_outcome(gs) == outcome, "GameState should store b_fantasy_outcome for %s." % branch_id)
		check.expect(not String(res.get("irony_hook_key", "")).is_empty(), "Branch %s should expose irony_hook_key." % branch_id)
		seen_outcomes.append(outcome)
	check.expect(seen_outcomes.size() == 5, "All 5 B fantasy outcomes should resolve.")

	var absurd_fail := BFantasy.resolve_branch("absurd_bizarre", gs, 1, 0.99)
	check.expect(not bool(absurd_fail.get("passed", true)), "High roll against low imagination should fail check.")

	Harness.stage = "imagined_lesson_hook"
	var lesson: Node = ImaginedLessonScript.new()
	lesson.call("apply_branch_cue", "absurd_wild", "rhizome.b_fantasy.irony.absurd")
	check.expect(String(lesson.call("get_branch_cue")) == "absurd_wild", "ImaginedLesson should store branch cue.")
	check.expect(String(lesson.call("get_irony_hook")) == "rhizome.b_fantasy.irony.absurd", "ImaginedLesson should store irony hook.")
	lesson.free()

	Harness.stage = "snapshot_roundtrip"
	var snap: Dictionary = gs.call("to_snapshot")
	gs.clear()
	check.expect(RhizomeState.get_bully_status(gs) == "unmet", "clear() should reset rhizome flags.")
	gs.call("restore_snapshot", snap)
	check.expect(RhizomeState.get_bully_status(gs) == "basketball_duel", "snapshot should restore bully_status.")
	check.expect(RhizomeState.get_custom_name(gs) == "K.", "snapshot should restore custom_name.")
	check.expect(RhizomeState.get_popup_exit_mode(gs) == "refused_10", "snapshot should restore popup_exit_mode.")

	Harness.clear_session_state(self)
	Harness.finish(self, check.failures, "prologue rhizome state and B fantasy branches verified.")
