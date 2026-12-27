extends SceneTree
## Photographs the dialogue identity block (#167): the small portrait that leads the
## speaker's name, in the real game window over the real classroom.
##
## `capture_dialogue_ui.gd` photographs whatever the opening conversation happens to show;
## this script puts chosen lines on the same panel so every case the issue asks to see is
## in frame: the protagonist, Q and N; a long Chinese and a long English paragraph; a
## real choice list; a line with no portrait (B) and narration with no speaker; an
## over-long name; the same line at 1280x720, 1600x900 and 1920x1080; and the largest
## text size. Every sentence and option is read from the shipped content at run time.
##
## Run it with a display (Xvfb in CI, `.github/workflows/dialogue-identity-capture.yml`):
##
##   xvfb-run -a --server-args="-screen 0 1920x1080x24" \
##     godot --path . --resolution 1600x900 --rendering-driver opengl3 \
##     --script res://tests/capture_dialogue_identity.gd
##
## Full frames land in `docs/screenshots/dialogue_identity/*.png` (the workflow uploads
## them as an artifact; nothing is committed by CI). Each frame is also written as a small
## JPEG next to it - the band and its wash for the single-case frames, the whole picture
## for the resolution frames - which the workflow publishes as notice annotations.

const Harness = preload("res://tests/test_harness.gd")
const OUT_DIR := "res://docs/screenshots/dialogue_identity"
const LOG_PATH := "res://docs/screenshots/dialogue_identity/IDENTITY_CAPTURE.log"
const SETTINGS_SCRIPT := "res://scripts/autoload/settings_manager.gd"
const STANDARD := Vector2i(1600, 900)
const RESOLUTIONS: Array[Vector2i] = [
	Vector2i(1280, 720), Vector2i(1600, 900), Vector2i(1920, 1080)
]
## Width of the small JPEGs: band crops and whole frames.
const CROP_WIDTH := 760
const FULL_WIDTH := 640
const JPEG_QUALITY := 0.62
## Not a story name: a probe for the trimming of the name beside the portrait.
const LONG_NAME_EN := "A Speaker Whose Name Is Far Too Long For The Name Row"

var _failures: Array[String] = []
var _shots: Array[String] = []
var _main: Node = null
var _ui: GameUI = null
var _dialogue: DialogueController = null
var _panel: DialoguePanel = null


func _initialize() -> void:
	Harness.arm_watchdog(self, 300.0, "capture_dialogue_identity.gd")
	call_deferred("_run")


func _run() -> void:
	Harness.ensure_state_autoloads(self)
	Harness.clear_session_state(self)
	var loc := Harness.ensure_autoload(self, "Loc", "res://scripts/i18n/loc.gd")
	L10n.load_tables()
	loc.set_locale("zh-CN")
	var settings := Harness.ensure_autoload(self, "Settings", SETTINGS_SCRIPT)
	if settings != null:
		settings.call("reset_to_defaults")

	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(OUT_DIR))
	var packed: PackedScene = load("res://scenes/main/main.tscn")
	if packed == null:
		_finish(["main.tscn could not be loaded."])
		return
	_main = packed.instantiate()
	root.add_child(_main)
	await _frames(6)
	_ui = _main.get_node_or_null("GameUI") as GameUI
	_dialogue = _main.get_node_or_null("DialogueController") as DialogueController
	if _ui == null or _dialogue == null or _ui.dialogue_panel == null:
		_finish(["Main did not expose GameUI, its dialogue panel and DialogueController."])
		return
	_panel = _ui.dialogue_panel

	# Let the opening run its course, so the panel is ours and the classroom is behind it.
	Engine.time_scale = 4.0
	await _wait_for_line(90.0)
	await _settle(90.0)
	Engine.time_scale = 1.0

	var zh_lines := _lines("res://data/dialogue/zh-CN/prologue.json")
	var en_lines := _lines("res://data/dialogue/en/prologue.json")
	var prose_zh := _longest_text("res://data/inspections/zh-CN/classroom.json")
	var prose_en := _longest_text("res://data/inspections/en/classroom.json")
	if zh_lines.is_empty() or en_lines.is_empty() or prose_zh.is_empty() or prose_en.is_empty():
		_finish(["The shipped content did not yield lines to show."])
		return

	await _resize(STANDARD)
	# 1-3. The three speakers with a portrait, each with their own longest line.
	for speaker in ["protagonist", "q", "n"]:
		await _show("zh-CN", _line(_longest_by(zh_lines, speaker), speaker))
		await _shot("id-%s-1600x900-zh" % speaker, true)

	# 4-5. Long paragraphs, in both languages.
	await _show("zh-CN", _line(prose_zh, "protagonist"))
	await _shot("id-long-zh-1600x900", true)
	await _show("en", _line(prose_en, "q"))
	await _shot("id-long-en-1600x900", true)

	# 6. A real choice list: the node with the most options, its line and its options.
	var choice_node := _richest_choice(zh_lines)
	var choice_line := _line(String(choice_node["text"]), String(choice_node["speaker"]))
	await _show("zh-CN", choice_line, choice_node["choices"])
	await _shot("id-choices-1600x900-zh", true)

	# 7. No portrait: B, and narration with no speaker at all.
	await _show("zh-CN", _line(_longest_by(zh_lines, "b"), "b"))
	await _shot("id-b-1600x900-zh", true)
	await _show("zh-CN", _line(prose_zh, ""))
	await _shot("id-narration-1600x900-zh", true)

	# 8. A name too long for the row beside the portrait.
	var long_name := _line(_longest_by(en_lines, "n"), "probe_long_name")
	long_name["speaker_name"] = LONG_NAME_EN
	long_name["portrait_profile"] = CharacterDirectory.load_cached().get_profile(&"n")
	await _show("en", long_name)
	await _shot("id-long-name-1600x900-en", true)

	# 9-11. The same Q line at the three window sizes.
	for size in RESOLUTIONS:
		await _resize(size)
		await _show("zh-CN", _line(_longest_by(zh_lines, "q"), "q"))
		await _shot("id-q-%dx%d-full" % [size.x, size.y], false)

	# 12. The largest text size, at the smallest window.
	if settings != null:
		await _resize(RESOLUTIONS[0])
		settings.call("set_text_size", &"largest")
		await _frames(3)
		await _show("zh-CN", _line(_longest_by(zh_lines, "q"), "q"))
		await _shot("id-q-1280x720-largest", true)
		settings.call("reset_to_defaults")

	# 13-23. Unified scrolling narrative timeline visual acceptance scenarios.
	await _capture_stream_scenarios(zh_lines, en_lines, prose_zh, prose_en, settings)

	_panel.close()
	await _resize(STANDARD)
	_finish(_failures)


# --- content -----------------------------------------------------------------


## Every node of every conversation in a dialogue file, as `{speaker, text, choices}`.
func _lines(path: String) -> Array[Dictionary]:
	var result: Array[Dictionary] = []
	var file := FileAccess.open(path, FileAccess.READ)
	if file == null:
		_failures.append("Could not read %s." % path)
		return result
	var parsed: Variant = JSON.parse_string(file.get_as_text())
	if not (parsed is Dictionary):
		return result
	var conversations: Dictionary = (parsed as Dictionary).get("conversations", {})
	for conversation: Variant in conversations.values():
		for node: Variant in (conversation as Dictionary).get("nodes", []):
			var entry := node as Dictionary
			if entry == null or not entry.has("text"):
				continue
			var choices: Array = []
			for choice: Variant in entry.get("choices", []):
				choices.append({"text": String((choice as Dictionary).get("text", ""))})
			result.append({
				"speaker": String(entry.get("speaker", "")),
				"text": String(entry["text"]),
				"choices": choices,
			})
	return result


func _longest_by(lines: Array[Dictionary], speaker: String) -> String:
	var best := ""
	for entry in lines:
		if String(entry["speaker"]) == speaker and String(entry["text"]).length() > best.length():
			best = String(entry["text"])
	if best.is_empty():
		_failures.append("No line for '%s' in the shipped content." % speaker)
	return best


func _richest_choice(lines: Array[Dictionary]) -> Dictionary:
	var best: Dictionary = lines[0]
	for entry in lines:
		if (entry["choices"] as Array).size() > (best["choices"] as Array).size():
			best = entry
	return best


func _longest_text(path: String) -> String:
	var file := FileAccess.open(path, FileAccess.READ)
	if file == null:
		_failures.append("Could not read %s." % path)
		return ""
	var best := {"text": ""}
	_collect_longest(JSON.parse_string(file.get_as_text()), best)
	return String(best["text"])


func _collect_longest(node: Variant, best: Dictionary) -> void:
	if node is Dictionary:
		for key: Variant in (node as Dictionary).keys():
			var value: Variant = (node as Dictionary)[key]
			if String(key) == "text" and value is String \
					and String(value).length() > String(best["text"]).length():
				best["text"] = value
			else:
				_collect_longest(value, best)
	elif node is Array:
		for item: Variant in node:
			_collect_longest(item, best)


# --- stream visual acceptance -----------------------------------------------


func _capture_stream_scenarios(
	zh_lines: Array[Dictionary],
	en_lines: Array[Dictionary],
	prose_zh: String,
	prose_en: String,
	settings: Node
) -> void:
	var orig_stream := _dialogue.get_narrative_stream()
	var stream := NarrativeStream.new()
	_panel.bind_narrative_stream(stream)
	var view := _panel.get_stream_view()
	var q_zh := _lines_by(zh_lines, "q", 4)
	var p_zh := _lines_by(zh_lines, "protagonist", 3)
	var n_zh := _lines_by(zh_lines, "n", 2)
	var b_zh := _lines_by(zh_lines, "b", 1)
	var stu_zh := _lines_by(zh_lines, "student", 1)
	var q_en := _lines_by(en_lines, "q", 2)
	var p_en := _lines_by(en_lines, "protagonist", 1)
	var insp_zh := _inspection_entries("res://data/inspections/zh-CN/classroom.json")
	var voice_zh := _longest_text("res://data/dialogue/zh-CN/inner_voice.json")
	var voice_en := _longest_text("res://data/dialogue/en/inner_voice.json")

	await _resize(STANDARD)
	L10n.set_locale("zh-CN")
	var fixed_rects: Dictionary = {}

	# 0a-0b. First open with a single short line at 1600x900 and 1280x720 -> full fixed canvas.
	stream.clear()
	await _present_stream_line(stream, _line(q_zh[0], "q"))
	fixed_rects["open_1600"] = _panel.get_layout_report()["panel_rect"]
	await _shot("stream-open-short-1600x900-zh", false)
	await _resize(RESOLUTIONS[0])
	await _frames(4)
	await _shot("stream-open-short-1280x720-zh", false)
	await _resize(STANDARD)

	# 0c-0d. Progressive character reveal on the same long passage (early & mid frames).
	var saved_instant := _panel.instant_reveal
	var saved_cps := _panel.characters_per_second
	_panel.instant_reveal = false
	_panel.characters_per_second = 20.0
	stream.clear()
	var rev_line := _line(prose_zh, "q")
	var rev_entry := stream.append_from_line(rev_line)
	_panel.set_active_stream_entry(String(rev_entry.get("entry_id", "")))
	_panel.show_line(rev_line)
	var rev_body := _panel.get_body_label()
	var rev_total := rev_body.get_total_character_count() if rev_body != null else 0
	var early_goal := maxi(16, int(roundf(float(rev_total) * 0.25)))
	var waited_early := 0
	while rev_body != null and _panel.is_revealing() and rev_body.visible_characters < early_goal and waited_early < 180:
		await _frames(1)
		waited_early += 1
	var vis_early := rev_body.visible_characters if rev_body != null else 0
	if vis_early <= 0 or vis_early >= rev_total:
		_failures.append("stream-reveal-early did not show partial text (%d/%d)." % [vis_early, rev_total])
	print("REVEAL_CHECK early=%d/%d state=%d" % [vis_early, rev_total, _panel.get_reveal_state()])
	await _shot("stream-reveal-early-1600x900-zh", true)
	var mid_goal := mini(rev_total - 16, maxi(vis_early + 24, int(roundf(float(rev_total) * 0.65))))
	var waited_mid := 0
	while rev_body != null and _panel.is_revealing() and rev_body.visible_characters < mid_goal and waited_mid < 240:
		await _frames(1)
		waited_mid += 1
	var vis_mid := rev_body.visible_characters if rev_body != null else 0
	if vis_mid <= vis_early or vis_mid >= rev_total:
		_failures.append("stream-reveal-mid did not advance cleanly (%d -> %d / %d)." % [vis_early, vis_mid, rev_total])
	print("REVEAL_CHECK mid=%d/%d state=%d" % [vis_mid, rev_total, _panel.get_reveal_state()])
	await _shot("stream-reveal-mid-1600x900-zh", true)
	_panel.complete_reveal()
	_panel.instant_reveal = saved_instant
	_panel.characters_per_second = saved_cps
	await _frames(3)

	# 1. Consecutive Q lines -> single Q heading, outer-left portrait.
	stream.clear()
	for i in mini(3, q_zh.size()):
		await _present_stream_line(stream, _line(q_zh[i], "q"))
	fixed_rects["consecutive_1600"] = _panel.get_layout_report()["panel_rect"]
	await _shot("stream-q-consecutive-1600x900-zh", true)

	# 2. Alternating Q / protagonist spoken dialogue.
	stream.clear()
	await _present_stream_line(stream, _line(q_zh[0], "q"))
	await _present_stream_line(stream, _line(_spoken_sample(p_zh, "……这人是谁？我这是在哪儿？"), "protagonist"))
	await _present_stream_line(stream, _line(q_zh[mini(1, q_zh.size() - 1)], "q"))
	await _shot("stream-q-protagonist-turn-1600x900-zh", true)

	# 3. Consecutive narration + dialogue contrast at unified body_size.
	stream.clear()
	await _present_stream_line(stream, _line(prose_zh, "protagonist", PackedStringArray(["narration"])))
	await _present_stream_line(stream, _line(_spoken_sample(zh_lines_tagged(zh_lines, "narration"), prose_zh), ""))
	await _present_stream_line(stream, _line(q_zh[0], "q"))
	await _shot("stream-narration-contrast-1600x900-zh", true)

	# 4. Classroom desk/schoolbag/multi-round inspections -> zero ownership titles or "你".
	stream.clear()
	for item: Dictionary in insp_zh:
		var iline := _line(String(item["text"]), "protagonist")
		iline["inspection_id"] = String(item["id"])
		iline["title"] = String(item["title"])
		await _present_stream_line(stream, iline)
	if not insp_zh.is_empty():
		var rep: Dictionary = insp_zh[0]
		var rline := _line(String(rep.get("repeat_text", rep["text"])), "protagonist")
		rline["inspection_id"] = String(rep["id"])
		rline["variant"] = "repeat"
		rline["title"] = String(rep["title"])
		await _present_stream_line(stream, rline)
	await _shot("stream-classroom-inspections-1600x900-zh", true)

	# 5. Multi-speaker: Q -> anonymous student (no 同学 同学) -> b (no portrait) -> n (portrait).
	stream.clear()
	await _present_stream_line(stream, _line(q_zh[0], "q"))
	if not stu_zh.is_empty():
		await _present_stream_line(stream, _line(stu_zh[0], "student"))
	if not b_zh.is_empty():
		await _present_stream_line(stream, _line(b_zh[0], "b"))
	if not n_zh.is_empty():
		await _present_stream_line(stream, _line(n_zh[0], "n"))
	await _shot("stream-multi-speaker-1600x900-zh", true)

	# 6. All three visual categories together: narration, dialogue, inner voice.
	stream.clear()
	await _present_stream_line(stream, _line(prose_zh.substr(0, mini(60, prose_zh.length())), ""))
	await _present_stream_line(stream, _line(q_zh[0], "q"))
	var vline := _line(voice_zh.substr(0, mini(72, voice_zh.length())), "voice_scrutiny")
	vline["speaker_name"] = L10n.t("ability.scrutiny.name") if L10n.has_key("ability.scrutiny.name") else "细察"
	await _present_stream_line(stream, vline)
	await _shot("stream-inner-voice-1600x900-zh", true)

	# 7. Long multi-turn scroll resting naturally at bottom.
	stream.clear()
	for round_idx in 3:
		await _present_stream_line(stream, _line(prose_zh, ""))
		await _present_stream_line(stream, _line(q_zh[round_idx % q_zh.size()], "q"))
		if not n_zh.is_empty():
			await _present_stream_line(stream, _line(n_zh[0], "n"))
	await _frames(4)
	fixed_rects["long_1600"] = _panel.get_layout_report()["panel_rect"]
	await _shot("stream-long-scroll-1600x900-zh", true)

	# 8. Player scrolled up into history + new entry arrives -> unread pill visible.
	view.scroll_up_for_test(0)
	await _frames(3)
	await _present_stream_line(stream, _line(q_zh[mini(2, q_zh.size() - 1)], "q"))
	await _frames(4)
	await _shot("stream-scrolled-history-1600x900-zh", true)
	view.jump_to_bottom()
	view.finish_animations()
	await _frames(4)
	await _shot("stream-return-bottom-1600x900-zh", true)

	# 9. Active timeline + choices pinned cleanly below stream.
	stream.clear()
	await _present_stream_line(stream, _line(prose_zh.substr(0, mini(56, prose_zh.length())), ""))
	var choice_node := _richest_choice(zh_lines)
	await _present_stream_line(stream, _line(String(choice_node["text"]), String(choice_node["speaker"])))
	_panel.set_choices(choice_node["choices"])
	await _frames(6)
	fixed_rects["choices_1600"] = _panel.get_layout_report()["panel_rect"]
	await _shot("stream-choices-1600x900-zh", true)
	_panel.set_choices([])

	var ref_rect: Rect2 = fixed_rects["open_1600"]
	for key: String in fixed_rects.keys():
		var rect: Rect2 = fixed_rects[key]
		if rect.position.distance_to(ref_rect.position) > 0.5 or rect.size.distance_to(ref_rect.size) > 0.5:
			_failures.append("Fixed canvas rect drifted on %s: %s vs open %s." % [key, rect, ref_rect])
	print("FIXED_CANVAS_CHECK open=%s long=%s choices=%s" % [ref_rect, fixed_rects["long_1600"], fixed_rects["choices_1600"]])

	# 10. English multi-category timeline at 1280x720.
	await _resize(RESOLUTIONS[0])
	L10n.set_locale("en")
	stream.clear()
	await _present_stream_line(stream, _line(prose_en.substr(0, mini(140, prose_en.length())), ""))
	if not q_en.is_empty():
		await _present_stream_line(stream, _line(q_en[0], "q"))
	if not p_en.is_empty():
		await _present_stream_line(stream, _line(p_en[0], "protagonist"))
	var vline_en := _line(voice_en.substr(0, mini(120, voice_en.length())), "voice_scrutiny")
	vline_en["speaker_name"] = "SCRUTINY"
	await _present_stream_line(stream, vline_en)
	await _shot("stream-en-1280x720", false)

	# 11. Largest text size at 1280x720 (zh-CN).
	if settings != null:
		L10n.set_locale("zh-CN")
		settings.call("set_text_size", &"largest")
		await _frames(3)
		stream.clear()
		await _present_stream_line(stream, _line(prose_zh.substr(0, mini(42, prose_zh.length())), ""))
		await _present_stream_line(stream, _line(q_zh[0], "q"))
		await _shot("stream-largest-1280x720-zh", false)
		settings.call("reset_to_defaults")
		await _frames(3)
	stream.clear()
	_panel.set_active_stream_entry("")
	_panel.bind_narrative_stream(orig_stream)


func _present_stream_line(stream: NarrativeStream, line: Dictionary) -> void:
	var entry := stream.append_from_line(line)
	_panel.set_active_stream_entry(String(entry.get("entry_id", "")))
	_panel.show_line(line)
	_panel.complete_reveal()
	await _frames(4)


func _lines_by(lines: Array[Dictionary], speaker: String, limit: int) -> Array[String]:
	var out: Array[String] = []
	for entry in lines:
		var text := String(entry["text"]).strip_edges()
		if String(entry["speaker"]) == speaker and text.length() >= 8 and not text.begins_with("（") and not text.begins_with("("):
			out.append(text)
			if out.size() >= limit:
				break
	return out


func zh_lines_tagged(lines: Array[Dictionary], _tag: String) -> Array[String]:
	var out: Array[String] = []
	for entry in lines:
		var text := String(entry["text"]).strip_edges()
		if String(entry["speaker"]) == "protagonist" and (text.begins_with("（") or text.begins_with("(")):
			out.append(text)
	return out


func _spoken_sample(items: Array[String], fallback: String) -> String:
	return items[0] if not items.is_empty() else fallback


func _inspection_entries(path: String) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	var file := FileAccess.open(path, FileAccess.READ)
	if file == null:
		return out
	var parsed: Variant = JSON.parse_string(file.get_as_text())
	if not (parsed is Dictionary):
		return out
	var dict := parsed as Dictionary
	for key in ["desk", "schoolbag", "set_square", "timetable"]:
		for item_key: Variant in dict.keys():
			if key in String(item_key) and dict[item_key] is Dictionary:
				var item := dict[item_key] as Dictionary
				out.append({
					"id": String(item_key),
					"title": String(item.get("title", "")),
					"text": String(item.get("text", "")),
					"repeat_text": String(item.get("repeat_text", item.get("text", ""))),
				})
				break
		if out.size() >= 3:
			break
	return out


func _line(text: String, speaker_id: String, tags: PackedStringArray = PackedStringArray()) -> Dictionary:
	var profile := CharacterDirectory.load_cached().get_profile(StringName(speaker_id))
	var accent := profile.accent_color if profile != null else Color(0.776, 0.733, 0.643, 1.0)
	return {
		"conversation_id": &"identity_capture",
		"node_id": &"capture",
		"speaker_id": StringName(speaker_id),
		"speaker_name": profile.display_name if profile != null else "",
		"speaker_role": "",
		"accent_color": accent,
		"title": "",
		"text": text,
		"subjective": false,
		"tags": tags,
	}


# --- helpers -----------------------------------------------------------------


func _show(locale: String, line: Dictionary, choices: Array = []) -> void:
	if _dialogue.is_busy():
		await _settle(30.0)
	L10n.set_locale(locale)
	_panel.show_line(line)
	_panel.complete_reveal()
	if not choices.is_empty():
		_panel.set_choices(choices)
	await _frames(6)


func _shot(name: String, crop_to_band: bool) -> void:
	await RenderingServer.frame_post_draw
	var image := root.get_texture().get_image()
	if image == null or image.is_empty():
		_failures.append("The %s frame came back empty." % name)
		return
	var error := image.save_png("%s/%s.png" % [OUT_DIR, name])
	if error != OK:
		_failures.append("Could not write %s.png (error %d)." % [name, error])
		return
	var small := image.duplicate() as Image
	small.convert(Image.FORMAT_RGB8)
	var width := FULL_WIDTH
	if crop_to_band:
		small = small.get_region(_band_region(image.get_size()))
		width = CROP_WIDTH
	var ratio := float(small.get_height()) / maxf(float(small.get_width()), 1.0)
	var height := maxi(roundi(ratio * width), 1)
	small.resize(width, height, Image.INTERPOLATE_LANCZOS)
	small.save_jpg("%s/%s.jpg" % [OUT_DIR, name], JPEG_QUALITY)
	_shots.append(name)
	var portrait := _panel.get_portrait_report()
	var layout := _panel.get_layout_report()
	print(
		"SHOT %s  %dx%d  portrait=%s %s  band %s  scrolling=%s"
		% [
			name,
			image.get_width(),
			image.get_height(),
			portrait["status"],
			portrait["rect"],
			layout["panel_rect"],
			str(layout["body_scrolling"]),
		]
	)


## The band, its wash and the portrait, with a margin of the scene around them.
func _band_region(frame_size: Vector2i) -> Rect2i:
	var band: Rect2 = _panel.get_layout_report()["panel_rect"]
	var wash := (_panel.get_node("Wash") as Control).get_global_rect()
	var area := band.merge(wash)
	var portrait := _panel.get_portrait_report()
	if bool(portrait["visible"]):
		area = area.merge(portrait["rect"])
	area = area.grow(28.0)
	var region := Rect2i(Vector2i(area.position.floor()), Vector2i(area.size.ceil()))
	return region.intersection(Rect2i(Vector2i.ZERO, frame_size))


func _frames(count: int) -> void:
	for index in count:
		await process_frame


func _resize(size: Vector2i) -> void:
	DisplayServer.window_set_size(size)
	root.size = size
	await _frames(6)


func _wait_for_line(timeout_seconds: float) -> bool:
	var started := Time.get_ticks_msec()
	while Time.get_ticks_msec() - started < int(timeout_seconds * 1000.0):
		if _dialogue.is_busy():
			return true
		await _frames(1)
	return false


func _settle(timeout_seconds: float) -> bool:
	var started := Time.get_ticks_msec()
	while Time.get_ticks_msec() - started < int(timeout_seconds * 1000.0):
		if not _dialogue.is_busy():
			return true
		if _dialogue.has_pending_choices():
			_dialogue.select_choice(0)
		else:
			_dialogue.advance_presentation()
		await _frames(1)
	return false


func _finish(failures: Array) -> void:
	var file := FileAccess.open(LOG_PATH, FileAccess.WRITE)
	if file != null:
		for name in _shots:
			file.store_line("SHOT: %s" % name)
		for failure in failures:
			file.store_line("FAILURE: %s" % failure)
		file.store_line("RESULT: %d identity frames captured." % _shots.size())
		file.close()
	if failures.is_empty() and not _shots.is_empty():
		print("PASS: captured %d identity frames." % _shots.size())
		quit(0)
		return
	for failure in failures:
		printerr("FAILURE: %s" % failure)
	quit(1)
