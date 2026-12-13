#!/usr/bin/env python3
"""Q wardrobe fix layer — authoring side (runs once; outputs are committed).

Rebuilds the hoodie garment (Q_Hoodie[0]/Q_Hoodie[1]) as a clean two-panel-plus-sleeves
shell fitted to the body surface, adds shell thickness, cuff/collar/waistband ribs,
fabric UVs + a deterministic fabric texture, smooths garment weights onto a shared
bone-distance field, and flips the winding of normal-opposed triangles on Q_Head.

The recorded layer (`garment_layers.json.gz`) and the texture (`hoodie_fabric.png`)
are the committed outputs; `tools/q_garment.py` installs them byte-deterministically
inside `tools/prepare_q.py`. This generator needs numpy; the install side is stdlib.

    python3 art/character_models/q/garment_authoring.py
"""
from __future__ import annotations

import base64
import gzip
import hashlib
import json
import math
import struct
import sys
from pathlib import Path

import numpy as np

ROOT = Path(__file__).resolve().parents[3]
sys.path.insert(0, str(ROOT / "tools"))

ART = ROOT / "art/character_models/q"
LAYER_OUT = ART / "garment_layers.json.gz"
TEXTURE_OUT = ART / "hoodie_fabric.png"

# ---------------------------------------------------------------------------
# GLB reading (layer input = prepare_base + sculpt = what tools/q_garment.py sees)
# ---------------------------------------------------------------------------

def load_layer_input():
    import prepare_q as q
    import character_sculpt
    data = q.prepare_base((ROOT / "art/character_models/q/new-Q_source.glb").read_bytes())
    data = character_sculpt.apply(data, "q")
    doc, binary = q.decode(data)
    return q, doc, binary


def read_acc(doc, binary, idx):
    acc = doc["accessors"][idx]
    if "bufferView" not in acc:
        return np.zeros((0, {"SCALAR": 1, "VEC2": 2, "VEC3": 3, "VEC4": 4, "MAT4": 16}[acc["type"]]))
    view = doc["bufferViews"][acc["bufferView"]]
    width = {"SCALAR": 1, "VEC2": 2, "VEC3": 3, "VEC4": 4, "MAT4": 16}[acc["type"]]
    code = {5120: "b", 5121: "B", 5122: "h", 5123: "H", 5125: "I", 5126: "f"}[acc["componentType"]]
    dtype = np.dtype("<" + {"b": "i1", "B": "u1", "h": "i2", "H": "u2", "I": "u4", "f": "f4"}[code])
    stride = view.get("byteStride") or width * dtype.itemsize
    start = view.get("byteOffset", 0) + acc.get("byteOffset", 0)
    out = np.zeros((acc["count"], width), dtype=np.float64)
    for i in range(acc["count"]):
        out[i] = struct.unpack_from("<" + code * width, binary, start + i * stride)
    return out


def prim_of(doc, mesh_name, surface=0):
    mesh = next(m for m in doc["meshes"] if m["name"] == mesh_name)
    return mesh["primitives"][surface]


def prim_arrays(doc, binary, mesh_name, surface=0):
    prim = prim_of(doc, mesh_name, surface)
    pos = read_acc(doc, binary, prim["attributes"]["POSITION"])[:, :3]
    nrm = read_acc(doc, binary, prim["attributes"]["NORMAL"])[:, :3] if "NORMAL" in prim["attributes"] else None
    idx = read_acc(doc, binary, prim["indices"])[:, 0].astype(np.int64)
    js = (read_acc(doc, binary, prim["attributes"]["JOINTS_0"])[:, :4].astype(np.int64)
          if "JOINTS_0" in prim["attributes"] else None)
    ws = read_acc(doc, binary, prim["attributes"]["WEIGHTS_0"])[:, :4] if "WEIGHTS_0" in prim["attributes"] else None
    return dict(pos=pos, nrm=nrm, idx=idx, js=js, ws=ws)


# ---------------------------------------------------------------------------
# Skeleton: rest world transforms and bone segments for the weight field
# ---------------------------------------------------------------------------

def quat_mat(q):
    x, y, z, w = q / np.linalg.norm(q)
    return np.array([
        [1 - 2 * (y * y + z * z), 2 * (x * y - z * w), 2 * (x * z + y * w)],
        [2 * (x * y + z * w), 1 - 2 * (x * x + z * z), 2 * (y * z - x * w)],
        [2 * (x * z - y * w), 2 * (y * z + x * w), 1 - 2 * (x * x + y * y)]])


def rest_world(doc):
    nodes = doc["nodes"]
    parent = {i: None for i in range(len(nodes))}
    children = {}
    for i, n in enumerate(nodes):
        for c in n.get("children", []):
            parent[c] = i
            children.setdefault(i, []).append(c)
    G = {}

    def rec(i, acc):
        n = nodes[i]
        t = n.get("translation", [0, 0, 0])
        r = n.get("rotation", [0, 0, 0, 1])
        s = n.get("scale", [1, 1, 1])
        M = np.eye(4)
        M[:3, :3] = quat_mat(np.array(r, float)) @ np.diag(s)
        M[:3, 3] = t
        M = acc @ M
        G[i] = M
        for c in children.get(i, []):
            rec(c, M)

    for i in range(len(nodes)):
        if parent[i] is None:
            rec(i, np.eye(4))
    return G, parent, children


FIELD_BONES = ["Pelvis", "Spine", "Spine_01", "Spine_02", "Chest", "Neck", "Head",
               "Clavicle_L", "UpperArm_L", "Forearm_L", "Hand_L",
               "Clavicle_R", "UpperArm_R", "Forearm_R", "Hand_R", "Thigh_L", "Thigh_R"]


def bone_segments(doc):
    G, parent, children = rest_world(doc)
    nodes = doc["nodes"]
    by_name = {n.get("name"): i for i, n in enumerate(nodes)}
    joints = doc["skins"][0]["joints"]
    jnames = [nodes[j].get("name") for j in joints]
    heads = {name: G[by_name[name]][:3, 3] for name in FIELD_BONES}
    tails = {}
    for name in FIELD_BONES:
        i = by_name[name]
        kids = [c for c in children.get(i, [])
                if nodes[c].get("name") in heads]
        if kids:
            tails[name] = np.mean([G[c][:3, 3] for c in kids], axis=0)
        else:
            parent_i = parent[i]
            back = heads[name] - G[parent_i][:3, 3] if parent_i is not None else np.array([0.0, 1.0, 0.0])
            length = np.linalg.norm(back) or 1.0
            tails[name] = heads[name] + 0.07 * back / length
    return [(name, heads[name], tails[name]) for name in FIELD_BONES], jnames


def field_weights(points, segments, jnames, sigma=0.095, top=4):
    """Smooth distance-falloff weights shared by garment and skin (lockstep)."""
    names = [s[0] for s in segments]
    out_j = np.zeros((len(points), 4), dtype=np.uint8)
    out_w = np.zeros((len(points), 4))
    for pi, p in enumerate(points):
        dists = []
        for name, a, b in segments:
            ab = b - a
            t = np.clip(np.dot(p - a, ab) / max(np.dot(ab, ab), 1e-12), 0.0, 1.0)
            d = np.linalg.norm(p - (a + t * ab))
            dists.append((d, name))
        dists.sort()
        chosen = dists[:top]
        raw = np.array([math.exp(-(d / sigma) ** 2) for d, _ in chosen])
        if raw.sum() <= 1e-9:
            raw = np.ones(len(chosen))
        raw = raw / raw.sum()
        for k, ((d, name), w) in enumerate(zip(chosen, raw)):
            out_j[pi, k] = jnames.index(name)
            out_w[pi, k] = w
    return out_j, out_w


def smooth_weights(faces, out_j, out_w, iterations=2, mix=0.32):
    """Average weights across the mesh graph (stable, keeps 4 influences)."""
    n = len(out_w)
    adj = [[] for _ in range(n)]
    for t in range(0, len(faces), 3):
        a, b, c = faces[t], faces[t + 1], faces[t + 2]
        adj[a] += [b, c]
        adj[b] += [a, c]
        adj[c] += [a, b]
    dense = {}
    for it in range(iterations):
        new_w = out_w.copy()
        new_j = out_j.copy()
        for i in range(n):
            if not adj[i]:
                continue
            acc = {}
            for k in range(4):
                if out_w[i, k] > 0:
                    acc[int(out_j[i, k])] = acc.get(int(out_j[i, k]), 0.0) + (1 - mix) * out_w[i, k]
            for nb in set(adj[i]):
                for k in range(4):
                    if out_w[nb, k] > 0:
                        key = int(out_j[nb, k])
                        acc[key] = acc.get(key, 0.0) + mix * out_w[nb, k] / max(len(set(adj[i])), 1)
            top = sorted(acc.items(), key=lambda kv: -kv[1])[:4]
            total = sum(v for _, v in top) or 1.0
            for k, (key, val) in enumerate(top):
                new_j[i, k] = key
                new_w[i, k] = val / total
        out_w, out_j = new_w, new_j
    return out_j, out_w


# ---------------------------------------------------------------------------
# Geometry helpers
# ---------------------------------------------------------------------------

def ray_first_hits(origins, dirs, tris, want_second=False):
    """Möller–Trumbore first (and optionally second) hit distances along each ray."""
    v0, v1, v2 = tris[:, 0], tris[:, 1], tris[:, 2]
    e1, e2 = v1 - v0, v2 - v0
    out_first = np.full(len(origins), np.inf)
    out_second = np.full(len(origins), np.inf)
    for i in range(len(origins)):
        o, d = origins[i], dirs[i]
        p = np.cross(d, e2)
        det = (e1 * p).sum(1)
        ok = np.abs(det) > 1e-12
        inv = np.zeros_like(det)
        inv[ok] = 1.0 / det[ok]
        tv = o - v0
        u = (tv * p).sum(1) * inv
        q = np.cross(tv, e1)
        v = (d * q).sum(1) * inv
        t = (e2 * q).sum(1) * inv
        hit = ok & (u >= -1e-9) & (v >= -1e-9) & (u + v <= 1 + 1e-9) & (t > 1e-6)
        if hit.any():
            ts = np.sort(t[hit])
            out_first[i] = ts[0]
            if want_second and len(ts) > 1:
                out_second[i] = ts[1]
    return out_first, out_second


def face_normals(pos, idx):
    tris = pos[idx].reshape(-1, 3, 3)
    n = np.cross(tris[:, 1] - tris[:, 0], tris[:, 2] - tris[:, 0])
    ln = np.linalg.norm(n, axis=1)
    ln[ln == 0] = 1.0
    return n / ln[:, None]


def vertex_normals(pos, idx):
    n = np.zeros_like(pos)
    fn = face_normals(pos, idx)
    tris = idx.reshape(-1, 3)
    for k in range(3):
        np.add.at(n, tris[:, k], fn)
    ln = np.linalg.norm(n, axis=1)
    ln[ln == 0] = 1.0
    return n / ln[:, None]


def ring_faces(rings, segs, flip=False):
    """Triangle strip between consecutive closed rings (each `segs` verts)."""
    faces = []
    for r in range(len(rings) - 1):
        a0, b0 = rings[r] * segs, rings[r + 1] * segs
        for j in range(segs):
            j2 = (j + 1) % segs
            quad = (a0 + j, a0 + j2, b0 + j2, b0 + j)
            if flip:
                quad = quad[::-1]
            faces.append((quad[0], quad[1], quad[2]))
            faces.append((quad[0], quad[2], quad[3]))
    return np.array(faces, dtype=np.int64).reshape(-1)


# ---------------------------------------------------------------------------
# Garment construction
# ---------------------------------------------------------------------------

SEG = 28            # torso ring segments
SSEG = 16           # sleeve ring segments
THICK = 0.007       # shell thickness (m)
CUFF_T = 0.030      # cuff rib band length (m)

TORSO_Y = [0.960, 1.020, 1.080, 1.140, 1.200, 1.255, 1.282, 1.305, 1.330, 1.350,
           1.368, 1.385, 1.402, 1.415, 1.428, 1.440, 1.451, 1.462, 1.470, 1.478]
NECK_RIM_Y = 1.478
HEM_RIM_Y = 0.960


def smoothstep(a, b, x):
    t = np.clip((x - a) / (b - a), 0.0, 1.0)
    return t * t * (3 - 2 * t)


def build_torso(skin_tris, old_tris):
    """Closed-around-neck rings fitted to max(old shell, skin+clearance, armpit spanner)."""
    rings = []
    report = []
    radius_cache = {}
    for y in TORSO_Y:
        cap = smoothstep(1.33, 1.42, y) * (1.0 - smoothstep(1.455, 1.478, y))
        clearance = 0.008 + 0.006 * cap
        ring = []
        for j in range(SEG):
            theta = 2 * math.pi * j / SEG
            d = np.array([math.cos(theta), 0.0, math.sin(theta)])
            o = np.array([0.0, y, 0.0])
            r_skin, r_second = ray_first_hits(o[None, :], d[None, :], skin_tris, want_second=True)
            r_old, _ = ray_first_hits(o[None, :], d[None, :], old_tris)
            r1 = r_skin[0] + clearance if np.isfinite(r_skin[0]) else 0.30
            r2 = r_old[0] + 0.002 if np.isfinite(r_old[0]) else 0.0
            r3 = 0.0
            # armpit spanner: ray leaves torso and re-enters the arm within 8cm
            if np.isfinite(r_second[0]) and r_second[0] - r_skin[0] < 0.08 and y < 1.36:
                r3 = r_second[0] + 0.015
            r = min(max(r1, r2, r3), 0.42)
            radius_cache[(y, j)] = r
            # droop the arm sector slightly so panel/sleeve crossings are transversal
            arm = max(0.0, math.cos(theta)) ** 2
            yy = y - 0.006 * arm * (1.0 if y < 1.42 else 0.0)
            ring.append((r * math.cos(theta), yy, r * math.sin(theta)))
        for j in range(SEG):
            mirror = (SEG // 2 - j) % SEG
            r = max(radius_cache[(y, j)], radius_cache[(y, mirror)])
            ring[j] = (r * math.cos(2 * math.pi * j / SEG),
                       ring[j][1],
                       r * math.sin(2 * math.pi * j / SEG))
        rings.append(ring)
        report.append((y, min(p[0] for p in ring), max(p[0] for p in ring)))
    return np.array(rings), report


def polyline_point(points, dist):
    segs = np.diff(points, axis=0)
    lengths = np.linalg.norm(segs, axis=1)
    total = lengths.sum()
    dist = min(max(dist, 0.0), total - 1e-6)
    walked = 0.0
    for i, L in enumerate(lengths):
        if dist <= walked + L or i == len(lengths) - 1:
            t = (dist - walked) / max(L, 1e-12)
            t = min(max(t, 0.0), 1.0)
            direction = segs[i] / max(L, 1e-12)
            return points[i] + t * segs[i], direction
        walked += L
    return points[-1], segs[-1] / (lengths[-1] or 1.0)


def build_sleeve(side, skin_tris, arm_tris, old_tris):
    """Tube along the arm from just under the shoulder cap to the wrist."""
    s = float(side)
    A = np.array([s * 0.205, 1.395, -0.012])
    F = np.array([s * 0.397, 1.164, -0.012])
    W = np.array([s * 0.556, 0.957, 0.031])
    axis_pts = np.array([A, F, W])
    total = np.linalg.norm(F - A) + np.linalg.norm(W - F)
    stations = [0.055, 0.082, 0.108, 0.135, 0.162, 0.19, 0.218, 0.248,
                0.278, 0.308, 0.338, 0.368, 0.398, 0.428, 0.458, 0.488, 0.515, total - 0.004]
    rings = []
    radii_log = []
    for dist in stations:
        c, d = polyline_point(axis_pts, dist)
        # ring frame perpendicular to d
        up = np.array([0.0, 0.0, 1.0])
        if abs(np.dot(d, up)) > 0.9:
            up = np.array([1.0, 0.0, 0.0])
        u = np.cross(d, up)
        u /= np.linalg.norm(u)
        v = np.cross(d, u)
        t = dist / total
        clearance = 0.008 + 0.004 * smoothstep(0.10, 0.35, t)
        ring = []
        rads = []
        for j in range(SSEG):
            phi = 2 * math.pi * j / SEG * SEG / SSEG  # even coverage
            phi = 2 * math.pi * j / SSEG
            dirv = math.cos(phi) * u + math.sin(phi) * v
            r_skin, _ = ray_first_hits(c[None, :], dirv[None, :], skin_tris)
            r_old, _ = ray_first_hits(c[None, :], dirv[None, :], old_tris)
            r1 = r_skin[0] + clearance if np.isfinite(r_skin[0]) else 0.075
            r2 = r_old[0] + 0.002 if np.isfinite(r_old[0]) and r_old[0] < 0.30 else 0.0
            if np.isfinite(r1) and r1 > 0:
                r2 = min(r2, r1 + 0.06)
            r = min(max(r1, r2), 0.13)
            rads.append(r)
            ring.append(c + r * dirv)
        radii_log.append((dist, min(rads), max(rads)))
        rings.append(ring)
    return np.array(rings), radii_log


def shell_with_thickness(verts, faces, thickness=THICK, axis_a=None, axis_b=None):
    """Outer surface + inward-offset inner surface + rim strips along boundary loops.

    The inner surface is offset radially from the given axis line (tube parts), so
    steep sections do not hug the skin the way a normal offset would.
    """
    n = len(verts)
    if axis_a is not None:
        axis_a = np.asarray(axis_a, float)
        axis_b = np.asarray(axis_b, float)
        ab = axis_b - axis_a
        t = np.clip(((verts - axis_a) @ ab) / max(ab @ ab, 1e-12), 0, 1)
        radial = verts - (axis_a + t[:, None] * ab)
        norms = np.linalg.norm(radial, axis=1, keepdims=True)
        dirs = radial / np.where(norms < 1e-9, 1.0, norms)
        inner = verts - thickness * dirs
    else:
        vn = vertex_normals(verts, faces)
        inner = verts - thickness * vn
    inner_faces = faces.reshape(-1, 3)[:, ::-1].reshape(-1) + n
    # boundary edges
    edges = {}
    tris = faces.reshape(-1, 3)
    for a, b, c in tris:
        for e in ((a, b), (b, c), (c, a)):
            key = (min(e), max(e))
            edges[key] = edges.get(key, 0) + 1
    boundary = [e for e, cnt in edges.items() if cnt == 1]
    rim_faces = []
    for a, b in boundary:
        # quad a,b,b+n,a+n — outward orientation follows the outer face winding
        rim_faces.append((a, b, b + n))
        rim_faces.append((a, b + n, a + n))
    all_verts = np.vstack([verts, inner])
    all_faces = np.vstack([faces.reshape(-1, 3), inner_faces.reshape(-1, 3),
                           np.array(rim_faces, dtype=np.int64).reshape(-1, 3)])
    return all_verts, all_faces.reshape(-1)


def band_tube(ring_top, ring_bottom, segs, inset_top=0.0, inset_bottom=0.0, thickness=THICK):
    """Closed rib band: outer strip (2 rings) + inner strip + rims at both edges."""
    top = np.array(ring_top)
    bottom = np.array(ring_bottom)
    centre = (top.mean(0) + bottom.mean(0)) / 2
    out_top = top + inset_top * (top - centre) / np.linalg.norm(top - centre, axis=1)[:, None]
    out_bottom = bottom + inset_bottom * (bottom - centre) / np.linalg.norm(bottom - centre, axis=1)[:, None]
    in_top = out_top - thickness * (out_top - centre) / np.linalg.norm(out_top - centre, axis=1)[:, None] * 1.4
    in_bottom = out_bottom - thickness * (out_bottom - centre) / np.linalg.norm(out_bottom - centre, axis=1)[:, None] * 1.4
    verts = np.vstack([out_top, out_bottom, in_top, in_bottom])
    n = segs
    faces = []
    def strip(a0, b0, flip):
        for j in range(n):
            j2 = (j + 1) % n
            quad = (a0 + j, a0 + j2, b0 + j2, b0 + j)
            if flip:
                quad = quad[::-1]
            faces.append((quad[0], quad[1], quad[2]))
            faces.append((quad[0], quad[2], quad[3]))
    strip(0, n, False)            # outer top->bottom
    strip(2 * n, 3 * n, True)     # inner (reversed)
    strip(0, 2 * n, True)         # top rim
    strip(n, 3 * n, False)        # bottom rim
    return verts, np.array(faces, dtype=np.int64).reshape(-1)


def wrap_uv(rings, segs, v0, v1):
    uv = []
    nr = len(rings)
    for i in range(nr):
        for j in range(segs):
            uv.append((j / segs, v0 + (v1 - v0) * i / max(nr - 1, 1)))
    return np.array(uv)


# ---------------------------------------------------------------------------
# Deterministic fabric texture (stdlib PNG; committed bytes stay fixed)
# ---------------------------------------------------------------------------

def make_fabric_png(path: Path, size=256):
    import zlib
    def lcg(seed):
        state = seed
        while True:
            state = (state * 1664525 + 1013904223) & 0xFFFFFFFF
            yield state / 0xFFFFFFFF
    def value_noise(w, h, cells, seed):
        gen = lcg(seed)
        grid = [[next(gen) for _ in range(cells)] for _ in range(cells)]
        out = [[0.0] * w for _ in range(h)]
        for y in range(h):
            fy = y / h * cells
            y0 = int(fy) % cells
            y1 = (y0 + 1) % cells
            ty = fy - int(fy)
            ty = ty * ty * (3 - 2 * ty)
            for x in range(w):
                fx = x / w * cells
                x0 = int(fx) % cells
                x1 = (x0 + 1) % cells
                tx = fx - int(fx)
                tx = tx * tx * (3 - 2 * tx)
                a = grid[y0][x0] * (1 - tx) + grid[y0][x1] * tx
                b = grid[y1][x0] * (1 - tx) + grid[y1][x1] * tx
                out[y][x] = a * (1 - ty) + b * ty
        return out
    n1 = value_noise(size, size, 16, 20240917)
    n2 = value_noise(size, size, 48, 77631)
    rows = bytearray()
    for y in range(size):
        rows.append(0)  # filter: none
        for x in range(size):
            knit = 3.0 * math.sin(y * math.pi * 0.85) * (0.5 + 0.5 * math.sin(x * 0.21))
            v = 224.0 + 26.0 * (n1[y][x] - 0.5) + 14.0 * (n2[y][x] - 0.5) + knit
            v = max(170.0, min(255.0, v))
            rows += bytes((int(v), int(v * 0.995), int(v * 0.975)))
    def chunk(tag, payload):
        return (struct.pack(">I", len(payload)) + tag + payload +
                struct.pack(">I", zlib.crc32(tag + payload) & 0xFFFFFFFF))
    ihdr = struct.pack(">IIBBBBB", size, size, 8, 2, 0, 0, 0)
    png = (b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", ihdr) +
           chunk(b"IDAT", zlib.compress(bytes(rows), 6)) + chunk(b"IEND", b""))
    path.write_bytes(png)
    return png


# ---------------------------------------------------------------------------
# Orientation, containment parity and LBS simulation
# ---------------------------------------------------------------------------

def orient_part(verts, faces, axis_a, axis_b):
    """Flip the whole tube part if its faces mostly point toward its axis."""
    tris = verts[faces.reshape(-1, 3)]
    fn = np.cross(tris[:, 1] - tris[:, 0], tris[:, 2] - tris[:, 0])
    centre = tris.mean(1)
    ab = axis_b - axis_a
    t = np.clip(((centre - axis_a) @ ab) / max(ab @ ab, 1e-12), 0, 1)
    radial = centre - (axis_a + t[:, None] * ab)
    score = (fn * radial).sum(1)
    if (score < 0).sum() > (score > 0).sum():
        faces = faces.reshape(-1, 3)[:, ::-1].reshape(-1)
    return faces


def ray_parity_outside(points, tris, direction):
    """True where the point is OUTSIDE the (nearly closed) shell."""
    v0, v1, v2 = tris[:, 0], tris[:, 1], tris[:, 2]
    e1, e2 = v1 - v0, v2 - v0
    out = np.zeros(len(points), dtype=bool)
    for i, p in enumerate(points):
        d = direction
        pv = np.cross(d, e2)
        det = (e1 * pv).sum(1)
        ok = np.abs(det) > 1e-12
        inv = np.where(ok, 1.0 / np.where(ok, det, 1.0), 0.0)
        tv = p - v0
        u = (tv * pv).sum(1) * inv
        qq = np.cross(tv, e1)
        v = (d * qq).sum(1) * inv
        t = (e2 * qq).sum(1) * inv
        hit = ok & (u >= -1e-9) & (v >= -1e-9) & (u + v <= 1 + 1e-9) & (t > 1e-7)
        out[i] = (hit.sum() % 2) == 0
    return out


PARITY_DIRS = [np.array(v) / np.linalg.norm(v) for v in
               [(0.87, 0.21, 0.44), (-0.35, 0.91, 0.22), (0.26, -0.38, 0.89), (-0.72, -0.24, -0.65)]]


def containment_outside(points, tris):
    votes = np.zeros(len(points), dtype=int)
    for d in PARITY_DIRS:
        votes += ray_parity_outside(points, tris, d).astype(int)
    return votes >= 3


def euler_xyz_deg(v):
    rx, ry, rz = [math.radians(a) for a in v]
    cx, sx = math.cos(rx), math.sin(rx)
    cy, sy = math.cos(ry), math.sin(ry)
    cz, sz = math.cos(rz), math.sin(rz)
    Rx = np.array([[1, 0, 0], [0, cx, -sx], [0, sx, cx]])
    Ry = np.array([[cy, 0, sy], [0, 1, 0], [-sy, 0, cy]])
    Rz = np.array([[cz, -sz, 0], [sz, cz, 0], [0, 0, 1]])
    return Rz @ Ry @ Rx


def pose_globals(doc, offsets_deg):
    nodes = doc["nodes"]
    parent = {i: None for i in range(len(nodes))}
    children = {}
    for i, n in enumerate(nodes):
        for c in n.get("children", []):
            parent[c] = i
            children.setdefault(i, []).append(c)
    G = {}

    def rec(i, acc):
        n = nodes[i]
        t = n.get("translation", [0, 0, 0])
        r = n.get("rotation", [0, 0, 0, 1])
        s = n.get("scale", [1, 1, 1])
        M = np.eye(4)
        M[:3, :3] = quat_mat(np.array(r, float)) @ np.diag(s)
        M[:3, 3] = t
        name = n.get("name")
        if name in offsets_deg:
            R = np.eye(4)
            R[:3, :3] = euler_xyz_deg(offsets_deg[name])
            M = M @ R
        M = acc @ M
        G[i] = M
        for c in children.get(i, []):
            rec(c, M)

    for i in range(len(nodes)):
        if parent[i] is None:
            rec(i, np.eye(4))
    return G


def skin_points(doc, binary, pos, js, ws, G):
    nodes = doc["nodes"]
    joints = doc["skins"][0]["joints"]
    ibm = read_acc(doc, binary, doc["skins"][0]["inverseBindMatrices"]).reshape(-1, 4, 4)
    ibm = np.transpose(ibm, (0, 2, 1))
    out = np.zeros_like(pos)
    for i in range(len(pos)):
        acc = np.zeros(3)
        for k in range(4):
            w = ws[i, k]
            if w <= 0:
                continue
            j = int(js[i, k])
            M = G[joints[j]] @ ibm[j]
            acc += w * (M @ np.append(pos[i], 1.0))[:3]
        out[i] = acc
    return out


def repair_face_winding(verts, faces):
    """Make winding consistent via BFS over face adjacency, then orient outward."""
    faces = faces.reshape(-1, 3).copy()
    edge_map = {}
    for fi, (a, b, c) in enumerate(faces):
        for e in ((a, b), (b, c), (c, a)):
            key = (min(e), max(e))
            edge_map.setdefault(key, []).append(fi)
    seen = np.zeros(len(faces), dtype=bool)
    changed = 0
    for seed in range(len(faces)):
        if seen[seed]:
            continue
        stack = [seed]
        seen[seed] = True
        while stack:
            fi = stack.pop()
            for e in ((faces[fi][0], faces[fi][1]), (faces[fi][1], faces[fi][2]), (faces[fi][2], faces[fi][0])):
                key = (min(e), max(e))
                for nb in edge_map[key]:
                    if nb == fi or seen[nb]:
                        continue
                    seen[nb] = True
                    f = faces[nb]
                    for (x, y) in ((f[0], f[1]), (f[1], f[2]), (f[2], f[0])):
                        if (x, y) == (e[0], e[1]):
                            faces[nb] = f[::-1]
                            changed += 1
                            break
                    stack.append(nb)
    # orient each connected component outward (radial from its own centroid)
    seen2 = np.zeros(len(faces), dtype=bool)
    edge_map2 = {}
    for fi, (a, b, c) in enumerate(faces):
        for e in ((a, b), (b, c), (c, a)):
            edge_map2.setdefault((min(e), max(e)), []).append(fi)
    for seed in range(len(faces)):
        if seen2[seed]:
            continue
        comp = []
        stack = [seed]
        seen2[seed] = True
        while stack:
            fi = stack.pop()
            comp.append(fi)
            for e in ((faces[fi][0], faces[fi][1]), (faces[fi][1], faces[fi][2]), (faces[fi][2], faces[fi][0])):
                for nb in edge_map2[(min(e), max(e))]:
                    if not seen2[nb]:
                        seen2[nb] = True
                        stack.append(nb)
        comp = np.array(comp)
        tri = verts[faces[comp]]
        fn = np.cross(tri[:, 1] - tri[:, 0], tri[:, 2] - tri[:, 0])
        centres = tri.mean(1)
        centroid = tri.reshape(-1, 3).mean(0)
        score = (fn * (centres - centroid)).sum(1)
        if score.sum() < 0:
            faces[comp] = faces[comp][:, ::-1]
            changed += len(comp)
    return faces.reshape(-1), changed


def blend_weights(js_old, ws_old, pos, segments, jnames):
    """Lockstep: blend the smooth field weights into the skin weights where the
    garment interacts with the body (shoulder/torso zone), with a smooth ramp."""
    fj, fw = field_weights(pos, segments, jnames)
    fj, fw = smooth_weights(None, fj, fw) if False else (fj, fw)
    a = np.where(pos[:, 1] >= 1.15, 1.0,
                 np.where(pos[:, 1] <= 0.95, 0.0, (pos[:, 1] - 0.95) / 0.20))
    a = a * np.where(pos[:, 1] >= 1.62, 0.0, 1.0)  # keep head/hands original
    ws_old = ws_old.copy()
    js_old = js_old.copy()
    for i in range(len(pos)):
        if a[i] <= 0:
            continue
        merged = {}
        for k in range(4):
            j = int(js_old[i, k]); w = float(ws_old[i, k]) * (1 - a[i])
            merged[j] = merged.get(j, 0.0) + w
        for k in range(4):
            j = int(fj[i, k]); w = float(fw[i, k]) * a[i]
            merged[j] = merged.get(j, 0.0) + w
        top = sorted(merged.items(), key=lambda kv: -kv[1])[:4]
        tot = sum(w for _, w in top) or 1.0
        for k in range(4):
            if k < len(top):
                js_old[i, k] = top[k][0]
                ws_old[i, k] = top[k][1] / tot
            else:
                js_old[i, k] = 0
                ws_old[i, k] = 0.0
    return js_old, ws_old


SOLID_AREA = 1e-5  # m^2; micro-fold faces below this carry only noise


def macro_normals(pos, faces):
    """Area-weighted average face normal over the faces within two edge-steps
    of each vertex — the local macro-surface direction (scale-free)."""
    tris = faces.reshape(-1, 3)
    fn = np.cross(pos[tris[:, 1]] - pos[tris[:, 0]], pos[tris[:, 2]] - pos[tris[:, 0]])
    neighbours = {}
    for t, (a, b, c) in enumerate(tris):
        for v in (a, b, c):
            neighbours.setdefault(v, set()).update((a, b, c))
    out = np.zeros_like(pos)
    for v in range(len(pos)):
        ring = neighbours.get(v, set())
        ring2 = set(ring)
        for u in ring:
            ring2 |= neighbours.get(u, set())
        vec = fn[[t for t in range(len(tris)) if any(w in ring2 for w in tris[t])]].sum(0) \
            if False else None
        # face set: faces touching any vertex of the 2-ring
        vec = np.zeros(3)
        for t, tri in enumerate(tris):
            if tri[0] in ring2 or tri[1] in ring2 or tri[2] in ring2:
                vec = vec + fn[t]
        norm = np.linalg.norm(vec)
        if norm > 1e-12:
            out[v] = vec / norm
    return out


def realign_normals(pos, nrm, idx, rounds=2):
    """Heal vertex normals that deviate from the local macro surface by more
    than 80 degrees (mirrored-seam noise clusters) or that oppose an incident
    solid face.  The healed value is the macro direction itself."""
    tris = idx.reshape(-1, 3)
    fn = np.cross(pos[tris[:, 1]] - pos[tris[:, 0]], pos[tris[:, 2]] - pos[tris[:, 0]])
    area2 = np.linalg.norm(fn, axis=1)
    real = area2 > 2 * SOLID_AREA
    macro = macro_normals(pos, tris)
    if ((nrm * macro).sum(1) < 0).sum() > len(nrm) // 2:
        macro = -macro
    bad = ((nrm * macro).sum(1) < 0.17)  # > 80 degrees off the macro surface
    for t in range(len(tris)):
        if not real[t]:
            continue
        for k in range(3):
            v = tris[t, k]
            if (fn[t] * nrm[v]).sum() < -1e-9:
                bad[v] = True
    nrm2 = nrm.copy()
    for _ in range(rounds):
        if not bad.any():
            break
        ok = np.linalg.norm(macro, axis=1) > 0.5
        fix = bad & ok
        nrm2[fix] = macro[fix]
        # recompute bad against the healed normals
        bad = ((nrm2 * macro).sum(1) < 0.17)
        for t in range(len(tris)):
            if not real[t]:
                continue
            for k in range(3):
                v = tris[t, k]
                if (fn[t] * nrm2[v]).sum() < -1e-9:
                    bad[v] = True
    return nrm2, int(bad_mask := (((nrm * macro).sum(1) < 0.17)).sum()), int((((nrm2 * macro).sum(1) < 0.17)).sum())


# ---------------------------------------------------------------------------
# Metrics
# ---------------------------------------------------------------------------

def point_tri_distance(points, tris, chunk=24):
    best = np.full(len(points), np.inf)
    sign = np.zeros(len(points))
    v0, v1, v2 = tris[:, 0], tris[:, 1], tris[:, 2]
    fn = face_normals(tris.reshape(-1, 3), np.arange(len(tris) * 3).reshape(-1, 3))
    for s in range(0, len(points), chunk):
        P = points[s:s + chunk]
        A = v0[None, :, :]
        AB = (v1 - v0)[None, :, :]
        AC = (v2 - v0)[None, :, :]
        AP = P[:, None, :] - A
        d1 = (AB * AP).sum(2)
        d2 = (AC * AP).sum(2)
        BP = P[:, None, :] - v1[None, :, :]
        d3 = (AB * BP).sum(2)
        d4 = (AC * BP).sum(2)
        CP = P[:, None, :] - v2[None, :, :]
        d5 = (AB * CP).sum(2)
        d6 = (AC * CP).sum(2)
        vc = d1 * d4 - d3 * d2
        vb = d5 * d2 - d1 * d6
        va = d3 * d6 - d5 * d4
        denom = va + vb + vc
        denom = np.where(np.abs(denom) < 1e-18, 1e-18, denom)
        vv = vb / denom
        ww = vc / denom
        Q = A + vv[:, :, None] * AB + ww[:, :, None] * AC
        # clamp barycentric to the triangle (project to edges when outside)
        inside = (vv >= 0) & (ww >= 0) & (vv + ww <= 1)
        def seg(Pp, X, Y):
            XY = (Y - X)[None, :, :]
            t = np.clip((((Pp[:, None, :] - X[None, :, :]) * XY).sum(2)) /
                        np.maximum((XY * XY).sum(2), 1e-18), 0, 1)
            return X[None, :, :] + t[:, :, None] * XY
        dist = np.where(inside, np.linalg.norm(P[:, None, :] - Q, axis=2), np.inf)
        for X, Y in ((v0, v1), (v1, v2), (v2, v0)):
            d = np.linalg.norm(P[:, None, :] - seg(P, X, Y), axis=2)
            dist = np.minimum(dist, d)
        tbest = dist.min(1)
        ti = dist.argmin(1)
        rel = P - Q[np.arange(len(P)), ti]
        sg = (rel * fn[ti]).sum(1)
        best[s:s + chunk] = tbest
        sign[s:s + chunk] = sg
    return best, sign


def opposed_faces(pos, nrm, idx):
    fn = face_normals(pos, idx)
    tris = idx.reshape(-1, 3)
    vn = nrm
    dot = (fn * vn[tris[:, 0]]).sum(1)
    return np.where(dot < -1e-9)[0]


def pack(arr, code, width):
    if code == "f":
        a = np.asarray(arr, dtype="<f4")
    elif code == "B":
        a = np.asarray(arr, dtype=np.uint8)
    else:
        a = np.asarray(arr, dtype="<u2")
    return base64.b64encode(np.ascontiguousarray(a).tobytes()).decode()

def full_prim(m):
    return {
        "POSITION": {"data": pack(m["pos"], "f", 3),
                     "min": [float(x) for x in m["pos"].min(0)],
                     "max": [float(x) for x in m["pos"].max(0)]},
        "NORMAL": pack(m["nrm"], "f", 3),
        "TEXCOORD_0": pack(m["uv"], "f", 2),
        "JOINTS_0": pack(m["js"], "B", 4),
        "WEIGHTS_0": pack(m["ws"], "f", 4),
        "indices": pack(m["idx"], "H", 1),
    }

def fp_hash(m):
    h = hashlib.sha256()
    h.update(np.ascontiguousarray(m["pos"], dtype="<f4").tobytes())
    h.update(np.ascontiguousarray(m["idx"], dtype="<u2").tobytes())
    return h.hexdigest()

# ---------------------------------------------------------------------------
# Main: build, verify, record
# ---------------------------------------------------------------------------

def main() -> int:
    q, doc, binary = load_layer_input()
    skin0 = prim_arrays(doc, binary, "Q_Body", 0)
    skin1 = prim_arrays(doc, binary, "Q_Body", 1)
    hands = prim_arrays(doc, binary, "Q_Hands", 0)
    old0 = prim_arrays(doc, binary, "Q_Hoodie", 0)
    old1 = prim_arrays(doc, binary, "Q_Hoodie", 1)
    details = prim_arrays(doc, binary, "Q_HoodieDetails", 0)
    hood = prim_arrays(doc, binary, "Q_Hood", 0)
    head = prim_arrays(doc, binary, "Q_Head", 0)

    skin_tris = np.vstack([skin0["pos"][skin0["idx"]].reshape(-1, 3, 3),
                           skin1["pos"][skin1["idx"]].reshape(-1, 3, 3)])
    arm_tris = np.vstack([skin0["pos"][skin0["idx"]].reshape(-1, 3, 3),
                          hands["pos"][hands["idx"]].reshape(-1, 3, 3)])
    old_tris = old0["pos"][old0["idx"]].reshape(-1, 3, 3)

    segments, jnames = bone_segments(doc)

    # ---- geometry -------------------------------------------------------
    torso, tor_log = build_torso(skin_tris, old_tris)
    print("torso rings (y, x-range):")
    for y, lo, hi in tor_log:
        print(f"   y={y:.3f}  x[{lo:+.3f},{hi:+.3f}]")
    sleeves = {}
    sleeve_log = {}
    for side in (1, -1):
        sl, log = build_sleeve(side, arm_tris, arm_tris, old_tris)
        sleeves[side] = sl
        sleeve_log[side] = log
        print(f"sleeve {'L' if side > 0 else 'R'} radii (dist, min, max):")
        for dist, lo, hi in log:
            print(f"   d={dist:.3f}  r[{lo:.3f},{hi:.3f}]")

    # Q_Hoodie[0]: outer = torso + sleeves; then thickness + rims
    torso_v = torso.reshape(-1, 3)
    torso_f = orient_part(torso_v, ring_faces(np.arange(len(TORSO_Y)), SEG),
                          np.array([0.0, 0.5, 0.0]), np.array([0.0, 1.5, 0.0]))
    parts_v = [torso_v]
    parts_f = [torso_f]
    parts_uv = [wrap_uv(torso, SEG, 0.0, 1.0)]
    vcount = len(torso_v)
    for side in (1, -1):
        sl = sleeves[side]
        v = sl.reshape(-1, 3)
        s = float(side)
        f = orient_part(v, ring_faces(np.arange(len(sl)), SSEG),
                        np.array([s * 0.205, 1.395, -0.012]), np.array([s * 0.556, 0.957, 0.031]))
        uv = wrap_uv(sl, SSEG, 0.05, 0.72)
        parts_v.append(v)
        parts_f.append(f + vcount)
        parts_uv.append(uv)
        vcount += len(v)
    outer_v = np.vstack(parts_v)
    outer_f = np.concatenate(parts_f)
    outer_uv = np.vstack(parts_uv)
    shell_v, shell_f = shell_with_thickness(outer_v, outer_f,
                                           axis_a=np.array([0.0, 0.5, 0.0]),
                                           axis_b=np.array([0.0, 1.5, 0.0]))
    n_out = len(outer_v)
    shell_uv = np.vstack([outer_uv, outer_uv])  # inner copies UVs

    # weights for the full shell (field + graph smoothing)
    fj, fw = field_weights(shell_v, segments, jnames)
    fj, fw = smooth_weights(shell_f, fj, fw)

    shell_f, rep0 = repair_face_winding(shell_v, shell_f)
    outer_tris = outer_v[outer_f].reshape(-1, 3, 3)
    n_out = len(outer_v)
    nrm_out = vertex_normals(outer_v, shell_f.reshape(-1, 3)[:len(outer_f) // 3].reshape(-1))
    inner_v = shell_v[n_out:]
    nf = len(outer_f) // 3
    inner_f = (shell_f.reshape(-1, 3)[nf:2 * nf] - n_out).reshape(-1)
    nrm_in = vertex_normals(inner_v, inner_f)
    hoodie0 = dict(pos=shell_v, nrm=np.vstack([nrm_out, nrm_in]),
                   uv=shell_uv, js=fj, ws=fw, idx=shell_f)
    hoodie0["nrm"], h0_bad, h0_left = realign_normals(hoodie0["pos"], hoodie0["nrm"], hoodie0["idx"])
    print(f"hoodie0 winding repairs: {rep0}; normals healed {h0_bad}->{h0_left}")

    # ---- Q_Hoodie[1]: ribs (waistband, collar, 2 cuffs) -----------------
    rib_v, rib_f = [], []
    rib_uv = []
    off = 0
    def add_band(top, bottom, segs, uv_span):
        nonlocal off
        v, f = band_tube(top, bottom, segs)
        f = orient_part(v, f, np.asarray(top).mean(0), np.asarray(bottom).mean(0))
        rib_v.append(v)
        rib_f.append(f + off)
        uv = np.zeros((len(v), 2))
        for i in range(len(v)):
            ring_i = i % (2 * segs)
            # u wraps around, v by shell layer and edge
            uv[i] = ((i % segs) / segs, uv_span[0] + (uv_span[1] - uv_span[0]) * (0.0 if i < segs or 2 * segs <= i < 3 * segs else 1.0))
        rib_uv.append(uv)
        off += len(v)
    # waistband follows the hem rim, tapered down/in
    hem_ring = torso[0]
    centre = hem_ring.mean(0)
    waist_bottom = hem_ring - np.array([0.0, 0.056, 0.0]) + (hem_ring - centre) * -0.045
    add_band(hem_ring, waist_bottom, SEG, (0.0, 0.18))
    # collar follows the neck rim, rising
    neck_ring = torso[-1]
    centre = neck_ring.mean(0)
    collar_top = neck_ring + np.array([0.0, 0.030, 0.0]) + (neck_ring - centre) * -0.10
    add_band(neck_ring, collar_top, SEG, (0.82, 1.0))
    # cuffs follow each sleeve's wrist rim
    for side in (1, -1):
        sl = sleeves[side]
        cuff = sl[-1]
        s = float(side)
        A = np.array([s * 0.205, 1.395, -0.012])
        F = np.array([s * 0.397, 1.164, -0.012])
        W = np.array([s * 0.556, 0.957, 0.031])
        d = (W - F) / np.linalg.norm(W - F)
        band_end = cuff + d * CUFF_T
        add_band(cuff, band_end, SSEG, (0.0, 0.18))
    rib_v = np.vstack(rib_v)
    rib_f = np.concatenate(rib_f)
    rib_uv = np.vstack(rib_uv)
    rj, rw = field_weights(rib_v, segments, jnames)
    rj, rw = smooth_weights(rib_f, rj, rw)
    rib_f, rep1 = repair_face_winding(rib_v, rib_f)
    hoodie1 = dict(pos=rib_v, nrm=vertex_normals(rib_v, rib_f), uv=rib_uv, js=rj, ws=rw, idx=rib_f)
    hoodie1["nrm"], h1_bad, h1_left = realign_normals(hoodie1["pos"], hoodie1["nrm"], hoodie1["idx"])
    print(f"hoodie1 winding repairs: {rep1}; normals healed {h1_bad}->{h1_left}")

    # ---- skin lockstep reweight (same field as the shell) ----------------
    bj, bw = blend_weights(skin0["js"], skin0["ws"], skin0["pos"], segments, jnames)
    bj1, bw1 = blend_weights(skin1["js"], skin1["ws"], skin1["pos"], segments, jnames)
    hj, hw = blend_weights(hands["js"], hands["ws"], hands["pos"], segments, jnames)
    print(f"skin reweight: blended zone verts (y>=1.15 fully field-driven)")

    # ---- normal realignment across every input primitive (mirrored-seam
    # noise clusters; winding is consistent and stays untouched) ----
    healed_patches = {}
    healed_inputs = {}
    replaced = {"Q_Hoodie#0", "Q_Hoodie#1"}  # rebuilt wholesale below
    for mesh in doc["meshes"]:
        for pi in range(len(mesh["primitives"])):
            key = f"{mesh['name']}#{pi}"
            if key in replaced:
                continue
            m = prim_arrays(doc, binary, mesh["name"], pi)
            nrm2, bad, left = realign_normals(m["pos"], m["nrm"], m["idx"])
            if bad:
                print(f"  normals {key}: {bad} bad -> {left} unresolved")
            if left:
                print(f"  WARNING {key}: {left} normals unresolved")
            if not np.array_equal(nrm2, m["nrm"]):
                healed_patches[key] = pack(nrm2, "f", 3)
                healed_inputs[key] = fp_hash(m)
    print(f"normal healing touched {len(healed_patches)} primitives")

    # ---- planar UVs for pocket / hood / trousers ------------------------
    def planar_uv(pos, sx=6.0, sy=6.0, ox=0.0, oy=0.0):
        uv = np.stack([pos[:, 0] * sx + ox, pos[:, 1] * sy + oy], axis=1)
        return uv % 1.0

    details_uv = planar_uv(details["pos"], 4.0, 4.0)
    hood_uv = planar_uv(hood["pos"], 3.0, 3.0)
    trousers_uv = planar_uv(skin1["pos"], 3.0, 3.0)

    # ---- fabric texture -------------------------------------------------
    png = make_fabric_png(TEXTURE_OUT)
    print(f"fabric texture: {len(png):,} bytes -> {TEXTURE_OUT.relative_to(ROOT)}")

    # ---- metrics --------------------------------------------------------
    print("\n=== METRICS (rest) ===")
    zone = (skin0["pos"][:, 1] > 1.15) & (skin0["pos"][:, 1] < 1.50) & (np.abs(skin0["pos"][:, 0]) < 0.42)
    P = skin0["pos"][zone]
    PN = vertex_normals(skin0["pos"], skin0["idx"])[zone]
    # outward normals: force radial/vertical outward direction
    radial = P - np.array([0.0, 1.15, 0.0])
    PN = np.where((PN * radial).sum(1, keepdims=True) < 0, -PN, PN)

    def ray_hits(origin, direction, tris, max_dist=0.25):
        v0, v1, v2 = tris[:, 0], tris[:, 1], tris[:, 2]
        e1, e2 = v1 - v0, v2 - v0
        hits = np.zeros(len(origin), dtype=int)
        for i, p in enumerate(origin):
            d = direction[i]
            pv = np.cross(d, e2)
            det = (e1 * pv).sum(1)
            ok = np.abs(det) > 1e-12
            inv = np.where(ok, 1.0 / np.where(ok, det, 1.0), 0.0)
            tv = p - v0
            u = (tv * pv).sum(1) * inv
            qq = np.cross(tv, e1)
            v = (d * qq).sum(1) * inv
            t = (e2 * qq).sum(1) * inv
            hits[i] = int((ok & (u >= -1e-9) & (v >= -1e-9) & (u + v <= 1 + 1e-9) &
                           (t > 1e-5) & (t < max_dist)).sum())
        return hits

    closed_tris = hoodie0["pos"][hoodie0["idx"]].reshape(-1, 3, 3)

    def report_pose(tag, closed, outer, pts, normals):
        # poke = point lies inside the cloth SOLID (odd ray crossings of the closed shell)
        votes = np.zeros(len(pts), dtype=int)
        for d in PARITY_DIRS:
            votes += ray_parity_outside(pts, closed, d).astype(int)  # True = even = not in solid
        poke = votes <= 1  # odd in >=3 of 4 directions
        dist, _ = point_tri_distance(pts, outer)
        uncovered = ~poke & (ray_hits(pts + 0.002 * normals, normals, outer) == 0) & (dist > 0.02)
        print(f"  [{tag}] pts={len(pts)} poke={poke.sum()} uncovered={uncovered.sum()}")
        if poke.sum():
            pp = pts[poke]
            print("    poke bbox:", pp.min(0).round(3), pp.max(0).round(3))
        if uncovered.sum():
            up = pts[uncovered]
            print("    uncovered bbox:", up.min(0).round(3), up.max(0).round(3))
        return int(poke.sum()), int(uncovered.sum())

    poke_rest, gap_rest = report_pose("rest", closed_tris, outer_tris, P, PN)

    def boundary_count(idx):
        edges = {}
        for a, b, c in idx.reshape(-1, 3):
            for e in ((a, b), (b, c), (c, a)):
                key = (min(e), max(e))
                edges[key] = edges.get(key, 0) + 1
        return sum(1 for v in edges.values() if v == 1), sum(1 for v in edges.values() if v > 2)

    b0, nm0 = boundary_count(hoodie0["idx"])
    b1, nm1 = boundary_count(hoodie1["idx"])
    print(f"  boundary edges: hoodie0={b0} (non-manifold {nm0})  hoodie1={b1} (non-manifold {nm1})")
    print(f"  opposed faces after build: hoodie0={len(opposed_faces(hoodie0['pos'], hoodie0['nrm'], hoodie0['idx']))} "
          f"hoodie1={len(opposed_faces(hoodie1['pos'], hoodie1['nrm'], hoodie1['idx']))}")

    walk = {"Thigh_L": [-22.0, 0, 2.5], "Thigh_R": [20.0, 0, -2.5], "Shin_L": [5.0, 0, 0],
            "Shin_R": [12.0, 0, 0], "UpperArm_L": [19.0, 0, -10], "UpperArm_R": [-24.0, 0, 9],
            "Forearm_L": [-15.0, 0, 0], "Forearm_R": [-36.0, 0, 0], "Spine": [-3.5, -5.5, -2.0],
            "Chest": [0, -2.6, 0], "Neck": [3, 0, 0], "Head": [1, 3.5, 5.8]}
    talk = {"UpperArm_R": [45, 0, 14], "Forearm_R": [-78, 0, 0], "Hand_R": [38, 0, 0]}
    skin_pts_rest = np.vstack([skin0["pos"], skin1["pos"]])
    skin_js = np.vstack([bj, bj1])
    skin_ws = np.vstack([bw, bw1])
    zone_all = np.where(np.concatenate([zone, np.zeros(len(skin1["pos"]), bool)]))[0]
    for tag, offs in (("walk", walk), ("talk", talk)):
        Gp = pose_globals(doc, offs)
        shell_pos = skin_points(doc, binary, outer_v, np.tile(np.arange(4), (len(outer_v), 1)),
                                np.ones((len(outer_v), 4)) / 4, Gp) if False else None
        shell_pos = skin_points(doc, binary, hoodie0["pos"], hoodie0["js"], hoodie0["ws"], Gp)
        body_pos = skin_points(doc, binary, skin_pts_rest, skin_js, skin_ws, Gp)
        report_pose(tag, shell_pos[hoodie0["idx"]].reshape(-1, 3, 3),
                    shell_pos[outer_f].reshape(-1, 3, 3), body_pos[zone_all], PN)
    layer = {
        "version": 1,
        "kind": "q-garment-fix",
        "inputs": {
            "Q_Hoodie#0": fp_hash(old0),
            "Q_Hoodie#1": fp_hash(old1),
            "Q_Head#0": fp_hash(head),
            "Q_HoodieDetails#0": fp_hash(details),
            "Q_Hood#0": fp_hash(hood),
            "Q_Body#0": fp_hash(skin0),
            "Q_Body#1": fp_hash(skin1),
            "Q_Hands#0": fp_hash(hands),
        },
        "primitives": {
            "Q_Hoodie#0": full_prim(hoodie0),
            "Q_Hoodie#1": full_prim(hoodie1),

            "Q_HoodieDetails#0": {"TEXCOORD_0": pack(details_uv, "f", 2)},
            "Q_Hood#0": {"TEXCOORD_0": pack(hood_uv, "f", 2)},
            "Q_Body#0": {"JOINTS_0": pack(bj, "B", 4), "WEIGHTS_0": pack(bw, "f", 4)},
            "Q_Body#1": {"TEXCOORD_0": pack(trousers_uv, "f", 2),
                         "JOINTS_0": pack(bj1, "B", 4), "WEIGHTS_0": pack(bw1, "f", 4)},
            "Q_Hands#0": {"JOINTS_0": pack(hj, "B", 4), "WEIGHTS_0": pack(hw, "f", 4)},
        },
        # The glTF image name follows the importer's extracted-map convention
        # (`<stem>_Image_<N>`), which tests/imported_assets_test.gd enforces on
        # runtime model directories; the authoring texture file stays
        # art/character_models/q/hoodie_fabric.png.
        "image": {"name": "Image_0", "mime": "image/png",
                  "data": base64.b64encode(png).decode()},
        "materials": ["Q_Mat_Hoodie", "Q_Mat_HoodieRib", "Q_Mat_Trousers"],
        "metrics": {
            "poke_rest": poke_rest,
            "gap_rest": gap_rest,
            "boundary_hoodie0": b0,
            "boundary_hoodie1": b1,
        },
    }
    for key, payload in healed_patches.items():
        if key in layer["primitives"]:
            layer["primitives"][key]["NORMAL"] = payload
        else:
            layer["primitives"][key] = {"NORMAL": payload}
    with gzip.GzipFile(filename=str(LAYER_OUT), mode="wb", compresslevel=9, mtime=0) as gz:
        gz.write(json.dumps(layer, sort_keys=True).encode())
    print(f"\nlayer -> {LAYER_OUT.relative_to(ROOT)} ({LAYER_OUT.stat().st_size:,} bytes)")
    print("metrics:", layer["metrics"])
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
