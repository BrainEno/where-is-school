#!/usr/bin/env python3
"""The V2 protagonist export, pinned against its archived V1 source (issue #383).

The runtime model is built by tools/head_v2.py from
art/character_models/sculpt/lead_v1_head.glb -- the sculpt chain's own output --
so the contract lives here: the face remains V1, the brows alone are seated/aligned,
and the restored spiked hair retains its authored geometry with UV/morph data intact.

Pin history (deliberate updates, each with its reason):
- 2026-12 the owner requests the original face baseline, with the two resting
  eyebrows aligned. The brow test pins a shared arch profile, matched thickness,
  local skin seating, and mirrored brow morph deltas; expression changes may still
  create authored asymmetry when explicitly played.
- 2026-11 the wardrobe pass (issue #383's later clothing phase) subdivides and
  reshapes three garment primitives (jacket, trousers, jacket details). Those
  are now in scope: their joints/weights/attribute sets are asserted by value
  and by set, never by byte. The other five body primitives remain byte pins.
- 2026-11 the owner rejects the V4 flattened-tube haircut and restores the V1/V3
  1.767 m spiked silhouette. The test pins the ground line and restored crown band.
  The runtime is no longer byte-comparable to
  V1 anywhere in scope, so "skins" compares joints and inverse-bind values
  rather than accessor indices (the packer re-indexes accessors).
"""
from __future__ import annotations

import hashlib
import sys
import unittest
from pathlib import Path

import numpy as np

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / "tools"))
import brow_seat
import head_v2
from glb_io import accessor, decode

V1 = ROOT / "art/character_models/sculpt/lead_v1_head.glb"
RUNTIME = ROOT / "assets/models/protagonist/Protagonist_Character.glb"

# The meshes the V2 head/hair/eyes rebuild owns. The three wardrobe primitives
# are garment geometry owned by the wardrobe pass. Everything else -- the body
# under the jacket, the buttons, the feet, the hands, the skeleton and the
# clips -- has to come through with its values untouched.
V2_MESHES = {"Protagonist_Head", "Protagonist_Hair", "Protagonist_Eyes"}
WARDROBE_PRIMS = {(7, 0), (0, 1), (8, 0)}  # jacket, trousers, jacket details


def read(doc, data, index):
    return np.asarray(accessor(doc, data, index))


def floats(doc, data, index):
    """An accessor as float64, undoing glTF's normalized-integer storage."""
    acc = doc["accessors"][index]
    values = read(doc, data, index).astype(np.float64)
    if acc.get("normalized"):
        full_scale = {5120: 127.0, 5121: 255.0, 5122: 32767.0, 5123: 65535.0}
        values = values / full_scale[acc["componentType"]]
    return values


def primitives(doc):
    for mesh_index, mesh in enumerate(doc["meshes"]):
        for prim_index, prim in enumerate(mesh["primitives"]):
            yield mesh_index, mesh.get("name"), prim_index, prim


def clip_structure(doc):
    """Animations with their sample payloads replaced by nothing: names, targets, modes."""
    return [
        {
            "name": animation.get("name"),
            "samplers": [{"interpolation": s.get("interpolation")} for s in animation["samplers"]],
            "channels": animation["channels"],
        }
        for animation in doc["animations"]
    ]


def dense_weights(doc, data, prim):
    """Effective per-joint weights - slot order carries no meaning."""
    joints = read(doc, data, prim["attributes"]["JOINTS_0"]).astype(np.int64)
    weights = floats(doc, data, prim["attributes"]["WEIGHTS_0"])
    width = int(joints.max()) + 1 if len(joints) else 1
    dense = np.zeros((len(joints), width), np.float64)
    for slot in range(4):
        np.add.at(dense, (np.arange(len(joints)), joints[:, slot]), weights[:, slot])
    return dense


def hair_lock_levels(doc, data):
    """Return the six authored rings for each of the 96 connected hair locks."""
    mesh = next(m for m in doc["meshes"] if m.get("name") == "Protagonist_Hair")
    prim = mesh["primitives"][0]
    positions = read(doc, data, prim["attributes"]["POSITION"]).astype(np.float64)
    triangles = read(doc, data, prim["indices"]).astype(np.int64).reshape(-1, 3)
    labels = head_v2.components(positions, triangles)
    unique, sizes = np.unique(labels, return_counts=True)
    result = []
    for label, size in zip(unique, sizes):
        if size not in (26, 51):
            continue
        vertices = np.flatnonzero(labels == label)
        faces = triangles[labels[triangles[:, 0]] == label]
        edges = np.sort(np.vstack((faces[:, [0, 1]], faces[:, [1, 2]],
                                   faces[:, [2, 0]])), axis=1)
        unique_edges, counts = np.unique(edges, axis=0, return_counts=True)
        boundary = np.unique(unique_edges[counts == 1])
        adjacency = {int(v): [] for v in vertices}
        for a, b in unique_edges:
            adjacency[int(a)].append(int(b))
            adjacency[int(b)].append(int(a))
        level = {int(v): -1 for v in vertices}
        frontier = [int(v) for v in boundary]
        for v in frontier:
            level[v] = 0
        depth = 0
        while frontier:
            following = []
            for v in frontier:
                for neighbor in adjacency[v]:
                    if level[neighbor] < 0:
                        level[neighbor] = depth + 1
                        following.append(neighbor)
            frontier = following
            depth += 1
        rings = [np.array([v for v in vertices if level[int(v)] == ring], dtype=np.int64)
                 for ring in range(6)]
        expected = 5 if size == 26 else 10
        if [len(r) for r in rings] != [expected] * 5 + [1]:
            raise AssertionError(f"hair lock {label} has malformed rings")
        result.append(rings)
    if len(result) != 96:
        raise AssertionError(f"expected 96 hair locks, found {len(result)}")
    return positions, result


class V2Export(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.v1, cls.v1_bin = V1.read_bytes(), None
        cls.rt, cls.rt_bin = RUNTIME.read_bytes(), None
        cls.v1_doc, cls.v1_bin = decode(cls.v1)
        cls.rt_doc, cls.rt_bin = decode(cls.rt)

    def test_protagonist_face_look_matches_owner_baseline(self):
        look = (ROOT / "assets/characters/protagonist/protagonist_look.tres").read_text(encoding="utf-8")
        self.assertIn(
            "shader_parameter/width = 0.006", look,
            "retain the original protagonist ink hull width",
        )
        self.assertIn(
            "shader_parameter/wobble = 0.22", look,
            "restore the original face-outline wobble",
        )
        self.assertRegex(
            look, "shader_parameter/patch_strength = 0.34\\n",
            "retain the original V1-positioned under-eye pigment",
        )
        self.assertRegex(
            look, "shader_parameter/patch2_strength = 0.26\\n",
            "retain the original cheekbone hollow pigment",
        )
        self.assertIn('"BrowCompress": 0.45', look, "keep the tired brow, not a permanent scowl")
        self.assertIn('"LipTension": 0.35', look, "keep the mouth relaxed at rest")
        self.assertIn('"Frown": 0.15', look, "the resting face should not read as an exaggerated frown")

    def test_face_keeps_the_archived_v1_shape(self):
        # The rebuilt head may be subdivided and UV seam-split, but the facial
        # surface itself must remain the archived V1 geometry. Compare every
        # vertex to the deterministic V1 subdivision; no V4 face sculpt,
        # eyelid wrap, nose/mouth/chin redesign or ear relief may slip in.
        primitive = self.v1_doc["meshes"][head_v2.HEAD_MESH]["primitives"][0]
        source = np.asarray(accessor(
            self.v1_doc, self.v1_bin, primitive["attributes"]["POSITION"]
        )).astype(np.float64)
        source_triangles = np.asarray(accessor(
            self.v1_doc, self.v1_bin, primitive["indices"]
        ), dtype=np.int64).reshape(-1, 3)
        source_targets = head_v2.dense_targets(
            self.v1_doc, self.v1_bin, primitive, len(source)
        )
        expected, _, _ = head_v2.subdivide(source, source_triangles, source_targets)
        runtime = np.asarray(accessor(
            self.rt_doc, self.rt_bin,
            self.rt_doc["meshes"][head_v2.HEAD_MESH]["primitives"][0]["attributes"]["POSITION"]
        )).astype(np.float64)
        # UV seam splitting can omit unreferenced source vertices and duplicate
        # seam positions. Every emitted runtime vertex must nevertheless lie
        # exactly on the deterministic V1 subdivision. Use bounded chunks to
        # avoid allocating the full pairwise distance matrix.
        nearest = []
        for offset in range(0, len(runtime), 128):
            block = runtime[offset:offset + 128]
            delta = block[:, None, :] - expected[None, :, :]
            distance_sq = np.einsum("ijk,ijk->ij", delta, delta)
            nearest.append(np.sqrt(distance_sq.min(axis=1)))
        nearest = np.concatenate(nearest)
        self.assertLessEqual(float(nearest.max()), 1e-7,
                             "runtime face vertices must remain on archived V1 geometry")

    def test_eyes_keep_the_archived_v1_positions(self):
        # Owner-locked baseline (docs/CHARACTER_ART.md): eyes — sclera / iris /
        # pupil — must remain the archived V1 geometry. The V4 pass added
        # level_eyes shifts, dome_iris bulge and IRIS_SCALE / PUPIL_SCALE
        # enlargement; none of it was requested, and the audit found the current
        # runtime eyes sit up to ~4.4 mm off V1 (see the 2026-12-08 audit report
        # §2.3-2.4 and §7). The fix replaces only the three eye primitives'
        # POSITIONs with V1's, keeping counts, indices, materials, morphs and
        # skeleton untouched; this test is the guard that the replacement landed
        # and that nothing re-introduces the offset.
        def eye_positions(doc, data):
            found = {}
            for mesh_index, mesh in enumerate(doc["meshes"]):
                if mesh.get("name") != "Protagonist_Eyes":
                    continue
                for prim_index, prim in enumerate(mesh["primitives"]):
                    found[(mesh_index, prim_index)] = np.asarray(
                        accessor(doc, data, prim["attributes"]["POSITION"])
                    ).astype(np.float64)
            if len(found) != 3:
                raise AssertionError(
                    f"expected 3 Protagonist_Eyes primitives, found {len(found)}"
                )
            return found

        v1_eyes = eye_positions(self.v1_doc, self.v1_bin)
        rt_eyes = eye_positions(self.rt_doc, self.rt_bin)
        self.assertEqual(set(v1_eyes), set(rt_eyes), "eye primitive layout changed")
        for key in v1_eyes:
            np.testing.assert_allclose(
                rt_eyes[key], v1_eyes[key], rtol=0, atol=1e-6,
                err_msg=f"runtime eye primitive {key} moved off archived V1 positions",
            )

    def test_v1_source_is_the_recorded_export(self):
        digest = hashlib.sha256(self.v1).hexdigest()
        self.assertEqual(digest, head_v2.V1_SHA)

    def test_owner_approved_hair_anchor_image_is_immutable(self):
        # This is the owner-approved five-view silhouette baseline. A change to
        # the reference must be an explicit visual redesign decision, not a
        # by-product of regenerating captures or replacing a model.
        reference = ROOT / "art/protagonist_reconstruction_review/O_hair_restore_five_view_comparison.png"
        digest = hashlib.sha256(reference.read_bytes()).hexdigest()
        self.assertEqual(
            digest,
            "45b09ffb7b8e0b47fe2fa76c261a8c70fea36f14c78cac298baf0ec47c295055",
            "approved hair identity anchor changed; require explicit owner-approved redesign",
        )

    def test_hair_envelope_matches_the_approved_source(self):
        # In addition to exact authored lock-vertex and scalp-boundary pins,
        # retain the source envelope on all three orthographic coordinate planes.
        # This is a coarse envelope guard, not a pixel-mask IoU claim.
        source, _ = hair_lock_levels(self.v1_doc, self.v1_bin)
        runtime, _ = hair_lock_levels(self.rt_doc, self.rt_bin)
        # Bounds are deliberately tolerant to GLB float quantisation while still
        # rejecting a flattened crown or clipped side/back spikes.
        for axis in range(3):
            with self.subTest(axis=axis):
                self.assertAlmostEqual(
                    float(runtime[:, axis].min()), float(source[:, axis].min()), delta=1e-5)
                self.assertAlmostEqual(
                    float(runtime[:, axis].max()), float(source[:, axis].max()), delta=1e-5)

    def test_contract_holds_and_the_committed_runtime_is_this_build(self):
        # check() re-exports from the archived V1 and fails unless the committed
        # runtime is byte-for-byte that build's output, then measures the V2
        # contract: UV atlas inside [0, 1] with no seam-wrapping triangle, four
        # eyelid shells with an 8-10 mm aperture, nine morph targets, the 96
        # hair locks of the restored spiked style, the pinned hair envelope, and the
        # model size budget.
        report = head_v2.check()
        self.assertTrue(report["head_has_uv"])
        self.assertEqual(report["head_targets"], 9)
        self.assertEqual(report["lid_shells"], 4)
        self.assertEqual(report["hair_locks"], 96)
        self.assertEqual(report["eye_targets"], 0)

    def test_original_spike_shafts_roots_and_all_96_tips_are_preserved(self):
        # The V1 source is the owner-approved 2026-11-20 spiked hairstyle.
        # Refinement may add edge midpoints for UVs, but no original lock vertex
        # may move: roots, irregular shafts and all 96 tips are the design.
        source, source_locks = hair_lock_levels(self.v1_doc, self.v1_bin)
        runtime, runtime_locks = hair_lock_levels(self.rt_doc, self.rt_bin)
        source_lock_vertices = []
        source_tips = []
        runtime_tips = []
        for source_rings, runtime_rings in zip(source_locks, runtime_locks):
            source_lock_vertices.extend(np.concatenate(source_rings).tolist())
            source_tips.append(source[source_rings[5][0]])
            runtime_tips.append(runtime[runtime_rings[5][0]])

        indices = np.asarray(source_lock_vertices, dtype=np.int64)
        np.testing.assert_allclose(
            runtime[indices], source[indices], rtol=0, atol=1e-6,
            err_msg="original spike roots/shafts were reshaped, shortened or flattened",
        )
        np.testing.assert_allclose(
            np.asarray(runtime_tips), np.asarray(source_tips),
            rtol=0, atol=1e-6,
            err_msg="one or more original spike tips moved",
        )

        # The original continuous scalp cap must remain under the locks. Its
        # hairline boundary is pinned even though the cap interior receives a
        # very shallow whorl relief.
        def cap_boundary(doc, data):
            mesh = next(m for m in doc["meshes"] if m.get("name") == "Protagonist_Hair")
            prim = mesh["primitives"][0]
            pos = read(doc, data, prim["attributes"]["POSITION"]).astype(np.float64)
            tri = read(doc, data, prim["indices"]).astype(np.int64).reshape(-1, 3)
            labels = head_v2.components(pos, tri)
            unique, sizes = np.unique(labels, return_counts=True)
            caps = [int(label) for label, size in zip(unique, sizes) if size == 303]
            self.assertEqual(len(caps), 1, "one continuous 303-vertex scalp cap")
            faces = tri[labels[tri[:, 0]] == caps[0]]
            edges = np.sort(np.vstack((faces[:, [0, 1]], faces[:, [1, 2]],
                                       faces[:, [2, 0]])), axis=1)
            unique_edges, counts = np.unique(edges, axis=0, return_counts=True)
            return pos, np.unique(unique_edges[counts == 1])

        source_cap, source_boundary = cap_boundary(self.v1_doc, self.v1_bin)
        runtime_cap, runtime_boundary = cap_boundary(self.rt_doc, self.rt_bin)
        np.testing.assert_allclose(
            runtime_cap[runtime_boundary], source_cap[source_boundary],
            rtol=0, atol=1e-6, err_msg="the original scalp/hairline boundary moved",
        )

    def test_crown_cap_clears_skull_surface_to_hide_exposed_scalp(self):
        hair = self.rt_doc["meshes"][head_v2.HAIR_MESH]["primitives"][0]
        hair_positions = read(self.rt_doc, self.rt_bin, hair["attributes"]["POSITION"]).astype(float)
        hair_triangles = read(self.rt_doc, self.rt_bin, hair["indices"]).astype(np.int64).reshape(-1, 3)
        _, cap_label, cap_boundary, labels = head_v2._hair_components(hair_positions, hair_triangles)
        cap_vertices = np.flatnonzero(labels == cap_label)
        boundary = hair_positions[cap_boundary]
        interior = np.array([i for i in cap_vertices if i not in set(cap_boundary)], dtype=np.int64)
        distance = np.linalg.norm(hair_positions[interior, None, :] - boundary[None, :, :], axis=2).min(axis=1)
        skin_prim = self.v1_doc["meshes"][head_v2.HEAD_MESH]["primitives"][0]
        skin = read(self.v1_doc, self.v1_bin, skin_prim["attributes"]["POSITION"]).astype(float)
        skin_triangles = read(self.v1_doc, self.v1_bin, skin_prim["indices"]).astype(np.int64).reshape(-1, 3)
        skin_normals = head_v2.vertex_normals(skin, skin_triangles)
        points = hair_positions[interior]
        sample = (distance >= 0.018) & (points[:, 1] >= 1.66)
        self.assertGreater(int(sample.sum()), 10, "enough crown-cap samples are tested")
        clearances = []
        for start in range(0, int(sample.sum()), 64):
            block = points[sample][start:start + 64]
            delta = block[:, None, :] - skin[None, :, :]
            nearest = np.einsum("ijk,ijk->ij", delta, delta).argmin(axis=1)
            clearances.extend(np.einsum(
                "ij,ij->i", block - skin[nearest], skin_normals[nearest]).tolist())
        self.assertGreaterEqual(
            min(clearances), 0.002,
            "crown cap must stand at least 2 mm outside the archived scalp surface",
        )

    def test_skeleton_clips_and_untouched_prims_keep_their_v1_values(self):
        # Reason for the pin change: glb_edit re-packs accessors, so skins are
        # compared by joints/skeleton/inverse-bind VALUES (an accessor index is
        # packing, not data), and the three wardrobe primitives are compared by
        # attribute set and by weight validity instead of bytes. The five
        # untouched body primitives stay byte-pinned as before.
        for key in ("asset", "nodes", "scenes", "materials"):
            self.assertEqual(self.v1_doc[key], self.rt_doc[key], key)
        self.assertEqual(len(self.v1_doc["skins"]), len(self.rt_doc["skins"]), "skin count")
        for a, b in zip(self.v1_doc["skins"], self.rt_doc["skins"]):
            self.assertEqual(a.get("joints"), b.get("joints"), "skin joints")
            self.assertEqual(a.get("skeleton"), b.get("skeleton"), "skin skeleton")
            np.testing.assert_array_equal(
                read(self.v1_doc, self.v1_bin, a["inverseBindMatrices"]),
                read(self.rt_doc, self.rt_bin, b["inverseBindMatrices"]),
                err_msg="inverse bind matrices",
            )
        untouched = 0
        for (m1, n1, p1, a), (m2, n2, p2, b) in zip(
            primitives(self.v1_doc), primitives(self.rt_doc)
        ):
            self.assertEqual((m1, n1, p1), (m2, n2, p2))
            if n1 in V2_MESHES:
                continue
            self.assertEqual(set(a["attributes"]), set(b["attributes"]), n1)
            if (m1, p1) in WARDROBE_PRIMS:
                # The wardrobe pass subdivides: original rows keep their weights
                # (new rows are interpolations that must stay normalised), the
                # joints stay inside V1's set, and nothing else moved in schema.
                original = len(read(self.v1_doc, self.v1_bin, a["attributes"]["POSITION"]))
                self.assertGreaterEqual(
                    len(read(self.rt_doc, self.rt_bin, b["attributes"]["POSITION"])), original, n1)
                np.testing.assert_allclose(
                    dense_weights(self.v1_doc, self.v1_bin, a),
                    dense_weights(self.rt_doc, self.rt_bin, b)[:original],
                    rtol=0, atol=2e-3, err_msg=f"{n1} weights (original rows)")
                dense_rt = dense_weights(self.rt_doc, self.rt_bin, b)
                np.testing.assert_allclose(dense_rt.sum(axis=1), 1.0, rtol=0, atol=2e-3,
                                           err_msg=f"{n1} weights sum")
                joints = read(self.rt_doc, self.rt_bin, b["attributes"]["JOINTS_0"])
                self.assertLessEqual(int(joints.max()), 58, f"{n1} joints")
                continue
            untouched += 1
            for key in sorted(a["attributes"]):
                np.testing.assert_array_equal(
                    read(self.v1_doc, self.v1_bin, a["attributes"][key]),
                    read(self.rt_doc, self.rt_bin, b["attributes"][key]),
                    err_msg=f"{n1}.{key}",
                )
            np.testing.assert_array_equal(
                read(self.v1_doc, self.v1_bin, a["indices"]),
                read(self.rt_doc, self.rt_bin, b["indices"]),
                err_msg=f"{n1}.indices",
            )
            self.assertEqual(len(a.get("targets", ())), len(b.get("targets", ())), n1)
        # Nine meshes; the V2 trio is not allowed to hide a fourth, and the
        # wardrobe three leave five body primitives byte-identical to V1.
        self.assertEqual(untouched, 5)

    def test_clips_keep_their_channels_and_samples(self):
        self.assertEqual(clip_structure(self.v1_doc), clip_structure(self.rt_doc))
        for a, b in zip(
            (s for animation in self.v1_doc["animations"] for s in animation["samplers"]),
            (s for animation in self.rt_doc["animations"] for s in animation["samplers"]),
        ):
            np.testing.assert_array_equal(
                read(self.v1_doc, self.v1_bin, a["input"]),
                read(self.rt_doc, self.rt_bin, b["input"]),
            )
            np.testing.assert_array_equal(
                read(self.v1_doc, self.v1_bin, a["output"]),
                read(self.rt_doc, self.rt_bin, b["output"]),
            )

    def test_head_keeps_the_silhouette_height_uvs_and_expression_keys(self):
        def bounds(doc, data):
            ys = np.concatenate(
                [read(doc, data, p["attributes"]["POSITION"])[:, 1] for _, _, _, p in primitives(doc)]
            )
            return ys.min(), ys.max()

        # Reason for the pin change: the ground line is a hard pin (nothing may
        # float or sink), and the owner explicitly restored the V1/V3 1.7669 m
        # spiked silhouette rather than the V4 1.708 m flattened-tube cut.
        v1_min, v1_max = bounds(self.v1_doc, self.v1_bin)
        rt_min, rt_max = bounds(self.rt_doc, self.rt_bin)
        self.assertAlmostEqual(rt_min, v1_min, delta=1e-3, msg="ground line")
        self.assertGreaterEqual(rt_max, 1.764, "restored spiked crown (low)")
        self.assertLessEqual(rt_max, 1.770, "restored spiked crown (high)")
        head_v1 = next(p for _, n, _, p in primitives(self.v1_doc) if n == "Protagonist_Head")
        head_rt = next(p for _, n, _, p in primitives(self.rt_doc) if n == "Protagonist_Head")
        self.assertIn("TEXCOORD_0", head_rt["attributes"])
        self.assertNotIn("TEXCOORD_0", head_v1["attributes"])
        uv = floats(self.rt_doc, self.rt_bin, head_rt["attributes"]["TEXCOORD_0"])
        self.assertTrue(np.isfinite(uv).all())
        self.assertGreaterEqual(uv.min(), 0.0)
        self.assertLessEqual(uv.max(), 1.0)
        normals = floats(self.rt_doc, self.rt_bin, head_rt["attributes"]["NORMAL"])
        # V2 stores normals as normalized int16, so a unit vector is only unit
        # to within one quantisation step (1/32767 per component).
        np.testing.assert_allclose(np.linalg.norm(normals, axis=1), 1.0, rtol=0, atol=1e-4)
        keys_v1 = set(self.v1_doc["meshes"][head_v2.HEAD_MESH].get("extras", {}).get("targetNames", ()))
        keys_rt = set(self.rt_doc["meshes"][head_v2.HEAD_MESH].get("extras", {}).get("targetNames", ()))
        self.assertEqual(keys_v1, keys_rt)
        self.assertEqual(len(keys_rt), 9)
        # The rebuild is a precision change, not a decimation.
        tris = lambda doc, data: sum(
            len(read(doc, data, p["indices"])) // 3
            for _, n, _, p in primitives(doc) if n == "Protagonist_Head"
        )
        self.assertGreater(tris(self.rt_doc, self.rt_bin), 3 * tris(self.v1_doc, self.v1_bin))

    def test_brows_are_aligned_on_original_face_baseline(self):
        # Preserve the existing face and tired arch, but align both brows in
        # the neutral/rest pose. No side receives a baked-in height or thickness
        # advantage. The pair remains seated on its own local skin, and morph
        # deltas remain mirrored so only explicit expression states can alter it.
        brow = np.asarray(accessor(self.rt_doc, self.rt_bin,
                                   self.rt_doc["meshes"][head_v2.HEAD_MESH]["primitives"][1]["attributes"]["POSITION"])).astype(float)
        skin = np.asarray(accessor(self.rt_doc, self.rt_bin,
                                   self.rt_doc["meshes"][head_v2.HEAD_MESH]["primitives"][0]["attributes"]["POSITION"])).astype(float)
        tris = np.asarray(accessor(self.rt_doc, self.rt_bin,
                                   self.rt_doc["meshes"][head_v2.HEAD_MESH]["primitives"][0]["indices"]), np.int64).reshape(-1, 3)
        residual = brow_seat.mirror_residuals(brow) * 1000
        self.assertLessEqual(residual.mean(), 0.8, "aligned brow mirror mean (mm)")
        self.assertLessEqual(residual.max(), 3.0, "aligned brow mirror max (mm)")
        arch = brow_seat.arch_profile(brow)
        for band in ("inner", "mid", "outer"):
            gap = abs(arch[("L", band)] - arch[("R", band)]) * 1000
            self.assertLessEqual(gap, 0.8, f"arch {band} L-R height gap (mm)")
        gap = brow_seat.surface_gap(skin, tris, brow) * 1000
        self.assertLessEqual(gap.mean(), 1.5, "brow-to-skin gap mean (mm)")
        self.assertLessEqual(gap.max(), 3.5, "brow-to-skin gap max (mm)")
        names = self.rt_doc["meshes"][head_v2.HEAD_MESH].get("extras", {}).get("targetNames", ())
        for target in ("BrowRaise", "BrowCompress", "Frown"):
            index = names.index(target)
            delta = np.asarray(accessor(self.rt_doc, self.rt_bin,
                                        self.rt_doc["meshes"][head_v2.HEAD_MESH]["primitives"][1]["targets"][index]["POSITION"])).astype(float)
            self.assertLessEqual(brow_seat.field_residuals(
                delta[brow[:, 0] < 0], delta[brow[:, 0] > 0]).max() * 1000, 1.0,
                f"{target} delta mirror max (mm)")


if __name__ == "__main__":
    unittest.main(verbosity=2)
