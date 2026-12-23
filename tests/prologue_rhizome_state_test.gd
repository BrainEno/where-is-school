extends SceneTree
## Verifies #532: PrologueRhizomeState static facade, BFantasyBranchMachine 5-branch
## state machine with lightweight imagination check, and ImaginedLesson cue hooks.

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
	var machine := BFantasy.new()
	check.expect(machine.get_check_voice() == "imagination", "B fantasy check must use imagination voice.")
	check.expect(not machine.uses_physical_dice(), "B fantasy check must not use physical dice animation.")

	machine.begin_fantasy()
	check.expect(machine.is_in_fantasy(), "begin_fantasy should enter fantasy state.")
	var r_skip := machine.skip_fantasy(gs)
	check.expect(String(r_skip.get("outcome", "")) == RhizomeState.FANTASY_SKIPPED, "skip_fantasy should set skipped.")
	check.expect(RhizomeState.get_b_fantasy_outcome(gs) == RhizomeState.FANTASY_SKIPPED, "GameState should store skipped.")

	machine.begin_fantasy()
	var r_conv := machine.choose_conventional(gs)
	check.expect(String(r_conv.get("outcome", "")) == RhizomeState.FANTASY_CONVENTIONAL, "choose_conventional should set conventional.")

	machine.begin_fantasy()
	var r_abs_ok := machine.choose_absurd(gs, 5, 10)
	check.expect(String(r_abs_ok.get("outcome", "")) == RhizomeState.FANTASY_ABSURD_SUCCESS, "low roll absurd should succeed.")

	machine.begin_fantasy()
	var r_abs_fail := machine.choose_absurd(gs, 1, 2)
	check.expect(String(r_abs_fail.get("outcome", "")) == RhizomeState.FANTASY_ABSURD_FAIL, "high roll absurd should fail.")

	machine.begin_fantasy()
	var r_early := machine.exit_fantasy_early(gs)
	check.expect(String(r_early.get("outcome", "")) == RhizomeState.FANTASY_EXITED_EARLY, "exit_fantasy_early should set exited_early.")

	Harness.stage = "imagined_lesson_hook"
	var lesson: Node = ImaginedLessonScript.new()
	lesson.call("apply_branch_cue", "absurd_success", "rhizome.b_fantasy.irony.absurd")
	check.expect(String(lesson.call("get_branch_cue")) == "absurd_success", "ImaginedLesson should store branch cue.")
	check.expect(String(lesson.call("get_irony_hook")) == "rhizome.b_fantasy.irony.absurd", "ImaginedLesson should store irony hook.")
	lesson.free()

	Harness.stage = "snapshot_roundtrip"
	var snap: Dictionary = gs.call("get_snapshot")
	gs.clear()
	check.expect(RhizomeState.get_bully_status(gs) == "unmet", "clear() should reset rhizome flags.")
	gs.call("replace_snapshot", snap)
	check.expect(RhizomeState.get_bully_status(gs) == "basketball_duel", "snapshot should restore bully_status.")
	check.expect(RhizomeState.get_custom_name(gs) == "K.", "snapshot should restore custom_name.")
	check.expect(RhizomeState.get_popup_exit_mode(gs) == "refused_10", "snapshot should restore popup_exit_mode.")

	Harness.clear_session_state(self)
	Harness.finish(self, check.failures, "prologue rhizome state and B fantasy branches verified.")
