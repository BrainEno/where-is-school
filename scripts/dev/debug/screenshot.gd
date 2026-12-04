extends RefCounted
## One-key screenshots of the frame the player is actually looking at (#395 developer mode).
##
## The picture comes from the viewport's own texture, taken **after** the frame is drawn
## (`RenderingServer.frame_post_draw`, awaited by the caller), so it contains exactly what was
## presented - not a re-render, not a crop of the editor. In a headless run there is no drawable
## frame; `capture()` then says so and writes nothing, rather than saving a black rectangle and
## calling it evidence.
##
## Names are `shot_<local time>_<millisecond>_<counter>.png`: sortable, unique even when the key is
## pressed twice in the same millisecond, and readable in a folder listing without a decoder. Two
## presses in the same second therefore produce two files, which is what a person pressing the key
## to catch a flicker needs.
##
## The directory is `user://debug_screenshots/` (overridable by `debug/screenshot/directory`), which
## is **not** a save slot, is never read by the game, and exists only in a development run - the
## script that would write it is excluded from every export preset.

const DEFAULT_DIRECTORY := "user://debug_screenshots"
const SETTING_DIRECTORY := "debug/screenshot/directory"
const FORMAT_VERSION := 1

var last_error := ""
var last_path := ""
var written := 0
var _counter := 0
var _last_stamp := 0


func directory() -> String:
	var configured := String(ProjectSettings.get_setting(SETTING_DIRECTORY, ""))
	return DEFAULT_DIRECTORY if configured.is_empty() else configured


## Saves one frame. `image` is the viewport's image (nullable: a headless or not-yet-drawn frame
## passes `null` and is refused). `facts` is written beside it as `<name>.json`, so a screenshot a
## person finds in a folder says what it was of without needing this tool to interpret it.
func capture(image: Image, facts: Dictionary = {}) -> String:
	last_error = ""
	last_path = ""
	if image == null or image.is_empty():
		last_error = "这一帧没有可保存的画面（headless 运行没有绘制的帧）。"
		return ""
	var name := _unique_name()
	var folder := directory()
	if DirAccess.make_dir_recursive_absolute(folder) != OK and not DirAccess.dir_exists_absolute(folder):
		last_error = "无法创建截图目录：%s" % folder
		return ""
	var path := folder.path_join(name + ".png")
	if image.save_png(path) != OK:
		last_error = "无法写入截图：%s" % path
		return ""
	_write_sidecar(folder.path_join(name + ".json"), facts, image)
	written += 1
	last_path = path
	return path


## `shot_2026-12-03_14-07-02_431_0.png`. Local time, because the person reading it is looking at a
## clock; `created_unix` in the sidecar keeps it unambiguous across machines.
func _unique_name() -> String:
	var stamp := Time.get_ticks_msec()
	if stamp == _last_stamp:
		_counter += 1
	else:
		_last_stamp = stamp
		_counter = 0
	var now := Time.get_datetime_dict_from_system()
	return "shot_%04d-%02d-%02d_%02d-%02d-%02d_%03d_%d" % [
		now["year"], now["month"], now["day"], now["hour"], now["minute"], now["second"],
		Time.get_ticks_msec() % 1000, _counter,
	]


func _write_sidecar(path: String, facts: Dictionary, image: Image) -> void:
	var payload := {
		"format_version": FORMAT_VERSION,
		"kind": "debug_screenshot",
		"created_unix": int(Time.get_unix_time_from_system()),
		"size": [image.get_width(), image.get_height()],
		"facts": facts,
	}
	var file := FileAccess.open(path, FileAccess.WRITE)
	if file == null:
		# The picture is already on disk and correct; a missing note must not undo it.
		return
	file.store_string(JSON.stringify(payload, "\t", false))
	file.close()


## The picture for one frame, from the live viewport. Split out so the caller can await
## `RenderingServer.frame_post_draw` before asking, which is the only moment the texture is the
## frame that was presented.
static func frame_image(viewport: Viewport) -> Image:
	if viewport == null:
		return null
	var texture := viewport.get_texture()
	if texture == null:
		return null
	var image := texture.get_image()
	if image == null or image.is_empty():
		return null
	return image
