"""Spatial architecture blueprint, geometry verification, and scene-builder package.

This package serves as the single source of truth for the school's multi-floor
spatial layout, room footprints, stair clearances, exterior campus transitions,
and non-overlapping geometry contracts across `corridor`, `teaching_block`,
`dream_annex`, and outdoor campus locations.
"""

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
from .geometry import (
    AABB3,
    Rect2D,
    Transform3D,
    compose_transform,
    euler_to_basis,
    parse_transform3d,
    project_room_footprint,
    rect_intersection,
    rect_overlap_area,
    rotate_vec3,
)

__all__ = [
    "AABB3",
    "AuditFinding",
    "AuditReport",
    "CampusBlueprint",
    "CorridorSegment",
    "DoorwaySpec",
    "ExteriorConnectionSpec",
    "FloorSpec",
    "Rect2D",
    "RoomFootprintSpec",
    "StairRunSpec",
    "Transform3D",
    "compose_transform",
    "euler_to_basis",
    "parse_transform3d",
    "project_room_footprint",
    "rect_intersection",
    "rect_overlap_area",
    "rotate_vec3",
]
