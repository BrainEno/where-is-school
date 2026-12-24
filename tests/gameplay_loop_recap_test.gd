extends SceneTree
## Verifies issues #281 (contextual modifiers & overlay sources + roof check),
## #282 (RunRecapComposer & EndCard live-localized recap), and #283 (corridor
## noticeboard return consequence prop & prompt).

const Harness = preload("res://tests/test_harness.gd")
const RunRecapComposer = preload("res://scripts/narrative/run_recap_composer.gd")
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
		{"flag": &"playground_rota_read", "value": 2},
	]
	var breakdown := CheckResolver.modifier_breakdown(table, lookup)
	c.expect(breakdown.size() == 1, "only active modifier flags appear in breakdown")
	c.expect(
		CheckResolver.modifier_sum(breakdown) == 1,
		"modifier_sum matches active breakdown values"
	)
	var resolver := CheckResolver.new(12345)
	var result := resolver.roll(&"scrutiny", 3, 9, 1, "pg_ball/pb_boundary_check", breakdown)
	var sources: Array = result.get("modifier_sources", [])
	c.expect(sources.size() == 1, "roll result preserves modifier_sources")

	var ui := GAME_UI_SCENE.instantiate() as GameUI
	root.add_child(ui)
	await process_frame
	var overlay: CheckOverlay = ui.check_overlay
	c.expect(overlay != null, "GameUI provides check_overlay")
	if overlay != null:
		L10n.set_locale("en")
		overlay.present(&"scrutiny", "Scrutiny", result)
		var en_detail: String = overlay.get_node(^"%Detail").text
		c.expect(
			en_detail.contains("paced the yard shadow"),
			"CheckOverlay renders English modifier source label (got: %s)" % en_detail
		)
		L10n.set_locale("zh-CN")
		overlay.present(&"scrutiny", "洞察", result)
		var zh_detail: String = overlay.get_node(^"%Detail").text
		c.expect(
			zh_detail.contains("量过操场影子"),
			"CheckOverlay renders Chinese modifier source label (got: %s)" % zh_detail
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
	game_state.clear()
	game_state.set_flag(StoryFlags.CURRENT_LOCATION, &"corridor")
	game_state.set_flag(StoryFlags.check_record_flag(&"pg_ball", &"pb_boundary_check"), {"success": true})
	game_state.set_flag(StoryFlags.check_record_flag(&"pg_roof_jump", &"prj_check"), {"success": false})

	var entries: Array[NarrativeEntry] = []
	var e1 := NarrativeEntry.new()
	e1.entry_id = &"test_obs"
	e1.source = NarrativeEntry.Source.OBSERVED
	e1.text = "Observed note."
	entries.append(e1)
	var e2 := NarrativeEntry.new()
	e2.entry_id = &"test_rep"
	e2.source = NarrativeEntry.Source.REPORTED
	e2.text = "Reported note."
	entries.append(e2)

	var catalog := LocationCatalog.load_all()
	var recap := RunRecapComposer.compose(entries, null, catalog, game_state, "en")
	c.expect(int(recap.get("observed", -1)) == 1, "recap counts observed entries")
	c.expect(int(recap.get("reported", -1)) == 1, "recap counts reported entries")
	c.expect(int(recap.get("checks_attempted", -1)) == 2, "recap counts attempted checks")
	c.expect(int(recap.get("checks_succeeded", -1)) == 1, "recap counts succeeded checks")

	var ui := GAME_UI_SCENE.instantiate() as GameUI
	root.add_child(ui)
	await process_frame
	var card: EndCard = ui.end_card
	c.expect(card != null, "GameUI provides end_card")
	if card != null:
		L10n.set_locale("en")
		card.present("End", "Body", "Hint", recap)
		var en_recap := card.get_recap_text()
		c.expect(en_recap.contains("1 of 2"), "EndCard shows English recap text")
		L10n.set_locale("zh-CN")
		card.present("结束", "正文", "提示", recap)
		var zh_recap := card.get_recap_text()
		c.expect(zh_recap.contains("1 / 2"), "EndCard shows Chinese recap text")
	ui.queue_free()
	await process_frame


func _test_corridor_noticeboard_consequence(c: Harness.Checker) -> void:
	var game_state := root.get_node(^"/root/GameState")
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
		game_state.set_flag(&"playground_rota_read", true)
		c.expect(consequence.is_slip_visible(), "duty slip becomes visible once playground outcome flag is set")
		c.expect(
			inspect.get_prompt_override() == CorridorNoticeboardState.RETURN_PROMPT_KEY,
			"NoticeboardInspect updates prompt key on playground outcome"
		)
		consequence.refresh()
		c.expect(consequence.is_slip_visible(), "refresh() is idempotent")
	corridor.queue_free()
	await process_frame
