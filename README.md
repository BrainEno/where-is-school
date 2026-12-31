# where-is-school

> **A school that cannot remember you. A student who cannot leave.**

where-is-school is a painterly 2.5D surreal narrative exploration game about memory, institutional repetition, and unstable school spaces.

## Project status

**Third milestone: the free period, and the yard behind it.** The player wakes in
the biology classroom, talks to Q, searches the schoolbag, lives through an
expectation that is explicitly not a real event, and sits through the substitute's
lesson. When the substitute announces a free period the player is not pushed out of
the room: staying at the desk and leaving are both real, both recorded, and neither
one is a cutscene. Leaving brings Q along as a companion who walks, waits, and can
be asked along again; the walkway offers a few things to do that are not homework;
and the end door of the walkway opens onto the open schoolyard, which is walked in
any direction, has its own optional checks, and ends at the gap in the far fence.
The street, the residential courtyard and the green animal from the previous
milestone are unchanged and still reachable.

The slice can be played with the mouse or with the keyboard. Clicking the floor walks
there; clicking a person, a prop or a door walks over and uses it on arrival, running
the same activation the E key runs. Every playable location carries its own navigation
mesh, baked when it loads.

Everything the player reads is data, and the whole game can be switched between
English and simplified Chinese while it runs — including the sentence on screen, the
log behind it and the names over the people in the room.

## Playing it

There is a real build now, not only a project to open in the editor.

**A build someone can run.** The release workflow (`.github/workflows/release.yml`)
exports **three** archives from one tag and attaches them to the run — and to a GitHub
release when a `v*` tag is pushed: a Windows executable, a Linux binary and a macOS
bundle. Unzip, run `where-is-school.exe` on Windows, `./where-is-school` on Linux, or
open `where-is-school.app` on macOS (right-click it the first time; see
`packaging/HOW-TO-RUN.txt`). Windows is unsigned, so it warns about an unknown publisher;
Linux shows no warning but offers no signature either; macOS is ad-hoc signed, so Apple
silicon runs it but Gatekeeper asks for a right-click Open the first time.
`packaging/HOW-TO-RUN.txt` ships in all three archives with the controls and
the known cosmetic gaps, and `packaging/linux/README.txt` adds the Linux and Steam Deck
notes. What a release contains, and what is checked before it is published, is
[docs/RELEASE.md](docs/RELEASE.md) — that document is the single source of truth for the
release process; this paragraph is a summary of it.

**Native mobile builds.** Android APK and signed iOS IPA have independent, on-demand
Actions workflows. See [mobile builds and debugging](docs/MOBILE_BUILDS.md) for the signing
prerequisites, the Mac iOS Simulator entry point, and the Windows ADB setup and test scripts.

**Support level.** Windows PC is the first target. Linux x86_64 is **experimental**:
CI builds and inspects the archive, but Linux desktop/Steam Deck graphics, audio,
controller behavior and suspend/resume playtesting remain **unverified**. The Linux
run notes include the launch command, per-user save paths and driver troubleshooting;
a successful export is not a hardware compatibility or playability claim.

**What is in it.** Each executable embeds its pack, so there is nothing to keep beside it.
`tools/verify_build.py` reads that pack back and fails the build if the repository leaked
into it: no `tests/`, no `docs/screenshots/`, no 10 MB source font — the shipped font is a
subset of the characters the game can actually draw, rebuilt by `tools/subset_font.py`
whenever text changes (its `--check` prints the current size; the prose does not keep one). The Windows executable carries the project
icon (`tools/build_app_icon.py`) and a version resource stamped from `packaging/version.txt`
(`tools/stamp_release_version.py`); the Linux archive carries the desktop entry and the icon
that entry names; the macOS archive carries an ad-hoc-signed universal `where-is-school.app`
with an `.icns` icon and its pack in the bundle. None of the three is signed with a real
certificate — SmartScreen and Gatekeeper both warn, and `packaging/HOW-TO-RUN.txt` says
what a player does about it.
`docs/archive/IMPLEMENTATION_NOTES_BUILD.md` records why each of those decisions was made.

**From the editor.** Install the engine version named in `.godot-version` (4.7.2, standard,
non-.NET; that file is the only place the version is written, and CI installs the engine
through `.github/actions/setup-godot`, which reads it), open `project.godot`, press F5. On a
fresh clone let the import pass finish before playing: the tracked `.import` sidecars mean
the engine resolves assets through `.godot/imported/`, which a just-interrupted import has
not written yet. From a shell:

```sh
godot --headless --path . --import          # blocking: waits for the queue to drain
godot --path .                              # then play
```

**Building it yourself** (needs the export templates for the version in `.godot-version`):

```sh
python3 tools/subset_font.py --check                                  # font is current
godot --headless --path . --import
godot --headless --path . --export-release "Windows Desktop" \
  build/windows/where-is-school.exe
godot --headless --path . --export-release "Linux" \
  build/linux/where-is-school.x86_64
python3 tools/verify_build.py --exe build/windows/where-is-school.exe
```

`export_presets.cfg` is committed and is the definition of both release builds (`Windows
Desktop` and `Linux`); it used to be gitignored, which is the reason no build could be
reproduced from this repository.

**Playing it as a test.** `docs/PLAYTEST_CHECKLIST.md` is the ordered hands-on pass the
build exists for: what to try in each room, what to write down, and the three questions the
automated suite cannot answer.

## Reading the game

The dialogue is a band of text at the lower left of the picture, not a window over it.
The room stays visible; the band fades into the scene instead of framing itself. Inside
it, in this order: a single hairline in the colour of the narrative source, the
speaker's name (large, tracked, tinted by the character), the role (small, quiet), the
sentence (the largest thing on screen, with a measured line width and line spacing), a
numbered list of options on their own lines under a rule, and a hint. Long prose scrolls
inside the band; the type size never shrinks to make it fit, and the layout is measured
from the real content at 1280x720, 1600x900 and 1920x1080. The four sources — seen,
heard, remembered, imagined — stay distinguishable through that hairline and a small
label, not through badges or loud colours.

In development builds each grey-box person carries their name above their head, from
the same character profile and the same locale tables as the dialogue, so it changes
with the language. The labels have no collision and never receive a click, and they are
off in a release export (override with
`ui/nameplates/show_development_nameplates`).

**Current route** (the intended way through the slice):

```
classroom (stay, or leave) → walkway → schoolyard (end card at the far gap)
                                ↓
                        front yard → street → residential courtyard → alley → schoolyard
```

Out of the walkway's glass doors is the front yard (dirt, dead trees, the school gate);
the street starts past the gate's side door. The walkway is the short way in and the
street is the long way round; both end in
the same yard, and the end card sits at `pg_gap_in_fence` in the yard, not at an
alley mouth.

The names above are the ones a player meets. The location **ids** in
`data/story/locations.json` — the strings a scene, a door and a save file use — are
different for three of them, and a search for the wrong one finds nothing:

| Player-facing name | Location id | Scene |
| --- | --- | --- |
| classroom | `classroom` | `scenes/locations/classroom/classroom.tscn` |
| walkway | `corridor` | `scenes/locations/corridor/corridor.tscn` |
| front yard | `front_yard` | `scenes/locations/front_yard/front_yard.tscn` |
| street | `street` | `scenes/locations/street/street.tscn` |
| residential courtyard | `residential` | `scenes/locations/residential/residential.tscn` |
| alley | `alley` | `scenes/locations/alley/alley.tscn` |
| schoolyard | `playground` | `scenes/locations/playground/playground.tscn` |
| laboratory | `laboratory` | `scenes/locations/laboratory/laboratory.tscn` |

`laboratory` is registered in the catalog and has its own scene; the corridor's
`LaboratoryDoor` leads into it (no `required_flag`, so it opens like any other door),
and `docs/archive/IMPLEMENTATION_NOTES_LABORATORY.md` says what the room is for. It
is not part of the six playable locations, and it has no `objective`, no arrival
conversation and no arrival flag, so adding it to the route is a content decision, not
a wiring one.

See [docs/archive/IMPLEMENTATION_NOTES_NAVIGATION.md](docs/archive/IMPLEMENTATION_NOTES_NAVIGATION.md)
for the mouse-navigation round (click-to-move, automatic interaction, evidence and
limitations), [docs/archive/IMPLEMENTATION_NOTES_FREE_PERIOD.md](docs/archive/IMPLEMENTATION_NOTES_FREE_PERIOD.md)
for the free-period milestone's decisions, and
[docs/archive/IMPLEMENTATION_NOTES_OPENING.md](docs/archive/IMPLEMENTATION_NOTES_OPENING.md) for
controls, architecture, and the older known limitations.

Names in this repository do not always match: the walkway is `corridor`, the schoolyard is
`playground`, and the `Save` autoload's script is `save_manager.gd`.
[docs/GLOSSARY.md](docs/GLOSSARY.md) maps every player-facing name to the id or file the
code uses, and defines the words the content files are written in (`beat`, `Source`,
`flag`, `entry_id`, `route`, `passive`).

## Technical baseline

- **Engine:** Godot 4.7.2 Stable (standard build).
- **Language:** GDScript; no .NET/C# runtime.
- **Presentation:** 3D environments with a controlled 2.5D camera.
- **Window:** 1600×900 design size, resizable down to 1280×720, F11 for fullscreen.
- **Target:** Windows PC first; keep the project portable for later Linux/Steam Deck evaluation.
- **Dependencies:** no mandatory online services, paid APIs, analytics, or proprietary runtime dependencies.

## Controls

- **WASD / arrow keys** — walk (camera-relative). Holding any of them also stops an
  automatic walk in progress: the keys always win.
- **Shift** (controller: RB) — run while held. Settings → Running → "Press to switch"
  makes one press run and the next walk; standing still or a conversation also ends the
  run.
- **Left click on the floor** — walk there. The route follows the location's
  navigation mesh, so it goes around desks, walls and fences; a small mark on the floor
  — a few uneven strokes, not a ring — shows the spot and fades when the walk ends.
  Clicking a wall, a desk top or anything else that is not walkable is refused instead
  of being walked at, with the same small mark shrinking away.
- **Left click on a person or an object** — walk to a suitable spot next to it and use
  it on arrival. A click on something already within reach uses it at once. This is
  the same activation the E key performs; the object decides what it does, so a
  clicked door, exit or prop behaves exactly like a pressed one.
- **E** — use whatever is highlighted, without moving. The highlight follows the mouse
  when the cursor is over something in reach, and the player's facing otherwise; both
  always name the same object E would use. E remains the keyboard-only way to
  interact.
- **Space / Enter, or a left click inside the dialogue box** — continue the dialogue.
  The first press or click finishes a line that is still typing. While the box is up, a
  click anywhere else on screen does nothing: it never walks the character and never
  uses what stands behind the box.
- **Left click on a dialogue option** — take that option. Options are real buttons
  drawn as text lines, so a click selects exactly one, the same option cannot be taken
  twice, and clicks on the panel never reach the world. While a choice is open an empty
  spot in the box does nothing rather than skipping the question.
- **1–9** — pick a dialogue choice by number.
- **Tab** — open or close the dialogue log. Entries keep their identity and their order
  when the language changes; only their words do.
- **R** (controller: right stick →, or click "Auto" at the start of the hint line) —
  auto: each line moves on by itself after a reading pause that grows with its length.
  It never picks an option, waits while the log is open, and stays on until switched off.
  Settings → Auto speed makes the pause longer or shorter.
- **F** (controller: left trigger, or click "Skip") — skip through text already read in
  an earlier run. It stops at the first unread line and says so, and at every choice.
  A tap leaves it on; holding the key skips only while held. Settings → "What skip
  passes" can include unread text, and "Forget read text" clears the record (it asks
  twice). Options taken in an earlier run are drawn in a quieter colour.
- **N** (controller: left stick click) — open the notebook: everything learned so far,
  filed by place and marked as seen, heard, remembered or imagined, with the places this
  run has reached. In **Compare**, two related notes appear together once both have
  been recorded, with their sources and a question left open. The notebook pauses
  the game; Esc, B or N again closes it. The pause menu also says how many entries are new.
- **L** — switch between English and simplified Chinese at any time. The choice is remembered between runs.
- **F11** — switch between windowed and fullscreen. The game opens in a 1600×900
  window, centred, and can be resized down to 1280×720. Leaving fullscreen puts the
  window back where and how big it was; a held F11 does not flicker between the two.

While a conversation, a scripted beat or a location transition is running, the
character does not move and world clicks are ignored (the walk in progress is
cancelled rather than resumed afterwards).

A transition **either completes or changes nothing**. Before a door swaps scenes it
checks that the destination exists, that the scene declares the location the door
names, and that the spawn marker the door names exists; only then does the new room
replace the old one, with the player standing on that marker. If any of that is wrong
the old room stays loaded, the player keeps their position, facing and the
`CURRENT_LOCATION` story flag, and the door's prompt stays where it was. A spawn id must
match a marker exactly — only an empty id means "this location's default". See
[docs/ARCHITECTURE.md](docs/ARCHITECTURE.md#5h-entering-a-location-pre-flight-then-commit-implemented-contract).

## Navigation

Seven locations are on the main route — the classroom, the walkway (`corridor` in the data), the
front yard (`front_yard`), the street, the residential courtyard (`residential`), the alley and the schoolyard
(`playground`) — and **each one owns its own navigation mesh**.
Nothing is imported from a neighbouring room and nothing is hand-painted: every
location scene has a `NavigationRegion3D` named `Navigation` that bakes itself from
that scene's own static colliders when the location loads
(`scripts/world/location_navigation.gd`). The player walks the route the map returns
with one movement implementation, so a clicked walk accelerates, collides and turns
exactly like a walked one.

Adding navigation to a new location is therefore one node and one line:

```
[node name="Navigation" type="NavigationRegion3D" parent="."]
script = ExtResource("<id>_navigation")
```

It must be a direct child of the location root, and the walkable floor must be made of
`StaticBody3D` colliders (props that are only meshes are decoration and stay
pass-through, as before). The four generated outdoor locations get the same node from
`tools/build_outdoor_locations.py`; re-run that script rather than editing those scenes
by hand. See
[docs/ARCHITECTURE.md](docs/ARCHITECTURE.md#5f-navigation-click-to-move-and-automatic-interaction)
for the movement and activation contracts, and
[docs/TECHNICAL_ROADMAP.md](docs/TECHNICAL_ROADMAP.md) for what is deliberately still
missing.

## Repository map

- [AGENTS.md](AGENTS.md) — authoritative coding-agent entry point; read before editing.
- [docs/AGENT_PROTOCOL.md](docs/AGENT_PROTOCOL.md) — mandatory collaboration, reporting and PR rules.
- [docs/MODULE_INDEX.md](docs/MODULE_INDEX.md) — search here before implementing: every global GDScript type, shared UI helpers, test harness, autoloads and editor/tool boundaries.
- project.godot, scenes/, scripts/ — Godot project and runtime.
- data/ — dialogue, inspection text, interface strings and character presentation data (content, not code). Authors start at `data/dialogue_schema/README.md`.
- docs/screenshots/ — frames captured from a real, running window by
  `tests/capture_playthrough.gd` and `tests/capture_dialogue_ui.gd`. New CI captures are
  uploaded as downloadable workflow artifacts; Actions does not commit them back into this
  directory, so most frames here are historical. `docs/screenshots/MANIFEST.json` labels
  each one current or historical, and `tools/screenshot_evidence.py --check` (Godot CI)
  holds the current ones — the opening line and the reading band at 1280x720, 1600x900
  and 1920x1080 in both languages — to the authored text they show; how to take them
  again is in `docs/screenshots/README.md`.
- assets/ — materials, generated audio, the imported production models and the classroom,
  corridor and playground model sets, all tracked in docs/ASSET_PROVENANCE.md.
- tests/ — headless smoke, content, unit, and end-to-end flow tests run by CI.
- docs/ — concise, implementation-facing product, architecture, technical, narrative, art, prototype, and agent-evaluation references.
- docs/ASSET_PROVENANCE.md — asset rights and attribution ledger.
- docs/ASSET_PIPELINE.md — the import contract for 3D models (format, axes, scale,
  collision wrappers, regeneration).
- docs/MODEL_LIBRARY.md — every model under assets/models/: which kind it belongs to, what
  it measures in metres, where its origin sits, and which greybox scene it replaces.
- Cloning: the history carries the screenshot archive and one 4K model that was removed
  after it was committed, so a full clone is several hundred megabytes. `git clone
  --filter=blob:none` gives a complete working tree without fetching old file contents;
  what may be committed, and why, is in docs/adr/0007-large-binaries-and-repository-size.md.
- docs/archive/IMPLEMENTATION_NOTES_BUILD.md — the export preset, the font subset, what the build
  contains and what it still does not.
- docs/PLAYTEST_CHECKLIST.md — the ordered hands-on pass for a build, and what to write
  down.
- export_presets.cfg — the release build definition CI exports from (Windows Desktop,
  embedded pack). Not a local file; see `docs/archive/IMPLEMENTATION_NOTES_BUILD.md`.
- packaging/ — `HOW-TO-RUN.txt`, the read-me that ships inside the release zip.
- art/ — source material the engine must not import (`art/props/*.blend`,
  `art/fonts/` with the untrimmed font), each folder carrying its own `.gdignore`.
- tools/ — maintenance scripts: outdoor location generation, the sample models, the audio
  synthesiser, the font subsetter and the pack verifier.

## Creative material

The repository is not a publication archive for the author's literary manuscripts. Do not add unpublished prose or extended manuscript-derived passages. Keep public narrative references limited to concise scene beats, implementation requirements, and dialogue explicitly approved for game use.

## Copyright and licensing

No MIT, Apache-2.0, or other open-source license is granted to the repository as a whole. Original project materials are reserved unless a specific file or component carries an explicit license or separate written permission. See [COPYRIGHT.md](COPYRIGHT.md). Third-party dependencies and assets remain under their own licenses.
