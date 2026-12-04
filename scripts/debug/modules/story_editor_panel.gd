class_name StoryEditorPanel
extends RefCounted
## Story Editor panel for the Developer Debug Mode.
##
## Exposes the existing Live Story Editor (`live_editor.gd`) as a Debug Mode
## module, so the author can edit the current line, options and follow-up rounds
## from inside Debug Mode. All editing logic, persistence and guard rules are
## unchanged - this module only opens and closes the live editor.
##
## Requires `scripts/story_editor/` to be present in this build and a running
## world with a visible dialogue line.

const STORY_ENTRY := "res://scripts/ui/story_editor_entry.gd"
const BOOTSTRAP := "res://scripts/story_editor/bootstrap.gd"

var _entry_loaded := false
var _editor_installed := false

func _init() -> void:
	DirAccess.make_dir("user://debug/")

## Whether the live editor can be opened in this run.
func available() -> bool:
	if not ResourceLoader.exists(STORY_ENTRY, "GDScript"):
		return false
	if not ResourceLoader.exists(BOOTSTRAP, "GDScript"):
		return false
	return OS.is_debug_build()

## Open the live editor on the current line. Returns true when the editor is open.
func open() -> bool:
	var world := get_tree().current_scene
	if world == null:
		return false
	if not world.has_node(^"DialogueController"):
		return false
	var bootstrap := _ensure_bootstrap(world)
	if bootstrap == null:
		return false
	return bool(bootstrap.call("open_editor"))

## Close the live editor if open.
func close() -> bool:
	var world := get_tree().current_scene
	if world == null:
		return false
	var overlay := world.get_node_or_null("AuthorOverlay")
	if overlay != null and overlay.has_method("close_editor"):
		overlay.call("close_editor", true)
		return true
	var live := world.get_node_or_null("LiveStoryEditor")
	if live != null and live.has_method("close_editor"):
		return bool(live.call("close_editor"))
	return false

## Whether the live editor is currently editing.
func is_editing() -> bool:
	var world := get_tree().current_scene
	if world == null:
		return false
	var live := world.get_node_or_null("LiveStoryEditor")
	if live != null and live.has_method("is_editing"):
		return bool(live.call("is_editing"))
	var overlay := world.get_node_or_null("AuthorOverlay")
	if overlay != null and overlay.has_method("is_editing"):
		return bool(overlay.call("is_editing"))
	return false

## Install the story editor bootstrap into the world (once).
func _ensure_bootstrap(world: Node) -> Object:
	if world.has_node("StoryEditorBootstrap"):
		return world.get_node("StoryEditorBootstrap")
	var script := load(BOOTSTRAP) as GDScript
	if script == null:
		return null
	var node := script.new() as Node
	node.name = "StoryEditorBootstrap"
	world.add_child(node)
	_editor_installed = true
	return node


