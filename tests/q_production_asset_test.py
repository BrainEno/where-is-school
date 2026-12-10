#!/usr/bin/env python3
"""Validate the checked-in production Q GLTF split and its reproducible source build."""
from __future__ import annotations

import hashlib
import json
import subprocess
import sys
import tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
ASSET_DIR = ROOT / "assets" / "models" / "q"
GLTF = ASSET_DIR / "q_new.gltf"
SOURCE = ROOT / "scenes" / "dev" / "q_new_test" / "q_new.glb"
SPLITTER = ROOT / "tools" / "split_q_new_gltf.py"
MAX_FILE = 2 * 1024 * 1024
EXPECTED_TARGETS = ["Blink_L", "Blink_R", "Brow_Raise", "Mouth_Open"]
EXPECTED_ANIMATIONS = {
    "Q_Idle_Breathing", "Q_Walk", "Q_Jog", "Q_Sit_Idle", "Q_Stand_Up",
    "Q_Talk_Gesture", "Q_Turn_Beat", "Q_Blink", "Q_Talk_Mouth",
}


def sha256(path: Path) -> str:
    return hashlib.sha256(path.read_bytes()).hexdigest()


def fail(message: str) -> None:
    raise SystemExit(f"Q_ASSET_TEST_FAIL: {message}")


def main() -> None:
    if not GLTF.is_file() or not SOURCE.is_file():
        fail("production GLTF or original dev GLB is missing")
    doc = json.loads(GLTF.read_text(encoding="utf-8"))
    buffers = []
    for buffer in doc.get("buffers", []):
        uri = buffer.get("uri", "")
        if not uri or Path(uri).name != uri:
            fail(f"buffer URI must be a local basename: {uri!r}")
        path = ASSET_DIR / uri
        if not path.is_file():
            fail(f"missing external buffer: {uri}")
        size = path.stat().st_size
        if size != buffer["byteLength"] or size > MAX_FILE:
            fail(f"buffer size invalid: {uri} ({size} bytes)")
        buffers.append(path.read_bytes())

    for index, view in enumerate(doc.get("bufferViews", [])):
        buffer_index = view["buffer"]
        if not 0 <= buffer_index < len(buffers):
            fail(f"bufferView {index} references missing buffer")
        start = view.get("byteOffset", 0)
        end = start + view["byteLength"]
        if start < 0 or end > len(buffers[buffer_index]):
            fail(f"bufferView {index} exceeds its external buffer")

    meshes = doc.get("meshes", [])
    if len(meshes) != 1:
        fail(f"expected one Q mesh, got {len(meshes)}")
    mesh = meshes[0]
    if mesh.get("extras", {}).get("targetNames") != EXPECTED_TARGETS:
        fail("Q morph target names changed")
    primitives = mesh.get("primitives", [])
    if len(primitives) != 4:
        fail(f"expected four geometry primitives, got {len(primitives)}")

    accessors = doc["accessors"]
    total_indices = 0
    for p_index, primitive in enumerate(primitives):
        positions = accessors[primitive["attributes"]["POSITION"]]
        vertex_count = positions["count"]
        indices = accessors[primitive["indices"]]
        if indices["type"] != "SCALAR" or indices["count"] % 3:
            fail(f"primitive {p_index} has invalid triangle indices")
        total_indices += indices["count"]
        for target in primitive.get("targets", []):
            if set(target) != {"POSITION"}:
                fail(f"primitive {p_index} morph target is not position-only")
            accessor = accessors[target["POSITION"]]
            sparse = accessor.get("sparse")
            if accessor["count"] != vertex_count or not sparse:
                fail(f"primitive {p_index} morph target sparse accessor invalid")
            if sparse["count"] > vertex_count:
                fail(f"primitive {p_index} morph sparse count exceeds vertices")
    if total_indices != 179_985:
        fail(f"expected 59,995 triangles, got {total_indices // 3}")

    if len(doc.get("skins", [])) != 1 or len(doc["skins"][0].get("joints", [])) != 29:
        fail("expected one skin with 29 joints")
    animations = {animation["name"] for animation in doc.get("animations", [])}
    if animations != EXPECTED_ANIMATIONS:
        fail(f"native animation set differs: {sorted(animations)}")
    images = doc.get("images", [])
    if len(images) != 3 or any(image.get("mimeType") != "image/webp" for image in images):
        fail("expected three embedded WebP source textures")
    image_sidecars = [GLTF.with_suffix(GLTF.suffix + ".import")]
    if not image_sidecars[0].is_file():
        fail("Godot GLTF import metadata is missing")
    for image in images:
        name = image.get("name")
        if not name or "bufferView" not in image:
            fail("embedded texture is missing its source bufferView/name")
        image_path = ASSET_DIR / f"q_new_{name}.webp"
        import_path = Path(str(image_path) + ".import")
        if not image_path.is_file() or not import_path.is_file():
            fail(f"Godot-extracted texture dependency is missing: {image_path.name}")
        view = doc["bufferViews"][image["bufferView"]]
        raw = buffers[view["buffer"]][view.get("byteOffset", 0):
                                       view.get("byteOffset", 0) + view["byteLength"]]
        if raw != image_path.read_bytes():
            fail(f"extracted WebP does not match embedded GLTF image: {image_path.name}")
        image_sidecars.extend([image_path, import_path])

    total_bytes = (
        GLTF.stat().st_size
        + sum(len(data) for data in buffers)
        + sum(path.stat().st_size for path in image_sidecars)
    )
    if total_bytes > 12 * 1024 * 1024:
        fail(f"Q runtime asset set exceeds 12 MiB: {total_bytes}")

    # Rebuild into a temporary directory and compare every byte to prove the split is reproducible.
    with tempfile.TemporaryDirectory(prefix="q-gltf-split-") as temp:
        out = Path(temp)
        result = subprocess.run(
            [sys.executable, str(SPLITTER), str(SOURCE), str(out)],
            cwd=ROOT, capture_output=True, text=True, check=False,
        )
        if result.returncode:
            fail(f"splitter failed: {result.stdout}\n{result.stderr}")
        expected = {path.name: sha256(path) for path in ASSET_DIR.glob("q_new*") if path.suffix in {".gltf", ".bin"}}
        rebuilt = {path.name: sha256(path) for path in out.glob("q_new*") if path.suffix in {".gltf", ".bin"}}
        if expected != rebuilt:
            fail("rebuilding the split GLTF did not reproduce checked-in bytes")

    print(
        "Q_ASSET_TEST_PASS: 29 joints, 9 animations, 4 morphs, "
        f"{len(primitives)} primitives, {len(buffers)} buffers, {total_bytes} bytes"
    )


if __name__ == "__main__":
    main()
