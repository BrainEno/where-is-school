"""Pure-Python 2D/3D architectural geometry primitives and overlap solvers.

Used by both the campus spatial blueprint validator and the static scene
overlap checker (`tools/check_spatial_overlap.py`) so every spatial claim is
verified with identical math.
"""

from __future__ import annotations

from dataclasses import dataclass
import math
import re
from typing import Iterable, Sequence

Vec3 = tuple[float, float, float]
Mat3 = tuple[tuple[float, float, float], tuple[float, float, float], tuple[float, float, float]]


@dataclass(frozen=True)
class Rect2D:
    """Axis-aligned rectangle in world XZ coordinates."""

    x_min: float
    z_min: float
    x_max: float
    z_max: float

    def __post_init__(self) -> None:
        if self.x_min > self.x_max:
            raise ValueError(f"Invalid Rect2D x bounds: {self.x_min} > {self.x_max}")
        if self.z_min > self.z_max:
            raise ValueError(f"Invalid Rect2D z bounds: {self.z_min} > {self.z_max}")

    @property
    def width(self) -> float:
        return self.x_max - self.x_min

    @property
    def depth(self) -> float:
        return self.z_max - self.z_min

    @property
    def area(self) -> float:
        return self.width * self.depth

    @property
    def center(self) -> tuple[float, float]:
        return ((self.x_min + self.x_max) * 0.5, (self.z_min + self.z_max) * 0.5)

    def expanded(self, margin: float) -> "Rect2D":
        return Rect2D(
            self.x_min - margin,
            self.z_min - margin,
            self.x_max + margin,
            self.z_max + margin,
        )

    def contains_point(self, x: float, z: float, eps: float = 1e-6) -> bool:
        return (self.x_min - eps <= x <= self.x_max + eps) and (self.z_min - eps <= z <= self.z_max + eps)

    def to_dict(self) -> dict[str, float]:
        return {
            "x_min": round(self.x_min, 4),
            "z_min": round(self.z_min, 4),
            "x_max": round(self.x_max, 4),
            "z_max": round(self.z_max, 4),
        }


@dataclass(frozen=True)
class AABB3:
    """Axis-aligned 3D bounding box in world coordinates."""

    x_min: float
    y_min: float
    z_min: float
    x_max: float
    y_max: float
    z_max: float

    @property
    def size(self) -> Vec3:
        return (self.x_max - self.x_min, self.y_max - self.y_min, self.z_max - self.z_min)

    @property
    def volume(self) -> float:
        sx, sy, sz = self.size
        return max(0.0, sx) * max(0.0, sy) * max(0.0, sz)

    @property
    def footprint(self) -> Rect2D:
        return Rect2D(self.x_min, self.z_min, self.x_max, self.z_max)

    def intersection_extents(self, other: "AABB3") -> Vec3:
        return (
            min(self.x_max, other.x_max) - max(self.x_min, other.x_min),
            min(self.y_max, other.y_max) - max(self.y_min, other.y_min),
            min(self.z_max, other.z_max) - max(self.z_min, other.z_min),
        )

    def overlap_volume(self, other: "AABB3") -> float:
        ix, iy, iz = self.intersection_extents(other)
        if ix <= 0.0 or iy <= 0.0 or iz <= 0.0:
            return 0.0
        return ix * iy * iz


@dataclass(frozen=True)
class Transform3D:
    """Right-handed 3D affine transform matching Godot's Transform3D convention."""

    basis: Mat3
    origin: Vec3


IDENTITY_TRANSFORM = Transform3D(
    basis=((1.0, 0.0, 0.0), (0.0, 1.0, 0.0), (0.0, 0.0, 1.0)),
    origin=(0.0, 0.0, 0.0),
)


def euler_to_basis(rx_deg: float, ry_deg: float, rz_deg: float) -> Mat3:
    """Convert Godot YXZ Euler angles (degrees) to a 3x3 rotation matrix."""
    rx, ry, rz = math.radians(rx_deg), math.radians(ry_deg), math.radians(rz_deg)
    cy, sy = math.cos(ry), math.sin(ry)
    cx, sx = math.cos(rx), math.sin(rx)
    cz, sz = math.cos(rz), math.sin(rz)
    return (
        (cy * cz + sy * sx * sz, -cy * sz + sy * sx * cz, sy * cx),
        (cx * sz, cx * cz, -sx),
        (-sy * cz + cy * sx * sz, sy * sz + cy * sx * cz, cy * cx),
    )


def rotate_vec3(basis: Sequence[Sequence[float]], vec: Vec3) -> Vec3:
    return (
        basis[0][0] * vec[0] + basis[0][1] * vec[1] + basis[0][2] * vec[2],
        basis[1][0] * vec[0] + basis[1][1] * vec[1] + basis[1][2] * vec[2],
        basis[2][0] * vec[0] + basis[2][1] * vec[1] + basis[2][2] * vec[2],
    )


def compose_transform(parent: Transform3D, local: Transform3D) -> Transform3D:
    basis = tuple(
        tuple(
            sum(parent.basis[row][k] * local.basis[k][col] for k in range(3))
            for col in range(3)
        )
        for row in range(3)
    )
    moved = rotate_vec3(parent.basis, local.origin)
    origin = (
        parent.origin[0] + moved[0],
        parent.origin[1] + moved[1],
        parent.origin[2] + moved[2],
    )
    return Transform3D(basis=basis, origin=origin)  # type: ignore[arg-type]


def parse_transform3d(text: str) -> Transform3D | None:
    """Parse a Godot `Transform3D(xx, xy, xz, yx, yy, yz, zx, zy, zz, ox, oy, oz)` literal.

    Godot serialises Transform3D in column-major basis order:
    basis.x = (c0, c1, c2), basis.y = (c3, c4, c5), basis.z = (c6, c7, c8), origin = (c9, c10, c11).
    """
    match = re.search(r"Transform3D\(([^)]+)\)", text)
    if not match:
        return None
    parts = [part.strip() for part in match.group(1).split(",")]
    if len(parts) != 12:
        return None
    vals = [float(p) for p in parts]
    basis: Mat3 = (
        (vals[0], vals[3], vals[6]),
        (vals[1], vals[4], vals[7]),
        (vals[2], vals[5], vals[8]),
    )
    origin: Vec3 = (vals[9], vals[10], vals[11])
    return Transform3D(basis=basis, origin=origin)


def rect_intersection(a: Rect2D, b: Rect2D) -> Rect2D | None:
    x0 = max(a.x_min, b.x_min)
    z0 = max(a.z_min, b.z_min)
    x1 = min(a.x_max, b.x_max)
    z1 = min(a.z_max, b.z_max)
    if x1 <= x0 or z1 <= z0:
        return None
    return Rect2D(x0, z0, x1, z1)


def rect_overlap_area(a: Rect2D, b: Rect2D, tolerance: float = 1e-4) -> float:
    inter = rect_intersection(a, b)
    if inter is None:
        return 0.0
    if inter.width <= tolerance or inter.depth <= tolerance:
        return 0.0
    return inter.area


def project_room_footprint(
    door_pos: Vec3,
    door_yaw_deg: float,
    width: float,
    depth: float,
    wall_thickness: float = 0.22,
    door_offset_x: float = 0.0,
) -> Rect2D:
    """Project an interior room's world XZ footprint behind its corridor portal.

    Convention (matching `school_annex_layout.py` and `build_school_rooms.py`):
    - Door local `+Z` faces OUT into the corridor.
    - Entering the room moves along door local `-Z` (inward normal).
    - `width` is the room span along door local X; `depth` is the span into `-Z`.
    - `door_offset_x` shifts the room center relative to the doorway along door local X.
    """
    full_w = width + wall_thickness
    full_d = depth + wall_thickness
    local_corners = (
        (door_offset_x - full_w * 0.5, 0.0, 0.0),
        (door_offset_x + full_w * 0.5, 0.0, 0.0),
        (door_offset_x - full_w * 0.5, 0.0, -full_d),
        (door_offset_x + full_w * 0.5, 0.0, -full_d),
    )
    basis = euler_to_basis(0.0, door_yaw_deg, 0.0)
    xs: list[float] = []
    zs: list[float] = []
    for corner in local_corners:
        rot = rotate_vec3(basis, corner)
        xs.append(door_pos[0] + rot[0])
        zs.append(door_pos[2] + rot[2])
    return Rect2D(min(xs), min(zs), max(xs), max(zs))


def bounding_rect(rects: Iterable[Rect2D]) -> Rect2D:
    items = list(rects)
    if not items:
        return Rect2D(0.0, 0.0, 0.0, 0.0)
    return Rect2D(
        min(r.x_min for r in items),
        min(r.z_min for r in items),
        max(r.x_max for r in items),
        max(r.z_max for r in items),
    )
