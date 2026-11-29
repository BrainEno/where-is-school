extends RefCounted
## The shipped connection graph, read out of the location scenes themselves.
##
## The audit's TRANS-001/ENTRY-002 round produced four regression tests that all ask the
## same data for different questions: which exits exist, which spawn each one lands on,
## whether that spawn declares an arrival heading, whether the pair has a way back, and
## whether the exit's prompt tells the truth about the destination. This helper loads
## every registered location once, walks the `LocationExit` nodes and the `spawn_point`
## markers, and answers all of it, so the tests cannot drift apart or each grow their own
## parser.
##
## The location list comes from `data/story/locations.json` through `LocationCatalog`, the
## registry the game itself loads - a scene added to the game without being registered (or
## registered with a typo) is caught here as a broken input rather than silently skipped.
## Nothing here needs the scene to be inside the tree: markers are read the way
## `LocationRoot` reads them, and an exit's outline meshes resolve through relative paths
## that do not depend on being in the tree.

const CATALOG_PATH := "res://data/story/locations.json"


## One `LocationExit` of a location, as plain data.
class ExitData:
	extends RefCounted
	var name: String = ""
	var interact_id: StringName = &""
	var prompt_key: String = ""
	var destination_scene: String = ""
	var destination_spawn: StringName = &""
	var destination_id: StringName = &""
	var required_flag: StringName = &""
	var is_milestone_end: bool = false
	## How many visible meshes the exit's outline resolves to; an exit with zero would
	## fall back to the floor diamond instead of being outlined.
	var outline_mesh_count: int = 0


## One `spawn_point` marker of a location, as plain data.
class SpawnData:
	extends RefCounted
	var name: String = ""
	## Yaw of the marker's heading (-Z, flattened), in degrees. 0.0 means the marker
	## points along world -Z, which is a real direction, not "unconfigured".
	var heading_degrees: float = 0.0
	## The marker's flattened -Z through its parent chain - the direction an arrival
	## faces when the heading is applied. Degenerate (near-zero) when the marker is
	## pitched so far that -Z points into the ground.
	var heading_flat: Vector3 = Vector3.ZERO
	## True when `metadata/entry_facing` is set: the heading is authoritative even at an
	## identity rotation (`LocationHost.ENTRY_FACING_META`).
	var entry_facing: bool = false
	## True when the marker's basis is not identity, so `PlayerController.teleport()`
	## reads the heading from the transform itself.
	var has_rotation: bool = false
	## `metadata/entry_walk` metres, or 0.0 when the marker asks for no arrival walk.
	var entry_walk: float = 0.0
	## Set by the facing test once it has decided whether anything arrives here, so the
	## unused-marker notice is printed once per marker instead of per edge.
	var is_used: bool = false

	## Whether the marker tells the arrival what to do, in either documented way.
	func declares_heading() -> bool:
		return entry_facing or has_rotation


## One registered location and everything it declares.
class LocationData:
	extends RefCounted
	var location_id: StringName = &""
	var scene_path: String = ""
	var is_start: bool = false
	var start_spawn: StringName = &""
	var exits: Array[ExitData] = []
	var spawns: Array[SpawnData] = []

	## The spawn an exit lands on: the named marker, or the location's default (the
	## first `spawn_point` marker in tree order) when the exit names none - the same
	## rule `LocationRoot.get_spawn()` applies.
	func spawn_for(spawn_id: StringName) -> SpawnData:
		if String(spawn_id).is_empty():
			return spawns[0] if not spawns.is_empty() else null
		for spawn: SpawnData in spawns:
			if StringName(spawn.name) == spawn_id:
				return spawn
		return null


## Loads every registered location and reads its exits and spawn markers.
##
## Appends a readable problem to `errors` for anything that makes a location unreadable
## (missing scene, wrong root script, unregistered destination) instead of failing
## silently. Returns `{location_id: LocationData}` keyed by the id the registry declares.
static func read_world(errors: Array[String]) -> Dictionary:
	var catalog := LocationCatalog.load_all(CATALOG_PATH)
	if not catalog.is_valid():
		errors.append("locations.json is not valid: %s" % catalog.describe_errors())
		return {}
	var world: Dictionary = {}
	for id: StringName in catalog.get_ids():
		var entry := catalog.get_entry(id)
		var packed := load(entry.scene) as PackedScene
		if packed == null:
			errors.append("%s: scene '%s' could not be loaded." % [String(id), entry.scene])
			continue
		var instance := packed.instantiate()
		var location := instance as LocationRoot
		if location == null:
			errors.append("%s: '%s' does not use the LocationRoot script." % [String(id), entry.scene])
			instance.free()
			continue
		if location.location_id != id:
			errors.append(
				"%s: the scene declares location_id '%s' instead." % [String(id), String(location.location_id)]
			)
			instance.free()
			continue
		var data := LocationData.new()
		data.location_id = id
		data.scene_path = entry.scene
		data.is_start = entry.is_start
		data.start_spawn = entry.spawn
		for child in location.find_children("*", "Node", true, false):
			var exit := child as LocationExit
			if exit != null:
				data.exits.append(_read_exit(exit))
			var marker := child as Marker3D
			if marker != null and marker.is_in_group("spawn_point"):
				data.spawns.append(_read_spawn(marker))
		instance.free()
		world[String(id)] = data
	return world


static func _read_exit(exit: LocationExit) -> ExitData:
	var data := ExitData.new()
	data.name = String(exit.name)
	data.interact_id = exit.interact_id
	data.prompt_key = exit.prompt_key
	data.destination_scene = exit.destination_scene
	data.destination_spawn = exit.destination_spawn
	data.destination_id = exit.destination_id
	data.required_flag = exit.required_flag
	data.is_milestone_end = exit.is_milestone_end
	data.outline_mesh_count = exit.get_outline_meshes().size()
	return data


static func _read_spawn(marker: Marker3D) -> SpawnData:
	var data := SpawnData.new()
	data.name = String(marker.name)
	# The heading that matters is the one the host reads at placement: the marker's own
	# basis, accumulated through any transformed containers above it. Every shipped
	# SpawnPoints container sits at the origin untransformed; walking the parents keeps
	# that assumption visible instead of silently depending on it.
	var basis := marker.basis
	var parent := marker.get_parent()
	while parent is Node3D:
		basis = (parent as Node3D).basis * basis
		parent = parent.get_parent()
	var heading := -basis.z
	heading.y = 0.0
	# The marker's own yaw, as the scene file writes it - what a fix edits.
	data.heading_degrees = rad_to_deg(marker.rotation.y)
	data.heading_flat = heading
	data.entry_facing = bool(marker.get_meta("entry_facing", false))
	data.has_rotation = not marker.basis.is_equal_approx(Basis.IDENTITY)
	data.entry_walk = float(marker.get_meta("entry_walk", 0.0))
	return data


## The heading the arrival takes from `spawn`, flattened, or Vector3.ZERO when the marker
## declares none (the case the facing test refuses for in-use spawns).
static func declared_heading(spawn: SpawnData) -> Vector3:
	if not spawn.declares_heading():
		return Vector3.ZERO
	return spawn.heading_flat


## The location a `destination_scene` path belongs to, or null when the path is not a
## registered location scene (an invalid reference the tests must name, not guess at).
static func location_for_scene(world: Dictionary, scene_path: String) -> LocationData:
	for id: String in world.keys():
		var data: LocationData = world[id]
		if data.scene_path == scene_path:
			return data
	return null
