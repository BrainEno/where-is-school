class_name PerformanceMonitor
extends RefCounted
## Real-time performance overlay for the Developer Debug Mode.
##
## All numbers come from the engine: `Engine.get_frames_per_second()` for FPS and
## `Engine.get_process_frames()` / `Time.get_ticks_usec()` for frame time. Nothing
## is invented, and nothing here runs when the overlay is hidden.

var evidence_bus: Object = null

const SAMPLE_HISTORY := 120  # ~2 seconds at 60 fps
var _enabled := false
var _fps_samples := []
var _frame_time_samples := []
var _last_report_time := 0.0
var _frame_count := 0
var _last_frame_tick := 0

func _init() -> void:
	_last_report_time = Time.get_ticks_msec()
	_last_frame_tick = Time.get_ticks_usec()

func set_evidence_bus(bus: Object) -> void:
	evidence_bus = bus

func is_enabled() -> bool:
	return _enabled

func set_enabled(enabled: bool) -> void:
	_enabled = enabled

## Call once per frame while enabled. Samples are bounded to `SAMPLE_HISTORY`.
func _process(delta: float) -> void:
	if not _enabled:
		return
	var now := Time.get_ticks_usec()
	var frame_time_us := now - _last_frame_tick
	_last_frame_tick = now
	if frame_time_us > 0:
		_frame_time_samples.append(frame_time_us / 1000000.0)
		if _frame_time_samples.size() > SAMPLE_HISTORY:
			_frame_time_samples.pop_front()
	var fps := Engine.get_frames_per_second()
	if fps > 0:
		_fps_samples.append(fps)
		if _fps_samples.size() > SAMPLE_HISTORY:
			_fps_samples.pop_front()
	_frame_count += 1
	if Time.get_ticks_msec() - _last_report_time >= 1000:
		_last_report_time = Time.get_ticks_msec()

## Current FPS (instantaneous, from the engine).
func current_fps() -> float:
	return Engine.get_frames_per_second()

## Average FPS over the rolling window.
func average_fps() -> float:
	if _fps_samples.is_empty():
		return Engine.get_frames_per_second()
	var total := 0.0
	for f in _fps_samples:
		total += f
	return total / float(_fps_samples.size())

## Minimum FPS over the rolling window.
func min_fps() -> float:
	if _fps_samples.is_empty():
		return Engine.get_frames_per_second()
	var best := _fps_samples[0]
	for f in _fps_samples:
		if f < best:
			best = f
	return best

## Maximum FPS over the rolling window.
func max_fps() -> float:
	if _fps_samples.is_empty():
		return Engine.get_frames_per_second()
	var best := _fps_samples[0]
	for f in _fps_samples:
		if f > best:
			best = f
	return best

## Latest frame time in seconds.
func frame_time() -> float:
	if _frame_time_samples.is_empty():
		return 0.0
	return _frame_time_samples[-1]

## Average frame time in seconds.
func average_frame_time() -> float:
	if _frame_time_samples.is_empty():
		return 0.0
	var total := 0.0
	for t in _frame_time_samples:
		total += t
	return total / float(_frame_time_samples.size())

## Worst (longest) frame time over the rolling window, seconds.
func max_frame_time() -> float:
	if _frame_time_samples.is_empty():
		return 0.0
	var worst := _frame_time_samples[0]
	for t in _frame_time_samples:
		if t > worst:
			worst = t
	return worst

## A one-line summary for the overlay.
func summary() -> String:
	return "FPS %d (avg %.0f, min %.0f) | frame %.1f ms (avg %.1f ms)" % [
		int(current_fps()),
		average_fps(),
		min_fps(),
		frame_time() * 1000.0,
		average_frame_time() * 1000.0,
	]
