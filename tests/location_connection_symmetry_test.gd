extends SceneTree
## CONNECTION-SYMMETRY-TEST: every place you can walk out of has a way back.
##
## The audit's connection review found the shipped map closed in pairs - every ordinary
## door has its return - and asked for that property to be pinned so a future location
## cannot quietly open a one-way hole. What is asserted:
##
## 1. for every exit that really moves the player, an exit in the destination location
##    leads back to the source location (as a location pair; several doors may share one
##    return, which is how the site's gate and climb-over share the porch door);
## 2. the exit's scene reference and destination id are sound: the scene file exists, is
##    a registered location, and declares the id the exit claims (an exit naming a scene
##    that is not registered fails the facing test's table already; here the reference
##    itself is refused so the failure names the door rather than the graph);
## 3. `required_flag` does not change the topology - a door locked until the story opens
##    it is still a connection, so locked doors are checked like any other.
##
## One-way connections stay possible on purpose: a milestone card (`is_milestone_end`)
## moves nobody, and a genuinely story-shaped one-way is declared in `ONE_WAY` below
## with the reason written next to it. Nothing ships one today; the mechanism exists so
## the first honest one-way is an explained line, not a deleted test.

const Harness = preload("res://tests/test_harness.gd")
const Connections = preload("res://tests/location_connection_support.gd")

## Location pairs allowed to lack a return, each with the reason it is one-way.
## `key` is "source->destination" in location ids. Keep this list honest: a pair that
## gains a return door must come off this list, and a new entry needs a reason a
## reviewer can check against the map.
const ONE_WAY := {
	# (nothing ships one today; milestone cards are excluded upstream of this table)
}

var checks := Harness.Checker.new()


func _initialize() -> void:
	Harness.arm_watchdog(self, 180.0, "location_connection_symmetry_test.gd")
	call_deferred("_run")


func _run() -> void:
	var errors: Array[String] = []
	var world := Connections.read_world(errors)
	for error: String in errors:
		checks.fail(error)
	if not world.is_empty():
		_check_symmetry(world)
	Harness.finish(
		self, checks.failures,
		"every connection's destination has a way back (or a declared one-way reason)."
	)


func _check_symmetry(world: Dictionary) -> void:
	var edges: Array[String] = []
	for source_id: String in world.keys():
		var source: Connections.LocationData = world[source_id]
		for exit: Connections.ExitData in source.exits:
			if exit.is_milestone_end:
				continue
			var label := "%s/%s" % [source_id, exit.interact_id]
			var destination := Connections.location_for_scene(world, exit.destination_scene)
			if destination == null:
				checks.fail(
					"%s: destination scene '%s' is not a registered location."
					% [label, exit.destination_scene]
				)
				continue
			if exit.destination_id != destination.location_id:
				checks.fail(
					"%s: the exit names destination '%s' but the scene is '%s'."
					% [label, String(exit.destination_id), String(destination.location_id)]
				)
				continue
			var key := "%s->%s" % [source_id, String(destination.location_id)]
			edges.append(key)
			if not ONE_WAY.has(key) and not _has_reverse(source, destination):
				checks.fail(
					("%s: the pair %s -> %s has no way back - the destination ships no exit "
						+ "to '%s'. Add the return door, or declare the pair in ONE_WAY with "
						+ "the reason it is one-way.")
					% [label, source_id, String(destination.location_id), source_id]
				)
	if edges.size() < 12:
		checks.fail(
			"Only %d connection(s) were read; the game ships more than that." % edges.size()
		)
	print("CONNECTION symmetry: %d moving edges across %d registered locations" % [edges.size(), world.size()])


func _has_reverse(
	source: Connections.LocationData,
	destination: Connections.LocationData
) -> bool:
	for exit: Connections.ExitData in destination.exits:
		if exit.is_milestone_end:
			continue
		if exit.destination_scene == source.scene_path:
			return true
	return false
