# Arrival direction: what the camera does when the player walks through a door

> **状态：** 提案/待所有者
> **最后核对：** 2026-12-03
> **负责人：** 工程 Agent
> **取代者：** 无

A review of one question: **after the protagonist walks through a door into a new
scene, does the camera move or turn in a counter-intuitive way?**

The short answer is *no for the camera, yes for the player's facing*. The camera
never turns at all; what reads as a camera that moved oddly is the arrival
heading of the player, read through a camera whose world orientation is the same
in every room. One real defect was found on the way and is fixed in this change:
the camera rig's framed point and focus layers were not reset when an ordinary
doorway changed the room.

Everything below is measured from the repository as it stands; §7 says how.

---

## 1. What the camera actually does

`CameraRig` (`scripts/world/camera_rig.gd`) is a sibling of the player in
`scenes/main/main.tscn`, not a child of it. It owns the offset, the field of
view and the roll, and it follows the player's **position** only:

| Property | Value | Where |
|---|---|---|
| Offset from the player | `(3.4, 6.4, 3.4)` in world axes | `CameraRig.offset` (`main.tscn` carries the same numbers on the camera, but the rig rewrites the camera's local position every frame) |
| Field of view | `60` | `CameraRig.fov` |
| Height aimed at | `0.9` above the player's origin | `CameraRig.target_height` |
| Orientation | `look_at` from the offset to the player, every physics frame | `CameraRig.snap()` |

Three consequences, all of them deliberate and all of them documented in
`docs/ARCHITECTURE.md` §4:

1. **The camera never rotates to follow the player.** The rig follows a
   position, not a transform, "a rig that inherited the body's rotation would
   swing the camera every time the character turned".
2. **The camera's world orientation is identical in every room.** The rig node
   itself carries no rotation and the offset is in world axes, so the view
   direction is always `(-0.707, 0, -0.707)` and the screen's right axis is
   always `(0.707, 0, -0.707)`. A world heading means the same thing on screen
   in every location; only the *room* changes what it points at.
3. **A doorway moves the camera, but nobody sees it.** `PlayerController.teleport()`
   calls `camera_rig.snap()` in the same frame as the teleport, so the camera
   jumps to the new room's coordinates inside
   `fade_to_black(0.7) → load → fade_from_black(0.9)`. The jump is behind the
   black.

So there is no "camera turn" to find. `CameraOccluderFader` fades the geometry
between the camera and the player's eyes (and between the camera and the point
the player faces) but never moves or rotates the camera, and no location scene
declares a camera shot or a camera offset of its own.

## 2. What does change: the player's facing, read through a fixed camera

An arrival's heading is a **world** heading: the marker's own `-Z`, read by
`teleport()` from a non-identity basis or applied afterwards by
`LocationHost._place_player()` when the marker declares `entry_facing`. Every
one of the 53 shipped connections lands on a spawn that declares one; none of
them is left to inherit the heading the player had in the previous room (the
TRANS-001 contract, `docs/ARCHITECTURE.md` §5h).

Because the camera's orientation is constant, the *world* heading decides how
that arrival reads on screen:

* **26 of the 53** arrivals face the camera. The player sees the character's
  **face**.
* **27 of the 53** face away from it. The player sees the character's **back**.

Which one you get is not a property of the door. It is a property of how that
room happens to be laid out in world axes, and it is decided per room, not per
connection.

### The 16 screen flips

A door "flips" the character when the player walks through it one way and comes
back the other way, and the facing reverses on screen: the character is seen
from behind in one room and from the front in the other. Sixteen of the 53
connections do this. The walking-in column is the direction the player is
facing as they step through the door; the arrival column is the direction they
face once the new room has faded in.

| From | Exit | To | Spawn | Walking in | Arrival |
|---|---|---|---|---|---|
| container_yard | ToPort | port | FromContainerYard | -X INTO-SCREEN/left | +X AT-CAMERA/right |
| corridor | PlanRoomDoor | plan_room | FromCorridor | +X AT-CAMERA/right | -X-Z INTO-SCREEN/right |
| corridor | ProjectionRoomDoor | projection_room | FromCorridor | +X AT-CAMERA/right | -X-Z INTO-SCREEN/right |
| corridor | VacantOfficeDoor | vacant_office | FromCorridor | +X AT-CAMERA/right | -X-Z INTO-SCREEN/right |
| front_yard | ToGym | gym | FromFrontYard | +Z AT-CAMERA/left | -Z INTO-SCREEN/right |
| front_yard | ToNorthGrove | north_grove | FromFrontYard | -Z INTO-SCREEN/right | +Z AT-CAMERA/left |
| gym | ToFrontYard | front_yard | FromGym | +Z AT-CAMERA/left | -Z INTO-SCREEN/right |
| north_grove | ToFrontYard | front_yard | FromGrove | -Z INTO-SCREEN/right | +Z AT-CAMERA/left |
| north_grove | ToPlayground | playground | FromGrove | -X INTO-SCREEN/left | +Z AT-CAMERA/left |
| plan_room | BackToCorridor | corridor | FromPlanRoom | +X+Z AT-CAMERA/left | -X INTO-SCREEN/left |
| playground | ToNorthGrove | north_grove | FromPlayground | -Z INTO-SCREEN/right | +X AT-CAMERA/right |
| port | BackToContainerYard | container_yard | FromPort | -X INTO-SCREEN/left | +X AT-CAMERA/right |
| projection_room | BackToCorridor | corridor | FromProjectionRoom | +X+Z AT-CAMERA/left | -X INTO-SCREEN/left |
| residential | BackToStreet | street | FromResidential | -X INTO-SCREEN/left | +Z AT-CAMERA/left |
| street | ToResidential | residential | FromStreet | -Z INTO-SCREEN/right | +X AT-CAMERA/right |
| vacant_office | BackToCorridor | corridor | FromVacantOffice | +X+Z AT-CAMERA/left | -X INTO-SCREEN/left |

A flip is not a mistake in either room: in both, the heading points *into* the
room and away from the door. It is the two rooms' world frames that disagree
about which way "through the door" points.

Two further doors keep the facing but move the character to the other side of
the screen - the rooms are rotated relative to each other rather than mirrored:
`corridor/BlockNorthToYard -> front_yard/FromBlockNorth` and
`front_yard/BlockNorthInside -> corridor/FromBlockNorth`. `tools/arrival_direction_audit.gd`
counts these separately from the flips, so the two numbers can be told apart.

## 3. The entry walk, and why the view drifts after the fade-in

Sixteen of the 53 arrivals carry `metadata/entry_walk`: a distance the player
walks straight ahead along the arrival heading after the fade-in and before the
transition beat lets go (`LocationFlow._walk_off_entry()`). The camera follows
the player frame by frame, so this is the one moment after a doorway where the
picture visibly slides.

It is doing what it was written for (`docs/ARCHITECTURE.md` §5h): the way back
sits at the player's feet until they have walked past it. Checked for all
sixteen, the return exit is behind the player once the walk ends - the
shortest case is `front_yard/FromCorridor`, whose 3.0 m walk goes down the three
porch steps and 0.8 m past the last one, leaving the way back (the
`BackInside` door) 2.8 m behind.

**None of them turns round, and none of them stops at the door.** The walk
follows the arrival heading, which is the heading into the room, so it cannot
go back the way the player came.

**One of them is too tight.** The walk is a straight line, and
`StagedActorMotion.walk_down_to()` refuses the whole walk if the player's
capsule would touch anything on it - a line that grazes a wall is not a short
walk, it is no walk at all. `tools/entry_walk_clearance.py` measures the room
each of the sixteen has, against the capsule the game actually uses
(radius 0.35 m, `PhysicsBody3D.safe_margin` 0.08 m):

| Location | Marker | Walk (m) | Clearance (m) | Nearest body |
|---|---|---|---|---|
| alley | FromPlayground | 2.0 | 2.657 | GatePostWest |
| corridor | FromBlockNorth | 0.6 | - | nothing in the way |
| corridor | FromNorthGrove | 0.6 | - | nothing in the way |
| front_yard | FromCorridor | 3.0 | 2.800 | PorchRailNorthGap |
| front_yard | FromStreet | 2.4 | 2.903 | GatePierSouth |
| front_yard | FromGrove | 2.4 | 1.487 | FlowerbedVaultRail |
| front_yard | FromBlockNorth | 1.8 | 3.638 | DeadTree1Trunk |
| front_yard | FromGym | 2.0 | 7.181 | Gym |
| gym | FromFrontYard | 2.8 | 1.280 | GymDoorWest |
| north_grove | FromFrontYard | 1.6 | 0.660 | GroveRailPostCorner |
| north_grove | FromPlayground | 2.6 | 0.926 | GroveTree14Trunk |
| north_grove | FromCorridor | 1.0 | 0.696 | GroveTree10Trunk |
| playground | FromAlley | 2.0 | 4.000 | AlleyThreshold |
| playground | FromCorridor | 1.6 | 5.440 | FramePost_0 |
| playground | FromGrove | 2.6 | 1.703 | SchoolPlinth |
| street | FromResidential | 5.8 | 0.781 | ShopBlock |

All sixteen have more than half a metre of room; round 41's
`corridor/FromBlockNorth` - the north door's new ground-floor vestibule - has the
flight's foot 1.28 m past the walk's end and nothing else on the line at all. The
remaining one,
`front_yard/FromBlockNorth`, has **0.354 m**: the line passes the corner of the
school's plinth that closely, which is inside the capsule's 0.35 m radius and
inside the 0.43 m the engine tests with. The walk would very likely be
refused, and the code's own answer to a refused walk is to skip it - so the
player arrives in the yard north of the school and stands at the spawn
marker instead of walking the 2.6 m. The way back is still behind them, so
nothing is broken; the step the walk exists for is simply missing, and the
player is left a little closer to the wall than the walk wanted.

Whether the engine refuses that one line is a question only the engine can
answer, and it is worth an owner look at the door: either nudge the marker's
walk to 2.2 m, or move it off the plinth's diagonal. The tool exits 0 today,
because 0.354 m is not an intersection; it fails only when a walk actually
runs into something.

## 4. Root cause of the flips

Each location scene is authored in its own world frame, and the camera never
re-orients to compensate. A door between two scenes therefore has two
independent "into the room" directions, and the pair is only continuous when
the two frames agree about which side of the wall the other room is on.

`restroom_02` and `restroom_03` are the provable case, because their geometry
is written down:

| | |
|---|---|
| `docs/MAP_PLAN.md` | "Ordinary restrooms at the **east ends** of 02 and 03" - the hall is west of them. |
| `tools/school_annex_layout.py` | `WASH_02 = Threshold(..., (29, 0, -27.75), yaw=-90, ...)`; the header says "Faces point into the hall", so the door faces **west** (-X). |
| `tools/build_school_rooms.py` | `walls(b, (WASH_WIDTH, WASH_DEPTH), role, WASH_DOOR_Z, door_on_east=True)` - the restroom's own corridor door is on its **east** wall, with `add_route(..., (2.73,0,WASH_DOOR_Z), (3.64,.80,WASH_DOOR_Z), 90)`, so the arrival heading is **west**. |

The room scene is the mirror of the building. The player walks **east** into the
door in the corridor (which reads as *towards the camera*) and arrives facing
**west** (which reads as *away from the camera*). The room is internally
consistent - the arrival faces away from its own `BackToCorridor` exit, as the
contract requires - but the two frames disagree by 180 degrees.

`docs/adr/0004-art-direction.md` Decision 1 makes this legal: "a route need not
form a consistent, physically plausible floor plan", "corridors, stairs, rooms
and thresholds may connect in spatially contradictory ways". The cost of that
freedom is legibility at the moment of the threshold.

## 5. What the project's own contracts do and do not pin

| Contract | Says | Says nothing about |
|---|---|---|
| `docs/ARCHITECTURE.md` §5h | Every arrival declares a heading; the entry walk puts the way back behind the player. | The heading relative to the camera. |
| `tests/entry_facing_test.gd` | Every non-milestone connection lands on a spawn that declares a heading; ten former inheritors are walked for real. | The screen direction of that heading. |
| `tests/corridor_art_test.gd` | Eight doorway headings, asserted as **world** vectors (`Vector3.RIGHT`, `Vector3.BACK`, ...). | The screen direction of those vectors. |
| `docs/adr/0004-art-direction.md` Decision 2 | The camera's projection, distance, offset and framing "remain open until that comparison is reviewed". | - |

Nothing in the repository is broken by the flips. The gap is that the contract
is written in world axes, the camera reads world axes, and no document says
which of the two the player is meant to feel.

## 6. The defect this change fixes

`LocationFlow` had a rule - "a shot belongs to the room it was taken in" - and
one place that enforced it: `_stand_player_up()`, which called
`camera_rig.release_frame(0.0)` and cleared the focus layers. But
`_stand_player_up()` only runs when the transition posed a `departure`, and in
the shipped game **only one transition does**: the classroom's curtain fall
(`scenes/locations/classroom/classroom_anomalies.gd`). Every ordinary doorway -
all 53 connections - left the rig's framing alone.

So on a doorway, a shot still gliding out (`CameraShot.release_seconds`, 0.8 s
by default) kept pulling the **new** room's camera towards a point in the
**old** one: `CameraRig.snap()` blends the look centre towards the layer's
last point, and that point is a world position in the room the player just
left. The same applied to `ExitWatch`'s framed point.

The fix moves that reset out of the departure path and onto every location
change (`scripts/world/location_flow.gd`, `_reset_camera_framing()`), which is
what the rule already said. `tests/camera_transition_framing_test.gd` drives a
real doorway with the rig in that state and checks the new room starts on the
default framing.

## 6b. What this change adds: the roll, and a glide that lets go

Two more defects of the same family - state that belongs to one moment and was allowed to
outlive it - were found while measuring section 6, and are fixed here. Both are measured
on the real `main.tscn` by `tests/camera_continuity_test.gd`; both failed before the fix.

**The roll survived an ordinary doorway.** `PlayerController.set_camera_roll()` is what the
wake beat and the staged falls roll the view with. The only place that unwound it was
`LocationFlow._stand_player_up()`, which runs only when a transition poses a `departure` -
one exit in the shipped game, the classroom's curtain fall. The fifty other doorways carried
the old room's roll into the new one: measured with the rig rolled 6.0 degrees, a doorway to
the corridor arrived with `get_roll() == 6.0` and a drawn camera basis rolled 3.94 degrees.
Nothing in the new room asked for either, and the offset is in world axes, so the tilt reads
as the camera having moved or turned on arrival. Only a beat that rolls the view and ends by
changing the room shows it, which is why it did not show up in routine walking.

**A superseded glide never released its caller.** `CameraRig._glide_frame()` killed the
previous tween before starting the next one. A killed `Tween` emits no `finished`, so the
coroutine awaiting the old `frame_point()` / `release_frame()` stayed suspended for the rest
of the session. `ExitWatch`, the staged falls and any beat that frames a point await that
call; a beat that never resumes never runs `end_beat()`, so the player's control stays locked
and nothing else can start. Measured: after a second glide took the framing, the first
call's awaiter had still not run six seconds later.

Both are fixed inside the rig rather than at each caller: the room change goes through one
`CameraRig.clear_framing()` (framed point, focus layers, roll), the roll has one owner
(`set_roll()` and the room change take it back from a settle tween that is still gliding),
and a glide that is superseded keeps running to its own end so its caller is released, it
just stops writing the framing.

## 7. Options for the owner

ADR 0004 leaves the camera open. The flips are the part of it that is now
measured, and these are the ways to answer them.

**A. Accept the flips as dreamlike geography.** No change. The cost: at 16 of
the 53 doors the character visibly turns around on screen, and a fifth of all
arrivals show the player's face while the rest show their back, for reasons
that are invisible to the player.

**B. Align the two frames per door.** Mirror the room's door side so the
arrival continues the walk. This is an art change - in `restroom_02` the basins
move from the west wall to the east - and it is the only option that keeps
"face into the room" *and* "keep the screen direction", because for a mirrored
pair the two requirements are exact opposites.

**C. Let the camera read the room.** Give each location a camera yaw, so
"into the room" always reads the same way on screen and the camera turns with
the room rather than against it. This is the only option that answers all 16
doors at once without touching any art, but it is a camera-design change: the
rig, the occluder fader's rays and the shot resources would all have to know
the room's yaw, and it trades the world's fixed axes for per-room ones.

**D. Change the heading instead of the room.** Not available: flipping a
mirrored marker's heading would point the arrival at the door the player just
came through, which is exactly what the entry walk exists to prevent.

The recommendation is **A or C**: B is a lot of art work for 16 doors and
undermines the room layouts, and D is not available. If the owner prefers A,
§2's table is the list to keep, because it is what a future edit to a marker
would have to be checked against.

## 8. Method

The numbers come from reading the scenes, not from playing them:

* every `LocationExit` instance in every location scene, with its
  `destination_scene`, `destination_spawn` and `destination_id`;
* every `Marker3D` under a scene's `SpawnPoints`, with its
  `rotation_degrees`, `metadata/entry_facing` and `metadata/entry_walk`;
* the arrival heading as the marker's world `-Z`, which is what
  `PlayerController.teleport()` reads and what `LocationHost._place_player()`
  applies;
* the screen direction as the heading's dot product with the shipped camera's
  view axis `(-0.707, 0, -0.707)` and screen-right axis `(0.707, 0, -0.707)`;
* the room each entry walk has, measured against the player's own collision
  capsule by `tools/entry_walk_clearance.py`, which also checks the table in
  section 3 against the scenes.

The rotation arithmetic is checked against the eight doorway headings that
`tests/corridor_art_test.gd` already pins as world vectors; all eight agree.

`tools/arrival_direction_audit.gd` re-derives the table with the engine, so the
numbers can be reproduced against the real scenes rather than read out of the
text files. It goes one step further and checks **this document against the
engine**: every row of Appendix A, every row of the flip table above, and the
three lateral differences are compared with what the engine just measured, and
the check fails if any of them has drifted. It runs in CI
(`godot-ci.yml`, `arrival_direction`), so the tables below cannot quietly go
out of date.

## Appendix A - every shipped connection

`AT-CAMERA` means the arrival faces the camera (the player sees the
character's face); `INTO-SCREEN` means the arrival faces away from it (the
player sees their back). `left` and `right` are the screen's own axes.

| From | Exit | To | Spawn | Heading (world) | Screen | Side | Entry walk (m) |
|---|---|---|---|---|---|---|---|
| alley | ToPlayground | playground | FromAlley | -Z | INTO-SCREEN | right | 2.0 |
| alley | BackToCourtyard | residential | FromAlley | +Z | AT-CAMERA | left | 0.0 |
| archive | BackToCorridor | corridor | FromArchive | +Z | AT-CAMERA | left | 0.0 |
| classroom | ClassroomDoor | corridor | FromClassroom | +X | AT-CAMERA | right | 0.0 |
| computer_room | BackToCorridor | corridor | FromComputerRoom | +Z | AT-CAMERA | left | 0.0 |
| container_yard | BackToPlayground | playground | FromContainerYard | +Z | AT-CAMERA | left | 0.0 |
| container_yard | ToPort | port | FromContainerYard | +X | AT-CAMERA | right | 0.0 |
| corridor | ArchiveDoor | archive | FromCorridor | -X-Z | INTO-SCREEN | right | 0.0 |
| corridor | BackToClassroom | classroom | FromCorridor | -X | INTO-SCREEN | left | 0.0 |
| corridor | ComputerRoomDoor | computer_room | FromCorridor | -X-Z | INTO-SCREEN | right | 0.0 |
| corridor | EntranceToStreet | front_yard | FromCorridor | +X | AT-CAMERA | right | 3.0 |
| corridor | BlockNorthToYard | front_yard | FromBlockNorth | +Z | AT-CAMERA | left | 1.8 |
| corridor | HiddenGroveDoor | north_grove | FromCorridor | -Z | INTO-SCREEN | right | 1.0 |
| corridor | LaboratoryDoor | laboratory | FromCorridor | -Z | INTO-SCREEN | right | 0.0 |
| corridor | PlanRoomDoor | plan_room | FromCorridor | -X-Z | INTO-SCREEN | right | 0.0 |
| corridor | YardDoor | playground | FromCorridor | -X | INTO-SCREEN | left | 1.6 |
| corridor | PrincipalOfficeDoor | principal_office | FromCorridor | -X-Z | INTO-SCREEN | right | 0.0 |
| corridor | ProjectionRoomDoor | projection_room | FromCorridor | -X-Z | INTO-SCREEN | right | 0.0 |
| corridor | RestroomDoor | restroom | FromCorridor | -X | INTO-SCREEN | left | 0.0 |
| corridor | Restroom02Door | restroom_02 | FromCorridor | +X | AT-CAMERA | right | 0.0 |
| corridor | Restroom03Door | restroom_03 | FromCorridor | +X | AT-CAMERA | right | 0.0 |
| corridor | OfficeDoor | staff_office | FromCorridor | +X-Z | INTO-SCREEN | right | 0.0 |
| corridor | VacantOfficeDoor | vacant_office | FromCorridor | -X-Z | INTO-SCREEN | right | 0.0 |
| front_yard | BackInside | corridor | FromTeachingEntrance | -X | INTO-SCREEN | left | 0.0 |
| front_yard | BlockNorthInside | corridor | FromBlockNorth | -Z | INTO-SCREEN | right | 0.6 |
| front_yard | ToGym | gym | FromFrontYard | -Z | INTO-SCREEN | right | 2.8 |
| front_yard | ToNorthGrove | north_grove | FromFrontYard | +Z | AT-CAMERA | left | 1.6 |
| front_yard | ToStreet | street | FromCorridor | +X | AT-CAMERA | right | 0.0 |
| gym | ToFrontYard | front_yard | FromGym | -Z | INTO-SCREEN | right | 2.0 |
| laboratory | BackToCorridor | corridor | FromLaboratory | +Z | AT-CAMERA | left | 0.0 |
| north_grove | ToCorridor | corridor | FromNorthGrove | +Z | AT-CAMERA | left | 0.6 |
| north_grove | ToFrontYard | front_yard | FromGrove | +Z | AT-CAMERA | left | 2.4 |
| north_grove | ToPlayground | playground | FromGrove | +Z | AT-CAMERA | left | 2.6 |
| plan_room | BackToCorridor | corridor | FromPlanRoom | -X | INTO-SCREEN | left | 0.0 |
| playground | BackToAlley | alley | FromPlayground | +Z | AT-CAMERA | left | 2.0 |
| playground | ToContainerYard | container_yard | FromPlayground | -Z | INTO-SCREEN | right | 0.0 |
| playground | BackToCorridor | corridor | FromSchoolyard | +X | AT-CAMERA | right | 0.0 |
| playground | ToNorthGrove | north_grove | FromPlayground | +X | AT-CAMERA | right | 2.6 |
| playground | SiteGate | site_interior | FromPorch | -X | INTO-SCREEN | left | 0.0 |
| playground | SiteClimb | site_interior | FromPorch | -X | INTO-SCREEN | left | 0.0 |
| port | BackToContainerYard | container_yard | FromPort | +X | AT-CAMERA | right | 0.0 |
| principal_office | BackToCorridor | corridor | FromPrincipalOffice | +Z | AT-CAMERA | left | 0.0 |
| projection_room | BackToCorridor | corridor | FromProjectionRoom | -X | INTO-SCREEN | left | 0.0 |
| residential | AlleyEnd | alley | FromCourtyard | -Z | INTO-SCREEN | right | 0.0 |
| residential | BackToStreet | street | FromResidential | +Z | AT-CAMERA | left | 5.8 |
| restroom | BackToCorridor | corridor | FromRestroom | +X | AT-CAMERA | right | 0.0 |
| restroom_02 | BackToCorridor | corridor | FromRestroom02 | -X | INTO-SCREEN | left | 0.0 |
| restroom_03 | BackToCorridor | corridor | FromRestroom03 | -X | INTO-SCREEN | left | 0.0 |
| site_interior | PorchDoor | playground | FromSite | +X | AT-CAMERA | right | 0.0 |
| staff_office | BackToCorridor | corridor | FromStaffOffice | +Z | AT-CAMERA | left | 0.0 |
| street | BackToSchool | front_yard | FromStreet | -X | INTO-SCREEN | left | 2.4 |
| street | ToResidential | residential | FromStreet | +X | AT-CAMERA | right | 0.0 |
| vacant_office | BackToCorridor | corridor | FromVacantOffice | -X | INTO-SCREEN | left | 0.0 |
