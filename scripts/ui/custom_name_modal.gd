class_name CustomNameModal
extends Control
## Modal text-input overlay for entering a custom fake name when responding to
## Teacher N (#535). Styled with MenuStyle tokens; handles confirm/cancel and
## releases focus cleanly upon close.

const NameFlow = preload("res://scripts/narrative/name_identity_flow.gd")

signal name_confirmed(cleaned_name: String)
signal cancelled

var _open := false
var _panel: PanelContainer = null
var _title: Label = null
var _input: LineEdit = null
var _error: Label = null
var _confirm: Button = null
var _cancel: Button = null


func _ready() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_STOP
	_build_ui()
	hide()
	set_process_unhandled_input(false)


func _build_ui() -> void:
	var backdrop := ColorRect.new()
	backdrop.name = "Backdrop"
	backdrop.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	backdrop.color = Color(0.05, 0.04, 0.08, 0.72)
	add_child(backdrop)

	var center := CenterContainer.new()
	center.name = "Center"
	center.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	add_child(center)

	_panel = PanelContainer.new()
	_panel.name = "Panel"
	_panel.custom_minimum_size = Vector2(440.0, 220.0)
	var style := StyleBoxFlat.new()
	style.bg_color = MenuStyle.PAPER_BG if "PAPER_BG" in MenuStyle else Color(0.12, 0.11, 0.15, 0.96)
	style.border_color = MenuStyle.ACCENT
	style.set_border_width_all(2)
	style.set_content_margin_all(20)
	_panel.add_theme_stylebox_override(&"panel", style)
	center.add_child(_panel)

	var vbox := VBoxContainer.new()
	vbox.name = "Body"
	vbox.add_theme_constant_override(&"separation", 12)
	_panel.add_child(vbox)

	_title = MenuStyle.serif_label(L10n.t("rhizome.name.modal.title"), MenuStyle.BODY_SIZE, 1.0, MenuStyle.ACCENT)
	_title.name = "Title"
	vbox.add_child(_title)

	_input = LineEdit.new()
	_input.name = "NameInput"
	_input.max_length = NameFlow.max_custom_name_length()
	_input.placeholder_text = L10n.t("rhizome.name.modal.placeholder")
	_input.text_submitted.connect(func(_text: String) -> void: submit())
	vbox.add_child(_input)

	_error = MenuStyle.paragraph("", MenuStyle.SMALL_SIZE, 1.0, MenuStyle.EMBER)
	_error.name = "ErrorLabel"
	_error.visible = false
	vbox.add_child(_error)

	var buttons := HBoxContainer.new()
	buttons.name = "Buttons"
	buttons.alignment = BoxContainer.ALIGNMENT_END
	buttons.add_theme_constant_override(&"separation", 10)
	vbox.add_child(buttons)

	_cancel = Button.new()
	_cancel.name = "CancelButton"
	_cancel.text = L10n.t("rhizome.name.modal.cancel")
	_cancel.pressed.connect(cancel)
	buttons.add_child(_cancel)

	_confirm = Button.new()
	_confirm.name = "ConfirmButton"
	_confirm.text = L10n.t("rhizome.name.modal.confirm")
	_confirm.pressed.connect(submit)
	buttons.add_child(_confirm)


func open(initial_text: String = "") -> void:
	if _input == null:
		_build_ui()
	_open = true
	_title.text = L10n.t("rhizome.name.modal.title")
	_input.placeholder_text = L10n.t("rhizome.name.modal.placeholder")
	_confirm.text = L10n.t("rhizome.name.modal.confirm")
	_cancel.text = L10n.t("rhizome.name.modal.cancel")
	_input.text = NameFlow.sanitize_custom_name(initial_text)
	_error.text = ""
	_error.visible = false
	show()
	set_process_unhandled_input(true)
	if is_inside_tree():
		_input.grab_focus()


func close() -> void:
	_open = false
	set_process_unhandled_input(false)
	if _input != null and _input.has_focus():
		_input.release_focus()
	hide()


func is_open() -> bool:
	return _open


func set_input_text(value: String) -> void:
	if _input != null:
		_input.text = value


func get_input_text() -> String:
	return _input.text if _input != null else ""


func submit() -> bool:
	if not _open or _input == null:
		return false
	var cleaned := NameFlow.sanitize_custom_name(_input.text)
	if cleaned.is_empty():
		_error.text = L10n.t("rhizome.name.modal.empty_error")
		_error.visible = true
		return false
	close()
	name_confirmed.emit(cleaned)
	return true


func cancel() -> void:
	if not _open:
		return
	close()
	cancelled.emit()


func _unhandled_input(event: InputEvent) -> void:
	if not _open:
		return
	if event.is_action_pressed(&"ui_cancel") and not event.is_echo():
		get_viewport().set_input_as_handled()
		cancel()
