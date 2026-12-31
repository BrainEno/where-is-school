@tool
extends EditorDebuggerPlugin
## Editor-only debugger bridge that listens for live narrative focus and repo-write
## messages from the running game (`wis_narrative:*`) and forwards them to the
## NarrativeEditorDock without opening any network port.

const CAPTURE_PREFIX := "wis_narrative"

var _dock: Control = null
var _reveal_callback: Callable = Callable()


func _init(dock: Control = null, reveal_callback: Callable = Callable()) -> void:
	_dock = dock
	_reveal_callback = reveal_callback


func _has_capture(capture: String) -> bool:
	return capture == CAPTURE_PREFIX


func _capture(message: String, data: Array, _session_id: int) -> bool:
	if _dock == null or not is_instance_valid(_dock):
		return false
	if message == CAPTURE_PREFIX + ":focus":
		if data.size() < 3:
			return true
		var kind := String(data[0])
		var chapter := String(data[1])
		var entry_id := String(data[2])
		var node_id := String(data[3]) if data.size() >= 4 else ""
		var reveal := bool(data[4]) if data.size() >= 5 else false
		_dock.call_deferred("on_live_focus_message", kind, chapter, entry_id, node_id, reveal)
		if reveal and _reveal_callback.is_valid():
			_reveal_callback.call_deferred()
		return true
	if message == CAPTURE_PREFIX + ":repo_updated":
		var chapters: Array = data[0] if data.size() >= 1 and data[0] is Array else []
		_dock.call_deferred("on_repo_updated", chapters)
		return true
	return false
