extends Node
## Attaches a local draft editor to a running world. The standalone author build stages
## this as an autoload; a development run of this project installs it through the story
## editor switch (drawer always, live line editor when `Entry.live_editing_allowed()`);
## the iPhone player build installs only the detached editor.

const Overlay := preload("res://scripts/story_editor/author_overlay.gd")
const Store := preload("res://scripts/story_editor/draft_store.gd")
const LiveEditor := preload("res://scripts/story_editor/live_editor.gd")
const Entry := preload("res://scripts/ui/story_editor_entry.gd")
const Patch := preload("res://scripts/story_editor/dialogue_patch.gd")

var _store: Store
var _overlay: Overlay
var _live: LiveEditor
var _releasing := false
## The author workspace this process is working on. `load_workspace()` parses every
## shipped chapter, counts its bytes and recovers the journal - measured at 19-28 ms per
## install on this machine - and an F9 cycle has no reason to pay that again: the same run
## is still working on the same files, and the store it already has is the one holding any
## applied edit and any kept input. Nineteen of those per twenty switches was most of what
## a re-open cost (#395). While the editor is on, its own store is the live one here; when
## the mode goes off, what the editor did is taken over as a snapshot - graphs, operation
## log and the kept input included - so reopening presents exactly the session the author
## left, without re-reading or re-validating any of it. A new process starts empty, and
## every test builds its own `Store`.
static var _workspace_store: Store
static var _workspace_live := false


func _ready() -> void:
	_author_locale()
	get_tree().scene_changed.connect(_attach)
	print(
		"StoryEditor: bootstrap ready; development_default=%s live_allowed=%s scene=%s"
		% [Entry.development_default(), Entry.live_editing_allowed(), str(get_tree().current_scene)]
	)
	_attach.call_deferred()


## The staged author app starts in the Simplified Chinese master (#395). Its profile is new
## at boot, so without this the first run opens in the fallback language and the author has to
## press 「切到简中」 before the first line can be edited - the master language of this tool is
## not a preference the author should have to find. The author's own later choice still sticks
## in their own settings file; every fresh profile simply begins where the work is. Only the
## staged app reaches this: `Entry.isolated_author()` is the same gate the pause entry uses,
## so a player's run and the ordinary project's installed editor are not moved.
func _author_locale() -> void:
	if Entry.isolated_author(get_tree().root) != self:
		return
	var loc := get_node_or_null(^"/root/Loc")
	if (
		loc != null
		and loc.has_method("get_locale")
		and String(loc.call("get_locale")) != Patch.LOCALE
	):
		loc.call("set_locale", Patch.LOCALE)


func has_overlay() -> bool:
	return (
		is_instance_valid(_overlay)
		and not _overlay.is_queued_for_deletion()
		and _overlay.get_parent() == get_tree().current_scene
	)


func can_open() -> bool:
	if not has_overlay() or is_editing():
		return false
	if is_instance_valid(_live) and _live.controller.is_busy():
		return _live.can_open()
	return _overlay.can_open()


func is_editing() -> bool:
	return (
		has_overlay()
		and (_overlay.is_editing() or (is_instance_valid(_live) and _live.is_editing()))
	)


func open_editor() -> bool:
	if not can_open():
		return false
	if is_instance_valid(_live) and _live.can_open():
		return _live.open_editor()
	_overlay.open_editor()
	return _overlay.is_editing()


## Hands the world back when the editor switch goes off, and answers whether it is back:
## true when the live editor closed (its input saved), the drawer closed, and this node
## may be freed; false when the live editor could not close yet - a file exchange is
## running, or its input would not save. Nothing is released on false: the world stays
## exactly as it is (paused, the input on screen with the problem that stopped the save)
## until `closed` fires and `_finish_release` takes the rest down. Freeing an editing
## live editor here would drop that input and abandon the exchange - the fake success
## this refuses.
func release_overlay() -> bool:
	# The live editor is a sibling under the world, not a child of this node: freeing the
	# bootstrap alone would leave it on the tree after the switch goes off.
	if is_instance_valid(_live) and not _live.is_queued_for_deletion():
		if _live.is_editing():
			# This store becomes the process's workspace whether the close goes through
			# now or waits for a blocker: the same object stays the live editor's, so a
			# cancelled release finds its edit and its kept input untouched.
			_store = _live.store
			_keep_workspace()
			if not _live.begin_release():
				_releasing = true
				return false
		_keep_workspace()
		_free_live()
	_releasing = false
	_release_drawer()
	# This world's store is done: the next install takes the workspace kept above, not a
	# freed node's leftover reference.
	_store = null
	return true


## The switch came back on before a deferred release finished: the author wants the tool,
## so the pending teardown is dropped rather than finishing under them.
func cancel_release() -> void:
	_releasing = false
	if is_instance_valid(_live):
		_live.cancel_release()


func _free_live() -> void:
	# queue_free first, while the node is still in a tree so the SceneTree owns the
	# delete; remove_child then so it is gone from the world in this same call. Both
	# steps run `_exit_tree()` with `get_tree()` still valid, and by now the editor is
	# already closed, so `_exit_tree` is a no-op rather than a second cleanup.
	var live_parent := _live.get_parent()
	_live.queue_free()
	if live_parent != null:
		live_parent.remove_child(_live)
	_live = null


func _release_drawer() -> void:
	if not is_instance_valid(_overlay) or _overlay.is_queued_for_deletion():
		return
	if is_instance_valid(_overlay.store) and _overlay.store != _store:
		# The drawer wrote its own draft; what it has is what the next open should see.
		_workspace_store = _overlay.store
		_workspace_live = false
	# Disabling the mode releases the pause even if a final draft write fails.
	_overlay.close_editor(true)
	_overlay.hide()
	var overlay_parent := _overlay.get_parent()
	_overlay.queue_free()
	if overlay_parent != null:
		overlay_parent.remove_child(_overlay)
	_overlay = null


func _on_live_closed() -> void:
	if not _releasing:
		return
	# Deferred so the close stack unwinds first; `release_overlay` then finds the live
	# editor closed and takes the drawer and this node down with it.
	_finish_release.call_deferred()


## The deferred half of a refused release: the live editor closed itself - its input
## saved, or the exchange settled and the close went through - so the switch is off and
## everything may go, in the same order `Entry.reconcile` uses.
func _finish_release() -> void:
	if not _releasing or is_queued_for_deletion() or not is_inside_tree():
		return
	if not release_overlay():
		return
	var window := get_tree().root
	queue_free()
	window.remove_child(self)


## Whether this world already carries the editor this bootstrap installed: a second
## `_attach` for the same world (a scene signal fired twice, a deferred install landing
## after a re-entry) must not add a second overlay or live editor (#395).
func _on_this_world(world: Node) -> bool:
	if world.has_node(^"AuthorOverlay"):
		return true
	return is_instance_valid(_live) and not _live.is_queued_for_deletion() \
		and _live.get_parent() == world


## The store this install edits. A workspace already handed to this bootstrap - the
## staged author app's, or a test's isolated copy - is never swapped for the process
## default: the editor must edit what it was pointed at. Otherwise the process default
## is reused, so an F9 cycle in one run does not re-parse and re-read the story.
func _workspace(live: bool) -> Store:
	if is_instance_valid(_store):
		return _store
	if _workspace_store == null or _workspace_live != live:
		var built := Store.new("", live)
		built.load_workspace()
		_workspace_store = built
		_workspace_live = live
	return _workspace_store


## Returns the single live DraftStore shared between F9 LiveStoryEditor and the F10
## Developer Workbench Story Editor so both see the same applied edits and journal.
static func shared_live_workspace() -> Store:
	if _workspace_store == null or not _workspace_live:
		var built := Store.new("", true)
		built.load_workspace()
		_workspace_store = built
		_workspace_live = true
	return _workspace_store


static func peek_live_workspace() -> Store:
	return _workspace_store


static func reset_shared_workspace_for_test() -> void:
	_workspace_store = null
	_workspace_live = false


## Take the workspace the editor was working on, so closing the mode keeps its edits and
## its unsaved input for the next open of the same run. Called while the editor is still
## valid, before anything frees it.
func _keep_workspace() -> void:
	if is_instance_valid(_store):
		_workspace_store = _store
		_workspace_live = _store.is_live()


func _attach() -> void:
	# While a release waits for the live editor to close, a scene change must not
	# install a fresh editor into the new world behind the switch that is already off;
	# the pending release finishes itself from the old editor's `closed`.
	if not is_inside_tree() or _releasing:
		return
	var world := get_tree().current_scene
	if world == null:
		print("StoryEditor: attach deferred; SceneTree has no current scene yet")
		return
	# A second deferred attach from the same install, or a scene boundary announced twice
	# for one world, must not put a second drawer or a second line editor on it: the first
	# ones are the session's. A node the world already carries from an earlier install is
	# replaced only when the world itself is new, which is the branch above.
	if (
		not world.has_node(^"DialogueController")
		or not world.has_node(^"GameUI")
		or _on_this_world(world)
	):
		print(
			"StoryEditor: attach deferred; scene=%s dialogue=%s game_ui=%s author_overlay=%s"
			% [
				world.name,
				world.has_node(^"DialogueController"),
				world.has_node(^"GameUI"),
				world.has_node(^"AuthorOverlay"),
			]
		)
		return
	# Live editing of the presented line: the staged author app, and a development run of
	# this project on desktop (#395 follow-up). The drawer stays installed either way - it
	# is what opens when no line is on screen - and `show_launcher` only hides the world
	# button while live can answer for the pause entry.
	var live := Entry.isolated_author(get_tree().root) == self or Entry.live_editing_allowed()
	_store = _workspace(live)
	_overlay = Overlay.new()
	_overlay.store = _store
	_overlay.show_launcher = not live
	world.add_child(_overlay)
	if live:
		_live = LiveEditor.new()
		_live.store = _store
		_live.controller = world.get_node(^"DialogueController") as DialogueController
		_live.ui = world.get_node(^"GameUI") as GameUI
		_live.controller.set_author_graph_provider(_store.graph_override)
		# A release that this editor refuses later finishes through this signal.
		_live.closed.connect(_on_live_closed)
		world.add_child(_live)
		# The install evidence authoring-ci greps for in an ordinary desktop
		# development run: a real window with the gate's real facts, not a seam.
		print("StoryEditor: live line editor attached")
	else:
		_live = null
