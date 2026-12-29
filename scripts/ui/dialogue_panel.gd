class_name DialoguePanel
extends Control
## View for dialogue and inspection text. Owns presentation only: a torn notebook
## reading band on the right with a single continuous scrolling narrative timeline,
## outer-left identity portrait, choice list, and playback mode indicators.
## Layout, portrait planning, choice/touch-footer views, and typography/accent styling are
## delegated to `DialoguePanelLayout`, `DialoguePortraitView`, `DialogueChoiceView`, and
## `DialoguePanelStyle`.

const MobileLayout := preload("res://scripts/ui/mobile_layout.gd")

signal advance_requested
signal choice_selected(index: int)
signal backlog_requested
signal auto_toggle_requested
signal skip_requested
signal layout_settled
signal line_shown
signal choices_presented

@export var characters_per_second: float = 55.0
@export var skip_multiplier: float = 8.0
@export var instant_reveal: bool = false
var preview_only := false

@export_category("Band")
@export_range(0.3, 0.8, 0.01) var band_width_ratio: float = 0.6
@export var band_min_width: float = 620.0
@export var band_max_width: float = 1040.0
@export_range(0.0, 0.2, 0.005) var side_margin_ratio: float = 0.055
@export var side_margin_max: float = 92.0
@export var bottom_margin: float = 38.0
@export var min_height: float = 176.0
@export_range(0.35, 0.85, 0.01) var max_height_ratio: float = 0.62

@export_category("Type")
@export var speaker_size: int = 18
@export var role_size: int = 14
@export var title_size: int = 18
@export var body_size: int = 25
@export var choice_size: int = 22
@export var hint_size: int = 13

@export_category("Portrait")
@export_range(0.04, 0.2, 0.005) var portrait_screen_ratio: float = 0.1
@export_range(0.0, 48.0, 1.0) var portrait_overhang_max: float = 32.0
@export_range(0.1, 0.4, 0.01) var portrait_max_column_ratio: float = 0.25
@export var portrait_min_width: float = 24.0
@export_range(0.0, 0.5, 0.01) var portrait_inner_fade: float = 0.14
@export_range(0.0, 0.5, 0.01) var portrait_top_fade: float = 0.1

@onready var _choices_container: VBoxContainer = %ChoicesContainer
@onready var _hint_label: Label = %HintLabel
@onready var _frame: PanelContainer = %Frame
@onready var _choice_rule: ColorRect = %ChoiceRule
@onready var _wash: TextureRect = %Wash
@onready var _paper: NotebookPaper = %Paper
@onready var _portrait: TextureRect = %Portrait
@onready var _content: VBoxContainer = $Frame/Content

## The inner voices' name: a rust ink, warmer than any speaker's.
const SUBJECTIVE_TINT := Color(0.62, 0.27, 0.13, 1.0)
## The sheet the band is written on (`NotebookPaper.PAPER`).
const PAPER := NotebookPaper.PAPER
## A speaker without an accent colour: the experiment's dark plum.
const SPEAKER_INK := Color(0.3, 0.16, 0.2, 1.0)
## The sentence: a blue-black ink.
const BODY_INK := Color(0.16, 0.14, 0.2, 1.0)
const MUTED := Palette.NOTEBOOK_MUTED
## The frame draws nothing of its own: the paper behind it is the ground.
const INK := Color(NotebookPaper.PAPER, 0.0)
## The options: red ink at rest, a deeper red under the pointer or the cursor.
const CHOICE_COLOR := Palette.RED_INK
const CHOICE_LIT := Palette.RED_INK_LIT
## An option taken in an earlier run: the same hue, faded, so the untried ones stand out.
const CHOICE_SEEN := Color(0.58, 0.44, 0.4, 1.0)
## How long the hint says why skip stopped before it goes back to naming the inputs.
const PLAYBACK_NOTICE_SECONDS := 2.6
## The serif the sentence, the name, the title and the options are set in. Everything else
## in the panel (hint) stays in the project's Sans.
const DIALOGUE_FONT: FontFile = preload("res://assets/fonts/NotoSerifSC-Regular.otf")

enum RevealState {
	IDLE,
	ENTERING,
	REVEALING,
	READY_TO_ADVANCE,
	TRANSITIONING,
}

var _reveal_progress: float = 0.0
var _reveal_total_chars: int = 0
var _revealing: bool = false
var _reveal_state: int = RevealState.IDLE
var _reveal_pause: float = 0.0
var _reveal_enter_timer: float = 0.0
var _reveal_entry_type: int = NarrativeStream.EntryType.DIALOGUE
var _choice_buttons: Array[Button] = []
var _choice_rows: Array[Control] = []
var _shown_choices: Array = []
var _edit_line: Callable
var _edit_choice: Callable
var _edit_choice_label := ""
var _edit_choice_text: Callable
var _edit_choice_text_label := "改选项文字"
var _play_process_mode: ProcessMode
var _line: Dictionary = {}
var _accent: Color = SPEAKER_INK
var _style_normal: StyleBoxEmpty = StyleBoxEmpty.new()
var _style_hover: StyleBoxFlat = StyleBoxFlat.new()
var _style_pressed: StyleBoxFlat = StyleBoxFlat.new()
var _layout_dirty: bool = false
var _preview_bounds := Rect2()
var _preview_scroll := -1.0
var _layout_stage: int = 0
var _portrait_texture: Texture2D = null
var _portrait_profile: CharacterProfile = null
var _portrait_status: String = "none"
var _portrait_message: String = ""
var _portrait_speaker: String = ""
var _portrait_shown_speaker: String = ""
var _portrait_tween: Tween = null
var _portrait_ghost: TextureRect = null
var _portrait_ghost_tween: Tween = null
var _portrait_source_size: Vector2 = Vector2.ZERO
var _portrait_warned: Dictionary = {}
var _portrait_resolution_cache: Dictionary = {}
var _base_type: Dictionary = {}
var _text_scale: float = 1.0
const LARGE_TEXT_MAX_WIDTH_RATIO := 0.685
const LARGE_TEXT_MAX_HEIGHT_RATIO := 0.65
var _choice_window_start := 0
var _choice_window_count := 0
var _choice_window_target := -1
var _choice_cursor: int = -1
var _stick_frame: int = -1
var _serif: FontVariation = null
var _playback_mode: int = 0
var _playback_notice := ""
var _playback_notice_until_msec := 0
var _mode_bar: DialogueModeBar = null
var _stream_view: NarrativeStreamView = null
var _narrative_stream: NarrativeStream = null
var _active_stream_entry_id: String = ""
var _touch_footer: HBoxContainer
var _touch_page: Label
var _touch_buttons: Dictionary[StringName, Button] = {}
var _body_touch := -1
var _portrait_mood: PortraitMoodDirector = null
var _audio_choreographer: DialogueAudioChoreographer = null


func _ready() -> void:
	DialoguePanelInput.initialize(self)


func _make_band_clickable() -> void:
	for child in get_children():
		_set_transparent_to_mouse(child)
	mouse_filter = Control.MOUSE_FILTER_STOP


func _set_transparent_to_mouse(node: Node) -> void:
	var control := node as Control
	if control != null and not (control is Button):
		control.mouse_filter = Control.MOUSE_FILTER_IGNORE
	for child in node.get_children():
		_set_transparent_to_mouse(child)


func bind_narrative_stream(stream: NarrativeStream) -> void:
	_narrative_stream = stream
	if _stream_view != null:
		_stream_view.bind_stream(stream)
		if not _active_stream_entry_id.is_empty():
			_stream_view.activate_entry(_active_stream_entry_id)
		_queue_fit()


func set_active_stream_entry(entry_id: String) -> void:
	_active_stream_entry_id = entry_id
	if _stream_view != null:
		_stream_view.activate_entry(entry_id)
	_queue_fit()


func append_stream_entry(entry: Dictionary) -> void:
	if _stream_view == null:
		return
	_stream_view.append_entry(entry)
	_queue_fit()


func rebuild_stream() -> void:
	if _stream_view == null:
		return
	_stream_view.rebuild_from_stream()
	if not _active_stream_entry_id.is_empty():
		_stream_view.activate_entry(_active_stream_entry_id)
	_queue_fit()


func get_stream_view() -> NarrativeStreamView:
	return _stream_view


func get_stream_scroll() -> ScrollContainer:
	return _stream_view.get_scroll_container() if _stream_view != null else null


func get_portrait_mood_director() -> PortraitMoodDirector:
	return _portrait_mood


func get_audio_choreographer() -> DialogueAudioChoreographer:
	return _audio_choreographer


func notify_check_resolved(result: Dictionary) -> void:
	DialoguePanelInput.notify_check_resolved(self, result)


func _on_stream_scroll_changed() -> void:
	DialoguePortraitView.reposition_portrait(self)


func _apply_type() -> void:
	DialoguePanelStyle.apply_type(self)


func _dialogue_font() -> Font:
	return DialoguePanelStyle.dialogue_font(self)


func _remember_base_type() -> void:
	if not _base_type.is_empty():
		return
	_base_type = {
		"speaker": speaker_size, "role": role_size,
		"title": title_size, "body": body_size, "choice": choice_size, "hint": hint_size,
	}


func set_text_scale(factor: float) -> void:
	DialoguePanelInput.set_text_scale(self, factor)


func get_text_scale() -> float:
	return _text_scale


## Characters per second from Settings; 0 there means "instant".
func set_reveal_speed(cps: float) -> void:
	instant_reveal = cps <= 0.0
	if not instant_reveal:
		characters_per_second = cps
	if instant_reveal and _revealing:
		complete_reveal()


func _warm_portrait_resources() -> void:
	DialoguePortraitView.warm_portrait_resources(self)


func _connect_settings() -> void:
	var settings := get_node_or_null(^"/root/Settings")
	if settings == null:
		return
	if not settings.is_connected("setting_changed", _on_setting_changed):
		settings.connect("setting_changed", _on_setting_changed)
		settings.connect("bindings_changed", refresh_static_text)
		settings.connect("input_device_changed", _on_input_device_changed)
	_on_setting_changed(&"all")


func _on_setting_changed(key: StringName) -> void:
	var settings := get_node_or_null(^"/root/Settings")
	if settings == null:
		return
	if key == &"all" or key == &"text_size":
		set_text_scale(UiTextScale.current(self))
	if not preview_only and (key == &"all" or key == &"text_speed"):
		set_reveal_speed(float(settings.call("reveal_characters_per_second")))
	if _audio_choreographer != null and is_instance_valid(_audio_choreographer):
		if key in [&"all", &"volume_sfx", &"volume_master"]:
			var master_pct := int(settings.call("get_volume", &"master"))
			var sfx_pct := int(settings.call("get_volume", &"sfx"))
			var muted := (
				preview_only
				or DisplayServer.get_name() == "headless"
				or master_pct <= 0
				or sfx_pct <= 0
			)
			_audio_choreographer.set_silent(muted)
			if not muted and AudioServer.get_bus_index(&"SFX") == -1:
				_audio_choreographer.set_gain_db(linear_to_db(float(sfx_pct) / 100.0))


func _on_input_device_changed(_device: StringName) -> void:
	if has_choices() and _choice_cursor < 0 and MenuStyle.using_gamepad(self):
		_set_choice_cursor(0)
	refresh_static_text()


func _choice_min_height() -> float:
	if MobileLayout.enabled:
		return maxf(32.0 * _text_scale, MobileLayout.hit_size(self))
	return roundf(32.0 * maxf(_text_scale, 1.0))


func show_line(line: Dictionary, keep_state: bool = false) -> void:
	DialoguePanelInput.show_line(self, line, keep_state)


func set_author_controls(edit_line: Callable = Callable(), edit_choice: Callable = Callable(), caption: String = "",
		edit_choice_text: Callable = Callable(), text_caption: String = "改选项文字") -> void:
	DialoguePanelInput.set_author_controls(self, edit_line, edit_choice, caption, edit_choice_text, text_caption)


func update_author_body(text: String, force: bool = false) -> void:
	if (force or _edit_line.is_valid()) and _replace_body_text(text):
		if _narrative_stream != null and not _active_stream_entry_id.is_empty():
			_narrative_stream.update_entry_content(_active_stream_entry_id, text)
		_queue_fit()


func update_preview_text(text: String, choices: PackedStringArray) -> void:
	DialoguePanelInput.update_preview_text(self, text, choices)


func _replace_body_text(text: String) -> bool:
	return DialoguePanelInput.replace_body_text(self, text)


func set_choices(choices: Array) -> void:
	DialogueChoiceView.set_choices(self, choices)


func close() -> void:
	hide()
	_body_touch = -1
	_line = {}
	_revealing = false
	_reveal_state = RevealState.IDLE
	_reveal_pause = 0.0
	_reveal_enter_timer = 0.0
	_active_stream_entry_id = ""
	if _stream_view != null:
		_stream_view.reset_on_close()
	set_choices([])
	if _portrait_mood != null and is_instance_valid(_portrait_mood):
		_portrait_mood.clear_mood()
	if _audio_choreographer != null and is_instance_valid(_audio_choreographer):
		_audio_choreographer.stop_all_voices()
	_clear_portrait()


func get_speaker_text() -> String:
	return _speaker_text(_line) if not _line.is_empty() else ""


func get_title_text() -> String:
	if _stream_view == null:
		return ""
	var title := _stream_view.get_active_title_label()
	return title.text if title != null else ""


func get_reveal_state() -> int:
	return _reveal_state


func is_revealing() -> bool:
	return _reveal_state == RevealState.ENTERING or _reveal_state == RevealState.REVEALING


func complete_reveal() -> void:
	DialoguePanelInput.complete_reveal(self)


func has_choices() -> bool:
	return not _choice_buttons.is_empty()


## The option buttons, in order. Read by the tests that click them for real.
func get_choice_buttons() -> Array[Button]:
	return _choice_buttons.duplicate()


func presented_choices() -> Array[Dictionary]:
	return DialogueChoiceView.presented_choices(self)


func get_choice_cursor() -> int:
	return _choice_cursor


func _set_choice_cursor(index: int) -> void:
	DialogueChoiceView.set_choice_cursor(self, index)


func reveal_choice(index: int) -> void:
	DialogueChoiceView.reveal_choice(self, index)


## The options on screen as `Vector2i(first, count)`; count is the total when all fit.
func get_choice_window() -> Vector2i:
	if _choice_window_count <= 0:
		return Vector2i(0, _choice_buttons.size())
	return Vector2i(_choice_window_start, _choice_window_count)


func _move_choice_cursor(step: int) -> void:
	if _choice_cursor < 0:
		_set_choice_cursor(0 if step > 0 else _choice_buttons.size() - 1)
	else:
		_set_choice_cursor(posmod(_choice_cursor + step, _choice_buttons.size()))


func get_body_label() -> RichTextLabel:
	return _stream_view.get_active_body_label() if _stream_view != null else null


func get_body_text() -> String:
	var body := get_body_label()
	return body.text if body != null else String(_line.get("text", ""))


func is_body_scrolling() -> bool:
	return _stream_view != null and _stream_view.is_scrolling()


## Re-resolves every string the panel owns. Called on language switches and
## whenever a line is shown, so hints and badges never stay in the old language.
func refresh_static_text() -> void:
	if _hint_label == null:
		return
	_hint_label.text = _playback_notice if _touch_footer != null else _hint_text()
	_update_hint_visibility()
	_refresh_mode_bar()
	_fit_mode_bar()
	if _stream_view != null:
		_stream_view.refresh_static_text()
	if _line.is_empty():
		return
	_choice_rule.visible = has_choices()
	_queue_fit()


func _hint_text() -> String:
	return DialoguePanelStyle.hint_text(self)


func _on_mouse() -> bool:
	return InputHint.device(self) == InputHint.DEVICE_MOUSE


## Redraws the line that is already on screen, used by a language switch. The reveal
## state is kept: a line that was already readable stays readable instead of typing
## itself out again in the new language.
func redraw_current_line() -> void:
	if _line.is_empty():
		return
	show_line(_line, true)


func _process(delta: float) -> void:
	if not _playback_notice.is_empty() and Time.get_ticks_msec() >= _playback_notice_until_msec:
		_playback_notice = ""
		refresh_static_text()
	if _layout_dirty and visible:
		_settle_layout()
	elif visible and _preview_scroll >= 0.0:
		var scroll := get_stream_scroll()
		if scroll != null:
			scroll.get_v_scroll_bar().value = _preview_scroll
			scroll.scroll_vertical = int(roundf(_preview_scroll))
		_preview_scroll = -1.0
	if not _revealing or _edit_line.is_valid():
		return
	DialoguePanelInput.tick_reveal(self, delta)


func _gui_input(event: InputEvent) -> void:
	DialoguePanelInput.handle_gui_input(self, event)


func _notification(what: int) -> void:
	if what in [NOTIFICATION_APPLICATION_FOCUS_OUT, NOTIFICATION_APPLICATION_PAUSED, NOTIFICATION_PAUSED]:
		_body_touch = -1


func _unhandled_input(event: InputEvent) -> void:
	DialoguePanelInput.handle_unhandled_input(self, event)


## One definition of "continue": finish the line if it is still typing, otherwise ask
## for the next one. The click and the key both go through it so they cannot drift.
func _request_advance() -> void:
	DialoguePanelInput.request_advance(self)


func _on_choice_button_pressed(index: int) -> void:
	if not _edit_line.is_valid():
		_play_choice_select_audio()
		choice_selected.emit(index)


func _on_choice_hovered() -> void:
	if _audio_choreographer != null and is_instance_valid(_audio_choreographer):
		_audio_choreographer.play_choice_hover()


func _play_choice_select_audio() -> void:
	if _audio_choreographer != null and is_instance_valid(_audio_choreographer):
		_audio_choreographer.play_choice_select()


func _on_locked_choice_gui_input(event: InputEvent) -> void:
	var mouse := event as InputEventMouseButton
	if mouse != null and mouse.button_index == MOUSE_BUTTON_LEFT and mouse.pressed:
		if _audio_choreographer != null and is_instance_valid(_audio_choreographer):
			_audio_choreographer.play_choice_locked()
		accept_event()


func _on_viewport_resized() -> void:
	if _touch_footer != null:
		for button: Button in _choice_buttons:
			button.custom_minimum_size.y = _choice_min_height()
		for button: Button in _touch_buttons.values():
			MobileLayout.enlarge(button)
	_queue_fit()


func _queue_fit() -> void:
	_layout_stage = 0
	_layout_dirty = true


func settle_now() -> void:
	if _stream_view != null:
		_stream_view.finish_animations()
	DialoguePortraitView.finish_portrait_animation(self)
	if not _layout_dirty or not visible:
		return
	_settle_layout()
	_fit_mode_bar()


# --- Reading modes ---------------------------------------------------------------


func set_playback_state(mode: int, notice: String = "") -> void:
	_playback_mode = mode
	if not notice.is_empty():
		_playback_notice = notice
		_playback_notice_until_msec = Time.get_ticks_msec() + int(PLAYBACK_NOTICE_SECONDS * 1000.0)
	elif mode != DialoguePlayback.Mode.MANUAL:
		_playback_notice = ""
	refresh_static_text()
	_fit_mode_bar()


func get_playback_mode() -> int:
	return _playback_mode


## The sentence on the hint line about the reading modes, or "" when there is none.
func get_playback_notice() -> String:
	return _playback_notice


func get_hint_text() -> String:
	return _hint_label.text if _hint_label != null else ""


func get_mode_bar() -> DialogueModeBar:
	return _mode_bar


func _build_mode_bar() -> void:
	DialoguePanelStyle.build_mode_bar(self)


func _refresh_mode_bar() -> void:
	DialoguePanelStyle.refresh_mode_bar(self)


func _fit_mode_bar() -> void:
	DialoguePanelStyle.fit_mode_bar(self)


func _build_touch_footer() -> void:
	DialogueChoiceView.build_touch_footer(self)


func _refresh_touch_footer() -> void:
	DialogueChoiceView.refresh_touch_footer(self)


func set_preview_bounds(bounds: Rect2) -> void:
	if _preview_bounds == bounds:
		return
	_preview_bounds = bounds
	_queue_fit()


func _settle_layout() -> void:
	DialoguePanelLayout.settle_layout(self)


func get_layout_report() -> Dictionary:
	return DialoguePanelLayout.get_layout_report(self)


func get_portrait_report() -> Dictionary:
	return DialoguePortraitView.get_portrait_report(self)


func _resolve_portrait(line: Dictionary) -> void:
	DialoguePortraitView.resolve_portrait(self, line)


func _plan_portrait(band_width: float, band_left: float, safe: Rect2) -> Dictionary:
	return DialoguePortraitView.plan_portrait(self, band_width, band_left, safe)


func _place_portrait(plan: Dictionary) -> void:
	DialoguePortraitView.place_portrait(self, plan)


func _clear_portrait() -> void:
	DialoguePortraitView.clear_portrait(self)


func _speaker_text(line: Dictionary) -> String:
	return DialoguePanelStyle.speaker_text(line)


func _role_text(line: Dictionary) -> String:
	return DialoguePanelStyle.role_text(line)


func _speaker_color(line: Dictionary) -> Color:
	return DialoguePanelStyle.speaker_color(line)


static func _ink_for(accent: Color) -> Color:
	return DialoguePanelStyle.ink_for(accent)


func _accent_for(line: Dictionary) -> Color:
	return DialoguePanelStyle.accent_for(line)


func _apply_accent(accent: Color) -> void:
	DialoguePanelStyle.apply_accent(self, accent)


func is_choice_marked_chosen(index: int) -> bool:
	if index < 0 or index >= _choice_buttons.size() or not is_instance_valid(_choice_buttons[index]):
		return false
	return bool(_choice_buttons[index].get_meta(&"chosen_before", false))


func _build_choice_styles() -> void:
	DialogueChoiceView.build_choice_styles(self)

func _update_hint_visibility() -> void:
	_hint_label.visible = visible and not _edit_line.is_valid() and (_touch_footer == null or not _playback_notice.is_empty())

func _move_to_front() -> void:
	if get_parent() is Control:
		get_parent().move_child(self, get_parent().get_child_count() - 1)
