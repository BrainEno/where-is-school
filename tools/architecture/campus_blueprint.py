"""Authoritative multi-floor architectural blueprint for Where Is School.

Design philosophy (Disco Elysium architectural discipline):
- Recessed, hidden, or eccentric spaces (such as the Projection Room behind the
  01 laboratory screen or the cantilevered East Annex Vacant Office) are welcome.
- Physically contradictory, self-overlapping, or unenclosed geometry is strictly
  forbidden: every room on Floors 01, 02, and 03 occupies a dedicated, non-overlapping
  world footprint (0.00 m^2 room-to-room and room-to-corridor overlap), every portal
  matches its interior wall orientation, and exterior boundaries terminate cleanly
  at real openings.
"""

from __future__ import annotations

from .blueprint_schema import (
    AuditFinding,
    AuditReport,
    CampusBlueprint,
    CorridorSegment,
    DoorwaySpec,
    ExteriorConnectionSpec,
    FloorSpec,
    RoomFootprintSpec,
    StairRunSpec,
)
from .geometry import Rect2D, project_room_footprint, rect_overlap_area

SCHEMA_VERSION = "1.0.0"

# Canonical storey elevations (metres)
GROUND_Y = -3.4
LOWER_Y = 0.0
UPPER_Y = 3.6
STOREY_HEIGHT = 3.1

# Canonical east gable alignment for Floor 02 & Floor 03 (vertical wet-wall stack)
LOWER_EAST_END = 34.0
UPPER_EAST_END = 34.0

# Floor 01 stable yard horizontal shift (clears the full 6.54 m RestroomExterior)
STABLE_YARD_SHIFT_X = -6.8

# Canonical classroom bay definitions: (center, width, room_number, depth, door_bias)
LOWER_WEST_BAYS = (
    (-1.55, 10.0, "101", 5.6, 0.0),
    (-15.25, 9.5, "102", 5.2, -0.22),
)
LOWER_WEST_ARM_BAYS = (
    (-11.0, 9.0, "103", 5.4, 0.18),
)
LOWER_NORTH_BAYS = (
    (7.10, 9.0, "104", 5.8, -0.31),
    (27.95, 9.5, "105", 6.3, 0.0),
)
UPPER_WEST_BAYS = (
    (-12.20, 9.0, "201", 6.6, 0.0),
    (-23.50, 9.5, "202", 5.1, 0.22),
    (-35.25, 9.5, "203", 6.1, -0.18),
)
UPPER_NORTH_BAYS = (
    (-5.00, 8.5, "204", 5.6, 0.22),
    (14.60, 10.0, "205", 7.2, -0.45),
)

# Canonical room interior dimensions (width_local_x, depth_local_z)
ROOM_INTERIOR_DIMS: dict[str, tuple[float, float]] = {
    "restroom": (8.24, 6.32),
    "laboratory": (15.38, 14.10),
    "projection_room": (4.54, 5.38),
    "archive": (8.80, 6.90),
    "plan_room": (8.80, 6.90),
    "computer_room": (10.10, 7.20),
    "vacant_office": (8.80, 6.90),
    "restroom_02": (8.24, 6.32),
    "principal_office": (9.20, 6.90),
    "staff_office": (8.70, 6.20),
    "restroom_03": (8.24, 6.32),
}

# Canonical Floor 03 Staff Office X
STAFF_OFFICE_X = 25.20

# Canonical Floor 01 RestroomExterior shell (matches true 6.54 m interior depth)
RESTROOM_EXTERIOR_X = (-33.40, -26.92)
RESTROOM_EXTERIOR_Z = (8.25, 14.66)

# Canonical Floor 02 VacantOffice structural exterior enclosure (cantilevered east annex on piers)
VACANT_EXTERIOR_X = (2.12, 9.22)
VACANT_EXTERIOR_Z = (-23.19, -14.17)


def _bay_rect_west(wall_x: float, center_z: float, width: float, depth: float) -> Rect2D:
    return Rect2D(wall_x - depth, center_z - width * 0.5, wall_x, center_z + width * 0.5)


def _bay_rect_north(wall_z: float, center_x: float, width: float, depth: float) -> Rect2D:
    return Rect2D(center_x - width * 0.5, wall_z - depth, center_x + width * 0.5, wall_z)


def build_campus_blueprint() -> CampusBlueprint:
    """Construct the complete verified campus spatial blueprint."""
    floor_01 = FloorSpec(
        floor_id="01",
        label_zh="一层 / 地下回廊",
        label_en="Ground Floor (01)",
        elevation_y=GROUND_Y,
        ceiling_height=STOREY_HEIGHT,
        corridors=(
            CorridorSegment("01_gallery", "01", GROUND_Y, Rect2D(-26.8, 10.55, -9.1, 14.55), "gallery"),
            CorridorSegment("01_recess", "01", GROUND_Y, Rect2D(-26.8, 5.65, -23.2, 10.55), "recess"),
            CorridorSegment("01_east_wing", "01", GROUND_Y, Rect2D(-11.85, 6.55, -2.20, 10.55), "wing"),
            CorridorSegment("01_main", "01", GROUND_Y, Rect2D(-2.20, -30.0, 2.20, 14.55), "gallery"),
            CorridorSegment("01_north_west_arm", "01", GROUND_Y, Rect2D(-16.0, -30.0, -2.20, -25.5), "wing"),
            CorridorSegment("01_north_east_arm", "01", GROUND_Y, Rect2D(2.20, -30.0, 22.0, -25.5), "wing"),
        ),
        rooms=(
            RoomFootprintSpec(
                room_id="restroom",
                label_zh="一层厕所",
                label_en="Ground Restroom",
                floor="01",
                kind="playable_room",
                elevation_y=GROUND_Y,
                height=3.3,
                footprint=project_room_footprint((-26.8, GROUND_Y, 12.56), 90, *ROOM_INTERIOR_DIMS["restroom"]),
                doorway=DoorwaySpec(
                    "to_restroom", "01", (-26.8, GROUND_Y, 12.56), 90, "west",
                    "restroom", "FromCorridor", "FromRestroom", gated=False, interior_wall="east",
                ),
                notes="Full 6.54m masonry exterior shell matches interior depth; 0.41m clear of StableYard.",
            ),
            RoomFootprintSpec(
                room_id="stable_yard",
                label_zh="西侧马棚院落",
                label_en="West Stable Yard",
                floor="01",
                kind="exterior_yard",
                elevation_y=GROUND_Y,
                height=6.0,
                footprint=Rect2D(-47.0, 4.60, -33.75, 14.68),
                notes="Shifted west (X=-6.8) to eliminate 15.2 m^2 overlap with Ground Restroom and Laboratory.",
            ),
            RoomFootprintSpec(
                room_id="laboratory",
                label_zh="旧实验室",
                label_en="Old Laboratory",
                floor="01",
                kind="playable_room",
                elevation_y=GROUND_Y,
                height=STOREY_HEIGHT,
                footprint=project_room_footprint((-25.0, GROUND_Y, 5.65), 0, *ROOM_INTERIOR_DIMS["laboratory"]),
                doorway=DoorwaySpec(
                    "to_laboratory", "01", (-25.0, GROUND_Y, 5.65), 0, "north",
                    "laboratory", "FromCorridor", "FromLaboratory", gated=False, interior_wall="south",
                ),
                notes="North of 01_Recess; completely clear of StableYard, Projection Room, and Archive.",
            ),
            RoomFootprintSpec(
                room_id="projection_room",
                label_zh="投影准备室",
                label_en="Projection Room",
                floor="01",
                kind="playable_room",
                elevation_y=GROUND_Y,
                height=STOREY_HEIGHT,
                footprint=project_room_footprint((-23.2, GROUND_Y, 8.05), -90, *ROOM_INTERIOR_DIMS["projection_room"]),
                doorway=DoorwaySpec(
                    "to_projection_room", "01", (-23.2, GROUND_Y, 8.05), -90, "east",
                    "projection_room", "FromCorridor", "FromProjectionRoom", gated=True, interior_wall="west",
                ),
                notes="Hidden niche behind 01_Recess screen; sized to 4.54x5.38m with 0.00 m^2 overlap.",
            ),
            RoomFootprintSpec(
                room_id="archive",
                label_zh="档案室",
                label_en="Archive",
                floor="01",
                kind="playable_room",
                elevation_y=GROUND_Y,
                height=STOREY_HEIGHT,
                footprint=project_room_footprint((-10.50, GROUND_Y, 6.55), 0, *ROOM_INTERIOR_DIMS["archive"]),
                doorway=DoorwaySpec(
                    "to_archive", "01", (-10.50, GROUND_Y, 6.55), 0, "north",
                    "archive", "FromCorridor", "FromArchive", gated=True, interior_wall="south",
                ),
                notes="Full 8.8x6.9m masonry bay north of 01_EastWing; clear of Laboratory, Projection Room, and Plan Room.",
            ),
            RoomFootprintSpec(
                room_id="plan_room",
                label_zh="图纸室",
                label_en="Plan Room",
                floor="01",
                kind="playable_room",
                elevation_y=GROUND_Y,
                height=STOREY_HEIGHT,
                footprint=project_room_footprint((2.20, GROUND_Y, 8.55), -90, *ROOM_INTERIOR_DIMS["plan_room"]),
                doorway=DoorwaySpec(
                    "to_plan_room", "01", (2.20, GROUND_Y, 8.55), -90, "east",
                    "plan_room", "FromCorridor", "FromPlanRoom", gated=True, interior_wall="west",
                ),
                notes="Full 8.8x6.9m bay east of 01_main (X=2.20), opening East off unified 1F stem; 0.00 m^2 overlap.",
            ),
        ),
    )

    floor_02_rooms: list[RoomFootprintSpec] = []
    for idx, (cz, w, num, d, _bias) in enumerate(LOWER_WEST_BAYS, 1):
        floor_02_rooms.append(
            RoomFootprintSpec(
                room_id=f"lower_west_{idx}_{num}",
                label_zh=f"教室 {num}",
                label_en=f"Classroom {num}",
                floor="02",
                kind="classroom_bay",
                elevation_y=LOWER_Y,
                height=STOREY_HEIGHT,
                footprint=_bay_rect_west(-2.2, cz, w, d),
            )
        )
    for idx, (cx, w, num, d, _bias) in enumerate(LOWER_WEST_ARM_BAYS, 3):
        floor_02_rooms.append(
            RoomFootprintSpec(
                room_id=f"lower_west_{idx}_{num}",
                label_zh=f"教室 {num}",
                label_en=f"Classroom {num}",
                floor="02",
                kind="classroom_bay",
                elevation_y=LOWER_Y,
                height=STOREY_HEIGHT,
                footprint=_bay_rect_north(-30.0, cx, w, d),
            )
        )
    for idx, (cx, w, num, d, _bias) in enumerate(LOWER_NORTH_BAYS, 1):
        floor_02_rooms.append(
            RoomFootprintSpec(
                room_id=f"lower_north_{idx}_{num}",
                label_zh=f"教室 {num}",
                label_en=f"Classroom {num}",
                floor="02",
                kind="classroom_bay",
                elevation_y=LOWER_Y,
                height=STOREY_HEIGHT,
                footprint=_bay_rect_north(-30.0, cx, w, d),
            )
        )
    floor_02_rooms.extend(
        (
            RoomFootprintSpec(
                room_id="computer_room",
                label_zh="计算机教室",
                label_en="Computer Lab",
                floor="02",
                kind="playable_room",
                elevation_y=LOWER_Y,
                height=STOREY_HEIGHT,
                footprint=project_room_footprint((17.37, LOWER_Y, -30.0), 0, *ROOM_INTERIOR_DIMS["computer_room"]),
                doorway=DoorwaySpec(
                    "to_computer_room", "02", (17.37, LOWER_Y, -30.0), 0, "north",
                    "computer_room", "FromCorridor", "FromComputerRoom", gated=True, interior_wall="south",
                ),
                notes="Dedicated central north bay between 104 and 105; 0.00 m^2 overlap.",
            ),
            RoomFootprintSpec(
                room_id="vacant_office",
                label_zh="空办公室",
                label_en="Staff Workroom",
                floor="02",
                kind="playable_room",
                elevation_y=LOWER_Y,
                height=STOREY_HEIGHT,
                footprint=project_room_footprint((2.1, LOWER_Y, -18.68), -90, *ROOM_INTERIOR_DIMS["vacant_office"]),
                doorway=DoorwaySpec(
                    "to_vacant_office", "02", (2.1, LOWER_Y, -18.68), -90, "east",
                    "vacant_office", "FromCorridor", "FromVacantOffice", gated=True, interior_wall="west",
                    enclosed=True,
                ),
                notes="Enclosed by cantilevered East Annex masonry box on concrete piers down to GROUND_Y.",
            ),
            RoomFootprintSpec(
                room_id="restroom_02",
                label_zh="二层厕所",
                label_en="Second-Floor Restroom",
                floor="02",
                kind="playable_room",
                elevation_y=LOWER_Y,
                height=STOREY_HEIGHT,
                footprint=project_room_footprint((LOWER_EAST_END, LOWER_Y, -27.75), -90, *ROOM_INTERIOR_DIMS["restroom_02"]),
                doorway=DoorwaySpec(
                    "to_restroom_02", "02", (LOWER_EAST_END, LOWER_Y, -27.75), -90, "east",
                    "restroom_02", "FromCorridor", "FromRestroom02", gated=False, interior_wall="west",
                ),
                notes="East gable at X=34.0 stacked directly beneath restroom_03; interior door on west wall.",
            ),
        )
    )

    floor_02 = FloorSpec(
        floor_id="02",
        label_zh="二层教学走廊",
        label_en="Second Floor (02)",
        elevation_y=LOWER_Y,
        ceiling_height=STOREY_HEIGHT,
        corridors=(
            CorridorSegment("02_main", "02", LOWER_Y, Rect2D(-2.2, -30.0, 2.1, 7.0), "gallery"),
            CorridorSegment("02_turn", "02", LOWER_Y, Rect2D(2.1, -30.0, LOWER_EAST_END, -25.5), "gallery"),
            CorridorSegment("02_west_turn", "02", LOWER_Y, Rect2D(-20.0, -30.0, -2.2, -25.5), "gallery"),
        ),
        rooms=tuple(floor_02_rooms),
    )

    floor_03_rooms: list[RoomFootprintSpec] = []
    for idx, (cz, w, num, d, _bias) in enumerate(UPPER_WEST_BAYS, 1):
        floor_03_rooms.append(
            RoomFootprintSpec(
                room_id=f"upper_west_{idx}_{num}",
                label_zh=f"教室 {num}",
                label_en=f"Classroom {num}",
                floor="03",
                kind="classroom_bay",
                elevation_y=UPPER_Y,
                height=STOREY_HEIGHT,
                footprint=_bay_rect_west(-14.25, cz, w, d),
            )
        )
    for idx, (cx, w, num, d, _bias) in enumerate(UPPER_NORTH_BAYS, 1):
        floor_03_rooms.append(
            RoomFootprintSpec(
                room_id=f"upper_north_{idx}_{num}",
                label_zh=f"教室 {num}",
                label_en=f"Classroom {num}",
                floor="03",
                kind="classroom_bay",
                elevation_y=UPPER_Y,
                height=STOREY_HEIGHT,
                footprint=_bay_rect_north(-45.0, cx, w, d),
            )
        )
    floor_03_rooms.extend(
        (
            RoomFootprintSpec(
                room_id="principal_office",
                label_zh="校长室",
                label_en="Principal's Office",
                floor="03",
                kind="playable_room",
                elevation_y=UPPER_Y,
                height=STOREY_HEIGHT,
                footprint=project_room_footprint((4.20, UPPER_Y, -45.0), 0, *ROOM_INTERIOR_DIMS["principal_office"]),
                doorway=DoorwaySpec(
                    "to_principal_office", "03", (4.20, UPPER_Y, -45.0), 0, "north",
                    "principal_office", "FromCorridor", "FromPrincipalOffice", gated=True, interior_wall="south",
                ),
                notes="Dedicated bay between 204 and 205 along the 03 north wall; 0.00 m^2 overlap.",
            ),
            RoomFootprintSpec(
                room_id="staff_office",
                label_zh="教师办公室",
                label_en="Staff Office",
                floor="03",
                kind="playable_room",
                elevation_y=UPPER_Y,
                height=STOREY_HEIGHT,
                footprint=project_room_footprint((STAFF_OFFICE_X, UPPER_Y, -45.0), 0, *ROOM_INTERIOR_DIMS["staff_office"]),
                doorway=DoorwaySpec(
                    "to_staff_office", "03", (STAFF_OFFICE_X, UPPER_Y, -45.0), 0, "north",
                    "staff_office", "FromCorridor", "FromStaffOffice", gated=False, interior_wall="south",
                ),
                notes="Dedicated east-north bay clear of both 205 and Restroom03.",
            ),
            RoomFootprintSpec(
                room_id="restroom_03",
                label_zh="三层厕所",
                label_en="Third-Floor Restroom",
                floor="03",
                kind="playable_room",
                elevation_y=UPPER_Y,
                height=STOREY_HEIGHT,
                footprint=project_room_footprint((UPPER_EAST_END, UPPER_Y, -42.75), -90, *ROOM_INTERIOR_DIMS["restroom_03"]),
                doorway=DoorwaySpec(
                    "to_restroom_03", "03", (UPPER_EAST_END, UPPER_Y, -42.75), -90, "east",
                    "restroom_03", "FromCorridor", "FromRestroom03", gated=False, interior_wall="west",
                ),
                notes="Aligned vertically above restroom_02 at X=34.0; interior door on west wall.",
            ),
        )
    )

    floor_03 = FloorSpec(
        floor_id="03",
        label_zh="三层考场走廊",
        label_en="Third Floor (03)",
        elevation_y=UPPER_Y,
        ceiling_height=STOREY_HEIGHT,
        corridors=(
            CorridorSegment("03_main", "03", UPPER_Y, Rect2D(-14.25, -45.0, -9.75, -6.5), "gallery"),
            CorridorSegment("03_turn", "03", UPPER_Y, Rect2D(-9.75, -45.0, UPPER_EAST_END, -40.5), "gallery"),
        ),
        rooms=tuple(floor_03_rooms),
    )

    stairs = (
        StairRunSpec("west_flight", "02", "03", LOWER_Y, UPPER_Y, Rect2D(-9.75, -10.25, -2.20, -6.65), "west"),
        StairRunSpec("north_stair_upper", "02", "01", LOWER_Y, GROUND_Y + 1.7, Rect2D(-2.06, -33.80, -0.18, -30.00), "north"),
        StairRunSpec("north_stair_lower", "02", "01", GROUND_Y + 1.7, GROUND_Y, Rect2D(0.18, -33.80, 2.06, -30.00), "south"),
        StairRunSpec("rear_stair_down", "02", "01", LOWER_Y, GROUND_Y, Rect2D(-9.10, 10.55, -2.20, 14.55), "west"),
        StairRunSpec("rear_stair_up", "02", "03", LOWER_Y, UPPER_Y, Rect2D(-14.25, -0.65, -9.05, 6.95), "north"),
    )

    exterior_connections = (
        ExteriorConnectionSpec(
            "corridor_to_front_yard_east",
            "corridor", "EntranceToStreet", "front_yard", "FromCorridor",
            "east", "west", True,
            "East glass door on 1F GroundMain opens east onto the front dirt yard.",
        ),
        ExteriorConnectionSpec(
            "corridor_to_playground_west",
            "corridor", "YardDoor", "playground", "FromCorridor",
            "west", "east", True,
            "West red fire door on 1F GroundMain opens west onto the basketball court.",
        ),
        ExteriorConnectionSpec(
            "corridor_to_front_yard_north",
            "corridor", "BlockNorthToYard", "front_yard", "FromBlockNorth",
            "south", "north", True,
            "North door on the south wall of the 1F east T-arm opens south onto the front yard plaza.",
        ),
        ExteriorConnectionSpec(
            "corridor_to_north_grove",
            "corridor", "HiddenGroveDoor", "north_grove", "FromCorridor",
            "north", "south", True,
            "Hidden iron door on the north wall of the 1F east T-arm opens north into the north grove.",
        ),
        ExteriorConnectionSpec(
            "front_yard_to_gym_se",
            "front_yard", "ToGym", "gym", "FromFrontYard",
            "south", "north", True,
            "Gym stands in the front yard SE corner with doors facing north into the plaza.",
        ),
        ExteriorConnectionSpec(
            "front_yard_to_north_grove",
            "front_yard", "ToNorthGrove", "north_grove", "FromFrontYard",
            "north", "south", True,
            "GroveLane east of the north T-arm connects cleanly to the mirrored-L north grove.",
        ),
        ExteriorConnectionSpec(
            "playground_to_container_yard",
            "playground", "ToContainerYard", "container_yard", "FromPlayground",
            "north", "north", True,
            "Chain-link fence gap opens cleanly north behind the relocated container.",
        ),
        ExteriorConnectionSpec(
            "playground_to_north_grove",
            "playground", "ToNorthGrove", "north_grove", "FromPlayground",
            "north_east", "east", True,
            "NE corner of the court transitions cleanly into the west end of the north grove.",
        ),
    )

    return CampusBlueprint(
        schema_version=SCHEMA_VERSION,
        floors=(floor_01, floor_02, floor_03),
        stairs=stairs,
        exterior_connections=exterior_connections,
    )


def validate_blueprint(blueprint: CampusBlueprint, tolerance: float = 1e-3) -> AuditReport:
    """Verify zero room-to-room, room-to-corridor, and enclosure/orientation errors."""
    report = AuditReport()

    for floor in blueprint.floors:
        rooms = floor.rooms
        # 1. Pairwise room-to-room overlap check on the same storey
        for i in range(len(rooms)):
            for j in range(i + 1, len(rooms)):
                a, b = rooms[i], rooms[j]
                area = rect_overlap_area(a.footprint, b.footprint, tolerance=tolerance)
                if area > 0.0:
                    report.findings.append(
                        AuditFinding(
                            severity="ERROR",
                            category="room_overlap",
                            floor=floor.floor_id,
                            subject_a=a.room_id,
                            subject_b=b.room_id,
                            overlap_area_m2=area,
                            message=(
                                f"Floor {floor.floor_id}: {a.room_id} overlaps {b.room_id} "
                                f"by {area:.2f} m^2"
                            ),
                        )
                    )

        # 2. Room-to-corridor overlap check on the same storey
        for room in rooms:
            for corr in floor.corridors:
                area = rect_overlap_area(room.footprint, corr.footprint, tolerance=tolerance)
                if area > 0.0:
                    report.findings.append(
                        AuditFinding(
                            severity="ERROR",
                            category="corridor_overlap",
                            floor=floor.floor_id,
                            subject_a=room.room_id,
                            subject_b=corr.segment_id,
                            overlap_area_m2=area,
                            message=(
                                f"Floor {floor.floor_id}: {room.room_id} intrudes into corridor "
                                f"{corr.segment_id} by {area:.2f} m^2"
                            ),
                        )
                    )

        # 3. Doorway enclosure & inward/interior wall orientation check
        expected_interior_wall = {
            "north": "south",
            "south": "north",
            "east": "west",
            "west": "east",
        }
        for room in rooms:
            door = room.doorway
            if door is None:
                continue
            if not door.enclosed:
                report.findings.append(
                    AuditFinding(
                        severity="ERROR",
                        category="unenclosed_doorway",
                        floor=floor.floor_id,
                        subject_a=room.room_id,
                        subject_b=door.door_id,
                        overlap_area_m2=0.0,
                        message=f"Floor {floor.floor_id}: {door.door_id} opens into unenclosed air",
                    )
                )
            want_wall = expected_interior_wall.get(door.inward_cardinal)
            if want_wall and door.interior_wall != want_wall:
                report.findings.append(
                    AuditFinding(
                        severity="ERROR",
                        category="orientation_reversal",
                        floor=floor.floor_id,
                        subject_a=room.room_id,
                        subject_b=door.door_id,
                        overlap_area_m2=0.0,
                        message=(
                            f"Floor {floor.floor_id}: {room.room_id} enters {door.inward_cardinal} "
                            f"so interior door must sit on {want_wall} wall, got {door.interior_wall}"
                        ),
                    )
                )

    return report
