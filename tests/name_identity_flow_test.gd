extends SceneTree
## Verifies #535: Teacher N's 3-way name-question response flow, archive entrance
## hooks (Q accompany vs solo, custom-fake mismatch), read-only CRT user echo,
## and CustomNameModal confirm/cancel/validation lifecycle.

const Harness = preload("res://tests/test_harness.gd")
const RhizomeState = preload("res://scripts/narrative/prologue_rhizome_state.gd")
const NameFlow = preload("res://scripts/narrative/name_identity_flow.gd")
const CustomNameModalScript = preload("res://scripts/ui/custom_name_modal.gd")


func _initialize() -> void:
	Harness.arm_watchdog(self, 60.0, "name_identity_flow_test.gd")
	call_deferred("_run")


func _run() -> void:
	var check := Harness.Checker.new()
	var states := Harness.ensure_state_autoloads(self)
	var gs: Node = states.get("game_state")
	check.expect(gs != null, "GameState autoload missing.")
	if gs == null:
		Harness.finish(self, check.failures, "")
		return

	Harness.stage = "choices_list"
	check.expect(NameFlow.list_choices().size() == 3, "NameIdentityFlow should expose 3 choices.")

	Harness.stage = "branch_unknown"
	gs.clear()
	var res_solo := NameFlow.apply_choice("ask_own_name", gs)
	check.expect(bool(res_solo.get("ok", false)), "ask_own_name should succeed.")
	check.expect(RhizomeState.get_name_mode(gs) == "unknown", "name_mode should be unknown.")
	check.expect(bool(gs.call("get_flag", StoryFlags.NAME_QUEST_ACTIVE)), "NAME_QUEST_ACTIVE should be true.")
	check.expect(not bool(res_solo.get("q_accompanies", true)), "Q should not accompany at familiarity 0.")
	check.expect(String(res_solo.get("route_hook_key", "")) == "rhizome.name.solo_archive", "Solo archive hook expected.")
	check.expect(NameFlow.get_computer_room_user_echo(gs) == "", "unknown mode should have empty CRT user echo.")

	RhizomeState.set_q_familiarity(gs, 2)
	var res_q := NameFlow.apply_choice("ask_own_name", gs)
	check.expect(bool(res_q.get("q_accompanies", false)), "Q should accompany when familiar.")
	check.expect(String(res_q.get("route_hook_key", "")) == "rhizome.name.q.accompany_archive", "Q accompany archive hook expected.")
	var arch_unknown := NameFlow.evaluate_archive_entrance(gs)
	check.expect(String(arch_unknown.get("hook_type", "")) == "quest_entry", "Archive should return quest_entry for unknown mode.")

	Harness.stage = "branch_custom_fake"
	gs.clear()
	var bad_empty := NameFlow.apply_choice("custom_fake", gs, "   \t  ")
	check.expect(not bool(bad_empty.get("ok", true)), "custom_fake should reject whitespace-only name.")
	var res_fake := NameFlow.apply_choice("custom_fake", gs, "  Joseph K.  ")
	check.expect(bool(res_fake.get("ok", false)), "custom_fake should accept trimmed non-empty name.")
	check.expect(RhizomeState.get_name_mode(gs) == "custom_fake", "name_mode should be custom_fake.")
	check.expect(RhizomeState.get_custom_name(gs) == "Joseph K.", "custom_name should be trimmed and saved.")
	check.expect(NameFlow.get_computer_room_user_echo(gs) == "Joseph K.", "CRT user echo should read custom_name.")

	var arch_mismatch := NameFlow.evaluate_archive_entrance(gs)
	check.expect(String(arch_mismatch.get("hook_type", "")) == "mismatch", "Archive should fire mismatch hook for custom_fake.")
	check.expect(bool(gs.call("get_flag", StoryFlags.ARCHIVE_NAME_MISMATCH_SEEN)), "ARCHIVE_NAME_MISMATCH_SEEN should be set.")

	Harness.stage = "branch_ignored"
	gs.clear()
	var res_ign := NameFlow.apply_choice("pretend_unheard", gs)
	check.expect(bool(res_ign.get("ok", false)) and RhizomeState.get_name_mode(gs) == "ignored", "pretend_unheard should set ignored.")
	check.expect(NameFlow.get_computer_room_user_echo(gs) == "", "ignored mode should have empty CRT user echo.")
	var arch_ign := NameFlow.evaluate_archive_entrance(gs)
	check.expect(String(arch_ign.get("hook_type", "")) == "ignored", "Archive should return ignored hook.")

	Harness.stage = "custom_name_modal"
	var modal: Control = CustomNameModalScript.new()
	root.add_child(modal)
	var confirmed_names: Array[String] = []
	var cancel_count := [0]
	modal.name_confirmed.connect(func(n: String) -> void: confirmed_names.append(n))
	modal.cancelled.connect(func() -> void: cancel_count[0] = int(cancel_count[0]) + 1)

	modal.call("open")
	check.expect(bool(modal.call("is_open")), "Modal should be open after open().")
	modal.call("set_input_text", "   ")
	check.expect(not bool(modal.call("submit")), "Submitting empty text should fail validation.")
	check.expect(bool(modal.call("is_open")), "Modal should remain open on validation error.")
	modal.call("set_input_text", "  Momo  ")
	check.expect(bool(modal.call("submit")), "Submitting valid name should succeed.")
	check.expect(not bool(modal.call("is_open")), "Modal should close after valid submit.")
	check.expect(confirmed_names.size() == 1 and confirmed_names[0] == "Momo", "name_confirmed should emit cleaned name.")

	modal.call("open")
	modal.call("cancel")
	check.expect(not bool(modal.call("is_open")), "Modal should close on cancel.")
	check.expect(int(cancel_count[0]) == 1, "cancelled signal should emit once.")
	root.remove_child(modal)
	modal.free()

	Harness.clear_session_state(self)
	Harness.finish(self, check.failures, "name identity 3-way flow, archive hooks, and custom name modal verified.")
