"""Typed architectural schema for the Where Is School campus spatial blueprint."""

from __future__ import annotations

from dataclasses import dataclass, field
from typing import Any

from .geometry import Rect2D, Vec3


@dataclass(frozen=True)
class DoorwaySpec:
    """A physical doorway connecting a corridor or exterior threshold to a room."""

    door_id: str
    floor: str
    position: Vec3
    yaw_deg: int
    inward_cardinal: str
    destination_id: str
    destination_spawn: str
    return_spawn: str
    gated: bool = False
    interior_wall: str = "south"
    enclosed: bool = True

    def to_dict(self) -> dict[str, Any]:
        return {
            "door_id": self.door_id,
            "floor": self.floor,
            "position": [round(v, 4) for v in self.position],
            "yaw_deg": self.yaw_deg,
            "inward_cardinal": self.inward_cardinal,
            "destination_id": self.destination_id,
            "destination_spawn": self.destination_spawn,
            "return_spawn": self.return_spawn,
            "gated": self.gated,
            "interior_wall": self.interior_wall,
            "enclosed": self.enclosed,
        }


@dataclass(frozen=True)
class RoomFootprintSpec:
    """A physical room or architectural bay projected into campus world coordinates."""

    room_id: str
    label_zh: str
    label_en: str
    floor: str
    kind: str  # "playable_room" | "classroom_bay" | "exterior_yard" | "structural_enclosure"
    elevation_y: float
    height: float
    footprint: Rect2D
    doorway: DoorwaySpec | None = None
    notes: str = ""

    def to_dict(self) -> dict[str, Any]:
        data: dict[str, Any] = {
            "room_id": self.room_id,
            "label_zh": self.label_zh,
            "label_en": self.label_en,
            "floor": self.floor,
            "kind": self.kind,
            "elevation_y": round(self.elevation_y, 4),
            "height": round(self.height, 4),
            "footprint": self.footprint.to_dict(),
            "area_m2": round(self.footprint.area, 2),
        }
        if self.doorway is not None:
            data["doorway"] = self.doorway.to_dict()
        if self.notes:
            data["notes"] = self.notes
        return data


@dataclass(frozen=True)
class CorridorSegment:
    """A walkable gallery, recess, wing, or landing slab on a storey."""

    segment_id: str
    floor: str
    elevation_y: float
    footprint: Rect2D
    kind: str = "gallery"

    def to_dict(self) -> dict[str, Any]:
        return {
            "segment_id": self.segment_id,
            "floor": self.floor,
            "elevation_y": round(self.elevation_y, 4),
            "footprint": self.footprint.to_dict(),
            "kind": self.kind,
        }


@dataclass(frozen=True)
class StairRunSpec:
    """A vertical circulation flight linking two storeys."""

    stair_id: str
    from_floor: str
    to_floor: str
    from_y: float
    to_y: float
    footprint: Rect2D
    direction: str

    def to_dict(self) -> dict[str, Any]:
        return {
            "stair_id": self.stair_id,
            "from_floor": self.from_floor,
            "to_floor": self.to_floor,
            "from_y": round(self.from_y, 4),
            "to_y": round(self.to_y, 4),
            "footprint": self.footprint.to_dict(),
            "direction": self.direction,
        }


@dataclass(frozen=True)
class FloorSpec:
    """One architectural storey of the teaching block."""

    floor_id: str
    label_zh: str
    label_en: str
    elevation_y: float
    ceiling_height: float
    corridors: tuple[CorridorSegment, ...]
    rooms: tuple[RoomFootprintSpec, ...]

    def to_dict(self) -> dict[str, Any]:
        return {
            "floor_id": self.floor_id,
            "label_zh": self.label_zh,
            "label_en": self.label_en,
            "elevation_y": round(self.elevation_y, 4),
            "ceiling_height": round(self.ceiling_height, 4),
            "corridors": [c.to_dict() for c in self.corridors],
            "rooms": [r.to_dict() for r in self.rooms],
        }


@dataclass(frozen=True)
class ExteriorConnectionSpec:
    """A campus exterior transition with verified directional and facade alignment."""

    connection_id: str
    source_location: str
    source_exit: str
    target_location: str
    target_spawn: str
    walk_direction: str
    arrival_facing: str
    boundary_clearance_ok: bool
    notes: str = ""

    def to_dict(self) -> dict[str, Any]:
        return {
            "connection_id": self.connection_id,
            "source_location": self.source_location,
            "source_exit": self.source_exit,
            "target_location": self.target_location,
            "target_spawn": self.target_spawn,
            "walk_direction": self.walk_direction,
            "arrival_facing": self.arrival_facing,
            "boundary_clearance_ok": self.boundary_clearance_ok,
            "notes": self.notes,
        }


@dataclass(frozen=True)
class AuditFinding:
    """One spatial integrity check result."""

    severity: str  # "ERROR" | "WARN" | "INFO"
    category: str
    floor: str
    subject_a: str
    subject_b: str
    overlap_area_m2: float
    message: str

    def to_dict(self) -> dict[str, Any]:
        return {
            "severity": self.severity,
            "category": self.category,
            "floor": self.floor,
            "subject_a": self.subject_a,
            "subject_b": self.subject_b,
            "overlap_area_m2": round(self.overlap_area_m2, 4),
            "message": self.message,
        }


@dataclass
class AuditReport:
    """Summary of all spatial validation checks across the campus blueprint."""

    findings: list[AuditFinding] = field(default_factory=list)

    @property
    def errors(self) -> list[AuditFinding]:
        return [f for f in self.findings if f.severity == "ERROR"]

    @property
    def warnings(self) -> list[AuditFinding]:
        return [f for f in self.findings if f.severity == "WARN"]

    @property
    def passed(self) -> bool:
        return len(self.errors) == 0

    def to_dict(self) -> dict[str, Any]:
        return {
            "passed": self.passed,
            "error_count": len(self.errors),
            "warning_count": len(self.warnings),
            "findings": [f.to_dict() for f in self.findings],
        }


@dataclass(frozen=True)
class CampusBlueprint:
    """Complete architectural spatial blueprint for the entire school campus."""

    schema_version: str
    floors: tuple[FloorSpec, ...]
    stairs: tuple[StairRunSpec, ...]
    exterior_connections: tuple[ExteriorConnectionSpec, ...]

    def floor_by_id(self, floor_id: str) -> FloorSpec | None:
        for fl in self.floors:
            if fl.floor_id == floor_id:
                return fl
        return None

    def all_rooms(self) -> list[RoomFootprintSpec]:
        out: list[RoomFootprintSpec] = []
        for fl in self.floors:
            out.extend(fl.rooms)
        return out

    def to_dict(self) -> dict[str, Any]:
        return {
            "schema_version": self.schema_version,
            "floors": [fl.to_dict() for fl in self.floors],
            "stairs": [st.to_dict() for st in self.stairs],
            "exterior_connections": [ec.to_dict() for ec in self.exterior_connections],
        }
