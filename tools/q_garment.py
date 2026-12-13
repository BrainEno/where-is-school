"""Garment fix layer for the production Q model.

`apply()` replays precomputed garment fixes onto the sculpt output: the
hoodie geometry becomes a closed two-layer shell with UVs and an embedded
fabric texture, rib bands close the waist/collar/cuffs, the Q_HoodieDetails /
Q_Hood / trouser primitives gain UVs, skin weights blend into the shell's
smooth deformation field (lockstep), and the Q_Head normal-opposed faces are
wound back.  Every array is precomputed once by
`art/character_models/q/garment_authoring.py` and committed verbatim in
`art/character_models/q/garment_layers.json.gz`; this module stays
stdlib-only and byte-reproducible because it never computes geometry, zlib
output or libm values at replay time.

Kept separate from `character_sculpt`: the sculpt layers fingerprint vertex
counts and connectivity and therefore cannot carry topology changes.
"""
from __future__ import annotations

import base64
import gzip
import hashlib
import json
import struct
from pathlib import Path
from typing import Any, Dict, Sequence, Tuple

from glb_io import accessor, decode, encode

ROOT = Path(__file__).resolve().parents[1]
LAYER_PATH = ROOT / "art/character_models/q/garment_layers.json.gz"

# Primitives the layer patches.  POSITION and indices fingerprint the exact
# sculpt output the layer was authored against.
FINGERPRINT_PRIMS = (
    "Q_Hoodie#0", "Q_Hoodie#1", "Q_Head#0", "Q_HoodieDetails#0", "Q_Hood#0",
    "Q_Body#0", "Q_Body#1", "Q_Hands#0",
)

MATERIALS_WITH_FABRIC = ("Q_Mat_Hoodie", "Q_Mat_HoodieRib", "Q_Mat_Trousers")


class GarmentLayerError(RuntimeError):
    """Raised when the committed garment layer does not match the input model."""


# ---------------------------------------------------------------------------
# helpers
# ---------------------------------------------------------------------------

def _prim_doc(document: Dict[str, Any], mesh_name: str, prim: int) -> Dict[str, Any]:
    for mesh in document.get("meshes", []):
        if mesh.get("name") == mesh_name:
            try:
                return mesh["primitives"][prim]
            except IndexError:
                raise GarmentLayerError(f"{mesh_name} has no primitive {prim}")
    raise GarmentLayerError(f"mesh {mesh_name!r} not found")


def _fingerprint(document: Dict[str, Any], binary: bytes, mesh_name: str, prim: int) -> str:
    """Hash the primitive's POSITION rows and index rows as little-endian arrays."""
    primitive = _prim_doc(document, mesh_name, prim)
    attrs = primitive.get("attributes", {})
    h = hashlib.sha256()
    if "POSITION" in attrs:
        for row in accessor(document, binary, attrs["POSITION"]):
            h.update(struct.pack("<3f", *row))
    if "indices" in primitive:
        for row in accessor(document, binary, primitive["indices"]):
            h.update(struct.pack("<H", row[0]))
    return h.hexdigest()


def _view_span(document: Dict[str, Any], acc_index: int) -> Tuple[int, int]:
    item = document["accessors"][acc_index]
    view = document["bufferViews"][item["bufferView"]]
    start = view.get("byteOffset", 0) + item.get("byteOffset", 0)
    comp = {5120: 1, 5121: 1, 5122: 2, 5123: 2, 5125: 4, 5126: 4}[item["componentType"]]
    width = {"SCALAR": 1, "VEC2": 2, "VEC3": 3, "VEC4": 4, "MAT4": 16}[item["type"]]
    return start, comp * width * item["count"]


def _overwrite(document: Dict[str, Any], binary: bytearray, acc_index: int,
               payload: bytes) -> None:
    start, size = _view_span(document, acc_index)
    if size != len(payload):
        raise GarmentLayerError(
            f"accessor {acc_index} size mismatch: {size} != {len(payload)}")
    binary[start:start + size] = payload


def _append_accessor(document: Dict[str, Any], binary: bytearray, payload: bytes,
                     component_type: int, acc_type: str, count: int,
                     min_max: Any = None) -> int:
    binary.extend(b"\0" * (-len(binary) % 4))
    document.setdefault("bufferViews", []).append({
        "buffer": 0, "byteOffset": len(binary), "byteLength": len(payload),
    })
    binary.extend(payload)
    item: Dict[str, Any] = {
        "bufferView": len(document["bufferViews"]) - 1,
        "componentType": component_type,
        "count": count,
        "type": acc_type,
    }
    if min_max is not None:
        item["min"] = [float(v) for v in min_max[0]]
        item["max"] = [float(v) for v in min_max[1]]
    document.setdefault("accessors", []).append(item)
    return len(document["accessors"]) - 1


def _put_attr(document: Dict[str, Any], binary: bytearray, primitive: Dict[str, Any],
              attr: str, payload: bytes, component_type: int, acc_type: str,
              count: int, min_max: Any = None) -> None:
    attrs = primitive.setdefault("attributes", {})
    if attr in attrs:
        acc_index = attrs[attr]
        _start, size = _view_span(document, acc_index)
        if size == len(payload):
            _overwrite(document, binary, acc_index, payload)
            document["accessors"][acc_index]["count"] = count
            if min_max is not None:
                document["accessors"][acc_index]["min"] = [float(v) for v in min_max[0]]
                document["accessors"][acc_index]["max"] = [float(v) for v in min_max[1]]
            return
    attrs[attr] = _append_accessor(document, binary, payload, component_type,
                                   acc_type, count, min_max)


def _put_indices(document: Dict[str, Any], binary: bytearray,
                 primitive: Dict[str, Any], payload: bytes) -> None:
    count = len(payload) // 2
    if "indices" in primitive:
        acc_index = primitive["indices"]
        start, size = _view_span(document, acc_index)
        if size >= len(payload):
            binary[start:start + len(payload)] = payload
            document["accessors"][acc_index]["count"] = count
            return
    primitive["indices"] = _append_accessor(document, binary, payload, 5123,
                                            "SCALAR", count)


# ---------------------------------------------------------------------------
# apply
# ---------------------------------------------------------------------------

def load_layer(layer_path: Path = LAYER_PATH) -> Dict[str, Any]:
    return json.loads(gzip.decompress(layer_path.read_bytes()).decode("utf-8"))


def apply(data: bytes, layer_path: Path = LAYER_PATH) -> bytes:
    """Replay the committed garment fix layer onto `data` (the sculpt output)."""
    layer = load_layer(layer_path)
    document, binary_bytes = decode(data)
    binary = bytearray(binary_bytes)

    for key in FINGERPRINT_PRIMS:
        mesh_name, _, prim_s = key.partition("#")
        expected = layer["inputs"][key]
        actual = _fingerprint(document, binary_bytes, mesh_name, int(prim_s))
        if actual != expected:
            raise GarmentLayerError(
                f"garment layer input fingerprint mismatch for {key}: "
                f"{actual} != {expected}; regenerate garment_layers.json.gz")

    for key, patch in layer["primitives"].items():
        mesh_name, _, prim_s = key.partition("#")
        primitive = _prim_doc(document, mesh_name, int(prim_s))
        if "POSITION" in patch:
            pos = patch["POSITION"]
            payload = base64.b64decode(pos["data"])
            _put_attr(document, binary, primitive, "POSITION", payload, 5126,
                      "VEC3", len(payload) // 12, (pos["min"], pos["max"]))
        if "NORMAL" in patch:
            payload = base64.b64decode(patch["NORMAL"])
            _put_attr(document, binary, primitive, "NORMAL", payload, 5126,
                      "VEC3", len(payload) // 12)
        if "TEXCOORD_0" in patch:
            payload = base64.b64decode(patch["TEXCOORD_0"])
            _put_attr(document, binary, primitive, "TEXCOORD_0", payload, 5126,
                      "VEC2", len(payload) // 8)
        if "JOINTS_0" in patch:
            payload = base64.b64decode(patch["JOINTS_0"])
            _put_attr(document, binary, primitive, "JOINTS_0", payload, 5121,
                      "VEC4", len(payload) // 4)
        if "WEIGHTS_0" in patch:
            payload = base64.b64decode(patch["WEIGHTS_0"])
            _put_attr(document, binary, primitive, "WEIGHTS_0", payload, 5126,
                      "VEC4", len(payload) // 16)
        if "indices" in patch:
            _put_indices(document, binary, primitive,
                         base64.b64decode(patch["indices"]))

    # embedded fabric texture: appended after all geometry buffers
    image = layer["image"]
    png = base64.b64decode(image["data"])
    binary.extend(b"\0" * (-len(binary) % 4))
    document.setdefault("bufferViews", []).append({
        "buffer": 0, "byteOffset": len(binary), "byteLength": len(png),
        "mimeType": image["mime"],
    })
    binary.extend(png)
    document.setdefault("images", []).append({
        "bufferView": len(document["bufferViews"]) - 1,
        "mimeType": image["mime"],
        "name": image["name"],
    })
    document.setdefault("samplers", []).append({
        "magFilter": 9729, "minFilter": 9987, "wrapS": 10497, "wrapT": 10497,
    })
    document.setdefault("textures", []).append({"sampler": 0, "source": 0})
    texture_index = len(document["textures"]) - 1

    for material in document.get("materials", []):
        if material.get("name") in MATERIALS_WITH_FABRIC:
            material.setdefault("pbrMetallicRoughness", {})["baseColorTexture"] = {
                "index": texture_index, "texCoord": 0,
            }

    return encode(document, bytes(binary))
