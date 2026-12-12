#!/usr/bin/env python3
"""Deep audit of the production Q GLB: skinning, bind, animations, clothing geometry."""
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

# ---------- node hierarchy & rest transforms ----------
def trs(node):
    t = node.get('translation',[0,0,0])
    r = node.get('rotation',[0,0,0,1])
    s = node.get('scale',[1,1,1])
    return t, r, s

def mat_mul(A, B):
    return [[sum(A[i][k]*B[k][j] for k in range(4)) for j in range(4)] for i in range(4)]

def quat_to_mat(q):
    x,y,z,w = q
    n = math.sqrt(x*x+y*y+z*z+w*w) or 1.0
    x,y,z,w = x/n, y/n, z/n, w/n
    return [
        [1-2*(y*y+z*z), 2*(x*y-z*w), 2*(x*z+y*w), 0],
        [2*(x*y+z*w), 1-2*(x*x+z*z), 2*(y*z-x*w), 0],
        [2*(x*z-y*w), 2*(y*z+x*w), 1-2*(x*x+y*y), 0],
        [0,0,0,1],
    ]

def trs_mat(node):
    t, r, s = trs(node)
    R = quat_to_mat(r)
    M = [[R[i][j]*s[j] for j in range(3)] + [0] for i in range(3)]
    M.append([0,0,0,1])
    M[0][3], M[1][3], M[2][3] = t
    return M

parent = {i: None for i in range(len(nodes))}
children = defaultdict(list)
for i, n in enumerate(nodes):
    for c in n.get('children', []):
        parent[c] = i
        children[i].append(c)

global_rest = {}
def compute_global(i, acc=None):
    M = trs_mat(nodes[i]) if acc is None else mat_mul(acc, trs_mat(nodes[i]))
    global_rest[i] = M
    for c in children[i]:
        compute_global(c, M)
for i in range(len(nodes)):
    if parent[i] is None:
        compute_global(i)

skin = g['skins'][0]
joints = skin['joints']
ibm_data, _ = read_acc(skin['inverseBindMatrices'])
def mat4(flat):
    # glTF matrices are column-major
    return [[flat[c*4+r] for c in range(4)] for r in range(4)]

print("="*70)
print("1. BIND / INVERSE-BIND CONSISTENCY (global_rest * inverseBind should be I)")
worst = 0.0
worst_joint = None
for k, j in enumerate(joints):
    G = global_rest[j]
    I = mat4(ibm_data[k])
    P = mat_mul(G, I)
    err = 0.0
    for r in range(4):
        for c in range(4):
            err = max(err, abs(P[r][c] - (1.0 if r == c else 0.0)))
    if err > worst:
        worst, worst_joint = err, nodes[j].get('name')
print(f"  max |global*inverseBind - I| = {worst:.3e}  (worst joint: {worst_joint})")

print("="*70)
print("2. PER-PRIM SKINNING AUDIT")
bone_names = [nodes[j].get('name') for j in joints]
mesh_bone_use = defaultdict(lambda: defaultdict(int))  # mesh -> bone -> vert count
for mesh in g['meshes']:
    for pi, prim in enumerate(mesh['primitives']):
        attrs = prim['attributes']
        acc_pos, _ = read_acc(attrs['POSITION'])
        n = len(acc_pos)
        jacc, _ = read_acc(attrs.get('JOINTS_0'))
        wacc, _ = read_acc(attrs.get('WEIGHTS_0'))
        w1 = attrs.get('WEIGHTS_1')
        maxinf_dist = defaultdict(int)
        sum_err = 0.0
        zerow = 0
        bone_counts = defaultdict(int)
        for vi in range(n):
            ws = wacc[vi]
            js = jacc[vi]
            s = sum(ws)
            sum_err = max(sum_err, abs(s - 1.0))
            if s <= 1e-6:
                zerow += 1
            inf = sum(1 for w in ws if w > 0.01)
            maxinf_dist[inf] += 1
            for jj, w in zip(js, ws):
                if w > 0.01:
                    bone_counts[bone_names[jj]] += 1
                    mesh_bone_use[mesh['name']][bone_names[jj]] += 1
        mat = g['materials'][prim['material']]['name'] if 'material' in prim else None
        has_n = 'NORMAL' in attrs
        has_uv = 'TEXCOORD_0' in attrs
        print(f"  {mesh['name']}[{pi}] {mat}: verts={n} NORMAL={has_n} UV={has_uv} "
              f"max|sum-1|={sum_err:.2e} zero-weight={zerow}")
        print(f"      influences/vert dist: {dict(sorted(maxinf_dist.items()))}")
        print(f"      bones used ({len(bone_counts)}): {dict(sorted(bone_counts.items(), key=lambda kv:-kv[1]))}")

print("="*70)
print("3. MESH -> BONE COVERAGE CROSS-CHECK (spillover)")
for mname, use in mesh_bone_use.items():
    print(f"  {mname}: {sorted(use.keys())}")

print("="*70)
print("4. ANIMATION AUDIT")
for anim in g.get('animations', []):
    print(f"  -- {anim['name']}: {len(anim['channels'])} channels")
    moving = []
    for ch in anim['channels']:
        node_i = ch['target']['node']
        path = ch['target']['path']
        smp = anim['samplers'][ch['sampler']]
        keys, kacc = read_acc(smp['input'])
        vals, _ = read_acc(smp['output'])
        t0, t1 = keys[0][0], keys[-1][0]
        interp = smp.get('interpolation', 'LINEAR')
        name = nodes[node_i].get('name')
        if path == 'rotation':
            # quaternion span: angle between first and each key
            q0 = vals[0]
            n0 = math.sqrt(sum(v*v for v in q0)) or 1
            maxang = 0.0
            qnorm_bad = 0.0
            for q in vals:
                nn = math.sqrt(sum(v*v for v in q))
                qnorm_bad = max(qnorm_bad, abs(nn - 1.0))
                dot = sum(a*b for a, b in zip(q0, q)) / (n0*nn)
                dot = max(-1.0, min(1.0, dot))
                maxang = max(maxang, 2*math.degrees(math.acos(dot)))
            loop = math.dist(vals[0], vals[-1])
            print(f"     {name}.{path}: keys={len(keys)} t=[{t0:.2f},{t1:.2f}] {interp} "
                  f"rot-span={maxang:.2f}deg qnorm-err={qnorm_bad:.2e} first-last-dist={loop:.2e}")
            if maxang > 0.5:
                moving.append(name)
        elif path == 'translation':
            xs = [v[0] for v in vals]; ys = [v[1] for v in vals]; zs = [v[2] for v in vals]
            span = max(max(xs)-min(xs), max(ys)-min(ys), max(zs)-min(zs))
            print(f"     {name}.{path}: keys={len(keys)} t=[{t0:.2f},{t1:.2f}] {interp} "
                  f"span={span:.4f}m first-last-dist={math.dist(vals[0],vals[-1]):.2e}")
            if span > 1e-4:
                moving.append(name)
        elif path == 'scale':
            print(f"     {name}.{path}: keys={len(keys)} values[0]={vals[0]}")
        elif path == 'weights':
            n_tgt = len(nodes[node_i].get('mesh') and g['meshes'][nodes[node_i]['mesh']].get('meshes', []) or [])
            print(f"     {name}.weights: keys={len(keys)} out-count={len(vals)} stride={len(vals[0]) if vals else 0} "
                  f"t=[{t0:.2f},{t1:.2f}] {interp}")
    print(f"     moving targets: {moving}")
    # loop closure of whole clip
    first_last_ok = True

print("="*70)
print("5. REST-HELD BONES PER CLIP (bones never targeted by any channel)")
for anim in g.get('animations', []):
    targeted = set()
    for ch in anim['channels']:
        targeted.add(nodes[ch['target']['node']].get('name'))
    held = [n for n in bone_names if n not in targeted]
    print(f"  {anim['name']}: {len(targeted)} targeted / {len(held)} held at rest")
    if anim['name'] != 'Q_Pose_Preview':
        print(f"      held: {held}")

print("="*70)
print("6. MATERIALS")
for m in g.get('materials', []):
    pbr = m.get('pbrMetallicRoughness', {})
    print(f"  {m['name']}: baseColor={pbr.get('baseColorFactor')} "
          f"tex={'baseColorTexture' in pbr} metallic={pbr.get('metallicFactor')} "
          f"rough={pbr.get('roughnessFactor')} doubleSided={m.get('doubleSided')} "
          f"alphaMode={m.get('alphaMode','OPAQUE')}")
