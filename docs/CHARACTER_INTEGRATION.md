# Character integration: the protagonist, Q and N in the prologue's scene language

Chinese copy: [CHARACTER_INTEGRATION.zh-CN.md](CHARACTER_INTEGRATION.zh-CN.md). This English
file is canonical.

**What this is.** PR #203 moved the classroom to the biology-classroom experiment's look:
a two-step terminator with ambient-coloured shade, cool walls, deep-blue curtains, a warm
low sun and a single ink. The three people in it were not moved with it. This document
records:
- the audit of the three characters against that room;
- the experiments, with at least two substantially different schemes each for Q and N, and
  one for the protagonist;
- what was integrated, and how it was verified in the running game.

It extends [CHARACTER_ART.md](CHARACTER_ART.md), whose option C palettes are now the *base*
the shipped looks are built on. It does not replace it.

**Status.** Implemented proposals, not owner visual approval. Sections 1–8 record earlier
material-only work and its historical boundaries. The owner subsequently requested
actual model refinement: §9 records the first geometry revision and the real GLB capture
procedure; **§10 records the current N/seated student models**. Story, dialogue and
independent 2D portraits are unchanged.
Do not read a historical capture or a passing structural check as approval of the new art.

Model identity: 平台未显示，无法核实.

## 1. Baseline audit (main `a3b274b`)

### 1.1 How each character is built and drawn

| | Protagonist | Q | N |
|---|---|---|---|
| Model | `assets/models/protagonist/Protagonist_Character.glb`, 1.767 m, about 6.6 heads | `assets/models/q/new-Q.glb`, 1.784 m, about 6.7 heads, broad and moderately stocky | `assets/models/teacher-n/teacher-n.glb`, 1.654 m, about 6.7 heads, small narrow head |
| Rig | 60 joints, 9 head morphs | 60 joints, 13 head morphs | 16 joints (old Q joint names), no morphs |
| Meshes and materials | 9 meshes, 15 surfaces, 12 flat materials | 9 meshes, 16 surfaces, 12 flat materials | 18 meshes, 28 surfaces, 17 flat materials (`M_ST_*`), roughness 0.15–0.9 |
| Textures and UVs | none | none | none |
| Animation | UAL retarget plus own profile `protagonist_motion.tres` | own six actions plus `q_motion.tres` | its own four loops (`authored_idle_layers`), no profile |
| How it is drawn in game | `CharacterLookApplier` with option C: `character_paint.gdshader` plus ink hull | the same, option C | **raw GLB PBR materials**: no applier, no paint shader, no ink |
| Portrait | separate 2D artwork (`id-*`), not a render | the same | the same |

### 1.2 What the room asks for

The classroom lights everything through one model, `concrete.gdshaderinc`:
- a hard two-step terminator (0.12 ± 0.03);
- shade in the room's own ambient colour (0.44, 0.38, 0.52);
- broken blue-green and ochre mottling;
- no specular highlights;
- one ink, `#292433`.

The sun is warm, low and from the west. Shadows on the floor are violet. The backdrops
behind a standing character are the dark green-black board, the deep-blue curtain and the
lavender walls.

### 1.3 Three problems per character (classified)

Measured on `before` frames from `tests/capture_character_integration.gd`.

| Character | Problem | Class |
|---|---|---|
| Protagonist | Jacket, trousers and hair are all near-black (#22–#3B). From the gameplay camera above he is the darkest object on a sunlit floor and reads as a cast shadow, not a person | material (value design) |
| Protagonist | His ink line is the same value as his clothes, so on the dark side his contour disappears into the floor's violet shadows (mean luminance 0.090 in shade) | render (separation) |
| Protagonist | The spiky hair, his most recognisable shape, has no internal value, so from above it is a blot | material |
| Q | The broad face has small features. The eyes and the heavy lids, which are his expression, vanish at distance | material (face value) |
| Q | The body skin pokes through the hoodie at the shoulder seams: pale spikes at both shoulder tips in every frame (`Q_MODEL_MIGRATION.md` §8) | model defect, source approved so not reshaped |
| Q | The hoodie's moss green and the bright tan rib sit between the curtain's blue and the board's green, so the costume competes with the room instead of belonging to it | material (colour relation) |
| N | Drawn with none of the room's pipeline: PBR gradient, specular, no terminator, no ink. She looks plastic and lit by a different sun | render (pipeline) |
| N | Pale, low-contrast costume: blouse, cardigan and trousers all within a narrow light grey band (mean luminance 0.298 against the others' 0.18–0.19). She is the brightest thing on the stage and has no value structure, so she reads as a low-detail placeholder | material |
| N | Pear-shaped silhouette: narrow shoulders (±0.22 m) over a cardigan that flares to 0.136 m deep at the hem, light trousers that widen it further, a helmet-like striped bob, and a mask-like face | model (silhouette) plus material |

The pale-yellow rim around Q in the old `q_close` frame is **not** his ink. It is the
interaction highlight, `WorldCue.OUTLINE_COLOR`, drawn because the player was within talk
range. The new capture switches interaction off except for its click on Q.

**Real cause, in one line:** the room is defined by a *light model and a value plan*, and
the characters were not on that plan. N was off the light model entirely; the protagonist
and Q were on it but with the wrong values. Neither more polygons, nor textures (there are
no UVs), nor post-processing addresses that.

### 1.4 Duplicate, old and unused assets

| Asset | Status |
|---|---|
| `assets/models/protagonist/protagonist.glb` | the former protagonist; **still used** by `classroom_student.tscn` (the seated student), so it is not unused |
| `assets/models/sample/figure.glb` | used by `sample_figure.tscn` and the model library tests |
| `art/character_models/{q,teacher-n}/*_source.glb` | pinned sources (`.gdignore`d); required by `prepare_q.py` and `prepare_teacher_n.py` |
| `assets/shaders/painterly/character_pigment.gdshader` | option B, rejected, but still a reachable treatment (`PIGMENT`) that `imported_assets_test.gd` checks |

No character asset is confirmed unused, so **nothing was deleted**.

## 2. Experiments

Every experiment is a `CharacterLook` built by `art/characters/build_character_looks.py`
from `art/characters/look_experiments.py`. They use the same paint and ink shaders, and the
experiments added three opt-in features to those shaders, all off by default:
- **Stroke marks** (`mark_*`, `character_paint.gdshader`): short, broken strokes laid on in
  rest space. They can cover a part evenly (dry brush or chalk tooth) or gather where the
  form turns away from the eye (the carved edge of a woodcut). Below pixel size they fade
  to their average tone, so they do not shimmer at gameplay distance.
- **Silhouette shaping** (`shape_*`, `character_shape.gdshaderinc`, shared by paint and
  hull): up to two rest-space ellipsoids push a form in or out along its posed normal by a
  few centimetres. The GLB is untouched, and the mesh AABB and skinning are unchanged.
- **Hull wobble** (`wobble`, `character_outline.gdshader`): a hand-cut line width.
- **Two-sided paint** (`two_sided`, `character_paint_two_sided.gdshader`): the same paint
  drawn with culling off, for a part whose triangles face inward (see N below).

The option C looks that shipped before (`assets/characters/{protagonist,q}/*_look.tres` on
main) are produced byte for byte by the same builder until a look sets a new parameter.
Frozen copies are in `scenes/dev/character_lab/looks/before/`.

| Character | Scheme | Idea | Result in game | Decision |
|---|---|---|---|---|
| Protagonist | **charcoal** | Gakuran lifted from near-black to a slate that takes the sun, warm light on shoulders and back; pale "erased" strokes along every turning edge; strand marks in the hair | Shoulders and back read from the gameplay camera, and his contour separates from violet shade (0.090 → 0.110 in shade). v1's hair marks cluttered the face; v2 halves them, and v3 darkens them, because at this scale they averaged into a grey veil along the spikes | **integrated** |
| Q | **oil** | Large stretched colour blocks; olive half-tones that carry the broad face's planes; an upper-lid hollow for his heavy lids; impasto fold strokes; hoodie moved towards ochre-olive, rib dulled | The face keeps its expression at distance and the hoodie sits with the floor and the board rather than against them. v1's eye patch smudged the bridge of the nose; v2 keeps it 1.4 cm off the centre | **integrated** |
| Q | **etched print** (`q_paper`) | Two hard bands, almost no colour drift, long diagonal hatching in a darker tone, flat black hair with pale strands | The hoodie reads as knit, but on skin the hatching read as scars and drew contour rings on the neck (v1). Without it (v2) the face goes flat and poster-like, a different medium from the room's paint | experiment only |
| N | **chalk** | Pastel on grey paper: softer terminator, lilac shade from the room's ambient, pale chalk strokes over a lifted sage cardigan, dark slim trousers, the portrait's pale face and dark bob, cardigan hem taken in by 8 mm | A person in the room's light. Value is now in the family (0.241 against 0.186 and 0.189), the pear shape is gone, and she is youthful and soft, not authoritative. v1 and v2 showed blank, ringed eyes, like spectacles. The cause is the model, not the look: teacher-n.glb's eyeballs face inward, so the one-sided paint culled iris and pupil and showed the inside of the back wall. Their three parts are now painted two-sided | **integrated** |
| N | **woodcut** (`n_woodcut`) | White-line woodcut: hard bands, deep violet shade, pale gouges along the edges of a near-black slate cardigan, a hand-cut wobbling contour, hem taken in by 12 mm, crown of the bob let out by 1 cm | Striking, but she becomes as dark and heavy as the protagonist (0.158 in sun), merges with the board, and reads severe and authoritative. That contradicts the bible: an inexperienced substitute, not superior. Its wide, wobbling hull also draws a thin spectacle-like line in the eye-socket and nose-bridge creases (the inverted hull's known crease artifact), left unfixed because the scheme is not shipped | experiment only |

The two schemes for Q, and the two for N, differ in medium (paint against print, chalk
against cut block), in value plan and in line, not just in strength.

## 3. What was integrated

| Character | Look (`assets/characters/…`) | In one sentence |
|---|---|---|
| Protagonist | `protagonist/protagonist_look.tres`, "charcoal (integrated)" | Still the black-gakuraned, grey-skinned, spiky-haired boy, now drawn in charcoal on the room's paper: a slate that catches the sun, erased light along his edges, hair read by its strands |
| Q | `q/q_look.tres`, "oil (integrated)" | Still the ordinary, broad, over-familiar classmate in a green hoodie, now in thick oil with the room's olive and ochre, his heavy lids legible, the shoulder-seam skin painted over |
| N | `teacher_n/teacher_n_look.tres`, "chalk (integrated)", plus a `Look` node in `teacher_n.tscn` | Still the young substitute with a dark bob in a sage cardigan, now drawn in the room's light and line, soft pastel, slim and uncertain rather than pale and pear-shaped |

**Heterogeneous but one world.** The three looks share the room's light model, its shade
colour family, its single ink and its paper, but use three media: charcoal, oil and chalk.
Each also has its own value key: dark (protagonist), mid and warm (Q), light and cool (N).

**Unchanged:**
- every GLB, rig, skin and animation clip;
- the motion profiles, and N's authored idle layers;
- dialogue and portraits;
- interaction anchors and collision;
- N's hidden-until-entry placement, `NEntryPath`, `NPresence` and story flags;
- Q's camera shot `q_talk` and its focus logic;
- the player controller and camera rig.

## 4. In-game verification

All frames come from `tests/capture_character_integration.gd`, run by the
`Character integration capture` workflow. It boots `main.tscn`, enters the real classroom
and photographs the real wrappers (the player's protagonist and the room's `Actors/Q` and
`Actors/N`) under the room's own sun and environment. Columns differ only in the look the
applier carries. Blender or offline renders are not used anywhere as evidence.

Committed sheets:
- `docs/screenshots/character_integration/final/` (before / second scheme / after);
- `docs/screenshots/character_integration/round1/` (before / v1 experiments).

| Required comparison | Sheet(s) |
|---|---|
| Protagonist in the classroom | `final/protagonist_gameplay__before_after.jpg`, `final/protagonist_body_sun__before_after.jpg`, `final/protagonist_body_shade__before_after.jpg` |
| Q close-up and dialogue | `final/q_face__before_q_paper_after.jpg`, `final/q_face_three_quarter__before_q_paper_after.jpg`, `final/dialogue_dialogue_q__before_after.jpg` |
| N close-up and in scene | `final/n_face__before_n_woodcut_after.jpg`, `final/n_lectern__before_n_woodcut_after.jpg`, `final/dialogue_dialogue_n__before_after.jpg` |
| All three under the same light | `final/lineup_lineup_sun__before_after.jpg`, `final/lineup_lineup_shade__before_after.jpg`, `final/lineup_lineup_game__before_after.jpg` |
| Motion | `final/q_talk__before_after.jpg`, `final/q_walk__before_after.jpg` |

The dialogue frames come from the game's own click path and camera (`q_talk` focus) and
from `play_conversation(&"n_class")`. They show the 2D portraits, unchanged. The before
and after columns are taken in one session, so they can stop on different lines of the
same conversation.

Mean luminance of each character's drawn pixels, from the `ARTNOTE` lines of capture run
43918819332 (the committed `final/` sheets):

| Frame | Protagonist before → after | Q before → after | N before → after |
|---|---|---|---|
| Lineup, sun | 0.177 → 0.186 | 0.193 → 0.189 | 0.298 → 0.241 |
| Lineup, shade | 0.135 → 0.151 | 0.147 → 0.144 | 0.239 → 0.175 |
| Solo, shade | 0.090 → 0.110 | — | 0.223 → 0.174 (woodcut 0.108) |

## 5. Tests and checks

- `tests/imported_assets_test.gd` holds N to the same look contract as the other two:
  - every one of her 28 surfaces is painted, and some but not all carry ink;
  - ORIGINAL and PIGMENT are reachable and reversible;
  - the rebuilt meshes differ only in `CUSTOM0`, with the same AABB and bone count.

  Exactly six of her surfaces (sclera, iris and pupil, both eyes) use the two-sided shader;
  the other characters use none. Her wrapper must carry **no** motion profile (`"motion": ""`), because she plays her own
  loops.
- `build_character_looks.py --check` (Godot CI) now also covers N's look and the two kept
  experiments.
- No test was skipped, weakened or removed.

## 6. Inventory of changed and added files

| File | What |
|---|---|
| `assets/shaders/characters/character_paint.gdshaderinc` (+ `.uid`) | the paint body: opt-in stroke marks and shaping (defaults reproduce the old output) |
| `assets/shaders/characters/character_paint.gdshader` | one-sided entry shader (`cull_back`), the notes |
| `assets/shaders/characters/character_paint_two_sided.gdshader` (+ `.uid`) | two-sided entry shader, for N's inward-facing eyeballs |
| `assets/shaders/characters/character_outline.gdshader` | opt-in shaping, wobble |
| `assets/shaders/characters/character_shape.gdshaderinc` (+ `.uid`) | shared silhouette shaping |
| `art/characters/build_character_looks.py` | per-part hulls, `two_sided` parts, N target, experiments |
| `art/characters/look_experiments.py` | all scheme palettes and the shipped selection |
| `assets/characters/protagonist/protagonist_look.tres` | regenerated: charcoal |
| `assets/characters/q/q_look.tres` | regenerated: oil, shoulder fix |
| `assets/characters/teacher_n/teacher_n_look.tres` | new: chalk |
| `scenes/environment/characters/teacher_n.tscn` | `Look` applier node |
| `scenes/dev/character_lab/looks/{q_paper,n_woodcut}.tres`, `before/*.tres` | experiments and frozen option C (export-excluded) |
| `scripts/actors/character_look_applier.gd` | doc comment only |
| `tests/imported_assets_test.gd` | N in `CHARACTER_LOOKS`, "no motion profile" rule |
| `tests/capture_character_integration.gd` (+ `.uid`), `.github/workflows/character-integration-capture.yml` | in-game capture |
| `docs/CHARACTER_INTEGRATION{,.zh-CN}.md`, `docs/CHARACTER_ART.md`, `docs/screenshots/MANIFEST.json`, `docs/screenshots/character_integration/` | documentation and evidence |

No model, texture or animation file changed; there are no textures. All looks are
hand-authored parameters, not generated assets, so `ASSET_PROVENANCE.md` needs no new row.

## 7. Unresolved, and decisions for the owner

1. **Q's shoulder seam** is painted over, not fixed. The skin still pokes through the
   hoodie by a few millimetres; it is now the hoodie's colour and carries no ink. A real
   fix is a local garment patch on the approved source, which needs your authorisation
   (`Q_MODEL_MIGRATION.md` §8).
2. **How far to lift the protagonist.** The charcoal look keeps the gakuran dark on
   purpose: it is his identity. Lifting it further would read better from above, but would
   move him away from the portrait.
3. **N's cardigan hue.** Kept in her sage family. The woodcut scheme suggests a darker,
   stronger costume. It was rejected for this task because it makes her authoritative; it
   is your call if her role is meant to harden later.
4. **N's model** has inward-facing eyeballs, worked around in the look; turning them in the
   source is a one-line fix for her next model revision. It still has its 16-joint rig, no face morphs (no blink, no expression) and
   a helmet-like bob mesh. Its stripes are now hidden by one hair tone. A remodel, if
   wanted, is a separate task.
5. **Hands.** Q's mitten-like hands and N's simplified hands are unchanged.
6. The seated classroom student was out of scope in that integration. The later requested
   surface refinement below includes it; its model and seated placement remain unchanged.

## 8. N and the seated student's surface refinement (2026-11-18)

**Scope/status.** Implemented material proposal against base `42b25b29adc53bfb36d2c6f5be7fcf4ee948b6b6`,
not owner visual approval. This is not the retired issue #188 overlay experiment. The two
production looks already use the painted pipeline. Their roughness is visual coarseness,
not a request for lower PBR roughness or glossy skin: coarse pigment/contour, generic hair
hatching and little separation between fabric types. N has no UVs; the student's main
clothing surfaces also have none. Upscaling a bitmap cannot add detail to them.

### Implementation and boundaries

- The existing `character_paint.gdshaderinc` gains opt-in `pigment_blend` (continuous glaze
  between pigment steps), `patch_feather`, and `detail_kind/strength/scale/tint/origin`.
  Kind 1 is fine V-shaped knit, 2 is woven twill, 3 is curved angular hair flow. Detail
  changes diffuse colour only: roughness stays 1, metallic/specular stay 0, with no extra
  normal, texture sample, geometry, pass or material slot.
- Clothing uses triplanar projections of the existing rest coordinates. Projection weights
  come from rest-position derivatives, not a posed/view normal; moving a shoulder must not
  rotate the weave on the garment. Thread contrast fades with `fwidth` before it becomes
  sub-pixel. This is an anti-aliasing measure, not a measured FPS improvement.
- `refined_teacher()` keeps N's sage cardigan, cream blouse and dark trousers: quieter
  broad chalk, finer knit/twill, curved brown hair strands, lower-contrast facial pigment
  and feathered glazes. `refined_student()` retains plum/cream/navy, quiets the harsh
  light/shadow skin inserts and under-eyes, and assigns knit/twill/hair by material role.
  Their outline is 5.5 mm with less wobble; fingers, facial inserts and small garment
  pieces still have no individual hull.
- Defaults are off. Only those two shipped looks opt in, before `room_keyed()`; protagonist,
  Q and the retained woodcut/paper experiments are not restyled. Regenerate with
  `python3 art/characters/build_character_looks.py`; `--check` detects drift. Do not edit
  the generated `.tres` files by hand.
- No GLB, normal, skin weight, skeleton, animation, blend shape, wrapper transform,
  collision, interaction, dialogue or portrait changes. N's six inward-facing eye surfaces
  still use the existing two-sided shader; this does not repair the source model or add
  facial expressions. The student's modelled angular features remain model geometry.

**Surface provenance.** The updated existing `.tres` resources are deterministic output
of the in-repo Python palette table; the shader is first-party code authored with Arena
coding assistance. No downloaded/traced/image-generated artwork or new runtime asset is
added. The model rights remain exactly those in `ASSET_PROVENANCE.md`; these parameter
changes do not establish rights in any other model or portrait. That shared ledger is
left untouched to avoid overlap with the concurrent environment-art PR #245.

### Reproducible comparison and regression coverage

`capture_character_integration.gd` now includes the real `Actors/SeatedStudent` without
standing it up: face/front-three-quarter, cloth, its own desk/chair, and gameplay-distance
frames. N gains a cloth close-up. `baseline` is explicitly different from the historical
`before`: it loads **n.tres and student.tres from this change's base** using
`--baseline-dir`; omitting the directory or a resource fails rather than substituting an
older/raw look. `--freeze-pose` fixes the bound idle/sit pose and blink for material A/Bs.
Do not use it to claim motion validation.

```sh
baseline="$(mktemp -d)"
base=42b25b29adc53bfb36d2c6f5be7fcf4ee948b6b6
git show "$base:assets/characters/teacher_n/teacher_n_look.tres" > "$baseline/n.tres"
git show "$base:assets/characters/classroom_student/student_look.tres" > "$baseline/student.tres"
for group in n student; do
  xvfb-run -a --server-args="-screen 0 1600x900x24" \
    godot --path . --resolution 1600x900 --rendering-driver opengl3 \
    --script res://tests/capture_character_integration.gd -- \
    --group="$group" --variants=baseline,after --baseline-dir="$baseline" --freeze-pose
done
```

At the material-only revision, the capture workflow's `refinement-n` and
`refinement-student` jobs extracted these looks from the **actual PR base SHA**, recording
that SHA and publishing two-column sheets. The current geometry revision uses §9's two
real engine sessions and swaps the actual GLBs as well; this old command alone does not. On manual dispatch, the baseline is the dispatched
revision itself; it is not evidence of a historical improvement. All columns share scene,
light, camera and pose; the base uses the current shader with its new options disabled.

`tests/imported_assets_test.gd` additionally pins the fine-detail material roles and
restrained strengths, keeps it off skin/eyes and all protagonist/Q parts, and checks their
glaze options remain off. Its existing geometry/rest-coordinate, reversible-treatment,
seated-wrapper and six two-sided-eye contracts remain in force. Exact run results and
remaining environment warnings belong in the PR, not an assumed visual pass here.

**Owner checklist:** compare face and hair in sun/shade; inspect both fabric close-ups;
check N at the lectern and the student in the actual chair; move/zoom the gameplay camera
for shimmer and silhouette readability; run the normal (unfrozen) idle, walk and sit paths
for swimming detail. Forward+ on the target GPU and Windows performance still need target
hardware verification; software/OpenGL captures are not that verification.

## 9. Authored geometry refinement: N and the seated student (2026-11-18)

**Brief/status.** The owner now explicitly permits model edits (corners and simplified
hands) and asks for the selective detail and individuality of *Disco Elysium*'s people.
That is a quality reference, not permission to copy its assets and not a claim of equivalent
finished quality. Task base: `7379ff7239bee6254ab3242901be9705488e282d`. This pass focuses on
the two previously refined NPCs. The player and Q were inspected, but their GLBs, portraits,
looks and motion are unchanged; the player's unresolved source rights are not cleared here.

### Geometry and identity

- **Both hands:** four unequal long fingers and a thumb are modelled into one closed,
  connected manifold per hand (not capped tubes stuck to a palm). Their relaxed curl,
  tapered metacarpus, thumb web and different lengths survive a silhouette cut above the
  knuckles. Existing Hand bones are used; this is not a finger-animation rig.
- **N:** preserves her narrow face, supplied jaw-length bob, sage/cream/slate costume and
  slightly uncertain bearing, not a new authoritative silhouette. The bob receives local
  corner softening and a millimetric asymmetric hem, not a generic replacement helmet.
  Cheek/jaw adjustments are millimetric, rolled cuffs cover the wrist transition. New
  hand vertices have **new** hand/forearm weights over the buried wrist, not the original
  hand weights. Six eye surfaces' winding/normals are repaired in the GLB; the production
  `refined_teacher()` removes the two-sided workaround. The old experiment is retained.
- **Student:** a broader jaw/cheek/temple and continuous nose distinguish it from N and
  the tall, inward player's model. Smaller almond eye patches follow the actual socket,
  rather than the old protruding globes/cheek pads. The short swept crop, shoulder/sleeve
  lofts, solid curved collar/lapels/pocket and selective source-form rounding replace
  blockout corners without changing its plum/cream/navy identity or making it a player clone.
  The original rigid Hand binding remains. Fourteen obsolete mesh nodes are removed:
  separate fingers/thumbs, cheek/under-eye pads and the two detached nose components.

`prepare_teacher_n.py` remains N's owner. `prepare_classroom_student.py` is the missing
student source -> runtime owner; the old 525,912-byte runtime is now its hash-pinned
`art/character_models/classroom_student/student_source.glb`. Shared authored geometry is
`tools/character_geometry.py`; NumPy and the existing teacher simplifier are build-only.
No Blender generation source is invented for the old student. Provenance, original/current
hashes and rights limits are in [ASSET_PROVENANCE.md](ASSET_PROVENANCE.md).

Both sixteen-joint hierarchies, joint order, node rest transforms and inverse binds stay
exact. N's four loops and every moving key remain exact; student still has no embedded
animation. No wrapper offset/yaw, collision, classroom placement, runtime controller,
material/rest-coordinate owner, story or portrait changes. The student is 6 mm wider but
keeps its height/sole. Runtime source budgets stay **1536 KiB**, not relaxed: N 1439.0 KiB,
student 1475.0 KiB. The student grows from 12,388 to 64,604 triangles; N 57,460 to 62,340.
That cost is disclosed, not described as a performance win or proof of artistic quality.

### Regenerate and check

```sh
python3 -m pip install -r tools/requirements.txt
python3 tools/prepare_teacher_n.py --check
python3 tools/prepare_classroom_student.py --check
python3 tests/character_geometry_test.py
python3 art/characters/build_character_looks.py --check
python3 tools/model_library.py --check
```

The fifteen geometry tests verify deterministic bytes/source pins, a closed connected
five-digit surface, valid normals/indices/weights, rig/rest/inverse-bind equality, retained
moving N actions, local rather than wholesale N hair edits, eye relief/winding and the
unchanged hard size/sole contracts. `imported_assets_test.gd` deliberately records 64
student surfaces and **zero production two-sided eye surfaces**, without loosening its
rest-coordinate/painted-skinning/seated-wrapper checks. This structural change is reviewed
in the regenerated manifest; it does not excuse a deformation or visual regression.

### Actual geometry comparison, not just a new look on the new mesh

`--variants=baseline,after` alone still swaps **looks only**. The two workflow refinement
jobs now use `tools/capture_character_geometry.sh`: exact PR head code/scenes/camera/shader
in both legs, current GLBs/looks in one real Godot process, actual base GLBs/looks in the
other. The base GLBs are re-imported between processes; current model bytes are restored
on exit. A separate manifest records base/code-head SHA, model/look SHA-256, engine and
backend. Only genuine rendered panels are joined into labelled base-left/head-right sheets;
no offline renderer or 3D-derived portrait is used. Stills hold the same idle/sit phase;
N's walk still does not establish moving-mesh quality.

```sh
baseline="$(mktemp -d)"
base=7379ff7239bee6254ab3242901be9705488e282d
git show "$base:assets/models/teacher-n/teacher-n.glb" > "$baseline/n.glb"
git show "$base:assets/models/protagonist/protagonist.glb" > "$baseline/student.glb"
git show "$base:assets/characters/teacher_n/teacher_n_look.tres" > "$baseline/n.tres"
git show "$base:assets/characters/classroom_student/student_look.tres" > "$baseline/student.tres"
printf '%s\n' "$base" > "$baseline/base-sha.txt"
# Run in a disposable evidence checkout with Godot on PATH and Xvfb available.
bash tools/capture_character_geometry.sh n 'body_sun,face,face_three_quarter,hands,cloth,lectern,walk' "$baseline"
bash tools/capture_character_geometry.sh student '' "$baseline"
```

The evidence workflow checks out the exact PR head before installing the repo-pinned
Godot version. `workflow_dispatch` still defaults its base to the dispatched revision;
identical base/head assets are not evidence of historical improvement. Full run results,
failed attempts, diagnostic counts/leaks and final-head links belong in the PR, not a
presumed pass here. Offline inspection images are explicitly not Godot evidence.

**Acceptance still separate:** Agent static frame review; unfrozen idle/walk/turn/sit
checks for wrist/shoulder seams, finger silhouette, collar/desk/chair penetration and
swimming paint; owner art approval; Windows production Forward+ GPU quality/performance.
OpenGL software capture and exact rig inputs do not satisfy those last two gates.

## 10. Second geometry pass: a tailor's silhouette and a quieter seated face

**Review base:** `350efd2a5594bc6bd37efbf237cd3f704cf82610` (#251, geometry revision 1).
The first revision's real classroom captures still showed fine strips crossing N's
forehead, a collar floating as a ring, both hands reading as similarly straight prongs,
and very wide student eye whites. The student also blended into the classroom shade at
normal camera distance. This is an authored mesh pass, not a filter on those captures.
*Disco Elysium* is a reference for selective detail and distinguishable ordinary people;
no model, texture, pose keys, or portrait is copied or traced from it.

- **Substitute N:** the supplied jaw-length bob shell and rear locks remain. Remove the
  isolated forehead tufts and tuck one temple; preserve the crown. Sculpt the narrow
  cheek, bridge, eyelid and lip planes together, transforming the existing split normals
  with the same deformation. Two turned blouse leaves replace the disconnected neck
  rings. A fitted slanted knit welt, shaped torso and hollow turned cuffs give her sage
  cardigan a readable cut over the cream shirt. Small, slender hand pads arc into a
  shallow curl; the existing hand/forearm blend still holds the wrists in the sleeves.
- **Seated student:** a sloped, close crop carries a distinct part, above a broader chin,
  cheek shelf and smaller uneven apertures. Iris/pupil/glint follow the same clipped
  lens as the sclera; the mouth, brows and ears no longer repeat round blockout forms.
  The crooked plum knit lapels, angled pocket and diagonal lap fold are physical geometry.
  Upper and lower sleeve ends share the same smoothly blended elbow weight field;
  short pads curl further than N's using the existing rigid Hand bones.
- **Classroom paint:** refine only the two production look resources through their
  existing generator; quieter sclera/lip values, broad hair accents, and an easier-to-read
  plum in shade. No global lighting, shader, character wrapper, dialogue or portrait edit.

| Runtime export | Revision 1 triangles / KiB | Revision 2 triangles / KiB |
| --- | ---: | ---: |
| `teacher-n.glb` | 62,340 / 1439.0 | 56,950 / 1314.7 |
| `protagonist.glb` (seated student) | 64,604 / 1475.0 | 46,384 / 1083.8 |

Immutable source GLBs, mesh/surface/material keys, two 16-joint bind data sets, the
seated drop, the player and Q, and N's four actions / eight moving channels stay unchanged.
Each hand is still one closed five-digit surface; the new caps and bevels are baked into
the asset, not applied at runtime. No finger articulation, new facial morphs or GPU
performance claim. See the existing commands in §9 (use the §10 base for this comparison).
The annotation previews now fit whole chunks so a dense set cannot silently drop its
last seated panel. The artifact retains unscaled PNGs. Structural checks, fixed-phase
OpenGL renders, continuous motion on the target hardware and owner art judgment are
separate; the PR records which were actually run.


## 11. Blender head studies on the existing cast

The first pass (#311) refined four runtime actors and four review-only actors in Blender.
It gave the protagonist and Q continuous hair shells. All other heads kept their indexed
surfaces. The wrapper, rest scale, rig, painted materials and existing expressions did not change.
Three classmates and B kept rigged, editable part sources and stayed out of release.

## 12. Restore the spiky silhouette and refine facial features

**Review base:** `fd11c183249ef43730fc2fdf36be77cf10669974`. The protagonist returns to his
archived indexed spikes, with uneven sways and shorter ear-side needles raked back behind
the pinnae, inspired by Robert Smith's tousled silhouette. The protagonist's face is
byte-identical to the first pass. Q keeps his continuous shell; the other six hairstyles
and the thin student's clipper crown stay as they were. No reference photo or likeness
is a game asset.

The seven other faces get paired upper creases/lower lid planes, quieter nose tips and
nostril transitions, distinct brows and clearer upper/lower lip relief. Q and N's sclera,
iris and lid openings are adjusted together. The seated student's cut eye layers, the
donors' blink rims and animated smile corners, Q's smile, B's age and all original face-key
offsets remain. Only the protagonist's `walk` upper and lower arm amplitudes are reduced;
the leg curves, cadence, other animation states and shared binder are unchanged.

See the [editable sources and matched Blender review commands](../art/character_models/sculpt/README.md).
`character_sculpt_test.py` checks both the original basis and the first-pass exports, including
which surfaces are allowed to move and the inherited face-key triangles at sampled weights.
The `refinement-protagonist` capture uses the actual base/current GLB, look and motion
profile, with the same classroom, lens and crop at walk phases 0%, 24%, 55% and 76%.
It is a comparison of held poses, not a playability verdict. The studio comparisons are
not viewport captures or owner acceptance.

## 13. Close-up evidence for issue #384: structure, material, then motion

**Scope.** Not new character art. This section fixes how a character close-up is
produced and judged, so "looks rough / looks fine enough" becomes a re-checkable
specification instead of a distant screenshot, a recoloured material or an upscaled
small crop. Story, dialogue, portraits and every shipped look are unchanged.

**Frames and their groups** (`tests/capture_character_integration.gd`):

| Group | Frames | What it answers |
|---|---|---|
| `closeup_p`, `closeup_q` | `cp_front`, `cp_front_shade`, `cp_front_backlit`, `cp_tq_left`, `cp_tq_right`, `cp_side`, `cp_back`, `cp_grey_front`, `cp_gameplay`, `cp_blink`, `cp_states` | front, both three-quarters and a profile in the room's own sun and shade, back-lit, a flat grey model (no ink, no pigment noise), one untouched native game-camera frame, and the 0 / 0.5 / 1 weights of a blink and of one directed face state |
| `motion_spec_p`, `motion_spec_q` | `ms_blink`, `ms_states`, `ms_run` | the same weight strips, and an animated close-up: the idle clip playing, a real head turn away and back through `NpcGaze`, a `friendly` to `listening` change through `CharacterLookApplier.set_face_state()`, and a turn round the head |
| `compare_p`, `compare_q` | the front, a three-quarter, the grey model, both strips and the run still | the dual-session geometry comparison below |

**Recorded with every frame** (`ARTNOTE`): the commit `CAPTURE_SHA`/`CAPTURE_BASE`, the
engine string, renderer and driver, the viewport, the md5 of each source GLB and shipped
`CharacterLook`, the camera (fov 45°, solved distance, spot, facing, orbit), the measured
head span in pixels, and the pose/light condition. Frames are native 1920×1080 at the
close-up scale (head about 600 ± 60 px, skull top `+0.12 m` to chin `-0.09 m` above/below
the `head` bone) and are published at that size; nothing is cropped small and upscaled.
**The 600 px scale, the angle set and the grey definition are a proposal** until the owner
freezes them.

**Deformation frames are written through the game's own channels**: `_set_blink()` for the
lid and `set_face_state()` for a dialogued state, never by setting a blend shape from the
capture. Each strip must move the drawn pixels at full weight (a channel that draws the
same pixels is a `RESULT: FAILURE`), so a face that cannot deform cannot pass as evidence.
The mesh is held still (`set_process(false)`) for a strip: this is a blend check, not motion.

**Structure before material, material before motion.** `cp_grey_front` and the grey panels
of the comparison answer structure; the painted frames answer material; `ms_*` and the
recorded run answer motion. A passing pixel check never declares the art acceptable — the
owner confirms the picture.

**Dual-session geometry comparison** (`tools/capture_character_geometry.sh`,
`character-integration-capture.yml` jobs `compare-protagonist` and `compare-q`): a real
engine session with the PR base's GLB, look and motion profile, then a fresh session with
the head's, both at 1920×1080 with the same scene, camera, shader and pose code. The
artifact's `geometry_comparison_<group>.json` records the sha256 of every input, the
protagonist's and Q's motion profiles, and explicit `model_asset_changes` /
`has_model_asset_delta` fields. Identical base/head model hashes mean this PR is verifying
capture parity, not claiming a geometry improvement; differing bytes are only a candidate
asset change and still need inspection before they can be called geometric. A look-only
swap is not a geometry comparison. Q, who had no baseline leg before, now has one.

**Run video** (`closeup-run-capture.yml`): `ms_run` under Godot's movie maker
(`--write-movie`, `--fixed-fps 24`) records a fixed step, the workflow refuses anything
outside 15–30 s (360–720 frames) and encodes it; the PNG stills and the verbatim log stay
in the artifact. The recording is a real engine run, not a CPU render or a studio shot.

**Status of this work.** Implemented and run in CI; the frames are proposals for the
owner, not art approval. The contact sheets `docs/screenshots/character_integration/`
remain artifacts and are never committed. Geometry changes must replace the real model,
re-import it and record the inputs; no frame here claims a geometry change that the GLB
does not have.
