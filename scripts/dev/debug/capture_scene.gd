extends Node2D
## A scene that **animates**, for one purpose: proving that a recording is a recording (#395).
##
## A movie of a still frame and a sequence of screenshots of that same frame are indistinguishable,
## so the evidence that MovieWriter really captured consecutive frames has to come from a scene whose
## every frame is different. That is all this is - a coloured field whose rectangles move, sized from
## the real window - and it is in `scenes/dev/`, which no export preset carries.
##
## `tools/debug_mode_capture.py` runs this twice: once with `--write-movie` (the engine's own
## recording) and once with the panel's stills loop. Both runs are then measured with the same
## decoder, and the numbers the report quotes come from those files, not from this comment.

const Palette := preload("res://scripts/theme/palette.gd")
const RECTS := 12

var _phase := 0.0
var _shapes: Array[ColorRect] = []
var _fade: ColorRect


func _ready() -> void:
	var size := get_viewport_rect().size
	_fade = ColorRect.new()
	_fade.color = Palette.INK
	_fade.size = size
	_fade.z_index = -1
	add_child(_fade)
	for index in RECTS:
		var rect := ColorRect.new()
		rect.size = Vector2(72.0, 72.0)
		rect.color = Color.from_hsv(float(index) / float(RECTS), 0.7, 0.95, 1.0)
		rect.position = Vector2(80.0 + float(index) * (size.x - 160.0) / float(RECTS), size.y * 0.5)
		add_child(rect)
		_shapes.append(rect)
	var label := Label.new()
	label.text = "DEBUG CAPTURE — every frame moves"
	label.position = Vector2(48.0, 40.0)
	add_child(label)
	print("DebugCapture: ready %s moving %d rects" % [str(size), RECTS])


func _process(delta: float) -> void:
	_phase += delta
	var size := get_viewport_rect().size
	for index in _shapes.size():
		var shape := _shapes[index]
		var angle := _phase * 1.6 + float(index) * TAU / float(RECTS)
		shape.position = Vector2(
			size.x * 0.5 + cos(angle) * size.x * 0.32 - 36.0,
			size.y * 0.5 + sin(angle * 1.3) * size.y * 0.30 - 36.0,
		)
		shape.rotation = angle
