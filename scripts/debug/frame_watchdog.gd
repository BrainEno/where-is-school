extends Node
## Debug Mode's frame watchdog: what the frame rate actually was, and whether the game
## stopped and came back.
##
## This is the one part of the developer tools that **has** to hold a per-frame hook, so it
## is also the part that must cost nothing when nobody is looking: `set_enabled(false)` turns
## `_process` off entirely (not "returns early"), and while it is on the work is a handful of
## integer operations and one array write. It never walks the scene tree.
##
## It answers two different questions the engine only partly answers:
##
## * **What is the frame rate doing?** `Engine.get_frames_per_second()` is the engine's own
##   number for the last second - read, never recomputed. An average over a 10 s window, the
##   worst frame in it, a 60-bucket frame-time histogram and a 10-window trend are measured
##   here from the integer microsecond clock, so the overlay can show a shape rather than one
##   number that flickers.
## * **Did the game freeze and continue?** A block of the main thread is invisible while it
##   happens and afterwards looks like any other frame; a long stall would be spread over the
##   hardware with a fast average. The gap between two callbacks is measured, and a gap over
##   `freeze_threshold_ms` is reported as a **pause that happened**, with the wall clock it
##   began at, how long it lasted and the frame rate just before it. Being able to say that a
##   reported flash happened at 14:03:22, lasted 3.4 s and began from a 58 fps frame is what
##   an evidence report is for. It is also the honest limit of this tool: no frame was drawn
##   inside the stall, so nothing recorded can show them. That is stated where the data is
##   shown, in the recorder's own design notes and in `docs/DEBUG_MODE.md`, not smoothed over.
##
## The tree is paused while the paused story editor owns the screen; a paused frame is not a
## stall and is not sampled. `Engine.time_scale == 0` is treated the same way.

## Emitted when the main loop resumes after a gap longer than `freeze_threshold_ms`: one
## summary of the stall, with the wall clock it began at and its length.
signal stall_reported(report: Dictionary)
## Emitted when a whole window closed, so a report can copy its numbers.
signal window_closed(summary: Dictionary)

const WINDOW_SECONDS := 10.0
const TREND_WINDOWS := 10
const HISTOGRAM_BUCKETS := 60
const BUCKET_USEC := 16667 # one bucket per 1/60 s
const INCIDENT_LIMIT := 128
## A frame this long is a hitch, even when the game did not stop.
const HITCH_MS := 120.0
## A gap this long is a stop the tool can prove happened.
const DEFAULT_FREEZE_MS := 2000.0

## The engine's own last-second reading, refreshed every 30 sampled frames.
var current_fps: float = 0.0
## The measured worst frame since the last `reset()`, in milliseconds.
var worst_frame_ms: float = 0.0
## The measured worst frame in the current window, in milliseconds.
var window_worst_frame_ms: float = 0.0
## The longest gap seen since the last `reset()`, in milliseconds.
var worst_gap_ms: float = 0.0
## Frames sampled since the last `reset()`.
var frames_sampled: int = 0
## Stalls this run has provably come back from.
var stalls: int = 0
## Frames over `HITCH_MS` since the last `reset()`.
var hitches: int = 0
## The threshold a gap has to pass to be reported as a stall.
var freeze_threshold_ms: float = DEFAULT_FREEZE_MS
## The most recent stall, as `stall_reported` announced it; {} before the first one.
var last_stall: Dictionary = {}
## True while a stall the watchdog already saw is still the newest fact: cleared by the next
## ordinary frame, so an overlay can say "just resumed" for one frame.
var just_resumed: bool = false

var _enabled := false
var _last_usec := 0
var _window_start_usec := 0
var _window_frames := 0
var _windows: Array[float] = []
var _histogram: Array[int] = []
var _incidents: Array[Dictionary] = []


func _init() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	set_process(false)
	_clear_histogram()


## The only switch. Off means no `_process` at all, which is what "Debug Mode off has no
## background sampling" is checked against.
func set_enabled(value: bool) -> void:
	_enabled = value
	set_process(value)
	_last_usec = 0
	if value:
		_begin_window()


func is_enabled() -> bool:
	return _enabled


## Forgets the collected history but keeps running. A recording and an evidence report use
## this to describe their own time span rather than the whole session.
func reset() -> void:
	frames_sampled = 0
	worst_frame_ms = 0.0
	worst_gap_ms = 0.0
	stalls = 0
	hitches = 0
	last_stall = {}
	just_resumed = false
	_windows.clear()
	_incidents.clear()
	_clear_histogram()
	_begin_window()


func _begin_window() -> void:
	_window_start_usec = Time.get_ticks_usec()
	_window_frames = 0
	window_worst_frame_ms = 0.0


func _process(_delta: float) -> void:
	var now := Time.get_ticks_usec()
	if _last_usec == 0:
		_last_usec = now
		return
	var elapsed := now - _last_usec
	_last_usec = now
	_observe_gap(elapsed)


## Classifies one gap between two callbacks. Split out from `_process` so a test can hand it
## a measured length and assert what the tool says without blocking the engine for seconds;
## the running game only ever reaches it through `_process` above.
func _observe_gap(elapsed_usec: int) -> void:
	if elapsed_usec < 0:
		return
	# Paused or deliberately stopped time is not a performance fact: the story editor pauses
	# the game while it edits, and a paused frame is not evidence about anything.
	if get_tree() != null and (get_tree().paused or is_zero_approx(Engine.time_scale)):
		_window_start_usec = Time.get_ticks_usec()
		return
	var elapsed_ms := float(elapsed_usec) / 1000.0
	if frames_sampled % 30 == 0:
		current_fps = float(Engine.get_frames_per_second())
	frames_sampled += 1
	worst_frame_ms = maxf(worst_frame_ms, elapsed_ms)
	window_worst_frame_ms = maxf(window_worst_frame_ms, elapsed_ms)
	worst_gap_ms = maxf(worst_gap_ms, elapsed_ms)
	_histogram[mini(int(float(elapsed_usec) / BUCKET_USEC), HISTOGRAM_BUCKETS - 1)] += 1
	if elapsed_ms >= freeze_threshold_ms:
		# The gap *is* the stall: no frame ran between the two callbacks, so its length is
		# the block's length and the moment it began is now minus the gap.
		just_resumed = true
		stalls += 1
		last_stall = _incident("stall", elapsed_usec)
		_incidents.append(last_stall)
		_trim_incidents()
		stall_reported.emit(last_stall.duplicate(true))
		_begin_window()
		return
	just_resumed = false
	if elapsed_ms >= HITCH_MS:
		hitches += 1
		_incidents.append(_incident("hitch", elapsed_usec))
		_trim_incidents()
	_window_frames += 1
	var window_seconds := float(Time.get_ticks_usec() - _window_start_usec) / 1000000.0
	if window_seconds >= WINDOW_SECONDS:
		_close_window(window_seconds)


func _incident(kind: String, elapsed_usec: int) -> Dictionary:
	return {
		"kind": kind,
		"began_unix": int(Time.get_unix_time_from_system() - elapsed_usec / 1000000),
		"duration_ms": float(elapsed_usec) / 1000.0,
		"fps_before": current_fps,
	}


func _trim_incidents() -> void:
	while _incidents.size() > INCIDENT_LIMIT:
		_incidents.pop_front()


func _close_window(window_seconds: float) -> void:
	var average := float(_window_frames) / maxf(window_seconds, 0.001)
	_windows.append(average)
	if _windows.size() > TREND_WINDOWS:
		_windows.pop_front()
	window_closed.emit({
		"seconds": window_seconds,
		"frames": _window_frames,
		"average_fps": average,
		"worst_frame_ms": window_worst_frame_ms,
	})
	_begin_window()


func _clear_histogram() -> void:
	_histogram.clear()
	for index in HISTOGRAM_BUCKETS:
		_histogram.append(0)


## The current window's average frame rate, or the engine's reading before the window has
## enough frames to mean anything.
func average_fps() -> float:
	var seconds := float(Time.get_ticks_usec() - _window_start_usec) / 1000000.0
	if seconds <= 0.05 or _window_frames <= 0:
		return float(Engine.get_frames_per_second())
	return float(_window_frames) / seconds


## The last `TREND_WINDOWS` window averages, oldest first. The overlay draws this as a
## sparkline; a report copies it so two reports can be compared.
func trend() -> Array[float]:
	return _windows.duplicate()


## The 60-bucket frame-time histogram: bucket 0 is 0-16 ms, the last is everything at or
## over a second. The overlay draws it, so a stutter is a spike in a shape rather than a
## number somebody has to catch.
func histogram() -> Array[int]:
	return _histogram.duplicate()


## The stalls and hitches this run has seen, oldest first, as a report writes them.
func incidents() -> Array[Dictionary]:
	return _incidents.duplicate(true)


## The whole watchdog as one dictionary, for a screenshot or evidence report. Every number
## here is measured or read from the engine; nothing is estimated.
func summary() -> Dictionary:
	return {
		"enabled": _enabled,
		"engine_fps": current_fps,
		"average_fps": average_fps(),
		"worst_frame_ms": worst_frame_ms,
		"worst_gap_ms": worst_gap_ms,
		"frames_sampled": frames_sampled,
		"stalls": stalls,
		"hitches": hitches,
		"freeze_threshold_ms": freeze_threshold_ms,
		"last_stall": last_stall.duplicate(true),
		"trend": _windows.duplicate(),
		"histogram": _histogram.duplicate(),
	}
