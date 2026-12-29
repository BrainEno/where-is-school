class_name IntroScene
extends Control
## Disco Elysium-style black-screen opening monologue before entering the classroom.
##
## Composition stays deliberately spare: `#0B0B0D` backdrop, a quiet vertical margin
## rule, and a right-of-center serif monologue column in `#D8D4C8` where completed
## paragraphs dim behind the active line. High-tension paragraphs emit named audio
## hooks (`intro_event`) and apply restrained camera-offset shake, grain/vignette
## pulsing, or a smooth low-pass filter sweep on the `IntroSFX` bus. The final beat
## fires an urgent knock burst and flashes white into the classroom handoff.

signal intro_event(event_name: StringName)
signal segment_presented(index: int, segment: Dictionary)
signal intro_finished(skipped: bool)

const MobileLayout := preload("res://scripts/ui/mobile_layout.gd")
const IntroAudioController := preload("res://scripts/ui/intro_audio_controller.gd")
const ATMOSPHERE_SHADER_PATH := "res://assets/shaders/ui/intro_atmosphere.gdshader"
const AUDIO_NODE_MAP := IntroAudioController.AUDIO_NODE_MAP

@export_file("*.json") var sequence_data_path: String = "res://data/story/intro_sequence.json"
@export_file("*.tscn") var next_scene_path: String = "res://scenes/main/main.tscn"
@export var lowpass_muffle_hz: float = 500.0
@export var lowpass_open_hz: float = 20500.0
@export var lowpass_tween_seconds: float = 0.9
@export var flash_in_seconds: float = 0.16
@export var flash_hold_seconds: float = 0.06
@export var climax_knock_delay: float = 0.32
@export var auto_transition: bool = true

var _segments: Array[Dictionary] = []
var _default_cps: float = 26.0
var _current_index: int = -1
var _active_full_text: String = ""
var _active_cps: float = 26.0
var _revealed_chars: float = 0.0
var _revealing: bool = false
var _transitioning: bool = false
var _finished_emitted: bool = false
var _triggered_events: Array[StringName] = []
var _factor: float = 1.0

var _shake_intensity: float = 0.0
var _shake_decay: float = 14.0
var _shake_time: float = 0.0
var _base_grain: float = 0.022
var _base_vignette: float = 0.32
var _pulse_strength: float = 0.0

var _backdrop: ColorRect = null
var _shake_root: Control = null
var _margin_rule: ColorRect = null
var _reading_column: Control = null
var _scroll: ScrollContainer = null
var _transcript_box: VBoxContainer = null
var _active_label: Label = null
var _hint_label: Label = null
var _atmosphere_rect: ColorRect = null
var _atmosphere_material: ShaderMaterial = null
var _skip_button: Button = null
var _flash_overlay: ColorRect = null

var _audio: IntroAudioController = null
var _flash_tween: Tween = null
var _hint_tween: Tween = null


func _ready() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	theme = MenuStyle.page_theme()
	_factor = MenuStyle.menu_text_scale(self)
	_build_ui()
	_audio = IntroAudioController.new(self)
	_audio.configure(lowpass_muffle_hz, lowpass_open_hz, lowpass_tween_seconds)
	_audio.setup()
	_load_sequence_data()

	var loc := get_node_or_null(^"/root/Loc")
	if loc != null and loc.has_signal("locale_changed"):
		loc.connect("locale_changed", _on_locale_changed)
	var settings := get_node_or_null(^"/root/Settings")
	if settings != null and settings.has_signal("setting_changed"):
		settings.connect("setting_changed", _on_setting_changed)

	resized.connect(_layout_columns)
	MobileLayout.watch(self, _layout_columns)
	_refresh_localized_labels()
	_layout_columns()

	if not _segments.is_empty():
		_present_segment(0)


func _exit_tree() -> void:
	_cleanup()


func _notification(what: int) -> void:
	if what == NOTIFICATION_PREDELETE:
		_cleanup()


func _cleanup() -> void:
	_kill_tweens()
	if _audio != null:
		_audio.restore_lowpass_immediate()
		_audio.stop_all()


func _process(delta: float) -> void:
	if _revealing and _active_label != null:
		_revealed_chars += _active_cps * delta
		var total := _active_full_text.length()
		var shown := mini(int(_revealed_chars), total)
		_active_label.visible_characters = shown
		if shown >= total:
			_finish_reveal()

	if _shake_root != null:
		if _shake_intensity > 0.05:
			_shake_time += delta * 54.0
			var offset := Vector2(
				sin(_shake_time * 1.13) * cos(_shake_time * 0.47),
				cos(_shake_time * 1.37) * sin(_shake_time * 0.71)
			) * _shake_intensity
			_shake_root.position = offset
			_shake_intensity = maxf(0.0, _shake_intensity - _shake_decay * delta)
		elif _shake_root.position != Vector2.ZERO:
			_shake_root.position = Vector2.ZERO


func _unhandled_input(event: InputEvent) -> void:
	if not visible or _transitioning:
		return
	if event is InputEventMouseButton:
		var mb := event as InputEventMouseButton
		if mb.button_index == MOUSE_BUTTON_LEFT and mb.pressed:
			if _skip_button != null and _skip_button.get_global_rect().has_point(mb.global_position):
				return
			get_viewport().set_input_as_handled()
			advance_or_complete()
			return
	if event is InputEventKey:
		var key := event as InputEventKey
		if key.pressed and not key.echo:
			var code := key.physical_keycode if key.physical_keycode != 0 else key.keycode
			if code == KEY_SPACE or code == KEY_ENTER or code == KEY_KP_ENTER:
				get_viewport().set_input_as_handled()
				advance_or_complete()
				return
	if event is InputEventJoypadButton:
		if event.is_action_pressed(&"dialogue_advance") or event.is_action_pressed(&"ui_accept"):
			get_viewport().set_input_as_handled()
			advance_or_complete()


## Advances playback: finishes typing if still revealing, shows the next segment,
## or fires the white-flash climax transition once the last segment is complete.
func advance_or_complete() -> void:
	if _transitioning:
		return
	if _revealing:
		complete_current_reveal()
		return
	if _current_index + 1 < _segments.size():
		_present_segment(_current_index + 1)
		return
	_run_climax_transition()


## Reveals the entire text of the active paragraph immediately.
func complete_current_reveal() -> void:
	if not _revealing:
		return
	_revealed_chars = float(_active_full_text.length())
	if _active_label != null:
		_active_label.visible_characters = -1
	_finish_reveal()


## Triggers an intro event hook, emits `intro_event`, logs a placeholder marker,
## and plays its assigned `AudioStreamPlayer` if a stream is present.
func trigger_event(event_name: StringName) -> void:
	_triggered_events.append(event_name)
	print("[IntroSFX] Trigger: ", String(event_name))
	intro_event.emit(event_name)
	if _audio != null:
		_audio.configure(lowpass_muffle_hz, lowpass_open_hz, lowpass_tween_seconds)
		_audio.trigger(event_name)


## Skips the intro immediately, restores audio/low-pass state, and enters the classroom.
func skip_intro() -> void:
	if _transitioning:
		return
	_transitioning = true
	_revealing = false
	_kill_tweens()
	if _audio != null:
		_audio.restore_lowpass_immediate()
		_audio.stop_all()
	if not _finished_emitted:
		_finished_emitted = true
		intro_finished.emit(true)
	if auto_transition:
		_enter_world(false)


# --- Public inspection helpers ----------------------------------------------------

func get_segment_count() -> int: return _segments.size()
func get_current_index() -> int: return _current_index
func is_revealing() -> bool: return _revealing
func is_transitioning() -> bool: return _transitioning
func get_current_text() -> String: return _active_full_text
func get_triggered_events() -> Array[StringName]: return _triggered_events.duplicate()
func get_lowpass_cutoff_hz() -> float: return _audio.get_lowpass_cutoff_hz() if _audio != null else lowpass_open_hz
func is_lowpass_enabled() -> bool: return _audio.is_lowpass_enabled() if _audio != null else false
func get_skip_button() -> Button: return _skip_button
func get_audio_player(event_name: StringName) -> AudioStreamPlayer: return _audio.get_player(event_name) if _audio != null else null


# --- UI construction & layout -----------------------------------------------------

func _build_ui() -> void:
	_backdrop = _make_rect("Backdrop", Palette.INTRO_BG, self)
	_shake_root = Control.new()
	_shake_root.name = "ShakeRoot"
	_shake_root.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_shake_root.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_shake_root)
	_margin_rule = _make_rect("MarginRule", Color(Palette.EMBER, 0.42), _shake_root, false)

	_reading_column = VBoxContainer.new()
	_reading_column.name = "ReadingColumn"
	(_reading_column as VBoxContainer).add_theme_constant_override(&"separation", 18)
	_reading_column.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_shake_root.add_child(_reading_column)

	_scroll = ScrollContainer.new()
	_scroll.name = "TranscriptScroll"
	_scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	_scroll.follow_focus = false
	_scroll.mouse_filter = Control.MOUSE_FILTER_PASS
	var vbar := _scroll.get_v_scroll_bar()
	if vbar != null:
		vbar.modulate = Color(1.0, 1.0, 1.0, 0.25)
	_reading_column.add_child(_scroll)

	_transcript_box = VBoxContainer.new()
	_transcript_box.name = "TranscriptBox"
	_transcript_box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_transcript_box.add_theme_constant_override(&"separation", 24)
	_transcript_box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_scroll.add_child(_transcript_box)

	_hint_label = MenuStyle.serif_label("", MenuStyle.SMALL_SIZE, _factor, Color(Palette.MUTED, 0.65))
	_hint_label.name = "AdvanceHint"
	_hint_label.modulate = Color(1.0, 1.0, 1.0, 0.0)
	_hint_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_reading_column.add_child(_hint_label)

	_atmosphere_rect = _make_rect("AtmosphereOverlay", Color(0.0, 0.0, 0.0, 0.0), self)
	if ResourceLoader.exists(ATMOSPHERE_SHADER_PATH):
		var shader := load(ATMOSPHERE_SHADER_PATH) as Shader
		if shader != null:
			_atmosphere_material = ShaderMaterial.new()
			_atmosphere_material.shader = shader
			_atmosphere_material.set_shader_parameter(&"grain_strength", _base_grain)
			_atmosphere_material.set_shader_parameter(&"vignette_strength", _base_vignette)
			_atmosphere_material.set_shader_parameter(&"pulse_strength", 0.0)
			_atmosphere_material.set_shader_parameter(&"pulse_tint", Palette.INTRO_PULSE)
			_atmosphere_rect.material = _atmosphere_material
	else:
		_atmosphere_rect.visible = false

	_skip_button = Button.new()
	_skip_button.name = "SkipButton"
	_skip_button.flat = true
	_skip_button.focus_mode = Control.FOCUS_NONE
	_skip_button.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	_skip_button.modulate = Color(1.0, 1.0, 1.0, 0.30)
	_skip_button.add_theme_color_override(&"font_color", Palette.INTRO_TEXT)
	_skip_button.add_theme_color_override(&"font_hover_color", Palette.PAGE_LIT)
	_skip_button.add_theme_color_override(&"font_pressed_color", Palette.PAGE_LIT)
	for style_name: StringName in [&"normal", &"hover", &"pressed", &"focus"]:
		_skip_button.add_theme_stylebox_override(style_name, StyleBoxEmpty.new())
	var skip_font := MenuStyle.serif()
	if skip_font != null:
		_skip_button.add_theme_font_override(&"font", skip_font)
	UiTextScale.set_base(_skip_button, MenuStyle.SMALL_SIZE, _factor)
	_skip_button.pressed.connect(skip_intro)
	_skip_button.mouse_entered.connect(_on_skip_hover.bind(true))
	_skip_button.mouse_exited.connect(_on_skip_hover.bind(false))
	add_child(_skip_button)

	_flash_overlay = _make_rect("FlashOverlay", Color(1.0, 1.0, 1.0, 0.0), self)
	_flash_overlay.visible = false


func _make_rect(rect_name: String, fill: Color, parent: Node, full_rect: bool = true) -> ColorRect:
	var rect := ColorRect.new()
	rect.name = rect_name
	rect.color = fill
	rect.mouse_filter = Control.MOUSE_FILTER_IGNORE
	if full_rect:
		rect.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	parent.add_child(rect)
	return rect


func _layout_columns() -> void:
	if _reading_column == null or _margin_rule == null or _skip_button == null:
		return
	var safe := MobileLayout.safe_rect(self)
	var view := safe.size
	if view.x <= 0.0 or view.y <= 0.0:
		return

	var col_width: float
	var col_left: float
	if view.x >= 960.0 and not MobileLayout.enabled:
		col_width = clampf(view.x * 0.40, 440.0, 620.0)
		col_left = safe.position.x + clampf(view.x * 0.48, 32.0, view.x - col_width - 56.0)
	elif MobileLayout.enabled:
		col_width = clampf(view.x * 0.62, 320.0, 720.0)
		col_left = safe.position.x + (view.x - col_width) * 0.5
	else:
		col_width = maxf(280.0, view.x - 84.0)
		col_left = safe.position.x + (view.x - col_width) * 0.5

	var col_top := safe.position.y + clampf(view.y * 0.14, 48.0 if MobileLayout.enabled else 56.0, 140.0)
	var col_bottom := safe.end.y - clampf(view.y * 0.11, 32.0 if MobileLayout.enabled else 52.0, 108.0)
	var col_height := maxf(180.0, col_bottom - col_top)

	_reading_column.position = Vector2(col_left, col_top)
	_reading_column.size = Vector2(col_width, col_height)

	_margin_rule.position = Vector2(col_left - 22.0, col_top + 6.0)
	_margin_rule.size = Vector2(2.0, col_height - 46.0)

	if MobileLayout.enabled:
		MobileLayout.enlarge(_skip_button)
	var skip_size := _skip_button.get_combined_minimum_size()
	_skip_button.size = Vector2(maxf(skip_size.x + 16.0, 64.0), maxf(skip_size.y + 8.0, 32.0))
	var pad_right := 16.0 if MobileLayout.enabled else 32.0
	var pad_top := 12.0 if MobileLayout.enabled else 26.0
	_skip_button.position = Vector2(safe.end.x - _skip_button.size.x - pad_right, safe.position.y + pad_top)


func _on_skip_hover(hovered: bool) -> void:
	if _skip_button == null:
		return
	_skip_button.modulate = Color(1.0, 1.0, 1.0, 0.78 if hovered else 0.30)


func _refresh_localized_labels() -> void:
	if _skip_button != null:
		_skip_button.text = L10n.t("intro.skip") if L10n.has_key("intro.skip") else "跳过"
	if _hint_label != null:
		_hint_label.text = (
			L10n.t("intro.hint_advance")
			if L10n.has_key("intro.hint_advance")
			else "点击 / 空格 / 回车 继续"
		)


func _on_locale_changed(_locale: String) -> void:
	_refresh_localized_labels()
	_layout_columns()


func _on_setting_changed(key: StringName) -> void:
	if not UiTextScale.is_text_size_key(key):
		return
	_factor = MenuStyle.menu_text_scale(self)
	if _transcript_box != null:
		UiTextScale.apply(_transcript_box, _factor)
	if _hint_label != null:
		UiTextScale.apply(_hint_label, _factor)
	if _skip_button != null:
		UiTextScale.apply(_skip_button, _factor)
	_layout_columns()


# --- Sequence loading & playback --------------------------------------------------

func _load_sequence_data() -> void:
	_segments.clear()
	var errors: Array[String] = []
	var data := JsonTable.read_dict(sequence_data_path, errors)
	if not errors.is_empty():
		push_error("IntroScene: %s" % "; ".join(errors))
		return
	_default_cps = maxf(1.0, float(data.get("default_chars_per_second", 26.0)))
	var raw_segments: Variant = data.get("segments", [])
	if not (raw_segments is Array):
		push_error("IntroScene: 'segments' must be an array in '%s'." % sequence_data_path)
		return
	for item: Variant in raw_segments:
		if item is Dictionary:
			_segments.append(item as Dictionary)


func _present_segment(index: int) -> void:
	if index < 0 or index >= _segments.size():
		return
	_current_index = index
	var seg: Dictionary = _segments[index]

	# Dim previously shown paragraphs softly behind the live line.
	if _active_label != null:
		var prev := _active_label
		var dim_tween := create_tween()
		dim_tween.tween_property(prev, "modulate:a", 0.34, 0.35)

	_active_full_text = String(seg.get("text", ""))
	_active_cps = maxf(1.0, float(seg.get("chars_per_second", _default_cps)))
	_revealed_chars = 0.0
	_revealing = true

	var line := MenuStyle.serif_label(_active_full_text, 22, _factor, Palette.INTRO_TEXT, 0.0, 1)
	line.name = String(seg.get("id", "segment_%02d" % index))
	line.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	line.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	line.add_theme_constant_override(&"line_spacing", 10)
	line.visible_characters = 0
	line.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_transcript_box.add_child(line)
	_active_label = line

	_set_hint_visible(false)

	var events: Variant = seg.get("events", [])
	if events is Array:
		for ev: Variant in events:
			trigger_event(StringName(String(ev)))

	var fx_list: Variant = seg.get("fx", [])
	if fx_list is Array:
		for fx: Variant in fx_list:
			_apply_fx(StringName(String(fx)))

	segment_presented.emit(index, seg)
	call_deferred("_scroll_to_bottom")


func _finish_reveal() -> void:
	_revealing = false
	_set_hint_visible(true)
	call_deferred("_scroll_to_bottom")


func _scroll_to_bottom() -> void:
	if not is_inside_tree() or _scroll == null:
		return
	var bar := _scroll.get_v_scroll_bar()
	if bar != null:
		_scroll.scroll_vertical = int(bar.max_value)


func _set_hint_visible(show_hint: bool) -> void:
	if _hint_label == null:
		return
	_kill_tween(_hint_tween)
	_hint_tween = create_tween()
	_hint_tween.tween_property(
		_hint_label, "modulate:a", 1.0 if show_hint else 0.0, 0.28 if show_hint else 0.12
	)


func _apply_fx(fx_name: StringName) -> void:
	match fx_name:
		&"light_shake":
			_shake_intensity = maxf(_shake_intensity, 4.5)
			_shake_decay = 13.0
		&"medium_shake":
			_shake_intensity = maxf(_shake_intensity, 8.5)
			_shake_decay = 15.0
		&"subtle_grain":
			_base_grain = 0.042
			_update_atmosphere()
		&"muffle_vignette":
			_base_vignette = 0.56
			_base_grain = 0.036
			_update_atmosphere()
		&"vignette_pulse":
			_base_vignette = 0.62
			_pulse_strength = 0.85
			_update_atmosphere()


func _update_atmosphere() -> void:
	if _atmosphere_material == null:
		return
	_atmosphere_material.set_shader_parameter(&"grain_strength", _base_grain)
	_atmosphere_material.set_shader_parameter(&"vignette_strength", _base_vignette)
	_atmosphere_material.set_shader_parameter(&"pulse_strength", _pulse_strength)


# --- Climax flash transition ------------------------------------------------------

func _run_climax_transition() -> void:
	if _transitioning:
		return
	_transitioning = true
	_revealing = false
	_set_hint_visible(false)

	# Urgent double-beat knock burst before cutting straight into the classroom.
	trigger_event(&"wake_up_knock_loop")
	_shake_intensity = maxf(_shake_intensity, 7.0)
	_shake_decay = 12.0
	if climax_knock_delay > 0.0:
		await get_tree().create_timer(climax_knock_delay * 0.5, false).timeout
		if not is_inside_tree():
			return
		trigger_event(&"wake_up_knock_loop")
		_shake_intensity = maxf(_shake_intensity, 7.0)
		await get_tree().create_timer(climax_knock_delay * 0.5, false).timeout
		if not is_inside_tree():
			return

	if _audio != null:
		_audio.restore_lowpass_immediate()
	_flash_overlay.visible = true
	_flash_overlay.color = Color(1.0, 1.0, 1.0, 0.0)
	_kill_tween(_flash_tween)
	_flash_tween = create_tween()
	_flash_tween.set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_IN)
	_flash_tween.tween_property(_flash_overlay, "color:a", 1.0, maxf(0.01, flash_in_seconds))
	await _flash_tween.finished
	if not is_inside_tree():
		return

	if flash_hold_seconds > 0.0:
		await get_tree().create_timer(flash_hold_seconds, false).timeout
		if not is_inside_tree():
			return

	if _audio != null:
		_audio.stop_all()
	if not _finished_emitted:
		_finished_emitted = true
		intro_finished.emit(false)
	if auto_transition:
		_enter_world(true)


func _enter_world(with_flash: bool) -> void:
	var session := get_node_or_null(^"/root/Session")
	if session != null and session.has_method("enter_world_from_intro"):
		# Wait briefly if Session.start_new_game() is still finishing its commit frames
		# so an immediate Skip click never gets dropped with ERR_BUSY.
		var attempts := 0
		while session.has_method("is_starting_new_game") \
				and bool(session.call("is_starting_new_game")) and attempts < 30:
			attempts += 1
			await get_tree().process_frame
			if not is_inside_tree():
				return
		session.call("enter_world_from_intro", with_flash)
		return
	var err := get_tree().change_scene_to_file(next_scene_path)
	if err != OK:
		push_error("IntroScene: failed to enter '%s' (error %d)." % [next_scene_path, err])


func _kill_tweens() -> void:
	if _audio != null:
		_audio.kill_tweens()
	_kill_tween(_flash_tween)
	_kill_tween(_hint_tween)


static func _kill_tween(tween: Tween) -> void:
	if tween != null and tween.is_valid():
		tween.kill()
