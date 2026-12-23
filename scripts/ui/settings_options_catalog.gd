class_name SettingsOptionsCatalog
extends RefCounted
## Option catalogs, value resolution, choice application, and input-capture
## handlers for SettingsPanel.


static func text_size_options() -> Array:
	var out: Array = []
	for value: String in ["standard", "large", "largest"]:
		out.append({"value": value, "label": L10n.t("settings.text_size.%s" % value)})
	return out


static func text_speed_options() -> Array:
	var out: Array = []
	for value: String in ["slow", "normal", "fast", "instant"]:
		out.append({"value": value, "label": L10n.t("settings.text_speed.%s" % value)})
	return out


static func auto_speed_options() -> Array:
	var out: Array = []
	for value: String in ["slow", "normal", "fast"]:
		out.append({"value": value, "label": L10n.t("settings.auto_speed.%s" % value)})
	return out


static func skip_scope_options() -> Array:
	var out: Array = []
	for value: String in ["read", "all"]:
		out.append({"value": value, "label": L10n.t("settings.skip_scope.%s" % value)})
	return out


static func sprint_mode_options() -> Array:
	var out: Array = []
	for value: String in ["hold", "toggle"]:
		out.append({"value": value, "label": L10n.t("settings.sprint_mode.%s" % value)})
	return out


static func ui_scale_options() -> Array:
	var out: Array = [{"value": "auto", "label": L10n.t("settings.ui_scale.auto")}]
	for value: String in ["100", "125", "150", "200"]:
		out.append({"value": value, "label": "%s%%" % value})
	return out


static func on_off_options() -> Array:
	return [
		{"value": "off", "label": L10n.t("settings.off")},
		{"value": "on", "label": L10n.t("settings.on")},
	]


static func language_options() -> Array:
	var out: Array = []
	for locale: String in L10n.available_locales():
		out.append({"value": locale, "label": L10n.locale_name(locale)})
	return out


static func current_index(panel: SettingsPanel, id: StringName) -> int:
	var settings := panel._settings()
	match id:
		&"text_size":
			return index_of(text_size_options(), setting_string(settings, "get_text_size", "standard"))
		&"text_speed":
			return index_of(text_speed_options(), setting_string(settings, "get_text_speed", "normal"))
		&"auto_speed":
			return index_of(auto_speed_options(), setting_string(settings, "get_auto_speed", "normal"))
		&"skip_scope":
			return index_of(skip_scope_options(), setting_string(settings, "get_skip_scope", "read"))
		&"sprint_mode":
			return index_of(sprint_mode_options(), setting_string(settings, "get_sprint_mode", "hold"))
		&"ui_scale":
			return index_of(ui_scale_options(), setting_string(settings, "get_ui_scale", "auto"))
		&"fullscreen":
			return 1 if panel._is_fullscreen() else 0
		&"language":
			return index_of(language_options(), L10n.current)
		&"story_editor":
			return 1 if panel._story_editor_enabled() else 0
	return 0


static func setting_string(settings: Node, method: String, fallback: String) -> String:
	if settings == null or not settings.has_method(method):
		return fallback
	return String(settings.call(method))


static func index_of(options: Array, value: String) -> int:
	for index in options.size():
		if String((options[index] as Dictionary).get("value", "")) == value:
			return index
	return 0


static func apply_choice(panel: SettingsPanel, id: StringName, value: String) -> void:
	var settings := panel._settings()
	match id:
		&"text_size":
			if settings != null:
				settings.call("set_text_size", StringName(value))
		&"text_speed":
			if settings != null:
				settings.call("set_text_speed", StringName(value))
		&"auto_speed":
			if settings != null:
				settings.call("set_auto_speed", StringName(value))
		&"skip_scope":
			if settings != null:
				settings.call("set_skip_scope", StringName(value))
		&"sprint_mode":
			if settings != null:
				settings.call("set_sprint_mode", StringName(value))
		&"ui_scale":
			if settings != null:
				settings.call("set_ui_scale", StringName(value))
		&"fullscreen":
			var wanted := value == "on"
			if wanted != panel._is_fullscreen():
				var mode := panel._display_mode()
				if mode != null:
					mode.call("toggle_fullscreen")
				else:
					DisplayServer.window_set_mode(
						DisplayServer.WINDOW_MODE_FULLSCREEN if wanted
						else DisplayServer.WINDOW_MODE_WINDOWED
					)
		&"language":
			var loc := panel.get_node_or_null(^"/root/Loc")
			if loc != null:
				loc.call("set_locale", value)
				panel._report_locale_store(loc)
			else:
				L10n.set_locale(value)
				panel._queue_rebuild(&"language")


static func capture_key(panel: SettingsPanel, key: InputEventKey) -> void:
	if not key.pressed or key.echo:
		return
	panel.get_viewport().set_input_as_handled()
	if key.physical_keycode == KEY_ESCAPE or key.keycode == KEY_ESCAPE:
		panel._cancel_capture()
	elif panel._capture_device == &"keyboard":
		finish_capture(panel, key)


static func capture_pad(panel: SettingsPanel, event: InputEvent) -> void:
	panel.get_viewport().set_input_as_handled()
	var joy := event as InputEventJoypadButton
	var motion := event as InputEventJoypadMotion
	var decisive := (joy != null and joy.pressed) \
		or (motion != null and absf(motion.axis_value) >= 0.6)
	if not decisive:
		return
	if panel._capture_device == &"gamepad":
		finish_capture(panel, event)
		return
	panel._cancel_capture()
	var settings := panel._settings()
	if settings != null:
		settings.call("set_input_device", &"gamepad")


static func finish_capture(panel: SettingsPanel, event: InputEvent) -> void:
	var action := panel._capture_action
	var device := panel._capture_device
	panel._capture_action = StringName()
	panel._capture_device = StringName()
	var settings := panel._settings()
	if settings == null:
		return
	var result: Dictionary = settings.call("rebind", action, event)
	if bool(result.get("ok", false)):
		panel._status.text = L10n.t(
			"settings.rebound",
			{"action": panel._action_name(action), "key": String(settings.call("label_for_event", event))}
		)
	else:
		var reason := String(result.get("reason", ""))
		if reason == "conflict":
			panel._status.text = L10n.t(
				"settings.conflict",
				{"action": panel._action_name(StringName(result.get("conflict", &"")))}
			)
		else:
			panel._status.text = L10n.t("settings.refused")
	panel._on_bindings_changed()
	panel.call_deferred("focus_row", panel._bind_id(action, device))
