extends SceneTree
## Regression tests for Story Workbench unsaved-edit protection, batch saving,
## close/shutdown/undo guards, patch write failures, live-workspace parity with
## F9 LiveStoryEditor, re-entrancy guards, and 1280x720 / 1600x900 layout safety.
## Drives real UI controls (`TextEdit`, `LineEdit`, `OptionButton`, `Button`).
## Requires an isolated `XDG_DATA_HOME` and `-- --dev-run`.

const Harness := preload("res://tests/test_harness.gd")
const Main := preload("res://scenes/main/main.tscn")
const Entry := preload("res://scripts/ui/debug_entry.gd")
const StoryEntry := preload("res://scripts/ui/story_editor_entry.gd")
const Bootstrap := preload("res://scripts/story_editor/bootstrap.gd")
const Bundle := preload("res://scripts/debug/workbench_patch_bundle.gd")

var _check := Harness.Checker.new()
var _world: Node
var _settings: Node
var _session: Node
var _manager: Node
var _wb: CanvasLayer
var _prev_locale := ""


func _initialize() -> void:
	Harness.arm_watchdog(self, 180.0, "debug_story_workbench_test.gd")
	call_deferred("_run")


func _run() -> void:
	if not _check.expect(
		OS.get_environment("XDG_DATA_HOME").is_absolute_path()
			and OS.get_user_data_dir().begins_with(OS.get_environment("XDG_DATA_HOME") + "/"),
		"Use an isolated test data directory"
	):
		Harness.finish(self, _check.failures, "")
		return
	Harness.ensure_state_autoloads(self)
	Harness.clear_session_state(self)
	_settings = Harness.ensure_autoload(self, "Settings", "res://scripts/autoload/settings_manager.gd")
	_session = Harness.ensure_autoload(self, "Session", "res://scripts/ui/game_session.gd")
	StoryEntry.window_forced = 1
	StoryEntry.debug_run = true
	await _boot_world()

	_prev_locale = L10n.current
	var dctrl := _world.get_node_or_null(^"DialogueController") as DialogueController
	L10n.set_locale("zh-CN")
	if dctrl != null:
		dctrl.apply_locale("zh-CN")

	Harness.stage = "install DebugMode and open Story Workbench via real UI buttons"
	_press(Entry.key_for(&"panel"))
	var installed := await Harness.wait_until(func() -> bool: return Entry.installed(root) != null, 4.0)
	if not _check.expect(installed, "F10 did not install DebugMode"):
		Harness.finish(self, _check.failures, "")
		return
	_manager = Entry.installed(root)
	var wb_btn := _find_button(_manager, "打开剧情工作台（节点 / 选项 / 补丁）")
	_wb = _manager.get_node_or_null(^"DebugStoryWorkbench") as CanvasLayer
	if not _check.expect(wb_btn != null and _wb != null, "Story Workbench button or node missing"):
		Harness.finish(self, _check.failures, "")
		return
	wb_btn.pressed.emit()
	await process_frame
	_check.expect(bool(_wb.call("is_shown")), "Workbench did not open")
	_check.expect(bool(_wb.call("select_address", "prologue", "q_wake", "q_1")), "Failed to select q_1")
	await process_frame

	var store: RefCounted = Bootstrap.shared_live_workspace()
	var body_edit := _find_node(_wb, "BodyEdit") as TextEdit
	var node_pick := _find_node(_wb, "NodePick") as OptionButton
	var conv_pick := _find_node(_wb, "ConversationPick") as OptionButton
	var chapter_pick := _find_node(_wb, "ChapterPick") as OptionButton
	var confirm_overlay := _find_node(_wb, "UnsavedConfirmOverlay") as ColorRect
	var confirm_msg := _find_node(_wb, "ConfirmMessageLabel") as Label
	var confirm_save := _find_node(_wb, "ConfirmSaveButton") as Button
	var confirm_discard := _find_node(_wb, "ConfirmDiscardButton") as Button
	var confirm_cancel := _find_node(_wb, "ConfirmCancelButton") as Button
	var sync_btn := _find_node(_wb, "SyncLiveButton") as Button
	var undo_btn := _find_node(_wb, "UndoButton") as Button
	var close_btn := _find_node(_wb, "CloseWorkbenchButton") as Button
	var save_all_btn := _find_node(_wb, "SaveAllButton") as Button
	var notice_lbl := _find_node(_wb, "WorkbenchNotice") as Label
	var status_lbl := _find_node(_wb, "StatusLayers") as Label
	if not _check.expect(
		body_edit != null and node_pick != null and conv_pick != null and chapter_pick != null
			and confirm_overlay != null and confirm_save != null and confirm_discard != null
			and confirm_cancel != null and sync_btn != null and undo_btn != null
			and close_btn != null and save_all_btn != null and notice_lbl != null and status_lbl != null,
		"Workbench UI controls are incomplete"
	):
		Harness.finish(self, _check.failures, "")
		return

	var orig_q1 := String(store.call("editable_text", "prologue", "q_wake", "q_1", ""))
	var q3_idx := _meta_index(node_pick, "q_3")
	_check.expect(q3_idx >= 0, "Could not find q_3 in NodePick")

	# 1. Edit body -> switch node -> Cancel keeps body and node intact.
	Harness.stage = "1. body dirty + node switch + cancel preserves input"
	_set_body(body_edit, "未保存正文-取消测试。")
	_check.expect(bool(_wb.call("has_unsaved_changes")), "Body edit did not mark dirty")
	_check.expect(not save_all_btn.disabled, "SaveAllButton stayed disabled while dirty")
	node_pick.item_selected.emit(q3_idx)
	await process_frame
	_check.expect(confirm_overlay.visible, "Confirm overlay did not open on node switch")
	_check.expect(confirm_msg.text.contains("对白正文"), "Confirm message did not mention body")
	confirm_cancel.pressed.emit()
	await process_frame
	_check.expect(not confirm_overlay.visible, "Cancel did not close confirm overlay")
	_check.expect(String(_wb.get("_node")) == "q_1", "Cancel switched away from q_1")
	_check.expect(body_edit.text == "未保存正文-取消测试。", "Cancel lost unsaved body text")

	# 2. Edit body -> switch node -> Discard drops draft and switches cleanly.
	Harness.stage = "2. body dirty + node switch + discard switches cleanly"
	node_pick.item_selected.emit(q3_idx)
	await process_frame
	_check.expect(confirm_overlay.visible, "Confirm overlay missing before discard")
	confirm_discard.pressed.emit()
	await process_frame
	_check.expect(String(_wb.get("_node")) == "q_3", "Discard did not switch to q_3")
	_check.expect(String(store.call("editable_text", "prologue", "q_wake", "q_1", "")) == orig_q1, "Discard mutated store")

	# 3 & 8. Edit body while live dialogue plays -> switch node -> Save -> verify consistency.
	Harness.stage = "3 & 8. body dirty + save & switch keeps live/store/journal/patch consistent"
	_check.expect(bool(_wb.call("select_address", "prologue", "q_wake", "q_1")), "Could not return to q_1")
	if dctrl != null:
		dctrl.play_conversation(&"q_wake")
		await process_frame
	_set_body(body_edit, "工作台保护-保存并切换。")
	node_pick.item_selected.emit(q3_idx)
	await process_frame
	_check.expect(confirm_overlay.visible, "Confirm overlay missing before save-and-switch")
	confirm_save.pressed.emit()
	await process_frame
	_check.expect(String(_wb.get("_node")) == "q_3", "Save-and-continue did not switch to q_3")
	_check.expect(
		String(store.call("editable_text", "prologue", "q_wake", "q_1", "")) == "工作台保护-保存并切换。",
		"Store did not receive saved body"
	)
	_check.expect(
		String(Bootstrap.shared_live_workspace().call("editable_text", "prologue", "q_wake", "q_1", ""))
			== "工作台保护-保存并切换。",
		"Shared workspace diverged from F9 store"
	)
	if dctrl != null:
		var live_line := String(dctrl.get_current_line().get("text", ""))
		_check.expect(live_line == "工作台保护-保存并切换。", "Live DialogueController did not refresh: %s" % live_line)
	_check.expect(int(Bundle.journal_sequence(store)) >= 1, "Draft journal sequence did not advance")
	_check.expect(
		FileAccess.file_exists(Bundle.STORY_PATCH_LATEST)
			and FileAccess.get_file_as_string(Bundle.STORY_PATCH_LATEST).contains("工作台保护-保存并切换。"),
		"Session patch JSON missing saved body"
	)
	var live_graph: DialogueGraph = store.call("graph_override", "prologue", "zh-CN")
	_check.expect(live_graph != null, "Live graph override missing for prologue")

	# 4. Multiple dirty choices + move/body save preservation + chapter switch confirm & batch save.
	Harness.stage = "4. multi-choice dirty edits preserved across rebuilds and chapter switch"
	var edit_who := _find_node(_wb, "ChoiceText_who") as LineEdit
	var edit_day := _find_node(_wb, "ChoiceText_day") as LineEdit
	if _check.expect(edit_who != null and edit_day != null, "Expected q_3 choice LineEdits"):
		_set_line(edit_who, "选项甲-未保存")
		_set_line(edit_day, "选项乙-未保存")
		_check.expect((_wb.call("get_dirty_fields") as Array).size() == 2, "Expected 2 dirty choice fields")
		# Moving a choice rebuilds rows; both dirty texts must survive.
		_check.expect(bool(_wb.call("move_choice_live", "day", -1)), "Choice reorder failed")
		await process_frame
		edit_who = _find_node(_wb, "ChoiceText_who") as LineEdit
		edit_day = _find_node(_wb, "ChoiceText_day") as LineEdit
		_check.expect(
			edit_who != null and edit_who.text == "选项甲-未保存"
				and edit_day != null and edit_day.text == "选项乙-未保存",
			"Choice reorder wiped unsaved choice edits"
		)
		# Saving only body must also keep both dirty choices intact.
		var body_res: Dictionary = _wb.call("save_body_text", "q_3 正文更新（保留选项草稿）")
		_check.expect(bool(body_res.get("ok", false)), "Body save failed during choice draft preservation test")
		await process_frame
		edit_who = _find_node(_wb, "ChoiceText_who") as LineEdit
		edit_day = _find_node(_wb, "ChoiceText_day") as LineEdit
		_check.expect(
			edit_who != null and edit_who.text == "选项甲-未保存"
				and edit_day != null and edit_day.text == "选项乙-未保存",
			"Saving body wiped unsaved choice edits"
		)
		var corridor_idx := _meta_index(chapter_pick, "corridor")
		_check.expect(corridor_idx >= 0, "Could not find corridor in ChapterPick")
		chapter_pick.item_selected.emit(corridor_idx)
		await process_frame
		_check.expect(confirm_overlay.visible, "Chapter switch did not trigger confirm for dirty choices")
		_check.expect(
			confirm_msg.text.contains("选项 who") and confirm_msg.text.contains("选项 day"),
			"Confirm message missed dirty choice names: %s" % confirm_msg.text
		)
		confirm_cancel.pressed.emit()
		await process_frame
		_check.expect(String(_wb.get("_chapter")) == "prologue", "Cancel switched chapter")
		_check.expect(edit_who.text == "选项甲-未保存" and edit_day.text == "选项乙-未保存", "Cancel lost dirty choices")
		# Trigger chapter switch again and batch-save both.
		chapter_pick.item_selected.emit(corridor_idx)
		await process_frame
		confirm_save.pressed.emit()
		await process_frame
		_check.expect(String(_wb.get("_chapter")) == "corridor", "Batch save did not switch to corridor")
		_check.expect(
			String(store.call("editable_text", "prologue", "q_wake", "q_3", "who")) == "选项甲-未保存"
				and String(store.call("editable_text", "prologue", "q_wake", "q_3", "day")) == "选项乙-未保存",
			"Batch save did not persist both choice edits"
		)
		var patch_text := FileAccess.get_file_as_string(Bundle.STORY_PATCH_LATEST)
		_check.expect(
			patch_text.contains("选项甲-未保存") and patch_text.contains("选项乙-未保存"),
			"Patch JSON missing batch-saved choice edits"
		)

	# 5. Close button, direct visible=false, and DebugMode shutdown all require confirmation.
	Harness.stage = "5. close button, direct hide, and DebugMode shutdown require confirmation"
	_check.expect(bool(_wb.call("select_address", "prologue", "q_wake", "q_3")), "Failed to return to q_3")
	_set_body(body_edit, "关闭保护测试。")
	close_btn.pressed.emit()
	await process_frame
	_check.expect(bool(_wb.call("is_shown")) and confirm_overlay.visible, "Close button bypassed confirm")
	confirm_cancel.pressed.emit()
	await process_frame
	_check.expect(bool(_wb.call("is_shown")) and body_edit.text == "关闭保护测试。", "Cancel close lost body")
	# Direct CanvasLayer hide interception
	_wb.visible = false
	await process_frame
	_check.expect(bool(_wb.call("is_shown")) and confirm_overlay.visible, "Direct visible=false bypassed confirm")
	confirm_cancel.pressed.emit()
	await process_frame
	# DebugMode shutdown button interception
	var shutdown_btn := _find_button(_manager, "关闭调试模式")
	if _check.expect(shutdown_btn != null, "Shutdown button missing"):
		shutdown_btn.pressed.emit()
		await process_frame
		_check.expect(Entry.installed(root) != null and confirm_overlay.visible, "Shutdown bypassed confirm")
		confirm_cancel.pressed.emit()
		await process_frame
		_check.expect(Entry.installed(root) != null and body_edit.text == "关闭保护测试。", "Cancel shutdown lost edit")

	# 6. Sync live button & incoming line_presented while dirty.
	Harness.stage = "6. sync live and live dialogue advance respect dirty state"
	if dctrl != null:
		dctrl.jump_to_node_debug(&"q_wake", &"q_1")
		await process_frame
	_check.expect(String(_wb.get("_node")) == "q_3", "Live line advance overwrote dirty workbench node")
	_check.expect(body_edit.text == "关闭保护测试。", "Live line advance overwrote unsaved body")
	sync_btn.pressed.emit()
	await process_frame
	_check.expect(confirm_overlay.visible, "SyncLiveButton bypassed confirm while dirty")
	confirm_cancel.pressed.emit()
	await process_frame
	_check.expect(String(_wb.get("_node")) == "q_3" and body_edit.text == "关闭保护测试。", "Cancel sync lost state")
	sync_btn.pressed.emit()
	await process_frame
	confirm_discard.pressed.emit()
	await process_frame
	if dctrl != null:
		_check.expect(String(_wb.get("_node")) == "q_1", "Discard sync did not jump workbench to live q_1")

	# 7. Save failures keep workbench open, keep input, and refuse partial commits.
	Harness.stage = "7. save failures preserve input (blank, locale, atomic batch, patch IO)"
	_check.expect(bool(_wb.call("select_address", "prologue", "q_wake", "q_3")), "Could not select q_3 for failure tests")
	# 7a: Blank body
	_set_body(body_edit, "   ")
	close_btn.pressed.emit()
	await process_frame
	confirm_save.pressed.emit()
	await process_frame
	_check.expect(bool(_wb.call("is_shown")), "Blank body save closed workbench")
	_check.expect(body_edit.text == "   ", "Blank body save cleared user input")
	_check.expect(notice_lbl.text.contains("未应用"), "Blank body failure did not show error notice")
	# 7b: Atomic batch pre-validation (valid body + blank choice -> zero commits)
	_set_body(body_edit, "不应部分写入的正文")
	var fail_choice := _find_node(_wb, "ChoiceText_who") as LineEdit
	if _check.expect(fail_choice != null, "Missing ChoiceText_who for atomic test"):
		_set_line(fail_choice, "  ")
		save_all_btn.pressed.emit()
		await process_frame
		_check.expect(
			String(store.call("editable_text", "prologue", "q_wake", "q_3", "")) != "不应部分写入的正文",
			"Atomic batch validation committed body despite blank choice"
		)
		_check.expect(body_edit.text == "不应部分写入的正文" and fail_choice.text == "  ", "Batch failure cleared inputs")
		_set_line(fail_choice, String(store.call("editable_text", "prologue", "q_wake", "q_3", "who")))
	# 7c: Non-zh-CN locale failure
	L10n.set_locale("en")
	close_btn.pressed.emit()
	await process_frame
	confirm_save.pressed.emit()
	await process_frame
	_check.expect(bool(_wb.call("is_shown")), "Non-zh-CN save closed workbench")
	_check.expect(body_edit.text == "不应部分写入的正文", "Locale error cleared body")
	_check.expect(notice_lbl.text.contains("zh-CN"), "Locale error notice missing zh-CN")
	L10n.set_locale("zh-CN")
	# 7d: Real session patch write IO failure
	var blocker_path := "user://wb_patch_blocker"
	var blocker_file := FileAccess.open(blocker_path, FileAccess.WRITE)
	if blocker_file != null:
		blocker_file.store_string("not a directory")
		blocker_file.close()
	_wb.call("set_session_patch_path", blocker_path.path_join("sub/patch.json"))
	close_btn.pressed.emit()
	await process_frame
	confirm_save.pressed.emit()
	await process_frame
	_check.expect(bool(_wb.call("is_shown")), "Patch write failure closed workbench")
	_check.expect(String(_wb.call("get_status_summary")["patch_error"]) != "", "Patch error was not recorded")
	_check.expect(status_lbl.text.contains("写入失败"), "StatusLayers did not report patch write failure")
	_wb.call("set_session_patch_path", "")
	DirAccess.remove_absolute(ProjectSettings.globalize_path(blocker_path))
	var retry_res: Dictionary = _wb.call("save_all_dirty")
	_check.expect(
		bool(retry_res.get("ok", false))
			and String(_wb.call("get_status_summary")["patch_error"]).is_empty(),
		"Retrying save_all_dirty after clearing patch blocker failed: %s" % str(retry_res)
	)

	# 9. Undo cannot silently overwrite unsaved edits.
	Harness.stage = "9. undo protection with cancel, save-first, and discard"
	_check.expect(bool(store.call("can_undo")), "Expected undo history to be non-empty")
	_set_body(body_edit, "撤销前未保存正文")
	undo_btn.pressed.emit()
	await process_frame
	_check.expect(confirm_overlay.visible, "Undo bypassed confirm with unsaved input")
	confirm_cancel.pressed.emit()
	await process_frame
	_check.expect(body_edit.text == "撤销前未保存正文", "Cancel undo lost unsaved input")
	# Save-first during undo saves without undoing history.
	undo_btn.pressed.emit()
	await process_frame
	_check.expect(confirm_save.text.contains("不撤销"), "Undo confirm button did not explain save-without-undo")
	confirm_save.pressed.emit()
	await process_frame
	_check.expect(
		String(store.call("editable_text", "prologue", "q_wake", "q_3", "")) == "撤销前未保存正文",
		"Save-first on undo did not persist text or unexpectedly undid"
	)
	_set_body(body_edit, "即将放弃并撤销")
	undo_btn.pressed.emit()
	await process_frame
	confirm_discard.pressed.emit()
	await process_frame
	_check.expect(
		String(store.call("editable_text", "prologue", "q_wake", "q_3", "")) != "撤销前未保存正文",
		"Discard-and-undo did not execute undo"
	)

	# 10. Rapid switching and duplicate confirm clicks never double-save or lose input.
	Harness.stage = "10. rapid switching and duplicate confirm signals"
	var q1_idx := _meta_index(node_pick, "q_1")
	_set_body(body_edit, "并发防重测试正文")
	node_pick.item_selected.emit(q1_idx)
	conv_pick.item_selected.emit(0)
	node_pick.item_selected.emit(q1_idx)
	await process_frame
	_check.expect(confirm_overlay.visible and body_edit.text == "并发防重测试正文", "Rapid switching lost edit")
	var seq_before := int(Bundle.journal_sequence(store))
	confirm_save.pressed.emit()
	confirm_save.pressed.emit()
	await process_frame
	var seq_after := int(Bundle.journal_sequence(store))
	_check.expect(seq_after == seq_before + 1, "Duplicate confirm emitted extra saves: %d -> %d" % [seq_before, seq_after])
	_check.expect(String(_wb.get("_node")) == "q_1", "Confirmed node switch did not land on q_1")

	# Layout verification at 1280x720 and 1600x900 (panel + confirm modal).
	Harness.stage = "layout checks at 1280x720 and 1600x900"
	_check.expect(bool(_wb.call("select_address", "prologue", "q_wake", "q_3")), "Could not select q_3 for layout checks")
	var panel := _find_node(_wb, "StoryWorkbenchPanel") as Control
	var confirm_panel := _find_node(_wb, "UnsavedConfirmPanel") as Control
	var debug_panel := _manager.get_node_or_null(^"DebugPanel/PanelBox") as Control
	var orig_size := root.size
	for res: Vector2i in [Vector2i(1280, 720), Vector2i(1600, 900)]:
		root.size = res
		_wb.call("_fit_panel")
		_set_body(body_edit, "布局校验-未保存")
		node_pick.item_selected.emit(q1_idx)
		await process_frame
		await process_frame
		var vp := Vector2(res)
		var pr := panel.get_global_rect()
		var cr := confirm_panel.get_global_rect()
		_check.expect(
			pr.position.x >= 0.0 and pr.position.y >= 0.0 and pr.end.x <= vp.x and pr.end.y <= vp.y,
			"StoryWorkbenchPanel overflows %s: %s" % [res, pr]
		)
		if debug_panel != null:
			_check.expect(
				not pr.intersects(debug_panel.get_global_rect()),
				"StoryWorkbenchPanel overlaps DebugPanel at %s" % res
			)
		var choices_scroll := _find_node(_wb, "ChoicesScroll") as Control
		for inner: Control in [body_edit, choices_scroll]:
			if _check.expect(inner != null, "Expected inner control for layout check"):
				var ir := inner.get_global_rect()
				_check.expect(
					ir.size.y > 40.0 and ir.position.x >= pr.position.x - 1.0
						and ir.end.x <= pr.end.x + 1.0 and ir.position.y >= pr.position.y - 1.0
						and ir.end.y <= pr.end.y + 1.0,
					"%s clipped or collapsed at %s: %s vs %s" % [inner.name, res, ir, pr]
				)
		_check.expect(
			cr.position.x >= 0.0 and cr.position.y >= 0.0 and cr.end.x <= vp.x and cr.end.y <= vp.y,
			"UnsavedConfirmPanel overflows %s: %s" % [res, cr]
		)
		for b: Button in [confirm_save, confirm_discard, confirm_cancel]:
			var br := b.get_global_rect()
			_check.expect(
				br.position.x >= cr.position.x - 1.0 and br.end.x <= cr.end.x + 1.0
					and br.position.y >= cr.position.y - 1.0 and br.end.y <= cr.end.y + 1.0,
				"Confirm button %s clipped at %s: %s vs %s" % [b.name, res, br, cr]
			)
		confirm_cancel.pressed.emit()
		await process_frame
	root.size = orig_size

	# Clean up test mutations & close cleanly.
	_wb.call("_clear_unsaved_inputs")
	while bool(store.call("can_undo")):
		store.call("undo")
	store.call("save_editor_state")
	if dctrl != null:
		if dctrl.get_runtime() != null and dctrl.get_runtime().is_active():
			dctrl.get_runtime().abort_debug()
		if dctrl.is_busy():
			DialoguePresentationHelper.close_presentation(dctrl)
		dctrl.apply_locale(_prev_locale)
	L10n.set_locale(_prev_locale)
	_wb.call("set_shown", false, true)
	Entry.shutdown(root)
	await process_frame
	StoryEntry.window_forced = -1
	paused = false
	_world.queue_free()
	await process_frame
	Harness.finish(self, _check.failures, "Story Workbench protects all unsaved edits across every transition, save failure, undo, and resolution")


func _boot_world() -> void:
	_world = Main.instantiate()
	var opening := _world.get_node(^"OpeningSequence") as OpeningSequence
	opening.autostart = false
	root.add_child(_world)
	current_scene = _world
	opening.allow_player_control()
	_world.get_node(^"InnerVoiceDirector").set_process(false)
	await process_frame
	await process_frame


func _press(key: Key) -> void:
	var down := InputEventKey.new()
	down.keycode = key
	down.physical_keycode = key
	down.pressed = true
	root.push_input(down, true)
	var up := InputEventKey.new()
	up.keycode = key
	up.physical_keycode = key
	up.pressed = false
	root.push_input(up, true)


func _set_body(edit: TextEdit, value: String) -> void:
	edit.text = value
	edit.text_changed.emit()


func _set_line(edit: LineEdit, value: String) -> void:
	edit.text = value
	edit.text_changed.emit(value)


func _meta_index(btn: OptionButton, want: String) -> int:
	for i in btn.item_count:
		if String(btn.get_item_metadata(i)) == want:
			return i
	return -1


func _find_button(node: Node, text: String) -> Button:
	if node is Button and (node as Button).text == text:
		return node
	for child in node.get_children():
		var found := _find_button(child, text)
		if found != null:
			return found
	return null


func _find_node(node: Node, target_name: String) -> Node:
	if String(node.name) == target_name:
		return node
	for child in node.get_children():
		var found := _find_node(child, target_name)
		if found != null:
			return found
	return null
