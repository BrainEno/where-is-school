extends SceneTree
## End-to-end regression suite for story editor draft conflict recovery,
## honest disabled/tooltip UI, F9 real mouse-click workflow, F9<->F10<->Graph
## synchronization, search, and runtime state safety.
## Requires an isolated `XDG_DATA_HOME` and `-- --dev-run`.

const Harness := preload("res://tests/test_harness.gd")
const Main := preload("res://scenes/main/main.tscn")
const Entry := preload("res://scripts/ui/debug_entry.gd")
const StoryEntry := preload("res://scripts/ui/story_editor_entry.gd")
const Bootstrap := preload("res://scripts/story_editor/bootstrap.gd")
const Store := preload("res://scripts/story_editor/draft_store.gd")
const Journal := preload("res://scripts/story_editor/draft_journal.gd")
const Patch := preload("res://scripts/story_editor/dialogue_patch.gd")
const GraphModel := preload("res://scripts/debug/debug_narrative_graph_model.gd")

var _check := Harness.Checker.new()
var _world: Node
var _ctrl: DialogueController
var _runtime: DialogueRuntime
var _panel: DialoguePanel
var _editor: Node
var _manager: Node
var _wb: CanvasLayer
var _nav_debug: CanvasLayer
var _settings: Node


func _initialize() -> void:
	Harness.arm_watchdog(self, 240.0, "story_editor_conflict_recovery_test.gd")
	call_deferred("_run")


func _run() -> void:
	var profile := OS.get_environment("XDG_DATA_HOME")
	if not _check.expect(
		profile.is_absolute_path() and OS.get_user_data_dir().begins_with(profile + "/")
			and "--dev-run" in OS.get_cmdline_user_args(),
		"Use an isolated test data directory and -- --dev-run"
	):
		Harness.finish(self, _check.failures, "")
		return
	Harness.ensure_state_autoloads(self)
	Harness.clear_session_state(self)
	var loc := Harness.ensure_autoload(self, "Loc", "res://scripts/i18n/loc.gd")
	loc.call("set_locale", "zh-CN")
	_settings = Harness.ensure_autoload(self, "Settings", "res://scripts/autoload/settings_manager.gd")
	Harness.ensure_autoload(self, "Session", "res://scripts/ui/game_session.gd")
	StoryEntry.window_forced = 1
	StoryEntry.debug_run = true
	Bootstrap.reset_shared_workspace_for_test()

	_suite_a_legacy_conflict_recovery()

	_settings.call("set_story_editor_enabled", true)
	await _boot_world()
	if not _check.expect(
		await Harness.wait_until(func() -> bool: return _world.has_node(^"LiveStoryEditor"), 6.0),
		"LiveStoryEditor did not attach"
	):
		Harness.finish(self, _check.failures, "")
		return
	_editor = _world.get_node(^"LiveStoryEditor")
	if not await _start_q_at_choices():
		Harness.finish(self, _check.failures, "")
		return

	await _suite_b_real_mouse_f9()
	await _suite_c_workbench_graph_sync()
	await _suite_d_runtime_regression()

	if _manager != null and is_instance_valid(_manager):
		Entry.shutdown(root)
		await process_frame
	Bootstrap.reset_shared_workspace_for_test()
	Harness.finish(
		self,
		_check.failures,
		"conflict recovery, real mouse F9, F9/F10/Graph sync, search, and runtime regression"
	)


func _build_legacy_conflict_payload(base_prologue: Dictionary) -> Dictionary:
	var q1_text := String(Patch.find_record(Patch.get_conversation(base_prologue, "q_wake").get("nodes", []), "q_1").get("text", ""))
	var stale_round := {
		"kind": "round", "conversation": "q_wake", "node": "q_3", "choice": "who",
		"guard": "stale_old_signature_sha256", "after": "", "before": "q_who_1",
		"lines": [{"id": Patch.new_id(), "speaker": "q", "text": "旧版分支对白", "placeholder": false}],
		"choices": [{"id": Patch.new_id(), "text": "继续", "next": "q_who_1"}],
	}
	var valid_edit := {
		"kind": "text", "conversation": "q_wake", "node": "q_1", "choice": "",
		"before": q1_text, "text": "【可迁移测试对白】",
	}
	return {
		"draft": {
			"format": Patch.FORMAT, "version": Patch.VERSION, "locale": Patch.LOCALE,
			"base_commit": "legacy-test",
			"chapters": {"prologue": {"base": "old_digest", "ops": [stale_round, valid_edit]}},
		},
		"buffer": {"chapter": "prologue", "conversation": "q_wake", "node": "q_1", "choice": "", "mode": "text", "dirty": true, "text": "抽屉未保存草稿"},
		"live_buffer": {"address": {"chapter": "prologue", "conversation": "q_wake", "node": "q_1", "choice": ""}, "kind": "body", "before": q1_text, "initial": q1_text, "text": "F9缓冲输入"},
		"exported": "abc123legacyexport",
	}


func _suite_a_legacy_conflict_recovery() -> void:
	Harness.stage = "Suite A: legacy prologue/q_wake/q_3 conflict recovery"
	var base_prologue := Patch.read_json(DialogueLibrary.chapter_path(Patch.LOCALE, "prologue"))
	var payload := _build_legacy_conflict_payload(base_prologue)
	var dir_mig := "user://conflict_suite_migrate"
	var dir_disc := "user://conflict_suite_discard"
	var j_mig := Journal.new(dir_mig)
	var j_disc := Journal.new(dir_disc)
	_check.expect(j_mig.save(payload), "Failed to seed migration test journal")
	_check.expect(j_disc.save(payload), "Failed to seed discard test journal")

	var s_mig := Store.new(dir_mig, true)
	s_mig.load_workspace()
	_check.expect(s_mig.has_conflict(), "Legacy q_3 conflict did not block workspace")
	_check.expect(s_mig.blocked.contains("prologue / q_wake / q_3"), "Blocked message missing prologue / q_wake / q_3: %s" % s_mig.blocked)
	_check.expect(s_mig.graph_override("prologue", "zh-CN") == null, "Conflicted draft must not override shipped graph")
	_check.expect(String(s_mig.buffer.get("text", "")) == "抽屉未保存草稿", "Drawer buffer dropped when blocked")
	_check.expect(String(s_mig.live_buffer.get("text", "")) == "F9缓冲输入", "live_buffer dropped when blocked")
	_check.expect(s_mig.exported_digest == "abc123legacyexport", "exported_digest dropped when blocked")
	_check.expect(Patch.valid_envelope(s_mig.portable_draft()), "portable_draft() missing unapplied envelope")

	var report := s_mig.conflict_report()
	_check.expect(int(report["total_ops"]) == 2 and int(report["applicable_count"]) == 1 and int(report["conflict_count"]) == 1, "Conflict report counts wrong: %s" % str(report))
	_check.expect("prologue" in (report["chapters_affected"] as Array), "chapters_affected missing prologue")
	_check.expect((report["journal_files"] as Array).size() >= 1, "journal_files missing slot path")
	var items: Array = report["items"]
	_check.expect(String(items[0]["status"]) == "conflict" and String(items[0]["choice"]) == "who" and not String(items[0]["reason"]).is_empty(), "Op 0 conflict details wrong")
	_check.expect(String(items[1]["status"]) == "applicable" and String(items[1]["node"]) == "q_1", "Op 1 applicable details wrong")

	var exp_res := s_mig.export_conflict_draft()
	_check.expect(bool(exp_res["ok"]) and s_mig.has_conflict(), "Export while blocked failed or cleared blocked")
	var reparsed: Variant = JSON.parse_string(FileAccess.get_file_as_string(String(exp_res["path"])))
	_check.expect(reparsed is Dictionary and Patch.valid_envelope(reparsed as Dictionary) and int(exp_res["op_count"]) == 2, "Exported conflict JSON failed re-parse check")

	_check.expect(not bool(s_mig.apply_safe_migration(false)["ok"]), "Unconfirmed safe migration must refuse")
	_check.expect(not bool(s_mig.discard_conflict_draft(false)["ok"]), "Unconfirmed discard must refuse")

	var mig_res := s_mig.apply_safe_migration(true)
	_check.expect(bool(mig_res["ok"]) and int(mig_res["migrated_count"]) == 1 and (mig_res["skipped_items"] as Array).size() == 1, "Safe migration failed: %s" % str(mig_res))
	_check.expect(not s_mig.has_conflict(), "Safe migration did not unlock workspace")
	_check.expect(String(s_mig.live_buffer.get("text", "")) == "F9缓冲输入", "Safe migration wiped live_buffer")
	_check.expect(s_mig.editable_text("prologue", "q_wake", "q_1", "") == "【可迁移测试对白】", "Migrated q_1 text missing")
	var q3_who_next := String(Patch.find_record(Patch.choices_at(Patch.find_record(s_mig.nodes_for("prologue", "q_wake"), "q_3")), "who").get("next", ""))
	_check.expect(q3_who_next == "author_7a789c262993a4dfa6d838cc", "Safe migration overwrote shipped q_3/who destination: %s" % q3_who_next)
	_check.expect(DirAccess.dir_exists_absolute(String(mig_res["backup_dir"])), "Migration backup dir missing")
	var s_mig_re := Store.new(dir_mig, true)
	s_mig_re.load_workspace()
	_check.expect(not s_mig_re.has_conflict() and s_mig_re.editable_text("prologue", "q_wake", "q_1", "") == "【可迁移测试对白】", "Migrated workspace failed restart reload")

	var s_disc := Store.new(dir_disc, true)
	s_disc.load_workspace()
	_check.expect(s_disc.has_conflict(), "Discard test store should start blocked")
	var disc_res := s_disc.discard_conflict_draft(true, true)
	_check.expect(bool(disc_res["ok"]) and not s_disc.has_conflict() and s_disc.change_count() == 0, "Confirmed discard failed")
	_check.expect(DirAccess.dir_exists_absolute(String(disc_res["backup_dir"])), "Discard backup dir missing")
	_check.expect(String(s_disc.live_buffer.get("text", "")) == "F9缓冲输入", "Discard did not keep live_buffer")
	var s_disc_re := Store.new(dir_disc, true)
	s_disc_re.load_workspace()
	_check.expect(not s_disc_re.has_conflict() and s_disc_re.change_count() == 0, "Discarded workspace failed restart reload")


func _suite_b_real_mouse_f9() -> void:
	Harness.stage = "Suite B: real mouse clicks on F9 in blocked, normal, and buffered states"
	var live_store: Store = _editor.get("store") as Store
	var base_prologue := Patch.read_json(DialogueLibrary.chapter_path(Patch.LOCALE, "prologue"))
	var payload := _build_legacy_conflict_payload(base_prologue)
	live_store.set("_unapplied", payload["draft"])
	live_store.set("blocked", "旧草稿未应用。可以先导出原草稿到电脑核对。prologue / q_wake / q_3：该选项或原去向已改变；没有覆盖后续。")
	live_store.workspace_changed.emit()
	await _settle_frames(3)

	var line_btn := _editor.find_child("LineAffordance", true, false) as Button
	var round_btn := _editor.find_child("RoundAffordance_who", true, false) as Button
	var text_btn := _editor.find_child("ChoiceTextAffordance_who", true, false) as Button
	var conflict_btn := _editor.find_child("ConflictAffordance", true, false) as Button
	_check.expect(line_btn != null and line_btn.text == "编辑对白" and line_btn.disabled, "LineAffordance should be labeled 编辑对白 and disabled while blocked (line=%s text=%s dis=%s vis=%s state=%s can_open=%s)" % [str(line_btn), line_btn.text if line_btn != null else "", str(line_btn.disabled) if line_btn != null else "", str(line_btn.visible) if line_btn != null else "", str(_editor.call("_affordance_state")), str(_editor.call("can_open"))])
	_check.expect(round_btn != null and round_btn.text == "接下一轮" and round_btn.disabled, "RoundAffordance_who should be labeled 接下一轮 and disabled while blocked (found=%s)" % str(round_btn))
	_check.expect(text_btn != null and text_btn.text == "改选项文字" and text_btn.disabled, "ChoiceTextAffordance_who should be labeled 改选项文字 and disabled while blocked (found=%s)" % str(text_btn))
	_check.expect(conflict_btn != null and conflict_btn.is_visible_in_tree() and not conflict_btn.disabled, "ConflictAffordance should be visible and enabled while blocked")
	_check.expect(line_btn != null and line_btn.tooltip_text.contains("冲突"), "Disabled tooltip must explain conflict (got: %s)" % (line_btn.tooltip_text if line_btn != null else ""))

	await _real_click(conflict_btn)
	var cp := _editor.find_child("LiveConflictPanel", true, false) as ColorRect
	_check.expect(cp != null and cp.visible and paused, "Clicking ConflictAffordance did not open LiveConflictPanel (open=%s paused=%s)" % [str(_editor.get("_open")), str(paused)])
	var p_edit := _panel.find_child("EditChoice", true, false) as Button
	var p_word := _panel.find_child("ChoiceTextEdit", true, false) as Button
	_check.expect(p_edit != null and p_edit.disabled and p_edit.text == "接下一轮", "Paused EditChoice not honestly disabled/labeled (found=%s open=%s choices=%d)" % [str(p_edit), str(_editor.get("_open")), _panel.presented_choices().size()])
	_check.expect(p_word != null and p_word.disabled and p_word.text == "改选项文字", "Paused ChoiceTextEdit not honestly disabled/labeled (found=%s)" % str(p_word))

	var exp_btn := cp.find_child("ExportConflictJsonButton", true, false) as Button
	await _real_click(exp_btn)
	var fb := cp.find_child("ConflictFeedbackLabel", true, false) as Label
	_check.expect(fb.text.contains("已导出原冲突草稿"), "Conflict export UI feedback missing: '%s' (exp_btn=%s dis=%s rect=%s)" % [fb.text, str(exp_btn), str(exp_btn.disabled) if exp_btn != null else "", str(exp_btn.get_global_rect()) if exp_btn != null else ""])
	await _real_click(cp.find_child("DiscardConflictButton", true, false) as Button)
	_check.expect(live_store.has_conflict(), "First click on Discard must only ask for confirmation")
	await _real_click(cp.find_child("ConfirmConflictActionButton", true, false) as Button)
	await _settle_frames(3)
	_check.expect(not live_store.has_conflict() and not cp.visible, "Confirmed discard did not resolve conflict and close panel (blocked=%s vis=%s fb=%s)" % [live_store.blocked, str(cp.visible), fb.text])
	_check.expect(p_edit != null and p_word != null and not p_edit.disabled and not p_word.disabled, "Resolving conflict did not immediately re-enable paused choice controls")
	await _real_click(_editor.find_child("ContinueGame", true, false) as Button)
	await _settle_frames(3)

	_check.expect(not line_btn.disabled and not round_btn.disabled and not text_btn.disabled, "Unpaused buttons stayed disabled after resolving conflict")
	var orig_line := String(_ctrl.get_current_line().get("text", ""))
	await _real_click(line_btn)
	var body := _editor.find_child("InlineBody", true, false) as TextEdit
	_check.expect(paused and body.visible and body.text == orig_line and body.has_focus(), "Real click on 编辑对白 did not open focused input with original line")
	var met_before: Variant = root.get_node(^"GameState").get_flag("met_q")
	body.text = "【F9实时改对白】"
	await _real_click(_editor.find_child("ApplyLine", true, false) as Button)
	_check.expect(String(_ctrl.get_current_line().get("text", "")) == "【F9实时改对白】", "Applied line edit did not update live dialogue")
	_check.expect(_runtime.get_current_node_id() == &"q_3" and root.get_node(^"GameState").get_flag("met_q") == met_before, "Editing text moved cursor or re-ran effects")
	await _real_click(_editor.find_child("ContinueGame", true, false) as Button)
	await _settle_frames(2)

	var who_next_before := String(_choice_next("who"))
	await _real_click(_editor.find_child("ChoiceTextAffordance_who", true, false) as Button)
	_check.expect(body.visible and body.text == "抱歉，我没想起来。" and body.has_focus(), "Real click on 改选项文字 did not open original choice text with focus")
	body.text = "【F9选项新字】"
	await _real_click(_editor.find_child("ApplyLine", true, false) as Button)
	_check.expect(_choice_text("who") == "【F9选项新字】" and _choice_next("who") == who_next_before, "Choice text edit broke target or did not update UI")
	await _real_click(_editor.find_child("ContinueGame", true, false) as Button)
	await _settle_frames(2)

	await _real_click(_editor.find_child("RoundAffordance_day", true, false) as Button)
	var round_form := _editor.find_child("NextRound", true, false) as Control
	var first_round_edit := round_form.find_child("Text", true, false) as TextEdit if round_form != null else null
	_check.expect(round_form != null and round_form.visible and first_round_edit != null and first_round_edit.has_focus(), "Real click on 接下一轮 did not open focused round form")
	await _real_click(_editor.find_child("DiscardRound", true, false) as Button)
	await _real_click(_editor.find_child("ContinueGame", true, false) as Button)
	await _settle_frames(2)

	await _real_click(_editor.find_child("ChoiceTextAffordance_who", true, false) as Button)
	body.text = "【缓冲中选项草稿】"
	await _real_click(_editor.find_child("KeepLine", true, false) as Button)
	_check.expect(not live_store.live_buffer.is_empty() and String(live_store.live_buffer.get("kind", "")) == "choice_text", "KeepLine did not persist choice_text buffer")
	_editor.call("_begin", "who", false)
	_check.expect(String(live_store.live_buffer.get("kind", "")) == "choice_text", "Cross-kind round open overwrote choice_text buffer")
	await _real_click(_editor.find_child("ContinueGame", true, false) as Button)
	await _settle_frames(2)
	_check.expect((_editor.find_child("RoundAffordance_who", true, false) as Button).disabled, "Non-matching round button must be disabled while choice_text buffer is held")
	_check.expect(not (_editor.find_child("ChoiceTextAffordance_who", true, false) as Button).disabled, "Matching choice_text button must stay enabled to resume buffer")
	_check.expect(bool(_ctrl.jump_to_node_debug(&"q_wake", &"q_1")), "Failed jumping to q_1")
	await _settle_frames(3)
	await _real_click(_editor.find_child("ResumeInput", true, false) as Button) if (_editor.find_child("ResumeInput", true, false) as Button).is_visible_in_tree() else await process_frame
	_editor.call("open_editor")
	_editor.call("_restore_input")
	_check.expect(not (_editor.find_child("InlineBody", true, false) as TextEdit).visible, "q_3 buffer must not restore onto q_1")
	_editor.call("close_editor")
	await _settle_frames(2)
	_ctrl.jump_to_node_debug(&"q_wake", &"q_3")
	await _settle_frames(3)


func _suite_c_workbench_graph_sync() -> void:
	Harness.stage = "Suite C: F10 workbench, F9 cross-sync, Narrative Debugger 2.0, and search"
	var key := InputEventKey.new()
	key.pressed = true
	key.keycode = Entry.key_for(&"panel")
	root.push_input(key)
	_check.expect(await Harness.wait_until(func() -> bool: return Entry.installed(root) != null, 4.0), "F10 did not install DebugMode")
	_manager = Entry.installed(root)
	_wb = _manager.get_node(^"DebugStoryWorkbench") as CanvasLayer
	_nav_debug = _manager.get_node(^"DebugNarrative") as CanvasLayer
	_wb.call("set_shown", true)
	_nav_debug.call("set_shown", true)
	await _settle_frames(3)
	_check.expect(bool(_wb.call("select_address", "prologue", "q_wake", "q_3")), "F10 failed to select q_3")
	await _settle_frames(2)
	var body_edit := _wb.find_child("BodyEdit", true, false) as TextEdit
	_check.expect(body_edit.text == "【F9实时改对白】", "F10 workbench did not see F9 edit: %s" % body_edit.text)
	var graph_tab := _nav_debug.call("get_graph_tab") as Control
	_nav_debug.call("inspect_conversation_graph", "prologue", "q_wake", "")
	await _settle_frames(2)
	var snap: Dictionary = graph_tab.call("get_snapshot")
	_check.expect(String(snap.get("data_source", "")) == "live_draft", "Graph should report live_draft data_source, got %s" % str(snap.get("data_source", "")))
	_check.expect(String(snap["nodes"]["q_3"]["text"]) == "【F9实时改对白】", "Graph did not reflect F9 edit")

	var store: Store = Bootstrap.shared_live_workspace()
	var prev_buf := store.live_buffer.duplicate(true)
	_check.expect(bool(_wb.call("save_body_text", "【F10同步对白】")["ok"]), "F10 save_body_text failed")
	await _settle_frames(2)
	_check.expect(String(_ctrl.get_current_line().get("text", "")) == "【F10同步对白】", "F10 edit did not update live dialogue panel")
	_check.expect(store.live_buffer == prev_buf, "F10 save wiped F9 live_buffer!")
	_check.expect(String((graph_tab.call("get_snapshot") as Dictionary)["nodes"]["q_3"]["text"]) == "【F10同步对白】", "Graph did not refresh after F10 edit")

	var added_id := String(_wb.call("add_choice_live", "【新增分支】", "q_who_1"))
	await _settle_frames(2)
	_check.expect(not added_id.is_empty() and (graph_tab.call("get_snapshot") as Dictionary)["nodes"]["q_3"]["choice_count"] == 4, "Graph choice count did not update on F10 choice add")
	_check.expect(bool(_wb.call("move_choice_live", added_id, -1)), "F10 move_choice_live failed")
	_check.expect(bool(_wb.call("delete_choice_live", added_id)), "F10 delete_choice_live failed")
	await _settle_frames(2)
	_check.expect((graph_tab.call("get_snapshot") as Dictionary)["nodes"]["q_3"]["choice_count"] == 3, "Graph choice count did not revert on delete")

	var hits_id: Array = _wb.call("search_story", "q_who_1")
	var hits_body: Array = _wb.call("search_story", "F10同步对白")
	var hits_choice: Array = _wb.call("search_story", "F9选项新字")
	var hits_speaker: Array = _wb.call("search_story", "protagonist")
	_check.expect(not hits_id.is_empty() and not hits_body.is_empty() and not hits_choice.is_empty() and not hits_speaker.is_empty(), "F10 story search missed expected query categories")
	var search_list := _wb.find_child("WorkbenchSearchResults", true, false) as ItemList
	_check.expect(search_list != null and search_list.visible and search_list.item_count > 0, "WorkbenchSearchResults not shown")
	var first_hit: Dictionary = hits_speaker[0]
	_wb.call("_on_search_result_selected", 0)
	await _settle_frames(2)
	_check.expect(
		String(_wb.get("_node")) == String(first_hit.get("node", "")),
		"Selecting search result did not jump workbench to matched node"
	)

	var saved_blocked := store.blocked
	store.blocked = "模拟图数据源回退冲突"
	var fallback := GraphModel.resolve_live_conversation(_ctrl, "q_wake", store)
	_check.expect(String(fallback["data_source"]) == "conflict_fallback", "GraphModel did not flag conflict_fallback")
	store.workspace_changed.emit()
	await _settle_frames(2)
	var wb_c_lbl := _wb.find_child("WorkbenchConflictLabel", true, false) as Label
	var wb_c_btn := _wb.find_child("WorkbenchResolveConflictButton", true, false) as Button
	_check.expect(
		wb_c_lbl != null and wb_c_lbl.is_visible_in_tree() and wb_c_btn != null and wb_c_btn.is_visible_in_tree(),
		"F10 conflict banner did not become visible when workspace blocked"
	)
	store.blocked = saved_blocked
	store.workspace_changed.emit()
	await _settle_frames(2)
	_wb.call("set_shown", false, true)
	_nav_debug.call("set_shown", false)


func _suite_d_runtime_regression() -> void:
	Harness.stage = "Suite D: runtime regression after F9/F10 edits"
	_check.expect(_runtime.get_current_node_id() == &"q_3", "Expected to still be on q_3")
	var day_next := _choice_next("day")
	var silent_next := _choice_next("silent")
	_check.expect(day_next == "p_day" and silent_next == "p_silent", "Sibling branches corrupted: day=%s silent=%s" % [day_next, silent_next])
	_ctrl.select_choice(1)
	await _settle_frames(2)
	_check.expect(_runtime.get_current_node_id() == &"p_day", "Normal gameplay choice progression failed after editing")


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
	if DisplayServer.get_name() == "headless":
		root.size = Vector2i(1600, 900)
	scene_changed.emit()
	await _settle_frames(4)


func _start_q_at_choices() -> bool:
	_ctrl.play_conversation(&"q_wake")
	if not await Harness.wait_until(func() -> bool: return _panel.visible and _runtime.get_current_node_id() == &"q_1", 5.0):
		return false
	for _step in 5:
		if _runtime.get_current_node_id() == &"q_3" and not _runtime.get_available_choice_ids().is_empty():
			_panel.complete_reveal()
			await _settle_frames(5)
			return _panel.presented_choices().size() >= 3
		_panel.complete_reveal()
		_ctrl.advance_presentation()
		await _settle_frames(3)
	return _runtime.get_current_node_id() == &"q_3" and _panel.presented_choices().size() >= 3


func _choice_next(id: String) -> String:
	for ch: Dictionary in _runtime.inspect_current_choices():
		if String(ch.get("choice_id", "")) == id:
			return String(ch.get("next_id", ""))
	return ""


func _choice_text(id: String) -> String:
	for ch: Dictionary in _runtime.inspect_current_choices():
		if String(ch.get("choice_id", "")) == id:
			return String(ch.get("text", ""))
	return ""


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
	await _settle_frames(3)


func _settle_frames(count: int) -> void:
	for _i in count:
		await process_frame
