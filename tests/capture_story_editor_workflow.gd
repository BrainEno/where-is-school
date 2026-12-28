extends SceneTree
## Visual QA capture script for the F9 / F10 / Narrative Debugger 2.0 story editor
## conflict recovery & editing workflow. Drives the real classroom Q dialogue
## (`prologue / q_wake / q_3`) with real mouse clicks and saves PNGs + JSON
## layout diagnostics into the directory passed via `--out <dir>`.
##
## Usage (run under Xvfb OpenGL3 at 1280x720 and 1600x900 with isolated XDG_DATA_HOME):
##   xvfb-run -a --server-args="-screen 0 1280x720x24" \
##     godot --resolution 1280x720 --rendering-driver opengl3 --path . \
##     --script res://tests/capture_story_editor_workflow.gd -- --dev-run --out /tmp/wis-visual-qa/1280x720

const Harness := preload("res://tests/test_harness.gd")
const Main := preload("res://scenes/main/main.tscn")
const Entry := preload("res://scripts/ui/debug_entry.gd")
const StoryEntry := preload("res://scripts/ui/story_editor_entry.gd")
const Bootstrap := preload("res://scripts/story_editor/bootstrap.gd")
const Store := preload("res://scripts/story_editor/draft_store.gd")
const Patch := preload("res://scripts/story_editor/dialogue_patch.gd")

var _check := Harness.Checker.new()
var _out_dir := ""
var _world: Node
var _ctrl: DialogueController
var _runtime: DialogueRuntime
var _panel: DialoguePanel
var _editor: Node
var _manager: Node
var _wb: CanvasLayer
var _nav_debug: CanvasLayer
var _settings: Node
var _diag := {"shots": {}, "issues": []}


func _initialize() -> void:
	Harness.arm_watchdog(self, 240.0, "capture_story_editor_workflow.gd")
	call_deferred("_run")


func _parse_out_dir() -> String:
	var args := OS.get_cmdline_user_args()
	for i in args.size():
		if args[i] == "--out" and i + 1 < args.size():
			return String(args[i + 1])
	return ""


func _run() -> void:
	_out_dir = _parse_out_dir()
	var profile := OS.get_environment("XDG_DATA_HOME")
	if not _check.expect(
		not _out_dir.is_empty() and profile.is_absolute_path()
			and OS.get_user_data_dir().begins_with(profile + "/")
			and "--dev-run" in OS.get_cmdline_user_args(),
		"Require isolated XDG_DATA_HOME, --dev-run, and --out <dir>"
	):
		Harness.finish(self, _check.failures, "")
		return
	DirAccess.make_dir_recursive_absolute(_out_dir)
	var vp := root.get_visible_rect().size
	_diag["viewport"] = [vp.x, vp.y]
	_diag["display_server"] = DisplayServer.get_name()

	Harness.ensure_state_autoloads(self)
	Harness.clear_session_state(self)
	var loc := Harness.ensure_autoload(self, "Loc", "res://scripts/i18n/loc.gd")
	loc.call("set_locale", "zh-CN")
	_settings = Harness.ensure_autoload(self, "Settings", "res://scripts/autoload/settings_manager.gd")
	Harness.ensure_autoload(self, "Session", "res://scripts/ui/game_session.gd")
	StoryEntry.window_forced = 1
	StoryEntry.debug_run = true
	Bootstrap.reset_shared_workspace_for_test()
	_settings.call("set_story_editor_enabled", true)

	await _boot_world()
	if not _check.expect(
		await Harness.wait_until(func() -> bool: return _world.has_node(^"LiveStoryEditor"), 8.0),
		"LiveStoryEditor did not attach"
	):
		Harness.finish(self, _check.failures, "")
		return
	_editor = _world.get_node(^"LiveStoryEditor")
	if not _check.expect(await _start_q_at_choices(), "Could not reach Q q_3 choices"):
		Harness.finish(self, _check.failures, "")
		return

	await _capture_normal_f9()
	await _capture_conflict_f9()
	await _capture_f10_and_graph()

	var diag_path := _out_dir.path_join("diagnostics.json")
	var f := FileAccess.open(diag_path, FileAccess.WRITE)
	if f != null:
		f.store_string(JSON.stringify(_diag, "\t"))
		f.close()

	var issues: Array = _diag["issues"]
	if not issues.is_empty():
		for msg in issues:
			_check.expect(false, "Layout diagnostic: %s" % String(msg))

	if _manager != null and is_instance_valid(_manager):
		Entry.shutdown(root)
		await process_frame
	Bootstrap.reset_shared_workspace_for_test()
	Harness.finish(self, _check.failures, "captured story editor workflow screenshots to %s" % _out_dir)


func _capture_normal_f9() -> void:
	Harness.stage = "Capture normal F9 edit states"
	var line_btn := _editor.find_child("LineAffordance", true, false) as Button
	await _real_click(line_btn)
	await _settle_frames(6)
	var body := _editor.find_child("InlineBody", true, false) as TextEdit
	_check.expect(body != null and body.visible and body.has_focus(), "01 InlineBody not focused")
	_audit_rects("01_normal_edit_line", [
		_editor.find_child("AuthorBar", true, false) as Control,
		body,
	], [])
	await _save_shot("01_normal_edit_line.png")
	await _real_click(_editor.find_child("DiscardInput", true, false) as Button)
	await _real_click(_editor.find_child("ContinueGame", true, false) as Button)
	await _settle_frames(4)

	var text_btn := _editor.find_child("ChoiceTextAffordance_who", true, false) as Button
	await _real_click(text_btn)
	await _settle_frames(6)
	_check.expect(body.visible and body.text == "抱歉，我没想起来。" and body.has_focus(), "02 ChoiceTextEdit original text/focus missing")
	_audit_rects("02_choice_text_edit", [
		_editor.find_child("AuthorBar", true, false) as Control,
		body,
	], [])
	await _save_shot("02_choice_text_edit.png")
	await _real_click(_editor.find_child("DiscardInput", true, false) as Button)
	await _real_click(_editor.find_child("ContinueGame", true, false) as Button)
	await _settle_frames(4)

	var round_btn := _editor.find_child("RoundAffordance_day", true, false) as Button
	await _real_click(round_btn)
	await _settle_frames(6)
	var round_form := _editor.find_child("NextRound", true, false) as Control
	var first_edit := round_form.find_child("Text", true, false) as TextEdit if round_form != null else null
	_check.expect(round_form != null and round_form.visible and first_edit != null and first_edit.has_focus(), "03 NextRound form not focused")
	_audit_rects("03_choice_next_round", [
		_editor.find_child("AuthorBar", true, false) as Control,
		round_form,
	], [])
	await _save_shot("03_choice_next_round.png")
	await _real_click(_editor.find_child("DiscardRound", true, false) as Button)
	await _real_click(_editor.find_child("ContinueGame", true, false) as Button)
	await _settle_frames(4)

	await _real_click(_editor.find_child("LineAffordance", true, false) as Button)
	await _settle_frames(4)
	body.text = "怎么？真不记得我了？（现场保存演示）"
	await _real_click(_editor.find_child("ApplyLine", true, false) as Button)
	await _real_click(_editor.find_child("ContinueGame", true, false) as Button)
	await _settle_frames(6)
	_check.expect(String(_ctrl.get_current_line().get("text", "")).contains("现场保存演示"), "04 live text did not update")
	_audit_rects("04_saved_edit_live", [
		_editor.find_child("LineAffordance", true, false) as Control,
		_editor.find_child("ChoiceTextAffordance_who", true, false) as Control,
		_editor.find_child("RoundAffordance_who", true, false) as Control,
	], [
		_editor.find_child("ChoiceTextAffordance_who", true, false) as Control,
		_editor.find_child("RoundAffordance_who", true, false) as Control,
	])
	await _save_shot("04_saved_edit_live.png")


func _capture_conflict_f9() -> void:
	Harness.stage = "Capture conflict blocked and recovery states"
	var live_store: Store = _editor.get("store") as Store
	var base_prologue := Patch.read_json(DialogueLibrary.chapter_path(Patch.LOCALE, "prologue"))
	var q1_text := String(Patch.find_record(Patch.get_conversation(base_prologue, "q_wake").get("nodes", []), "q_1").get("text", ""))
	var draft := {
		"format": Patch.FORMAT, "version": Patch.VERSION, "locale": Patch.LOCALE,
		"base_commit": "legacy-visual-qa",
		"chapters": {
			"prologue": {
				"base": "old_digest",
				"ops": [
					{
						"kind": "round", "conversation": "q_wake", "node": "q_3", "choice": "who",
						"guard": "stale_old_signature_sha256", "after": "", "before": "q_who_1",
						"lines": [{"id": Patch.new_id(), "speaker": "q", "text": "旧版分支对白", "placeholder": false}],
						"choices": [{"id": Patch.new_id(), "text": "继续", "next": "q_who_1"}],
					},
					{
						"kind": "text", "conversation": "q_wake", "node": "q_1", "choice": "",
						"before": q1_text, "text": "【可迁移演示对白】",
					},
				],
			}
		},
	}
	live_store.set("_unapplied", draft)
	live_store.set("blocked", "旧草稿未应用。可以先导出原草稿到电脑核对。prologue / q_wake / q_3：该选项或原去向已改变；没有覆盖后续。")
	live_store.workspace_changed.emit()
	await _settle_frames(6)

	var conflict_btn := _editor.find_child("ConflictAffordance", true, false) as Button
	_audit_rects("05a_conflict_blocked_affordance", [
		conflict_btn,
		_editor.find_child("LineAffordance", true, false) as Control,
		_editor.find_child("ChoiceTextAffordance_who", true, false) as Control,
		_editor.find_child("RoundAffordance_who", true, false) as Control,
	], [
		_editor.find_child("ChoiceTextAffordance_who", true, false) as Control,
		_editor.find_child("RoundAffordance_who", true, false) as Control,
	])
	await _save_shot("05a_conflict_blocked_affordance.png")

	await _real_click(conflict_btn)
	await _settle_frames(6)
	var cp := _editor.find_child("LiveConflictPanel", true, false) as ColorRect
	var dialog_panel := cp.find_child("ConflictDialogPanel", true, false) as Control if cp != null else null
	_check.expect(cp != null and cp.visible, "05 LiveConflictPanel did not open")
	_audit_rects("05_conflict_blocked_and_recovery", [
		dialog_panel,
		cp.find_child("ExportConflictJsonButton", true, false) as Control,
		cp.find_child("MigrateConflictButton", true, false) as Control,
		cp.find_child("DiscardConflictButton", true, false) as Control,
		cp.find_child("CloseConflictPanelButton", true, false) as Control,
	], [])
	await _save_shot("05_conflict_blocked_and_recovery.png")

	await _real_click(cp.find_child("ExportConflictJsonButton", true, false) as Button)
	await _settle_frames(6)
	var fb := cp.find_child("ConflictFeedbackLabel", true, false) as Label
	_check.expect(fb != null and fb.text.contains("已导出原冲突草稿"), "06 export feedback missing")
	_audit_rects("06_conflict_exported", [dialog_panel, fb], [])
	await _save_shot("06_conflict_exported.png")

	await _real_click(cp.find_child("DiscardConflictButton", true, false) as Button)
	await _settle_frames(2)
	await _real_click(cp.find_child("ConfirmConflictActionButton", true, false) as Button)
	await _settle_frames(5)
	await _real_click(_editor.find_child("ContinueGame", true, false) as Button)
	await _settle_frames(4)


func _capture_f10_and_graph() -> void:
	Harness.stage = "Capture F10 workbench and Narrative Debugger 2.0 graph sync"
	var key := InputEventKey.new()
	key.pressed = true
	key.keycode = Entry.key_for(&"panel")
	root.push_input(key)
	_check.expect(await Harness.wait_until(func() -> bool: return Entry.installed(root) != null, 5.0), "F10 did not install DebugMode")
	_manager = Entry.installed(root)
	_wb = _manager.get_node(^"DebugStoryWorkbench") as CanvasLayer
	_nav_debug = _manager.get_node(^"DebugNarrative") as CanvasLayer
	_wb.call("set_shown", true)
	await _settle_frames(4)
	_wb.call("select_address", "prologue", "q_wake", "q_3")
	await _settle_frames(5)
	_audit_rects("07_f10_workbench_node", [
		_wb.find_child("BodyEdit", true, false) as Control,
		_wb.find_child("WorkbenchSearchInput", true, false) as Control,
	], [])
	await _save_shot("07_f10_workbench_node.png")

	_check.expect(bool(_wb.call("save_body_text", "怎么？真不记得我了？（F10工作台已同步）")["ok"]), "08 F10 save_body_text failed")
	await _settle_frames(4)
	_wb.call("set_shown", false, true)
	_nav_debug.call("set_shown", true)
	_nav_debug.call("inspect_conversation_graph", "prologue", "q_wake", "")
	await _settle_frames(8)
	var graph_tab := _nav_debug.call("get_graph_tab") as Control
	var banner := graph_tab.find_child("GraphDataSourceLabel", true, false) as Label if graph_tab != null else null
	_check.expect(banner != null and banner.text.contains("已应用的本地剧情草稿"), "08 Graph live_draft banner missing")
	_audit_rects("08_f10_edit_graph_sync", [banner], [])
	await _save_shot("08_f10_edit_graph_sync.png")


func _audit_rects(shot: String, controls: Array, pair_check: Array) -> void:
	var vp_rect := root.get_visible_rect()
	var focus := root.gui_get_focus_owner()
	var entry := {"focus": focus.name if focus != null else "", "rects": {}}
	for c: Variant in controls:
		var ctrl := c as Control
		if ctrl == null or not ctrl.is_visible_in_tree():
			entry["rects"][str(c)] = "missing_or_hidden"
			continue
		var r := ctrl.get_global_rect()
		entry["rects"][String(ctrl.name)] = [r.position.x, r.position.y, r.size.x, r.size.y]
		if not vp_rect.grow(2.0).encloses(r):
			_diag["issues"].append("%s: %s overflows viewport %s (rect=%s)" % [shot, ctrl.name, str(vp_rect), str(r)])
	if pair_check.size() >= 2:
		var a := pair_check[0] as Control
		var b := pair_check[1] as Control
		if a != null and b != null and a.is_visible_in_tree() and b.is_visible_in_tree():
			if a.get_global_rect().intersects(b.get_global_rect()):
				_diag["issues"].append("%s: %s overlaps %s" % [shot, a.name, b.name])
	_diag["shots"][shot] = entry


func _save_shot(filename: String) -> void:
	await RenderingServer.frame_post_draw
	var img := root.get_texture().get_image()
	var path := _out_dir.path_join(filename)
	var err := img.save_png(path) if img != null else ERR_UNAVAILABLE
	_check.expect(err == OK, "Failed to save %s (err=%d)" % [path, err])


func _boot_world() -> void:
	_world = Main.instantiate()
	var opening := _world.get_node(^"OpeningSequence") as OpeningSequence
	opening.autostart = false
	root.add_child(_world)
	current_scene = _world
	opening.allow_player_control()
	_world.get_node(^"InnerVoiceDirector").set_process(false)
	var ui := _world.get_node(^"GameUI") as GameUI
	ui.fade.set_clear()
	_ctrl = _world.get_node(^"DialogueController") as DialogueController
	_runtime = _ctrl.get_runtime()
	_panel = ui.dialogue_panel
	scene_changed.emit()
	await _settle_frames(5)


func _start_q_at_choices() -> bool:
	_ctrl.play_conversation(&"q_wake")
	if not await Harness.wait_until(func() -> bool: return _panel.visible and _runtime.get_current_node_id() == &"q_1", 5.0):
		return false
	for _step in 5:
		if _runtime.get_current_node_id() == &"q_3" and not _runtime.get_available_choice_ids().is_empty():
			_panel.complete_reveal()
			await _settle_frames(6)
			return _panel.presented_choices().size() >= 3
		_panel.complete_reveal()
		_ctrl.advance_presentation()
		await _settle_frames(4)
	return _runtime.get_current_node_id() == &"q_3" and _panel.presented_choices().size() >= 3


func _real_click(btn: Button) -> void:
	if btn == null:
		return
	var pt := btn.get_global_transform_with_canvas() * (btn.size * 0.5)
	var motion := InputEventMouseMotion.new()
	motion.position = pt
	root.push_input(motion, true)
	await process_frame
	var down := InputEventMouseButton.new()
	down.button_index = MOUSE_BUTTON_LEFT
	down.position = pt
	down.pressed = true
	down.button_mask = MOUSE_BUTTON_MASK_LEFT
	root.push_input(down, true)
	await process_frame
	await process_frame
	var up := InputEventMouseButton.new()
	up.button_index = MOUSE_BUTTON_LEFT
	up.position = pt
	up.pressed = false
	up.button_mask = 0
	root.push_input(up, true)
	await _settle_frames(4)


func _settle_frames(count: int) -> void:
	for _i in count:
		await process_frame
