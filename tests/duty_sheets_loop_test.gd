extends SceneTree
## The duty-sheet loop end to end, through production code and shipped content:
## `staff_office_rota` -> `pg_shed/ps_ledger_check` -> `duty_sheets`, driven the
## way a player drives it - `DialogueController.present_inspection` for the look,
## `DialogueController.play_conversation` for the shed, the runtime's own check
## resolution for the roll, `OpeningSequence.autosave` + a reboot for the file.
##
##     godot --headless --path . --script res://tests/duty_sheets_loop_test.gd
##
## No step here hand-applies an effect, writes a check record, or calls
## `CheckResolver.roll()` with a hand-picked modifier: the flags, entries and
## records this test asserts on are the ones the runtime wrote while the
## conversation played. What it does pin is the dice - a fixed session seed, so
## the A/B comparison below is the same die with and without the office look.
##
## A. **A fresh session fails.** No office look, modifier 0, the shed's ledger
##    check fails by exactly one point, the authored failure branch runs to its
##    end (its own flags and entry land), the conversation closes, and coming
##    back no longer offers the recorded attempt.
## B. **The look, then the same check succeeds.** The office look (first read,
##    authored repeat, one entry), modifier +1 from the shipped table, the same
##    seed rolls the same die, the total is exactly one higher and crosses the
##    difficulty: the runtime writes `playground_rota_read`,
##    `playground_checked`, the `pg_rota_read` entry and the check record, and
##    the notebook's Compare tab shows the pair.
## C. **Re-interaction replays.** The gated choice is gone, and re-entering the
##    check node replays the recorded result instead of rolling again.
## D. **A real file.** `OpeningSequence.autosave` writes `user://save.json`, the
##    run is torn down, the states are wiped, and a fresh boot restores every
##    flag, both entries, the record, the +1 table and the session seed from the
##    file; the notebook pair reopens and the check still replays, not rolls.
## E. **Clearing the modifier later** drops the table back to 0 without
##    re-pricing the attempt the file and the record still hold.

const Harness = preload("res://tests/test_harness.gd")
const MAIN_SCENE := "res://scenes/main/main.tscn"
const SETTINGS_SCRIPT := "res://scripts/autoload/settings_manager.gd"
const SESSION_SCRIPT := "res://scripts/ui/game_session.gd"
const PLAYGROUND_JSON := "res://data/dialogue/en/playground.json"
const INSPECTION_JSON := "res://data/inspections/en/staff_office.json"

const OFFICE_INSPECTION := &"staff_office_rota"
const OFFICE_ENTRY := &"saw_staff_office_rota"
const ROTA_ENTRY := &"pg_rota_read"
const FAILURE_ENTRY := &"pg_rota_smudged"
const SEEN_FLAG := &"seen:staff_office_rota"
const ROTA_FLAG := &"playground_rota_read"
const CHECKED_FLAG := &"playground_checked"
const SMUDGED_FLAG := &"playground_rota_smudged"
const CHECK_CONV := &"pg_shed"
const CHECK_NODE := &"ps_ledger_check"
const CHECK_KEY := "pg_shed/ps_ledger_check"
const PICK_LEDGER := &"count"
const PICK_LEAVE := &"leave"
const ABILITY := &"scrutiny"
const DIFFICULTY := 8
const REPEAT_TEXT := "The boxes are stamped. The names have not been entered."
const TIMEOUT_SECONDS := 240.0

var _check := Harness.Checker.new()
var _state: Node = null
var _narrative: Node = null
var _save: Node = null
var _dialogue: DialogueController = null
var _panel: DialoguePanel = null
var _sequence: OpeningSequence = null
var _catalog: JournalCatalog = null
var _abilities: InnerAbilities = null
var _main: Node = null
## The fixed session seed both A and B roll under, chosen for this key so the
## no-look attempt fails by exactly one point and the prepared one lands on the
## difficulty. Found through the resolver's own dice table, never by calling roll().
var _seed := 0


func _initialize() -> void:
	Harness.arm_watchdog(self, TIMEOUT_SECONDS, "duty_sheets_loop_test.gd")
	call_deferred("_run")


func _run() -> void:
	Engine.time_scale = 1.0
	var autoloads := Harness.ensure_state_autoloads(self)
	_state = autoloads["game_state"]
	_narrative = autoloads["narrative_state"]
	_save = autoloads["save"]
	if _state == null or _narrative == null or _save == null:
		Harness.finish(self, ["State autoloads are unavailable."], "")
		return
	# Also deletes any save file an earlier check in the same CI job left in
	# `user://`: the first boot below must not restore someone else's run.
	Harness.clear_session_state(self)
	var settings := Harness.ensure_autoload(self, "Settings", SETTINGS_SCRIPT)
	Harness.ensure_autoload(self, "Session", SESSION_SCRIPT)
	if settings != null:
		settings.call("reset_to_defaults")
	# The assertions below quote the authored English prose. `Loc` (created with the
	# other autoloads even under `--script`) applies `[display] locale` from the shared
	# `user://settings.cfg` at process start, and a previous check in the same CI job
	# can leave it on Chinese - so the run is pinned to English here, through the same
	# node the game's own language toggle uses, which also puts the file back.
	var loc := root.get_node_or_null(^"Loc")
	if loc != null:
		loc.call("set_locale", "en")
	else:
		L10n.set_locale("en")
	print("duty_sheets_loop_test: locale pinned to %s" % L10n.current)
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

	var ability_value := _abilities.get_value(ABILITY)
	# One point of dice below the threshold: without the office look the attempt
	# misses by exactly one, with it the +1 is exactly what lands the success.
	_seed = _seed_for_die(CHECK_KEY, DIFFICULTY - ability_value - 1)
	if _seed < 0:
		Harness.finish(self, _check.failures, "")
		return

	await _boot()
	if _dialogue == null:
		Harness.finish(self, _check.failures, "")
		return

	var flag_lookup := Callable(_state, "get_flag")
	var modifiers: Array = (check_content["check"] as Dictionary).get("modifiers", [])

	# --- A: a fresh session, no office look, the check fails and play goes on.
	_stage("A. the fresh attempt")
	_check.expect(not bool(_state.get_flag(SEEN_FLAG, false)),
		"A: the session did not start without the office look.")
	_check.expect(CheckResolver.modifier_for(modifiers, flag_lookup) == 0,
		"A: the modifier table already counted an unset flag.")
	_check.expect(_state.get_flag(StoryFlags.check_record_flag(CHECK_CONV, CHECK_NODE), null) == null,
		"A: a check record existed before anything was attempted.")
	_dialogue.set_session_seed(_seed)
	var attempt_a := await _play_shed(PICK_LEDGER)
	var result_a: Dictionary = attempt_a["check"]
	_check.expect(not result_a.is_empty(), "A: the shed's check never resolved.")
	_check.expect(not bool(result_a.get("reused", false)),
		"A: a first attempt was reported as a replay.")
	_check.expect(int(result_a.get("modifier", -1)) == 0,
		"A: the no-look attempt carried modifier %s." % str(result_a.get("modifier")))
	_check.expect(int(result_a.get("die", -1)) == _expected_die(),
		"A: the fixed seed rolled %s, not the expected %d."
		% [str(result_a.get("die")), _expected_die()])
	_check.expect(int(result_a.get("total", -1)) == ability_value + int(result_a.get("die", -1)),
		"A: the total is not ability + dice (%s)." % str(result_a.get("total")))
	_check.expect(int(result_a.get("total", -1)) == DIFFICULTY - 1,
		"A: the fresh attempt does not miss by exactly one (%s vs difficulty %d)."
		% [str(result_a.get("total")), DIFFICULTY])
	_check.expect(bool(result_a.get("success", true)) == false,
		"A: an impossible-to-pass margin reported success.")
	# The authored failure branch ran to its own end: its line is the last one
	# shown, its effects are in the state, and the conversation closed cleanly.
	var lines_a: Array = attempt_a["lines"]
	_check.expect(lines_a.has(_failure_end_text()),
		"A: the failure branch's end line never appeared (saw %s, last '%s')."
		% [str(lines_a), String(attempt_a["last_line"])])
	_check.expect(not _dialogue.is_busy(),
		"A: the conversation was still busy after the failure branch.")
	_check.expect(bool(_state.get_flag(SMUDGED_FLAG, false))
		and bool(_state.get_flag(CHECKED_FLAG, false)),
		"A: the failure branch's flags did not land: smudged=%s checked=%s."
		% [str(_state.get_flag(SMUDGED_FLAG, false)), str(_state.get_flag(CHECKED_FLAG, false))])
	_check.expect(_entry_count(FAILURE_ENTRY) == 1,
		"A: the failure branch recorded %d entries, not one." % _entry_count(FAILURE_ENTRY))
	_check.expect(_entry_count(ROTA_ENTRY) == 0,
		"A: the failure branch recorded the success entry anyway.")
	var record_a: Variant = _state.get_flag(
		StoryFlags.check_record_flag(CHECK_CONV, CHECK_NODE), null
	)
	_check.expect(record_a is Dictionary
		and int((record_a as Dictionary).get("total", -1)) == int(result_a.get("total", -2)),
		"A: the runtime did not record the failed attempt as it happened.")
	# Coming back is not a retry: the recorded attempt is no longer offered, and
	# the rest of the conversation still works.
	var revisit := await _play_shed(PICK_LEAVE)
	var revisit_ids: Array = revisit["ids"]
	_check.expect(not revisit_ids.has(PICK_LEDGER),
		"A: a recorded attempt was still offered on a second visit (%s)." % str(revisit_ids))
	_check.expect(revisit_ids.has(PICK_LEAVE),
		"A: the way out disappeared with the recorded attempt (%s)." % str(revisit_ids))
	_check.expect(not _dialogue.is_busy(), "A: the second visit did not finish.")
	print("duty_sheets_loop_test: A no-look die=%d modifier=%d total=%d success=%s"
		% [int(result_a.get("die", -1)), int(result_a.get("modifier", -9)),
			int(result_a.get("total", -1)), str(bool(result_a.get("success", false)))])

	# --- B: the office look, then the same check with the same dice.
	_stage("B. the look and the prepared attempt")
	Harness.clear_session_state(self)
	_check.expect(_state.get_flag(StoryFlags.check_record_flag(CHECK_CONV, CHECK_NODE), null) == null,
		"B: the clear left a check record behind.")
	_dialogue.set_session_seed(_seed)
	var first_text := await _read_inspection(OFFICE_INSPECTION)
	_check.expect(bool(_state.get_flag(SEEN_FLAG, false)),
		"B: the look did not set %s." % SEEN_FLAG)
	_check.expect(_entry_count(OFFICE_ENTRY) == 1,
		"B: the look recorded %d entries, not one." % _entry_count(OFFICE_ENTRY))
	_check.expect(first_text == String(_office_text()),
		"B: the first look is not the authored observation: '%s'." % first_text)
	var rows_empty := _notebook_rows()
	_check.expect(rows_empty.is_empty(),
		"B: the duty_sheets pair appeared with only one side known: %s" % str(rows_empty))
	var repeat_text := await _read_inspection(OFFICE_INSPECTION)
	_check.expect(_entry_count(OFFICE_ENTRY) == 1,
		"B: the repeat look recorded the entry again (%d)." % _entry_count(OFFICE_ENTRY))
	_check.expect(repeat_text == REPEAT_TEXT,
		"B: the second look is not the authored repeat: '%s'." % repeat_text)
	var modifier_after := CheckResolver.modifier_for(modifiers, flag_lookup)
	_check.expect(modifier_after == 1,
		"B: the office look is not worth +1 (%d)." % modifier_after)

	var attempt_b := await _play_shed(PICK_LEDGER)
	var result_b: Dictionary = attempt_b["check"]
	_check.expect(not result_b.is_empty(), "B: the prepared check never resolved.")
	_check.expect(not bool(result_b.get("reused", false)),
		"B: a fresh attempt was reported as a replay.")
	_check.expect(int(result_b.get("die", -1)) == int(result_a.get("die", -2)),
		"B: the same seed rolled a different die (%s vs %s)."
		% [str(result_b.get("die")), str(result_a.get("die"))])
	_check.expect(int(result_b.get("modifier", -1)) == 1,
		"B: the prepared attempt carried modifier %s, not +1." % str(result_b.get("modifier")))
	_check.expect(int(result_b.get("total", -1)) == int(result_a.get("total", -2)) + 1,
		"B: the prepared total is not exactly +1 over the fresh one (%s vs %s)."
		% [str(result_b.get("total")), str(result_a.get("total"))])
	_check.expect(int(result_b.get("total", -1)) == DIFFICULTY,
		"B: the prepared attempt does not land on the difficulty (%s vs %d)."
		% [str(result_b.get("total")), DIFFICULTY])
	_check.expect(bool(result_b.get("success", false)) == true,
		"B: the prepared attempt did not succeed.")
	_check.expect(String(result_b.get("kind", "")) == "visible",
		"B: the shipped check is no longer visible.")
	var lines_b: Array = attempt_b["lines"]
	_check.expect(lines_b.has(_success_text()),
		"B: the success branch's end line never appeared (saw %s, last '%s')."
		% [str(lines_b), String(attempt_b["last_line"])])
	# The runtime wrote these - this test never touched set_flag or record().
	_check.expect(bool(_state.get_flag(ROTA_FLAG, false)),
		"B: the success flag playground_rota_read did not land.")
	_check.expect(bool(_state.get_flag(CHECKED_FLAG, false)),
		"B: the success flag playground_checked did not land.")
	_check.expect(_entry_count(ROTA_ENTRY) == 1,
		"B: the success record landed %d entries, not one." % _entry_count(ROTA_ENTRY))
	_check.expect(_entry_count(OFFICE_ENTRY) == 1,
		"B: the office entry was disturbed by the success branch.")
	var record_b: Variant = _state.get_flag(
		StoryFlags.check_record_flag(CHECK_CONV, CHECK_NODE), null
	)
	_check.expect(record_b is Dictionary
		and int((record_b as Dictionary).get("total", -1)) == int(result_b.get("total", -2))
		and int((record_b as Dictionary).get("modifier", -1)) == 1,
		"B: the runtime's record does not hold the prepared result.")
	var rows_full := await _notebook()
	var expected_rows: Array[StringName] = [OFFICE_ENTRY, ROTA_ENTRY]
	_check.expect(rows_full["rows"] == expected_rows,
		"B: the Compare tab does not show the authored pair: %s" % str(rows_full["rows"]))
	_check.expect(bool(rows_full["card"]),
		"B: the duty_sheets comparison card is missing.")
	print("duty_sheets_loop_test: B after-look die=%d modifier=%d total=%d success=%s"
		% [int(result_b.get("die", -1)), int(result_b.get("modifier", -9)),
			int(result_b.get("total", -1)), str(bool(result_b.get("success", false)))])

	# --- C: coming back replays; the record is the runtime's, not this test's.
	_stage("C. re-interaction")
	var third := await _play_shed(PICK_LEAVE)
	var third_ids: Array = third["ids"]
	_check.expect(not third_ids.has(PICK_LEDGER),
		"C: the recorded attempt was offered again (%s)." % str(third_ids))
	_check.expect(_entry_count(ROTA_ENTRY) == 1 and _entry_count(OFFICE_ENTRY) == 1,
		"C: re-interacting duplicated an entry (office %d, rota %d)."
		% [_entry_count(OFFICE_ENTRY), _entry_count(ROTA_ENTRY)])
	var replayed := _reenter_check()
	_check.expect(not replayed.is_empty()
		and bool(replayed.get("reused", false)),
		"C: re-entering the check node rolled instead of replaying.")
	_check.expect(int(replayed.get("die", -1)) == int(result_b.get("die", -2))
		and int(replayed.get("total", -1)) == int(result_b.get("total", -2))
		and bool(replayed.get("success", false)) == true,
		"C: the replay disagrees with the recorded attempt (%s vs %s)."
		% [str(replayed.get("total")), str(result_b.get("total"))])

	# --- D: a real autosave file, torn down and booted again.
	_stage("D. the real save file")
	var written: Dictionary = _sequence.call("autosave", "loop_test")
	_check.expect(bool(written.get("ok", false)),
		"D: autosave() did not write a file: %s" % str(written))
	var save_path := String(written.get("path", ""))
	_check.expect(not save_path.is_empty() and FileAccess.file_exists(save_path),
		"D: the save file does not exist at '%s'." % save_path)
	if not save_path.is_empty() and FileAccess.file_exists(save_path):
		print("duty_sheets_loop_test: save file %s (%d bytes)"
			% [save_path, FileAccess.get_file_as_bytes(save_path).size()])
	_main.queue_free()
	for _index in 4:
		await process_frame
	_main = null
	_dialogue = null
	_panel = null
	_sequence = null
	# The file survives this wipe: only the live states are cleared, which is
	# what a player's run being gone looks like before the load path runs.
	_state.clear()
	_narrative.clear()
	_check.expect(_entry_count(OFFICE_ENTRY) == 0 and _entry_count(ROTA_ENTRY) == 0,
		"D: the knowledge log survived the wipe.")
	_check.expect(not bool(_state.get_flag(SEEN_FLAG, false))
		and not bool(_state.get_flag(ROTA_FLAG, false))
		and _state.get_flag(StoryFlags.check_record_flag(CHECK_CONV, CHECK_NODE), null) == null,
		"D: the flags survived the wipe.")
	await _boot()
	if _dialogue == null:
		Harness.finish(self, _check.failures, "")
		return
	# The boot above did not pin the seed: what the resolver now holds came out
	# of the file, which is the only way this equals the seed A and B rolled.
	_check.expect(_dialogue.get_session_seed() == _seed,
		"D: the session seed did not come back from the file (%d vs %d)."
		% [_dialogue.get_session_seed(), _seed])
	_check.expect(bool(_state.get_flag(SEEN_FLAG, false)),
		"D: seen:staff_office_rota did not come back from the file.")
	_check.expect(bool(_state.get_flag(ROTA_FLAG, false)),
		"D: playground_rota_read did not come back from the file.")
	_check.expect(bool(_state.get_flag(CHECKED_FLAG, false)),
		"D: playground_checked did not come back from the file.")
	_check.expect(_entry_count(OFFICE_ENTRY) == 1,
		"D: saw_staff_office_rota came back %d times." % _entry_count(OFFICE_ENTRY))
	_check.expect(_entry_count(ROTA_ENTRY) == 1,
		"D: pg_rota_read came back %d times." % _entry_count(ROTA_ENTRY))
	var record_restored: Variant = _state.get_flag(
		StoryFlags.check_record_flag(CHECK_CONV, CHECK_NODE), null
	)
	_check.expect(record_restored is Dictionary
		and int((record_restored as Dictionary).get("total", -1)) == int(result_b.get("total", -2))
		and bool((record_restored as Dictionary).get("success", false)) == true,
		"D: the check record did not come back from the file.")
	_check.expect(CheckResolver.modifier_for(modifiers, flag_lookup) == 1,
		"D: the situational +1 did not come back with the observation.")
	var rows_restored := await _notebook()
	_check.expect(rows_restored["rows"] == expected_rows,
		"D: the Compare tab lost the pair across the reload: %s" % str(rows_restored["rows"]))
	_check.expect(bool(rows_restored["card"]),
		"D: the duty_sheets comparison card is missing after the reload.")
	var replay_after_load := _reenter_check()
	_check.expect(not replay_after_load.is_empty()
		and bool(replay_after_load.get("reused", false)),
		"D: the reloaded session rolled the check again instead of replaying.")
	_check.expect(int(replay_after_load.get("die", -1)) == int(result_b.get("die", -2))
		and int(replay_after_load.get("total", -1)) == int(result_b.get("total", -2)),
		"D: the reloaded replay produced new dice (%s vs %s)."
		% [str(replay_after_load.get("total")), str(result_b.get("total"))])
	print("duty_sheets_loop_test: restored seed=%d modifier=%d record_total=%d rows=%s"
		% [_dialogue.get_session_seed(),
			CheckResolver.modifier_for(modifiers, flag_lookup),
			int((record_restored as Dictionary).get("total", -1)) if record_restored is Dictionary else -1,
			str(rows_restored["rows"])])

	# --- E: clearing the modifier later must not re-price history.
	_stage("E. clearing the modifier")
	_state.set_flag(SEEN_FLAG, false)
	_check.expect(CheckResolver.modifier_for(modifiers, flag_lookup) == 0,
		"E: clearing the observation did not drop the modifier.")
	var replayed_after_clear := _reenter_check()
	_check.expect(not replayed_after_clear.is_empty()
		and bool(replayed_after_clear.get("reused", false)),
		"E: the recorded attempt was rolled again after the flag changed.")
	_check.expect(int(replayed_after_clear.get("total", -1)) == int(result_b.get("total", -2))
		and int(replayed_after_clear.get("modifier", -1)) == 1,
		"E: a past attempt was re-priced after the flag changed (%s, modifier %s)."
		% [str(replayed_after_clear.get("total")), str(replayed_after_clear.get("modifier"))])
	_check.expect(bool(replayed_after_clear.get("success", false)) == true,
		"E: the historical outcome changed with the flag.")

	if _check.failures.is_empty():
		Harness.finish(self, _check.failures,
			"the duty-sheet loop held from failed look to reloaded record.")
	else:
		Harness.finish(self, _check.failures, "")


# --- content ---------------------------------------------------------------------------------


## The shipped check node, its two branches, and the office inspection, parsed
## from the JSON the game reads. This pins the content contract the phases
## assert against; it never applies anything.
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
	var bad_end_node: Variant = null
	for entry: Variant in (node_list as Array):
		if not (entry is Dictionary):
			continue
		var node_id := String((entry as Dictionary).get("id", ""))
		if node_id == String(CHECK_NODE):
			check_node = entry
		elif node_id == "ps_ledger_ok":
			ok_node = entry
		elif node_id == "ps_ledger_bad_2":
			bad_end_node = entry
	if not (check_node is Dictionary) or not (ok_node is Dictionary) \
			or not (bad_end_node is Dictionary):
		_check.fail("content: ps_ledger_check / ps_ledger_ok / ps_ledger_bad_2 are missing.")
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
	var modifiers: Variant = (check as Dictionary).get("modifiers", [])
	if not (modifiers is Array) or (modifiers as Array).size() != 1 \
			or String(((modifiers as Array)[0] as Dictionary).get("flag", "")) != String(SEEN_FLAG) \
			or int(((modifiers as Array)[0] as Dictionary).get("value", 0)) != 1:
		_check.fail("content: the check's only modifier is no longer seen:staff_office_rota +1.")
		return {}
	# The success branch is the three effects the loop relies on; this test
	# asserts they landed because the runtime applied them, and this asserts the
	# authored list still names them.
	var effects: Variant = (ok_node as Dictionary).get("effects", [])
	if not (effects is Array) or (effects as Array).size() != 3 \
			or String(((effects as Array)[0] as Dictionary).get("flag", "")) != String(ROTA_FLAG) \
			or String(((effects as Array)[1] as Dictionary).get("flag", "")) != String(CHECKED_FLAG) \
			or String(((effects as Array)[2] as Dictionary).get("entry_id", "")) != String(ROTA_ENTRY):
		_check.fail("content: the success effects are no longer rota_read + checked + pg_rota_read: %s"
			% JSON.stringify(effects))
		return {}
	var bad_effects: Variant = (bad_end_node as Dictionary).get("effects", [])
	var bad_names: Array = []
	for effect: Dictionary in bad_effects:
		bad_names.append(String(effect.get("flag", effect.get("entry_id", ""))))
	if not bad_names.has(String(SMUDGED_FLAG)) or not bad_names.has(String(FAILURE_ENTRY)):
		_check.fail("content: the failure branch no longer records the smudged sheet: %s"
			% str(bad_names))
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
	return {"check": check, "ok": ok_node, "bad_end": bad_end_node}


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
		# The save restore inside OpeningSequence still runs - that is phase D.
		sequence.set("autostart", false)
	root.add_child(_main)
	await _frames(3)
	_dialogue = _main.get_node_or_null(^"DialogueController") as DialogueController
	_sequence = _main.get_node_or_null(^"OpeningSequence") as OpeningSequence
	if _dialogue == null:
		_check.fail("boot: DialogueController not found.")
		return
	if sequence != null:
		sequence.call("allow_player_control")
	_panel = _dialogue.get_node_or_null(_dialogue.panel_path) as DialoguePanel
	if _panel == null:
		_check.fail("boot: DialoguePanel not found at %s." % str(_dialogue.panel_path))
		_dialogue = null
		return
	# The tests read whole lines, never the typewriter effect.
	_panel.set_reveal_speed(0.0)
	# Passive inner voices react to lines the player sees; a reaction that lands
	# between the check and its branch would be this test's last line instead of
	# the authored one. The visual capture switches the director off for the
	# same reason.
	var voice := _main.get_node_or_null("InnerVoiceDirector")
	if voice != null:
		voice.set_process(false)


## Plays `pg_shed` the way the shed door does - `DialogueController.play_conversation`
## - picks `pick` at the choice point (ps_2), drains to the end, and returns what
## the player would see: the ids the choice point offered, the check result the
## runtime holds, and the last line that was on screen.
func _play_shed(pick: StringName) -> Dictionary:
	var outcome := {"ids": [], "check": {}, "last_line": "", "lines": []}
	if not _dialogue.play_conversation(CHECK_CONV):
		_check.fail("play: %s could not be started." % CHECK_CONV)
		return outcome
	await _frames(2)
	var offered: Array[StringName] = []
	var captured := false
	var last_line := ""
	var lines: Array[String] = []
	var steps := 0
	while _dialogue.is_busy() and steps < 120:
		steps += 1
		var line: Dictionary = _dialogue.get_current_line()
		if not String(line.get("text", "")).is_empty():
			last_line = String(line["text"])
			if lines.is_empty() or lines[-1] != last_line:
				lines.append(last_line)
		if _dialogue.has_pending_choices():
			var available := _dialogue.get_runtime().get_available_choice_ids()
			if not captured:
				offered = available.duplicate()
				captured = true
			var index := available.find(pick)
			if index < 0:
				_check.fail("play: '%s' was not on offer (had %s)." % [pick, str(available)])
				break
			_dialogue.select_choice(index)
		else:
			_dialogue.advance_presentation()
		await _frames(1)
	if _dialogue.is_busy():
		_check.fail("play: the conversation never finished draining.")
	else:
		await _frames(2)
	outcome["ids"] = offered
	var check_result: Dictionary = _dialogue.get_runtime().get_last_check()
	outcome["check"] = check_result.duplicate(true)
	outcome["last_line"] = last_line
	outcome["lines"] = lines
	return outcome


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


## Re-enters the shipped check node through a fresh `DialogueRuntime` - the same
## class the controller drives, pointed at the node by the in-memory start
## override `dialogue_check_test` uses - and returns what it reports. The record
## it replays is the one the runtime wrote during play; nothing here writes one.
func _reenter_check() -> Dictionary:
	var library := DialogueLibrary.load_all(_abilities)
	if not library.is_valid():
		_check.fail("reenter: dialogue library failed to reload: %s" % library.describe_errors())
		return {}
	var graph := library.get_graph(CHECK_CONV)
	if graph == null:
		_check.fail("reenter: pg_shed graph is missing.")
		return {}
	var conversation := graph.get_conversation(CHECK_CONV)
	var original := conversation.start_id
	conversation.start_id = CHECK_NODE # In-memory fixture; never write the authored table.
	var runtime := DialogueRuntime.new(
		_state, _narrative, null, _abilities, CheckResolver.new(_seed)
	)
	var started := runtime.start(graph, CHECK_CONV)
	conversation.start_id = original
	if not started:
		_check.fail("reenter: could not start at %s." % CHECK_NODE)
		return {}
	return runtime.get_last_check().duplicate(true)


## Opens the real pause menu's notebook on the Compare tab and reads it back:
## the row ids the panel would draw, and whether the duty_sheets card is among
## them. The same path the visual capture photographs.
func _notebook() -> Dictionary:
	var result := {"rows": [] as Array, "card": false}
	if _dialogue != null and _dialogue.is_busy():
		var steps := 0
		while _dialogue.is_busy() and steps < 60:
			steps += 1
			if _dialogue.has_pending_choices():
				_dialogue.select_choice(0)
			else:
				_dialogue.advance_presentation()
			await _frames(1)
	var menu := _main.get_node_or_null("PauseMenu") as PauseMenu
	if menu == null:
		_check.fail("notebook: the pause menu is missing.")
		return result
	menu.open_journal(true)
	await _frames(3)
	var journal := menu.get_journal_panel()
	if journal == null or not journal.is_open():
		_check.fail("notebook: the notebook did not open.")
		menu.close()
		return result
	journal.set_filter(JournalPage.COMPARE)
	await _frames(2)
	result["rows"] = journal.get_row_ids()
	result["card"] = journal.find_child("Comparison_duty_sheets", true, false) != null
	menu.close()
	await _frames(2)
	return result


## The notebook's Compare rows, without the panel (the compose step the panel
## itself calls). Used where an *empty* pair is the assertion.
func _notebook_rows() -> Array:
	var page := JournalPage.compose(
		_narrative.get_entries(), _catalog, L10n.current, JournalPage.COMPARE
	)
	return JournalPage.row_ids(page)


## The authored observation text, read from the inspection file the game reads.
func _office_text() -> String:
	var data: Variant = JSON.parse_string(FileAccess.get_file_as_string(INSPECTION_JSON))
	if not (data is Dictionary) or not ((data as Dictionary).has(String(OFFICE_INSPECTION))):
		return ""
	var inspection: Variant = (data as Dictionary)[String(OFFICE_INSPECTION)]
	if not (inspection is Dictionary):
		return ""
	return String((inspection as Dictionary).get("text", ""))


func _success_text() -> String:
	return _node_text("ps_ledger_ok")


func _failure_end_text() -> String:
	return _node_text("ps_ledger_bad_2")


func _node_text(node_id: String) -> String:
	var data: Variant = JSON.parse_string(FileAccess.get_file_as_string(PLAYGROUND_JSON))
	if not (data is Dictionary):
		return ""
	var conversations: Dictionary = (data as Dictionary).get("conversations", {})
	var shed: Variant = conversations.get(String(CHECK_CONV), null)
	if not (shed is Dictionary):
		return ""
	for entry: Variant in ((shed as Dictionary).get("nodes", []) as Array):
		if entry is Dictionary and String((entry as Dictionary).get("id", "")) == node_id:
			return String((entry as Dictionary).get("text", ""))
	return ""


# --- assertions -------------------------------------------------------------------------------


func _entry_count(entry_id: StringName) -> int:
	var count := 0
	for entry: NarrativeEntry in _narrative.get_entries():
		if entry.entry_id == entry_id:
			count += 1
	return count


## A seed whose dice show `wanted` on this check, found through the resolver's
## own faces table - the test never calls roll() to fish for one.
func _seed_for_die(key: String, wanted: int) -> int:
	for candidate: int in range(512):
		if CheckResolver.new(candidate).dice_total_for(key) == wanted:
			return candidate
	_check.fail("seed: no seed in 0..511 rolls %d for %s." % [wanted, key])
	return -1


func _expected_die() -> int:
	return CheckResolver.new(_seed).dice_total_for(CHECK_KEY)


func _stage(label: String) -> void:
	print("duty_sheets_loop_test: %s" % label)


func _frames(count: int) -> void:
	for _index in count:
		await process_frame
