extends CanvasLayer
## Paused editing of the actual presented line, not a second panel or a trial runner.
## The staged author app (whose whole run started in a different user data directory)
## and an ordinary desktop development run (`Entry.live_editing_allowed()`).

const Patch := preload("res://scripts/story_editor/dialogue_patch.gd")
const Store := preload("res://scripts/story_editor/draft_store.gd")
const Exchange := preload("res://scripts/story_editor/author_exchange.gd")
const RoundForm := preload("res://scripts/story_editor/live_round_form.gd")
const Form := preload("res://scripts/story_editor/author_form.gd")
const KeyboardArea := preload("res://scripts/story_editor/keyboard_area.gd")
const Affordance := preload("res://scripts/story_editor/line_affordance.gd")
const MobileLayout := preload("res://scripts/ui/mobile_layout.gd")

## Emitted whenever this editor really stops editing - a successful close, or the world
## taking it away in `_exit_tree()` - so the bootstrap can finish a release it refused to
## fake while an exchange ran or the input would not save.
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
var _buttons: Dictionary[String, Button] = {}
var _form := {}
var _open := false
var _release_when_clear := false
var _native_target: TextEdit
var _export_warning := ""
## The unpaused layer (#395): with the mode on the controls sit on the dialogue itself
## while the game runs - one click from the words to the edit they name - in its own
## Control (`line_affordance.gd`) on this CanvasLayer, absent from a player's package
## and standing down the moment the paused toolbar takes over.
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
	var theme := Theme.new()
	theme.default_font = Form.make_font(_root.get_theme_default_font())
	theme.default_font_size = 18
	_root.theme = theme
	_build_toolbar()
	_build_body()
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
	_affordance.line_edit_requested.connect(_hint_line_pressed)
	_affordance.round_edit_requested.connect(_hint_round_pressed)
	_root.hide()
	# The unpaused controls follow the world, not a frame loop (#395): every fact they
	# depend on is announced by the node that owns it - the controller presents a line,
	# the panel ends a layout pass, the window resizes - and `_mark_dirty()` re-places
	# them once. Nothing here is polled, so a running game pays nothing for the editor
	# being installed, and no button is hidden and re-shown under the player's hand.
	_panel.layout_settled.connect(_mark_dirty)
	_panel.visibility_changed.connect(_mark_dirty)
	_panel.choices_presented.connect(_mark_dirty)
	controller.line_presented.connect(func(_line: Dictionary) -> void: _mark_dirty())
	controller.author_line_refreshed.connect(_mark_dirty)
	get_viewport().size_changed.connect(_mark_dirty)
	# The editing form fills the window, so a resize has to re-fit it; the unpaused
	# controls take their placement from the panel, which announces its own layout.
	get_viewport().size_changed.connect(_fit)
	# The line (or the pause entry) already on screen when the mode is switched on is the
	# first thing the controls have to stand on: nothing will announce it, because
	# nothing about it changed. One placement now, then only on the next announcement.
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
	_panel.set_author_controls(_begin, _begin, "编辑")
	controller.refresh_author_dialogue()
	_affordance.refresh(_panel, Affordance.HIDDEN)
	_root.show()
	_notice(store.blocked)
	# The paused form follows the window, not a frame loop: placed now, and then only
	# when something announces a change (`_mark_dirty`), never by polling.
	set_process(false)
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
	_open = false
	var releasing := _release_when_clear
	_release_when_clear = false
	_root.hide()
	if is_instance_valid(_panel):
		_panel.set_author_controls()
	if is_instance_valid(controller):
		controller.set_author_editing(false)
	get_tree().paused = false
	# A release that turned the mode off must not flash the layer back up in the frame
	# before the bootstrap frees this node; a normal close hands the line back.
	_affordance.refresh(
		_panel,
		Affordance.HIDDEN if releasing else _affordance_state()
	)
	# The paused form is gone and the unpaused one is back on the line (placed just
	# above). Nothing polls from here.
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


func _begin(choice: String = "") -> void:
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
		# The address is read from the controller's own cursor and the panel's line; a
		# press can arrive on a frame where the panel is between two layout passes or the
		# controller has already presented a newer line (an auto-advance, a finished
		# reveal). Those settle without adding frames to the widget the press just went
		# through, so settle, reload, and read the address again before reporting that
		# there is nothing to edit (#395).
		_settle_panel()
		address = _address(choice)
	if address.is_empty():
		_notice("现在没有这个可编辑的对白或选项。")
		return
	if not _form.is_empty():
		_notice("请先应用、保留或放弃当前输入。")
		return
	var saved := store.live_buffer
	if not saved.is_empty() and saved.get("address") != address:
		_notice("另一个位置有未应用输入。可回到该句继续，或先放弃那份输入。")
		return
	if choice.is_empty():
		_begin_body(address, saved)
	else:
		_begin_round(address, saved)
	_fit()


func _begin_body(address: Dictionary, saved: Dictionary) -> void:
	var before := store.live_body_anchor(address)
	var initial := store.editable_text(
		address["chapter"], address["conversation"], address["node"], ""
	)
	_form = {
		"address": address,
		"kind": "body",
		"before": saved.get("before", before),
		"initial": initial
	}
	_body.text = String(saved.get("text", initial))
	_body.clear_undo_history()
	_body.show()
	_notice("原位改字 · 应用后只刷新这一句。")
	if OS.has_feature("ios"):
		_native_edit(_body, "修改当前对白")
	else:
		_body.grab_focus()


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
		targets[row["id"]] = "%s · %s" % [row["id"], _snippet(row["text"])]
	var option := store.editable_text(chapter, conversation, address["node"], address["choice"])
	_form = {"address": address, "kind": "round", "anchor": anchor}
	var speaker := String(controller.get_current_line().get("speaker_id", ""))
	_round.prepare(
		_snippet(option), speakers, speaker, targets, anchor["before"], saved.get("values", {})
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
	var ok: bool
	if _form["kind"] == "body":
		ok = store.apply_live_text(address, _form["before"], _body.text)
	else:
		ok = store.apply_live_round(address, _form["anchor"], _round.capture())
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
	_begin(String(address.get("choice", "")))


func _capture() -> Dictionary:
	if _form.is_empty():
		return store.live_buffer
	var saved := _form.duplicate(true)
	if _form["kind"] == "body":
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
	if store.save_live_buffer(pending):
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
	if not store.live_buffer.is_empty() and not store.save_live_buffer({}):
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
	_notice(note + (" " + _export_warning if not digest.is_empty() else ""))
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
	var chinese := L10n.current == Patch.LOCALE
	var writing := not _form.is_empty()
	var body: bool = _form.get("kind") == "body"
	var buffered := not store.live_buffer.is_empty()
	_buttons["SimplifiedChinese"].visible = not chinese and not writing
	_buttons["EditLine"].visible = chinese and not writing and store.blocked.is_empty()
	_buttons["ApplyLine"].visible = body
	_buttons["KeepLine"].visible = body
	_buttons["NativeInput"].visible = body and OS.has_feature("ios")
	_buttons["ResumeInput"].visible = buffered and not writing
	_buttons["DiscardInput"].visible = body or (buffered and not writing)
	_buttons["ExportChapter"].disabled = not store.blocked.is_empty()
	if note.is_empty():
		note = "双击原对白框改字，或点原选项旁「编辑」接下一轮。" if chinese else "现场只编辑简中主稿。英文保留现有译文，先切到简中再改。"
	_status.text = note
	_status.tooltip_text = note


func _build_toolbar() -> void:
	_toolbar = PanelContainer.new()
	_toolbar.name = "AuthorBar"
	var style := MenuStyle.panel_style()
	for side in [SIDE_LEFT, SIDE_RIGHT, SIDE_TOP, SIDE_BOTTOM]:
		style.set_content_margin(side, 8.0)
	_toolbar.add_theme_stylebox_override(&"panel", style)
	_root.add_child(_toolbar)
	var column := VBoxContainer.new()
	_toolbar.add_child(column)
	var row := HFlowContainer.new()
	column.add_child(row)
	var mark := Label.new()
	mark.text = "现场编辑 · 作者进度"
	mark.add_theme_color_override(&"font_color", MenuStyle.ACCENT)
	row.add_child(mark)
	_button(row, "EditLine", "改当前句", _begin)
	_button(row, "SimplifiedChinese", "切到简中", _chinese)
	_button(row, "NativeInput", "系统输入法", func() -> void: _native_edit(_body, "修改当前对白"))
	_button(row, "ApplyLine", "应用改字", _apply)
	_button(row, "KeepLine", "保留输入", _keep)
	_button(row, "ResumeInput", "继续未应用输入", _restore_input)
	_button(row, "DiscardInput", "放弃输入", _discard)
	_button(row, "ExportChapter", "导出整章", _export)
	_button(row, "ContinueGame", "继续游戏", func() -> void: close_editor())
	_status = Label.new()
	_status.name = "Status"
	_status.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_status.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	_status.max_lines_visible = 3
	_status.add_theme_color_override(&"font_color", MenuStyle.PAGE_TEXT)
	column.add_child(_status)


func _build_body() -> void:
	_body = TextEdit.new()
	_body.name = "InlineBody"
	_body.wrap_mode = TextEdit.LINE_WRAPPING_BOUNDARY
	_body.editable = not OS.has_feature("ios")
	_body.placeholder_text = "在原对白框内输入正文"
	var style := StyleBoxFlat.new()
	style.bg_color = Color("fff8e8")
	style.border_color = MenuStyle.EMBER
	style.set_border_width_all(1)
	style.set_content_margin_all(5.0)
	for state in [&"normal", &"focus", &"read_only"]:
		_body.add_theme_stylebox_override(state, style)
	for state in [&"font_color", &"font_readonly_color", &"caret_color"]:
		_body.add_theme_color_override(state, Color("211c2c"))
	_body.text_changed.connect(_changed)
	_root.add_child(_body)
	_body.hide()


func _button(row: Container, id: String, text: String, action: Callable) -> void:
	var button := Button.new()
	button.name = id
	button.text = text
	button.custom_minimum_size.y = 34.0
	button.pressed.connect(action)
	row.add_child(button)
	_buttons[id] = button
	if MobileLayout.enabled:
		MobileLayout.enlarge(button)


func _fit() -> void:
	var area := KeyboardArea.usable_rect(_root, true)
	_toolbar.position = area.position
	_toolbar.size = Vector2(area.size.x, 0.0)
	if _body.visible:
		var body := _panel.get_body_label()
		var bounds := body.get_global_rect().intersection(area)
		_body.position = bounds.position
		_body.size = bounds.size
		_body.add_theme_font_size_override(
			&"font_size", body.get_theme_font_size(&"normal_font_size")
		)
	if _round.visible:
		var top := _toolbar.position.y + _toolbar.size.y + 8.0
		var width := minf(
			area.size.x, maxf(400.0, area.size.x * (0.61 if MobileLayout.enabled else 0.39))
		)
		_round.position = Vector2(area.end.x - width, top)
		_round.size = Vector2(width, maxf(0.0, area.end.y - top))


## Runs only when something told this editor the world changed (`_mark_dirty`): one
## placement pass for the paused form, or for the unpaused controls, and then nothing
## until the next announcement (#395). A closed editor in a running game does no work
## per frame at all.
func _process(_delta: float) -> void:
	set_process(false)
	if not is_inside_tree() or is_queued_for_deletion():
		return
	if _open:
		_fit()
	else:
		_affordance.refresh(_panel, _affordance_state())


## The world changed in a way the unpaused controls care about. Coalesced to one pass per
## frame, so a line, its layout and its options settling on the same frame cost one.
func _mark_dirty() -> void:
	if not is_inside_tree() or is_queued_for_deletion():
		return
	set_process(true)


## What the layer may show: hidden while the editor or pause menu owns the screen,
## the chip alone with no dialogue addressable, the full set on the presented line.
func _affordance_state() -> StringName:
	if _open or not is_inside_tree() or get_tree() == null or get_tree().paused:
		return Affordance.HIDDEN
	if not can_open():
		return Affordance.CHIP
	return Affordance.ON_LINE


## The layer's 「编辑」: one click from the words on screen to the in-place text.
func _hint_line_pressed() -> void:
	if _affordance_state() != Affordance.ON_LINE:
		return
	if open_editor():
		_begin()


## The layer's 「+」: one click from the option to the next-round form bound to it.
func _hint_round_pressed(id: String) -> void:
	if _affordance_state() != Affordance.ON_LINE:
		return
	if open_editor():
		_begin(id)


func _unhandled_input(event: InputEvent) -> void:
	if not _open:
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
	if not _open:
		return
	# Abnormal teardown: the world is going away with this editor on it. The save is
	# best effort and its failure is said out loud - the widget holding the text dies
	# with this node, so a silent failure would be a fake success. Everything the pause
	# borrowed is returned either way, and `closed` lets a release that is waiting on
	# this editor finish itself now that the editor can never close normally again.
	if not _save_input():
		push_warning(
			(
				"StoryEditor: live input was not saved while leaving the tree (%s)"
				% store.save_problem()
			)
		)
	_open = false
	_finish_form()
	if is_instance_valid(_panel) and _panel.is_inside_tree():
		_panel.set_author_controls()
	# `controller` is the world's, and the world can be the very node being freed right
	# now (a scene change, or an F9 pressed from inside a line callback): only hand it
	# back while it is still in a tree of its own.
	if is_instance_valid(controller) and controller.is_inside_tree() and get_tree() != null:
		controller.set_author_editing(false)
	if get_tree() != null:
		get_tree().paused = false
	closed.emit()


func _snippet(text: String) -> String:
	var plain := text.replace("\n", " ")
	return plain.left(28) + ("…" if plain.length() > 28 else "")
