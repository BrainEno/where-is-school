extends SceneTree
## Headless tests for CheckDiceAnimator, DialogueContinueCue, and CheckOverlay
## dice integration (including headless synchronous settle contract).

var _failures: Array[String] = []


func _assert(cond: bool, msg: String) -> void:
	if not cond:
		_failures.append(msg)
		push_error("FAIL: " + msg)


func _initialize() -> void:
	call_deferred("_run")


func _run() -> void:
	_test_headless_instant_settle()
	_test_animated_state_machine_and_signals()
	_test_force_settle_and_crits()
	_test_continue_cue_modes_and_input()
	await _test_check_overlay_dice_wiring()
	if _failures.is_empty():
		print("PASS: check_dice_animator_test")
		quit(0)
	else:
		print("check_dice_animator_test: FAIL (%d)" % _failures.size())
		quit(1)


func _test_headless_instant_settle() -> void:
	var dice := CheckDiceAnimator.new()
	var settled_count := [0]
	dice.roll_settled.connect(func(_faces: Array[int], _ok: bool, _crit: int) -> void:
		settled_count[0] = int(settled_count[0]) + 1
	)
	dice.play_roll([4, 5], true, false)
	_assert(dice.is_settled(), "headless play_roll settles synchronously")
	_assert(dice.get_display_faces() == [4, 5], "display faces match target immediately")
	_assert(int(settled_count[0]) == 1, "roll_settled emitted once on instant settle")
	dice.reset()
	_assert(dice.get_phase() == CheckDiceAnimator.Phase.IDLE, "reset returns phase to IDLE")
	dice.free()


func _test_animated_state_machine_and_signals() -> void:
	var dice := CheckDiceAnimator.new()
	var locked_events: Array[Dictionary] = []
	var settled_events: Array[Dictionary] = []
	dice.die_locked.connect(func(idx: int, val: int) -> void:
		locked_events.append({"idx": idx, "val": val})
	)
	dice.roll_settled.connect(func(faces: Array[int], ok: bool, crit: int) -> void:
		settled_events.append({"faces": faces, "ok": ok, "crit": crit})
	)

	dice.play_roll_animated_for_test([2, 6], true, 99)
	_assert(
		dice.get_phase() == CheckDiceAnimator.Phase.TUMBLING,
		"animated test starts in TUMBLING"
	)

	# Step midway through tumble
	dice.step_animation(0.15)
	_assert(
		dice.get_phase() == CheckDiceAnimator.Phase.TUMBLING,
		"still TUMBLING at 0.15s"
	)
	_assert(locked_events.is_empty(), "no die locked yet at 0.15s")

	# Step past TUMBLE_DURATION -> die 1 locks
	dice.step_animation(0.25)
	_assert(
		dice.get_phase() == CheckDiceAnimator.Phase.DIE_1_LOCKED,
		"transitions to DIE_1_LOCKED after tumble duration"
	)
	_assert(locked_events.size() == 1, "die 0 locked signal emitted")
	_assert(int(locked_events[0]["idx"]) == 0 and int(locked_events[0]["val"]) == 2, "die 0 locked to 2")
	_assert(dice.get_display_faces()[0] == 2, "display die 0 shows locked face 2")

	# Step past LOCK_STAGGER -> die 2 locks & settles
	dice.step_animation(0.30)
	_assert(dice.is_settled(), "transitions to SETTLED after stagger")
	_assert(locked_events.size() == 2, "die 1 locked signal emitted")
	_assert(int(locked_events[1]["idx"]) == 1 and int(locked_events[1]["val"]) == 6, "die 1 locked to 6")
	_assert(settled_events.size() == 1, "roll_settled emitted once")
	_assert(dice.get_display_faces() == [2, 6], "final display faces match [2, 6]")
	dice.free()


func _test_force_settle_and_crits() -> void:
	var dice := CheckDiceAnimator.new()
	var settled := [false]
	dice.roll_settled.connect(func(_f: Array[int], _ok: bool, _crit: int) -> void:
		settled[0] = true
	)
	dice.play_roll_animated_for_test([6, 6], true, 7)
	_assert(
		dice.get_crit_kind() == CheckDifficultyTier.CritKind.CRITICAL_SUCCESS,
		"boxcars [6,6] flagged as CRITICAL_SUCCESS"
	)
	dice.force_settle()
	_assert(dice.is_settled(), "force_settle settles immediately")
	_assert(bool(settled[0]), "force_settle emits roll_settled")
	_assert(dice.get_display_faces() == [6, 6], "force_settle snaps display faces to [6, 6]")

	dice.play_roll([1, 1], false, true)
	_assert(
		dice.get_crit_kind() == CheckDifficultyTier.CritKind.CRITICAL_FAILURE,
		"snake-eyes [1,1] flagged as CRITICAL_FAILURE"
	)
	dice.free()


func _test_continue_cue_modes_and_input() -> void:
	var cue := DialogueContinueCue.new()
	_assert(not cue.is_cue_active(), "cue starts hidden/inactive")
	cue.set_mode(DialogueContinueCue.CueMode.ADVANCE)
	_assert(cue.is_cue_active(), "ADVANCE mode activates cue")
	_assert(not cue.get_label_text().is_empty(), "ADVANCE mode populates label")

	cue.set_mode(DialogueContinueCue.CueMode.END_CONVERSATION, "END SCENE")
	_assert(cue.get_label_text() == "END SCENE", "custom label override respected")

	var pressed := [0]
	cue.cue_pressed.connect(func() -> void:
		pressed[0] = int(pressed[0]) + 1
	)
	var click := InputEventMouseButton.new()
	click.button_index = MOUSE_BUTTON_LEFT
	click.pressed = true
	cue._gui_input(click)
	_assert(int(pressed[0]) == 1, "left click emits cue_pressed")

	cue.step_pulse(0.25)
	cue.set_mode(DialogueContinueCue.CueMode.HIDDEN)
	_assert(not cue.is_cue_active(), "HIDDEN mode deactivates cue")
	cue.free()


func _test_check_overlay_dice_wiring() -> void:
	var packed: PackedScene = load("res://scenes/ui/check_overlay.tscn")
	_assert(packed != null, "check_overlay.tscn loads")
	if packed == null:
		return
	var overlay := packed.instantiate() as CheckOverlay
	root.add_child(overlay)
	await process_frame

	var animator := overlay.get_dice_animator()
	_assert(animator != null, "CheckOverlay creates CheckDiceAnimator child")

	var crit_result := {
		"ability": &"scrutiny",
		"ability_value": 4,
		"dice": [6, 6],
		"die": 12,
		"dice_count": 2,
		"die_faces": 6,
		"modifier": 0,
		"modifier_sources": [],
		"total": 16,
		"difficulty": 10,
		"margin": 6,
		"success": true,
		"reused": false,
	}
	overlay.present(&"scrutiny", "Scrutiny", crit_result)
	_assert(overlay.is_showing(), "CheckOverlay becomes visible on present")
	_assert(animator.is_settled(), "CheckOverlay dice animator settles synchronously in headless")
	_assert(animator.get_display_faces() == [6, 6], "CheckOverlay dice shows [6, 6]")

	overlay.hide_check()
	_assert(not overlay.is_showing(), "hide_check hides overlay")
	_assert(
		animator.get_phase() == CheckDiceAnimator.Phase.IDLE,
		"hide_check resets dice animator to IDLE"
	)

	root.remove_child(overlay)
	overlay.free()
