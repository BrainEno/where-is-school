extends SceneTree
## Verifies #536: Computer Room CRT endless update popup cascade, frequency escalation,
## read-only custom_name echo, Mechanism A (refuse 10), Mechanism B (hard power-off),
## and clean TerminalDesktop integration with zero leaked popup nodes.

const Harness = preload("res://tests/test_harness.gd")
const RhizomeState = preload("res://scripts/narrative/prologue_rhizome_state.gd")
const DesktopScene = preload("res://scenes/locations/computer_room/terminal_desktop.tscn")


func _initialize() -> void:
	Harness.arm_watchdog(self, 60.0, "terminal_update_cascade_test.gd")
	call_deferred("_run")


func _run() -> void:
	var check := Harness.Checker.new()
	var states := Harness.ensure_state_autoloads(self)
	var gs: Node = states.get("game_state")
	check.expect(gs != null, "GameState autoload missing.")
	if gs == null:
		Harness.finish(self, check.failures, "")
		return

	var desktop := DesktopScene.instantiate()
	root.add_child(desktop)
	await process_frame

	var cascade: Control = desktop.call("get_update_cascade")
	check.expect(cascade != null, "TerminalDesktop should own an UpdateCascade child.")
	if cascade == null:
		root.remove_child(desktop)
		desktop.free()
		Harness.finish(self, check.failures, "")
		return

	var exited_modes: Array[String] = []
	var shutdowns := [0]
	desktop.update_cascade_finished.connect(func(mode: String) -> void: exited_modes.append(mode))
	desktop.shutdown_requested.connect(func() -> void: shutdowns[0] = int(shutdowns[0]) + 1)

	Harness.stage = "mechanism_a_refuse_10_with_custom_name_echo"
	gs.clear()
	RhizomeState.set_name_mode(gs, "custom_fake", "K.")
	desktop.call("start_update_cascade", gs)
	check.expect(bool(cascade.call("is_active")), "Cascade should be active after start.")
	check.expect(String(cascade.call("get_user_echo")) == "K.", "Cascade should echo custom_name in read-only mode.")
	check.expect(String(cascade.call("get_boot_banner_text")).contains("K."), "Boot banner should display custom_name echo.")
	check.expect(int(cascade.call("get_popup_count")) == 1, "Initial cascade should spawn 1 popup.")

	var initial_interval := float(cascade.call("get_spawn_interval"))
	cascade.call("step_timer", 2.0)
	check.expect(int(cascade.call("get_popup_count")) >= 2, "Timer escalation should spawn additional popups.")
	check.expect(float(cascade.call("get_spawn_interval")) < initial_interval, "Spawn interval should accelerate.")

	# Accepting spawns more popups and respects max cap
	for _i in 12:
		cascade.call("press_accept_top")
	check.expect(int(cascade.call("get_popup_count")) <= 18, "Visible popups should cap at 18.")

	# Mechanism A: refuse 10 times
	for _r in 10:
		cascade.call("press_refuse_top")
	check.expect(not bool(cascade.call("is_active")), "Mechanism A should stop cascade on 10th refuse.")
	check.expect(int(cascade.call("get_popup_count")) == 0, "Mechanism A should clean up all popups.")
	check.expect(RhizomeState.get_popup_exit_mode(gs) == "refused_10", "GameState should record refused_10.")
	check.expect(exited_modes.size() == 1 and exited_modes[0] == "refused_10", "Desktop should emit refused_10.")
	check.expect(int(desktop.get("page")) == int(desktop.Page.DESKTOP), "Mechanism A should return to DESKTOP.")
	check.expect(RhizomeState.get_custom_name(gs) == "K.", "Cascade must not mutate custom_name.")

	Harness.stage = "mechanism_b_hard_power_off"
	gs.clear()
	desktop.call("start_update_cascade", gs)
	check.expect(String(cascade.call("get_user_echo")) == "", "Unset name_mode should have empty user echo.")
	cascade.call("step_timer", 1.5)
	check.expect(int(cascade.call("get_popup_count")) >= 2, "Popups should be active before hard power-off.")
	var power_btn := desktop.get_node(^"BottomBar/Power") as Button
	power_btn.pressed.emit()
	check.expect(not bool(cascade.call("is_active")), "Mechanism B should stop cascade immediately.")
	check.expect(int(cascade.call("get_popup_count")) == 0, "Mechanism B should clean up all popups.")
	check.expect(RhizomeState.get_popup_exit_mode(gs) == "hard_power_off", "GameState should record hard_power_off.")
	check.expect(exited_modes.size() == 2 and exited_modes[1] == "hard_power_off", "Desktop should emit hard_power_off.")
	check.expect(int(shutdowns[0]) == 1, "Hardware power button should also emit shutdown_requested.")

	desktop.call("stop")
	root.remove_child(desktop)
	desktop.free()

	Harness.clear_session_state(self)
	Harness.finish(self, check.failures, "CRT update cascade dual-interrupt and custom_name echo verified.")
