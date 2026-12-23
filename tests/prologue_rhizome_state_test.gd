extends SceneTree
## Verifies #532: PrologueRhizomeState nested JSON contract (bounds, thresholds, enums)
## and BFantasyBranchMachine 5-path transitions using `imagination` (no physical dice).

const Harness = preload("res://tests/test_harness.gd")
const RhizomeState = preload("res://scripts/narrative/prologue_rhizome_state.gd")
const BFantasyMachine = preload("res://scripts/narrative/b_fantasy_branch_machine.gd")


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

	Harness.stage = "config_bounds_and_thresholds"
	check.expect(RhizomeState.min_familiarity() == -10, "min_familiarity must be -10.")
	check.expect(RhizomeState.max_familiarity() == 20, "max_familiarity must be 20.")
	check.expect(RhizomeState.follow_threshold() == 2, "follow_threshold must be 2.")
	check.expect(RhizomeState.assist_threshold() == 3, "assist_threshold must be 3.")
	check.expect(RhizomeState.archive_accompany_threshold() == 2, "archive_accompany_threshold must be 2.")

	gs.clear()
	check.expect(RhizomeState.set_q_familiarity(gs, -99) == -10, "familiarity should clamp to -10.")
	check.expect(RhizomeState.set_q_familiarity(gs, 99) == 20, "familiarity should clamp to 20.")

	# Threshold separation: at familiarity=2 -> follows & accompanies archive, does NOT assist
	RhizomeState.set_q_familiarity(gs, 2)
	check.expect(RhizomeState.evaluate_q_follow(gs), "familiarity=2 should follow.")
	check.expect(RhizomeState.should_q_accompany_archive(gs), "familiarity=2 should accompany archive.")
	check.expect(not RhizomeState.q_will_assist(gs), "familiarity=2 must NOT assist even when q_following=true.")

	# At familiarity=3 -> assists as well
	RhizomeState.set_q_familiarity(gs, 3)
	check.expect(RhizomeState.q_will_assist(gs), "familiarity=3 must assist.")

	Harness.stage = "enums"
	check.expect(RhizomeState.get_bully_status(gs) == "none", "default bully_status must be none.")
	check.expect(not RhizomeState.set_bully_status(gs, "unmet"), "unmet must be rejected in favor of none.")
	check.expect(RhizomeState.set_bully_status(gs, "hostile"), "hostile should be accepted.")
	check.expect(RhizomeState.set_bully_status(gs, "basketball_duel"), "basketball_duel should be accepted.")
	check.expect(RhizomeState.set_bully_status(gs, "sidekick"), "sidekick should be accepted.")

	for m in ["unknown", "custom_fake", "ignored", "found"]:
		check.expect(RhizomeState.set_name_mode(gs, m, "TestName" if m == "custom_fake" else ""), "name_mode %s must be accepted." % m)
		check.expect(RhizomeState.get_name_mode(gs) == m, "name_mode %s must roundtrip." % m)
	check.expect(not RhizomeState.set_name_mode(gs, "bogus"), "invalid name_mode must be rejected.")

	Harness.stage = "b_fantasy_5_paths"
	var machine := BFantasyMachine.new()
	check.expect(machine.get_check_voice() == "imagination", "B fantasy must use imagination voice.")
	check.expect(not machine.uses_physical_dice(), "B fantasy must not use physical dice.")
	check.expect(String(machine.skip_fantasy(gs).get("outcome", "")) == "skipped", "skip path.")
	check.expect(String(machine.choose_conventional(gs).get("outcome", "")) == "conventional", "conventional path.")
	var win := machine.choose_absurd(gs, 6, 10)
	check.expect(String(win.get("outcome", "")) == "absurd_success", "absurd success path.")
	var loss := machine.choose_absurd(gs, 1, 2)
	check.expect(String(loss.get("outcome", "")) == "absurd_fail", "absurd fail path.")
	check.expect(not (loss.get("irony_hook", {}) as Dictionary).is_empty(), "absurd fail must expose irony hook payload.")
	check.expect(String(machine.exit_fantasy_early(gs).get("outcome", "")) == "exited_early", "exited_early path.")

	if check.failures.is_empty():
		print("PASS: prologue rhizome state contract and B fantasy 5-path machine verified.")
	Harness.finish(self, check.failures, "")
