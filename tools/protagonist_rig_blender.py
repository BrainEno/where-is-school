"""Blender half of tools/prepare_protagonist.py: fit the old protagonist rig to the
new textured mesh, decimate it, transfer skin weights, and export a staging GLB.

Run by prepare_protagonist.py, not by hand:

    blender --background --python tools/protagonist_rig_blender.py -- \
        <source_glb> <donor_glb> <staging_glb> <decimate_ratio>

The donor GLB contributes only its armature: the same 60 bone names, hierarchy and
order the shipped protagonist has always had, so `CharacterAnimation.bind()` and
the runtime manifest keep resolving the same names. Every bone head is then moved
to a landmark measured on the new mesh (see LANDMARKS below, glTF metres after the
mesh is scaled to the old protagonist's 1.7669 m height and shifted so its ankles
sit where the old model's ankles sit). The old armature's A-pose arms therefore
become the new mesh's hanging arms; finger bones keep plausible positions along
the modelled fingers but carry no skin weight (fingers ride the Hand bone rigidly,
as the tracked clips never move them separately).

Bone Heat weighting fails on this generated mesh (non-manifold shells: "failed to
find solution for one or more bones", every vertex left unweighted), and the mesh
is a soup of ~2000 disconnected islands, so surface-geodesic fields cannot reach
most vertices either. Weights are therefore computed from anatomical fields:
inverse distance to bone segments within the torso chain, each arm chain and each
leg chain, blended by smooth per-vertex membership functions (outboard of the
shoulder plane and out of the deep-back sector = arm; below the pelvis band =
leg), then smoothed along mesh edges. Plain nearest-segment distance used alone
reaches through the body — back vertices picked up upper-arm weights and tore
open when the arms raised overhead (ladder grip) — so membership, not distance,
decides which chain may claim a vertex, and distance only ranks bones inside it.
Eye, clavicle, root, IK and finger bones carry no weight: eye bones would drag
face skin during gaze leads, and clavicles never rotate in the clips, so shoulder
vertices belong to Chest/UpperArm. The result is verified by posing the rig
before export and, after install, by the Godot tests and captures.

Blender is a build tool only; nothing here is a runtime dependency. The staging
GLB still carries the source's 2048px PNGs and float weights: prepare_protagonist.py
re-encodes and quantizes it into the runtime budgets.
"""
import heapq
import os
import sys

import bpy
import numpy as np
from mathutils import Matrix, Vector

argv = sys.argv[sys.argv.index("--") + 1:]
SRC, DONOR, STAGING, RATIO = argv[0], argv[1], argv[2], float(argv[3])

TARGET_HEIGHT = 1.76688242  # the shipped protagonist's height, metres
FRONT_SHIFT = 0.185         # glTF +Z shift putting the new ankles at the old z

# A bone's tail is its local Y axis, so it must point at the anatomical
# continuation, not at whichever child happens to come first in export order.
# Root has five children (feet, hands, pelvis), Chest three (clavicles, neck)
# and Head two (eyes); for those the first file-order child is sideways or down,
# so the tail is pinned to the primary continuation or an explicit landmark.
TAIL_TARGET = {
    'Root': 'Pelvis',      # the rig hangs from the pelvis, not from a foot
    'Chest': 'Neck',       # the chest continues upward into the neck
}
HEAD_TAIL_UP = (0, 0.06, 0)  # glTF +Y from the head centre toward the crown

# Bone heads in glTF coordinates (x toward the character's left, y up from the
# sole, z forward) measured on the scaled new mesh: cross-sections at each height
# give the limb centres; the arms hang close to the torso, elbows a little behind
# the chest line, and the whole figure leans slightly forward of its feet, which
# the z values keep.
LAND_gltf = {
    'Root': (0, 0.88, 0.08), 'Pelvis': (0, 0.94, 0.08),
    'Spine': (0, 1.04, 0.09), 'Spine_01': (0, 1.14, 0.10),
    'Spine_02': (0, 1.24, 0.11), 'Chest': (0, 1.34, 0.12),
    'Neck': (0, 1.455, 0.15), 'Head': (0, 1.53, 0.17),
}
for _side, _suf in ((1, 'L'), (-1, 'R')):
    LAND_gltf[f'Clavicle_{_suf}'] = (0.05 * _side, 1.425, 0.12)
    LAND_gltf[f'UpperArm_{_suf}'] = (0.20 * _side, 1.40, 0.11)
    LAND_gltf[f'Forearm_{_suf}'] = (0.26 * _side, 1.13, 0.06)
    LAND_gltf[f'Hand_{_suf}'] = (0.31 * _side, 0.88, 0.05)
    LAND_gltf[f'Thigh_{_suf}'] = (0.09 * _side, 0.92, 0.06)
    LAND_gltf[f'Shin_{_suf}'] = (0.095 * _side, 0.50, 0.02)
    LAND_gltf[f'Foot_{_suf}'] = (0.10 * _side, 0.10, -0.015)
    LAND_gltf[f'Toe_{_suf}'] = (0.105 * _side, 0.035, 0.10)
    LAND_gltf[f'Eye_{_suf}'] = (0.035 * _side, 1.60, 0.30)
    LAND_gltf[f'IK_Foot_{_suf}'] = (0.10 * _side, 0.10, -0.015)
    LAND_gltf[f'IK_Hand_{_suf}'] = (0.31 * _side, 0.88, 0.05)
    _W = Vector(LAND_gltf[f'Hand_{_suf}'])
    _d = Vector((0.10 * _side, -0.19, 0.015)).normalized()
    for _fi, _fname in enumerate(['Index', 'Middle', 'Ring', 'Little']):
        # The lateral fan stays well behind the along-finger step: the Hand bone's
        # tail is the index base, and a sideways fan there reads as a posed hand
        # to CharacterAnimation's hanging-limb check.
        _lat = Vector((0.06 * _side, 0, 0.055)) * (_fi - 1.5) * 0.30
        _base = _W + _d * 0.06 + _lat
        _p1 = _base + _d * 0.05
        _p2 = _p1 + _d * 0.045 + Vector((0.01 * _side, 0, 0.004 * (_fi - 1.5)))
        LAND_gltf[f'{_fname}_01_{_suf}'] = tuple(_base)
        LAND_gltf[f'{_fname}_02_{_suf}'] = tuple(_p1)
        LAND_gltf[f'{_fname}_03_{_suf}'] = tuple(_p2)
    _tb = _W + Vector((0.03 * _side, -0.05, 0.045))
    LAND_gltf[f'Thumb_01_{_suf}'] = tuple(_tb)
    LAND_gltf[f'Thumb_02_{_suf}'] = tuple(_tb + Vector((0.035 * _side, -0.055, 0.02)))
    LAND_gltf[f'Thumb_03_{_suf}'] = tuple(_tb + Vector((0.06 * _side, -0.10, 0.03)))


def to_blender(g):
    return Vector((g[0], -g[2], g[1]))


def clean_scene():
    bpy.ops.object.select_all(action='SELECT')
    bpy.ops.object.delete(use_global=False)


clean_scene()
bpy.ops.import_scene.gltf(filepath=SRC)
mesh_obj = next(o for o in bpy.context.scene.objects if o.type == 'MESH')
mesh_obj.name = "Protagonist_Body"

dg = bpy.context.evaluated_depsgraph_get()
ev = mesh_obj.evaluated_get(dg)
pts = [ev.matrix_world @ Vector(c) for c in ev.bound_box]
mins = Vector((min(p.x for p in pts), min(p.y for p in pts), min(p.z for p in pts)))
maxs = Vector((max(p.x for p in pts), max(p.y for p in pts), max(p.z for p in pts)))
scale = TARGET_HEIGHT / (maxs.z - mins.z)
mesh_obj.scale = (scale, scale, scale)
# Blender -Y is glTF +Z, so the front shift is a negative Blender Y move.
mesh_obj.location = (0, -FRONT_SHIFT, -mins.z * scale)
bpy.context.view_layer.objects.active = mesh_obj
mesh_obj.select_set(True)
bpy.ops.object.transform_apply(location=True, rotation=True, scale=True)

# The source is thousands of disconnected shells (jacket panel, sleeves, body
# patches) that merely overlap. Weld vertices within 6 mm before decimating so
# touching shells share vertices at their junctions: weight smoothing can then
# propagate across a junction and the shells deform together instead of
# separating into gaps/ribbons when the arms raise (ladder grip).
import bmesh
_bm = bmesh.new()
_bm.from_mesh(mesh_obj.data)
_before = len(_bm.verts)
bmesh.ops.remove_doubles(_bm, verts=_bm.verts, dist=0.006)
_bm.to_mesh(mesh_obj.data)
_bm.free()
print(f"welded merge-by-distance: {len(mesh_obj.data.vertices)} verts (from {_before} in bmesh)")

mod = mesh_obj.modifiers.new("Decimate", 'DECIMATE')
mod.ratio = RATIO
mod.use_collapse_triangulate = True
bpy.ops.object.modifier_apply(modifier=mod.name)
me = mesh_obj.data
me.calc_loop_triangles()
print(f"decimated to ratio {RATIO}: {len(me.vertices)} verts, {len(me.loop_triangles)} tris")

bpy.ops.import_scene.gltf(filepath=DONOR)
arm_obj = next(o for o in bpy.context.scene.objects if o.type == 'ARMATURE')
for o in list(bpy.context.scene.objects):
    if o.type == 'MESH' and o is not mesh_obj:
        bpy.data.objects.remove(o, do_unlink=True)
for act in list(bpy.data.actions):
    bpy.data.actions.remove(act)
expected = set(LAND_gltf)
have = {b.name for b in arm_obj.data.bones}
if expected != have:
    raise SystemExit(f"donor armature bones differ from landmarks: missing={sorted(expected-have)} extra={sorted(have-expected)}")

bpy.context.view_layer.objects.active = arm_obj
arm_obj.select_set(True)
mesh_obj.select_set(False)
bpy.ops.object.mode_set(mode='EDIT')
eb = arm_obj.data.edit_bones
children = {}
for b in eb:
    if b.parent:
        children.setdefault(b.parent.name, []).append(b.name)
for b in eb:
    head = to_blender(LAND_gltf[b.name])
    if b.name in children:
        target = TAIL_TARGET.get(b.name)
        tail = to_blender(LAND_gltf[target]) if target is not None else None
        if tail is None:
            tail = to_blender(LAND_gltf[children[b.name][0]])
        if (tail - head).length < 0.01:
            tail = head + Vector((0, 0, 0.05))
    elif b.name == 'Head':
        tail = head + to_blender(HEAD_TAIL_UP)
    else:
        if b.parent and b.parent.name in LAND_gltf:
            d = head - to_blender(LAND_gltf[b.parent.name])
        else:
            d = Vector((0, 0, 1))
        if d.length < 1e-6:
            d = Vector((0, 0, -1))
        tail = head + d.normalized() * 0.06
    yaxis = (tail - head).normalized()
    ref = Vector((1, 0, 0)) if abs(yaxis.dot(Vector((1, 0, 0)))) < 0.9 else Vector((0, 1, 0))
    xaxis = (ref - yaxis * yaxis.dot(ref)).normalized()
    zaxis = xaxis.cross(yaxis)
    m = Matrix.Identity(4)
    m.col[0][:3] = xaxis
    m.col[1][:3] = yaxis
    m.col[2][:3] = zaxis
    m.col[3][:3] = head
    b.matrix = m
bpy.ops.object.mode_set(mode='OBJECT')

bpy.ops.object.select_all(action='DESELECT')
mesh_obj.select_set(True)
arm_obj.select_set(True)
bpy.context.view_layer.objects.active = arm_obj
bpy.ops.object.parent_set(type='OBJECT', keep_transform=True)
amod = mesh_obj.modifiers.new("Armature", 'ARMATURE')
amod.object = arm_obj

bone_names = [b.name for b in arm_obj.data.bones]
bidx = {n: i for i, n in enumerate(bone_names)}
V = np.array([tuple(v.co) for v in mesh_obj.data.vertices], dtype=np.float64)
X, Y = V[:, 0], V[:, 2]  # Blender x, and height
ZF = -V[:, 1]            # glTF forward
# Radial direction from the spine axis at the vertex's height: used to keep arm
# bones off the back and the front-centre of the torso (see seed/mask rules).
ZC = np.interp(Y, [0.94, 1.04, 1.14, 1.24, 1.34, 1.455, 1.53],
               [0.08, 0.09, 0.10, 0.11, 0.12, 0.15, 0.17])
_RLEN = np.maximum(np.hypot(X, ZF - ZC), 1e-4)
RNX = X / _RLEN
RNZ = (ZF - ZC) / _RLEN


def _seg(a, b):
    return to_blender(LAND_gltf[a]), to_blender(LAND_gltf[b])


SEGMENTS = {
    'Pelvis': _seg('Pelvis', 'Spine'),
    'Spine': _seg('Spine', 'Spine_01'),
    'Spine_01': _seg('Spine_01', 'Spine_02'),
    'Spine_02': _seg('Spine_02', 'Chest'),
    'Chest': (to_blender(LAND_gltf['Chest']), to_blender((0, 1.44, 0.14))),
    'Neck': (to_blender((0, 1.40, 0.135)), to_blender((0, 1.52, 0.165))),
    'Head': (to_blender((0, 1.48, 0.16)), to_blender((0, 1.73, 0.18))),
}
for _suf in ('L', 'R'):
    SEGMENTS[f'UpperArm_{_suf}'] = _seg(f'UpperArm_{_suf}', f'Forearm_{_suf}')
    SEGMENTS[f'Forearm_{_suf}'] = _seg(f'Forearm_{_suf}', f'Hand_{_suf}')
    _side = 1 if _suf == 'L' else -1
    _w = Vector(LAND_gltf[f'Hand_{_suf}'])
    _tip = _w + Vector((0.10 * _side, -0.19, 0.015)).normalized() * 0.20
    SEGMENTS[f'Hand_{_suf}'] = (to_blender(tuple(_w)), to_blender(tuple(_tip)))
    SEGMENTS[f'Thigh_{_suf}'] = _seg(f'Thigh_{_suf}', f'Shin_{_suf}')
    SEGMENTS[f'Shin_{_suf}'] = _seg(f'Shin_{_suf}', f'Foot_{_suf}')
    SEGMENTS[f'Foot_{_suf}'] = _seg(f'Foot_{_suf}', f'Toe_{_suf}')
    _toe = Vector(LAND_gltf[f'Toe_{_suf}'])
    SEGMENTS[f'Toe_{_suf}'] = (
        to_blender(tuple(_toe)), to_blender(tuple(_toe + Vector((0, -0.015, 0.11)))))
# Bones allowed to carry skin. Root, clavicles, eyes, IK targets and finger joints
# are excluded on purpose (see the module docstring): every vertex they might have
# claimed is nearer in surface terms to a bone that actually animates.
INCLUDED = list(SEGMENTS.keys())

segA = np.array([tuple(SEGMENTS[n][0]) for n in INCLUDED], dtype=np.float64)
segB = np.array([tuple(SEGMENTS[n][1]) for n in INCLUDED], dtype=np.float64)
AB = segB - segA
t = np.clip(((V[:, None, :] - segA[None, :, :]) * AB[None, :, :]).sum(-1)
            / np.maximum((AB * AB).sum(-1)[None, :], 1e-12), 0, 1)
closest = segA[None, :, :] + AB[None, :, :] * t[:, :, None]
euc = np.linalg.norm(V[:, None, :] - closest, axis=-1)

edges = set()
for tri in me.loop_triangles:
    a, b, c = tri.vertices
    edges.update(((a, b), (b, c), (c, a)))
ends_a = np.array([e[0] for e in edges])
ends_b = np.array([e[1] for e in edges])
src_e = np.concatenate([ends_a, ends_b])
dst_e = np.concatenate([ends_b, ends_a])
deg = np.zeros(len(V))
np.add.at(deg, src_e, 1)


def _ss(x, a, b):
    t = np.clip((x - a) / (b - a), 0, 1)
    return t * t * (3 - 2 * t)


def _field(names):
    """Inverse-distance weights over one bone chain, normalized per vertex."""
    cols = [INCLUDED.index(n) for n in names]
    f = 1.0 / (euc[:, cols] + 0.03) ** 2
    f = f / np.maximum(f.sum(1, keepdims=True), 1e-12)
    out = np.zeros((len(V), len(bone_names)))
    for j, n in enumerate(names):
        out[:, bidx[n]] = f[:, j]
    return out


# Anatomical fields blended by membership: the torso chain owns the trunk and
# head by default; arm chains take over outboard of the shoulder plane and out
# of the deep-back sector; leg chains take over below the pelvis band. Membership
# decides the chain, distance only ranks bones inside it, so no field ever
# reaches through the body to the wrong chain. The mesh is thousands of
# disconnected shells, so shell junctions (jacket panel to sleeve) separate
# whenever the two sides' weights differ: junction-band vertices therefore take
# the arm field in full (the jacket corner travels with the sleeve, stretching
# cloth-style inside the panel) rather than opening a hole between shells.
W = _field(['Pelvis', 'Spine', 'Spine_01', 'Spine_02', 'Chest', 'Neck', 'Head'])
for side, suf in ((1, 'L'), (-1, 'R')):
    arm = _field([f'UpperArm_{suf}', f'Forearm_{suf}', f'Hand_{suf}'])
    mu = (_ss(X * side, 0.16, 0.20) * _ss(RNZ, -0.85, -0.55)
          * _ss(Y, 0.60, 0.75) * (1 - _ss(Y, 1.48, 1.56)))
    W = W * (1 - mu[:, None]) + arm * mu[:, None]
# Legs never sit outboard of |x| = 0.26; without the x gate the hanging hands
# (y ~ 0.8, |x| ~ 0.3) would fall into the leg field and stay glued to the thighs.
leg_down = (1 - _ss(Y, 0.86, 0.98)) * (1 - _ss(np.abs(X), 0.20, 0.26))
for side, suf in ((1, 'L'), (-1, 'R')):
    leg = _field([f'Thigh_{suf}', f'Shin_{suf}', f'Foot_{suf}', f'Toe_{suf}'])
    mu_side = _ss(X, -0.06, 0.06) if side == 1 else 1 - _ss(X, -0.06, 0.06)
    mu = leg_down * mu_side
    W = W * (1 - mu[:, None]) + leg * mu[:, None]
rowsum = W.sum(1, keepdims=True)
rowsum[rowsum == 0] = 1
W = W / rowsum

# Smooth along the surface so chain boundaries (shoulder, elbow, wrist, hip,
# knee) blend instead of tearing; membership already kept the deep back and
# the head out of the arm fields, so diffusion here only widens transitions.
for _ in range(6):
    acc = np.zeros_like(W)
    np.add.at(acc, src_e, W[dst_e])
    W = 0.65 * W + 0.35 * (acc / np.maximum(deg, 1)[:, None])
    rowsum = W.sum(1, keepdims=True)
    rowsum[rowsum == 0] = 1
    W = W / rowsum

top = np.argpartition(-W, 4, axis=1)[:, :4]
W4 = np.zeros_like(W)
for r in range(len(V)):
    idx = top[r]
    ssum = W[r, idx].sum()
    if ssum > 0:
        W4[r, idx] = W[r, idx] / ssum

for g in list(mesh_obj.vertex_groups):
    mesh_obj.vertex_groups.remove(g)
vg = {n: mesh_obj.vertex_groups.new(name=n) for n in bone_names}
for vi in range(len(V)):
    for bi in top[vi]:
        w = float(W4[vi, bi])
        if w > 0.001:
            vg[bone_names[bi]].add([vi], w, 'REPLACE')
unw = sum(1 for v in mesh_obj.data.vertices if len(v.groups) == 0)
print(f"custom distance weights: unweighted {unw}/{len(V)}")
if unw:
    raise SystemExit("vertices left without weights")

bpy.ops.object.select_all(action='DESELECT')
mesh_obj.select_set(True)
arm_obj.select_set(True)
bpy.context.view_layer.objects.active = mesh_obj
os.makedirs(os.path.dirname(os.path.abspath(STAGING)), exist_ok=True)
bpy.ops.export_scene.gltf(
    filepath=STAGING, export_format='GLB', export_apply=True,
    export_yup=True, export_animations=False, export_skins=True,
    export_all_influences=False, export_materials='EXPORT', export_image_format='AUTO')
print(f"exported staging GLB {STAGING} ({os.path.getsize(STAGING)} bytes)")
