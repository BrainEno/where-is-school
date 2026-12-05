# Runtime Architecture

This document defines boundaries, not an excuse to build every planned subsystem immediately. Implement a subsystem when a playable requirement needs it; keep its ownership clear as it grows.

## 1. Top-level structure

~~~text
project.godot
scenes/
  main/                 # project entry scene and high-level composition
  actors/player/        # player scene and reusable actor scenes
  locations/            # authored location scenes, not procedural world data
  environment/           # reusable architecture and prop scenes
  ui/                   # menus, HUD, dialogue, journal
  cutscenes/             # authored in-engine sequences
scripts/
  autoload/              # very few application-wide state services
  actors/                # movement and actor behavior
  interaction/           # interaction contracts and targeting
  dialogue/              # dialogue runtime and adapters
  rpg/                   # inner voices and the one dice core
  world/                 # world state and spatial rule behavior
  save/                  # serialization and migration
  ui/                    # UI-specific presentation logic
data/
  dialogue/              # narrative content, not hard-coded in gameplay scripts
  inspections/           # object descriptions, per language
  abilities/             # inner-voice values, passive rules, and their text
  characters/
  items/
  locations/
assets/
  characters/
  environment/
  materials/
  audio/
  fonts/
addons/                   # editor-only tooling; nothing here ships (see 5i)
tests/
docs/
~~~

Directories are created when a real asset or implementation lands; do not add large collections of empty placeholders.

## 2. Dependency direction

Keep dependencies moving from presentation toward application/domain logic:

- **Scenes** compose nodes and resources. A scene should not own the entire narrative or save implementation.
- **Actor scripts** own local movement, animation requests, and actor state.
- **Interaction** identifies a target and requests an action; it should not decide how dialogue UI is drawn.
- **Dialogue runtime** advances a content graph and emits presentation events. It should not directly manipulate arbitrary level nodes.
- **UI** renders state and sends player intent. It should not become the authoritative story-state store.
- **World state** owns named story/world flags and offers small APIs.
- **Save system (future)** serializes explicit data snapshots. It must not serialize arbitrary live Nodes or scene-tree references.

Use signals at clear boundaries. Do not create a global event bus by default; first consider a direct reference, a signal on the owning node, or a narrowly scoped controller.

### Leaf modules

A value that every layer needs - a colour, a locale tag, a file name - belongs in a **leaf**:
a script that imports nothing and owns no state, so naming it from the dialogue or actor
layer does not drag the interface in behind it. `Palette` (`scripts/theme/palette.gd`) is the
first and is enforced: `tools/check_ui_palette.py` fails it if it loads anything or names a
UI class, and fails any colour value written out in a second file (issue #210). `MenuStyle`
re-exports `Palette`, so the menus keep their existing names.

## 3. Autoload policy

The registration order is in [`project.godot`](../project.godot). The table describes
what each process-wide service owns.

| Autoload | Script | What it owns |
|---|---|---|
| `Diagnostics` | `scripts/autoload/diagnostics.gd` | bounded offline event history across scenes; player-initiated local export, never a gameplay state store (see §7c) |
| `GameState` | `scripts/autoload/game_state.gd` | runtime story flags and snapshot/restore of those flags |
| `NarrativeState` | `scripts/autoload/narrative_state.gd` | append-only narrative knowledge entries (observed / reported / recalled / imagined), de-duplicated by id, with snapshot/restore |
| `Save` | `scripts/autoload/save_manager.gd` | versioned save payload and verified save/restore, see §7 |
| `Loc` | `scripts/i18n/loc.gd` | the current locale, the locale tables, and the `locale_changed` signal (see §5b). Writes only `[display] locale` of `SettingsStore.PATH` |
| `CueAudio` | `scripts/audio/cue_audio.gd` | the four synthesised interaction cues, built once at startup (see §5e) |
| `Music` | `scripts/autoload/music_player.gd` | the one background-music player, on its own `Music` bus, for the whole session (see §5m) |
| `Settings` | `scripts/autoload/settings_manager.gd` | preferences, bindings and active input device |
| `Session` | `scripts/ui/game_session.gd` | title, new-game and save-and-quit transactions |

- **GameState** is not a dumping ground for quests, dialogue UI, scene transitions,
  audio, inventory, settings, or save-file I/O.
- **NarrativeState** exists because knowledge categories are used by dialogue,
  inspection, and presentation independently of gameplay flags; see
  `docs/adr/0002-dialogue-and-narrative-state.md`.
- **Loc** is an autoload because two unrelated scenes (the HUD and the dialogue panel)
  have to agree on the language within a frame, and because the settings that pick it
  are read before any scene exists. It loads every language's table at startup; see §5k.
- **CueAudio** is an autoload because the pointer, the props and the interactions all
  make the same four sounds and must therefore be the same four buffers; it owns no
  nodes beyond its four players.
- **Music** is an autoload because the background music must *not* belong to a room: a
  player inside a location restarts with the location, so every doorway would restart the
  take, and a player per room would overlap for a frame during a transition. It owns one
  `AudioStreamPlayer` and one stream, and it refuses to restart what is already playing.
- **Diagnostics** must see startup and normal teardown as well as scene changes. Its
  recorder and single I/O worker do not own the game state, handle gameplay errors or
  publish a general-purpose signal bus. Settings may explicitly request an export.

Add another autoload only when:
1. multiple independent scenes genuinely need the same service;
2. ownership and lifecycle cannot be expressed cleanly by a scene-level node;
3. the API is small and documented;
4. tests can validate it independently.

The save manager uses a versioned save schema and stays separate from GameState and Diagnostics.

## 4. Scene ownership

- The main scene composes the active location and persistent application-level nodes.
- Location scenes own their local geometry, navigation affordances, lighting, and location-specific interactive props.
- Reusable architecture/prop scenes belong under scenes/environment/.
- The player scene owns its controller and nothing about the camera. A `CameraRig` sibling in
  the main scene owns the camera, its offset, its field of view and its roll, and follows the
  player's position once per physics frame (ADR 0004 decides what that framing looks like).
  The player keeps `set_camera_roll`/`settle_camera_roll` as thin entry points because the
  sequence director already speaks that vocabulary.
- UI scenes should be replaceable without rewriting narrative data.

Avoid hard-coded NodePaths that reach across unrelated scene ownership. Prefer exported Node references, signals, groups used for a documented purpose, or explicit service APIs.

## 5. Narrative data contract

Dialogue content must be separate from gameplay scripts. The current milestone
implements a project-owned layer (see ADR 0002) that satisfies the requirements
below.

> **Recorded conflict.** Earlier revisions of this section described the Dialogic 2
> integration spike as an open decision and asked for it to be run before choosing.
> The implementation went ahead with the in-project layer, and ADR 0002 records that
> choice. The spike has not been run and is no longer planned; ADR 0002 stands. The
> paragraph below is kept as the checklist that decision had to satisfy.

Before adopting a dialogue addon or format, validate that it supports:
- long Chinese text and readable typography;
- named speakers and portrait identifiers;
- choices and conditional choices;
- story flags and explicit state changes;
- history/backlog and accessibility controls;
- interruption by environmental events;
- deterministic serialization of the current conversation state, if mid-conversation saves are required.

**What happened instead.** The checklist above was met by the in-project layer
described in §5b and ADR 0002; no dialogue addon is installed or pinned. The bounded
Dialogic 2 spike was never run and is no longer planned, so it is not a pending task:
the requirements it was meant to test are the ones the shipped layer is held to by the
content and runtime tests. The paragraphs that asked for the spike are kept only as the
checklist it had to satisfy. If a later decision reopens the question, it starts as a
new ADR, not as an implicit migration.

## 5b. Where text lives (implemented contract)

Every line the game says is data, in two languages, loaded by chapter:

- `data/dialogue/<locale>/<chapter>.json` — conversations (ids, speakers, text,
  `next`, choices, effects, conditions, narrative source);
- `data/inspections/<locale>/<chapter>.json` — object descriptions, their prompt,
  the first-read and repeat text, the optional recollection, the knowledge entry
  they record and the effects they apply once;
- `data/locale/<locale>.json` — the short strings the interface generates
  (prompts, objective labels, source badges, end card).

`DialogueGraph`/`DialogueLibrary` parse and validate the dialogue,
`InspectionLibrary` the descriptions, and `L10n` (static) plus `Loc` (autoload,
persisted in `user://settings.cfg`) the interface strings. Both language trees must
have identical structure; `DialogueParity` compares them node by node and reports
any dropped node, choice or effect. Authors edit JSON, not GDScript; the schema and
the editing rules are in `data/dialogue_schema/README.md`. Since Phase 6a.1 they can also
edit it from inside the editor, both languages at once, through the dock described in
§5i — which is a convenience over the same files, not a second format.

Nothing in `scripts/` may hold narrative text. The only literals left in scenes
(`prompt_text`, `end_card_title`) are fallbacks used when content is missing, and
the dialogue controller prefers the localized key or the inspection's own prompt.

The display language can change at any time: `Loc.locale_changed` makes the
dialogue controller rebind the open conversation to the same node id in the other
language, re-resolve the prompt, redraw the backlog and re-translate the objective.
No scene reload, no lost state.

A rebind is a **re-render, not a new event**. The runtime re-emits the node it is
standing on; the controller marks that window (`_republishing`) and neither applies
effects, records knowledge, rolls a check, nor appends anything. History is stored by
identity, never by text (see §5g), which is what makes repeated `en → zh-CN → en →
zh-CN` switching idempotent — the case issue #18 reported.

The validator is only worth what it proves, so its walk follows the runtime's edges
and nothing else: a `choices` node reaches only its options' targets (the runtime
blocks `advance()` while an option is on screen), a `check` node reaches only its
`success`/`failure` targets, and only an ordinary node falls through to the next node
in file order. A line parked after a hub with no edge of its own is therefore reported
as unreachable — which is what issue #20 was: the walk added a sequence edge the
runtime never takes, and dead lines passed CI. When no option is available or a
skipped `check` node has no branch of its own, the presentation ends instead of
advancing somewhere the schema says is unreachable, so "unreachable" in an error
message means unreachable in play.

## 5c. Inner voices and checks (implemented contract)

The ability system is deliberately small and lives in three places, each with one
job:

- `scripts/rpg/check_resolver.gd` — the only code that throws a die. Pure maths
  (`2d6 + value + modifier >= difficulty`, provisional), an injected session seed, and a result
  dictionary. It knows nothing about content, UI or flags.
- `scripts/rpg/inner_abilities.gd` — reads `data/abilities/abilities.json`
  (values, speakers, passive rules) and `data/abilities/<locale>.json` (names and
  descriptions), validates them strictly, and reports every problem with a file
  path, an ability id and a speaker id.
- `scripts/world/inner_voice_director.gd` — decides *when* a passive voice may
  speak: event triggers, `once` per rule, a per-voice session cap, no two
  unprompted lines in a row, and silence while an authored beat, a conversation or
  the end card owns the frame.
- `scripts/dialogue/character_directory.gd` — the presentation side of every
  speaker. Ordinary characters come from a short explicit list; inner voices come
  from the registry (see below).

A check itself is dialogue data, not a script: a node carries a `check` block with
an ability id, a difficulty, `kind` (`visible`/`hidden`) and two branch targets.
`DialogueGraph` validates the block, `DialogueRuntime` resolves it when the node is
entered, emits `check_resolved`, records the result under
`check:<conversation>:<node>` and continues to the branch. `DialogueController`
shows visible results in `CheckOverlay` and shows nothing for hidden ones.

Invariants that later work must keep:

1. exactly one dice implementation; both modes call it;
2. the RNG is injectable and seedable, so tests never depend on luck;
3. a resolved check is recorded and replayed, so re-entering cannot reroll it;
4. a failed check may never be the only route past a required beat;
5. no gameplay script may contain a roll, a difficulty, or an ability name.

### Several voices, kept apart without being rewritten

The registry is a *list* of voices; how many entries it holds is content, not code.
This milestone ships one (`orientation`) and the owner has decided the cast will
grow, so the plumbing was separated from the prose in a dedicated pass. Three
identities are never allowed to merge:

| What | Where it lives | What must be true |
| --- | --- | --- |
| `ability_id` | key of the `abilities` object | unique; the id a `check` block names |
| `speaker_id` | `speaker` field of that ability | unique across voices and ordinary characters; the only link to a profile |
| `value`, `max_passive` | that ability's fields | read per voice; one voice's number or count can never be read, spent or overwritten by another |

**Finding a voice's profile is a lookup, not a scan.** A voice's presentation lives
at `data/characters/<speaker_id>.tres`, and the directory loads exactly the speaker
ids the registry declares. There is no directory scan (which would only work in an
editor checkout, not in a packed build) and no second list of voices to keep in
sync — `CharacterDirectory.ORDINARY_CHARACTER_PATHS` stays explicit for people
only. `DialogueController._ready()` therefore loads the registry *before* the
directory. A missing profile, a profile whose `character_id` disagrees with the
speaker it is loaded for, or a speaker id that collides with an ordinary character
is a start-up error naming both ids and the file. There is deliberately **no
fallback**: a voice that speaks with another voice's name and colour is worse than
one that does not appear.

**Active checks were already per-ability**; what this pass pins down is that nothing
leaks between them. A check node names its `ability_id`, the runtime reads that
voice's `value`, and the result is recorded under `check:<conversation>:<node>`, so
two voices in one conversation keep two independent records and neither re-rolls.
Visible and hidden checks still share one `CheckResolver`.

**Passive lines resolve late, in file order.** Several voices may be able to answer
one event, so the director queues the *event* and only picks the voice when the
frame is free: `InnerAbilities.get_rules_for()` returns the rules that match in
`data/abilities/abilities.json` order and the first one still allowed to fire wins.
File order is the priority rule — deterministic, testable, and editable by moving a
line in the file — so two voices can never race for one event. Resolving at fire
time also fixes a state loss: a rule that was capped when the event happened but is
free by the time the frame clears is still considered, and the event is never
dropped in favour of a rule that could not speak. `once` stays per rule, the session
cap stays per voice, one event may wait at a time, and one unprompted line still
cannot chain into another.

ADR 0003 records the reasoning, the formula, the frequency policy and the open
design questions. It is a **proposal**: exactly one voice ships in this milestone
(`orientation`), and every number in it is provisional. The cast itself — how many
voices, what they are called, what they are worth — is the owner's decision and is
not decided by anything in `data/` today.

## 5d. The companion, and why it is not in a location

`scripts/world/companion_controller.gd` lives on the main scene, next to the player,
not inside `LocationRoot`. `LocationHost` frees everything under a location on every
transition, so a companion authored there would vanish at the first door. The
controller instead listens to `LocationHost.location_entered`, places Q behind the
player after a swap, and hides itself in any location that already has an authored
actor with the same `npc_id` — which is how two Qs are made impossible rather than
merely unlikely. It owns no dialogue: the "ask along" and "talk to Q" interactions
are ordinary `Interactable`s with a `conversation_route`, so the same director that
plays every other conversation plays those — the talk hotspot is enabled only while
Q is accompanying the player outside the classroom, and its route picks the first
walk exchange or the shorter repeat from the story flags.

**Local avoidance.** Moving people are `CompanionAvoidance`'s (a `Refcounted`
beside the controller) problem, not the map's: one shape query plus the `npc_actor`
group per physics frame feed a keep-right side choice with hysteresis and a
rate-limited blend, and a true stop when the way ahead is occupied and neither side
has room. The controller only ever receives a bent direction — the route, the
waiting band and the location seam are untouched by it — and the player closing in
during the stop band gets the same steering as a step-aside yield. Proven by
`tests/companion_avoidance_test.gd` (head-on, crossing, doorway, blocker-leaves,
scene switch, long run) against real bodies in the real corridor.

**Floors and stairs.** Q and the player walk the same navigation mesh, so they have to
stand on the same floors and take the same steps. Three layers carry that:

- **Walkable landing tops** (porch, street stair and residence stair `*LandingSurface`)
  sit on layer 6 (value 32). Outside the navigation bake (mask 25), the occluder (9),
  the ground pick (1) and the companion avoidance query (1|4), so the landing does not
  change any of those answers. The player's mask is 37 (1|4|32) and Q's is 33 (1|32).
- **The walkable top covers the navigation tread's footprint.** The mesh walks on the tread,
  so the body must have a floor everywhere the tread is. A gap between the top and the ramp's
  upper end (0.3 m on the residence and street stairs before this change) is a place the mesh
  promises and the body cannot stand.
- **Q's mask is the single source of truth** `walk_collision_mask` in
  `companion_controller.gd`; nothing else writes it at runtime (the old hardcoded `1`
  in `_refresh_visibility()` silently dropped the landing floor).
- **Layer 3 (value 4) is not Q's floor.** It holds the classroom chairs and the glass
  safety panels, and Q must not be blocked by either. Putting Q on layer 3 would have
  made it collide with both, which is why the landing moved rather than Q's mask.

A step is taken by `BodyStepUp` (`scripts/actors/body_step_up.gd`), the one rule shared
by the player and Q: when a walking body is blocked by a low, near-horizontal tread
within `max_step_height` (0.25 m, equal to the mesh's `agent_max_climb`), the body is
lifted onto it before `move_and_slide()`. Ramps are not lifted onto; they are already
walkable. Proven by `tests/companion_stairs_test.gd` (porch, street and residence stairs,
up and down, Q on the floor at each stop, never sunk into a landing) and by
`tests/step_up_test.gd` for the player.

## 5e. Targeting: pointer, facing, and the cue

`InteractionController` resolves one target per physics frame from two inputs:

- a screen-space ray from the camera through the pointer, restricted to the
  interaction layer, with the same reach and line-of-sight rules as facing for hover;
  remote clicks need only the camera view initially and validate the player's sight on
  approach. The object must be *drawn* at that pixel (`is_drawn_at_screen_ray`);
- the facing/distance score that existed before, among objects in the eye's sight *and*
  drawn somewhere on screen (`is_seen_by_camera`, the anchor-sphere rule below): what has
  no outline gets no prompt and no E.

**Two different "can see" questions (issue #115).** Line of sight
(`has_line_of_sight_from`) is about the character: rays from the player's eye height, and
only the object's declared `support_paths` (plus bodies under the interactable) may be
looked through. The pointer adds the camera's question, answered the way the
depth-tested outline mask answers it, because the pointer ray itself meets only
interaction areas and an area is not a picture - the timetable's anchor sphere pokes out
through the back of the classroom's south wall, so the camera outside that wall used to
find the sheet while the outline, correctly, drew nothing.

- *On the object* (the pixel ray enters a box around one of its outline meshes, grown by
  `PICK_PADDING`): a body ray from the camera to that entry point; any opaque drawn body in
  between hides the object at that pixel. This is per pixel, so a partly covered object is
  pointable on its uncovered part only, and asking again gives the same answer.
- *On its anchor sphere, off the object*: it counts while any part is in view - a ray to the
  centre or a corner of one of its boxes reaches the box first. When hotspots overlap,
  an eligible mesh-bounds hit takes priority over an anchor-only hit, and the nearest
  mesh-bounds hit wins. These are still bounding boxes, not pixel-accurate silhouettes.
  Only **outlined** objects (ways out) keep the whole sphere as a pointer target. A
  **marked** object - a thing to look at, a person, a control (`Interactable.CueStyle`,
  below) - is found on its boxes and otherwise only within
  `InteractionController.MARKER_ANCHOR_PICK_RADIUS` (0.18 m) of its anchor (round 24: the
  spheres, a metre or more, made it easy to click a window or a person by accident while
  walking). Facing and E are unchanged.
- *Opaque drawn* means a visible mesh under the body, on a layer the camera renders, drawn
  with at least one material that writes depth - anything but an alpha-blended
  `BaseMaterial3D` (a `ShaderMaterial`, or no material, counts as opaque). A collider with
  nothing drawn hides nothing. `GeometryInstance3D.transparency` on its own counts only on
  Forward+: Godot ignores it on Mobile and Compatibility, and the game ships on
  Compatibility. The bodies the object's own outline meshes belong to never hide it.
- *Faded walls.* `CameraOccluderFader` animates `transparency`, which by itself drew nothing
  on Compatibility - a real frame showed the classroom's south wall at 0.82 fully opaque,
  with the timetable behind it invisible. While a piece is faded the fader now swaps its
  `StandardMaterial3D`s for alpha-blended copies whose alpha follows the fade, and puts the
  authored materials back (the same resources) when it is restored; `material_overlay` and
  the outline's internal key twins are not touched. The faded wall is then see-through in
  the frame, in the outline mask, and for the pointer and facing alike. A piece drawn with a
  `ShaderMaterial` cannot be faded this way and stays opaque everywhere.
- *One wall is one obstruction.* A room's wall is often two bodies that meet at a seam, and
  the camera's ray crosses that seam, so it hits one body this tick and the other one the
  next tick. The fader treats two bodies that share a flat face and touch along it as one
  wall (`seam_tolerance`, 5 cm): both fade and both come back together, so the wall in
  front of the player does not pulse when the ray changes sides. Two walls that meet at a
  corner are two walls, and so are the two sides of a doorway; the short grace covers the
  one tick where the ray finds nothing at all, because the player is standing in the gap.
- *What is faded.* The fader casts two rays: camera to the player's eye, as before, and
  camera to the point the player faces (0.9 m ahead at eye height, `facing_reach`). The
  second ray exists because of the facing gate: standing in front of the timetable, the eye
  ray passes the south wall through the door gap, so the wall stayed opaque and the sheet
  the player faced could not be used. The fader runs before the controller in each physics
  tick (`process_physics_priority = -1`), so the controller judges the walls as the frame
  about to be rendered draws them. Declared supports are *not* looked through by this ray: the
  renderer does not know about them, and a wall drawn between the camera and a notice hides
  it whoever declared what.
- An object with no outline meshes has no outline to disagree with and is not tested.
- *A way out lists its own body as a support.* The visibility probe looks through only the
  declared `support_paths`. A door leaf, a rail post or a truck that the outline traces but
  does not declare blocks the probe from the side the anchor is not on, so the way out gets
  no hover, no outline and no prompt from there. `tests/interaction_outline_content_test.gd`
  fails any `LocationExit` whose outline mesh sits on an undeclared body.
- A hotspot that fails this test is looked past, like a switched-off one, so something
  drawn in front of the wall can still answer the pixel.
- *Consequence for content:* an object the fixed camera sees only through an opaque wall is
  not usable from there by any input. The classroom timetable hangs inside the south wall,
  which the camera always sees from outside, so it is usable only while one of the fader's
  rays (to the player's eye, or to the point the player faces) crosses `WallSouthLeft` and
  fades it - in practice, when the player faces the sheet or stands west of the door gap.
- *Not covered:* a click that starts a walk is validated again on arrival by the player's
  eye (`has_line_of_sight`), not by the camera. Pick boxes are mesh bounds, not silhouettes,
  so around a thin or irregular mesh the answer is a box's, not a pixel's.

The pointer wins when it hits something, a new pointer pick has to hold for one frame
before it replaces a different target, and facing takes over immediately when the
pointer hits nothing. `_set_current()` is the only place that assigns the target and
the only place that moves the highlight, so the cue and the E key cannot describe
different objects. `Interactable` builds its cue mesh in code, so no prop needs a
scene edit to become hoverable.

## 5f. Navigation, click-to-move, and automatic interaction

Three objects, three jobs. None of them may grow into the others.

**`LocationNavigation` (`scripts/world/location_navigation.gd`) — the data.**
A `NavigationRegion3D` that is a direct child of each location root and bakes its mesh
from *that location's own* static colliders in `_ready()` (deferred by a frame, because
siblings are still entering the tree while it runs). Runtime baking is a deliberate
choice over checked-in meshes: several locations are generated by
`tools/build_outdoor_locations.py`, so a stored mesh would go stale the first time a
box moved and nothing would notice. The bake is configured with the agent radius
(0.5 m, wider than the 0.35 m capsule so the body does not grind along walls), a
0.25 m climb equal to the body's own `max_step_height` (both bodies) so kerbs and thresholds are
ramps for both of them; the bake floors the climb to one 0.25 m voxel and the value is the same on either side, and the navigation map's own cell dimensions — a mesh whose
`cell_size` disagrees with the map is silently refused by the server, which looks
exactly like a mesh with no polygons. The geometry is collected by the component
itself (every `StaticBody3D` under the location root, at any depth, on the world
layer) rather than by the engine's source-geometry parser: a room's desks and chairs
are instanced props two or three nodes down, and furniture that is silently left out
bakes a floor plate that paths run straight through. `get_polygon_count()` and
`is_routable()` are the honest health checks — a baked mesh, and a map that can
answer a route from it — and `tests/navigation_test.gd` fails a location that bakes
nothing or whose polygons never reach the map.

The bake also measures itself, once per bake rather than per frame:
`get_bake_usec()` and `get_collect_usec()` time the whole bake and the geometry
collection inside it, `get_geometry_face_count()` is the number of collision faces
parsed and `get_polygon_count()` the number of walkable polygons produced, and
`get_bake_error()` names the reason a bake failed. A debug build prints one line per
bake; a release build prints none. The point is that "this door hitches" is a number
(the bake, and the load that precedes it) rather than a feeling.

**`PlayerController` — the only movement.** It has one `_apply_movement()` that writes
velocity, applies gravity, calls `move_and_slide()` and turns the visual; manual input
and path following both feed it a direction. A walk is started with
`request_path_to(point)`, which refuses (returns false) when control is locked, when
the map has no geometry, when the point is more than 0.75 m off the mesh horizontally
or more than 1.5 m off it vertically, or when `map_get_path()` produces no complete route
(the endpoint must reach the snapped destination). The
route that comes back is kept and walked in order: each physics frame the body steers
at the next corner, dropping any corner it has arrived at (`waypoint_radius`, 0.35 m).
The body follows the route itself rather than asking the `NavigationAgent3D` for a next
position, because the agent's own path index is updated on the server's step and lags
the body: with a long physics step the character could rock between two corners it had
already passed, indefinitely. Arrival is measured against `arrival_radius`, and a stall
watchdog (`stall_timeout`, 2 s without progress) ends a walk that is pressed against
geometry instead of letting it push forever. There is no second
movement system, and no code path sets `global_position` to fake progress.

**`PointerNavigator` — the intent.** It listens on `_unhandled_input`, so a click a
`Control` consumed — a dialogue option, the backlog, any overlay — never reaches the
world. One click resolves to exactly one of three outcomes:

1. an interactable under the cursor (picked with the same ray the hover uses, but
   without the reach limit, because a click may legitimately name something across the
   room and the player's current sight may be blocked) becomes the target: find a spot
   inside the controller's actual reach that is on the mesh, has a complete route and
   keeps line of sight, walk there, then **re-validate** — still valid, still enabled,
   still in reach and visible to the player — and call
   `InteractionController.request_activation()`, the same call E makes. Activation
   may happen earlier when the moving player reaches a clear usable position. Activation
   happens at most once, and the pending target is dropped on arrival, on failure, on
   cancellation, and on any location change;
2. otherwise, walkable ground under the cursor is a destination: the ray only tests
   the world layer with bodies (never areas), the surface normal must face up, and the
   hit point must be within `max_snap_distance` of the navigation mesh;
3. everything else is refused: the ring contracts in the refusal colour and the
   character stays where they are. No walk, no dialogue, nothing to dismiss.

**The cues the mouse draws** (`scripts/interaction/world_cue.gd`,
`hover_cue.gd`, `destination_cue.gd`, `outline_overlay.gd`). Three decisions hold them
together:

- **One palette, one pen.** `WorldCue` owns the colours (bone = where you clicked, amber =
  the thing you clicked or can use, a duller rose = refused), the outline colour, the pen
  widths and one cached unshaded alpha-only material per role. A cue is a mark, not a
  light: unshaded, no depth write, back faces drawn, so it reads on any surface without
  being lit by the room or punching a hole in what is behind it. Every mesh is built in
  code (`SurfaceTool`), so no prop, scene or camera distance needs new art.
- **Marker or outline (round 24).** Things to look at and people to talk to get a small
  green ring with a pale dot on the object itself - Disco Elysium's look/talk mark - and no
  outline; ways out (doors, gates, stairs: every `LocationExit`) keep the full outline below.
  `Interactable.cue_style` is `AUTO` almost everywhere, which resolves to the outline for a
  `LocationExit` and to the marker for everything else; `OUTLINE` and `MARKER` override it.
  The ring (`HoverCue`'s `Marker` child, `assets/shaders/interaction/look_marker.gdshader`)
  is a billboard of constant pixel size - 24 px at a 900 px high window, scaled with the
  window - placed on the centre of the meshes the outline would trace
  (`Interactable.get_marker_position()`) and moved with them every frame, so it rides on a
  person who walks. It is drawn without a depth test (it sits inside solid objects) and is
  only shown while the object is the target, which already requires it to be visible. It
  fades with the cue and breathes by a pixel. The owner had rejected a ring *on the floor*
  next to the object (below); this one is on the thing and much smaller. With the marker came
  the narrower pointer rule for marked objects (section 5e) and fewer jump-to-look windows
  in the corridor ([CORRIDOR_ART.md](CORRIDOR_ART.md), round 24).
  A person to talk to (`Interactable.uses_talk_cue`: `CueStyle.TALK`, or `AUTO` on an
  interactable that names a `speaker_id`) gets no ring. The mark is a small green speech bubble
  with three dots, drawn on the screen by `TalkBubble` (`scripts/interaction/talk_bubble.gd`):
  while the pointer is on the person's screen box its tail touches the pointer, so the bubble
  sits beside the cursor and never over the spot being pointed at; otherwise the tail touches
  the point above the person's head (`Interactable.get_talk_marker_position`). One bubble is
  shared per scene tree and claimed by the talk target, as `OutlineOverlay` is. A look target or
  a control keeps the ring. The pointer rule is unchanged: a person is found on their outline
  meshes, never on the whole proximity sphere.
- **The object is outlined, not circled.** The owner asked for the usable object to be
  shown the way Disco Elysium shows it: its own contour, traced. `HoverCue` asks the
  interactable for `get_outline_meshes()` (the nodes named in `outline_paths`, plus any mesh
  parented under the interactable) and hands them to `OutlineOverlay`, a `CanvasLayer` in
  `scenes/main/main.tscn` (layer 0, under every UI layer and above any full-screen world
  filter in the `world_filter` group, such as the imagined lesson's wave at -1). The overlay renders a silhouette
  mask into a `SubViewport` from a camera that copies the player's camera every frame, and
  runs `assets/shaders/interaction/highlight_outline.gdshader` over it: a 2 px warm line just
  outside the silhouette (scaled with the window height), a dark rim outside that, and a
  faint wash over the object. The mask viewport renders only while something is outlined.
  One object is outlined at a time; a new owner replaces the old one at once, and a late
  fade from the old owner is ignored, so a hand-over never dims the new outline. An
  interactable with no mesh to trace (an exit that is only an opening) falls back to a small
  amber diamond above its anchor. An inverted hull was rejected because it tears open at box
  corners; the `BaseMaterial3D` stencil outline because it needs a material change on every
  surface.
- **The outline is depth-aware: it traces what the player can see of the object.** An
  object behind a wall has no outline, and one half behind a post is outlined only along its
  visible part (and along the post's edge where the post cuts it). The mask is depth-tested,
  in three steps inside the one mask render: (1) the mask camera draws the whole scene
  (the player's camera's layers plus `MASK_LAYER`), unshaded and with its far plane just past
  the farthest highlighted mesh, so its depth buffer holds everything in front of the
  object; (2) a full-screen quad on `MASK_LAYER` paints the colour black without testing or
  writing depth; (3) each highlighted mesh gets a twin - an internal child drawing the same
  mesh (same skeleton and skin) on `MASK_LAYER` only, with a key material - which draws
  white in the transparent pass with the ordinary depth test, so it lands only where the
  mesh is the nearest surface. The mask's red channel is the visible
  silhouette, and the ink shader reads that channel. Both mask shaders are built in
  `outline_overlay.gd` and collapse themselves for any camera without `MASK_LAYER` in
  `CAMERA_VISIBLE_LAYERS`; the overlay clears that bit from the player's camera, so the
  frame the player sees is unchanged. The mesh's own materials and overlay (the classroom
  desks' shared ink overlay) are never touched; releasing frees the twins and gives every
  mesh back exactly the layers it had.
  - *Why a second scene pass rather than the frame's depth.* The outline is composited in
    2D over the tonemapped frame so its colours are exact; a canvas shader cannot read the 3D
    depth buffer, and a 3D full-screen quad that could (`hint_depth_texture`) would be
    tonemapped and glowed with the room. The mask pass costs a second, unlit, shadowless draw
    of what lies between the camera and the object, only while an outline is shown.
  - *Compatibility renderer.* Everything used (overlay materials, `CAMERA_VISIBLE_LAYERS`,
    `POSITION`, render priority, depth test in the transparent pass) exists in Godot's
    Compatibility renderer, and `tests/interaction_outline_occlusion_test.gd` proves the
    behaviour there on rendered pixels: the playthrough-capture workflow runs it under Xvfb
    with `--rendering-driver opengl3`, checks an open, a fully hidden and a half-hidden box
    (with a negative control that shows the outline through the wall when the mask is cut
    back to the outline layer) plus switching, release during a fade and a moving camera,
    and stores the frames under `outline-occlusion/` in the playthrough evidence artifact.
    The playthrough checks the real classroom too, at the moment the player hovers the
    timetable sheet: with the outline as shipped, without any outline, and with the mask cut
    back to the outline layer (the negative control, `03e_outline_without_depth.png`). It
    fails if a target whose sampled points are all behind opaque geometry changes a single
    pixel, or if one in plain view loses more than half its line.
  - *A visible consequence, since fixed (#115).* From the classroom's fixed camera the
    timetable sheet hangs on the inside of the south wall, which the camera sees from
    outside: the sheet is hidden unless the fader has dimmed that wall. The pointer and
    facing used to reach it anyway, so the prompt showed with no outline. Both now ask the
    camera's question (section 5e).
  - *Known limits.* Only surfaces that write depth hide the outline. A wall the occlusion
    fader has faded is drawn with alpha-blended copies of its materials (section 5e; before
    #115 the fade was `transparency` alone, which Compatibility ignores, so the wall stayed
    opaque in the frame and in the mask), so it does not hide the outline, which matches
    what the player sees through it; nor does other alpha-blended geometry. The key is pulled 2 mm + 1 mm per metre towards the camera so it never loses
    the depth test to its own surface; something closer than that in front of the object
    does not hide it. The environment's inverted-hull ink lines (`environment_outline.gdshader`)
    do not write depth, so they never hide an outline. A twin copies the mesh, skeleton,
    skin, LOD bias and visibility range, not blend-shape weights (no outlined mesh uses
    them).
- **The pointer finds the object where the outline is.** An interactable's own shape is a
  sphere around its anchor, and the anchor of a door or a notice is a point in front of it.
  As a pointer target that sphere was off to one side of the thing on screen: the door's
  cue lit while the cursor was on the floor beside it. `Interactable._build_pick_shapes`
  adds a box (the mesh's bounds, grown by 5 cm, at least 12 cm thick) for each outline mesh
  to the same area, deferred until the room has its final transforms and measured again
  whenever the visibility of the interactable or of an outlined branch changes (the
  companion is hidden until Q joins, and a hidden branch gets no box). Meshes longer than
  12 m and paint on the floor (thinner than 5 cm, lying more than 0.25 m under the anchor)
  get no box, so a click on the court still walks. Proximity is unchanged:
  `InteractionController` still ranks facing candidates by their anchor, and only those
  whose anchor sphere the sensor sphere overlaps (`_sensor_reaches_anchor`).
- **Motion is the interface, then stillness.** The ground mark lands (contracts from 1.9x
  onto its radius in 0.2 s, the dot popping in after it), sends one thin echo outwards
  (to 2.6x over 0.5 s), and then holds still for the rest of the walk: a mark that moves
  while the character walks is a mark the player watches instead of the destination. The
  outline fades in over 0.12 s and out over 0.16 s instead of switching between frames. The
  refused cue is the exception that proves the rule: its ring *contracts* with no dot and no
  echo, because an outward motion is a promise of a walk.
- **The cue is laid on the world, not on a plane.** The navigator passes the ground normal
  under the click (one short ray, only on a click) and the cue's basis puts its +Y on that
  normal, so a kerb, a ramp or a tilted floor plate gets a ring that lies flat on it. A
  click on an object walks to an approach spot that `PointerNavigator` puts on the floor
  (not at the anchor's chest height), and a refused click is marked on the ground under
  the point that was clicked, so neither mark floats in the air beside a door.
- **The cue is heard as well as seen.** `scripts/audio/cue_audio.gd` (the `CueAudio`
  autoload) owns four synthesised buffers — bone, amber, refusal and the hover tick — and the
  role that decides the colour decides the sound: the navigator calls `_announce(role)`
  before it draws, and the interaction controller's highlight makes the hover tick. The
  buffers are computed at startup, not shipped: no file per sound, no import sidecar, no
  licence. Levels live in the same file as the tones (−20 … −30 dB, under the room tone), and
  only the hover tick is rate-limited, because it is the only one the pointer can machine-gun.
  A headless run without autoloads looks the node up by path, finds nothing, and stays silent
  rather than failing.
- **Nothing here decides anything.** The navigator decides what a click meant and tells the
  cue; the cue knows no targets, routes or walks. The object's own highlight stays with
  `InteractionController` — exactly one interactable is ever lit, which is what makes "E
  uses what the cue shows" true — so a walk towards a clicked prop is drawn in the *target*
  colour at the spot the walk ends on, never by lighting the prop itself.

**The rules that keep these apart** (each one has a test):
`tests/navigation_test.gd` — per-location bake and spawn coverage, spawn→exit
reachability, arrival and post-arrival stillness, refusal of off-mesh points, an
isolated island that must not be climbed, a wall that must be walked around, manual
cancellation, destination replacement, and cancellation across a location swap.
`tests/automatic_interaction_test.gd` — click-to-talk from across the room,
immediate activation in reach, an inspectable prop, an exit (through the director, so
the transition and the story routing are the normal ones), a target disabled or freed
mid-walk, E still working, and ground clicks never activating anything.
`tests/dialogue_pointer_test.gd` — one option per click, no fall-through to the world,
digits, hover styling, layer order, and a language switch that re-renders the options.
`tests/street_prompt_test.gd` — the street's own prompt key, and the story's door
rewrite touching only the classroom door.
`tests/interaction_cue_test.gd` — the two cues as objects rather than as pixels: the ground
mark is a thin ring and a dot of about 0.3 m that lands, echoes once and then holds still;
a role decides the colour; it is laid on the ground normal it was given; a refusal contracts
and ends itself; a dismissed cue hides. The outline marks the object's own meshes and gives
them back their layers, hands over between objects without the old fade erasing the new
outline, is released when a highlighted prop is freed, falls back to the diamond when there
is nothing to trace, and a ray at an outlined mesh finds the object.
`tests/interaction_outline_content_test.gd` — the same on shipped content: every
interactable in the classroom, corridor, street, residential area, alley and schoolyard, and
the companion's, resolves meshes to trace and has a pick box for each one that should have
one; the overlay sits under every other `CanvasLayer`; nothing authored uses layer 20.

`tests/interaction_audio_test.gd` — the same cues in the ears: four distinct 16-bit mono
buffers, their peak levels, that an unknown kind plays nothing, that muting counts nothing,
that twelve hover ticks in one frame produce one sound and the next interval produces another,
and that `Interactable` and `PointerNavigator` ask for the sound that matches what they draw.

The same workflow compiles `tests/capture_playthrough.gd` with `--check-only`. No test loads
that script — only the window capture does — and a parse error in it once hid for weeks
behind a workflow that read the previous run's log: `get_tree()` does not exist inside a
`SceneTree`, and `await get_tree().physics_frame` therefore stopped the whole file from
loading. See `docs/IMPLEMENTATION_NOTES_NAVIGATION.md` §4 for the other two guards that came
out of the same failure.

## 5g. The reading surface: dialogue panel, history, name labels

The dialogue is a **reading surface at the edge of the world**, not a chat window.
The room is the picture; the panel is the text laid over its lower edge.

### Hierarchy and layout (`scenes/ui/dialogue_panel.tscn`)

```
DialoguePanel (Control, lower-left band, mouse passes through)
└── Wash            vertical ink gradient, fades the band's top edge into the scene
└── Frame           subtle PanelContainer, no border, no glow
    └── Content     VBox
        ├── SourceRule     2 px hairline tinted by narrative source
        ├── HeaderRow      SpeakerLabel (26, tracked) · RoleLabel (13, muted)
        │                  · Spacer · SourceBadge (12, tracked, muted)
        ├── TitleLabel     16, only for recollections
        ├── BodyLabel      RichTextLabel, 22, line separation 10, the largest thing here
        ├── ChoiceRule     1 px rule separating prose from options
        ├── ChoicesContainer
        └── HintLabel      12, right aligned
```

Rules the layout keeps, and why:

1. **The band never becomes the screen.** Width is 60% of the viewport, clamped to
   620-1040 px; height is measured from the content and capped at 62% of the viewport.
   A long paragraph scrolls inside the body instead of growing the panel.
2. **Type is fixed.** 22 px body, 20 px options, 26 px speaker name at every
   resolution. The panel adapts to the text; the text never shrinks to fit the panel.
3. **The name is the anchor, the role is secondary.** The speaker name carries the
   character's accent colour; the role is smaller and muted; the source is a hairline
   plus a 12 px tracked label. `observed`/`reported`/`recalled`/`imagined` stay
   distinguishable, but nothing shouts.
4. **Options are text, not buttons.** Flat, left aligned, numbered, one per line; hover
   raises the line and draws a 2 px margin mark. They keep
   `mouse_filter = MOUSE_FILTER_STOP` and `focus_mode = FOCUS_NONE` so a left click
   selects exactly one option and never leaks to the world, and the 1-9 keys go through
   the same `choice_selected(index)` signal. Everything else in the band is
   `MOUSE_FILTER_IGNORE` and the band root is `MOUSE_FILTER_STOP`, so a click on the
   reading surface itself continues the line (`_gui_input` → `_request_advance()`), a
   click while a choice is open does nothing, and a click outside the band is swallowed
   instead of continuing the line from the other side of the screen.
5. **No portraits yet.** The layout leaves the left margin and the free space above the
   band for a future portrait; nothing renders one. (Portrait art is not in the
   repository and must not be faked with a placeholder silhouette.)
6. The panel is measured, not tuned: `_settle_layout()` runs in two passes, first
   applying the width the text will wrap at, then measuring what that produced.
   `tests/dialogue_layout_test.gd` asserts the result at 1280x720, 1600x900 and
   1920x1080 with long English, long Chinese, three paragraphs of recollection, four
   long options, an over-long name and role, and an inner voice.

The panel's public surface is unchanged by any of this: `advance_requested`,
`choice_selected(index)`, `backlog_requested`, `show_line`, `set_choices`,
`refresh_static_text`, `redraw_current_line`. Presentation changes; the controller and
the runtime do not.

### History by identity (`scripts/dialogue/dialogue_history.gd`)

`BacklogPanel` stores **descriptors**, not screen rows: identity, the conversation or
inspection it came from, the speaker, the narrative source, and the last rendered text
as a fallback. Rows are rebuilt from descriptors by a resolver the controller supplies
(`_render_entry`), which recomposes a conversation line with
`DialogueRuntime.compose_line()` — the same static function the live runtime uses — or
an inspection line from its id and variant.

Identities come from content ids only:

| source | identity |
|---|---|
| conversation line | `conv:<conversation_id>/<node_id>` |
| inspection | `inspection:<inspection_id>/<variant>`, variant `first`, `repeat` or `recall` |

Consequences:

- a language switch replaces the newest row when its identity matches and appends
  nothing (issue #18);
- two different events are never merged, even when their text is identical, because
  only an explicit republish touches the newest row and text is never compared;
- `first`, `repeat` and `recall` stay three distinct entries, in reading order;
- descriptors are stored with `effects`, `record` and `set_flag` removed, so a rebuild
  physically cannot re-apply an effect, re-record knowledge or flip a flag;
- `DialogueController._history` is the narrative record and
  `BacklogPanel.get_entry_identities()` must always agree with it.

### The notebook (`scripts/ui/journal_panel.gd`, implemented contract)

The backlog answers "what was said, in order"; the notebook answers "what do I know, and
how do I know it". It reads `NarrativeState` and nothing else of the story, and writes to
neither the log nor the flags.

- **Words by identity.** An entry stores the words of the language it was recorded in.
  `JournalCatalog` (`scripts/narrative/journal_catalog.gd`) is built once from the
  `DialogueLibrary` and `InspectionLibrary` the dialogue controller already loaded and
  indexes every `record` effect and inspection `record`/`recall` per language by
  `entry_id`, so a row is worded in the language on screen and a language switch re-words
  the page without adding or losing a row. An id the content no longer has keeps its
  stored words. The catalog also reports what the content contract forbids: one id with
  two sources, an id one language records and the other does not.
- **Filed by place, in the player's order.** `JournalPage`
  (`scripts/narrative/journal_page.gd`) is pure: entries in, plain dictionaries out.
  Each entry is filed under the place its content belongs to (`place.<chapter>`; the
  prologue is the classroom; inner-voice and unknown entries are "elsewhere"); sections
  appear in the order their first entry was learned and rows keep the log's order. The
  four kinds can be filtered, each with a one-line caveat on what it can be trusted for.
  Someone else's account is attributed ("Q said so").
- **Compare, not resolve.** `data/story/notebook_comparisons.json` lists authored pairs
  (`id`, `left` and `right` entry ids). `JournalCatalog` validates both entries and the
  `journal.comparison.<id>.title` and `.question` labels in every locale. `JournalPage`
  counts and exposes a pair only when both ids are in the current log, regardless of
  learning order. The Compare tab gives both notes their original badges, places and
  attributions, followed by an open question. Neither an incomplete pair nor its
  question is displayed. No new flag, save field, or answer is produced; Continue
  rebuilds the view from the same saved knowledge.
- **Route line.** `JournalRoute` (`scripts/narrative/journal_route.gd`) lists the places
  this run has reached from flags the story already keeps — the start location, a
  location's `arrival_flags`/`arrival_flag` from `data/story/locations.json`, the
  `current_location`, or a place something was learned in — in the catalog's file order,
  never a place not reached, plus the objective on screen. `JournalRoute.dependencies()`
  names exactly the flags those lines read, and the open panel rebuilds its page only when
  one of them changes (issue #440): the notebook is not recomposed for the arrival,
  dialogue and countdown flags it never displays.
- **"New" is presentation only.** Entries in the log when the notebook is created (a
  Continue) or restored later are not news; entries recorded after are, until the
  notebook is closed with them in it. The pause-menu entry counts them; the HUD shows a
  short "noted" line naming the kind and the notebook key when one arrives. None of it is
  saved — the save format is unchanged (ADR 0005).
- **Opening it.** The `journal` action (N / left stick click, rebindable) during play
  opens the pause menu as the notebook's frame: the world pauses, and closing the
  notebook returns to the game. From the pause menu's Notebook entry, closing returns to
  the menu. Esc/B, the menu button and the notebook key close it; ←/→ move between tabs,
  Enter/A selects one, and ↑/↓ or Page Up/Down scroll. On mobile the route, objective
  and reading progress scroll with the notes; the tabs and Back remain outside the
  reading area, so long headers cannot squeeze out the notes.

Proven by `tests/journal_test.gd` (catalog, page, real pause menu, HUD line and route)
and by `tests/hud_layout_test.gd`, which fills the notebook and measures it at the
largest text size at all five desktop window sizes. `tests/mobile_controls_test.gd`
taps Compare and drags inside a card with the largest text in both languages at three
phone/tablet viewport sizes.

### Character name labels (`scripts/actors/character_nameplate.gd`)

Grey-box people have no faces, so each actor scene carries a `CharacterNameplate`
(a `Label3D` named `Nameplate`):

- the name is resolved from `CharacterProfile` + `data/locale/*.json` (`name.<id>`),
  never typed into a script, and re-resolved on `locale_changed`;
- `billboard` on, depth test on, `fixed_size` off, so it faces the camera and is
  occluded by geometry rather than drawn through walls;
- no collision, area or body: it cannot be walked into, cannot block the mouse ray and
  cannot widen an interaction radius. `tests/nameplate_test.gd` asserts the subtree
  contains no physics nodes;
- it is a child of the actor, so it follows the actor, disappears when the actor is
  hidden, and cannot be left behind or duplicated by a scene change;
- `ui/nameplates/show_development_nameplates` overrides visibility; with no override
  the labels follow `OS.is_debug_build()` — on while developing, off in a release
  export;
- a character who is not in a scene gets no label; B is not in the start scene and no
  actor was created to hold one.

## 5h. Entering a location: pre-flight, then commit (implemented contract)

A location change is the one operation that can destroy the room the player is standing
in, so `LocationHost.load_location(scene_path, spawn_id, player, expected_location_id)`
is written as a transaction and `tests/location_transition_test.gd` holds it to that.

**Stage 1 — pre-flight, while nothing outside the function changes.** In order: the path
is non-empty; `ResourceLoader.exists()`; the resource loads as a `PackedScene`; it
instantiates; the root uses the `LocationRoot` script; `location_id` is not empty; when
the caller passed `expected_location_id` (an exit's `destination_id`), it equals the
id the scene declares; the player exists and can be placed; the requested spawn marker
exists. Any failure returns false with an error naming the scene, the location id, the
requested spawn and the markers the scene does have — and the instance is freed right
there, so nothing is left for a later frame to clean up.

**Stage 2 — commit.** Only now is the new scene added, the player teleported onto the
marker, `_current`/`_current_path` replaced, the old scene removed and freed, and
`location_entered` emitted. The player's arrival is *checked* (`PLACEMENT_TOLERANCE`
0.05 m); a body that refused the transform rolls the whole commit back: the new scene
leaves the tree and is freed, the old scene stays current, and the call returns false.

**Spawn ids.** An empty `spawn_id` means "the location's default": the first
`spawn_point` marker in tree order, which is how the classroom opens. A **named** id
must match a marker exactly. There is no fallback — `LocationRoot.get_spawn()` returns
`null` and reports the id, the location_id, the scene path and the available markers.
A typo therefore fails the transition instead of quietly putting the player somewhere
else (issue #19).

**A shot belongs to the room it was taken in.** `LocationFlow` resets the camera on
*every* location change, before the arrival bookkeeping (`_reset_camera_framing()`):
the framed point (`CameraRig.frame_point`, which `ExitWatch` borrows at a blocked door),
every focus layer (`CameraRig.focus_on`, engaged by `CameraFocusDirector` for an
interactable's `CameraShot` and for a dialogue glance), and the roll
(`CameraRig.set_roll`, used by the wake beat and the staged falls). All three are world
positions or angles that only mean something in the room that produced them.
`CameraRig.clear_framing()` does the rig's half in one call and
`CameraFocusDirector.clear()` drops the director's record of which subject was framed,
so nothing names an interactable that was freed with the old room. The roll is part of
this rule and used not to be: it was unwound only by `_stand_player_up()`, which runs
only for a transition that poses a `departure` (one exit in the shipped game), so a
doorway taken inside a roll - a fall, the wake, any staged departure whose beat ends by
leaving - faded the new room in on a tilted camera. `tests/camera_continuity_test.gd`
holds the doorway to all three, and to the rig's own two lifetimes: one roll has one
owner (`set_roll()` and the room change take it back from a settle tween that is still
gliding), and superseding a glide no longer leaves the call awaiting it suspended
(`Tween.kill()` emits no `finished`, so a beat awaiting `frame_point()` across a change
would hold the player's lock for the rest of the session).
`tests/camera_transition_framing_test.gd` covers the framed point and the focus layers
alone.

**What a failure leaves behind.** The old scene remains loaded and current,
`_current_path` is unchanged, the player keeps their position and facing,
`CURRENT_LOCATION` still describes the room they are in, `location_entered` is not
emitted, and the return value is false. `LocationFlow._transition_to()` fades back in
and hands control back; nothing downstream (Q's placement, the objective line, the
arrival beat) runs off a transition that did not happen.

**What a transition costs, and how it is known.** `LocationHost` times its own
transaction in debug builds and keeps the last 16 transitions in `transition_history`:
resource load, instantiation, entering the tree (which is where the deferred bake runs),
placing the player, committing the swap, the total, the node count of the room that was
entered, and how many location scenes were alive at the swap — two is correct while the
swap is in flight, more than two is a leak. The timing wraps the transaction instead of
living inside it, so a *failed* transition is measured too, and a rollback still leaves the
old room current. Release builds print nothing. `tests/location_pressure_test.gd` enters all
eight locations, asserts the numbers are real, and asserts that three round trips leave the
node count and the orphan count where they started.

**The story flag follows the verified scene.** `CURRENT_LOCATION` is written from the id
of the location that was actually entered — after it was checked against the exit's
claim — not from the exit's `destination_id` on its own. The exit and the scene can no
longer disagree about which room the player is in.

**Spawn markers carry position, and a heading only when they declare one.** A marker
with an identity basis and without `metadata/entry_facing` is position-only: arrival
keeps the heading the player already had, because `PlayerController.teleport()` reads an
identity basis as "keep". A marker with `metadata/entry_facing = true` sets the arrival
heading from its own -Z, even when its rotation is identity (`LocationHost` applies it
after the teleport); a non-identity `rotation_degrees` sets the same heading inside
`teleport()` itself. Every spawn that an exit lands on now declares one or the other:
the doorway markers of the teaching block, its yard and the north grove carry
`entry_facing` (see [CORRIDOR_ART.md](CORRIDOR_ART.md)), and the ten arrivals that used
to inherit the previous room's heading — alley, residential, street, laboratory,
playground, container yard and port — carry it too, with a rotation derived from the
doorway behind them (TRANS-001). `tests/entry_facing_test.gd` pins that for every
connection the game ships, and `tests/connection_symmetry_test.py` pins that every
connection has a way back. Restoring a save sets the saved heading explicitly. The test
also pins the declared headings. Which marker an exit names is
checked by the test above: the marker must exist, must be the one the player lands on,
must be walkable ground, and for a return trip must sit by the exit that leads back.

**A marker may also ask for a few steps on arrival (round 24).** `metadata/entry_walk =
<metres>` makes `LocationFlow.transition_to()` walk the player that far straight ahead
(along the marker's -Z) after the fade-in and before the transition beat lets go, with
`StagedActorMotion.walk_down_to` - so no click can turn the walk round, and a walk the capsule
cannot make (Q parked on the line) is skipped rather than forced. `walk_down_to` tweens only
across the floor and leaves the height to the controller's gravity and floor snap, so a
walk that starts on a landing comes down the treads; it is for going down or level, never
up. It exists for doorways whose way back sits under the cursor at the player's feet:

| Marker | Walk | Why |
| --- | --- | --- |
| `front_yard/FromCorridor` | 3.0 m east | Out of the 01 glass doors (`teaching_entrance_to_street`, round 25) the player stands on the porch landing in front of the shut leaves that are the way back (`front_yard_back_inside`); the walk goes down its three steps to 0.8 m past the foot. |
| `street/FromResidential` | 5.8 m | Back from the flats the player stood on the landing of the twelve steps that are themselves the way up (`street_to_residential`); the walk goes down the flight to 0.9 m past its foot. |
| `playground/FromCorridor` | 1.6 m | Out of the red fire door the player stood inside the 1.6 m sphere of `pg_to_corridor` (door and step). |

`LocationHost.get_entry_walk_target()` reads it; a direct `load_location()` (a test, a
restored save) does not walk. The street and playground scenes carry hand-made art passes,
so their markers are edited in the `.tscn` and mirrored in `tools/build_outdoor_locations.py`
rather than rebuilt.

**Accidental falls are not arrivals.** A successful commit seeds the recovery pose
from its entry marker. `LocationHost` checks the live player after physics movement;
it remembers grounded poses with nearby static floor support and resets that memory
on every *successful* swap. Below `LocationRoot.void_recovery_y` (local to the room,
by default −7 m), it uses the latest supported pose or the current entry. `teleport()`
clears path and velocity; the recovery signal clears the pending pointer action and
stale camera focus and prompt. No location, story flag, or checkpoint is replayed.
The monitor does not take the body from an authored beat: the curtain and the ladder
keep their staged placement. A snapshot taken during a substantial unsupported drop
uses the recovery pose; a legacy saved position already below the room uses its
entry on Continue. The save envelope and the normal saved position are unchanged.

## 5i. Editing text: the narrative editor (editor only, implemented contract)

Writing one line in two languages by hand means opening two files, finding the same node
twice and hoping the structures still match. `addons/narrative_editor/` is a Godot
EditorPlugin that does it in one place, and this section is about the boundary rather than
the buttons.

**It is a tool, not a feature.** The plugin is registered in `project.godot` under
`[editor_plugins]`, and that is the only way it is ever loaded. There is no autoload, no
`class_name`, no preload from `scripts/`, `scenes/` or `tests/`, and `export_presets.cfg`
excludes `addons/*` while `tools/verify_build.py` fails the release check if anything under
`res://addons/` is packed. A player's build therefore cannot contain it, and no runtime
behaviour can depend on it.

**Text is the only thing it can write.** `core/narrative_store.gd` exposes a setter per
text field — dialogue node text, choice text, six inspection fields, an inner voice's name
and description — and no setter for anything else. The dock can only ask for the fields the
store built, and the store refuses an address that is not one of those even when called
directly, so node ids, speakers, branches, conditions, effects, checks, `once` flags and
ability numbers are read-only twice over.

**A save is staged, checked and minimal.** Edits are recorded as spans inside the original
text (`core/narrative_json_text.gd`), so a save rewrites the strings that changed and
nothing else: key order, indentation, unknown fields and the trailing newline survive, and
the diff is the line the author edited. Before anything is written, both languages are
re-parsed, compared structurally (`core/narrative_parity.gd` — ids, order, branches,
effects, conditions, checks, `once`, speakers must match; only player-visible text may
differ), checked against the field rules, and run through the loader the game itself uses
(`DialogueGraph`, or `InnerAbilities` on a temporary registry). Then
`core/narrative_file_writer.gd` writes both files to temporary siblings, moves the current
ones aside, moves the new ones in and only then deletes the backups. A failure restores the
language that was already written, names the file that refused, and reports a failed save;
there is no state where one language is saved and the tool says it worked.

**The chapter list is the directory.** `core/narrative_paths.gd` reads the chapter files
instead of keeping a second copy of `DialogueLibrary.CHAPTERS` /
`InspectionLibrary.chapter_list`; those constants are then cross-checked against the tree and a
disagreement is reported in the dock, because the runtime iterates the constants and a
chapter that only exists on disk would never load.

**What holds it.** `tests/narrative_editor_test.gd` drives the real data layer against a
`user://` copy of the shipped chapters: load, locate, edit, save, fail to save, and rewrite
every content file byte for byte. The dock itself is a `Control` that needs a window, so its
evidence is `tests/capture_editor_dock.gd`, which photographs it under Xvfb in CI. The
editor-only surface — the plugin class, the bottom panel — is covered by the manual
checklist in that test's section of the pull request, because no CI runner opens an editor.

**The player's copy (story editor switch).** iOS carries the editor runtime in
`scripts/story_editor/`; the device builds also link the Files bridge. The separate author
app starts its editor automatically. In the normal iPhone app `[authoring] story_editor` in
`user://settings.cfg` is off by default. The row appears only when the runtime is packed,
and does not apply the change if the staged settings write fails; the row then names the step
of the swap the machine refused, and the swap publishes onto whichever backup name is free so
a leftover nobody can remove cannot wedge every later preference (#394). A development run of
the project can force the switch on for one session with `--story-editor` or
`WHERE_IS_SCHOOL_STORY_EDITOR=1`, which writes nothing and is ignored by builds that leave
`scripts/story_editor/` out; and in such a run - `StoryEditorEntry.debug_run`, the same
`OS.is_debug_build()` test the dialogue and location code use to keep development reports out of
a shipped copy - a switch the machine refused to store still moves the editor for the session, in
either direction, with the row saying it is not saved, because the file is the author's persistence
and not the author's permission: a stored "on" wins the next run, and `set_story_editor_enabled()`
answers whether the *file* took the value, which is the only honest input to that message. A
release export (`--export-release`) meets none of this: a player's copy refuses the change
outright (#395). The standing default of the same issue is that a development run *starts*
with the editor already on - `StoryEditorEntry.development_default()` is `development_run()`
minus the runs that are not an author at a window: the iPhone pack also ships the scripts and
stays opt-in, a headless job and a CI capture (which renders the player's view on purpose)
are nobody's editing session, and the `--script` harness must still be able to speak as a
player's copy. So during development nothing has to be pressed or stored for the tool to
exist, F9 and the row still close it for the session, and the `Windows Dev` preset - the
player's selection with `scripts/story_editor/*` carried back in, asserted in both directions
by `tests/story_editor_setting_test.gd` - is the packaged form of that run (#395). The same
switch has a key, `F9`, handled by the always-alive `Session` autoload
in `_shortcut_input` - after the settings screen's rebinding capture has had its `_input` turn,
and before the pause menu or an open editor takes every key in `_unhandled_input` - and it goes
through `StoryEditorEntry.toggle()`, which refuses to act in a run that is neither a development
run nor an author-launched one, so the iOS package that carries the runtime keeps the key silent
for a player (#396). `Settings` delegates to
`StoryEditorEntry`, which dynamically installs one `StoryEditor` at the root and removes
both it and its world overlay when turned off, including from the title screen. `PauseMenu`
mirrors the saved setting in this normal app. Without opt-in no drafts are loaded. The
journal and Files exchange under `user://story_editor/` never write `user://save.json` or
shipped story content. Android and desktop exclude both the runtime and the bridge, and
`tests/story_editor_setting_test.gd` reads `export_presets.cfg` to keep that true for every
player preset - iOS, which carries the runtime for its opt-in row, and the `Windows Dev`
preset, which carries it for the owner's double-click development run, are the two named
exceptions, each asserted positively for what it must contain (#395), so "separate enough to
package apart" is a checked property of the export filters and not a habit (`scripts/dev/*`,
`tests/*` and `tools/*` are checked in the same pass).

**Live author session.** The staged author app has a different project/user directory
from boot (and a different bundle ID on iPhone), so its actual gameplay progress and
read log never go into the player profile. An ordinary development run of this project
attaches the same live editor when the switch is on and `StoryEditorEntry.live_editing_allowed()`
is true - the same window as `development_default()`: desktop, not headless, not CI's
player view, not `--script`, not a mobile pack - so the author edits where the game
actually runs without staging a copy (#395 follow-up). From a paused, visible conversation,
in any chapter and any room, the pause entry hands off to `live_editor.gd` - the address is
the running cursor looked up in the store's index of every shipped chapter, so a corridor
line hands off exactly like a prologue one and the drawer is what remains only when no
dialogue is on screen (#395). With the mode on the layer is also on the dialogue while
the game runs: `live_editor.gd` keeps an unpaused control set on its own `CanvasLayer` -
「编辑」 at the presented line's corner, a 「+」 after every visible option, and a small
mode chip while the world runs - and each control pauses straight into the edit it
names, standing down while the paused toolbar owns the screen. The option rectangles
come from `DialoguePanel.presented_choices()`, which reports only where its rows are,
so the editor remains a stranger to how the panel builds them and the panel remains a
stranger to why anyone is measuring; the panel's own author controls stay a
paused-session thing, so the player's advance input never shares the band with the
editor. The staged app also boots into the Simplified Chinese master:
a fresh author profile would otherwise open in the fallback language and ask for a switch
before the first line can be edited. `live_editor.gd` uses `DialoguePanel` itself for input
and text redraw, not the drawer's detached panel. The controller opts into validated shadow
chapter graphs only in this session. A silent `DialogueRuntime.rebind_graph()` keeps
its current cursor and any resolved check; no line, camera or check event is replayed.
New rounds are one guarded draft transaction; invalid/unapplied input stays in the
journal, not on a live edge. The explicit chapter export writes a checked bilingual
candidate ZIP outside the project, with baseline byte hashes and pending translations.
See [the author workflow](../tools/authoring/README.zh-CN.md).

**Completing a change (touch).** The story editor switch acknowledges a successful save in
Settings, or leaves the old value and displays the failure. The phone's visible 「完成」
and 「返回」 buttons close the settings panel; they do not write or claim to save again. In the drawer, 「保存文字」 (`apply_text`, `scripts/story_editor/author_form.gd`)
is the same answer for a text field: the draft is written as it types, and this key puts the
keyboard away and reports that the sentence is in the draft. Both are additions; the
keyboard and pad walk (`↑/↓`, `←/→`, Enter/A, Esc/B) is unchanged.

## 5j. The ground mark and the outline (implemented contract)

This round replaced both pointer cues after the owner rejected them: the floor-click mark
read as a scribble, and the object cue was a large ring on the floor next to the object
rather than the object itself. The owner's reference was Disco Elysium's highlighting.

**The ground mark: a ring and a dot.** `DestinationCue`
(`scripts/interaction/destination_cue.gd`) has three parts, `Ring`, `Dot` and `Echo`
(`get_parts()`), built by `WorldCue.destination_ring_mesh()`, `destination_dot_mesh()` and
`destination_echo_mesh()`: a ring of radius `MARK_RADIUS` 0.15 m drawn with a 0.022 m pen
(`MARK_RING_WIDTH`), a 0.024 m dot (`MARK_DOT_RADIUS`), and a 0.012 m echo ring. The footprint
is about 0.32 m across (`mark_footprint_radius()` reads it back from the mesh), and
`tests/interaction_cue_test.gd` fails it outside 0.12-0.2 m radius or above 0.035 m2 of ink.

**It lands, echoes once, and holds.** The ring arrives at 1.9x and contracts onto its radius
in 0.2 s (`LAND_SECONDS`, `LAND_SCALE_FROM`), the dot pops in 0.06 s later, and one echo
leaves from where the ring landed, growing to 2.6x while it fades over 0.5 s. After that
nothing moves until the walk ends or another click replaces it. Dismissal is a 0.14 s fade.

**The three roles survive, and so do their sounds.** `show_destination()`,
`show_target()` and `show_refused()` set `get_role()` to `destination`, `target` or
`refused`; each role keeps its colour (bone / amber / rose), and `PointerNavigator` plays the
matching `CueAudio` kind from the same call that draws it. A refusal draws the ring only, no
dot and no echo, contracting to 0.4x while it fades over 0.32 s, and ends itself.

**It lies on the ground.** The floor hit supplies the normal; `WorldCue.ground_basis()`
builds the basis and the mark is offset 0.02 m along it. A click on an object is marked at
the approach spot on the floor, and a refused click on a wall at the floor under the point
that was clicked (`PointerNavigator._ground_point_under`), never at the anchor's height.

**The outline.** See section 5f: `HoverCue` traces the meshes `Interactable.outline_paths`
names through `OutlineOverlay`, and the same meshes give the interactable its pick boxes.
`outline_paths` is authored per object: in `tools/build_outdoor_locations.py` as the
`"outline"` key of each interactable for the four generated outdoor locations, and by hand in
`classroom.tscn`, `corridor.tscn` and `companion.tscn` (the companion's `AskAlong` traces
`../Actor`). The outline traces the object, not its support: a notice pinned to a wall traces
the sheet, and the wall stays in `support_paths` for the line-of-sight probe only.

**Exits look like ways out.** The way up to the flats from the street ("go on to the
flats") is a flight of twelve steps with a rail to a landing and a lit doorway into a short
passage; the courtyard's stair up ("look up the stairs") is fourteen steps with a rail to a
landing, a door and a lamp over it; the courtyard's way back to the street is a gate (posts,
lintel, sign) over thirteen steps cut down into the ground under the west block, between a
retaining wall and a balustrade; the courtyard's lane end is an arch with a lit recess behind it, and the
schoolyard's way back to the alley is a gate with posts, a lintel and a lamp. The schoolyard's
gate pieces draw only (no collision), because `tests/playground_art_slice_test.gd` pins the
yard's solids and its baked navigation.

**What the navigation bake counts as floor: thin boxes only.** `LocationNavigation._add_shape`
hands Recast each collision box's faces wound so that the box's *underside* is the face that
points up; the top points down. A box therefore bakes as floor only when it is thinner than one
climb voxel (0.25 m), so that its top and bottom fall in the same span and merge: the road,
pavements, kerbs and slab floors. A solid box (a step, a 1.6 m landing, a passage floor on a
plinth) is never floor. This was found by reproducing the bake outside Godot with the same
Recast settings: the flipped winding reproduces CI's mesh bounds and its closest point at the
head of the street stair exactly; the correct winding bakes the landing (and building roofs).
Changing the winding would change what every room bakes (roofs, tables and walls become
islands, and `tests/playground_art_slice_test.gd` pins the yard's polygons), so it is left as
a proposed follow-up, not done here. Instead the generator gives every walked-on solid box a
thin invisible slab at its top (`_tread`: the street's landing and passage, the courtyard
stair's landing) and every flight a thin invisible slope (`_ramp`: through the front edge of
each tread, ending level with the landing). The body stands on the boxes as before; only the
bake sees the slabs. The flights are kept gentle (12.3 cm and 12 cm risers) so the body walks
the slope without bumping the nosings.

## 5k. The window: size, centring and F11 (implemented contract)

`scripts/ui/display_mode.gd`, as the `DisplayMode` node in `scenes/main/main.tscn`. It
lives in the main scene, so it survives every location swap, and it does nothing else.

- **1600×900 is the design size** — the viewport the interface is composed and measured at
  (`project.godot` `[display]`, no smaller override), and the size the window opens at when
  the screen can hold it. The window is **resizable**, with a **1280×720 minimum**: that is
  the smallest size `tests/dialogue_layout_test.gd` and `tests/hud_layout_test.gd` verify the
  interface at, so it is the smallest size the window may be dragged to.
- **Centred, never off-screen.** `centred_rect()` clamps the requested size to the current
  screen's usable area and centres what is left. It is public because the tests check the
  arithmetic at several screen sizes rather than trusting the one laptop it was written on.
- **F11 toggles fullscreen** (`toggle_fullscreen` action, physical keycode 4194342). The
  windowed rectangle is remembered on the way in and restored on the way out, clamped back
  into the usable area because the display may have changed while the game was fullscreen. A
  second toggle inside 150 ms is ignored: a held key repeats, and a mode change costs a
  frame. `is_fullscreen()` reports the state the node believes; `is_window_fullscreen()`
  asks the display, because the OS shortcut exists too.
- **It touches nothing else.** No scene is reloaded, no autoload is reset, the player does
  not move and the dialogue is not interrupted. `tests/display_mode_test.gd` presses F11
  mid-game and asserts exactly that: same location, same player position, same flags, same
  child count.
- **Headless is a real state.** Under `--headless` (every CI test) `DisplayServer` is a stub,
  so the node still runs its state machine and the tests exercise the remembering and
  restoring without a window; it simply never calls `DisplayServer` there.

## 5l. Start-up text loading: what happens now, and what is only planned

The game loads **every chapter of every language** at start-up, twice: once through
`DialogueLibrary.load_all()` (all seven dialogue chapters × every locale), and once through
`InspectionLibrary.load_all()` (all six inspection chapters × every locale). `L10n` also
loads its table for every language. This is the implemented behaviour, and it is deliberate:
parity between languages is checked at load, so a translator cannot drop a branch and have
it discovered only when a player switches language mid-scene.

What the round added is the **measurement** of that cost, not a change to it:

- `DialogueLibrary` and `InspectionLibrary` each keep a `load_report` — total microseconds,
  per-chapter JSON bytes, conversation/node/inspectable counts and per-chapter parse time,
  per language — filled once inside `load_all()` and printed in debug builds only.
- `DialogueController` prints one line for the whole corpus.
- `tests/content_load_report_test.gd` cross-checks that report against the libraries
  themselves (the counts must match `get_conversation_ids()` and `get_ids_for()`), so the
  numbers cannot drift from the content they describe.

**Not implemented, and not to be described as if it were:** lazy or per-locale loading,
caching between runs, streaming chapters, or an async loader. The roadmap
(`docs/TECHNICAL_ROADMAP.md`, Phase 5b.3) records the intended shape — load the active
locale's chapters first, then the other language behind the first frame, keeping CI's
all-languages/all-chapters validation — together with the constraint that CI must keep
validating every language and every chapter however the runtime loads them.

## 5m. The background music (implemented contract)

`Music` (`scripts/autoload/music_player.gd`) owns one `AudioStreamPlayer` on the
existing Music bus and keeps its -6 dB player level and -6 dB bus trim. It starts
`01_classroom_wake.mp3`; `ScoreDirector` selects the track on committed location
arrivals, prologue state changes and the ending. The imagined lesson temporarily
overrides the room and the ending is one-shot, without restarting at its natural end.
The stable yard is part of the corridor, so its score uses the player's position, not a
fabricated location transition. The three A/B files are included but not selected by
random or invented story flags. Unmapped locations retain the previous track.

The supplied MP3s are not edited or level-adjusted. `Music` sets `AudioStreamMP3.loop`
for the 13 looping tracks, with offset zero and no beat loop, fade or timer at the seam;
`11_end_card.mp3` is non-looping. Scene changes do not restart an already-playing track.
`stop()` retains its existing optional fade for other callers. `tests/score_test.gd`
checks track selection and playback, while `tests/music_test.gd` retains the single-player,
volume and cleanup checks. Encoded seams and the final mix still need listening review.
The older guitar loop remains in the tree as a historical asset, not the default score:
`art/audio/Guitar_loop_01.wav` is the owner's 48 kHz mono recording; the retained
`tools/build_music_loop.py` trims the opening and crossfades its derived WAV seam without
normalising it. `tests/music_test.gd` still checks its explicit import loop points and the
player's `AudioRelease` cleanup. Music continues when the tree is paused. See
`ASSET_PROVENANCE.md` for the new files' source and unverified rights.

## 5n. Reading modes, the read log, and sprint as a toggle (implemented contract)

Three accessibility controls the roadmap listed as missing (§3 of
`docs/TECHNICAL_ROADMAP.md`). None of them adds an autoload.

**The read log** (`scripts/dialogue/read_log.gd`, `class_name ReadLog`). What the player
has read in *any* run, and which options they have taken. It is the cross-run sibling of
`DialogueHistory` (which is this run's backlog) and uses the same line identity
(`DialogueHistory.identify`: `conv:<conversation>/<node>`, `inspection:<id>/<variant>`).
Beside each identity it keeps a 16-character SHA-256 prefix of the text, per language it
was read in. A line counts as read if the identity is known and the line was either never
read in the current language, or still has the fingerprint it was read with. So an edited
line is unread again, and a line read in Chinese counts as read in English. Lines without
an identity (`unidentified:…`) are never read. Options are `choice:<conversation>/<node>/<choice_id>`;
the runtime now includes `choice_id` in each presented option for this.

- **Where it lives:** `user://read_log.json`, *not* the save. New game, deleting the save
  and loading a save leave it alone. ADR 0005's single-slot save format is unchanged.
- **The file:** `{format: "where-is-school/read-log", version: 1, lines, choices}`.
- **Writes:** to a temporary file, read back and compared, then renamed into place. Where
  the platform cannot rename over the old file, the old one is moved to `user://read_log.json.bak`
  first and put back if the new file cannot take its place; a replacement that stops halfway is
  recovered on the next load from the temporary copy, else from the backup (#374). The
  controller writes once per closed presentation and on quit, not once per line.
- **Damage:** a file that is not JSON, not an object or not this format is copied to
  `read_log.broken.json` and the log starts empty. Single bad entries are dropped and
  listed in `problems`.
- **Newer files:** a file from a newer version is read for what this version understands
  and never written back, unless the player asks to forget everything.
- **Size:** capped at `MAX_LINES` / `MAX_CHOICES`.
- **Who uses it:** one shared instance (`ReadLog.shared()`) serves the dialogue controller
  and the settings screen; tests replace it with `ReadLog.use_shared()`.
- **When a line is read:** the controller asks `is_read` the moment a line appears (that is
  the "read before" answer skip goes by), but records the line only once its whole text has
  been on screen: on the frame the typing finishes or is completed, at once when text is
  instant, or when the player moves on (an advance or a pick). A line taken off screen while
  still typing (the world torn down by a new game, the window closed) is not recorded, and a
  language switch in the middle of typing only queues the new text. Auto and skip both finish
  the text before they pass a line, so neither records a line that was not shown whole.

**Reading progress** (`scripts/dialogue/reading_progress.gd`, `class_name ReadingProgress`,
a `RefCounted`). How much of the game's text has been read across runs, for the notebook.
`ReadingProgress.build(dialogue, inspections)` lists every line the dialogue panel can show,
once, from the content the controller already loaded: each conversation node with text, and
each inspection's first reading and recollection. Repeat looks are not counted. The
identities are `DialogueHistory.identify`'s, and the list is the union over every shipped
language, so the total does not change with the language. `measure(read_log, locale)` asks
`ReadLog.is_read` with each line's text in the language on screen, so an edited line counts
as unread and a line read in two languages counts once. It returns `read`, `total`,
`percent` (rounded down, so 100 means everything) and the `areas` that have been started and
not finished. A line's area is where `JournalCatalog.place_key_for_chapter` files its chapter
in the notebook. The prologue is the classroom; inner voices and rooms without a place name
are "Elsewhere". An area with nothing read is never named. `DialogueController.get_reading_progress()`
builds it once and measures on every call; the pause menu hands that callable to the notebook
(`JournalPanel.set_progress_source`), which re-measures each time its page is built. The
notebook shows one muted line under the objective, "Text read: 37% (120 / 324)", and a
second naming up to three unfinished areas ("Classroom: 12 still unread · …"). The lines wrap,
and nothing is shown when there is no content. `tests/reading_progress_test.gd` (Godot CI)
covers this and the recording rule above.

**Playback** (`scripts/dialogue/dialogue_playback.gd`, `class_name DialoguePlayback`). A
small state machine that decides and never acts. The controller tells it what is on screen
(`begin_line`, then a `view` each frame: presenting, revealing, choices, blocked, check). It
answers nothing, `complete` or `advance`, and the controller carries that out through
`_on_advance_requested()`, the same path a key press takes.

| Mode | What it does | When it stops |
|---|---|---|
| Manual | The default. Nothing moves on by itself. | — |
| Auto | Waits until the line has finished typing, then for `BASE_PAUSE` plus the line's length at a per-language reading rate. The total is scaled by the auto-speed setting, clamped to 1.2–14 s, plus 1.6 s while a check's numbers are showing. Then it advances. | Only when switched off. It never picks an option, and it stays on into the next conversation. |
| Skip | Shows each read line whole and passes it after 0.07 s. | At the first unread line (unless set to skip all text), at a choice, when the presentation closes, or on a second press. Holding the input past 0.4 s makes it momentary. If auto was on, it comes back afterwards. |

`blocked` (the backlog is open, or the window has lost focus) freezes the clock in both
modes. The pause menu pauses the tree, which stops the controller.

**The panel.** The dialogue panel turns the `dialogue_auto` (R, right stick →) and
`dialogue_skip` (F, left trigger) inputs into intents and shows the state it is given:

- **Hint line:** unchanged in manual mode. While auto or skip is on it names the mode and
  the input that stops it. When skip stops at unread text, it says so for 2.6 s.
- **Mode words** (`scripts/ui/dialogue_mode_bar.gd`): two clickable words at the start of
  the hint line, "[R] Auto" and "[F] Skip" (just "Auto" and "Skip" on the mouse), lit
  while their mode is on. The bar is a child of the hint label, not a row, so it never
  changes the band's measured layout (`tests/dialogue_layout_test.gd`). It hides itself
  when the hint text needs the room.
- **Options taken before** are set in a quieter vermilion (`CHOICE_SEEN`).

**Settings.**

| Row | Stored as | Values |
|---|---|---|
| Auto speed | `[text] auto_speed` | slow, normal, fast |
| What skip passes | `[text] skip_scope` | read text only, all text |
| Forget read text ({count} lines) | `user://read_log.json` | needs a second press within 4 s, without the focus leaving the row |
| Running | `[controls] sprint_mode` | hold (default), press to switch |

Both new inputs are rebindable, and `project.godot` declares their defaults. Restore
defaults puts them back, and they share no input with any other action.

**Sprint as a toggle** (`PlayerController.sprint_mode`, followed from the setting). In
toggle mode, one press of `sprint` starts the jog and the next press ends it. Losing
control (a conversation, a beat) or standing still for `SPRINT_LATCH_IDLE_SECONDS` (0.6 s)
also ends it. Hold mode is unchanged. `tests/dialogue_playback_test.gd` (Godot CI) covers
all of the above.

## 6. Persistent identifiers and data

- Use stable IDs for dialogue nodes, characters, items, locations, and story flags.
- Treat IDs as save-data contracts; rename them only with an explicit migration plan.
- Do not use display names as identifiers.
- Validate external content at load time and report the file path and invalid field.
- Keep presentation text out of movement and world simulation scripts.
- Prefer typed Godot Resources for structured authoring; use JSON only where it materially improves localization, external editing, or automated validation. (Dialogue and inspection text use JSON for exactly that reason; see section 5b.)

## 7. Save/load (implemented, ADR 0005)

One versioned file, `user://save.json`, written by the `Save` autoload
(`scripts/autoload/save_manager.gd`) and encoded by `SaveCodec`
(`scripts/save/save_codec.gd`). It contains:

- the story flag table, with each value's type (`int` stays an `int`; JSON would
  have made every counter a float);
- the narrative knowledge log, whose entries are re-validated on the way in by the
  same rules `record()` uses — an unknown source is rejected, never downgraded to
  `observed`;
- the session's dice seed, so a check re-entered after a load shows the same faces;
- the current location, the spawn marker it was entered through, and the player's
  position and facing.

Saves are taken at **beat boundaries** — after a prologue step, after a location is
entered, when the slice ends — because that is when nothing is mid-flight. Validation
runs before anything is applied, so a refused file leaves the session untouched; the
file is copied to `user://save.broken.json` and the player is told on the end card.
The game resumes at boot when a readable save exists, because the build has no menu
(ADR 0005 §7 records when to revisit that). Migrations are registered per version
step and a newer-versioned file is refused with a message rather than guessed at.

## 7b. Build contents: baseline, budgets and what must not ship

The release build is read back out of the pack by `tools/verify_build.py`; the numbers
below are from that tool, and the per-category policy is written in
[ASSET_PIPELINE.md](ASSET_PIPELINE.md) §9.

- **Baseline (the release this round was measured against):** 256 files, **1.37 MiB
  packed**, largest entries the subset font (252 KiB), the playground bench mesh (206 KiB)
  and the student backpack mesh (134 KiB).
- **Budgets are per kind of file** — model, font, texture, audio, scene, text, other — each
  with a warning line and a hard limit. No category's hard limit is above the 2 MiB ceiling
  every single file already had, so the table only tightens the rule. The pack total has
  an 8 MiB warning line and a hard limit of 16 MiB, raised by the owner to 24 MiB when
  teacher B's model joined the build, to 32 MiB for the front yard (round 16), and to
  40 MiB after the 14 score MP3s brought a clean source-build export to 36.95 MiB.
- **Excluded from the build, and checked as excluded:** `docs/` (documents and captured
  screenshots), `tests/` (the test suite and its capture scripts), `tools/` (build and
  content scripts), `art/` (the editable `.blend` sources), `addons/` (the narrative editor
  plugin) and `.github/`. The `.blend` files are additionally excluded from Godot's own
  resource filesystem by `art/props/.gdignore`.

## 7c. Offline troubleshooting (implemented, #224)

The preloadable `OfflineDiagnostics.note(event, context)` forwards to the active
`Diagnostics` singleton when running a game, and appends only events defined in the
[diagnostic schema](../scripts/diagnostics/event_schema.gd). World, save, dialogue,
asset and state owners still make the decisions and retain their console errors and
user-facing recovery flows. `Diagnostics` owns the process lifetime and bounded queue,
while [`log_store.gd`](../scripts/diagnostics/log_store.gd) owns the rotating files.
There is no interception of raw engine output, no network client and no copy of saved state.
The title/pause `SettingsPanel` reuses that service for opening the local directory and
explicitly exporting a JSON report. See the [developer contract and audit](OFFLINE_DIAGNOSTICS.md)
for field rules, storage limits, failure handling and the restart check.

## 7d. Debug Mode (developer tool, partly implemented, Issue #395)

Ownership and boundaries. The F10 door and the mode's lifetime are owned by
[`debug_entry.gd`](../scripts/ui/debug_entry.gd) (ships in every build, inert when
`scripts/debug/` is absent) and [`debug_manager.gd`](../scripts/debug/debug_manager.gd),
which holds the panel, overlay, perf strip, recorder, inspector, glossary and navigator
as its children. Shutdown removes all of them. Hotkeys are read from
`user://debug_mode.cfg`, conflicts are refused, and the phase keys act only while the mode
is installed.

- **Screenshots and issue marks** (F12, F7) read the window's own frame. Tool windows
  (panel, inspector, glossary, navigator) are always hidden for the capture; the HUD strip
  and perf strip are hidden unless the capture asks for them (`debug_evidence.gd`
  `capture_frame(include_hud)`). Layers join the groups `debug_tool` / `debug_hud`, and
  visibility is restored afterwards. Implemented; the pixel check is in
  `tests/debug_evidence_render_test.gd` and has not yet run in CI.
- **Recorder** (F5, `debug_recorder.gd`): writes an MJPEG AVI with an `idx1` index. It
  refuses headless runs, refuses to start under 512 MB free, stops with a reason under
  128 MB free, and stops with a reason on a write error. *Partial*: capture still runs on
  the main thread (not `frame_post_draw`), there is no worker thread or bounded queue, no
  scaling, no dropped-frame counter, and no measured FPS table yet. No audio.
- **Performance strip and panel** (F6, `debug_perf.gd`): engine FPS, sampled average and
  minimum FPS, process and physics time, static memory, object and node counts, and draw
  calls, each labelled with its source. The GPU row is marked unavailable. Overhead has not
  been measured in the three states.
- **World inspector** (`debug_inspector.gd`): an on-demand scan of the current scene with
  prompt provenance for interactables. Pick mode reuses the interaction controller's read-only
  `get_target_at_screen_position`, so the highlight stays owned by the controller. A click
  that lands on debug UI or misses the world is consumed by the inspector and does not reach
  the game. *Implemented, untested in an engine run.*
- **Glossary** (`debug_glossary.gd`, `debug_glossary_overlay.gd`): in-memory edits, exported as a
  patch to `user://debug_mode/locale_patch`. The patch is applied by
  [`apply_locale_patch.py`](../tools/authoring/apply_locale_patch.py), which is dry-run by default.
  Reverse lookup lists interactables in the current scene whose `prompt_key` matches.
  The read-only audit is [`glossary_audit.py`](../tools/authoring/glossary_audit.py)
  (unused keys, missing translations, empty values, placeholder drift, duplicate text).
- **Navigator** (`debug_navigator.gd`): lists the rooms that `locations.json` declares and
  reports scene files it does not declare by path only. It does not classify rooms as hidden,
  test or unfinished, because `locations.json` has no such fields. A teleport is two presses
  (arm, then confirm), writes no save, does not set the arrival flag, and sets only
  `CURRENT_LOCATION`, as a normal exit does. It is not an undo for flags set by play.
- **Release isolation**: `scripts/debug/*` and `tests/debug_*` never ship. The pack check in
  `tools/verify_build.py` refuses `res://scripts/debug/` in any player preset's exports, and
  the Windows Dev preset is the only one that keeps it.

Still not implemented: an in-panel "open evidence folder" action, a worker-thread recorder,
an engine-measured overhead table, and a Windows real-device check.

## 8. Testing boundaries

- Unit tests: pure state transformations, dialogue condition evaluation, content validation, save serialization/migration, dice maths and seeds.
- Negative fixtures: a validator that has never rejected anything proves nothing, so the content and check tests feed it deliberately broken input and assert the rejection.
- Scene smoke tests: required nodes/resources instantiate and scenes load.
- Integration tests: movement/interaction/dialogue/scene-state transitions.
- Manual tests: navigation readability, pacing, camera comfort, typography, controller feel, and spatial surprises.

A successful headless import is not proof that the game is playable. PRs must say which level of validation they actually performed.
