extends Node
## The game recorder (Phase G): press the record key and every tick becomes a
## Motion-JPEG frame inside a real AVI file under the session's evidence folder -
## written by this script, byte by byte, so nothing outside the debug mode is
## needed. Frames come from the same capture path the screenshots use (debug strip
## excluded by default), which is also the seam tests inject into: a headless run
## has no pixels to offer, so recording refuses honestly instead of writing an
## empty file, while a test that provides its own frames exercises the whole
## writer. Stopping patches the RIFF/`movi` sizes and appends the index, so the
## file is playable the moment the last frame lands; shutting the mode down while
## recording finalizes the file the same way.

signal progressed(frames: int, seconds: float)
## Emitted once when a recording stops by itself (disk full, write error). The file has
## already been finalized with the frames written so far; `reason` says why, in words the
## panel can show.
signal failed(reason: String)

## Refuse to start below this much free space, and stop a running recording below the
## lower floor. Free space is read every DISK_CHECK_INTERVAL seconds, never per frame.
const MIN_FREE_BYTES_TO_START := 512 * 1024 * 1024
const MIN_FREE_BYTES_TO_CONTINUE := 128 * 1024 * 1024
const DISK_CHECK_INTERVAL := 2.0

const FPS := 24
const JPEG_QUALITY := 0.8
const AVIF_HASINDEX := 0x10
const AVIIF_KEYFRAME := 0x10
## Offsets inside the fixed header; see _build_header().
const OFF_RIFF_SIZE := 4
const OFF_AVIH_FLAGS := 44
const OFF_AVIH_TOTAL := 48
const OFF_AVIH_SUGGESTED := 60
const OFF_AVIH_WIDTH := 64
const OFF_AVIH_HEIGHT := 68
const OFF_STRH_RATE := 132
const OFF_STRH_LENGTH := 140
const OFF_STRH_SUGGESTED := 144
const OFF_STRF_WIDTH := 176
const OFF_STRF_HEIGHT := 180
const OFF_STRF_SIZEIMAGE := 192
const OFF_MOVI_SIZE := 216
const MOVI_FOURCC := 220
const HEADER_BYTES := 224

var _evidence: Node
var _file: FileAccess
var _path: String = ""
var _frames := 0
var _dropped := 0
var _movi_bytes := 0
var _max_jpeg := 0
var _width := 0
var _height := 0
var _started_msec := 0
var _index: Array[Dictionary] = []
var _include_overlay := false
var _accum := 0.0
var _disk_accum := 0.0
var _write_failed := ""


func _ready() -> void:
	name = "DebugRecorder"
	# The pump runs only while a file is open; idle costs nothing.
	set_process(false)


func _process(delta: float) -> void:
	if _file == null:
		set_process(false)
		return
	_disk_accum += delta
	if _disk_accum >= DISK_CHECK_INTERVAL:
		_disk_accum = 0.0
		var free := _free_bytes(_path.get_base_dir())
		if free >= 0 and free < MIN_FREE_BYTES_TO_CONTINUE:
			_fail("磁盘剩余空间不足（%d MB）" % (free / 1048576))
			return
	_accum += delta
	var interval := 1.0 / FPS
	if _accum < interval:
		return
	_accum = fmod(_accum, interval)
	record_tick()


func is_recording() -> bool:
	return _file != null


func frame_count() -> int:
	return _frames


func current_path() -> String:
	return _path


## Human-readable state for the panel: what is being written, or why not.
func status_text() -> String:
	if _file == null:
		return "未录制"
	var seconds := (Time.get_ticks_msec() - _started_msec) / 1000.0
	return "录制中：%d 帧 · %.1fs · %s（%d 帧因尺寸不符被跳过）" % [
		_frames, seconds, _path.get_file(), _dropped
	]


## Opens a new AVI. The first frame is captured before any byte is written: with
## no pixels available (headless, or the provider is missing) nothing is created
## and the reason comes back in `error`.
func start(path: String, evidence: Node, include_overlay: bool) -> Dictionary:
	if _file != null:
		return {"ok": false, "error": "已经在录制中。"}
	if evidence == null:
		return {"ok": false, "error": "找不到截图模块，无法取帧。"}
	var free := _free_bytes(path.get_base_dir())
	if free >= 0 and free < MIN_FREE_BYTES_TO_START:
		return {
			"ok": false,
			"error": "磁盘剩余空间不足（%d MB，至少需要 %d MB），未开始录制。" % [
				free / 1048576, MIN_FREE_BYTES_TO_START / 1048576,
			],
		}
	var first: Image = evidence.call("capture_frame", include_overlay)
	if first == null or first.is_empty():
		return {
			"ok": false,
			"error": "这一帧没有画面：headless 没有像素可录（测试可注入帧源），文件未创建。",
		}
	_evidence = evidence
	_include_overlay = include_overlay
	_path = path
	_width = first.get_width()
	_height = first.get_height()
	var file := FileAccess.open(path, FileAccess.WRITE)
	if file == null:
		return {"ok": false, "error": "打不开 %s（%d）。" % [path, FileAccess.get_open_error()]}
	_file = file
	_accum = 0.0
	_disk_accum = 0.0
	_write_failed = ""
	_frames = 0
	_dropped = 0
	_movi_bytes = 0
	_max_jpeg = 0
	_index.clear()
	_started_msec = Time.get_ticks_msec()
	file.store_buffer(_build_header(_width, _height))
	var jpeg := first.save_jpg_to_buffer(JPEG_QUALITY)
	_write_frame(jpeg)
	progressed.emit(_frames, 0.0)
	set_process(true)
	return {"ok": true, "error": "", "path": path}


## One pump tick: grab a frame through the screenshot path and append it.
func record_tick() -> void:
	if _file == null:
		return
	var image: Image = _evidence.call("capture_frame", _include_overlay)
	if image == null or image.is_empty():
		_dropped += 1
		return
	if image.get_width() != _width or image.get_height() != _height:
		_dropped += 1
		return
	_write_frame(image.save_jpg_to_buffer(JPEG_QUALITY))
	if not _write_failed.is_empty():
		_fail(_write_failed)
		return
	progressed.emit(_frames, (Time.get_ticks_msec() - _started_msec) / 1000.0)


## Closes the file properly: sizes patched, index appended. Returns the path on
## success; on a file with no frames it is deleted and the reason is returned.
func stop() -> Dictionary:
	if _file == null:
		return {"ok": false, "error": "没有在录制。", "path": ""}
	if _frames == 0:
		var empty_path := _path
		_file = null
		DirAccess.remove_absolute(empty_path)
		_path = ""
		return {"ok": false, "error": "一帧都没录到，文件已删除。", "path": ""}
	set_process(false)
	_finalize()
	var result := {"ok": true, "error": "", "path": _path, "frames": _frames}
	_file = null
	_path = ""
	_frames = 0
	_index.clear()
	return result


## Ends the recording because it cannot continue. The file is finalized with the frames
## already on disk (playable), and the panel hears why through `failed`.
func _fail(reason: String) -> void:
	var result := stop()
	var saved := int(result.get("frames", 0))
	var message := "已停止：%s。已保存 %d 帧%s" % [
		reason, saved, "" if bool(result.get("ok", false)) else "（文件未能完成，请不要分享）",
	]
	failed.emit(message)


## Free bytes on the volume holding `dir`, or -1 when the engine cannot say. Unknown is
## not treated as full: a recording is refused or stopped only on a measured shortage.
func _free_bytes(dir: String) -> int:
	var access := DirAccess.open(dir)
	if access == null:
		return -1
	return access.get_space_left()


func _write_frame(jpeg: PackedByteArray) -> void:
	if jpeg.is_empty():
		_dropped += 1
		return
	var padded := jpeg.size() + (jpeg.size() & 1)
	_file.store_32(0x63643030)  # '00dc'
	_file.store_32(jpeg.size())
	_file.store_buffer(jpeg)
	if padded != jpeg.size():
		_file.store_8(0)
	_index.append({"offset": _movi_bytes, "size": jpeg.size()})
	_movi_bytes += 8 + padded
	_frames += 1
	_max_jpeg = maxi(_max_jpeg, jpeg.size())
	if _file.get_error() != OK and _write_failed.is_empty():
		_write_failed = "写入失败：%s" % error_string(_file.get_error())


## Patches every placeholder now that the frame count and sizes are known, then
## appends the idx1 table the players expect after `movi`.
func _finalize() -> void:
	var file := _file
	# RIFF size is written last, after the index lands; everything else is patched
	# from its known offset now.
	file.seek(OFF_AVIH_FLAGS)
	file.store_32(AVIF_HASINDEX)
	file.seek(OFF_AVIH_TOTAL)
	file.store_32(_frames)
	file.seek(OFF_AVIH_SUGGESTED)
	file.store_32(_max_jpeg)
	file.seek(OFF_AVIH_WIDTH)
	file.store_32(_width)
	file.seek(OFF_AVIH_HEIGHT)
	file.store_32(_height)
	file.seek(OFF_STRH_RATE)
	file.store_32(FPS)
	file.seek(OFF_STRH_LENGTH)
	file.store_32(_frames)
	file.seek(OFF_STRH_SUGGESTED)
	file.store_32(_max_jpeg)
	file.seek(OFF_STRF_WIDTH)
	file.store_32(_width)
	file.seek(OFF_STRF_HEIGHT)
	file.store_32(_height)
	file.seek(OFF_STRF_SIZEIMAGE)
	file.store_32(_width * _height * 3)
	file.seek(OFF_MOVI_SIZE)
	file.store_32(4 + _movi_bytes)
	# 'movi' is already on disk; append the index at its end.
	file.seek(HEADER_BYTES + _movi_bytes)
	file.store_32(0x31786469)  # 'idx1'
	file.store_32(_index.size() * 16)
	for entry: Dictionary in _index:
		file.store_32(0x63643030)  # '00dc'
		file.store_32(AVIIF_KEYFRAME)
		file.store_32(int(entry["offset"]) + 4)  # from the 'movi' fourcc
		file.store_32(int(entry["size"]))
	var end := HEADER_BYTES + _movi_bytes + 8 + _index.size() * 16
	file.seek(OFF_RIFF_SIZE)
	file.store_32(end - 8)
	file.flush()


## The fixed 224-byte header: RIFF/AVI, one MJPEG video stream, `movi` opened and
## left waiting for frames. Every number a player reads up front is a placeholder
## this script patches on stop; the layout never changes.
func _build_header(width: int, height: int) -> PackedByteArray:
	var bytes := PackedByteArray()
	bytes.resize(HEADER_BYTES)
	var view := bytes
	_put_fourcc(view, 0, "RIFF")
	_put_u32(view, OFF_RIFF_SIZE, 0)
	_put_fourcc(view, 8, "AVI ")
	_put_fourcc(view, 12, "LIST")
	_put_u32(view, 16, 192)
	_put_fourcc(view, 20, "hdrl")
	_put_fourcc(view, 24, "avih")
	_put_u32(view, 28, 56)
	_put_u32(view, 32, 1000000 / FPS)  # dwMicroSecPerFrame
	_put_u32(view, 36, width * height * 3 * FPS)  # dwMaxBytesPerSec
	_put_u32(view, 40, 0)  # dwPaddingGranularity
	_put_u32(view, OFF_AVIH_FLAGS, AVIF_HASINDEX)
	_put_u32(view, OFF_AVIH_TOTAL, 0)
	_put_u32(view, 52, 0)  # dwInitialFrames
	_put_u32(view, 56, 1)  # dwStreams
	_put_u32(view, OFF_AVIH_SUGGESTED, 0)
	_put_u32(view, OFF_AVIH_WIDTH, width)
	_put_u32(view, OFF_AVIH_HEIGHT, height)
	_put_fourcc(view, 88, "LIST")
	_put_u32(view, 92, 116)
	_put_fourcc(view, 96, "strl")
	_put_fourcc(view, 100, "strh")
	_put_u32(view, 104, 56)
	_put_fourcc(view, 108, "vids")
	_put_fourcc(view, 112, "MJPG")
	_put_u32(view, 124, 1)  # dwScale
	_put_u32(view, OFF_STRH_RATE, FPS)
	_put_u32(view, 136, 0)  # dwStart
	_put_u32(view, OFF_STRH_LENGTH, 0)
	_put_u32(view, OFF_STRH_SUGGESTED, 0)
	_put_u32(view, 148, 0xFFFFFFFF)  # dwQuality: default
	_put_u32(view, 152, 0)  # dwSampleSize
	# rcFrame: 0, 0, width, height as four int16s.
	view.encode_u16(156, 0)
	view.encode_u16(158, 0)
	view.encode_u16(160, mini(width, 32767))
	view.encode_u16(162, mini(height, 32767))
	_put_fourcc(view, 164, "strf")
	_put_u32(view, 168, 40)
	_put_u32(view, 172, 40)  # biSize
	_put_u32(view, OFF_STRF_WIDTH, width)
	_put_u32(view, OFF_STRF_HEIGHT, height)
	view.encode_u16(184, 1)  # biPlanes
	view.encode_u16(186, 24)  # biBitCount
	_put_fourcc(view, 188, "MJPG")
	_put_u32(view, OFF_STRF_SIZEIMAGE, width * height * 3)
	_put_fourcc(view, 212, "LIST")
	_put_u32(view, OFF_MOVI_SIZE, 0)
	_put_fourcc(view, MOVI_FOURCC, "movi")
	return bytes


func _put_u32(bytes: PackedByteArray, at: int, value: int) -> void:
	bytes.encode_u32(at, value)


func _put_fourcc(bytes: PackedByteArray, at: int, code: String) -> void:
	for index in 4:
		bytes[at + index] = code.unicode_at(index) if index < code.length() else 0x20
