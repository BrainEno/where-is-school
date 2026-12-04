class_name DebugModeEntry
extends RefCounted
## Shared boundary between the saved opt-in and the optional Developer Debug Mode.
##
## Mirrors `StoryEditorEntry` in shape and purpose, but for the Debug Mode toolset
## (screenshot, recording, performance overlay, world inspector, glossary editor,
## scene navigator, evidence manager). It is deliberately a separate gate so the
## story editor and the debug toolset can be enabled independently.
##
## The Debug Mode scripts live under `scripts/debug/`. Player exports exclude that
## directory (every player preset except `Windows Dev`), so this file is never
## loaded by a release build. `OS.is_debug_build()` is the second line of defence:
## even a sideloaded debug script cannot open the tool in a release export.

const BOOTSTRAP_PATH := "res://scripts/debug/bootstrap.gd"
const NODE_NAME := &"DebugMode"
const AUTHOR_APP := &"Authoring"
const AUTHOR_PROJECT_NAME := "Where Is School - Author"

## The one-off launch override. After `--` on the command line, or the environment
## variable set to `1`, turns Debug Mode on for this run without writing anything.
## Honoured only where this build carries the debug scripts.
const DEVELOPMENT_ARGUMENT := "--debug-mode"
const DEVELOPMENT_ENVIRONMENT := "WHERE_IS_SCHOOL_DEBUG_MODE"

## Default hotkey for opening Debug Mode. Deliberately not `KEY_F9` (that is the
## story editor's key). Configurable through `Settings`; this is the factory default.
const DEFAULT_HOTKEY := KEY_F10

## Whether the debug scripts are present in this build.
static func scripts_present() -> bool:
	return ResourceLoader.exists(BOOTSTRAP_PATH, "GDScript")

## Whether a root window may carry Debug Mode at all: the scripts exist, and nothing
## else has already claimed the `DebugMode` node name on the root.
static func available(root: Window) -> bool:
	return not root.has_node(AUTHOR_APP) and not root.has_node(NODE_NAME) and scripts_present()

static func development_requested(args: PackedStringArray, environment: String) -> bool:
	return args.has(DEVELOPMENT_ARGUMENT) or environment == "1"

## Whether this run counts as a developer run. `OS.is_debug_build()` is the project's
## existing test for that - player exports are built with `--export-release`, where it
## is false. A `static var` so a test file can speak as both a player's copy and a
## developer run; nothing else assigns it.
static var debug_run: bool = OS.is_debug_build()

## Whether this run boots with Debug Mode already on.
static func development_run() -> bool:
	return debug_run and scripts_present()

## Whether a window of this shape may carry Debug Mode, as a rule over named facts so
## every context it was written for can be asserted without launching it.
## - an ordinary desktop development run and the Windows developer pack: allowed;
## - the iPhone player pack stays opt-in even as a debug build; Android is
##   smoke-launched as a player: refused;
## - headless, CI, `--script` harnesses: refused.
static func development_window_allows(
	ios: bool, android: bool, headless: bool, ci: bool, scripted: bool
) -> bool:
	return not (ios or android or headless or ci or scripted)

## This process's own reading of those facts.
static func development_window() -> bool:
	return development_window_allows(
		OS.has_feature("ios"),
		OS.has_feature("android"),
		DisplayServer.get_name() == "headless",
		OS.get_environment("GITHUB_ACTIONS") == "true",
		"--script" in OS.get_cmdline_args(),
	)

## The seam `tests/debug_*` uses to boot a world as an ordinary desktop development
## run from a `--script` harness whose own facts say otherwise. A normal desktop run
## and every released player build always read their real platform facts.
static var window_forced: int = -1

static func _test_window_override_allowed() -> bool:
	return (
		debug_run
		and "--script" in OS.get_cmdline_args()
		and "--dev-run" in OS.get_cmdline_user_args()
	)

## Whether a development run boots with Debug Mode already on.
static func development_default() -> bool:
	if not development_run():
		return false
	if _test_window_override_allowed() and window_forced >= 0:
		return window_forced == 1
	return development_window()

## True when this run asked for Debug Mode on its own terms. Read-only: the file
## keeps saying whatever it said, so a player's copy is unaffected.
static func development_override() -> bool:
	return (
		scripts_present()
		and development_requested(
			OS.get_cmdline_user_args(), OS.get_environment(DEVELOPMENT_ENVIRONMENT)
		)
	)

## Whether the running world may attach Debug Mode. The staged authoring app always
## may; an ordinary development run does too, under the same window rules as
## `development_default()`. Player exports never load this file without the scripts.
static func debug_allowed() -> bool:
	return development_default()

## The developer's key for Debug Mode. A raw key rather than an action in
## `project.godot`'s `[input]`: that list is the player's control scheme. `Session`
## watches for this key and calls `toggle()` from anywhere in the run.
const HOTKEY := DEFAULT_HOTKEY
const SETTINGS_NODE := ^"Settings"
const SETTINGS_MISSING := "the settings autoload is not running"

## Whether `event` is the hotkey. Only a fresh press counts, with nothing held.
static func hotkey_pressed(event: InputEvent) -> bool:
	var key := event as InputEventKey
	if key == null or not key.pressed or key.echo:
		return false
	return (
		key.keycode == HOTKEY
		and not key.ctrl_pressed
		and not key.alt_pressed
		and not key.shift_pressed
		and not key.meta_pressed
	)

## Whether this run may answer the key at all.
static func hotkey_allowed(root: Window) -> bool:
	if not available(root):
		return false
	return development_run() or development_override()

## Open Debug Mode, or put it away, and say what the preference did.
## `{changed, enabled, saved, step}`. Both directions go through
## `Settings.set_debug_mode_enabled()` - the one place that decides who may turn this
## on - so the key cannot install a tool the build does not carry.
static func toggle(root: Window) -> Dictionary:
	var report := {"changed": false, "enabled": false, "saved": false, "step": ""}
	if root == null or not hotkey_allowed(root):
		return report
	var settings := root.get_node_or_null(SETTINGS_NODE)
	if settings == null or not settings.has_method("set_debug_mode_enabled"):
		report["step"] = SETTINGS_MISSING
		return report
	var was_on := _is_on(settings)
	var saved := bool(settings.call("set_debug_mode_enabled", not was_on))
	var is_on := _is_on(settings)
	report["changed"] = is_on != was_on
	report["enabled"] = is_on
	report["saved"] = saved
	if not saved:
		report["step"] = _refusal_step(settings)
	return report

## The always-alive host (`Session`) forwards its `_shortcut_input` here.
static func handle_shortcut_input(host: Node, event: InputEvent) -> void:
	if not hotkey_pressed(event) or not host.is_inside_tree():
		return
	var report: Dictionary = toggle(host.get_tree().root)
	if not bool(report["changed"]):
		if not String(report["step"]).is_empty():
			push_warning("DebugMode: hotkey could not store the switch (%s)" % String(report["step"]))
		return
	host.get_viewport().set_input_as_handled()
	print(
		"DebugMode: hotkey %s Debug Mode - %s"
		% [
			"opened" if bool(report["enabled"]) else "closed",
			"the preference file took it" if bool(report["saved"]) else "this run only (%s)" % String(report["step"]),
		]
	)

static func _is_on(settings: Node) -> bool:
	return (
		settings.has_method("is_debug_mode_enabled")
		and bool(settings.call("is_debug_mode_enabled"))
	)

static func _refusal_step(settings: Node) -> String:
	if not settings.has_method("get_last_store_failure"):
		return ""
	var failure: Variant = settings.call("get_last_store_failure")
	if not (failure is Dictionary):
		return ""
	return str((failure as Dictionary).get("step", ""))

## `Settings` calls this deferred, after reading the preference. Installs or removes
## the `DebugMode` node at the root window.
static func reconcile(root: Window, enabled: bool) -> void:
	var mode := installed(root)
	if not enabled or not available(root):
		if mode != null:
			mode.queue_free()
			root.remove_child(mode)
		return
	if mode == null:
		var bootstrap := load(BOOTSTRAP_PATH) as GDScript
		if bootstrap == null:
			return
		mode = bootstrap.new() as Node
		mode.name = NODE_NAME
		root.add_child(mode)

static func installed(root: Window) -> Node:
	return root.get_node_or_null(NodePath(NODE_NAME))

static func is_active(root: Window) -> bool:
	var mode := installed(root)
	return mode != null and bool(mode.call("is_active"))

## Staging sets a new project identity before Godot opens `user://`, so debug
## evidence, screenshots and recordings stay isolated from the player profile.
static func isolated_author(root: Window) -> Node:
	if (
		ProjectSettings.get_setting("application/config/name") != AUTHOR_PROJECT_NAME
		or bool(ProjectSettings.get_setting("application/config/use_custom_user_dir", false))
	):
		return null
	return root.get_node_or_null(AUTHOR_APP)

## The Debug Mode node is never a mid-run switch for the staged author app.
static func for_debug(root: Window) -> Node:
	var author := isolated_author(root)
	return author if author != null else installed(root)
