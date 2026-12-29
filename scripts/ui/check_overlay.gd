class_name CheckOverlay
extends Control
## The frame that shows a *visible* check while it is happening.
##
## A visible check is one the player asked for: they picked an inner voice and
## committed to the attempt. That means the screen owes them four things, and this
## panel shows exactly those and nothing else:
##
## 1. which voice carried the attempt,
## 2. what that voice is worth,
## 3. what the die did against the difficulty,
## 4. what came of it.
##
## Hidden checks never reach this node. A voice that speaks up on its own only
## shows the line its roll produced, so the player feels the result instead of
## reading a number.
##
## All strings come from the locale tables and are rebuilt on a language switch,
## so a check that is on screen when the player presses L keeps its numbers and
## changes its words.

const MobileLayout := preload("res://scripts/ui/mobile_layout.gd")

@onready var _panel: PanelContainer = %Panel
@onready var _title: Label = %Title
@onready var _detail: Label = %Detail
@onready var _verdict: Label = %Verdict

@export var success_color: Color = Color(0.62, 0.78, 0.56, 1.0)
@export var failure_color: Color = Color(0.85, 0.5, 0.42, 1.0)
@export var title_color: Color = Palette.WARN
@export var detail_color: Color = Color(0.72, 0.66, 0.6, 1.0)

## Kept so the panel can redraw itself in the other language.
var _ability_id: StringName = &""
var _result: Dictionary = {}
var _ability_name: String = ""
var _dice_animator: CheckDiceAnimator = null
var _audio_choreographer: DialogueAudioChoreographer = null


func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	hide()
	_ensure_dice_animator()
	var loc := get_node_or_null(^"/root/Loc")
	if loc != null and loc.has_signal("locale_changed"):
		loc.locale_changed.connect(_on_locale_changed)
	var settings := get_node_or_null(^"/root/Settings")
	if settings != null:
		settings.connect("setting_changed", _on_setting_changed)
	set_text_scale(UiTextScale.current(self))
	MobileLayout.watch(self, _fit_layout)
	_fit_layout()


func _fit_layout() -> void:
	if _panel == null or _detail == null:
		return
	_detail.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	if MobileLayout.enabled:
		MobileLayout.inset(self)
		var safe := MobileLayout.safe_rect(self)
		var mobile_w := minf(560.0, maxf(safe.size.x - 32.0, 120.0))
		_panel.anchor_left = 0.5
		_panel.anchor_right = 0.5
		_panel.offset_left = -mobile_w * 0.5
		_panel.offset_right = mobile_w * 0.5
		_panel.offset_top = 18.0
		_panel.offset_bottom = 18.0
		return
	var viewport_size := get_viewport_rect().size
	var max_w := clampf(viewport_size.x * 0.42, 360.0, 540.0)
	_panel.anchor_left = 0.0
	_panel.anchor_right = 0.0
	_panel.offset_left = 36.0
	_panel.offset_right = 36.0 + max_w
	_panel.offset_top = 64.0
	_panel.offset_bottom = 64.0


## The player's text size. The panel is a container, so it grows around larger type.
func set_text_scale(factor: float) -> void:
	UiTextScale.apply(self, factor)
	_fit_layout()


func _on_setting_changed(key: StringName) -> void:
	if UiTextScale.is_text_size_key(key):
		set_text_scale(UiTextScale.current(self))


func is_showing() -> bool:
	return visible


## Shows the numbers for one resolved check. `ability_name` is the translated name
## of the voice (the caller owns the registry, this node owns no content).
func present(ability_id: StringName, ability_name: String, result: Dictionary) -> void:
	_ability_id = ability_id
	_ability_name = ability_name
	_result = result.duplicate(true)
	_ensure_dice_animator()
	if _dice_animator != null:
		var faces: Array = _result.get("dice", [])
		var success: bool = _result.get("success", false) == true
		var reused: bool = _result.get("reused", false) == true
		_dice_animator.play_roll(faces, success, reused)
	_render()
	_fit_layout()
	show()


func hide_check() -> void:
	hide()
	_result = {}
	if _dice_animator != null:
		_dice_animator.reset()


func get_dice_animator() -> CheckDiceAnimator:
	_ensure_dice_animator()
	return _dice_animator


func set_audio_choreographer(choreographer: DialogueAudioChoreographer) -> void:
	_audio_choreographer = choreographer


func _ensure_dice_animator() -> void:
	if _dice_animator != null and is_instance_valid(_dice_animator):
		return
	if _detail == null:
		return
	var parent := _detail.get_parent()
	if parent == null:
		return
	_dice_animator = CheckDiceAnimator.new()
	_dice_animator.name = "CheckDiceAnimator"
	_dice_animator.roll_started.connect(_on_dice_roll_started)
	_dice_animator.die_locked.connect(_on_dice_locked)
	parent.add_child(_dice_animator)
	parent.move_child(_dice_animator, _detail.get_index())


func _on_dice_roll_started() -> void:
	if _audio_choreographer != null and is_instance_valid(_audio_choreographer):
		_audio_choreographer.play_dice_rattle()


func _on_dice_locked(die_index: int, _face_value: int) -> void:
	if _audio_choreographer != null and is_instance_valid(_audio_choreographer):
		_audio_choreographer.play_dice_lock(die_index)


func get_result() -> Dictionary:
	return _result


func _render() -> void:
	if _result.is_empty():
		return
	_title.text = _ability_name if not _ability_name.is_empty() else String(_ability_id)
	_title.add_theme_color_override("font_color", title_color)
	var faces: Array = _result.get("dice", [])
	var face_text := ""
	for index in faces.size():
		face_text += ("+" if index > 0 else "") + str(int(faces[index]))
	var detail := L10n.t("check.detail", {
		"value": int(_result.get("ability_value", 0)),
		"die": int(_result.get("die", 0)),
		"dice": "%dd%d" % [
			int(_result.get("dice_count", CheckResolver.DICE_COUNT)),
			int(_result.get("die_faces", CheckResolver.DIE_FACES)),
		],
		"faces": int(_result.get("die_faces", CheckResolver.DIE_FACES)),
		"faces_list": face_text,
		"modifier": _modifier_text(int(_result.get("modifier", 0))),
		"total": int(_result.get("total", 0)),
		"difficulty": int(_result.get("difficulty", 0)),
	})
	var sources_line := _modifier_sources_text(_result.get("modifier_sources", []))
	if not sources_line.is_empty():
		detail = "%s\n%s" % [detail, sources_line]
	_detail.text = detail
	_detail.add_theme_color_override("font_color", detail_color)
	var success: bool = _result.get("success", false) == true
	var crit := CheckDifficultyTier.detect_crit_from_result(_result)
	var verdict_text := L10n.t("check.success" if success else "check.failure")
	var verdict_col := success_color if success else failure_color
	if crit != CheckDifficultyTier.CritKind.NONE:
		verdict_text = "%s - %s" % [verdict_text, CheckDifficultyTier.crit_label(crit)]
		verdict_col = CheckDifficultyTier.crit_color(crit)
	_verdict.text = verdict_text
	_verdict.add_theme_color_override("font_color", verdict_col)
	if _result.get("reused", false) == true:
		# A repeated attempt does not pretend to roll again: it says so.
		_verdict.text = "%s · %s" % [_verdict.text, L10n.t("check.reused")]


func _modifier_text(modifier: int) -> String:
	if modifier == 0:
		return ""
	return " %s %d" % ["+" if modifier > 0 else "−", absi(modifier)]


func _modifier_sources_text(sources: Variant) -> String:
	if not (sources is Array) or (sources as Array).is_empty():
		return ""
	var parts: PackedStringArray = []
	for entry: Variant in sources:
		if not (entry is Dictionary):
			continue
		var data: Dictionary = entry
		var flag := String(data.get("flag", ""))
		var value := int(data.get("value", 0))
		if flag.is_empty() or value == 0:
			continue
		var key := "check.mod.%s" % flag
		var label := L10n.t(key) if L10n.has_key(key) else flag.replace(":", " ").replace("_", " ")
		parts.append("%s%d %s" % ["+" if value > 0 else "−", absi(value), label])
	return " · ".join(parts)


func _on_locale_changed(_locale: String) -> void:
	if _result.is_empty():
		return
	_render()
