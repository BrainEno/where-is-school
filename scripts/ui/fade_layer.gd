class_name FadeLayer
extends ColorRect
## Full-screen fade used for waking up, scene transitions, and the beat that
## ends this build. Presentation only.
##
## The colour it fades to is the menus' ink, not a second near-black: a fade that ends on a
## slightly different dark than the page behind it reads as a flash at every transition
## (issue #210).

@export var default_duration: float = 0.8


func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	color = Color(0.0, 0.0, 0.0, 0.0)
	visible = false


func fade_from_black(duration: float = -1.0) -> void:
	var use_duration := duration if duration >= 0.0 else default_duration
	visible = true
	color = MenuStyle.INK
	var tween := create_tween()
	tween.tween_property(self, "color:a", 0.0, use_duration)
	await tween.finished
	visible = false


func fade_to_black(duration: float = -1.0) -> void:
	var use_duration := duration if duration >= 0.0 else default_duration
	visible = true
	color = Color(MenuStyle.INK, 0.0)
	var tween := create_tween()
	tween.tween_property(self, "color:a", 1.0, use_duration)
	await tween.finished


func fade_from_white(duration: float = 0.3) -> void:
	var use_duration := duration if duration >= 0.0 else 0.3
	visible = true
	color = Color(1.0, 1.0, 1.0, 1.0)
	var tween := create_tween()
	tween.set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)
	tween.tween_property(self, "color:a", 0.0, use_duration)
	await tween.finished
	visible = false


func set_opaque() -> void:
	visible = true
	color = MenuStyle.INK


func set_opaque_white() -> void:
	visible = true
	color = Color(1.0, 1.0, 1.0, 1.0)


func set_clear() -> void:
	color = Color(MenuStyle.INK, 0.0)
	visible = false
