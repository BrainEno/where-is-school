class_name PassiveVoiceChoreographer
extends RefCounted
## Disco-style passive inner-voice interjection director.
##
## Coordinates when the protagonist's six inner voices (insight, scrutiny, echo,
## imagination, inference, resonance) chime in unsolicited during inspections,
## location entries, and conversation endings — preventing cacophony through:
##   1. Per-voice session budgets (`InnerAbilities.AbilityData.max_passive`)
##   2. Global and per-voice cooldown windows (driven by deterministic clock/step)
##   3. Once-rule persistence via GameState flags (`passive_fired:<rule_id>`)
##   4. Priority arbitration when multiple voices qualify on the same beat
##      (highest ability value + situational threshold margin wins; ties break
##      by authored rule order)
##
## Pure RefCounted logic with injected clock (`step_time(delta)`), so headless
## unit tests verify every budget, cooldown, arbitration, and whisper formatting
## rule deterministically without real wall-clock waits.

signal interjection_selected(interjection: Dictionary)
signal interjection_suppressed(rule_id: StringName, reason: String)

const DEFAULT_GLOBAL_COOLDOWN := 4.0
const DEFAULT_VOICE_COOLDOWN := 12.0
const PASSIVE_FLAG_PREFIX := "passive_fired:"

var _abilities: InnerAbilities = null
var _state: GameState = null
var _global_cooldown: float = DEFAULT_GLOBAL_COOLDOWN
var _voice_cooldown: float = DEFAULT_VOICE_COOLDOWN
var _clock: float = 0.0
var _last_global_fire: float = -9999.0
var _last_voice_fire: Dictionary = {}
var _session_counts: Dictionary = {}
var _history: Array[Dictionary] = []


func _init(
	abilities: InnerAbilities = null,
	state: GameState = null,
	global_cooldown: float = DEFAULT_GLOBAL_COOLDOWN,
	voice_cooldown: float = DEFAULT_VOICE_COOLDOWN
) -> void:
	_abilities = abilities
	_state = state
	_global_cooldown = maxf(global_cooldown, 0.0)
	_voice_cooldown = maxf(voice_cooldown, 0.0)


func configure(abilities: InnerAbilities, state: GameState) -> void:
	_abilities = abilities
	_state = state


func set_cooldowns(global_seconds: float, per_voice_seconds: float) -> void:
	_global_cooldown = maxf(global_seconds, 0.0)
	_voice_cooldown = maxf(per_voice_seconds, 0.0)


func step_time(delta: float) -> void:
	_clock += maxf(delta, 0.0)


func get_clock() -> float:
	return _clock


func reset_session() -> void:
	_clock = 0.0
	_last_global_fire = -9999.0
	_last_voice_fire.clear()
	_session_counts.clear()
	_history.clear()


static func fired_flag_for(rule_id: StringName) -> StringName:
	return StringName("%s%s" % [PASSIVE_FLAG_PREFIX, String(rule_id)])


func get_voice_session_count(ability_id: StringName) -> int:
	return int(_session_counts.get(ability_id, 0))


func get_remaining_budget(ability_id: StringName) -> int:
	if _abilities == null:
		return 0
	var data := _abilities.get_ability(ability_id)
	if data == null:
		return 0
	return maxi(0, data.max_passive - get_voice_session_count(ability_id))


func get_history() -> Array[Dictionary]:
	var copy: Array[Dictionary] = []
	for item in _history:
		copy.append(item.duplicate(true))
	return copy


## Evaluates all InnerAbilities.PassiveRule entries matching `(trigger_kind, trigger_id)`.
## Returns the single winning interjection dictionary if one fires, or `{}` if
## none qualify or all are gated by budget/cooldown/flags.
func evaluate_trigger(
	trigger_kind: String,
	trigger_id: StringName,
	commit: bool = true
) -> Dictionary:
	if _abilities == null:
		return {}
	var rules := _abilities.get_rules_for(trigger_kind, trigger_id)
	if rules.is_empty():
		return {}

	if _clock - _last_global_fire < _global_cooldown:
		for r: InnerAbilities.PassiveRule in rules:
			interjection_suppressed.emit(r.rule_id, "global_cooldown")
		return {}

	var candidates: Array[Dictionary] = []
	for idx in rules.size():
		var rule: InnerAbilities.PassiveRule = rules[idx]
		var block_reason := _check_rule_eligibility(rule)
		if not block_reason.is_empty():
			interjection_suppressed.emit(rule.rule_id, block_reason)
			continue
		var ability := _abilities.get_ability(rule.ability_id)
		var score := _compute_priority_score(ability, idx)
		candidates.append({
			"rule": rule,
			"ability": ability,
			"score": score,
			"order": idx,
		})

	if candidates.is_empty():
		return {}

	candidates.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		if int(a["score"]) != int(b["score"]):
			return int(a["score"]) > int(b["score"])
		return int(a["order"]) < int(b["order"])
	)

	var winner: Dictionary = candidates[0]
	var win_rule: InnerAbilities.PassiveRule = winner["rule"]
	var win_ability: InnerAbilities.AbilityData = winner["ability"]
	var payload := {
		"rule_id": win_rule.rule_id,
		"ability_id": win_rule.ability_id,
		"ability_name": win_ability.display_name,
		"ability_value": win_ability.value,
		"speaker_id": win_ability.speaker_id,
		"conversation_id": win_rule.conversation_id,
		"trigger_kind": trigger_kind,
		"trigger_id": trigger_id,
		"timestamp": _clock,
		"priority_score": int(winner["score"]),
	}

	if commit:
		_commit_fire(win_rule, payload)
	return payload


## Evaluates a threshold-gated passive whisper check (Disco style: `ability + 6 >= difficulty`,
## deterministic without random variance) for inline narrative interjections.
func evaluate_passive_whisper(
	ability_id: StringName,
	difficulty: int,
	text: String,
	source_event_id: String = "",
	modifier: int = 0,
	commit: bool = true
) -> Dictionary:
	if _abilities == null or not _abilities.has_ability(ability_id):
		return {}
	if _clock - _last_global_fire < _global_cooldown:
		return {}
	var ability := _abilities.get_ability(ability_id)
	if get_remaining_budget(ability_id) <= 0:
		return {}
	var last_v: float = float(_last_voice_fire.get(ability_id, -9999.0))
	if _clock - last_v < _voice_cooldown:
		return {}

	# Passive threshold uses the Disco baseline (ability + 6 + modifier >= difficulty).
	var passive_score := ability.value + 6 + modifier
	var safe_diff := clampi(difficulty, CheckResolver.MIN_DIFFICULTY, CheckResolver.MAX_DIFFICULTY)
	if passive_score < safe_diff:
		return {}

	var tier := CheckDifficultyTier.classify_difficulty(safe_diff)
	var whisper := {
		"ability_id": ability_id,
		"ability_name": ability.display_name,
		"ability_value": ability.value,
		"speaker_id": ability.speaker_id,
		"difficulty": safe_diff,
		"tier_label": CheckDifficultyTier.tier_label(tier),
		"passive_score": passive_score,
		"margin": passive_score - safe_diff,
		"text": text,
		"source_event_id": source_event_id,
		"timestamp": _clock,
	}
	if commit:
		_last_global_fire = _clock
		_last_voice_fire[ability_id] = _clock
		_session_counts[ability_id] = get_voice_session_count(ability_id) + 1
		_history.append(whisper.duplicate(true))
		interjection_selected.emit(whisper.duplicate(true))
	return whisper


## Formats a triggered passive whisper into a NarrativeStream entry dictionary.
static func build_stream_entry(
	whisper: Dictionary, accent_color: Color = Palette.STREAM_PASSIVE_CHECK
) -> Dictionary:
	var ability_name := String(whisper.get("ability_name", String(whisper.get("ability_id", ""))))
	var tier_label := String(whisper.get("tier_label", ""))
	var heading := (
		"%s [%s: PASSIVE]" % [ability_name, tier_label]
		if not tier_label.is_empty()
		else "%s [PASSIVE]" % ability_name
	)
	return {
		"entry_type": NarrativeStream.EntryType.CONSCIOUSNESS_VOICE,
		"speaker_id": StringName(String(whisper.get("speaker_id", ""))),
		"speaker_display_name": heading,
		"accent_color": accent_color,
		"content": String(whisper.get("text", "")),
		"source_event_id": String(whisper.get("source_event_id", "")),
		"metadata": {
			"passive": true,
			"ability_id": String(whisper.get("ability_id", "")),
			"difficulty": int(whisper.get("difficulty", 0)),
			"margin": int(whisper.get("margin", 0)),
		},
	}


func _check_rule_eligibility(rule: InnerAbilities.PassiveRule) -> String:
	var ability := _abilities.get_ability(rule.ability_id)
	if ability == null:
		return "unknown_ability"
	if get_remaining_budget(rule.ability_id) <= 0:
		return "voice_budget_exhausted"
	var last_v: float = float(_last_voice_fire.get(rule.ability_id, -9999.0))
	if _clock - last_v < _voice_cooldown:
		return "voice_cooldown"
	if rule.once and _state != null and _state.get_flag(fired_flag_for(rule.rule_id), false) == true:
		return "already_fired"
	if _state != null:
		for req: StringName in rule.requires:
			if _state.get_flag(req, false) != true:
				return "missing_flag:%s" % String(req)
	elif not rule.requires.is_empty():
		return "no_state_for_requires"
	return ""


func _compute_priority_score(ability: InnerAbilities.AbilityData, _order: int) -> int:
	# Higher ability value takes precedence; voices with more remaining budget get a slight boost.
	var remaining := get_remaining_budget(ability.ability_id)
	return ability.value * 10 + mini(remaining, 5)


func _commit_fire(rule: InnerAbilities.PassiveRule, payload: Dictionary) -> void:
	_last_global_fire = _clock
	_last_voice_fire[rule.ability_id] = _clock
	_session_counts[rule.ability_id] = get_voice_session_count(rule.ability_id) + 1
	if rule.once and _state != null:
		_state.set_flag(fired_flag_for(rule.rule_id), true)
	_history.append(payload.duplicate(true))
	interjection_selected.emit(payload.duplicate(true))
