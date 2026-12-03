extends SceneTree
## Every camera occluder has to be one the fader can reach, fade and restore (#471).
##
## The fader only fades group roots it finds by walking up from a collider, only
## collects geometry drawn under that root, and on Mobile/Compatibility can only copy
## materials it knows how to fade. A wall missing any of those stayed black in front of
## the owner. This audit loads every location and prop scene, without running a single
## script, and checks the three contracts:
##
##   1. a `camera_occluder` root is a CollisionObject3D with visible geometry under it -
##      a group on a bare MeshInstance is a group no ray can ever find;
##   2. every standing structural wall (tall, thin, long, with a mesh) sits under a group
##      root - the walls the camera actually meets, floors and furniture excepted;
##   3. every material under a group root fades on every shipping renderer: a
##      BaseMaterial3D, or a spatial ShaderMaterial (whose ALPHA the injected
##      wis_fade_alpha copy can reach). No material or a canvas shader is a wall that
##      silently stays opaque on Compatibility.
##
## The classroom keeps its own pixel regression (classroom_wall_render_test.gd); this
## is the whole-scene inventory that one could never cover.

const Harness = preload("res://tests/test_harness.gd")

const GROUP := &"camera_occluder"
## A standing structural wall: at least this tall, at most this thick, at least this
## long on its horizontal axis. Steps count (their blocks are thin and tall); floors,
## slabs, desks and cabinets do not.
const WALL_MIN_HEIGHT := 1.5
const WALL_MAX_THICKNESS := 0.6
const WALL_MIN_LENGTH := 1.0
## Walls that stay ungrouped on purpose, by scene file and node path. Every entry
## carries its reason in the commit that added it; an exemption nobody can justify
## belongs in the wall rule, not here.
const DELIBERATELY_UNGROUPED := [
	# The closed stall leaf is the subject of the bolt close-up: fading it would
	# erase the very thing the shot is about, and the player never stands behind it,
	# so the sightline rays never cross it (build_school_rooms.py, stalls()).
	["restroom", "Fittings/Cubicles/Closed"],
	["restroom_02", "Fittings/Cubicles/Closed"],
	["restroom_03", "Fittings/Cubicles/Closed"],
]

var _check := Harness.Checker.new()
var _scenes := 0
var _roots := 0
var _walls := 0
var _materials := 0


func _initialize() -> void:
	Harness.arm_watchdog(self, 120.0, "camera_occluder_audit_test.gd")
	call_deferred("_run")


func _run() -> void:
	Harness.stage = "auditing locations"
	for path in _scene_files("res://scenes/locations"):
		_audit(path, true)
	Harness.stage = "auditing props"
	for path in _scene_files("res://scenes/environment/props"):
		_audit(path, false)
	Harness.stage = "verdict"
	print(
		(
			(
				"camera occluder audit: %d scenes, %d group roots, %d standing walls, "
				+ "%d materials checked."
			)
			% [_scenes, _roots, _walls, _materials]
		)
	)
	(
		Harness
		. finish(
			self,
			_check.failures,
			"every camera occluder has a collider root, visible geometry, grouped walls and fadeable materials."
		)
	)


## The node's path from its scene root, as text: the scene is never added to the tree
## here, so Node.get_path() would be empty.
func _dotted(node: Node, root: Node) -> String:
	var parts: Array[String] = []
	var walker: Node = node
	while walker != null and walker != root:
		parts.push_front(String(walker.name))
		walker = walker.get_parent()
	return "/".join(PackedStringArray(parts))


func _scene_root(node: Node) -> Node:
	var walker: Node = node
	while walker.get_parent() != null:
		walker = walker.get_parent()
	return walker


## Every *.tscn under `dir_path`, recursively, sorted for a stable verdict.
func _scene_files(dir_path: String) -> Array[String]:
	var found: Array[String] = []
	var dir := DirAccess.open(dir_path)
	if dir == null:
		_check.fail("Cannot open %s." % dir_path)
		return found
	dir.list_dir_begin()
	var entry := dir.get_next()
	while not entry.is_empty():
		var child := dir_path.path_join(entry)
		if dir.current_is_dir():
			found.append_array(_scene_files(child))
		elif entry.ends_with(".tscn"):
			found.append(child)
		entry = dir.get_next()
	dir.list_dir_end()
	found.sort()
	return found


func _audit(path: String, walls_must_be_grouped: bool) -> void:
	var packed := load(path) as PackedScene
	if not _check.expect(packed != null, "%s is not a loadable PackedScene." % path):
		return
	var scene := packed.instantiate()
	if scene == null:
		_check.fail("%s did not instantiate." % path)
		return
	_scenes += 1
	var roots: Array[Node] = []
	_collect_roots(scene, roots)
	for root in roots:
		_audit_root(path, root)
	if walls_must_be_grouped:
		_audit_walls(path, scene, roots)
	scene.free()


func _collect_roots(node: Node, roots: Array[Node]) -> void:
	if node.is_in_group(GROUP):
		roots.append(node)
	for child in node.get_children():
		_collect_roots(child, roots)


## Contract 1 and 3: a collider root with geometry under it, and materials every
## renderer can fade.
func _audit_root(path: String, root: Node) -> void:
	_roots += 1
	_check.expect(
		root is CollisionObject3D,
		(
			"%s: camera occluder %s is a %s; no ray can walk up to it, so it never fades."
			% [path, _dotted(root, _scene_root(root)), root.get_class()]
		)
	)
	var geometry: Array[Node] = []
	if root is GeometryInstance3D:
		geometry.append(root)
	geometry.append_array(root.find_children("*", "GeometryInstance3D", true, false))
	_check.expect(
		geometry.size() > 0,
		(
			"%s: camera occluder %s draws nothing, so fading it would be invisible."
			% [path, _dotted(root, _scene_root(root))]
		)
	)
	for node in geometry:
		_audit_material(path, node as GeometryInstance3D)


func _audit_material(path: String, geometry: GeometryInstance3D) -> void:
	var checked: Array[Material] = []
	if geometry.material_override != null:
		checked.append(geometry.material_override)
	var mesh := geometry as MeshInstance3D
	if mesh != null and mesh.mesh != null:
		for surface in range(mesh.get_surface_override_material_count()):
			var material := mesh.get_active_material(surface)
			if material != null and not checked.has(material):
				checked.append(material)
			elif material == null:
				(
					_check
					. fail(
						(
							"%s: %s surface %d draws with no material; Compatibility cannot fade it (#471)."
							% [path, _dotted(geometry, _scene_root(geometry)), surface]
						)
					)
				)
				_materials += 1
	for material in checked:
		_materials += 1
		if material is BaseMaterial3D:
			continue
		if material is ShaderMaterial:
			var shader := (material as ShaderMaterial).shader
			var code := shader.code if shader != null else ""
			_check.expect(
				code.contains("shader_type spatial"),
				(
					"%s: %s draws with a non-spatial shader; Compatibility cannot fade it (#471)."
					% [path, _dotted(geometry, _scene_root(geometry))]
				)
			)
			continue
		_check.fail(
			(
				"%s: %s draws with %s; Compatibility cannot fade it (#471)."
				% [path, _dotted(geometry, _scene_root(geometry)), material.get_class()]
			)
		)


## Contract 2: every standing structural wall in a location sits under a group root.
func _audit_walls(path: String, scene: Node, roots: Array[Node]) -> void:
	var shapes: Array[Node] = scene.find_children("*", "CollisionShape3D", true, false)
	for node in shapes:
		var shape := node as CollisionShape3D
		var box := shape.shape as BoxShape3D
		if box == null:
			continue
		# The authored box, not its world AABB: a low stair guard pitched along the
		# flight inflates to wall height in world space, and it is not a wall.
		var size := box.size
		var height := size.y
		var thickness := minf(size.x, size.z)
		var length := maxf(size.x, size.z)
		if height < WALL_MIN_HEIGHT or thickness > WALL_MAX_THICKNESS or length < WALL_MIN_LENGTH:
			continue
		var body := shape.get_parent()
		if body == null or not _has_mesh(body):
			continue  # collision-only geometry draws nothing to occlude
		var dotted := _dotted(body, _scene_root(body))
		if _is_deliberately_ungrouped(path, dotted):
			continue
		_walls += 1
		var grouped := false
		var walker: Node = body
		while walker != null:
			if walker.is_in_group(GROUP):
				grouped = true
				break
			walker = walker.get_parent()
		var message := (
			(
				"%s: standing wall %s (%.2f x %.2f x %.2f m) is outside every camera occluder; "
				+ "the player stays hidden behind it (#471)."
			)
			% [path, dotted, size.x, height, size.z]
		)
		_check.expect(grouped, message)


func _has_mesh(node: Node) -> bool:
	if node is MeshInstance3D and (node as MeshInstance3D).mesh != null:
		return true
	for child in node.get_children():
		if _has_mesh(child):
			return true
	return false


## Whether this wall is one of the documented, deliberately ungrouped bodies.
func _is_deliberately_ungrouped(scene_path: String, dotted: String) -> bool:
	for entry in DELIBERATELY_UNGROUPED:
		if scene_path.contains(String(entry[0])) and dotted.ends_with(String(entry[1])):
			return true
	return false
