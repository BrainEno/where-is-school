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
	await _test_reveal_state_and_fixed_canvas()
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

	# Verify unified single timeline (no exclusion/duplication), semantic speaker grouping,
	# inspection/ownership title suppression, role deduplication, and three visual categories.
	stream.clear()
	var q1 := stream.append_entry({
		"entry_id": "q_1",
		"entry_type": NarrativeStream.EntryType.DIALOGUE,
		"speaker_id": "q",
		"speaker_display_name": "Q",
		"speaker_role": "同学",
		"content": "First line from Q.",
	})
	var q2 := stream.append_entry({
		"entry_id": "q_2",
		"entry_type": NarrativeStream.EntryType.DIALOGUE,
		"speaker_id": "q",
		"speaker_display_name": "Q",
		"speaker_role": "同学",
		"title": "Ignored Metadata Title",
		"content": "Second line from Q.",
	})
	var nar_mid := stream.append_entry({
		"entry_id": "nar_mid",
		"entry_type": NarrativeStream.EntryType.NARRATION,
		"speaker_id": "protagonist",
		"speaker_display_name": "你",
		"content": "He leans back.",
	})
	var q3 := stream.append_entry({
		"entry_id": "q_3",
		"entry_type": NarrativeStream.EntryType.DIALOGUE,
		"speaker_id": "q",
		"speaker_display_name": "Q",
		"content": "Third line after narration.",
	})
	var voice_e := stream.append_entry({
		"entry_id": "v_1",
		"entry_type": NarrativeStream.EntryType.CONSCIOUSNESS_VOICE,
		"speaker_id": "voice_scrutiny",
		"speaker_display_name": "SCRUTINY",
		"content": "Look at the chalk dust on the sleeve.",
	})
	var stu_e := stream.append_entry({
		"entry_id": "stu_1",
		"entry_type": NarrativeStream.EntryType.DIALOGUE,
		"speaker_id": "student",
		"speaker_display_name": "同学",
		"speaker_role": "同学",
		"content": "I'm memorizing this line.",
	})
	view.set_type_sizes(22, 16, 12, 17)
	await process_frame
	_assert(view.get_rendered_count() == stream.size(), "every stream entry renders exactly once")
	_assert(NarrativeEntryRenderer.continues_speaker(q1, q2), "same consecutive speaker groups even with non-empty title")
	_assert(not NarrativeEntryRenderer.continues_speaker(q2, nar_mid), "narration breaks speaker grouping")
	_assert(not NarrativeEntryRenderer.continues_speaker(nar_mid, q3), "narration before speaker restores header")
	_assert(not NarrativeEntryRenderer.continues_speaker(q3, stu_e), "different speaker restores header")

	var q1_node := view.find_child("q_1", true, false) as PanelContainer
	var q2_node := view.find_child("q_2", true, false) as PanelContainer
	var q3_node := view.find_child("q_3", true, false) as PanelContainer
	var nar_node := view.find_child("nar_mid", true, false) as PanelContainer
	var voice_node := view.find_child("v_1", true, false) as PanelContainer
	var stu_node := view.find_child("stu_1", true, false) as PanelContainer
	_assert(q1_node != null and q1_node.find_child("EntrySpeaker", true, false) != null, "first Q turn shows speaker header")
	_assert(q2_node != null and q2_node.find_child("EntrySpeaker", true, false) == null, "consecutive Q turn suppresses repeated speaker header even with title")
	_assert(q3_node != null and q3_node.find_child("EntrySpeaker", true, false) != null, "Q after narration shows speaker header again")
	_assert(nar_node != null and nar_node.find_child("EntrySpeaker", true, false) == null, "narration suppresses protagonist '你' speaker header")
	_assert(stu_node != null and stu_node.find_children("*", "Label", true, false).size() == 1, "dialogue renders only speaker name without stacked role label")
	_assert(DialoguePanelStyle.role_text({"speaker_id": "student", "speaker_name": "同学", "speaker_role": "同学"}).is_empty(),
		"DialoguePanelStyle.role_text suppresses identical name/role")

	# Three visual categories share unified body_size with distinct box geometry/palette.
	var q_body := q1_node.find_child("EntryBody", true, false) as RichTextLabel
	var n_body := nar_node.find_child("EntryBody", true, false) as RichTextLabel
	var v_body := voice_node.find_child("EntryBody", true, false) as RichTextLabel
	_assert(q_body.get_theme_font_size(&"normal_font_size") == 22, "dialogue uses unified body size")
	_assert(n_body.get_theme_font_size(&"normal_font_size") == 22, "narration uses unified body size")
	_assert(v_body.get_theme_font_size(&"normal_font_size") == 22, "consciousness voice uses unified body size")
	var q_style := q1_node.get_theme_stylebox(&"panel") as StyleBoxFlat
	var n_style := nar_node.get_theme_stylebox(&"panel") as StyleBoxFlat
	var v_style := voice_node.get_theme_stylebox(&"panel") as StyleBoxFlat
	_assert(q_style.border_width_left == 0 and n_style.border_width_left == 2 and v_style.border_width_left == 3,
		"three categories have distinct left rules (0 / 2 / 3)")
	_assert(n_style.content_margin_left > q_style.content_margin_left, "narration is indented relative to dialogue")
	_assert(v_style.bg_color.a > 0.05 and q_style.bg_color.a == 0.0 and n_style.bg_color.a == 0.0,
		"voice entry carries translucent wash while dialogue/narration remain transparent")
	NarrativeEntryRenderer.set_current_emphasis(nar_node, true)
	_assert(n_body.get_theme_color(&"default_color").is_equal_approx(Palette.STREAM_NARRATION_INK),
		"narration active emphasis preserves narration ink")
	NarrativeEntryRenderer.set_current_emphasis(nar_node, false)
	_assert(n_body.get_theme_color(&"default_color").is_equal_approx(Palette.STREAM_NARRATION_HISTORY_INK),
		"narration history emphasis preserves narration history ink")

	# Title suppression rules: inspections, ownership titles, duplicates suppressed; story cards kept.
	_assert(not NarrativeEntryRenderer.should_display_title({
		"entry_type": NarrativeStream.EntryType.OBSERVATION, "title": "你的桌子", "content": "桌面上有划痕。",
		"metadata": {"inspection_id": "classroom_desk"},
	}), "observation inspection suppresses title")
	_assert(not NarrativeEntryRenderer.should_display_title({
		"entry_type": NarrativeStream.EntryType.NARRATION, "title": "你的书包", "content": "拉链开了一半。",
	}), "ownership title suppressed")
	_assert(not NarrativeEntryRenderer.should_display_title({
		"entry_type": NarrativeStream.EntryType.NARRATION, "title": "你", "content": "你看着黑板。",
	}), "pronoun title suppressed")
	_assert(NarrativeEntryRenderer.should_display_title({
		"entry_type": NarrativeStream.EntryType.DIALOGUE, "title": "Archive Index", "content": "Three names remain.",
		"speaker_display_name": "Clerk",
	}, {"title": "Other Title"}), "meaningful non-inspection story/card title preserved")
	_assert(not NarrativeEntryRenderer.should_display_title({
		"entry_type": NarrativeStream.EntryType.DIALOGUE, "title": "Archive Index", "content": "Second line.",
		"speaker_display_name": "Clerk",
	}, {"title": "Archive Index"}), "consecutive duplicate title suppressed")

	var obs_node := NarrativeEntryRenderer.build_entry_control({
		"entry_id": "obs_1",
		"entry_type": NarrativeStream.EntryType.OBSERVATION,
		"speaker_id": "protagonist",
		"speaker_display_name": "你",
		"title": "你的桌子",
		"content": "A dusty desk.",
		"metadata": {"inspection_id": "classroom_desk"},
	}, 22, 16, 12, true)
	var obs_labels := obs_node.find_children("*", "Label", true, false)
	_assert(obs_labels.is_empty(), "observation entry renders zero header/title/badge labels")
	obs_node.free()

	view.scroll_up_for_test(0)
	view.reset_on_close()
	_assert(not view.is_user_scrolled_up() and not view.has_unread_pill(), "reset_on_close clears scroll-up and unread pill")
	_assert(voice_e["entry_type"] == NarrativeStream.EntryType.CONSCIOUSNESS_VOICE, "voice entry stays classified")

	host.queue_free()
	await process_frame


func _test_reveal_state_and_fixed_canvas() -> void:
	# 1. Category-specific reveal speed multipliers.
	var nar_mul := DialoguePanelInput.reveal_speed_multiplier(NarrativeStream.EntryType.NARRATION, 40)
	var voice_mul := DialoguePanelInput.reveal_speed_multiplier(NarrativeStream.EntryType.INNER_MONOLOGUE, 40)
	var dlg_mul := DialoguePanelInput.reveal_speed_multiplier(NarrativeStream.EntryType.DIALOGUE, 40)
	_assert(nar_mul < dlg_mul, "narration reveals slower than dialogue (%.2f vs %.2f)" % [nar_mul, dlg_mul])
	_assert(voice_mul < dlg_mul, "inner monologue reveals slower than dialogue (%.2f vs %.2f)" % [voice_mul, dlg_mul])

	# 2. vbar.changed bottom pinning follows when unlocked, never yanks when scrolled up.
	var host := Control.new()
	host.size = Vector2(520, 220)
	root.add_child(host)
	var stream := NarrativeStream.new()
	var view := NarrativeStreamView.new()
	view.set_anchors_preset(Control.PRESET_FULL_RECT)
	host.add_child(view)
	view.bind_stream(stream)
	for i in 10:
		stream.append_entry({"entry_type": NarrativeStream.EntryType.DIALOGUE, "speaker_id": "q", "speaker_display_name": "Q", "content": "Line %d with enough text to wrap inside the column." % i})
	await process_frame
	await process_frame
	view._on_vbar_changed()
	var vbar := view.get_scroll_container().get_v_scroll_bar()
	var max_s := maxf(0.0, vbar.max_value - vbar.page)
	_assert(max_s - vbar.value <= 1.0, "vbar.changed pins follower to bottom (val=%.1f max=%.1f)" % [vbar.value, max_s])
	view.scroll_up_for_test(0)
	await process_frame
	view._on_vbar_changed()
	_assert(view.get_scroll_container().scroll_vertical <= 2, "vbar.changed preserves manual scroll-up position")
	host.queue_free()
	await process_frame

	# 3. Real DialoguePanel: RevealState transitions, Unicode char count, mid-reveal locale switch,
	#    and fixed outer canvas rect invariance across short / medium / long stream entries.
	root.size = Vector2i(1600, 900)
	await process_frame
	var panel: DialoguePanel = (load("res://scenes/ui/dialogue_panel.tscn") as PackedScene).instantiate()
	root.add_child(panel)
	await process_frame
	var advances := [0]
	panel.advance_requested.connect(func() -> void: advances[0] += 1)
	var pstream := NarrativeStream.new()
	panel.bind_narrative_stream(pstream)
	panel.instant_reveal = false
	panel.characters_per_second = 40.0

	var mixed_zh := "你盯着桌角那道裂痕，Wait — 这行字应该按字符而不是字节数显现。！"
	var e_short := pstream.append_from_line({"speaker_id": &"q", "speaker_name": "Q", "text": mixed_zh})
	panel.set_active_stream_entry(String(e_short["entry_id"]))
	panel.show_line({"speaker_id": &"q", "speaker_name": "Q", "text": mixed_zh})
	var rect_short := panel.get_global_rect()
	_assert(rect_short.size.y >= 900.0 * 0.78, "first open uses full fixed canvas height (got %.1f)" % rect_short.size.y)
	_assert(panel.is_revealing() and panel.get_reveal_state() == DialoguePanel.RevealState.REVEALING, "fresh line enters revealing state")
	await process_frame
	await process_frame
	var stream_list := panel.find_child("StreamList", true, false) as VBoxContainer
	var stream_scroll := panel.find_child("StreamScroll", true, false) as ScrollContainer
	_assert(stream_list != null and stream_list.alignment == BoxContainer.ALIGNMENT_BEGIN, "StreamList uses ALIGNMENT_BEGIN for top-down flow")
	if stream_list != null and stream_scroll != null:
		var first_rel_y := panel._stream_view.get_active_speaker_group_top_y() - stream_scroll.global_position.y
		_assert(first_rel_y >= -1.0 and first_rel_y <= 48.0, "first line starts near the top of the page (got rel_y=%.1f)" % first_rel_y)

	DialoguePanelInput.tick_reveal(panel, 0.40)
	var body := panel.get_body_label()
	_assert(body.get_total_character_count() == mixed_zh.length(), "total char count uses Unicode chars, not UTF-8 bytes")
	_assert(body.visible_characters > 0 and body.visible_characters < mixed_zh.length(), "progressive tick reveals partial chars (%d/%d)" % [body.visible_characters, mixed_zh.length()])

	# Mid-reveal keep_state redraw preserves approximate reveal ratio on new text.
	var prev_ratio := float(body.visible_characters) / float(body.get_total_character_count())
	var mixed_en := "You stare at the crack along the desk edge — this line should map progress proportionally."
	pstream.update_entry_content(String(e_short["entry_id"]), mixed_en)
	panel.show_line({"speaker_id": &"q", "speaker_name": "Q", "text": mixed_en}, true)
	var mapped_body := panel.get_body_label()
	var mapped_ratio := float(mapped_body.visible_characters) / float(mapped_body.get_total_character_count())
	_assert(panel.is_revealing() and absf(mapped_ratio - prev_ratio) < 0.08,
		"mid-reveal locale redraw preserves ratio (%.2f -> %.2f)" % [prev_ratio, mapped_ratio])

	# First advance completes reveal without emitting advance_requested; second emits once.
	panel._request_advance()
	_assert(not panel.is_revealing() and panel.get_reveal_state() == DialoguePanel.RevealState.READY_TO_ADVANCE, "first advance completes reveal")
	_assert(advances[0] == 0, "first advance does not skip the line")
	panel._request_advance()
	_assert(advances[0] == 1, "second advance emits advance_requested once")

	# Long stream appends keep fixed outer panel rect identical.
	var long_text := mixed_zh.repeat(12)
	var e_long := pstream.append_from_line({"speaker_id": &"q", "speaker_name": "Q", "text": long_text})
	panel.set_active_stream_entry(String(e_long["entry_id"]))
	panel.show_line({"speaker_id": &"q", "speaker_name": "Q", "text": long_text})
	panel.complete_reveal()
	await process_frame
	await process_frame
	var rect_long := panel.get_global_rect()
	_assert(rect_short.position.distance_to(rect_long.position) <= 0.5 and rect_short.size.distance_to(rect_long.size) <= 0.5,
		"fixed canvas rect unchanged from short %s to long %s" % [rect_short, rect_long])

	panel.close()
	_assert(panel.get_reveal_state() == DialoguePanel.RevealState.IDLE, "close resets reveal state to IDLE")
	panel.queue_free()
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
