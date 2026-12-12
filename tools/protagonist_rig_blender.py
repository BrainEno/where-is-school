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
find solution for one or more bones", every vertex left unweighted), so weights
are computed here instead: inverse-power distance to each bone segment, restricted
to anatomically plausible candidates per vertex height/side, then smoothed along
mesh edges so clothing seams do not tear. The result is verified by posing the rig
in Blender before export (that check belongs to the preparation, not to CI) and,
after install, by the Godot tests and captures.

Blender is a build tool only; nothing here is a runtime dependency. The staging
GLB still carries the source's 2048px PNGs and float weights: prepare_protagonist.py
re-encodes and quantizes it into the runtime budgets.
"""
import os
import sys

import bpy
import numpy as np
from mathutils import Matrix, Vector

argv = sys.argv[sys.argv.index("--") + 1:]
SRC, DONOR, STAGING, RATIO = argv[0], argv[1], argv[2], float(argv[3])

TARGET_HEIGHT = 1.76688242  # the shipped protagonist's height, metres
FRONT_SHIFT = 0.185         # glTF +Z shift putting the new ankles at the old z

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
        tail = to_blender(LAND_gltf[children[b.name][0]])
        if (tail - head).length < 0.01:
            tail = head + Vector((0, 0, 0.05))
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
segA = np.array([tuple(b.head_local) for b in arm_obj.data.bones], dtype=np.float64)
segB = np.array([tuple(b.tail_local) for b in arm_obj.data.bones], dtype=np.float64)
V = np.array([tuple(v.co) for v in mesh_obj.data.vertices], dtype=np.float64)
X, Y = V[:, 0], V[:, 2]  # Blender x, and height

AB = segB - segA
t = np.clip(((V[:, None, :] - segA[None, :, :]) * AB[None, :, :]).sum(-1)
            / np.maximum((AB * AB).sum(-1)[None, :], 1e-12), 0, 1)
closest = segA[None, :, :] + AB[None, :, :] * t[:, :, None]
dist = np.linalg.norm(V[:, None, :] - closest, axis=-1)
W = 1.0 / (dist + 0.015) ** 4


def mask_rule(name):
    m = np.zeros(len(V), dtype=bool)
    if name == 'Root':
        return m | ((np.abs(X) < 0.16) & (Y > 0.85) & (Y < 1.00))
    if name == 'Pelvis':
        return m | ((Y > 0.78) & (Y < 1.15) & (np.abs(X) < 0.26))
    if name in ('Spine', 'Spine_01', 'Spine_02', 'Chest'):
        return m | ((Y >= 1.00) & (Y < 1.50) & (np.abs(X) < 0.24))
    if name == 'Neck':
        return m | ((Y >= 1.38) & (Y < 1.58))
    if name in ('Head', 'Eye_L', 'Eye_R'):
        return m | (Y >= 1.42)
    if name.startswith('IK_'):
        return m  # static targets must not carry skin: they would not follow the limbs
    if any(name.startswith(p + '_') for p in ('Index', 'Middle', 'Ring', 'Little', 'Thumb')):
        return m  # fingers ride the Hand bone rigidly (see module docstring)
    side = 1 if name.endswith('_L') else -1
    sx = X * side
    if name.startswith('Clavicle_'):
        return m | ((Y >= 1.32) & (Y < 1.48) & (sx > 0.0) & (sx < 0.17))
    if name.startswith('UpperArm_'):
        return m | ((Y >= 1.05) & (Y < 1.50) & (sx > 0.05))
    if name.startswith('Forearm_'):
        return m | ((Y >= 0.82) & (Y < 1.25) & (sx > 0.10))
    if name.startswith('Hand_'):
        return m | ((Y >= 0.62) & (Y < 1.02) & (sx > 0.14))
    if name.startswith('Thigh_'):
        return m | ((Y >= 0.42) & (Y < 1.00) & (sx > -0.05) & (sx < 0.24))
    if name.startswith('Shin_'):
        return m | ((Y >= 0.08) & (Y < 0.62) & (sx > -0.02) & (sx < 0.22))
    if name.startswith('Foot_'):
        return m | ((Y < 0.20) & (sx > -0.02) & (sx < 0.24))
    if name.startswith('Toe_'):
        return m | ((Y < 0.14) & (sx > -0.02) & (sx < 0.24))
    return m


mask = np.zeros_like(W, dtype=bool)
for n, i in bidx.items():
    mask[:, i] = mask_rule(n)
W = np.where(mask, W, 0.0)
rowsum = W.sum(1, keepdims=True)
rowsum[rowsum == 0] = 1
W = W / rowsum

edges = set()
for tri in me.loop_triangles:
    a, b, c = tri.vertices
    edges.update(((a, b), (b, c), (c, a)))
ends_a = np.array([e[0] for e in edges])
ends_b = np.array([e[1] for e in edges])
src = np.concatenate([ends_a, ends_b])
dst = np.concatenate([ends_b, ends_a])
deg = np.zeros(len(V))
np.add.at(deg, src, 1)
for _ in range(4):
    acc = np.zeros_like(W)
    np.add.at(acc, src, W[dst])
    W = 0.55 * W + 0.45 * (acc / np.maximum(deg, 1)[:, None])
    W = np.where(mask, W, 0.0)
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
