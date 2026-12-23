extends SceneTree
## Verifies #534: Truancy bully encounter trigger, Q familiarity divergence,
## 4 response branches, playground transition hooks, backboard penalty hook,
## and BullyPresence runtime visibility controller.

const Harness = preload("res://tests/test_harness.gd")
const RhizomeState = preload("res://scripts/narrative/prologue_rhizome_state.gd")
const BullyMachine = preload("res://scripts/narrative/bully_encounter_machine.gd")
const BullyPresenceScript = preload("res://scripts/world/bully_presence.gd")


func _initialize() -> void:
	Harness.arm_watchdog(self, 60.0, "bully_encounter_test.gd")
	call_deferred("_run")


func _run() -> void:
	var check := Harness.Checker.new()
	var states := Harness.ensure_state_autoloads(self)
	var gs: Node = states.get("game_state")
	check.expect(gs != null, "GameState autoload missing.")
	if gs == null:
		Harness.finish(self, check.failures, "")
		return

	Harness.stage = "trigger_gating"
	gs.clear()
	check.expect(not BullyMachine.should_trigger(gs, &"corridor"), "Should not trigger without skipped_class.")
	gs.call("set_flag", StoryFlags.SKIPPED_CLASS, true)
	check.expect(BullyMachine.should_trigger(gs, &"corridor"), "Should trigger in corridor when skipped_class is true.")
	check.expect(not BullyMachine.should_trigger(gs, &"classroom"), "Should not trigger outside corridor.")
	check.expect(BullyMachine.list_choices().size() == 4, "Should list exactly 4 response branches.")

	Harness.stage = "q_divergence"
	var q_standby := BullyMachine.get_q_divergence_hook(gs)
	check.expect(not bool(q_standby.get("q_assists", true)), "Q should stand by at familiarity 0.")
	check.expect(String(q_standby.get("hook_key", "")) == "rhizome.bully.q.stand_by", "Stand-by hook key mismatch.")

	RhizomeState.set_q_familiarity(gs, 2)
	var q_assist := BullyMachine.get_q_divergence_hook(gs)
	check.expect(bool(q_assist.get("q_assists", false)), "Q should assist when familiar.")
	check.expect(String(q_assist.get("hook_key", "")) == "rhizome.bully.q.assist", "Assist hook key mismatch.")
	check.expect(BullyMachine.compute_check_chance(5, 8, true) > BullyMachine.compute_check_chance(5, 8, false),
		"Q assist should improve check chance.")

	Harness.stage = "four_branches"
	# 1. comply
	gs.clear()
	gs.call("set_flag", StoryFlags.SKIPPED_CLASS, true)
	var r_comply := BullyMachine.resolve_branch("comply", gs)
	check.expect(bool(r_comply.get("ok", false)) and RhizomeState.get_bully_status(gs) == "hostile", "comply should set hostile.")

	# 2. reason_check pass -> basketball_duel + playground + penalty hook
	gs.clear()
	gs.call("set_flag", StoryFlags.SKIPPED_CLASS, true)
	var r_reason := BullyMachine.resolve_branch("reason_check", gs, 10, 0.05)
	check.expect(bool(r_reason.get("passed", false)), "reason_check low roll should pass.")
	check.expect(RhizomeState.get_bully_status(gs) == "basketball_duel", "reason_check pass should set basketball_duel.")
	check.expect(String(r_reason.get("destination_scene", "")).ends_with("playground.tscn"), "reason_check pass should route to playground.tscn.")
	var loss := BullyMachine.record_basketball_duel_outcome(gs, false)
	check.expect(bool(loss.get("penalty_applied", false)) and bool(gs.call("get_flag", StoryFlags.BULLY_BASKETBALL_PENALTY)),
		"basketball duel loss should record backboard rebound penalty flag.")
	var win := BullyMachine.record_basketball_duel_outcome(gs, true)
	check.expect(not bool(win.get("penalty_applied", true)), "basketball duel win should clear penalty.")

	# 3. flee -> dead-end corner hook
	gs.clear()
	gs.call("set_flag", StoryFlags.SKIPPED_CLASS, true)
	var r_flee := BullyMachine.resolve_branch("flee", gs)
	check.expect(bool(r_flee.get("dead_end_hook", false)), "flee should flag dead_end_hook.")
	check.expect(RhizomeState.get_bully_status(gs) == "hostile", "flee should set hostile.")

	# 4. adult_counterattack pass -> sidekick + playground team match hook
	gs.clear()
	gs.call("set_flag", StoryFlags.SKIPPED_CLASS, true)
	var r_adult := BullyMachine.resolve_branch("adult_counterattack", gs, 10, 0.05)
	check.expect(bool(r_adult.get("passed", false)), "adult_counterattack low roll should pass.")
	check.expect(RhizomeState.get_bully_status(gs) == "sidekick", "adult_counterattack pass should set sidekick.")
	check.expect(String(r_adult.get("extra_hook_key", "")) == "rhizome.bully.hook.international_students_match",
		"sidekick branch should expose international students match hook.")

	Harness.stage = "runtime_presence"
	gs.clear()
	var presence: Node3D = BullyPresenceScript.new()
	root.add_child(presence)
	check.expect(not bool(presence.call("sync_with_state", gs, &"corridor")), "Presence should be inactive before truancy.")
	gs.call("set_flag", StoryFlags.SKIPPED_CLASS, true)
	check.expect(bool(presence.call("sync_with_state", gs, &"corridor")), "Presence should activate on truancy.")
	check.expect(String(presence.call("get_model_path")).ends_with("court_classmate.glb"), "Presence should reference court_classmate.glb.")
	check.expect(StringName(presence.call("get_near_exit")) == &"PlaygroundDoor", "Presence should anchor near PlaygroundDoor.")
	presence.call("interact", "comply", gs)
	check.expect(not bool(presence.call("is_active")), "Presence should deactivate after encounter resolves.")
	root.remove_child(presence)
	presence.free()

	Harness.clear_session_state(self)
	Harness.finish(self, check.failures, "truancy bully encounter machine and runtime presence verified.")
