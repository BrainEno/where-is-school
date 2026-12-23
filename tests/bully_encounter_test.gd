extends SceneTree
## Verifies #534: truancy bully encounter branches, Q familiarity threshold separation,
## basketball duel penalty lifecycle (not on check pass; cleared on win), and real YardDoor mount.

const Harness = preload("res://tests/test_harness.gd")
const RhizomeState = preload("res://scripts/narrative/prologue_rhizome_state.gd")
const EncounterMachine = preload("res://scripts/narrative/bully_encounter_machine.gd")
const BullyPresence = preload("res://scripts/world/bully_presence.gd")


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

	gs.clear()
	check.expect(not EncounterMachine.should_trigger(gs, &"corridor"), "Should not trigger without skipped_class.")
	gs.call("set_flag", StoryFlags.SKIPPED_CLASS, true)
	check.expect(EncounterMachine.should_trigger(gs, &"corridor"), "Should trigger in corridor when skipped_class is true.")
	check.expect(EncounterMachine.get_near_exit() == &"YardDoor", "near_exit must match corridor.tscn YardDoor.")

	# Q familiarity 2 -> follows, does NOT assist
	RhizomeState.set_q_familiarity(gs, 2)
	RhizomeState.evaluate_q_follow(gs)
	var div2 := EncounterMachine.get_q_divergence_hook(gs)
	check.expect(bool(div2.get("q_follows", false)), "familiarity=2 should follow.")
	check.expect(not bool(div2.get("q_assists", false)), "familiarity=2 must NOT assist.")

	# Q familiarity 3 -> assists
	RhizomeState.set_q_familiarity(gs, 3)
	var div3 := EncounterMachine.get_q_divergence_hook(gs)
	check.expect(bool(div3.get("q_assists", false)), "familiarity=3 should assist.")

	# Real corridor.tscn YardDoor mount
	var corridor_packed := load("res://scenes/locations/corridor/corridor.tscn") as PackedScene
	check.expect(corridor_packed != null, "corridor.tscn must load.")
	var corridor := corridor_packed.instantiate() as Node3D
	root.add_child(corridor)
	var yard_door := corridor.get_node_or_null(^"Interactables/YardDoor") as Node3D
	check.expect(yard_door != null, "corridor.tscn must contain Interactables/YardDoor.")
	var presence := BullyPresence.attach_to_corridor(corridor, gs)
	check.expect(presence != null and presence.is_active(), "BullyPresence should activate in corridor on truancy.")
	check.expect(presence.has_visual(), "BullyPresence should instantiate court_classmate.glb visual.")

	# Branch: reason_check pass -> basketball_duel, NO premature penalty!
	var r_pass := presence.interact("reason_check", gs, 8, 0.1)
	check.expect(bool(r_pass.get("passed", false)), "reason_check should pass on low roll.")
	check.expect(String(r_pass.get("bully_status", "")) == "basketball_duel", "status should be basketball_duel.")
	check.expect(bool(r_pass.get("duel_pending", false)), "duel_pending should be true.")
	check.expect(not bool(gs.call("get_flag", StoryFlags.BULLY_BASKETBALL_PENALTY, false)), "reason_check pass must NOT prematurely set loss penalty.")
	check.expect(not presence.is_active(), "Presence should deactivate and clean up after resolution.")

	# Loss sets penalty; subsequent win clears penalty
	var loss := EncounterMachine.record_basketball_duel_outcome(gs, false)
	check.expect(bool(loss.get("penalty_applied", false)), "losing duel must apply penalty.")
	check.expect(bool(gs.call("get_flag", StoryFlags.BULLY_BASKETBALL_PENALTY, false)), "penalty flag must be true after loss.")
	var win := EncounterMachine.record_basketball_duel_outcome(gs, true)
	check.expect(not bool(win.get("penalty_applied", false)), "winning duel must clear penalty.")
	check.expect(not bool(gs.call("get_flag", StoryFlags.BULLY_BASKETBALL_PENALTY, false)), "penalty flag must be false after win.")

	# Reset for flee -> dead_end_hook without fabricated prose
	gs.clear()
	gs.call("set_flag", StoryFlags.SKIPPED_CLASS, true)
	var flee_res := EncounterMachine.resolve_branch("flee", gs)
	check.expect(bool(flee_res.get("dead_end_hook", false)), "flee branch should expose dead_end_hook.")

	# Reset for adult_counterattack -> sidekick + team_match_ready
	gs.clear()
	gs.call("set_flag", StoryFlags.SKIPPED_CLASS, true)
	var ca_res := EncounterMachine.resolve_branch("adult_counterattack", gs, 10, 0.05)
	check.expect(String(ca_res.get("bully_status", "")) == "sidekick", "adult_counterattack pass must enter sidekick.")
	check.expect(bool(ca_res.get("team_match_ready", false)), "adult_counterattack pass must mark team_match_ready.")

	corridor.queue_free()
	if check.failures.is_empty():
		print("PASS: truancy bully encounter machine, duel penalty lifecycle, and corridor YardDoor mount verified.")
	Harness.finish(self, check.failures, "")
