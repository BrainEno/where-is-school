class_name InteractionCalloutDirector
extends RefCounted
## Contextual Disco-style interaction callout descriptor, target-switch
## hysteresis stabilizer, and short interaction intent buffer.
##
## Solves three classic 3D point-and-click / keyboard-explore rough edges:
## 1. Rich callout metadata: classifies each interactable into TALK / LOOK /
##    EXIT / MECHANISM, tracks visited/examined state via GameState, and flags
##    retryable skill checks so players immediately read what is fresh vs. spent.
## 2. Target-switch hysteresis: prevents rapid highlight flicker when two
##    interactables sit equidistant from the player or cursor by giving the
##    current target a small sticky advantage unless a rival beats it decisively.
## 3. Interaction intent buffer (0.18s): if the player taps E just before
##    stepping into range or just as a line finishes, the buffered press fires
##    cleanly as soon as the target becomes actionable.

enum VerbKind {
	LOOK,
	TALK,
	EXIT,
	MECHANISM,
}

const DEFAULT_INTENT_BUFFER_SECONDS := 0.18
const DEFAULT_HYSTERESIS_BONUS := 0.35
const VISITED_FLAG_PREFIX := "interacted:"


class CalloutDescriptor extends RefCounted:
	var interact_id: StringName = &""
	var verb: VerbKind = VerbKind.LOOK
	var verb_tag: String = "LOOK"
	var label: String = ""
	var visited: bool = false
	var has_retryable_check: bool = false
	var accent_color: Color = Palette.LOOK_GREEN
	var formatted_prompt: String = ""

	func to_dict() -> Dictionary:
		return {
			"interact_id": String(interact_id),
			"verb": int(verb),
			"verb_tag": verb_tag,
			"label": label,
			"visited": visited,
			"has_retryable_check": has_retryable_check,
			"accent_color": accent_color,
			"formatted_prompt": formatted_prompt,
		}


var _hysteresis_bonus: float = DEFAULT_HYSTERESIS_BONUS
var _intent_buffer_window: float = DEFAULT_INTENT_BUFFER_SECONDS
var _buffered_intent_remaining: float = 0.0
var _buffered_target_id: StringName = &""
var _last_selected_id: StringName = &""


func _init(
	hysteresis_bonus: float = DEFAULT_HYSTERESIS_BONUS,
	intent_buffer_window: float = DEFAULT_INTENT_BUFFER_SECONDS
) -> void:
	_hysteresis_bonus = maxf(hysteresis_bonus, 0.0)
	_intent_buffer_window = maxf(intent_buffer_window, 0.0)


## Builds a contextual CalloutDescriptor for an Interactable using current GameState.
static func describe_interactable(
	target: Interactable,
	state: GameState = null,
	resolved_prompt: String = "",
	has_retryable_check: bool = false
) -> CalloutDescriptor:
	var desc := CalloutDescriptor.new()
	if target == null:
		return desc
	desc.interact_id = target.interact_id
	desc.verb = classify_verb(target)
	desc.verb_tag = verb_tag_for(desc.verb)
	desc.label = resolved_prompt.strip_edges()
	if desc.label.is_empty():
		desc.label = target.get_prompt().strip_edges()
	desc.visited = is_visited(target, state)
	desc.has_retryable_check = has_retryable_check
	desc.accent_color = resolve_accent_color(desc.verb, desc.visited, has_retryable_check)
	desc.formatted_prompt = format_callout_line(desc)
	return desc


static func classify_verb(target: Interactable) -> VerbKind:
	if target == null:
		return VerbKind.LOOK
	if target.uses_talk_cue() or not String(target.conversation_route).is_empty():
		return VerbKind.TALK
	if not target.uses_marker_cue():
		return VerbKind.EXIT
	if String(target.inspection_id).is_empty() and String(target.speaker_id).is_empty():
		return VerbKind.MECHANISM
	return VerbKind.LOOK


static func verb_tag_for(verb: VerbKind) -> String:
	match verb:
		VerbKind.TALK:
			return "TALK"
		VerbKind.EXIT:
			return "MOVE"
		VerbKind.MECHANISM:
			return "USE"
		_:
			return "LOOK"


static func visited_flag_for(interact_id: StringName) -> StringName:
	return StringName("%s%s" % [VISITED_FLAG_PREFIX, String(interact_id)])


static func is_visited(target: Interactable, state: GameState) -> bool:
	if target == null or state == null:
		return false
	if state.get_flag(visited_flag_for(target.interact_id), false) == true:
		return true
	if not String(target.inspection_id).is_empty():
		var insp_flag := StringName("inspected:%s" % String(target.inspection_id))
		if state.get_flag(insp_flag, false) == true:
			return true
	return false


static func mark_visited(target: Interactable, state: GameState) -> void:
	if target == null or state == null or String(target.interact_id).is_empty():
		return
	state.set_flag(visited_flag_for(target.interact_id), true)


static func resolve_accent_color(
	verb: VerbKind, visited: bool, has_retryable_check: bool
) -> Color:
	if has_retryable_check:
		return Palette.WARN
	if visited:
		return Palette.CALLOUT_VISITED
	match verb:
		VerbKind.TALK:
			return Palette.LOOK_GREEN
		VerbKind.EXIT:
			return Palette.EMBER
		VerbKind.MECHANISM:
			return Palette.ACCENT
		_:
			return Palette.LOOK_GREEN


static func format_callout_line(desc: CalloutDescriptor) -> String:
	var prefix := "[%s] %s" % [desc.verb_tag, desc.label]
	if desc.has_retryable_check:
		return "%s [RETRY]" % prefix
	if desc.visited:
		return "%s (seen)" % prefix
	return prefix


## Picks the best candidate from an array of `{id: StringName, distance: float,
## facing_dot: float}` dictionaries using hysteresis to prevent boundary flicker.
## Higher score wins; distance penalizes, facing alignment rewards, and the
## currently active target receives `_hysteresis_bonus`.
func select_best_candidate(candidates: Array[Dictionary]) -> StringName:
	if candidates.is_empty():
		_last_selected_id = &""
		return &""

	var best_id: StringName = &""
	var best_score: float = -INF
	for item: Dictionary in candidates:
		var cid := StringName(String(item.get("id", "")))
		if String(cid).is_empty():
			continue
		var dist := maxf(float(item.get("distance", 0.0)), 0.0)
		var facing := clampf(float(item.get("facing_dot", 0.0)), -1.0, 1.0)
		var bonus := _hysteresis_bonus if cid == _last_selected_id else 0.0
		var score := facing * 1.15 - dist * 0.65 + bonus
		if score > best_score:
			best_score = score
			best_id = cid

	_last_selected_id = best_id
	return best_id


func get_last_selected_id() -> StringName:
	return _last_selected_id


func reset_selection() -> void:
	_last_selected_id = &""


## Buffers a player interaction press for `_intent_buffer_window` seconds.
func buffer_interaction_intent(target_id: StringName = &"") -> void:
	_buffered_intent_remaining = _intent_buffer_window
	_buffered_target_id = target_id


func step_buffer(delta: float) -> void:
	if _buffered_intent_remaining <= 0.0:
		return
	_buffered_intent_remaining = maxf(0.0, _buffered_intent_remaining - maxf(delta, 0.0))
	if _buffered_intent_remaining <= 0.0:
		_buffered_target_id = &""


func has_buffered_intent() -> bool:
	return _buffered_intent_remaining > 0.0


## Consumes the buffered intent if active and compatible with `current_target_id`.
func consume_buffered_intent(current_target_id: StringName) -> bool:
	if _buffered_intent_remaining <= 0.0 or String(current_target_id).is_empty():
		return false
	if not String(_buffered_target_id).is_empty() and _buffered_target_id != current_target_id:
		return false
	_buffered_intent_remaining = 0.0
	_buffered_target_id = &""
	return true


func clear_buffered_intent() -> void:
	_buffered_intent_remaining = 0.0
	_buffered_target_id = &""
