extends SceneTree
## The optional 2D dialogue portrait, as a contract and for the three that ship.
##
## Three portraits are approved (owner, 2026-11-12): the protagonist, Q and N, in
## `assets/ui/portraits/`. The contract cases below still use textures generated in code
## for the length of the test, so they do not depend on the art; the shipped portraits are
## checked on their own (5). What is checked is the promise the panel and the profile make
## about portraits:
##
## 1. Every shipped `CharacterProfile` still loads. Exactly the approved speakers ask for
##    a portrait, from the approved file, with a crop that frames the face; every other
##    profile (B, the inner voice) reads as "no portrait".
## 2. No portrait means no change. A line shown without a portrait has exactly the
##    rects it had before portraits existed (band, body, name, hint, options), and
##    showing a portrait in between leaves nothing behind.
## 3. With a portrait, at 1280x720, 1600x900 and 1920x1080 and in English and
##    Chinese, with a long paragraph, short and long names and 0 / 1 / 2 / 4 options,
##    the portrait is the identity block of #167: it leads the name row on the text
##    column, stands on the name row's bottom, reaches the band's top edge without leaving
##    the wash, sits right beside the name, and is small (a fraction of the old 72%-high
##    figure). It overlaps none of the name, role, source label, title, body, options or
##    hint, is not stretched and never takes a click. The band, the body, the hint and
##    the options keep exactly the rects they have without a portrait, and the type size.
## 4. A portrait that cannot be used (bad path, missing file, not a texture, no
##    pixels, absurd proportions, a crop that leaves nothing) is reported with a status
##    and a message naming the character, and the line is laid out exactly as if the
##    speaker had no portrait.
## 5. The shipped portraits, through the real character directory: at all three sizes
##    and in both languages each one is drawn beside the name, face-cropped by its
##    profile and unstretched, clear of every word and option, without moving the band
##    or the body; and the sentence, the name and the options are set in the dialogue
##    serif.
## 6. A change of speaker changes the portrait in the same frame as the name, and a line
##    with no portrait (B, narration) has no slot: the name starts on the text column.

const Harness = preload("res://tests/test_harness.gd")

const RESOLUTIONS: Array[Vector2i] = [Vector2i(1280, 720), Vector2i(1600, 900), Vector2i(1920, 1080)]
const LOCALES: Array[String] = ["en", "zh-CN"]
const CHOICE_COUNTS: Array[int] = [0, 1, 2, 4]
const PROBE_ID := &"portrait_probe"
const LONG_NAME_ZH := "名字非常非常长的一个人物名称"
const LONG_NAME_EN := "A Speaker Whose Name Is Far Too Long For The Name Row"
const TOLERANCE := 0.5
## A speaker that has no portrait and a profile in the directory, for the plain lines.
const PLAIN_ID := &"unlisted_speaker"
const PLAIN_NAME := "Speaker"
## The approved portraits, by speaker. Anything else asking for one is a mistake.
const APPROVED_PORTRAITS: Dictionary = {
	&"protagonist": "res://assets/ui/portraits/protagonist.webp",
	&"q": "res://assets/ui/portraits/q.webp",
	&"n": "res://assets/ui/portraits/n.webp",
	&"b": "res://assets/ui/portraits/b.webp",
	&"roof_collector": "res://assets/ui/portraits/roof_collector.webp",
	&"student": "res://assets/ui/portraits/student.webp",
}
const DIALOGUE_FONT_PATH := "res://assets/fonts/NotoSerifSC-Regular.otf"
## The shipped portraits are cut to this height by tools/prepare_portraits.py.
const SHIPPED_PORTRAIT_HEIGHT := 1100.0

var _failures: Array[String] = []
var _panel: DialoguePanel = null
var _samples: Dictionary = {}
## A tall figure-shaped texture (aspect 0.6) and a wide one (aspect 1.6) that has to be
## scaled down to respect the width cap. Both are plain generated pixels.
var _tall_texture: Texture2D = null
var _wide_texture: Texture2D = null
var _advance_count: int = 0
var _checked_cases: int = 0


func _initialize() -> void:
	Harness.arm_watchdog(self, 420.0, "dialogue_portrait_contract_test.gd")
	call_deferred("_run")


func _run() -> void:
	Harness.ensure_state_autoloads(self)
	Harness.ensure_autoload(self, "Loc", "res://scripts/i18n/loc.gd")
	L10n.load_tables()
	if not L10n.errors().is_empty():
		_failures.append("Locale tables reported errors: %s" % " | ".join(L10n.errors()))
	L10n.set_locale("en")
	CharacterDirectory.reset_cache_for_tests()

	_check_shipped_profiles()
	_check_profile_resolution()

	_tall_texture = _fixture(600, 1000)
	_wide_texture = _fixture(1200, 750)

	var packed: PackedScene = load("res://scenes/ui/dialogue_panel.tscn")
	if packed == null:
		Harness.finish(self, ["dialogue_panel.tscn could not be loaded."], "")
		return
	_panel = packed.instantiate()
	root.add_child(_panel)
	_panel.advance_requested.connect(func() -> void: _advance_count += 1)
	await process_frame
	await process_frame
	_check_scene_contract()

	_samples = {
		"en": _longest_text("res://data/inspections/en/classroom.json"),
		"zh-CN": _longest_text("res://data/inspections/zh-CN/classroom.json"),
	}
	if String(_samples["en"]).length() < 120 or String(_samples["zh-CN"]).length() < 40:
		_failures.append(
			"The content files did not yield usable sample text (en %d, zh-CN %d)."
			% [String(_samples["en"]).length(), String(_samples["zh-CN"]).length()]
		)
		Harness.finish(self, _failures, "")
		return

	for size in RESOLUTIONS:
		await _resize(size)
		for locale in LOCALES:
			L10n.set_locale(locale)
			for index in CHOICE_COUNTS.size():
				await _run_layout_case(size, locale, CHOICE_COUNTS[index], index % 2 == 1)

	await _resize(RESOLUTIONS[0])
	L10n.set_locale("en")
	await _run_failure_cases()
	await _run_edge_cases()
	await _run_click_case()
	await _run_shipped_portraits()
	await _run_speaker_switch_case()

	_panel.close()
	await process_frame
	root.size = Vector2i(1600, 900)
	print("portrait contract: %d layout comparisons checked" % _checked_cases)
	Harness.finish(
		self,
		_failures,
		"optional dialogue portraits leave the text layout untouched when absent; when present they "
		+ "lead the name row as a small identity portrait beside the name at 1280x720, 1600x900 "
		+ "and 1920x1080 in en and zh-CN, without moving the band, the body or the options; they "
		+ "fail visibly but harmlessly when unusable, follow a change of speaker in the same "
		+ "frame, and the three approved portraits ship face-cropped that way."
	)


# --- Profiles -----------------------------------------------------------------


## Every profile in data/characters loads as before; exactly the approved ones request a
## portrait, and they resolve.
func _check_shipped_profiles() -> void:
	var files := DirAccess.get_files_at("res://data/characters")
	var seen := 0
	for file_name in files:
		if not file_name.ends_with(".tres"):
			continue
		var path := "res://data/characters/%s" % file_name
		var resource: Resource = ResourceLoader.load(path)
		if not (resource is CharacterProfile):
			_failures.append("%s no longer loads as a CharacterProfile." % path)
			continue
		seen += 1
		var profile: CharacterProfile = resource
		if String(profile.character_id).is_empty():
			_failures.append("%s lost its character_id." % path)
		if APPROVED_PORTRAITS.has(profile.character_id):
			_check_approved_profile(path, profile)
			continue
		if profile.has_portrait() or profile.portrait != null or not profile.portrait_path.is_empty():
			_failures.append(
				"%s asks for a portrait; only %s have one approved." % [path, APPROVED_PORTRAITS.keys()]
			)
		if profile.portrait_side != CharacterProfile.PortraitSide.LEFT \
				or not is_equal_approx(profile.portrait_height_ratio, 0.72) \
				or profile.portrait_crop != Rect2(0.0, 0.0, 1.0, 1.0):
			_failures.append("%s does not read the default portrait composition." % path)
		var resolved := profile.resolve_portrait()
		if String(resolved["status"]) != "none" or resolved["texture"] != null:
			_failures.append("%s resolves a portrait: %s." % [path, resolved])
	if seen < 5:
		_failures.append("Only %d character profiles were found in data/characters." % seen)

	var directory := CharacterDirectory.load_cached()
	if not directory.errors.is_empty():
		_failures.append("CharacterDirectory reported errors: %s" % " | ".join(directory.errors))
	for character_id in directory.get_ids():
		var profile := directory.get_profile(character_id)
		if profile == null:
			_failures.append("Directory profile '%s' is missing." % character_id)
		elif profile.has_portrait() != APPROVED_PORTRAITS.has(character_id):
			_failures.append(
				"Directory profile '%s' has_portrait() is %s, expected %s."
				% [character_id, profile.has_portrait(), APPROVED_PORTRAITS.has(character_id)]
			)
	for character_id: StringName in APPROVED_PORTRAITS.keys():
		if directory.get_profile(character_id) == null:
			_failures.append("The approved portrait speaker '%s' has no profile." % character_id)


## An approved portrait: the approved file, and a crop that frames the face for the small
## identity portrait (#167). The file itself is not touched: the shipped picture is cut
## once, in tools/prepare_portraits.py, and the profile only chooses what part of it to
## show beside the name. The fields the panel no longer reads keep their defaults.
func _check_approved_profile(path: String, profile: CharacterProfile) -> void:
	var expected := String(APPROVED_PORTRAITS[profile.character_id])
	if profile.portrait != null or profile.portrait_path != expected:
		_failures.append("%s points at '%s', expected '%s'." % [path, profile.portrait_path, expected])
	if profile.portrait_side != CharacterProfile.PortraitSide.LEFT \
			or not is_equal_approx(profile.portrait_height_ratio, 0.72):
		_failures.append("%s: still sets the side or height of the old full-height figure." % path)
	var crop := profile.portrait_crop
	var unit := Rect2(0.0, 0.0, 1.0, 1.0)
	if crop == unit or not unit.encloses(crop) or crop.get_area() > 0.6:
		_failures.append("%s: portrait_crop %s does not frame the face." % [path, crop])
	var resolved := profile.resolve_portrait()
	if String(resolved["status"]) != "ok" or resolved["texture"] == null:
		_failures.append("%s: the approved portrait does not resolve: %s." % [path, resolved])
		return
	var source_size: Vector2 = resolved["source_size"]
	if not is_equal_approx(source_size.y, SHIPPED_PORTRAIT_HEIGHT) or source_size.x < 400.0:
		_failures.append(
			"%s: the portrait is %s; tools/prepare_portraits.py cuts them %.0f px high."
			% [path, source_size, SHIPPED_PORTRAIT_HEIGHT]
		)
	# A head and shoulders, upright: not a strip of the figure and not a landscape.
	var aspect := float(resolved["aspect"])
	if aspect < 0.6 or aspect > 1.0:
		_failures.append("%s: the face crop is drawn at aspect %.2f." % [path, aspect])


## `resolve_portrait()` on its own, without the panel.
func _check_profile_resolution() -> void:
	var tall := _fixture(600, 1000)
	var profile := _profile(tall, CharacterProfile.PortraitSide.LEFT)
	var resolved := profile.resolve_portrait()
	if String(resolved["status"]) != "ok" or resolved["texture"] != tall:
		_failures.append("An uncropped valid portrait did not resolve to itself: %s." % resolved)

	profile.portrait_crop = Rect2(0.25, 0.0, 0.5, 1.0)
	resolved = profile.resolve_portrait()
	var cropped: Texture2D = resolved["texture"]
	if String(resolved["status"]) != "ok" or cropped == null \
			or not cropped.get_size().is_equal_approx(Vector2(300.0, 1000.0)):
		_failures.append("A half-width crop did not produce a 300x1000 texture: %s." % resolved)

	profile.portrait_height_ratio = 5.0
	if not is_equal_approx(profile.get_portrait_height_ratio(), CharacterProfile.PORTRAIT_MAX_HEIGHT_RATIO):
		_failures.append("An out-of-range height ratio was not clamped.")
	profile.portrait_height_ratio = -1.0
	if not is_equal_approx(profile.get_portrait_height_ratio(), CharacterProfile.PORTRAIT_MIN_HEIGHT_RATIO):
		_failures.append("A negative height ratio was not clamped.")

	# The embedded texture wins over the path, so a stale path cannot hide a set texture.
	var both := _profile(tall, CharacterProfile.PortraitSide.LEFT)
	both.portrait_path = "res://does/not/exist.png"
	if String(both.resolve_portrait()["status"]) != "ok":
		_failures.append("portrait_path overrode a set portrait texture.")

	var empty := CharacterProfile.new()
	empty.character_id = PROBE_ID
	if empty.has_portrait() or String(empty.resolve_portrait()["status"]) != "none":
		_failures.append("A fresh CharacterProfile claims a portrait.")


# --- Panel layout -----------------------------------------------------------


## The node is part of the scene, drawn over the band's ink (it is part of the identity
## block, not a figure behind the band), with a slot in the name row, and neither takes
## the mouse.
func _check_scene_contract() -> void:
	var portrait := _panel.get_node_or_null("Portrait") as TextureRect
	var frame := _panel.get_node_or_null("Frame") as Control
	var wash := _panel.get_node_or_null("Wash") as Control
	var slot := _panel.get_node_or_null("Frame/Content/HeaderRow/PortraitSlot") as Control
	var speaker := _panel.get_node_or_null("Frame/Content/HeaderRow/SpeakerLabel") as Control
	if portrait == null or frame == null or wash == null or slot == null or speaker == null:
		_failures.append("The dialogue panel has no Portrait / Frame / Wash / PortraitSlot node.")
		return
	if portrait.get_index() < wash.get_index() or portrait.get_index() < frame.get_index():
		_failures.append("The portrait is drawn under the band's ink instead of over it.")
	if slot.get_index() > speaker.get_index():
		_failures.append("The portrait slot does not lead the name row.")
	if slot.visible or slot.mouse_filter != Control.MOUSE_FILTER_IGNORE:
		_failures.append("The portrait slot is shown before any line, or takes the mouse.")
	if portrait.mouse_filter != Control.MOUSE_FILTER_IGNORE:
		_failures.append("The portrait node takes the mouse.")
	if portrait.visible:
		_failures.append("The portrait is visible before any line is shown.")
	if portrait.texture != null:
		_failures.append("The scene ships a portrait texture.")
	if not (portrait.material is ShaderMaterial):
		_failures.append("The portrait has lost its edge-fade material.")
	if portrait.texture_filter != CanvasItem.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS:
		_failures.append("The portrait is not filtered with mipmaps; downscaled paint would shimmer.")
	var report := _panel.get_portrait_report()
	if String(report["status"]) != "none" or bool(report["visible"]):
		_failures.append("A fresh panel reports a portrait: %s." % report)


func _run_layout_case(size: Vector2i, locale: String, choice_count: int, long_name: bool) -> void:
	var zh := locale == "zh-CN"
	var prose := String(_samples[locale])
	var speaker_id := PROBE_ID if long_name else PLAIN_ID
	var speaker_name := (LONG_NAME_ZH if zh else LONG_NAME_EN) if long_name else PLAIN_NAME
	var label := "%dx%d %s %s name, %d option(s)" % [
		size.x, size.y, locale, "long" if long_name else "short", choice_count
	]
	var choices: Array = []
	for index in choice_count:
		var text := prose.substr(0, mini(38 if zh else 64, prose.length()))
		choices.append({"text": ("%s（%d）" if zh else "%s (%d)") % [text, index + 1]})

	var plain := _line(prose, speaker_id, speaker_name)
	await _show(plain, choices)
	var baseline := _snapshot()
	_check_no_portrait("%s, before" % label)
	_check_baseline_geometry(label, size, baseline)

	for side in [CharacterProfile.PortraitSide.LEFT, CharacterProfile.PortraitSide.RIGHT]:
		var side_label := "%s, %s portrait" % [
			label, "right" if side == CharacterProfile.PortraitSide.RIGHT else "left"
		]
		var with_portrait := _line(prose, speaker_id, speaker_name)
		with_portrait["portrait_profile"] = _profile(_tall_texture, side)
		await _show(with_portrait, choices)
		_check_portrait_layout(side_label, size, baseline, _tall_texture.get_size().aspect())

	await _show(plain, choices)
	_check_no_portrait("%s, after" % label)
	_compare(label + ", shown again without a portrait", baseline, _snapshot())
	_checked_cases += 1


## A portrait that cannot be used changes nothing but the report.
func _run_failure_cases() -> void:
	var prose := String(_samples["en"])
	var plain := _line(prose, PROBE_ID, "Probe")
	await _show(plain, [])
	var baseline := _snapshot()

	var cases: Array[Dictionary] = []
	var invalid := _profile(null, CharacterProfile.PortraitSide.LEFT)
	invalid.portrait_path = "portraits/probe.png"
	cases.append({"name": "relative path", "profile": invalid, "status": "invalid_path"})
	var missing := _profile(null, CharacterProfile.PortraitSide.LEFT)
	missing.portrait_path = "res://art/portraits/portrait_probe_missing.png"
	cases.append({"name": "missing file", "profile": missing, "status": "missing"})
	var not_texture := _profile(null, CharacterProfile.PortraitSide.LEFT)
	not_texture.portrait_path = "res://data/characters/q.tres"
	cases.append({"name": "not a texture", "profile": not_texture, "status": "not_texture"})
	cases.append({
		"name": "no portrait at all",
		"profile": _profile(null, CharacterProfile.PortraitSide.LEFT),
		"status": "none",
	})
	cases.append({
		"name": "0x0 texture",
		"profile": _profile(ImageTexture.new(), CharacterProfile.PortraitSide.LEFT),
		"status": "empty_size",
	})
	cases.append({
		"name": "50:1 strip",
		"profile": _profile(_fixture(400, 8), CharacterProfile.PortraitSide.LEFT),
		"status": "bad_aspect",
	})
	cases.append({
		"name": "1:50 sliver",
		"profile": _profile(_fixture(8, 400), CharacterProfile.PortraitSide.RIGHT),
		"status": "bad_aspect",
	})
	var bad_crop := _profile(_tall_texture, CharacterProfile.PortraitSide.LEFT)
	bad_crop.portrait_crop = Rect2(2.0, 2.0, 1.0, 1.0)
	cases.append({"name": "crop outside the image", "profile": bad_crop, "status": "bad_crop"})

	for entry in cases:
		var label := "failure path '%s'" % String(entry["name"])
		var line := _line(prose, PROBE_ID, "Probe")
		line["portrait_profile"] = entry["profile"]
		await _show(line, [])
		var report := _panel.get_portrait_report()
		var expected := String(entry["status"])
		if String(report["status"]) != expected:
			_failures.append("%s: status %s, expected %s." % [label, report["status"], expected])
		if bool(report["visible"]):
			_failures.append("%s: a portrait is drawn." % label)
		if expected != "none":
			var message := String(report["message"])
			if message.is_empty() or not message.contains(String(PROBE_ID)):
				_failures.append("%s: the message does not name the character: '%s'." % [label, message])
		if not _panel.visible or _panel.get_body_text() != prose:
			_failures.append("%s: the line itself was not shown." % label)
		_compare(label, baseline, _snapshot())


## Proportions and settings that are legal but have to be adapted, not refused.
func _run_edge_cases() -> void:
	var size := RESOLUTIONS[0]
	var prose := String(_samples["zh-CN"])
	L10n.set_locale("zh-CN")
	var plain := _line(prose, PLAIN_ID, PLAIN_NAME)
	await _show(plain, [])
	var baseline := _snapshot()

	# A landscape portrait is capped at its share of the text column and scaled as a whole.
	var wide := _line(prose, PLAIN_ID, PLAIN_NAME)
	wide["portrait_profile"] = _profile(_wide_texture, CharacterProfile.PortraitSide.LEFT)
	await _show(wide, [])
	_check_portrait_layout("wide portrait", size, baseline, _wide_texture.get_size().aspect())
	var rect: Rect2 = _panel.get_portrait_report()["rect"]
	if rect.size.x > _column_width() * _panel.portrait_max_column_ratio + TOLERANCE:
		_failures.append("wide portrait: %.0f px wide, over the width cap." % rect.size.x)

	# The old height ratio is no longer read: a hand-edited value changes nothing.
	var tall_profile := _profile(_tall_texture, CharacterProfile.PortraitSide.RIGHT)
	tall_profile.portrait_height_ratio = 4.0
	var tall := _line(prose, PLAIN_ID, PLAIN_NAME)
	tall["portrait_profile"] = tall_profile
	await _show(tall, [])
	_check_portrait_layout("height ratio 4.0", size, baseline, _tall_texture.get_size().aspect())

	# A crop frames part of the figure; the drawn aspect follows the crop.
	var crop_profile := _profile(_tall_texture, CharacterProfile.PortraitSide.LEFT)
	crop_profile.portrait_crop = Rect2(0.2, 0.0, 0.6, 0.8)
	var cropped := _line(prose, PLAIN_ID, PLAIN_NAME)
	cropped["portrait_profile"] = crop_profile
	await _show(cropped, [])
	_check_portrait_layout("cropped portrait", size, baseline, (600.0 * 0.6) / (1000.0 * 0.8))

	# Less room than the portrait needs: it steps aside (status "no_room") and the name row
	# is exactly what it is without one - no empty slot is left behind.
	var min_width := _panel.portrait_min_width
	_panel.portrait_min_width = 100000.0
	var crowded := _line(prose, PLAIN_ID, PLAIN_NAME)
	crowded["portrait_profile"] = _profile(_tall_texture, CharacterProfile.PortraitSide.LEFT)
	await _show(crowded, [])
	var crowded_report := _panel.get_portrait_report()
	if String(crowded_report["status"]) != "no_room" or bool(crowded_report["visible"]):
		_failures.append("no room: the portrait was not stepped aside (%s)." % crowded_report)
	if (_panel.get_node("Frame/Content/HeaderRow/PortraitSlot") as Control).visible:
		_failures.append("no room: the name row kept an empty portrait slot.")
	_compare("no room", baseline, _snapshot())
	_panel.portrait_min_width = min_width

	# A narrow viewport: the band keeps its minimum width, and the portrait either fits
	# beside the name or steps aside; it never squeezes the text.
	await _resize(Vector2i(760, 720))
	var narrow := _line(prose, PLAIN_ID, PLAIN_NAME)
	narrow["portrait_profile"] = _profile(_tall_texture, CharacterProfile.PortraitSide.LEFT)
	await _show(narrow, [])
	var report := _panel.get_portrait_report()
	var panel_rect: Rect2 = _panel.get_layout_report()["panel_rect"]
	if panel_rect.size.x < _panel.band_min_width - TOLERANCE or panel_rect.end.x > 760.0 + TOLERANCE:
		_failures.append("760x720: the band was squeezed or pushed off screen (%s)." % panel_rect)
	if bool(report["visible"]):
		var portrait_rect: Rect2 = report["rect"]
		_check_clear_of_text("760x720", portrait_rect)
		if absf(portrait_rect.size.x / portrait_rect.size.y - _tall_texture.get_size().aspect()) > 0.01:
			_failures.append("760x720: the portrait was stretched to %s." % portrait_rect)
	elif String(report["status"]) != "no_room":
		_failures.append("760x720: the portrait vanished with status %s." % report["status"])
	await _resize(size)
	L10n.set_locale("en")


## The portrait never takes a click. It sits in the band, so a click on it is a click on
## the band and continues once; the part that rises above the band into the wash is
## outside the band, so a click there does nothing at all.
func _run_click_case() -> void:
	var prose := String(_samples["en"])
	var line := _line(prose, PLAIN_ID, PLAIN_NAME)
	line["portrait_profile"] = _profile(_tall_texture, CharacterProfile.PortraitSide.LEFT)
	await _show(line, [])
	var report := _panel.get_portrait_report()
	if not bool(report["visible"]):
		_failures.append("click case: no portrait to click.")
		return
	if int(report["mouse_filter"]) != Control.MOUSE_FILTER_IGNORE:
		_failures.append("click case: the portrait takes the mouse.")
	var portrait_rect: Rect2 = report["rect"]
	var band: Rect2 = _panel.get_layout_report()["panel_rect"]
	var inside := Vector2(portrait_rect.get_center().x, portrait_rect.end.y - 4.0)
	if not band.has_point(inside):
		_failures.append("click case: the portrait's foot %s is not inside the band %s." % [inside, band])
		return
	_advance_count = 0
	await _click_at(inside)
	var hovered := root.gui_get_hovered_control()
	if hovered != null and (hovered.name == "Portrait" or hovered.name == "PortraitSlot"):
		_failures.append("click case: the portrait is the hovered control.")
	if _advance_count != 1:
		_failures.append(
			"click case: clicking the portrait in the band advanced %d time(s), expected 1."
			% _advance_count
		)
	# Back to a line that has not been continued, then the part above the band, if any.
	await _show(line, [])
	portrait_rect = _panel.get_portrait_report()["rect"]
	band = _panel.get_layout_report()["panel_rect"]
	if portrait_rect.position.y < band.position.y - 4.0:
		var above := Vector2(portrait_rect.get_center().x, portrait_rect.position.y + 2.0)
		_advance_count = 0
		await _click_at(above)
		if _advance_count != 0:
			_failures.append("click case: a click above the band, on the portrait, advanced.")
	var body := _panel.get_body_label()
	_advance_count = 0
	await _click_at(body.get_global_rect().get_center())
	if _advance_count != 1:
		_failures.append(
			"click case: clicking the band with a portrait up advanced %d time(s), expected 1."
			% _advance_count
		)


## The approved portraits, as the game shows them: the profile comes from the character
## directory by speaker id, exactly as a line from the dialogue runtime would find it.
func _run_shipped_portraits() -> void:
	for size in RESOLUTIONS:
		await _resize(size)
		for locale in LOCALES:
			L10n.set_locale(locale)
			var zh := locale == "zh-CN"
			var prose := String(_samples[locale])
			for choice_count: int in [0, 4]:
				var choices: Array = []
				for index in choice_count:
					var text := prose.substr(0, mini(38 if zh else 64, prose.length()))
					choices.append({"text": ("%s（%d）" if zh else "%s (%d)") % [text, index + 1]})
				await _show(_line(prose, PLAIN_ID, PLAIN_NAME), choices)
				var baseline := _snapshot()
				for speaker_id: StringName in APPROVED_PORTRAITS.keys():
					var label := "shipped %s portrait, %dx%d %s, %d option(s)" % [
						String(speaker_id), size.x, size.y, locale, choice_count
					]
					await _show(_line(prose, speaker_id, String(speaker_id).to_upper()), choices)
					_check_shipped_portrait(label, size, baseline, speaker_id)
	await _resize(RESOLUTIONS[0])
	L10n.set_locale("en")


func _check_shipped_portrait(
	label: String, size: Vector2i, baseline: Dictionary, speaker_id: StringName
) -> void:
	var report := _panel.get_portrait_report()
	var texture := (_panel.get_node("Portrait") as TextureRect).texture
	if texture == null:
		_failures.append("%s: no texture is drawn (%s)." % [label, report])
		return
	_check_portrait_layout(label, size, baseline, texture.get_size().aspect())
	# The face crop from the profile is what is drawn, not the whole painting.
	var profile := CharacterDirectory.load_cached().get_profile(speaker_id)
	var atlas := texture as AtlasTexture
	if profile == null or atlas == null or not atlas.region.is_equal_approx(
		Rect2(profile.portrait_crop.position * atlas.atlas.get_size(),
			profile.portrait_crop.size * atlas.atlas.get_size())
	):
		_failures.append("%s: the profile's face crop is not what is drawn." % label)
	if String(report["side"]) != "left" or String(report["speaker_id"]) != String(speaker_id):
		_failures.append(
			"%s: drawn on side '%s' for '%s'." % [label, report["side"], report["speaker_id"]]
		)
	_check_dialogue_type(label)


## The sentence, the name and the options are set in the dialogue serif.
func _check_dialogue_type(label: String) -> void:
	var layout := _panel.get_layout_report()
	if String(layout["dialogue_font"]) != DIALOGUE_FONT_PATH:
		_failures.append("%s: the dialogue font is '%s'." % [label, layout["dialogue_font"]])
	for key in ["body_font_path", "speaker_font_path"]:
		if String(layout[key]) != DIALOGUE_FONT_PATH:
			_failures.append("%s: %s is '%s', not the dialogue serif." % [label, key, layout[key]])
	for button in _panel.get_choice_buttons():
		var font: Font = button.get_theme_font("font")
		while font is FontVariation:
			font = (font as FontVariation).base_font
		if font == null or font.resource_path != DIALOGUE_FONT_PATH:
			_failures.append("%s: option %s is not set in the dialogue serif." % [label, button.name])


# --- Checks -------------------------------------------------------------------


func _check_no_portrait(label: String) -> void:
	var report := _panel.get_portrait_report()
	if bool(report["visible"]) or String(report["status"]) != "none":
		_failures.append("%s: a speaker without a portrait reports %s." % [label, report])
	var node := _panel.get_node("Portrait") as TextureRect
	if node.visible or node.texture != null:
		_failures.append("%s: the portrait node is still showing a texture." % label)


## Without a portrait the band is exactly where the panel always put it.
func _check_baseline_geometry(label: String, size: Vector2i, snapshot: Dictionary) -> void:
	var left := minf(float(size.x) * _panel.side_margin_ratio, _panel.side_margin_max)
	var width := clampf(
		float(size.x) * _panel.band_width_ratio, _panel.band_min_width, _panel.band_max_width
	)
	width = minf(width, float(size.x) - left * 2.0)
	var panel_rect: Rect2 = snapshot["panel"]
	if absf(panel_rect.position.x - left) > TOLERANCE or absf(panel_rect.size.x - width) > TOLERANCE:
		_failures.append(
			"%s: without a portrait the band is %s, expected x %.1f width %.1f."
			% [label, panel_rect, left, width]
		)
	if absf(panel_rect.end.y - (float(size.y) - _panel.bottom_margin)) > TOLERANCE:
		_failures.append("%s: without a portrait the band bottom moved (%s)." % [label, panel_rect])


func _check_portrait_layout(label: String, size: Vector2i, baseline: Dictionary, aspect: float) -> void:
	var report := _panel.get_portrait_report()
	if String(report["status"]) != "ok" or not bool(report["visible"]):
		_failures.append("%s: the portrait is not shown (%s)." % [label, report])
		return
	if int(report["mouse_filter"]) != Control.MOUSE_FILTER_IGNORE:
		_failures.append("%s: the portrait takes the mouse." % label)
	var rect: Rect2 = report["rect"]
	var viewport := Vector2(size)
	if rect.size.x < 1.0 or rect.size.y < 1.0:
		_failures.append("%s: the portrait has no size (%s)." % [label, rect])
		return
	if rect.position.x < -TOLERANCE or rect.position.y < -TOLERANCE \
			or rect.end.x > viewport.x + TOLERANCE or rect.end.y > viewport.y + TOLERANCE:
		_failures.append("%s: the portrait leaves the screen (%s in %s)." % [label, rect, viewport])
	if absf(rect.size.x / rect.size.y - aspect) > 0.01:
		_failures.append(
			"%s: the portrait is drawn at aspect %.3f, the texture is %.3f."
			% [label, rect.size.x / rect.size.y, aspect]
		)

	var layout := _panel.get_layout_report()
	var panel_rect: Rect2 = layout["panel_rect"]
	var body_rect: Rect2 = layout["body_rect"]
	var row := (_panel.get_node("Frame/Content/HeaderRow") as Control).get_global_rect()
	var frame := (_panel.get_node("Frame") as Control).get_global_rect()
	var wash := (_panel.get_node("Wash") as Control).get_global_rect()
	var speaker_node := _panel.get_node("Frame/Content/HeaderRow/SpeakerLabel") as Control
	var speaker := speaker_node.get_global_rect()
	# The identity block: on the text column, standing on the name row, right before the
	# name, reaching the band's top edge (unless the width cap scaled it down) and never
	# rising out of the wash.
	if absf(rect.position.x - body_rect.position.x) > TOLERANCE:
		_failures.append(
			"%s: the portrait %s is off the text column (body %s)." % [label, rect, body_rect]
		)
	if absf(rect.end.y - row.end.y) > TOLERANCE:
		_failures.append("%s: the portrait %s does not stand on the name row %s." % [label, rect, row])
	var gap := speaker.position.x - rect.end.x
	if gap < -TOLERANCE or gap > 24.0:
		_failures.append("%s: the name is %.0f px from the portrait, not beside it." % [label, gap])
	var capped := rect.size.x >= _column_width() * _panel.portrait_max_column_ratio - TOLERANCE
	if not capped and rect.position.y > frame.position.y + TOLERANCE:
		_failures.append("%s: the portrait %s stops below the band's top %s." % [label, rect, frame])
	if rect.position.y < wash.position.y - TOLERANCE:
		_failures.append("%s: the portrait %s rises out of the wash %s." % [label, rect, wash])
	if rect.end.x > panel_rect.end.x + TOLERANCE or rect.end.y > panel_rect.end.y + TOLERANCE:
		_failures.append("%s: the portrait %s leaves the band %s." % [label, rect, panel_rect])
	# Small: the old figure was 72% of the window high and up to 30% of it wide.
	if rect.size.y > viewport.y * 0.2 + TOLERANCE or rect.size.x > viewport.x * 0.1 + TOLERANCE:
		_failures.append("%s: the portrait %s is not a small identity portrait." % [label, rect])
	if rect.size.x > _column_width() * _panel.portrait_max_column_ratio + TOLERANCE:
		_failures.append("%s: the portrait is wider than its share of the column (%s)." % [label, rect])
	_check_clear_of_text(label, rect)

	# Nothing but the name row's start moves: the band, the body, the hint and every option
	# keep the rects they have without a portrait, and the name row keeps its height.
	var actual := _snapshot()
	for key in ["panel", "body", "frame", "wash", "hint"]:
		if not _rect_close(baseline[key], actual[key]):
			_failures.append("%s: %s moved from %s to %s." % [label, key, baseline[key], actual[key]])
	var base_speaker: Rect2 = baseline["speaker"]
	if absf(speaker.position.y - base_speaker.position.y) > TOLERANCE \
			or absf(speaker.size.y - base_speaker.size.y) > TOLERANCE:
		_failures.append("%s: the name row changed height (%s -> %s)." % [label, base_speaker, speaker])
	var base_choices: Array = baseline["choices"]
	var choices: Array = actual["choices"]
	if base_choices.size() != choices.size():
		_failures.append("%s: the options changed with a portrait." % label)
	else:
		for index in choices.size():
			if not _rect_close(base_choices[index], choices[index]):
				_failures.append("%s: option %d moved with a portrait." % [label, index + 1])
	if int(layout["body_font_size"]) != _panel.body_size \
			or int(layout["speaker_font_size"]) != _panel.speaker_size:
		_failures.append("%s: the type size changed with a portrait." % label)
	if float(layout["covers_width"]) > 0.72 or float(layout["covers_height"]) > 0.66:
		_failures.append("%s: the band grew past its share of the screen." % label)
	var content_height := float(layout["body_content_height"])
	if not bool(layout["body_scrolling"]) and content_height > body_rect.size.y + 2.0:
		_failures.append("%s: the body is clipped with a portrait." % label)
	if bool(layout["body_scrolling"]) and not bool(baseline["scrolling"]):
		_failures.append("%s: a portrait made a paragraph that fitted scroll." % label)


## Width of the band's text column (the band less the frame's side padding).
func _column_width() -> float:
	var frame := _panel.get_node("Frame") as Control
	var style := frame.get_theme_stylebox(&"panel")
	var width := frame.size.x
	if style != null:
		width -= style.get_margin(SIDE_LEFT) + style.get_margin(SIDE_RIGHT)
	return width


## A change of speaker changes the portrait in the same frame as the name: no frame shows
## the new name beside the old face. Lines with no portrait (B, narration with no
## speaker) leave no slot, so the name, or the sentence, starts on the text column.
func _run_speaker_switch_case() -> void:
	await _resize(Vector2i(1600, 900))
	L10n.set_locale("zh-CN")
	var prose := String(_samples["zh-CN"])
	var directory := CharacterDirectory.load_cached()
	await _show(_line(prose, &"q", "Q"), [])
	var order: Array[StringName] = [&"n", &"protagonist", PLAIN_ID, &"", &"q"]
	for speaker_id in order:
		var label := "switch to '%s'" % String(speaker_id)
		var shown_name := String(speaker_id).to_upper() if speaker_id != &"" else ""
		_panel.show_line(_line(prose, speaker_id, shown_name))
		# No frame has passed: what is on screen now is what the next draw shows.
		var report := _panel.get_portrait_report()
		var node := _panel.get_node("Portrait") as TextureRect
		var slot := _panel.get_node("Frame/Content/HeaderRow/PortraitSlot") as Control
		if String(report["speaker_id"]) != String(speaker_id):
			_failures.append("%s: the portrait still belongs to '%s'." % [label, report["speaker_id"]])
		if APPROVED_PORTRAITS.has(speaker_id):
			var profile := directory.get_profile(speaker_id)
			var cached: Dictionary = _panel._portrait_resolution_cache.get(profile.get_instance_id(), {})
			if not bool(report["visible"]) or node.texture == null \
					or node.texture != cached.get("texture", null) or not slot.visible:
				_failures.append("%s: the new face is not shown with the new name (%s)." % [label, report])
		elif bool(report["visible"]) or node.texture != null or slot.visible:
			_failures.append("%s: a line without a portrait still shows one or its slot." % label)
		await process_frame
		await process_frame
		await process_frame
		if not APPROVED_PORTRAITS.has(speaker_id):
			var speaker := (_panel.get_node("Frame/Content/HeaderRow/SpeakerLabel") as Control)
			var body := _panel.get_body_label().get_global_rect()
			if absf(speaker.get_global_rect().position.x - body.position.x) > TOLERANCE:
				_failures.append("%s: the name does not start on the text column." % label)
	_panel.close()
	await process_frame
	var closed := _panel.get_portrait_report()
	if bool(closed["visible"]) or (_panel.get_node("Portrait") as TextureRect).texture != null:
		_failures.append("A closed panel still holds a portrait.")
	await _resize(RESOLUTIONS[0])
	L10n.set_locale("en")


## The portrait may sit under the band's padding, never under a word or an option.
func _check_clear_of_text(label: String, rect: Rect2) -> void:
	for path in [
		"Frame/Content/HeaderRow/SpeakerLabel",
		"Frame/Content/HeaderRow/RoleLabel",
		"Frame/Content/HeaderRow/SourceBadge",
		"Frame/Content/TitleLabel",
		"Frame/Content/BodyLabel",
		"Frame/Content/HintLabel",
	]:
		var node := _panel.get_node_or_null(path) as Control
		if node == null or not node.is_visible_in_tree():
			continue
		if rect.intersects(node.get_global_rect()):
			_failures.append(
				"%s: the portrait %s overlaps %s %s." % [label, rect, path, node.get_global_rect()]
			)
	for button in _panel.get_choice_buttons():
		if rect.intersects(button.get_global_rect()):
			_failures.append(
				"%s: the portrait %s overlaps option %s %s."
				% [label, rect, button.name, button.get_global_rect()]
			)


func _snapshot() -> Dictionary:
	var layout := _panel.get_layout_report()
	var choices: Array[Rect2] = []
	for button in _panel.get_choice_buttons():
		choices.append(button.get_global_rect())
	return {
		"panel": layout["panel_rect"],
		"body": layout["body_rect"],
		"frame": (_panel.get_node("Frame") as Control).get_global_rect(),
		"wash": (_panel.get_node("Wash") as Control).get_global_rect(),
		"speaker": (_panel.get_node("Frame/Content/HeaderRow/SpeakerLabel") as Control).get_global_rect(),
		"hint": (_panel.get_node("Frame/Content/HintLabel") as Control).get_global_rect(),
		"scrolling": bool(layout["body_scrolling"]),
		"choices": choices,
	}


func _compare(label: String, expected: Dictionary, actual: Dictionary) -> void:
	for key in ["panel", "body", "frame", "wash", "speaker", "hint"]:
		var a: Rect2 = expected[key]
		var b: Rect2 = actual[key]
		if not _rect_close(a, b):
			_failures.append("%s: %s moved from %s to %s." % [label, key, a, b])
	if bool(expected["scrolling"]) != bool(actual["scrolling"]):
		_failures.append("%s: body scrolling changed." % label)
	var expected_choices: Array = expected["choices"]
	var actual_choices: Array = actual["choices"]
	if expected_choices.size() != actual_choices.size():
		_failures.append("%s: %d options became %d." % [label, expected_choices.size(), actual_choices.size()])
		return
	for index in expected_choices.size():
		if not _rect_close(expected_choices[index], actual_choices[index]):
			_failures.append(
				"%s: option %d moved from %s to %s."
				% [label, index + 1, expected_choices[index], actual_choices[index]]
			)


func _rect_close(a: Rect2, b: Rect2) -> bool:
	return a.position.distance_to(b.position) <= TOLERANCE and a.size.distance_to(b.size) <= TOLERANCE


# --- Helpers ------------------------------------------------------------------


## A plain generated texture: two flat tones split diagonally, so it is visibly an
## image in a debugger and obviously not a character. Never saved anywhere.
func _fixture(width: int, height: int) -> Texture2D:
	var image := Image.create_empty(width, height, false, Image.FORMAT_RGBA8)
	image.fill(Color(0.36, 0.30, 0.26, 1.0))
	image.fill_rect(Rect2i(0, 0, int(width * 0.5), int(height * 0.5)), Color(0.55, 0.42, 0.33, 1.0))
	return ImageTexture.create_from_image(image)


func _profile(texture: Texture2D, side: int) -> CharacterProfile:
	var profile := CharacterProfile.new()
	profile.character_id = PROBE_ID
	profile.display_name = "Probe"
	profile.portrait = texture
	profile.portrait_side = side as CharacterProfile.PortraitSide
	return profile


func _line(text: String, speaker_id: StringName, speaker_name: String) -> Dictionary:
	var role_key := "role.%s" % String(speaker_id)
	return {
		"conversation_id": &"portrait_probe",
		"node_id": &"probe",
		"speaker_id": speaker_id,
		"speaker_name": speaker_name,
		"speaker_role": L10n.t(role_key) if L10n.has_key(role_key) else "",
		"accent_color": Color(0.776, 0.733, 0.643, 1.0),
		"title": "",
		"text": text,
		"source": NarrativeEntry.Source.REPORTED,
		"badge": NarrativeEntry.badge_key_for(NarrativeEntry.Source.REPORTED),
		"subjective": false,
		"tags": PackedStringArray(),
	}


func _show(line: Dictionary, choices: Array) -> void:
	_panel.show_line(line)
	_panel.complete_reveal()
	if not choices.is_empty():
		_panel.set_choices(choices)
	# One frame to apply the width, one to measure, one to settle.
	await process_frame
	await process_frame
	await process_frame
	await process_frame


func _resize(size: Vector2i) -> void:
	root.size = size
	await process_frame
	await process_frame
	await process_frame


func _click_at(position: Vector2) -> void:
	var motion := InputEventMouseMotion.new()
	motion.position = position
	motion.global_position = position
	root.push_input(motion, true)
	await process_frame
	var press := InputEventMouseButton.new()
	press.button_index = MOUSE_BUTTON_LEFT
	press.pressed = true
	press.button_mask = MOUSE_BUTTON_MASK_LEFT
	press.position = position
	press.global_position = position
	root.push_input(press, true)
	await process_frame
	var release := InputEventMouseButton.new()
	release.button_index = MOUSE_BUTTON_LEFT
	release.pressed = false
	release.position = position
	release.global_position = position
	root.push_input(release, true)
	await process_frame


func _longest_text(path: String) -> String:
	var file := FileAccess.open(path, FileAccess.READ)
	if file == null:
		_failures.append("Could not read %s." % path)
		return ""
	var parsed: Variant = JSON.parse_string(file.get_as_text())
	var best := {"text": ""}
	_collect_longest(parsed, best)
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
