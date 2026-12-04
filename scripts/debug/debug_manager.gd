extends Node
## The installed owner of Developer Debug Mode: it holds the panel and the in-game
## information strip as its children, so one `F10` install or the panel's shutdown
## button takes the whole mode down with no node left behind. It never processes per
## frame and never touches game state - every read is on demand, every write goes to
## `user://debug_evidence/` or an author data file through its own module (Phase C+).

const PanelScript := preload("res://scripts/debug/debug_panel.gd")
const OverlayScript := preload("res://scripts/debug/debug_overlay.gd")
const Entry := preload("res://scripts/ui/debug_entry.gd")

var _panel: CanvasLayer
var _overlay: CanvasLayer


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	_overlay = OverlayScript.new()
	add_child(_overlay)
	_panel = PanelScript.new()
	_panel.shutdown_requested.connect(_shutdown)
	_panel.overlay_toggled.connect(func(shown: bool) -> void: _overlay.visible = shown)
	add_child(_panel)


func show_panel() -> void:
	_panel.visible = true


func toggle_panel() -> void:
	_panel.visible = not _panel.visible


func is_panel_visible() -> bool:
	return _panel.visible


func is_overlay_visible() -> bool:
	return _overlay.visible


## Called by `DebugEntry.shutdown()` before the node goes: stop the overlay's timer
## now rather than at queue_free time, so no tick lands between the shutdown button
## and the tree's own cleanup.
func prepare_shutdown() -> void:
	if is_instance_valid(_overlay):
		_overlay.visible = false
		_overlay.call("stop")
	if is_instance_valid(_panel):
		_panel.visible = false


## The panel's shutdown button comes from inside this node's own subtree; tearing the
## subtree down mid-dispatch would be the tree freeing itself, so the real work runs
## on the next deferred call, after the press has unwound.
func _shutdown() -> void:
	call_deferred("_shutdown_now")


func _shutdown_now() -> void:
	if not is_inside_tree() or get_tree() == null:
		return
	Entry.shutdown(get_tree().root)
