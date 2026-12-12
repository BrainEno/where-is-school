#!/usr/bin/env python3
"""Prepare the owner's new textured protagonist model and install it as the runtime
player model, replacing `assets/models/protagonist/Protagonist_Character.glb`.

    python3 tools/prepare_protagonist.py                 # build (needs Blender + source)
    python3 tools/prepare_protagonist.py --check         # validate the installed GLB

The source is the owner's exported `protagonist_tex2048.glb` (18.6 MB): one static,
unrigged, textured mesh (125,793 verts / 179,985 tris, 2048px PNG maps, no skin, no
animations). It is deliberately NOT committed: the repository refuses tracked files
over 12 MiB (`tools/repo_size.py`), and the runtime budget is far tighter than that.
Pass its path with `--source` or the `WIS_PROTAGONIST_SOURCE` environment variable;
the build refuses any file whose SHA-256 is not the pinned one below. Blender is
found via `--blender`, `WIS_BLENDER_BIN`, or `PATH`. `tools/protagonist_rig_blender.py`
does the rigging half (fit the old 60-bone armature to the new mesh by measured
landmarks, decimate, transfer weights); this file does the packaging half:

- textures re-encoded to 1024px JPEG (base colour + normal map); the
  metallic-roughness map is dropped for a constant roughness (the map is ~1.0
  roughness everywhere and carried a third of the texture budget),
- skin weights quantized to normalized ubyte and joint indices to ubyte,
  indices to uint16 when the vertex count allows,
- the skin's joint list asserted to be the old protagonist's 60 joints, in the
  old order, so `CharacterAnimation` keeps resolving the same rig.

`--check` needs no Blender and no source: it holds the installed runtime GLB to
the same budgets `tools/model_library.py` enforces (1536 KiB file, 2 MiB embedded
images) plus the rig/bounds facts this preparation promises.
"""
from __future__ import annotations

import argparse
import copy
import hashlib
import io
import json
import os
import shutil
import struct
import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / "tools"))
from glb_io import accessor, decode, encode  # noqa: E402

OUTPUT = ROOT / "assets/models/protagonist/Protagonist_Character.glb"
RIG_SCRIPT = ROOT / "tools/protagonist_rig_blender.py"
SOURCE_SHA256 = "a4c7cbca96dcfafd3849a5237cd445dc130102d0d7b6afd967aae77d7d45d920"
# Relative to the welded source mesh (~71k tris after merge-by-distance; the
# unwelded count is ~180k, so this is not comparable to earlier ratios).
DECIMATE_RATIO = 0.24
TEXTURE_SIZE = 1024
JPEG_QUALITY = 80
FILE_BUDGET = 1536 * 1024
IMAGE_BUDGET = 2 * 1024 * 1024
EXPECTED_HEIGHT = 1.76688242
EXPECTED_JOINTS = [
    'Root', 'IK_Foot_L', 'IK_Foot_R', 'IK_Hand_L', 'IK_Hand_R', 'Pelvis', 'Spine',
    'Spine_01', 'Spine_02', 'Chest', 'Clavicle_L', 'UpperArm_L', 'Forearm_L', 'Hand_L',
    'Index_01_L', 'Index_02_L', 'Index_03_L', 'Little_01_L', 'Little_02_L', 'Little_03_L',
    'Middle_01_L', 'Middle_02_L', 'Middle_03_L', 'Ring_01_L', 'Ring_02_L', 'Ring_03_L',
    'Thumb_01_L', 'Thumb_02_L', 'Thumb_03_L', 'Clavicle_R', 'UpperArm_R', 'Forearm_R',
    'Hand_R', 'Index_01_R', 'Index_02_R', 'Index_03_R', 'Little_01_R', 'Little_02_R',
    'Little_03_R', 'Middle_01_R', 'Middle_02_R', 'Middle_03_R', 'Ring_01_R', 'Ring_02_R',
    'Ring_03_R', 'Thumb_01_R', 'Thumb_02_R', 'Thumb_03_R', 'Neck', 'Head', 'Eye_L',
    'Eye_R', 'Thigh_L', 'Shin_L', 'Foot_L', 'Toe_L', 'Thigh_R', 'Shin_R', 'Foot_R', 'Toe_R',
]


def sha256_of(path: Path) -> str:
    digest = hashlib.sha256()
    with open(path, "rb") as handle:
        for block in iter(lambda: handle.read(1 << 20), b""):
            digest.update(block)
    return digest.hexdigest()


def pack_rows(fmt: str, rows) -> bytes:
    return b"".join(struct.pack(fmt, *row) for row in rows)


class Packer:
    """Rebuilds a single-BIN glTF from decoded accessors, 4-byte aligned."""

    def __init__(self):
        self.binary = bytearray()
        self.views: list[dict] = []
        self.accessors: list[dict] = []

    def add(self, data: bytes, accessor: dict, target: int | None = None) -> int:
        while len(self.binary) % 4:
            self.binary.append(0)
        view = {"buffer": 0, "byteOffset": len(self.binary), "byteLength": len(data)}
        if target is not None:
            view["target"] = target
        self.views.append(view)
        entry = {"bufferView": len(self.views) - 1, **accessor}
        self.accessors.append(entry)
        self.binary.extend(data)
        return len(self.accessors) - 1

    def add_image(self, data: bytes) -> int:
        while len(self.binary) % 4:
            self.binary.append(0)
        self.views.append({"buffer": 0, "byteOffset": len(self.binary), "byteLength": len(data)})
        self.binary.extend(data)
        return len(self.views) - 1


def reencode_image(raw: bytes) -> bytes:
    from PIL import Image
    image = Image.open(io.BytesIO(raw)).convert("RGB")
    if image.size != (TEXTURE_SIZE, TEXTURE_SIZE):
        image = image.resize((TEXTURE_SIZE, TEXTURE_SIZE))
    out = io.BytesIO()
    image.save(out, "JPEG", quality=JPEG_QUALITY)
    return out.getvalue()


def image_bytes(document: dict, binary: bytes, image_index: int) -> bytes:
    view = document["bufferViews"][document["images"][image_index]["bufferView"]]
    start = view.get("byteOffset", 0)
    return binary[start:start + view["byteLength"]]


def package(staging: Path, output: Path) -> None:
    document, binary = decode(staging.read_bytes())
    if len(document.get("skins", [])) != 1 or len(document.get("meshes", [])) != 1:
        raise ValueError("staging GLB is not the expected one-mesh/one-skin preparation")
    skin = document["skins"][0]
    joint_names = [document["nodes"][j].get("name") for j in skin["joints"]]
    if joint_names != EXPECTED_JOINTS:
        raise ValueError(f"staging joint order differs from the old rig: {joint_names}")

    prim = document["meshes"][0]["primitives"][0]
    attrs = prim["attributes"]
    positions = accessor(document, binary, attrs["POSITION"])
    normals = accessor(document, binary, attrs["NORMAL"])
    uvs = accessor(document, binary, attrs["TEXCOORD_0"])
    joints = accessor(document, binary, attrs["JOINTS_0"])
    weights = accessor(document, binary, attrs["WEIGHTS_0"])
    indices = [row[0] for row in accessor(document, binary, prim["indices"])]
    binds = accessor(document, binary, skin["inverseBindMatrices"])

    packer = Packer()
    new_prim = {"attributes": {}, "material": 0, "mode": 4}
    pos_acc = packer.add(
        pack_rows("<fff", positions),
        {"componentType": 5126, "count": len(positions), "type": "VEC3",
         "min": document["accessors"][attrs["POSITION"]]["min"],
         "max": document["accessors"][attrs["POSITION"]]["max"]}, 34962)
    new_prim["attributes"]["POSITION"] = pos_acc
    new_prim["attributes"]["NORMAL"] = packer.add(
        pack_rows("<fff", normals),
        {"componentType": 5126, "count": len(normals), "type": "VEC3"}, 34962)
    new_prim["attributes"]["TEXCOORD_0"] = packer.add(
        pack_rows("<ff", uvs),
        {"componentType": 5126, "count": len(uvs), "type": "VEC2"}, 34962)
    new_prim["attributes"]["JOINTS_0"] = packer.add(
        pack_rows("<BBBB", joints),
        {"componentType": 5121, "count": len(joints), "type": "VEC4"}, 34962)
    quantized = [tuple(max(0, min(255, round(w * 255))) for w in row) for row in weights]
    new_prim["attributes"]["WEIGHTS_0"] = packer.add(
        pack_rows("<BBBB", quantized),
        {"componentType": 5121, "count": len(quantized), "type": "VEC4", "normalized": True}, 34962)
    if max(indices) < 65535:
        index_data, index_type = pack_rows("<H", [(i,) for i in indices]), 5123
    else:
        index_data, index_type = pack_rows("<I", [(i,) for i in indices]), 5125
    new_prim["indices"] = packer.add(
        index_data, {"componentType": index_type, "count": len(indices), "type": "SCALAR"}, 34963)
    skin["inverseBindMatrices"] = packer.add(
        pack_rows("<16f", binds),
        {"componentType": 5126, "count": len(binds), "type": "MAT4"})

    material = copy.deepcopy(document["materials"][0])
    pbr = material.setdefault("pbrMetallicRoughness", {})
    pbr.pop("metallicRoughnessTexture", None)
    pbr["metallicFactor"] = 0.0
    pbr["roughnessFactor"] = 0.92

    def texture_image_index(slot: str) -> int | None:
        tex = material.get(slot) or pbr.get(slot)
        if not tex:
            return None
        return document["textures"][tex["index"]]["source"]

    jobs = []
    for slot, holder in (("baseColorTexture", pbr), ("normalTexture", material)):
        src = texture_image_index(slot)
        if src is None:
            continue
        jobs.append((slot, holder, src))
    if not jobs:
        raise ValueError("staging material carries no base colour texture to re-encode")
    new_images, new_textures = [], []
    for slot, holder, src in jobs:
        view = packer.add_image(reencode_image(image_bytes(document, binary, src)))
        new_images.append({"bufferView": view, "mimeType": "image/jpeg",
                           "name": document["images"][src].get("name", "image")})
        new_textures.append({"source": len(new_images) - 1})
        holder[slot] = {"index": len(new_textures) - 1}

    out = copy.deepcopy(document)
    out["meshes"] = [{"name": "Protagonist_Body", "primitives": [new_prim]}]
    out["materials"] = [material]
    out["images"] = new_images
    out["textures"] = new_textures
    out["accessors"] = packer.accessors
    out["bufferViews"] = packer.views
    out["buffers"] = [{"byteLength": len(packer.binary)}]
    out.pop("animations", None)
    # Keep node/skin/scene structure from the staging export; drop any samplers
    # array that only the removed metallic map referenced (none survive above).
    output.write_bytes(encode(out, bytes(packer.binary)))
    size = output.stat().st_size
    print(f"installed {output.relative_to(ROOT)}: {size} bytes "
          f"({len(positions)} verts, {len(indices) // 3} tris, {size / 1024:.0f} KiB)")
    if size > FILE_BUDGET:
        raise ValueError(f"packaged model is {size} bytes, over the {FILE_BUDGET} budget; "
                         "lower DECIMATE_RATIO or the texture size and rebuild")


def find_blender(explicit: str | None) -> str:
    for candidate in (explicit, os.environ.get("WIS_BLENDER_BIN"), shutil.which("blender")):
        if candidate and Path(candidate).exists():
            return candidate
    raise SystemExit(
        "Blender not found: pass --blender <path>, set WIS_BLENDER_BIN, or put "
        "blender on PATH (it is a build tool only, never a runtime dependency)")


def build(source: Path, blender: str) -> None:
    digest = sha256_of(source)
    if digest != SOURCE_SHA256:
        raise SystemExit(f"source SHA-256 is {digest}, expected the pinned {SOURCE_SHA256}; "
                         "review before preparing from a different export")
    staging = ROOT / "build" / "protagonist_prep" / "staging.glb"
    staging.parent.mkdir(parents=True, exist_ok=True)
    command = [blender, "--background", "--python", str(RIG_SCRIPT), "--",
               str(source), str(OUTPUT), str(staging), str(DECIMATE_RATIO)]
    print("running:", " ".join(command))
    subprocess.run(command, check=True)
    package(staging, OUTPUT)
    print("next: import in Godot so the .import sidecar matches, then run the tests")


def check() -> bool:
    problems: list[str] = []
    if not OUTPUT.exists():
        print(f"FAIL: {OUTPUT} is missing")
        return False
    size = OUTPUT.stat().st_size
    document, binary = decode(OUTPUT.read_bytes())
    if size > FILE_BUDGET:
        problems.append(f"{size} bytes is over the {FILE_BUDGET} file budget")
    image_total = sum(
        document["bufferViews"][im["bufferView"]]["byteLength"] for im in document.get("images", []))
    if image_total > IMAGE_BUDGET:
        problems.append(f"{image_total} embedded image bytes is over the {IMAGE_BUDGET} ceiling")
    if document.get("cameras"):
        problems.append("contains cameras")
    if document.get("animations"):
        problems.append("contains animations; the clips are built in CharacterAnimation")
    skins = document.get("skins", [])
    if len(skins) != 1:
        problems.append(f"expected one skin, found {len(skins)}")
    else:
        names = [document["nodes"][j].get("name") for j in skins[0]["joints"]]
        if names != EXPECTED_JOINTS:
            problems.append("skin joint names/order differ from the old protagonist rig")
    prims = [p for m in document.get("meshes", []) for p in m.get("primitives", [])]
    if len(prims) != 1:
        problems.append(f"expected one primitive, found {len(prims)}")
    else:
        attrs = prims[0]["attributes"]
        for needed in ("POSITION", "NORMAL", "TEXCOORD_0", "JOINTS_0", "WEIGHTS_0"):
            if needed not in attrs:
                problems.append(f"primitive lacks {needed}")
        if "POSITION" in attrs and "WEIGHTS_0" in attrs:
            pos = document["accessors"][attrs["POSITION"]]
            lo, hi = pos.get("min", [0, 0, 0]), pos.get("max", [0, 0, 0])
            height = hi[1] - lo[1]
            if abs(lo[1]) > 0.01 or abs(height - EXPECTED_HEIGHT) > 0.01:
                problems.append(f"bounds y [{lo[1]:.3f}, {hi[1]:.3f}] height {height:.3f}, "
                                f"expected sole 0 at {EXPECTED_HEIGHT} m")
            weights = accessor(document, binary, attrs["WEIGHTS_0"])
            acc = document["accessors"][attrs["WEIGHTS_0"]]
            scale = 255.0 if acc["componentType"] == 5121 else 1.0
            weak = sum(1 for row in weights if sum(row) / scale < 0.8)
            if weak:
                problems.append(f"{weak} vertices carry under 80% total skin weight")
            tris = document["accessors"][prims[0]["indices"]]["count"] // 3
            print(f"runtime protagonist: {size} bytes, {pos['count']} verts, {tris} tris, "
                  f"{image_total} image bytes, height {height:.4f} m")
    for problem in problems:
        print(f"FAIL: {problem}")
    if not problems:
        print("prepare_protagonist --check: OK")
    return not problems


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--check", action="store_true", help="validate the installed runtime GLB")
    parser.add_argument("--source", help="path to the pinned source protagonist_tex2048.glb "
                                          "(or set WIS_PROTAGONIST_SOURCE)")
    parser.add_argument("--blender", help="path to the blender executable "
                                          "(or set WIS_BLENDER_BIN)")
    args = parser.parse_args()
    if args.check:
        return 0 if check() else 1
    source_text = args.source or os.environ.get("WIS_PROTAGONIST_SOURCE")
    if not source_text:
        parser.error("build needs --source or WIS_PROTAGONIST_SOURCE pointing at the pinned "
                     "18.6 MB source export (not committed; see the module docstring)")
    build(Path(source_text), find_blender(args.blender))
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
