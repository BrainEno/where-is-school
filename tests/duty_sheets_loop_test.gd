extends SceneTree
## The duty-sheet loop end to end, through production code and shipped content:
## `staff_office_rota` -> `pg_shed/ps_ledger_check` -> `duty_sheets`.
##
##     godot --headless --path . --script res://tests/duty_sheets_loop_test.gd
##
## 1. **Baseline.** With the office unseen, the real modifier table on
##    `ps_ledger_check` contributes nothing for a fixed roll key.
## 2. **The look, once.** `present_inspection` - the production path - records
##    `saw_staff_office_rota` and `seen:staff_office_rota`; a second look is the
##    authored repeat line and changes nothing; while only one side of the
##    `duty_sheets` pair is known, the comparison page stays empty.
## 3. **Prepared.** The same roll key is exactly +1, the authored success effects
##    are the three the content declares, and recording `pg_rota_read` makes the
##    `duty_sheets` pair appear.
## 4. **Recorded.** The result is stored the way the runtime stores it, and the
##    next attempt replays it instead of falling again - even if the modifier
##    flag is later cleared.
## 5. **Restored.** The save payload (flags + entries, the same codecs the file
##    uses) brings the whole loop back: modifier +1, comparison visible, record
##    still replaying.

const Harness = preload("res://tests/test_harness.gd")
const MAIN_SCENE := "res://scenes/main/main.tscn"
const SETTINGS_SCRIPT := "res://scripts/autoload/settings_manager.gd"
const SESSION_SCRIPT := "res://scripts/ui/game_session.gd"
const PLAYGROUND_JSON := "res://data/dialogue/en/playground.json"
const INSPECTION_JSON := "res://data/inspections/en/staff_office.json"

const OFFICE_INSPECTION := &"staff_office_rota"
const OFFICE_ENTRY := &"saw_staff_office_rota"
const ROTA_ENTRY := &"pg_rota_read"
const SEEN_FLAG := &"seen:staff_office_rota"
const CHECK_CONV := &"pg_shed"
const CHECK_NODE := &"ps_ledger_check"
const CHECK_KEY := "pg_shed/ps_ledger_check"
const ABILITY := &"scrutiny"
const DIFFICULTY := 8
const REPEAT_TEXT := "The boxes are stamped. The names have not been entered."
const TIMEOUT_SECONDS := 240.0

var _check := Harness.Checker.new()
var _state: Node = null
var _narrative: Node = null
var _dialogue: DialogueController = null
var _panel: DialoguePanel = null
var _catalog: JournalCatalog = null
var _abilities: InnerAbilities = null
var _main: Node = null


func _initialize() -> void:
	Harness.arm_watchdog(self, TIMEOUT_SECONDS, "duty_sheets_loop_test.gd")
	call_deferred("_run")


func _run() -> void:
	Engine.time_scale = 1.0
	var autoloads := Harness.ensure_state_autoloads(self)
	_state = autoloads["game_state"]
	_narrative = autoloads["narrative_state"]
	if _state == null or _narrative == null:
		Harness.finish(self, ["State autoloads are unavailable."], "")
		return
	Harness.clear_session_state(self)
	var settings := Harness.ensure_autoload(self, "Settings", SETTINGS_SCRIPT)
	Harness.ensure_autoload(self, "Session", SESSION_SCRIPT)
	if settings != null:
		settings.call("reset_to_defaults")
	_abilities = InnerAbilities.load_all()
	if not _abilities.is_valid():
		Harness.finish(self, ["abilities: " + _abilities.describe_errors()], "")
		return
	var dialogue_library := DialogueLibrary.load_all(_abilities)
	var inspections_library := InspectionLibrary.load_all()
	if not dialogue_library.is_valid():
		Harness.finish(self, ["dialogue: " + dialogue_library.describe_errors()], "")
		return
	if not inspections_library.is_valid():
		Harness.finish(self, ["inspections: " + inspections_library.describe_errors()], "")
		return
	_catalog = JournalCatalog.build(dialogue_library, inspections_library)
	for problem: String in _catalog.problems():
		_check.fail("catalog: %s" % problem)

	var check_content := _check_content()
	if check_content.is_empty():
		Harness.finish(self, _check.failures, "")
		return

	await _boot()
	if _dialogue == null:
		Harness.finish(self, _check.failures, "")
		return

	var resolver := CheckResolver.new()
	var ability_value := _abilities.get_value(ABILITY)
	var flag_lookup := Callable(_state, "get_flag")

	# 1. Baseline: no office look yet, so the modifier table contributes nothing.
	_stage("1. baseline roll")
	_check.expect(not bool(_state.get_flag(SEEN_FLAG, false)),
		"A: the session did not start without the office look.")
	var modifier_before := CheckResolver.modifier_for(
		(check_content["check"] as Dictionary).get("modifiers", []), flag_lookup
	)
	_check.expect(modifier_before == 0,
		"A: the modifier table already counted an unset flag (%d)." % modifier_before)
	var baseline := resolver.roll(ABILITY, ability_value, DIFFICULTY, 0, CHECK_KEY)

	# 2. The look, once, through the controller the player actually uses.
	_stage("2. the office look")
	var first_text := await _read_inspection(OFFICE_INSPECTION)
	_check.expect(bool(_state.get_flag(SEEN_FLAG, false)),
		"B: the look did not set %s." % SEEN_FLAG)
	_check.expect(_entry_count(OFFICE_ENTRY) == 1,
		"B: the look recorded %d entries, not one." % _entry_count(OFFICE_ENTRY))
	_check.expect(first_text == String(_office_text()),
		"B: the first look is not the authored observation: '%s'." % first_text)
	_check.expect(_comparison_rows().is_empty(),
		"B: the duty_sheets pair appeared with only one side known.")
	var repeat_text := await _read_inspection(OFFICE_INSPECTION)
	_check.expect(_entry_count(OFFICE_ENTRY) == 1,
		"B: the repeat look recorded the entry again (%d)." % _entry_count(OFFICE_ENTRY))
	_check.expect(repeat_text == REPEAT_TEXT,
		"B: the second look is not the authored repeat: '%s'." % repeat_text)

	# 3. Prepared: the same key is +1, and the authored success effects land.
	_stage("3. the prepared roll")
	var modifier_after := CheckResolver.modifier_for(
		(check_content["check"] as Dictionary).get("modifiers", []), flag_lookup
	)
	_check.expect(modifier_after == 1,
		"C: the office look is not worth +1 (%d)." % modifier_after)
	var prepared := resolver.roll(ABILITY, ability_value, DIFFICULTY, modifier_after, CHECK_KEY)
	_check.expect(int(prepared["die"]) == int(baseline["die"]),
		"C: the fixed key rolled a different die (%s vs %s)."
		% [str(prepared["die"]), str(baseline["die"])])
	_check.expect(int(prepared["total"]) == int(baseline["total"]) + 1,
		"C: the prepared roll is not exactly +1 (%s vs %s)."
		% [str(prepared["total"]), str(baseline["total"])])

	var effects: Array = (check_content["ok"] as Dictionary).get("effects", [])
	_check.expect(effects.size() == 3
		and String((effects[0] as Dictionary).get("flag", "")) == "playground_rota_read"
		and String((effects[1] as Dictionary).get("flag", "")) == "playground_checked"
		and String((effects[2] as Dictionary).get("entry_id", "")) == String(ROTA_ENTRY),
		"C: the authored success effects are not the three the loop relies on: %s"
		% JSON.stringify(effects))
	# The runtime applies an effect list exactly like this (`_apply_effect` per
	# entry); dialogue_check_test covers that plumbing, this covers the real ids.
	for effect: Dictionary in effects:
		if String(effect.get("type", "")) == "set_flag":
			_state.set_flag(
				StringName(String(effect.get("flag", ""))), effect.get("value", true)
			)
		elif String(effect.get("type", "")) == "record":
			_narrative.call(
				"record",
				StringName(String(effect.get("entry_id", ""))),
				NarrativeEntry.source_from_id(String(effect.get("source", "observed"))),
				StringName(String(effect.get("speaker", "protagonist"))),
				String(effect.get("text", ""))
			)
	_check.expect(bool(_state.get_flag(&"playground_rota_read", false)),
		"C: the success flag did not land.")
	_check.expect(_entry_count(ROTA_ENTRY) == 1,
		"C: the success record did not land (%d)." % _entry_count(ROTA_ENTRY))
	var rows := _comparison_rows()
	_check.expect(rows.size() == 2
		and rows[0] == OFFICE_ENTRY and rows[1] == ROTA_ENTRY,
		"C: the duty_sheets pair did not appear in the authored order: %s" % str(rows))

	# 4. Recorded the way the runtime records it: the next attempt replays.
	_stage("4. the recorded attempt")
	prepared["kind"] = String((check_content["check"] as Dictionary).get("kind", "visible"))
	_state.set_flag(StoryFlags.check_record_flag(CHECK_CONV, CHECK_NODE), prepared)
	var recorded: Variant = _state.get_flag(
		StoryFlags.check_record_flag(CHECK_CONV, CHECK_NODE), null
	)
	_check.expect(recorded is Dictionary, "D: the result was not recorded as a dictionary.")
	var replayed := CheckResolver.reuse(recorded as Dictionary)
	_check.expect(bool(replayed.get("reused", false))
		and int(replayed["total"]) == int(prepared["total"]),
		"D: the record does not replay the original result.")
	# Clearing the modifier flag later must not re-price a past attempt.
	_state.set_flag(SEEN_FLAG, false)
	var modifier_now := CheckResolver.modifier_for(
		(check_content["check"] as Dictionary).get("modifiers", []), flag_lookup
	)
	_check.expect(modifier_now == 0, "D: clearing the flag did not drop the modifier.")
	var replayed_after_clear := CheckResolver.reuse(recorded as Dictionary)
	_check.expect(int(replayed_after_clear["total"]) == int(prepared["total"]),
		"D: a past attempt was re-priced after the flag changed (%s vs %s)."
		% [str(replayed_after_clear["total"]), str(prepared["total"])])

	# 5. Restored: the save codecs carry flags + entries, and the loop rebuilds.
	_stage("5. the save payload")
	var payload := SaveCodec.encode_flags(_state.get_snapshot())
	var encoded: Dictionary = payload
	# The payload holds encoded values (`{t, v}`), not raw ones.
	var seen_raw: Variant = encoded.get(String(SEEN_FLAG), null)
	_check.expect(
		seen_raw == null
		or (seen_raw is Dictionary and not bool((seen_raw as Dictionary).get("v", false))),
		"E: the cleared office flag is still true in the payload."
	)
	_state.set_flag(SEEN_FLAG, true)
	payload = SaveCodec.encode_flags(_state.get_snapshot())
	var entries_snapshot: Dictionary = _narrative.to_snapshot()
	_check.expect(_entry_count(OFFICE_ENTRY) == 1 and _entry_count(ROTA_ENTRY) == 1,
		"E: the snapshot runs do not hold both entries.")
	_state.clear()
	_narrative.clear()
	_check.expect(_comparison_rows().is_empty(),
		"E: the comparison survived a cleared log.")
	var decoded := SaveCodec.decode_flags(payload)
	_check.expect(bool(decoded.get("ok", false)),
		"E: the flag payload did not decode: %s" % String(decoded.get("reason", "")))
	if bool(decoded.get("ok", false)):
		# The production load path: one replace, through the same migration the
		# save manager applies.
		_state.replace_snapshot(decoded["flags"])
	_narrative.restore_snapshot(entries_snapshot)
	_check.expect(bool(_state.get_flag(SEEN_FLAG, false)),
		"E: the office look did not come back from the payload.")
	_check.expect(bool(_state.get_flag(&"playground_rota_read", false)),
		"E: the success flag did not come back from the payload.")
	_check.expect(_entry_count(OFFICE_ENTRY) == 1 and _entry_count(ROTA_ENTRY) == 1,
		"E: the entries did not come back from the payload.")
	var rows_again := _comparison_rows()
	_check.expect(rows_again.size() == 2 and rows_again[0] == OFFICE_ENTRY
		and rows_again[1] == ROTA_ENTRY,
		"E: the duty_sheets pair is not visible after a restore: %s" % str(rows_again))
	var modifier_restored := CheckResolver.modifier_for(
		(check_content["check"] as Dictionary).get("modifiers", []), flag_lookup
	)
	_check.expect(modifier_restored == 1, "E: the restored modifier is not +1.")
	var recorded_restored: Variant = _state.get_flag(
		StoryFlags.check_record_flag(CHECK_CONV, CHECK_NODE), null
	)
	_check.expect(recorded_restored is Dictionary
		and int((recorded_restored as Dictionary).get("total", 0)) == int(prepared["total"]),
		"E: the recorded attempt did not come back from the payload.")
	var prepared_again := resolver.roll(
		ABILITY, _abilities.get_value(ABILITY), DIFFICULTY, modifier_restored, CHECK_KEY
	)
	_check.expect(int(prepared_again["die"]) == int(prepared["die"])
		and int(prepared_again["total"]) == int(prepared["total"]),
		"E: the restored roll disagrees with the recorded one (%s vs %s)."
		% [str(prepared_again["total"]), str(prepared["total"])])
	# The record flag was in the payload too: an attempt cannot be re-rolled by
	# restoring, which is the same guarantee save_roundtrip checks for the seed.
	_check.expect(payload.has(String(StoryFlags.check_record_flag(CHECK_CONV, CHECK_NODE))),
		"E: the recorded attempt is missing from the flag payload.")

	if _check.failures.is_empty():
		Harness.finish(self, _check.failures, "the duty-sheet loop held from look to restore.")
	else:
		Harness.finish(self, _check.failures, "")


# --- content ---------------------------------------------------------------------------------


## The shipped check node and its success node, parsed from the JSON the game reads.
func _check_content() -> Dictionary:
	var text := FileAccess.get_file_as_string(PLAYGROUND_JSON)
	var data: Variant = JSON.parse_string(text)
	if not (data is Dictionary):
		_check.fail("content: playground.json did not parse.")
		return {}
	var conversations: Dictionary = (data as Dictionary).get("conversations", {})
	var shed: Variant = conversations.get(String(CHECK_CONV), null)
	if not (shed is Dictionary):
		_check.fail("content: conversation pg_shed is missing.")
		return {}
	var node_list: Variant = (shed as Dictionary).get("nodes", null)
	if not (node_list is Array):
		_check.fail("content: pg_shed carries no node list.")
		return {}
	var check_node: Variant = null
	var ok_node: Variant = null
	for entry: Variant in (node_list as Array):
		if not (entry is Dictionary):
			continue
		var node_id := String((entry as Dictionary).get("id", ""))
		if node_id == String(CHECK_NODE):
			check_node = entry
		elif node_id == "ps_ledger_ok":
			ok_node = entry
	if not (check_node is Dictionary) or not (ok_node is Dictionary):
		_check.fail("content: ps_ledger_check / ps_ledger_ok nodes are missing.")
		return {}
	var check: Variant = (check_node as Dictionary).get("check", null)
	if not (check is Dictionary):
		_check.fail("content: ps_ledger_check carries no check block.")
		return {}
	if int((check as Dictionary).get("difficulty", 0)) != DIFFICULTY:
		_check.fail("content: the difficulty is no longer 8.")
		return {}
	if String((check as Dictionary).get("ability", "")) != String(ABILITY):
		_check.fail("content: the ability is no longer scrutiny.")
		return {}
	var inspection_text := FileAccess.get_file_as_string(INSPECTION_JSON)
	var inspection_data: Variant = JSON.parse_string(inspection_text)
	if not (inspection_data is Dictionary) \
			or not ((inspection_data as Dictionary).has(String(OFFICE_INSPECTION))) \
			or String(
				((inspection_data as Dictionary)[String(OFFICE_INSPECTION)] as Dictionary
				).get("repeat_text", "")
			) != REPEAT_TEXT:
		_check.fail("content: the office repeat line changed.")
		return {}
	return {"check": check, "ok": ok_node}


# --- the world --------------------------------------------------------------------------------


func _boot() -> void:
	var packed: PackedScene = load(MAIN_SCENE)
	if packed == null:
		_check.fail("boot: main.tscn could not be loaded.")
		return
	_main = packed.instantiate()
	var sequence := _main.get_node_or_null(^"OpeningSequence")
	if sequence != null:
		# No authored beats: the loop under test does not need the prologue.
		sequence.set("autostart", false)
	root.add_child(_main)
	await _frames(3)
	_dialogue = _main.get_node_or_null(^"DialogueController") as DialogueController
	if _dialogue == null:
		_check.fail("boot: DialogueController not found.")
		return
	if sequence != null:
		sequence.call("allow_player_control")
	_panel = _dialogue.get_node_or_null(_dialogue.panel_path) as DialoguePanel
	if _panel == null:
		_check.fail("boot: DialoguePanel not found at %s." % str(_dialogue.panel_path))
		_dialogue = null


## Looks at `inspection_id`, reads every line it shows whole - the same drain
## reading_progress_test uses against the real controller - and returns the text
## of the first line, which is the repeat on a second look.
func _read_inspection(inspection_id: StringName) -> String:
	_panel.set_reveal_speed(0.0)
	if not _dialogue.present_inspection(inspection_id):
		_check.fail("look: %s could not be presented." % inspection_id)
		return ""
	await _frames(2)
	var first_text := String(_dialogue.get_current_line().get("text", ""))
	var steps := 0
	while _dialogue.is_busy() and steps < 60:
		steps += 1
		await _frames(1)
		_dialogue.advance_presentation()
	await _frames(2)
	return first_text


## The authored observation text, read from the inspection file the game reads.
func _office_text() -> String:
	var data: Variant = JSON.parse_string(FileAccess.get_file_as_string(INSPECTION_JSON))
	if not (data is Dictionary) or not ((data as Dictionary).has(String(OFFICE_INSPECTION))):
		return ""
	var inspection: Variant = (data as Dictionary)[String(OFFICE_INSPECTION)]
	if not (inspection is Dictionary):
		return ""
	return String((inspection as Dictionary).get("text", ""))


# --- assertions -------------------------------------------------------------------------------


func _entry_count(entry_id: StringName) -> int:
	var count := 0
	for entry: NarrativeEntry in _narrative.get_entries():
		if entry.entry_id == entry_id:
			count += 1
	return count


## The `duty_sheets` pair as the notebook would show it, straight from the log.
func _comparison_rows() -> Array:
	var page := JournalPage.compose(
		_narrative.get_entries(), _catalog, L10n.current, JournalPage.COMPARE
	)
	return JournalPage.row_ids(page)


func _stage(label: String) -> void:
	print("duty_sheets_loop_test: %s" % label)


func _frames(count: int) -> void:
	for _index in count:
		await process_frame
