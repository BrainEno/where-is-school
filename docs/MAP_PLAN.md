# Map plan: the school and what lies around it

Chinese reading copy: `docs/MAP_PLAN.zh-CN.md`. This document is canonical; keep the pair in
step.

The README's route (classroom → corridor → street → courtyard → alley → yard) is the
**current slice**, not the map. This plan records what exists, what is fixed but not built,
what is proposed, and what only the author can decide. Every item carries one status label:

| Label | Meaning |
|---|---|
| **已实现** (implemented) | In the repository and reachable in a build today. |
| **已确定但未实现** (decided, not built) | Stated in `docs/NARRATIVE_BIBLE.md` or by the owner; no scene yet. |
| **建议新增** (proposed) | A suggestion from this plan. Nothing depends on it. |
| **尚待作者决定** (author's call) | Story or structure the plan must not settle. |

Story limits this plan keeps: the elliptical building is a later structure connecting
versions of the school — not in the opening, not a generic portal. The green animal's
species and outcome, and the content of the A/B/C memories, are undecided. No text here
comes from the manuscript.

## Coordinate systems (each location is a stage)

Every location scene is authored around **its own origin**: coordinates are local to
the current location and cannot be compared across locations. The F10 debug minimap
labels them `局部坐标` for exactly this reason. At runtime `LocationHost._swap()` keeps
**exactly one location in the scene tree** (the next scene is added and the previous
one removed inside one synchronous call), so two locations never overlap in play —
even though their scene files share coordinate ranges when overlaid on paper (e.g.
`container_yard`'s spawn sits inside `teaching_block`'s bounds on overlay). Read the
minimap, the exit coordinates and any overlay review with that stage rule in mind.

## 1. Implemented locations

| Location id | Scene | What it is now | Status |
|---|---|---|---|
| `classroom` | `scenes/locations/classroom/classroom.tscn` | Start (`PlayerStart`). The painted classroom; the wake and the free period. | 已实现 |
| `corridor` | `scenes/locations/corridor/corridor.tscn` | Three connected storeys with a symmetrical T-shaped lower/ground footprint: the N–S main stem has biology classrooms on the west (windows facing west toward the basketball court) and east glazing looking east onto the front dirt yard; the north horizontal bar extends both west and east. An enclosed 2F↔1F switchback stairwell (`NorthStairwell`: upper flight descending south→north, mid-landing at `-1.7 m`, lower flight descending north→south) connects directly down into the unified 1F T-corridor. Five 1F exterior exits: east double glass doors (`EntranceToStreet` → `front_yard`), south-facing north door on the east T-arm (`BlockNorthToYard` → `front_yard`), north-facing hidden iron door on the east T-arm (`HiddenGroveDoor` → `north_grove`), west red fire door (`YardDoor` → `playground`), and the south stable-lane door (`LaneDoor` → `DreamAnnex/StableYard`). See [CORRIDOR_ART.md](CORRIDOR_ART.md). | 已实现 |
| `front_yard` | `scenes/locations/front_yard/front_yard.tscn` | Round 16; compass-aligned. Yellow-dirt yard between the T-shaped teaching block (west & north-west, with the block's north door facing south onto the plaza), the school wall and gate (east: shut retractable gate, side door to `street`, card reader), and the gym in the south-east corner (`ToGym` → `gym`, doors facing north). East of the north T-arm, a fenced lane runs north to the flowerbed vault railing into `north_grove`. | 已实现 |
| `north_grove` | `scenes/locations/north_grove/north_grove.tscn` | Round 26; compass-aligned. Mirrored-L (`┐`) strip of dead trees along the north school wall (west→east from the basketball court to the east school wall) and turning south toward the school gate. Connects to `playground` (west), `front_yard` (east lane), and `corridor` via the hidden iron door (`HiddenGroveDoor`) on the north face of the teaching block's T-bar. | 已实现 |
| `street` | `scenes/locations/street/street.tscn` | Reached only through the school gate's side door (round 16). West is the school wall (围墙) with the gate at its south end and an ivory dado along its foot; over it, the front yard's dirt, its dead trees and the teaching block with its barred windows stand back out of reach. Then a road with a broken centre line and a crossing missing one bar, rose flats and an ochre shop (east), a stair up to the flats' passage. The gutter is an open ditch under the school-side kerb: lined, its water holding a pale strip of sky, bare cracked earth on its road side, precast slabs over it from the crossing to the school gate, and a drain cover higher than the water that runs to it. The road runs off its north end into the laid-flat sky; a blank sign stands out there, and a pale ribbed panel stands in the ditch's line. Round 34: the north end fills in - the flats grow the wings and back that close their block behind the front, the school grounds' back wall carries on north to meet them, and the pavement north of the shop holds a rusting container (its two leaves shut), a stack of three truck tyres, with pull-up bars bolted to the school wall on the west side (inspections TODO, issue #431); the blank sign now stands east of the flats, past the block. | 已实现 |
| `residential` | `scenes/locations/residential/residential.tscn` | Courtyard of three blocks in three slightly-wrong colours (yellow, rose, sage); slide, planter, washing line, bench, chair, the animal; chalk hopscotch with one square drawn twice; water tanks and a leaning aerial on the roofs; one long lit window that is off the grid. | 已实现 |
| `alley` | `scenes/locations/alley/alley.tscn` | 7 m lane between cold blue streaked walls; the west wall carries on above its coping and leans over the lane; a bay with a service door; skip with a chair in it; the gate to the yard, with light beyond it; close cut-out rooftops at the wrong scale. | 已实现 |
| `playground` | `scenes/locations/playground/playground.tscn` | The yard (key location), compass-aligned west of the teaching block: north–south concrete basketball court, teaching block back wall on the east (with west-facing red fire door back to 1F `corridor`), equipment shed (NE), blue shipping container (just south of the shed, rotated to face west), cactus plot with giant saguaro and skipping girl (west/SW), outdoor fitness equipment (SW), construction site (`BuildingSite` shifted to NW), alley gate (south), container yard gap (north), and north grove link (NE). | 已实现 |
| `laboratory` | `scenes/locations/laboratory/laboratory.tscn` | Behind the 01 return wall. Cold working room with two inset bowls, supported glassware and a running mixer. Nine inspections; return to the recess. | 已实现 |
| `restroom` | `scenes/locations/restroom/restroom.tscn` | West end of 01. Twin basins, an open cubicle beside a closed one, and a repaired tile at the drain. Three optional observations; return to the same landing. | 已实现 |
| `staff_office` | `scenes/locations/staff_office/staff_office.tscn` | East end of 03. An unstaffed desk, dispatch trays and a key rail. Three optional observations; return to the same landing. | 已实现 |
| `restroom_02`, `restroom_03` | `scenes/locations/<id>/<id>.tscn` | Ordinary restrooms at the east ends of 02 and 03; return to the same door, no check. | 已实现 |
| `archive`, `plan_room`, `projection_room`, `computer_room`, `vacant_office`, `principal_office` | `scenes/locations/<id>/<id>.tscn` | Two optional rooms per storey: read, test Orientation, then see the matched misregistration inside. See [CORRIDOR_ART.md](CORRIDOR_ART.md) for placements. | 已实现 |
| `container_yard` | `scenes/locations/container_yard/container_yard.tscn` | The yard behind the school's north fence, entered through the cut chain-link behind the schoolyard's blue container (round 13): stacked containers laid out as a grid of corridors, a truck, a tyre ramp, a yard office and masts, with far stacks and cranes as the backdrop. Exits back to the playground and on to the port. | 已实现 |
| `port` | `scenes/locations/port/port.tscn` | Round 14. Past the truck in the container yard: the edge of the world, the water as the laid-flat sky. One exit back to the yard. | 已实现 |
| `site_interior` | `scenes/locations/site_interior/site_interior.tscn` | The unfinished building core beyond the playground's west edge, reached by `SiteGate` or `SiteClimb`: a poured slab, a vortex mesh and a shell of lift cores with poured concrete. Inspections `site_key` and `site_ladder`; the porch door (`site_porch_locked` until opened) leads back to the yard. | 已实现 |
| `gym` | `scenes/locations/gym/gym.tscn` | Rounds 27–29; relocated to the south-east corner of `front_yard`. Hall interior: raised floor on plinth, court lines, four bleacher tiers, stage platform, mats, ball cage, scoreboard. Entered directly from `front_yard` (`front_yard_to_gym` ↔ `gym_to_front_yard`). | 已实现 |

Screenshots of the exterior pass: `docs/screenshots/map_art/before/` and `after/` (CI frames
from `.github/workflows/location-art-capture.yml`).

## 2. Connections (current)

```mermaid
flowchart LR
  classroom["classroom (start)"]
  corridor["corridor"]
  front_yard["front yard"]
  street["street"]
  residential["residential courtyard"]
  alley["alley"]
  playground["playground / yard"]
  north_grove["north grove"]
  laboratory["laboratory / 01 recess"]
  restroom["restroom / 01 west"]
  staff_office["staff office / 03 east"]
  container_yard["container yard"]
  port["port / edge of the world"]
  site_interior["site interior / unfinished core"]
  gym["gym / hall"]
  endcard(["end of this build"])

  classroom -- "classroom_door → FromClassroom" --> corridor
  corridor -- "back_to_classroom → FromCorridor" --> classroom
  corridor -- "teaching_entrance_to_street → FromCorridor" --> front_yard
  front_yard -- "front_yard_back_inside → FromTeachingEntrance" --> corridor
  front_yard -- "front_yard_to_street → FromCorridor" --> street
  street -- "street_back_to_school → FromStreet" --> front_yard
  corridor -- "block_north_to_yard → FromBlockNorth" --> front_yard
  front_yard -- "front_yard_north_inside → FromBlockNorth" --> corridor
  corridor -- "corridor_to_grove → FromCorridor" --> north_grove
  north_grove -- "north_grove_to_corridor → FromNorthGrove" --> corridor
  corridor -- "to_schoolyard → FromCorridor" --> playground
  playground -- "pg_to_corridor → FromSchoolyard" --> corridor
  front_yard -- "front_yard_to_grove → FromFrontYard" --> north_grove
  north_grove -- "north_grove_to_front_yard → FromGrove" --> front_yard
  north_grove -- "north_grove_to_playground → FromGrove" --> playground
  playground -- "playground_to_grove → FromGrove" --> north_grove
  street -- "street_to_residential → FromStreet" --> residential
  residential -- "res_back_to_street → FromResidential" --> street
  residential -- "res_alley_end → FromCourtyard" --> alley
  alley -- "alley_back_to_courtyard → FromAlley" --> residential
  alley -- "alley_to_playground → FromAlley" --> playground
  playground -- "pg_back_to_alley → FromPlayground" --> alley
  corridor -- "to_laboratory → FromCorridor" --> laboratory
  laboratory -- "laboratory_to_corridor → FromLaboratory" --> corridor
  corridor -- "to_restroom → FromCorridor" --> restroom
  restroom -- "restroom_to_corridor → FromRestroom" --> corridor
  corridor -- "to_staff_office → FromCorridor" --> staff_office
  staff_office -- "staff_office_to_corridor → FromStaffOffice" --> corridor
  playground -- "pg_container_yard → FromPlayground" --> container_yard
  container_yard -- "cy_back_to_playground → FromContainerYard" --> playground
  container_yard -- "cy_to_port → FromContainerYard" --> port
  port -- "port_back_to_container_yard → FromPort" --> container_yard
  playground -- "pg_site_gate → FromPorch" --> site_interior
  playground -- "pg_site_climb → FromPorch" --> site_interior
  site_interior -- "site_interior_porch_door → FromSite" --> playground
  front_yard -- "front_yard_to_gym → FromFrontYard" --> gym
  gym -- "gym_to_front_yard → FromGym" --> front_yard
  playground -- "pg_gap_in_fence (milestone end.slice)" --> endcard
```

All of the above: **已实现**. The graph is a loop (school → town → back into the school
through the yard), which is the slice's one spatial surprise: the yard reached from outside
is the same yard behind the corridor.

## 3. Landmarks

| Landmark | Where | Use | Status |
|---|---|---|---|
| Red fire door and fire stair | corridor, lower east wing | Yard entry and return landing | 已实现 |
| Painted court, hoops and shed through the glass | corridor, courtside galleries | Shows the same yard before it is reached | 已实现 |
| Blank sign standing in the sky | street, past the road's north end | Marks the end of the walkable town without a wall | 已实现 |
| School wall and gate; the teaching block over it | street, west | Keeps the school present while outside it | 已实现 |
| Retractable gate, side door and card reader | front yard, east | The way out is one person wide | 已实现 |
| Dead trees on bare dirt | front yard | Playground on both sides of the block, with nothing growing | 已实现 |
| The grove's railings and its dead trees | north grove | A strip that keeps you at the wall, tree by tree | 已实现 |
| Long lit window off the grid | courtyard, north block | The one wrong thing in an ordinary block | 已实现 |
| Water tanks, leaning aerial | courtyard roofs | Silhouette; reads "housing" from above | 已实现 |
| Leaning west wall, light past the gate | alley | Narrowing; a goal at the end of the lane | 已实现 |
| Gap in the fence | yard, north | The slice's ending | 已实现 |
| Fence run sinking into the sky; floodlight mast; the chair | yard, west distance | Boundary that is not continuous; scale that is wrong; waiting | 已实现 |
| The elliptical building | not placed | A later structure connecting versions of the school | 已确定但未实现; where and when: 尚待作者决定 |

## 4. Weaknesses found in this review

| Finding | Detail | Status / suggestion |
|---|---|---|
| Unused spawn `playground/FromSchool` | No exit targets it; a near-duplicate of `FromCorridor` | 建议新增: remove, or keep for a future school-interior door into the yard |
| Spawn `residential/FromStair` on a look-only landing | The west stair goes nowhere yet | 建议新增: the stair is the natural hook for "upstairs flats" (§6); until then keep it unused |
| Prompt mismatch: alley → courtyard says "Go back to the street" | `prompt.back_to_street` reused | 已实现：新增 `prompt.back_to_courtyard`（两种语言），`alley_back_to_courtyard` 改用它 |
| School return | The front yard's glass-door exit uses `prompt.back_inside` and lands inside the 01 glass doors; the street's side door uses `prompt.back_to_school` and lands in the front yard. | 已实现 |
| Prompt: courtyard → alley says "Keep walking" (`prompt.milestone`) | The key name dates from when the alley was the end | 建议新增: rename the key; text can stay |
| Objectives are ambient ("Nothing asks you to be anywhere") | Intended tone; no wayfinding role | Keep; 尚待作者决定 whether any location ever gets a directive objective |
| Corridor and street are one-sided stages | The camera never sees the east side of the street or the west side of the walkway | Accepted for an isometric follow camera; new rooms should be authored for the same view |
| Only one way into the school interior | The classroom; no stairs, no other rooms | §5 |
| Story state is all "arrival" flags | `left_classroom`, `left_school`, `*_arrived`; no flag changes a space | 尚待作者决定: which spaces change on return (see §7) |

## 5. Expansions inside the campus

```mermaid
flowchart TB
  classroom --> corridor
  corridor --> stairs["stairwell (up/down)"]
  stairs --> upper["upper-floor corridor"]
  upper --> otherclass["other classrooms"]
  upper --> office["staff office"]
  stairs --> ground["ground-floor connector"]
  ground --> lab["laboratory"]
  ground --> toilets["toilets"]
  ground --> gym["gym"]
  ground --> playground
  stairs -. "unfinished flight" .-> unfinished["unfinished stairwell"]
  upper --> bio["biology classroom (art-bible study)"]
  bio -. "curtain: fall" .-> playground
  bio -. "rear door: suspended staircase" .-> stairs
```

| Space | Narrative function | Exploration purpose | Scene or zone | Status |
|---|---|---|---|---|
| Stairwell | The vertical joint of the school; the first place where floors could disagree | Choice of up/down; an offset half landing | Two continuous connections inside `corridor` | 已实现 |
| Upper-floor corridor | Repetition of the walkway with one change | Five bays, a turn and repeated room plates | Connected inside `corridor`; no location load | 已实现 |
| Other classrooms | Rooms that look like the first one and are not | Jump to observe the interiors; opening further doors is a separate feature | Shallow furnished interiors behind high glass | 部分实现 |
| Staff office | Authority without people; unfinished clerical work | Duty-sheet master, trays and empty hook; no inference about the courtyard rota | 03 east end, `staff_office` | 已实现 |
| Laboratory | A working room with a palette of its own | Nine optional observations, no new objective | 01 recess, `laboratory` | 已实现 |
| Restroom | Ordinary neglect without an explanation | Squat pans, urinals, standing water, flies; keep the basin, latch and grate inspections | 01 west and 02/03 east ends | 已实现 |
| Six registration rooms | Alignment means more than trusting a landmark | Inspect paired marks, check Scrutiny/Inference or align by hand, then see the displaced counterpart inside | Two per storey, return to each respective door | 已实现 |
| Gym | Candidate in the narrative bible | Not ordered on the route | Separate scene if chosen | 已确定但未实现 (candidate) |
| Unfinished stairwell | Named as a candidate space | A flight that stops; a view out | Zone of the stairwell scene | 已确定但未实现 (candidate) |
| Ground-floor connector | Joins stairs, rooms and the yard's `FromSchool` spawn | Gives `FromSchool` a use | Separate scene or zone of the stairwell | 建议新增 |

### Location studies approved in the art bible

`docs/ART_BIBLE.md` ("Postmodern spatial language and visual plurality", merged to main
after this plan was started) lists approved creative directions. They are directions for
exploration, not implemented content; this plan places them only as far as the bible does.

| Study | Map consequence | Scene or zone | Status |
|---|---|---|---|
| Biology classroom: a blue curtain conceals a cut through the west wall | A one-way route from an upper classroom to `playground`, separate from the normal corridor/yard entrances | Existing `classroom` and `playground` scenes | **Implemented:** failed Scrutiny check slips and injures a foot on `FromSchool`; success stays upstairs until a voluntary drop. Both land on the container roof and use its ladder to reach the yard. |
| Biology classroom: the rear door opens onto a staircase suspended in the room | A vertical link that does not fit the building | Zone of the biology classroom | **Withdrawn from `classroom` in issue #159**: the rear door (`WallEast/RearDoor`, white, in the east wall behind the front door) never opens, "unless special means are used", and no staircase is placed. What those means are, and where the staircase goes: 尚待作者决定 |
| Mirror-lined crawlspace or pipe | A narrow connector between two places | Short separate scene | 已确定但未实现; what it connects: 尚待作者决定 |
| The schoolyard's impossible animals (a crocodile or a lion, as examples) | Occupants of the yard, calm, not combat | Inside `playground` (the yard's middle is reserved for events) | 已确定但未实现; relation to the green animal: 尚待作者决定 |
| A laboratory with its own medium | Optional detour off 01, with a cold studio palette and instrumentation | `laboratory` | 已实现 |

### School layout (round 25, the owner's plan)

The owner's picture of the campus: the teaching block stands inside the school wall (one
side may be open); the dirt front yard (`front_yard`) east of it and the court
(`playground`) west of it both stay as they are. North of the block a very narrow passage
of dead trees between iron railings, a mirrored L: from beside the front yard's school
gate north, then west along the north wall to the court and on. South: the sports
equipment, moved off the court. Elsewhere: school buildings such as a gym.

| Phase | Content | Status |
|---|---|---|
| 1 | Out of 01 by a big two-leaf glass door facing east (down the blue stair); a click lands the player on a porch's steps above the dirt yard, and they walk down onto it. The 02 gate steps and the small forecourt are gone; a plain side door from the 01 gallery leads to the stable lane. See [CORRIDOR_ART.md](CORRIDOR_ART.md), round 25. | 已实现 |
| 2 | The school wall round the block, and the north grove as a new walkable location joining the two yards. Round 26: the wall's north runs and the grove are in; the rail gaps by the porch steps are closed. Round 34: the grove is the walk behind the teaching block - the yard reaches it through the fenced lane and the wall's lane door, not beside the school gate. | 已实现 |
| 3 | The sports equipment south, a gym, distant buildings lined up with the map | 已实现 (round 27: the equipment room 器材室 with the yard's stored gear in the front yard's north-east corner, the block's north door 北门 out onto the dirt, the distant rows lined up south; rounds 28-29: the gym 体育馆 is inside now, the sketch's 更衣室 stands south of the equipment room and the dirt oval carries the 跑道 chalk ring - the hall's floor on its plinth, the court's lines, four bleacher tiers, a stage platform, the mats and the ball cage, the scoreboard, and its door in the school wall's north run where the grove's east leg ends) |

## 6. Expansions around the campus

| Space | Narrative function | Exploration purpose | Scene or zone | Status |
|---|---|---|---|---|
| Upstairs flats (via `residential/FromStair`) | Inside an ordinary home block | One landing, one open door | Separate scene | 建议新增 |
| Shop interior (street) | Daily life with the shutter half up | One counter | Zone of the street (shallow) | 建议新增 |
| Container yard | Named as a candidate space | Stacks as a maze of corridors, seen from above | Separate scene (`container_yard`) | 已实现 (round 13; through the cut chain-link behind the schoolyard's blue container) |
| Port-like area | Named as a candidate space | Edge of the world; water as the laid-flat sky | Separate scene (`port`) | 已实现 (round 14; by the truck in the container yard, its box bound for the dock) |
| Road north of the street (past the blank sign) | The town that does not continue | A walk that ends in the sky | Extension of the street scene | 建议新增; whether it is ever walkable: 尚待作者决定 |

## 7. Future unstable or non-Euclidean links

These are proposals for *how* links could misbehave, not decisions that they do.

| Idea | Mechanism (fits the transition transaction) | Status |
|---|---|---|
| The yard door leads to a yard that is not the same yard | Exit with a flag-conditioned `destination_scene` | 建议新增 |
| The stairwell has one floor more going down than going up | Two stairwell scenes whose exits point at each other asymmetrically | 建议新增 |
| Returning to the corridor from the street after a flag shows a changed walkway | Scene variant or state-driven visibility in the corridor | 建议新增 |
| The biology classroom's curtain: a fall from an upper floor that lands in the yard | One-way staged route through the cut to the container roof (`FromSchool`), then down the ladder | 已实现 (see Location studies above) |
| The elliptical building as the place where versions of the school meet | — | 已确定但未实现 as a later structure; placement, entry and rules 尚待作者决定 |

All of these must stay inside the existing scene-transition transaction and keep one
`NavigationRegion3D` per location; none needs a portal system.

## 8. Narrative function and exploration purpose (current areas)

| Area | Narrative function | Exploration purpose | Status |
|---|---|---|---|
| classroom | Waking; the ordinary day that is not | Desk, board, door | 已实现 |
| corridor | Leaving; the first wrong perspective | Noticeboard, speaker, trolley, glass, the wait at the window; the offset stair and lab recess controls | 已实现 |
| front_yard | Out of the building, still inside the walls | Dead trees, the shut gate, the card reader; the equipment room's shut door and its stored gear (round 27) | 已实现 (inspection text: 尚待作者决定) |
| street | Outside, but the school is still the biggest thing | Notice pole, bins, camera, puddle | 已实现 |
| residential | Somebody's home life, overheard | The animal, the stains, washing, the chair | 已实现 (animal's role: 尚待作者决定) |
| alley | Pressure; the way narrows | The skip and its chair, notices, the service door | 已实现 |
| playground | Waiting; the open stage | Hasp, rota, moved hoop, stamped tag; the gap | 已实现 (the middle of the yard is reserved for events) |

The two [service controls](CORRIDOR_ART.md#service-controls-and-the-edge-of-the-set) are small local events in the existing corridor, not new links. The offset stair shutter changes the section on view without opening the void guard. The 01 bell register stages a delayed blank. The southern street barrier marks the end of the physical road, with in-place fall recovery beyond other edges.

## 9. Separate scenes or zones

Rule used above: a **separate scene** when the space has its own exits, its own camera
problems or its own story state; a **zone** when it is a shallow room off a corridor that
the player enters and leaves through one door. Each separate scene gets an entry in
`data/story/locations.json`, one `NavigationRegion3D`, spawn markers named `From<Origin>`
and exits whose prompts name where they lead.

## 10. Phased development order

```mermaid
flowchart LR
  p0["Phase 0 (this PR): stage pass on 4 locations + yard distance; tests; this plan"] --> p1
  p1["Phase 1: fix prompts and spawns (§4); register tests/location_art_test.gd in CI"] --> p2
  p2["Phase 2: connected stairs and upper gallery"] --> p3
  p3["Phase 3: one candidate room (lab, toilets or gym; author picks)"] --> p4
  p4["Phase 4: one periphery space (container yard or port; author picks)"] --> p5
  p5["Phase 5: first unstable link (§7), then the elliptical building when the author places it"]
```

| Phase | Content | Status |
|---|---|---|
| 0 | Stage pass on corridor, street, courtyard, alley; yard distance additions; `tests/location_art_test.gd`; this plan | 已实现 (this pull request) |
| 1 | Prompt keys, unused spawns, CI registration of the new test | 建议新增 |
| 2 | Stairwell and upper corridor | 已实现：三层、共用折梯与保留的环路，见 [CORRIDOR_ART.md](CORRIDOR_ART.md) |
| 3 | First candidate rooms | 已实现: laboratory and restroom; the staff office is another optional visit. The gym and later room order remain undecided. |
| 4 | First periphery spaces | 已实现: the container yard (round 13) and the port past it (round 14); their lines are still the owner's to write |
| 5 | Unstable links; elliptical building | 建议新增 / 尚待作者决定 |

## Tests

`tests/location_art_test.gd` checks the visual-only stage dressing: no new colliders in
its nodes, unchanged graybox collider counts, original spawn and exit IDs, original
interactables, valid outline paths, reachable exits, small textures and no opaque prop
crossing the follow camera. The structurally expanded teaching block is checked by
`tests/corridor_art_test.gd`, registered as `corridor_art` in the main Godot checks.
The stage test still runs in Location art capture; its main-workflow registration is
separate from the teaching block.

Rebuild order for the dressed scenes:

```sh
python3 scenes/environment/props/stage_art/source/paint_stage_textures.py
python3 scenes/environment/props/stage_art/source/paint_street_ditch.py
python3 scenes/environment/props/stage_art/source/paint_front_yard.py
python3 tools/build_outdoor_locations.py front_yard street residential alley playground
python3 scenes/environment/props/playground_art/source/build_playground_art.py
python3 scenes/environment/props/stage_art/source/build_stage_art.py
```

The stage builder is idempotent for the front yard, street, residential and alley; it also writes the front yard's meshes (`front_yard_meshes.py`). Run `python3 tools/build_teaching_block.py` for the corridor instead.
