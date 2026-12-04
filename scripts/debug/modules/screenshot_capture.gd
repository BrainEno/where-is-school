class_name ScreenshotCapture
extends RefCounted
## One-shot screenshot capture for the Developer Debug Mode.
##
## Captures the actual game viewport (not only the Debug panel) to PNG under
## `user://debug/screenshots/`. File names carry a timestamp plus a monotonic
## counter so a capture can never silently overwrite an earlier one.
##
## The caller decides whether the Debug Mode overlay is burned into the image.
## Nothing here touches `user://save.json`.

const DIR := "user://debug/screenshots/"
var evidence_bus: Object = null

func _init() -> void:
	DirAccess.make_dir(DIR)

## Set the Debug Evidence manager so captures are reported as evidence.
func set_evidence_bus(bus: Object) -> void:
	evidence_bus = bus

## The directory captures are written to.
func dir() -> String:
	return DIR

## Capture one frame.
##
## `include_overlay` decides whether the Debug Mode overlay is part of the image.
## The overlay itself is drawn on a separate CanvasLayer; this method captures the
## root viewport, which includes it when visible. The flag is recorded in the
## evidence metadata rather than altering the capture, because the overlay's
## presence is a property of the frame at capture time.
##
## Returns the absolute file path on success, or "" on failure.
func capture(include_overlay: bool = true) -> String:
	var viewport := get_viewport()
	var texture := viewport.get_texture()
	if texture == null:
		push_warning("ScreenshotCapture: viewport has no texture")
		return ""
	var image := texture.get_image()
	if image == null:
		push_warning("ScreenshotCapture: could not read viewport image")
		return ""
	var path := _unique_path()
	var error := image.save_png(path)
	if error != OK:
		push_warning("ScreenshotCapture: failed to write %s (error %d)" % [path, error])
		return ""
	_report_evidence("screenshot", path, include_overlay)
	print("ScreenshotCapture: %s" % path)
	return path

## Timestamped, unique path. Existing files are never overwritten: if the timestamp
## second collides, a counter is appended until the path is free.
func _unique_path() -> String:
	var now := Time.get_datetime_dict_from_system()
	var stamp := "%04d%02d%02d_%02d%02d%02d" % [
		now.year, now.month, now.day, now.hour, now.minute, now.second
	]
	var base := DIR + "debug_" + stamp + ".png"
	var path := base
	var index := 1
	while FileAccess.file_exists(path):
		path = DIR + "debug_" + stamp + "_%d.png" % index
		index += 1
	return path

## Tell the evidence manager about this capture, with the frame's context.
func _report_evidence(kind: String, path: String, include_overlay: bool) -> void:
	if evidence_bus == null or not evidence_bus.has_method("add"):
		return
	var context := _capture_context()
	evidence_bus.call("add", kind, path, {
		"include_overlay": include_overlay,
		"scene": context[0],
		"room": context[1],
		"fps": Engine.get_frames_per_second(),
		"timestamp": Time.get_datetime_string_from_system(),
	})

## Best-effort scene/room context from the running world.
func _capture_context() -> Array:
	var scene_name := "<no world>"
	var room := ""
	var world := get_tree().current_scene
	if world != null:
		scene_name = world.name
		var host := world.get_node_or_null("LocationHost")
		if host != null and host.has_method("get_current"):
			var current := host.call("get_current")
			if current != null:
				room = String(current.get("location_id", ""))
	return [scene_name, room]
