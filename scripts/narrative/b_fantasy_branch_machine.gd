class_name BFantasyBranchMachine
extends RefCounted
## Five-path state machine for biology teacher B's active fantasy (#532).
##
## Uses the six-voice system (`imagination`) with lightweight probability resolution
## (no physical dice animation, no deprecated road-sense, no seventh attribute).
## All player-facing strings come from external `text_key`s in `data/story/b_fantasy_branches.json`.

const CONFIG_PATH := "res://data/story/b_fantasy_branches.json"
const REQUIRED_VOICE := "imagination"

var _config: Dictionary = {}
var _in_fantasy := false
var _last_result: Dictionary = {}


func _init(config_override: Dictionary = {}) -> void:
	if not config_override.is_empty():
		_config = config_override.duplicate(true)
	else:
		_config = load_config()


static func load_config(path: String = CONFIG_PATH) -> Dictionary:
	if not FileAccess.file_exists(path):
		return {}
	var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string(path))
	return parsed as Dictionary if parsed is Dictionary else {}


func get_check_voice() -> String:
	var voice := String(_config.get("check_voice", REQUIRED_VOICE))
	return voice if voice == REQUIRED_VOICE else REQUIRED_VOICE


func uses_physical_dice() -> bool:
	return false


func is_in_fantasy() -> bool:
	return _in_fantasy


func get_last_result() -> Dictionary:
	return _last_result.duplicate(true)


func begin_fantasy() -> void:
	_in_fantasy = true


func skip_fantasy(state: Node) -> Dictionary:
	_in_fantasy = false
	if state != null:
		state.set_flag(StoryFlags.EXPECTATION_SKIPPED, true)
	PrologueRhizomeState.set_b_fantasy_outcome(state, PrologueRhizomeState.FANTASY_SKIPPED)
	var branch := _branch_cfg("skipped")
	_last_result = {
		"outcome": PrologueRhizomeState.FANTASY_SKIPPED,
		"text_key": String(branch.get("response_key", "rhizome.b_fantasy.hook.skipped")),
		"cue": String(branch.get("cue", "none")),
		"returned_to_classroom": true,
	}
	return get_last_result()


func choose_conventional(state: Node) -> Dictionary:
	_in_fantasy = true
	if state != null:
		state.set_flag(StoryFlags.EXPECTATION_PLAYED, true)
	PrologueRhizomeState.set_b_fantasy_outcome(state, PrologueRhizomeState.FANTASY_CONVENTIONAL)
	var branch := _branch_cfg("conventional")
	var hooks: Array = branch.get("authority_hooks", [])
	_last_result = {
		"outcome": PrologueRhizomeState.FANTASY_CONVENTIONAL,
		"text_key": String(branch.get("response_key", "rhizome.b_fantasy.hook.conventional")),
		"authority_hooks": hooks.duplicate(true),
		"cue": String(branch.get("cue", "authority_pressure")),
		"returned_to_classroom": false,
	}
	return get_last_result()


## Lightweight 2d6 + imagination + flag modifiers >= difficulty probability check.
## `roll_override` (> 0) provides deterministic testing without physical dice.
func choose_absurd(
	state: Node,
	imagination_score: int,
	roll_override: int = -1,
	irony_index: int = 0
) -> Dictionary:
	_in_fantasy = true
	var check_cfg: Dictionary = _config.get("absurd_check", {})
	var difficulty := int(check_cfg.get("difficulty", 9))
	var mod_total := 0
	var active_mods: Array[Dictionary] = []
	for mod_raw: Variant in check_cfg.get("modifiers", []):
		if not (mod_raw is Dictionary):
			continue
		var mod := mod_raw as Dictionary
		var flag_name := StringName(String(mod.get("flag", "")))
		if state != null and not String(flag_name).is_empty() and bool(state.get_flag(flag_name, false)):
			var delta := int(mod.get("delta", 0))
			mod_total += delta
			active_mods.append({
				"flag": String(flag_name),
				"delta": delta,
				"label_key": String(mod.get("label_key", "")),
			})

	var roll := roll_override if roll_override > 0 else (randi_range(1, 6) + randi_range(1, 6))
	var total := roll + imagination_score + mod_total
	var passed := total >= difficulty
	var outcome := (
		PrologueRhizomeState.FANTASY_ABSURD_SUCCESS if passed
		else PrologueRhizomeState.FANTASY_ABSURD_FAIL
	)
	if state != null:
		state.set_flag(StoryFlags.EXPECTATION_PLAYED, true)
	PrologueRhizomeState.set_b_fantasy_outcome(state, outcome)

	var branch := _branch_cfg(outcome)
	var irony_hook: Dictionary = {}
	if not passed:
		var irony_list: Array = branch.get("irony_hooks", [])
		if not irony_list.is_empty():
			var idx := posmod(irony_index, irony_list.size())
			irony_hook = (irony_list[idx] as Dictionary).duplicate(true)

	_last_result = {
		"outcome": outcome,
		"text_key": String(branch.get("response_key", "")),
		"cue": String(branch.get("cue", "")),
		"irony_hook": irony_hook,
		"check": {
			"voice": get_check_voice(),
			"roll": roll,
			"ability": imagination_score,
			"modifier_total": mod_total,
			"modifiers": active_mods,
			"total": total,
			"difficulty": difficulty,
			"passed": passed,
			"physical_dice": false,
		},
		"returned_to_classroom": false,
	}
	return get_last_result()


func exit_fantasy_early(state: Node) -> Dictionary:
	_in_fantasy = false
	if state != null:
		state.set_flag(StoryFlags.EXPECTATION_LEFT_EARLY, true)
		state.set_flag(StoryFlags.EXPECTATION_PLAYED, true)
	PrologueRhizomeState.set_b_fantasy_outcome(state, PrologueRhizomeState.FANTASY_EXITED_EARLY)
	var branch := _branch_cfg("exited_early")
	_last_result = {
		"outcome": PrologueRhizomeState.FANTASY_EXITED_EARLY,
		"text_key": String(branch.get("response_key", "rhizome.b_fantasy.hook.exited_early")),
		"cue": String(branch.get("cue", "fade_out")),
		"returned_to_classroom": true,
	}
	return get_last_result()


func _branch_cfg(key: String) -> Dictionary:
	var branches: Dictionary = _config.get("branches", {})
	var raw: Variant = branches.get(key, {})
	return raw as Dictionary if raw is Dictionary else {}
