extends SceneTree
## Verifies #533: StereotypeLedger catalog, NarrativeState stereotype persistence
## and active->struck transitions, JournalPage STEREOTYPES view, and strikethrough rendering.

const Harness = preload("res://tests/test_harness.gd")
const StereotypeLedger = preload("res://scripts/narrative/stereotype_ledger.gd")
const JournalEntryRenderer = preload("res://scripts/ui/journal_entry_renderer.gd")


func _initialize() -> void:
	Harness.arm_watchdog(self, 60.0, "journal_stereotypes_test.gd")
	call_deferred("_run")


func _run() -> void:
	var check := Harness.Checker.new()
	var states := Harness.ensure_state_autoloads(self)
	var ns: Node = states.get("narrative_state")
	check.expect(ns != null, "NarrativeState autoload missing.")
	if ns == null:
		Harness.finish(self, check.failures, "")
		return

	Harness.stage = "catalog"
	var ledger := StereotypeLedger.new()
	check.expect(ledger != null, "StereotypeLedger should load.")
	var q_slots := ledger.get_slots_for_npc(&"q")
	check.expect(q_slots.size() >= 5, "Q should have at least 5 stereotype placeholder slots, got %d." % q_slots.size())
	check.expect(ledger.get_registered_npcs().has(&"n"), "StereotypeLedger should include NPC group n.")
	check.expect(ledger.get_registered_npcs().has(&"b"), "StereotypeLedger should include NPC group b.")

	Harness.stage = "narrative_state_crud"
	ns.clear()
	var signals_seen: Array[Dictionary] = []
	ns.stereotype_changed.connect(
		func(npc_id: StringName, entry_id: StringName, state_str: String) -> void:
			signals_seen.append({"npc_id": npc_id, "entry_id": entry_id, "state": state_str})
	)
	var added := bool(ns.call("add_stereotype", &"q", &"q_slot_1", "stereotype.q.slot_1"))
	check.expect(added, "add_stereotype should return true on first add.")
	check.expect(not bool(ns.call("add_stereotype", &"q", &"q_slot_1", "stereotype.q.slot_1")), "duplicate add_stereotype should return false.")
	check.expect(bool(ns.call("add_stereotype", &"q", &"q_slot_2", "stereotype.q.slot_2")), "second stereotype should add.")
	check.expect(bool(ns.call("add_stereotype", &"n", &"n_slot_1", "stereotype.n.slot_1")), "n stereotype should add.")

	var struck := bool(ns.call("strike_stereotype", &"q", &"q_slot_1"))
	check.expect(struck, "strike_stereotype should mark active entry as struck.")
	check.expect(not bool(ns.call("strike_stereotype", &"q", &"q_slot_1")), "striking already struck entry should return false.")
	check.expect(signals_seen.size() == 4, "stereotype_changed should emit for 3 adds + 1 strike, got %d." % signals_seen.size())

	var q_list: Array = ns.call("get_stereotypes", &"q")
	check.expect(q_list.size() == 2, "Q should have 2 recorded stereotypes.")
	check.expect(String((q_list[0] as Dictionary).get("state", "")) == StereotypeLedger.STATE_STRUCK, "q_slot_1 should be struck.")
	check.expect(String((q_list[1] as Dictionary).get("state", "")) == StereotypeLedger.STATE_ACTIVE, "q_slot_2 should remain active.")

	Harness.stage = "snapshot_roundtrip"
	var snap: Dictionary = ns.call("to_snapshot")
	ns.clear()
	check.expect((ns.call("get_stereotypes", &"q") as Array).is_empty(), "clear() should wipe stereotypes.")
	ns.call("restore_snapshot", snap)
	var restored_q: Array = ns.call("get_stereotypes", &"q")
	check.expect(restored_q.size() == 2, "restore_snapshot should restore Q stereotypes.")
	check.expect(String((restored_q[0] as Dictionary).get("state", "")) == StereotypeLedger.STATE_STRUCK, "restored q_slot_1 should remain struck.")

	# Backward compatibility: legacy snapshot without stereotypes key
	var legacy_snap := {"entries": []}
	ns.call("restore_snapshot", legacy_snap)
	check.expect((ns.call("get_stereotypes", &"q") as Array).is_empty(), "legacy snapshot without stereotypes should restore empty cleanly.")
	ns.call("restore_snapshot", snap)

	Harness.stage = "journal_page_and_renderer"
	var catalog := JournalCatalog.new()
	var chars := CharacterDirectory.new()
	var stereos: Dictionary = ns.call("get_stereotypes_snapshot")
	var page := JournalPage.compose([], catalog, L10n.current, JournalPage.STEREOTYPES, {}, chars, stereos)
	check.expect(int((page["counts"] as Dictionary).get(JournalPage.STEREOTYPES, 0)) == 3, "STEREOTYPES count should be 3.")
	check.expect(int(page["shown"]) == 3, "STEREOTYPES tab should show 3 rows.")
	var sections: Array = page["sections"]
	check.expect(sections.size() == 2, "STEREOTYPES tab should group into 2 NPC sections (q, n).")

	var container := VBoxContainer.new()
	for sec: Variant in sections:
		JournalEntryRenderer.add_stereotype_section(container, sec as Dictionary, false, 1.0)
	var struck_row := container.get_node_or_null(^"StereotypeRow_q_slot_1")
	var active_row := container.get_node_or_null(^"StereotypeRow_q_slot_2")
	check.expect(struck_row != null, "Rendered struck row should exist.")
	check.expect(active_row != null, "Rendered active row should exist.")
	if struck_row != null:
		var struck_body := struck_row.get_node_or_null(^"Text/Body") as RichTextLabel
		check.expect(struck_body != null and struck_body.text.begins_with("[s]") and struck_body.text.ends_with("[/s]"),
			"Struck stereotype should render with [s]...[/s] BBCode strikethrough.")
	if active_row != null:
		var active_body := active_row.get_node_or_null(^"Text/Body") as Label
		check.expect(active_body != null and not active_body.text.is_empty(), "Active stereotype should render as plain Label.")
	container.free()

	Harness.clear_session_state(self)
	Harness.finish(self, check.failures, "stereotype ledger, persistence, and strikethrough rendering verified.")
