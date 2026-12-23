class_name PrologueRhizomeState
extends RefCounted
## Validated static facade over `GameState` for the prologue rhizome flags (#532-#536).
## Keeps enum domains, familiarity bounds, and defaults anchored to
## `data/story/prologue_rhizome.json` without duplicating state outside `GameState`.

const CONFIG_PATH := "res://data/story/prologue_rhizome.json"

const BULLY_NONE := "none"
const BULLY_UNMET := "none"
const BULLY_HOSTILE := "hostile"
const BULLY_BASKETBALL_DUEL := "basketball_duel"
const BULLY_SIDEKICK := "sidekick"
const BULLY_STATUSES: Array[String] = [
	BULLY_NONE,
	BULLY_HOSTILE,
	BULLY_BASKETBALL_DUEL,
	BULLY_SIDEKICK,
]

const NAME_UNKNOWN := "unknown"
const NAME_CUSTOM_FAKE := "custom_fake"
const NAME_IGNORED := "ignored"
const NAME_FOUND := "found"
const NAME_MODES: Array[String] = [
	NAME_UNKNOWN,
	NAME_CUSTOM_FAKE,
	NAME_IGNORED,
	NAME_FOUND,
]

const FANTASY_NONE := ""
const FANTASY_SKIPPED := "skipped"
const FANTASY_CONVENTIONAL := "conventional"
const FANTASY_ABSURD_SUCCESS := "absurd_success"
const FANTASY_ABSURD_FAIL := "absurd_fail"
const FANTASY_EXITED_EARLY := "exited_early"
const FANTASY_OUTCOMES: Array[String] = [
	FANTASY_NONE,
	FANTASY_SKIPPED,
	FANTASY_CONVENTIONAL,
	FANTASY_ABSURD_SUCCESS,
	FANTASY_ABSURD_FAIL,
	FANTASY_EXITED_EARLY,
]

const POPUP_NONE := ""
const POPUP_REFUSED_10 := "refused_10"
const POPUP_HARD_POWER_OFF := "hard_power_off"
const POPUP_EXIT_MODES: Array[String] = [
	POPUP_NONE,
	POPUP_REFUSED_10,
	POPUP_HARD_POWER_OFF,
]

static var _cache: Dictionary = {}


static func load_config(path: String = CONFIG_PATH, force_reload: bool = false) -> Dictionary:
	if not force_reload and path == CONFIG_PATH and not _cache.is_empty():
		return _cache
	if not FileAccess.file_exists(path):
		return {}
	var raw := FileAccess.get_file_as_string(path)
	var parsed: Variant = JSON.parse_string(raw)
	if parsed is Dictionary:
		if path == CONFIG_PATH:
			_cache = parsed
		return parsed
	return {}


static func _familiarity_cfg() -> Dictionary:
	var cfg := load_config()
	var nested: Variant = cfg.get("q_familiarity", {})
	return nested as Dictionary if nested is Dictionary else {}


static func default_familiarity() -> int:
	return int(_familiarity_cfg().get("default", 0))


static func min_familiarity() -> int:
	return int(_familiarity_cfg().get("min", -10))


static func max_familiarity() -> int:
	return int(_familiarity_cfg().get("max", 20))


static func follow_threshold() -> int:
	return int(_familiarity_cfg().get("follow_threshold", 2))


static func assist_threshold() -> int:
	return int(_familiarity_cfg().get("assist_threshold", 3))


static func archive_accompany_threshold() -> int:
	return int(_familiarity_cfg().get("archive_accompany_threshold", 2))


static func allowed_bully_statuses() -> Array[String]:
	var raw: Variant = load_config().get("bully_statuses", [])
	if raw is Array and not (raw as Array).is_empty():
		var out: Array[String] = []
		for item: Variant in raw:
			out.append(String(item))
		return out
	return BULLY_STATUSES.duplicate()


static func allowed_name_modes() -> Array[String]:
	var raw: Variant = load_config().get("name_modes", [])
	if raw is Array and not (raw as Array).is_empty():
		var out: Array[String] = []
		for item: Variant in raw:
			out.append(String(item))
		return out
	return NAME_MODES.duplicate()


static func get_q_familiarity(state: Node) -> int:
	if state == null:
		return default_familiarity()
	var raw: Variant = state.call("get_flag", StoryFlags.Q_FAMILIARITY, default_familiarity())
	return clampi(int(raw), min_familiarity(), max_familiarity())


static func set_q_familiarity(state: Node, value: int) -> int:
	var clamped := clampi(value, min_familiarity(), max_familiarity())
	if state != null:
		state.call("set_flag", StoryFlags.Q_FAMILIARITY, clamped)
	return clamped


static func adjust_q_familiarity(state: Node, delta: int) -> int:
	return set_q_familiarity(state, get_q_familiarity(state) + delta)


static func is_q_following(state: Node) -> bool:
	if state == null:
		return false
	return bool(state.call("get_flag", StoryFlags.Q_FOLLOWING, false))


static func set_q_following(state: Node, following: bool) -> void:
	if state != null:
		state.call("set_flag", StoryFlags.Q_FOLLOWING, following)


static func evaluate_q_follow(state: Node) -> bool:
	var following := get_q_familiarity(state) >= follow_threshold()
	set_q_following(state, following)
	return following


## Assist is strictly governed by `assist_threshold` (3), never conflated with `q_following` (2).
static func q_will_assist(state: Node) -> bool:
	return get_q_familiarity(state) >= assist_threshold()


static func should_q_assist(state: Node) -> bool:
	return q_will_assist(state)


## Archive accompaniment is strictly governed by `archive_accompany_threshold` (2).
static func should_q_accompany_archive(state: Node) -> bool:
	return get_q_familiarity(state) >= archive_accompany_threshold()


static func get_bully_status(state: Node) -> String:
	if state == null:
		return BULLY_NONE
	var value := String(state.call("get_flag", StoryFlags.BULLY_STATUS, BULLY_NONE))
	if value == "unmet":
		return BULLY_NONE
	return value if allowed_bully_statuses().has(value) else BULLY_NONE


static func set_bully_status(state: Node, status: String) -> bool:
	if not allowed_bully_statuses().has(status):
		return false
	if state != null:
		state.call("set_flag", StoryFlags.BULLY_STATUS, status)
	return true


static func get_name_mode(state: Node) -> String:
	if state == null:
		return NAME_UNKNOWN
	var value := String(state.call("get_flag", StoryFlags.NAME_MODE, NAME_UNKNOWN))
	return value if allowed_name_modes().has(value) else NAME_UNKNOWN


static func set_name_mode(state: Node, mode: String, custom_name: String = "") -> bool:
	if not allowed_name_modes().has(mode):
		return false
	if state != null:
		state.call("set_flag", StoryFlags.NAME_MODE, mode)
		if mode == NAME_CUSTOM_FAKE:
			set_custom_name(state, custom_name)
		elif custom_name.is_empty():
			state.call("set_flag", StoryFlags.CUSTOM_NAME, "")
	return true


static func get_custom_name(state: Node) -> String:
	if state == null:
		return ""
	return String(state.call("get_flag", StoryFlags.CUSTOM_NAME, ""))


static func set_custom_name(state: Node, raw_name: String, max_len: int = 24) -> String:
	var cleaned := raw_name.replace("\n", " ").replace("\r", " ").replace("\t", " ").strip_edges()
	if cleaned.length() > max_len:
		cleaned = cleaned.substr(0, max_len).strip_edges()
	if state != null:
		state.call("set_flag", StoryFlags.CUSTOM_NAME, cleaned)
	return cleaned


static func get_b_fantasy_outcome(state: Node) -> String:
	if state == null:
		return FANTASY_NONE
	var value := String(state.call("get_flag", StoryFlags.B_FANTASY_OUTCOME, FANTASY_NONE))
	return value if FANTASY_OUTCOMES.has(value) else FANTASY_NONE


static func set_b_fantasy_outcome(state: Node, outcome: String) -> bool:
	if not FANTASY_OUTCOMES.has(outcome):
		return false
	if state != null:
		state.call("set_flag", StoryFlags.B_FANTASY_OUTCOME, outcome)
	return true


static func get_popup_exit_mode(state: Node) -> String:
	if state == null:
		return POPUP_NONE
	var value := String(state.call("get_flag", StoryFlags.POPUP_EXIT_MODE, POPUP_NONE))
	return value if POPUP_EXIT_MODES.has(value) else POPUP_NONE


static func set_popup_exit_mode(state: Node, mode: String) -> bool:
	if not POPUP_EXIT_MODES.has(mode):
		return false
	if state != null:
		state.call("set_flag", StoryFlags.POPUP_EXIT_MODE, mode)
	return true


static func ensure_defaults(state: Node) -> void:
	if state == null:
		return
	set_q_familiarity(state, get_q_familiarity(state))
	set_q_following(state, is_q_following(state))
	set_bully_status(state, get_bully_status(state))
	set_name_mode(state, get_name_mode(state), get_custom_name(state))
	set_b_fantasy_outcome(state, get_b_fantasy_outcome(state))
	set_popup_exit_mode(state, get_popup_exit_mode(state))


static func snapshot_summary(state: Node) -> Dictionary:
	return {
		"q_familiarity": get_q_familiarity(state),
		"q_following": is_q_following(state),
		"q_will_assist": q_will_assist(state),
		"q_archive_accompany": should_q_accompany_archive(state),
		"bully_status": get_bully_status(state),
		"name_mode": get_name_mode(state),
		"custom_name": get_custom_name(state),
		"b_fantasy_outcome": get_b_fantasy_outcome(state),
		"popup_exit_mode": get_popup_exit_mode(state),
	}
