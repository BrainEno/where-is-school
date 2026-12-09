#!/usr/bin/env python3
"""Regression test: prepare_q_new.py must report embedded WebP texture sizes.

The repository copy of the imported-Q test model (scenes/dev/q_new_test/q_new.glb)
embeds WebP textures. Before this test existed, the tool only understood PNG
IHDR and silently reported size=None for them. Covers all three WebP encodings
(VP8X/VP8 /VP8L) with synthetic headers plus the real model file, and pins the
explicit "unsupported" status for unrecognised layouts instead of a fake size.
"""
from __future__ import annotations

import importlib.util
import struct
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
SPEC = importlib.util.spec_from_file_location(
    "prepare_q_new", ROOT / "tools" / "prepare_q_new.py")
assert SPEC is not None and SPEC.loader is not None
prepare = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(prepare)


def riff(fourcc: bytes, payload: bytes) -> bytes:
    body = b"WEBP" + fourcc + struct.pack("<I", len(payload)) + payload
    return b"RIFF" + struct.pack("<I", len(body)) + body


def synthetic_vp8x(w: int, h: int) -> bytes:
    payload = b"\x00" * 4 + (w - 1).to_bytes(3, "little") + (h - 1).to_bytes(3, "little")
    return riff(b"VP8X", payload)


def synthetic_vp8(w: int, h: int) -> bytes:
    # frame tag (3) + magic (3) + width (2, low 14 bits) + height (2)
    payload = b"\x00" * 3 + b"\x9d\x01\x2a" + struct.pack("<HH", w, h)
    return riff(b"VP8 ", payload)


def synthetic_vp8l(w: int, h: int) -> bytes:
    packed = (w - 1) | ((h - 1) << 14)
    return riff(b"VP8L", b"\x2f" + struct.pack("<I", packed))


def main() -> int:
    cases = [
        (synthetic_vp8x(1024, 512), [1024, 512], "VP8X"),
        (synthetic_vp8(640, 480), [640, 480], "VP8 "),
        (synthetic_vp8l(320, 200), [320, 200], "VP8L"),
    ]
    for buf, expected, name in cases:
        got = prepare.webp_size(buf)
        if got != expected:
            print(f"FAIL: {name} size {got} != {expected}")
            return 1
        fmt, size, status = prepare.image_info(buf, "image/webp")
        if (fmt, size, status) != ("webp", expected, "ok"):
            print(f"FAIL: {name} image_info {(fmt, size, status)}")
            return 1

    # Unknown layout: explicit status, never a fabricated size.
    fmt, size, status = prepare.image_info(riff(b"XXXX", b"\x00" * 8), "image/webp")
    if size is not None or status != "unsupported_webp_layout":
        print(f"FAIL: unknown webp layout -> {(fmt, size, status)}")
        return 1
    fmt, size, status = prepare.image_info(b"not an image at all", None)
    if size is not None or status != "unrecognized_format":
        print(f"FAIL: unknown format -> {(fmt, size, status)}")
        return 1

    # Integration: the actual test model shipped in this repo embeds WebP.
    glb = ROOT / "scenes" / "dev" / "q_new_test" / "q_new.glb"
    doc, binary = prepare.parse_glb(glb.read_bytes())
    if not doc.get("images"):
        print("FAIL: q_new.glb has no embedded images")
        return 1
    for im in doc["images"]:
        bv = doc["bufferViews"][im["bufferView"]]
        start = bv.get("byteOffset", 0)
        fmt, size, status = prepare.image_info(
            binary[start:start + bv["byteLength"]], im.get("mimeType"))
        if fmt != "webp" or size != [1024, 1024] or status != "ok":
            print(f"FAIL: q_new.glb texture {(fmt, size, status)} != (webp, [1024, 1024], ok)")
            return 1

    print("PREPARE_Q_NEW_WEBP_OK: VP8X/VP8/VP8L synthetic + embedded model textures parse.")
    return 0


if __name__ == "__main__":
    sys.exit(main())
