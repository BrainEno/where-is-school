#!/usr/bin/env python3
"""Clothing geometry + pose-vs-rest audit for the production Q GLB."""
import json, math, struct, sys
from collections import defaultdict

PATH = sys.argv[1] if len(sys.argv) > 1 else "assets/models/q/new-Q.glb"

def parse_glb(path):
    data = open(path, 'rb').read()
    length = int.from_bytes(data[8:12], 'little')
    off, gltf, binary = 12, None, b''
    while off + 8 <= min(length, len(data)):
        cl = int.from_bytes(data[off:off+4], 'little')
        ct = data[off+4:off+8]
        payload = data[off+8:off+8+cl]
        if ct == b'JSON':
            gltf = json.loads(payload.decode('utf-8'))
        elif ct == b'BIN\x00':
            binary = payload
        off += 8 + cl
    return gltf, binary

g, b = parse_glb(PATH)
nodes = g['nodes']

def read_acc(idx):
    acc = g['accessors'][idx]
    if 'bufferView' not in acc:
        return None, acc
    view = g['bufferViews'][acc['bufferView']]
    width = {'SCALAR':1,'VEC2':2,'VEC3':3,'VEC4':4,'MAT4':16}[acc['type']]
    code = {5120:'b',5121:'B',5122:'h',5123:'H',5125:'I',5126:'f'}[acc['componentType']]
    size = struct.calcsize('<'+code)
    stride = view.get('byteStride') or width*size
    start = view.get('byteOffset',0) + acc.get('byteOffset',0)
    out = [struct.unpack_from('<'+code*width, b, start+i*stride) for i in range(acc['count'])]
    return out, acc

# node world transforms at rest (needed because mesh nodes sit under joints)
def quat_mat(q):
    x,y,z,w = q
    n = math.sqrt(x*x+y*y+z*z+w*w) or 1.0
    x,y,z,w = x/n,y/n,z/n,w/n
    return [[1-2*(y*y+z*z),2*(x*y-z*w),2*(x*z+y*w)],
            [2*(x*y+z*w),1-2*(x*x+z*z),2*(y*z-x*w)],
            [2*(x*z-y*w),2*(y*z+x*w),1-2*(x*x+y*y)]]

def node_world(i, parentM=None):
    n = nodes[i]
    t = n.get('translation',[0,0,0]); r = n.get('rotation',[0,0,0,1]); s = n.get('scale',[1,1,1])
    R = quat_mat(r)
    M = [[R[a][c]*s[c] for c in range(3)] + [t[a]] for a in range(3)]
    if parentM:
        M = [[sum(parentM[a][k]*M[k][c] for k in range(3)) for c in range(4)] for a in range(3)]
        M = [row[:] for row in M]
    out = {i: M}
    for c in n.get('children', []):
        out.update(node_world(c, M))
    return out

world = {}
for i in range(len(nodes)):
    if all(i not in nodes[p].get('children', []) for p in range(len(nodes))):
        world.update(node_world(i))

def xform(M, v):
    return (M[0][0]*v[0]+M[0][1]*v[1]+M[0][2]*v[2]+M[0][3],
            M[1][0]*v[0]+M[1][1]*v[1]+M[1][2]*v[2]+M[1][3],
            M[2][0]*v[0]+M[2][1]*v[1]+M[2][2]*v[2]+M[2][3])

def get_prim(mesh_name, prim_idx):
    mesh = next(m for m in g['meshes'] if m['name'] == mesh_name)
    prim = mesh['primitives'][prim_idx]
    pos, _ = read_acc(prim['attributes']['POSITION'])
    nrm, _ = read_acc(prim['attributes'].get('NORMAL')) if 'NORMAL' in prim['attributes'] else (None, None)
    idx, _ = read_acc(prim['indices'])
    idx = [t[0] for t in idx]
    node_i = next(i for i, n in enumerate(nodes) if n.get('mesh') is not None and g['meshes'][n['mesh']]['name'] == mesh_name)
    M = world[node_i]
    pos_w = [xform(M, v) for v in pos]
    nrm_w = None
    if nrm:
        nrm_w = [xform(M, (v[0], v[1], v[2])) for v in nrm]  # rotation only approx (uniform scale)
        # subtract translation
        tr = (M[0][3], M[1][3], M[2][3])
        nrm_w = [(a-tr[0], bb-tr[1], c-tr[2]) for (a,bb,c) in nrm_w]
    return pos_w, nrm_w, idx, mesh_name, prim_idx

def bbox(pts):
    xs=[p[0] for p in pts]; ys=[p[1] for p in pts]; zs=[p[2] for p in pts]
    return (min(xs),max(xs)),(min(ys),max(ys)),(min(zs),max(zs))

def tri_stats(pos, nrm, idx):
    edges = defaultdict(int)
    deg = 0
    flipped = 0
    checked = 0
    for t in range(0, len(idx), 3):
        a, b_, c = idx[t], idx[t+1], idx[t+2]
        pa, pb, pc = pos[a], pos[b_], pos[c]
        ux, uy, uz = pb[0]-pa[0], pb[1]-pa[1], pb[2]-pa[2]
        vx, vy, vz = pc[0]-pa[0], pc[1]-pa[1], pc[2]-pa[2]
        nx, ny, nz = uy*vz-uz*vy, uz*vx-ux*vz, ux*vy-uy*vx
        area2 = math.sqrt(nx*nx+ny*ny+nz*nz)
        if area2 < 1e-10:
            deg += 1
        for e in ((a,b_),(b_,c),(c,a)):
            edges[tuple(sorted(e))] += 1
        if nrm and area2 > 1e-10 and checked < 10**9:
            # compare face normal with average vertex normal
            va = nrm[a]
            if (nx*va[0]+ny*va[1]+nz*va[2]) < -1e-6:
                flipped += 1
            checked += 1
    boundary = sum(1 for k, v in edges.items() if v == 1)
    nonman = sum(1 for k, v in edges.items() if v > 2)
    return boundary, nonman, deg, flipped, checked

def dist(a, b_):
    return math.sqrt((a[0]-b_[0])**2+(a[1]-b_[1])**2+(a[2]-b_[2])**2)

def nearest(p, cloud):
    best, bi = 1e9, -1
    for i, q in enumerate(cloud):
        d = (p[0]-q[0])**2+(p[1]-q[1])**2+(p[2]-q[2])**2
        if d < best:
            best, bi = d, i
    return math.sqrt(best), bi

print("="*70)
print("CLOTHING / MESH GEOMETRY")
prims = {}
for mn in ['Q_Body','Q_Hoodie','Q_Hood','Q_HoodieDetails','Q_Feet','Q_Hair','Q_Head','Q_Hands']:
    mesh = next(m for m in g['meshes'] if m['name']==mn)
    for pi in range(len(mesh['primitives'])):
        pos, nrm, idx, mn2, pi2 = get_prim(mn, pi)
        mat = g['materials'][mesh['primitives'][pi]['material']]['name']
        boundary, nonman, deg, flipped, checked = tri_stats(pos, nrm, idx)
        (x0,x1),(y0,y1),(z0,z1) = bbox(pos)
        prims[(mn,pi)] = (pos, nrm, idx)
        print(f"  {mn}[{pi}] {mat}: verts={len(pos)} tris={len(idx)//3}")
        print(f"      bbox x[{x0:.3f},{x1:.3f}] y[{y0:.3f},{y1:.3f}] z[{z0:.3f},{z1:.3f}]")
        print(f"      boundary-edges={boundary} non-manifold-edges={nonman} degenerate-tris={deg} "
              f"face/normal-opposed={flipped}/{checked}")

print()
print("="*70)
print("PENETRATION / FIT (rest pose, world space)")
# body skin surface under clothing: Q_Body[0] SkinBody + Q_Body[1] Trousers
body_pos = prims[('Q_Body',0)][0] + prims[('Q_Body',1)][0]
hoodie_pos, hoodie_nrm, _ = prims[('Q_Hoodie',0)]
rib_pos = prims[('Q_Hoodie',1)][0]
hood_pos, hood_nrm, _ = prims[('Q_Hood',0)]
hair_pos = prims[('Q_Hair',0)][0]
head_pos = prims[('Q_Head',0)][0]

# 1) body verts close to / poking past hoodie shell: signed test via nearest hoodie vert normal
def penetration_report(name_a, pos_a, name_b, pos_b, nrm_b, thresh=0.01):
    poke = 0
    close = 0
    dists = []
    for p in pos_a:
        d, bi = nearest(p, pos_b)
        dists.append(d)
        if d < thresh:
            close += 1
            n = nrm_b[bi]
            if n:
                v = (p[0]-pos_b[bi][0], p[1]-pos_b[bi][1], p[2]-pos_b[bi][2])
                if v[0]*n[0]+v[1]*n[1]+v[2]*n[2] < 0:
                    poke += 1
    dists.sort()
    med = dists[len(dists)//2]
    print(f"  {name_a} vs {name_b}: min-dist={dists[0]:.4f} median={med:.4f} "
          f"verts<{thresh}m: {close}/{len(pos_a)}  on-inside-of-normal: {poke}")

penetration_report('Body skin+trousers', body_pos, 'Q_Hoodie[0]', hoodie_pos, hoodie_nrm)
penetration_report('Q_Hair', hair_pos, 'Q_Hood', hood_pos, hood_nrm, thresh=0.02)
penetration_report('Q_Head skin', head_pos, 'Q_Hood', hood_pos, hood_nrm, thresh=0.02)
penetration_report('Q_Hoodie[0]', hoodie_pos, 'Body skin+trousers', body_pos, prims[('Q_Body',0)][1]+prims[('Q_Body',1)][1], thresh=0.008)
penetration_report('Q_Hood', hood_pos, 'Q_Hoodie[0]', hoodie_pos, hoodie_nrm, thresh=0.01)
penetration_report('Q_HoodieDetails', prims[('Q_HoodieDetails',0)][0], 'Q_Hoodie[0]', hoodie_pos, hoodie_nrm, thresh=0.012)

print()
print("="*70)
print("HOODIE RIB / DETAILS PLACEMENT")
for p in rib_pos[:8]:
    pass
( x0,x1),(y0,y1),(z0,z1) = bbox(rib_pos)
print(f"  Q_Hoodie[1] rib bbox x[{x0:.3f},{x1:.3f}] y[{y0:.3f},{y1:.3f}] z[{z0:.3f},{z1:.3f}]")
rib_cuffs = [p for p in rib_pos if p[1] < 0.9]     # low = cuffs or waistband
rib_top = [p for p in rib_pos if p[1] >= 0.9]
print(f"  rib verts y<0.9: {len(rib_cuffs)}, y>=0.9: {len(rib_top)}")
# separate cuffs (far from center x) vs waistband (near center)
cuffs = [p for p in rib_cuffs if abs(p[0]) > 0.25]
waist = [p for p in rib_cuffs if abs(p[0]) <= 0.25]
if cuffs:
    (a,b_),(c,d),(e,f) = bbox(cuffs)
    print(f"  cuff candidates (|x|>0.25): {len(cuffs)} bbox x[{a:.3f},{b_:.3f}] y[{c:.3f},{d:.3f}] z[{e:.3f},{f:.3f}]")
if waist:
    (a,b_),(c,d),(e,f) = bbox(waist)
    print(f"  waistband candidates: {len(waist)} bbox x[{a:.3f},{b_:.3f}] y[{c:.3f},{d:.3f}] z[{e:.3f},{f:.3f}]")
det_pos = prims[('Q_HoodieDetails',0)][0]
(a,b_),(c,d),(e,f) = bbox(det_pos)
print(f"  Q_HoodieDetails bbox x[{a:.3f},{b_:.3f}] y[{c:.3f},{d:.3f}] z[{e:.3f},{f:.3f}]")

print()
print("="*70)
print("Q_POSE_PREVIEW: single key vs node rest rotation")
def quat_angle(q1, q2):
    dot = sum(a*b for a, b in zip(q1, q2))
    n1 = math.sqrt(sum(a*a for a in q1)); n2 = math.sqrt(sum(b*b for b in q2))
    dot = max(-1.0, min(1.0, dot/(n1*n2)))
    return 2*math.degrees(math.acos(dot))

anim = next(a for a in g['animations'] if a['name'] == 'Q_Pose_Preview')
for ch in anim['channels']:
    ni = ch['target']['node']
    rest = nodes[ni].get('rotation', [0,0,0,1])
    vals, _ = read_acc(anim['samplers'][ch['sampler']]['output'])
    ang = quat_angle(rest, vals[0])
    if ang > 0.05:
        print(f"  {nodes[ni]['name']}: key differs from rest by {ang:.2f} deg")
print("  (bones not listed stay exactly at rest)")

print()
print("="*70)
print("WEIGHT BLEND QUALITY AT CLOTH JOINTS (Q_Hoodie[0])")
# For each hoodie vertex, top weight; find verts spanning shoulder/elbow
mesh = next(m for m in g['meshes'] if m['name']=='Q_Hoodie')
prim = mesh['primitives'][0]
jacc, _ = read_acc(prim['attributes']['JOINTS_0'])
wacc, _ = read_acc(prim['attributes']['WEIGHTS_0'])
skin = g['skins'][0]
bone_names = [nodes[j].get('name') for j in skin['joints']]
pos0, _, _, _, _ = get_prim('Q_Hoodie', 0)
buckets = defaultdict(list)
for vi in range(len(jacc)):
    js = jacc[vi]; ws = wacc[vi]
    top = sorted(zip(ws, js), reverse=True)[:2]
    pair = tuple(sorted(bone_names[j] for w, j in top if w > 0.01))
    buckets[pair].append(pos0[vi])
print("  top-2 bone pair -> vert count (Q_Hoodie[0]):")
for pair, vs in sorted(buckets.items(), key=lambda kv: -len(kv[1])):
    print(f"    {pair}: {len(vs)}")
