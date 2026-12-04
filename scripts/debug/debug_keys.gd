extends RefCounted
## The developer keys, their defaults, and the check that says a key is free.
##
## The project has one control scheme (`project.godot`'s `[input]`), and the author's own
## key is a raw `F9` that is deliberately not in it (`story_editor_entry.gd`: the list is the
## player's scheme and ships in a player's copy). The Debug Mode keys follow the same rule -
## raw keycodes, decided here, never added to the player's input map - with one addition: a
## key is only accepted when it is **provably free**. `conflict()` answers which project
## action already holds a key; the defaults below are asserted free by
## `tests/debug_mode_keys_test.gd` against the real `InputMap`, and a developer who rebinds
## one gets the same answer in the panel instead of a key that quietly does two things.
##
## A handler must also ignore every press that carries a modifier (Ctrl/Alt/Shift/Meta):
## those are somebody else's chords - the OS screenshot, editor shortcuts - and a debugging
## key that fires from a shortcut is a key that fires when nobody meant it.
##
## Defaults, and why:
##
## | Action          | Key  | Why it is not somebody else's                    |
## |-----------------|------|--------------------------------------------------|
## | open the panel  | F10  | F9 is the story editor; F11 the window's fullscreen |
## | screenshot      | F8   | F5/F6/F7 are unused by the game and by Windows   |
## | mark a problem  | F7   | next to the screenshot key, one hand             |
## | record a clip   | F6   | one more step left                              |
## | freeze view     | F5   | the last free function key                      |
## | PING (interval) | F4   | reserved: see `debug_recorder.gd`               |
##
## F1-F3/F12 are left alone because Windows uses them (help, rename, search, dev tools) and
## a browser or IDE on the same desktop would answer them first.

const KEY_NONE := 0

## The action names, in the order the panel lists them. A rebind stores the keycode, not a
## string, so a changed default can never be read as a different chord.
const ACTIONS: Array[StringName] = [&"open", &"screenshot", &"mark", &"record", &"freeze"]
const DEFAULT_KEYS := {
	&"open": KEY_F10,
	&"screenshot": KEY_F8,
	&"mark": KEY_F7,
	&"record": KEY_F6,
	&"freeze": KEY_F5,
}
## What each action is called where a developer reads it.
const LABELS := {
	&"open": "打开调试面板",
	&"screenshot": "截图",
	&"mark": "标记问题",
	&"record": "开始/结束录制",
	&"freeze": "冻结画面",
}
## Keys a developer may not choose: the story editor's own key and every key Windows or a
## desktop application normally answers before the game can.
const RESERVED := {
	KEY_F1: "Windows 帮助", KEY_F2: "重命名", KEY_F3: "搜索", KEY_F9: "剧情编辑器的 F9",
	KEY_F11: "全屏（Windows / 项目）", KEY_F12: "开发工具", KEY_ESCAPE: "取消 / 返回",
	KEY_PRINT: "系统截图（PrintScreen）",
}


## The key the given action is bound to: the developer's own `rebinds` first, then the
## default. A stored value that is not a key is ignored rather than guessed at.
static func key_for(action: StringName, rebinds: Dictionary = {}) -> int:
	var stored: Variant = rebinds.get(String(action), null)
	if stored is int and int(stored) > 0:
		return int(stored)
	return int(DEFAULT_KEYS.get(action, KEY_NONE))


## Whether `event` is a fresh press of `action`'s key with no modifier held. `echo` presses
## are a held key auto-repeating, which must not fire a second capture.
static func pressed(event: InputEvent, action: StringName, rebinds: Dictionary = {}) -> bool:
	var key := event as InputEventKey
	if key == null or not key.pressed or key.echo:
		return false
	if key.ctrl_pressed or key.alt_pressed or key.shift_pressed or key.meta_pressed:
		return false
	if key.keycode == KEY_NONE:
		# A layout that reports only a physical key: accept that, but never for a reserved
		# key, so the OS keeps its own.
		return not RESERVED.has(key.physical_keycode) \
			and key.physical_keycode == key_for(action, rebinds)
	return key.keycode == key_for(action, rebinds)


## The action `event` is (one of the five), or `&""`. Checked in `ACTIONS` order, which is
## the order the table documents; a rebind onto another debug action is refused by
## `conflict()`, so two actions can never both answer one press.
static func action_for(event: InputEvent, rebinds: Dictionary = {}) -> StringName:
	for action: StringName in ACTIONS:
		if pressed(event, action, rebinds):
			return action
	return &""


## Why `action` may not use `key`, or "" when it may. Checks, in order: the key exists and is
## a function key; it is not reserved; no other Debug Mode action holds it; and no project
## input action holds it. The message names the holder, so the panel can say what to change
## rather than only that the choice was refused.
static func conflict(action: StringName, key: int, rebinds: Dictionary = {}) -> String:
	if key == KEY_NONE:
		return "没有按键。"
	if not (key >= KEY_F1 and key <= KEY_F35):
		return "调试快捷键只接受 F1–F35；普通字母留给游戏操作。"
	if RESERVED.has(key):
		return "F%d 已经是「%s」的键。" % [key - KEY_F1 + 1, RESERVED[key]]
	for other: StringName in ACTIONS:
		if other != action and key_for(other, rebinds) == key:
			return "这个键已经是「%s」的键。" % LABELS.get(other, String(other))
	var holder := _project_action_for(key)
	if not holder.is_empty():
		return "这个键已经在游戏操作「%s」里。" % holder
	if key == KEY_F9:
		return "F9 是剧情编辑器自己的键。"
	return ""


## The project input action whose events include this physical key, or "". The mapping is
## read from the live `InputMap`, so a rebind made in the settings screen is honoured.
static func _project_action_for(key: int) -> String:
	for action: StringName in InputMap.get_actions():
		if String(action).begins_with("ui_"):
			continue
		for event: InputEvent in InputMap.action_get_events(action):
			var input := event as InputEventKey
			if input != null and (input.physical_keycode == key or input.keycode == key):
				return String(action)
	return ""


## A key as a person reads it: "F8".
static func key_name(key: int) -> String:
	if key >= KEY_F1 and key <= KEY_F35:
		return "F%d" % (key - KEY_F1 + 1)
	if key == KEY_NONE:
		return "—"
	return OS.get_keycode_string(key)


## A label naming both the action and its key, for an overlay line.
static func hint(action: StringName, rebinds: Dictionary = {}) -> String:
	return "%s · %s" % [LABELS.get(action, String(action)), key_name(key_for(action, rebinds))]
