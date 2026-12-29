class_name DialogueController
extends Node
## Owns the presentation side of conversations and inspections: loads content libraries,
## drives DialogueRuntime and DialoguePanel, manages backlog/locale re-rendering, and
## coordinates ReadLog and DialoguePlayback. Delegates heavy presentation, inspection,
## author-mode, and playback routines to helper modules.

const OfflineDiagnostics := preload("res://scripts/autoload/diagnostics.gd")

signal presentation_active_changed(active: bool)
signal conversation_started(conversation_id: StringName)
signal conversation_finished(conversation_id: StringName)
signal line_presented(line: Dictionary)
## True while a subjective (imagined) conversation is on screen.
signal subjective_changed(active: bool)
## Emitted when the display language changed, so the HUD can re-apply its prompt.
signal locale_applied(locale: String)
## Emitted once per check, whether it was rolled now or replayed from a record.
signal check_resolved(result: Dictionary)
## Relayed from the runtime: a conversation asked the camera to look at an interactable
## of the current room (`camera_focus` effect). `OpeningSequence` owns the camera.
signal camera_focus_requested(target: StringName)
## Emitted when the first line of an inspection is on screen, so passive inner
## voices can react to *reading* something rather than to standing near it.
signal inspection_presented(inspection_id: StringName)
## The author's applied edit replaced the words of the line already on screen
## (`refresh_author_dialogue`): no new line was presented, no effect ran, the story
## position did not move. Named apart from `line_presented` because the runtime already
## owns a signal of that name and the two mean different things.
signal author_line_refreshed

enum Mode { NONE, CONVERSATION, INSPECTION }

@export var panel_path: NodePath = ^"../GameUI/DialoguePanel"
@export var inspection_popup_path: NodePath = ^"../GameUI/InspectionPopup"
@export var backlog_path: NodePath = ^"../GameUI/BacklogPanel"
@export var check_overlay_path: NodePath = ^"../GameUI/CheckOverlay"

var _game_state: Node = null
var _narrative_state: Node = null
var _characters: CharacterDirectory = null
var _library: DialogueLibrary = null
var _inspections: InspectionLibrary = null
var _runtime: DialogueRuntime = null
var _panel: DialoguePanel = null
var _inspection_popup: InspectionPopup = null
var _backlog: BacklogPanel = null
var _overlay: CheckOverlay = null
var _abilities: InnerAbilities = null
var _resolver: CheckResolver = null

var _mode: Mode = Mode.NONE
var _queue: Array = []
var _subjective: bool = false
## Which inspection line is on screen, so a language switch can rebuild it.
var _active_inspection_id: StringName = &""
var _active_inspection_variant: String = ""
var _active_inspection_anchor: Variant = null
## The line the panel is showing right now, whatever produced it.
var _current_line: Dictionary = {}
## Every event the player has read, identified by content ids rather than by text.
## The backlog renders it; the tests read it to prove a language switch adds nothing.
var _history := DialogueHistory.new()
## Unified chronological literary narrative stream (shared with NarrativeState & UI).
var _stream: NarrativeStream = null
## True while a language switch is re-emitting the current line. The runtime cannot
## tell a rebind from a new node, so the controller says so explicitly instead of
## guessing from the text.
var _republishing: bool = false
## Lines read and options taken in any run. Shared with the settings screen.
var _read_log: ReadLog = null
## Auto and skip. Off (manual) until the player switches one on.
var _playback := DialoguePlayback.new()
## Whether the line on screen had been read before this showing: what skip goes by.
var _current_was_read := false
## The line on screen, not yet in the read log: {identity, locale, text}. A line is read once
## its whole text has been on screen (or the player moved past it), not when it starts to type.
var _pending_read: Dictionary = {}
## How much of the game's text has been read; built from the loaded content when first asked.
var _reading_progress: ReadingProgress = null
## The options on screen, with their ids, so a pick can be remembered.
var _current_choices: Array = []
## False while the window has lost focus: nothing is passed while nobody is looking.
var _window_focused := true
var _app_suspended := false
# Set only by the isolated author app. The ordinary game's library and input paths
# never load optional editor scripts or adopt a draft.
var _author_graph: Callable
var _author_editing := false


func _ready() -> void:
	DialoguePresentationHelper.initialize(self)


func is_busy() -> bool:
	return _mode != Mode.NONE


func get_mode() -> Mode:
	return _mode


## One start-up line for the whole text corpus, in debug builds only: how long loading
## every chapter in every language took, and what it produced. The libraries print their own
## per-chapter breakdown; this is the number that explains a slow start.
func _report_content_load() -> void:
	DialogueReadTracker.report_content_load(_library, _inspections)


func get_dialogue_library() -> DialogueLibrary:
	return _library


func get_inspection_library() -> InspectionLibrary:
	return _inspections


func get_runtime() -> DialogueRuntime:
	return _runtime


func get_abilities() -> InnerAbilities:
	return _abilities


func get_check_resolver() -> CheckResolver:
	return _resolver


func get_narrative_stream() -> NarrativeStream:
	if _stream == null:
		if _narrative_state != null and _narrative_state.has_method("get_stream"):
			_stream = _narrative_state.get_stream()
		else:
			_stream = NarrativeStream.new()
	return _stream


func append_system_event(
	text: String, content_key: String = "", source_event_id: String = "", metadata: Dictionary = {}
) -> Dictionary:
	return DialoguePresentationHelper.append_system_event(self, text, content_key, source_event_id, metadata)


func jump_to_node_debug(conversation_id: StringName, node_id: StringName) -> bool:
	return DialoguePresentationHelper.jump_to_node_debug(self, conversation_id, node_id)


## Replaces the dice core. The session seed is otherwise taken from the clock, so a
## test uses this to force a known outcome instead of re-running until it is lucky.
func set_check_resolver(resolver: CheckResolver) -> void:
	_resolver = resolver if resolver != null else CheckResolver.new()
	if _runtime != null:
		_runtime.set_resolver(_resolver)


## The seed every check in this run is derived from. A save carries it, so a check
## re-entered after a load shows the same faces instead of pretending the dice are
## fresh (ADR 0005 §3). The per-check *result* is already a flag, so both the roll
## and the branch it chose survive.
func get_session_seed() -> int:
	return _resolver.get_session_seed() if _resolver != null else 0


func set_session_seed(seed_value: int) -> void:
	if _resolver == null:
		_resolver = CheckResolver.new(seed_value)
		if _runtime != null:
			_runtime.set_resolver(_resolver)
		return
	_resolver.set_session_seed(seed_value)


## True while the current presentation is waiting for the player to pick a choice.
func has_pending_choices() -> bool:
	return _mode == Mode.CONVERSATION and _runtime != null and _runtime.is_awaiting_choice()


## True while a subjective (imagined) sequence is on screen.
func is_presenting_subjective() -> bool:
	return _subjective


## Presentation intents, exposed for automated tests and for a future input
## remapping layer. The UI calls the same code paths through signals.
func advance_presentation() -> void:
	_on_advance_requested()


func select_choice(index: int) -> void:
	_on_choice_selected(index)


## The reading modes. Tests switch them through the same intents the panel sends.
func get_playback() -> DialoguePlayback:
	return _playback


func toggle_auto() -> void:
	_on_auto_toggle_requested()


func request_skip() -> void:
	_on_skip_requested()


func get_read_log() -> ReadLog:
	return _read_log


## Uses `log` for what was read, instead of the shared one. For tests that must not touch
## the player's file.
func set_read_log(replacement: ReadLog) -> void:
	_read_log = replacement if replacement != null else ReadLog.shared()


## Whether the line on screen had been read in an earlier showing.
## How much of the game's text has been read, in any run, as `ReadingProgress.measure()`
## gives it for the language on screen. Measured on every call, so it is always current.
func get_reading_progress() -> Dictionary:
	if _reading_progress == null:
		_reading_progress = ReadingProgress.build(_library, _inspections)
	return _reading_progress.measure(_read_log, L10n.current)


func was_current_line_read() -> bool:
	return _current_was_read


## The line the player is currently reading, if any. Used by tests and by the
## language switch to prove the same line is re-rendered.
func get_current_line() -> Dictionary:
	if not _current_line.is_empty():
		return _current_line
	if _mode == Mode.CONVERSATION and _runtime != null:
		return _runtime.get_current_line()
	return {}


func set_author_graph_provider(provider: Callable) -> void:
	_author_graph = provider


func set_author_editing(active: bool) -> void:
	_author_editing = active and _author_graph.is_valid() and get_tree().paused
	if _author_editing:
		_playback.stop()


func _graph_for(conversation: StringName) -> DialogueGraph:
	var shipped := _library.get_graph(conversation)
	if shipped != null and _author_graph.is_valid():
		var draft := _author_graph.call(shipped.chapter, shipped.locale) as DialogueGraph
		if draft != null and draft.has_conversation(conversation):
			return draft
	return shipped


func refresh_author_dialogue() -> bool:
	return DialogueAuthorMode.refresh_author_dialogue(self)


func author_go_back() -> String:
	return DialogueAuthorMode.author_go_back(self)


func _author_back_target() -> Dictionary:
	return DialogueAuthorMode.author_back_target(_history, _runtime)


## Switches the display language. Safe mid-scene: texts are re-rendered from the
## same node ids and no effect is applied twice.
func apply_locale(locale: String) -> bool:
	if _library == null or _inspections == null:
		return false
	var code := L10n.normalize(locale)
	if not _library.set_locale(code):
		return false
	_inspections.set_locale(code)
	if _abilities != null:
		_abilities.set_locale(code)
	# Everything inside this window is a re-render of the line already on screen. The
	# runtime re-emits it, and the controller must not treat that as a new event: no
	# effect, no record, no flag, no new backlog row.
	_republishing = true
	if _mode == Mode.CONVERSATION and _runtime != null and _runtime.is_active():
		var graph := _graph_for(_runtime.get_active_conversation_id())
		_runtime.rebind_graph(graph)
	elif _mode == Mode.INSPECTION and not String(_active_inspection_id).is_empty():
		_refresh_inspection_text()
	_republishing = false
	if _panel != null:
		_panel.refresh_static_text()
	if _inspection_popup != null:
		_inspection_popup.refresh_static_text()
	if _backlog != null:
		_backlog.rebuild()
	var stream := get_narrative_stream()
	if stream != null:
		stream.re_render_all(_render_entry, _abilities)
		if _panel != null and _panel.has_method("rebuild_stream"):
			_panel.rebuild_stream()
	locale_applied.emit(code)
	return true


## Localized prompt for an interactable: "Look at", "Talk to Q", "Try the door".
## Content data (inspection prompt, locale key) wins over the scene's fallback
## text, so no scene needs editing when a language is added.
func get_interact_prompt(interactable: Interactable) -> String:
	return DialogueInspectionHelper.get_interact_prompt(interactable, _inspections, _characters)


func _resolve_key(key: String, interactable: Interactable) -> String:
	return DialogueInspectionHelper.resolve_prompt_key(key, interactable, _characters)


## Starts an authored conversation. Returns false when content is missing or a
## presentation is already running.
func play_conversation(conversation_id: StringName) -> bool:
	if is_busy():
		OfflineDiagnostics.note("dialogue.start_refused", {"reason": "busy"})
		push_error("DialogueController: cannot start '%s' while busy." % conversation_id)
		return false
	if _library == null:
		OfflineDiagnostics.note("dialogue.start_refused", {"reason": "no_graph"})
		push_error("DialogueController: dialogue library failed to load.")
		return false
	var graph := _graph_for(conversation_id)
	if graph == null:
		OfflineDiagnostics.note("dialogue.start_refused", {"reason": "unknown_conversation"})
		push_error("DialogueController: unknown conversation '%s'." % conversation_id)
		return false

	_mode = Mode.CONVERSATION
	_set_active(true)
	if not _runtime.start(graph, conversation_id):
		_mode = Mode.NONE
		_set_active(false)
		return false
	return true


## Shows an inspectable object. The first read applies its effects, records its
## knowledge entry, and may add a separate recollection line; later reads show
## only the repeat text and change nothing.
func present_inspection(inspection_id: StringName, world_anchor: Variant = null) -> bool:
	if is_busy():
		return false
	if _inspections == null:
		push_error("DialogueController: inspection library failed to load.")
		return false
	var inspection := _inspections.get_inspection(inspection_id)
	if inspection == null:
		push_error("DialogueController: unknown inspection '%s'." % inspection_id)
		return false

	var already_seen := bool(_game_state.get_flag(StoryFlags.inspection_seen_flag(inspection_id), false))
	_queue = DialogueInspectionHelper.build_inspection_queue(
		inspection, inspection_id, already_seen, _characters
	)
	if not already_seen:
		if _first_read_changes_state(inspection):
			_play_world_sound(&"play_pickup")
		else:
			_play_world_sound(&"play_paper")

	_active_inspection_anchor = world_anchor
	_mode = Mode.INSPECTION
	_set_active(true)
	_present_next_queued_line()
	inspection_presented.emit(inspection_id)
	return true


static func _first_read_changes_state(inspection: InspectionLibrary.InspectionData) -> bool:
	return DialogueInspectionHelper.first_read_changes_state(inspection)


func _play_world_sound(method: StringName) -> void:
	var audio: Node = get_node_or_null(^"/root/WorldAudio")
	if audio != null and audio.has_method(method):
		audio.call(method)


func _observation_text(inspection: InspectionLibrary.InspectionData, already_seen: bool) -> String:
	return DialogueInspectionHelper.observation_text(inspection, already_seen)


func _recall_title(inspection: InspectionLibrary.InspectionData) -> String:
	return String(inspection.title)


func _build_inspection_line(
	inspection: InspectionLibrary.InspectionData, text: String
) -> Dictionary:
	return DialogueInspectionHelper.build_inspection_line(inspection, text, _characters)


func _role_text(speaker_id: StringName) -> String:
	return DialogueInspectionHelper.role_text(speaker_id, _characters)


func _present_next_queued_line() -> void:
	if _queue.is_empty():
		_close_presentation()
		return
	var line: Dictionary = _queue.pop_front()
	_present_line(line)


func _present_line(line: Dictionary, republished: bool = false) -> void:
	DialoguePresentationHelper.present_line(self, line, republished)


func _publish_again(line: Dictionary) -> void:
	DialoguePresentationHelper.publish_again(self, line)


## Re-renders the line currently on screen after a language change. Only the visible
## text is rebuilt; state stays exactly as it was.
func _refresh_inspection_text() -> void:
	var inspection := _inspections.get_inspection(_active_inspection_id)
	if inspection == null:
		return
	var line := _compose_inspection(inspection, _active_inspection_variant)
	if String(line.get("text", "")).is_empty():
		return
	_present_line(line, true)


## Rebuilds one inspection line from its id and variant, in the current language. Used
## both for the line on screen and for the backlog, so first read, repeat read and
## recollection keep their own text, badge and title after any number of switches.
func _compose_inspection(
	inspection: InspectionLibrary.InspectionData, variant: String
) -> Dictionary:
	return DialogueInspectionHelper.compose_inspection(inspection, variant, _characters)


func _descriptor(line: Dictionary) -> Dictionary:
	return DialogueInspectionHelper.descriptor(line)


## Turns a stored descriptor back into a line in the current language. The backlog
## calls this on a language switch; it reads content and never writes state.
func _render_entry(descriptor: Dictionary) -> Dictionary:
	return DialogueAuthorMode.render_entry(self, descriptor)


func _apply_line_state(line: Dictionary) -> void:
	DialoguePresentationHelper.apply_line_state(self, line)


func _apply_inspection_effect(effect: Dictionary) -> void:
	DialoguePresentationHelper.apply_inspection_effect(self, effect)


func _on_line_changed(line: Dictionary) -> void:
	_present_line(line, _republishing)


func _on_check_resolved(result: Dictionary) -> void:
	DialoguePresentationHelper.handle_check_resolved(self, result)


func _on_choices_changed(choices: Array) -> void:
	_current_choices = _describe_choices(choices)
	_panel.set_choices(_current_choices)


func _describe_choices(choices: Array) -> Array:
	return DialogueReadTracker.describe_choices(choices, _read_log, _runtime)


func _on_runtime_conversation_started(conversation_id: StringName) -> void:
	conversation_started.emit(conversation_id)


func _on_runtime_conversation_finished(conversation_id: StringName) -> void:
	_close_presentation()
	conversation_finished.emit(conversation_id)


func _close_presentation() -> void:
	DialoguePresentationHelper.close_presentation(self)


func _set_active(active: bool) -> void:
	presentation_active_changed.emit(active)


func _on_advance_requested() -> void:
	if _author_editing:
		return
	# Moving on is the player saying the line has been read. The panel and auto only ask once
	# the text is all on screen; `advance_presentation()` from code is taken at its word.
	_commit_read()
	if _overlay != null:
		_overlay.hide_check()
	match _mode:
		Mode.CONVERSATION:
			_runtime.advance()
		Mode.INSPECTION:
			_present_next_queued_line()


func _on_choice_selected(index: int) -> void:
	DialoguePresentationHelper.handle_choice_selected(self, index)


func _on_backlog_requested() -> void:
	if _author_editing or _backlog == null:
		return
	if _backlog.is_open():
		_backlog.close()
	else:
		_backlog.open()


# --- Read log and reading modes ----------------------------------------------------


## Takes the line that just appeared and tells playback about it. The "read before" answer
## is taken now, from the log as it was; the line itself goes into the log only once it has
## been shown whole (`_commit_read_if_shown`).
func _remember_line(line: Dictionary, identity: String) -> void:
	var text := String(line.get("text", ""))
	var locale := L10n.current
	_current_was_read = _read_log != null and _read_log.is_read(identity, locale, text)
	_pending_read = {"identity": identity, "locale": locale, "text": text}
	_playback.begin_line(identity, text.length(), _current_was_read, locale)


func _commit_read_if_shown() -> void:
	DialogueReadTracker.commit_read_if_shown(self)


func _commit_read() -> void:
	if _pending_read.is_empty():
		return
	if _read_log != null:
		_read_log.mark_read(
			String(_pending_read["identity"]), String(_pending_read["locale"]), String(_pending_read["text"])
		)
	_pending_read = {}


func _choice_identity(choice: Dictionary) -> String:
	return DialogueReadTracker.choice_identity(_runtime, choice)


func _process(delta: float) -> void:
	DialogueReadTracker.tick_playback(self, delta)


func _notification(what: int) -> void:
	match what:
		NOTIFICATION_APPLICATION_FOCUS_OUT:
			_window_focused = false
		NOTIFICATION_APPLICATION_FOCUS_IN:
			_window_focused = true
		NOTIFICATION_APPLICATION_RESUMED:
			_app_suspended = false
		NOTIFICATION_APPLICATION_PAUSED:
			_app_suspended = true
			_commit_read_if_shown()
			if _read_log != null:
				_read_log.flush()
		NOTIFICATION_WM_CLOSE_REQUEST, NOTIFICATION_EXIT_TREE:
			_commit_read_if_shown()
			if _read_log != null:
				_read_log.flush()


func _on_auto_toggle_requested() -> void:
	if not _author_editing:
		_playback.toggle_auto()

func _on_skip_requested() -> void:
	if not _author_editing:
		_playback.press_skip()

func _on_playback_mode_changed(mode: int, reason: StringName) -> void:
	var notice := L10n.t("ui.dialogue_skip_stopped") if reason == DialoguePlayback.REASON_UNREAD else ""
	if _panel != null:
		_panel.set_playback_state(mode, notice)

func _connect_playback_settings() -> void:
	var settings := get_node_or_null(^"/root/Settings")
	if settings == null:
		return
	if not settings.is_connected("setting_changed", _on_playback_setting_changed):
		settings.connect("setting_changed", _on_playback_setting_changed)
	_on_playback_setting_changed(&"all")

func _on_playback_setting_changed(key: StringName) -> void:
	DialogueReadTracker.apply_playback_setting(self, _playback, key)
