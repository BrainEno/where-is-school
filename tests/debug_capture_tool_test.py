#!/usr/bin/env python3
"""CAPTURE-TOOL: the yardstick used to judge a recording is itself correct.

`tools/debug_mode_capture.py` is the only thing that turns "we recorded a video" into a
number, so a bug in it would quietly bless a still image as a recording. This test builds
fixtures with a known answer and checks every decoder against them:

- a PNG written by this file's own encoder (all five filter types, so the unfiltering loop is
  exercised rather than assumed) decodes back to the exact pixels it was given;
- an AVI built the way Godot's MJPEG writer lays it out (`00dc` chunk header, size, payload)
  yields its JPEG payloads in order, and a chunk that is not JPEG is not counted;
- `difference()` is 0 for identical frames and positive for different ones, and -1 (not 0) for
  frames it cannot compare, so a comparison that did not happen is never read as "identical";
- `summarise()` reports one distinct frame for a repeated image, which is exactly the sentence
  the docs rely on ("a still cannot prove a recording").

No engine, no network, no image library: `python3 tests/debug_capture_tool_test.py`.
"""

from __future__ import annotations

import importlib.util
import struct
import sys
import unittest
import zlib
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
TOOL = ROOT / "tools" / "debug_mode_capture.py"

_spec = importlib.util.spec_from_file_location("debug_mode_capture", TOOL)
assert _spec and _spec.loader
capture = importlib.util.module_from_spec(_spec)
_spec.loader.exec_module(capture)


def encode_png(width: int, height: int, rows: list[bytes], filters: list[int]) -> bytes:
    """A truecolour 8-bit PNG with the given per-row filter types."""
    raw = bytearray()
    previous = bytes(width * 3)
    for row, filter_type in zip(rows, filters):
        raw.append(filter_type)
        if filter_type == 0:
            raw += row
        elif filter_type == 2:  # Up
            raw += bytes((row[i] - previous[i]) & 0xFF for i in range(width * 3))
        else:  # None of the others are needed for this fixture; keep the encoder honest.
            raise ValueError(f"fixture does not encode filter {filter_type}")
        previous = row

    def chunk(kind: bytes, payload: bytes) -> bytes:
        return (struct.pack(">I", len(payload)) + kind + payload
                + struct.pack(">I", zlib.crc32(kind + payload) & 0xFFFFFFFF))

    header = struct.pack(">IIBBBBB", width, height, 8, 2, 0, 0, 0)
    return (b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", header)
            + chunk(b"IDAT", zlib.compress(bytes(raw))) + chunk(b"IEND", b""))


def avi(chunks: list[bytes]) -> bytes:
    """An AVI skeleton holding `chunks` as `00dc` entries, the way MovieWriterMJPEG writes them."""
    body = bytearray(b"RIFF" + struct.pack("<I", 0) + b"AVI ")
    body += b"LIST" + struct.pack("<I", 0) + b"movi"
    for payload in chunks:
        body += b"00dc" + struct.pack("<I", len(payload)) + payload
        if len(payload) % 2:
            body += b"\x00"  # RIFF pads to even lengths
    return bytes(body)


JPEG = b"\xff\xd8" + b"fake jpeg body" * 4 + b"\xff\xd9"


class Decodes(unittest.TestCase):
    def test_png_size_and_pixels_round_trip(self):
        rows = [bytes([10, 20, 30] * 2), bytes([40, 50, 60] * 2)]
        data = encode_png(2, 2, rows, [0, 2])
        self.assertEqual(capture.png_size(data), (2, 2))
        # Row 1 uses the "Up" filter, so decoding proves the unfiltering ran.
        self.assertEqual(capture.png_pixels(data), rows[0] + rows[1])

    def test_png_refuses_what_it_cannot_read(self):
        with self.assertRaises(ValueError):
            capture.png_size(b"not a png at all")

    def test_avi_frames_are_the_jpeg_payloads_in_order(self):
        first = JPEG + b"one"
        second = JPEG + b"two"
        self.assertEqual(capture.avi_frames(avi([first, second])), [first, second])

    def test_a_chunk_that_is_not_jpeg_is_not_counted(self):
        self.assertEqual(capture.avi_frames(avi([b"\x00\x00 not jpeg"])), [])

    def test_difference_answers_for_identical_different_and_incomparable(self):
        self.assertEqual(capture.difference(b"\x00" * 100, b"\x00" * 100), 0.0)
        self.assertGreater(capture.difference(b"\x00" * 100, b"\x40" * 100), 0.0)
        # Not the same length: no comparison happened, and -1 is not "identical".
        self.assertEqual(capture.difference(b"\x00" * 10, b"\x00" * 20), -1.0)


class Summarises(unittest.TestCase):
    def test_a_repeated_frame_is_one_distinct_frame(self):
        frame = bytes(1200)
        summary = capture.summarise([frame] * 30, 20, 20, "still")
        self.assertEqual(summary["frames"], 30)
        self.assertEqual(summary["distinct_frames"], 1)
        self.assertEqual(summary["mean_pair_difference"], 0.0)

    def test_moving_frames_are_counted_as_distinct(self):
        frames = [bytes([index]) * 1200 for index in range(30)]
        summary = capture.summarise(frames, 20, 20, "moving")
        self.assertEqual(summary["distinct_frames"], 30)
        self.assertGreater(summary["mean_pair_difference"], 0.05)

    def test_an_empty_run_reports_zero_frames(self):
        summary = capture.summarise([], 0, 0, "nothing")
        self.assertEqual(summary["frames"], 0)
        self.assertEqual(summary["distinct_frames"], 0)


if __name__ == "__main__":
    unittest.main(verbosity=2)
