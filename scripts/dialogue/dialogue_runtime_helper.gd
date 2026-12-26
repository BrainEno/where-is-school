class_name DialogueRuntimeHelper
extends RefCounted
## Choice availability, condition evaluation traces, and White/Red/Passive check
## retry policy helpers for DialogueRuntime.


static func evaluate_conditions_trace(
	flag_lookup: Callable,
	flag_is_set: Callable,
	requires: Dictionary,
	all_flags: Array[StringName],
	not_flags: Array[StringName]
) -> Dictionary:
	var passed := true
	var failed: Array[String] = []
	var checks: Array[Dictionary] = []
	for flag: Variant in requires.keys():
		var flag_name := StringName(String(flag))
		var expected: Variant = requires[flag]
		var actual: Variant = flag_lookup.call(flag_name, null)
		var ok: bool = (actual == expected)
		if not ok:
			passed = false
			failed.append("%s == %s (actual: %s)" % [String(flag_name), str(expected), str(actual)])
		checks.append({
			"kind": "requires",
			"flag": String(flag_name),
			"expected": expected,
			"actual": actual,
			"ok": ok,
		})
	for flag in all_flags:
		var ok := bool(flag_is_set.call(flag))
		if not ok:
			passed = false
			failed.append("flag %s must be set" % String(flag))
		checks.append({"kind": "all_flags", "flag": String(flag), "ok": ok})
	for flag in not_flags:
		var ok := not bool(flag_is_set.call(flag))
		if not ok:
			passed = false
			failed.append("flag %s must be unset" % String(flag))
		checks.append({"kind": "not_flags", "flag": String(flag), "ok": ok})
	return {"passed": passed, "failed": failed, "checks": checks}


static func build_presented_choices(
	conversation_id: StringName,
	node: DialogueGraph.DialogueNode,
	flag_lookup: Callable,
	flag_is_set: Callable
) -> Array:
	var presented: Array = []
	var available_index := 0
	for choice: DialogueGraph.DialogueChoice in node.choices:
		var once_spent := choice.once and bool(
			flag_lookup.call(StoryFlags.choice_flag(conversation_id, choice.choice_id), false)
		)
		var trace := evaluate_conditions_trace(
			flag_lookup, flag_is_set, choice.requires, choice.all_flags, choice.not_flags
		)
		var unlocked := (not once_spent) and bool(trace["passed"])
		if unlocked:
			presented.append({
				"index": available_index,
				"text": choice.text,
				"choice_id": choice.choice_id,
				"locked": false,
				"lock_reason": "",
				"next_id": choice.next_id,
			})
			available_index += 1
		elif choice.show_when_locked and not once_spent:
			presented.append({
				"index": -1,
				"text": choice.text,
				"choice_id": choice.choice_id,
				"locked": true,
				"lock_reason": choice.lock_reason,
				"next_id": choice.next_id,
				"failed_conditions": trace["failed"],
			})
	return presented


static func inspect_choices(
	conversation_id: StringName,
	node: DialogueGraph.DialogueNode,
	flag_lookup: Callable,
	flag_is_set: Callable
) -> Array[Dictionary]:
	var details: Array[Dictionary] = []
	var available_index := 0
	for choice: DialogueGraph.DialogueChoice in node.choices:
		var once_spent := choice.once and bool(
			flag_lookup.call(StoryFlags.choice_flag(conversation_id, choice.choice_id), false)
		)
		var trace := evaluate_conditions_trace(
			flag_lookup, flag_is_set, choice.requires, choice.all_flags, choice.not_flags
		)
		var unlocked := (not once_spent) and bool(trace["passed"])
		var idx := available_index if unlocked else -1
		if unlocked:
			available_index += 1
		details.append({
			"choice_id": String(choice.choice_id),
			"text": choice.text,
			"next_id": String(choice.next_id),
			"index": idx,
			"unlocked": unlocked,
			"once_spent": once_spent,
			"show_when_locked": choice.show_when_locked,
			"lock_reason": choice.lock_reason,
			"trace": trace,
		})
	return details


static func can_retry_recorded_check(
	check: Dictionary,
	recorded: Dictionary,
	ability_value: int,
	flag_is_set: Callable
) -> bool:
	if check.get("repeatable", false) == true:
		return true
	var check_type := CheckResolver.resolve_check_type(check)
	if check_type != "white" or bool(recorded.get("success", false)):
		return false
	var retry_policy := String(check.get("retry_policy", "never"))
	match retry_policy:
		"always":
			return true
		"on_ability_increase":
			return ability_value > int(recorded.get("ability_value", 0))
		"on_flag":
			if bool(recorded.get("retry_flag_consumed", false)):
				return false
			var retry_flag := StringName(String(check.get("retry_flag", "")))
			return not String(retry_flag).is_empty() and bool(flag_is_set.call(retry_flag))
	return false


static func resolve_check_roll(
	conversation_id: StringName,
	node: DialogueGraph.DialogueNode,
	abilities: InnerAbilities,
	resolver: CheckResolver,
	flag_lookup: Callable,
	flag_is_set: Callable,
	flag_setter: Callable
) -> Dictionary:
	var key := "%s/%s" % [conversation_id, node.node_id]
	var record_flag := StoryFlags.check_record_flag(conversation_id, node.node_id)
	var repeatable: bool = node.check.get("repeatable", false) == true
	var check_type := CheckResolver.resolve_check_type(node.check)
	var retry_policy := String(node.check.get("retry_policy", "always" if repeatable else "never"))
	var ability_id: StringName = node.check.get("ability", &"")
	var ability_value := abilities.get_value(ability_id) if abilities != null else 0
	var recorded: Variant = flag_lookup.call(record_flag, null)
	var can_retry := recorded is Dictionary and can_retry_recorded_check(
		node.check, recorded as Dictionary, ability_value, flag_is_set
	)
	var result: Dictionary = {}
	if recorded is Dictionary and not can_retry:
		result = CheckResolver.reuse(recorded as Dictionary)
	else:
		var next_attempt := int((recorded as Dictionary).get("attempt", 1)) + 1 if (recorded is Dictionary and can_retry) else 1
		var roll_key := key if next_attempt <= 1 else "%s#attempt=%d" % [key, next_attempt]
		var mod_sources := CheckResolver.modifier_breakdown(node.check.get("modifiers", []), flag_lookup)
		result = resolver.roll(
			ability_id, ability_value, int(node.check.get("difficulty", 0)),
			CheckResolver.modifier_sum(mod_sources), roll_key, mod_sources
		)
		result["attempt"] = next_attempt
		result["check_type"] = check_type
		result["retry_policy"] = retry_policy
		if retry_policy == "on_flag":
			var retry_flag := StringName(String(node.check.get("retry_flag", "")))
			result["retry_flag_consumed"] = (
				not String(retry_flag).is_empty() and bool(flag_is_set.call(retry_flag))
			)
		if not repeatable:
			flag_setter.call(record_flag, result)
	result["kind"] = String(node.check.get("kind", "visible"))
	return result
