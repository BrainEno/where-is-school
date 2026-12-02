extends SceneTree
## The camera's view of the player, in every location (issue #471).
##
## The follow camera sits above and beside the player. A wall that stands between the
## two hides the protagonist, and the only thing that gets the wall out of the way is
## `CameraOccluderFader`, which fades the `camera_occluder` group the wall belongs to.
## A wall that blocks the view but is not in that group never fades: the player walks
## behind a wall that stays opaque. This test finds those walls.
##
##   godot --headless --path . --script res://tests/camera_occluder_audit_test.gd
##
## Three things are checked, in every shipped location:
##
## 1. **Nothing hides the player.** From every standing spot on the navigation mesh,
##    the ray from the follow camera to the player's head (1.6 m) must not meet a drawn
##    surface that will not fade. The ray to the chest (0.9 m) is measured too, and
##    reported: a surface that only reaches the chest hides the legs, not the player.
## 2. **The collider and the drawn wall are the same thing.** A surface that hangs
##    under a `camera_occluder` body is only faded when the fader's own ray also meets
##    that body's collider. A drawn wall whose body has no collider on the sight line,
##    or no group at all, stands there for good.
## 3. **The material can be faded.** On Compatibility and Mobile the fader fades a
##    piece by copying its material; a `ShaderMaterial` (or no material at all) cannot
##    be copied, and the piece stays opaque there. That is a silent failure unless it
##    is said out loud, so the pieces that cannot be copied are named here.
##
## The surfaces that stay solid are listed in `STAYS_SOLID`, with the reason: a door
## leaf, a ramp, a tree trunk or a lamp is not a wall, and the player is meant to walk
## behind it.

const Harness = preload("res://tests/test_harness.gd")

## The follow camera (`scripts/world/camera_rig.gd`): the rig sits on the player.
const CAMERA_OFFSET := Vector3(3.4, 6.4, 3.4)
## The player's head, and the chest below it.
const HEAD_HEIGHT := 1.6
const CHEST_HEIGHT := 0.9
## How far apart the standing spots are on the navigation mesh.
const STAND_GRID_STEP := 1.0
## How wide a surface has to be, across the sight line, before it can hide the player.
const MIN_SHADOW := 0.5

## Every shipped location, by scene.
const LOCATIONS := {
	"classroom": "res://scenes/locations/classroom/classroom.tscn",
	"corridor": "res://scenes/locations/corridor/corridor.tscn",
	"teaching_block": "res://scenes/locations/corridor/teaching_block.tscn",
	"dream_annex": "res://scenes/locations/corridor/dream_annex.tscn",
	"playground": "res://scenes/locations/playground/playground.tscn",
	"front_yard": "res://scenes/locations/front_yard/front_yard.tscn",
	"north_grove": "res://scenes/locations/north_grove/north_grove.tscn",
	"street": "res://scenes/locations/street/street.tscn",
	"residential": "res://scenes/locations/residential/residential.tscn",
	"container_yard": "res://scenes/locations/container_yard/container_yard.tscn",
	"site_interior": "res://scenes/locations/site_interior/site_interior.tscn",
	"port": "res://scenes/locations/port/port.tscn",
	"alley": "res://scenes/locations/alley/alley.tscn",
	"laboratory": "res://scenes/locations/laboratory/laboratory.tscn",
	"archive": "res://scenes/locations/archive/archive.tscn",
	"restroom": "res://scenes/locations/restroom/restroom.tscn",
	"restroom_02": "res://scenes/locations/restroom_02/restroom_02.tscn",
	"restroom_03": "res://scenes/locations/restroom_03/restroom_03.tscn",
	"staff_office": "res://scenes/locations/staff_office/staff_office.tscn",
	"computer_room": "res://scenes/locations/computer_room/computer_room.tscn",
	"projection_room": "res://scenes/locations/projection_room/projection_room.tscn",
	"vacant_office": "res://scenes/locations/vacant_office/vacant_office.tscn",
	"plan_room": "res://scenes/locations/plan_room/plan_room.tscn",
	"gym": "res://scenes/locations/gym/gym.tscn",
}

## The surfaces that stay solid, and why (issue #471). Everything else that stands
## between the camera and the player has to fade, or the player is lost behind it.
const STAYS_SOLID := {
	"archive": [
		"Registry/InspectionDesk", "MapCase0", "MapCase1", "MapCase2", "MapCase3",
		"Registry/UniformStand",
	],
	"front_yard": [
		"EquipmentRoomDoor", "ChangingRoomDoor", "EquipmentRoomLintel", "ChangingRoomLintel",
		"DeadTree0Trunk", "DeadTree1Trunk", "DeadTree2Trunk", "DeadTree3Trunk",
		"DeadTree4Trunk", "DeadTree5Trunk", "DeadTree6Trunk", "GroveHintTreeTrunk",
	],
	"laboratory": ["MixerDrum", "CabinetSideLeft"],
	"north_grove": [
		"GroveTree0Trunk", "GroveTree1Trunk", "GroveTree2Trunk", "GroveTree3Trunk",
		"GroveTree4Trunk", "GroveTree5Trunk", "GroveTree6Trunk", "GroveTree7Trunk",
		"GroveTree8Trunk", "GroveTree9Trunk", "GroveTree10Trunk", "GroveTree11Trunk",
		"GroveTree12Trunk", "GroveTree13Trunk", "GroveTree14Trunk",
	],
	"plan_room": ["PlanFile0", "PlanFile1", "PlanFile2"],
	"playground": ["TreeTrunk"],
	"residential": ["StreetDoorGlow", "AlleyBeyondLight"],
	"site_interior": ["Door"],
	"street": [
		"ShopShutter", "ShopAwning", "ShopSign", "ContainerDoorL", "ContainerDoorR",
		"TyreStack1", "TyreStack2", "BinsA", "BinsB", "NoticePole",
	],
}

var _failures: Array[String] = []
var _notes: Array[String] = []
## One short entry per location, for the run's annotation.
var _summaries: Array[String] = []
var _checks := 0


func _initialize() -> void:
	Harness.arm_watchdog(self, 1800.0, "camera_occluder_audit_test.gd")
	call_deferred("_run")


func _run() -> void:
	Harness.ensure_state_autoloads(self)
	for id: String in LOCATIONS:
		await _check_location(id, LOCATIONS[id])
	for note in _notes:
		print("  ", note)
	# One line with every location's numbers: a CI step keeps only a handful of
	# annotations, and these are the numbers the audit exists to produce.
	print("::notice camera occluder audit: %s" % " | ".join(_summaries))
	print("camera occluder audit: %d checks" % _checks)
	Harness.finish(
		self,
		_failures,
		"every wall between the camera and the player fades, and every faded wall can be faded."
	)


func _check_location(id: String, scene_path: String) -> void:
	var packed := load(scene_path) as PackedScene
	if packed == null:
		_failures.append("%s: the scene could not be loaded." % id)
		return
	var location := packed.instantiate() as Node3D
	root.add_child(location)
	await process_frame
	await process_frame

	var pieces := _pieces(location)
	_check_materials(id, pieces)
	var nav := location.get_node_or_null(^"Navigation") as LocationNavigation
	if nav == null:
		_failures.append("%s has no navigation region." % id)
	else:
		if not await _wait_for_bake(nav):
			_failures.append("%s: the navigation never baked (%s)." % [id, nav.get_bake_error()])
		else:
			await _check_sight_lines(id, location, nav, pieces)

	root.remove_child(location)
	location.free()
	for _frame in 4:
		await physics_frame


## One drawn surface: its local box, the transform that brings the world into it, and
## the `camera_occluder` body it hangs under (null when it hangs under none).
class Surface extends RefCounted:
	var path: String = ""
	var box: AABB = AABB()
	var to_local: Transform3D = Transform3D()
	var world_size: Vector3 = Vector3.ZERO
	var root: Node = null
	var colliders: Array[AABB] = []
	var fadeable: bool = true


func _pieces(location: Node) -> Array[Surface]:
	var found: Array[Surface] = []
	for node in _descendants(location):
		var mesh := node as MeshInstance3D
		if mesh == null or mesh.mesh == null:
			continue
		if not mesh.is_visible_in_tree():
			continue
		var surface := Surface.new()
		surface.path = str(location.get_path_to(mesh))
		surface.box = mesh.get_aabb()
		surface.to_local = mesh.global_transform.affine_inverse()
		surface.world_size = _world_size(mesh)
		surface.root = _occluder_root(mesh)
		if surface.root != null:
			surface.colliders = _collider_boxes(surface.root)
		surface.fadeable = _can_fade(mesh)
		found.append(surface)
	return found


## The size of the piece in the world, for the width test.
func _world_size(mesh: MeshInstance3D) -> Vector3:
	var box := mesh.get_aabb()
	var basis := mesh.global_transform.basis
	var scaled := Vector3(
		absf(basis.x.x) * box.size.x + absf(basis.y.x) * box.size.y + absf(basis.z.x) * box.size.z,
		absf(basis.x.y) * box.size.x + absf(basis.y.y) * box.size.y + absf(basis.z.y) * box.size.z,
		absf(basis.x.z) * box.size.x + absf(basis.y.z) * box.size.y + absf(basis.z.z) * box.size.z
	)
	return scaled


## The world boxes of the colliders under an occluder body: the fader's ray meets one
## of them, and then the whole body fades.
func _collider_boxes(root: Node) -> Array[AABB]:
	var boxes: Array[AABB] = []
	for child in _descendants(root):
		var shape := child as CollisionShape3D
		if shape == null or not (shape.shape is BoxShape3D):
			continue
		var half := (shape.shape as BoxShape3D).size * 0.5
		var xform := shape.global_transform
		var low := Vector3(INF, INF, INF)
		var high := Vector3(-INF, -INF, -INF)
		for corner: Vector3 in [
			Vector3(-1, -1, -1), Vector3(1, -1, -1), Vector3(-1, 1, -1), Vector3(1, 1, -1),
			Vector3(-1, -1, 1), Vector3(1, -1, 1), Vector3(-1, 1, 1), Vector3(1, 1, 1)
		]:
			var point := xform * (half * corner)
			low = low.min(point)
			high = high.max(point)
		boxes.append(AABB(low, high - low))
	return boxes


## The nearest ancestor of `node` in the `camera_occluder` group, or null.
func _occluder_root(node: Node) -> Node:
	var current := node
	while current != null:
		if current is CollisionObject3D and current.is_in_group(&"camera_occluder"):
			return current
		current = current.get_parent()
	return null


## Whether the piece's material can be copied for the alpha fade. Forward+ fades any
## material through the instance transparency; the other two renderers need a
## `BaseMaterial3D` to copy.
func _can_fade(mesh: MeshInstance3D) -> bool:
	if RenderingServer.get_current_rendering_method() == "forward_plus":
		return true
	var material := mesh.material_override
	if material != null:
		return material is BaseMaterial3D
	for index in mesh.mesh.get_surface_count():
		var surface := mesh.get_surface_override_material(index)
		if surface == null:
			surface = mesh.mesh.surface_get_material(index)
		if surface != null and not (surface is BaseMaterial3D):
			return false
	return true


## The pieces whose material cannot be copied: they stay opaque on Compatibility and
## Mobile, so the player is hidden behind them there.
func _check_materials(id: String, pieces: Array[Surface]) -> void:
	var names: Array[String] = []
	for surface in pieces:
		if surface.root == null or surface.fadeable:
			continue
		names.append(surface.path)
	_checks += 1
	if names.is_empty():
		return
	_notes.append(
		(
			"%s: %d camera occluder pieces cannot be faded on %s: %s"
			% [
				id,
				names.size(),
				RenderingServer.get_current_rendering_method(),
				", ".join(names.slice(0, 4))
			]
		)
	)


## The camera's sight line to the player, from every standing spot.
func _check_sight_lines(id: String, location: Node, nav: LocationNavigation, pieces: Array[Surface]) -> void:
	var spots := _standing_spots(nav, nav.get_navigation_map())
	_checks += 1
	if spots.size() < 20:
		_failures.append("%s: only %d standing spots were found." % [id, spots.size()])
	var solid: Array = STAYS_SOLID.get(id, [])
	var head_blocked: Dictionary = {}
	var chest_blocked: Dictionary = {}
	for spot in spots:
		var eye := spot + CAMERA_OFFSET
		for surface in pieces:
			if not surface.box.intersects_segment(
				surface.to_local * eye, surface.to_local * (spot + Vector3(0.0, HEAD_HEIGHT, 0.0))
			):
				continue
			if _shadow_width(surface, eye, spot) < MIN_SHADOW:
				continue
			if _fades(surface, eye, spot + Vector3(0.0, HEAD_HEIGHT, 0.0)):
				continue
			head_blocked[surface.path] = int(head_blocked.get(surface.path, 0)) + 1
		for surface in pieces:
			if not surface.box.intersects_segment(
				surface.to_local * eye, surface.to_local * (spot + Vector3(0.0, CHEST_HEIGHT, 0.0))
			):
				continue
			if _shadow_width(surface, eye, spot) < MIN_SHADOW:
				continue
			if _fades(surface, eye, spot + Vector3(0.0, CHEST_HEIGHT, 0.0)):
				continue
			chest_blocked[surface.path] = int(chest_blocked.get(surface.path, 0)) + 1
	var names: Array[String] = []
	for key: String in head_blocked:
		if _stays_solid(key, solid):
			continue
		names.append("%s x%d" % [key, head_blocked[key]])
	names.sort()
	if not names.is_empty():
		_failures.append(
			(
				"%s: %d wall(s) stand between the camera and the player and never fade: %s"
				% [id, names.size(), ", ".join(names.slice(0, 8))]
			)
		)
	var chest: Array[String] = []
	for key: String in chest_blocked:
		if _stays_solid(key, solid):
			continue
		chest.append("%s x%d" % [key, chest_blocked[key]])
	chest.sort()
	_notes.append(
		(
			"%s: %d spots, %d pieces, %d walls never fade, %d reach the chest only"
			% [id, spots.size(), pieces.size(), names.size(), chest.size()]
		)
	)
	_summaries.append(
		(
			"%s: %d spots, %d walls, %d chest"
			% [id, spots.size(), names.size(), chest.size()]
		)
	)
	for line in chest.slice(0, 6):
		_notes.append("%s: reaches the chest only: %s" % [id, line])


## Whether the surface is wide enough, across the sight line, to hide the player.
func _shadow_width(surface: Surface, eye: Vector3, spot: Vector3) -> float:
	var flat := Vector2(eye.x - spot.x, eye.z - spot.z)
	if flat.length_squared() <= 0.0001:
		return maxf(surface.world_size.x, surface.world_size.z)
	flat = flat.normalized()
	return absf(flat.x) * surface.world_size.x + absf(flat.y) * surface.world_size.z


## Whether the fader would fade the surface: it hangs under a `camera_occluder` body,
## and that body's own collider is on the sight line, so the fader's ray meets it.
func _fades(surface: Surface, eye: Vector3, target: Vector3) -> bool:
	if surface.root == null:
		return false
	for box in surface.colliders:
		if box.intersects_segment(eye, target):
			return true
	return false


## Whether the surface is one of the listed solids.
func _stays_solid(path: String, solid: Array) -> bool:
	for entry: String in solid:
		if path.ends_with(entry) or path.ends_with(entry + "/MeshInstance3D"):
			return true
	return false


## The standing spots: a grid over the navigation mesh.
func _standing_spots(nav: LocationNavigation, map: RID) -> Array[Vector3]:
	var spots: Array[Vector3] = []
	var mesh := nav.navigation_mesh
	if mesh == null or mesh.get_vertices().is_empty():
		return spots
	var low := Vector3.INF
	var high := -Vector3.INF
	for vertex in mesh.get_vertices():
		var world := nav.global_transform * vertex
		low = low.min(world)
		high = high.max(world)
	var x := low.x
	while x <= high.x:
		var z := low.z
		while z <= high.z:
			var probe := Vector3(x, (low.y + high.y) * 0.5, z)
			var on_mesh := NavigationServer3D.map_get_closest_point(map, probe)
			if Vector2(on_mesh.x - x, on_mesh.z - z).length() < 0.05:
				spots.append(on_mesh)
			z += STAND_GRID_STEP
		x += STAND_GRID_STEP
	return spots


## Baked, synchronized, and alone on the map: the location tested before this one has
## been freed, but the server drops its region on a later sync, and until then grid and
## route queries would land on the old room's mesh.
func _wait_for_bake(nav: LocationNavigation) -> bool:
	var budget := 0
	while budget < 240:
		var alone := NavigationServer3D.map_get_regions(nav.get_navigation_map()).size() == 1
		if nav.is_baked() and alone and nav.is_synchronized() and nav.is_routable():
			return true
		await physics_frame
		budget += 1
	return false


func _descendants(root_node: Node) -> Array[Node]:
	var found: Array[Node] = []
	for child in root_node.get_children():
		found.append(child)
		found.append_array(_descendants(child))
	return found
