extends RefCounted
## One screenshot, taken the way a person means it.
##
## The capture has to be the frame that is **on the glass**, not a frame that was half drawn
## when the key arrived, and it must not make gameplay stutter to get it. Both follow from
## when the viewport is read:
##
## 1. the request arrives as a key press,
## 2. `_capture_after_frame()` waits for `RenderingServer.frame_post_draw` - the engine's own
##    "this frame is finished being drawn" signal - so the texture is the completed frame and
##    not the previous one or a half-drawn one,
## 3. `get_texture().get_image()` copies that finished frame on the CPU once, and the PNG
##    bytes are produced once with `save_png_to_buffer()`,
## 4. the finished PNG is written to disk once, on the frame the capture belongs to. The write
##    is synchronous because a capture happens once per key press, not once per frame.
##
## That is one texture read and one encode per press, not per frame. A capture is refused
## (with the reason) rather than silently skipped when there is no directory, no room on
## disk, or no window to read.
##
## **What is not in the file.** The Debug Mode overlay is a separate `CanvasLayer` at layer
## 90 and would otherwise be in the root viewport's picture. `DebugMode` hides it before a
## clean capture is queued and restores it afterwards; the result records `overlay_hidden`
## so a file can never be mistaken for what it is not.
##
## **Resolution.** `get_image()` returns the viewport's drawing size, and nothing is
## resampled: a 1600x900 window writes a 1600x900 PNG, and the size is recorded in the result
## and in the report.

const Workspace := preload("res://scripts/story_editor/author_workspace.gd")

var _busy: int = 0
var _last: Dictionary = {}


## Queues one capture and returns the token `complete()` resolves: `{path, size, bytes,
## ok, error, note}`. The frame is read after the next finished draw. A capture already in
## flight is refused rather than overlapped: two reads of one finished frame cost twice and
## produce one picture.
func capture(viewport: Viewport) -> Dictionary:
	# Assigned, then returned, rather than `return _last = ...`: an assignment expression's type
	# is Variant, which does not satisfy this function's `-> Dictionary`, and the compiler
	# refuses the whole script for it.
	if _busy > 0:
		_last = _refuse("busy", "上一张还在保存，这一张没有拍。")
		return _last
	if viewport == null:
		_last = _refuse("no_viewport", "没有可读的窗口，截图未生成。")
		return _last
	var directory := Workspace.ensure("screenshots")
	if not bool(directory.get("ok", false)):
		_last = _refuse(
			"no_directory", "截图目录建不出来（错误 %d）。" % int(directory.get("error", FAILED))
		)
		return _last
	var stem := "%s%s" % [Workspace.SCREENSHOT_PREFIX, Workspace.timestamp()]
	var path := Workspace.unique_name("screenshots", stem, ".png")
	if not Workspace.is_managed(path):
		_last = _refuse("bad_path", "截图路径不在开发者目录里，已拒绝。")
		return _last
	_busy += 1
	var token := {
		"ok": false,
		"path": path,
		"requested_unix": int(Time.get_unix_time_from_system()),
		"size": Vector2i.ZERO,
		"bytes": 0,
		"note": "",
	}
	_last = token
	_capture_after_frame(viewport, token)
	return token


func _capture_after_frame(viewport: Viewport, token: Dictionary) -> void:
	# The signal fires once the renderer has finished the frame being drawn now. Asking for
	# the texture before that is how a screenshot ends up black or one frame old.
	await RenderingServer.frame_post_draw
	if not is_instance_valid(viewport):
		_fail(token, "no_viewport", "截图时窗口已经不存在。")
		return
	var texture := viewport.get_texture()
	var image: Image = texture.get_image() if texture != null else null
	if image == null or image.is_empty():
		_fail(token, "no_image", "窗口没有给出可保存的画面（渲染驱动没有支持读回）。")
		return
	token["size"] = image.get_size()
	var bytes := image.save_png_to_buffer()
	if bytes.is_empty():
		_fail(
			token, "encode_failed",
			"PNG 编码失败（%dx%d）。" % [image.get_width(), image.get_height()]
		)
		return
	token["bytes"] = bytes.size()
	# The write is synchronous. It used to queue a WorkerThreadPool task and wait for it
	# immediately, which is strictly more expensive than the plain call it wrapped: the work
	# still happens on this frame, and the thread hop adds a handoff and a second failure path
	# for nothing. What makes a capture cheap is that this runs once per press and not per
	# frame, which is true either way.
	var path := String(token["path"])
	var code := Workspace.write_atomic(path, bytes)
	if code != OK:
		_fail(token, "write_failed", "截图没能写入磁盘（错误 %d）。" % code, code)
		return
	token["ok"] = true
	token["error"] = OK
	token["saved_at_unix"] = int(Time.get_unix_time_from_system())
	_busy -= 1


func _fail(token: Dictionary, reason: String, note: String, code: int = FAILED) -> void:
	token["ok"] = false
	token["reason"] = reason
	token["note"] = note
	token["error"] = code
	_busy -= 1


## True between the request and the file landing. The overlay shows it, and a second press is
## refused as "still saving" rather than starting a second capture over the first.
func is_busy() -> bool:
	return _busy > 0


## The last capture's record, as the panel prints it.
func last() -> Dictionary:
	return _last.duplicate(true)


## Copies a result for a report: the fields an evidence file needs, and no pixels.
static func describe(result: Dictionary) -> Dictionary:
	return {
		"path": String(result.get("path", "")),
		"ok": bool(result.get("ok", false)),
		"width": int((result.get("size", Vector2i.ZERO) as Vector2i).x),
		"height": int((result.get("size", Vector2i.ZERO) as Vector2i).y),
		"bytes": int(result.get("bytes", 0)),
		"error": int(result.get("error", OK)),
		"note": String(result.get("note", "")),
	}


func _refuse(reason: String, note: String) -> Dictionary:
	return {
		"ok": false, "reason": reason, "note": note, "path": "", "error": FAILED,
		"size": Vector2i.ZERO, "bytes": 0,
	}
