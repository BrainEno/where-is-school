#!/usr/bin/env python3
# SYNC NOTE: canonical copies in where-is-school/tools/prepare_q_new.py and Production/Tools/prepare_q_asset.py - keep byte-identical.
"""Q 资产准备与校验工具（第二阶段固化流程，可重复执行）。

用法示例：
  python prepare_q_asset.py --glb path/to/q_rigged.glb --fbx path/to/q_rigged.fbx \
      --blend path/to/q_rigged.blend --source-name classmate_q_final.glb \
      --variant original --output q_manifest.json
  python prepare_q_asset.py --glb ... --output q_manifest.json --check

校验内容：GLB 可解析、预期骨骼齐全、动画列表、Blend Shape 列表、皮肤关节数、
图片尺寸（PNG IHDR）、文件大小与 SHA-256。校验失败以退出码 2 返回并打印原因。
--check 模式：把当前文件与已存在 Manifest 的哈希/计数比对，漂移即失败。
不内嵌任何机器绝对路径；所有路径由命令行参数传入。
"""
from __future__ import annotations
import argparse, hashlib, json, struct, sys
from pathlib import Path

EXPECTED_BONES = ["Root","Pelvis","Spine","Spine_01","Spine_02","Chest",
    "Clavicle_L","UpperArm_L","Forearm_L","Hand_L","Fingers_L",
    "Clavicle_R","UpperArm_R","Forearm_R","Hand_R","Fingers_R",
    "Neck","Head","Eye_L","Eye_R","Jaw",
    "Thigh_L","Shin_L","Foot_L","Toe_L","Thigh_R","Shin_R","Foot_R","Toe_R"]
EXPECTED_BLENDSHAPES = ["Blink_L","Blink_R","Brow_Raise","Mouth_Open"]
MAPPING_VERSION = "q29-v1"

def sha256(p: Path) -> str:
    h = hashlib.sha256()
    with open(p, "rb") as f:
        for chunk in iter(lambda: f.read(1 << 20), b""):
            h.update(chunk)
    return h.hexdigest()

def parse_glb(data: bytes):
    if len(data) < 12 or data[:4] != b"glTF":
        raise ValueError("not a GLB (bad magic)")
    version, total = struct.unpack_from("<II", data, 4)
    if version != 2:
        raise ValueError(f"GLB version {version} unsupported (expected 2)")
    off = 12; js = None; binchunk = None
    while off < len(data):
        clen, ctype = struct.unpack_from("<I4s", data, off)
        payload = data[off+8:off+8+clen]
        if ctype == b"JSON": js = json.loads(payload.decode("utf-8"))
        elif ctype == b"BIN\x00": binchunk = payload
        off += 8 + clen
    if js is None: raise ValueError("GLB has no JSON chunk")
    return js, binchunk or b""

def png_size(buf: bytes):
    if buf[:8] == b"\x89PNG\r\n\x1a\n" and len(buf) >= 24:
        return list(struct.unpack(">II", buf[16:24]))
    return None

def webp_size(buf: bytes):
    """(width, height) from a WebP bitstream, or None if the layout is not recognised.

    Covers the three encodings: extended (VP8X), lossy (VP8 ) and lossless (VP8L).
    Returns None for anything else instead of guessing.
    """
    if len(buf) < 21 or buf[:4] != b"RIFF" or buf[8:12] != b"WEBP":
        return None
    fourcc = buf[12:16]
    if fourcc == b"VP8X":
        if len(buf) < 30:
            return None
        w = int.from_bytes(buf[24:27], "little") + 1
        h = int.from_bytes(buf[27:30], "little") + 1
        return [w, h]
    if fourcc == b"VP8 ":
        # frame tag (3) + magic (3) + width (2, low 14 bits) + height (2)
        if len(buf) < 30 or buf[23:26] != b"\x9d\x01\x2a":
            return None
        w = struct.unpack_from("<H", buf, 26)[0] & 0x3FFF
        h = struct.unpack_from("<H", buf, 28)[0] & 0x3FFF
        return [w, h] if w > 0 and h > 0 else None
    if fourcc == b"VP8L":
        if len(buf) < 25 or buf[20] != 0x2F:
            return None
        packed = struct.unpack_from("<I", buf, 21)[0]
        return [(packed & 0x3FFF) + 1, ((packed >> 14) & 0x3FFF) + 1]
    return None

def image_info(buf: bytes, mime):
    """(format, size_or_None, status) for one embedded image buffer."""
    if buf[:8] == b"\x89PNG\r\n\x1a\n":
        size = png_size(buf)
        return ("png", size, "ok" if size else "unrecognized_png")
    if buf[:4] == b"RIFF" and buf[8:12] == b"WEBP":
        size = webp_size(buf)
        return ("webp", size, "ok" if size else "unsupported_webp_layout")
    if mime == "image/webp":
        return ("webp", None, "unsupported_webp_layout")
    return ("unknown", None, "unrecognized_format")

def inspect(args) -> dict:
    glb = Path(args.glb)
    errors = []
    if not glb.is_file():
        return {"ok": False, "errors": [f"GLB not found: {glb}"]}
    data = glb.read_bytes()
    try:
        doc, binary = parse_glb(data)
    except Exception as e:
        return {"ok": False, "errors": [f"GLB parse failed: {e}"]}
    skins = doc.get("skins", [])
    joint_names = []
    if skins:
        joint_names = [doc["nodes"][j].get("name") for j in skins[0]["joints"]]
    missing = [b for b in EXPECTED_BONES if b not in joint_names]
    if missing: errors.append(f"missing bones: {missing}")
    if len(joint_names) != len(EXPECTED_BONES):
        errors.append(f"joint count {len(joint_names)} != expected {len(EXPECTED_BONES)}")
    anims = [a.get("name") for a in doc.get("animations", [])]
    meshes = doc.get("meshes", [])
    targets = []
    tri_count = 0; pos_count = 0
    for m in meshes:
        if m.get("extras", {}).get("targetNames"):
            targets = list(m["extras"]["targetNames"])
        for p in m["primitives"]:
            pos = doc["accessors"][p["attributes"]["POSITION"]]
            pos_count += pos["count"]
            if "indices" in p:
                tri_count += doc["accessors"][p["indices"]]["count"] // 3
    miss_bs = [b for b in EXPECTED_BLENDSHAPES if b not in targets]
    if miss_bs: errors.append(f"missing blend shapes: {miss_bs}")
    # weights channels must target morphs
    has_weights_anim = any(
        ch["target"]["path"] == "weights"
        for a in doc.get("animations", []) for ch in a["channels"])
    if not has_weights_anim: errors.append("no morph-weight animation channels")
    # every bone animation channel target must exist in skeleton (except mesh weights)
    joint_set = set(joint_names)
    bad_targets = set()
    for a in doc.get("animations", []):
        for ch in a["channels"]:
            if ch["target"]["path"] == "weights": continue
            nm = doc["nodes"][ch["target"]["node"]].get("name")
            if nm not in joint_set and nm not in ("Q_Armature",):
                bad_targets.add(nm)
    if bad_targets: errors.append(f"animation targets outside skeleton: {sorted(bad_targets)}")
    textures = []
    for im in doc.get("images", []):
        fmt, size, status, nbytes = "unknown", None, "unrecognized_format", None
        if "bufferView" in im:
            bv = doc["bufferViews"][im["bufferView"]]
            start = bv.get("byteOffset", 0)
            nbytes = bv["byteLength"]
            fmt, size, status = image_info(binary[start:start+nbytes], im.get("mimeType"))
        textures.append({"mime": im.get("mimeType"), "format": fmt, "size": size,
                         "size_status": status, "bytes": nbytes})
    files = {"glb": {"path": str(glb), "bytes": glb.stat().st_size, "sha256": sha256(glb)}}
    if args.fbx:
        p = Path(args.fbx)
        files["fbx"] = {"path": str(p), "bytes": p.stat().st_size if p.is_file() else None,
                        "sha256": sha256(p) if p.is_file() else None}
        if not p.is_file(): errors.append(f"FBX not found: {p}")
    if args.blend:
        p = Path(args.blend)
        files["blend"] = {"path": str(p), "bytes": p.stat().st_size if p.is_file() else None,
                          "sha256": sha256(p) if p.is_file() else None}
        if not p.is_file(): errors.append(f"blend not found: {p}")
    return {
        "ok": not errors, "errors": errors,
        "asset": args.asset, "variant": args.variant, "source_name": args.source_name,
        "mapping_version": MAPPING_VERSION,
        "files": files,
        "bones": {"count": len(joint_names), "names": joint_names},
        "animations": anims,
        "blend_shapes": targets,
        "mesh": {"position_accessor_count": pos_count, "triangles": tri_count,
                 "meshes": len(meshes), "materials": len(doc.get("materials", []))},
        "textures": textures,
        "tool": {"name": "prepare_q_asset.py", "python": sys.version.split()[0]},
    }

def main() -> int:
    ap = argparse.ArgumentParser(description=__doc__)
    ap.add_argument("--glb", required=True)
    ap.add_argument("--fbx"); ap.add_argument("--blend")
    ap.add_argument("--source-name", default="classmate_q_final.glb")
    ap.add_argument("--asset", default="classmate_q")
    ap.add_argument("--variant", default="original")
    ap.add_argument("--output", required=True)
    ap.add_argument("--check", action="store_true", help="verify current files against existing manifest")
    args = ap.parse_args()
    result = inspect(args)
    out = Path(args.output)
    if args.check:
        if not out.is_file():
            print(f"FAIL: manifest not found: {out}"); return 2
        old = json.loads(out.read_text(encoding="utf-8"))
        problems = []
        for key in ("glb", "fbx", "blend"):
            if key in old.get("files", {}):
                cur = result["files"].get(key, {})
                if cur.get("sha256") != old["files"][key].get("sha256"):
                    problems.append(f"{key} sha256 drift")
        if result["bones"]["names"] != old.get("bones", {}).get("names"):
            problems.append("bone list drift")
        if result["animations"] != old.get("animations"):
            problems.append("animation list drift")
        if problems:
            print("FAIL:", "; ".join(problems)); return 2
        print(f"PASS: {out} matches current assets (variant={result['variant']})")
        return 0 if result["ok"] else 2
    out.parent.mkdir(parents=True, exist_ok=True)
    out.write_text(json.dumps(result, ensure_ascii=False, indent=1), encoding="utf-8")
    if not result["ok"]:
        print("FAIL:", "; ".join(result["errors"]))
        print(f"report written (failed): {out}")
        return 2
    print(f"PASS: {result['asset']} variant={result['variant']} bones={result['bones']['count']} "
          f"anims={len(result['animations'])} blendshapes={result['blend_shapes']} -> {out}")
    return 0

if __name__ == "__main__":
    raise SystemExit(main())
