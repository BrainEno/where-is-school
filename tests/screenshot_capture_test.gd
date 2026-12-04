extends SceneTree
## Screenshot capture for the Developer Debug Mode: the directory is created,
## a capture writes a unique PNG and never silently overwrites an earlier one,
## and the capture is reported to the evidence bus when one is attached.

const Harness := preload("res://tests/test_harness.gd")
const ScreenshotCapture := preload("res://scripts/debug/modules/screenshot_capture.gd")

const TIMEOUT_SECONDS := 60.0
const DIR := "user://debug/screenshots/"

var _check := Harness.Checker.new()
var _capture: ScreenshotCapture = null


func _initialize() -> void:
	Harness.arm_watchdog(self, TIMEOUT_SECONDS, "screenshot_capture_test.gd")
	call_deferred("_run")


func _run() -> void:
	# Clean slate: no leftover screenshots from an earlier run.
	var before := DirAccess.dir_exists_absolute(DIR)
	if before:
		_dir_remove(DIR)
	_check.expect(not DirAccess.dir_exists_absolute(DIR), "Started from a clean screenshots directory")

	# --- The capture module builds its directory and captures ------------------
	Harness.stage = "screenshot capture writes a unique PNG"
	_capture = ScreenshotCapture.new()
	_check.expect(DirAccess.dir_exists_absolute(DIR), "The capture directory was created")
	_check.expect(_capture.dir() == DIR, "The capture directory is reported correctly")

	var first := _capture.capture(include_overlay=True)
	_check.expect(not first.is_empty(), "A screenshot path was returned")
	_check.expect(FileAccess.file_exists(first), "The screenshot file exists on disk")
	_check.expect(first.begins_with(DIR), "The screenshot is written under the debug directory")

	# A second capture in the same second gets a counter, never an overwrite.
	var second := _capture.capture(include_overlay=False)
	_check.expect(not second.is_empty(), "A second screenshot path was returned")
	_check.expect(second != first, "Repeated captures do not reuse the same file name")
	_check.expect(FileAccess.file_exists(second), "The second screenshot file exists on disk")

	# --- Evidence reporting ----------------------------------------------------
	Harness.stage = "capture is reported to the evidence bus"
	class CaptureBus:
		extends Node
		var added: Array = []
		var func add(kind: String, path: String, meta: Dictionary) -> void:
			added.append({"kind": kind, "path": path, "meta": meta})
	var bus := CaptureBus.new()
	bus.name = "CaptureBus"
	root.add_child(bus)
	_capture.set_evidence_bus(bus)
	var third := _capture.capture(include_overlay=True)
	_check.expect(not third.is_empty(), "A third screenshot was captured")
	_check.expect(bus.added.size() >= 1, "The evidence bus received the capture")
	var last := bus.added[bus.added.size() - 1]
	_check.expect(last.get("kind", "") == "screenshot", "The evidence kind is screenshot")
	_check.expect(last.get("meta", {}).has("fps"), "The evidence records FPS")
	_check.expect(last.get("meta", {}).has("timestamp"), "The evidence records a timestamp")

	# --- Cleanup ---------------------------------------------------------------
	_dir_remove(DIR)
	_check.expect(not DirAccess.dir_exists_absolute(DIR), "Cleanup removed the screenshots directory")

	_capture = null
	Harness.finish(self, _check.failures,
		"screenshot capture: directory created, unique PNG written, evidence reported")


func _dir_remove(path: String) -> void:
	if not DirAccess.dir_exists_absolute(path):
		return
	for name: String in DirAccess.list_dir_absolute(path, skip_navigational=True):
		var full := path.path_join(name)
		if FileAccess.file_exists(full):
			FileAccess.remove(full)
	DirAccess.remove_absolute(path)


Harness.finish(self, [], "")
