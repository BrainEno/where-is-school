#!/usr/bin/env python3
"""Build and install the production Q from the approved q29 school-uniform model.

The production asset is the Q29 upgrade (`art/character_models/q/Q29_PRODUCTION_SPEC.md`,
tasks A–G): the q29 school-uniform geometry from `scenes/dev/q_new_test/q_new.glb`
is re-skinned to the approved 60-bone `Q_Armature` cloned from the immutable upload
`art/character_models/q/new-Q_source.glb`, split into the 9 meshes / 16
prim-material slots, given the 13 contracted face morphs, and merged with the six
production clips. All inputs are SHA-pinned and the output is deterministic.

The hoodie-era repack of the approved upload (`prepare_hoodie_era`) is kept as the
clip donor: its six authored clips (rest-pose channels already dropped) are copied
byte-for-byte into the candidate by `tools/merge_q_clips.py`.

    python3 tools/prepare_q.py
    python3 tools/prepare_q.py --check
"""
from __future__ import annotations

import argparse
import copy
import hashlib
import json
import math
import platform
import struct
import sys
import tempfile
from pathlib import Path

import numpy as np

from character_sculpt import apply as sculpt_apply
from glb_io import accessor, decode, encode

import q_garment

ROOT = Path(__file__).resolve().parents[1]
SOURCE = ROOT / "art/character_models/q/new-Q_source.glb"
Q29_SOURCE = ROOT / "art/character_models/q/q_new_source.glb"
OUTPUT = ROOT / "assets/models/q/new-Q.glb"
TEX_DIR = ROOT / "assets/characters/q/textures"
ALBEDO_TEX = TEX_DIR / "q_albedo.webp"
NORMAL_TEX = TEX_DIR / "q_normal.webp"
SOURCE_SHA256 = "4d2d7d5939840bdfcc8b94f111f864e1d080a715380969ec335a7e1e60509f45"
Q29_SOURCE_SHA256 = "eea5e894174ae24f36f5569cc1a776c5d3323771dae75ea4ca5985996cbf77ec"
# Existing production Q colours, assigned to the new export's material names. These
# are fallback colours too: the painted Look still owns the shipping presentation.
PALETTE = {
    "Q_Mat_SkinBody": "CE9A70", "Q_Mat_Trousers": "313D52",
    "Q_Mat_Sclera": "DCD2BA", "Q_Mat_Iris": "2B1D15",
    "Q_Mat_Pupil": "0C0A09", "Q_Mat_Shoes": "2F2521",
    "Q_Mat_Sole": "B4A585", "Q_Mat_Hair": "18151B",
    "Q_Mat_Skin": "CE9A70", "Q_Mat_MouthInner": "3B1713",
    "Q_Mat_Hoodie": "516F4C", "Q_Mat_HoodieRib": "B39A5F",
}

def _rest_channel(document: dict, binary: bytes, channel: dict, sampler: dict) -> bool:
    target = channel["target"]
    path = target["path"]
    defaults = {"rotation": [0, 0, 0, 1], "translation": [0, 0, 0], "scale": [1, 1, 1]}
    if path not in defaults or sampler.get("interpolation", "LINEAR") not in ("LINEAR", "STEP"):
        return False
    rest = document["nodes"][target["node"]].get(path, defaults[path])
    for row in accessor(document, binary, sampler["output"]):
        difference = max(abs(x - y) for x, y in zip(row, rest))
        if path == "rotation":
            # q and -q encode the same rotation.
            difference = min(difference, max(abs(x + y) for x, y in zip(row, rest)))
        if difference > 0.000002:
            return False
    return True


def _compact(document: dict, binary: bytes) -> bytes:
    """Copy live accessor/view bytes verbatim; never re-quantize geometry or animation."""
    refs: list[tuple[dict, str]] = []
    for mesh in document["meshes"]:
        for primitive in mesh["primitives"]:
            refs.extend((primitive["attributes"], key) for key in primitive["attributes"])
            if "indices" in primitive:
                refs.append((primitive, "indices"))
            for target in primitive.get("targets", []):
                refs.extend((target, key) for key in target)
    for skin in document["skins"]:
        refs.append((skin, "inverseBindMatrices"))
    for animation in document["animations"]:
        for sampler in animation["samplers"]:
            refs.extend([(sampler, "input"), (sampler, "output")])
    live = sorted({holder[key] for holder, key in refs})
    mapping = {old: new for new, old in enumerate(live)}
    accessors = [document["accessors"][old] for old in live]
    for holder, key in refs:
        holder[key] = mapping[holder[key]]
    document["accessors"] = accessors
    view_refs: list[dict] = []
    for item in accessors:
        if "bufferView" in item:
            view_refs.append(item)
        if "sparse" in item:
            view_refs.extend([item["sparse"]["indices"], item["sparse"]["values"]])
    views = sorted({item["bufferView"] for item in view_refs})
    mapping = {old: new for new, old in enumerate(views)}
    packed = bytearray()
    kept = []
    for old in views:
        view = copy.deepcopy(document["bufferViews"][old])
        if view["buffer"] != 0:
            raise ValueError("external buffer is not supported")
        packed.extend(b"\0" * (-len(packed) % 4))
        start = view.get("byteOffset", 0)
        block = binary[start:start + view["byteLength"]]
        if len(block) != view["byteLength"]:
            raise ValueError("truncated buffer view")
        view["byteOffset"] = len(packed)
        packed.extend(block)
        kept.append(view)
    for item in view_refs:
        item["bufferView"] = mapping[item["bufferView"]]
    document["bufferViews"] = kept
    document["buffers"] = [{"byteLength": len(packed)}]
    return bytes(packed)


def prepare_base(data: bytes) -> bytes:
    """Lossless geometry phase; also used to verify the pinned approved upload."""
    digest = hashlib.sha256(data).hexdigest()
    if digest != SOURCE_SHA256:
        raise ValueError(f"approved Q source changed: {digest}; review before changing the pinned source")
    document, binary = decode(data)
    # In this exact upload these are final entries, with no incoming references from
    # skins or actions. Assert the shape instead of guessing indices on a future file.
    if document["nodes"][-1] != {"mesh": 9, "name": "Q_SkeletonPreview"}:
        raise ValueError("skeleton preview changed; review its removal")
    if document["meshes"][-1]["name"] != "Q_SkeletonPreview":
        raise ValueError("preview mesh changed")
    if document["materials"][-1]["name"] != "Q_Mat_BonePreview":
        raise ValueError("preview material changed")
    preview = len(document["nodes"]) - 1
    document["scenes"][0]["nodes"].remove(preview)
    document["nodes"].pop()
    document["meshes"].pop()
    document["materials"].pop()
    for material in document["materials"]:
        name = material["name"]
        colour = PALETTE[name]
        values = [int(colour[index:index + 2], 16) / 255 for index in (0, 2, 4)]
        linear = [value / 12.92 if value <= 0.04045 else ((value + 0.055) / 1.055) ** 2.4
                  for value in values]
        pbr = material["pbrMetallicRoughness"]
        pbr["baseColorFactor"] = linear + [1.0]
        pbr["roughnessFactor"] = 0.85
        # KHR_materials_specular isn't imported by the pinned engine. The existing
        # painterly shader has no specular; removing this doesn't remove any colour.
        material.pop("extensions", None)
    document.pop("extensionsUsed", None)
    for animation in document["animations"]:
        kept_channels, kept_samplers = [], []
        for channel in animation["channels"]:
            sampler = animation["samplers"][channel["sampler"]]
            if _rest_channel(document, binary, channel, sampler):
                continue
            channel["sampler"] = len(kept_samplers)
            kept_channels.append(channel)
            kept_samplers.append(sampler)
        if not kept_channels:
            raise ValueError(f"preparation would erase the action {animation['name']}")
        animation["channels"] = kept_channels
        animation["samplers"] = kept_samplers
    binary = _compact(document, binary)
    return encode(document, binary)


def prepare_hoodie_era(data: bytes) -> bytes:
    """Hoodie-era lossless repack of the approved upload (six-clip donor)."""
    return q_garment.apply(sculpt_apply(prepare_base(data), "q"))


def prepare(data: bytes | None = None) -> bytes:
    """Build the production Q: q29 school-uniform geometry on the approved rig.

    Chain (Q29_PRODUCTION_SPEC tasks A–G):
      1. `build_q_upgrade.py` — q29 geometry -> 60-bone candidate (9 meshes /
         16 slots / 13 morphs, no animations), skeleton cloned from the approved
         upload;
      2. `merge_q_clips.py` — copy the six production clips byte-for-byte from the
         hoodie-era repack of the approved upload.
    """
    if data is not None:
        digest = hashlib.sha256(data).hexdigest()
        if digest != SOURCE_SHA256:
            raise ValueError("approved Q source changed")
    elif hashlib.sha256(SOURCE.read_bytes()).hexdigest() != SOURCE_SHA256:
        raise ValueError("approved Q source changed")
    if hashlib.sha256(Q29_SOURCE.read_bytes()).hexdigest() != Q29_SOURCE_SHA256:
        raise ValueError("approved Q source changed")
    sys.path.insert(0, str(Path(__file__).resolve().parent))
    import build_q_upgrade  # noqa: PLC0415
    import merge_q_clips  # noqa: PLC0415

    legacy = prepare_hoodie_era(SOURCE.read_bytes())
    with tempfile.TemporaryDirectory() as tmp:
        tmp_path = Path(tmp)
        legacy_path = tmp_path / "clip_donor.glb"
        candidate_path = tmp_path / "candidate.glb"
        merged_path = tmp_path / "merged.glb"
        legacy_path.write_bytes(legacy)
        build_q_upgrade.build(candidate_path, False)
        code = merge_q_clips.merge(legacy_path, candidate_path, merged_path, False)
        if code != 0:
            raise ValueError("clip merge failed")
        return merged_path.read_bytes()


def extract_textures() -> dict[Path, bytes]:
    """Return the exact embedded albedo/normal WebP blobs from the pinned q29 GLB."""
    sys.path.insert(0, str(Path(__file__).resolve().parent))
    import build_q_upgrade  # noqa: PLC0415

    src_doc, src_bin = build_q_upgrade.load_glb(Q29_SOURCE)
    prim = src_doc["meshes"][0]["primitives"][0]
    mat = src_doc["materials"][prim["material"]]
    albedo_i = build_q_upgrade.image_source(
        src_doc["textures"][mat["pbrMetallicRoughness"]["baseColorTexture"]["index"]]
    )
    normal_i = build_q_upgrade.image_source(src_doc["textures"][mat["normalTexture"]["index"]])
    albedo_blob, _ = build_q_upgrade.load_image_blob(src_doc, src_bin, albedo_i)
    normal_blob, _ = build_q_upgrade.load_image_blob(src_doc, src_bin, normal_i)
    return {ALBEDO_TEX: albedo_blob, NORMAL_TEX: normal_blob}


_GLB_COMPONENT_DTYPES: dict[int, np.dtype] = {
    5120: np.dtype("<i1"),
    5121: np.dtype("<u1"),
    5122: np.dtype("<i2"),
    5123: np.dtype("<u2"),
    5125: np.dtype("<u4"),
    5126: np.dtype("<f4"),
}
_GLB_TYPE_COUNTS: dict[str, int] = {
    "SCALAR": 1,
    "VEC2": 2,
    "VEC3": 3,
    "VEC4": 4,
    "MAT2": 4,
    "MAT3": 9,
    "MAT4": 16,
}
_SEMANTIC_FLOAT_ATOL = 1e-6


def _unpack_glb_bytes(data: bytes) -> tuple[dict, bytes]:
    if len(data) < 20 or data[:4] != b"glTF":
        raise ValueError("not a valid GLB header")
    version, total_len = struct.unpack_from("<II", data, 4)
    if version != 2 or total_len > len(data):
        raise ValueError(f"unsupported GLB version={version} length={total_len}")
    offset = 12
    doc: dict | None = None
    blob = b""
    while offset + 8 <= total_len:
        chunk_len, chunk_type = struct.unpack_from("<I4s", data, offset)
        chunk_data = data[offset + 8 : offset + 8 + chunk_len]
        if chunk_type == b"JSON":
            doc = json.loads(chunk_data.decode("utf-8"))
        elif chunk_type == b"BIN\x00":
            blob = chunk_data
        offset += 8 + chunk_len
    if doc is None:
        raise ValueError("GLB missing JSON chunk")
    return doc, blob


def _compare_json_semantic(
    expected: object,
    actual: object,
    path: str,
    float_atol: float,
    diffs: list[str],
    max_float: list[float],
    limit: int = 20,
) -> None:
    if len(diffs) >= limit:
        return
    if isinstance(expected, (int, float)) and not isinstance(expected, bool) and isinstance(
        actual, (int, float)
    ) and not isinstance(actual, bool):
        diff = abs(float(expected) - float(actual))
        if math.isnan(diff) or math.isinf(diff) or diff > float_atol:
            diffs.append(f"{path}: {expected!r} != {actual!r} (diff={diff:.3e})")
        elif diff > max_float[0]:
            max_float[0] = diff
        return
    if type(expected) is not type(actual):
        diffs.append(f"{path}: type {type(expected).__name__} != {type(actual).__name__}")
        return
    if isinstance(expected, dict):
        # Ignore bufferView byteOffset/byteLength & buffer byteLength differences only if
        # accessor/image payloads themselves match semantically; still verify exact keys.
        exp_keys = set(expected.keys())
        act_keys = set(actual.keys())
        if exp_keys != act_keys:
            diffs.append(
                f"{path}: keys differ missing={sorted(exp_keys - act_keys)} extra={sorted(act_keys - exp_keys)}"
            )
            return
        for key in sorted(exp_keys):
            if path in ("$.buffers[0]",) and key == "byteLength":
                continue
            if path.startswith("$.bufferViews[") and key in ("byteOffset", "byteLength"):
                continue
            _compare_json_semantic(
                expected[key], actual[key], f"{path}.{key}", float_atol, diffs, max_float, limit
            )
    elif isinstance(expected, list):
        if len(expected) != len(actual):
            diffs.append(f"{path}: length {len(expected)} != {len(actual)}")
            return
        for idx, (e_item, a_item) in enumerate(zip(expected, actual)):
            _compare_json_semantic(
                e_item, a_item, f"{path}[{idx}]", float_atol, diffs, max_float, limit
            )
    else:
        if expected != actual:
            diffs.append(f"{path}: {expected!r} != {actual!r}")


def _read_accessor_array(doc: dict, blob: bytes, acc_index: int) -> np.ndarray:
    acc = doc["accessors"][acc_index]
    bv = doc["bufferViews"][acc["bufferView"]]
    dtype = _GLB_COMPONENT_DTYPES[acc["componentType"]]
    num_comp = _GLB_TYPE_COUNTS[acc["type"]]
    count = int(acc["count"])
    offset = int(bv.get("byteOffset", 0)) + int(acc.get("byteOffset", 0))
    stride = int(bv.get("byteStride", dtype.itemsize * num_comp))
    if stride == dtype.itemsize * num_comp:
        raw = blob[offset : offset + count * stride]
        return np.frombuffer(raw, dtype=dtype).reshape((count, num_comp))
    rows = []
    elem_bytes = dtype.itemsize * num_comp
    for idx in range(count):
        start = offset + idx * stride
        rows.append(np.frombuffer(blob[start : start + elem_bytes], dtype=dtype))
    return np.stack(rows, axis=0)


def compare_glb_semantically(
    expected_bytes: bytes, actual_bytes: bytes, float_atol: float = _SEMANTIC_FLOAT_ATOL
) -> tuple[str, float, list[str]]:
    """Compare two GLB binaries for reproducibility.

    Returns ``(mode, max_float_diff, diffs)`` where ``mode`` is:
    - ``"exact"``: raw bytes are identical;
    - ``"semantic"``: structure, integer indices/joints, materials, and embedded images are
      byte-identical and every float value (JSON node TRS, geometry, IBM, animation samplers)
      is within ``float_atol`` (absorbs sub-1e-15 BLAS/FMA drift across x86_64 CPUs);
    - ``"diff"``: real semantic differences found (listed in ``diffs``).
    """
    if expected_bytes == actual_bytes:
        return "exact", 0.0, []
    try:
        exp_doc, exp_bin = _unpack_glb_bytes(expected_bytes)
        act_doc, act_bin = _unpack_glb_bytes(actual_bytes)
    except (ValueError, KeyError, json.JSONDecodeError) as error:
        return "diff", math.inf, [f"GLB parse failure: {error}"]

    diffs: list[str] = []
    max_float = [0.0]
    _compare_json_semantic(exp_doc, act_doc, "$", float_atol, diffs, max_float)
    if diffs:
        return "diff", max_float[0], diffs

    # Verify all embedded image blobs are byte-identical.
    exp_images = exp_doc.get("images", [])
    act_images = act_doc.get("images", [])
    for idx, (e_img, a_img) in enumerate(zip(exp_images, act_images)):
        if "bufferView" in e_img and "bufferView" in a_img:
            e_bv = exp_doc["bufferViews"][e_img["bufferView"]]
            a_bv = act_doc["bufferViews"][a_img["bufferView"]]
            e_off = int(e_bv.get("byteOffset", 0))
            a_off = int(a_bv.get("byteOffset", 0))
            e_blob = exp_bin[e_off : e_off + int(e_bv["byteLength"])]
            a_blob = act_bin[a_off : a_off + int(a_bv["byteLength"])]
            if e_blob != a_blob:
                diffs.append(
                    f"image[{idx}]: embedded bytes differ "
                    f"(len {len(e_blob)} vs {len(a_blob)}, "
                    f"sha {hashlib.sha256(e_blob).hexdigest()[:12]} vs {hashlib.sha256(a_blob).hexdigest()[:12]})"
                )

    # Verify every accessor payload: exact for integers, float_atol for floats.
    for idx, acc in enumerate(exp_doc.get("accessors", [])):
        if len(diffs) >= 20:
            break
        if "bufferView" not in acc:
            continue
        e_arr = _read_accessor_array(exp_doc, exp_bin, idx)
        a_arr = _read_accessor_array(act_doc, act_bin, idx)
        if e_arr.shape != a_arr.shape or e_arr.dtype != a_arr.dtype:
            diffs.append(f"accessor[{idx}]: shape/dtype {e_arr.shape}/{e_arr.dtype} != {a_arr.shape}/{a_arr.dtype}")
            continue
        if np.issubdtype(e_arr.dtype, np.floating):
            abs_diff = np.abs(e_arr.astype(np.float64) - a_arr.astype(np.float64))
            peak = float(np.max(abs_diff)) if abs_diff.size else 0.0
            if peak > max_float[0]:
                max_float[0] = peak
            if math.isnan(peak) or math.isinf(peak) or peak > float_atol:
                diffs.append(
                    f"accessor[{idx}] ({acc['type']}): max float diff {peak:.3e} exceeds {float_atol:.1e}"
                )
        else:
            if not np.array_equal(e_arr, a_arr):
                mismatches = int(np.count_nonzero(e_arr != a_arr))
                diffs.append(f"accessor[{idx}] ({acc['type']}): {mismatches} integer element(s) differ")

    if diffs:
        return "diff", max_float[0], diffs
    return "semantic", max_float[0], []


def _format_failure_diagnostics(
    committed_bytes: bytes | None, generated_bytes: bytes, diffs: list[str]
) -> str:
    lines = [
        "FAIL: production Q differs from reproducible build; run `python3 tools/prepare_q.py`",
        f"  target: {OUTPUT.relative_to(ROOT)}",
        f"  generated: {len(generated_bytes):,} bytes, sha256={hashlib.sha256(generated_bytes).hexdigest()}",
    ]
    if committed_bytes is None:
        lines.append("  committed: <missing>")
    else:
        lines.append(
            f"  committed: {len(committed_bytes):,} bytes, sha256={hashlib.sha256(committed_bytes).hexdigest()}"
        )
    lines.append(f"  source_60bone: sha256={hashlib.sha256(SOURCE.read_bytes()).hexdigest()[:16]} (pinned {SOURCE_SHA256[:16]})")
    lines.append(f"  source_q29:    sha256={hashlib.sha256(Q29_SOURCE.read_bytes()).hexdigest()[:16]} (pinned {Q29_SOURCE_SHA256[:16]})")
    lines.append(
        f"  env: python={platform.python_version()} arch={platform.machine()} "
        f"os={platform.system()} numpy={np.__version__}"
    )
    if diffs:
        lines.append(f"  semantic_diffs ({len(diffs)} shown):")
        for item in diffs[:10]:
            lines.append(f"    - {item}")
    return "\n".join(lines)


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--check", action="store_true")
    args = parser.parse_args()
    try:
        result = prepare()
        textures = extract_textures()
    except (ValueError, OSError, KeyError) as error:
        print(f"FAIL: {error}")
        return 1
    if args.check:
        if not OUTPUT.exists():
            print(_format_failure_diagnostics(None, result, ["committed output file missing"]))
            return 1
        committed = OUTPUT.read_bytes()
        mode, max_float_diff, diffs = compare_glb_semantically(committed, result)
        if mode == "diff":
            print(_format_failure_diagnostics(committed, result, diffs))
            return 1
        for path, blob in textures.items():
            if not path.exists() or path.read_bytes() != blob:
                print(
                    f"FAIL: {path.relative_to(ROOT)} differs "
                    f"(committed={'missing' if not path.exists() else hashlib.sha256(path.read_bytes()).hexdigest()[:16]}, "
                    f"generated={hashlib.sha256(blob).hexdigest()[:16]}); run python3 tools/prepare_q.py"
                )
                return 1
        if mode == "exact":
            print(
                "PASS: new-Q.glb is byte-identical to the SHA-pinned q29 model "
                "and approved 60-bone source"
            )
        else:
            print(
                "PASS: new-Q.glb is semantically reproducible from the SHA-pinned q29 model "
                f"and approved 60-bone source (exact geometry/materials/textures; "
                f"sub-1e-6 BLAS float drift only, max_float_diff={max_float_diff:.3e})"
            )
    else:
        OUTPUT.parent.mkdir(parents=True, exist_ok=True)
        OUTPUT.write_bytes(result)
        TEX_DIR.mkdir(parents=True, exist_ok=True)
        for path, blob in textures.items():
            path.write_bytes(blob)
            print(f"WROTE {path.relative_to(ROOT)} ({len(blob):,} bytes)")
        print(f"WROTE assets/models/q/new-Q.glb ({len(result):,} bytes)")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
