extends Node
## Installs the Developer Debug Mode beside a running world. `DebugModeEntry.reconcile()`
## instantiates this when the switch goes on, and removes it when the switch goes off.
##
## `DebugMode` is a `CanvasLayer` at the root window: it outlives location changes,
## draws overlays over whatever room is current, and owns every Debug Mode module
## (screenshot, recording, performance overlay, world inspector, glossary editor,
## scene navigator, evidence manager).

const DebugMode := preload("res://scripts/debug/debug_mode.gd")

var _mode: Node = null

func _ready() -> void:
	name = "DebugModeBootstrap"
	print("DebugMode: bootstrap ready; debug_allowed=%s" % [DebugModeEntry.debug_allowed()])
	get_tree().scene_changed.connect(_attach)
	_attach.call_deferred()

## True while this node owns a live DebugMode installation.
func has_mode() -> bool:
	return (
		is_instance_valid(_mode)
		and not _mode.is_queued_for_deletion()
		and _mode.get_parent() == get_tree().current_scene
	)

## Whether Debug Mode is open right now.
func is_active() -> bool:
	return has_mode() and bool(_mode.call("is_active"))

## Opens Debug Mode if it may be opened.
func open_debug_mode() -> bool:
	if not has_mode() or is_active():
		return false
	return bool(_mode.call("enter_debug_mode"))

## Hands the world back when the switch goes off. True when Debug Mode closed and this
## node may be freed; false while a module (e.g. a recording in progress) holds the
## release open.
func release_overlay() -> bool:
	if has_mode() and bool(_mode.call("is_active")) and not _mode.call("begin_release"):
		return false
	_free_mode()
	return true

## The switch came back on before a deferred release finished: drop the pending teardown.
func cancel_release() -> void:
	pass

func _free_mode() -> void:
	if not has_mode():
		return
	var mode_parent := _mode.get_parent()
	_mode.queue_free()
	if mode_parent != null:
		mode_parent.remove_child(_mode)
	_mode = null

## Called by DebugMode's own `closed` signal when a release waits on it.
func _on_mode_closed() -> void:
	_finish_release.call_deferred()

## The deferred half of a release: everything may go now.
func _finish_release() -> void:
	if not has_mode():
		return
	if not release_overlay():
		return
	var window := get_tree().root
	queue_free()
	window.remove_child(self)

## Attaches DebugMode to the current world scene when one exists.
func _attach() -> void:
	if not is_inside_tree():
		return
	var world := get_tree().current_scene
	if world == null:
		return
	if world.has_node(^"DebugMode"):
		return
	_mode = DebugMode.new()
	_mode.name = "DebugMode"
	world.add_child(_mode)
