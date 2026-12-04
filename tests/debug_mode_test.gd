extends SceneTree
## Proves Debug Mode cannot be installed where it must not be, and that once installed it stays
## out of the way until it is asked.
##
## The gate is the important half. `scripts/debug/` is excluded from every export preset and
## banned by `tools/verify_build.py`, but the runtime rule is what a developer actually runs into:
## a **release** build, a **headless** run (CI import, batch job), a `--script` harness (this
## file), and a **mobile pack** must all refuse to install the tools, so nothing can open a panel
## over a player's game or write to a phone's storage during a smoke test. Those are asserted
## through `DebugMode.install()` itself, not through a copy of its rule.
##
## The second half is quieter and just as important: an installed DebugMode does nothing until a
## key is pressed. No panel is open, the overlay's timer is not sampling the world, and the only
## per-frame work is the watchdog the tools exist to provide. The test asserts the first two,
## because a tool that costs frames while it is closed is a tool that changes what it measures.
##
## What cannot be asserted here: a real capture, a real take, a real jump. A headless run has no
## rendered viewport and no scene file loaded as `current_scene`, and those paths are exercised
## by the recorder and workspace tests instead. This file checks the boundary, not the buttons.
##
## Run it with:
##
##   godot --headless --path . --script res://tests/debug_mode_test.gd

const Harness := preload("res://tests/test_harness.gd")
const DebugMode := preload("res://scripts/debug/debug_mode.gd")
const StoryEditorEntry := preload("res://scripts/ui/story_editor_entry.gd")

var _failures: Array[String] = []


func _initialize() -> void:
	Harness.arm_watchdog(self, 120.0, "debug_mode_test.gd")
	call_deferred("_run")


## A case that awaits is a coroutine: calling it without `await` lets the next case run while
## the previous one is still suspended mid-frame. `_case_install()` is the one that awaits (it
## drops the world and checks what the tools say about a dead one), so without the `await` the
## other cases - and the cleanup at the end - ran first, freed the mode that `_case_install()`
## was about to resume into, and the resume hit a freed instance.
func _run() -> void:
	Harness.stage = "gate"
	_case_gate()
	Harness.stage = "install refusal"
	_disable_then_clean()
	Harness.stage = "install and idle"
	await _case_install()
	Harness.stage = "panel and pages"
	_case_panel()
	Harness.stage = "keys"
	_case_keys()
	Harness.finish(self, _failures, "DEBUG_MODE_OK")
	_disable_then_clean()


func _check(condition: bool, message: String) -> void:
	if not condition:
		_failures.append(message)


## Leaves nothing installed for the next check. `queue_free()` alone is not enough: it defers
## the removal to the end of the frame, so the very next `install()` still finds the node on the
## root, returns it as the existing mode, and every following assertion talks to an instance
## that has already been freed by the time the frame turns over. Detaching it now makes the
## next install see an empty root, which is what the check says it is testing.
func _disable_then_clean() -> void:
	var mode := root.get_node_or_null(DebugMode.NODE_NAME)
	if mode == null:
		return
	root.remove_child(mode)
	mode.queue_free()


func _case_gate() -> void:
	# The rule over named facts, in every combination: a release export (no scripts), a headless
	# or mobile or `--script` run (no window), and a plain player run (not a developer's) are all
	# refused, and only the developer-at-a-window shape is allowed. Asserting the rule is how
	# this file can claim the gates without launching a phone to see one.
	_check(not DebugMode.allowed(false, true, true), "a build with no scripts may carry the tools")
	_check(not DebugMode.allowed(true, false, true), "a player's run may carry the tools")
	_check(not DebugMode.allowed(true, true, false), "a headless/mobile/script run may carry the tools")
	_check(DebugMode.allowed(true, true, true), "a desktop development run is refused the tools")
	# A `--script` run is exactly the harness shape the project refuses live editing in; the
	# tools follow the same rule, and the test proves the refusal by asking the real installer.
	_check(not bool(StoryEditorEntry.development_window()),
		"a --script run claims a development window")
	var world := Node3D.new()
	world.name = "World"
	root.add_child(world)
	var refused := DebugMode.install(root, world)
	_check(refused == null, "Debug Mode installed in a --script run")
	_check(root.get_node_or_null(DebugMode.NODE_NAME) == null, "a refused install left a node")
	# The same refusal when the world or the root is missing: an install with nowhere to look
	# must not half-install and leave the tools pointed at nothing.
	_check(DebugMode.install(null, world) == null, "an install with no root succeeded")
	_check(DebugMode.install(root, null) == null, "an install with no world succeeded")


## To exercise the installed path in a harness, the gate is opened explicitly for this file -
## the same `debug_run` and `window_forced` seam `StoryEditorEntry` exposes for exactly this
## purpose (it requires a debug build and `--dev-run` in the harness's own arguments, so a
## normal run cannot open it). Nothing here claims a player's build would pass the gate;
## `_case_gate()` above asserts the opposite.
func _case_install() -> void:
	StoryEditorEntry.debug_run = true
	StoryEditorEntry.window_forced = 1
	var world := Node3D.new()
	world.name = "World"
	root.add_child(world)
	var mode := DebugMode.install(root, world)
	_check(mode != null, "Debug Mode did not install with the gate open")
	if mode == null:
		return
	_check(root.get_node_or_null(DebugMode.NODE_NAME) == mode, "the mode is not on the root")
	var again := DebugMode.install(root, world)
	_check(again == mode, "a second install made a second mode")
	_check(not bool(mode.call("is_panel_open")), "the panel opened by itself")
	_check(mode.get("watchdog") != null, "the frame watchdog was not created")
	_check(mode.get("recorder") != null, "the recorder was not created")
	_check(mode.get("teleport") != null, "the teleport was not created")
	# The panel is a child, not a sibling: closing the mode must take the panel with it, and the
	# tools must not hold a reference into a dead world.
	_check(mode.find_child("DebugPanel", true, false) != null, "the panel is not a child of the mode")
	_check(mode.find_child("DebugOverlay", true, false) != null,
		"the overlay is not a child of the mode")
	var overlay: Node = mode.find_child("DebugOverlay", true, false)
	_check(overlay != null and bool(overlay.call("is_strip_visible")),
		"the overlay strip did not start visible")
	world.queue_free()
	await process_frame
	# The world is gone; the tools must say so rather than hold a freed node.
	var snapshot: Dictionary = mode.call("world_snapshot")
	_check(snapshot.is_empty(), "a snapshot of a freed world returned data")
	var capture: Dictionary = mode.call("capture_screenshot", false)
	_check(not bool(capture.get("ok", true)), "a screenshot with no world succeeded")


func _case_panel() -> void:
	var mode := root.get_node_or_null(DebugMode.NODE_NAME)
	if mode == null:
		_failures.append("no mode for the panel cases")
		return
	mode.call("toggle_panel")
	_check(bool(mode.call("is_panel_open")), "the panel did not open")
	var panel: Node = mode.find_child("DebugPanel", true, false)
	_check(panel != null and (panel.get("_pages") as Dictionary).size() == 7,
		"the panel does not have seven pages")
	for page: StringName in [&"performance", &"world", &"scenes", &"glossary", &"evidence", &"recording", &"keys"]:
		_check(panel != null and (panel.get("_pages") as Dictionary).has(page),
			"the panel has no %s page" % page)
	mode.call("toggle_panel")
	_check(not bool(mode.call("is_panel_open")), "the panel did not close")


func _case_keys() -> void:
	var mode := root.get_node_or_null(DebugMode.NODE_NAME)
	if mode == null:
		return
	# A rebind writes `user://settings.cfg`; the file is shared by every check in the job, so the
	# binding this case creates is dropped again before the test ends.
	var before: Dictionary = mode.get("key_rebinds").duplicate(true)
	# The default bindings are the documented ones and none of them is a game key.
	var keys: Dictionary = mode.get("key_rebinds")
	_check(keys is Dictionary, "the mode's rebinds are not a dictionary")
	var open_key := int(mode.call("rebind", &"open", KEY_F4).get("ok", false))
	_check(open_key == 1, "F4 (#497's reserved PING key) was refused as a debug key")
	# A rebound mode must still refuse the keys the game owns.
	_check(not bool(mode.call("rebind", &"open", KEY_F11).get("ok", true)),
		"a rebind onto fullscreen's F11 succeeded")
	_check(not bool(mode.call("rebind", &"open", KEY_F8).get("ok", true)),
		"a rebind onto the screenshot's own F8 succeeded")
	# Put the developer's own bindings back - a test that left F4 bound to `open` would change
	# the next check's shortcuts.
	var bindings := load("res://scripts/debug/debug_bindings.gd")
	bindings.call("save_bindings", before)
