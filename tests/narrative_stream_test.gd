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
	await _test_stream_view_scroll_and_renderer()
	if _failures.is_empty():
		print("narrative_stream_test: PASS")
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
		"source": NarrativeEntry.Source.OBSERVED,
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

	host.queue_free()
	await process_frame
