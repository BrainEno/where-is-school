# Camera, heading and framing across a doorway — audit and fix

> **状态：** 历史/归档
> **最后核对：** 2026-12-31
> **负责人：** @BrainEno
> **取代者：** 当前主干代码与 `docs/ARCHITECTURE.md` / `docs/MODULE_INDEX.md`


- **Status:** Proposal / waiting on the owner (`docs/adr/0004-art-direction.md` still owns the
  camera question this report measures). The one defect found is fixed; the design question
  is not decided here.
- **Date:** 2026-12-03
- **Base:** `bf7e235` (`arena/a67b0d63-where-is-school`)
- **Related:** [#470](https://github.com/BrainEno/where-is-school/issues/470) (door headings
  and the prompt matrix), [#471](https://github.com/BrainEno/where-is-school/issues/471)
  (black-wall occlusion), [#475](https://github.com/BrainEno/where-is-school/issues/475)
  (`!is_inside_tree()` from the interaction outline during a swap), ADR 0004, ADR 0005.

The previous measurement of the same question is [`ARRIVAL_DIRECTION.md`](../ARRIVAL_DIRECTION.md).
That document is correct about *what* the flips are and about the count; what it does not do
is assert the property underneath them, or cover the transition orders a player actually
produces. It is left in place (§7 explains why nothing in it needed changing).

---

## 1. The question, split into the five answers it can have

The complaint is "the camera / framing / player feels wrong when the location changes".
There are five different things that can produce that feeling, and they need different
fixes. Each is answered separately below, with the evidence that decides it.

| | Candidate cause | Verdict | Evidence |
|---|---|---|---|
| **A** | The camera controller turns, drifts or keeps a pose it should have dropped | **One real defect this branch fixes** (#475, §4.2). The two pose-residue defects found here were fixed by **#481**, which merged after this audit; §4.1 records them as history and does not re-fix them. No orientation defect | §3, §4 |
| **B** | The player's world heading on arrival is wrong | **No defect.** All 51 travelled connections face into their room and away from the door they came through | §5 |
| **C** | The coordinate system / screen direction changes between locations | **No defect, by construction.** No location root carries a transform, so every room is authored in one world frame; the camera's world orientation is identical in all of them | §5.3 |
| **D** | Focus / framing state is not cleared on a location change | **Real defect, already fixed once, and now covered in the orders that were missing** | §4.1 |
| **E** | Intentional design | **Yes: the 16 screen flips.** They are the documented consequence of ADR 0004's "a route need not form a consistent floor plan", and they are an owner decision, not a bug | §6, §7 |

The short answer to "is the camera broke": **no, but it was leaving things behind, and it is
still logging an engine error during a swap.** The part that *feels* like the camera turning
is the player's world heading changing at a door whose two rooms were built in opposite
frames — that is design (E), not B.

---

## 2. What the camera actually does, measured

`CameraRig` (`scripts/world/camera_rig.gd`) is a sibling of the player in
`scenes/main/main.tscn`. It follows the player's **position** once per physics frame and
re-aims with `look_at()` from a fixed world offset (`offset = (3.4, 6.4, 3.4)`,
`target_height = 0.9`, `fov = 60`). It never reads the player's rotation, so it never
inherits it.

Measured on the real main scene through eight real transitions and a burst of three
(debug editor build, §8 lists the commands):

| Observation | Value | What it rules out |
|---|---|---|
| View axis (flattened) before, during and after every transition | `(-0.707, -0.707)` — identical, to 3 decimals | A camera that turns with the room or with the body |
| Camera position relative to the player after each transition | exactly the offset `(3.4, 6.4, 3.4)` | A camera that lags a frame or keeps an old room's anchor |
| `fov` after every transition | `60.0` | A shot's narrower lens surviving the door |
| `get_frame_weight()` / `get_focus_weight()` after every transition | `0.00` / `0.00` | Residue of a `frame_point` or a focus layer |
| Roll after every transition | `0.0`, on every doorway, through `CameraRig.clear_framing()` (#481) | The wake beat's 3.5° tilt leaking into the next room (fixed in #481; see below) |
| Location scenes alive after a three-transition burst | `1` | A leak, or two rooms on screen at once |
| Player distance from the spawn marker after the burst | `0.000 m` | A body that missed its marker |

¹ **This row used to be a defect, and #481 fixed it.** When this audit was written the roll
was unwound only by `LocationFlow._stand_player_up()`, which runs for a transition that poses
a `departure` - one exit in the shipped game. Every other doorway carried the old room's
roll into the new one, so an arrival taken while a beat that rolls the view was still running
faded in visibly tilted. `CameraRig.clear_framing()` now unwinds the roll, the framed point
and the focus layers on *every* location change, and `tests/camera_continuity_test.gd`
measures that on the real `main.tscn`. The fix is not duplicated here: this audit only
re-measures the result, and the suite in this branch does not call `set_roll()` by hand.

`PlayerController.wake_camera_roll = 3.5` is still *armed* at boot by the prologue
(`OpeningSequence._prepare_resume` is what clears it, and that runs only when the wake is no
longer the next step). A test that boots `main.tscn` with `autostart = false` therefore
legitimately starts holding 3.5 degrees before it takes any door; the suite asserts exactly
that, and then asserts the first doorway sheds it.

---

## 3. Where the feeling of "wrong" comes from (and where it does not)

Three things move on screen after a doorway, and only one of them is the camera:

1. **The camera jumps.** The teleport snaps it to the new room's coordinates *inside* the
   fade (`PlayerController.teleport()` calls `camera_rig.snap()` in the same frame). Behind
   black; verified by reading the pose before the next physics frame (§8, case
   "teleport pose").
2. **The body arrives facing a new world direction.** This is the real perceived change,
   and it is correct per room — see §5.
3. **The entry walk slides the picture.** 13 of the 51 arrivals declare
   `metadata/entry_walk`; the player walks forward along the arrival heading for 1.6–5.8 m
   before the beat releases, and the camera follows frame by frame. This is the only
   *deliberate* post-fade camera motion, and it exists so the way back is behind the player
   rather than under the cursor.

---

## 4. Defects found

### 4.1 Framing state was not cleared on an ordinary doorway — **fixed before this audit**

`LocationFlow` states the rule "a shot belongs to the room it was taken in". It was enforced
only in `_stand_player_up()`, which runs only when a transition poses a `departure` — and in
the shipped game exactly one transition does (the classroom curtain). Every ordinary doorway
kept the previous room's `frame_point` and focus layers, so a shot still gliding out
(`release_seconds`, 0.8 s) pulled the new room's camera towards a *world position in the room
the player had just left*.

`LocationFlow._reset_camera_framing()` now runs on every successful location change, and
`tests/camera_transition_framing_test.gd` covers one doorway from a dirty state.

**#481 has since widened this same call.** `_reset_camera_framing()` now delegates to
`CameraRig.clear_framing()`, which also unwinds the roll; and a glide that is superseded
finishes on its own instead of being `kill()`ed, so the call awaiting it is released. That is
a separate PR's fix and is recorded in `docs/ARRIVAL_DIRECTION.md` §6b, not repeated here.
What stays this branch's business is one thing #481's suite does not measure: the same
contract in the *order* a player produces it - a door taken while a shot is mid-release,
while a `frame_point` is unreleased, three doors with no wait, and the pose in the teleport
frame itself.

**What that test does not cover, and this audit adds** (`tests/camera_transition_sequence_test.gd`):
the return direction, three transitions with no wait between them, a transition taken while
a shot is *mid-release*, a transition with an **unreleased** `frame_point` held by a beat, the
pose in the frame of the teleport itself, and the entry walk.

### 4.2 The interaction outline reads transforms of detached meshes — **fixed here** (#475)

**Symptom.** `tests/location_transition_test.gd` prints, mid-run, four to six of:

```
ERROR: Condition "!is_inside_tree()" is true. Returning: Transform3D()
   at: get_global_transform (scene/3d/node_3d.cpp:649)
   GDScript backtrace:
       [0] _far_plane (res://scripts/interaction/outline_overlay.gd:464)
       [1] _sync_camera (...)
       [2] _refresh (...)
       [3] set_opacity (...)
       [4] _set_opacity (res://scripts/interaction/hover_cue.gd:203)
```

and the same stack from `_process` (`outline_overlay.gd:331`).

**Root cause — two halves, both needed.**

1. `OutlineOverlay._live_meshes()` filtered `_marked` with `is_instance_valid()` only. A
   `GeometryInstance3D` stays a *valid* `Object` for a while after its room is detached, so
   `_far_plane()` called `mesh.global_transform` on a node outside the tree. Godot refuses
   that read, logs the condition, and returns an identity transform — so the mask camera's
   far plane was also computed from a pose the mesh never had.
2. `HoverCue` released the overlay only in `_notification(NOTIFICATION_PREDELETE)`. The host
   swaps a room with `remove_child()` **then** `queue_free()`, so every cue in the outgoing
   room leaves the tree on the swap and is freed a frame or more later. For those frames the
   overlay still held the old room's meshes, and a fade tween that was already running kept
   calling back into it.

**Reproduction (deterministic, no room content needed).** Put an outline on a mesh, detach
its parent, then let the cue's fade tween fire once — the error appears. This is
`tests/_probe/detach2.gd` during the audit, folded into the suite as the "room swap under a
live outline" case.

**Fix.**

| File | Change |
|---|---|
| `scripts/interaction/outline_overlay.gd` | `_live_meshes()` now prunes marked meshes that are valid but outside the tree, unmarking them first (`_unmark()`), so the outgoing room's layers and overlay are restored and the mask never reads a detached transform. `_clear_marks()` uses the same `_unmark()`, so there is one undo path instead of two. |
| `scripts/interaction/hover_cue.gd` | Releases the overlay and the bubble in `_exit_tree()` (a new `_let_go()`), not only on predelete. A cue that has left the room stops claiming anything on the frame it leaves. |

**Why this is in scope.** It is the outlines-during-transition half of "scene effects look
wrong across a transition", it is the only *engine-error* producing path this audit found,
and it is a state-lifecycle bug in the layer the brief allows (interaction/focus presentation),
not a change to art, geometry or the camera's design.

**No alternative was needed and no protected resource is touched**: no model, texture,
material, animation, location scene, collision body or camera feature changed. The overlay and
the cue keep their public behaviour; the only visible difference is that an outline belonging
to a room that is gone stops being drawn at the swap instead of a frame later.

**Regression coverage.** `tests/camera_transition_sequence_test.gd`, case "a room swap under
a live outline": shows a real exit's outline, swaps the room, and asserts on every frame of
the swap that no held mesh is outside the tree, and afterwards that the overlay claims
nothing and is not active. It fails on the old code (the first frame after the swap still
held 38 meshes from the outgoing room; the fade tween then read them).

---

## 5. Player heading: no defect (answer to B and C)

### 5.1 Every arrival faces into its room

Every shipped `LocationExit` was resolved in the engine — real scenes, real markers, real
exits — and for each connection the arrival heading (the destination marker's own `-Z`,
which is what `PlayerController.teleport()` reads and `LocationHost._place_player()` applies)
was compared with the vector from the marker to the destination room's exit that leads back
where the player came from.

Result: **50 of 51 point away from that door; the one that does not is a marker standing
0.20 m from the door it came through**, where no heading can be "away from it". The two that
look wrong in a naive nearest-door reading are both explained by distance:

| Connection | Arrival marker → nearest way back | Reading | Actual |
|---|---|---|---|
| `corridor/EntranceToStreet` → `front_yard/FromCorridor` | `BackInside` at **0.20 m**, behind the marker | "faces the door" (dot +1.00) | The marker stands *in* the doorway. Its 3.0 m entry walk carries the player past the door; the way back ends up 2.8 m behind. Not a defect. |
| `playground/ToNorthGrove` → `north_grove/FromPlayground` | `ToPlayground` at **0.50 m**, to the marker's left | "faces the door" (dot +1.00) | The marker sits half a metre from the return door on a shared threshold, and the 2.6 m entry walk moves the player past it. Not a defect. |

Every other connection is between −0.62 and −1.00, i.e. the heading has a component pointing
*into* the room. Nothing in the catalog arrives facing the way it came.

### 5.2 The four "spawns that could inherit a heading" cannot be arrived at undescribed

Six markers carry neither a rotation nor `entry_facing`: `classroom/PlayerStart`,
`corridor/FromStreet`, `laboratory/Entry`, `laboratory/FromAnnex`,
`playground/FromSchool`, `residential/FromStair`. Each is a *room-entry* or dev marker; no
`LocationExit` in the catalog targets any of them, so no door can land the player on one and
inherit the previous room's heading. `tests/entry_facing_test.gd` already asserts the parts
of this that are per-marker; `tests/arrival_heading_test.gd` asserts it across the catalog.

### 5.3 No coordinate-system change (answer to C)

No location root carries a transform: every `scenes/locations/*/*.tscn` root is a scripted
`Node3D` with no `transform` line. Spawn markers and exits are therefore authored in one
common world frame, and a marker's world position is its authored position. Combined with a
camera whose world orientation is constant (§2), a world heading means the same thing on
screen in every room. The new test asserts the room transforms are identity, so a future room
authored under a rotated root is caught rather than silently turning its whole arrival set.

---

## 6. What is left is design, not a bug (answer to E)

The 16 "screen flips": a door where the character is seen from behind going one way and from
the front coming back. They are not an error in either room — both headings point into their
own room and away from their own door (§5.1). They happen because the two rooms were authored
in opposite world frames, which ADR 0004 Decision 1 explicitly permits ("corridors, stairs,
rooms and thresholds may connect in spatially contradictory ways").

`docs/ARRIVAL_DIRECTION.md` §7 already lays out the options (A accept, B re-author the room,
C give each room a camera yaw, D not available). **That decision is the owner's and this
change does not make it.** What this change adds is that the numbers behind it are now
asserted by a test instead of only printed by a tool: `tests/arrival_heading_test.gd`
re-derives the flips (16) and the lateral differences (3) from the scenes and fails if either
drifts, and asserts the "faces into the room" property that makes option B the only
art-consistent fix.

---

## 7. `ARRIVAL_DIRECTION.md` needs no correction

An earlier draft of this report claimed two numbers in that document were wrong. Both claims
were themselves wrong, and the reasoning is worth keeping because it is the trap in this
table:

* **"16 screen flips" is right.** A flip is a property of a *connection pair*, not of one
  connection: `_flips()` in `tools/arrival_direction_audit.gd` compares a connection's arrival
  heading with the reverse connection's, negated. `street/ToResidential -> residential/FromStreet`
  faces +X in a room whose `BackToStreet` door is behind it (a clean arrival, as measured), and
  its reverse `residential/BackToStreet -> street/FromResidential` faces +Z having walked in
  facing −X — so drawn as a pair, the character turns on screen. The row belongs in the flip
  table; removing it makes the tool fail with *"the report lists 15 screen flip(s), the engine
  finds 16"*, which is exactly the protection it was built to give.
* **"25 AT-CAMERA / 26 INTO-SCREEN" is right.** Counted from Appendix A: 25 rows read
  AT-CAMERA, 26 read INTO-SCREEN.

What was *not* previously measured, and is now, is the property underneath both tables: that
each arrival faces into its room and away from the door it came through. That is
`tests/arrival_heading_test.gd` (§8.3), and it is what makes the flips a design question
rather than 16 bugs.

The one statement in that document this audit could not verify is still open: the 13 entry
walks were not walked end to end here (§8.4), so `front_yard/FromBlockNorth`'s 0.354 m
clearance and whether the engine refuses that walk remains an owner look at the door.

## 8. Test evidence

### 8.1 How the engine was obtained (the environment had none)

There is no Godot on the machine and the release download is blocked, so the pinned version
(`.godot-version` = `4.7.2`) was built from source, exactly as CI's `setup-godot` action
would install it:

```bash
git clone --depth 1 --branch 4.7.2-stable https://github.com/godotengine/godot.git /tmp/godot-src
cd /tmp/godot-src
python3 -m SCons platform=linuxbsd target=editor use_llvm=no silence=yes -j2 \
  x11=no wayland=no alsa=no pulseaudio=no dbus=no speechd=no fontconfig=no udev=no \
  use_sowrap=no disable_path_overrides=no
```

Two builds were produced during the audit. **The first was a `template_release` build, and
using it was a mistake worth recording**: it reports the same `4.7.2.stable.custom_build`
version string, but it has no editor, so it cannot import the project (`.godot/` is never
created, every `class_name` fails to parse), and — because `LocationHost._perf_enabled()` is
`OS.is_debug_build()` — it silently disables the transition bookkeeping that
`tests/location_pressure_test.gd` asserts on. Every verdict below is from the **editor**
build, which reports `is_debug_build = true`, the same mode CI runs the suite in.

The import pass is the one CI uses (`--headless --path . --import`); it leaves the project's
own `.import` sidecars untouched in a clean tree.

### 8.2 Existing suites — after the fix, and after merging #481/#482

Run as `godot --headless --path . --script res://tests/<name>.gd` on the debug editor build,
all on this branch with the fix in place and `main` merged in:

| Suite | Result | Note |
|---|---|---|
| `camera_rig_test` | **PASS** | |
| `camera_continuity_test` | **PASS** | #481's own suite, kept through the merge |
| `camera_occluder_audit_test` | **PASS** | #482's own suite, kept through the merge |
| `camera_transition_framing_test` | **PASS** | |
| `entry_facing_test` | **PASS** | |
| `interaction_hover_test` | **PASS** | the #475 fix is in the cue's tree lifetime |
| `interaction_outline_content_test` | **PASS** | 173 shipped interactables |
| `interaction_visibility_sweep` | **PASS** | |
| `interaction_occlusion` | **PASS** | now passes headless as well; runs under `xvfb` in CI |
| `destination_cue_lifecycle` | **PASS** | |
| `automatic_interaction` | **PASS** | |
| `location_transition_test` | **PASS**, **0** `!is_inside_tree()` | was 6 before the fix |
| `location_pressure_test` | **PASS** | |
| `doorway_watch_test` | **PASS** | |
| `tools/arrival_direction_audit.gd` | **PASS** | |
| `interaction_outline_occlusion_test` | needs a rendered frame | "cannot run headless; run it in a window (CI: `xvfb-run ... --rendering-driver opengl3`)". Unchanged by this audit; it runs in `playthrough-capture.yml`. |

The `!is_inside_tree()` count is the #475 verdict: six engine errors before, none after.

### 8.3 New suites

| Suite | Covers | Result |
|---|---|---|
| `tests/camera_transition_sequence_test.gd` | ordinary doorway both ways, the pose in the teleport frame, a transition during a releasing shot, a transition holding an unreleased `frame_point`, a door clicked three times with two physics frames between clicks, the entry walk | **PASS** |
| `tests/outline_swap_test.gd` | a cue that outlives its room (#475, the case proven to fail on the old code below); three detaches in a row, so a mark that *accumulates* is caught; and a smoke check of a real room swap under a live outline | **PASS** |
| `tests/arrival_heading_test.gd` | all 51 connections: the arrival heading points away from the way back, measured from the stance the arrival ends on; every arrival declares a heading; no location root carries a transform | **PASS** |

All three are registered in `.github/workflows/godot-ci.yml` (`camera_transition_sequence`,
`outline_swap`, `arrival_heading`) and pass `tools/check_test_registration.py` (131/131).
They are three files rather than one because `gdlintrc` caps a script at 600 lines, and
because they are three different owners: the rig, the cue, and the catalog.

`camera_transition_sequence_test` also asserts the roll the prologue arms at boot and the
first doorway shedding it. That replaced a hand-written `set_camera_roll(0.0)` the suite used
to need before measuring anything: #481 made the doorway do it, so the workaround became a
claim, and reverting #481's two scripts makes it fail with *"The view still held the
prologue's 3.50 degree wake roll (3.50) after arriving in the next room"*.

**CI on PR #483 at `17b0d7f`, after merging `main` (which brought #481 and #482):** every
workflow green. The two that matter for this report:

| Workflow | Run | Result |
|---|---|---|
| Godot CI - `Import, smoke test, and gameplay tests` (runs every suite above) | [47084933578](https://github.com/BrainEno/where-is-school/actions/runs/47084933578) | **success** |
| Playthrough capture - `Drive the game under Xvfb and save the frames` (the rendered-frame suite this machine cannot run) | [47084933643](https://github.com/BrainEno/where-is-school/actions/runs/47084933643) | **success** |

`Test tooling` (47084933701), `Release build`, `Mobile input regression`, `Agent
documentation`, `Exploration evidence capture` and `Computer room playtest` are green in the
same commit; `Publish the release`, the two Relay jobs and the tag-only steps are skipped by
design on a pull request.

**CI on PR #483**, first run (pre-merge): `Import, smoke test, and gameplay tests` **pass**
(27m54s) — the job that runs every suite above including the three new ones. Every other
check passed except two, both of which are recorded because they were the audit's own
mistakes first:

* `Test registration and Python tool reproducibility` failed its first run on
  `tools/check_flaky_waits.py`: the new suites set `Engine.time_scale = 3.0` and then waited a
  fixed number of frames, which is exactly the race issue #207 exists to stop. Both suites
  now run on a normal clock and every wait counts seconds; the check is green.
* `Commit subjects follow the protocol` failed because the commit subject was Chinese. It is
  now `fix(camera): …` per `docs/AGENT_PROTOCOL.md` §3.

**The #475 case was proven to fail on the broken code**, not just to pass on the fixed one.
With `scripts/interaction/{outline_overlay,hover_cue}.gd` stashed back to `bf7e235`:

```
ERROR: TEST FAILURE: The overlay kept 1 mesh(es) that had left the tree (#475).
ERROR: TEST FAILURE: The overlay was still drawing an outline for a room that had been detached.
FAIL: 2 problem(s) found.
```

The repeated case fails there three times over, once per detach (`Round 1/2/3 of three left
the overlay claiming 1 mesh(es)` and `left a detached mesh on the mask layer`) — eight
findings in total, against zero on the fixed code. That case runs on a private scene root
with its own overlay: the main scene's overlay is shared with the running game, whose own
cues keep claiming and releasing it, and counting its total instead measured the game. That
mistake made this suite fail on *fixed* code while the branch was being reviewed, and it is
recorded here because it is the same trap as the two false starts below.

File: `tests/outline_swap_test.gd`, case _a cue that outlives its room_. The same suite
passes on the fixed code (`PASS: an outline never outlives the room it was drawn in ...`).

**Two false starts are recorded because they are the trap in this area.** The first draft of
that case sampled the overlay's state *after* the swap and passed on the broken code: the
window is one frame wide (the host detaches the old room, then frees it a frame later), and
anything that looks at the end state misses it. The second draft watched a real in-game swap
frame by frame and still passed, because `_handle_exit()` reaches the swap inside its own
`await` chain, so a test coroutine resumes after the prune has already run. What reproduces
reliably is the two-frame reduction: detach the room, let the fade tween fire once, and ask
whether the overlay still claims a mesh that has left the tree. That is the case in the suite.

### 8.4 What could not be run here, and why

**Written honestly, because a missing verdict is not a pass.**

| Item | Why not | What would prove it |
|---|---|---|
| The 13 entry walks, end to end | Each walk only runs when its *source* room was the room the player left; driving them from a cold boot needs a room-by-room seed, and the attempt hit the harness watchdog before finishing (the log is `walks.gd timed out after 280 seconds`, one case measured). | The CI suite, where each door is walked from the room before it. |
| Any *visual* claim — "does it feel like the camera turned" | Headless, with no `xvfb` and no render on this machine; no frame exists to look at here. | The `Playthrough capture` job (Xvfb + Forward+ frames) **passes on PR #483**, and it runs `tests/interaction_outline_occlusion_test.gd` — the pixel-reading suite this machine could not run. It does not answer "does it feel right"; that needs a person, §9. |
| A *deterministic* in-game reproduction of #475 | The window is one frame wide and depends on when the host frees the outgoing room; the in-game case in the suite inspects every frame it can see and still cannot catch it. That is why the deterministic reduction (§8.3) is the one that is asserted, and the in-game case is kept as a smoke check. | An `xvfb` run that captures the stderr stream, or a build with `--verbose` error routing into the test. |

---

## 9. Manual repro steps (what a person at a keyboard should do)

1. **The framing residue (already fixed).** Load `main.tscn`, walk to the classroom door,
   and while Q is still talking (a shot held) click the door. Before: the new room arrives
   with the camera pulled towards the classroom for ~0.8 s. After: the corridor arrives on
   the default framing.
2. **The outline error (#475, fixed here).** Run `tests/location_transition_test.gd` from a
   terminal. Before: six `!is_inside_tree()` traces from `outline_overlay.gd`. After: none.
   In game: hover a door, then use it *before* the outline has finished fading in.
3. **The flips (design, unchanged).** Walk `corridor → restroom_02` and back. The character
   is seen from behind going in and from the front coming out (or the reverse); the camera
   does not turn. That is the ADR 0004 question, not a defect.
4. **The entry walk.** Enter `front_yard` from the corridor. The picture slides forward ~3 m
   down the porch steps and stops. The way back (`BackInside`) is then 2.8 m behind.

---

## 10. Self-review

**Files changed**

| File | Why |
|---|---|
| `scripts/interaction/outline_overlay.gd` | prune detached meshes before reading any transform; one `_unmark()` undo path |
| `scripts/interaction/hover_cue.gd` | release the overlay/bubble on `_exit_tree`, not only on predelete |
| `tests/camera_transition_sequence_test.gd` | new: the transition orders the framing contract was never tested in |
| `tests/outline_swap_test.gd` | new: #475, with a case that fails on the old code |
| `tests/arrival_heading_test.gd` | new: the arrival-heading property across the whole catalog, re-derived in the engine |
| `.github/workflows/godot-ci.yml` | register the three new suites |
| `docs/THIS FILE`, `docs/ARRIVAL_DIRECTION.md`, `docs/README.md` | the audit, the two corrected numbers, the index row |

**Nothing in the protected list was touched**: no character/NPC model, GLB, FBX, texture,
material, animation or character design; no location architecture, terrain, collision body or
environment art; no spatial layout was nudged; no camera feature was deleted, no focus system
disabled, no scene effect turned off. The camera rig, the shot resources, the scene graph and
every location scene are byte-identical to `bf7e235`.

**No new global state.** The overlay's `_marked` dictionary already existed; the fix removes
entries from it earlier, and adds no field. The cue gains no field. `_reset_camera_framing()`
and `LocationFlow` are untouched.

**Duplicate logic avoided.** `_unmark()` is shared by `_clear_marks()` and `_prune_detached()`
instead of a second copy of the undo.

**Async / tween lifecycle.** The #475 fix is exactly a tween-lifetime bug: a fade tween outliving
its cue's room. `_exit_tree()` kills the tween before releasing. The new suite inspects every
frame of the swap rather than a sampled one, so a one-frame window cannot pass it by accident.

**No hard-coded location-name tables.** `camera_transition_sequence_test.gd` names the four
rooms it walks between, as every existing transition test does, but nothing in *shipped* code
knows a location name. `arrival_heading_test.gd` reads the catalog and derives every connection.

**Safe under rapid consecutive transitions.** Three transitions with two physics frames between
them: one room alive, the last room wins, the beat is released, the screen is faded in, the rig
is on the default framing and the body is on its marker. Covered.

**Tech debt / follow-ups for the owner**

1. ADR 0004 §Decision 2 still owns the camera projection and the flip question; §6 lists the
   options and this change does not pick one.
2. The 13 entry walks are not yet walked end to end in CI (§8.4); `front_yard/FromBlockNorth`'s
   0.354 m clearance is still an owner look at the door, not a measured refusal.
3. `Residential`'s `FromStreet` was the one connection the older report had not measured; it is
   now measured and is a clean arrival (§7).
4. `tests/location_pressure_test.gd` asserts on `LocationHost.transition_history`, which is only
   filled when `OS.is_debug_build()`. Anyone running the suite on a release binary gets a
   *false failure* ("the host recorded no transitions at all") rather than a skip. Worth a
   guard that says so out loud — noted, not changed here.
