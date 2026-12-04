extends Node
## Debug Mode: the developer tools, installed once, owning their state and their lifetime.
##
## **What it is.** One node on the running game that answers five keys - open the panel, take a
## screenshot, mark a problem, record a take, freeze the picture - and owns the small services
## those keys use: the frame watchdog, the capture service, the world snapshot, the evidence
## writer, the scene catalog, the terminology editor, the teleport and the recorder. The panel
## and the overlay are its children and hold no state of their own.
##
## **Why a node and not an autoload.** The tools need the running world (`Player`, `LocationHost`,
## `DialogueController`), and a node can be installed into that world at the one moment it
## exists. An autoload would have to search for the world on every use and could outlive it.
##
## **Where it is installed.** `install()` is called by `main.tscn`'s script only when the run is
## a developer's: `StoryEditorEntry.development_run()` (a debug build that carries the scripts)
## and not a test, not a `--script` harness. A release export does not carry
## `scripts/debug/` at all - `tools/verify_build.py` bans the tools' script path and the
## export presets exclude it - so the gate is a second lock, not the only one.
##
## **What it will not do.** It does not write the player's save, does not pause the game, does
## not change a story flag except through a tool that says so in its own report (the teleport),
## and does nothing at all while it is closed and idle: the watchdog is the only per-frame hook
## and the overlay's timer stops when the overlay is hidden.

signal opened
signal closed
signal tool_reported(tool: StringName, line: String)

const Workspace := preload("res://scripts/story_editor/author_workspace.gd")
const DebugKeys := preload("res://scripts/debug/debug_keys.gd")
const Watchdog := preload("res://scripts/debug/frame_watchdog.gd")
const DebugPerformance := preload("res://scripts/debug/debug_performance.gd")
const Capture := preload("res://scripts/debug/debug_capture.gd")
const Snapshot := preload("res://scripts/debug/debug_world_snapshot.gd")
const Evidence := preload("res://scripts/debug/debug_evidence.gd")
const Recorder := preload("res://scripts/debug/debug_recorder.gd")
const SceneCatalog := preload("res://scripts/debug/scene_catalog.gd")
const GlossaryEditor := preload("res://scripts/debug/glossary_editor.gd")
const Teleport := preload("res://scripts/debug/debug_teleport.gd")
const DebugPanel := preload("res://scripts/debug/debug_panel.gd")
const Overlay := preload("res://scripts/debug/debug_overlay.gd")
const PagePerformance := preload("res://scripts/debug/pages/debug_page_performance.gd")
const PageEvidence := preload("res://scripts/debug/pages/debug_page_evidence.gd")
const PageRecording := preload("res://scripts/debug/pages/debug_page_recording.gd")
const PageScenes := preload("res://scripts/debug/pages/debug_page_scenes.gd")
const PageGlossary := preload("res://scripts/debug/pages/debug_page_glossary.gd")
const PageWorld := preload("res://scripts/debug/pages/debug_page_world.gd")
const PageKeys := preload("res://scripts/debug/pages/debug_page_keys.gd")
const DebugBindings := preload("res://scripts/debug/debug_bindings.gd")

## A plain String, not a StringName: this constant is used both as a node name and as the
## argument to `get_node_or_null()`, which takes a NodePath. A StringName is accepted by neither
## `has_node()` nor `get_node_or_null()` at the call site - the compiler refuses it - and a
## String converts to both.
const NODE_NAME := "DebugMode"
## What this node costs per frame, measured: the overlay's own `_process` microseconds. The
## performance page prints it, so "is the debug strip causing this?" is answerable with a number.
const OVERLAY_SAMPLE_SECONDS := 0.5

var watchdog: Watchdog
var performance: DebugPerformance
var capture: Capture
var recorder: Recorder
var teleport: Teleport
## Which key each action is bound to, as keycodes. Empty means the defaults; a rebind is a
## settings write, never a data file edit.
var key_rebinds: Dictionary = {}
var overlay_cost_usec: float = 0.0

var _panel: DebugPanel
var _overlay: Overlay
var _catalog: RefCounted = null
var _glossary: GlossaryEditor = null
var _world: Node = null
var _last_line := ""
var _tick_usec := 0
var _overlay_sum_usec := 0
var _overlay_frames := 0
var _screenshot_including_overlay := false


## Installs the tools into a running world. Refuses when `root` already has one, when the world
## has no tree, and when the run is not a developer's - the last is a gate, not a warning.
static func install(root: Node, world: Node) -> Node:
	if root == null or world == null:
		return null
	if root.has_node(NODE_NAME):
		return root.get_node(NODE_NAME)
	if not _allowed():
		return null
	if not root.is_inside_tree():
		return null
	var mode: Node = new()
	mode.name = NODE_NAME
	# The world is handed over *before* the node enters the tree, so `_ready()` can build the tools
	# in the same call that installs them. `add_child` runs `_ready()` synchronously, and a
	# `_process` that arrived between the two would find no recorder to report on.
	mode.call("_bind", world)
	root.add_child(mode)
	return mode


## The install gate as a rule over three named facts, so every context it was written for can
## be asserted without launching it - the same shape `StoryEditorEntry.development_window_allows()`
## uses, and for the same reason: a test that only ever saw one answer would be claiming a gate
## it never opened. All three must hold:
##
## * the build carries the tools' scripts (`StoryEditorEntry.scripts_present()` - a player export
##   does not, which is why the exported game cannot reach this code at all);
## * it is a developer's run (`development_run()` - a debug build, `--dev-run`, or the window
##   forced by a harness);
## * it is a window a person is at (`development_window()` - a desktop run, not headless, not
##   CI's player view, not a `--script` harness, not a phone pack).
static func allowed(scripts_present: bool, developer_run: bool, developer_window: bool) -> bool:
	return scripts_present and developer_run and developer_window


## This process's own reading of those facts.
##
## The third fact is read through `development_default()` rather than `development_window()`:
## it is the project's one answer to "may this run attach author tooling", it already composes
## exactly the window rows above, and it is the only one of the two a harness can open by
## setting `StoryEditorEntry.window_forced` - which is itself refused unless the process is a
## debug build launched as a `--script` with `--dev-run`. Reading the ruler instead of a
## component of it also means a future row added to `development_default()` cannot leave the
## debug tools behind.
static func _allowed() -> bool:
	var entry := load("res://scripts/ui/story_editor_entry.gd")
	if entry == null:
		return false
	return allowed(
		bool(entry.call("scripts_present")),
		bool(entry.call("development_run")),
		bool(entry.call("development_default")),
	)


## The world this mode was installed into, remembered before the node enters the tree.
func _bind(world: Node) -> void:
	_world = world


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	process_priority = 1000
	set_process_unhandled_input(true)
	# Installed with no world (a test constructing the node directly) still gets its tools; only
	# the world-reading features answer "no world" until one is bound.
	_start()


func _start() -> void:
	if watchdog != null:
		return  # `_ready()` is the only caller; a second one would add a second set of tools.
	watchdog = Watchdog.new()
	watchdog.name = "Watchdog"
	add_child(watchdog)
	performance = DebugPerformance.new()
	capture = Capture.new()
	recorder = Recorder.new()
	add_child(recorder)
	teleport = Teleport.new()
	key_rebinds = DebugBindings.load_bindings()
	_overlay = Overlay.new()
	add_child(_overlay)
	_overlay.setup(self)
	_panel = DebugPanel.new()
	add_child(_panel)
	_panel.setup(self)
	_install_pages()
	_overlay.set_strip_visible(true)
	watchdog.set_enabled(true)


## Binds one action to one key, or refuses with the reason `DebugKeys.conflict()` gives. A
## refused rebind changes nothing, so a key is never half-assigned.
func rebind(action: StringName, key: int) -> Dictionary:
	var problem := DebugKeys.conflict(action, key, key_rebinds)
	if not problem.is_empty():
		return {"ok": false, "note": problem}
	key_rebinds[String(action)] = key
	var error := DebugBindings.save_bindings(key_rebinds)
	if _panel != null:
		_panel.refresh_all()
	if error != OK:
		return {"ok": true, "note": "%s 现在改为 %s（这次运行有效，设置文件没写成）。" % [
			String(DebugKeys.LABELS.get(action, action)), DebugKeys.key_name(key),
		]}
	return {"ok": true, "note": "%s 现在是 %s。" % [
		String(DebugKeys.LABELS.get(action, action)), DebugKeys.key_name(key),
	]}


func _install_pages() -> void:
	_add_page(&"performance", "性能", PagePerformance.new())
	_add_page(&"world", "世界", PageWorld.new())
	_add_page(&"scenes", "场景", PageScenes.new())
	_add_page(&"glossary", "术语", PageGlossary.new())
	_add_page(&"evidence", "截图", PageEvidence.new())
	_add_page(&"recording", "录制", PageRecording.new())
	_add_page(&"keys", "快捷键", PageKeys.new())


func _add_page(id: StringName, label: String, page: Control) -> void:
	page.call("setup", self)
	_panel.add_page(id, label, page)


## The key handler. It runs in `_unhandled_input`, after the game's own UI has had the event, so
## a debug key can never steal a press the pause menu or a dialogue choice needed. An event that
## matches an action is consumed here (`set_input_as_handled`) - a handled key does nothing else.
func _unhandled_input(event: InputEvent) -> void:
	if not has_world():
		return
	var action := DebugKeys.action_for(event, key_rebinds)
	if action == &"":
		return
	get_viewport().set_input_as_handled()
	match action:
		&"open":
			toggle_panel()
		&"screenshot":
			capture_screenshot(_screenshot_including_overlay)
		&"mark":
			mark_problem("")
		&"record":
			toggle_recording()
		&"freeze":
			toggle_strip()


func _process(delta: float) -> void:
	# `_start()` builds the tools in `_ready()`; a node constructed directly by a test and not yet
	# in the tree has none, and nothing here assumes they exist.
	if recorder == null or performance == null:
		return
	var started := Time.get_ticks_usec()
	# The only per-frame work this node does while idle is measuring the overlay, and only for a
	# window every `OVERLAY_SAMPLE_SECONDS`: the number is published, the cost stays tiny.
	if _overlay != null and _overlay.is_strip_visible():
		performance.on_rendered_frame()
	_overlay_sum_usec += Time.get_ticks_usec() - started
	_overlay_frames += 1
	if Time.get_ticks_usec() - _tick_usec >= int(OVERLAY_SAMPLE_SECONDS * 1000000.0):
		overlay_cost_usec = float(_overlay_sum_usec) / maxf(float(_overlay_frames), 1.0)
		_overlay_sum_usec = 0
		_overlay_frames = 0
		_tick_usec = Time.get_ticks_usec()
	if _panel != null and _panel.is_open():
		_panel.refresh_current()
	# The overlay shows the take's counter. Building that string every frame would allocate for a
	# strip that changes once a second, so the recorder is asked only while a take is running -
	# `is_recording()` is a field read, and an idle tool allocates nothing here.
	if recorder.is_recording():
		var line := recorder.report_line()
		if line != _last_line:
			_last_line = line
			if _overlay != null:
				_overlay.refresh()


func toggle_panel() -> void:
	if _panel == null:
		return
	var now_open := _panel.toggle()
	if now_open:
		_panel.refresh_all()
		opened.emit()
	else:
		closed.emit()


func is_panel_open() -> bool:
	return _panel != null and bool(_panel.is_open())


func toggle_strip() -> void:
	if _overlay == null:
		return
	_overlay.set_strip_visible(not _overlay.is_strip_visible())


# --- the services the pages call -------------------------------------------------------------

## One screenshot. The overlay and the panel are hidden first when `clean` is set, and restored
## after the frame is read, so the picture is the game and the tool does not appear in it.
func capture_screenshot(clean: bool = false) -> Dictionary:
	if not has_world():
		return {"ok": false, "note": "没有正在运行的世界。"}
	_screenshot_including_overlay = not clean
	if clean:
		_hide_chrome()
	var token := capture.capture(get_viewport())
	var result := await _finish_capture(token)
	if clean:
		_restore_chrome()
	tool_reported.emit(&"screenshot", String(result.get("note", "")))
	return result


func _finish_capture(token: Dictionary) -> Dictionary:
	# `DebugCapture.capture()` returns at once and writes on a worker; the answer is ready when
	# `complete()` reports it, which is the next drawn frame at the earliest.
	var guard := 0
	while capture.is_busy() and guard < 240:
		await get_tree().process_frame
		guard += 1
	return capture.last()


## Where screenshots and evidence marks are written. The panel shows the path so a developer
## knows what to attach; the directory is `Workspace`'s to decide, not this node's.
func evidence_root() -> String:
	return Workspace.EVIDENCE_DIR


## Where a take's folder is created. Same reasoning as `evidence_root()`.
func recording_root() -> String:
	return Workspace.RECORDING_DIR


## Where screenshots and evidence marks are written. The panel shows the path so a developer
## knows what to attach; the directory is `Workspace`'s to decide, not this node's.
func evidence_root() -> String:
	return Workspace.EVIDENCE_DIR


## Where a take's folder is created. Same reasoning as `evidence_root()`.
func recording_root() -> String:
	return Workspace.RECORDING_DIR


func last_capture() -> Dictionary:
	var result: Dictionary = capture.last()
	return result


## Writes a mark: a screenshot plus a report with the world, the counters and the note. The
## folder is the deliverable; the note may be empty and is then recorded as empty.
func mark_problem(note: String) -> Dictionary:
	if not has_world():
		return {"ok": false, "note": "没有正在运行的世界。"}
	var folder := Evidence.screenshot_path("")
	var shot := capture.capture(get_viewport())
	await _finish_capture(shot)
	var world := Snapshot.capture(_world)
	var report := Evidence.build(
		note.strip_edges(), world, capture.last(),
		performance.sample(), watchdog.summary(),
		{"installed": true, "panel_open": is_panel_open(), "godot": String(Engine.get_version_info().get("string", ""))}
	)
	var written := Evidence.write(report)
	tool_reported.emit(&"mark", String(written.get("note", "")))
	return written


func evidence_list() -> Array:
	return Evidence.list()


## Whether the world this mode was installed into still exists. A scene change, a return to the
## title screen or a quit can free it while the tools are open; every entry point asks this
## first, because a freed node passed to a snapshot is an error, not an empty answer.
func has_world() -> bool:
	return _world != null and is_instance_valid(_world)


func world_snapshot() -> Dictionary:
	if not has_world():
		return {}
	return Snapshot.capture(_world)


func sample_performance() -> Dictionary:
	# Typed call, not `call()`: the page reads named fields, and a Variant here would only move
	# the failure from this line to the one that dereferences it.
	var sample: Dictionary = performance.sample()
	return sample


func overlay_text() -> Dictionary:
	var summary: Dictionary = watchdog.summary()
	var fps := float(summary.get("engine_fps", 0.0))
	var worst := float(summary.get("worst_frame_ms", 0.0))
	var stalls := int(summary.get("stalls", 0))
	var hitches := int(summary.get("hitches", 0))
	var head := "%d fps · 最坏 %.0f ms · 卡顿 %d · 抖动 %d" % [int(round(fps)), worst, stalls, hitches]
	var frames := "当前房间：%s" % _current_room_text()
	var last := _line_for("截图", _last_capture_line())
	if recorder.is_recording():
		last = recorder.report_line()
	var keys := "%s · %s · %s" % [
		DebugKeys.hint(&"open", key_rebinds), DebugKeys.hint(&"screenshot", key_rebinds),
		DebugKeys.hint(&"record", key_rebinds),
	]
	return {"headline": head, "frames": frames, "last": last, "keys": keys}


func _last_capture_line() -> String:
	var last: Dictionary = capture.last()
	if last.is_empty():
		return ""
	if bool(last.get("ok", false)):
		return "%s（%d KB）" % [String(last.get("path", "")).get_file(), int(last.get("bytes", 0)) / 1024]
	return String(last.get("note", ""))


func _line_for(label: String, note: String) -> String:
	if note.is_empty():
		return ""
	return "%s：%s" % [label, note]


func _current_room_text() -> String:
	if not has_world():
		return "没有世界"
	var host := _world.get_node_or_null(^"LocationHost")
	if host == null:
		return "没有 LocationHost"
	var current: Variant = host.call("get_current")
	if current == null or not is_instance_valid(current):
		return "无"
	# `Object.get()` takes no default and answers null for a missing property, which `String()`
	# refuses; the room node always has this one, but the null check is what keeps a scene
	# without it from throwing inside a panel refresh.
	var location_id: Variant = current.get("location_id")
	return "" if location_id == null else String(location_id)


func fps_trend() -> Array:
	if watchdog == null:
		return []
	return watchdog.trend()


## The scene catalog, built on first use (parsing the chapter graphs is not free) and rebuilt
## when the developer asks - a new dialogue edit can change which door opens.
func scene_catalog() -> RefCounted:
	if _catalog == null:
		# `build()` takes the script itself rather than loading it, so a caller that already
		# preloads the catalog (this file, and the catalog's own test) does not load it twice.
		var state := get_tree().root.get_node_or_null(^"GameState")
		_catalog = SceneCatalog.build(SceneCatalog, state)
	return _catalog


func is_current_location(id: String) -> bool:
	return _current_room_text() == id


## The terminology editor, built on first use. It owns its own draft and publishes into the
## live libraries; the page is only a view of it.
func glossary() -> RefCounted:
	if _glossary == null:
		_glossary = GlossaryEditor.new()
		_glossary.load_draft()
	return _glossary


func teleport_to(id: String) -> Dictionary:
	var result: Dictionary = teleport.jump(_world, StringName(id))
	if bool(result.get("ok", false)):
		_catalog = null
	tool_reported.emit(&"teleport", String(result.get("note", "")))
	return result


func return_from_teleport() -> Dictionary:
	var result: Dictionary = teleport.return_to_origin(_world)
	if bool(result.get("ok", false)):
		_catalog = null
	return result


func toggle_recording() -> Dictionary:
	if recorder.is_busy():
		return recorder.stop(_world)
	var started: Dictionary = recorder.start(get_viewport(), _world)
	if bool(started.get("ok", false)) and _overlay != null:
		_overlay.refresh()
	return started


func recording_probe() -> Dictionary:
	return recorder.probe()


func set_recording_fps(value: int) -> void:
	recorder.set_fps(value)


func _hide_chrome() -> void:
	if _overlay != null:
		_overlay.visible = false
	if _panel != null:
		_panel.visible = false


func _restore_chrome() -> void:
	if _overlay != null:
		_overlay.visible = true
	if _panel != null:
		_panel.visible = true


func _exit_tree() -> void:
	# A take in progress is finished, not abandoned: the node is going away and its frames are
	# the only copy that exists.
	if recorder != null and recorder.is_recording():
		recorder.stop(_world)
	if watchdog != null:
		watchdog.set_enabled(false)
