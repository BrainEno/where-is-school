extends SceneTree
## ENTRY-FACING: TRANS-001 — a connection never lands on a spawn that keeps the previous
## room's heading.
##
## The bug this test was written for: `LocationHost._place_player()` calls
## `PlayerController.teleport(target)`, and `teleport()` only sets the heading when the
## marker's basis is not identity ("identity means keep the heading you had"). Ten
## doorways — alley, residential, street, laboratory, playground, container yard and
## port — landed on identity-basis markers, so every arrival from a different room
## inherited wherever the player had been facing, and the door they came through ended
## up behind them (or under the cursor by accident).
##
## The rule, as `docs/ARCHITECTURE.md` §5h states it: a spawn an exit lands on declares
## its heading either with `metadata/entry_facing = true` (the marker's own -Z is the
## arrival heading) or with a non-identity `rotation_degrees` (read by `teleport()`
## itself). A marker doing neither is a TRANS-001 regression.
##
## For every non-milestone exit the failure names what the fix needs:
## source location and exit, target location and spawn, the spawn's current heading
## configuration, and the exact scene/node to edit. `tests/connection_symmetry_test.py`
## covers the other half of the contract (a way back, a live scene reference);
## this one pins the heading.

const Harness = preload("res://tests/test_harness.gd")

const CATALOG_PATH := "res://data/story/locations.json"

var _check := Harness.Checker.new()
var _travelled := 0

## The ten arrivals that used to inherit the previous room's heading (TRANS-001), run
## for real after the static pass: each is entered with the body turned the other way,
## so a spawn that lost its declaration would keep that wrong heading and fail here.
const ARRIVAL_PROBES: Array = [
	["laboratory", "FromCorridor", "corridor"],
	["street", "FromCorridor", "front_yard"],
	["residential", "FromStreet", "street"],
	["residential", "FromAlley", "alley"],
	["alley", "FromCourtyard", "residential"],
	["playground", "FromSite", "site_interior"],
	["playground", "FromContainerYard", "container_yard"],
	["container_yard", "FromPlayground", "playground"],
	["container_yard", "FromPort", "port"],
	["port", "FromContainerYard", "container_yard"],
]


func _initialize() -> void:
	Harness.arm_watchdog(self, 240.0, "entry_facing_test.gd")
	call_deferred("_run")


func _run() -> void:
	Harness.stage = "parsing the location catalog"
	var catalog := _load_catalog()
	if catalog.is_empty():
		_check.fail("data/story/locations.json parsed to no locations — fix the catalog.")
		Harness.finish(self, _check.failures, "no connections to check")
		return

	# Phase one: record every exit from every scene, freeing each scene at once so only
	# one location is ever in memory (the scenes are large and CI machines are small).
	var edges: Array[Dictionary] = []
	for location_id in catalog:
		var info: Dictionary = catalog[location_id]
		var scene_path: String = info["scene"]
		var root := _instantiate(scene_path)
		if root == null:
			_check.fail("%s: cannot load %s." % [location_id, scene_path])
			continue
		if not (root is LocationRoot):
			_check.fail("%s: %s root is %s, not LocationRoot."
				% [location_id, scene_path, root.get_class()])
			root.free()
			continue
		for interactable in (root as LocationRoot).get_interactables():
			var exit := interactable as LocationExit
			if exit == null:
				continue
			edges.append({
				"source_location": String(location_id),
				"exit_id": String(exit.interact_id) if not String(exit.interact_id).is_empty()
					else String(exit.name),
				"destination_id": String(exit.destination_id),
				"destination_spawn": String(exit.destination_spawn),
				"destination_scene": String(exit.destination_scene),
				"milestone": exit.is_milestone_end,
			})
		root.free()

	# Phase two: resolve each edge's target spawn and check the heading declaration.
	# Spawns are cached per scene so a room used by ten exits is instantiated once.
	var spawns_by_scene: Dictionary = {}
	for edge in edges:
		Harness.stage = "checking %s/%s" % [edge["source_location"], edge["exit_id"]]
		if edge["milestone"] or String(edge["destination_id"]).is_empty():
			continue  # declared one-way end: it travels nowhere
		_travelled += 1
		var target: String = edge["destination_id"]
		var info: Dictionary = catalog.get(target, {})
		if info.is_empty():
			_check.fail("%s/%s: destination_id '%s' is not in %s."
				% [edge["source_location"], edge["exit_id"], target, CATALOG_PATH])
			continue
		var scene_path: String = info["scene"]
		if not spawns_by_scene.has(scene_path):
			spawns_by_scene[scene_path] = _read_spawns(scene_path)
		var spawns: Dictionary = spawns_by_scene[scene_path]
		var spawn_id: String = edge["destination_spawn"]
		var spawn: Variant = spawns.get(spawn_id)  # null when the marker does not exist
		var problem := _heading_problem(edge, scene_path, spawn)
		_check.expect(problem == "", problem)

	# The checker itself, driven with synthetic spawns: a bad one must produce the
	# full diagnosis, a declared one must pass — so this test cannot rot into
	# "always green" while the rule it pins is broken.
	var identity_marker := {
		"rotation_degrees": Vector3.ZERO, "entry_facing": false, "identity": true,
	}
	var bad := _heading_problem({
		"source_location": "street", "exit_id": "street_to_residential",
		"destination_id": "residential", "destination_spawn": "FromStreet",
	}, "res://scenes/locations/residential/residential.tscn", identity_marker)
	_check.expect(not bad.is_empty(), "the self-check did not flag an identity spawn.")
	_check.expect(bad.contains("street/street_to_residential"),
		"the self-check failure omits the source exit: " + bad)
	_check.expect(bad.contains("residential/FromStreet"),
		"the self-check failure omits the target spawn: " + bad)
	_check.expect(bad.contains("metadata/entry_facing"),
		"the self-check failure omits the current configuration: " + bad)
	_check.expect(bad.contains("res://scenes/locations/residential/residential.tscn"),
		"the self-check failure omits the fix location: " + bad)
	var declared := _heading_problem({
		"source_location": "street", "exit_id": "street_to_residential",
		"destination_id": "residential", "destination_spawn": "FromStreet",
	}, "res://scenes/locations/residential/residential.tscn",
	{"rotation_degrees": Vector3.ZERO, "entry_facing": true, "identity": true})
	_check.expect(declared == "", "a spawn with entry_facing must pass: " + declared)
	var rotated := _heading_problem({
		"source_location": "street", "exit_id": "street_to_residential",
		"destination_id": "residential", "destination_spawn": "FromStreet",
	}, "res://scenes/locations/residential/residential.tscn",
	{"rotation_degrees": Vector3(0, -90, 0), "entry_facing": false, "identity": false})
	_check.expect(rotated == "", "a spawn with a rotation must pass: " + rotated)

	await _run_arrival_probes(catalog, spawns_by_scene)

	Harness.finish(
		self,
		_check.failures,
		("%d travelled connections land on a spawn that declares its arrival heading, "
		+ "and %d TRANS-001 arrivals face their doorway when entered from the other side.")
			% [_travelled, ARRIVAL_PROBES.size()])


## Phase two: walk the ten former inheritors. The body is turned to the exact opposite
## of the declared heading before each load, so the arrival can only pass by the spawn
## declaring its own — which is the whole of TRANS-001.
func _run_arrival_probes(catalog: Dictionary, spawns_by_scene: Dictionary) -> void:
	Harness.stage = "booting the world for arrival probes"
	var autoloads := Harness.ensure_state_autoloads(self)
	if autoloads["game_state"] == null or autoloads["narrative_state"] == null:
		_check.fail("State autoloads are unavailable; the live arrival probes cannot run.")
		return
	Harness.clear_session_state(self)
	var packed := load("res://scenes/main/main.tscn") as PackedScene
	if packed == null:
		_check.fail("main.tscn could not be loaded; the live arrival probes cannot run.")
		return
	var main := packed.instantiate()
	var sequence_node := main.get_node_or_null("OpeningSequence")
	if sequence_node != null:
		sequence_node.set("autostart", false)
	root.add_child(main)
	await process_frame
	await process_frame
	var host := main.get_node_or_null("LocationHost") as LocationHost
	var player := main.get_node_or_null("Player") as PlayerController
	if host == null or player == null:
		_check.fail("Main did not expose LocationHost and Player; the probes cannot run.")
		return
	var sequence := main.get_node_or_null("OpeningSequence") as OpeningSequence
	if sequence != null:
		# No authored beats run in this test; control is handed over by hand.
		sequence.allow_player_control()
	if not host.load_location(
		"res://scenes/locations/classroom/classroom.tscn", &"FromCorridor",
		player, &"classroom"
	):
		_check.fail("The probe run could not start in the classroom.")
		return
	# One frame per room: a location queues its deferred work (the chair control's
	# player bind, the navigation bake) in `_ready`, and the next load frees the room.
	# Chaining loads inside a single idle iteration would run those callables against
	# a tree they no longer belong to — a SCRIPT ERROR the CI verdict would (rightly)
	# fail the check for.
	await process_frame

	for probe in ARRIVAL_PROBES:
		Harness.stage = "arrival probe %s/%s" % [probe[0], probe[1]]
		var target_id: String = probe[0]
		var spawn_id: String = probe[1]
		var info: Dictionary = catalog.get(target_id, {})
		if info.is_empty():
			_check.fail("Probe target '%s' is not in the catalog." % target_id)
			continue
		var scene_path: String = info["scene"]
		var spawns: Dictionary = spawns_by_scene.get(scene_path, {})
		var spawn: Variant = spawns.get(spawn_id)
		if spawn == null:
			_check.fail(
				"Probe spawn '%s/%s' has no heading record." % [target_id, spawn_id]
			)
			continue
		var heading: Dictionary = spawn
		var expected := _declared_heading(heading["rotation_degrees"])
		# Turn the body to the exact opposite, so a spawn that stopped declaring its
		# heading would keep this wrong facing and the wait below would time out.
		player.face_toward(-expected)
		if not host.load_location(scene_path, StringName(spawn_id), player,
				StringName(target_id)):
			_check.fail("Loading %s/%s for the probe failed." % [target_id, spawn_id])
			continue
		await process_frame  # let the new room's deferred `_ready` work run in-tree
		if not await Harness.wait_until(
			func() -> bool: return player.get_facing_direction().dot(expected) > 0.99,
			2.0
		):
			_check.fail(
				("%s: arrival at %s/%s faces %s, not the declared heading %s — "
				+ "TRANS-001 regression (fix %s node SpawnPoints/%s).")
				% [
					String(probe[2]), target_id, spawn_id,
					str(player.get_facing_direction()), str(expected),
					scene_path, spawn_id,
				]
			)


## The world heading a marker's `rotation_degrees` declares: the same -Z the teleport
## and `LocationHost.ENTRY_FACING_META` hand to the body.
func _declared_heading(rotation_degrees: Vector3) -> Vector3:
	var basis := Basis.from_euler(Vector3(
		deg_to_rad(rotation_degrees.x),
		deg_to_rad(rotation_degrees.y),
		deg_to_rad(rotation_degrees.z)
	))
	var forward := -basis.z
	forward.y = 0.0
	return forward.normalized()


## The full TRANS-001 diagnosis for one edge, or "" when the spawn declares a heading.
func _heading_problem(edge: Dictionary, scene_path: String, spawn: Variant) -> String:
	var where := "%s/%s" % [edge["source_location"], edge["exit_id"]]
	var target := String(edge["destination_id"])
	var spawn_id := String(edge["destination_spawn"])
	if spawn == null:
		return "%s: spawn '%s' does not exist in %s (%s).\n  fix: the exit's destination_spawn, or a Marker3D named '%s' under SpawnPoints in that scene." \
			% [where, spawn_id, target, scene_path, spawn_id]
	var heading: Dictionary = spawn  # {"rotation_degrees", "entry_facing", "identity"}
	if heading["entry_facing"] or not heading["identity"]:
		return ""
	return ("%s: TRANS-001 — arrival at %s/%s inherits the previous room's heading.\n"
		+ "  current: rotation_degrees = %s, metadata/entry_facing = %s (identity basis)\n"
		+ "  fix: %s node SpawnPoints/%s — set rotation_degrees so the door behind the\n"
		+ "       player, and metadata/entry_facing = true (docs/ARCHITECTURE.md §5h).") \
		% [where, target, spawn_id, heading["rotation_degrees"],
			str(heading["entry_facing"]), scene_path, spawn_id]


## {"spawn_name": heading-dictionary} for one scene, or {} when it will not load.
## Freed immediately: only the primitives are kept.
func _read_spawns(scene_path: String) -> Dictionary:
	var root := _instantiate(scene_path)
	if root == null:
		return {}
	var out := {}
	var spawn_points := root.get_node_or_null(NodePath("SpawnPoints"))
	if spawn_points != null:
		for child in spawn_points.get_children():
			var marker := child as Marker3D
			if marker == null or not marker.is_in_group("spawn_point"):
				continue
			out[String(marker.name)] = {
				"rotation_degrees": marker.rotation_degrees,
				"entry_facing": bool(marker.get_meta("entry_facing", false)),
				"identity": marker.transform.basis.is_equal_approx(Basis.IDENTITY),
			}
	root.free()
	return out


func _instantiate(scene_path: String) -> Node:
	var packed := load(scene_path) as PackedScene
	if packed == null:
		return null
	return packed.instantiate()


func _load_catalog() -> Dictionary:
	var file := FileAccess.open(CATALOG_PATH, FileAccess.READ)
	if file == null:
		return {}
	var parsed: Variant = JSON.parse_string(file.get_as_text())
	if not (parsed is Dictionary) or not parsed.has("locations"):
		return {}
	return parsed["locations"]
