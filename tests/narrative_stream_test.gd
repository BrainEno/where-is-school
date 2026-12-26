extends SceneTree
## Automated test for NarrativeStream, NarrativeEntryRenderer, NarrativeStreamView,
## smart auto-scroll preservation, unread pill jump, and Save/Load snapshot roundtrip.

var _failures: Array[String] = []


func _assert(cond: bool, msg: String) -> void:
	if not cond:
		_failures.append(msg)
		push_error("FAIL: " + msg)


func _initialize() -> void:
	call_deferred("_run")


func _run() -> void:
	_test_stream_classification_and_snapshot()
	_test_save_compatibility_and_corruption()
	await _test_stream_view_scroll_and_renderer()
	if _failures.is_empty():
		print("PASS: narrative_stream_test")
		quit(0)
	else:
		print("narrative_stream_test: FAIL (%d)" % _failures.size())
		quit(1)


func _test_stream_classification_and_snapshot() -> void:
	var stream := NarrativeStream.new()
	var e1 := stream.append_from_line({
		"conversation_id": &"intro",
		"node_id": &"n1",
		"speaker_id": &"",
		"text": "The corridor smells of wet chalk.",
	})
	_assert(int(e1["entry_type"]) == NarrativeStream.EntryType.NARRATION, "empty speaker -> NARRATION")
	_assert(int(e1["narrative_sequence"]) == 0, "first sequence == 0")

	var e2 := stream.append_from_line({
		"conversation_id": &"intro",
		"node_id": &"n2",
		"speaker_id": &"protagonist",
		"text": "I should remember this floor.",
		"subjective": true,
	})
	_assert(int(e2["entry_type"]) == NarrativeStream.EntryType.INNER_MONOLOGUE, "subjective protagonist -> INNER_MONOLOGUE")

	var e3 := stream.append_from_line({
		"conversation_id": &"intro",
		"node_id": &"n3",
		"speaker_id": &"voice_insight",
		"text": "Notice the chipped paint near the bell.",
	})
	_assert(int(e3["entry_type"]) == NarrativeStream.EntryType.CONSCIOUSNESS_VOICE, "voice_* -> CONSCIOUSNESS_VOICE")

	var e4 := stream.append_from_line({
		"conversation_id": &"intro",
		"node_id": &"n4",
		"speaker_id": &"lin_mei",
		"text": "Did you hear the bell?",
	})
	_assert(int(e4["entry_type"]) == NarrativeStream.EntryType.DIALOGUE, "NPC -> DIALOGUE")

	var e5 := stream.append_choice_record("Ask about the timetable", &"ask_tt", "intro/n4")
	_assert(int(e5["entry_type"]) == NarrativeStream.EntryType.CHOICE_RECORD, "choice record type")

	var e6 := stream.append_system_event("Entered 3F Corridor", "loc.corridor", "loc/corridor")
	_assert(int(e6["entry_type"]) == NarrativeStream.EntryType.SYSTEM_EVENT, "system event type")

	var e7 := stream.append_skill_check(
		&"insight",
		"INSIGHT",
		{"ability": "insight", "ability_value": 3, "dice": [5, 4], "die": 9, "total": 12, "difficulty": 10, "success": true, "check_type": "white"}
	)
	_assert(int(e7["entry_type"]) == NarrativeStream.EntryType.SKILL_CHECK_RESULT, "skill check result type")
	_assert(stream.size() == 7, "stream has 7 entries")

	var snap := stream.to_snapshot()
	var restored := NarrativeStream.new()
	restored.restore_snapshot(snap)
	_assert(restored.size() == 7, "restored stream preserves 7 entries")
	_assert(String(restored.get_entries()[3]["content"]) == "Did you hear the bell?", "restored content matches")


func _test_stream_view_scroll_and_renderer() -> void:
	var host := Control.new()
	host.size = Vector2(520, 300)
	root.add_child(host)
	var stream := NarrativeStream.new()
	var view := NarrativeStreamView.new()
	view.set_anchors_preset(Control.PRESET_FULL_RECT)
	host.add_child(view)
	view.bind_stream(stream)

	for i in range(18):
		var e := stream.append_entry({
			"entry_type": NarrativeStream.EntryType.NARRATION if i % 2 == 0 else NarrativeStream.EntryType.DIALOGUE,
			"speaker_id": "" if i % 2 == 0 else "lin_mei",
			"speaker_display_name": "" if i % 2 == 0 else "LIN MEI",
			"content": "Paragraph %d: Long literary passage about memory, corridors, and afternoon dust drifting across the classroom windows." % i,
		})
		view.append_entry(e)
	await process_frame
	await process_frame
	_assert(view.get_rendered_count() == 18, "all 18 entries rendered")

	# Simulate user scrolling up into history.
	view.scroll_up_for_test(0)
	await process_frame
	_assert(view.is_user_scrolled_up(), "scroll_up_for_test enters user_scrolled_up state")

	# Appending a new entry MUST NOT yank scroll back down, and must show unread pill.
	var e19 := stream.append_entry({
		"entry_type": NarrativeStream.EntryType.CONSCIOUSNESS_VOICE,
		"speaker_id": "voice_echo",
		"speaker_display_name": "ECHO",
		"content": "You have heard this bell before.",
	})
	view.append_entry(e19)
	await process_frame
	_assert(view.is_user_scrolled_up(), "user scroll-up state preserved on append")
	_assert(view.has_unread_pill(), "unread pill shown when new entry arrives while scrolled up")
	_assert(view.get_scroll_container().scroll_vertical <= 2, "scroll position not yanked to bottom")

	# Rebuilding (e.g., locale change) preserves scroll-up offset.
	view.rebuild_from_stream()
	await process_frame
	_assert(view.get_scroll_container().scroll_vertical <= 2, "scroll position preserved across rebuild")

	# Clicking jump_to_bottom clears unread pill and scroll-up lock.
	view.jump_to_bottom()
	await process_frame
	_assert(not view.is_user_scrolled_up(), "jump_to_bottom clears scroll-up state")
	_assert(not view.has_unread_pill(), "jump_to_bottom hides unread pill")

	# Verify entry_id deduplication and stream_restored sync.
	view.append_entry(e19)
	_assert(view.get_rendered_count() == 19, "duplicate append_entry with same entry_id is deduplicated")
	stream.restore_snapshot([{"entry_id": "restored_1", "entry_type": "narration", "content": "Loaded from save.", "narrative_sequence": 42}])
	await process_frame
	_assert(view.get_rendered_count() == 1, "stream_restored rebuilds NarrativeStreamView automatically")

	# Verify active entry exclusion hides the tail without dropping it from the stream,
	# and consecutive turns by the same speaker suppress repeated headers and have zero marginalia tags.
	stream.clear()
	var q1 := stream.append_entry({
		"entry_id": "q_1",
		"entry_type": NarrativeStream.EntryType.DIALOGUE,
		"speaker_id": "q",
		"speaker_display_name": "Q",
		"content": "First line from Q.",
	})
	var q2 := stream.append_entry({
		"entry_id": "q_2",
		"entry_type": NarrativeStream.EntryType.DIALOGUE,
		"speaker_id": "q",
		"speaker_display_name": "Q",
		"content": "Second line from Q.",
	})
	view.set_excluded_entry_id("q_2")
	await process_frame
	_assert(view.get_rendered_count() == 2, "excluded entry remains in stream cache")
	_assert(view.get_visible_rendered_count() == 1, "excluded active entry is hidden from stream history")
	_assert(String(view.get_last_visible_entry().get("entry_id", "")) == "q_1", "last visible entry skips excluded active line")
	_assert(NarrativeEntryRenderer.continues_speaker(q1, q2), "same consecutive speaker detected")
	view.set_excluded_entry_id("")
	await process_frame
	var q2_node := view.find_child("q_2", true, false) as Control
	_assert(q2_node != null and q2_node.find_children("*", "HBoxContainer", true, false).is_empty(),
		"consecutive line from same speaker suppresses repeated speaker header")
	var obs_node := NarrativeEntryRenderer.build_entry_control({
		"entry_id": "obs_1",
		"entry_type": NarrativeStream.EntryType.OBSERVATION,
		"speaker_id": "protagonist",
		"speaker_display_name": "YOU",
		"content": "A dusty desk.",
	}, 18, 15, 12, true)
	var obs_labels := obs_node.find_children("*", "Label", true, false)
	for lbl in obs_labels:
		var lt := (lbl as Label).text
		_assert(lt != "OBSERVATION" and lt != "观察" and lt != "NARRATION" and lt != "旁白",
			"prose entry must not render top-right marginalia label: %s" % lt)
	obs_node.free()

	host.queue_free()
	await process_frame


func _test_save_compatibility_and_corruption() -> void:
	var ns: Node = load("res://scripts/autoload/narrative_state.gd").new()
	# 1. Legacy save without `stream` or `stereotypes` loads cleanly.
	var legacy_res: Dictionary = ns.restore_snapshot({
		"entries": [
			{"entry_id": "k_bell", "source": "observed", "speaker_id": "protagonist", "text": "The bell rang late."}
		]
	})
	_assert(bool(legacy_res.get("ok", false)), "legacy snapshot without stream restores ok")
	_assert(int(legacy_res.get("restored", 0)) == 1, "legacy knowledge entry restored")
	_assert((legacy_res.get("rejected", []) as Array).is_empty(), "legacy snapshot produces zero rejections")
	_assert(ns.get_stream().is_empty(), "legacy snapshot leaves stream empty")

	# 2. Corrupted non-array stream clears stale stream entries without corrupting knowledge.
	ns.get_stream().append_entry({"entry_type": NarrativeStream.EntryType.NARRATION, "content": "Stale line."})
	_assert(ns.get_stream().size() == 1, "stale entry present before corrupted restore")
	var corrupt_res: Dictionary = ns.restore_snapshot({
		"entries": [
			{"entry_id": "k_bell", "source": "observed", "speaker_id": "protagonist", "text": "The bell rang late."}
		],
		"stream": "not-an-array",
	})
	_assert(bool(corrupt_res.get("ok", false)), "corrupted stream does not fail knowledge restore")
	_assert(ns.has_entry(&"k_bell"), "knowledge survives corrupted stream")
	_assert(ns.get_stream().is_empty(), "corrupted stream clears stale stream entries")
	_assert(not (corrupt_res.get("rejected", []) as Array).is_empty(), "corrupted stream recorded in rejected")

	# 3. Malformed items (non-dict, invalid color, duplicate id, out-of-order seq) handled safely.
	var partial_res: Dictionary = ns.get_stream().restore_snapshot([
		"bad-item",
		{"entry_id": "dup_1", "entry_type": "narration", "content": "First.", "accent_hex": "NOT_A_COLOR", "narrative_sequence": 10},
		{"entry_id": "dup_1", "entry_type": "narration", "content": "Duplicate.", "narrative_sequence": 11},
		{"entry_id": "ok_2", "entry_type": "dialogue", "content": "Second.", "narrative_sequence": 5},
	])
	_assert(bool(partial_res.get("ok", false)), "partial malformed stream still restores valid entries")
	_assert(ns.get_stream().size() == 2, "two valid unique entries restored")
	_assert((partial_res.get("rejected", []) as Array).size() == 2, "non-dict and duplicate id rejected")
	var restored_entries: Array = ns.get_stream().get_entries()
	_assert(
		int(restored_entries[1]["narrative_sequence"]) > int(restored_entries[0]["narrative_sequence"]),
		"out-of-order narrative_sequence normalized to monotonic"
	)

	# 4. MAX_PERSISTED_ENTRIES trims to 200 without resetting sequence numbers.
	var big := NarrativeStream.new()
	for i in range(230):
		big.append_entry({"entry_type": NarrativeStream.EntryType.NARRATION, "content": "Line %d" % i})
	var big_snap := big.to_snapshot()
	_assert(big_snap.size() == NarrativeStream.MAX_PERSISTED_ENTRIES, "snapshot trims to MAX_PERSISTED_ENTRIES")
	var big_restored := NarrativeStream.new()
	big_restored.restore_snapshot(big_snap)
	var after_load := big_restored.append_entry({"entry_type": NarrativeStream.EntryType.NARRATION, "content": "Next line"})
	_assert(int(after_load["narrative_sequence"]) == 230, "sequence continues monotonically after trimmed restore")
	ns.free()
