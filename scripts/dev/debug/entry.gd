extends RefCounted
## The developer debug mode's front door, and the gate that keeps it out of a player's copy (#395).
##
## This is deliberately a **separate** door from `StoryEditorEntry`, for one reason: the story
## editor ships inside the iPhone player pack and the Windows developer pack, so its gate must stay
## as narrow as it is. Debug Mode's scripts live in `scripts/dev/debug/`, which every export preset
## drops - so on top of the same window rules this door has one extra condition that no player
## package can satisfy: `scripts/dev/debug/panel.gd` has to be **in the build**. A released copy
## therefore cannot open this even if somebody launched it with `--debug-mode`, which is the
## property the issue asks for ("retail builds expose none of it") stated as a fact about the
## package, not as a promise about a boolean.
##
## The window rules are read from `StoryEditorEntry` rather than copied, so the two doors can never
## drift: desktop, not CI's player view, not headless, not a mobile pack, not a `--script` harness -
## except the harness that says `--dev-run`, which is the same seam the authoring suites use.
##
## **This mode is never installed beside the shipped one.** `scripts/debug/` +
## `scripts/ui/debug_entry.gd` (main's #489) own the same F10 and the same F-key row; both at once
## would take one press twice and put two panels on screen. `Session._debug_mode_start()` installs
## this one only when a run asks for it (`--debug-mode-alt` / `WHERE_IS_SCHOOL_DEBUG_MODE_ALT=1`),
## and `DebugEntry.handle_shortcut_input()` stands down on the same two. `should_start()` therefore
## requires the request: a plain development window gets the shipped mode, not this one.
##
## Submodules of Debug Mode (each one a file beside this one):
## - `panel.gd` - the main panel, the F10 window, and the F9 shortcut it owns for the editor;
## - `overlay.gd` - the in-game overlay: FPS strip, hotkey legend, the note being typed;
## - `screenshot.gd`, `evidence.gd`, `recorder.gd`, `perf_monitor.gd`, `world_inspector.gd`,
##   `glossary_overlay.gd`, `scene_navigator.gd`, `facts.gd`, `hotkeys.gd`.
##
## The live story editor is **not** reimplemented here. `StoryEditorEntry` is the one owner of that
## tool, its F9 key and its saved switch; Debug Mode lists it as its first submodule, opens the same
## panel the pause menu does, and leaves the gate, the draft store and the overlay to the code that
## already passed #395/#396/#487. That is the "keep and integrate" the issue asks for: one tool, two
## ways in, no second copy to drift.

const PANEL_PATH := "res://scripts/dev/debug/panel.gd"
const NODE_NAME := &"DebugMode"
## `--debug-mode` (after `--`) or `WHERE_IS_SCHOOL_DEBUG_MODE=1` turns it on for one run without
## writing anything, the same shape as the editor's own override.
const ARGUMENT := "--debug-mode"
const ENVIRONMENT := "WHERE_IS_SCHOOL_DEBUG_MODE"
## The switch that keeps this mode and the shipped one apart (`scripts/ui/game_session.gd`).
## It names an implementation, not a run, so it implies this one: a run that asks for the
## alternative has already asked for Debug Mode. `Session` installs this mode on exactly these
## two, so `attach()` must accept them or the install would always be a no-op.
const ALT_ARGUMENT := "--debug-mode-alt"
const ALT_ENVIRONMENT := "WHERE_IS_SCHOOL_DEBUG_MODE_ALT"
const StoryEditorEntry := preload("res://scripts/ui/story_editor_entry.gd")


## Whether this build carries the panel at all. False in every export preset this project has,
## because `scripts/dev/*` is excluded from all of them (`export_presets.cfg`, and
## `tools/verify_build.py` fails the build if it is not).
static func scripts_present() -> bool:
	return ResourceLoader.exists(PANEL_PATH, "GDScript")


## Whether Debug Mode may be attached to this run. Three questions, all of which must be yes:
## the package carries it, the run is an author's own (the editor's window rules, not a second
## copy of them), and the author asked for it or the run is a plain development window.
static func allowed(root: Window) -> bool:
	if root == null or not scripts_present():
		return false
	if not StoryEditorEntry.development_run() and not StoryEditorEntry.development_override():
		return false
	if not StoryEditorEntry.development_window() and not _harness_window():
		return false
	return true


## The same seam `StoryEditorEntry._test_window_override_allowed()` uses: a `--script` harness that
## says `--dev-run` may speak as a development window. Kept here as a call rather than a copy so the
## rule has one definition.
static func _harness_window() -> bool:
	return StoryEditorEntry._test_window_override_allowed() and StoryEditorEntry.window_forced == 1


## Whether this run asked for Debug Mode on its own terms.
static func requested() -> bool:
	return (
		scripts_present()
		and (
			OS.get_cmdline_user_args().has(ARGUMENT)
			or OS.get_environment(ENVIRONMENT) == "1"
			or OS.get_cmdline_user_args().has(ALT_ARGUMENT)
			or OS.get_environment(ALT_ENVIRONMENT) == "1"
		)
	)


## Whether it should be up: the window must allow it **and** the author must have asked for this
## implementation by name. Deliberately not `StoryEditorEntry.development_default()`: that default
## belongs to the shipped mode, and inheriting it here is how two modes end up installed at once.
## Never for a player package - the first line of `allowed()` has already said no.
static func should_start(root: Window) -> bool:
	return requested() and allowed(root)


## Attaches the panel to `root` (once), and returns the node - or `null` when this run may not have
## it. `root` is the window the panel lives under, so it survives a room change like the story
## editor's own bootstrap does.
static func attach(root: Window) -> Node:
	if not should_start(root):
		return null
	var existing := root.get_node_or_null(NodePath(NODE_NAME))
	if existing != null:
		return existing
	var script := load(PANEL_PATH) as GDScript
	if script == null:
		return null
	var panel := script.new() as Node
	if panel == null:
		return null
	panel.name = NODE_NAME
	root.add_child(panel)
	return panel


static func installed(root: Window) -> Node:
	return root.get_node_or_null(NodePath(NODE_NAME)) if root != null else null
