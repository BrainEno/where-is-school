extends SceneTree
## Headless tests for NarrativeTypography, NarrativeStreamFilter, and live
## NarrativeStreamView filtering + recency dimming.

var _failures: Array[String] = []


func _assert(cond: bool, msg: String) -> void:
	if not cond:
		_failures.append(msg)
		push_error("FAIL: " + msg)


func _initialize() -> void:
	call_deferred("_run")


func _run() -> void:
	_test_recency_curve_and_spacing()
	_test_reading_time_and_spans()
	_test_stream_filter_and_search()
	_test_scene_buckets_and_telemetry()
	await _test_stream_view_filter_and_dimming()
	if _failures.is_empty():
		print("PASS: narrative_typography_and_filter_test")
		quit(0)
	else:
		print("narrative_typography_and_filter_test: FAIL (%d)" % _failures.size())
		quit(1)


func _test_recency_curve_and_spacing() -> void:
	var a0 := NarrativeTypography.recency_alpha(0)
	var a1 := NarrativeTypography.recency_alpha(1)
	var a4 := NarrativeTypography.recency_alpha(4)
	var a10 := NarrativeTypography.recency_alpha(10)
	_assert(is_equal_approx(a0, 1.0), "tail entry alpha == 1.0")
	_assert(a1 < a0 and a4 < a1 and a10 <= a4, "recency alpha decreases monotonically")
	_assert(a10 >= NarrativeTypography.MIN_HISTORY_ALPHA - 0.001, "alpha respects MIN_HISTORY_ALPHA")

	var e_a := {
		"entry_type": NarrativeStream.EntryType.DIALOGUE,
		"speaker_id": &"q",
		"metadata": {"conversation_id": "hallway"},
	}
	var e_a2 := {
		"entry_type": NarrativeStream.EntryType.DIALOGUE,
		"speaker_id": &"q",
		"metadata": {"conversation_id": "hallway"},
	}
	var e_b := {
		"entry_type": NarrativeStream.EntryType.DIALOGUE,
		"speaker_id": &"protagonist",
		"metadata": {"conversation_id": "classroom"},
	}
	_assert(
		NarrativeTypography.top_spacing_for(e_a, e_a2) < NarrativeTypography.top_spacing_for(e_a, e_b),
		"same speaker turn uses tighter spacing than scene switch"
	)
	_assert(
		NarrativeTypography.needs_scene_divider(e_a, e_b),
		"different conversation_ids trigger scene divider"
	)
	_assert(
		not NarrativeTypography.needs_scene_divider(e_a, e_a2),
		"same conversation_id does not trigger scene divider"
	)


func _test_reading_time_and_spans() -> void:
	var short_t := NarrativeTypography.estimate_reading_seconds("Hello.")
	var long_t := NarrativeTypography.estimate_reading_seconds(
		"The corridor stretches past six locked classrooms, each smelling faintly of chalk dust, old varnish, and rain."
	)
	_assert(short_t >= NarrativeTypography.MIN_READ_SECONDS, "short text respects min reading time")
	_assert(long_t > short_t, "longer prose estimates longer reading time")

	var sentence_mult := NarrativeTypography.cadence_multiplier_for_char("Wait. Now.", 4)
	var comma_mult := NarrativeTypography.cadence_multiplier_for_char("Wait, now.", 4)
	var plain_mult := NarrativeTypography.cadence_multiplier_for_char("Wait now", 2)
	_assert(sentence_mult > comma_mult and comma_mult > plain_mult, "punctuation cadence ordering")

	var source := "He whispers \"Look down\" (pointing at the tiles)."
	var spans := NarrativeTypography.analyze_spans(source)
	var reconstructed := ""
	for sp: Dictionary in spans:
		reconstructed += String(sp["text"])
	_assert(reconstructed == source, "analyze_spans preserves exact source string without mutation")
	_assert(spans.size() >= 4, "analyze_spans separates plain, quote, and stage direction")
	_assert(
		NarrativeTypography.is_pure_stage_direction("(silence in the hall)"),
		"detects pure parenthetical stage direction"
	)
	_assert(
		not NarrativeTypography.is_pure_stage_direction("Not a direction"),
		"ordinary prose is not pure stage direction"
	)


func _test_stream_filter_and_search() -> void:
	var stream := _build_sample_stream()
	var entries := stream.get_entries()
	_assert(entries.size() == 6, "sample stream has 6 entries")

	var q_voices := NarrativeStreamFilter.FilterQuery.new()
	q_voices.category = NarrativeStreamFilter.Category.VOICES
	var voices := NarrativeStreamFilter.filter_entries(entries, q_voices)
	_assert(voices.size() == 1, "VOICES filter isolates consciousness voice entry")

	var q_checks := NarrativeStreamFilter.FilterQuery.new()
	q_checks.category = NarrativeStreamFilter.Category.CHECKS
	var checks := NarrativeStreamFilter.filter_entries(entries, q_checks)
	_assert(checks.size() == 1, "CHECKS filter isolates skill check result")

	var q_speaker := NarrativeStreamFilter.FilterQuery.new()
	q_speaker.speaker_id = &"q"
	var q_lines := NarrativeStreamFilter.filter_entries(entries, q_speaker)
	_assert(q_lines.size() == 1, "speaker_id filter isolates speaker q")

	var hits := NarrativeStreamFilter.search_with_excerpts(entries, "CHALK", 20)
	_assert(hits.size() == 1, "case-insensitive search finds 'chalk'")
	_assert(String(hits[0]["excerpt"]).to_lower().contains("chalk"), "excerpt contains matched term")


func _test_scene_buckets_and_telemetry() -> void:
	var stream := _build_sample_stream()
	var entries := stream.get_entries()
	var buckets := NarrativeStreamFilter.bucket_by_scene(entries)
	_assert(buckets.size() >= 2, "entries bucket into multiple scene segments")

	var speakers := NarrativeStreamFilter.list_speakers(entries)
	_assert(speakers.size() >= 3, "list_speakers enumerates distinct speakers")

	var telemetry := NarrativeStreamFilter.summarize_telemetry(entries)
	_assert(int(telemetry["total_entries"]) == 6, "telemetry counts all 6 entries")
	_assert(int(telemetry["checks_total"]) == 1, "telemetry counts 1 check")
	_assert(int(telemetry["checks_passed"]) == 1, "telemetry counts 1 passed check")
	_assert(int(telemetry["check_pass_rate"]) == 100, "telemetry computes 100% pass rate")
	_assert(float(telemetry["estimated_read_seconds"]) > 0.0, "telemetry sums reading time")


func _test_stream_view_filter_and_dimming() -> void:
	var stream := _build_sample_stream()
	var view := NarrativeStreamView.new()
	view.set_animation_enabled(false)
	root.add_child(view)
	view.bind_stream(stream)
	await process_frame

	_assert(view.get_rendered_count() == 6, "stream view renders all 6 entries")

	var q_narration := NarrativeStreamFilter.FilterQuery.new()
	q_narration.category = NarrativeStreamFilter.Category.NARRATION
	var shown := view.apply_filter(q_narration)
	_assert(shown == 1, "apply_filter(NARRATION) leaves 1 visible node")
	_assert(view.get_visible_rendered_count() == 1, "visible rendered count == 1")

	view.clear_filter()
	_assert(view.get_visible_rendered_count() == 6, "clear_filter restores all 6 visible nodes")

	# Append a new entry to trigger recency dimming across history
	stream.append_from_line({
		"conversation_id": &"yard",
		"node_id": &"n7",
		"speaker_id": &"q",
		"text": "Wait by the gate.",
	})
	await process_frame
	_assert(view.get_rendered_count() == 7, "new entry appended to stream view")

	# Opt-in StreamFilterBar UI verification (hidden by default so existing layouts stay intact)
	_assert(not view.is_filter_bar_visible(), "filter bar defaults to hidden")
	view.set_filter_bar_visible(true)
	_assert(view.is_filter_bar_visible(), "set_filter_bar_visible(true) shows filter bar")
	var bar := view.get_filter_bar()
	_assert(bar != null, "get_filter_bar() returns filter HBoxContainer")

	var cat_btn := bar.get_node("FilterCategory") as OptionButton
	var spk_btn := bar.get_node("FilterSpeaker") as OptionButton
	var search_edit := bar.get_node("FilterSearch") as LineEdit
	var clear_btn := bar.get_node("FilterClear") as Button

	# Filter by category VOICES via UI control -> 1 visible entry, underlying stream untouched (7)
	var voices_idx := -1
	for i in range(cat_btn.item_count):
		if cat_btn.get_item_id(i) == NarrativeStreamFilter.Category.VOICES:
			voices_idx = i
			break
	_assert(voices_idx >= 0, "FilterCategory contains VOICES option")
	cat_btn.select(voices_idx)
	cat_btn.item_selected.emit(voices_idx)
	_assert(view.get_visible_rendered_count() == 1, "UI category filter isolates VOICES entry")
	_assert(stream.get_entries().size() == 7, "UI filtering never mutates underlying NarrativeStream")

	# Clear via UI button restores all 7
	clear_btn.pressed.emit()
	_assert(view.get_visible_rendered_count() == 7, "UI Clear button restores all 7 visible entries")

	# Keyword search via UI LineEdit
	search_edit.text = "chalk"
	search_edit.text_changed.emit("chalk")
	_assert(view.get_visible_rendered_count() == 1, "UI search isolates 'chalk' entry")
	clear_btn.pressed.emit()
	_assert(view.get_visible_rendered_count() == 7, "Clear button clears search and restores all entries")

	# Dynamic speaker filter via UI OptionButton (speaker 'q' appears twice: n2 and n7)
	var q_idx := -1
	for i in range(spk_btn.item_count):
		if spk_btn.get_item_text(i) == "Q":
			q_idx = i
			break
	_assert(q_idx > 0, "FilterSpeaker populates dynamic speaker 'Q'")
	if q_idx > 0:
		spk_btn.select(q_idx)
		spk_btn.item_selected.emit(q_idx)
		_assert(view.get_visible_rendered_count() == 2, "UI speaker filter isolates speaker Q's 2 entries")
	clear_btn.pressed.emit()

	# Locale switch refreshes filter bar labels
	L10n.set_locale("zh-CN")
	view.refresh_static_text()
	_assert(clear_btn.text == "清除", "zh-CN locale updates FilterClear label")
	_assert(cat_btn.get_item_text(0) == "全部", "zh-CN locale updates FilterCategory ALL label")
	_assert(search_edit.placeholder_text.contains("搜索"), "zh-CN locale updates FilterSearch placeholder")
	L10n.reset_for_tests()

	# NarrativeEntryRenderer uses NarrativeTypography.top_spacing_for()
	var prev_entry := {
		"entry_type": NarrativeStream.EntryType.DIALOGUE,
		"speaker_id": &"q",
		"metadata": {"conversation_id": "hallway"},
	}
	var cont_entry := {
		"entry_type": NarrativeStream.EntryType.DIALOGUE,
		"speaker_id": &"q",
		"text": "Still talking.",
		"metadata": {"conversation_id": "hallway"},
	}
	var switch_entry := {
		"entry_type": NarrativeStream.EntryType.DIALOGUE,
		"speaker_id": &"protagonist",
		"text": "New scene.",
		"metadata": {"conversation_id": "yard"},
	}
	var cont_box := NarrativeEntryRenderer.build_entry_control(cont_entry, 24, 18, 13, false, false, prev_entry)
	var switch_box := NarrativeEntryRenderer.build_entry_control(switch_entry, 24, 18, 13, false, false, prev_entry)
	var cont_style := cont_box.get_theme_stylebox(&"panel") as StyleBoxFlat
	var switch_style := switch_box.get_theme_stylebox(&"panel") as StyleBoxFlat
	var cont_top := int(cont_style.content_margin_top) if cont_style != null else -1
	var switch_top := int(switch_style.content_margin_top) if switch_style != null else -1
	_assert(
		cont_top == int(NarrativeTypography.top_spacing_for(prev_entry, cont_entry)),
		"NarrativeEntryRenderer applies NarrativeTypography.top_spacing_for on continuation"
	)
	_assert(
		switch_top == int(NarrativeTypography.top_spacing_for(prev_entry, switch_entry)),
		"NarrativeEntryRenderer applies NarrativeTypography.top_spacing_for on scene switch"
	)
	_assert(cont_top < switch_top, "rendered continuation top margin is tighter than scene switch")
	cont_box.free()
	switch_box.free()

	root.remove_child(view)
	view.free()


func _build_sample_stream() -> NarrativeStream:
	var stream := NarrativeStream.new()
	stream.append_from_line({
		"conversation_id": &"hallway",
		"node_id": &"n1",
		"speaker_id": &"",
		"text": "The corridor smells of wet chalk.",
	})
	stream.append_from_line({
		"conversation_id": &"hallway",
		"node_id": &"n2",
		"speaker_id": &"q",
		"speaker_name": "Q",
		"text": "Did you hear the bell?",
	})
	stream.append_from_line({
		"conversation_id": &"hallway",
		"node_id": &"n3",
		"speaker_id": &"voice_scrutiny",
		"speaker_name": "Scrutiny",
		"text": "His sleeves are dry despite the rain.",
	})
	stream.append_skill_check(&"scrutiny", "Scrutiny", {
		"ability": &"scrutiny",
		"ability_value": 4,
		"dice": [5, 4],
		"die": 9,
		"modifier": 0,
		"total": 13,
		"difficulty": 10,
		"success": true,
		"key": "hallway/n3",
	})
	stream.append_choice_record("Ask about the coat.", &"ask_coat", "hallway/n3")
	stream.append_system_event("Objective updated.", "obj.gate", "yard/enter")
	return stream
