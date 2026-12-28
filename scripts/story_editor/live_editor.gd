extends CanvasLayer
## Paused editing of the actual presented line, not a second panel or a trial runner.
## The staged author app (whose whole run started in a different user data directory)
## and an ordinary desktop development run (`Entry.live_editing_allowed()`).

const Patch := preload("res://scripts/story_editor/dialogue_patch.gd")
const Store := preload("res://scripts/story_editor/draft_store.gd")
const Exchange := preload("res://scripts/story_editor/author_exchange.gd")
const RoundForm := preload("res://scripts/story_editor/live_round_form.gd")
const Form := preload("res://scripts/story_editor/author_form.gd")
const Affordance := preload("res://scripts/story_editor/line_affordance.gd")
const InlineLayout := preload("res://scripts/story_editor/inline_layout.gd")
const Chrome := preload("res://scripts/story_editor/live_editor_chrome.gd")
const ConflictPanel := preload("res://scripts/story_editor/live_conflict_panel.gd")
const MobileLayout := preload("res://scripts/ui/mobile_layout.gd")

signal closed

var store: Store
var controller: DialogueController
var ui: GameUI
var _panel: DialoguePanel
var _root: Control
var _toolbar: PanelContainer
var _status: Label
var _body: TextEdit
var _round: RoundForm
var _exchange: Exchange
var _timer: Timer
var _conflict_panel: ConflictPanel
var _buttons: Dictionary[String, Button] = {}
var _form := {}
var _open := false
var _applying := false
var _conflict_paused_world := false
var _release_when_clear := false
var _native_target: TextEdit
var _export_warning := ""
var _affordance: Affordance


func _ready() -> void:
	name = "LiveStoryEditor"
	layer = 41
	process_mode = Node.PROCESS_MODE_ALWAYS
	_panel = ui.dialogue_panel
	_root = Control.new()
	_root.name = "Controls"
	_root.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_root.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	add_child(_root)
	var theme := Chrome.make_live_theme(Form.make_font(_root.get_theme_default_font()))
	_root.theme = theme
	var chrome := Chrome.build_toolbar(_root, {
		"EditLine": _begin,
		"PreviousLine": func() -> void: _notice("请先应用、保留或放弃当前输入。" if not _form.is_empty() else controller.author_go_back()),
		"SimplifiedChinese": _chinese,
		"ResolveConflict": _open_conflict_panel,
		"ExportConflict": _export_conflict,
		"NativeInput": func() -> void: _native_edit(_body, "修改当前对白"),
		"ApplyLine": _apply,
		"KeepLine": _keep,
		"ResumeInput": _restore_input,
		"DiscardInput": _discard,
		"ExportChapter": _export,
		"ContinueGame": func() -> void: close_editor(),
	})
	_toolbar = chrome["toolbar"]
	_status = chrome["status"]
	_buttons = chrome["buttons"]
	_body = Chrome.build_body(_root, _changed)
	_round = RoundForm.new()
	_root.add_child(_round)
	_round.apply_requested.connect(_apply)
	_round.keep_requested.connect(_keep)
	_round.discard_requested.connect(_discard)
	_round.native_requested.connect(_native_edit)
	_round.changed.connect(_changed)
	_round.hide()
	_exchange = Exchange.new()
	_exchange.name = "Exchange"
	_root.add_child(_exchange)
	_exchange.edited.connect(_native_result)
	_exchange.notice.connect(_exchange_notice)
	_exchange.exported.connect(_exported)
	_timer = Timer.new()
	_timer.one_shot = true
	_timer.wait_time = 0.32
	add_child(_timer)
	_timer.timeout.connect(_save_input)
	_affordance = Affordance.new()
	_affordance.name = "LineAffordanceLayer"
	add_child(_affordance)
	_affordance.line_edit_requested.connect(func() -> void: _hint_pressed())
	_affordance.round_edit_requested.connect(func(id: String) -> void: _hint_pressed(id))
	_affordance.choice_text_edit_requested.connect(func(id: String) -> void: _hint_pressed(id, true))
	_affordance.conflict_resolve_requested.connect(_open_conflict_panel)
	_conflict_panel = ConflictPanel.new()
	_conflict_panel.theme = theme
	_conflict_panel.conflict_resolved.connect(_on_conflict_resolved)
	_conflict_panel.closed.connect(_on_conflict_panel_closed)
	add_child(_conflict_panel)
	_root.hide()
	if store != null and not store.workspace_changed.is_connected(_on_workspace_changed):
		store.workspace_changed.connect(_on_workspace_changed)
	Chrome.connect_world_signals(self, _panel, controller, ui, get_node_or_null(^"../PauseMenu"), _mark_dirty)
	_mark_dirty()


func can_open() -> bool:
	return (
		not _open
		and _panel.is_visible_in_tree()
		and not ui.fade.visible
		and not ui.backlog.is_open()
		and not ui.end_card.visible
		and not ui.check_overlay.visible
		and not _address().is_empty()
	)


func is_editing() -> bool:
	return _open


func open_editor() -> bool:
	if not can_open() or get_tree().paused:
		return false
	_open = true
	get_tree().paused = true
	controller.set_author_editing(true)
	_panel.set_author_controls(
		_begin, _begin, "接下一轮", func(id: String) -> void: _begin(id, true), "改选项文字"
	)
	controller.refresh_author_dialogue()
	_affordance.refresh(_panel, Affordance.HIDDEN, _affordance_gate())
	_root.show()
	_notice(store.blocked)
	set_process(true)
	_fit()
	return true


func close_editor() -> bool:
	if not _open:
		return true
	if _exchange.is_busy():
		# Defined behaviour while a file exchange owns this editor: nothing is freed,
		# and the release that asked for the close completes itself once the exchange
		# settles (`_maybe_release` from the exchange's three outcomes).
		_notice("文件窗口还没结束；结束后现场编辑会自动收起。")
		return false
	if not _save_input():
		# `_save_input` already put the write problem and "输入仍在画面中" on screen;
		# the text stays in this widget until a save really takes it, so a refused
		# close keeps the input instead of destroying it.
		return false
	_finish_form()
	if is_instance_valid(_conflict_panel) and _conflict_panel.visible:
		_conflict_panel.close_panel()
	_open = false
	var releasing := _release_when_clear
	_release_when_clear = false
	_root.hide()
	if is_instance_valid(_panel):
		_panel.set_author_controls()
	if is_instance_valid(controller):
		controller.set_author_editing(false)
	get_tree().paused = false
	_affordance.refresh(
		_panel,
		Affordance.HIDDEN if releasing else _affordance_state(),
		_affordance_gate()
	)
	set_process(false)
	closed.emit()
	return true


## The editor switch went off while this editor holds the world. Closes now when that is
## safe (the input saves, no file exchange is running) and returns true. Otherwise keeps
## the world and the author's input exactly as they are, remembers the request, and
## returns false: the close then completes itself when its blocker clears - the exchange
## settling (`_maybe_release`) or the author's next successful close. Freeing this editor
## at that moment would drop input that never saved and abandon a file dialog mid-flight.
func begin_release() -> bool:
	_release_when_clear = true
	return close_editor()


## The switch came back on before that deferred close ran: the author wants the tool.
func cancel_release() -> void:
	_release_when_clear = false


## A blocker may have cleared while a release waits on this editor. The close re-checks
## both blockers itself, so this can only finish the release or leave the notice up.
func _maybe_release() -> void:
	if _release_when_clear and _open:
		close_editor()


func _address(choice: String = "") -> Dictionary:
	var runtime := controller.get_runtime()
	var displayed := controller.get_current_line()
	if (
		runtime == null
		or not runtime.is_active()
		or runtime.get_current_node_id() == &""
		or displayed.get("node_id") != runtime.get_current_node_id()
		or displayed.get("conversation_id") != runtime.get_active_conversation_id()
	):
		return {}
	var conversation := String(runtime.get_active_conversation_id())
	var chapter := store.chapter_for(conversation)
	if (
		chapter.is_empty()
		or (not choice.is_empty() and StringName(choice) not in runtime.get_available_choice_ids())
	):
		return {}
	return {
		"chapter": chapter,
		"conversation": conversation,
		"node": String(runtime.get_current_node_id()),
		"choice": choice
	}


func _begin(choice: String = "", text_only: bool = false) -> void:
	if not _open or not get_tree().paused or _exchange.is_busy():
		return
	if not store.blocked.is_empty():
		_notice(store.blocked)
		return
	if L10n.current != Patch.LOCALE:
		# The unpaused controls open this editor straight onto the words, so a
		# wrong-language press has to say which button fixes it instead of
		# showing an empty status line.
		_notice("现场只编辑简中主稿；点「切到简中」后再改这一句。")
		return
	var address := _address(choice)
	if address.is_empty():
		# A press can arrive between two layout passes or after an auto-advance moved
		# the cursor; settle the panel and read once more before reporting that there
		# is nothing to edit (#395). The common press pays nothing.
		_settle_panel()
		address = _address(choice)
	if address.is_empty():
		_notice("现在没有这个可编辑的对白或选项。")
		return
	if not _form.is_empty():
		_notice("请先应用、保留或放弃当前输入。")
		return
	var saved := store.live_buffer
	var expected_kind := "body" if choice.is_empty() else ("choice_text" if text_only else "round")
	if not saved.is_empty() and (saved.get("address") != address or String(saved.get("kind", "")) != expected_kind):
		_notice("另一个位置或类型有未应用输入。可回到该处继续，或先放弃那份输入。")
		return
	if choice.is_empty() or text_only:
		_begin_body(address, saved)
	else:
		_begin_round(address, saved)
	_fit()


func _begin_body(address: Dictionary, saved: Dictionary) -> void:
	var is_choice := not String(address["choice"]).is_empty()
	var initial := store.editable_text(
		address["chapter"], address["conversation"], address["node"], address["choice"]
	)
	var before := initial if is_choice else store.live_body_anchor(address)
	_form = {
		"address": address,
		"kind": "choice_text" if is_choice else "body",
		"before": saved.get("before", before),
		"initial": initial
	}
	_body.text = String(saved.get("text", initial))
	_body.clear_undo_history()
	_body.show()
	_notice("原位改选项文字 · 应用后只刷新这一句选项。" if is_choice else "原位改字 · 应用后只刷新这一句。")
	if OS.has_feature("ios"):
		_native_edit(_body, "修改选项文字" if is_choice else "修改当前对白")
	else:
		_body.grab_focus()
		_body.grab_focus.call_deferred()


## Run a panel layout pass now instead of waiting for the next frame. Used only on the
## path where the address could not be read, so the common press pays nothing.
func _settle_panel() -> void:
	if is_instance_valid(_panel) and _panel.is_inside_tree():
		_panel.settle_now()


func _begin_round(address: Dictionary, saved: Dictionary) -> void:
	var anchor: Dictionary = saved.get("anchor", store.round_anchor(address))
	if anchor.is_empty():
		_notice("此选项已接入下一轮或没有可用去向。继续到新选项旁，可再接一轮。")
		return
	var chapter: String = address["chapter"]
	var conversation: String = address["conversation"]
	var speakers := PackedStringArray()
	for row: Dictionary in store.nodes_for(chapter, conversation):
		var id: String = row["speaker"]
		if id not in speakers:
			speakers.append(id)
	var targets := {}
	for row: Dictionary in store.choice_targets(chapter, conversation, address["node"]):
		targets[row["id"]] = "%s · %s" % [row["id"], Chrome.snippet(row["text"])]
	var option := store.editable_text(chapter, conversation, address["node"], address["choice"])
	_form = {"address": address, "kind": "round", "anchor": anchor}
	var speaker := String(controller.get_current_line().get("speaker_id", ""))
	_round.prepare(
		Chrome.snippet(option), speakers, speaker, targets, anchor["before"], saved.get("values", {})
	)
	_round.show()
	_notice("先填对白和选项，再一次接入；未应用的输入不影响游戏。")


func _apply() -> void:
	if not _open or not get_tree().paused or _form.is_empty() or _exchange.is_busy():
		return
	var address: Dictionary = _form["address"]
	if _address(address["choice"]) != address or L10n.current != Patch.LOCALE:
		_save_input()
		_notice("当前对白已改变，输入未应用。")
		return
	_applying = true
	var ok: bool
	if _form["kind"] == "body":
		ok = store.apply_live_text(address, _form["before"], _body.text)
	elif _form["kind"] == "choice_text":
		ok = store.apply_live_choice_text(address, _form["before"], _body.text)
	else:
		ok = store.apply_live_round(address, _form["anchor"], _round.capture())
	_applying = false
	if not ok:
		var problem := store.error
		if _save_input():
			_notice("未应用：" + problem)
		return
	var refreshed := controller.refresh_author_dialogue()
	_finish_form()
	_notice("已保存并应用。点「继续游戏」后沿现场对白走。" if refreshed else "已保存草稿，但无法刷新当前对白。请重新进入会话后再试。")


func _restore_input() -> void:
	var address: Variant = store.live_buffer.get("address")
	if not address is Dictionary or _address(String(address.get("choice", ""))) != address:
		_notice("未应用输入属于另一句。走到原位置再继续，或放弃这份输入。")
		return
	_begin(String(address.get("choice", "")), String(store.live_buffer.get("kind", "")) == "choice_text")


func _capture() -> Dictionary:
	if _form.is_empty():
		return store.live_buffer
	var saved := _form.duplicate(true)
	if _form["kind"] != "round":
		if _body.text == _form["initial"] and store.live_buffer.is_empty():
			return {}
		saved["text"] = _body.text
	else:
		saved["values"] = _round.capture()
	return saved


func _save_input() -> bool:
	_timer.stop()
	var pending := _capture()
	if pending == store.live_buffer:
		return true
	_applying = true
	var ok := store.save_live_buffer(pending)
	_applying = false
	if ok:
		return true
	_notice(store.save_problem() + " 输入仍在画面中；可重试或放弃。")
	return false


func _changed() -> void:
	if _open and not _form.is_empty():
		_timer.start()


func _keep() -> void:
	if not _exchange.is_busy() and _save_input():
		_finish_form()
		_notice("输入已保留，尚未接入游戏。")


func _discard() -> void:
	if _exchange.is_busy():
		return
	_applying = true
	var ok := store.live_buffer.is_empty() or store.save_live_buffer({})
	_applying = false
	if not ok:
		_notice(store.save_problem())
		return
	_finish_form()
	_notice("已放弃未应用输入；已应用对白不变。")


func _finish_form() -> void:
	_timer.stop()
	_form = {}
	_body.release_focus()
	_body.hide()
	_round.hide()


func _native_edit(input: TextEdit, caption: String) -> void:
	if OS.has_feature("ios") and not _exchange.is_busy():
		_native_target = input
		_exchange.edit_field("live", input.text, caption)


func _native_result(field: String, text: String) -> void:
	if field == "live" and _open and not _form.is_empty() and is_instance_valid(_native_target):
		_native_target.text = text
		_changed()
	_native_target = null
	_maybe_release()


func _export() -> void:
	if _exchange.is_busy() or not _save_input():
		return
	var chapter := String(_address().get("chapter", ""))
	var result := store.export_chapter(chapter)
	if result.has("error"):
		_notice(result["error"])
		return
	_export_warning = "英文 %d 项待译，候选可试玩，不是正式译文。" % result["pending"]
	if not store.live_buffer.is_empty():
		_export_warning += " 未应用输入不在包内。"
	_notice(_export_warning)
	_exchange.export_chapter(chapter, result["files"])


func _exported(digest: String, note: String) -> void:
	var suffix := (" " + _export_warning) if not digest.is_empty() and not _export_warning.is_empty() else ""
	_export_warning = ""
	_notice(note + suffix)
	_maybe_release()


## The exchange's own notices (a cancelled or refused dialog) settle it too, so a release
## waiting behind the dialog finishes here. `_notice` itself stays free of `_maybe_release`
##: it also reports save failures from inside `close_editor`, and retrying there would
## recurse instead of waiting for the author.
func _exchange_notice(text: String) -> void:
	_notice(text)
	_maybe_release()


func _chinese() -> void:
	var loc := get_node_or_null(^"/root/Loc")
	if loc != null and _form.is_empty() and not _exchange.is_busy():
		loc.call("set_locale", Patch.LOCALE)
		_notice("")


func _notice(note: String) -> void:
	var lock := Chrome.apply_toolbar_state(_buttons, _status, store, _form, L10n.current, note)
	if is_instance_valid(_panel):
		DialoguePanelInput.set_author_controls_disabled(_panel, bool(lock["disabled"]), String(lock["reason"]))


func _open_conflict_panel() -> void:
	if _conflict_panel == null or _conflict_panel.visible:
		return
	if not _open:
		if can_open() and not get_tree().paused:
			open_editor()
		elif not get_tree().paused:
			get_tree().paused = true
			_conflict_paused_world = true
	_conflict_panel.open_for_store(store, _export_conflict_save_as)


func _export_conflict() -> void:
	if not _exchange.is_busy():
		_notice(Chrome.format_export_conflict_note(store.export_conflict_draft()))


func _export_conflict_save_as() -> void:
	if not _exchange.is_busy() and store.has_exportable_changes():
		_export_warning = ""
		_exchange.export_draft(store.export_json())


func _on_conflict_resolved(action: String, _result: Dictionary) -> void:
	if _open and is_instance_valid(controller):
		controller.refresh_author_dialogue()
	_notice("安全迁移已完成，编辑已恢复。" if action == "migrate" else "已备份并丢弃冲突草稿，编辑已恢复。")
	_mark_dirty()


func _on_conflict_panel_closed() -> void:
	if _conflict_paused_world:
		_conflict_paused_world = false
		if get_tree() != null:
			get_tree().paused = false
	if not _open:
		_affordance.refresh(_panel, _affordance_state(), _affordance_gate())


func _on_workspace_changed() -> void:
	if _applying or not is_inside_tree() or is_queued_for_deletion():
		return
	if _open:
		if _form.is_empty() and is_instance_valid(controller):
			controller.refresh_author_dialogue()
		_notice("")
	else:
		_mark_dirty()


func _affordance_gate() -> Dictionary: return Chrome.edit_gate(store, _form, _address(), L10n.current)
var _layout := InlineLayout.new()
func _fit() -> void: _layout.fit(_root, _toolbar, _body, _round, _panel)


func _process(_delta: float) -> void:
	if not is_inside_tree() or is_queued_for_deletion():
		set_process(false)
		return
	if _open:
		_fit()
	else:
		set_process(false)
		_affordance.sync(_panel, _affordance_state(), _affordance_gate())


func _mark_dirty() -> void:
	if not is_inside_tree() or is_queued_for_deletion() or _open:
		return
	_affordance.sync(_panel, _affordance_state(), _affordance_gate())


func _affordance_state() -> StringName:
	if _open or not is_inside_tree() or get_tree() == null or get_tree().paused:
		return Affordance.HIDDEN
	if not can_open():
		return Affordance.CHIP
	return Affordance.ON_LINE


func _hint_pressed(choice: String = "", text_only: bool = false) -> void:
	if _affordance_state() != Affordance.ON_LINE:
		return
	if not store.blocked.is_empty():
		_open_conflict_panel()
		return
	if open_editor():
		_begin(choice, text_only)


func _unhandled_input(event: InputEvent) -> void:
	if not _open or (is_instance_valid(_conflict_panel) and _conflict_panel.visible):
		return
	get_viewport().set_input_as_handled()
	if event.is_action_pressed(&"ui_cancel") and not event.is_echo():
		if _form.is_empty():
			close_editor()
		else:
			_keep()


func _notification(what: int) -> void:
	if what in [NOTIFICATION_APPLICATION_PAUSED, NOTIFICATION_WM_CLOSE_REQUEST] and _open:
		if not _save_input():
			push_warning("StoryEditor: live input was not saved before leaving the background")


func _exit_tree() -> void:
	if store != null and store.workspace_changed.is_connected(_on_workspace_changed):
		store.workspace_changed.disconnect(_on_workspace_changed)
	if not _open and not _conflict_paused_world:
		return
	if _open:
		if not _save_input():
			push_warning("StoryEditor: live input was not saved while leaving the tree (%s)" % store.save_problem())
		_open = false
		_finish_form()
		if is_instance_valid(_panel) and _panel.is_inside_tree():
			_panel.set_author_controls()
		if is_instance_valid(controller) and controller.is_inside_tree() and get_tree() != null:
			controller.set_author_editing(false)
	_conflict_paused_world = false
	if get_tree() != null:
		get_tree().paused = false
	closed.emit()
