extends RefCounted
## Shared boundary for Developer Debug Mode (#395 follow-up). The heavy scripts live in
## `scripts/debug/`, which every player preset excludes; this file ships in every build
## and stays inert without them - the same shape as `story_editor_entry.gd`, and it reads
## that entry's development gates so one test seam speaks as a development window for
## both tools. Nothing here runs unless a developer presses the key in a window that is
## allowed to answer it.

const MANAGER_PATH := "res://scripts/debug/debug_manager.gd"
const NODE_NAME := &"DebugMode"
const StoryEditorEntry := preload("res://scripts/ui/story_editor_entry.gd")

## The panel key. F10 sits between F9 (story editor) and F11 (fullscreen) with nothing
## bound in the player's input map; the remaining defaults are claimed per phase and
## checked against the input map and each other by `key_for()`.
const DEFAULT_KEYS: Dictionary = {
	&"panel": KEY_F10,
	&"screenshot": KEY_F12,
	&"mark": KEY_F7,
	&"perf": KEY_F6,
	&"record": KEY_F5,
}
const CONFIG_PATH := "user://debug_mode.cfg"
## Set by the alternative implementation's own switch (`scripts/ui/game_session.gd`); kept here
## as a literal so this file needs no dependency on it.
const ALT_ARGUMENT := "--debug-mode-alt"
const ALT_ENVIRONMENT := "WHERE_IS_SCHOOL_DEBUG_MODE_ALT"

static var _keys: Dictionary = {}


static func scripts_present() -> bool:
	return ResourceLoader.exists(MANAGER_PATH, "GDScript")


static func available(root: Window) -> bool:
	return root != null and scripts_present()


## Whether this run may answer the debug keys at all. The same window rule as live
## editing (#395): a debug build that carries the scripts, in a desktop development
## window - not headless, not CI's player view, not `--script`, not a mobile pack.
## `StoryEditorEntry.development_default()` carries the `window_forced`/`debug_run`
## seam the classroom harness uses, so both tools are opened by the same test facts.
static func hotkey_allowed(root: Window) -> bool:
	if not available(root):
		return false
	return StoryEditorEntry.development_default() or StoryEditorEntry.development_override()


## Whether `event` is `action`'s key: a fresh press with nothing held, the same rule
## `StoryEditorEntry.hotkey_pressed()` uses for F9.
static func hotkey_pressed(event: InputEvent, action: StringName = &"panel") -> bool:
	var key := event as InputEventKey
	if key == null or not key.pressed or key.echo:
		return false
	return (
		key.keycode == key_for(action)
		and not key.ctrl_pressed
		and not key.alt_pressed
		and not key.shift_pressed
		and not key.meta_pressed
	)


## The key for `action`: the default, unless `user://debug_mode.cfg` rebinds it to a
## key nothing else owns. A binding that collides with F9, F11, or any action in the
## player's input map is refused back to the default with a warning - a debug tool may
## choose its own keys, never steal the game's.
static func key_for(action: StringName) -> Key:
	_load_keys()
	return int(_keys.get(action, DEFAULT_KEYS.get(action, KEY_NONE)))


## Re-read `user://debug_mode.cfg` on the next `key_for()`. Tests use it after
## writing a new file.
static func reset_keys() -> void:
	_keys = {}


static func _load_keys() -> void:
	if not _keys.is_empty():
		return
	var overrides := {}
	if FileAccess.file_exists(CONFIG_PATH):
		var config := ConfigFile.new()
		if config.load(CONFIG_PATH) != OK:
			push_warning("DebugMode: %s could not be read; default keys stay." % CONFIG_PATH)
		else:
			for action: Variant in DEFAULT_KEYS:
				var raw: Variant = config.get_value("hotkeys", String(action), null)
				if raw != null:
					overrides[action] = String(raw)
	_keys = {}
	for action: Variant in DEFAULT_KEYS:
		var wanted := int(DEFAULT_KEYS[action])
		if overrides.has(action):
			var parsed := _parse_key(String(overrides[action]))
			if parsed == KEY_NONE:
				push_warning(
					"DebugMode: hotkey %s=%s is not a key this mode knows; keeping %s"
					% [String(action), String(overrides[action]), _key_name(wanted)]
				)
			elif _conflicts(parsed, StringName(action)):
				push_warning(
					"DebugMode: hotkey %s=%s is taken by the game or another debug key; keeping %s"
					% [String(action), String(overrides[action]), _key_name(wanted)]
				)
			else:
				wanted = parsed
		_keys[action] = wanted


static func _parse_key(text: String) -> Key:
	var name := text.strip_edges().to_upper()
	if name.begins_with("F") and name.substr(1).is_valid_int():
		var number := int(name.substr(1))
		if number >= 1 and number <= 12:
			return KEY_F1 + (number - 1)
	return KEY_NONE


static func _conflicts(candidate: Key, action: StringName) -> bool:
	if candidate == StoryEditorEntry.HOTKEY or candidate == KEY_F11:
		return true
	for other: Variant in DEFAULT_KEYS:
		if other != action and int(DEFAULT_KEYS[other]) == candidate:
			return true
	for action_name: StringName in InputMap.get_actions():
		# The engine's built-in `ui_*` actions (F5 = ui_filedialog_refresh, for one)
		# are dialog conventions, not the player's control scheme - the scheme is what
		# project.godot binds, and that is what a debug key may not steal.
		if String(action_name).begins_with("ui_"):
			continue
		for event: InputEvent in InputMap.action_get_events(action_name):
			var key := event as InputEventKey
			if key != null and key.keycode == candidate:
				return true
	return false


static func _key_name(value: int) -> String:
	if value >= KEY_F1 and value <= KEY_F12:
		return "F%d" % (value - KEY_F1 + 1)
	return str(value)


## The one line a host needs: `Session._shortcut_input()` forwards here, so the debug
## keys and the tool they open stay in this file. A run that may not answer the key
## changes nothing and claims no press - inert inside a player's package.
static func handle_shortcut_input(host: Node, event: InputEvent) -> void:
	if not host.is_inside_tree():
		return
	# The alternative mode (`scripts/dev/debug/`) owns the same key row and is installed by
	# `Session._debug_mode_start()` when a run asks for it. Two modes answering one F10 would
	# install both; whoever asked for the other one gets silence from this door.
	if OS.get_cmdline_user_args().has(ALT_ARGUMENT) or OS.get_environment(ALT_ENVIRONMENT) == "1":
		return
	if hotkey_pressed(event, &"panel"):
		var root := host.get_tree().root
		if not hotkey_allowed(root):
			return
		host.get_viewport().set_input_as_handled()
		var manager := installed(root)
		if manager == null:
			manager = _install(root)
			if manager != null:
				manager.call("show_panel")
			return
		manager.call("toggle_panel")
		return
	# The phase keys (F12 screenshot, F7 mark, F6 perf, F5 record) act only while the
	# mode is installed - F10 is the door - and only in the window that may answer F10.
	var phase_root := host.get_tree().root
	if not hotkey_allowed(phase_root):
		return
	var installed_manager := installed(phase_root)
	if installed_manager == null:
		return
	for action: Variant in DEFAULT_KEYS:
		var action_name := StringName(action)
		if action_name == &"panel":
			continue
		if not hotkey_pressed(event, action_name):
			continue
		if bool(installed_manager.call("handle_hotkey", action_name)):
			host.get_viewport().set_input_as_handled()
		return


## The panel's 「关闭调试模式」: take everything down. F10 installs it again; nothing
## about the game's own state is read or written either way.
static func shutdown(root: Window) -> void:
	var manager := installed(root)
	if manager == null:
		return
	manager.call("prepare_shutdown")
	manager.queue_free()
	root.remove_child(manager)
	print("DebugMode: off (F10 brings the panel back)")


static func installed(root: Window) -> Node:
	return root.get_node_or_null(NodePath(NODE_NAME))


static func _install(root: Window) -> Node:
	if not available(root):
		return null
	var script := load(MANAGER_PATH) as GDScript
	if script == null:
		push_warning("DebugMode: %s did not load; the mode stays off." % MANAGER_PATH)
		return null
	var manager := script.new() as Node
	manager.name = NODE_NAME
	root.add_child(manager)
	print("DebugMode: installed - F10 opens the panel")
	return manager
