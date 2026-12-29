class_name DialogueReadTracker
extends RefCounted
## Read-log tracking, playback tick, settings binding, and debug corpus timing
## helpers for DialogueController.

const OfflineDiagnostics := preload("res://scripts/autoload/diagnostics.gd")


static func report_content_load(
	library: DialogueLibrary,
	inspections: InspectionLibrary
) -> void:
	if not OS.is_debug_build():
		return
	if library == null or inspections == null:
		return
	var dialogue_report: Dictionary = library.get_load_report()
	var inspection_report: Dictionary = inspections.get_load_report()
	var total := int(dialogue_report.get("total_usec", 0))
	total += int(inspection_report.get("total_usec", 0))
	OfflineDiagnostics.note("assets.text_load_timing", {
		"elapsed_ms": int(total / 1000.0),
		"dialogue_locales": dialogue_report.get("locales", {}).size(),
		"inspection_locales": inspection_report.get("locales", {}).size(),
	})
	print(
		(
			"DialogueController: text corpus loaded in %.1f ms "
			+ "(%d dialogue language(s), %d inspection language(s))."
		)
		% [
			total / 1000.0,
			int(dialogue_report.get("locales", {}).size()),
			int(inspection_report.get("locales", {}).size()),
		]
	)


static func describe_choices(
	choices: Array,
	read_log: ReadLog,
	runtime: DialogueRuntime
) -> Array:
	var shown := []
	for choice: Variant in choices:
		var entry: Dictionary = (choice as Dictionary).duplicate()
		entry["chosen_before"] = read_log != null and read_log.has_chosen(choice_identity(runtime, entry))
		shown.append(entry)
	return shown


static func choice_identity(runtime: DialogueRuntime, choice: Dictionary) -> String:
	if runtime == null:
		return ""
	var line := runtime.get_current_line()
	return ReadLog.choice_identity(
		runtime.get_active_conversation_id(),
		StringName(String(line.get("node_id", ""))),
		StringName(String(choice.get("choice_id", "choice_%d" % int(choice.get("index", 0)))))
	)


static func commit_read_if_shown(c: DialogueController) -> void:
	if c._author_editing or c._pending_read.is_empty():
		return
	if c._mode == DialogueController.Mode.INSPECTION and c._inspection_popup != null:
		if not is_instance_valid(c._inspection_popup) or c._inspection_popup.is_revealing():
			return
	elif not is_instance_valid(c._panel) or c._panel.is_revealing():
		return
	c._commit_read()


static func tick_playback(c: DialogueController, delta: float) -> void:
	if c._panel == null:
		return
	c._commit_read_if_shown()
	if c._playback.is_holding_skip() and not Input.is_action_pressed(&"dialogue_skip"):
		c._playback.release_skip()
	var is_inspection_popup := (
		c._mode == DialogueController.Mode.INSPECTION and c._inspection_popup != null
	)
	var presenting := (
		c._inspection_popup.visible if is_inspection_popup else (c._mode != DialogueController.Mode.NONE and c._panel.visible)
	)
	var revealing := (
		c._inspection_popup.is_revealing() if is_inspection_popup else c._panel.is_revealing()
	)
	var view := {
		"presenting": presenting,
		"revealing": revealing,
		"choices": false if is_inspection_popup else c._panel.has_choices(),
		"blocked": c._app_suspended or not c._window_focused or (c._backlog != null and c._backlog.is_open()),
		"check": c._overlay != null and c._overlay.visible,
	}
	match c._playback.tick(delta, view):
		DialoguePlayback.COMPLETE:
			if is_inspection_popup:
				c._inspection_popup.complete_reveal()
			else:
				c._panel.complete_reveal()
		DialoguePlayback.ADVANCE:
			c._on_advance_requested()


static func apply_playback_setting(
	owner: Node,
	playback: DialoguePlayback,
	key: StringName
) -> void:
	var settings := owner.get_node_or_null(^"/root/Settings")
	if settings == null:
		return
	if (key == &"all" or key == &"auto_speed") and settings.has_method("get_auto_speed"):
		playback.set_auto_speed(StringName(settings.call("get_auto_speed")))
	if (key == &"all" or key == &"skip_scope") and settings.has_method("get_skip_scope"):
		playback.set_skip_scope(StringName(settings.call("get_skip_scope")))
