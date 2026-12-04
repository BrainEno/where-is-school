extends SceneTree
## The Developer Debug Mode gate: who may open it, what key answers, and which
## launch contexts are allowed or refused.
##
## Pure static rules on `DebugModeEntry` plus the hotkey semantics; no world is
## needed, so this check also runs in a plain headless script launch. The toggle
## path needs a live `Window` tree and is exercised in CI only where an engine
## boot is available, so it is intentionally not asserted here.

const Harness := preload("res://tests/test_harness.gd")
const DebugModeEntry := preload("res://scripts/debug/debug_entry.gd")

const TIMEOUT_SECONDS := 60.0

var _check := Harness.Checker.new()


func _initialize() -> void:
	Harness.arm_watchdog(self, TIMEOUT_SECONDS, "debug_entry_test.gd")
	call_deferred("_run")


func _run() -> void:
	# --- The gate classifies launch contexts -----------------------------------
	Harness.stage = "launch contexts the debug mode may or may not enter"
	var rows := [
		# ios, android, headless, ci, scripted, allowed?
		[false, false, false, false, false, true],
		[true, false, false, false, false, false],
		[false, true, false, false, false, false],
		[false, false, true, false, false, false],
		[false, false, false, true, false, false],
		[false, false, false, false, true, false],
	]
	for row: Array in rows:
		_check.expect(
			DebugModeEntry.development_window_allows(row[0], row[1], row[2], row[3], row[4]) == row[5],
			"The debug window gate misclassified %s" % str(row),
		)

	# --- The hotkey is a fresh, unmodified press -------------------------------
	Harness.stage = "what counts as the Debug Mode key"
	_check.expect(DebugModeEntry.HOTKEY == KEY_F10, "The Debug Mode key is not F10")
	var fresh := InputEventKey.new()
	fresh.keycode = DebugModeEntry.HOTKEY
	fresh.pressed = true
	var repeated := InputEventKey.new()
	repeated.keycode = DebugModeEntry.HOTKEY
	repeated.pressed = true
	repeated.echo = true
	var chord := InputEventKey.new()
	chord.keycode = DebugModeEntry.HOTKEY
	chord.pressed = true
	chord.ctrl_pressed = true
	var release := InputEventKey.new()
	release.keycode = DebugModeEntry.HOTKEY
	release.pressed = false
	_check.expect(
		DebugModeEntry.hotkey_pressed(fresh)
		and not DebugModeEntry.hotkey_pressed(repeated)
		and not DebugModeEntry.hotkey_pressed(chord)
		and not DebugModeEntry.hotkey_pressed(release)
		and not DebugModeEntry.hotkey_pressed(InputEventKey.new())
		and not DebugModeEntry.hotkey_pressed(InputEventMouseButton.new())
		and not DebugModeEntry.hotkey_pressed(null),
		"The Debug Mode key did not answer to exactly one fresh, unmodified press",
	)

	# --- scripts_present follows the real tree ---------------------------------
	Harness.stage = "script presence follows the repository"
	_check.expect(
		DebugModeEntry.scripts_present() == ResourceLoader.exists("res://scripts/debug/bootstrap.gd", "GDScript"),
		"scripts_present does not match the actual bootstrap file",
	)

	Harness.finish(self, _check.failures,
		"debug mode gate: launch contexts, hotkey semantics, script presence")


Harness.finish(self, [], "")
