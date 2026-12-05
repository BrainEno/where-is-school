extends CanvasLayer

const DebugGroups := preload("res://scripts/debug/debug_evidence.gd")
## The non-blocking information strip: scene, room, dialogue state and frame rate in
## one top-left line the story text never sits under. Labels ignore the mouse, so the
## strip never eats a click or a touch meant for the game. Everything it shows is a
## fact the engine or the world already owns - nothing here simulates a value it
## cannot get.

var _label: Label
var _timer: Timer


func _ready() -> void:
	name = "DebugOverlay"
	add_to_group(DebugGroups.HUD_GROUP)
	layer = 43
	visible = false
	_label = Label.new()
	_label.name = "DebugFacts"
	_label.position = Vector2(12, 8)
	_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_label.add_theme_color_override(&"font_color", Palette.DEBUG_STRIP)
	_label.add_theme_color_override(&"font_shadow_color", Color(0, 0, 0, 0.8))
	_label.add_theme_constant_override(&"shadow_offset_x", 1)
	_label.add_theme_constant_override(&"shadow_offset_y", 1)
	add_child(_label)
	_timer = Timer.new()
	_timer.name = "StripTimer"
	_timer.wait_time = 1.0
	add_child(_timer)
	_timer.timeout.connect(_refresh)
	# The strip is born hidden: no tick, no work - the timer starts only when the
	# strip is on screen and stops the moment it is taken off (Phase D).
	visibility_changed.connect(_on_visibility_changed)
	_refresh()


func stop() -> void:
	if is_instance_valid(_timer):
		_timer.stop()


func _on_visibility_changed() -> void:
	if visible:
		_timer.start()
		_refresh()
	else:
		_timer.stop()


func _refresh() -> void:
	var facts: Array[String] = []
	var scene := get_tree().current_scene if get_tree() != null else null
	facts.append(scene.name if scene != null else "-")
	if scene != null:
		var host := scene.get_node_or_null(^"LocationHost")
		if host != null and host.has_method("get_current"):
			var location = host.call("get_current")
			if location != null:
				facts.append(str(location.location_id))
		var dialogue := scene.get_node_or_null(^"DialogueController")
		if dialogue != null and dialogue.has_method("get_current_line"):
			var line: Dictionary = dialogue.call("get_current_line")
			var node_id := String(line.get("node_id", ""))
			if not node_id.is_empty():
				facts.append("node:%s" % node_id)
	facts.append("%d fps" % Engine.get_frames_per_second())
	_label.text = "  ·  ".join(facts)
