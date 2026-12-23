class_name SettingsPanel
extends Control
## The settings screen: text size/speed, volume dials, display/language, diagnostics,
## and keyboard/gamepad rebinding. Changes apply and save immediately via `Settings`.
## Row construction, focus-grid linking, option catalogs, and input capture are delegated
## to `SettingsControlsBuilder` and `SettingsOptionsCatalog`.

const MobileLayout := preload("res://scripts/ui/mobile_layout.gd")
const HandheldStyle := preload("res://scripts/ui/handheld_style.gd")
const StoryEditorEntry := preload("res://scripts/ui/story_editor_entry.gd")

signal closed

const OfflineDiagnostics := preload("res://scripts/autoload/diagnostics.gd")

const CAPTURE_SECONDS := 6.0
## How long the first press of "Forget what was read" waits for the second.
const CLEAR_CONFIRM_SECONDS := 4.0
const PANEL_MAX_WIDTH := 980.0
const MOBILE_PANEL_WIDTH := 680.0
const OUTER_MARGIN := 40.0

var _factor := 1.0
var _panel: PanelContainer = null
var _outer: MarginContainer
var _scroll: ScrollContainer = null
var _rows: VBoxContainer = null
var _status: Label = null
var _title: Label = null
var _back: Button = null
## Touch-only confirmation of edits, not a second write or an entry in desktop focus.
var _done: Button = null
var _story_feedback := ""
## The `{name}` values behind `_story_feedback`; a refused write names the step that failed.
var _story_feedback_args := {}
## id -> the focusable control for that row.
var _controls: Dictionary = {}
var _capture_action := StringName()
var _capture_device := StringName()
var _capture_deadline_msec := 0
## The read log the "forget" row shows and clears; the shared one unless a test sets another.
var _read_log: ReadLog = null
var _clear_armed_until_msec := 0
var _rebuild_queued := false
var _focus_after_rebuild := StringName()


func _init() -> void:
	name = "SettingsPanel"
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_STOP
	visible = false


func _ready() -> void:
	SettingsControlsBuilder.build_chrome(self)
	var settings := _settings()
	if settings != null:
		settings.connect("setting_changed", _on_setting_changed)
		settings.connect("bindings_changed", _on_bindings_changed)
		settings.connect("input_device_changed", _on_device_changed)
	var loc := get_node_or_null(^"/root/Loc")
	if loc != null:
		loc.connect("locale_changed", _on_locale_changed)
	MobileLayout.watch(self, _fit)
	_rebuild()


func open() -> void:
	_cancel_capture()
	# A fresh visit starts on the first rows rather than a previous swipe's offset.
	_story_feedback = ""
	_story_feedback_args = {}
	_rebuild(false)
	show()
	_fit()
	focus_row(&"text_size")


## Preferences save as they change. Done is a visible way back on touch, not a second write.
func _on_done_pressed() -> void:
	close()


func close() -> void:
	if not visible:
		return
	_cancel_capture()
	hide()
	closed.emit()


func is_open() -> bool:
	return visible


## The focusable control of a row: `text_size`, `text_speed`, `auto_speed`, `skip_scope`,
## `clear_read_log`, `sprint_mode`, `volume_master`,
## `volume_music`, `volume_sfx`, `ui_scale`, `fullscreen`, `language`,
## `open_logs`, `export_diagnostics`, `story_editor`,
## `bind_<action>_keyboard`, `bind_<action>_gamepad`, `restore_bindings`, `back`, and the
## touch-only `done`.
func get_row_control(id: StringName) -> Control:
	if id == &"back":
		return _back
	if id == &"done":
		return _done
	return _controls.get(id) as Control


func get_row_ids() -> Array[StringName]:
	var ids: Array[StringName] = []
	for id: Variant in _controls.keys():
		ids.append(StringName(id))
	ids.append(&"back")
	if _done != null and _done.visible:
		ids.append(&"done")
	return ids


func focus_row(id: StringName) -> void:
	var control := get_row_control(id)
	if control != null and control.is_inside_tree():
		control.grab_focus()


func get_panel() -> PanelContainer:
	return _panel


func get_scroll() -> ScrollContainer:
	return _scroll


func get_status_text() -> String:
	return _status.text if _status != null else ""


func is_capturing() -> bool:
	return not String(_capture_action).is_empty()


## Starts waiting for a new key (`device` "keyboard") or button (`device` "gamepad").
func start_capture(action: StringName, device: StringName) -> void:
	_capture_action = action
	_capture_device = device
	_capture_deadline_msec = Time.get_ticks_msec() + int(CAPTURE_SECONDS * 1000.0)
	var wait_key := "settings.capture_key" if device == &"keyboard" else "settings.capture_pad"
	_status.text = L10n.t(wait_key, {"action": _action_name(action)})
	var control := get_row_control(_bind_id(action, device)) as Button
	if control != null:
		control.text = "…"


# --- Building --------------------------------------------------------------------


func _rebuild(keep_scroll: bool = true) -> void:
	SettingsControlsBuilder.rebuild(self, keep_scroll)


func _link_focus() -> void:
	SettingsControlsBuilder.link_focus(self)


func _queue_rebuild(focus: StringName = &"") -> void:
	if not String(focus).is_empty():
		_focus_after_rebuild = focus
	if _rebuild_queued:
		return
	_rebuild_queued = true
	call_deferred("_rebuild")


func _show_choice(button: Button) -> void:
	var options: Array = button.get_meta(&"options", [])
	var index := int(button.get_meta(&"index", 0))
	if options.is_empty():
		button.text = ""
		return
	var option: Dictionary = options[index]
	button.text = "‹  %s  ›" % String(option.get("label", ""))


func _binding_width() -> float:
	return 150.0 * _factor


func _bind_id(action: StringName, device: StringName) -> StringName:
	return StringName("bind_%s_%s" % [action, device])


func _binding_text(action: StringName, device: StringName) -> String:
	var settings := _settings()
	if settings == null:
		return "—"
	var event: InputEvent = settings.call("primary_event", action, device)
	if event == null:
		return "—"
	return String(settings.call("label_for_event", event))


# --- Options -------------------------------------------------------------------


func _text_size_options() -> Array:
	return SettingsOptionsCatalog.text_size_options()


func _text_speed_options() -> Array:
	return SettingsOptionsCatalog.text_speed_options()


func _auto_speed_options() -> Array:
	return SettingsOptionsCatalog.auto_speed_options()


func _skip_scope_options() -> Array:
	return SettingsOptionsCatalog.skip_scope_options()


func _sprint_mode_options() -> Array:
	return SettingsOptionsCatalog.sprint_mode_options()


func _ui_scale_options() -> Array:
	return SettingsOptionsCatalog.ui_scale_options()


func _on_off_options() -> Array:
	return SettingsOptionsCatalog.on_off_options()


func _language_options() -> Array:
	return SettingsOptionsCatalog.language_options()


func _current(id: StringName) -> int:
	return SettingsOptionsCatalog.current_index(self, id)


# --- Changing things -----------------------------------------------------------


func _on_choice_input(event: InputEvent, id: StringName) -> void:
	if event.is_action_pressed(&"ui_left", true):
		accept_event()
		_cycle(id, -1)
	elif event.is_action_pressed(&"ui_right", true):
		accept_event()
		_cycle(id, 1)


## Moves a choice by `step` and applies it.
func cycle(id: StringName, step: int) -> void:
	_cycle(id, step)


func _cycle(id: StringName, step: int) -> void:
	var button := _controls.get(id) as Button
	if button == null:
		return
	var options: Array = button.get_meta(&"options", [])
	if options.is_empty():
		return
	var index := posmod(int(button.get_meta(&"index", 0)) + step, options.size())
	var value := String((options[index] as Dictionary).get("value", ""))
	_story_feedback = ""
	if id == &"story_editor":
		var settings := _settings()
		var wanted := value == "on"
		var saved := settings != null and bool(settings.call("set_story_editor_enabled", wanted))
		var moved := settings != null and bool(settings.call("is_story_editor_enabled")) == wanted
		var refused := _store_failure_step(settings)
		# The step is what makes a refusal something the author can act on, instead of only a
		# "try again" nobody can diagnose (#394), and `moved` is what tells a switch the run
		# accepted for itself alone from one that did not move at all - either direction (#396).
		_story_feedback_args = {"step": refused}
		_story_feedback = _story_feedback_key(saved, moved, refused)
		_sync_story_choice()
		_refresh_status_hint()
		return
	button.set_meta(&"index", index)
	_show_choice(button)
	_refresh_status_hint()
	_apply_choice(id, value)


func _apply_choice(id: StringName, value: String) -> void:
	SettingsOptionsCatalog.apply_choice(self, id, value)


func _on_volume_changed(value: float, key: StringName, readout: Label) -> void:
	readout.text = "%d%%" % int(value)
	var settings := _settings()
	if settings != null:
		settings.call("set_volume", key, int(value))


# --- Forgetting what was read ------------------------------------------------------


## Uses `read_log` for the "forget what was read" row instead of the shared log. For tests.
func set_read_log(read_log: ReadLog) -> void:
	_read_log = read_log
	_clear_armed_until_msec = 0
	_refresh_clear_read_log()


func get_read_log() -> ReadLog:
	if _read_log == null:
		_read_log = ReadLog.shared()
	return _read_log


## True between the first press of "Forget what was read" and the second.
func is_clear_read_log_armed() -> bool:
	return _clear_armed_until_msec > Time.get_ticks_msec()


func _refresh_clear_read_log() -> void:
	var button := _controls.get(&"clear_read_log") as Button
	if button == null:
		return
	if is_clear_read_log_armed():
		button.text = L10n.t("settings.clear_read_log_confirm")
		return
	button.text = L10n.t("settings.clear_read_log", {"count": get_read_log().line_count()})


func _on_clear_read_log_pressed() -> void:
	var read_log := get_read_log()
	if read_log.line_count() == 0 and read_log.choice_count() == 0:
		_clear_armed_until_msec = 0
		_status.text = L10n.t("settings.read_log_empty")
		_refresh_clear_read_log()
		return
	if not is_clear_read_log_armed():
		_clear_armed_until_msec = Time.get_ticks_msec() + int(CLEAR_CONFIRM_SECONDS * 1000.0)
		_status.text = L10n.t("settings.clear_read_log_ask")
		_refresh_clear_read_log()
		return
	_clear_armed_until_msec = 0
	var result := read_log.forget_all()
	_status.text = L10n.t(
		"settings.read_log_cleared" if bool(result.get("ok", false)) else "settings.read_log_clear_failed"
	)
	_refresh_clear_read_log()


func _disarm_clear_read_log() -> void:
	if _clear_armed_until_msec == 0:
		return
	_clear_armed_until_msec = 0
	_refresh_clear_read_log()


func _story_editor_enabled() -> bool:
	var settings := _settings()
	return settings != null and settings.has_method("is_story_editor_enabled") \
		and bool(settings.call("is_story_editor_enabled"))


func _on_open_logs() -> void:
	var log := OfflineDiagnostics.active()
	var opened: bool = log != null and log.open_directory() == OK
	_status.text = L10n.t("settings.logs_opened" if opened else "settings.logs_open_failed")


func _on_export_diagnostics() -> void:
	var log := OfflineDiagnostics.active()
	var result: Dictionary = log.export_report() if log != null else {"ok": false}
	var key := "settings.diagnostics_export_failed"
	if result["ok"]:
		key = "settings.diagnostics_export_partial" if result["partial"] else "settings.diagnostics_exported"
	_status.text = L10n.t(key, {"file": OfflineDiagnostics.EXPORT_NAME})


func _on_restore_pressed() -> void:
	var settings := _settings()
	if settings != null:
		settings.call("restore_default_bindings")
	_status.text = L10n.t("settings.restored")


func _on_setting_changed(key: StringName) -> void:
	if UiTextScale.is_text_size_key(key):
		_queue_rebuild(&"text_size" if key == &"text_size" else &"")
	elif key == &"story_editor":
		_sync_story_choice()


func _sync_story_choice() -> void:
	var button := _controls.get(&"story_editor") as Button
	if button != null:
		button.set_meta(&"index", _current(&"story_editor"))
		_show_choice(button)


func _on_bindings_changed() -> void:
	if not is_inside_tree():
		return
	for action: StringName in _rebindable():
		for device: StringName in [&"keyboard", &"gamepad"]:
			var button := _controls.get(_bind_id(action, device)) as Button
			if button != null:
				button.text = _binding_text(action, device)


func _on_device_changed(_device: StringName) -> void:
	# Do not rebuild under a finger between touch-down and touch-up. The next
	# open() rebuilds the controls section for the current input device.
	_refresh_status_hint()


func _on_locale_changed(_locale: String) -> void:
	_queue_rebuild(&"language" if visible else &"")


func _refresh_status_hint() -> void:
	SettingsControlsBuilder.refresh_status_hint(self)


# --- Capturing a new binding -----------------------------------------------------


func _input(event: InputEvent) -> void:
	if not visible or not is_capturing():
		return
	# While a capture waits, every press belongs to it: none reaches the focused row, the
	# menu behind this screen or the game.
	if event is InputEventKey:
		_capture_key(event as InputEventKey)
	elif event is InputEventMouseButton:
		# A click elsewhere while waiting is not a binding, and not a second capture.
		get_viewport().set_input_as_handled()
	elif event is InputEventJoypadButton or event is InputEventJoypadMotion:
		_capture_pad(event)


func _capture_key(key: InputEventKey) -> void:
	SettingsOptionsCatalog.capture_key(self, key)


func _capture_pad(event: InputEvent) -> void:
	SettingsOptionsCatalog.capture_pad(self, event)


func _process(_delta: float) -> void:
	if _clear_armed_until_msec != 0 and not is_clear_read_log_armed():
		_clear_armed_until_msec = 0
		_refresh_status_hint()
		_refresh_clear_read_log()
	if is_capturing() and Time.get_ticks_msec() > _capture_deadline_msec:
		_cancel_capture()
		_status.text = L10n.t("settings.capture_timeout")


func _finish_capture(event: InputEvent) -> void:
	SettingsOptionsCatalog.finish_capture(self, event)


func _cancel_capture() -> void:
	if not is_capturing():
		return
	_capture_action = StringName()
	_capture_device = StringName()
	_on_bindings_changed()
	_refresh_status_hint()


func _unhandled_input(event: InputEvent) -> void:
	if not visible or is_capturing():
		return
	if event.is_action_pressed(&"ui_cancel") or event.is_action_pressed(&"pause"):
		get_viewport().set_input_as_handled()
		close()
		return
	# The settings screen owns the input while it is up.
	if event is InputEventKey or event is InputEventJoypadButton:
		if not event.is_action_pressed(&"toggle_language") \
				and not event.is_action_pressed(&"toggle_fullscreen"):
			get_viewport().set_input_as_handled()


# --- Layout --------------------------------------------------------------------


func _fit() -> void:
	SettingsControlsBuilder.fit(self)


# --- Helpers -------------------------------------------------------------------


func _rebindable() -> Array[StringName]:
	var settings := _settings()
	var out: Array[StringName] = []
	if settings == null:
		return out
	for action: Variant in (settings.call("get_rebindable_actions") as Array):
		out.append(StringName(action))
	return out


func _action_name(action: StringName) -> String:
	return L10n.t("settings.action.%s" % action)


func _volume(key: StringName) -> int:
	var settings := _settings()
	return int(settings.call("get_volume", key)) if settings != null else 100


func _focused_id() -> StringName:
	var owner_control: Control = get_viewport().gui_get_focus_owner() if is_inside_tree() else null
	if owner_control == null:
		return StringName()
	if owner_control == _back:
		return &"back"
	if owner_control == _done:
		return &"done"
	for id: Variant in _controls.keys():
		if _controls[id] == owner_control:
			return StringName(id)
	return StringName()


func _is_fullscreen() -> bool:
	var mode := _display_mode()
	if mode != null:
		return bool(mode.call("is_window_fullscreen"))
	var window_mode := DisplayServer.window_get_mode()
	return window_mode == DisplayServer.WINDOW_MODE_FULLSCREEN \
		or window_mode == DisplayServer.WINDOW_MODE_EXCLUSIVE_FULLSCREEN


func _display_mode() -> Node:
	if not is_inside_tree():
		return null
	var tree := get_tree()
	if tree == null:
		return null
	return tree.get_first_node_in_group(&"display_mode")


func _settings() -> Node:
	return get_node_or_null(^"/root/Settings") if is_inside_tree() else null


## Which note the story editor row shows after one cycle of the switch: `saved` is whether the
## preference reached the file, `moved` whether the switch is where it was just asked to be. A
## development run can move without being saved, in either direction, and that deserves a
## different sentence from a change that never happened (#395, #396). A refusal with no step cannot
## be the session-only case: the state only changes through a settings node that reported one.
static func _story_feedback_key(saved: bool, moved: bool, step: String) -> String:
	if saved:
		return "settings.done_note"
	if moved and not step.is_empty():
		return "settings.session_only_note"
	return "settings.save_failed" if step.is_empty() else "settings.save_failed_step"


## The step `Settings` refused its last write over, or "" when it has none to report. Read
## through a lookup so a stand-in settings node in a test keeps the row working.
static func _store_failure_step(settings: Node) -> String:
	if settings == null or not settings.has_method("get_last_store_failure"):
		return ""
	var failure: Variant = settings.call("get_last_store_failure")
	return "" if not (failure is Dictionary) else String((failure as Dictionary).get("step", ""))


## The language row just switched the language and asked `Loc` to store it (#441). The
## switch always holds for this run - the row keeps the choice and the screen is already
## re-worded - so a refused save only adds a note naming the step, and a stored one leaves
## the default hint. Read through a lookup so a stand-in `Loc` in a test keeps the row
## working, the same way `_store_failure_step` treats a stand-in settings node.
func _report_locale_store(loc: Node) -> void:
	if loc != null and loc.has_method("get_last_store_failure"):
		var failure: Variant = loc.call("get_last_store_failure")
		if failure is Dictionary and not (failure as Dictionary).is_empty():
			var step := String((failure as Dictionary).get("step", ""))
			_story_feedback_args = {"step": step}
			_story_feedback = (
				"settings.locale_save_failed"
				if step.is_empty()
				else "settings.locale_save_failed_step"
			)
	_refresh_status_hint()
