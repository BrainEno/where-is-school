class_name PrologueRhizomeState
extends RefCounted
## Unified, validated facade over GameState for the prologue rhizome contract (#532).
##
## All prologue modules (B fantasy, stereotypes, bully encounter, N name quest, CRT update
## cascade) read and write shared relationship, identity and posture state through this
## contract rather than coupling directly to each other.

const CONFIG_PATH := "res://data/story/prologue_rhizome.json"

const BULLY_NONE := "none"
const BULLY_HOSTILE := "hostile"
const BULLY_BASKETBALL_DUEL := "basketball_duel"
const BULLY_SIDEKICK := "sidekick"
const VALID_BULLY_STATUSES: Array[String] = [
	BULLY_NONE,
	BULLY_HOSTILE,
	BULLY_BASKETBALL_DUEL,
	BULLY_SIDEKICK,
]

const NAME_UNKNOWN := "unknown"
const NAME_CUSTOM_FAKE := "custom_fake"
const NAME_IGNORED := "ignored"
const NAME_FOUND := "found"
const VALID_NAME_MODES: Array[String] = [
	NAME_UNKNOWN,
	NAME_CUSTOM_FAKE,
	NAME_IGNORED,
	NAME_FOUND,
]

const FANTASY_SKIPPED := "skipped"
const FANTASY_CONVENTIONAL := "conventional"
const FANTASY_ABSURD_SUCCESS := "absurd_success"
const FANTASY_ABSURD_FAIL := "absurd_fail"
const FANTASY_EXITED_EARLY := "exited_early"
const VALID_FANTASY_OUTCOMES: Array[String] = [
	"",
	FANTASY_SKIPPED,
	FANTASY_CONVENTIONAL,
	FANTASY_ABSURD_SUCCESS,
	FANTASY_ABSURD_FAIL,
	FANTASY_EXITED_EARLY,
]

const POPUP_NONE := ""
const POPUP_REFUSED_10 := "refused_10"
const POPUP_HARD_POWER_OFF := "hard_power_off"
const VALID_POPUP_EXIT_MODES: Array[String] = [
	POPUP_NONE,
	POPUP_REFUSED_10,
	POPUP_HARD_POWER_OFF,
]

var _config: Dictionary = {}


func _init(config_override: Dictionary = {}) -> void:
	if not config_override.is_empty():
		_config = config_override.duplicate(true)
	else:
		_config = load_config()


static func load_config(path: String = CONFIG_PATH) -> Dictionary:
	if not FileAccess.file_exists(path):
		return {}
	var raw := FileAccess.get_file_as_string(path)
	var parsed: Variant = JSON.parse_string(raw)
	if parsed is Dictionary:
		return parsed as Dictionary
	return {}


func follow_threshold() -> int:
	var q_cfg: Dictionary = _config.get("q_familiarity", {})
	return int(q_cfg.get("follow_threshold", 2))


func assist_threshold() -> int:
	var q_cfg: Dictionary = _config.get("q_familiarity", {})
	return int(q_cfg.get("assist_threshold", 3))


func archive_accompany_threshold() -> int:
	var q_cfg: Dictionary = _config.get("q_familiarity", {})
	return int(q_cfg.get("archive_accompany_threshold", 2))


func min_familiarity() -> int:
	var q_cfg: Dictionary = _config.get("q_familiarity", {})
	return int(q_cfg.get("min", -10))


func max_familiarity() -> int:
	var q_cfg: Dictionary = _config.get("q_familiarity", {})
	return int(q_cfg.get("max", 20))


func get_q_familiarity(state: Node) -> int:
	if state == null:
		return 0
	return clampi(int(state.get_flag(StoryFlags.Q_FAMILIARITY, 0)), min_familiarity(), max_familiarity())


func set_q_familiarity(state: Node, value: int) -> int:
	var clamped := clampi(value, min_familiarity(), max_familiarity())
	if state != null:
		state.set_flag(StoryFlags.Q_FAMILIARITY, clamped)
	return clamped


func adjust_q_familiarity(state: Node, delta: int) -> int:
	return set_q_familiarity(state, get_q_familiarity(state) + delta)


func is_q_following(state: Node) -> bool:
	if state == null:
		return false
	return bool(state.get_flag(StoryFlags.Q_FOLLOWING, false))


func set_q_following(state: Node, following: bool) -> void:
	if state != null:
		state.set_flag(StoryFlags.Q_FOLLOWING, following)


func evaluate_q_follow(state: Node) -> bool:
	var follows := get_q_familiarity(state) >= follow_threshold()
	set_q_following(state, follows)
	return follows


func should_q_assist(state: Node) -> bool:
	return is_q_following(state) and get_q_familiarity(state) >= assist_threshold()


func should_q_accompany_archive(state: Node) -> bool:
	return get_q_familiarity(state) >= archive_accompany_threshold()


func get_bully_status(state: Node) -> String:
	if state == null:
		return BULLY_NONE
	var value := String(state.get_flag(StoryFlags.BULLY_STATUS, BULLY_NONE))
	return value if VALID_BULLY_STATUSES.has(value) else BULLY_NONE


func set_bully_status(state: Node, status: String) -> bool:
	if not VALID_BULLY_STATUSES.has(status):
		push_error("PrologueRhizomeState: invalid bully_status '%s'." % status)
		return false
	if state != null:
		state.set_flag(StoryFlags.BULLY_STATUS, status)
	return true


func get_name_mode(state: Node) -> String:
	if state == null:
		return ""
	var value := String(state.get_flag(StoryFlags.NAME_MODE, ""))
	return value if VALID_NAME_MODES.has(value) else ""


func set_name_mode(state: Node, mode: String) -> bool:
	if not VALID_NAME_MODES.has(mode):
		push_error("PrologueRhizomeState: invalid name_mode '%s'." % mode)
		return false
	if state != null:
		state.set_flag(StoryFlags.NAME_MODE, mode)
	return true


func get_custom_name(state: Node) -> String:
	if state == null:
		return ""
	return String(state.get_flag(StoryFlags.CUSTOM_NAME, "")).strip_edges()


func set_custom_name(state: Node, raw_name: String, max_len: int = 24) -> String:
	var cleaned := raw_name.strip_edges()
	if cleaned.length() > max_len:
		cleaned = cleaned.substr(0, max_len)
	if state != null:
		state.set_flag(StoryFlags.CUSTOM_NAME, cleaned)
	return cleaned


func get_b_fantasy_outcome(state: Node) -> String:
	if state == null:
		return ""
	var value := String(state.get_flag(StoryFlags.B_FANTASY_OUTCOME, ""))
	return value if VALID_FANTASY_OUTCOMES.has(value) else ""


func set_b_fantasy_outcome(state: Node, outcome: String) -> bool:
	if not VALID_FANTASY_OUTCOMES.has(outcome):
		push_error("PrologueRhizomeState: invalid b_fantasy_outcome '%s'." % outcome)
		return false
	if state != null:
		state.set_flag(StoryFlags.B_FANTASY_OUTCOME, outcome)
	return true


func get_popup_exit_mode(state: Node) -> String:
	if state == null:
		return POPUP_NONE
	var value := String(state.get_flag(StoryFlags.POPUP_EXIT_MODE, POPUP_NONE))
	return value if VALID_POPUP_EXIT_MODES.has(value) else POPUP_NONE


func set_popup_exit_mode(state: Node, mode: String) -> bool:
	if not VALID_POPUP_EXIT_MODES.has(mode):
		push_error("PrologueRhizomeState: invalid popup_exit_mode '%s'." % mode)
		return false
	if state != null:
		state.set_flag(StoryFlags.POPUP_EXIT_MODE, mode)
	return true


func ensure_defaults(state: Node) -> void:
	if state == null:
		return
	if not state.has_flag(StoryFlags.Q_FAMILIARITY):
		state.set_flag(StoryFlags.Q_FAMILIARITY, 0)
	if not state.has_flag(StoryFlags.Q_FOLLOWING):
		state.set_flag(StoryFlags.Q_FOLLOWING, false)
	if not state.has_flag(StoryFlags.BULLY_STATUS):
		state.set_flag(StoryFlags.BULLY_STATUS, BULLY_NONE)


func snapshot_summary(state: Node) -> Dictionary:
	return {
		"q_familiarity": get_q_familiarity(state),
		"q_following": is_q_following(state),
		"bully_status": get_bully_status(state),
		"name_mode": get_name_mode(state),
		"custom_name": get_custom_name(state),
		"b_fantasy_outcome": get_b_fantasy_outcome(state),
		"popup_exit_mode": get_popup_exit_mode(state),
		"name_quest_active": bool(state.get_flag(StoryFlags.NAME_QUEST_ACTIVE, false)) if state != null else false,
		"archive_name_mismatch_seen": bool(state.get_flag(StoryFlags.ARCHIVE_NAME_MISMATCH_SEEN, false)) if state != null else false,
		"bully_encounter_done": bool(state.get_flag(StoryFlags.BULLY_ENCOUNTER_DONE, false)) if state != null else false,
		"bully_basketball_penalty": bool(state.get_flag(StoryFlags.BULLY_BASKETBALL_PENALTY, false)) if state != null else false,
	}
