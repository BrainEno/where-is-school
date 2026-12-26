class_name DialogueRuntime
extends RefCounted
## Graph walker for authored dialogue.
##
## The runtime knows nothing about UI nodes: it emits presentation events and
## writes story flags / narrative entries through explicit references. That keeps
## DialoguePanel replaceable and lets tests drive conversations headlessly.
##
## Subjective conversations (expectations, fantasies) are constrained here:
## they may never set gameplay flags or objectives, and may never record
## observed or reported knowledge. An imagined confrontation therefore cannot
## become part of the world state by accident.

const OfflineDiagnostics := preload("res://scripts/autoload/diagnostics.gd")
const Compose := preload("res://scripts/dialogue/line_compose.gd")

signal line_changed(line: Dictionary)
signal choices_changed(choices: Array)
signal conversation_started(conversation_id: StringName)
signal conversation_finished(conversation_id: StringName)
signal narrative_entry_recorded(entry: NarrativeEntry)
signal effect_rejected(reason: String)
## Emitted when a check node is entered, after its line is shown. `visible` checks
## are presented with the numbers; `hidden` ones only change which line comes next.
signal check_resolved(result: Dictionary)
## A `camera_focus` effect: look at the interactable `target` (an `interact_id` of the
## current room) while the next line is read. Presentation only; nothing is stored.
signal camera_focus_requested(target: StringName)

const MAX_STEPS_PER_CONVERSATION := 512

var _graph: DialogueGraph = null
var _conversation: DialogueGraph.Conversation = null
var _node: DialogueGraph.DialogueNode = null
var _active: bool = false
var _awaiting_choice: bool = false
var _steps: int = 0
## How many lines this conversation actually put on screen. A conversation that
## shows none ended before the caller could see it start (see `start()`).
var _lines_presented: int = 0

var _game_state: Node = null
var _narrative_state: Node = null
var _characters: CharacterDirectory = null
var _abilities: InnerAbilities = null
var _resolver: CheckResolver = null
var log_session := true # False for detached rehearsals.
## The node a check continues to, worked out when the check node was entered.
var _pending_branch: StringName = &""
## Which node the pending branch belongs to. A check node continues to the branch *it*
## rolled and to nothing else; without this, a check node skipped by its own conditions
## would inherit a branch from an earlier node and jump somewhere unrelated.
var _pending_branch_node: StringName = &""
var _last_check: Dictionary = {}


func _init(
	game_state: Node = null,
	narrative_state: Node = null,
	characters: CharacterDirectory = null,
	abilities: InnerAbilities = null,
	resolver: CheckResolver = null
) -> void:
	_game_state = game_state if game_state != null else _find_autoload("GameState")
	_narrative_state = narrative_state if narrative_state != null else _find_autoload("NarrativeState")
	# The directory is built from the same registry the runtime rolls on, so an inner
	# voice always resolves to its own profile and never to another speaker's.
	_characters = characters if characters != null else CharacterDirectory.load_all(abilities)
	if _characters != null and not _characters.errors.is_empty():
		for message in _characters.errors:
			push_error("DialogueRuntime: %s" % message)
	_abilities = abilities
	_resolver = resolver if resolver != null else CheckResolver.new()


func _note(event: String, context: Dictionary = {}) -> void:
	if log_session:
		OfflineDiagnostics.note(event, context)


static func _find_autoload(node_name: String) -> Node:
	var main_loop: MainLoop = Engine.get_main_loop()
	if not (main_loop is SceneTree):
		return null
	var root: Window = (main_loop as SceneTree).root
	if root == null:
		return null
	return root.get_node_or_null(NodePath(node_name))


func is_active() -> bool:
	return _active


## The most recent check this runtime resolved. Tests use it to assert the die,
## the branch and that a second visit replayed the recorded outcome.
func get_last_check() -> Dictionary:
	return _last_check


## Late wiring, so a controller can hand in the registries after construction.
func set_abilities(abilities: InnerAbilities) -> void:
	_abilities = abilities


func set_resolver(resolver: CheckResolver) -> void:
	_resolver = resolver if resolver != null else CheckResolver.new()


func is_awaiting_choice() -> bool:
	return _awaiting_choice


func get_active_conversation_id() -> StringName:
	if _conversation == null:
		return &""
	return _conversation.conversation_id


## Ids of the choices the player can pick right now, in display order. Used by the
## tests to prove that an attempt already made stops being offered.
func get_available_choice_ids() -> Array[StringName]:
	var ids: Array[StringName] = []
	if _node == null or not _awaiting_choice:
		return ids
	for choice: DialogueGraph.DialogueChoice in _available_choices(_node):
		ids.append(choice.choice_id)
	return ids


func get_current_node_id() -> StringName:
	if _node == null:
		return &""
	return _node.node_id


func get_current_node() -> DialogueGraph.DialogueNode:
	return _node


func get_active_conversation() -> DialogueGraph.Conversation:
	return _conversation


## Debug-only node jump inside the active conversation (evaluates node normally).
func jump_to_node_debug(node_id: StringName) -> bool:
	if not _active or _conversation == null:
		return false
	if not _conversation.nodes.has(node_id):
		return false
	_awaiting_choice = false
	_pending_branch = &""
	_pending_branch_node = &""
	_enter_node(node_id)
	return true


## A detached author trial may start later in the graph. Conditions use the supplied
## state; skipped nodes and their effects are not replayed. Gameplay omits `first_node`.
func start(graph: DialogueGraph, conversation_id: StringName, first_node: StringName = &"") -> bool:
	if _active:
		_note("dialogue.start_refused", {"reason": "busy"})
		push_error("DialogueRuntime.start: a conversation is already running.")
		return false
	if graph == null:
		_note("dialogue.start_refused", {"reason": "no_graph"})
		push_error("DialogueRuntime.start: no dialogue graph supplied.")
		return false
	var conversation := graph.get_conversation(conversation_id)
	if conversation == null:
		_note("dialogue.start_refused", {"reason": "unknown_conversation"})
		push_error("DialogueRuntime.start: unknown conversation '%s'." % conversation_id)
		return false
	if first_node != &"" and not conversation.nodes.has(first_node):
		return false
	if _game_state == null or _narrative_state == null:
		_note("dialogue.start_refused", {"reason": "no_state"})
		push_error("DialogueRuntime.start: GameState/NarrativeState autoloads are unavailable.")
		return false

	_graph = graph
	_conversation = conversation
	_active = true
	_steps = 0
	_lines_presented = 0
	_note("dialogue.started")
	conversation_started.emit(conversation_id)
	_enter_node(conversation.start_id if first_node == &"" else first_node)
	if not _active and _lines_presented == 0:
		# Completion is synchronous when all nodes are skipped. Callers waiting for
		# the end must check is_active()/is_busy() after start returns.
		_note("dialogue.no_line")
		push_warning(
			("DialogueRuntime: conversation '%s' started and finished without showing "
			+ "a line; its first node was skipped or missing. Callers must check that "
			+ "it is still active before waiting for it to end.") % conversation_id
		)
	return true


## Player asked to continue past the current line. Returns false when a choice
## is pending (the player has to pick) or nothing is running.
func advance() -> bool:
	if not _active or _awaiting_choice or _node == null:
		return false
	var next_id := _resolve_next_id(_node)
	if String(next_id).is_empty():
		_finish()
		return true
	_enter_node(next_id)
	return true


func choose(choice_index: int) -> bool:
	if not _active or _node == null:
		return false
	var available := _available_choices(_node)
	if choice_index < 0 or choice_index >= available.size():
		_note("dialogue.progress_failed", {"reason": "choice_out_of_range"})
		push_error(
			"DialogueRuntime.choose: choice index %d is out of range for node '%s'."
			% [choice_index, _node.node_id]
		)
		return false
	var choice: DialogueGraph.DialogueChoice = available[choice_index]
	if choice.once:
		if _is_subjective():
			# Static validation already refuses this. If content slips through, the
			# line still plays but the bookkeeping never reaches GameState.
			_reject("a 'once' choice in a subjective conversation cannot write a story flag")
		else:
			_set_flag(StoryFlags.choice_flag(_conversation.conversation_id, choice.choice_id), true)
	_apply_effects(choice.effects)
	_awaiting_choice = false
	_enter_node(choice.next_id)
	return true


func get_current_line() -> Dictionary:
	if _node == null:
		return {}
	return _build_line(_node)


func get_current_choices() -> Array:
	if _node == null or not _awaiting_choice:
		return []
	return DialogueRuntimeHelper.build_presented_choices(
		_conversation.conversation_id, _node, Callable(self, "_get_flag"), Callable(self, "_flag_is_set")
	)


## Evaluates every choice on the current node with full condition trace for Debug Mode.
func inspect_current_choices() -> Array[Dictionary]:
	if _node == null or _conversation == null:
		return []
	return DialogueRuntimeHelper.inspect_choices(
		_conversation.conversation_id, _node, Callable(self, "_get_flag"), Callable(self, "_flag_is_set")
	)


## Detailed condition evaluation trace for Debug Mode & locked choice diagnostics.
func evaluate_conditions_trace(
	requires: Dictionary, all_flags: Array[StringName], not_flags: Array[StringName]
) -> Dictionary:
	return DialogueRuntimeHelper.evaluate_conditions_trace(
		Callable(self, "_get_flag"), Callable(self, "_flag_is_set"), requires, all_flags, not_flags
	)


# --- Internals --------------------------------------------------------------


func _enter_node(node_id: StringName) -> void:
	# A node whose `conditions` are not met is skipped exactly like a `next` step:
	# its effects do not run and nothing is shown. That keeps optional lines
	# ("only if the player already asked about B") free of branching noise.
	var node: DialogueGraph.DialogueNode = null
	while true:
		_steps += 1
		if _steps > MAX_STEPS_PER_CONVERSATION:
			_note("dialogue.progress_failed", {"reason": "step_limit"})
			push_error(
				"DialogueRuntime: conversation '%s' exceeded %d steps, stopping. Check for a loop."
				% [_conversation.conversation_id, MAX_STEPS_PER_CONVERSATION]
			)
			_finish()
			return
		node = _conversation.nodes.get(node_id, null)
		if node == null:
			_note("dialogue.progress_failed", {"reason": "missing_node"})
			push_error(
				"DialogueRuntime: conversation '%s' has no node '%s'."
				% [_conversation.conversation_id, node_id]
			)
			_finish()
			return
		if _conditions_met(node.requires, node.all_flags, node.not_flags):
			break
		var skipped_target := _resolve_next_id(node)
		if String(skipped_target).is_empty():
			_finish()
			return
		node_id = skipped_target

	_node = node
	_pending_branch = &""
	_pending_branch_node = &""
	_apply_effects(node.effects)
	if not node.check.is_empty():
		_resolve_check(node)

	var available := _available_choices(node)
	_awaiting_choice = not available.is_empty()

	if not node.text.is_empty():
		_lines_presented += 1
		line_changed.emit(get_current_line())
	if _awaiting_choice:
		choices_changed.emit(get_current_choices())


## Where the conversation continues after `node`, using only the edges the runtime
## really has. Validation walks the same rules (see `DialogueGraph._report_unreachable`),
## so "unreachable" in a content error means unreachable in play.
func _resolve_next_id(node: DialogueGraph.DialogueNode) -> StringName:
	if not node.check.is_empty():
		# The branch this node rolled, or nothing at all. A skipped check node must not
		# continue into a branch belonging to some earlier node.
		if _pending_branch_node == node.node_id:
			return _pending_branch
		return &""
	# A node with choices never falls through. The schema says so, validation now says
	# so, and this is the line that makes it true: with nothing to offer, the
	# presentation ends instead of walking into a line the author was told was dead.
	if not node.choices.is_empty():
		return &""
	if node.ends_here:
		return &""
	if not String(node.next_id).is_empty():
		return node.next_id
	var order_index := _conversation.order.find(node.node_id)
	if order_index >= 0 and order_index + 1 < _conversation.order.size():
		return _conversation.order[order_index + 1]
	return &""


## Rolls (or replays) the check a node carries and remembers which branch it
## continues to. The line is already on screen when this runs, so a visible check
## can be presented next to the attempt instead of before it.
func _resolve_check(node: DialogueGraph.DialogueNode) -> void:
	var conversation_id := _conversation.conversation_id
	if _is_subjective() and not DialogueGraph.is_imagination_check(node.check):
		# Defence in depth: validation refuses the content, and the runtime refuses
		# to roll or record anything if it arrives anyway. An Imagination check
		# (`DialogueGraph.IMAGINATION_ABILITIES`) is the one kind an imagined scene
		# rolls. The failure branch is taken so the scene still moves on instead of
		# stalling.
		_reject("a check in a subjective conversation was not rolled or recorded")
		_last_check = {}
		_pending_branch = node.check.get("failure", &"")
		_pending_branch_node = node.node_id
		return
	var result := DialogueRuntimeHelper.resolve_check_roll(
		conversation_id, node, _abilities, _resolver,
		Callable(self, "_get_flag"), Callable(self, "_flag_is_set"), Callable(self, "_set_flag")
	)
	_last_check = result
	_pending_branch_node = node.node_id
	_pending_branch = (
		node.check.get("success", &"")
		if bool(result.get("success", false))
		else node.check.get("failure", &"")
	)
	check_resolved.emit(result)


func _available_choices(node: DialogueGraph.DialogueNode) -> Array:
	var result: Array = []
	for choice: DialogueGraph.DialogueChoice in node.choices:
		if choice.once and _get_flag(
			StoryFlags.choice_flag(_conversation.conversation_id, choice.choice_id), false
		):
			continue
		if not _conditions_met(choice.requires, choice.all_flags, choice.not_flags):
			continue
		result.append(choice)
	return result


func _conditions_met(
	requires: Dictionary, all_flags: Array[StringName], not_flags: Array[StringName]
) -> bool:
	if not _requirements_met(requires):
		return false
	for flag in all_flags:
		if not _flag_is_set(flag):
			return false
	for flag in not_flags:
		if _flag_is_set(flag):
			return false
	return true


## Whether a story flag counts as set.
##
## This cannot be `bool(value)`: a check records its whole result in a flag, so a
## flag legitimately holds a Dictionary, and GDScript's bool constructor does not
## accept one. That was a real crash the first time a choice was gated on
## `not_flags: ["check:…"]`, i.e. the exact pattern used to stop an attempt being
## offered twice.
func _flag_is_set(flag: StringName) -> bool:
	var value: Variant = _get_flag(flag, null)
	if value == null:
		return false
	if value is bool:
		return value
	if value is int:
		return int(value) != 0
	if value is float:
		return not is_zero_approx(float(value))
	if value is String:
		return not (value as String).is_empty()
	if value is Array:
		return not (value as Array).is_empty()
	# A Dictionary (a check record) or any other stored value counts as set.
	return true


## Swaps the graph at the existing cursor, retaining the resolved check branch,
## effects and visit counters. Locale changes publish; a paused author refresh
## explicitly redraws the view without firing the normal presentation signals.
func rebind_graph(new_graph: DialogueGraph, publish: bool = true) -> bool:
	if not _active or _conversation == null or new_graph == null or not new_graph.is_valid():
		return false
	var conversation := new_graph.get_conversation(_conversation.conversation_id)
	var id := get_current_node_id()
	var node: DialogueGraph.DialogueNode = conversation.nodes.get(id) if conversation != null else null
	if conversation == null or (id != &"" and node == null):
		if publish:
			_note("dialogue.progress_failed", {"reason": "locale_rebind"})
			push_error("DialogueRuntime.rebind_graph: '%s/%s' is missing from %s."
				% [_conversation.conversation_id, id, new_graph.source_path])
		return false
	_graph = new_graph
	_conversation = conversation
	_node = node
	if node == null:
		return true
	if not publish:
		_awaiting_choice = not _available_choices(node).is_empty()
		return true
	if not node.text.is_empty():
		line_changed.emit(get_current_line())
	if _awaiting_choice:
		choices_changed.emit(get_current_choices())
	return true


## Author-mode rewind (live edit): move the cursor back onto an already-presented
## node without re-entering it - no effects, no check roll, no step or line
## counters, no `line_changed`. World state stays exactly where it is; the next
## advance re-enters the node after the reseated one through the normal path, where
## a non-repeatable check replays its recorded result and set_flag/record effects
## are idempotent, so the story does not diverge. A check node gets its remembered
## branch restored, so advancing from it continues where the roll sent it instead
## of ending the conversation. Returns false for an unknown node, the current
## node, or one whose conditions no longer hold.
func reseat_author(node_id: StringName) -> bool:
	if not _active or _conversation == null or _node == null:
		return false
	var node: DialogueGraph.DialogueNode = _conversation.nodes.get(node_id, null)
	if node == null or node_id == _node.node_id:
		return false
	if not _conditions_met(node.requires, node.all_flags, node.not_flags):
		return false
	_node = node
	_pending_branch = &""
	_pending_branch_node = &""
	if not node.check.is_empty():
		var recorded: Variant = _get_flag(
			StoryFlags.check_record_flag(_conversation.conversation_id, node_id), null
		)
		var success := (
			bool((recorded as Dictionary).get("success", false))
			if recorded is Dictionary
			else bool(_last_check.get("success", false))
		)
		_pending_branch_node = node_id
		_pending_branch = node.check.get("success" if success else "failure", &"")
	_awaiting_choice = not _available_choices(node).is_empty()
	return true


func _requirements_met(requires: Dictionary) -> bool:
	for flag: Variant in requires.keys():
		if _get_flag(StringName(String(flag)), null) != requires[flag]:
			return false
	return true


func _build_line(node: DialogueGraph.DialogueNode) -> Dictionary:
	return compose_line(_conversation, node, _characters, _abilities)


## Builds the presentation dictionary for one node of one conversation. The body
## lives in `line_compose.gd` (static and free of runtime state, as this doc has
## always said) and forwards here, so callers keep one name to call.


static func compose_line(
	conversation: DialogueGraph.Conversation,
	node: DialogueGraph.DialogueNode,
	characters: CharacterDirectory,
	abilities: InnerAbilities
) -> Dictionary:
	return Compose.line(conversation, node, characters, abilities)


## True while the running conversation is one the protagonist is only imagining.
## Every write path checks it: the graph validator refuses such content at load
## time, and these guards make sure a hand-edited file that slips through still
## cannot touch GameState.
func _is_subjective() -> bool:
	return _conversation != null and _conversation.subjective


func _apply_effects(effects: Array) -> void:
	for effect: Dictionary in effects:
		_apply_effect(effect)


func _apply_effect(effect: Dictionary) -> void:
	var type_name := String(effect.get("type", ""))
	match type_name:
		"set_flag":
			var flag := StringName(String(effect.get("flag", "")))
			if _conversation.subjective:
				_reject("Subjective conversation '%s' tried to set story flag '%s'. Ignored." % [_conversation.conversation_id, flag])
				return
			_set_flag(flag, effect.get("value", true))
		"set_objective":
			if _conversation.subjective:
				_reject("Subjective conversation '%s' tried to change the objective. Ignored." % _conversation.conversation_id)
				return
			_set_flag(StoryFlags.OBJECTIVE_KEY, String(effect.get("key", "")))
		"record":
			_record_narrative(effect)
		"camera_focus":
			camera_focus_requested.emit(StringName(String(effect.get("target", ""))))
		_:
			_reject("Unknown dialogue effect '%s'. Ignored." % type_name)

func _record_narrative(effect: Dictionary) -> void:
	var source_name := String(effect.get("source", ""))
	var source_value := NarrativeEntry.source_from_id(source_name)
	if source_value < 0:
		_reject("Record effect has unknown source '%s'. Ignored." % source_name)
		return
	if _conversation.subjective and source_value in [NarrativeEntry.Source.OBSERVED, NarrativeEntry.Source.REPORTED]:
		_reject("Subjective conversation '%s' tried to record '%s' knowledge. Ignored." % [_conversation.conversation_id, source_name])
		return
	var entry_id := StringName(String(effect.get("entry_id", "")))
	if _narrative_state.record(entry_id, source_value, StringName(String(effect.get("speaker", ""))), String(effect.get("text", ""))):
		narrative_entry_recorded.emit(_narrative_state.get_entry(entry_id))

func _reject(reason: String) -> void:
	_note("dialogue.effect_refused")
	push_warning("DialogueRuntime: %s" % reason)
	effect_rejected.emit(reason)

func _finish() -> void:
	var finished_id := _conversation.conversation_id if _conversation else &""
	_active = false
	_awaiting_choice = false
	_node = null
	_pending_branch = &""
	_conversation = null
	_graph = null
	_note("dialogue.ended")
	conversation_finished.emit(finished_id)

func _get_flag(flag: StringName, default_value: Variant) -> Variant:
	return default_value if _game_state == null else _game_state.get_flag(flag, default_value)

func _set_flag(flag: StringName, value: Variant) -> void:
	if _game_state == null:
		push_error("DialogueRuntime: cannot set flag '%s' without GameState." % flag)
		return
	_game_state.set_flag(flag, value)
