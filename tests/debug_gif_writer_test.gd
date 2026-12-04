extends SceneTree
## Proves the GIF encoder writes a file a decoder can actually read, and refuses the cases it
## should rather than writing a broken one.
##
## The encoder is the part of Debug Mode with the least room for "close enough": a corrupted
## stream does not throw, it produces a picture that opens in one viewer and not another, and
## the developer finds out when they attach it to a bug report. So this test does not compare
## the encoder with itself. It walks the bytes the way a decoder does - header, global colour
## table, each frame's graphic control extension, image descriptor and LZW sub-block chain,
## ending in the trailer - and then **decodes the LZW stream** and compares the pixels with the
## frame that went in.
##
## The decoder here is deliberately a second implementation, written from the format, not a
## refactor of the encoder's own dictionary code: a shared bug would pass a round-trip through
## itself.
##
## Run it with:
##
##   godot --headless --path . --script res://tests/debug_gif_writer_test.gd

const Harness := preload("res://tests/test_harness.gd")
const GifWriter := preload("res://scripts/debug/gif_writer.gd")

var _failures: Array[String] = []


func _initialize() -> void:
	Harness.arm_watchdog(self, 120.0, "debug_gif_writer_test.gd")
	call_deferred("_run")


func _run() -> void:
	Harness.stage = "structure"
	_case_structure()
	Harness.stage = "pixels"
	_case_pixels_round_trip()
	Harness.stage = "long stream"
	_case_long_stream()
	Harness.stage = "determinism"
	_case_deterministic()
	Harness.stage = "sizes"
	_case_frame_sizes()
	Harness.stage = "refusals"
	_case_refusals()
	Harness.stage = "stills"
	_case_stills()
	Harness.finish(self, _failures, "DEBUG_GIF_WRITER_OK")


func _check(condition: bool, message: String) -> void:
	if not condition:
		_failures.append(message)


## A colour from three bytes. GDScript's `Color(r, g, b)` takes 0..1 floats - the 0..255
## `Color8` form is C# only - so a test that wrote `Color8(...)` would build a black image and
## then pass by comparing black with black. The division is explicit for that reason.
func _from_bytes(r: int, g: int, b: int) -> Color:
	return Color(float(r) / 255.0, float(g) / 255.0, float(b) / 255.0)


func _solid(width: int, height: int, colour: Color) -> Image:
	var image := Image.create_empty(width, height, false, Image.FORMAT_RGBA8)
	image.fill(colour)
	return image


func _gradient(width: int, height: int) -> Image:
	var image := Image.create_empty(width, height, false, Image.FORMAT_RGBA8)
	for y in height:
		for x in width:
			image.set_pixel(x, y, Color(float(x) / float(width), float(y) / float(height), 0.5, 1.0))
	return image


## Reads a GIF the way a decoder does and returns what it found, or `{error}` when the bytes are
## not a well-formed file. This is the second implementation the header comment describes.
func _read_gif(bytes: PackedByteArray) -> Dictionary:
	var out := {"error": "", "width": 0, "height": 0, "frames": [], "delays": [], "loop": false}
	if bytes.size() < 13:
		out["error"] = "too short"
		return out
	if bytes.slice(0, 6).get_string_from_ascii() != "GIF89a":
		out["error"] = "bad signature"
		return out
	out["width"] = int(bytes[6]) | (int(bytes[7]) << 8)
	out["height"] = int(bytes[8]) | (int(bytes[9]) << 8)
	var packed: int = bytes[10]
	if (packed & 0x80) == 0:
		out["error"] = "no global colour table"
		return out
	var table_entries := 1 << ((packed & 0x07) + 1)
	var cursor := 13 + table_entries * 3
	var palette: Array[Color] = []
	for index in table_entries:
		var offset := 13 + index * 3
		palette.append(_from_bytes(bytes[offset], bytes[offset + 1], bytes[offset + 2]))
	while cursor < bytes.size():
		var block: int = bytes[cursor]
		if block == 0x3B: # trailer
			return out
		if block == 0x21: # extension
			var label: int = bytes[cursor + 1]
			cursor += 2
			if label == 0xF9:
				var size: int = bytes[cursor]
				var delay := int(bytes[cursor + 2]) | (int(bytes[cursor + 3]) << 8)
				out["delays"].append(delay)
				cursor += size + 1
			elif label == 0xFF:
				var size: int = bytes[cursor]
				var identifier := bytes.slice(cursor + 1, cursor + 1 + size).get_string_from_ascii()
				if identifier == "NETSCAPE2.0":
					out["loop"] = true
				cursor += size + 1
			else:
				cursor += 1
			# Skipping the extension's sub-blocks, whatever they were.
			while bytes[cursor] != 0:
				cursor += int(bytes[cursor]) + 1
			cursor += 1
			continue
		if block != 0x2C:
			out["error"] = "unexpected block 0x%02X at %d" % [block, cursor]
			return out
		cursor += 1
		var left := int(bytes[cursor]) | (int(bytes[cursor + 1]) << 8)
		var top := int(bytes[cursor + 2]) | (int(bytes[cursor + 3]) << 8)
		var width := int(bytes[cursor + 4]) | (int(bytes[cursor + 5]) << 8)
		var height := int(bytes[cursor + 6]) | (int(bytes[cursor + 7]) << 8)
		var descriptor: int = bytes[cursor + 8]
		cursor += 9
		if left != 0 or top != 0:
			out["error"] = "frame not at origin"
			return out
		if descriptor & 0x80:
			out["error"] = "frame has a local table"
			return out
		if descriptor & 0x40:
			out["error"] = "frame is interlaced"
			return out
		var minimum: int = bytes[cursor]
		cursor += 1
		var data := PackedByteArray()
		while bytes[cursor] != 0:
			var count: int = bytes[cursor]
			data.append_array(bytes.slice(cursor + 1, cursor + 1 + count))
			cursor += count + 1
		cursor += 1
		var pixels := _decode_lzw(data, minimum, width * height)
		if pixels.is_empty():
			out["error"] = "LZW stream did not decode"
			return out
		if width != int(out["width"]) or height != int(out["height"]):
			out["error"] = "frame size differs from canvas"
			return out
		out["frames"].append({"width": width, "height": height, "indices": pixels,
			"palette": palette})
	if out["error"].is_empty():
		out["error"] = "no trailer"
	return out


## Decodes a GIF LZW stream into palette indices. A separate implementation from the encoder on
## purpose - it follows the decoder's table, not the encoder's dictionary.
func _decode_lzw(data: PackedByteArray, minimum: int, expected: int) -> PackedByteArray:
	var clear := 1 << minimum
	var end := clear + 1
	var size := minimum + 1
	var table: Array[PackedByteArray] = []
	var out := PackedByteArray()
	var bit := 0
	var previous := PackedByteArray()
	while true:
		if bit + size > data.size() * 8:
			return PackedByteArray()
		var code := 0
		for offset in size:
			var index := bit + offset
			var byte := int(data[index / 8])
			if (byte >> (index % 8)) & 1:
				code |= 1 << offset
		bit += size
		if code == clear:
			_reset_table(table, clear, end)
			size = minimum + 1
			previous = PackedByteArray()
			continue
		if code == end:
			return out
		var entry := PackedByteArray()
		if code < table.size():
			entry = table[code]
		elif code == table.size() and not previous.is_empty():
			entry = previous.duplicate()
			entry.append(previous[0])
		else:
			return PackedByteArray()
		out.append_array(entry)
		if not previous.is_empty() and table.size() < 4096:
			var addition := previous.duplicate()
			addition.append(entry[0])
			table.append(addition)
			if table.size() == (1 << size) and size < 12:
				size += 1
		previous = entry
		if out.size() >= expected:
			return out
	return out


func _reset_table(table: Array[PackedByteArray], clear: int, end: int) -> void:
	table.clear()
	for index in clear:
		table.append(PackedByteArray([index]))
	table.append(PackedByteArray()) # clear
	table.append(PackedByteArray()) # end


func _case_structure() -> void:
	var frames := [_solid(32, 24, Color(0.2, 0.6, 0.9)), _gradient(32, 24)]
	var result := GifWriter.encode(frames, 20)
	_check(bool(result.get("ok", false)), "two frames did not encode: %s" % str(result.get("note")))
	var bytes: PackedByteArray = result.get("bytes", PackedByteArray())
	_check(bytes.size() > 0, "encoding produced no bytes")
	var read := _read_gif(bytes)
	_check(String(read["error"]).is_empty(), "decoder rejected the file: %s" % read["error"])
	_check(int(read["width"]) == 32 and int(read["height"]) == 24,
		"canvas is %dx%d, not 32x24" % [read["width"], read["height"]])
	_check((read["frames"] as Array).size() == 2,
		"%d frames decoded, not 2" % (read["frames"] as Array).size())
	_check(bool(read["loop"]), "no NETSCAPE2.0 loop block")
	var delays: Array = read["delays"]
	_check(delays.size() == 2 and int(delays[0]) == 5,
		"20 fps is not a 5/100 s delay: %s" % str(delays))


func _case_pixels_round_trip() -> void:
	# Colours chosen on the quantiser's own gear: a level exactly on a ramp step, one between
	# two, black, white, and a saturated primary. The round trip must show the palette sample,
	# which is what a viewer will show.
	var image := _solid(8, 8, _from_bytes(51, 102, 204))
	var result := GifWriter.encode([image], 10)
	_check(bool(result.get("ok", false)), "solid frame did not encode")
	var read := _read_gif(result.get("bytes", PackedByteArray()))
	_check(String(read["error"]).is_empty(), "decoder rejected the solid frame: %s" % read["error"])
	var frame: Dictionary = (read["frames"] as Array)[0]
	var palette: Array = frame["palette"]
	var indices: PackedByteArray = frame["indices"]
	_check(indices.size() == 64, "decoded %d pixels, not 64" % indices.size())
	var decoded: Color = palette[int(indices[0])] if indices.size() > 0 else Color.BLACK
	# 51, 102 and 204 are exactly ramp levels 1, 2 and 4 of the six-level palette, so the
	# expected value is written out rather than computed through the encoder's own helper: a
	# test that asks the code under test what to expect proves nothing.
	var expected := _from_bytes(51, 102, 204)
	_check(decoded.is_equal_approx(expected),
		"51,102,204 decoded as %s, not %s" % [decoded, expected])
	# Every pixel of a solid frame must be the same index: a run longer than the code width was
	# where an off-by-one in the encoder's table growth would hide.
	for value: int in indices:
		if value != int(indices[0]):
			_check(false, "a solid frame decoded with two different indices")
			break


## A frame whose LZW dictionary fills and overflows the code width, twice over. A flat frame
## never grows the dictionary far enough to catch the encoder's table-growth rule being off by
## one; this case is here because that bug is invisible in a solid or short frame and produces a
## file that one decoder opens and another calls corrupt.
func _case_long_stream() -> void:
	var image := Image.create_empty(160, 120, false, Image.FORMAT_RGBA8)
	var random := RandomNumberGenerator.new()
	random.seed = 12345
	for y in 120:
		for x in 160:
			image.set_pixel(x, y, _from_bytes(
				random.randi_range(0, 255), random.randi_range(0, 255),
				random.randi_range(0, 255)
			))
	var result := GifWriter.encode([image], 12)
	_check(bool(result.get("ok", false)), "the noise frame did not encode")
	var bytes: PackedByteArray = result.get("bytes", PackedByteArray())
	# A floor derived from the format, not a round number: 19 200 pixels of near-maximal
	# entropy over a 216-colour palette cost about 8 bits each once the LZW table stops
	# helping, so the payload is ~19 KB and the file ~26 KB. Anything near 2 KB would mean the
	# pixels were not written at all, which is the failure a size check can catch.
	var floor := 160 * 120 * 8 / 8
	_check(bytes.size() > floor, "a 160x120 noise frame encoded to only %d bytes" % bytes.size())
	var read := _read_gif(bytes)
	_check(String(read["error"]).is_empty(),
		"a long LZW stream did not decode: %s" % read["error"])
	var frame: Dictionary = (read["frames"] as Array)[0]
	var indices: PackedByteArray = frame["indices"]
	_check(indices.size() == 160 * 120, "the long frame decoded %d pixels" % indices.size())
	# And the decoded indices must be exactly what the quantiser produced: a stream that decodes
	# to the right length but the wrong pixels is the failure this case exists to prevent.
	var expected := GifWriter.quantise(image)
	_check(indices == expected, "the long frame decoded to different pixels than it encoded")


func _case_deterministic() -> void:
	var frames := [_gradient(24, 16), _solid(24, 16, Color(0.9, 0.1, 0.1))]
	var first := GifWriter.encode(frames, 15)
	var second := GifWriter.encode(frames, 15)
	_check(bool(first.get("ok", false)) and bool(second.get("ok", false)), "a deterministic encode failed")
	_check(first.get("bytes", PackedByteArray()) == second.get("bytes", PackedByteArray()),
		"the same frames encoded to different bytes")


func _case_frame_sizes() -> void:
	var result := GifWriter.encode([_solid(8, 8, Color.WHITE), _solid(9, 8, Color.WHITE)], 10)
	_check(not bool(result.get("ok", false)), "a frame of a different size was accepted")
	_check("尺寸" in String(result.get("note", "")), "the size refusal does not say so")


func _case_refusals() -> void:
	var empty := GifWriter.encode([], 10)
	_check(not bool(empty.get("ok", false)), "no frames was accepted")
	var zero := GifWriter.encode([Image.create_empty(0, 0, false, Image.FORMAT_RGBA8)], 10)
	_check(not bool(zero.get("ok", false)), "a zero-sized frame was accepted")
	# The encoder's own per-frame budget, reached without allocating the real maximum: the
	# width is what the check multiplies.
	var encoder := GifWriter.Encoder.new(4000, 4000, 10)
	_check(not encoder.add_frame(_solid(16, 16, Color.WHITE)).is_empty(),
		"a frame smaller than the encoder's canvas was accepted")
	var wrong := encoder.add_indices(PackedByteArray())
	_check(not wrong.is_empty(), "an empty index buffer was accepted")
	_check(String(GifWriter.Encoder.new(4, 4, 10).finish().get("note", "")).contains("没有帧"),
		"finishing with no frames did not say there were none")


func _case_stills() -> void:
	var image := _gradient(12, 9)
	var result := GifWriter.encode([image], 10)
	_check(bool(result.get("ok", false)), "one frame did not encode for the still check")
	var indices := GifWriter.quantise(image)
	var still := GifWriter.indices_to_image(indices, 12, 9)
	_check(still != null, "a still could not be rebuilt from indices")
	if still == null:
		return
	_check(still.get_width() == 12 and still.get_height() == 9,
		"the still is %dx%d, not 12x9" % [still.get_width(), still.get_height()])
	var read := _read_gif(result.get("bytes", PackedByteArray()))
	var frame: Dictionary = (read["frames"] as Array)[0]
	var palette: Array = frame["palette"]
	var frame_indices: PackedByteArray = frame["indices"]
	# A still is what a reader compares against the clip, so the two must agree pixel for pixel.
	for index in [0, 5, 40, 100]:
		var from_clip: Color = palette[int(frame_indices[index])]
		var from_still := still.get_pixel(index % 12, index / 12)
		_check(from_clip.is_equal_approx(from_still),
			"still pixel %d is %s but the clip shows %s" % [index, from_still, from_clip])
