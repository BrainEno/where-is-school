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
	ctrl._inspection_popup = ctrl.get_node_or_null(ctrl.inspection_popup_path) as InspectionPopup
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
	elif ctrl._panel.has_method("get_audio_choreographer"):
		ctrl._overlay.set_audio_choreographer(ctrl._panel.get_audio_choreographer())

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
	if ctrl._inspection_popup != null:
		ctrl._inspection_popup.advance_requested.connect(ctrl._on_advance_requested)
		ctrl._inspection_popup.backlog_requested.connect(ctrl._on_backlog_requested)
		ctrl._inspection_popup.refresh_static_text()
	if ctrl._read_log == null:
		ctrl._read_log = ReadLog.shared()
	ctrl._playback.mode_changed.connect(ctrl._on_playback_mode_changed)
	ctrl._connect_playback_settings()
	if ctrl._backlog != null:
		ctrl._backlog.hide()
		ctrl._backlog.set_resolver(ctrl._render_entry)
	var stream := ctrl.get_narrative_stream()
	if ctrl._panel.has_method("bind_narrative_stream"):
		ctrl._panel.bind_narrative_stream(stream)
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
	var use_inspection_popup := (
		ctrl._mode == DialogueController.Mode.INSPECTION and ctrl._inspection_popup != null
	)
	if use_inspection_popup:
		ctrl._inspection_popup.show_line(line, ctrl._active_inspection_anchor, false)
	else:
		var stream := ctrl.get_narrative_stream()
		var stream_entry := stream.append_from_line(line, descriptor, ctrl._abilities)
		if ctrl._panel.has_method("set_active_stream_entry"):
			ctrl._panel.set_active_stream_entry(String(stream_entry.get("entry_id", "")))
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
	var identity := String(descriptor.get("identity", ""))
	var use_inspection_popup := (
		ctrl._mode == DialogueController.Mode.INSPECTION and ctrl._inspection_popup != null
	)
	if not use_inspection_popup and not identity.is_empty():
		var stream := ctrl.get_narrative_stream()
		var speaker_id := String(line.get("speaker_id", ""))
		var role := String(line.get("speaker_role", ""))
		if not speaker_id.is_empty() and L10n.has_key("role.%s" % speaker_id):
			role = L10n.t("role.%s" % speaker_id)
		var matched_tail := stream.update_last_by_identity(identity, {
			"content": String(line.get("text", "")),
			"title": String(line.get("title", "")),
			"speaker_display_name": String(line.get("speaker_name", "")),
			"speaker_role": role,
		})
		if not matched_tail and ctrl._panel.has_method("set_active_stream_entry"):
			ctrl._panel.set_active_stream_entry("")
	ctrl._pending_read = {
		"identity": identity,
		"locale": L10n.current,
		"text": String(line.get("text", "")),
	}
	if use_inspection_popup:
		ctrl._inspection_popup.show_line(line, ctrl._active_inspection_anchor, true)
	else:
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
	ctrl._active_inspection_anchor = null
	ctrl._panel.close()
	if ctrl._inspection_popup != null:
		ctrl._inspection_popup.close()
	if ctrl._subjective:
		ctrl._subjective = false
		ctrl.subjective_changed.emit(false)
	ctrl._set_active(false)


static func append_system_event(
	ctrl: DialogueController,
	text: String,
	content_key: String,
	source_event_id: String,
	metadata: Dictionary
) -> Dictionary:
	var entry := ctrl.get_narrative_stream().append_system_event(
		text, content_key, source_event_id, metadata
	)
	if ctrl._panel != null and ctrl._panel.has_method("append_stream_entry") and ctrl._panel.get_stream_view() == null:
		ctrl._panel.append_stream_entry(entry)
	return entry


static func jump_to_node_debug(
	ctrl: DialogueController, conversation_id: StringName, node_id: StringName
) -> bool:
	if ctrl._mode == DialogueController.Mode.CONVERSATION and ctrl._runtime != null and ctrl._runtime.is_active():
		if ctrl._runtime.get_active_conversation_id() == conversation_id:
			return ctrl._runtime.jump_to_node_debug(node_id)
	if ctrl.is_busy():
		if ctrl._runtime != null and ctrl._runtime.is_active():
			ctrl._runtime.abort_debug()
		close_presentation(ctrl)
	var graph := ctrl._graph_for(conversation_id)
	if graph == null:
		return false
	ctrl._mode = DialogueController.Mode.CONVERSATION
	ctrl._set_active(true)
	if not ctrl._runtime.start(graph, conversation_id, node_id):
		ctrl._mode = DialogueController.Mode.NONE
		ctrl._set_active(false)
		return false
	return true


static func handle_check_resolved(ctrl: DialogueController, result: Dictionary) -> void:
	ctrl.check_resolved.emit(result)
	if String(result.get("kind", "visible")) != "visible":
		if result.get("success", false) == true and ctrl._panel != null and ctrl._panel.has_method("get_audio_choreographer"):
			var audio: DialogueAudioChoreographer = ctrl._panel.get_audio_choreographer()
			if audio != null and is_instance_valid(audio):
				audio.play_passive_chime()
		return
	var ability_id := StringName(String(result.get("ability", "")))
	var ability_name := ""
	if ctrl._abilities != null and ctrl._abilities.has_ability(ability_id):
		ability_name = ctrl._abilities.get_ability(ability_id).display_name
	ctrl.get_narrative_stream().append_skill_check(ability_id, ability_name, result)
	if ctrl._overlay != null:
		ctrl._overlay.present(ability_id, ability_name, result)
	if ctrl._panel != null and ctrl._panel.has_method("notify_check_resolved"):
		ctrl._panel.notify_check_resolved(result)


static func handle_choice_selected(ctrl: DialogueController, index: int) -> void:
	if ctrl._author_editing or ctrl._mode != DialogueController.Mode.CONVERSATION:
		return
	ctrl._commit_read()
	var chosen_dict: Dictionary = {}
	for candidate: Variant in ctrl._current_choices:
		if candidate is Dictionary and int((candidate as Dictionary).get("index", -1)) == index:
			chosen_dict = candidate as Dictionary
			break
	if ctrl._read_log != null and not chosen_dict.is_empty():
		ctrl._read_log.mark_chosen(ctrl._choice_identity(chosen_dict))
	if ctrl._panel != null and ctrl._panel.has_method("set_active_stream_entry"):
		ctrl._panel.set_active_stream_entry("")
	if not chosen_dict.is_empty():
		var conv_id := String(ctrl._runtime.get_active_conversation_id()) if ctrl._runtime != null else ""
		var node_id := String(ctrl._runtime.get_current_node_id()) if ctrl._runtime != null else ""
		ctrl.get_narrative_stream().append_choice_record(
			String(chosen_dict.get("text", "")),
			StringName(String(chosen_dict.get("choice_id", ""))),
			"%s/%s" % [conv_id, node_id]
		)
	ctrl._current_choices = []
	ctrl._panel.set_choices([])
	ctrl._runtime.choose(index)
