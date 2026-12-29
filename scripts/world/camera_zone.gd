class_name CameraZone
extends Node3D
## Local camera offset override for spaces the default SE framing cannot see into
## cleanly (for example, the lower flight of the north switchback stairwell).
##
## `CameraRig` queries the `camera_zone` group each physics tick and blends
## cylindrically between the default framing and the highest-priority zone
## containing the followed target. Movement keys stay aligned with the active
## framing because `CameraRig._default_basis()` reads the effective offset.

## Local box dimensions (metres) centred on this node.
@export var box_size: Vector3 = Vector3(2.8, 2.7, 7.2)
## Desired `CameraRig` offset (world axes, metres) while the target is inside.
@export var camera_offset: Vector3 = Vector3(-1.8, 3.8, -3.2)
## Optional local field of view (degrees) while inside; <= 0 inherits `CameraRig.fov`.
@export_range(0.0, 90.0, 0.5) var fov_override: float = 0.0
## Seconds for the critically damped glide into and out of this zone.
@export_range(0.1, 3.0, 0.05) var transition_seconds: float = 0.65
## Higher values win when two zones overlap.
@export var priority: int = 0


func _ready() -> void:
	add_to_group(&"camera_zone")


func effective_fov(default_fov: float) -> float:
	return fov_override if fov_override > 0.0 else default_fov


func contains_point(world_point: Vector3) -> bool:
	var local := to_local(world_point)
	var half := box_size * 0.5
	return (
		absf(local.x) <= half.x
		and absf(local.y) <= half.y
		and absf(local.z) <= half.z
	)
