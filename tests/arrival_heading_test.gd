extends SceneTree
## Every shipped connection, measured in the engine instead of read out of the `.tscn`.
##
## `tools/arrival_direction_audit.gd` already walks the catalog and prints the screen
## direction of every arrival; it is the tool behind `docs/ARRIVAL_DIRECTION.md`. What it
## does not do is assert the property that report *assumes* is true of the game: that each
## arrival faces into the room it arrives in and away from the door it came through. That
## property is what makes the 16 "screen flips" a design question (two rooms' world frames
## disagreeing) rather than a bug in a marker.
##
## This test pins it, for all 51 connections:
##
## 1. the arrival heading is the marker's own `-Z`, and it points away from the exit of
##    the destination room that leads back where the player came from - measured from the
##    stance the arrival ends on, because an `entry_walk` is part of the arrival and a
##    marker may legitimately sit in the doorway itself;
## 2. every arrival declares a heading, so none can inherit the one the player had in
##    the room they left (the TRANS-001 contract, `docs/ARCHITECTURE.md` §5h);
## 3. no location root carries a transform, so every room's markers and exits are in one
##    world frame and a marker's world position is its authored position.
##
## The screen classification the report publishes is *not* re-derived here: the shipped
## `tools/arrival_direction_audit.gd` already derives it and checks the report's tables
## against the engine. Two derivations of the same table would be a second source of truth,
## and the first draft of this file was one.

const Harness = preload("res://tests/test_harness.gd")

const CATALOG := "res://data/story/locations.json"

## How many travelled connections the catalog has. A change means the report needs
## re-deriving, not that this test should quietly accept a new number.
const REPORTED_CONNECTIONS := 51

var _failures: Array[String] = []
var _rooms: Dictionary = {}


func _initialize() -> void:
	call_deferred("_run")


func _run() -> void:
	var text := FileAccess.get_file_as_string(CATALOG)
	if text.is_empty():
		_failures.append("The location catalog could not be read.")
		_finish()
		return
	var parsed: Variant = JSON.parse_string(text)
	if not parsed is Dictionary or not parsed.has("locations"):
		_failures.append("The location catalog has no locations table.")
		_finish()
		return
	var locations: Dictionary = parsed["locations"]
	for id: String in locations:
		var scene_path := String(locations[id].get("scene", ""))
		var packed := load(scene_path) as PackedScene
		if packed == null:
			_failures.append("Location '%s' has no loadable scene at '%s'." % [id, scene_path])
			continue
		var room := packed.instantiate()
		root.add_child(room)
		_rooms[id] = room
	await process_frame

	_check_every_connection()
	_free_rooms()
	_finish()


## The room transforms are the other half of the reason the report's flips are not a bug:
## every location root is a plain `Node3D` with no transform of its own, so a marker's
## world position is its authored position and two rooms are in the same world frame.
## A room that ever carried a rotation would turn its whole arrival set on screen.
func _check_room_frames() -> void:
	for id: String in _rooms:
		var room := _rooms[id] as Node3D
		if room == null:
			continue
		if not room.transform.is_equal_approx(Transform3D.IDENTITY):
			_failures.append(
				"Location '%s' carries a transform (%s); its arrivals are no longer in the "
				% [id, str(room.transform)]
				+ "same world frame as its exits."
			)


func _check_every_connection() -> void:
	_check_room_frames()
	var connections := 0
	var missing_heading := 0
	var facing_the_door: Array[String] = []
	for source_id: String in _rooms:
		var source := _rooms[source_id] as LocationRoot
		for interactable in source.get_interactables():
			var exit := interactable as LocationExit
			if exit == null or exit.is_milestone_end:
				continue
			var destination_id := String(exit.destination_id)
			if not _rooms.has(destination_id):
				_failures.append(
					"%s/%s points at '%s', which is not in the catalog."
					% [source_id, exit.name, destination_id]
				)
				continue
			var destination := _rooms[destination_id] as LocationRoot
			var spawn := destination.get_spawn(exit.destination_spawn)
			if spawn == null:
				_failures.append(
					"%s/%s lands on '%s', which %s does not have."
					% [source_id, exit.name, exit.destination_spawn, destination_id]
				)
				continue
			connections += 1
			var heading := -spawn.global_basis.z
			heading.y = 0.0
			if heading.length_squared() < 0.0001:
				missing_heading += 1
				_failures.append(
					"%s/%s lands on %s/%s, whose heading is straight up and down."
					% [source_id, exit.name, destination_id, spawn.name]
				)
				continue
			heading = heading.normalized()
			var declared := bool(spawn.get_meta("entry_facing", false))
			if not declared and spawn.rotation.length_squared() < 0.0001:
				# No heading at all: `teleport()` would keep whatever the player had.
				_failures.append(
					"%s/%s lands on %s/%s, which declares no heading and no entry_facing."
					% [source_id, exit.name, destination_id, spawn.name]
				)
			var door := _nearest_way_back(destination, source_id, spawn.global_position)
			if door == null:
				_failures.append(
					"%s/%s lands in %s, which has no exit back to %s."
					% [source_id, exit.name, destination_id, source_id]
				)
				continue
			# The contract (`docs/ARCHITECTURE.md` §5h) is about where the player *stands*
			# once the arrival is over, and the entry walk is part of the arrival. A marker
			# can legitimately sit in the doorway it came through - `front_yard/FromCorridor`
			# is 0.20 m from `BackInside`, `north_grove/FromPlayground` 0.50 m from
			# `ToPlayground` - because the walk carries the player past it before control
			# comes back. So the door is measured against the stance the walk ends on.
			var walk := float(spawn.get_meta("entry_walk", 0.0))
			var stance := spawn.global_position + heading * walk
			var to_door := door.global_position - stance
			to_door.y = 0.0
			var distance := to_door.length()
			if distance < 0.05:
				# Standing on the way back: no heading can be away from it.
				continue
			var dot := heading.dot(to_door / distance)
			# Away from the door means the door is behind: a negative dot. The tolerance is
			# for a marker whose door is beside it rather than behind it - half of a metre of
			# lateral offset over a long room reads as zero on this axis.
			if dot > 0.35:
				facing_the_door.append(
					"%s/%s -> %s/%s (%.2f m from %s after a %.1f m walk, dot %.2f)"
					% [source_id, exit.name, destination_id, spawn.name, distance, door.name, walk, dot]
				)

	if connections != REPORTED_CONNECTIONS:
		_failures.append(
			"The catalog now has %d travelled connections; the report describes %d. "
			% [connections, REPORTED_CONNECTIONS]
			+ "Re-derive docs/ARRIVAL_DIRECTION.md."
		)
	for entry: String in facing_the_door:
		_failures.append("An arrival faces the door it came through: " + entry)
	if missing_heading > 0:
		_failures.append("%d arrivals have no usable heading." % missing_heading)


## The exit of `room` that leads back to `source_id`, nearest to `from`.
##
## A pair of rooms can be joined by more than one door (the corridor and the front yard
## have two), so the nearest one is the one the player just came through.
func _nearest_way_back(room: LocationRoot, source_id: String, from: Vector3) -> LocationExit:
	var best: LocationExit = null
	var best_distance := INF
	for interactable in room.get_interactables():
		var exit := interactable as LocationExit
		if exit == null or exit.is_milestone_end:
			continue
		if String(exit.destination_id) != source_id:
			continue
		var distance := exit.global_position.distance_to(from)
		if distance < best_distance:
			best_distance = distance
			best = exit
	return best


func _free_rooms() -> void:
	for id: String in _rooms:
		var room := _rooms[id] as Node
		if is_instance_valid(room):
			root.remove_child(room)
			room.free()
	_rooms.clear()


func _finish() -> void:
	Harness.finish(
		self,
		_failures,
		"all 51 arrivals declare a heading that leaves the door they came through behind them, in rooms that carry no transform of their own.",
	)

