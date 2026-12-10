"""Split the Q source GLB into small, lossless GLTF primitives and external buffers.

The output keeps the original skin, animation samplers, texture payloads and sparse
morph data. Triangle order is retained within each deterministic chunk.
"""
import argparse
import json
import struct
import pathlib
import math
import hashlib
import copy

parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument("source", type=pathlib.Path, help="Source Q GLB (e.g. scenes/dev/q_new_test/q_new.glb)")
parser.add_argument("output_dir", type=pathlib.Path, help="Directory for q_new.gltf and q_new_XX.bin")
parser.add_argument("--chunks", type=int, default=4, help="Number of triangle chunks (default: 4)")
parser.add_argument("--max-bin-bytes", type=int, default=1_850_000,
                    help="Maximum external buffer size; keep below repository file cap")
args = parser.parse_args()
SOURCE = args.source
OUT = args.output_dir
MAX_BIN = args.max_bin_bytes
CHUNKS = args.chunks
if CHUNKS < 1 or MAX_BIN < 1024:
    parser.error("--chunks must be positive and --max-bin-bytes must be at least 1024")
if not SOURCE.is_file():
    parser.error(f"source GLB does not exist: {SOURCE}")

data = SOURCE.read_bytes()
off = 12
doc = None
binary = b""
while off < len(data):
    length, kind = struct.unpack_from("<I4s", data, off)
    off += 8
    payload = data[off:off + length]
    off += length
    if kind == b"JSON":
        doc = json.loads(payload.decode("utf-8").rstrip(" \t\r\n\0"))
    elif kind == b"BIN\0":
        binary = payload
assert doc is not None and len(doc["buffers"]) == 1
assert len(doc["meshes"]) == 1 and len(doc["meshes"][0]["primitives"]) == 1
primitive = doc["meshes"][0]["primitives"][0]
attrs = primitive["attributes"]
assert set(attrs) == {"POSITION", "NORMAL", "TEXCOORD_0", "JOINTS_0", "WEIGHTS_0"}
assert len(primitive["targets"]) == 4

def view_bytes(view_index):
    v = doc["bufferViews"][view_index]
    start = v.get("byteOffset", 0)
    return binary[start:start + v["byteLength"]]

def accessor_raw(accessor_index):
    a = doc["accessors"][accessor_index]
    v = doc["bufferViews"][a["bufferView"]]
    assert "byteStride" not in v, (accessor_index, v)
    size = {"SCALAR":1,"VEC2":2,"VEC3":3,"VEC4":4,"MAT4":16}[a["type"]]
    csize = {5121:1,5123:2,5125:4,5126:4}[a["componentType"]]
    stride = size*csize
    raw = view_bytes(a["bufferView"])
    start = a.get("byteOffset", 0)
    return [raw[start+i*stride:start+(i+1)*stride] for i in range(a["count"])]

def add_payload(payload, target=None):
    payloads.append((payload, target))
    return len(payloads) - 1

# The base geometry uses one accessor per vertex attribute and a uint32 triangle index list.
vertex_count = doc["accessors"][attrs["POSITION"]]["count"]
index_accessor = doc["accessors"][primitive["indices"]]
assert index_accessor["componentType"] == 5125 and index_accessor["type"] == "SCALAR"
indices_raw = accessor_raw(primitive["indices"])
indices = [struct.unpack("<I", x)[0] for x in indices_raw]
assert len(indices) % 3 == 0
triangles = len(indices)//3
attribute_records = {}
for semantic, accessor_index in attrs.items():
    a = doc["accessors"][accessor_index]
    assert a["count"] == vertex_count and "sparse" not in a
    attribute_records[semantic] = (a, accessor_raw(accessor_index))
assert max(indices) < vertex_count

# Decode the four sparse morph targets once. Each target has only a small set of moved vertices.
morph_records = []
for target in primitive["targets"]:
    a = doc["accessors"][target["POSITION"]]
    sparse = a["sparse"]
    count = sparse["count"]
    idx_view = sparse["indices"]["bufferView"]
    val_view = sparse["values"]["bufferView"]
    idx_raw = view_bytes(idx_view)
    val_raw = view_bytes(val_view)
    idx_type = sparse["indices"]["componentType"]
    fmt = {5121:"B",5123:"H",5125:"I"}[idx_type]
    csize = struct.calcsize("<"+fmt)
    indices_sparse = [struct.unpack_from("<"+fmt, idx_raw, i*csize)[0] for i in range(count)]
    values_sparse = [val_raw[i*12:(i+1)*12] for i in range(count)]
    assert len(indices_sparse) == len(values_sparse)
    morph_records.append((a, list(zip(indices_sparse, values_sparse))))

# New views are built from compact per-chunk accessors; old image and animation views are retained.
payloads = []
new_accessors = []
new_primitives = []
triangles_per_chunk = math.ceil(triangles / CHUNKS)

for chunk in range(CHUNKS):
    first = chunk * triangles_per_chunk
    last = min(triangles, first + triangles_per_chunk)
    if first >= last:
        continue
    tri_indices = indices[first*3:last*3]
    local_vertices = sorted(set(tri_indices))
    local_index = {old:i for i,old in enumerate(local_vertices)}
    local_indices = [local_index[i] for i in tri_indices]
    new_primitive = {"attributes": {}, "material": primitive["material"], "targets": []}
    if "mode" in primitive:
        new_primitive["mode"] = primitive["mode"]

    # Copy each original attribute without changing its component encoding or vertex order.
    for semantic, (old_accessor, records) in attribute_records.items():
        raw = b"".join(records[i] for i in local_vertices)
        vi = add_payload(raw)
        ai = len(new_accessors)
        new_accessors.append({
            "bufferView": vi,
            "componentType": old_accessor["componentType"],
            "count": len(local_vertices),
            "type": old_accessor["type"],
            **({"normalized": True} if old_accessor.get("normalized") else {}),
        })
        if semantic == "POSITION":
            xyz = [struct.unpack("<3f", records[i]) for i in local_vertices]
            new_accessors[-1]["min"] = [min(v[k] for v in xyz) for k in range(3)]
            new_accessors[-1]["max"] = [max(v[k] for v in xyz) for k in range(3)]
        new_primitive["attributes"][semantic] = ai

    # New local index accessor.
    idx_payload = struct.pack("<"+"I"*len(local_indices), *local_indices)
    idx_view = add_payload(idx_payload, 34963)
    idx_accessor = len(new_accessors)
    new_accessors.append({"bufferView": idx_view, "componentType": 5125,
                          "count": len(local_indices), "type": "SCALAR",
                          "min": [min(local_indices)], "max": [max(local_indices)]})
    new_primitive["indices"] = idx_accessor

    # Rebuild each morph target as a sparse accessor whose indices are local to this chunk.
    for old_accessor, sparse_pairs in morph_records:
        selected = [(local_index[old_i], value) for old_i, value in sparse_pairs if old_i in local_index]
        selected.sort(key=lambda item: item[0])
        sparse_count = len(selected)
        idx_bytes = struct.pack("<"+"I"*sparse_count, *(item[0] for item in selected)) if sparse_count else b""
        val_bytes = b"".join(item[1] for item in selected)
        sparse_idx_view = add_payload(idx_bytes)
        sparse_val_view = add_payload(val_bytes)
        ai = len(new_accessors)
        new_accessors.append({
            "componentType": old_accessor["componentType"],
            "count": len(local_vertices),
            "type": old_accessor["type"],
            "sparse": {
                "count": sparse_count,
                "indices": {"bufferView": sparse_idx_view, "componentType": 5125},
                "values": {"bufferView": sparse_val_view},
            },
        })
        new_primitive["targets"].append({"POSITION": ai})

    new_primitives.append(new_primitive)
    print("CHUNK", chunk, "triangles", last-first, "vertices", len(local_vertices),
          "indices", len(local_indices), "morph_sparse", [sum(1 for i,_ in m[1] if i in local_index) for m in morph_records])

# Preserve original accessors after the ten geometry accessors; remap their bufferView indices.
assert len(doc["accessors"]) >= 10
old_accessor_offset = len(new_accessors)
old_view_offset = len(payloads)
old_accessors = copy.deepcopy(doc["accessors"][10:])
for a in old_accessors:
    if "bufferView" in a:
        a["bufferView"] = old_view_offset + (a["bufferView"] - 6)
    if "sparse" in a:
        for key in ("indices", "values"):
            if "bufferView" in a["sparse"][key]:
                a["sparse"][key]["bufferView"] = old_view_offset + (a["sparse"][key]["bufferView"] - 6)
doc["accessors"] = new_accessors + old_accessors

# Preserve original views 6+ (images, sparse animation data, inverse bind matrices, animation samples).
old_views = copy.deepcopy(doc["bufferViews"][6:])
for v in old_views:
    if v.get("buffer", 0) != 0:
        raise ValueError("unexpected non-zero original buffer index")
doc["bufferViews"] = [{"buffer": 0, "byteOffset": 0, "byteLength": len(payload), **({"target": target} if target is not None else {})} for payload, target in payloads] + old_views
for image in doc.get("images", []):
    if "bufferView" in image:
        image["bufferView"] = old_view_offset + (image["bufferView"] - 6)
for skin in doc.get("skins", []):
    if "inverseBindMatrices" in skin:
        skin["inverseBindMatrices"] = old_accessor_offset + (skin["inverseBindMatrices"] - 10)
for animation in doc.get("animations", []):
    for sampler in animation.get("samplers", []):
        sampler["input"] = old_accessor_offset + (sampler["input"] - 10)
        sampler["output"] = old_accessor_offset + (sampler["output"] - 10)

doc["meshes"][0]["primitives"] = new_primitives

# Pack every individual bufferView into external buffers, each safely below the repository's 2 MiB cap.
all_payloads = [p for p,_ in payloads]
for old_index, old_view in enumerate(old_views, start=6):
    v = doc["bufferViews"][old_view_offset + old_index - 6]
    start = v.get("byteOffset", 0)
    all_payloads.append(binary[start:start + v["byteLength"]])
assert len(all_payloads) == len(doc["bufferViews"])

bins = []
bin_payloads = []
current = bytearray()
for i, payload in enumerate(all_payloads):
    if len(payload) > MAX_BIN:
        raise ValueError(f"bufferView {i} exceeds per-file limit: {len(payload)}")
    pad = (-len(current)) % 4
    if len(current) + pad + len(payload) > MAX_BIN:
        bins.append(bytes(current))
        current = bytearray()
        pad = 0
    if pad:
        current.extend(b"\0"*pad)
    v = doc["bufferViews"][i]
    v["buffer"] = len(bins)
    v["byteOffset"] = len(current)
    v["byteLength"] = len(payload)
    current.extend(payload)
if current:
    bins.append(bytes(current))
doc["buffers"] = [{"byteLength": len(b), "uri": f"q_new_{i:02d}.bin"} for i,b in enumerate(bins)]

OUT.mkdir(parents=True, exist_ok=True)
OUT.mkdir(parents=True, exist_ok=True)
for old in OUT.glob("q_new_*.bin"):
    if old.is_file():
        old.unlink()
gltf_old = OUT / "q_new.gltf"
if gltf_old.exists():
    gltf_old.unlink()
for i,b in enumerate(bins):
    p=OUT/f"q_new_{i:02d}.bin"
    p.write_bytes(b)
    print("BIN",p.name,len(b),hashlib.sha256(b).hexdigest())
gltf_path=OUT/"q_new.gltf"
gltf_path.write_text(json.dumps(doc,separators=(",",":"),ensure_ascii=False),encoding="utf-8")
total_bytes = sum(p.stat().st_size for p in OUT.iterdir() if p.is_file())
assert all(len(blob) <= MAX_BIN for blob in bins)
print("GLTF", gltf_path.stat().st_size, "BINS", len(bins), "TOTAL", total_bytes)
print("SOURCE_SHA256", hashlib.sha256(data).hexdigest())
