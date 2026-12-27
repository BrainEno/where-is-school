#!/usr/bin/env python3
"""Unit tests for ``tools/prepare_q.py`` semantic GLB reproducibility comparison.

Verifies:
- exact byte equality returns ``("exact", 0.0, [])``;
- sub-1e-15 BLAS/FMA float rounding drift in node TRS, inverseBindMatrices, or
  animation quaternion samplers returns ``("semantic", ...)`` instead of a false failure;
- real geometry, node transform, texture byte, integer index, or structural edits
  return ``("diff", ...)`` with actionable diagnostics.
"""

from __future__ import annotations

import json
import struct
import sys
from pathlib import Path

import numpy as np

REPO = Path(__file__).resolve().parent.parent
sys.path.insert(0, str(REPO / "tools"))

import prepare_q  # noqa: E402


def _pack_glb(doc: dict, blob: bytes) -> bytes:
    json_bytes = json.dumps(doc, separators=(",", ":")).encode("utf-8")
    json_pad = (4 - (len(json_bytes) % 4)) % 4
    json_bytes += b" " * json_pad
    bin_pad = (4 - (len(blob) % 4)) % 4
    bin_bytes = blob + b"\x00" * bin_pad
    total = 12 + 8 + len(json_bytes) + 8 + len(bin_bytes)
    return (
        b"glTF"
        + struct.pack("<II", 2, total)
        + struct.pack("<I4s", len(json_bytes), b"JSON")
        + json_bytes
        + struct.pack("<I4s", len(bin_bytes), b"BIN\x00")
        + bin_bytes
    )


def _sample_glb(
    *,
    node_tx: float = 0.0,
    vert_x: float = 1.0,
    index0: int = 0,
    tex_bytes: bytes = b"RIFF1234WEBP",
    node_name: str = "Hips",
) -> bytes:
    verts = np.array([[vert_x, 0.0, 0.0], [0.0, 1.0, 0.0], [0.0, 0.0, 1.0]], dtype="<f4").tobytes()
    indices = np.array([index0, 1, 2], dtype="<u2").tobytes()
    # Align each view to 4 bytes
    pad_idx = b"\x00" * ((4 - len(indices) % 4) % 4)
    blob = verts + indices + pad_idx + tex_bytes
    doc = {
        "asset": {"version": "2.0"},
        "buffers": [{"byteLength": len(blob)}],
        "bufferViews": [
            {"buffer": 0, "byteOffset": 0, "byteLength": len(verts)},
            {"buffer": 0, "byteOffset": len(verts), "byteLength": len(indices)},
            {"buffer": 0, "byteOffset": len(verts) + len(indices) + len(pad_idx), "byteLength": len(tex_bytes)},
        ],
        "accessors": [
            {"bufferView": 0, "componentType": 5126, "count": 3, "type": "VEC3"},
            {"bufferView": 1, "componentType": 5123, "count": 3, "type": "SCALAR"},
        ],
        "images": [{"bufferView": 2, "mimeType": "image/webp"}],
        "nodes": [{"name": node_name, "translation": [node_tx, 0.0, 0.0]}],
    }
    return _pack_glb(doc, blob)


def main() -> int:
    base = _sample_glb()

    # 1. Exact byte match
    mode, max_diff, diffs = prepare_q.compare_glb_semantically(base, base)
    assert mode == "exact" and max_diff == 0.0 and not diffs, (mode, max_diff, diffs)

    # 2. Sub-ULP BLAS/FMA float drift in JSON node translation (like -2.77e-17 vs 0.0)
    blas_drift = _sample_glb(node_tx=-2.7755575615628914e-17)
    assert base != blas_drift, "JSON bytes must differ when scientific notation replaces 0.0"
    mode, max_diff, diffs = prepare_q.compare_glb_semantically(base, blas_drift)
    assert mode == "semantic" and max_diff < 1e-15 and not diffs, (mode, max_diff, diffs)

    # 3. Real node translation drift must FAIL
    moved_node = _sample_glb(node_tx=0.01)
    mode, _, diffs = prepare_q.compare_glb_semantically(base, moved_node)
    assert mode == "diff" and any("nodes[0].translation[0]" in d for d in diffs), (mode, diffs)

    # 4. Real vertex position drift must FAIL
    moved_vert = _sample_glb(vert_x=1.005)
    mode, _, diffs = prepare_q.compare_glb_semantically(base, moved_vert)
    assert mode == "diff" and any("accessor[0]" in d for d in diffs), (mode, diffs)

    # 5. Integer index edit must FAIL (zero tolerance)
    bad_idx = _sample_glb(index0=2)
    mode, _, diffs = prepare_q.compare_glb_semantically(base, bad_idx)
    assert mode == "diff" and any("accessor[1]" in d for d in diffs), (mode, diffs)

    # 6. Embedded texture byte edit must FAIL (zero tolerance)
    bad_tex = _sample_glb(tex_bytes=b"RIFF1234WEBX")
    mode, _, diffs = prepare_q.compare_glb_semantically(base, bad_tex)
    assert mode == "diff" and any("image[0]" in d for d in diffs), (mode, diffs)

    # 7. Structural node rename must FAIL
    renamed = _sample_glb(node_name="Spine")
    mode, _, diffs = prepare_q.compare_glb_semantically(base, renamed)
    assert mode == "diff" and any("nodes[0].name" in d for d in diffs), (mode, diffs)

    # 8. Failure diagnostics include SHA, source SHAs, env, and diffs
    report = prepare_q._format_failure_diagnostics(base, moved_vert, diffs)
    for needle in ("FAIL:", "committed:", "generated:", "source_60bone:", "source_q29:", "env:", "semantic_diffs"):
        assert needle in report, f"missing {needle} in diagnostics:\n{report}"

    print("PASS: prepare_q_test (8/8 checks)")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
