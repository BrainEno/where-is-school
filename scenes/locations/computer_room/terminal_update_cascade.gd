class_name TerminalUpdateCascade
extends Control
## 2000s Windows / Dreamcore CRT endless update popup cascade prototype (#536).
## Supports two independent exit mechanisms:
##   - Mechanism A: Refuse 10 times -> `popup_exit_mode = "refused_10"`
##   - Mechanism B: Hardware CRT power-off -> `popup_exit_mode = "hard_power_off"`
## Reads `custom_name` strictly in read-only mode when `name_mode == "custom_fake"`.

const CONFIG_PATH := "res://data/story/crt_update_cascade.json"
const RhizomeState = preload("res://scripts/narrative/prologue_rhizome_state.gd")
const NameFlow = preload("res://scripts/narrative/name_identity_flow.gd")

signal cascade_started(user_echo: String)
signal popup_spawned(visible_count: int, total_spawned: int)
signal refuse_progressed(refuse_count: int, refuse_limit: int)
signal cascade_exited(exit_mode: String)

static var _config_cache: Dictionary = {}

var _active := false
var _state: Node = null
var _user_echo := ""
var _refuse_count := 0
var _refuse_limit := 10
var _max_visible_popups := 18
var _initial_interval := 1.15
var _min_interval := 0.14
var _escalation_factor := 0.8
var _spawn_interval := 1.15
var _spawn_timer := 0.0
var _total_spawned := 0
var _exit_mode := ""

var _banner_bar: ColorRect = null
var _banner_label: Label = null
var _counter_label: Label = null
var _hard_power_button: Button = null
var _popup_layer: Control = null
var _popups: Array[Panel] = []


static func load_config(force_reload: bool = false) -> Dictionary:
	if not force_reload and not _config_cache.is_empty():
		return _config_cache
	if not FileAccess.file_exists(CONFIG_PATH):
		push_warning("TerminalUpdateCascade: missing config %s" % CONFIG_PATH)
		return {}
	var raw := FileAccess.get_file_as_string(CONFIG_PATH)
	var parsed: Variant = JSON.parse_string(raw)
	if parsed is Dictionary:
		_config_cache = parsed
	return _config_cache


func _ready() -> void:
	offset_right = 640.0
	offset_bottom = 430.0
	mouse_filter = Control.MOUSE_FILTER_PASS
	_build_chrome()
	hide()
	set_process(false)


func _build_chrome() -> void:
	if _banner_bar != null:
		return
	_banner_bar = ColorRect.new()
	_banner_bar.name = "BootBannerBar"
	_banner_bar.offset_right = 640.0
	_banner_bar.offset_bottom = 38.0
	_banner_bar.color = Color(0.13, 0.083, 0.25, 0.96)
	add_child(_banner_bar)

	_banner_label = Label.new()
	_banner_label.name = "BootBannerLabel"
	_banner_label.offset_left = 14.0
	_banner_label.offset_top = 6.0
	_banner_label.offset_right = 370.0
	_banner_label.offset_bottom = 32.0
	_banner_label.add_theme_font_size_override(&"font_size", 15)
	_banner_label.add_theme_color_override(&"font_color", Color(0.68, 0.94, 0.81, 1.0))
	_banner_bar.add_child(_banner_label)

	_counter_label = Label.new()
	_counter_label.name = "RefuseCounterLabel"
	_counter_label.offset_left = 374.0
	_counter_label.offset_top = 6.0
	_counter_label.offset_right = 492.0
	_counter_label.offset_bottom = 32.0
	_counter_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	_counter_label.add_theme_font_size_override(&"font_size", 14)
	_counter_label.add_theme_color_override(&"font_color", Color(0.99, 0.92, 0.8, 1.0))
	_banner_bar.add_child(_counter_label)

	_hard_power_button = Button.new()
	_hard_power_button.name = "HardPowerButton"
	_hard_power_button.offset_left = 500.0
	_hard_power_button.offset_top = 4.0
	_hard_power_button.offset_right = 632.0
	_hard_power_button.offset_bottom = 34.0
	_hard_power_button.focus_mode = Control.FOCUS_NONE
	_hard_power_button.add_theme_font_size_override(&"font_size", 14)
	_hard_power_button.pressed.connect(trigger_hard_power_off)
	_banner_bar.add_child(_hard_power_button)

	_popup_layer = Control.new()
	_popup_layer.name = "PopupLayer"
	_popup_layer.offset_top = 38.0
	_popup_layer.offset_right = 640.0
	_popup_layer.offset_bottom = 430.0
	_popup_layer.mouse_filter = Control.MOUSE_FILTER_PASS
	add_child(_popup_layer)


func start_cascade(state: Node = null) -> void:
	_build_chrome()
	stop_cascade()
	var cfg := load_config()
	_state = state if state != null else get_node_or_null(^"/root/GameState")
	_refuse_limit = maxi(1, int(cfg.get("refuse_limit", 10)))
	_max_visible_popups = maxi(1, int(cfg.get("max_visible_popups", 18)))
	_initial_interval = maxf(0.05, float(cfg.get("initial_spawn_interval_sec", 1.15)))
	_min_interval = maxf(0.02, float(cfg.get("min_spawn_interval_sec", 0.14)))
	_escalation_factor = clampf(float(cfg.get("escalation_factor", 0.8)), 0.2, 0.99)
	_spawn_interval = _initial_interval
	_spawn_timer = 0.0
	_refuse_count = 0
	_total_spawned = 0
	_exit_mode = ""
	_user_echo = NameFlow.get_computer_room_user_echo(state)
	_active = true
	_refresh_chrome_text()
	show()
	set_process(true)
	_spawn_popup()
	cascade_started.emit(_user_echo)


func stop_cascade() -> void:
	_active = false
	set_process(false)
	_clear_popups()
	hide()


func _process(delta: float) -> void:
	if not _active:
		return
	step_timer(delta)


func step_timer(delta: float) -> void:
	if not _active:
		return
	_spawn_timer += delta
	while _spawn_timer >= _spawn_interval and _active:
		_spawn_timer -= _spawn_interval
		_spawn_popup()
		_spawn_interval = maxf(_min_interval, _spawn_interval * _escalation_factor)


func _refresh_chrome_text() -> void:
	var cfg := load_config()
	if _user_echo.is_empty():
		_banner_label.text = L10n.t(String(cfg.get("boot_banner_key", "crt.update.boot_banner")))
	else:
		_banner_label.text = L10n.t(
			String(cfg.get("boot_user_echo_key", "crt.update.boot_user_echo")),
			{"name": _user_echo}
		)
	_counter_label.text = L10n.t(
		String(cfg.get("refuse_counter_key", "crt.update.refuse_counter")),
		{"count": _refuse_count, "limit": _refuse_limit}
	)
	_hard_power_button.text = L10n.t(String(cfg.get("btn_power_key", "crt.update.btn_power")))


func _spawn_popup() -> void:
	if not _active or _popup_layer == null:
		return
	while _popups.size() >= _max_visible_popups:
		var oldest: Panel = _popups.pop_front()
		if is_instance_valid(oldest):
			_popup_layer.remove_child(oldest)
			oldest.queue_free()

	var cfg := load_config()
	var idx := _total_spawned
	_total_spawned += 1

	var dialog := Panel.new()
	dialog.name = "UpdatePopup_%d" % _total_spawned
	var width := 276.0
	var height := 134.0
	var col := idx % 7
	var row := int(idx / 7) % 4
	var x := 16.0 + float(col) * 44.0 + float((idx * 13) % 21)
	var y := 10.0 + float(row) * 52.0 + float((idx * 17) % 19)
	x = clampf(x, 8.0, 640.0 - width - 8.0)
	y = clampf(y, 6.0, 392.0 - height - 6.0)
	dialog.offset_left = x
	dialog.offset_top = y
	dialog.offset_right = x + width
	dialog.offset_bottom = y + height

	var title_bar := ColorRect.new()
	title_bar.name = "TitleBar"
	title_bar.offset_left = 3.0
	title_bar.offset_top = 3.0
	title_bar.offset_right = width - 3.0
	title_bar.offset_bottom = 29.0
	title_bar.color = Color(0.28, 0.19, 0.45, 1.0)
	dialog.add_child(title_bar)

	var title := Label.new()
	title.name = "Title"
	title.offset_left = 10.0
	title.offset_top = 4.0
	title.offset_right = width - 10.0
	title.offset_bottom = 28.0
	title.add_theme_font_size_override(&"font_size", 14)
	title.add_theme_color_override(&"font_color", Color(0.99, 0.92, 0.8, 1.0))
	title.text = L10n.t(String(cfg.get("popup_title_key", "crt.update.popup_title")), {"index": _total_spawned})
	dialog.add_child(title)

	var body := Label.new()
	body.name = "Body"
	body.offset_left = 12.0
	body.offset_top = 34.0
	body.offset_right = width - 12.0
	body.offset_bottom = 86.0
	body.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	body.add_theme_font_size_override(&"font_size", 14)
	if _user_echo.is_empty():
		body.text = L10n.t(String(cfg.get("popup_body_key", "crt.update.popup_body")), {"index": _total_spawned})
	else:
		body.text = L10n.t(
			String(cfg.get("popup_user_body_key", "crt.update.popup_user_body")),
			{"index": _total_spawned, "name": _user_echo}
		)
	dialog.add_child(body)

	var accept_btn := Button.new()
	accept_btn.name = "AcceptButton"
	accept_btn.offset_left = 14.0
	accept_btn.offset_top = 94.0
	accept_btn.offset_right = 132.0
	accept_btn.offset_bottom = 124.0
	accept_btn.focus_mode = Control.FOCUS_NONE
	accept_btn.add_theme_font_size_override(&"font_size", 14)
	accept_btn.text = L10n.t(String(cfg.get("btn_accept_key", "crt.update.btn_accept")))
	accept_btn.pressed.connect(_on_popup_accept.bind(dialog))
	dialog.add_child(accept_btn)

	var refuse_btn := Button.new()
	refuse_btn.name = "RefuseButton"
	refuse_btn.offset_left = 144.0
	refuse_btn.offset_top = 94.0
	refuse_btn.offset_right = 262.0
	refuse_btn.offset_bottom = 124.0
	refuse_btn.focus_mode = Control.FOCUS_NONE
	refuse_btn.add_theme_font_size_override(&"font_size", 14)
	refuse_btn.text = L10n.t(String(cfg.get("btn_refuse_key", "crt.update.btn_refuse")))
	refuse_btn.pressed.connect(_on_popup_refuse.bind(dialog))
	dialog.add_child(refuse_btn)

	_popup_layer.add_child(dialog)
	_popups.append(dialog)
	popup_spawned.emit(_popups.size(), _total_spawned)


func _on_popup_accept(_dialog: Panel) -> void:
	if not _active:
		return
	_spawn_interval = maxf(_min_interval, _spawn_interval * _escalation_factor)
	_spawn_popup()
	_spawn_popup()


func _on_popup_refuse(dialog: Panel) -> void:
	if not _active:
		return
	if is_instance_valid(dialog):
		_popups.erase(dialog)
		if dialog.get_parent() == _popup_layer:
			_popup_layer.remove_child(dialog)
		dialog.queue_free()
	_refuse_count += 1
	_refresh_chrome_text()
	refuse_progressed.emit(_refuse_count, _refuse_limit)
	if _refuse_count >= _refuse_limit:
		_finish_cascade("refused_10")
		return
	_spawn_interval = maxf(_min_interval, _spawn_interval * _escalation_factor)
	_spawn_popup()


func press_refuse_top() -> void:
	if not _active:
		return
	var top: Panel = _popups.back() if not _popups.is_empty() else null
	_on_popup_refuse(top)


func press_accept_top() -> void:
	if not _active:
		return
	var top: Panel = _popups.back() if not _popups.is_empty() else null
	_on_popup_accept(top)


func trigger_hard_power_off() -> void:
	if not _active:
		return
	_finish_cascade("hard_power_off")


func _finish_cascade(mode: String) -> void:
	_exit_mode = mode
	if _state != null:
		RhizomeState.set_popup_exit_mode(_state, mode)
	stop_cascade()
	cascade_exited.emit(mode)


func _clear_popups() -> void:
	for dialog in _popups:
		if is_instance_valid(dialog):
			if dialog.get_parent() == _popup_layer:
				_popup_layer.remove_child(dialog)
			dialog.queue_free()
	_popups.clear()


func is_active() -> bool:
	return _active


func get_popup_count() -> int:
	return _popups.size()


func get_total_spawned() -> int:
	return _total_spawned


func get_refuse_count() -> int:
	return _refuse_count


func get_refuse_limit() -> int:
	return _refuse_limit


func get_spawn_interval() -> float:
	return _spawn_interval


func get_user_echo() -> String:
	return _user_echo


func get_exit_mode() -> String:
	return _exit_mode


func get_boot_banner_text() -> String:
	return _banner_label.text if _banner_label != null else ""
