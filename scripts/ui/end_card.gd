class_name EndCard
extends Control
## Deliberate stop at the end of the implemented slice.
##
## This is a build marker, not a story event: it names where the milestone ends
## instead of inventing narrative content that the brief defers.
##
## At the end of the slice it also offers the way on (issue #95): **Start again**, which
## asks first and then runs `Session.start_new_game()`, and **Title**. The card that
## reports an unreadable save uses the same surface and shows neither.

const MobileLayout := preload("res://scripts/ui/mobile_layout.gd")
const RunRecapComposer := preload("res://scripts/narrative/run_recap_composer.gd")

signal restart_confirmed

const SAVE_NOTICE_TITLE_KEY := "save.error.title"

@onready var _title: Label = %EndTitle
@onready var _body: Label = %EndBody
@onready var _hint: Label = %EndHint

var _actions: HBoxContainer = null
var _restart: Button = null
var _title_button: Button = null
var _confirm: ConfirmPrompt = null
## Under the buttons: why Start again did not start, when it could not.
var _notice: Label = null
## The report behind `_notice`, so a language switch renders it again.
var _failure: Dictionary = {}
## Optional run summary rendered on slice completion and rebuilt on locale change.
var _content_scroll: ScrollContainer = null
var _content_box: VBoxContainer = null
var _recap: Label = null
var _recap_data: Dictionary = {}
var _fade_tween: Tween = null


func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	hide()
	_build_actions()
	resized.connect(_fit_layout)
	if MobileLayout.enabled:
		MobileLayout.watch(self, _fit_mobile)
		_fit_mobile()
	else:
		_fit_layout()
	var settings := get_node_or_null(^"/root/Settings")
	if settings != null:
		settings.connect("setting_changed", _on_setting_changed)
	var loc := get_node_or_null(^"/root/Loc")
	if loc != null:
		loc.connect("locale_changed", _on_locale_changed)
	UiTextScale.apply(self, UiTextScale.current(self))


func _fit_layout() -> void:
	var column := get_node_or_null(^"Layout") as VBoxContainer
	if column == null:
		return
	var safe := (
		MobileLayout.safe_rect(self).grow(-MobileLayout.EDGE)
		if MobileLayout.enabled
		else Rect2(
			Vector2(32.0, 16.0 if size.y < 480.0 else 24.0),
			Vector2(maxf(320.0, size.x - 64.0), maxf(200.0, size.y - (32.0 if size.y < 480.0 else 48.0)))
		)
	)
	var width := minf(840.0, safe.size.x)
	var sep := 10 if safe.size.y < 480.0 else 18
	column.add_theme_constant_override(&"separation", sep)
	column.anchor_left = 0.0
	column.anchor_top = 0.0
	column.anchor_right = 0.0
	column.anchor_bottom = 0.0
	column.grow_horizontal = Control.GROW_DIRECTION_END
	column.grow_vertical = Control.GROW_DIRECTION_END
	column.size.x = width
	if _content_scroll != null and _content_box != null:
		_content_scroll.custom_minimum_size = Vector2.ZERO
		_content_box.add_theme_constant_override(&"separation", 8 if safe.size.y < 480.0 else 14)
		var fixed_h := 0.0
		var visible_others := 0
		for child in column.get_children():
			var ctrl := child as Control
			if ctrl == null or not ctrl.visible or ctrl == _content_scroll:
				continue
			visible_others += 1
			fixed_h += ctrl.get_combined_minimum_size().y
		var gaps := float(sep * visible_others)
		var budget := maxf(48.0, safe.size.y - fixed_h - gaps)
		var content_h := _content_box.get_combined_minimum_size().y
		_content_scroll.custom_minimum_size = Vector2(0.0, minf(content_h, budget))
	var target_h := minf(column.get_combined_minimum_size().y, safe.size.y)
	column.size = Vector2(width, target_h)
	column.position = Vector2(
		safe.get_center().x - width * 0.5,
		maxf(safe.position.y, safe.get_center().y - target_h * 0.5)
	)


func _fit_mobile() -> void:
	_fit_layout()
	MobileLayout.enlarge(_restart)
	MobileLayout.enlarge(_title_button)


func _build_actions() -> void:
	var layout := _title.get_parent()
	_content_scroll = ScrollContainer.new()
	_content_scroll.name = "EndContentScroll"
	_content_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	_content_scroll.vertical_scroll_mode = ScrollContainer.SCROLL_MODE_AUTO
	_content_scroll.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	layout.add_child(_content_scroll)
	_content_box = VBoxContainer.new()
	_content_box.name = "EndContent"
	_content_box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_content_box.add_theme_constant_override(&"separation", 14)
	_content_scroll.add_child(_content_box)
	_body.reparent(_content_box, false)
	_body.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_hint.reparent(_content_box, false)
	_hint.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_recap = MenuStyle.paragraph("", MenuStyle.BODY_SIZE, UiTextScale.current(self))
	_recap.name = "EndRecap"
	_recap.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_recap.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_recap.visible = false
	_content_box.add_child(_recap)
	_actions = HBoxContainer.new()
	_actions.name = "EndActions"
	_actions.alignment = BoxContainer.ALIGNMENT_CENTER
	_actions.add_theme_constant_override(&"separation", 28)
	_actions.visible = false
	layout.add_child(_actions)
	_restart = MenuStyle.entry_button("", MenuStyle.BODY_SIZE, 1.0)
	_restart.name = "Restart"
	_restart.autowrap_mode = TextServer.AUTOWRAP_OFF
	_restart.pressed.connect(ask_restart)
	_actions.add_child(_restart)
	_title_button = MenuStyle.entry_button("", MenuStyle.BODY_SIZE, 1.0)
	_title_button.name = "ToTitle"
	_title_button.autowrap_mode = TextServer.AUTOWRAP_OFF
	_title_button.pressed.connect(_on_title_pressed)
	_actions.add_child(_title_button)
	_notice = MenuStyle.paragraph("", MenuStyle.BODY_SIZE, UiTextScale.current(self), MenuStyle.WARN)
	_notice.name = "EndNotice"
	_notice.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_notice.visible = false
	layout.add_child(_notice)
	# The two buttons are the only things on the card that take the focus.
	for pair: Array in [[_restart, _title_button], [_title_button, _restart]]:
		var button: Button = pair[0]
		var other := button.get_path_to(pair[1])
		var own := button.get_path_to(button)
		button.focus_neighbor_left = other
		button.focus_neighbor_right = other
		button.focus_neighbor_top = own
		button.focus_neighbor_bottom = own
		button.focus_next = other
		button.focus_previous = other
	_confirm = ConfirmPrompt.new()
	add_child(_confirm)
	_confirm.confirmed.connect(_on_restart_confirmed)
	_confirm.cancelled.connect(_focus_restart)
	_refresh_action_text()


## True while the card offers Start again / Title.
func has_actions() -> bool:
	return _actions != null and _actions.visible


func get_restart_button() -> Button:
	return _restart


func get_title_button() -> Button:
	return _title_button


func get_confirm() -> ConfirmPrompt:
	return _confirm


func get_notice_text() -> String:
	return _notice.text if _notice != null and _notice.visible else ""


func get_recap_text() -> String:
	return _recap.text if _recap != null and _recap.visible else ""


## Asks before starting over: the save holds the end of the run.
func ask_restart() -> void:
	_confirm.ask(
		L10n.t("menu.confirm_new_game"), L10n.t("menu.confirm_yes"), L10n.t("menu.confirm_no"),
		L10n.t("menu.confirm_heading_new_game")
	)


func _on_restart_confirmed() -> void:
	restart_confirmed.emit()
	_show_failure({})
	var session := get_node_or_null(^"/root/Session")
	if session == null:
		return
	# A failure before the world is freed leaves this card up, and it says why. One after
	# it ends on the title screen, which reads the report itself; by then this card and the
	# connection are gone.
	if not session.is_connected("new_game_failed", _on_new_game_failed):
		session.connect("new_game_failed", _on_new_game_failed, CONNECT_ONE_SHOT)
	var immediate: Variant = session.call("start_new_game")
	if immediate is Dictionary and String((immediate as Dictionary).get("reason", "")) == "busy":
		# Refused before it started, so no signal follows.
		if session.is_connected("new_game_failed", _on_new_game_failed):
			session.disconnect("new_game_failed", _on_new_game_failed)
		_show_failure(immediate as Dictionary)
		_focus_restart()


func _on_new_game_failed(report: Dictionary) -> void:
	if not is_inside_tree():
		return
	var session := get_node_or_null(^"/root/Session")
	if session != null and session.has_method("mark_new_game_failure_shown"):
		session.call("mark_new_game_failure_shown")
	_show_failure(report)
	# Start again keeps the focus: A tries again, Right reaches Title.
	_focus_restart()


func _show_failure(report: Dictionary) -> void:
	_failure = report.duplicate(true)
	if _notice == null:
		return
	_notice.text = NewGameFailureText.describe(_failure)
	_notice.visible = not _notice.text.is_empty()


func _on_title_pressed() -> void:
	var session := get_node_or_null(^"/root/Session")
	if session != null:
		session.call("go_to_title")


func _focus_restart() -> void:
	if _restart != null and _restart.is_visible_in_tree():
		_restart.grab_focus()


func _refresh_action_text() -> void:
	if _restart == null:
		return
	_restart.text = L10n.t("menu.start_again")
	_title_button.text = L10n.t("menu.title")
	if _notice != null and not _failure.is_empty():
		_notice.text = NewGameFailureText.describe(_failure)
	if _recap != null:
		var recap_text := RunRecapComposer.format_text(_recap_data)
		_recap.text = recap_text
		_recap.visible = not recap_text.is_empty()
		_fit_layout()


func _on_locale_changed(_locale: String) -> void:
	_refresh_action_text()


func _on_setting_changed(key: StringName) -> void:
	if UiTextScale.is_text_size_key(key):
		UiTextScale.apply(self, UiTextScale.current(self))


## Text currently on the card, for the language switch and for tests.
func get_title() -> String:
	return _title.text if _title != null else ""


func get_body() -> String:
	return _body.text if _body != null else ""


func present(title: String, body: String, hint: String = "", recap: Dictionary = {}) -> void:
	_title.text = title
	_body.text = body
	_hint.text = hint
	_hint.visible = not hint.is_empty()
	_recap_data = recap.duplicate(true)
	# The unreadable-save notice leaves by itself; every other card is the end of a run.
	var actions := title != L10n.t(SAVE_NOTICE_TITLE_KEY)
	_actions.visible = actions
	_show_failure({})
	_refresh_action_text()
	show()
	if MobileLayout.enabled:
		_fit_mobile()
		_fit_mobile.call_deferred()
	else:
		_fit_layout()
		_fit_layout.call_deferred()
	move_to_front()
	if actions:
		_focus_restart.call_deferred()
	if _fade_tween != null and _fade_tween.is_valid():
		_fade_tween.kill()
	modulate = Color(1, 1, 1, 0)
	_fade_tween = create_tween()
	_fade_tween.tween_property(self, "modulate:a", 1.0, 0.9)


## Fades the card out and hides it. The end of the slice leaves its card up on purpose;
## a card that is only reporting something - a save that could not be read - has to be
## able to leave again without the player doing anything.
func dismiss(duration: float = 0.6) -> void:
	if not visible:
		return
	if _fade_tween != null and _fade_tween.is_valid():
		_fade_tween.kill()
	_fade_tween = create_tween()
	_fade_tween.tween_property(self, "modulate:a", 0.0, duration)
	await _fade_tween.finished
	hide()
	_actions.visible = false
