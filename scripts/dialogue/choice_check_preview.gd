class_name ChoiceCheckPreview
extends RefCounted
## Lookahead analyzer that inspects dialogue choices before the player commits,
## revealing Disco-style skill check odds, difficulty tiers, active modifiers,
## and white/red retry state without leaking hidden passive checks.
##
## Authoring backward compatibility:
## Existing dialogue JSON places `check` on the target node reached by a choice
## (sometimes after 1-2 conditional pass-through nodes). This analyzer walks up
## to MAX_LOOKAHEAD_HOPS along deterministic `next_id` / file-order fallthrough
## steps while respecting current GameState conditions, stopping at the first
## reachable visible check or terminating cleanly if the branch has no visible check.

const MAX_LOOKAHEAD_HOPS := 6


class PreviewData extends RefCounted:
	var has_check: bool = false
	var check_node_id: StringName = &""
	var ability_id: StringName = &""
	var ability_name: String = ""
	var ability_value: int = 0
	var difficulty: int = 0
	var check_type: String = "red"
	var modifier: int = 0
	var modifier_sources: Array[Dictionary] = []
	var percent: int = 0
	var needed_roll: int = 0
	var tier: CheckDifficultyTier.Tier = CheckDifficultyTier.Tier.MEDIUM
	var tier_label: String = ""
	var already_recorded: bool = false
	var recorded_success: bool = false
	var retry_unlocked: bool = false
	var retry_policy: String = "never"
	var retry_hint: String = ""
	var badge_text: String = ""
	var tooltip_text: String = ""
	var accent_color: Color = Palette.STREAM_WHITE_CHECK

	func to_dict() -> Dictionary:
		return {
			"has_check": has_check,
			"check_node_id": String(check_node_id),
			"ability_id": String(ability_id),
			"ability_name": ability_name,
			"ability_value": ability_value,
			"difficulty": difficulty,
			"check_type": check_type,
			"modifier": modifier,
			"modifier_sources": modifier_sources.duplicate(true),
			"percent": percent,
			"needed_roll": needed_roll,
			"tier_key": CheckDifficultyTier.tier_key(tier),
			"tier_label": tier_label,
			"already_recorded": already_recorded,
			"recorded_success": recorded_success,
			"retry_unlocked": retry_unlocked,
			"retry_policy": retry_policy,
			"retry_hint": retry_hint,
			"badge_text": badge_text,
			"tooltip_text": tooltip_text,
			"accent_color": accent_color,
		}


## Evaluates a single dialogue choice inside `conversation` and returns a PreviewData.
## Never mutates GameState or rolls dice.
static func analyze_choice(
	conversation: DialogueGraph.Conversation,
	choice: DialogueGraph.DialogueChoice,
	state: GameState,
	abilities: InnerAbilities
) -> PreviewData:
	var preview := PreviewData.new()
	if conversation == null or choice == null or String(choice.next_id).is_empty():
		return preview
	var check_node := _find_upcoming_visible_check(conversation, choice.next_id, state)
	if check_node == null:
		return preview
	return build_for_check_node(conversation, check_node, state, abilities)


## Builds PreviewData directly for a known check node (used both by choice lookahead
## and by UI/test diagnostics).
static func build_for_check_node(
	conversation: DialogueGraph.Conversation,
	node: DialogueGraph.DialogueNode,
	state: GameState,
	abilities: InnerAbilities
) -> PreviewData:
	var preview := PreviewData.new()
	if conversation == null or node == null or node.check.is_empty():
		return preview
	var check: Dictionary = node.check
	if String(check.get("kind", "visible")) == "hidden":
		return preview

	preview.has_check = true
	preview.check_node_id = node.node_id
	preview.ability_id = StringName(String(check.get("ability", "")))
	preview.difficulty = int(check.get("difficulty", 0))
	preview.check_type = CheckResolver.resolve_check_type(check)
	preview.retry_policy = String(check.get("retry_policy", "never"))

	if abilities != null:
		var ability_data := abilities.get_ability(preview.ability_id)
		if ability_data != null:
			preview.ability_value = ability_data.value
			preview.ability_name = ability_data.display_name
	if preview.ability_name.is_empty():
		preview.ability_name = String(preview.ability_id)

	var flag_lookup := func(flag: StringName, default_val: Variant = false) -> Variant:
		if state == null:
			return default_val
		return state.get_flag(flag, default_val)

	var raw_modifiers: Array = check.get("modifiers", [])
	preview.modifier_sources = CheckResolver.modifier_breakdown(raw_modifiers, flag_lookup)
	preview.modifier = CheckResolver.modifier_sum(preview.modifier_sources)

	var profile := CheckDifficultyTier.build_profile(
		preview.ability_value, preview.difficulty, preview.modifier
	)
	preview.percent = int(profile.get("percent", 0))
	preview.needed_roll = int(profile.get("needed_roll", 0))
	preview.tier = profile.get("tier", CheckDifficultyTier.Tier.MEDIUM)
	preview.tier_label = String(profile.get("tier_label", "Medium"))

	_populate_recorded_state(preview, conversation.conversation_id, node, state)
	preview.accent_color = _resolve_accent_color(preview)
	preview.badge_text = _format_badge(preview)
	preview.tooltip_text = _format_tooltip(preview)
	return preview


## Batch-annotates an array of raw choice dictionaries (as produced by DialogueRuntime)
## with a `"check_preview"` dictionary when a visible check lies ahead.
static func annotate_choices(
	conversation: DialogueGraph.Conversation,
	raw_choices: Array,
	state: GameState,
	abilities: InnerAbilities
) -> Array:
	if conversation == null:
		return raw_choices
	var choice_by_id: Dictionary = {}
	for node_id: StringName in conversation.nodes.keys():
		var node: DialogueGraph.DialogueNode = conversation.nodes[node_id]
		for c: Variant in node.choices:
			if c is DialogueGraph.DialogueChoice:
				var dc: DialogueGraph.DialogueChoice = c
				choice_by_id[dc.choice_id] = dc
	for item: Variant in raw_choices:
		if not (item is Dictionary):
			continue
		var entry: Dictionary = item
		var cid := StringName(String(entry.get("choice_id", entry.get("id", ""))))
		var dc: DialogueGraph.DialogueChoice = choice_by_id.get(cid, null)
		if dc == null:
			continue
		var preview := analyze_choice(conversation, dc, state, abilities)
		if preview.has_check:
			entry["check_preview"] = preview.to_dict()
	return raw_choices


static func _find_upcoming_visible_check(
	conversation: DialogueGraph.Conversation,
	start_node_id: StringName,
	state: GameState
) -> DialogueGraph.DialogueNode:
	var visited: Dictionary = {}
	var current_id := start_node_id
	for _hop in MAX_LOOKAHEAD_HOPS:
		if String(current_id).is_empty() or visited.has(current_id):
			return null
		visited[current_id] = true
		var node: DialogueGraph.DialogueNode = conversation.nodes.get(current_id, null)
		if node == null:
			return null
		if not _conditions_met(node, state):
			current_id = _next_step(conversation, node)
			continue
		if not node.check.is_empty():
			if String(node.check.get("kind", "visible")) == "visible":
				return node
			# Hidden checks must stay invisible to pre-choice preview.
			return null
		# Stop at any visible line or branching choice node that precedes a check.
		if not node.choices.is_empty() or not node.text.is_empty():
			return null
		current_id = _next_step(conversation, node)
	return null


static func _conditions_met(node: DialogueGraph.DialogueNode, state: GameState) -> bool:
	if state == null:
		return node.all_flags.is_empty() and node.requires.is_empty()
	for flag: StringName in node.all_flags:
		if state.get_flag(flag, false) != true:
			return false
	for flag: StringName in node.not_flags:
		if state.get_flag(flag, false) == true:
			return false
	for flag: StringName in node.requires.keys():
		if state.get_flag(flag, null) != node.requires[flag]:
			return false
	return true


static func _next_step(
	conversation: DialogueGraph.Conversation, node: DialogueGraph.DialogueNode
) -> StringName:
	if node.ends_here:
		return &""
	if not String(node.next_id).is_empty():
		return node.next_id
	var index := conversation.order.find(node.node_id)
	if index >= 0 and index + 1 < conversation.order.size():
		return conversation.order[index + 1]
	return &""


static func _populate_recorded_state(
	preview: PreviewData,
	conversation_id: StringName,
	node: DialogueGraph.DialogueNode,
	state: GameState
) -> void:
	if state == null:
		return
	var record_key := StoryFlags.check_record_flag(conversation_id, node.node_id)
	var recorded: Variant = state.get_flag(record_key, null)
	if not (recorded is Dictionary):
		return
	var rec: Dictionary = recorded
	preview.already_recorded = true
	preview.recorded_success = rec.get("success", false) == true
	if preview.recorded_success:
		preview.retry_unlocked = false
		return
	var policy := preview.retry_policy
	if policy == "always":
		preview.retry_unlocked = true
		preview.retry_hint = _t("check.retry.available", "Retry available")
	elif policy == "on_ability_increase":
		var prior_val := int(rec.get("ability_value", 0))
		preview.retry_unlocked = preview.ability_value > prior_val
		preview.retry_hint = (
			_t("check.retry.unlocked", "Retry unlocked")
			if preview.retry_unlocked
			else _t(
				"check.retry.raise_ability",
				"Raise %s to retry" % preview.ability_name,
				{"ability": preview.ability_name}
			)
		)
	elif policy == "on_flag":
		var retry_flag := StringName(String(node.check.get("retry_flag", "")))
		preview.retry_unlocked = (
			not String(retry_flag).is_empty() and state.get_flag(retry_flag, false) == true
		)
		preview.retry_hint = (
			_t("check.retry.unlocked", "Retry unlocked")
			if preview.retry_unlocked
			else _t("check.retry.find_lead", "Find a new lead to retry")
		)
	else:
		preview.retry_unlocked = false
		preview.retry_hint = _t("check.retry.single", "Single attempt")


static func _resolve_accent_color(preview: PreviewData) -> Color:
	if preview.already_recorded:
		if preview.recorded_success:
			return Palette.STREAM_CHECK_PASS
		if not preview.retry_unlocked:
			return Palette.STREAM_CHOICE_LOCKED
	if preview.check_type == "red":
		return Palette.STREAM_RED_CHECK
	return Palette.STREAM_WHITE_CHECK


static func _format_badge(preview: PreviewData) -> String:
	var base := CheckDifficultyTier.format_compact_tag(
		preview.check_type,
		preview.ability_name,
		preview.difficulty,
		preview.percent,
		preview.modifier
	)
	if preview.already_recorded:
		if preview.recorded_success:
			return "%s [%s]" % [base, _t("check.status.passed", "PASSED")]
		if preview.retry_unlocked:
			return "%s [%s]" % [base, _t("check.status.retry", "RETRY")]
		return "%s [%s]" % [base, _t("check.status.failed", "FAILED")]
	return base


static func _format_tooltip(preview: PreviewData) -> String:
	var lines: PackedStringArray = []
	var type_label := _check_type_long_label(preview.check_type)
	lines.append(
		_t(
			"check.preview.header",
			"%s (%s) - %s (DC %d)"
			% [preview.ability_name, type_label, preview.tier_label, preview.difficulty],
			{
				"ability": preview.ability_name,
				"type": type_label,
				"tier": preview.tier_label,
				"difficulty": preview.difficulty,
			}
		)
	)
	lines.append(
		_t(
			"check.preview.chance",
			"Chance: %d%% (2d6 + %d%s >= %d)"
			% [
				preview.percent,
				preview.ability_value,
				_format_signed_mod(preview.modifier),
				preview.difficulty,
			],
			{
				"percent": preview.percent,
				"value": preview.ability_value,
				"modifier": _format_signed_mod(preview.modifier),
				"difficulty": preview.difficulty,
			}
		)
	)
	for entry: Dictionary in preview.modifier_sources:
		var val := int(entry.get("value", 0))
		var raw_flag := String(entry.get("flag", ""))
		var mod_key := "check.mod.%s" % raw_flag
		var flag_label := (
			L10n.t(mod_key)
			if not raw_flag.is_empty() and L10n.has_key(mod_key)
			else raw_flag.replace(":", " ").replace("_", " ")
		)
		lines.append("  %s%d %s" % ["+" if val > 0 else "-", absi(val), flag_label])
	if not preview.retry_hint.is_empty():
		lines.append(
			_t(
				"check.preview.status",
				"Status: %s" % preview.retry_hint,
				{"hint": preview.retry_hint}
			)
		)
	return "\n".join(lines)


static func _check_type_long_label(check_type: String) -> String:
	match check_type.strip_edges().to_lower():
		"white":
			return _t("ui.narrative_check_white", "WHITE CHECK")
		"red":
			return _t("ui.narrative_check_red", "RED CHECK")
		"passive":
			return _t("ui.narrative_check_passive", "PASSIVE")
		_:
			return CheckDifficultyTier.check_type_tag(check_type)


static func _t(key: String, fallback: String, params: Dictionary = {}) -> String:
	if L10n.has_key(key):
		return L10n.t(key, params)
	return fallback


static func _format_signed_mod(modifier: int) -> String:
	if modifier == 0:
		return ""
	return " + %d" % modifier if modifier > 0 else " - %d" % absi(modifier)
