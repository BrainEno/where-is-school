extends Node
## The installed owner of Developer Debug Mode: it holds the panel and the in-game
## information strip as its children, so one `F10` install or the panel's shutdown
## button takes the whole mode down with no node left behind. It never processes per
## frame and never touches game state - every read is on demand, every write goes to
## `user://debug_evidence/` or an author data file through its own module (Phase C+).

const PanelScript := preload("res://scripts/debug/debug_panel.gd")
const OverlayScript := preload("res://scripts/debug/debug_overlay.gd")
const EvidenceScript := preload("res://scripts/debug/debug_evidence.gd")
const PerfScript := preload("res://scripts/debug/debug_perf.gd")
const InspectorScript := preload("res://scripts/debug/debug_inspector.gd")
const GlossaryScript := preload("res://scripts/debug/debug_glossary.gd")
const NavigatorScript := preload("res://scripts/debug/debug_navigator.gd")
const RecorderScript := preload("res://scripts/debug/debug_recorder.gd")
const StateScript := preload("res://scripts/debug/debug_state.gd")
const NarrativeDebugScript := preload("res://scripts/debug/debug_narrative.gd")
const StoryWorkbenchScript := preload("res://scripts/debug/debug_story_workbench.gd")
const MinimapScript := preload("res://scripts/debug/debug_minimap.gd")
const Entry := preload("res://scripts/ui/debug_entry.gd")

var _panel: CanvasLayer
var _overlay: CanvasLayer
var _evidence: Node
var _perf: CanvasLayer
var _inspector: InspectorScript
var _glossary: GlossaryScript
var _navigator: NavigatorScript
var _recorder: RecorderScript
var _state: StateScript
var _narrative_debug: NarrativeDebugScript
var _story_workbench: StoryWorkbenchScript
var _minimap: CanvasLayer
var _toast_layer: CanvasLayer
var _toast: Label
var _toast_timer: Timer
## The last text a right-click assembled - a test's handle on the copy path, and the
## honest record of what went to the clipboard (which a headless run has none of).
var last_copied_text := ""
## What actually happened to the clipboard write: "written", or an explicit skip.
## A headless run has no clipboard and says so instead of claiming success.
var clipboard_status := ""


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	_overlay = OverlayScript.new()
	add_child(_overlay)
	_perf = PerfScript.new()
	add_child(_perf)
	_evidence = EvidenceScript.new()
	add_child(_evidence)
	_inspector = InspectorScript.new()
	add_child(_inspector)
	_glossary = GlossaryScript.new()
	add_child(_glossary)
	_navigator = NavigatorScript.new()
	add_child(_navigator)
	_recorder = RecorderScript.new()
	add_child(_recorder)
	_state = StateScript.new()
	add_child(_state)
	_narrative_debug = NarrativeDebugScript.new()
	add_child(_narrative_debug)
	_story_workbench = StoryWorkbenchScript.new()
	_story_workbench.set_glossary_overlay_provider(func() -> RefCounted:
		return _glossary.call("get_overlay") if is_instance_valid(_glossary) else null
	)
	add_child(_story_workbench)
	_narrative_debug.open_in_workbench_requested.connect(_on_open_in_workbench)
	_narrative_debug.node_selected.connect(_on_graph_node_selected)
	_narrative_debug.resolve_conflict_requested.connect(_on_resolve_conflict_requested)
	_minimap = MinimapScript.new()
	_minimap.connect("inspect_node_requested", func(node: Node) -> void:
		if is_instance_valid(_inspector):
			_inspector.call("focus_node", node)
	)
	add_child(_minimap)
	_build_toast()
	_recorder.progressed.connect(_on_recording_progress)
	_panel = PanelScript.new()
	_panel.shutdown_requested.connect(_shutdown)
	_panel.overlay_toggled.connect(func(shown: bool) -> void: _overlay.visible = shown)
	_panel.perf_toggled.connect(func(shown: bool) -> void: _perf.call("set_shown", shown))
	_panel.screenshot_requested.connect(_take_screenshot)
	_panel.mark_requested.connect(_mark_issue)
	_panel.inspector_requested.connect(func() -> void: _inspector.call("set_shown", true))
	_panel.glossary_requested.connect(func() -> void: _glossary.call("set_shown", true))
	_panel.navigator_requested.connect(func() -> void: _navigator.call("set_shown", true))
	_panel.state_requested.connect(func() -> void: _state.call("set_shown", true))
	_panel.narrative_debugger_requested.connect(func() -> void: _narrative_debug.call("set_shown", true))
	_panel.story_workbench_requested.connect(func() -> void: _story_workbench.call("set_shown", true))
	_panel.minimap_toggled.connect(func(shown: bool) -> void: _minimap.call("set_shown", shown))
	_panel.recording_toggled.connect(_on_recording_toggled)
	add_child(_panel)
	# The mode opens with the schematic on - the map is the first thing this panel is
	# asked to show (only after the child is in the tree, so its switches exist).
	_panel.call("set_minimap_shown", true)


func _on_open_in_workbench(chapter: String, conv_id: String, node_id: String) -> void:
	if not is_instance_valid(_story_workbench):
		return
	_story_workbench.call("set_shown", true)
	_story_workbench.call("select_address", chapter, conv_id, node_id)


func _on_graph_node_selected(chapter: String, conv_id: String, node_id: String) -> void:
	if not is_instance_valid(_story_workbench):
		return
	_story_workbench.call("select_address", chapter, conv_id, node_id)


func _on_resolve_conflict_requested() -> void:
	if not is_instance_valid(_story_workbench):
		return
	_story_workbench.call("set_shown", true)
	_story_workbench.call("open_conflict_recovery")


## Whether the location schematic is on screen, and how many points it would draw -
## the minimap's own read-only handles, forwarded so tests do not reach into it.
func is_minimap_visible() -> bool:
	return bool(_minimap.get("visible"))


func minimap_point_count() -> int:
	return int(_minimap.call("point_count"))


func minimap_coords_text() -> String:
	return String(_minimap.call("coords_text"))


## One right-click in debug mode: assemble the facts an agent needs to reproduce a
## stuck or vanished player, show them on the toast, put them on the clipboard, and
## hand the same text back (a test asserts on it; a headless run has no clipboard to
## set, so that write is skipped there rather than faked). Every value comes from
## `_collect_scene_meta()` - the same honest sources the issue mark writes.
func copy_debug_info() -> String:
	var meta := _collect_scene_meta()
	var position: Array = meta.get("player_position", [])
	var player_text := "unavailable"
	if position.size() == 3:
		player_text = "(x=%s, y=%s, z=%s)" % [str(position[0]), str(position[1]), str(position[2])]
	var dialogue: Dictionary = meta.get("dialogue", {})
	var text := (
		"[where-is-school] scene=%s location=%s player=%s node=%s focused=%s fps=%s"
		% [
			String(meta.get("scene", "unavailable")),
			String(meta.get("room", "unavailable")),
			player_text,
			String(dialogue.get("node_id", "-")),
			String(meta.get("focused_interactable", "-")),
			str(meta.get("fps", "-")),
		]
	)
	last_copied_text = text
	if DisplayServer.get_name() == "headless":
		clipboard_status = "skipped: headless has no clipboard"
	else:
		DisplayServer.clipboard_set(text)
		clipboard_status = "written"
	_show_toast(text)
	print("DebugMode: copied - ", text)
	return text


## The toast: top-center under (or below) the schematic, one line of the copied
## facts, gone after a few seconds. Built once with the mode, freed with it.
func _build_toast() -> void:
	_toast_layer = CanvasLayer.new()
	_toast_layer.name = "DebugCopyToast"
	_toast_layer.layer = 50
	_toast_layer.visible = false
	add_child(_toast_layer)
	_toast = Label.new()
	_toast.name = "ToastText"
	_toast.anchor_left = 0.5
	_toast.anchor_right = 0.5
	_toast.anchor_top = 0.0
	_toast.anchor_bottom = 0.0
	_toast.offset_left = -330.0
	_toast.offset_right = 330.0
	_toast.offset_top = 8.0
	_toast.offset_bottom = 78.0
	_toast.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_toast.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_toast.add_theme_color_override(&"font_color", Palette.DEBUG_STRIP)
	_toast.add_theme_color_override(&"font_shadow_color", Color(0, 0, 0, 0.85))
	_toast.add_theme_constant_override(&"shadow_offset_x", 1)
	_toast.add_theme_constant_override(&"shadow_offset_y", 1)
	_toast_layer.add_child(_toast)
	_toast_timer = Timer.new()
	_toast_timer.name = "ToastTimer"
	_toast_timer.one_shot = true
	_toast_timer.wait_time = 4.0
	add_child(_toast_timer)
	_toast_timer.timeout.connect(func() -> void: _toast_layer.visible = false)


func _show_toast(text: String) -> void:
	var top := 8.0
	if is_minimap_visible():
		var box := _minimap.get_node_or_null(^"MapBox") as Control
		if box != null:
			top = box.get_global_rect().end.y + 8.0
	# Top-center, one column wide: the minimap's own half-width keeps the toast off
	# the panel (right) and the strip (left) at every resolution the box clears them.
	var half := float(_minimap.call("toast_half_width"))
	_toast.offset_left = -half
	_toast.offset_right = half
	_toast.offset_top = top
	_toast.offset_bottom = top + 110.0
	_toast.text = text
	_toast_layer.visible = true
	_toast_timer.start()


## A fresh right mouse press over the game (not over a debug panel, which eats its
## own clicks): show and copy the place and coordinates. Only while the mode is
## installed - this node is the mode.
func _unhandled_input(event: InputEvent) -> void:
	var button := event as InputEventMouseButton
	if button == null or not button.pressed or button.button_index != MOUSE_BUTTON_RIGHT:
		return
	get_viewport().set_input_as_handled()
	copy_debug_info()


## The performance strip (F6): shown means sampling, hidden means neither the timer
## nor the per-frame bookkeeping runs.
func toggle_perf() -> void:
	_perf.call("toggle")
	_panel.call("sync_perf_switch", bool(_perf.get("visible")))


func is_perf_visible() -> bool:
	return bool(_perf.get("visible"))


## A phase key the panel does not handle itself (F12 screenshot, F7 mark, ...).
## Returns true when the press was taken. The phase keys act only while the mode is
## installed - F10 is the door - and every write lands in `user://debug_evidence/`.
func handle_hotkey(action: StringName) -> bool:
	match action:
		&"screenshot":
			_take_screenshot()
			return true
		&"mark":
			_mark_issue()
			return true
		&"perf":
			toggle_perf()
			return true
		&"record":
			_toggle_recording()
			return true
	return false


## Start/stop the recorder. One switch, one key (F5), one honest status line -
## including the refusal when there is no frame to write.
func _toggle_recording() -> void:
	if _recorder.is_recording():
		var result: Dictionary = _recorder.call("stop")
		if bool(result.get("ok", false)):
			_panel.call(
				"set_recording_status",
				"已保存：%s（%d 帧）" % [String(result.get("path", "")), int(result.get("frames", 0))]
			)
		else:
			_panel.call("set_recording_status", String(result.get("error", "录制失败。")))
	else:
		var evidence_dir: String = _evidence.call("session_dir")
		var path := evidence_dir.path_join("recording_%d.avi" % Time.get_ticks_msec())
		var started: Dictionary = _recorder.call(
			"start", path, _evidence, _overlay, bool(_panel.call("wants_overlay_in_shot"))
		)
		if bool(started.get("ok", false)):
			_panel.call("set_recording_status", _recorder.call("status_text"))
		else:
			_panel.call("set_recording_status", String(started.get("error", "无法开始录制。")))
	_panel.call("sync_recording_switch", _recorder.is_recording())


func _on_recording_toggled(shown: bool) -> void:
	if shown != _recorder.is_recording():
		_toggle_recording()


func _on_recording_progress(_frames: int, _seconds: float) -> void:
	if _recorder.is_recording():
		_panel.call("set_recording_status", _recorder.call("status_text"))


func _take_screenshot() -> void:
	var image: Image = _evidence.call(
		"capture_frame", bool(_panel.call("wants_overlay_in_shot")), _overlay
	)
	var path: String = _evidence.call("save_frame", image, "shot")
	_panel.call(
		"show_result",
		path if not String(path).is_empty() else "截图失败：这一帧没有画面"
	)


func _mark_issue() -> void:
	var image: Image = _evidence.call(
		"capture_frame", bool(_panel.call("wants_overlay_in_shot")), _overlay
	)
	var meta := _collect_scene_meta()
	var dir: String = _evidence.call(
		"mark_issue", image, meta, String(_panel.call("issue_description"))
	)
	_panel.call(
		"show_result",
		("已标记：%s" % dir) if not String(dir).is_empty() else "标记失败：这一帧没有画面"
	)


## The facts an issue report carries, read from the nodes that own them - never
## guessed, never a value the engine cannot provide. `null` where the game has no such
## fact (no active conversation has no chapter) rather than a plausible fiction.
func _collect_scene_meta() -> Dictionary:
	var tree := get_tree()
	var scene := tree.current_scene if tree != null else null
	var meta: Dictionary = {}
	var sources: Dictionary = {}
	var missing: Array[String] = []

	if scene != null:
		meta["scene"] = String(scene.name)
		sources["scene"] = "SceneTree.current_scene.name"
	else:
		missing.append("scene")
	meta["fps"] = Engine.get_frames_per_second()
	sources["fps"] = "Engine.get_frames_per_second()"

	if scene != null:
		var host := scene.get_node_or_null(^"LocationHost")
		if host != null and host.has_method("get_current"):
			var location: Variant = host.call("get_current")
			if location != null and location.get("location_id") != null:
				var room_id := str(location.get("location_id"))
				if not room_id.is_empty():
					meta["room"] = room_id
					sources["room"] = "LocationHost.get_current().location_id"
				else:
					missing.append("room")
			else:
				missing.append("room")
		else:
			missing.append("room")

		var player := scene.get_node_or_null(^"Player")
		if player is Node3D:
			meta["player_position"] = _vec3((player as Node3D).global_position)
			sources["player_position"] = "Player.global_position"
		else:
			missing.append("player_position")

		var interaction := scene.get_node_or_null(^"Player/InteractionController")
		if interaction != null and interaction.has_method("get_current_target"):
			var target: Variant = interaction.call("get_current_target")
			meta["focused_interactable"] = str(target.get("interact_id")) if target != null else ""
			sources["focused_interactable"] = "Player/InteractionController.get_current_target()"
		else:
			missing.append("focused_interactable")

		var camera := scene.get_node_or_null(^"CameraRig/Camera3D")
		if camera is Node3D:
			meta["camera_position"] = _vec3((camera as Node3D).global_position)
			sources["camera_position"] = "CameraRig/Camera3D.global_position"
		else:
			missing.append("camera_position")

		var dialogue := scene.get_node_or_null(^"DialogueController")
		if dialogue != null:
			meta["dialogue"] = _dialogue_state(dialogue)
			sources["dialogue"] = "DialogueController.get_current_line()/is_busy()"
			var chapter: Variant = _active_chapter(dialogue)
			meta["chapter"] = chapter
			if chapter != null and not String(chapter).is_empty():
				sources["chapter"] = (
					"DialogueRuntime.get_active_conversation_id()/DialogueLibrary.get_graph()"
				)
			else:
				missing.append("chapter")
		else:
			missing.append("dialogue")
			missing.append("chapter")
	else:
		missing.append_array([
			"room", "player_position", "focused_interactable", "camera_position", "dialogue", "chapter"
		])

	var game_state := tree.root.get_node_or_null(^"GameState") if tree != null else null
	if game_state != null and game_state.has_method("get_snapshot"):
		var flags: Variant = game_state.call("get_snapshot")
		if flags is Dictionary:
			meta["state"] = flags
			sources["state"] = "GameState.get_snapshot()"
		else:
			missing.append("state")
	else:
		missing.append("state")

	meta["metadata_schema_version"] = 1
	meta["sources"] = sources
	meta["missing"] = missing
	meta["engine"] = {
		"version": String(Engine.get_version_info().get("string", "")),
		"debug_build": OS.is_debug_build(),
		"platform": OS.get_name(),
	}
	return meta


func _dialogue_state(dialogue: Node) -> Dictionary:
	var state := {"busy": false, "node_id": "", "speaker_id": "", "text": ""}
	if dialogue.has_method("is_busy"):
		state["busy"] = bool(dialogue.call("is_busy"))
	if not dialogue.has_method("get_current_line"):
		return state
	var line: Variant = dialogue.call("get_current_line")
	if line is Dictionary and not (line as Dictionary).is_empty():
		state["node_id"] = str((line as Dictionary).get("node_id", ""))
		state["speaker_id"] = str((line as Dictionary).get("speaker_id", ""))
		state["text"] = String((line as Dictionary).get("text", "")).left(160)
	return state


func _active_chapter(dialogue: Node) -> Variant:
	if not dialogue.has_method("get_runtime") or not dialogue.has_method("get_dialogue_library"):
		return null
	var runtime: Variant = dialogue.call("get_runtime")
	if runtime == null or not runtime.has_method("get_active_conversation_id"):
		return null
	var conversation: StringName = runtime.call("get_active_conversation_id")
	if conversation == &"":
		return null
	var library: Variant = dialogue.call("get_dialogue_library")
	if library == null or not library.has_method("get_graph"):
		return null
	var graph: Variant = library.call("get_graph", conversation)
	if graph == null:
		return null
	return str(graph.get("chapter"))


func _vec3(value: Vector3) -> Array:
	return [snappedf(value.x, 0.01), snappedf(value.y, 0.01), snappedf(value.z, 0.01)]


func show_panel() -> void:
	_panel.visible = true


func toggle_panel() -> void:
	_panel.visible = not _panel.visible


func is_panel_visible() -> bool:
	return _panel.visible


func is_overlay_visible() -> bool:
	return _overlay.visible


func _exit_tree() -> void:
	CheckResolver.clear_global_overrides()


## Called by `DebugEntry.shutdown()` before the node goes: stop the overlay's timer
## now rather than at queue_free time, so no tick lands between the shutdown button
## and the tree's own cleanup.
func prepare_shutdown() -> void:
	if is_instance_valid(_overlay):
		_overlay.visible = false
		_overlay.call("stop")
	if is_instance_valid(_perf):
		_perf.call("set_shown", false)
	if is_instance_valid(_inspector):
		_inspector.call("set_shown", false)
	if is_instance_valid(_glossary):
		_glossary.call("set_shown", false)
	if is_instance_valid(_navigator):
		_navigator.call("set_shown", false)
	if is_instance_valid(_state):
		_state.call("set_shown", false)
	if is_instance_valid(_narrative_debug):
		_narrative_debug.call("set_shown", false)
		CheckResolver.clear_global_overrides()
	if is_instance_valid(_story_workbench):
		_story_workbench.call("set_shown", false, true)
		_story_workbench.call("cleanup_hooks")
	if is_instance_valid(_minimap):
		_minimap.call("set_shown", false)
	if is_instance_valid(_toast_timer):
		_toast_timer.stop()
	if is_instance_valid(_toast_layer):
		_toast_layer.visible = false
	if is_instance_valid(_recorder) and _recorder.is_recording():
		# Finalize the open AVI so the file on disk is playable.
		_recorder.call("stop")
	if is_instance_valid(_panel):
		_panel.visible = false


## The panel's shutdown button comes from inside this node's own subtree; tearing the
## subtree down mid-dispatch would be the tree freeing itself, so the real work runs
## on the next deferred call, after the press has unwound.
func _shutdown() -> void:
	if (
		is_instance_valid(_story_workbench)
		and bool(_story_workbench.call("is_shown"))
		and bool(_story_workbench.call("has_unsaved_changes"))
	):
		_story_workbench.call("request_close", func() -> void: call_deferred("_shutdown_now"))
		return
	call_deferred("_shutdown_now")


func _shutdown_now() -> void:
	if not is_inside_tree() or get_tree() == null:
		return
	Entry.shutdown(get_tree().root)
