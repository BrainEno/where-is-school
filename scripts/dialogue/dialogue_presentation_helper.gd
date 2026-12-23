class_name DialoguePresentationHelper
extends RefCounted
## Initialization, line presentation, inspection state application, and teardown
## helpers for DialogueController.

const OfflineDiagnostics := preload("res://scripts/autoload/diagnostics.gd")


static func initialize(ctrl: DialogueController) -> void:
	ctrl._game_state = ctrl.get_node_or_null(^"/root/GameState")
	if ctrl._game_state == null:
		push_error("DialogueController: GameState autoload is missing; story flags cannot be written.")
	ctrl._narrative_state = ctrl.get_node_or_null(^"/root/NarrativeState")
	if ctrl._narrative_state == null:
		push_error("DialogueController: NarrativeState autoload is missing; knowledge cannot be recorded.")

	ctrl._panel = ctrl.get_node_or_null(ctrl.panel_path) as DialoguePanel
	if ctrl._panel == null:
		push_error("DialogueController: dialogue panel not found at '%s'." % ctrl.panel_path)
		return
	ctrl._backlog = ctrl.get_node_or_null(ctrl.backlog_path) as BacklogPanel
	if ctrl._backlog == null:
		push_error("DialogueController: backlog panel not found at '%s'." % ctrl.backlog_path)

	ctrl._abilities = InnerAbilities.load_all()
	if not ctrl._abilities.is_valid():
		OfflineDiagnostics.note("assets.load_failed", {"kind": "abilities"})
		push_error("DialogueController: %s" % ctrl._abilities.describe_errors())

	ctrl._characters = CharacterDirectory.load_all(ctrl._abilities)
	if not ctrl._characters.errors.is_empty():
		OfflineDiagnostics.note("assets.load_failed", {"kind": "characters"})
	for message in ctrl._characters.errors:
		push_error("DialogueController: %s" % message)
	ctrl._resolver = CheckResolver.new(int(Time.get_unix_time_from_system()))

	ctrl._library = DialogueLibrary.load_all(ctrl._abilities)
	if not ctrl._library.is_valid():
		OfflineDiagnostics.note("assets.load_failed", {"kind": "dialogue"})
		push_error("DialogueController: %s" % ctrl._library.describe_errors())

	ctrl._inspections = InspectionLibrary.load_all()
	if not ctrl._inspections.is_valid():
		OfflineDiagnostics.note("assets.load_failed", {"kind": "inspections"})
		push_error("DialogueController: %s" % ctrl._inspections.describe_errors())
	ctrl._report_content_load()

	ctrl._overlay = ctrl.get_node_or_null(ctrl.check_overlay_path) as CheckOverlay
	if ctrl._overlay == null:
		push_error("DialogueController: check overlay not found at '%s'." % ctrl.check_overlay_path)

	ctrl._runtime = DialogueRuntime.new(
		ctrl._game_state, ctrl._narrative_state, ctrl._characters, ctrl._abilities, ctrl._resolver
	)
	ctrl._runtime.line_changed.connect(ctrl._on_line_changed)
	ctrl._runtime.check_resolved.connect(ctrl._on_check_resolved)
	ctrl._runtime.camera_focus_requested.connect(ctrl.camera_focus_requested.emit)
	ctrl._runtime.choices_changed.connect(ctrl._on_choices_changed)
	ctrl._runtime.conversation_started.connect(ctrl._on_runtime_conversation_started)
	ctrl._runtime.conversation_finished.connect(ctrl._on_runtime_conversation_finished)

	ctrl._panel.advance_requested.connect(ctrl._on_advance_requested)
	ctrl._panel.choice_selected.connect(ctrl._on_choice_selected)
	ctrl._panel.backlog_requested.connect(ctrl._on_backlog_requested)
	ctrl._panel.auto_toggle_requested.connect(ctrl._on_auto_toggle_requested)
	ctrl._panel.skip_requested.connect(ctrl._on_skip_requested)
	if ctrl._read_log == null:
		ctrl._read_log = ReadLog.shared()
	ctrl._playback.mode_changed.connect(ctrl._on_playback_mode_changed)
	ctrl._connect_playback_settings()
	if ctrl._backlog != null:
		ctrl._backlog.hide()
		ctrl._backlog.set_resolver(ctrl._render_entry)
	ctrl._panel.refresh_static_text()

	var loc := ctrl.get_node_or_null(^"/root/Loc")
	if loc != null and loc.has_signal("locale_changed"):
		loc.locale_changed.connect(ctrl.apply_locale)


static func present_line(ctrl: DialogueController, line: Dictionary, republished: bool = false) -> void:
	if republished:
		publish_again(ctrl, line)
		return
	ctrl._current_line = line
	var descriptor := ctrl._descriptor(line)
	ctrl._history.record(descriptor)
	apply_line_state(ctrl, line)
	ctrl._remember_line(line, String(descriptor.get("identity", "")))
	ctrl._panel.show_line(line)
	ctrl._commit_read_if_shown()
	if ctrl._backlog != null:
		ctrl._backlog.add_entry(descriptor)
	var is_subjective := bool(line.get("subjective", false))
	if is_subjective != ctrl._subjective:
		ctrl._subjective = is_subjective
		ctrl.subjective_changed.emit(ctrl._subjective)
	ctrl.line_presented.emit(line)


static func publish_again(ctrl: DialogueController, line: Dictionary) -> void:
	ctrl._current_line = line
	var descriptor := ctrl._descriptor(line)
	ctrl._history.update_last(descriptor)
	ctrl._pending_read = {
		"identity": String(descriptor.get("identity", "")),
		"locale": L10n.current,
		"text": String(line.get("text", "")),
	}
	ctrl._panel.show_line(line, true)
	ctrl._commit_read_if_shown()
	if ctrl._backlog != null:
		ctrl._backlog.replace_last(descriptor)


static func apply_line_state(ctrl: DialogueController, line: Dictionary) -> void:
	if ctrl._game_state == null:
		return
	if line.has("effects"):
		for effect: Dictionary in line.get("effects", []):
			apply_inspection_effect(ctrl, effect)
	if line.has("record"):
		var record: Dictionary = line["record"]
		if ctrl._narrative_state != null:
			ctrl._narrative_state.record(
				StringName(String(record.get("entry_id", ""))),
				int(record.get("source", int(NarrativeEntry.Source.OBSERVED))),
				StringName(String(record.get("speaker", "protagonist"))),
				String(record.get("text", ""))
			)
	if line.has("set_flag"):
		ctrl._game_state.set_flag(StringName(String(line["set_flag"])), true)
	if ctrl._mode == DialogueController.Mode.INSPECTION:
		ctrl._active_inspection_variant = String(line.get("variant", ""))
		ctrl._active_inspection_id = StringName(String(line.get("inspection_id", "")))


static func apply_inspection_effect(ctrl: DialogueController, effect: Dictionary) -> void:
	match String(effect.get("type", "")):
		"set_flag":
			ctrl._game_state.set_flag(StringName(String(effect.get("flag", ""))), effect.get("value", true))
		"set_objective":
			ctrl._game_state.set_flag(StoryFlags.OBJECTIVE_KEY, String(effect.get("key", "")))
		_:
			push_error("DialogueController: unsupported inspection effect '%s'." % effect.get("type", ""))


static func close_presentation(ctrl: DialogueController) -> void:
	ctrl._queue.clear()
	ctrl._current_choices = []
	ctrl._commit_read_if_shown()
	ctrl._pending_read = {}
	if ctrl._read_log != null:
		ctrl._read_log.flush()
	if ctrl._overlay != null:
		ctrl._overlay.hide_check()
	ctrl._mode = DialogueController.Mode.NONE
	ctrl._active_inspection_id = &""
	ctrl._active_inspection_variant = ""
	ctrl._panel.close()
	if ctrl._subjective:
		ctrl._subjective = false
		ctrl.subjective_changed.emit(false)
	ctrl._set_active(false)
