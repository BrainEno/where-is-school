extends SceneTree
## Debug Mode manager lifecycle: entering, exiting, module registration, overlay
## and the release-hold when a module is busy. Boots `main.tscn` so a real
## DialogueController exists for `enter_debug_mode()` to accept.

const Harness := preload("res://tests/test_harness.gd")
const MainScene := preload("res://scenes/main/main.tscn")
const DebugMode := preload("res://scripts/debug/debug_mode.gd")
const DebugModeEntry := preload("res://scripts/debug/debug_entry.gd")

const TIMEOUT_SECONDS := 120.0

var _check := Harness.Checker.new()
var _world: Node = null
var _mode: DebugMode = null


func _initialize() -> void:
	Harness.arm_watchdog(self, TIMEOUT_SECONDS, "debug_mode_test.gd")
	Harness.ensure_state_autoloads(self)
	clear_session_state(self)
	call_deferred("_run")


func _run() -> void:
	var loc := Harness.ensure_autoload(self, "Loc", "res://scripts/i18n/loc.gd")
	loc.call("set_locale", "zh-CN")

	# --- Boot a real world -----------------------------------------------------
	Harness.stage = "the real classroom world"
	_world = MainScene.instantiate()
	var opening := _world.get_node(^"OpeningSequence")
	opening.autostart = false
	root.add_child(_world)
	current_scene = _world
	opening.allow_player_control()
	var ivd := _world.get_node_or_null(^"InnerVoiceDirector")
	if ivd != null:
		ivd.set_process(false)
	var ui := _world.get_node(^"GameUI") as GameUI
	ui.fade.set_clear()
	if DisplayServer.get_name() == "headless":
		root.size = Vector2i(1600, 900)
	scene_changed.emit()
	await process_frame
	_check.expect(_world.has_node(^"DialogueController"), "The world has a DialogueController")

	# --- Install Debug Mode by hand (reconcile is normally driven by Settings) --
	Harness.stage = "installing Debug Mode into the world"
	_mode = DebugMode.new()
	_mode.name = "DebugMode"
	_world.add_child(_mode)
	await process_frame
	_check.expect(not _mode.is_active(), "Debug Mode starts inactive")

	# --- Enter / exit ----------------------------------------------------------
	Harness.stage = "entering and exiting Debug Mode"
	_check.expect(_mode.enter_debug_mode(), "Entering Debug Mode succeeded")
	_check.expect(_mode.is_active(), "Debug Mode reports active")
	_check.expect(_mode.is_overlay_visible(), "The overlay starts visible")
	_check.expect(_mode.exit_debug_mode(), "Exiting Debug Mode succeeded")
	_check.expect(not _mode.is_active(), "Debug Mode reports inactive after exit")

	# --- Modules are registered on first use -----------------------------------
	Harness.stage = "modules are registered lazily"
	_check.expect(_mode._get_module("screenshot") != null, "The screenshot module exists")
	_check.expect(_mode._get_module("performance") != null, "The performance module exists")
	_check.expect(_mode._get_module("world") != null, "The world inspector module exists")
	_check.expect(_mode._get_module("glossary") != null, "The glossary editor module exists")
	_check.expect(_mode._get_module("scene") != null, "The scene navigator module exists")
	_check.expect(_mode._get_module("evidence") != null, "The evidence module exists")
	_check.expect(_mode._get_module("story") != null, "The story editor panel module exists")
	_check.expect(_mode._get_module("panel") != null, "The panel module exists")
	_check.expect(_mode._get_module("no_such_module") == null, "An unknown module returns null")

	# --- Overlay visibility ----------------------------------------------------
	Harness.stage = "overlay visibility"
	_mode.enter_debug_mode()
	_mode.set_overlay_visible(False)
	_check.expect(not _mode.is_overlay_visible(), "The overlay can be hidden")
	_mode.set_overlay_visible(True)
	_check.expect(_mode.is_overlay_visible(), "The overlay can be shown again")
	_mode.exit_debug_mode()

	# --- Release hold while busy -----------------------------------------------
	Harness.stage = "a busy module holds the release"
	var recorder := _mode._get_module("recording")
	recorder.start("test recording")
	_check.expect(recorder.is_recording(), "The recorder is recording")
	_mode.enter_debug_mode()
	_check.expect(not _mode.exit_debug_mode(), "Exit is refused while recording")
	_check.expect(_mode.is_active(), "Debug Mode stayed active because recording is busy")
	recorder.stop()
	_check.expect(await Harness.wait_until(func() -> bool: return not recorder.is_recording(), 5.0),
		"The recorder stopped")
	_check.expect(_mode.exit_debug_mode(), "Exit now succeeds once the module is free")

	# --- Teardown --------------------------------------------------------------
	_mode.queue_free()
	_world.queue_free()
	await process_frame
	Harness.finish(self, _check.failures,
		"debug mode: install, enter/exit, modules, overlay, busy-module release hold")


Harness.finish(self, [], "")
