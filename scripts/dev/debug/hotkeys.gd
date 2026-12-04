extends RefCounted
## Which key does what in developer mode, and the proof that no two things want the same one
## (#395 follow-up: "hotkeys that do not collide").
##
## Three separate sets of keys already exist in this project and none of them may be broken by a
## debug tool:
##
## 1. **the player's controls** - `project.godot`'s `[input]` actions (WASD, E, Space, Esc, Tab,
##    the arrows, 1/2/9, F11 for fullscreen);
## 2. **the author's editor** - `StoryEditorEntry.HOTKEY`, F9, which the same game session already
##    answers in `_shortcut_input`;
## 3. **the editor application's own keys**, which never run inside a game session.
##
## This file reads (1) and (2) from their real sources rather than from a copy of the list, so a key
## bound later in `project.godot` makes a debug default fail here instead of silently colliding in
## somebody's run. `problems()` is the one answer the panel shows and the test asserts: an empty
## array means every debug key is free to take.
##
## A debug key can be changed three ways, most specific first: the `--debug-hotkeys` user argument
## (`screenshot=F8,mark=F7`), the `debug/hotkeys/*` project setting, and `DEFAULTS`. Everything is
## a key *name* (`F8`, `PageUp`) resolved through `_CODES`, so a preference file stays readable and
## a typo is a named error rather than a mystery keycode.

const StoryEditorEntry := preload("res://scripts/ui/story_editor_entry.gd")

## What the debug tools ask for. `record` and `perf` are deliberately off the function-key row
## that a window manager likes to own: F1/F6/F11/F12 are grabbed by desktop shells, screenshot
## tools and this project's own fullscreen action.
const DEFAULTS := {
	&"panel": "F10",
	&"screenshot": "F8",
	&"mark": "F7",
	&"overlay": "PAGEUP",
	&"record": "F3",
}

## The names a person may type. Only what the debug tools are documented to use: a key that is not
## in this table cannot be bound, which is what keeps "configurable" from meaning "anything".
const _CODES := {
	"F1": KEY_F1, "F2": KEY_F2, "F3": KEY_F3, "F4": KEY_F4, "F5": KEY_F5, "F6": KEY_F6,
	"F7": KEY_F7, "F8": KEY_F8, "F9": KEY_F9, "F10": KEY_F10, "F11": KEY_F11, "F12": KEY_F12,
	"PAGEUP": KEY_PAGEUP, "PAGEDOWN": KEY_PAGEDOWN, "HOME": KEY_HOME, "END": KEY_END,
	"INSERT": KEY_INSERT, "DELETE": KEY_DELETE, "BACKSLASH": KEY_BACKSLASH,
	"BRACKETLEFT": KEY_BRACKETLEFT, "BRACKETRIGHT": KEY_BRACKETRIGHT,
}

## Modifiers a debug chord may add. Held on the event, not in the map, because a debug tool must
## never answer a chord the player uses - and none of the player's actions use a modifier.
const MODIFIER_NAMES := ["SHIFT", "CTRL", "ALT", "META"]

const ARGUMENT := "--debug-hotkeys"
const SETTING_ROOT := "debug/hotkeys/"

var bindings := {}
## Named reasons this set is unusable; empty when it is. Filled by `_rebuild`.
var problems: Array[String] = []


func _init(overrides: Dictionary = {}) -> void:
	_rebuild(overrides)


## The default set, overlaid with a project setting per action and then the command line, so a
## tester can try a key without editing anything on disk.
static func from_environment(user_args: PackedStringArray) -> RefCounted:
	var overrides := {}
	for action: StringName in DEFAULTS.keys():
		var stored := String(ProjectSettings.get_setting(SETTING_ROOT + String(action), ""))
		if not stored.is_empty():
			overrides[action] = stored
	for pair: String in _argument_pairs(user_args):
		var parts := pair.split("=", true, 1)
		if parts.size() != 2 or not DEFAULTS.has(StringName(parts[0])):
			continue
		overrides[StringName(parts[0])] = parts[1]
	return new(overrides)


static func _argument_pairs(user_args: PackedStringArray) -> Array[String]:
	var result: Array[String] = []
	var index := user_args.find(ARGUMENT)
	if index < 0 or index + 1 >= user_args.size():
		return result
	for pair: String in user_args[index + 1].split(",", false):
		if not pair.strip_edges().is_empty():
			result.append(pair.strip_edges())
	return result


## `SHIFT+F8` and `F8` are both readable; the modifier prefix is optional and order does not
## matter, so `CTRL+SHIFT+F8` and `SHIFT+CTRL+F8` are the same chord.
static func parse(text: String) -> Dictionary:
	var result := {"code": KEY_NONE, "shift": false, "ctrl": false, "alt": false, "meta": false,
		"error": ""}
	var parts := text.strip_edges().to_upper().split("+", false)
	if parts.is_empty():
		result["error"] = "空的按键"
		return result
	var name := String(parts[parts.size() - 1]).strip_edges()
	if not _CODES.has(name):
		result["error"] = "不认识的按键名：%s" % name
		return result
	for index in parts.size() - 1:
		var modifier := String(parts[index]).strip_edges()
		match modifier:
			"SHIFT": result["shift"] = true
			"CTRL": result["ctrl"] = true
			"ALT": result["alt"] = true
			"META": result["meta"] = true
			_:
				result["error"] = "不认识的修饰键：%s" % modifier
				return result
	result["code"] = _CODES[name]
	return result


## Every key the rest of the game already means, as `{code: who}`. Read from `project.godot`'s
## action list (through `InputMap`, which is that file compiled) and from the story editor's own
## constant - not from a list kept here, which would go stale.
static func taken_keys() -> Dictionary:
	var taken := {}
	for action: StringName in InputMap.get_actions():
		# The engine's own `ui_*` actions are its defaults for every control, including keys
		# nobody in this game presses on purpose (a file dialog's refresh is F5). Counting them
		# would leave no free function key at all, so they are skipped by the same prefix the
		# engine uses; the project's own actions, and `accept`/`cancel`, all still count.
		if String(action).begins_with("ui_"):
			continue
		for event: InputEvent in InputMap.action_get_events(action):
			var key := event as InputEventKey
			if key == null:
				continue
			var code := key.keycode if key.keycode != KEY_NONE else key.physical_keycode
			if code == KEY_NONE:
				continue
			taken[code] = String(action)
	taken[StoryEditorEntry.HOTKEY] = "story_editor"
	return taken


## The human name of a stored chord, for the panel row and the evidence record.
static func describe(binding: Dictionary) -> String:
	var prefix := ""
	for modifier: String in ["CTRL", "SHIFT", "ALT", "META"]:
		if bool(binding.get(modifier.to_lower(), false)):
			prefix += modifier + "+"
	for name: String in _CODES.keys():
		if _CODES[name] == int(binding.get("code", KEY_NONE)):
			return prefix + name
	return "?"


func describe_action(action: StringName) -> String:
	return describe(bindings.get(action, {}))


## The key for one action, or `{}` when the set refused it.
func chord(action: StringName) -> Dictionary:
	return bindings.get(action, {})


## Whether `event` is a fresh press of `action`'s chord, with exactly its modifiers. Echo is not a
## press (holding the key must not take twenty screenshots), and an extra modifier means the
## person pressed somebody else's chord.
func matches(action: StringName, event: InputEvent) -> bool:
	var key := event as InputEventKey
	if key == null or not key.pressed or key.echo:
		return false
	var binding := chord(action)
	if binding.is_empty():
		return false
	if key.keycode != binding["code"] and key.physical_keycode != binding["code"]:
		return false
	return (
		key.shift_pressed == bool(binding["shift"])
		and key.ctrl_pressed == bool(binding["ctrl"])
		and key.alt_pressed == bool(binding["alt"])
		and key.meta_pressed == bool(binding["meta"])
	)


## Reads `overrides`, validates, and keeps the last good set when anything is wrong: a broken
## preference must not blank every debug key in a run.
func _rebuild(overrides: Dictionary) -> void:
	problems = []
	var candidate := {}
	var seen := {}
	for action: StringName in DEFAULTS.keys():
		var text := String(overrides.get(action, DEFAULTS[action]))
		var binding := parse(text)
		if not String(binding["error"]).is_empty():
			problems.append("「%s」的按键 %s 无法识别（%s）" % [String(action), text, binding["error"]])
			continue
		var signature := "%d/%d/%d/%d/%d" % [
			binding["code"], int(binding["shift"]), int(binding["ctrl"]),
			int(binding["alt"]), int(binding["meta"]),
		]
		if seen.has(signature):
			problems.append("「%s」和「%s」都想用 %s" % [
				String(seen[signature]), String(action), describe(binding)
			])
			continue
		seen[signature] = action
		candidate[action] = binding
	var taken := taken_keys()
	for action: StringName in candidate.keys():
		# An unmodified chord is the only kind that can collide with the game's own actions; a
		# modifier makes it somebody else's, which is why the documented defaults are bare keys
		# and the player's actions are bare keys too - the two lists must not overlap.
		var binding: Dictionary = candidate[action]
		if bool(binding["shift"]) or bool(binding["ctrl"]) or bool(binding["alt"]) or bool(binding["meta"]):
			continue
		if taken.has(binding["code"]):
			problems.append("「%s」想用 %s，但那是游戏里的 %s" % [
				String(action), describe(binding), String(taken[binding["code"]])
			])
	if problems.is_empty():
		bindings = candidate
	elif bindings.is_empty():
		# First build failed: fall back to the defaults and report both, rather than running
		# with no keys at all.
		var still := {}
		for action: StringName in DEFAULTS.keys():
			still[action] = parse(DEFAULTS[action])
		bindings = still
