class_name DialoguePanel
extends Control
## View for dialogue and inspection text. Owns presentation only.
##
## The panel is a **reading surface at the edge of the world**, not a chat window:
##
## - it is a band in the lower left, never full width, so the room stays the main
##   picture; it is a torn notebook sheet with soft shadow above it rather than a heavy
##   box (see below);
## - the speaker's name is the anchor, the role is quieter, and the sentence is the
##   largest thing on screen;
## - the narrative source (seen / heard / remembered / imagined) is a hairline and a
##   small tracked label, not a badge that competes with the prose;
## - choices sit on their own lines below a rule, left-aligned, with a margin mark on
##   hover — text to read and pick, not a column of buttons.
##
## It still translates input into intents (`advance_requested`, `choice_selected`)
## and leaves story state to the DialogueController.
##
## The band is also the surface that continues the line. A left click inside the box
## advances (or finishes a line that is still typing); a left click anywhere else does
## nothing while the panel is up. The old rule was the opposite — every unhandled click
## anywhere on screen counted as "continue", while the box itself, covered by its frame
## panel, swallowed the click and did nothing.
##
## Layout is measured, not guessed. The band width, the text column and the height are
## computed from the viewport and from the text the panel is actually holding, so the
## same scene reads correctly at 1280x720, 1600x900 and 1920x1080, and a long line
## scrolls inside the body instead of growing past the screen. Nothing shrinks the type
## to make text fit: the type sizes are fixed and the panel adapts around them.
##
## The reading voice still follows Disco Elysium's dialogue column rather than a game's chat
## box (owner's direction, 2026-11-12): the speaker's name in tracked capitals in the
## speaker's colour; the sentence large, in a serif (Noto Serif SC,
## `assets/fonts/NotoSerifSC-Regular.otf`); the options numbered and set in red ink that
## deepens under the pointer. The interface outside the panel keeps the Sans; anything the
## serif subset cannot draw falls back to it.
##
## The ground is no longer the dark ink band of that direction: by the owner's later
## request the band is the notebook strip of the biology-classroom experiment, a torn sheet
## of exercise-book paper (warm white, pale blue rules on the body's line pitch, a red
## margin line) with the set square's ink-blue corner over its top-left corner
## (`NotebookPaper`, the `Paper` node behind `Frame`). Everything on it is set in ink: the
## sentence in a dark blue-black, the name in a dark plum, or in the speaker's own accent
## colour taken down to an ink of the same hue (`_ink_for`), since the profiles' accents are
## pale colours chosen for a dark ground. The `Wash` above the band is only a soft shadow
## now; it keeps its rect, which is where a portrait may rise to.
##
## A speaker *may* have an approved 2D portrait (`CharacterProfile.portrait`). Most do
## not, and then nothing here changes: no slot is reserved and every rect is the same as
## it is without portraits. When one exists it is the first part of the **identity
## block** (#167): a small painted head at the start of the name row, aligned with the
## text column, with the name and the role right beside it. It stands on the bottom of the
## name row and reaches up to the band's top edge, a little past it on a tall screen,
## where its top dissolves into the wash. The band itself does not move or narrow and the
## sentence keeps the full column below: only the name row gives up the portrait's width.
## The portrait never covers the name, the sentence, the options or the hint, and it never
## takes a click. Its size is measured from the name row and the window (see
## `_plan_portrait`), and the profile's `portrait_crop` frames the face so a full-length
## painting still reads at that size. A portrait that cannot be used (missing file, not a
## texture, no pixels, absurd proportions) is reported by `get_portrait_report()` and a
## warning, and the line is shown as if the speaker had none. The edge towards the name and
## the top dissolve through `assets/shaders/ui/portrait_fade.gdshader`; the edge on the
## text column and the bottom, on the name's line, stay hard.
##
## The band also carries the two reading modes (`DialoguePlayback`): **auto** passes a line by
## itself after a reading pause, **skip** runs through lines already read. The panel only
## turns their inputs into intents (`auto_toggle_requested`, `skip_requested`) and shows the
## state the controller hands back (`set_playback_state`): the hint line names the inputs, or
## says which mode is on, or for a moment why skip stopped; and two small words at the start
## of the hint line (`DialogueModeBar`) switch the modes for a player on the mouse. An option
## the player took in an earlier run (`chosen_before` on the choice) is set in a faded red
## ink, lit like any other under the pointer.

const MobileLayout := preload("res://scripts/ui/mobile_layout.gd")

signal advance_requested
signal choice_selected(index: int)
signal backlog_requested
## The auto input or the "Auto" word was used.
signal auto_toggle_requested
## The skip input went down, or the "Skip" word was clicked.
signal skip_requested
## A layout pass finished: the band's geometry is final for this frame. The live line
## editor (#395) places its 「编辑」 control from it, so it does not have to poll.
signal layout_settled
## A line was placed on the panel, before its layout settles.
signal line_shown
## The option window was (re)built, or emptied.
signal choices_presented

## Characters revealed per second. Raising it also raises the "instant" feel.
@export var characters_per_second: float = 55.0
## Extra characters revealed per frame while holding the advance key.
@export var skip_multiplier: float = 8.0
## Show every line whole, without the typewriter (Settings > Text speed > Instant).
## Separate from `characters_per_second`, where 0 means "paused" to the tests.
@export var instant_reveal: bool = false
## A detached panel has no history, auto/skip or reading progress owner.
var preview_only := false

@export_category("Band")
## Fraction of the viewport width the reading band may use at most.
@export_range(0.3, 0.8, 0.01) var band_width_ratio: float = 0.6
@export var band_min_width: float = 620.0
@export var band_max_width: float = 1040.0
## Distance from the left edge, as a fraction of the viewport width, capped below.
@export_range(0.0, 0.2, 0.005) var side_margin_ratio: float = 0.055
@export var side_margin_max: float = 92.0
@export var bottom_margin: float = 38.0
@export var min_height: float = 176.0
## Fraction of the viewport height the band may grow to before the body scrolls.
@export_range(0.35, 0.85, 0.01) var max_height_ratio: float = 0.62

@export_category("Type")
@export var speaker_size: int = 24
@export var role_size: int = 14
@export var badge_size: int = 12
@export var title_size: int = 18
@export var body_size: int = 25
@export var choice_size: int = 22
@export var hint_size: int = 13

@export_category("Portrait")
## Preferred height of the identity portrait, as a fraction of the viewport height. It is
## never shorter than the distance from the band's top edge to the bottom of the name row
## (so it always reaches the top of the band) and never rises more than
## `portrait_overhang_max` above that edge.
@export_range(0.04, 0.2, 0.005) var portrait_screen_ratio: float = 0.1
## How far the portrait may rise above the band's top edge, into the wash. Kept inside the
## wash, which starts 54 px above the band.
@export_range(0.0, 48.0, 1.0) var portrait_overhang_max: float = 32.0
## Widest the portrait may be, as a share of the band's text column. A wider picture is
## scaled down as a whole, never cropped into a box or stretched.
@export_range(0.1, 0.4, 0.01) var portrait_max_column_ratio: float = 0.25
## Narrowest a portrait may be drawn. With less room than this the portrait is left out
## (status "no_room") and the name row is laid out as if the speaker had none.
@export var portrait_min_width: float = 24.0
## How far the edge facing the name and the top edge fade, as fractions of the drawn
## portrait (see `assets/shaders/ui/portrait_fade.gdshader`).
@export_range(0.0, 0.5, 0.01) var portrait_inner_fade: float = 0.14
@export_range(0.0, 0.5, 0.01) var portrait_top_fade: float = 0.1

@onready var _speaker_label: Label = %SpeakerLabel
@onready var _role_label: Label = %RoleLabel
@onready var _badge_label: Label = %SourceBadge
@onready var _title_label: Label = %TitleLabel
@onready var _body_label: RichTextLabel = %BodyLabel
@onready var _choices_container: VBoxContainer = %ChoicesContainer
@onready var _hint_label: Label = %HintLabel
@onready var _frame: PanelContainer = %Frame
@onready var _source_rule: ColorRect = %SourceRule
@onready var _choice_rule: ColorRect = %ChoiceRule
@onready var _wash: TextureRect = %Wash
@onready var _paper: NotebookPaper = %Paper
@onready var _portrait: TextureRect = %Portrait
@onready var _portrait_slot: Control = %PortraitSlot
@onready var _content: VBoxContainer = $Frame/Content
@onready var _header_row: HBoxContainer = $Frame/Content/HeaderRow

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
## in the panel (role, source label, hint) stays in the project's Sans.
const DIALOGUE_FONT: FontFile = preload("res://assets/fonts/NotoSerifSC-Regular.otf")

var _reveal_progress: float = 0.0
var _revealing: bool = false
var _choice_buttons: Array[Button] = []
var _choice_rows: Array[Control] = []
var _shown_choices: Array = []
var _edit_line: Callable
var _edit_choice: Callable
var _edit_choice_label := ""
var _edit_choice_text: Callable
var _edit_choice_text_label := "改字"
var _play_process_mode: ProcessMode
var _line: Dictionary = {}
var _accent: Color = SPEAKER_INK
var _style_normal: StyleBoxEmpty = StyleBoxEmpty.new()
var _style_hover: StyleBoxFlat = StyleBoxFlat.new()
var _style_pressed: StyleBoxFlat = StyleBoxFlat.new()
## Two-pass layout: the first frame sets the width the text will really wrap at, the
## next one measures what that produced. Measuring in the same frame as the resize is
## how a panel ends up sized for the text it had a moment ago.
var _layout_dirty: bool = false
var _preview_bounds := Rect2()
var _preview_scroll := -1.0
var _layout_stage: int = 0
## The portrait for the line on screen, already resolved and cropped, or null.
var _portrait_texture: Texture2D = null
var _portrait_profile: CharacterProfile = null
## What the last resolve and layout pass decided, for `get_portrait_report()`.
var _portrait_status: String = "none"
var _portrait_message: String = ""
var _portrait_speaker: String = ""
var _portrait_source_size: Vector2 = Vector2.ZERO
## Each distinct problem is warned about once per panel, not once per line.
var _portrait_warned: Dictionary = {}
## Portrait resolutions keyed by profile instance id, so first-use resource loads happen
## during panel initialization rather than while opening a line.
var _portrait_resolution_cache: Dictionary = {}
## The type sizes as authored, before the player's text size multiplies them.
var _base_type: Dictionary = {}
var _text_scale: float = 1.0
## Larger type may use more of the band's budget, never more than the contract in
## `tests/dialogue_layout_test.gd` (72% wide, 66% tall, 45% of the picture).
const LARGE_TEXT_MAX_WIDTH_RATIO := 0.685
const LARGE_TEXT_MAX_HEIGHT_RATIO := 0.65
## When the options cannot all be shown under the line (large type, small window), a
## contiguous range of them is: `_choice_window_count` options from `_choice_window_start`,
## 0 meaning all of them. The cursor, the mouse wheel and the digit keys reach the rest.
var _choice_window_start := 0
var _choice_window_count := 0
var _choice_window_target := -1
## The option a controller or the arrow keys point at, or -1. The buttons themselves keep
## FOCUS_NONE: the highlight is drawn here so a click and a digit still work unchanged.
var _choice_cursor: int = -1
var _stick_frame: int = -1
## The serif with the project Sans behind it as a fallback, built once in `_ready`.
var _serif: FontVariation = null

## What the controller last said about the reading modes (`DialoguePlayback.Mode`).
var _playback_mode: int = 0
## A short sentence on the hint line (why skip stopped), and until when it stays.
var _playback_notice := ""
var _playback_notice_until_msec := 0
var _mode_bar: DialogueModeBar = null
var _touch_footer: HBoxContainer
var _touch_page: Label
var _touch_buttons: Dictionary[StringName, Button] = {}
var _body_touch := -1


func _ready() -> void:
	hide()
	_choices_container.hide()
	_hint_label.hide()
	_remember_base_type()
	if _portrait.material != null:
		# Each panel sets its own fade sides, so it needs its own copy of the material.
		_portrait.material = _portrait.material.duplicate()
	_apply_type()
	_connect_settings()
	refresh_static_text()
	MobileLayout.watch(self, _on_viewport_resized)
	_build_choice_styles()
	_choices_container.add_theme_constant_override("separation", 2)
	_make_band_clickable()
	if MobileLayout.enabled:
		# Shape the entire paragraph before the typewriter starts. Measuring the short
		# prefix would disable scrolling even after the rest of the text was revealed.
		_body_label.visible_characters_behavior = TextServer.VC_CHARS_AFTER_SHAPING
		_build_touch_footer()
		var loc := get_node_or_null(^"/root/Loc")
		if loc != null:
			loc.connect(&"locale_changed", _refresh_touch_footer.unbind(1))
		set_text_scale(UiTextScale.current(self))
	elif not preview_only:
		_build_mode_bar()
	_warm_portrait_resources()
	_queue_fit()


## Everything in the band except the option buttons is transparent to the mouse, and
## the band itself takes the click.
##
## Without this the frame, the containers and the body label each stopped the event on
## their own, so the one part of the screen a reader is looking at was the one part that
## ignored a click. Doing it in one pass also means a node added to the scene later
## cannot quietly eat the click again.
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


## Type is set here rather than only in the scene so the panel has one source of truth
## for its scale, and tests can read the sizes that are really in use.
func _apply_type() -> void:
	var serif := _dialogue_font()
	_speaker_label.add_theme_font_size_override("font_size", speaker_size)
	_speaker_label.add_theme_font_override("font", _tracked_font(serif, 3))
	_speaker_label.uppercase = true
	# A name that would push the role and the source label out of the band is trimmed
	# with an ellipsis instead. The name is the anchor, not a reason to break the frame.
	# It is as wide as its own text (`_fit_speaker_width`), so the role follows it and
	# the two read as one identity; the spacer after them takes the rest of the row.
	_speaker_label.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	_speaker_label.size_flags_horizontal = Control.SIZE_FILL
	_role_label.add_theme_font_size_override("font_size", role_size)
	_badge_label.add_theme_font_size_override("font_size", badge_size)
	_badge_label.add_theme_font_override("font", _tracked_font(_badge_label.get_theme_font("font"), 2))
	_title_label.add_theme_font_size_override("font_size", title_size)
	_title_label.add_theme_font_override("font", serif)
	_hint_label.add_theme_font_size_override("font_size", hint_size)
	_body_label.add_theme_font_size_override("normal_font_size", body_size)
	_body_label.add_theme_font_override("normal_font", serif)


## The dialogue serif, with the project font (the Sans the theme sets) behind it, so a
## character the serif subset does not carry is drawn in Sans instead of as a box.
func _dialogue_font() -> Font:
	if _serif != null:
		return _serif
	_serif = FontVariation.new()
	_serif.base_font = DIALOGUE_FONT
	var sans := _hint_label.get_theme_font("font")
	if sans != null and sans != DIALOGUE_FONT:
		var fallback_fonts: Array[Font] = [sans]
		_serif.fallbacks = fallback_fonts
	return _serif


func _remember_base_type() -> void:
	if not _base_type.is_empty():
		return
	_base_type = {
		"speaker": speaker_size, "role": role_size, "badge": badge_size,
		"title": title_size, "body": body_size, "choice": choice_size, "hint": hint_size,
	}


## The player's text size. Every type size is the authored one times `factor`; the band
## then re-measures around the larger text (it scrolls the body rather than shrink it).
func set_text_scale(factor: float) -> void:
	_remember_base_type()
	_text_scale = maxf(factor, 0.5)
	speaker_size = UiTextScale.scaled(int(_base_type["speaker"]), _text_scale)
	role_size = UiTextScale.scaled(int(_base_type["role"]), _text_scale)
	badge_size = UiTextScale.scaled(int(_base_type["badge"]), _text_scale)
	title_size = UiTextScale.scaled(int(_base_type["title"]), _text_scale)
	body_size = UiTextScale.scaled(int(_base_type["body"]), _text_scale)
	choice_size = UiTextScale.scaled(int(_base_type["choice"]), _text_scale)
	hint_size = UiTextScale.scaled(int(_base_type["hint"]), _text_scale)
	# Before _ready the labels do not exist yet; _ready applies the sizes itself.
	if _speaker_label == null:
		return
	_apply_type()
	for button in _choice_buttons:
		if is_instance_valid(button):
			button.add_theme_font_size_override("font_size", choice_size)
			button.custom_minimum_size = Vector2(0.0, _choice_min_height())
	for button: Button in _touch_buttons.values():
		button.add_theme_font_size_override(&"font_size", UiTextScale.scaled(22, _text_scale))
	_queue_fit()


func get_text_scale() -> float:
	return _text_scale


## Characters per second from Settings; 0 there means "instant".
func set_reveal_speed(cps: float) -> void:
	instant_reveal = cps <= 0.0
	if not instant_reveal:
		characters_per_second = cps
	if instant_reveal and _revealing:
		complete_reveal()


## Portraits are small UI assets, but resolving a path performs a synchronous
## ResourceLoader.load(). Warm the ordinary speaker portraits while the panel is
## initialized, not on the first click that opens a conversation.
func _warm_portrait_resources() -> void:
	var directory := CharacterDirectory.load_cached()
	for character_id: StringName in directory.get_ids():
		var profile := directory.get_profile(character_id)
		if profile != null and profile.has_portrait():
			_portrait_resolution_cache[profile.get_instance_id()] = profile.resolve_portrait()


func _resolve_profile_portrait(profile: CharacterProfile) -> Dictionary:
	var profile_id := profile.get_instance_id()
	if _portrait_resolution_cache.has(profile_id):
		var cached: Dictionary = _portrait_resolution_cache[profile_id]
		return cached
	return profile.resolve_portrait()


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


func _on_input_device_changed(_device: StringName) -> void:
	if has_choices() and _choice_cursor < 0 and MenuStyle.using_gamepad(self):
		_set_choice_cursor(0)
	refresh_static_text()


func _choice_min_height() -> float:
	if MobileLayout.enabled:
		return maxf(32.0 * _text_scale, MobileLayout.hit_size(self))
	return roundf(32.0 * maxf(_text_scale, 1.0))


## A `FontVariation` of `base` with extra letter spacing, for the two short labels that
## are tracked: the name (in the serif) and the source label (in the Sans).
func _tracked_font(base: Font, amount: int) -> Font:
	if base == null:
		return null
	var variation := FontVariation.new()
	variation.base_font = base
	variation.spacing_glyph = amount
	return variation


func show_line(line: Dictionary, keep_state: bool = false) -> void:
	var was_complete := not _revealing
	_line = line
	show()
	_move_to_front()
	line_shown.emit()

	_speaker_label.text = _speaker_text(line)
	_speaker_label.add_theme_color_override("font_color", _speaker_color(line))
	var role_text := _role_text(line)
	_role_label.text = role_text
	_role_label.visible = not role_text.is_empty()

	# The badge is stored as a locale key by the runtime/controller; the panel owns the
	# translation so a language switch only has to call refresh_static_text().
	var badge := _badge_text(line)
	_badge_label.text = badge
	_badge_label.visible = not badge.is_empty()

	_accent = _accent_for(line)
	_apply_accent(_accent)
	_resolve_portrait(line)
	# In the same frame as the name, so a change of speaker never shows the new name
	# beside the old face (or beside an empty slot) while the layout settles.
	_place_portrait(_plan_portrait(size.x))
	_fit_speaker_width(size.x)

	var title := String(line.get("title", ""))
	_title_label.text = title
	_title_label.visible = not title.is_empty()

	_body_label.text = String(line.get("text", ""))
	_preview_scroll = -1.0
	if preview_only or _touch_footer != null:
		_body_touch = -1
		_body_label.get_v_scroll_bar().value = 0.0
	set_choices([])
	if keep_state and was_complete:
		_body_label.visible_characters = -1
		_reveal_progress = float(_body_label.text.length())
		_revealing = false
	elif instant_reveal:
		_body_label.visible_characters = -1
		_reveal_progress = float(_body_label.text.length())
		_revealing = false
	else:
		_body_label.visible_characters = 0
		_reveal_progress = 0.0
		_revealing = _body_label.text.length() > 0

	refresh_static_text()
	_update_hint_visibility()
	_queue_fit()


## Live author controls belong to the real panel. Only its layout/input runs while
## paused; the runtime and the rest of the game stay frozen.
func set_author_controls(edit_line: Callable = Callable(), edit_choice: Callable = Callable(), caption: String = "",
		edit_choice_text: Callable = Callable(), text_caption: String = "改字") -> void:
	if edit_line.is_valid() == _edit_line.is_valid():
		return
	if edit_line.is_valid():
		_play_process_mode = process_mode
		process_mode = Node.PROCESS_MODE_ALWAYS
	else:
		process_mode = _play_process_mode
	_edit_line = edit_line
	_edit_choice = edit_choice
	_edit_choice_label = caption
	_edit_choice_text = edit_choice_text
	_edit_choice_text_label = text_caption
	var cursor := _choice_cursor
	var start := _choice_window_start
	set_choices(_shown_choices)
	_choice_window_start = start
	if cursor >= 0:
		_set_choice_cursor(cursor)
	refresh_static_text()


func update_author_body(text: String) -> void:
	if _edit_line.is_valid() and _replace_body_text(text):
		_queue_fit()


## Text-only redraw for a detached panel. Its caller has already matched the line
## and option IDs; the choice buttons, their cursor/window, and portrait stay put.
func update_preview_text(text: String, choices: PackedStringArray) -> void:
	if not preview_only or choices.size() != _choice_buttons.size():
		return
	var position := _body_label.get_v_scroll_bar().value
	var changed := _replace_body_text(text)
	for index in choices.size():
		var label := "%d.  %s" % [index + 1, choices[index]]
		if _choice_buttons[index].text != label:
			_choice_buttons[index].text = label
			changed = true
	if changed:
		if _preview_scroll < 0.0 and position > 0.0:
			_preview_scroll = position
		_queue_fit()


func _replace_body_text(text: String) -> bool:
	if _body_label.text == text:
		return false
	var position := _body_label.get_v_scroll_bar().value
	if _preview_scroll < 0.0 and position > 0.0:
		_preview_scroll = position
	_line["text"] = text
	_body_label.text = text
	_body_label.visible_characters = -1
	_reveal_progress = float(text.length())
	_revealing = false
	return true


func set_choices(choices: Array) -> void:
	_shown_choices = choices.duplicate()
	for row: Control in _choice_rows:
		_choices_container.remove_child(row)
		row.queue_free()
	_choice_rows.clear()
	_choice_buttons.clear()
	_choice_cursor = -1
	_choice_window_start = 0
	_choice_window_count = 0
	_choice_window_target = -1
	_choices_container.hide()
	_choice_rule.visible = false
	if choices.is_empty():
		_refresh_touch_footer()
		_queue_fit()
		return

	for index in choices.size():
		var choice: Dictionary = choices[index]
		var button := Button.new()
		button.name = "Choice%d" % (index + 1)
		button.text = "%d.  %s" % [index + 1, String(choice.get("text", ""))]
		button.alignment = HORIZONTAL_ALIGNMENT_LEFT
		button.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		button.focus_mode = Control.FOCUS_NONE
		button.mouse_filter = Control.MOUSE_FILTER_STOP
		button.add_theme_font_size_override("font_size", choice_size)
		button.add_theme_font_override("font", _dialogue_font())
		button.add_theme_constant_override("outline_size", 0)
		button.custom_minimum_size = Vector2(0.0, _choice_min_height())
		button.set_meta(&"chosen_before", bool(choice.get("chosen_before", false)))
		_apply_choice_colors(button)
		button.add_theme_stylebox_override("normal", _style_normal)
		button.add_theme_stylebox_override("hover", _style_hover)
		button.add_theme_stylebox_override("pressed", _style_pressed)
		button.add_theme_stylebox_override("hover_pressed", _style_pressed)
		button.add_theme_stylebox_override("focus", _style_normal)
		button.add_theme_stylebox_override("disabled", _style_normal)
		button.pressed.connect(_on_choice_button_pressed.bind(index))
		var row := _choice_row(button, String(choice.get("choice_id", "")))
		_choices_container.add_child(row)
		_choice_rows.append(row)
		_choice_buttons.append(button)
	_choices_container.show()
	_choice_rule.visible = true
	if MenuStyle.using_gamepad(self):
		_set_choice_cursor(0)
	if _revealing:
		complete_reveal()
	refresh_static_text()
	_update_hint_visibility()
	_queue_fit()
	choices_presented.emit()


func _choice_row(button: Button, choice_id: String) -> Control:
	if not _edit_choice.is_valid():
		return button
	var row := HBoxContainer.new()
	row.name = String(button.name) + "AuthorRow"
	row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	button.mouse_filter = Control.MOUSE_FILTER_IGNORE
	button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_child(button)
	if not choice_id.is_empty():
		var edit := Button.new()
		edit.name = "EditChoice"
		edit.text = _edit_choice_label
		edit.add_theme_font_size_override(&"font_size", 17)
		var style := MenuStyle.panel_style()
		style.set_content_margin_all(5.0)
		edit.add_theme_stylebox_override(&"normal", style)
		edit.custom_minimum_size = Vector2(58, 30)
		edit.pressed.connect(_edit_choice.bind(choice_id))
		row.add_child(edit)
		if MobileLayout.enabled:
			MobileLayout.enlarge(edit)
		if _edit_choice_text.is_valid():
			var wording := Button.new()
			wording.name = "ChoiceTextEdit"
			wording.text = _edit_choice_text_label
			wording.add_theme_font_size_override(&"font_size", 17)
			var text_style := MenuStyle.panel_style()
			text_style.set_content_margin_all(5.0)
			wording.add_theme_stylebox_override(&"normal", text_style)
			wording.custom_minimum_size = Vector2(58, 30)
			wording.pressed.connect(_edit_choice_text.bind(choice_id))
			row.add_child(wording)
			if MobileLayout.enabled:
				MobileLayout.enlarge(wording)
	return row


func close() -> void:
	hide()
	_body_touch = -1
	_line = {}
	_revealing = false
	set_choices([])
	_clear_portrait()


## Text of the source badge currently shown, for the language switch and tests.
func get_speaker_badge_text() -> String:
	return _badge_label.text if _badge_label != null else ""


func get_speaker_text() -> String:
	return _speaker_label.text if _speaker_label != null else ""


func is_revealing() -> bool:
	return _revealing


func complete_reveal() -> void:
	if not _revealing:
		return
	_body_label.visible_characters = _body_label.text.length()
	_revealing = false


func has_choices() -> bool:
	return not _choice_buttons.is_empty()


## The option buttons, in order. Read by the tests that click them for real.
func get_choice_buttons() -> Array[Button]:
	return _choice_buttons.duplicate()


## Where each option actually on screen sits right now, and which stable id it carries -
## `{id, rect}` per visible row. The live editor's unpaused controls place themselves from
## these facts; the panel only reports them, so the editor stays a stranger to how the
## rows are built and the panel stays a stranger to why anyone is measuring them.
func presented_choices() -> Array[Dictionary]:
	var presented: Array[Dictionary] = []
	if not is_visible_in_tree():
		return presented
	for index in _choice_buttons.size():
		var button := _choice_buttons[index]
		if button == null or not button.is_visible_in_tree():
			continue
		var id := ""
		if index < _shown_choices.size():
			id = String((_shown_choices[index] as Dictionary).get("choice_id", ""))
		if not id.is_empty():
			presented.append({"id": id, "rect": button.get_global_rect()})
	return presented


## The option a controller or the arrow keys point at, or -1 when none is marked.
func get_choice_cursor() -> int:
	return _choice_cursor


func _set_choice_cursor(index: int) -> void:
	if _choice_buttons.is_empty():
		_choice_cursor = -1
		return
	_choice_cursor = clampi(index, 0, _choice_buttons.size() - 1)
	for i in _choice_buttons.size():
		var button := _choice_buttons[i]
		if not is_instance_valid(button):
			continue
		var marked := i == _choice_cursor
		button.add_theme_stylebox_override("normal", _style_hover if marked else _style_normal)
		var color := CHOICE_LIT if marked else _choice_rest_color(button)
		button.add_theme_color_override("font_color", color)
	if _choice_window_count > 0:
		reveal_choice(_choice_cursor)


## Brings option `index` into the shown range when only some options fit. A no-op when
## all of them are shown.
func reveal_choice(index: int) -> void:
	if index < 0 or index >= _choice_buttons.size() or _choice_window_count <= 0:
		return
	_choice_window_target = index
	if index < _choice_window_start:
		_choice_window_start = index
	elif index >= _choice_window_start + _choice_window_count:
		_choice_window_start = index - _choice_window_count + 1
	_queue_fit()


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
	return _body_label


func get_body_text() -> String:
	return _body_label.text if _body_label != null else ""


func is_body_scrolling() -> bool:
	return _body_label != null and _body_label.scroll_active


## Re-resolves every string the panel owns. Called on language switches and
## whenever a line is shown, so hints and badges never stay in the old language.
func refresh_static_text() -> void:
	if _hint_label == null:
		return
	_hint_label.text = _playback_notice if _touch_footer != null else _hint_text()
	_update_hint_visibility()
	_refresh_mode_bar()
	_fit_mode_bar()
	if _line.is_empty():
		return
	_badge_label.text = _badge_text(_line)
	_role_label.text = _role_text(_line)
	_speaker_label.text = _speaker_text(_line)
	_choice_rule.visible = has_choices()
	_queue_fit()


## The hint names the keys or buttons actually bound, for the device in use.
func _hint_text() -> String:
	var keys := {
		"log": MenuStyle.key(self, &"backlog"),
		"language": MenuStyle.key(self, &"toggle_language"),
		"advance": MenuStyle.key(self, &"dialogue_advance"),
		"count": _choice_buttons.size(),
	}
	var pad := MenuStyle.using_gamepad(self)
	if has_choices():
		var text := L10n.t("ui.dialogue_choose_pad" if pad else "ui.dialogue_choose", keys)
		if _choice_window_count > 0:
			# Which options are on screen, so a partial list never reads as the whole one.
			text += "    %d-%d / %d" % [
				_choice_window_start + 1,
				_choice_window_start + _choice_window_count,
				_choice_buttons.size(),
			]
		return text
	var modes := {
		"auto": MenuStyle.key(self, &"dialogue_auto"),
		"skip": MenuStyle.key(self, &"dialogue_skip"),
	}
	if not _playback_notice.is_empty():
		return _playback_notice
	if _playback_mode == DialoguePlayback.Mode.AUTO:
		return L10n.t("ui.dialogue_auto_on_mouse" if _on_mouse() else "ui.dialogue_auto_on", modes)
	if _playback_mode == DialoguePlayback.Mode.SKIP:
		return L10n.t("ui.dialogue_skip_on_mouse" if _on_mouse() else "ui.dialogue_skip_on", modes)
	# In manual mode the hint is exactly what it always was: the inputs for auto and skip
	# are named by the mode bar at the start of the line, which never widens the band.
	if preview_only:
		return L10n.t("menu.continue") + "  [" + str(keys["advance"]) + "]"
	if _on_mouse():
		return L10n.t("ui.dialogue_continue_mouse", keys)
	return L10n.t("ui.dialogue_continue_pad" if pad else "ui.dialogue_continue", keys)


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
		# The containers resize after layout, not during it. Reapply the old
		# offset once the scrollbar knows its new range and page height.
		_body_label.get_content_height()
		_body_label.get_v_scroll_bar().value = _preview_scroll
		_preview_scroll = -1.0
	if not _revealing or _edit_line.is_valid():
		return
	var direction := 1.0
	if not MobileLayout.enabled and Input.is_action_pressed("dialogue_advance"):
		direction = skip_multiplier
	_reveal_progress += characters_per_second * direction * delta
	var total := _body_label.text.length()
	_body_label.visible_characters = mini(int(_reveal_progress), total)
	if _body_label.visible_characters >= total:
		_revealing = false


## A click on the band. The option buttons take their own clicks before this runs, so
## what arrives here is a click on the reading surface: it continues the line, finishes
## one that is still typing, or does nothing while a choice is open.
func _gui_input(event: InputEvent) -> void:
	if MobileLayout.enabled and _touch_reading(event):
		accept_event()
		return
	var mouse := event as InputEventMouseButton
	if mouse != null and mouse.pressed and _choice_window_count > 0 and (
		mouse.button_index == MOUSE_BUTTON_WHEEL_UP or mouse.button_index == MOUSE_BUTTON_WHEEL_DOWN
	):
		# A partial list of options scrolls under the wheel.
		accept_event()
		if mouse.button_index == MOUSE_BUTTON_WHEEL_UP:
			reveal_choice(_choice_window_start - 1)
		else:
			reveal_choice(_choice_window_start + _choice_window_count)
		return
	if mouse == null or mouse.button_index != MOUSE_BUTTON_LEFT or not mouse.pressed:
		return
	# Swallowed either way: reading must never walk the character or use whatever
	# stands behind the band.
	accept_event()
	if _edit_line.is_valid():
		if mouse.double_click:
			_edit_line.call()
		return
	if not has_choices():
		_request_advance()


func _notification(what: int) -> void:
	if what in [NOTIFICATION_APPLICATION_FOCUS_OUT, NOTIFICATION_APPLICATION_PAUSED, NOTIFICATION_PAUSED]:
		_body_touch = -1


func _touch_reading(event: InputEvent) -> bool:
	if event is InputEventScreenTouch:
		var touch := event as InputEventScreenTouch
		if touch.pressed and _body_touch < 0 and _body_label.scroll_active \
				and _body_label.get_global_rect().has_point((get_global_transform() * touch.position)):
			_body_touch = touch.index
		elif not touch.pressed and touch.index == _body_touch:
			_body_touch = -1
		return true
	if event is InputEventScreenDrag:
		var drag := event as InputEventScreenDrag
		if drag.index == _body_touch:
			_body_label.get_content_height() # Resolve the range if the view just resized.
			_body_label.get_v_scroll_bar().value -= drag.relative.y
		return true
	return MobileLayout.is_emulated_mouse(event)


func _unhandled_input(event: InputEvent) -> void:
	if not visible or _edit_line.is_valid():
		return
	if MobileLayout.enabled and (MobileLayout.is_emulated_mouse(event) or event is InputEventScreenTouch):
		get_viewport().set_input_as_handled()
		return

	if event.is_action_pressed("backlog"):
		get_viewport().set_input_as_handled()
		backlog_requested.emit()
		return

	# The reading modes answer during a choice as well: auto can be switched on while the
	# options wait, and skip simply stops there again.
	if _is_pressed(event, [&"dialogue_auto"]):
		get_viewport().set_input_as_handled()
		auto_toggle_requested.emit()
		return
	if _is_pressed(event, [&"dialogue_skip"]):
		get_viewport().set_input_as_handled()
		skip_requested.emit()
		return

	# A left click that reaches this point landed outside the band. With the panel up it
	# is consumed and dropped: it is not an advance, and it is not a walk either.
	if event is InputEventMouseButton:
		var mouse := event as InputEventMouseButton
		if mouse.button_index == MOUSE_BUTTON_LEFT and mouse.pressed:
			get_viewport().set_input_as_handled()
		return

	if has_choices():
		var index := _digit_from_event(event)
		if index >= 0 and index < _choice_buttons.size():
			get_viewport().set_input_as_handled()
			choice_selected.emit(index)
		elif _is_pressed(event, [&"ui_up", &"move_forward"]):
			get_viewport().set_input_as_handled()
			_move_choice_cursor(-1)
		elif _is_pressed(event, [&"ui_down", &"move_back"]):
			get_viewport().set_input_as_handled()
			_move_choice_cursor(1)
		elif _choice_cursor >= 0 and _is_pressed(event, [&"dialogue_advance", &"ui_accept"]):
			get_viewport().set_input_as_handled()
			choice_selected.emit(_choice_cursor)
		return

	if event.is_action_pressed("dialogue_advance"):
		get_viewport().set_input_as_handled()
		_request_advance()


## A fresh press of any of `actions` (a held stick or key does not repeat a move).
func _is_pressed(event: InputEvent, actions: Array) -> bool:
	if event is InputEventKey and (event as InputEventKey).echo:
		return false
	for action: StringName in actions:
		if not InputMap.has_action(action) or not event.is_action_pressed(action):
			continue
		if event is InputEventJoypadMotion:
			# A stick sends a stream of events past the deadzone; only the one that crosses
			# it counts, and only once per frame.
			var frame := Engine.get_process_frames()
			if not Input.is_action_just_pressed(action) or frame == _stick_frame:
				return false
			_stick_frame = frame
		return true
	return false


## One definition of "continue": finish the line if it is still typing, otherwise ask
## for the next one. The click and the key both go through it so they cannot drift.
func _request_advance() -> void:
	if _edit_line.is_valid() or has_choices():
		return
	if _revealing:
		complete_reveal()
		return
	advance_requested.emit()


func _on_choice_button_pressed(index: int) -> void:
	if not _edit_line.is_valid():
		choice_selected.emit(index)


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


## Runs the pending layout pass now, for a caller that has to read the band's geometry
## before the next frame (the live line editor opening on the words the author just
## pressed). It is the same pass `_process` would run, so nothing is applied twice; a
## panel with no pending pass pays nothing.
func settle_now() -> void:
	if not _layout_dirty or not visible:
		return
	_settle_layout()
	_fit_mode_bar()


# --- Reading modes ---------------------------------------------------------------


## The reading mode the controller is in (`DialoguePlayback.Mode`), and optionally a short
## sentence to show on the hint line for a moment (why skip stopped).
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


## The hint line as it is shown, for the tests.
func get_hint_text() -> String:
	return _hint_label.text if _hint_label != null else ""


## The "Auto" / "Skip" words, for the tests that click them.
func get_mode_bar() -> DialogueModeBar:
	return _mode_bar


func _build_mode_bar() -> void:
	_mode_bar = DialogueModeBar.new()
	_hint_label.add_child(_mode_bar)
	# The room at the start of the hint line changes with the band's width and the text.
	_hint_label.resized.connect(_fit_mode_bar)
	_mode_bar.auto_pressed.connect(func() -> void: auto_toggle_requested.emit())
	_mode_bar.skip_pressed.connect(func() -> void: skip_requested.emit())
	_refresh_mode_bar()


func _refresh_mode_bar() -> void:
	_refresh_touch_footer()
	if _mode_bar == null:
		return
	if _on_mouse():
		_mode_bar.set_labels(L10n.t("ui.dialogue_mode_auto"), L10n.t("ui.dialogue_mode_skip"))
	else:
		_mode_bar.set_labels(
			L10n.t("ui.dialogue_mode_auto_key", {"key": MenuStyle.key(self, &"dialogue_auto")}),
			L10n.t("ui.dialogue_mode_skip_key", {"key": MenuStyle.key(self, &"dialogue_skip")}),
		)
	_mode_bar.set_state(
		_playback_mode == DialoguePlayback.Mode.AUTO, _playback_mode == DialoguePlayback.Mode.SKIP
	)


## Puts the two words at the start of the hint line when the hint's own text leaves room.
func _fit_mode_bar() -> void:
	if _mode_bar == null or _hint_label == null:
		return
	var font := _hint_label.get_theme_font(&"font")
	var font_size := _hint_label.get_theme_font_size(&"font_size")
	_mode_bar.set_type(font, font_size)
	var text_width := 0.0
	if font != null:
		text_width = font.get_string_size(
			_hint_label.text, HORIZONTAL_ALIGNMENT_LEFT, -1.0, font_size
		).x
	_mode_bar.fit_into(_hint_label.size, text_width)


# --- Touch reading tray ------------------------------------------------------


func _build_touch_footer() -> void:
	_touch_footer = HBoxContainer.new()
	_touch_footer.name = "TouchReading"
	_touch_footer.add_theme_constant_override(&"separation", 10)
	_hint_label.get_parent().add_child(_touch_footer)
	if not preview_only:
		_touch_button(&"auto", func() -> void: auto_toggle_requested.emit())
		_touch_button(&"skip", func() -> void: skip_requested.emit())
		_touch_button(&"log", func() -> void: backlog_requested.emit())
	_touch_page = Label.new()
	_touch_page.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_touch_page.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_touch_page.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	_touch_page.add_theme_color_override(&"font_color", Palette.RED_INK)
	_touch_footer.add_child(_touch_page)
	_touch_button(&"previous", func() -> void: reveal_choice(_choice_window_start - 1))
	_touch_button(&"next", func() -> void: reveal_choice(_choice_window_start + _choice_window_count))
	_touch_button(&"continue", _request_advance)
	_hint_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_refresh_touch_footer()


func _touch_button(id: StringName, action: Callable) -> void:
	var button := Button.new()
	button.name = String(id).capitalize()
	button.focus_mode = Control.FOCUS_NONE
	button.add_theme_font_override(&"font", _dialogue_font())
	button.add_theme_font_size_override(&"font_size", 28)
	button.add_theme_color_override(&"font_color", Palette.RED_INK)
	button.add_theme_color_override(&"font_pressed_color", Palette.RED_INK_LIT)
	button.add_theme_stylebox_override(&"normal", _style_normal)
	button.add_theme_stylebox_override(&"hover", _style_hover)
	button.add_theme_stylebox_override(&"pressed", _style_pressed)
	button.add_theme_stylebox_override(&"disabled", _style_normal)
	button.pressed.connect(action)
	_touch_footer.add_child(button)
	_touch_buttons[id] = button
	MobileLayout.enlarge(button)


func _refresh_touch_footer() -> void:
	if _touch_footer == null:
		return
	_touch_buttons[&"continue"].text = L10n.t("ui.dialogue_touch_continue")
	var author := _edit_line.is_valid()
	_touch_buttons[&"continue"].visible = not author and not has_choices()
	if not preview_only:
		for id in [&"auto", &"skip", &"log"]:
			_touch_buttons[id].visible = not author
		_touch_buttons[&"auto"].text = L10n.t("ui.dialogue_mode_auto")
		_touch_buttons[&"skip"].text = L10n.t("ui.dialogue_mode_skip")
		_touch_buttons[&"log"].text = L10n.t("settings.action.backlog")
		_touch_buttons[&"auto"].add_theme_color_override(
			&"font_color", Palette.RED_INK_LIT if _playback_mode == DialoguePlayback.Mode.AUTO else Palette.RED_INK
		)
		_touch_buttons[&"skip"].add_theme_color_override(
			&"font_color", Palette.RED_INK_LIT if _playback_mode == DialoguePlayback.Mode.SKIP else Palette.RED_INK
		)
	_touch_buttons[&"previous"].text = "‹"
	_touch_buttons[&"next"].text = "›"
	var paged := _choice_window_count > 0
	_touch_buttons[&"previous"].visible = paged
	_touch_buttons[&"next"].visible = paged
	_touch_page.text = "" if not paged else "%d–%d / %d" % [
		_choice_window_start + 1, _choice_window_start + _choice_window_count, _choice_buttons.size(),
	]
	_touch_page.add_theme_font_size_override(&"font_size", UiTextScale.scaled(17, _text_scale))
	_touch_buttons[&"previous"].disabled = _choice_window_start <= 0 or _choice_window_count == 0
	_touch_buttons[&"next"].disabled = _choice_window_count == 0 \
		or _choice_window_start + _choice_window_count >= _choice_buttons.size()


# --- Layout -----------------------------------------------------------------


## A detached preview can reserve room for an adjacent control without changing how
## the real dialogue panel is laid out. An empty rect restores the normal safe area.
func set_preview_bounds(bounds: Rect2) -> void:
	if _preview_bounds == bounds:
		return
	_preview_bounds = bounds
	_queue_fit()


func _settle_layout() -> void:
	var viewport_size := get_viewport_rect().size
	if viewport_size.x <= 1.0 or viewport_size.y <= 1.0:
		return
	var safe := MobileLayout.safe_rect(self)
	if _preview_bounds.has_area():
		safe = safe.intersection(_preview_bounds)
	var margin := minf(safe.size.x * side_margin_ratio, side_margin_max)
	var foot := bottom_margin + viewport_size.y - safe.end.y if _preview_bounds.has_area() else bottom_margin
	if _touch_footer != null:
		margin = MobileLayout.EDGE
		foot = viewport_size.y - safe.end.y + MobileLayout.EDGE
	var left := safe.position.x + margin
	# Larger type gets a wider, taller band (within the contract), so a paragraph that fits
	# at the standard size still fits instead of scrolling. At the standard size both
	# ratios are exactly the authored ones.
	var grow := maxf(_text_scale, 1.0)
	var width_ratio := band_width_ratio
	var height_ratio := max_height_ratio
	if grow > 1.0:
		width_ratio = maxf(band_width_ratio, minf(band_width_ratio * grow, LARGE_TEXT_MAX_WIDTH_RATIO))
		height_ratio = maxf(
			max_height_ratio,
			minf(max_height_ratio * (1.0 + (grow - 1.0) * 0.5), LARGE_TEXT_MAX_HEIGHT_RATIO)
		)
	var width := clampf(safe.size.x * width_ratio, band_min_width, band_max_width * grow)
	width = minf(width, safe.size.x - margin * 2.0)
	var max_height := safe.size.y * height_ratio
	if _touch_footer != null:
		width = safe.size.x - margin * 2.0
		max_height = safe.size.y * 0.79
	# The portrait lives in the name row, so the band is where it is without one.
	var portrait_plan := _plan_portrait(width)

	if _layout_stage == 0:
		# Give the frame the width the text will really wrap at, but keep its current
		# height while the containers settle. Expanding to max_height here and shrinking
		# on the next frame made the visible band flash on every line change.
		var retained_height := minf(size.y, max_height)
		offset_left = left
		offset_right = left + width
		offset_bottom = -foot
		offset_top = -foot - retained_height
		# Touch and detached previews measure shaped height instead of letting the
		# label's previous wrap impose a minimum height on the container.
		_body_label.fit_content = _touch_footer == null and not preview_only
		if not preview_only:
			_body_label.scroll_active = false
		_body_label.custom_minimum_size = Vector2(0.0, 0.0)
		# Measure with every option, then decide how many can be shown.
		for row: Control in _choice_rows:
			row.visible = true
		_place_portrait(portrait_plan)
		_fit_speaker_width(width)
		_layout_stage = 1
		_layout_dirty = true
		return

	var needed: float = _frame.get_combined_minimum_size().y
	var body_height := _body_label.get_combined_minimum_size().y
	if _touch_footer != null or preview_only:
		var content_height := float(_body_label.get_content_height())
		needed += maxf(0.0, content_height - body_height)
		body_height = maxf(content_height, body_height)
	var scrolling := needed > max_height + 0.5
	var height := max_height if scrolling else clampf(needed, min_height, max_height)
	offset_top = -foot - height
	if preview_only:
		_body_label.scroll_active = scrolling
	if scrolling:
		# The body keeps the room that is left and scrolls; nothing is cut off and no
		# type size is reduced to force the paragraph in.
		_body_label.fit_content = false
		_body_label.scroll_active = true
	_body_label.custom_minimum_size = Vector2(0.0, 0.0)
	var was_windowed := _choice_window_count > 0
	_choice_window_count = 0
	if scrolling and not _choice_buttons.is_empty():
		_fit_choice_window(needed, max_height, body_height)
	if _touch_footer == null and (was_windowed or _choice_window_count > 0):
		_hint_label.text = _hint_text()
	_place_portrait(portrait_plan)
	_fit_speaker_width(width)
	_layout_stage = 0
	_layout_dirty = false
	_fit_mode_bar()
	_refresh_touch_footer()
	_rule_paper()
	layout_settled.emit()


## Puts the paper's rules under the body's lines: the first on the first line's baseline,
## then one per line pitch (the serif's height plus the body's line separation), so the
## sentence sits on the rules the way handwriting would.
func _rule_paper() -> void:
	if _paper == null:
		return
	var font := _body_label.get_theme_font(&"normal_font")
	if font == null:
		return
	var pitch := font.get_height(body_size) + float(_body_label.get_theme_constant(&"line_separation"))
	var top := _body_label.global_position.y - global_position.y
	_paper.set_rules(top + font.get_ascent(body_size) + 3.0, pitch)


## When the line and all of its options cannot share the band, the body keeps two lines
## (scrolling) and the options show the longest run that fits, always including the one
## the cursor or the wheel asked for. Nothing is shrunk and nothing is cut off.
func _fit_choice_window(needed: float, max_height: float, body_height: float) -> void:
	var choices_height := _choices_container.get_combined_minimum_size().y
	# One line of the paragraph always stays readable above the options.
	var body_floor := roundf(float(body_size) * 1.45 + 10.0)
	var other := needed - choices_height - body_height
	var room := max_height - other - body_floor
	if room >= choices_height:
		return
	var heights: Array[float] = []
	for row: Control in _choice_rows:
		heights.append(row.get_combined_minimum_size().y)
	var gap := float(_choices_container.get_theme_constant(&"separation"))
	var total := heights.size()
	var start := clampi(_choice_window_start, 0, total - 1)
	var target := _choice_window_target if _choice_window_target >= 0 else _choice_cursor
	if target >= 0 and target < start:
		start = target
	var count := _window_count(heights, gap, start, room)
	if target >= 0 and target >= start + count:
		# Slide back from the target until the run is as long as fits.
		start = target
		var used := heights[target]
		while start > 0 and used + gap + heights[start - 1] <= room:
			start -= 1
			used += gap + heights[start]
		count = target - start + 1
	_choice_window_start = start
	_choice_window_count = count
	var shown := 0.0
	for index in total:
		var inside := index >= start and index < start + count
		_choice_rows[index].visible = inside
		if inside:
			shown += heights[index] + (gap if index > start else 0.0)
	if body_height <= max_height - other - shown:
		# With fewer options on screen the whole paragraph fits again: no scrolling.
		_body_label.fit_content = _touch_footer == null
		_body_label.scroll_active = false
		_body_label.custom_minimum_size = Vector2(0.0, 0.0)
	else:
		_body_label.custom_minimum_size = Vector2(0.0, body_floor)


func _window_count(heights: Array[float], gap: float, start: int, room: float) -> int:
	var used := 0.0
	var count := 0
	for index in range(start, heights.size()):
		var extra := heights[index] + (gap if count > 0 else 0.0)
		if count > 0 and used + extra > room:
			break
		used += extra
		count += 1
	return maxi(count, 1)


## Everything the layout produced, for the tests and for a screenshot caption.
func get_layout_report() -> Dictionary:
	var rect := get_global_rect()
	var body_rect := _body_label.get_global_rect()
	return {
		"viewport": get_viewport_rect().size,
		"panel_rect": rect,
		"body_rect": body_rect,
		"body_content_height": _body_label.get_content_height(),
		"body_scrolling": _body_label.scroll_active,
		"body_font_size": _body_label.get_theme_font_size("normal_font_size"),
		"speaker_font_size": _speaker_label.get_theme_font_size("font_size"),
		"choice_count": _choice_buttons.size(),
		"choices_windowed": _choice_window_count > 0,
		"choice_font_size": choice_size,
		"dialogue_font": DIALOGUE_FONT.resource_path,
		"body_font_path": _font_path(_body_label.get_theme_font("normal_font")),
		"speaker_font_path": _font_path(_speaker_label.get_theme_font("font")),
		"covers_width": rect.size.x / maxf(get_viewport_rect().size.x, 1.0),
		"covers_height": rect.size.y / maxf(get_viewport_rect().size.y, 1.0),
	}


## The file a font (or the font a variation is built on) was loaded from, for the report.
func _font_path(font: Font) -> String:
	var current := font
	while current is FontVariation:
		current = (current as FontVariation).base_font
	return current.resource_path if current != null else ""


## What the portrait layer is doing for the line on screen, for tests and for anyone
## wondering why a portrait did not appear.
##
## - `status`: "none" (the speaker has no portrait), "ok", "no_room", or a failure
##   code from `CharacterProfile.resolve_portrait()`;
## - `message`: why, when the status is not "none" or "ok";
## - `visible` / `rect`: whether it is drawn and where, in viewport coordinates;
## - `side`: "left" (it leads the name row) or "" when nothing is drawn;
## - `slot_width`: the width the name row gives up for it, 0 when nothing is drawn;
## - `mouse_filter`: always `MOUSE_FILTER_IGNORE` - the portrait never takes a click.
func get_portrait_report() -> Dictionary:
	var shown := _portrait != null and _portrait.visible and visible
	return {
		"status": _portrait_status,
		"message": _portrait_message,
		"speaker_id": _portrait_speaker,
		"visible": shown,
		"rect": _portrait.get_global_rect() if shown else Rect2(),
		"side": "left" if shown else "",
		"slot_width": _portrait_slot.custom_minimum_size.x if shown else 0.0,
		"source_size": _portrait_source_size,
		"mouse_filter": _portrait.mouse_filter if _portrait != null else -1,
	}


# --- Portrait ---------------------------------------------------------------


## Finds and resolves the portrait for a line. The profile normally comes from the
## character directory by `speaker_id`; a line may carry its own `portrait_profile`
## (a CharacterProfile) instead, which is how a test or a future scene-specific
## portrait supplies one without touching the shipped profiles.
func _resolve_portrait(line: Dictionary) -> void:
	_portrait_texture = null
	_portrait_profile = null
	_portrait_status = "none"
	_portrait_message = ""
	_portrait_source_size = Vector2.ZERO
	_portrait_speaker = String(line.get("speaker_id", ""))

	var profile := _portrait_profile_for(line)
	if profile == null:
		return
	var resolved := _resolve_profile_portrait(profile)
	_portrait_status = String(resolved.get("status", "none"))
	_portrait_message = String(resolved.get("message", ""))
	_portrait_source_size = resolved.get("source_size", Vector2.ZERO)
	if _portrait_status == "ok":
		_portrait_texture = resolved.get("texture", null)
		_portrait_profile = profile
	elif _portrait_status != "none":
		_warn_portrait(_portrait_message)


func _portrait_profile_for(line: Dictionary) -> CharacterProfile:
	var injected: Variant = line.get("portrait_profile", null)
	if injected is CharacterProfile:
		return injected as CharacterProfile
	var speaker_id := StringName(String(line.get("speaker_id", "")))
	if speaker_id == &"":
		return null
	return CharacterDirectory.load_cached().get_profile(speaker_id)


## Where the identity portrait goes, in the band's own coordinates, or {} for none.
##
## Nothing here is a fixed pixel size. The bottom is the bottom of the name row and the
## top is at least the band's top edge, so the portrait grows with the name's type (and
## the player's text size); on a taller window it may rise into the wash, up to
## `portrait_screen_ratio` of the window height and never more than
## `portrait_overhang_max` above the band. The width follows the picture's own proportion
## (after the profile's crop), capped at a share of the text column; a picture that would
## be wider is scaled down as a whole. The band and the body are not part of the plan:
## they are the same with and without a portrait.
func _plan_portrait(band_width: float) -> Dictionary:
	if _portrait_texture == null or _portrait_profile == null:
		return {}
	var texture_size := _portrait_texture.get_size()
	if texture_size.x < 1.0 or texture_size.y < 1.0:
		return {}
	var style := _frame.get_theme_stylebox(&"panel")
	var column_left := style.get_margin(SIDE_LEFT) if style != null else 0.0
	var column := band_width - column_left - (style.get_margin(SIDE_RIGHT) if style != null else 0.0)
	var row_bottom := _header_row_top(style) + _header_row.get_combined_minimum_size().y
	var overhang := minf(portrait_overhang_max, maxf(-_wash.offset_top, 0.0))
	var height := clampf(
		get_viewport_rect().size.y * portrait_screen_ratio, row_bottom, row_bottom + overhang
	)
	var width := height * texture_size.x / texture_size.y
	var max_width := column * portrait_max_column_ratio
	if width > max_width:
		height *= max_width / width
		width = max_width
	if width < portrait_min_width:
		if _portrait_status != "no_room":
			_portrait_status = "no_room"
			_portrait_message = (
				"Character '%s': only %.0f px of the %.0f px band are left for the portrait; it is not shown."
				% [String(_portrait_profile.character_id), maxf(width, 0.0), band_width]
			)
			_warn_portrait(_portrait_message)
		return {}
	if _portrait_status == "no_room":
		_portrait_status = "ok"
		_portrait_message = ""
	return {"rect": Rect2(column_left, row_bottom - height, width, height)}


## The name as wide as its text, or as the row leaves it: the text column less everything
## else shown in the name row (the portrait slot, the role, the source label) and the
## row's spacing. A name that does not fit is trimmed with an ellipsis by the label.
func _fit_speaker_width(band_width: float) -> void:
	var font := _speaker_label.get_theme_font(&"font")
	var text := _speaker_label.text.to_upper()
	var natural := 0.0
	if font != null and not text.is_empty():
		natural = ceilf(font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, speaker_size).x)
		natural += 2.0
	var style := _frame.get_theme_stylebox(&"panel")
	var room := band_width
	if style != null:
		room -= style.get_margin(SIDE_LEFT) + style.get_margin(SIDE_RIGHT)
	var gap := float(_header_row.get_theme_constant(&"separation"))
	for child in _header_row.get_children():
		var control := child as Control
		if control != null and control != _speaker_label and control.visible:
			room -= control.get_combined_minimum_size().x + gap
	# Whole pixels, with a little to spare: the container rounds each child it places, and
	# a row a fraction too wide would widen the frame (and with it the body) by a pixel.
	_speaker_label.custom_minimum_size.x = clampf(natural, 0.0, maxf(floorf(room) - 2.0, 0.0))


## The name row's top edge in the band: the frame's top padding plus whatever the content
## column stacks above the row (the source hairline), each with the column's spacing.
func _header_row_top(style: StyleBox) -> float:
	var top := style.get_margin(SIDE_TOP) if style != null else 0.0
	var gap := float(_content.get_theme_constant(&"separation"))
	for child in _content.get_children():
		if child == _header_row:
			break
		var control := child as Control
		if control != null and control.visible:
			top += control.get_combined_minimum_size().y + gap
	return top


## Puts the portrait where the plan says and gives the name row the room for it. Without
## a plan the slot is hidden, so the name row is exactly what it is without portraits.
func _place_portrait(plan: Dictionary) -> void:
	if plan.is_empty():
		_portrait.visible = false
		_portrait.texture = null
		_portrait_slot.visible = false
		_portrait_slot.custom_minimum_size = Vector2.ZERO
		return
	var rect: Rect2 = plan["rect"]
	_portrait.texture = _portrait_texture
	_portrait.position = rect.position
	_portrait.size = rect.size
	_portrait_slot.custom_minimum_size = Vector2(ceilf(rect.size.x), 0.0)
	_portrait_slot.visible = true
	var fade := _portrait.material as ShaderMaterial
	if fade != null:
		# The edge towards the name and the top dissolve; the edge on the text column and
		# the bottom, on the name's line, stay hard.
		fade.set_shader_parameter("fade_left", 0.0)
		fade.set_shader_parameter("fade_right", portrait_inner_fade)
		fade.set_shader_parameter("fade_top", portrait_top_fade)
	_portrait.visible = true


func _clear_portrait() -> void:
	_portrait_texture = null
	_portrait_profile = null
	_portrait_status = "none"
	_portrait_message = ""
	_portrait_speaker = ""
	_portrait_source_size = Vector2.ZERO
	if _portrait != null:
		_place_portrait({})


func _warn_portrait(message: String) -> void:
	if message.is_empty() or _portrait_warned.has(message):
		return
	_portrait_warned[message] = true
	push_warning("DialoguePanel portrait: %s" % message)


# --- Text -------------------------------------------------------------------


## Names come from the character profile but are displayed from the locale table when
## it has one, so the same speaker reads the same way on screen and in the backlog.
func _speaker_text(line: Dictionary) -> String:
	var speaker_id := String(line.get("speaker_id", ""))
	if not speaker_id.is_empty() and L10n.has_key("name.%s" % speaker_id):
		return L10n.t("name.%s" % speaker_id)
	return String(line.get("speaker_name", ""))


func _role_text(line: Dictionary) -> String:
	var speaker_id := String(line.get("speaker_id", ""))
	if speaker_id.is_empty():
		return String(line.get("speaker_role", ""))
	if L10n.has_key("role.%s" % speaker_id):
		return L10n.t("role.%s" % speaker_id)
	return String(line.get("speaker_role", ""))


func _badge_text(line: Dictionary) -> String:
	var badge_key := String(line.get("badge", ""))
	if badge_key.is_empty():
		return ""
	return L10n.t(badge_key)


func _speaker_color(line: Dictionary) -> Color:
	if line.get("subjective", false):
		return SUBJECTIVE_TINT
	if not line.has("accent_color"):
		return SPEAKER_INK
	return _ink_for(Color(line["accent_color"]))


## A profile's accent colour (a pale colour, chosen for the dark backlog) as an ink of the
## same hue that reads on the paper: dark, and a little more saturated so two speakers
## whose accents differ mostly in hue still differ on the page. White, the runtime's
## fallback for a speaker without a profile, becomes the plain speaker ink.
static func _ink_for(accent: Color) -> Color:
	if accent.s < 0.03:
		return SPEAKER_INK
	return Color.from_hsv(accent.h, clampf(accent.s * 1.6 + 0.2, 0.3, 0.75), 0.36, 1.0)


func _accent_for(line: Dictionary) -> Color:
	if line.get("subjective", false):
		return SUBJECTIVE_TINT
	var source_value := int(line.get("source", NarrativeEntry.Source.OBSERVED))
	return Palette.source_ink(NarrativeEntry.source_to_id(source_value))


## The source is drawn twice, both times quietly: a hairline along the top edge and a
## small tracked label. Neither is allowed to out-shout the sentence.
func _apply_accent(accent: Color) -> void:
	_source_rule.color = Color(accent.r, accent.g, accent.b, 0.55)
	_badge_label.add_theme_color_override(
		"font_color", Color(accent.r, accent.g, accent.b, 0.66)
	)
	var style := StyleBoxFlat.new()
	style.bg_color = INK
	style.content_margin_left = 36.0
	style.content_margin_top = 16.0
	style.content_margin_right = 32.0
	style.content_margin_bottom = 14.0
	_frame.add_theme_stylebox_override("panel", style)
	_wash.modulate = Color(1.0, 1.0, 1.0, 0.9)
	_body_label.add_theme_color_override("default_color", BODY_INK)


func _apply_choice_colors(button: Button) -> void:
	button.add_theme_color_override("font_color", _choice_rest_color(button))
	button.add_theme_color_override("font_hover_color", CHOICE_LIT)
	button.add_theme_color_override("font_pressed_color", CHOICE_LIT)
	button.add_theme_color_override("font_hover_pressed_color", CHOICE_LIT)
	button.add_theme_color_override("font_focus_color", CHOICE_LIT)


## The colour of an option nobody points at: quieter for one taken in an earlier run.
func _choice_rest_color(button: Button) -> Color:
	return CHOICE_SEEN if bool(button.get_meta(&"chosen_before", false)) else CHOICE_COLOR


## Whether option `index` was taken in an earlier run, as the panel shows it.
func is_choice_marked_chosen(index: int) -> bool:
	if index < 0 or index >= _choice_buttons.size() or not is_instance_valid(_choice_buttons[index]):
		return false
	return bool(_choice_buttons[index].get_meta(&"chosen_before", false))


## Option styling lives in one place so every rebuilt list looks the same after a
## language switch: flat by default; on hover a red margin mark, a faint warm ground
## and the text deepened from red ink to a darker red. The
## shapes are built once and shared by every option.
func _build_choice_styles() -> void:
	_style_normal.content_margin_left = 10.0
	_style_normal.content_margin_right = 6.0
	_style_normal.content_margin_top = 4.0
	_style_normal.content_margin_bottom = 4.0
	_style_hover.bg_color = Color(CHOICE_COLOR, 0.08)
	_style_hover.border_width_left = 2
	_style_hover.border_color = Color(CHOICE_COLOR, 0.75)
	_style_hover.content_margin_left = 10.0
	_style_hover.content_margin_right = 6.0
	_style_hover.content_margin_top = 4.0
	_style_hover.content_margin_bottom = 4.0
	_style_pressed.bg_color = Color(CHOICE_COLOR, 0.14)
	_style_pressed.border_width_left = 2
	_style_pressed.border_color = Color(CHOICE_LIT, 0.85)
	_style_pressed.content_margin_left = 10.0
	_style_pressed.content_margin_right = 6.0
	_style_pressed.content_margin_top = 4.0
	_style_pressed.content_margin_bottom = 4.0


## Returns a zero-based choice index when the event is a digit key.
func _digit_from_event(event: InputEvent) -> int:
	var key_event := event as InputEventKey
	if key_event == null or not key_event.pressed or key_event.echo:
		return -1
	var code := key_event.physical_keycode
	if code >= KEY_1 and code <= KEY_9:
		return int(code - KEY_1)
	return -1


func _update_hint_visibility() -> void:
	_hint_label.visible = visible and not _edit_line.is_valid() and (_touch_footer == null or not _playback_notice.is_empty())


func _move_to_front() -> void:
	# Keep the dialogue above the HUD without reordering the scene at edit time.
	if get_parent() is Control:
		get_parent().move_child(self, get_parent().get_child_count() - 1)
