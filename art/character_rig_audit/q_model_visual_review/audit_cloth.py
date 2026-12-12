#!/usr/bin/env python3
"""Verify Q clothing/shoulder issues geometrically + LBS deformation sim + renders."""
import json, math, struct
from collections import defaultdict
import numpy as np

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

g, b = parse_glb('assets/models/q/new-Q.glb')
nodes = g['nodes']

def read_acc(idx):
    acc = g['accessors'][idx]
    if 'bufferView' not in acc:
        return np.zeros((0, 4))
    view = g['bufferViews'][acc['bufferView']]
    width = {'SCALAR':1,'VEC2':2,'VEC3':3,'VEC4':4,'MAT4':16}[acc['type']]
    code = {5120:'b',5121:'B',5122:'h',5123:'H',5125:'I',5126:'f'}[acc['componentType']]
    dtype = np.dtype('<' + {'b':'i1','B':'u1','h':'i2','H':'u2','I':'u4','f':'f4'}[code])
    size = dtype.itemsize
    stride = view.get('byteStride') or width*size
    start = view.get('byteOffset', 0) + acc.get('byteOffset', 0)
    out = np.zeros((acc['count'], width))
    for i in range(acc['count']):
        out[i] = struct.unpack_from('<' + code*width, b, start + i*stride)
    return out

def quat_mat(q):
    x, y, z, w = q
    n = math.sqrt(x*x+y*y+z*z+w*w) or 1.0
    x, y, z, w = x/n, y/n, z/n, w/n
    return np.array([
        [1-2*(y*y+z*z), 2*(x*y-z*w), 2*(x*z+y*w)],
        [2*(x*y+z*w), 1-2*(x*x+z*z), 2*(y*z-x*w)],
        [2*(x*z-y*w), 2*(y*z+x*w), 1-2*(x*x+y*y)]])

def trs_mat4(node):
    t = node.get('translation', [0,0,0]); r = node.get('rotation', [0,0,0,1]); s = node.get('scale', [1,1,1])
    M = np.eye(4)
    M[:3,:3] = quat_mat(r) @ np.diag(s)
    M[:3,3] = t
    return M

parent = {i: None for i in range(len(nodes))}
children = defaultdict(list)
for i, n in enumerate(nodes):
    for c in n.get('children', []):
        parent[c] = i
        children[i].append(c)

G_rest = {}
def compute_global(i, acc=None):
    M = trs_mat4(nodes[i]) if acc is None else acc @ trs_mat4(nodes[i])
    G_rest[i] = M
    for c in children[i]:
        compute_global(c, M)
for i in range(len(nodes)):
    if parent[i] is None:
        compute_global(i)

skin = g['skins'][0]
joints = skin['joints']
ibm = read_acc(skin['inverseBindMatrices']).reshape(-1, 4, 4)  # column-major per mat
ibm = np.transpose(ibm, (0, 2, 1))  # to row-major
bone_names = [nodes[j].get('name') for j in joints]
bidx = {n: k for k, n in enumerate(bone_names)}

print("BONE WORLD REST (correct):")
for n in ['Pelvis','Spine','Spine_01','Spine_02','Chest','Neck','Head','Clavicle_L','UpperArm_L','Forearm_L','Hand_L','Thigh_L','Shin_L','Foot_L']:
    j = joints[bidx[n]]
    p = G_rest[j][:3, 3]
    print(f"  {n:12s} ({p[0]:+.3f}, {p[1]:.3f}, {p[2]:+.3f})")

# ---- collect meshes in world (mesh nodes have identity under Q_Armature) ----
mesh_world = {}
for mn in ['Q_Body','Q_Hoodie','Q_Hood','Q_HoodieDetails','Q_Hair','Q_Head','Q_Hands','Q_Feet','Q_Eyes']:
    mesh = next(m for m in g['meshes'] if m['name'] == mn)
    for pi, prim in enumerate(mesh['primitives']):
        pos = read_acc(prim['attributes']['POSITION'])[:, :3]
        nrm = read_acc(prim['attributes'].get('NORMAL', 0))[:, :3] if 'NORMAL' in prim['attributes'] else None
        idx = read_acc(prim['indices'])[:, 0].astype(int)
        js = read_acc(prim['attributes']['JOINTS_0'])[:, :4].astype(int) if 'JOINTS_0' in prim['attributes'] else None
        ws = read_acc(prim['attributes']['WEIGHTS_0'])[:, :4] if 'WEIGHTS_0' in prim['attributes'] else None
        mesh_world[(mn, pi)] = dict(pos=pos, nrm=nrm, idx=idx, js=js, ws=ws)

body = np.vstack([mesh_world[('Q_Body',0)]['pos'], mesh_world[('Q_Body',1)]['pos']])
hoodie = mesh_world[('Q_Hoodie',0)]['pos']
hoodie_n = mesh_world[('Q_Hoodie',0)]['nrm']

print()
print("="*70)
print("A. SHOULDER GAP ANALYSIS (rest): skin exposed where hoodie should cover")
# shoulder cap region: y in [1.40,1.60], |x| in [0.10,0.60] excluding neck column |x|<0.10
mask = (body[:,1] > 1.40) & (body[:,1] < 1.62) & (np.abs(body[:,0]) > 0.10)
exposed = body[mask]
print(f"  body verts in shoulder-cap region: {len(exposed)}")
d = np.sqrt(((exposed[:,None,:]-hoodie[None,:,:])**2).sum(-1)).min(1)
print(f"  their distance to nearest hoodie vert: min={d.min():.4f} median={np.median(d):.4f} max={d.max():.4f}")
print(f"  verts >0.02m from any hoodie geometry: {(d>0.02).sum()}/{len(exposed)}")
far = exposed[d > 0.02]
if len(far):
    print(f"  exposed-skin bbox: x[{far[:,0].min():.3f},{far[:,0].max():.3f}] "
          f"y[{far[:,1].min():.3f},{far[:,1].max():.3f}] z[{far[:,2].min():.3f},{far[:,2].max():.3f}]")
# body verts ABOVE the hoodie's top boundary y>1.475 in arm area
arm = body[(np.abs(body[:,0]) > 0.12) & (body[:,1] > 1.475)]
print(f"  skin verts with y>1.475 outside neck column: {len(arm)} "
      f"(x range {arm[:,0].min():.3f}..{arm[:,0].max():.3f})" if len(arm) else "  none")

print()
print("="*70)
print("B. HOODIE FLIPPED-NORMAL FACES")
for key in [('Q_Hoodie',0), ('Q_Head',0)]:
    m = mesh_world[key]
    pos, nrm, idx = m['pos'], m['nrm'], m['idx']
    for t in range(0, len(idx), 3):
        a, bb, c = idx[t], idx[t+1], idx[t+2]
        fn = np.cross(pos[bb]-pos[a], pos[c]-pos[a])
        if (fn * nrm[a]).sum() < -1e-9:
            cen = (pos[a]+pos[bb]+pos[c])/3
            print(f"  {key[0]}[{key[1]}] tri center ({cen[0]:+.3f},{cen[1]:.3f},{cen[2]:+.3f})")

print()
print("="*70)
print("C. WEIGHTED BONE PAIRS BY REGION (Q_Hoodie[0])")
m = mesh_world[('Q_Hoodie',0)]
pos, js, ws = m['pos'], m['js'], m['ws']
def region(v):
    x, y, z = v
    if abs(x) > 0.30: return 'sleeve'
    if y > 1.35: return 'upper-chest/shoulder'
    if y > 1.15: return 'chest'
    return 'belly/hem'
reg_pairs = defaultdict(lambda: defaultdict(int))
for i in range(len(pos)):
    top = sorted(zip(ws[i], js[i]), reverse=True)[:2]
    pair = tuple(sorted(bone_names[j] for w, j in top if w > 0.01))
    reg_pairs[region(pos[i])][pair] += 1
for r, pairs in reg_pairs.items():
    print(f"  {r}: {dict(sorted(pairs.items(), key=lambda kv:-kv[1]))}")

print()
print("="*70)
print("D. LBS DEFORMATION SIM")

def euler_xyz_deg(v):
    rx, ry, rz = [math.radians(a) for a in v]
    cx, sx = math.cos(rx), math.sin(rx)
    cy, sy = math.cos(ry), math.sin(ry)
    cz, sz = math.cos(rz), math.sin(rz)
    Rx = np.array([[1,0,0],[0,cx,-sx],[0,sx,cx]])
    Ry = np.array([[cy,0,sy],[0,1,0],[-sy,0,cy]])
    Rz = np.array([[cz,-sz,0],[sz,cz,0],[0,0,1]])
    return Rz @ Ry @ Rx

def pose_globals(offsets_deg):
    """offsets: bone name -> euler degrees applied on top of rest (local)."""
    G = {}
    def rec(i, parentM):
        M = trs_mat4(nodes[i])
        name = nodes[i].get('name')
        if name in offsets_deg:
            R = np.eye(4); R[:3,:3] = euler_xyz_deg(offsets_deg[name])
            M = M @ R
        M = parentM @ M
        G[i] = M
        for c in children[i]:
            rec(c, M)
    for i in range(len(nodes)):
        if parent[i] is None:
            rec(i, np.eye(4))
    return G

def skin_mesh(mesh_key, G):
    m = mesh_world[mesh_key]
    if m['js'] is None:
        return m['pos']
    out = np.zeros_like(m['pos'])
    for i in range(len(m['pos'])):
        acc = np.zeros(3)
        for k in range(4):
            w = m['ws'][i, k]
            if w <= 0: continue
            j = m['js'][i, k]
            M = G[joints[j]] @ ibm[j]
            v = np.append(m['pos'][i], 1.0)
            acc += w * (M @ v)[:3]
        out[i] = acc
    return out

# walk at t=0.5 key values from q_motion.tres clip_tracks
walk_t05 = {
    'Thigh_L': (-14+(-26))/2 and [(-22.0),0,0],  # placeholder, replaced below
}
walk = {
    'Thigh_L': [-22.0, 0, 0],          # 0.5 key approx
    'Thigh_R': [20.0, 0, 0],
    'Shin_L': [5.0, 0, 0],
    'Shin_R': [12.0, 0, 0],
    'Foot_L': [-5.0, 0, 0],
    'Foot_R': [13.5, 0, 0],
    'UpperArm_L': [19.0, 0, 4],
    'UpperArm_R': [-24.0, 0, -5],
    'Forearm_L': [-9.0, 0, 0],
    'Forearm_R': [-30.0, 0, 0],
    'Spine': [1.0, -5.5, -2.0],
    'Chest': [0, -2.6, 0],
    'Head': [0, 3.5, 1.8],
}
posture = {
    'Forearm_L': [-6,0,0], 'Forearm_R': [-6,0,0], 'Head': [1,0,4], 'Neck': [3,0,0],
    'Spine': [-4.5,0,0], 'Thigh_L': [0,0,2.5], 'Thigh_R': [0,0,-2.5],
    'UpperArm_L': [0,0,-14], 'UpperArm_R': [0,0,14],
}
combined = {k: list(v) for k, v in posture.items()}
for k, v in walk.items():
    combined[k] = [combined.get(k,[0,0,0])[i] + v[i] for i in range(3)]

G_walk = pose_globals(combined)
hoodie_walk = skin_mesh(('Q_Hoodie',0), G_walk)
body_walk = skin_mesh(('Q_Body',0), G_walk)
body1_walk = skin_mesh(('Q_Body',1), G_walk)

# hem drag: hem verts = Q_Hoodie verts below y 0.98 with ('Pelvis','Thigh') pair
hem_idx = [i for i in range(len(pos)) if pos[i,1] < 0.985 and abs(pos[i,0]) < 0.26]
hem_disp = np.linalg.norm(hoodie_walk[hem_idx] - pos[hem_idx], axis=1)
print(f"  hoodie hem verts (y<0.985): {len(hem_idx)}  max displacement in walk-pose: {hem_disp.max():.4f} m  mean {hem_disp.mean():.4f} m")

# elbow crease: sleeve verts on left arm around elbow (between UpperArm_L and Forearm_L world)
elb = G_rest[joints[bidx['Forearm_L']]] @ ibm[bidx['Forearm_L']]  # not needed; use geometry
fa = G_rest[joints[bidx['Forearm_L']]] @ np.array([0,0,0,1.0])
ua = G_rest[joints[bidx['UpperArm_L']]] @ np.array([0,0,0,1.0])
elbow_pt = (fa[:3] + G_rest[joints[bidx['Hand_L']]] [:3,3]) / 2  # approx mid forearm? no: elbow = Forearm origin
elbow_pt = G_rest[joints[bidx['Forearm_L']]] [:3,3]
sleeveL = [i for i in range(len(pos)) if pos[i,0] > 0.30]
r = np.linalg.norm(pos[sleeveL] - elbow_pt, axis=1)
near = [sleeveL[i] for i in range(len(sleeveL)) if r[i] < 0.09]
disp = {}
for i in near:
    disp[i] = np.linalg.norm(hoodie_walk[i] - pos[i])
if near:
    vals = np.array(list(disp.values()))
    print(f"  left sleeve verts within 9cm of elbow ({elbow_pt.round(3)}): {len(near)}")
    print(f"  their walk-pose displacement: min={vals.min():.4f} max={vals.max():.4f} std={vals.std():.4f}")

# shoulder discontinuity: verts near shoulder seam, displacement magnitude vs neighbors
sh_pt = G_rest[joints[bidx['UpperArm_L']]] [:3,3]
near_sh = [i for i in range(len(pos)) if np.linalg.norm(pos[i]-sh_pt) < 0.12]
d_sh = np.array([np.linalg.norm(hoodie_walk[i]-pos[i]) for i in near_sh])
print(f"  hoodie verts within 12cm of UpperArm_L head {sh_pt.round(3)}: {len(near_sh)}  disp max={d_sh.max():.4f}")

# talk gesture extreme: Forearm_R -72 (from Q_Casual span), UpperArm_R +45
talk = {'UpperArm_R': [45,0,0], 'Forearm_R': [-72,0,0], 'Hand_R': [38,0,0]}
G_talk = pose_globals(talk)
hoodie_talk = skin_mesh(('Q_Hoodie',0), G_talk)
armR = [i for i in range(len(pos)) if pos[i,0] < -0.30]
d_talk = np.linalg.norm(hoodie_talk[armR] - pos[armR], axis=1)
print(f"  right-sleeve verts: {len(armR)}  talk-gesture displacement max={d_talk.max():.4f}")

# thigh-blended hem verts specifically
thigh_idx = [i for i in range(len(pos)) if 'Thigh' in bone_names[js[i][np.argmax(ws[i])]] or
             any('Thigh' in bone_names[js[i][k]] and ws[i][k] > 0.01 for k in range(4))]
if thigh_idx:
    d_th = np.linalg.norm(hoodie_walk[thigh_idx] - pos[thigh_idx], axis=1)
    print(f"  thigh-blended hoodie verts: {len(thigh_idx)} at y {pos[thigh_idx][:,1].min():.3f}-{pos[thigh_idx][:,1].max():.3f}")
    print(f"  their walk displacement: max={d_th.max():.4f} mean={d_th.mean():.4f}")
    # isolate thigh contribution: re-pose with thigh offsets only
    G_thigh = pose_globals({'Thigh_L': [-22.0,0,2.5], 'Thigh_R': [20.0,0,-2.5]})
    hoodie_th = skin_mesh(('Q_Hoodie',0), G_thigh)
    d_only = np.linalg.norm(hoodie_th[thigh_idx] - pos[thigh_idx], axis=1)
    print(f"  thigh-ONLY motion displacement of those verts: max={d_only.max():.4f} mean={d_only.mean():.4f}")

# shoulder-seam discontinuity: pairs of nearby hoodie verts with large displacement difference
from itertools import combinations
sh = [i for i in range(len(pos)) if np.linalg.norm(pos[i]-sh_pt) < 0.14]
max_jump, pair = 0, None
for a, c in combinations(sh, 2):
    dgeo = np.linalg.norm(pos[a]-pos[c])
    if 0.004 < dgeo < 0.035:
        jump = abs(np.linalg.norm(hoodie_walk[a]-pos[a]) - np.linalg.norm(hoodie_walk[c]-pos[c]))
        if jump > max_jump:
            max_jump, pair = jump, (a, c)
print(f"  max displacement jump between neighbouring shoulder verts (4-35mm apart): {max_jump:.4f} m")
if pair:
    a, c = pair
    print(f"    between {pos[a].round(3)} [{bone_names[js[a][0]]}/{bone_names[js[a][1]]}] and {pos[c].round(3)} [{bone_names[js[c][0]]}/{bone_names[js[c][1]]}]")

np.save('/tmp/hoodie_walk.npy', hoodie_walk)
np.save('/tmp/body_walk.npy', body_walk)

print()
print("="*70)
print("E. RENDERS")
import matplotlib
matplotlib.use('Agg')
import matplotlib.pyplot as plt
from mpl_toolkits.mplot3d.art3d import Poly3DCollection

colors = {
    'Q_Body': ['#c98f6e', '#24304d'],
    'Q_Hoodie': ['#4a6b39', '#8a6a2c'],
    'Q_Hood': ['#4a6b39'],
    'Q_HoodieDetails': ['#4a6b39'],
    'Q_Hair': ['#1a1420'],
    'Q_Head': ['#c98f6e', '#1a1420', '#3a1512'],
    'Q_Hands': ['#c98f6e'],
    'Q_Feet': ['#1c1210', '#6b5236'],
    'Q_Eyes': ['#b8a47e', '#0a0604', '#050403'],
}

def render(fname, title, positions, elev, azim, xlim=None, ylim=None, zlim=None):
    # merge all triangles into ONE collection so matplotlib depth-sorts correctly
    all_tris, all_cols = [], []
    for (mn, pi), m in mesh_world.items():
        pos_ = positions.get((mn, pi), m['pos'])
        idx = m['idx']
        tris = pos_[idx].reshape(-1,3,3)
        n = np.cross(tris[:,1]-tris[:,0], tris[:,2]-tris[:,0])
        ln = np.linalg.norm(n, axis=1); ln[ln==0] = 1
        n = n / ln[:,None]
        light = np.clip((n * np.array([0.35,0.55,0.75])).sum(1), 0.08, 1.0)
        col = colors[mn][pi]
        rgb = np.array([int(col[1:3],16), int(col[3:5],16), int(col[5:7],16)])/255
        shade = (rgb[None,:] * (0.35 + 0.65*light[:,None]))
        all_tris.append(tris); all_cols.append(shade)
    tris = np.vstack(all_tris); shade = np.vstack(all_cols)
    tris_mpl = np.stack([tris[:,:,0], -tris[:,:,2], tris[:,:,1]], axis=2)
    fig = plt.figure(figsize=(7, 10), dpi=110)
    ax = fig.add_subplot(111, projection='3d')
    pc = Poly3DCollection(tris_mpl, facecolors=shade, edgecolors='none')
    ax.add_collection3d(pc)
    ax.set_xlim(xlim or (-0.8, 0.8))
    ax.set_ylim(ylim or (-0.45, 0.45))
    ax.set_zlim(zlim or (-0.05, 1.85))
    ax.view_init(elev=elev, azim=azim)
    ax.set_box_aspect((1.6, 0.9, 1.9))
    ax.set_title(title)
    ax.set_axis_off()
    fig.savefig(fname, bbox_inches='tight')
    plt.close(fig)
    print("  wrote", fname)

rest_pos = {k: v['pos'] for k, v in mesh_world.items()}
walk_pos = dict(rest_pos)
for k in list(walk_pos):
    if k in (('Q_Hoodie',0),):
        walk_pos[k] = hoodie_walk
    if k == ('Q_Body',0):
        walk_pos[k] = body_walk
    if k == ('Q_Body',1):
        walk_pos[k] = body1_walk
    if k in (('Q_Hands',0),('Q_Feet',0),('Q_Feet',1),('Q_Head',0),('Q_Head',1),('Q_Head',2),('Q_Hair',0),('Q_Hood',0),('Q_HoodieDetails',0),('Q_Hoodie',1)) or k[0]=='Q_Eyes':
        walk_pos[k] = skin_mesh(k, G_walk)

render('/tmp/q_rest_front.png', 'Q rest - front', rest_pos, 5, -90)
render('/tmp/q_rest_side.png', 'Q rest - side (from +X)', rest_pos, 5, 0)
render('/tmp/q_walk_front.png', 'Q walk-pose t=0.5 - front', walk_pos, 5, -90)
render('/tmp/q_walk_side.png', 'Q walk-pose t=0.5 - side', walk_pos, 5, 0)
render('/tmp/q_shoulder.png', 'Shoulder close-up (front, rest)', rest_pos, 10, -90,
       xlim=(-0.5, 0.5), ylim=(-0.35, 0.35), zlim=(1.25, 1.75))
render('/tmp/q_shoulder_walk.png', 'Shoulder close-up (front, walk t=0.5)', walk_pos, 10, -90,
       xlim=(-0.5, 0.5), ylim=(-0.35, 0.35), zlim=(1.25, 1.75))
render('/tmp/q_back.png', 'Q rest - back', rest_pos, 5, 90)
render('/tmp/q_quarter.png', 'Q rest - three-quarter', rest_pos, 12, -60)
render('/tmp/q_walk_back.png', 'Q walk-pose t=0.5 - back', walk_pos, 5, 90)
render('/tmp/q_hem_walk.png', 'Hem/hip close-up (front, walk)', walk_pos, 10, -90,
       xlim=(-0.35, 0.35), ylim=(-0.3, 0.3), zlim=(0.75, 1.30))
