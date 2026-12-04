class_name DebugMode
extends CanvasLayer
## Developer Debug Mode - the top-level manager for the debug toolset.
##
## A `CanvasLayer` at the root window, installed by `DebugModeEntry.reconcile()` and
## owned by `DebugModeBootstrap`. It outlives location changes, draws overlays over
## whichever room is current, and owns every Debug Mode module.
##
## The toolset is intentionally decoupled from the game: each module is a child node
## with its own small API, and `DebugMode` only opens, closes, and coordinates them.
## Nothing here writes the player's save (`user://save.json`); screenshots,
## recordings, evidence and glossary drafts live under `user://debug/`.

signal debug_mode_toggled(active: bool)
signal module_opened(module: String)
signal module_closed(module: String)
signal evidence_added(kind: String, path: String)

## Folder for all debug artefacts. Kept apart from `user://save.json` and the shipped
## content so a debug run can never corrupt a player's profile.
const DEBUG_DIR := "user://debug/"
## Evidence lives one level deeper so a debug evidence zip never mixes with raw frames.
const EVIDENCE_DIR := DEBUG_DIR + "evidence/"
const SCREENSHOT_DIR := DEBUG_DIR + "screenshots/"
const RECORDING_DIR := DEBUG_DIR + "recordings/"

## Modules, lazily instantiated and keyed by their stable tab id.
var modules: Dictionary = {}
var _panel = null
var _overlay: Node = null
var _active := false
var _overlay_visible := true
var _release_when_clear := false

## Modules registered here are constructed on first use and never freed while Debug
## Mode lives, so their state (an open inspector selection, a paused recorder)
## survives the panel being hidden and shown again.
const MODULE_PANEL := "panel"
const MODULE_STORY := "story"
const MODULE_SCREENSHOT := "screenshot"
const MODULE_RECORDING := "recording"
const MODULE_PERFORMANCE := "performance"
const MODULE_WORLD := "world"
const MODULE_GLOSSARY := "glossary"
const MODULE_SCENE := "scene"
const MODULE_EVIDENCE := "evidence"

## Paths of the module scripts, preloaded once.
const MODULE_SCRIPTS := {
	MODULE_PANEL: "res://scripts/debug/modules/debug_panel.gd",
	MODULE_STORY: "res://scripts/debug/modules/story_editor_panel.gd",
	MODULE_SCREENSHOT: "res://scripts/debug/modules/screenshot_capture.gd",
	MODULE_RECORDING: "res://scripts/debug/modules/gameplay_recorder.gd",
	MODULE_PERFORMANCE: "res://scripts/debug/modules/performance_monitor.gd",
	MODULE_WORLD: "res://scripts/debug/modules/world_inspector.gd",
	MODULE_GLOSSARY: "res://scripts/debug/modules/glossary_editor.gd",
	MODULE_SCENE: "res://scripts/debug/modules/scene_navigator.gd",
	MODULE_EVIDENCE: "res://scripts/debug/modules/debug_evidence.gd",
}

func _ready() -> void:
	name = "DebugMode"
	layer = 900
	process_mode = Node.PROCESS_MODE_ALWAYS
	set_process(false)
	set_process_unhandled_input(false)
	# The evidence manager is the one module always needed; build it eagerly so
	# other modules can report evidence even while the panel is closed.
	_get_module(MODULE_EVIDENCE)
	# Build the panel eagerly too: it is the Debug Mode's face and should exist
	# before the first `enter_debug_mode()` so the tab order is stable.
	_get_module(MODULE_PANEL)

## Whether Debug Mode is open.
func is_active() -> bool:
	return _active

## Whether the in-game overlay (FPS, scene name, recording state) is showing.
func is_overlay_visible() -> bool:
	return _overlay_visible

## Enter Debug Mode: show the panel, enable overlay sampling, register the hotkey.
func enter_debug_mode() -> bool:
	if _active:
		return true
	var world := get_tree().current_scene
	if world == null or not world.has_node(^"DialogueController"):
		# Debug Mode needs a running world to inspect.
		return false
	_active = true
	set_process(true)
	set_process_unhandled_input(true)
	_show_panel()
	_overlay_visible = true
	_update_overlay_visibility()
	debug_mode_toggled.emit(true)
	print("DebugMode: entered")
	return true

## Leave Debug Mode: hide the panel, stop sampling, release modules that may not
## survive a close (a recording in progress holds the release).
func exit_debug_mode() -> bool:
	if not _active:
		return true
	# A recording in progress owns the release: refuse and remember the request so it
	# completes when the recorder stops.
	if _module_busy(MODULE_RECORDING):
		_release_when_clear = true
		return false
	_release_when_clear = false
	_hide_panel()
	_active = false
	set_process(false)
	set_process_unhandled_input(false)
	debug_mode_toggled.emit(false)
	print("DebugMode: exited")
	return true

## The switch went off while Debug Mode owns the world. Close now when safe; otherwise
## hold the world and remember the request.
func begin_release() -> bool:
	_release_when_clear = true
	return exit_debug_mode()

## The switch came back on before a deferred release finished.
func cancel_release() -> void:
	_release_when_clear = false

## A blocker may have cleared while a release waits. The close re-checks itself.
func _maybe_release() -> void:
	if _release_when_clear and _active:
		exit_debug_mode()

## Returns true while a module holds a release open (e.g. a recording in progress).
func _module_busy(module: String) -> bool:
	var node := modules.get(module)
	if node == null:
		return false
	if module == MODULE_RECORDING and node.has_method("is_recording"):
		return bool(node.call("is_recording"))
	return false

## Open or close a module panel without leaving Debug Mode.
func set_module(module: String, open: bool) -> void:
	if not _active:
		return
	var panel := _ensure_panel()
	if open:
		_panel.call("show_module", module)
		module_opened.emit(module)
	else:
		_panel.call("hide_module", module)
		module_closed.emit(module)

## Return the module instance, instantiating it on first use.
##
## Modules that are Nodes (the panel) are added to the tree so their UI shows;
## service modules (RefCounted) are kept in the dictionary only.
func _get_module(module: String) -> Object:
	var node := modules.get(module)
	if node != null:
		return node
	var path := MODULE_SCRIPTS.get(module, "")
	if path.is_empty():
		push_warning("DebugMode: unknown module %s" % module)
		return null
	var script := load(path) as GDScript
	if script == null:
		push_warning("DebugMode: could not load module script %s" % path)
		return null
	var instance := script.new()
	instance.name = module
	if instance is Node:
		add_child(instance as Node)
	modules[module] = instance
	# Wire evidence reporting: any module may emit evidence_added.
	if instance.has_method("set_evidence_bus") and modules.has(MODULE_EVIDENCE):
		instance.call("set_evidence_bus", modules[MODULE_EVIDENCE])
	return instance

## The tabbed panel, built lazily (eagerly in `_ready`).
func _ensure_panel():
	if _panel != null:
		return _panel
	_panel = _get_module(MODULE_PANEL)
	if _panel != null:
		_panel.hide()
	return _panel

func _show_panel() -> void:
	var panel := _ensure_panel()
	if panel == null:
		return
	panel.show()
	if panel.has_method("set_debug_mode"):
		panel.call("set_debug_mode", self)
	if panel.has_method("refresh"):
		panel.call("refresh")

func _hide_panel() -> void:
	if _panel != null:
		_panel.hide()

## Show or hide the in-game overlay (FPS, scene name, recording state).
func set_overlay_visible(visible: bool) -> void:
	_overlay_visible = visible
	_update_overlay_visibility()

## Build or tear down the overlay node on demand.
func _update_overlay_visibility() -> void:
	if not _active:
		if _overlay != null:
			_overlay.queue_free()
			_overlay = null
		return
	if _overlay_visible:
		if _overlay == null:
			_overlay = _build_overlay()
			add_child(_overlay)
		_overlay.show()
	else:
		if _overlay != null:
			_overlay.hide()

## One-line in-game HUD: scene, room, dialogue node, FPS, recording state.
func _build_overlay() -> Node:
	var overlay := Control.new()
	overlay.name = "DebugOverlay"
	overlay.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	overlay.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var label := Label.new()
	label.name = "Status"
	label.set_anchors_and_offsets_preset(Control.PRESET_LEFT_TOP)
	label.offset_left = 10.0
	label.offset_top = 10.0
	label.autowrap_mode = TextServer.AUTOWRAP_OFF
	label.add_theme_color_override("font_color", Color(1.0, 1.0, 1.0, 0.9))
	label.add_theme_color_override("font_outline_color", Color(0.0, 0.0, 0.0, 0.8))
	label.size = Vector2(500, 200)
	overlay.add_child(label)
	return overlay

## Refresh the overlay text once per second while Debug Mode is open.
func _process(_delta: float) -> void:
	if not _active:
		return
	# A release that was held because a module was busy completes once every module
	# is free again (for example the recorder just stopped).
	if _release_when_clear and not _module_busy(MODULE_RECORDING):
		_release_when_clear = False
		exit_debug_mode()
		return
	if _overlay != null:
		var label := _overlay.get_node_or_null("Status")
		if label != null:
			label.text = _status_line()

def _status_line() -> String:
	var world := get_tree().current_scene
	var location := ""
	var room := ""
	var host := world.get_node_or_null("LocationHost") if world != null else null
	if host != null and host.has_method("get_current"):
		var current := host.call("get_current")
		if current != null:
			location = String(current.get("location_id", ""))
			room = String(current.get("name", ""))
	var runtime := _dialogue_runtime()
	var node_id := ""
	if runtime != null and runtime.is_active():
		node_id = String(runtime.get_current_node_id())
	var fps := str(Engine.get_frames_per_second())
	var rec := ""
	var recorder := modules.get(MODULE_RECORDING)
	if recorder != null and recorder.has_method("is_recording") and bool(recorder.call("is_recording")):
		rec = " [RECORDING]"
	return "Debug Mode | %s/%s | node %s | FPS %s%s" % [location, room, node_id, fps, rec]

func _dialogue_runtime() -> Object:
	var world := get_tree().current_scene
	if world == null:
		return null
	var controller := world.get_node_or_null(^"DialogueController")
	if controller == null or not controller.has_method("get_runtime"):
		return null
	return controller.call("get_runtime")

## Input: the Debug Mode hotkey toggles the mode while the panel is closed; while the
## panel is open it is eaten by the panel's own controls. `Escape` closes the panel.
func _unhandled_input(event: InputEvent) -> void:
	if not _active:
		return
	if event is InputEventKey and event.pressed and not event.echo:
		if event.keycode == KEY_ESCAPE:
			if _panel != null and _panel.is_visible_in_tree():
				_panel.call("hide_panel")
				get_viewport().set_input_as_handled()
				return
	# Let DebugModeEntry own the toggle hotkey at the Session level; here we only
	# guard Escape so the panel does not swallow gameplay input.

## Abnormal teardown: the world is going away with Debug Mode on. Return the pause
## borrowed from modules, emit `closed`, and stop sampling.
func _exit_tree() -> void:
	if not _active:
		return
	_active = false
	set_process(false)
	set_process_unhandled_input(false)
	if _panel != null and is_instance_valid(_panel):
		_panel.call("close_all")
	debug_mode_toggled.emit(false)
