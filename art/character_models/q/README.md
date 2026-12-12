# Approved Q source

`new-Q_source.glb` is the immutable owner-approved upload, not a second production model.
The parent `.gdignore` prevents Godot import/export. All runtime and preview placements
instance `scenes/environment/characters/q.tscn` → `assets/models/q/new-Q.glb`.

- Owner declaration: **ChatGPT AI-generated original for this project, approved for formal use**.
  This is a separate replacement, not the former Q's Blender/Python generation chain.
- Upload commit: `f9aa19d4fa8ad56b0e4d2e46c48c799d10ffbb42`.
- Original path: `assets/models/q/new-Q.glb` on the upload ref.
- Blob: `0d71fcf65cf76fa7abe7124cba7f74fbfa02efb9`.
- Bytes: `1187664`.
- SHA-256: `4d2d7d5939840bdfcc8b94f111f864e1d080a715380969ec335a7e1e60509f45`.

Rebuild/check with stdlib Python only:

```sh
python3 tools/prepare_q.py
python3 tools/prepare_q.py --check
python3 tests/q_model_prepare_test.py
```

## Garment fix layer (authoring)

| file | role |
|---|---|
| `garment_layers.json.gz` | committed garment fix layer: hoodie shell geometry, rib bands, UVs, lockstep skin weights, healed vertex normals and the embedded fabric texture, all as fingerprinted base64 arrays (same pattern as `../sculpt/layers.json.gz`, but separate because the sculpt fingerprints pin topology) |
| `hoodie_fabric.png` | 256² deterministic knit texture (stdlib PNG, committed bytes; used only by `Q_Mat_Hoodie`, `Q_Mat_HoodieRib`, `Q_Mat_Trousers`) |
| `garment_authoring.py` | numpy authoring generator; run it ONCE when the garment fixes change, then commit its outputs |

Regenerate with:

```sh
python3 art/character_models/q/garment_authoring.py   # writes garment_layers.json.gz + hoodie_fabric.png
python3 tools/prepare_q.py                            # rebuild assets/models/q/new-Q.glb
python3 tools/prepare_q.py --check                    # must stay reproducible
```

The authoring script measures the old shell against the body skin (ray fits, closed-shell
parity containment, walk/talk LBS probes) and prints the metrics recorded in the layer.
Replay is stdlib-only (`tools/q_garment.py`) and never computes geometry, zlib output or
libm values, so `prepare()` is byte-reproducible in CI. The layer pins the input
POSITION/indices hashes of every primitive it patches; a sculpt change therefore fails
loudly instead of replaying stale fixes.

What the layer fixes:

1. Shoulder coverage and dynamic poke (poncho-over-sleeve crossing shell + lockstep
   weights): uncovered 19 → 0, walk/talk probes 11/18 → 2/4 (residual points sit at the
   crossing seam at ≈0 mm depth).
2. Shading inversions: mirrored-seam vertex-normal clusters on Q_Head (13), Q_Head#1 (23)
   and Q_Body (7) healed against the 2-ring macro surface; winding stays untouched and is
   conflict-free on every primitive.
3. Closed two-layer shells (0 boundary edges) with 3 cm rib bands closing waist, collar
   and both cuffs.
4. UVs on all garment surfaces plus the embedded fabric texture.
5. Silhouette follows the old shell +2 mm with a rounded shoulder cap (no boxy notch).
