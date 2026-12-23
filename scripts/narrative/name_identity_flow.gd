class_name NameIdentityFlow
extends RefCounted
## Controller for Teacher N's 3-way name-question response flow (#535).
## Routes `unknown`, `custom_fake`, and `ignored` into GameState, resolves archive
## entrance hooks (including Q accompaniment vs. solo), and provides a pure
## read-only helper for the Computer Room CRT user echo.

const CONFIG_PATH := "res://data/story/name_identity_flow.json"
const RhizomeState = preload("res://scripts/narrative/prologue_rhizome_state.gd")

const CHOICE_ORDER: Array[String] = [
	"ask_own_name",
	"custom_fake",
	"pretend_unheard",
]

static var _cache: Dictionary = {}


static func load_config(force_reload: bool = false) -> Dictionary:
	if not force_reload and not _cache.is_empty():
		return _cache
	if not FileAccess.file_exists(CONFIG_PATH):
		push_warning("NameIdentityFlow: missing config %s" % CONFIG_PATH)
		return {}
	var raw := FileAccess.get_file_as_string(CONFIG_PATH)
	var parsed: Variant = JSON.parse_string(raw)
	if parsed is Dictionary:
		_cache = parsed
	return _cache


static func max_custom_name_length() -> int:
	var cfg := load_config()
	return maxi(1, int(cfg.get("custom_name_max_length", 24)))


static func sanitize_custom_name(raw_name: String) -> String:
	var cleaned := raw_name.replace("\n", " ").replace("\r", " ").replace("\t", " ").strip_edges()
	var limit := max_custom_name_length()
	if cleaned.length() > limit:
		cleaned = cleaned.substr(0, limit).strip_edges()
	return cleaned


static func list_choices() -> Array[Dictionary]:
	var cfg := load_config()
	var choices: Dictionary = cfg.get("choices", {})
	var out: Array[Dictionary] = []
	for cid in CHOICE_ORDER:
		if not choices.has(cid):
			continue
		var item: Dictionary = choices[cid]
		var prompt_key := String(item.get("prompt_key", ""))
		out.append({
			"id": cid,
			"prompt_key": prompt_key,
			"label": L10n.t(prompt_key),
			"name_mode": String(item.get("name_mode", "unset")),
			"activates_quest": bool(item.get("activates_quest", false)),
		})
	return out


static func apply_choice(choice_id: String, state: Node, custom_name: String = "") -> Dictionary:
	var cfg := load_config()
	var choices: Dictionary = cfg.get("choices", {})
	if not choices.has(choice_id):
		return {"ok": false, "error": "unknown_choice", "choice_id": choice_id}
	var item: Dictionary = choices[choice_id]
	var mode := String(item.get("name_mode", "unset"))

	if choice_id == "custom_fake":
		var cleaned := sanitize_custom_name(custom_name)
		if cleaned.is_empty():
			return {"ok": false, "error": "empty_name", "choice_id": choice_id}
		if state != null:
			RhizomeState.set_name_mode(state, mode, cleaned)
			state.call("set_flag", StoryFlags.NAME_QUEST_ACTIVE, false)
			state.call("set_flag", StoryFlags.ARCHIVE_NAME_MISMATCH_SEEN, false)
		return {
			"ok": true,
			"choice_id": choice_id,
			"name_mode": mode,
			"custom_name": cleaned,
			"quest_active": false,
			"archive_mismatch_armed": true,
		}

	if choice_id == "ask_own_name":
		var q_accompanies := RhizomeState.should_q_accompany_archive(state)
		if state != null:
			RhizomeState.set_name_mode(state, mode, "")
			state.call("set_flag", StoryFlags.NAME_QUEST_ACTIVE, true)
			state.call("set_flag", StoryFlags.ARCHIVE_NAME_MISMATCH_SEEN, false)
		var q_joke_key := String(item.get("q_joke_hook_key", "rhizome.name.q.joke_tease"))
		var route_hook_key := String(
			item.get("q_accompany_hook_key", "rhizome.name.q.accompany_archive")
			if q_accompanies
			else item.get("solo_archive_hook_key", "rhizome.name.solo_archive")
		)
		var quest_key := String(item.get("quest_title_key", "rhizome.name.quest.find_name"))
		return {
			"ok": true,
			"choice_id": choice_id,
			"name_mode": mode,
			"custom_name": "",
			"quest_active": true,
			"quest_title_key": quest_key,
			"quest_title": L10n.t(quest_key),
			"q_accompanies": q_accompanies,
			"q_joke_hook_key": q_joke_key,
			"route_hook_key": route_hook_key,
			"route_hook_text": L10n.t(route_hook_key),
		}

	# pretend_unheard -> ignored
	if state != null:
		RhizomeState.set_name_mode(state, mode, "")
		state.call("set_flag", StoryFlags.NAME_QUEST_ACTIVE, false)
		state.call("set_flag", StoryFlags.ARCHIVE_NAME_MISMATCH_SEEN, false)
	return {
		"ok": true,
		"choice_id": choice_id,
		"name_mode": mode,
		"custom_name": "",
		"quest_active": false,
	}


static func evaluate_archive_entrance(state: Node) -> Dictionary:
	var cfg := load_config()
	var hooks: Dictionary = cfg.get("archive_hooks", {})
	var mode := RhizomeState.get_name_mode(state)
	var custom := RhizomeState.get_custom_name(state)
	var q_accompanies := RhizomeState.should_q_accompany_archive(state)

	if mode == "custom_fake" and not custom.is_empty():
		if state != null:
			state.call("set_flag", StoryFlags.ARCHIVE_NAME_MISMATCH_SEEN, true)
		var key := String(hooks.get("custom_fake_mismatch_key", "rhizome.name.archive.mismatch_hook"))
		return {
			"hook_type": "mismatch",
			"hook_key": key,
			"text": L10n.t(key),
			"custom_name": custom,
			"q_accompanies": q_accompanies,
		}
	if mode == "found":
		return {
			"hook_type": "found",
			"hook_key": "",
			"text": "",
			"custom_name": "",
			"q_accompanies": q_accompanies,
		}
	if mode == "unknown":
		var key := String(hooks.get("unknown_quest_entry_key", "rhizome.name.archive.quest_entry_hook"))
		return {
			"hook_type": "quest_entry",
			"hook_key": key,
			"text": L10n.t(key),
			"custom_name": "",
			"q_accompanies": q_accompanies,
		}
	var fallback_key := String(hooks.get("ignored_entry_key", "rhizome.name.archive.ignored_hook"))
	return {
		"hook_type": "ignored",
		"hook_key": fallback_key,
		"text": L10n.t(fallback_key),
		"custom_name": "",
		"q_accompanies": q_accompanies,
	}


static func get_computer_room_user_echo(state: Node) -> String:
	if state == null:
		return ""
	if RhizomeState.get_name_mode(state) != "custom_fake":
		return ""
	return sanitize_custom_name(RhizomeState.get_custom_name(state))
