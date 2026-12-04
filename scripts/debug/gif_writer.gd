extends RefCounted
## A small animated-GIF encoder, written for one job: turn the frames of a debug take into a
## file that opens anywhere, with no external tool.
##
## **Why GIF.** The engine's movie writer is a command-line mode (see `debug_recorder.gd`), and
## a Windows development machine in this project's CI cannot be assumed to have ffmpeg or OBS.
## A GIF needs no dependency, plays in every browser, chat client and issue tracker, and can be
## attached to a bug report. It is also unambiguously *not* a video with audio, which is what a
## take is: a short, silent, frame-stepped clip.
##
## **The palette, and why it is fixed.** A per-frame "best 256 colours" palette needs a
## nearest-colour search over the whole table for every pixel - minutes of GDScript for a clip.
## Instead each frame is quantised onto one **uniform palette**: 6 levels per channel, 216
## colours, index computed with a multiply and a shift. No search, no per-frame table,
## deterministic output, and a scene survives it well enough to show a bug. No dithering:
## dithering would make two encodes of the same frames differ, and byte-identical output is
## what the test asserts.
##
## **Why an object and not one function.** Encoding a 300-frame clip takes seconds, and doing it
## in one call freezes the game the tool is supposed to observe. `Encoder` is incremental: the
## recorder feeds it one frame per slice of `_process`, and the game stays playable while the
## take is assembled. `encode()` is the convenience wrapper the test and any short clip uses.
##
## **What it does not do**: transparency, interlacing, per-frame delta rectangles, alpha. A
## take is a rectangle of the game at a reduced size.

const MAX_BYTES := 128 * 1024 * 1024
const MAX_FRAMES := 720
## A total work budget, checked before a frame is added, so a long take is refused with a
## number instead of filling memory. 48M pixels is ~3 minutes of 640x360.
const MAX_PIXELS := 48 * 1024 * 1024
const MIN_DELAY := 2 # 1/100 s; viewers clamp anything faster anyway.

const LEVELS := 6
const PALETTE_ENTRIES := LEVELS * LEVELS * LEVELS # 216, the rest of the 256 is padding


## Encodes a finished list of frames in one call. Used by the test and by clips short enough
## that blocking is not worth avoiding; the recorder uses `Encoder` incrementally.
static func encode(frames: Array, fps: int) -> Dictionary:
	if frames.is_empty():
		return {"ok": false, "bytes": PackedByteArray(), "frames": 0, "seconds": 0.0,
			"note": "没有帧。"}
	var first: Image = frames[0]
	if first == null or first.is_empty():
		return {"ok": false, "bytes": PackedByteArray(), "frames": 0, "seconds": 0.0,
			"note": "第一帧是空的。"}
	var started := Time.get_ticks_usec()
	var encoder := Encoder.new(first.get_width(), first.get_height(), fps)
	for index in frames.size():
		var added := encoder.add_frame(frames[index])
		if not added.is_empty():
			return {"ok": false, "bytes": PackedByteArray(), "frames": index, "seconds": 0.0,
				"note": added}
	var finished := encoder.finish()
	finished["seconds"] = float(Time.get_ticks_usec() - started) / 1000000.0
	return finished


## Builds one animated GIF, one frame at a time. Not thread-safe and not meant to be: it is
## owned by the recorder's node and called from `_process`.
class Encoder extends RefCounted:
	var error: String = ""
	var frames: int = 0

	var _out := StreamPeerBuffer.new()
	var _width: int
	var _height: int
	var _delay: int
	var _done := false

	func _init(width: int, height: int, fps: int) -> void:
		_width = width
		_height = height
		_delay = maxi(int(round(100.0 / maxf(float(fps), 1.0))), MIN_DELAY)
		_out.big_endian = false
		# GIF89a header: size, global colour table (256 entries), 8-bit colour resolution.
		_out.put_data("GIF89a".to_ascii_buffer())
		_out.put_u16(_width)
		_out.put_u16(_height)
		_out.put_u8(0xF7)
		_out.put_u8(0) # background index
		_out.put_u8(0) # pixel aspect ratio: none
		_write_palette()
		_write_loop()

	## Adds one image frame. Returns `""` on success, or the reason it was refused - a refusal
	## leaves the encoder usable up to the frames already added.
	func add_frame(image: Image) -> String:
		if image == null or image.is_empty():
			return "有一帧是空的。"
		if image.get_width() != _width or image.get_height() != _height:
			return "第 %d 帧尺寸不同（%dx%d）。" % [frames + 1, image.get_width(), image.get_height()]
		return add_indices(_quantise(image))

	## Adds one already-quantised frame. The recorder quantises each frame as it is captured -
	## one byte per pixel instead of four - so a two-minute take costs megabytes of memory
	## rather than gigabytes, and the expensive loop is paid while the game is already paying
	## for the read-back rather than in one frozen block at the end.
	func add_indices(indices: PackedByteArray) -> String:
		if _done:
			return "编码已经结束。"
		if indices.size() != _width * _height:
			return "第 %d 帧的索引数量和尺寸不符。" % (frames + 1)
		if frames >= MAX_FRAMES:
			return "帧数超过上限 %d。" % MAX_FRAMES
		if _width * _height * (frames + 1) > MAX_PIXELS:
			return "这一条的像素总量超过编码预算。"
		_frame(indices)
		frames += 1
		if _out.get_size() > MAX_BYTES:
			return "录制超过 %d MB，没有写出文件。" % (MAX_BYTES / (1024 * 1024))
		return ""

	## Whether `add_indices()` would refuse the next frame. The two tests here are the two it
	## runs, in the same order: the frame cap counts frames already held, the pixel budget counts
	## the frame that would be added (hence `frames + 1`).
	func is_full() -> bool:
		return frames >= MAX_FRAMES or _width * _height * (frames + 1) > MAX_PIXELS

	func finish() -> Dictionary:
		if _done:
			return {"ok": false, "bytes": PackedByteArray(), "frames": frames, "seconds": 0.0,
				"note": "已经结束。"}
		_done = true
		if frames == 0:
			return {"ok": false, "bytes": PackedByteArray(), "frames": 0, "seconds": 0.0,
				"note": "没有帧。"}
		_out.put_u8(0x3B) # trailer
		return {"ok": true, "bytes": _out.data_array, "frames": frames, "seconds": 0.0, "note": ""}

	func _write_palette() -> void:
		for index in 256:
			if index < PALETTE_ENTRIES:
				var b := index % LEVELS
				var g := (index / LEVELS) % LEVELS
				var r := index / (LEVELS * LEVELS)
				_out.put_u8(_level(r))
				_out.put_u8(_level(g))
				_out.put_u8(_level(b))
			else:
				_out.put_u8(0)
				_out.put_u8(0)
				_out.put_u8(0)

	## A 6-level ramp's sample: level 0 is black, level 5 is white.
	static func _level(value: int) -> int:
		return int(round(float(value) * 255.0 / float(LEVELS - 1)))

	## One palette index per pixel, from the image's own bytes. Same rule as the file-level
	## `quantise()`, kept here so the encoder is callable without the outer script.
	static func _quantise(image: Image) -> PackedByteArray:
		var source := image
		if image.get_format() != Image.FORMAT_RGBA8:
			source = image.duplicate()
			source.convert(Image.FORMAT_RGBA8)
		var data := source.get_data()
		var count := source.get_width() * source.get_height()
		var out := PackedByteArray()
		out.resize(count)
		var top := LEVELS - 1
		for index in count:
			var offset := index * 4
			var r := (int(data[offset]) * top + 127) / 255
			var g := (int(data[offset + 1]) * top + 127) / 255
			var b := (int(data[offset + 2]) * top + 127) / 255
			out[index] = (r * LEVELS + g) * LEVELS + b
		return out

	func _frame(indices: PackedByteArray) -> void:
		_out.put_u8(0x21)
		_out.put_u8(0xF9)
		_out.put_u8(0x04)
		_out.put_u8(0x04)
		_out.put_u16(_delay)
		_out.put_u8(0)
		_out.put_u8(0)
		_out.put_u8(0x2C)
		_out.put_u16(0)
		_out.put_u16(0)
		_out.put_u16(_width)
		_out.put_u16(_height)
		_out.put_u8(0)
		_out.put_u8(8)
		_lzw(indices)

	func _lzw(indices: PackedByteArray) -> void:
		var clear_code := 1 << 8
		var end_code := clear_code + 1
		var next_code := end_code + 1
		var code_size := 9
		var dictionary := {}
		var prefix := -1
		# The codes are collected first and packed afterwards. Packing needs a bit buffer that
		# spans codes, and GDScript has no local function that could own it; two arrays are
		# cheaper to read than a helper class, and the second pass is one linear walk.
		var codes: Array[int] = []
		var sizes: Array[int] = []
		# The format says an encoder "should" start each image with a Clear code. Some decoders
		# (browsers included) tolerate a stream without one, but a strict one is entitled to expect
		# it, so it is written. It resets exactly the state that is initialised above.
		codes.append(clear_code)
		sizes.append(code_size)
		for slot in indices.size():
			var value := int(indices[slot])
			if prefix < 0:
				prefix = value
				continue
			var key := (prefix << 8) | value
			var found: Variant = dictionary.get(key)
			if found != null:
				prefix = int(found)
				continue
			codes.append(prefix)
			sizes.append(code_size)
			if next_code < 0x1000:
				dictionary[key] = next_code
				next_code += 1
				# The width grows when the *next* code no longer fits, i.e. when the count has
				# passed 2^width (not reached it): the decoder adds its entry for the code it just
				# read, and therefore always trails the encoder by one. Growing on `==` reads the
				# next code one bit short and corrupts long streams - the case a flat frame, where
				# the dictionary stops growing early, cannot show. The test covers a noise frame for
				# exactly this reason, and PIL decoding of the same bytes agrees.
				if next_code > (1 << code_size) and code_size < 12:
					code_size += 1
			else:
				codes.append(clear_code)
				sizes.append(code_size)
				dictionary.clear()
				next_code = end_code + 1
				code_size = 9
			prefix = value
		if prefix >= 0:
			codes.append(prefix)
			sizes.append(code_size)
		codes.append(end_code)
		sizes.append(code_size)
		_pack(codes, sizes)

	## Packs codes least-significant-bit first and writes the format's 255-byte sub-block chain.
	## Local state only, one pass per frame, so nothing leaks from one frame into the next.
	func _pack(codes: Array[int], sizes: Array[int]) -> void:
		var block := PackedByteArray()
		var buffer := 0
		var bits := 0
		for index in codes.size():
			buffer |= codes[index] << bits
			bits += sizes[index]
			while bits >= 8:
				block.append(buffer & 0xFF)
				buffer >>= 8
				bits -= 8
				if block.size() == 255:
					_out.put_u8(255)
					_out.put_data(block)
					block = PackedByteArray()
		if bits > 0:
			block.append(buffer & 0xFF)
		if not block.is_empty():
			_out.put_u8(block.size())
			_out.put_data(block)
		_out.put_u8(0) # block terminator

	func _write_loop() -> void:
		_out.put_u8(0x21)
		_out.put_u8(0xFF)
		_out.put_u8(0x0B)
		_out.put_data("NETSCAPE2.0".to_ascii_buffer())
		_out.put_u8(0x03)
		_out.put_u8(0x01)
		_out.put_u16(0) # loop forever
		_out.put_u8(0x00)

## One palette index per pixel, straight from the image's bytes. Lives on `Encoder` because an
## inner class cannot call its outer script's functions; this is the file-level name callers use.
static func quantise(image: Image) -> PackedByteArray:
	return Encoder._quantise(image)


## Rebuilds an image from palette indices, for a PNG still of a recorded frame. The colours are
## the same samples the palette declares, so a still and the clip agree pixel for pixel.
static func indices_to_image(indices: PackedByteArray, width: int, height: int) -> Image:
	if indices.size() != width * height or width <= 0 or height <= 0:
		return null
	var image := Image.create_empty(width, height, false, Image.FORMAT_RGBA8)
	var data := PackedByteArray()
	data.resize(width * height * 4)
	for index in indices.size():
		var value := int(indices[index])
		var offset := index * 4
		var r := (value / (LEVELS * LEVELS)) % LEVELS
		var g := (value / LEVELS) % LEVELS
		var b := value % LEVELS
		data[offset] = Encoder._level(r)
		data[offset + 1] = Encoder._level(g)
		data[offset + 2] = Encoder._level(b)
		data[offset + 3] = 255
	image.set_data(width, height, false, Image.FORMAT_RGBA8, data)
	return image


## Bytes one quantised frame of a given size costs in memory, for the recorder's budget check.
static func frame_bytes(width: int, height: int) -> int:
	return width * height
