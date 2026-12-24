extends Node
## Hides upper-storey geometry and disables upper-storey interactable areas while the
## player is on the 1F corridor, preventing overhead 2F/3F slabs and props from ghosting
## over the view or stealing clicks. Restores everything automatically with hysteresis
## when climbing back toward 2F.

@export var hide_below_y: float = -2.75
@export var show_above_y: float = -2.35
@export var upper_interactable_y: float = -1.0
@export var upper_node_paths: Array[NodePath] = [
	^"../TeachingBlock/LowerFloor",
	^"../TeachingBlock/UpperFloor",
	^"../GateEnd",
	^"../BenchSeat",
	^"../BenchLegA",
	^"../BenchLegB",
	^"../SpeakerBox",
	^"../CorridorNoticeboard",
	^"../CorridorExtinguisher",
	^"../CorridorTrolley",
]
@export var interactables_root_path: NodePath = ^"../Interactables"

var _cutaway_active: bool = false
var _saved_monitorable: Dictionary = {}


func is_cutaway_active() -> bool:
	return _cutaway_active


func _physics_process(_delta: float) -> void:
	var target := _watched()
	if target == null:
		return
	var y := target.global_position.y
	if not _cutaway_active and y < hide_below_y:
		_set_cutaway(true)
	elif _cutaway_active and y > show_above_y:
		_set_cutaway(false)


func _watched() -> Node3D:
	var camera := get_viewport().get_camera_3d()
	var node: Node = camera
	while node != null:
		if node is CameraRig:
			return (node as CameraRig).get_target()
		node = node.get_parent()
	return null


func _set_cutaway(active: bool) -> void:
	_cutaway_active = active
	for path: NodePath in upper_node_paths:
		var node := get_node_or_null(path) as Node3D
		if node != null:
			node.visible = not active
	if active:
		for floor_path: NodePath in [^"../TeachingBlock/LowerFloor", ^"../TeachingBlock/UpperFloor"]:
			var floor_root := get_node_or_null(floor_path)
			if floor_root == null:
				continue
			for found in floor_root.find_children("*", "Area3D", true, false):
				var area := found as Area3D
				if area != null:
					_disable_area(area)
		var interactables := get_node_or_null(interactables_root_path)
		if interactables != null:
			for child in interactables.get_children():
				var area := child as Area3D
				if area != null and area.global_position.y > upper_interactable_y:
					_disable_area(area)
	else:
		for area in _saved_monitorable.keys():
			if is_instance_valid(area):
				(area as Area3D).monitorable = bool(_saved_monitorable[area])
		_saved_monitorable.clear()


func _disable_area(area: Area3D) -> void:
	if not _saved_monitorable.has(area):
		_saved_monitorable[area] = area.monitorable
	area.monitorable = false
