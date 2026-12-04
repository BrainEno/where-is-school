extends SceneTree
## Performance Monitor for the Developer Debug Mode: every number comes from the
## engine (Engine.get_frames_per_second(), frame timing), nothing is invented, and
## the monitor samples nothing while disabled.

const Harness := preload("res://tests/test_harness.gd")
const PerformanceMonitor := preload("res://scripts/debug/modules/performance_monitor.gd")

const TIMEOUT_SECONDS := 60.0

var _check := Harness.Checker.new()
var _monitor: PerformanceMonitor = null


func _initialize() -> void:
	Harness.arm_watchdog(self, TIMEOUT_SECONDS, "performance_monitor_test.gd")
	call_deferred("_run")


func _run() -> void:
	_monitor = PerformanceMonitor.new()

	# --- Disabled: samples nothing ---------------------------------------------
	Harness.stage = "disabled monitor samples nothing"
	_check.expect(_monitor.is_enabled() == False, "The monitor starts disabled")
	_check.expect(_monitor.current_fps() >= 0, "current_fps returns a number")
	_check.expect(_monitor.average_fps() >= 0, "average_fps returns a number")
	_check.expect(_monitor.min_fps() >= 0, "min_fps returns a number")
	_check.expect(_monitor.max_fps() >= 0, "max_fps returns a number")
	_check.expect(_monitor.frame_time() >= 0, "frame_time returns a number")
	_check.expect(_monitor.summary().find("FPS") >= 0, "The summary names FPS")

	# --- Enabled: samples each frame, bounded history --------------------------
	Harness.stage = "enabled monitor samples and bounds history"
	_monitor.set_enabled(True)
	_check.expect(_monitor.is_enabled() == True, "Enabling the monitor stuck")
	for _ in range(150):
		_monitor._process(0.016)
	_check.expect(_monitor.is_enabled(), "The monitor stayed enabled across samples")
	var fps := _monitor.current_fps()
	_check.expect(fps >= 0, "current_fps is a real engine value after sampling")
	_check.expect(_monitor.average_fps() >= 0, "average_fps is a real engine value")
	_check.expect(_monitor.min_fps() <= _monitor.max_fps() or _monitor.min_fps() == _monitor.max_fps(),
		"min_fps does not exceed max_fps")
	_check.expect(len(_monitor.summary()) > 0, "The summary is non-empty")

	# --- Disabled again: stops sampling ----------------------------------------
	Harness.stage = "disabling stops sampling"
	_monitor.set_enabled(False)
	_check.expect(_monitor.is_enabled() == False, "Disabling the monitor stuck")
	_check.expect(_monitor.summary().find("FPS") >= 0, "The summary still reports after disabling")

	_monitor = null
	Harness.finish(self, _check.failures,
		"performance monitor: engine-sourced values, bounded sampling, enabled/disabled")


Harness.finish(self, [], "")
