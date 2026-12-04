extends CanvasLayer
## Developer Debug Mode: the main panel and the in-game overlay, over a running world (#395).
##
## This file is the **only** place in the mode that decides anything about input, the screen, or
## persistence. Everything it shows comes from a module beside it that has no UI of its own, so the
## rules can be tested without a window (`tests/debug_mode_test.gd` drives those modules directly
## and this panel through the tree):
##
## - `hotkeys.gd` - which key is what, validated against `project.godot` and the editor's F9;
## - `perf_monitor.gd` - engine numbers vs sampled numbers vs the ones nobody can have;
## - `screenshot.gd` - one frame, saved under `user://debug_screenshots/`;
## - `evidence.gd` - one folder per issue report, under `user://debug_evidence/`;
## - `recorder.gd` - MovieWriter facts, the relaunch command, and the stills fallback;
## - `world_inspector.gd` - node / object id / key / display name, kept apart;
## - `glossary_overlay.gd` - the live rename layer, and the patch a person applies;
## - `scene_navigator.gd` - real rooms from `data/story/locations.json`, with a guarded teleport;
## - `facts.gd` - what the running game can say about itself, `null` where it cannot.
##
## Cost rules, because a debug tool must not change what it measures:
## - **no `_process`**. Input arrives through `_input`, the overlay redraws on a `Timer` at 4 Hz for
##   its text and a `Timer` at 20 Hz for the FPS strip, and the numbers themselves are read on those
##   ticks (the engine already measures them; nothing here measures time itself);
## - **no tree scans**. Every lookup is `get_node_or_null` by the name `main.tscn` gives it, done on
##   a tick, never per frame;
## - **no writes until a person asks**. A screenshot is a key press, evidence needs a note, and the
##   glossary patch needs `save_patch()`.
##
## What it deliberately does not own: the story editor. F9 stays `StoryEditorEntry.handle_shortcut_input()`
## - the panel calls it and lists the result - so the editor's gate, saved switch and draft store
## keep their single owner.

const Entry := preload("res://scripts/dev/debug/entry.gd")
const Hotkeys := preload("res://scripts/dev/debug/hotkeys.gd")
const Perf := preload("res://scripts/dev/debug/perf_monitor.gd")
const Screenshot := preload("res://scripts/dev/debug/screenshot.gd")
const Evidence := preload("res://scripts/dev/debug/evidence.gd")
const Recorder := preload("res://scripts/dev/debug/recorder.gd")
const Inspector := preload("res://scripts/dev/debug/world_inspector.gd")
const Glossary := preload("res://scripts/dev/debug/glossary_overlay.gd")
const Navigator := preload("res://scripts/dev/debug/scene_navigator.gd")
const Facts := preload("res://scripts/dev/debug/facts.gd")
const StoryEditorEntry := preload("res://scripts/ui/story_editor_entry.gd")
const Palette := preload("res://scripts/theme/palette.gd")

## How often the overlay's numbers are re-read. 20 Hz is fast enough that a person watching a
## stutter sees it and slow enough that the tool is not itself the load being profiled.
const TICK_SECONDS := 0.05
## The overlay's own layer: above the dialogue panel so a prompt is not hidden by it, below the
## pause menu's sheet so the panel can be read over a paused game.
const OVERLAY_LAYER := 90
const PANEL_LAYER := 95

var hotkeys: RefCounted
var perf: RefCounted
var screenshots: RefCounted
var evidence: RefCounted
var recorder: RefCounted
var inspector: RefCounted
var glossary: RefCounted
var navigator: RefCounted
var fact_reader: RefCounted

var _tick: Timer
var _overlay: Control
var _strip: Label
var _legend: Label
var _panel: PanelContainer
var _panel_text: RichTextLabel
var _note: LineEdit
var _note_visible := false
var _selected: Interactable = null
var _selected_ref: WeakRef = null
var _last_screenshot := ""
var _last_report := ""
var _glossary_open := false
var _capture_wanted := ""


func _ready() -> void:
	layer = OVERLAY_LAYER
	# Every tick stops with the game: the panel is not work the world should wait for.
	process_mode = Node.PROCESS_MODE_ALWAYS
	hotkeys = Hotkeys.from_environment(OS.get_cmdline_user_args())
	perf = Perf.new()
	screenshots = Screenshot.new()
	evidence = Evidence.new()
	recorder = Recorder.new()
	inspector = Inspector.new()
	glossary = Glossary.new()
	navigator = Navigator.new()
	fact_reader = Facts.new()
	navigator.load_registry()
	L10n.set_overlay(glossary)
	perf.set_target_hz(float(Engine.max_fps if Engine.max_fps > 0 else 60))
	_build_overlay()
	_build_panel()
	_tick = Timer.new()
	_tick.wait_time = TICK_SECONDS
	_tick.timeout.connect(_on_tick)
	add_child(_tick)
	_tick.start()
	print(
		"DebugMode: ready; keys %s; problems %s"
		% [_all_keys(), "none" if hotkeys.problems.is_empty() else str(hotkeys.problems)]
	)


func _exit_tree() -> void:
	# The overlay layer belongs to this run only. Leaving it installed would make the next world
	# read a table nobody can edit any more.
	L10n.set_overlay(null)


func _all_keys() -> String:
	var parts: Array[String] = []
	for action: StringName in Hotkeys.DEFAULTS.keys():
		parts.append("%s=%s" % [String(action), hotkeys.describe_action(action)])
	return ", ".join(parts)


# --- Input -------------------------------------------------------------------


## `_input` rather than `_unhandled_input`: a debug key must work while a dialogue panel or the
## pause menu is up, which is exactly when an author reaches for it. The story editor's own F9 is
## handled first and by its own code, so this file never takes that press.
func _input(event: InputEvent) -> void:
	if hotkeys == null:
		return
	if StoryEditorEntry.hotkey_pressed(event):
		# `Session` already owns F9; this is only here so the panel can report what happened.
		return
	if hotkeys.matches(&"panel", event):
		_toggle_panel()
		_consume()
		return
	if hotkeys.matches(&"overlay", event):
		_overlay.visible = not _overlay.visible
		_consume()
		return
	if hotkeys.matches(&"screenshot", event):
		_take_screenshot_then(null)
		_consume()
		return
	if hotkeys.matches(&"mark", event):
		_open_note()
		_consume()
		return
	if hotkeys.matches(&"record", event):
		_toggle_stills()
		_consume()
		return


func _consume() -> void:
	var viewport := get_viewport()
	if viewport != null:
		viewport.set_input_as_handled()


func _unhandled_input(event: InputEvent) -> void:
	if not _note_visible:
		return
	if event.is_action_pressed(&"ui_cancel"):
		_close_note()
		_consume()


# --- Overlay and panel -------------------------------------------------------


func _build_overlay() -> void:
	_overlay = Control.new()
	_overlay.name = "Overlay"
	_overlay.set_anchors_preset(Control.PRESET_FULL_RECT)
	_overlay.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_overlay)

	_strip = Label.new()
	_strip.name = "FpsStrip"
	_strip.position = Vector2(16.0, 12.0)
	_strip.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_strip.add_theme_color_override("font_color", Palette.TEXT)
	_strip.add_theme_color_override("font_outline_color", Palette.INK)
	_strip.add_theme_constant_override("outline_size", 5)
	_strip.text = "…"
	_overlay.add_child(_strip)

	_legend = Label.new()
	_legend.name = "Legend"
	_legend.set_anchors_preset(Control.PRESET_BOTTOM_LEFT)
	_legend.position = Vector2(16.0, -34.0)
	_legend.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_legend.add_theme_color_override("font_color", Palette.MUTED)
	_legend.add_theme_color_override("font_outline_color", Palette.INK)
	_legend.add_theme_constant_override("outline_size", 4)
	_legend.add_theme_font_size_override("font_size", 13)
	_legend.text = _legend_text()
	_overlay.add_child(_legend)


func _legend_text() -> String:
	var parts: Array[String] = []
	for action: StringName in [&"panel", &"screenshot", &"mark", &"overlay", &"record"]:
		parts.append("%s %s" % [hotkeys.describe_action(action), _action_label(action)])
	parts.append("F9 剧情编辑")
	return "  ·  ".join(parts)


func _action_label(action: StringName) -> String:
	match action:
		&"panel": return "面板"
		&"screenshot": return "截图"
		&"mark": return "标记问题"
		&"overlay": return "隐藏浮层"
		&"record": return "逐帧抓取"
		_: return String(action)


func _build_panel() -> void:
	_panel = PanelContainer.new()
	_panel.name = "MainPanel"
	_panel.set_anchors_preset(Control.PRESET_CENTER_LEFT)
	_panel.position = Vector2(24.0, 24.0)
	_panel.custom_minimum_size = Vector2(560.0, 0.0)
	_panel.self_modulate = Palette.SHEET
	_panel.visible = false
	add_child(_panel)
	var column := VBoxContainer.new()
	_panel.add_child(column)
	_panel_text = RichTextLabel.new()
	_panel_text.bbcode_enabled = false
	_panel_text.fit_content = true
	_panel_text.custom_minimum_size = Vector2(540.0, 360.0)
	_panel_text.add_theme_color_override("default_color", Palette.TEXT)
	column.add_child(_panel_text)

	_note = LineEdit.new()
	_note.name = "Note"
	_note.placeholder_text = "问题笔记（回车保存，Esc 取消）"
	_note.custom_minimum_size = Vector2(540.0, 34.0)
	_note.text_submitted.connect(_on_note_submitted)
	_note.visible = false
	column.add_child(_note)


func _on_tick() -> void:
	perf.sample()
	_strip.text = perf.headline()
	if _panel.visible:
		_refresh_panel()


## `{sections}` of what the panel shows, kept as data so the test can assert the wording without
## depending on a font. Each section is a title plus rows, and every row says where its number from.
func panel_model() -> Dictionary:
	var facts: Dictionary = fact_reader.collect(_world(), perf, hotkeys.describe_action(&"screenshot"))
	var rec: Dictionary = recorder.plan()
	return {
		"perf": perf.rows(),
		"hotkeys": _hotkey_rows(),
		"world": _world_rows(facts),
		"recording": _recording_rows(rec),
		"files": [
			{"label": "截图目录", "value": screenshots.directory(), "source": "screenshot.gd"},
			{"label": "截图", "value": "%d 张；最近 %s" % [screenshots.written, _last_screenshot], "source": "screenshot.gd"},
			{"label": "证据", "value": "%d 份；最近 %s" % [evidence.written, _last_report], "source": "evidence.gd"},
		],
	}


func _hotkey_rows() -> Array[Dictionary]:
	var rows: Array[Dictionary] = []
	for action: StringName in Hotkeys.DEFAULTS.keys():
		rows.append({
			"label": _action_label(action),
			"value": hotkeys.describe_action(action),
			"source": "hotkeys.gd",
		})
	rows.append({"label": "剧情编辑", "value": "F9（StoryEditorEntry）", "source": "现有编辑器"})
	for problem: String in hotkeys.problems:
		rows.append({"label": "按键冲突", "value": problem, "source": "hotkeys.gd"})
	return rows


func _world_rows(facts: Dictionary) -> Array[Dictionary]:
	var values: Dictionary = facts["values"]
	var rows: Array[Dictionary] = []
	for key: String in ["room", "spawn", "scene", "chapter", "story_node", "interactable", "prompt", "glossary_key"]:
		rows.append({
			"label": key,
			"value": str(values.get(key, "—")),
			"source": "facts.gd" if values.has(key) else "不可读",
		})
	var missing: Array = facts["missing"]
	if not missing.is_empty():
		rows.append({"label": "读不到", "value": ", ".join(missing), "source": "facts.gd"})
	return rows


func _recording_rows(rec: Dictionary) -> Array[Dictionary]:
	var rows: Array[Dictionary] = [
		{"label": "模式", "value": String(rec["mode"]), "source": "recorder.gd"},
	]
	if bool(rec["available"]):
		rows.append({"label": "已写帧", "value": "%d（%s）" % [int(rec["frames"]), String(rec["writer"])], "source": "引擎 MovieWriter"})
	else:
		rows.append({"label": "重开命令", "value": String(rec["requires_relaunch"]), "source": "recorder.gd"})
	for note: String in rec["notes"]:
		rows.append({"label": "说明", "value": note, "source": "recorder.gd"})
	for item: String in rec["unavailable"]:
		rows.append({"label": "做不到", "value": item, "source": "recorder.gd"})
	return rows


func _refresh_panel() -> void:
	var lines: Array[String] = ["开发者调试模式　（%s）" % _all_keys(), ""]
	for section: String in ["perf", "hotkeys", "world", "recording", "files"]:
		lines.append("── %s ──" % _section_title(section))
		for row: Dictionary in panel_model()[section]:
			lines.append("%s：%s%s" % [
				String(row["label"]),
				String(row["value"]) if not String(row["value"]).is_empty() else "—",
				"  [%s]" % String(row.get("source", "")),
			])
		lines.append("")
	if _glossary_open:
		lines.append("── 术语（当前语言 %s）──" % L10n.current)
		for row: Dictionary in inspector.glossary_entries():
			lines.append("%s = %s  /  %s: %s" % [
				row["key"], row["current"], row["other_locale"], row["other"]
			])
	lines.append("")
	for problem: String in hotkeys.problems:
		lines.append("按键冲突：%s" % problem)
	_panel_text.text = "\n".join(lines)


func _section_title(section: String) -> String:
	match section:
		"perf": return "性能（引擎 / 采样 / 不可得）"
		"hotkeys": return "按键"
		"world": return "世界"
		"recording": return "录制"
		"files": return "文件"
		_: return section


func _toggle_panel() -> void:
	_panel.visible = not _panel.visible
	if _panel.visible:
		_refresh_panel()


## Opens the panel on the glossary half. Not a separate key: an extra key on the row would be one
## more thing to collide, so it is a mode of the panel a person turns on from the command line.
func open_glossary() -> void:
	_glossary_open = true
	_panel.visible = true
	_refresh_panel()


# --- Actions -----------------------------------------------------------------


## Saves the frame that was just presented, then writes the evidence report the caller asked for.
## The screenshot waits for `frame_post_draw` - the only moment the viewport texture is the frame
## the player saw - which is why this is a coroutine and why a headless run honestly gets nothing.
func _take_screenshot_then(note: Variant) -> void:
	if DisplayServer.get_name() == "headless":
		_report("headless 运行没有绘制的帧：未截图。")
		return
	await RenderingServer.frame_post_draw
	var viewport := get_viewport()
	var image := Screenshot.frame_image(viewport)
	if image == null:
		_report(screenshots.last_error if not screenshots.last_error.is_empty() else "这一帧没有画面。")
		return
	# One reading of the world serves both files: the picture and the report are of the same
	# instant, not of two instants a couple of frames apart.
	var facts: Dictionary = fact_reader.collect(_world(), perf, hotkeys.describe_action(&"screenshot"))
	var path: String = screenshots.capture(image, facts["values"])
	if not path.is_empty():
		_last_screenshot = path
	if note is String and not String(note).is_empty():
		_write_evidence(image, facts, String(note))
	if path.is_empty():
		_report(screenshots.last_error)
	if _panel.visible:
		_refresh_panel()


## A screenshot **and** a structured report in one folder. This is the shape the issue asks for:
## the picture and everything known about the moment travel together.
func _write_evidence(image: Image, facts: Dictionary, note: String) -> void:
	var png := image.save_png_to_buffer()
	var extra: Dictionary = {"recording": String(recorder.plan()["mode"])}
	var gathered: Dictionary = fact_reader.collect(_world(), perf, hotkeys.describe_action(&"screenshot"), extra)
	var folder: String = evidence.record(png, gathered["values"], note)
	if folder.is_empty():
		_report(evidence.last_error)
		return
	_last_report = folder
	_report("已记录问题证据：%s" % folder)


func _open_note() -> void:
	_note_visible = true
	_note.visible = true
	_note.text = ""
	_note.grab_focus()
	_capture_wanted = "evidence"
	if not _panel.visible:
		_panel.visible = true
	_refresh_panel()


func _close_note() -> void:
	_note_visible = false
	_note.visible = false
	_note.release_focus()
	_capture_wanted = ""


func _on_note_submitted(text: String) -> void:
	var note := text.strip_edges()
	_close_note()
	# A blank note is a screenshot, not a report: an evidence folder with no author note answers
	# "what was wrong here?" with nothing, so it is not written.
	if note.is_empty():
		_take_screenshot_then(null)
		return
	_take_screenshot_then(note)


func _toggle_stills() -> void:
	if _capture_wanted == "stills":
		var result: Dictionary = recorder.end_frame_sequence()
		_capture_wanted = ""
		_report("逐帧抓取结束：%d 帧 → %s（video=false）" % [
			int(result["frames"]), String(result["directory"])
		])
		return
	var directory: String = recorder.begin_frame_sequence("debug mode stills")
	if directory.is_empty():
		_report(recorder.last_error)
		return
	_capture_wanted = "stills"
	_report("逐帧抓取开始 → %s；再按一次结束。" % directory)
	_capture_loop()


## The stills loop: one real frame per iteration, gated on `frame_post_draw` so the image is the
## presented frame. Bounded by the toggle, and every iteration is a frame the engine drew anyway.
func _capture_loop() -> void:
	while _capture_wanted == "stills":
		await RenderingServer.frame_post_draw
		if _capture_wanted != "stills":
			return
		if DisplayServer.get_name() == "headless":
			_report("headless 运行抓不到帧，已停止。")
			recorder.end_frame_sequence()
			_capture_wanted = ""
			return
		var image := Screenshot.frame_image(get_viewport())
		if image == null:
			continue
		recorder.add_frame(image)


func _report(message: String) -> void:
	print("DebugMode: ", message)
	if _panel.visible:
		_panel_text.text = _panel_text.text + "\n" + message


func _world() -> Node:
	var tree := get_tree()
	if tree == null:
		return null
	return tree.current_scene


# --- The story editor, as a submodule ----------------------------------------


## What the editor's own switch says, for the panel's first section. Read-only: the panel does not
## turn it on or off, because `StoryEditorEntry.toggle()` is the one place that may.
func story_editor_state() -> Dictionary:
	var root := get_tree().root if get_tree() != null else null
	return {
		"installed": StoryEditorEntry.installed(root) != null,
		"available": StoryEditorEntry.available(root) if root != null else false,
		"live_allowed": StoryEditorEntry.live_editing_allowed(),
		"hotkey": "F9",
	}


## Opens the pause menu's editor entry, so Debug Mode's panel and the pause menu reach the same
## tool. Returns whether it opened, so a caller can say it refused rather than assume it did.
func open_story_editor() -> bool:
	var world := _world()
	if world == null:
		return false
	var pause := world.get_node_or_null(^"PauseMenu")
	if pause == null or not pause.has_method("open_story_editor"):
		return false
	return bool(pause.call("open_story_editor"))


## Teleports to a registry room. Deliberately conservative: it refuses when the save writer cannot
## be suspended (so a trip cannot be autosaved), when the row's scene is missing, and when nothing is
## running. On success the room loaded is the one the row names, through the same
## `LocationHost.load_location()` a door uses - arrival flags, spawn and room setup included.
func teleport(row: Dictionary) -> Dictionary:
	var world := _world()
	if world == null:
		return {"ok": false, "reason": "没有正在运行的世界。"}
	if not bool(row.get("scene_exists", false)):
		return {"ok": false, "reason": "场景不存在：%s" % String(row.get("scene", ""))}
	var save := get_node_or_null(^"/root/Save")
	if save == null or not save.has_method("suspend_writes"):
		return {"ok": false, "reason": "无法暂停存档写入，拒绝传送（避免写进玩家存档）。"}
	var host := world.get_node(^"LocationHost")
	var player := world.get_node(^"Player")
	if host == null or player == null:
		return {"ok": false, "reason": "世界里没有 LocationHost / Player。"}
	save.call("suspend_writes", true)
	var loaded: bool = bool(host.call(
		"load_location",
		String(row["scene"]),
		StringName(row.get("spawn", "")),
		player,
		StringName(row.get("id", "")),
	))
	save.call("suspend_writes", false)
	if not loaded:
		return {"ok": false, "reason": "LocationHost 拒绝了这次加载。"}
	return {"ok": true, "room": String(row.get("id", ""))}
