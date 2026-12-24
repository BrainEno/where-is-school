extends SceneTree
## Verifies issues #281 (contextual modifiers & overlay sources + roof check),
## #282 (RunRecapComposer & EndCard live-localized recap), and #283 (corridor
## noticeboard return consequence prop & prompt).

const Harness = preload("res://tests/test_harness.gd")
const RunRecapComposer = preload("res://scripts/narrative/run_recap_composer.gd")
const CorridorNoticeboardState = preload("res://scenes/locations/corridor/corridor_noticeboard_state.gd")
const GAME_UI_SCENE = preload("res://scenes/ui/game_ui.tscn")
const CORRIDOR_SCENE = preload("res://scenes/locations/corridor/corridor.tscn")


func _initialize() -> void:
	Harness.arm_watchdog(self, 180.0, "gameplay_loop_recap_test.gd")
	call_deferred("_run")


func _run() -> void:
	var c := Harness.Checker.new()
	L10n.set_locale("en")
	await _test_modifier_sources_and_overlay(c)
	_test_roof_check_tuning(c)
	await _test_run_recap_and_end_card(c)
	await _test_corridor_noticeboard_consequence(c)
	L10n.set_locale("en")
	Harness.clear_session_state(self)
	if not c.failures.is_empty():
		for msg in c.failures:
			push_error("gameplay_loop_recap_test: " + msg)
		quit(1)
		return
	print("PASS: gameplay_loop_recap_test")
	quit(0)


func _test_modifier_sources_and_overlay(c: Harness.Checker) -> void:
	var flags := {&"playground_shadow_measured": true, &"playground_rota_read": false}
	var lookup := func(flag: StringName, default_val: Variant) -> Variant:
		return flags.get(flag, default_val)
	var table: Array = [
		{"flag": &"playground_shadow_measured", "value": 1},
		{"flag": &"playground_shadow_measured", "value": 1},
		{"flag": &"playground_rota_read", "value": 2},
		{"flag": &"playground_shadow_measured", "value": "bad"},
		{"flag": &"unknown_flag", "value": 1},
		{"flag": &"playground_checked", "value": 0},
		{"flag": &"playground_checked", "value": true},
		"not_a_dict",
	]
	var breakdown := CheckResolver.modifier_breakdown(table, lookup)
	c.expect(breakdown.size() == 1, "duplicate/invalid/inactive modifier flags are excluded from breakdown")
	c.expect(
		CheckResolver.modifier_sum(breakdown) == 1
		and CheckResolver.modifier_for(table, lookup) == 1,
		"modifier_sum and modifier_for match deduplicated active breakdown"
	)
	var empty_lookup := func(_flag: StringName, default_val: Variant) -> Variant:
		return default_val
	var unprepared_breakdown := CheckResolver.modifier_breakdown(table, empty_lookup)
	c.expect(unprepared_breakdown.is_empty(), "unprepared player receives no modifier sources")
	c.expect(CheckResolver.modifier_for(table, empty_lookup) == 0, "unprepared player gets 0 modifier")

	var resolver := CheckResolver.new(12345)
	var base_die := resolver.dice_total_for("pg_ball/pb_boundary_check")
	var target_diff := base_die + 3 + 1
	var unprepared_res := resolver.roll(&"scrutiny", 3, target_diff, 0, "pg_ball/pb_boundary_check", [])
	c.expect(not bool(unprepared_res.get("success", true)), "unprepared player fails check needing +1 modifier")
	var result := resolver.roll(&"scrutiny", 3, target_diff, 1, "pg_ball/pb_boundary_check", breakdown)
	c.expect(bool(result.get("success", false)), "prepared player succeeds with +1 modifier")
	var sources: Array = result.get("modifier_sources", [])
	c.expect(sources.size() == 1, "roll result preserves modifier_sources")
	var reused := CheckResolver.reuse(result)
	c.expect(
		bool(reused.get("reused", false))
		and int(reused.get("die", -1)) == int(result.get("die", -2))
		and (reused.get("modifier_sources", []) as Array).size() == 1,
		"reuse() preserves dice and modifier_sources without rerolling"
	)

	var ui := GAME_UI_SCENE.instantiate() as GameUI
	root.add_child(ui)
	await process_frame
	var overlay: CheckOverlay = ui.check_overlay
	c.expect(overlay != null, "GameUI provides check_overlay")
	var loc := root.get_node_or_null(^"/root/Loc")
	if overlay != null:
		if loc != null:
			loc.call("set_locale", "en")
		else:
			L10n.set_locale("en")
		overlay.present(&"scrutiny", "Scrutiny", result)
		var en_detail: String = overlay.get_node(^"%Detail").text
		c.expect(
			en_detail.contains("paced the yard shadow"),
			"CheckOverlay renders English modifier source label (got: %s)" % en_detail
		)
		# Live locale switch must re-render sources without rerolling or mutating result.
		if loc != null:
			loc.call("set_locale", "zh-CN")
		else:
			L10n.set_locale("zh-CN")
		var zh_detail: String = overlay.get_node(^"%Detail").text
		c.expect(
			zh_detail.contains("量过操场影子"),
			"CheckOverlay live-refreshes Chinese modifier source label on locale switch (got: %s)" % zh_detail
		)
		c.expect(
			int(overlay.get_result().get("die", -1)) == int(result.get("die", -2))
			and int(overlay.get_result().get("total", -1)) == int(result.get("total", -2)),
			"locale switch never rerolls or mutates check result"
		)
	ui.queue_free()
	await process_frame


func _test_roof_check_tuning(c: Harness.Checker) -> void:
	var graph := DialogueGraph.load_from_file("res://data/dialogue/en/playground.json")
	c.expect(graph.is_valid(), "playground.json loads cleanly after modifier additions")
	var conv := graph.get_conversation(&"pg_roof_jump")
	c.expect(conv != null, "pg_roof_jump conversation exists")
	if conv == null:
		return
	var check_node: DialogueGraph.DialogueNode = conv.nodes.get(&"prj_check", null)
	c.expect(check_node != null, "prj_check node exists")
	if check_node != null:
		c.expect(
			int(check_node.check.get("difficulty", 0)) == 11,
			"pg_roof_jump/prj_check difficulty is raised to 11"
		)
		var mods: Array = check_node.check.get("modifiers", [])
		c.expect(mods.size() == 1, "pg_roof_jump/prj_check declares a contextual modifier")
	var heard_node: DialogueGraph.DialogueNode = conv.nodes.get(&"prj_heard", null)
	c.expect(heard_node != null, "prj_heard failure node exists")
	var sets_heard := false
	if heard_node != null:
		for eff: Dictionary in heard_node.effects:
			if String(eff.get("type", "")) == "set_flag" and String(eff.get("flag", "")) == "playground_roof_heard":
				sets_heard = true
	c.expect(sets_heard, "prj_heard sets playground_roof_heard flag")


func _test_run_recap_and_end_card(c: Harness.Checker) -> void:
	var game_state := root.get_node(^"/root/GameState")
	var narrative_state := root.get_node(^"/root/NarrativeState")
	game_state.clear()
	narrative_state.clear()
	var catalog := LocationCatalog.load_all()
	var journal_catalog := JournalCatalog.build(DialogueLibrary.load_all(), InspectionLibrary.load_all())

	# Empty-state recap degrades cleanly without crashing or empty output.
	var empty_recap := RunRecapComposer.compose(
		narrative_state.get_entries(), journal_catalog, catalog, game_state, "en"
	)
	c.expect(int(empty_recap.get("total_entries", -1)) == 0, "empty recap has 0 total entries")
	c.expect(int(empty_recap.get("checks_attempted", -1)) == 0, "empty recap has 0 checks")
	var empty_text := RunRecapComposer.format_text(empty_recap)
	c.expect(not empty_text.is_empty(), "empty recap renders graceful fallback lines")

	# Real NarrativeState + GameState entries across all four epistemic sources.
	game_state.set_flag(StoryFlags.CURRENT_LOCATION, &"corridor")
	game_state.set_flag(StoryFlags.PLAYGROUND_ARRIVED, true)
	game_state.set_flag(StoryFlags.check_record_flag(&"pg_ball", &"pb_boundary_check"), {"success": true})
	game_state.set_flag(StoryFlags.check_record_flag(&"pg_roof_jump", &"prj_check"), {"success": false})
	narrative_state.record(&"test_obs", NarrativeEntry.Source.OBSERVED, &"protagonist", "Observed note.")
	narrative_state.record(&"test_rep", NarrativeEntry.Source.REPORTED, &"q", "Reported note.")
	narrative_state.record(&"test_rec", NarrativeEntry.Source.RECALLED, &"protagonist", "Recalled note.")
	narrative_state.record(&"test_img", NarrativeEntry.Source.IMAGINED, &"b", "Imagined note.")

	var recap := RunRecapComposer.compose(
		narrative_state.get_entries(), journal_catalog, catalog, game_state, "en"
	)
	c.expect(int(recap.get("observed", -1)) == 1, "recap counts observed entries")
	c.expect(int(recap.get("reported", -1)) == 1, "recap counts reported entries")
	c.expect(int(recap.get("recalled", -1)) == 1, "recap counts recalled entries")
	c.expect(int(recap.get("imagined", -1)) == 1, "recap counts imagined entries")
	c.expect(int(recap.get("checks_attempted", -1)) == 2, "recap counts attempted checks")
	c.expect(int(recap.get("checks_succeeded", -1)) == 1, "recap counts succeeded checks")
	c.expect((recap.get("place_keys", PackedStringArray()) as PackedStringArray).size() >= 1, "recap lists visited places")

	var ui := GAME_UI_SCENE.instantiate() as GameUI
	root.add_child(ui)
	await process_frame
	var card: EndCard = ui.end_card
	c.expect(card != null, "GameUI provides end_card")
	var loc := root.get_node_or_null(^"/root/Loc")
	if card != null:
		if loc != null:
			loc.call("set_locale", "en")
		else:
			L10n.set_locale("en")
		card.present("End", "Body", "Hint", recap)
		var en_recap := card.get_recap_text()
		c.expect(en_recap.contains("1 of 2"), "EndCard shows English recap text")
		# Live locale switch updates recap without re-calling present().
		if loc != null:
			loc.call("set_locale", "zh-CN")
		else:
			L10n.set_locale("zh-CN")
		var zh_recap := card.get_recap_text()
		c.expect(zh_recap.contains("1 / 2"), "EndCard live-refreshes Chinese recap text on locale switch")
		# Repeated open is idempotent and small-screen/720p layout keeps actions inside card bounds.
		var long_recap := recap.duplicate(true)
		var many_places: PackedStringArray = []
		for i in 20:
			many_places.append("loc.corridor")
		long_recap["place_keys"] = many_places
		card.size = Vector2(844.0, 390.0)
		card.present("End", "A long ending summary paragraph. ".repeat(6), "Hint", long_recap)
		card.present("End", "A long ending summary paragraph. ".repeat(6), "Hint", long_recap)
		await process_frame
		await process_frame
		var restart_btn := card.get_restart_button()
		var title_btn := card.get_title_button()
		c.expect(
			restart_btn != null and title_btn != null and card.has_actions(),
			"EndCard keeps action buttons visible after repeated present()"
		)
		if restart_btn != null:
			var btn_rect := restart_btn.get_global_rect()
			c.expect(
				btn_rect.end.y <= card.size.y + 4.0,
				"EndCard action buttons stay inside 844x390 viewport (end.y=%.1f, h=%.1f)" % [btn_rect.end.y, card.size.y]
			)
		card.size = Vector2(1280.0, 720.0)
		card.present("End", "A long ending summary paragraph. ".repeat(6), "Hint", long_recap)
		await process_frame
		await process_frame
		if restart_btn != null:
			var btn_rect_720 := restart_btn.get_global_rect()
			c.expect(
				btn_rect_720.end.y <= card.size.y + 4.0,
				"EndCard action buttons stay inside 1280x720 viewport (end.y=%.1f, h=%.1f)" % [btn_rect_720.end.y, card.size.y]
			)
	ui.queue_free()
	await process_frame


func _test_corridor_noticeboard_consequence(c: Harness.Checker) -> void:
	var game_state := root.get_node(^"/root/GameState")
	var save := root.get_node(^"/root/Save")
	game_state.clear()
	var corridor := CORRIDOR_SCENE.instantiate()
	root.add_child(corridor)
	await process_frame

	var consequence := corridor.get_node_or_null(^"CorridorNoticeboard/ReturnConsequence") as CorridorNoticeboardState
	var inspect := corridor.get_node_or_null(^"Interactables/NoticeboardInspect") as Interactable
	c.expect(consequence != null, "CorridorNoticeboard/ReturnConsequence is mounted in corridor.tscn")
	c.expect(inspect != null, "NoticeboardInspect exists in corridor.tscn")
	if consequence != null and inspect != null:
		c.expect(not consequence.is_slip_visible(), "duty slip is hidden before playground outcome")
		c.expect(inspect.get_prompt_override().is_empty(), "prompt override is empty before playground outcome")
		# Verify multiple distinct findings each trigger the slip & prompt.
		for flag: StringName in [&"playground_shadow_measured", &"playground_rota_read", &"playground_roof_heard"]:
			game_state.clear()
			consequence.refresh()
			c.expect(not consequence.is_slip_visible(), "slip resets when flags cleared before %s" % flag)
			game_state.set_flag(flag, true)
			c.expect(consequence.is_slip_visible(), "duty slip appears for finding %s" % flag)
			c.expect(
				inspect.get_prompt_override() == CorridorNoticeboardState.RETURN_PROMPT_KEY,
				"prompt updates for finding %s" % flag
			)
		consequence.refresh()
		consequence.refresh()
		var slip_count := 0
		for child in consequence.get_children():
			if child.name == "DutySlip":
				slip_count += 1
		c.expect(slip_count == 1, "repeated refresh never duplicates DutySlip (got %d)" % slip_count)

	# Save / Quit / Continue persistence + corridor re-entry idempotency.
	var saved: Dictionary = save.save_game()
	c.expect(bool(saved.get("ok", false)), "Save.save_game succeeds with playground finding")
	corridor.queue_free()
	await process_frame
	game_state.clear()
	var loaded: Dictionary = save.load_game()
	c.expect(bool(loaded.get("ok", false)), "Save.load_game restores playground finding")

	var corridor_reenter := CORRIDOR_SCENE.instantiate()
	root.add_child(corridor_reenter)
	await process_frame
	var consequence2 := corridor_reenter.get_node_or_null(^"CorridorNoticeboard/ReturnConsequence") as CorridorNoticeboardState
	var inspect2 := corridor_reenter.get_node_or_null(^"Interactables/NoticeboardInspect") as Interactable
	c.expect(
		consequence2 != null and consequence2.is_slip_visible(),
		"duty slip persists across Save/Quit/Continue and corridor re-entry"
	)
	c.expect(
		inspect2 != null and inspect2.get_prompt_override() == CorridorNoticeboardState.RETURN_PROMPT_KEY,
		"noticeboard return prompt persists across Save/Quit/Continue"
	)
	corridor_reenter.queue_free()
	await process_frame
