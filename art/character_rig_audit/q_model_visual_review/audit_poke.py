#!/usr/bin/env python3
"""Point-to-triangle poke-through & exposed-skin area on Q (rest + walk pose)."""
import numpy as np, math

exec(open(__import__("pathlib").Path(__file__).parent / "audit_cloth.py").read().split("print(\"A. SHOULDER GAP")[0])  # loaders, G_rest, ibm, mesh_world, bone_names, bidx, joints

def point_tri_dist(P, A, B, C):
    # vectorized point-to-triangle distance for one triangle, many points
    AB = B - A; AC = C - A; AP = P - A
    d1 = (AB*AP).sum(1); d2 = (AC*AP).sum(1)
    BP = P - B; d3 = (AB*BP).sum(1); d4 = (AC*BP).sum(1)
    CP = P - C; d5 = (AB*CP).sum(1); d6 = (AC*CP).sum(1)
    vc = d1*d4 - d3*d2
    vb = d5*d2 - d1*d6
    va = d3*d6 - d5*d4
    denom = va + vb + vc
    v = np.zeros(len(P)); w = np.zeros(len(P))
    # region checks
    m = (d1 <= 0) & (d2 <= 0); A_pt = m
    m2 = (~A_pt) & (d3 >= 0) & (d4 <= d3); B_pt = m2
    m3 = (~A_pt) & (~B_pt) & (d6 >= 0) & (d5 <= d6); C_pt = m3
    m4 = (~A_pt) & (~B_pt) & (~C_pt) & (vc <= 0) & (d1 >= 0) & (d3 <= 0)
    m5 = (~A_pt) & (~B_pt) & (~C_pt) & (m4 == False) & (vb <= 0) & (d2 >= 0) & (d6 <= 0)
    m6 = (~A_pt) & (~B_pt) & (~C_pt) & (m4 == False) & (m5 == False) & (va <= 0) & ((d4-d3) >= 0) & ((d5-d6) >= 0)
    m7 = (~A_pt) & (~B_pt) & (~C_pt) & (m4 == False) & (m5 == False) & (m6 == False)
    Q = np.zeros_like(P)
    Q[A_pt] = A
    Q[B_pt] = B
    Q[C_pt] = C
    if m4.any():
        t = (d1[m4] / (d1[m4] - d3[m4]))[:, None]
        Q[m4] = A + t*AB
    if m5.any():
        t = (d2[m5] / (d2[m5] - d6[m5]))[:, None]
        Q[m5] = A + t*AC
    if m6.any():
        t = ((d4[m6]-d3[m6]) / ((d4[m6]-d3[m6]) + (d5[m6]-d6[m6])))[:, None]
        Q[m6] = B + t*(C-B)
    if m7.any():
        dd = denom[m7]
        vv = (vb[m7]/dd)[:, None]; ww = (vc[m7]/dd)[:, None]
        Q[m7] = A + vv*AB + ww*AC
    return np.linalg.norm(P - Q, axis=1), Q

def analyze(tag, pos_body, pos_hoodie, tri_hoodie, nrm_tri, thresh=0.002):
    P = pos_body
    best_d = np.full(len(P), 1e9)
    best_q = np.zeros_like(P)
    best_t = np.zeros(len(P), dtype=int)
    for t in range(len(tri_hoodie)):
        A, B, C = tri_hoodie[t]
        d, Q = point_tri_dist(P, A, B, C)
        closer = d < best_d
        best_d[closer] = d[closer]
        best_q[closer] = Q[closer]
        best_t[closer] = t
    n = nrm_tri[best_t]
    rel = P - best_q
    sign = (rel * n).sum(1)
    outside = sign > thresh
    inside = sign < -thresh
    near = (np.abs(sign) <= thresh)
    print(f"  [{tag}] body pts: {len(P)}")
    print(f"    poking OUTSIDE hoodie (>{thresh*1000:.0f}mm past shell): {outside.sum()}")
    print(f"    correctly under shell: {inside.sum()}, ambiguous: {near.sum()}")
    if outside.sum():
        op = P[outside]
        print(f"    poke-through pts bbox x[{op[:,0].min():.3f},{op[:,0].max():.3f}] "
              f"y[{op[:,1].min():.3f},{op[:,1].max():.3f}] z[{op[:,2].min():.3f},{op[:,2].max():.3f}]")
        print(f"    max penetration depth above shell: {sign.max()*1000:.1f} mm")

# hoodie geometry (rest)
h = mesh_world[('Q_Hoodie',0)]
tri_h = h['pos'][h['idx']].reshape(-1,3,3)
fn = np.cross(tri_h[:,1]-tri_h[:,0], tri_h[:,2]-tri_h[:,0])
fn = fn / np.linalg.norm(fn, axis=1)[:,None]

body_skin = mesh_world[('Q_Body',0)]['pos']
body_tr = mesh_world[('Q_Body',1)]['pos']

print("REST POSE:")
analyze('skin+trousers vs hoodie shell', np.vstack([body_skin, body_tr]), h['pos'], tri_h, fn)

# also hood vs hair/head
hd = mesh_world[('Q_Hood',0)]
tri_hd = hd['pos'][hd['idx']].reshape(-1,3,3)
fn_hd = np.cross(tri_hd[:,1]-tri_hd[:,0], tri_hd[:,2]-tri_hd[:,0])
fn_hd = fn_hd / np.linalg.norm(fn_hd, axis=1)[:,None]

# uncovered skin area in the shoulder-cap region: body triangles whose centroid is in region
# and farther than 8mm from hoodie shell
P = body_skin
dmin = np.full(len(P), 1e9)
for t in range(len(tri_h)):
    A, B, C = tri_h[t]
    d, _ = point_tri_dist(P, A, B, C)
    dmin = np.minimum(dmin, d)
cap = (P[:,1] > 1.38) & (P[:,1] < 1.62) & (np.abs(P[:,0]) > 0.08)
print(f"  shoulder-cap skin verts: {cap.sum()}, of which >8mm from hoodie shell (uncovered): {(cap & (dmin>0.008)).sum()}")
un = P[cap & (dmin>0.008)]
if len(un):
    print(f"  uncovered skin verts bbox: x[{un[:,0].min():.3f},{un[:,0].max():.3f}] "
          f"y[{un[:,1].min():.3f},{un[:,1].max():.3f}] z[{un[:,2].min():.3f},{un[:,2].max():.3f}]")

# WALK pose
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
            acc += w * (M @ np.append(m['pos'][i], 1.0))[:3]
        out[i] = acc
    return out

walk = {
    'Thigh_L': [-22.0,0,2.5], 'Thigh_R': [20.0,0,-2.5], 'Shin_L': [5.0,0,0], 'Shin_R': [12.0,0,0],
    'UpperArm_L': [19.0,0,4-14], 'UpperArm_R': [-24.0,0,-5+14], 'Forearm_L': [-15.0,0,0], 'Forearm_R': [-36.0,0,0],
    'Spine': [-3.5,-5.5,-2.0], 'Chest': [0,-2.6,0], 'Neck':[3,0,0], 'Head': [1,3.5,5.8],
}
G = pose_globals(walk)
body_w = np.vstack([skin_mesh(('Q_Body',0), G), skin_mesh(('Q_Body',1), G)])
hoodie_w = skin_mesh(('Q_Hoodie',0), G)
tri_hw = hoodie_w[h['idx']].reshape(-1,3,3)
fnw = np.cross(tri_hw[:,1]-tri_hw[:,0], tri_hw[:,2]-tri_hw[:,0])
fnw = fnw / np.linalg.norm(fnw, axis=1)[:,None]
print("WALK POSE t=0.5:")
analyze('skin+trousers vs hoodie shell', body_w, hoodie_w, tri_hw, fnw)

# talk gesture extreme
talk = {'UpperArm_R': [45,0,14], 'Forearm_R': [-78,0,0], 'Hand_R': [38,0,0]}
Gt = pose_globals(talk)
body_t = np.vstack([skin_mesh(('Q_Body',0), Gt), skin_mesh(('Q_Body',1), Gt)])
hoodie_t = skin_mesh(('Q_Hoodie',0), Gt)
tri_ht = hoodie_t[h['idx']].reshape(-1,3,3)
fnt = np.cross(tri_ht[:,1]-tri_ht[:,0], tri_ht[:,2]-tri_ht[:,0])
fnt = fnt / np.linalg.norm(fnt, axis=1)[:,None]
print("TALK GESTURE (right arm raised/bent):")
analyze('skin+trousers vs hoodie shell', body_t, hoodie_t, tri_ht, fnt)
