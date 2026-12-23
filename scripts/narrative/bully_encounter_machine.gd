class_name BullyEncounterMachine
extends RefCounted
## State machine for the prologue truancy bully encounter (#534).
## Evaluates Q familiarity divergence and the 4 player response branches using
## external JSON config (`data/story/bully_encounter.json`) and lightweight
## probability checks (no physical dice animation, no fabricated prose).

const CONFIG_PATH := "res://data/story/bully_encounter.json"
const RhizomeState = preload("res://scripts/narrative/prologue_rhizome_state.gd")

const BRANCH_ORDER: Array[String] = [
	"comply",
	"reason_check",
	"flee",
	"adult_counterattack",
]

static var _cache: Dictionary = {}


static func load_config(force_reload: bool = false) -> Dictionary:
	if not force_reload and not _cache.is_empty():
		return _cache
	if not FileAccess.file_exists(CONFIG_PATH):
		push_warning("BullyEncounterMachine: missing config %s" % CONFIG_PATH)
		return {}
	var raw := FileAccess.get_file_as_string(CONFIG_PATH)
	var parsed: Variant = JSON.parse_string(raw)
	if parsed is Dictionary:
		_cache = parsed
	return _cache


static func should_trigger(state: Node, location_id: StringName = &"corridor") -> bool:
	if state == null:
		return false
	var cfg := load_config()
	var trigger: Dictionary = cfg.get("trigger", {})
	var target_loc := StringName(String(trigger.get("location", "corridor")))
	if location_id != target_loc:
		return false
	var truancy_flag := StringName(String(trigger.get("requires_truancy_flag", "skipped_class")))
	if not bool(state.call("get_flag", truancy_flag, false)):
		return false
	if bool(state.call("get_flag", StoryFlags.BULLY_ENCOUNTER_DONE, false)):
		return false
	return RhizomeState.get_bully_status(state) == RhizomeState.BULLY_NONE


static func get_model_path() -> String:
	var cfg := load_config()
	var trigger: Dictionary = cfg.get("trigger", {})
	return String(trigger.get("model_path", "res://assets/models/classmates/court_classmate.glb"))


static func get_near_exit() -> StringName:
	var cfg := load_config()
	var trigger: Dictionary = cfg.get("trigger", {})
	return StringName(String(trigger.get("near_exit", "YardDoor")))


static func get_q_divergence_hook(state: Node) -> Dictionary:
	var cfg := load_config()
	var q_div: Dictionary = cfg.get("q_divergence", {})
	var assists := RhizomeState.q_will_assist(state)
	var key := String(
		q_div.get("assist_hook_key", "rhizome.bully.q.assist")
		if assists
		else q_div.get("stand_by_hook_key", "rhizome.bully.q.stand_by")
	)
	return {
		"q_assists": assists,
		"q_follows": RhizomeState.is_q_following(state),
		"hook_key": key,
		"text": L10n.t(key),
	}


static func list_choices() -> Array[Dictionary]:
	var cfg := load_config()
	var branches: Dictionary = cfg.get("branches", {})
	var result: Array[Dictionary] = []
	for branch_id in BRANCH_ORDER:
		if not branches.has(branch_id):
			continue
		var entry: Dictionary = branches[branch_id]
		var prompt_key := String(entry.get("prompt_key", ""))
		result.append({
			"id": branch_id,
			"prompt_key": prompt_key,
			"label": L10n.t(prompt_key),
			"check_voice": String(entry.get("check_voice", "")),
			"difficulty": int(entry.get("difficulty", 0)),
		})
	return result


static func compute_check_chance(voice_level: int, difficulty: int, q_assists: bool = false) -> float:
	var effective := voice_level + (1 if q_assists else 0)
	return clampf(0.5 + float(effective - difficulty) * 0.08, 0.05, 0.95)


static func resolve_branch(
	branch_id: String,
	state: Node,
	voice_level: int = 5,
	roll_override: float = -1.0
) -> Dictionary:
	var cfg := load_config()
	var branches: Dictionary = cfg.get("branches", {})
	if not branches.has(branch_id):
		return {"ok": false, "error": "unknown_branch", "branch_id": branch_id}
	var entry: Dictionary = branches[branch_id]
	var q_div := get_q_divergence_hook(state)
	var q_assists := bool(q_div.get("q_assists", false))
	var check_voice := String(entry.get("check_voice", ""))
	var difficulty := int(entry.get("difficulty", 0))

	var passed := true
	var chance := 1.0
	var roll := 0.0
	var outcome_key := String(entry.get("outcome_key", ""))
	var bully_status := String(entry.get("bully_status", RhizomeState.BULLY_HOSTILE))
	var destination_scene := ""
	var destination_spawn := ""
	var extra_hook_key := ""
	var duel_pending := false
	var team_match_ready := false

	if not check_voice.is_empty():
		chance = compute_check_chance(voice_level, difficulty, q_assists)
		roll = clampf(roll_override, 0.0, 1.0) if roll_override >= 0.0 else randf()
		passed = roll <= chance
		if passed:
			outcome_key = String(entry.get("success_key", ""))
			bully_status = String(entry.get("bully_status_success", RhizomeState.BULLY_HOSTILE))
			destination_scene = String(entry.get("destination_scene", ""))
			destination_spawn = String(entry.get("destination_spawn", ""))
			if branch_id == "reason_check":
				# Entering basketball duel does NOT trigger loss penalty yet.
				duel_pending = true
			elif branch_id == "adult_counterattack":
				team_match_ready = true
				extra_hook_key = String(entry.get("team_match_hook_key", ""))
		else:
			outcome_key = String(entry.get("fail_key", ""))
			bully_status = String(entry.get("bully_status_fail", RhizomeState.BULLY_HOSTILE))

	if state != null:
		RhizomeState.set_bully_status(state, bully_status)
		state.call("set_flag", StoryFlags.BULLY_ENCOUNTER_DONE, true)

	return {
		"ok": true,
		"branch_id": branch_id,
		"passed": passed,
		"check_voice": check_voice,
		"difficulty": difficulty,
		"chance": chance,
		"roll": roll,
		"q_assists": q_assists,
		"q_hook_key": String(q_div.get("hook_key", "")),
		"outcome_key": outcome_key,
		"outcome_text": L10n.t(outcome_key),
		"bully_status": bully_status,
		"destination_scene": destination_scene,
		"destination_spawn": destination_spawn,
		"duel_pending": duel_pending,
		"team_match_ready": team_match_ready,
		"extra_hook_key": extra_hook_key,
		"dead_end_hook": branch_id == "flee",
	}


## Resolves the basketball duel result AFTER entering the playground duel branch.
## Winning explicitly clears any prior penalty flag; losing applies the backboard rebound hook.
static func record_basketball_duel_outcome(state: Node, player_won: bool) -> Dictionary:
	var cfg := load_config()
	var reason: Dictionary = cfg.get("branches", {}).get("reason_check", {})
	var penalty_key := String(reason.get("loss_penalty_hook_key", "rhizome.bully.hook.backboard_rebound_penalty"))
	var penalty_applied := not player_won
	if state != null:
		state.call("set_flag", StoryFlags.BULLY_BASKETBALL_PENALTY, penalty_applied)
	return {
		"player_won": player_won,
		"penalty_applied": penalty_applied,
		"hook_key": penalty_key if penalty_applied else "",
		"text": L10n.t(penalty_key) if penalty_applied else "",
	}


## Executable transition helper into playground.tscn via the project's LocationHost.
static func transition_to_playground(location_host: Node, spawn_name: StringName = &"FromCorridor") -> bool:
	if location_host == null or not location_host.has_method("enter_location"):
		return false
	var cfg := load_config()
	var reason: Dictionary = cfg.get("branches", {}).get("reason_check", {})
	var scene_path := String(reason.get("destination_scene", "res://scenes/locations/playground/playground.tscn"))
	var spawn := spawn_name if not String(spawn_name).is_empty() else StringName(String(reason.get("destination_spawn", "FromCorridor")))
	location_host.call("enter_location", scene_path, spawn)
	return true
