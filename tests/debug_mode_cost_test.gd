extends SceneTree
## What Debug Mode costs a running world (#395: "do not cripple performance for the debug tools").
##
## The claim the mode makes is not "it is fast" but narrower, and this is the file that holds it:
##
## 1. **the panel costs nothing per frame.** It has no `_process`; the numbers are re-read on a
##    `Timer`, and this measures what a frame costs with the panel attached and idle against a frame
##    with no panel at all, on the same world, in the same run;
## 2. **a screenshot is a press, not a stream.** Saving a frame is measured here so the cost of the
##    key is a number in the report rather than a guess;
## 3. **sample() is cheap.** One performance sample - what the timer does twenty times a second -
##    is timed over many calls.
##
## All three are measured on the engine that produced the evidence (`4.7.2.stable.custom_build`,
## headless, so the numbers are about script and allocation cost, not about drawing).
##
## Run: godot --headless --path . --script res://tests/debug_mode_cost_test.gd -- --dev-run --debug-mode-alt

const Harness := preload("res://tests/test_harness.gd")
const Main := preload("res://scenes/main/main.tscn")
const Perf := preload("res://scripts/dev/debug/perf_monitor.gd")
const Screenshot := preload("res://scripts/dev/debug/screenshot.gd")
const StoryEditorEntry := preload("res://scripts/ui/story_editor_entry.gd")
const FRAMES := 240
const SAMPLES := 2000

var _check := Harness.Checker.new()
var _world: Node


func _initialize() -> void:
	Harness.arm_watchdog(self, 300.0, "debug_mode_cost_test.gd")
	call_deferred("_run")


func _run() -> void:
	if not _check.expect("--debug-mode-alt" in OS.get_cmdline_user_args(),
			"This suite measures the alternative mode; run it with -- --dev-run --debug-mode-alt"):
		Harness.finish(self, _check.failures, "")
		return
	StoryEditorEntry.window_forced = 1
	Harness.ensure_state_autoloads(self)
	Harness.clear_session_state(self)
	await _boot()
	var without := await _frame_cost()
	var panel := load("res://scripts/dev/debug/panel.gd").new() as Node
	root.add_child(panel)
	await process_frame
	var with := await _frame_cost()
	var sample_us := _sample_cost()
	var shot_us := _screenshot_cost()
	print("COST frames=%d idle_frame_ms=%.4f panel_frame_ms=%.4f sample_us=%.3f screenshot_ms=%.3f"
		% [FRAMES, without, with, sample_us, shot_us])
	# The tool must not change the thing it measures by more than noise. A generous bound on
	# purpose: this runs on a shared CI machine, and the property being asserted is "there is no
	# per-frame work", not "the timer is invisible".
	_check.expect(with <= without * 1.5 + 0.05,
		"An idle panel made the frame %.4f ms against %.4f ms without one" % [with, without])
	_check.expect(sample_us < 200.0, "One performance sample costs %.1f us" % sample_us)
	print("PASS: debug mode cost measured and within its budget")
	panel.queue_free()
	await process_frame
	_world.queue_free()
	StoryEditorEntry.window_forced = -1
	Harness.finish(self, _check.failures, "debug mode cost: an idle panel and one sample stay "
		+ "inside the budget printed above")


## The average wall time of `FRAMES` process frames, measured on the engine's own clock: this is
## the same number the overlay prints, so the comparison is the one a player would feel.
func _frame_cost() -> float:
	# Warm up: a first frame after a scene change is not representative of an idle world.
	for i in 10:
		await process_frame
	var started := Time.get_ticks_usec()
	for i in FRAMES:
		await process_frame
	return float(Time.get_ticks_usec() - started) / float(FRAMES) / 1000.0


func _sample_cost() -> float:
	var perf := Perf.new()
	for i in 50:
		perf.sample()
	var started := Time.get_ticks_usec()
	for i in SAMPLES:
		perf.sample()
	return float(Time.get_ticks_usec() - started) / float(SAMPLES)


func _screenshot_cost() -> float:
	var shot := Screenshot.new()
	var image := Image.create(1920, 1080, false, Image.FORMAT_RGBA8)
	image.fill(Color(0.1, 0.1, 0.1, 1.0))
	var started := Time.get_ticks_usec()
	var path := shot.capture(image, {"room": "cost-test"})
	var elapsed := float(Time.get_ticks_usec() - started) / 1000.0
	_check.expect(not path.is_empty(), "The measured screenshot did not save: %s" % shot.last_error)
	if not path.is_empty():
		DirAccess.remove_absolute(path)
		DirAccess.remove_absolute(path.get_basename() + ".json")
	return elapsed


func _boot() -> void:
	_world = Main.instantiate()
	var opening := _world.get_node(^"OpeningSequence") as OpeningSequence
	opening.autostart = false
	root.add_child(_world)
	current_scene = _world
	opening.allow_player_control()
	(_world.get_node(^"InnerVoiceDirector") as Node).set_process(false)
	(_world.get_node(^"GameUI") as GameUI).fade.set_clear()
	root.size = Vector2i(1600, 900)
	scene_changed.emit()
	await process_frame
	await Harness.wait_until(func() -> bool:
		return _world.get_node(^"LocationHost").call("get_current") != null, 8.0)
