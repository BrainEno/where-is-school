extends Node
## Evidence for Developer Debug Mode (Phase C): screenshots and issue marks are written
## on demand under `user://debug_evidence/<session>/` - a developer folder, never a
## player's save, never the repository, never `data/`. This node has no `_process` and
## no timer: it runs only when a debug key asks it to, and it is freed with the rest
## of the mode.

const EVIDENCE_ROOT := "user://debug_evidence"
## Debug layers join one of these groups in their _ready(). HUD layers are optional in a
## picture; tool windows never are.
const HUD_GROUP := &"debug_hud"
const TOOL_GROUP := &"debug_tool"

var session_id: String = ""
var _issue_counter: int = 0
## The frame source, replaced by tests where there is no real window (headless has no
## drawable viewport), so the file and metadata paths are exercised without pretending
## a dummy renderer produced a picture. Empty = read the real root window.
var _frame_source: Callable = Callable()


func _ready() -> void:
	name = "DebugEvidence"
	session_id = "%s_%d" % [_stamp(), Time.get_ticks_msec()]
	DirAccess.make_dir_recursive_absolute(session_dir())
	_issue_counter = _count_existing_issues()


func session_dir() -> String:
	return EVIDENCE_ROOT.path_join(session_id)


## Tests swap the frame source; production never calls this.
func set_frame_source(source: Callable) -> void:
	_frame_source = source


## The current game frame at render resolution - the window's own viewport texture, so
## window size and content scaling are what the player sees. Debug UI is kept out of
## the picture by group, not by a hand-kept list: every tool window (panel, inspector,
## glossary, navigator) is always hidden for the one draw this reads, and the HUD
## (information strip, performance strip) only when `include_hud` is false. Only the
## visible controls of those layers are toggled - the layers themselves never change
## visibility, so their own `visibility_changed` handlers (which reset the inspector's
## label switch, for example) never run. The game keeps running throughout; nothing is
## paused and no animation breaks. Returns null when there is no frame.
func capture_frame(include_hud: bool) -> Image:
	var hidden := _hide_debug_controls(include_hud)
	if DisplayServer.get_name() != "headless":
		RenderingServer.force_draw(true)
	var image := _read_frame()
	for control in hidden:
		if is_instance_valid(control):
			control.visible = true
	return image


## Hides the visible direct Control children of every debug layer that must stay out of
## this picture and returns them, so the caller can restore exactly those.
func _hide_debug_controls(include_hud: bool) -> Array[Control]:
	var hidden: Array[Control] = []
	var tree := get_tree()
	if tree == null:
		return hidden
	var groups: Array[StringName] = [TOOL_GROUP]
	if not include_hud:
		groups.append(HUD_GROUP)
	for group_name in groups:
		for layer: Node in tree.get_nodes_in_group(group_name):
			for child in layer.get_children():
				var control := child as Control
				if control != null and control.visible:
					control.visible = false
					hidden.append(control)
	return hidden


func _read_frame() -> Image:
	if _frame_source.is_valid():
		var injected: Variant = _frame_source.call()
		if injected is Image:
			return injected
	if get_tree() == null:
		return null
	var window := get_tree().root
	if window == null:
		return null
	return window.get_texture().get_image()


## `prefix_YYYY-MM-DD_HH-MM-SS.png` inside the session folder. A name that already
## exists gets a numeric suffix; nothing is ever overwritten.
func save_frame(image: Image, prefix: String) -> String:
	if image == null or image.is_empty():
		return ""
	var dir := session_dir()
	DirAccess.make_dir_recursive_absolute(dir)
	var base := "%s_%s" % [prefix, _stamp()]
	var path := dir.path_join(base + ".png")
	var attempt := 2
	while FileAccess.file_exists(path):
		path = dir.path_join("%s_%d.png" % [base, attempt])
		attempt += 1
		if attempt > 500:
			push_error("DebugEvidence: no free name under %s" % dir)
			return ""
	if image.save_png(path) != OK:
		push_error("DebugEvidence: could not write %s" % path)
		return ""
	return path


## A structured evidence folder: `issue_NNN/shot.png` plus `issue_NNN/issue.json` with
## the scene facts and the description. Returns the folder, or "" when the shot could
## not be written - the JSON never claims a picture that is not there.
func mark_issue(image: Image, meta: Dictionary, description: String) -> String:
	if image == null or image.is_empty():
		push_error("DebugEvidence: no frame to mark")
		return ""
	_issue_counter += 1
	var dir := session_dir().path_join("issue_%03d" % _issue_counter)
	DirAccess.make_dir_recursive_absolute(dir)
	if image.save_png(dir.path_join("shot.png")) != OK:
		push_error("DebugEvidence: could not write %s/shot.png" % dir)
		return ""
	var payload := meta.duplicate(true)
	payload["issue"] = _issue_counter
	payload["session"] = session_id
	payload["saved_at"] = Time.get_datetime_string_from_system()
	payload["description"] = description
	payload["shot"] = "shot.png"
	var file := FileAccess.open(dir.path_join("issue.json"), FileAccess.WRITE)
	if file == null:
		push_error("DebugEvidence: could not write %s/issue.json" % dir)
		return dir
	file.store_string(JSON.stringify(payload, "\t"))
	file.close()
	return dir


func _stamp() -> String:
	return Time.get_datetime_string_from_system().replace("T", "_").replace(":", "-")


func _count_existing_issues() -> int:
	var highest := 0
	var dir := DirAccess.open(session_dir())
	if dir == null:
		return 0
	for child: String in dir.get_directories():
		if not child.begins_with("issue_"):
			continue
		var number := child.trim_prefix("issue_").to_int()
		highest = maxi(highest, number)
	return highest
