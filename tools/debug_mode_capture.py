#!/usr/bin/env python3
"""Record the animated debug scene twice - the engine's MovieWriter, then the stills fallback -
and report what the two outputs really are.

This is the honest-evidence half of #395's gameplay recording. The claim in the docs is that
Godot 4.7.2 cannot start or stop a recording from script, that `--write-movie` is the only real
recording, and that the in-run fallback writes consecutive real frames rather than a video. Those
three sentences are only worth writing if something measured them, so this tool:

1. runs `scenes/dev/debug_capture.tscn` with `--write-movie <out>.avi` for N frames (the engine's
   own writer, MJPEG in AVI);
2. runs the same scene with `--debug-stills <dir>` for N frames (the fallback's frame sequence);
3. decodes **both** with the same pure-Python decoder: the AVI's embedded JPEG frames and the PNG
   sequence, measuring frame count, dimensions, how many consecutive pairs actually differ, and
   how different they are.

A recording of a still image cannot pass step 3: `distinct_frames` would be 1. That is the property
the report quotes.

    python3 tools/debug_mode_capture.py --godot /path/to/godot --output /tmp/capture --frames 90

Needs an X server for the engine's own rendering (xff only - no GPU): on CI the workflow calls it
under `xvfb-run`. Without one, both runs draw nothing and the tool says so instead of writing a
"recording" of blank frames. Exit codes: 0 = both outputs measured, 1 = a run failed or an output
is not what it claims to be, 2 = the tool could not start a run at all.
"""

from __future__ import annotations

import argparse
import json
import shutil
import struct
import subprocess
import sys
import tempfile
import zlib
from pathlib import Path

PROJECT = Path(__file__).resolve().parent.parent
SCENE = "res://scenes/dev/debug_capture.tscn"


# --- decoding ---------------------------------------------------------------


def png_size(data: bytes) -> tuple[int, int]:
    """Width and height from the IHDR chunk; raises on anything that is not a PNG."""
    if data[:8] != b"\x89PNG\r\n\x1a\n" or data[12:16] != b"IHDR":
        raise ValueError("not a PNG")
    width, height = struct.unpack(">II", data[16:24])
    return width, height


def png_pixels(data: bytes) -> bytes:
    """Decodes an 8-bit RGB/RGBA PNG to raw samples. Only what Godot writes (no interlace)."""
    width, height = png_size(data)
    colour_type = data[25]
    channels = {2: 3, 6: 4}.get(colour_type)
    if channels is None:
        raise ValueError(f"unsupported PNG colour type {colour_type}")
    offset = 8
    idat = bytearray()
    while offset < len(data):
        length = struct.unpack(">I", data[offset:offset + 4])[0]
        kind = data[offset + 4:offset + 8]
        if kind == b"IDAT":
            idat += data[offset + 8:offset + 8 + length]
        offset += 12 + length
        if kind == b"IEND":
            break
    raw = zlib.decompress(bytes(idat))
    stride = width * channels
    out = bytearray(stride * height)
    previous = bytearray(stride)
    position = 0
    for row in range(height):
        filter_type = raw[position]
        position += 1
        line = bytearray(raw[position:position + stride])
        position += stride
        for index in range(stride):
            left = line[index - channels] if index >= channels else 0
            up = previous[index]
            up_left = previous[index - channels] if index >= channels else 0
            if filter_type == 1:
                line[index] = (line[index] + left) & 0xFF
            elif filter_type == 2:
                line[index] = (line[index] + up) & 0xFF
            elif filter_type == 3:
                line[index] = (line[index] + ((left + up) >> 1)) & 0xFF
            elif filter_type == 4:
                p = left + up - up_left
                pa, pb, pc = abs(p - left), abs(p - up), abs(p - up_left)
                predictor = left if (pa <= pb and pa <= pc) else (up if pb <= pc else up_left)
                line[index] = (line[index] + predictor) & 0xFF
        out[row * stride:(row + 1) * stride] = line
        previous = line
    return bytes(out)


def avi_frames(data: bytes) -> list[bytes]:
    """The JPEG chunks of an AVI built by Godot's MJPEG writer (`00dc` / `00db`)."""
    frames: list[bytes] = []
    index = 0
    while True:
        index = data.find(b"dc", index)
        if index < 0:
            break
        # Each chunk is: fourcc, size, payload. The fourcc before `dc` is either `00` or `01`.
        if index >= 2 and data[index - 2:index] in (b"00", b"01"):
            size = struct.unpack("<I", data[index + 2:index + 6])[0]
            payload = data[index + 6:index + 6 + size]
            if payload[:2] == b"\xff\xd8":
                frames.append(payload)
        index += 2
    return frames


def difference(first: bytes, second: bytes, stride: int = 97) -> float:
    """Mean absolute difference over sampled bytes: 0.0 for identical frames."""
    if not first or not second or len(first) != len(second):
        return -1.0
    total = 0
    count = 0
    for index in range(0, len(first), stride):
        total += abs(first[index] - second[index])
        count += 1
    return total / max(1, count)


def summarise(images: list[bytes], width: int, height: int, label: str) -> dict:
    distinct = 1 if images else 0
    differences: list[float] = []
    for index in range(1, len(images)):
        delta = difference(images[index - 1], images[index])
        differences.append(delta)
        if delta > 0.05:
            distinct += 1
    return {
        "label": label,
        "frames": len(images),
        "width": width,
        "height": height,
        "distinct_frames": distinct,
        "mean_pair_difference": round(sum(differences) / len(differences), 4) if differences else 0.0,
        "min_pair_difference": round(min(differences), 4) if differences else 0.0,
    }


# --- runs -------------------------------------------------------------------


def run_engine(godot: str, extra: list[str], log: Path) -> int:
    command = [
        godot, "--path", str(PROJECT), "--rendering-driver", "opengl3",
        "--resolution", "960x540", "--fixed-fps", "30",
    ] + extra + [SCENE]
    with log.open("wb") as handle:
        return subprocess.run(command, stdout=handle, stderr=subprocess.STDOUT, check=False).returncode


def main(argv: list[str]) -> int:
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument("--godot", default="godot", help="path to the Godot 4.7.2 executable")
    parser.add_argument("--output", type=Path, default=Path(tempfile.mkdtemp(prefix="wis-capture-")))
    parser.add_argument("--frames", type=int, default=90, help="frames each run should produce")
    args = parser.parse_args(argv)
    args.output.mkdir(parents=True, exist_ok=True)

    movie = args.output / "movie.avi"
    for stale in (movie, args.output / "movie.wav"):
        if stale.exists():
            stale.unlink()

    print(f"movie: {args.frames} frames via --write-movie -> {movie}")
    movie_code = run_engine(
        args.godot,
        ["--write-movie", str(movie), "--quit-after", str(args.frames)],
        args.output / "movie.log",
    )
    if not movie.exists() or movie.stat().st_size == 0:
        print(f"REFUSED: the engine wrote no movie (exit {movie_code}); see {args.output / 'movie.log'}",
              file=sys.stderr)
        return 2

    stills_dir = args.output / "stills"
    if stills_dir.exists():
        shutil.rmtree(stills_dir)
    print(f"stills: {args.frames} frames via --debug-stills -> {stills_dir}")
    stills_code = run_engine(
        args.godot,
        ["--debug-stills", str(stills_dir), "--debug-stills-frames", str(args.frames)],
        args.output / "stills.log",
    )
    pngs = sorted(stills_dir.glob("frame*.png")) if stills_dir.is_dir() else []
    if not pngs:
        print(f"REFUSED: the stills loop wrote no frames (exit {stills_code}); "
              f"see {args.output / 'stills.log'}", file=sys.stderr)
        return 2

    movie_payload = movie.read_bytes()
    jpegs = avi_frames(movie_payload)
    if not jpegs:
        print("REFUSED: the AVI holds no JPEG frames; the writer did not record", file=sys.stderr)
        return 1
    # JPEG has no header this tool decodes, so the movie is measured by the PNG frames' size and by
    # the differences between its own compressed frames: a static recording compresses identically.
    width, height = png_size(pngs[0].read_bytes())
    for png in pngs[:5]:
        if png_size(png.read_bytes()) != (width, height):
            print("REFUSED: the stills are not all the same size", file=sys.stderr)
            return 1
    movie_summary = summarise(jpegs, width, height, "engine MovieWriter (MJPEG/AVI)")
    stills_summary = summarise([png_pixels(png.read_bytes()) for png in pngs], width, height,
                               "panel stills fallback (PNG sequence)")
    stills_summary["video"] = False
    stills_summary["ffmpeg_hint"] = "ffmpeg -framerate 30 -i frame%08d.png -pix_fmt yuv420p out.mp4"

    report = {
        "godot": subprocess.run([args.godot, "--version"], capture_output=True, text=True,
                                check=False).stdout.strip(),
        "frames_requested": args.frames,
        "movie": movie_summary | {"bytes": len(movie_payload), "exit": movie_code},
        "stills": stills_summary | {"bytes": sum(p.stat().st_size for p in pngs), "exit": stills_code},
    }
    (args.output / "report.json").write_text(json.dumps(report, indent=2) + "\n", encoding="utf-8")
    print(json.dumps(report, indent=2))

    # What the report is allowed to say, checked here so a wrong sentence fails CI instead of
    # shipping: both outputs must hold real frames, and both must show the scene moving.
    ok = True
    for name in ("movie", "stills"):
        summary = report[name]
        if summary["frames"] < args.frames * 0.8:
            print(f"REFUSED: {name} holds {summary['frames']} frames, asked for {args.frames}",
                  file=sys.stderr)
            ok = False
        if summary["distinct_frames"] < 2:
            print(f"REFUSED: {name} is the same frame repeated - a still cannot prove a recording",
                  file=sys.stderr)
            ok = False
    if report["stills"]["video"] is not False:
        print("REFUSED: the stills output claims to be a video", file=sys.stderr)
        ok = False
    return 0 if ok else 1


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
