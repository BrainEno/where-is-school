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
## The test asks the fader's own question, in the fader's own terms, because a
## question asked any other way is answered wrongly:
##
## 1. **Where the locations are.** The list is `data/story/locations.json`, read
##    through `LocationCatalog`: the twenty-three rooms the game ships. A scene that
##    is only ever a part of another one - `teaching_block`, `dream_annex` - is not a
##    location, has no navigation of its own, and is not audited on its own.
## 2. **What stands in the way.** The camera's sight of the player is measured
##    against the mesh's own triangles (`TriangleMesh.intersect_segment`), not against
##    a bounding box. A merged art mesh - one node holding a yard's worth of crates -
##    has a bounding box the size of the yard, and a box would call it a wall in
##    front of every player in the yard.
## 3. **Whether the fader would fade it.** The fader is the one that decides, so the
##    fader is the one that is asked: a camera and a `CameraOccluderFader` are put
##    where the game's would be, one physics frame is run, and the walls the fader
##    put on its fade list are the walls the player sees through. Everything else in
##    the way stays opaque.
##
## The surfaces that stay solid are listed in `STAYS_SOLID`, with the reason: a door
## leaf, a lamp or a tree trunk is not a wall, and the player is meant to walk behind
## it.

const Harness = preload("res://tests/test_harness.gd")

## The follow camera (`scripts/world/camera_rig.gd`): the rig sits on the player, and
## the camera is this far from it.
const CAMERA_OFFSET := Vector3(3.4, 6.4, 3.4)
## The height the fader aims at (`target_eye_height` in `camera_occluder_fader.gd`).
const FADER_EYE_HEIGHT := 1.1
## The chest, below it: a surface that reaches only this high hides the legs, not
## the player, and the fader's own ray does not meet it.
const CHEST_HEIGHT := 0.9
## How far apart the standing spots are on the navigation mesh.
const STAND_GRID_STEP := 1.0
## How far to either side of the player the sight line is probed, to find out whether
## the surface in the way is wide enough to hide them. A lamp post is not.
const WIDTH_PROBE := 0.2

## The surfaces that stay solid, and why (issue #471). Everything else that stands
## between the camera and the player has to fade, or the player is lost behind it.
## The name is the end of the node's path.
const STAYS_SOLID := {
	"archive": [
		"Registry/InspectionDesk", "MapCase0", "MapCase1", "MapCase2", "MapCase3",
		"Registry/UniformStand",
	],
	"front_yard": [
		"EquipmentRoomDoor", "ChangingRoomDoor", "EquipmentRoomLintel", "ChangingRoomLintel",
	],
	"laboratory": ["MixerDrum", "CabinetSideLeft"],
	"north_grove": [
		"GroveTree0Trunk", "GroveTree1Trunk", "GroveTree2Trunk", "GroveTree3Trunk",
		"GroveTree4Trunk", "GroveTree5Trunk", "GroveTree6Trunk", "GroveTree7Trunk",
		"GroveTree8Trunk", "GroveTree9Trunk", "GroveTree10Trunk", "GroveTree11Trunk",
		"GroveTree12Trunk", "GroveTree13Trunk", "GroveTree14Trunk",
	],
	"plan_room": ["PlanFile0", "PlanFile1", "PlanFile2"],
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
	var catalog := LocationCatalog.load_all()
	if not catalog.is_valid():
		_failures.append("The location catalogue is not valid: %s" % catalog.describe_errors())
		return
	for id: StringName in catalog.get_ids():
		var entry := catalog.get_entry(id)
		if entry == null:
			continue
		await _check_location(String(id), entry.scene)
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


## One drawn surface: the mesh, the transform that brings the world into it, the
## triangles to test the sight line against, and the `camera_occluder` body it hangs
## under (null when it hangs under none).
class Piece extends RefCounted:
	var path: String = ""
	var node: MeshInstance3D = null
	var mesh: Mesh = null
	var triangles: TriangleMesh = null
	var to_local: Transform3D = Transform3D()
	var root: Node = null
	var fadeable: bool = true


func _pieces(location: Node) -> Array[Piece]:
	var found: Array[Piece] = []
	for node in _descendants(location):
		var mesh := node as MeshInstance3D
		if mesh == null or mesh.mesh == null:
			continue
		if not mesh.is_visible_in_tree():
			continue
		var triangles := _triangles(mesh.mesh)
		if triangles == null:
			continue
		var piece := Piece.new()
		piece.path = str(location.get_path_to(mesh))
		piece.node = mesh
		piece.mesh = mesh.mesh
		piece.triangles = triangles
		piece.to_local = mesh.global_transform.affine_inverse()
		piece.root = _occluder_root(mesh)
		piece.fadeable = _can_fade(mesh)
		found.append(piece)
	return found


## The mesh's own triangles, as the `TriangleMesh` the sight line is tested against.
## A `TriangleMesh` is the engine's own triangle index, with a bounding volume
## hierarchy over it, so the test asks the geometry exactly - and asks it quickly
## enough to ask it from every standing spot in every location.
func _triangles(mesh: Mesh) -> TriangleMesh:
	var raw: Variant = mesh.get_faces()
	var faces: Array = []
	if raw is PackedVector3Array:
		var packed: PackedVector3Array = raw
		for index in range(0, packed.size(), 3):
			faces.append(packed[index])
			faces.append(packed[index + 1])
			faces.append(packed[index + 2])
	elif raw is Array:
		faces = raw as Array
	if faces.size() < 3:
		return null
	var triangles := TriangleMesh.new()
	if not triangles.create_from_faces(faces):
		return null
	return triangles


## The nearest ancestor of `node` in the `camera_occluder` group, or null. This is
## the fader's own rule (`_find_occluder_root`), so the two agree on what a wall
## belongs to.
func _occluder_root(node: Node) -> Node:
	var current := node
	while current != null:
		if current.is_in_group(&"camera_occluder"):
			return current
		current = current.get_parent()
	return null


## Whether the piece's material can be copied for the alpha fade. The copy path is
## the one that can fail: Forward+ draws the transparency itself and fades any
## material, but Compatibility and Mobile need a material they can copy. The audit
## asks about the copy path, so the list it produces is the same on every renderer.
func _can_fade(mesh: MeshInstance3D) -> bool:
	var fade := OccluderMaterialFade.new()
	fade.uses_instance_fade = false
	return fade.can_fade(mesh)


## The pieces whose material cannot be copied: they stay opaque on Compatibility and
## Mobile, so the player is hidden behind them there.
func _check_materials(id: String, pieces: Array[Piece]) -> void:
	var names: Array[String] = []
	for piece in pieces:
		if piece.root == null or piece.fadeable:
			continue
		names.append(piece.path)
	_checks += 1
	if names.is_empty():
		return
	_notes.append(
		(
			"%s: %d camera occluder pieces cannot be faded on Compatibility or Mobile: %s"
			% [id, names.size(), ", ".join(names.slice(0, 4))]
		)
	)


## The camera's sight of the player, from every standing spot.
func _check_sight_lines(
	id: String, location: Node, nav: LocationNavigation, pieces: Array[Piece]
) -> void:
	var spots := _standing_spots(nav, nav.get_navigation_map())
	_checks += 1
	if spots.size() < 20:
		_failures.append("%s: only %d standing spots were found." % [id, spots.size()])
	var solid: Array = STAYS_SOLID.get(id, [])
	var rig := _rig()
	var blocked: Dictionary = {}
	var chest_blocked: Dictionary = {}
	for spot in spots:
		var fade := await _faded_roots(rig, spot, pieces)
		var cam := spot + CAMERA_OFFSET
		var eye := spot + Vector3(0.0, FADER_EYE_HEIGHT, 0.0)
		var side := _side(cam, eye)
		for piece in pieces:
			if _fades(piece, fade.roots):
				continue
			if not _crossed(piece, cam, eye):
				continue
			if not _wide_enough(piece, cam, eye, side):
				continue
			var entry: Dictionary = blocked.get(piece.path, {})
			if entry.is_empty():
				entry = {
					"count": 0,
					"root": _root_name(piece),
					"met": fade.met,
					"met_is_wall": fade.met_is_wall,
					"spot": spot,
					"fadeable": piece.fadeable,
				}
				blocked[piece.path] = entry
			entry["count"] = int(entry["count"]) + 1
		var chest := spot + Vector3(0.0, CHEST_HEIGHT, 0.0)
		for piece in pieces:
			if _fades(piece, fade.roots):
				continue
			if not _crossed(piece, cam, chest):
				continue
			if not _wide_enough(piece, cam, chest, side):
				continue
			chest_blocked[piece.path] = int(chest_blocked.get(piece.path, 0)) + 1
	rig.queue_free()
	var paths: Array[String] = []
	for key: String in blocked:
		if _stays_solid(key, solid):
			continue
		paths.append(key)
	paths.sort()
	var names: Array[String] = []
	for key: String in paths:
		names.append("%s x%d" % [key, int((blocked[key] as Dictionary)["count"])])
	if not names.is_empty():
		_failures.append(
			(
				"%s: %d wall(s) stand between the camera and the player and never fade: %s"
				% [id, names.size(), ", ".join(names.slice(0, 8))]
			)
		)
	# The record the issue asks for: where it stands, what the ray met, what the
	# mesh hangs under, and where the player and the camera were.
	for key: String in paths.slice(0, 12):
		var entry: Dictionary = blocked[key]
		var spot: Vector3 = entry["spot"]
		_notes.append(
			(
				"%s: %s - the fader's ray met %s (%s); the mesh hangs under %s; %s; the player at %s, the camera at %s"
				% [
					id,
					key,
					entry["met"],
					"a wall that fades" if bool(entry["met_is_wall"]) else "NOT a wall, so nothing faded",
					entry["root"],
					"the material can be copied" if bool(entry["fadeable"]) else "the material cannot be copied",
					spot,
					spot + CAMERA_OFFSET,
				]
			)
		)
	var chest_names: Array[String] = []
	for key: String in chest_blocked:
		if _stays_solid(key, solid):
			continue
		chest_names.append("%s x%d" % [key, chest_blocked[key]])
	chest_names.sort()
	_notes.append(
		(
			"%s: %d spots, %d pieces, %d walls never fade, %d reach the chest only"
			% [id, spots.size(), pieces.size(), names.size(), chest_names.size()]
		)
	)
	_summaries.append(
		("%s: %d spots, %d walls, %d chest" % [id, spots.size(), names.size(), chest_names.size()])
	)
	for line in chest_names.slice(0, 6):
		_notes.append("%s: reaches the chest only: %s" % [id, line])


## The camera and the fader the audit drives: a rig on the player, a camera at the
## rig's offset, and the game's own fader under the camera.
func _rig() -> Node3D:
	var rig := Node3D.new()
	rig.name = "AuditRig"
	root.add_child(rig)
	var camera := Camera3D.new()
	camera.name = "AuditCamera"
	rig.add_child(camera)
	camera.position = CAMERA_OFFSET
	var fader := CameraOccluderFader.new()
	fader.name = "AuditFader"
	camera.add_child(fader)
	return rig


## Whether the piece is one the fader fades: the fader fades everything drawn under
## the wall it found, so a piece is faded when one of its ancestors is a wall the
## fader put on its list.
func _fades(piece: Piece, faded: Dictionary) -> bool:
	var current := piece.node.get_parent()
	while current != null:
		if faded.has(current):
			return true
		current = current.get_parent()
	return false


## The name of the group the piece hangs under, or the fact that it hangs under none.
func _root_name(piece: Piece) -> String:
	if piece.root == null:
		return "no camera_occluder group"
	return str(piece.root.get_path())


## What the fader decided for one standing spot: the walls it put on its fade list,
## and the body its own ray met first. The fader fades the first body its ray meets,
## and only if that body is in the `camera_occluder` group - so what the ray met is
## the reason a wall in the way does not fade.
class Fade extends RefCounted:
	var roots: Dictionary = {}
	var met: String = ""
	var met_is_wall: bool = false


## The walls the fader puts on its fade list for this standing spot: the ones the
## player would see through. The fader's own list is read, not its pixels, so the
## answer is the one the game gives rather than the one this test would like.
func _faded_roots(rig: Node3D, spot: Vector3, pieces: Array[Piece]) -> Fade:
	var fade := Fade.new()
	var camera := rig.get_node_or_null(^"AuditCamera") as Camera3D
	var occluder: Node = null
	if camera != null:
		occluder = camera.get_node_or_null(^"AuditFader")
	if occluder == null:
		return fade
	# The fader remembers the walls it is fading, and the walls it is fading back.
	# Only the walls it fades for *this* spot are of interest, so the list is emptied
	# first and read again after the frame.
	var release: Variant = occluder.get(&"_release_in")
	if release is Dictionary:
		(release as Dictionary).clear()
	for piece in pieces:
		piece.node.transparency = 0.0
	rig.global_position = spot
	await physics_frame
	await physics_frame
	if release is Dictionary:
		for key: Variant in (release as Dictionary).keys():
			fade.roots[key] = true
	# What the fader's own ray met, which is the reason a wall in the way does not
	# fade: the fader fades the first body it meets, and only if that body is a wall.
	var space := camera.get_world_3d().direct_space_state
	var query := PhysicsRayQueryParameters3D.create(spot + CAMERA_OFFSET, spot + Vector3(0.0, FADER_EYE_HEIGHT, 0.0))
	query.collide_with_areas = false
	query.collide_with_bodies = true
	var hit := space.intersect_ray(query)
	if not hit.is_empty():
		var collider := hit.get("collider") as Node
		if collider != null:
			fade.met = str(collider.get_path())
			fade.met_is_wall = _occluder_root(collider) != null
	return fade


## Whether the piece's own triangles are crossed by the line from the camera to
## `to`, and the camera can see the face it meets. A piece the camera is inside of
## shows its back faces, and back faces are not drawn: the player is seen through
## them, so such a piece is not in the way.
func _crossed(piece: Piece, from: Vector3, to: Vector3) -> bool:
	var local_from := piece.to_local * from
	var local_to := piece.to_local * to
	if not piece.mesh.get_aabb().intersects_segment(local_from, local_to):
		return false
	var hit: Dictionary = piece.triangles.intersect_segment(local_from, local_to)
	if hit.is_empty():
		return false
	var normal: Vector3 = hit.get("normal", Vector3.ZERO)
	var position: Vector3 = hit.get("position", Vector3.ZERO)
	return normal.dot(piece.to_local * from - position) > 0.0


## Whether the piece is wide enough, across the sight line, to hide the player. The
## line is probed to either side of them: a surface that is only met by the line to
## the player's middle is narrower than the player and does not hide them.
func _wide_enough(piece: Piece, cam: Vector3, target: Vector3, side: Vector3) -> bool:
	for step: float in [1.0, -1.0]:
		if _crossed(piece, cam, target + side * (WIDTH_PROBE * step)):
			return true
	return false


## The direction across the sight line, flat on the ground.
func _side(cam: Vector3, target: Vector3) -> Vector3:
	var flat := Vector2(target.x - cam.x, target.z - cam.z)
	if flat.length_squared() <= 0.0001:
		return Vector3.RIGHT
	flat = flat.normalized()
	return Vector3(-flat.y, 0.0, flat.x)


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
