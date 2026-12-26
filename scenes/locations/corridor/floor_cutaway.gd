extends Node
## Moves upper-storey geometry to an unrendered visual layer (`CUTAWAY_LAYER`) while the
## player is on the 1F corridor, preventing overhead 2F/3F slabs and props from ghosting
## over the view or stealing clicks. Keeping `visible` untouched preserves
## `Interactable.get_outline_meshes()` across immediate teleports/swaps, and leaving
## `Area3D.monitorable` untouched avoids breaking stationary proximity overlaps.
## `InteractionVisibility.is_drawn_at_screen_ray` ignores targets whose meshes are all
## moved off `camera.cull_mask`. Restores everything with hysteresis on climb or exit.

## Visual layer 19 (bit 18). Visual layer 20 (`1 << 19`) is `OutlineOverlay.MASK_LAYER`.
const CUTAWAY_LAYER := 1 << 18

@export var hide_below_y: float = -2.75
@export var show_above_y: float = -2.35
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

var _cutaway_active: bool = false
var _cutaway_meshes: Array[VisualInstance3D] = []
var _upper_roots: Array[Node] = []
var _cutaway_camera: Camera3D = null


func _ready() -> void:
	add_to_group(&"floor_cutaway")
	_sync_cutaway()
	_sync_cutaway.call_deferred()


func is_cutaway_active() -> bool:
	return _cutaway_active


func sync_cutaway() -> void:
	_sync_cutaway()


func _physics_process(_delta: float) -> void:
	_sync_cutaway()


func _exit_tree() -> void:
	if _cutaway_active:
		_set_cutaway(false)
	else:
		_disconnect_node_added()
		if is_instance_valid(_cutaway_camera):
			_cutaway_camera.cull_mask |= CUTAWAY_LAYER
			_cutaway_camera = null


func _sync_cutaway() -> void:
	var target := _watched()
	if target == null:
		return
	var y := target.global_position.y
	if not _cutaway_active and y < hide_below_y:
		_set_cutaway(true)
	elif _cutaway_active and y > show_above_y:
		_set_cutaway(false)
	elif _cutaway_active:
		_ensure_camera_masked()


func _watched() -> Node3D:
	var camera := get_viewport().get_camera_3d() if is_inside_tree() else null
	var node: Node = camera
	while node != null:
		if node is CameraRig:
			return (node as CameraRig).get_target()
		node = node.get_parent()
	return null


func _ensure_camera_masked() -> void:
	var camera := get_viewport().get_camera_3d() if is_inside_tree() else null
	if camera == null:
		return
	if _cutaway_camera != camera:
		if is_instance_valid(_cutaway_camera):
			_cutaway_camera.cull_mask |= CUTAWAY_LAYER
		_cutaway_camera = camera
	if (camera.cull_mask & CUTAWAY_LAYER) != 0:
		camera.cull_mask &= ~CUTAWAY_LAYER


func _set_cutaway(active: bool) -> void:
	_cutaway_active = active
	if active:
		_ensure_camera_masked()
		_upper_roots.clear()
		for path: NodePath in upper_node_paths:
			var root_node := get_node_or_null(path)
			if root_node != null:
				_upper_roots.append(root_node)
				_hide_visuals_recursive(root_node)
		_connect_node_added()
	else:
		_disconnect_node_added()
		_upper_roots.clear()
		for mesh: VisualInstance3D in _cutaway_meshes:
			if is_instance_valid(mesh):
				mesh.layers = (mesh.layers & ~CUTAWAY_LAYER) | 1
		_cutaway_meshes.clear()
		if is_instance_valid(_cutaway_camera):
			_cutaway_camera.cull_mask |= CUTAWAY_LAYER
			_cutaway_camera = null
		if is_inside_tree():
			var camera := get_viewport().get_camera_3d()
			if camera != null:
				camera.cull_mask |= CUTAWAY_LAYER


func _connect_node_added() -> void:
	if not is_inside_tree():
		return
	var tree := get_tree()
	if not tree.node_added.is_connected(_on_node_added):
		tree.node_added.connect(_on_node_added)


func _disconnect_node_added() -> void:
	if not is_inside_tree():
		return
	var tree := get_tree()
	if tree.node_added.is_connected(_on_node_added):
		tree.node_added.disconnect(_on_node_added)


func _on_node_added(node: Node) -> void:
	if not _cutaway_active or not (node is VisualInstance3D):
		return
	for root_node: Node in _upper_roots:
		if is_instance_valid(root_node) and (node == root_node or root_node.is_ancestor_of(node)):
			_hide_visuals_recursive(node)
			break


func _hide_visuals_recursive(node: Node) -> void:
	var visual := node as VisualInstance3D
	if visual != null and (visual.layers & 1) != 0:
		visual.layers = (visual.layers & ~1) | CUTAWAY_LAYER
		_cutaway_meshes.append(visual)
	for child in node.get_children():
		_hide_visuals_recursive(child)
