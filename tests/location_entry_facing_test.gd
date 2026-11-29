extends SceneTree
## ENTRY-FACING-TEST: every in-use arrival marker tells the player which way to face.
##
## TRANS-001: a spawn marker without a declared heading lands the player with the
## previous room's heading, so they can walk out of a door facing the door, or straight
## into a wall. `LocationHost._place_player()` applies the marker's own -Z as the arrival
## heading in exactly two documented ways - `metadata/entry_facing = true` (applied after
## the teleport, `LocationHost.ENTRY_FACING_META`) or a non-identity marker basis (read
## by `PlayerController.teleport()`). Anything else is "keep whatever the last room
## left", which is only right for restoring a save, not for walking through a door.
##
## What is asserted:
##
## 1. every exit that really moves the player (a milestone card does not) resolves to a
##    spawn marker that exists in the registered destination scene, whose id matches the
##    scene's `LocationRoot`;
## 2. that marker declares its heading in one of the two documented ways, and the
##    declared direction is a flat, non-degenerate vector (a marker pitched into the
##    floor declares nothing usable);
## 3. the derived connection table is printed on every run, so the graph stays visible
##    and a wrong heading can be eyeballed against the map, not just asserted.
##
## Exemptions, both deliberate and argued in place:
##
## - the start location's start spawn: the opening wakes the player lying down and turns
##   them as part of the wake beat, so that marker is position-only by design;
## - markers no exit names and the game does not start on (reported once in the log as
##   SPATIAL-001 leftovers, not failures - removing them is a content decision).
##
## A failure carries the whole edge - source location, source exit, destination, spawn,
## what the marker declares today, and the file to fix - so the row can be acted on
## without re-deriving the connection table.

const Harness = preload("res://tests/test_harness.gd")
const Connections = preload("res://tests/location_connection_support.gd")

## A declared heading must be a flat unit direction; this catches a degenerate marker
## (say, pitched 90 degrees so -Z points into the floor) rather than silently trusting it.
const MIN_HEADING_LENGTH_SQUARED := 0.5

var checks := Harness.Checker.new()


func _initialize() -> void:
	Harness.arm_watchdog(self, 180.0, "location_entry_facing_test.gd")
	call_deferred("_run")


func _run() -> void:
	var errors: Array[String] = []
	var world := Connections.read_world(errors)
	for error: String in errors:
		checks.fail(error)
	if not world.is_empty():
		_check_world(world)
	Harness.finish(
		self, checks.failures,
		"every in-use spawn marker declares the arrival heading (entry_facing or a real rotation)."
	)


func _check_world(world: Dictionary) -> void:
	var edges := 0
	for source_id: String in world.keys():
		var source: Connections.LocationData = world[source_id]
		if source.exits.is_empty():
			checks.fail("%s: a registered location ships no exits at all." % source_id)
		for exit: Connections.ExitData in source.exits:
			if exit.is_milestone_end:
				continue
			edges += 1
			_check_edge(world, source_id, source, exit)
	if edges < 12:
		checks.fail(
			"Only %d connection(s) were read; the game ships more than that." % edges
		)
	var unused: Array[String] = []
	for target_id: String in world.keys():
		var target: Connections.LocationData = world[target_id]
		for spawn: Connections.SpawnData in target.spawns:
			if not spawn.is_used:
				unused.append("%s/%s" % [String(target.location_id), spawn.name])
	# The derived table, so a green run still documents the whole graph (audit §4.1's
	# Connection ID / Spawn / Facing columns) and a reviewer can eyeball each heading.
	print("CONNECTION table: %d edges across %d registered locations" % [edges, world.size()])
	_report_table(world, unused)


func _check_edge(
	world: Dictionary,
	source_id: String,
	source: Connections.LocationData,
	exit: Connections.ExitData
) -> void:
	var label := "%s/%s" % [source_id, exit.interact_id]
	var destination := Connections.location_for_scene(world, exit.destination_scene)
	if destination == null:
		checks.fail(
			"%s: destination scene '%s' is not a registered location."
			% [label, exit.destination_scene]
		)
		return
	if String(exit.destination_id).is_empty():
		checks.fail("%s: the exit declares no destination_id." % label)
	elif exit.destination_id != destination.location_id:
		checks.fail(
			"%s: the exit names destination '%s' but the scene is '%s'."
			% [label, String(exit.destination_id), String(destination.location_id)]
		)
		return
	var spawn := destination.spawn_for(exit.destination_spawn)
	if spawn == null:
		checks.fail(
			"%s: destination '%s' has no spawn '%s' (has: %s)."
			% [label, String(destination.location_id), String(exit.destination_spawn), _spawn_list(destination)]
		)
		return
	_mark_usage(world, destination, spawn)
	var is_start_spawn := destination.is_start and StringName(spawn.name) == destination.start_spawn
	if not spawn.declares_heading():
		if spawn.is_used and not is_start_spawn:
			checks.fail(
				("%s: arriving at %s/%s has no declared heading (%s); the player would keep "
					+ "the previous room's facing. Fix %s: rotate the marker so its -Z points "
					+ "into the room, or add metadata/entry_facing = true.")
				% [
					label,
					String(destination.location_id),
					spawn.name,
					_describe_config(spawn),
					destination.scene_path,
				]
			)
		return
	var heading := Connections.declared_heading(spawn)
	if heading.length_squared() < MIN_HEADING_LENGTH_SQUARED:
		checks.fail(
			("%s: the declared heading of %s/%s is degenerate (%s); the marker's -Z must "
				+ "point into the room it opens onto.")
			% [label, String(destination.location_id), spawn.name, _describe_config(spawn)]
		)


## Whether anything arrives on this marker: an exit that names it (an empty spawn id on
## the exit names the location's default marker, the same rule `get_spawn()` applies),
## or the game's own start. Called once per incoming edge; the unused leftovers are
## collected after every edge has been read, so nothing is reported twice.
func _mark_usage(
	world: Dictionary,
	destination: Connections.LocationData,
	spawn: Connections.SpawnData
) -> void:
	if spawn.is_used:
		return
	if destination.is_start and StringName(spawn.name) == destination.start_spawn:
		spawn.is_used = true
		return
	for source_id: String in world.keys():
		var source: Connections.LocationData = world[source_id]
		for exit: Connections.ExitData in source.exits:
			if exit.is_milestone_end:
				continue
			if exit.destination_scene != destination.scene_path:
				continue
			var resolved := String(exit.destination_spawn)
			if resolved.is_empty():
				var default_spawn := destination.spawn_for(&"")
				resolved = default_spawn.name if default_spawn != null else ""
			if resolved == spawn.name:
				spawn.is_used = true
				return


func _spawn_list(destination: Connections.LocationData) -> String:
	var names: Array[String] = []
	for spawn: Connections.SpawnData in destination.spawns:
		names.append(spawn.name)
	return ", ".join(names)


func _describe_config(spawn: Connections.SpawnData) -> String:
	var parts: Array[String] = ["yaw=%.1f" % spawn.heading_degrees]
	if spawn.entry_facing:
		parts.append("entry_facing=true")
	if spawn.has_rotation:
		parts.append("rotation_degrees set")
	if not spawn.entry_facing and not spawn.has_rotation:
		parts.append("no heading declared")
	if spawn.entry_walk > 0.0:
		parts.append("entry_walk=%.1f" % spawn.entry_walk)
	return " ".join(parts)


func _report_table(world: Dictionary, unused: Array[String]) -> void:
	for source_id: String in world.keys():
		var source: Connections.LocationData = world[source_id]
		for exit: Connections.ExitData in source.exits:
			if exit.is_milestone_end:
				print("CONNECTION %-18s %-26s -> milestone card" % [source_id, exit.name])
				continue
			var destination := Connections.location_for_scene(world, exit.destination_scene)
			if destination == null:
				print("CONNECTION %-18s %-26s -> UNREADABLE" % [source_id, exit.name])
				continue
			var spawn := destination.spawn_for(exit.destination_spawn)
			if spawn == null:
				print("CONNECTION %-18s %-26s -> %-15s MISSING SPAWN" % [source_id, exit.name, String(destination.location_id)])
				continue
			print(
				"CONNECTION %-18s %-26s -> %-15s %-22s %s"
				% [source_id, exit.name, String(destination.location_id), spawn.name, _describe_config(spawn)]
			)
	if not unused.is_empty():
		print("SPATIAL-001 notice: markers no exit arrives on: %s" % ", ".join(unused))
