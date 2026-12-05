extends SceneTree
## The runtime half of the location exit matrix (issue #470): every shipped exit,
## taken for real by the two ways the player can use it.
##
## `tools/location_exit_matrix.py` renders the static half - node paths, ids,
## destinations, headings, hot zones - straight from the scenes. What only the
## engine can prove is in this file, per exit:
##
## 1. **declared.** The exit exists in its scene with an id and a prompt, a
##    collider under it, and at least one outline/support path. Every path is
##    resolved with the engine (paths that descend into instanced sub-scenes are
##    exactly what the static side has to defer), and `get_outline_meshes()`
##    returns real, visible meshes - an exit that draws nothing is invisible to
##    the player no matter how correct its data is.
## 2. **reachable data.** The destination scene loads, the declared spawn exists
##    and declares its arrival heading (TRANS-001), and some other exit in the
##    destination travels back (the allowlist lives in `connection_symmetry_test`).
## 3. **targeting.** Standing on the door's approach, facing alone picks the
##    exit; the cue lights; the pointer - the same
##    `get_target_at_screen_position` ray a real cursor uses, fed by
##    `set_mouse_override` onto the exit's drawn centre - picks it too; and
##    leaving the reach drops it again.
## 4. **activation.** `request_activation` is the single intent path both E and
##    a click go through (`interaction_controller.gd`), so walking every
##    non-milestone exit through it and asserting the arrival is the E-key
##    matrix: destination id, spawn, one location root (the first activation is
##    fired twice in one frame to pin the double-trigger guard). Exits with a
##    `required_flag` are opened by setting the flag first - the refusal branch
##    has its own test (`doorway_watch_test.gd`) - and milestone exits never
##    move the player, so they are only targeted; the slice card belongs to
##    `opening_flow_test.gd`.
##
## Failures name the location and the exit id, so a broken door is one
## annotation to find. Nothing here asserts colour, art or prompt wording: those
## are the visual acceptance list in the pull request.

const Harness = preload("res://tests/test_harness.gd")

const TIMEOUT_SECONDS := 8.0
## Standing off the door's line still has to be inside the hot zone's reach;
## beyond this the leave-the-reach check is skipped rather than guessed at.
const LEAVE_DISTANCE := 10.0

var _failures: Array[String] = []
var _main: Node = null
var _host: LocationHost = null
var _player: PlayerController = null
var _interaction: InteractionController = null
var _dialogue: DialogueController = null
var _sequence: OpeningSequence = null
var _game_state: Node = null
var _locations: Dictionary = {}
var _targeting_checked := 0
var _activation_checked := 0
var _double_probe_done := false


func _initialize() -> void:
	Harness.arm_watchdog(self, 540.0, "location_exit_matrix_test.gd")
	call_deferred("_run")


func _run() -> void:
	var autoloads := Harness.ensure_state_autoloads(self)
	if autoloads["game_state"] == null or autoloads["narrative_state"] == null:
		Harness.finish(self, ["State autoloads are unavailable."], "")
		return
	Harness.clear_session_state(self)
	_game_state = autoloads["game_state"]

	var catalog := _read_location_catalog()
	if catalog.is_empty():
		Harness.finish(self, ["data/story/locations.json could not be read."], "")
		return
	_locations = catalog

	var packed: PackedScene = load("res://scenes/main/main.tscn")
	if packed == null:
		Harness.finish(self, ["main.tscn could not be loaded."], "")
		return
	_main = packed.instantiate()
	var sequence_node := _main.get_node_or_null("OpeningSequence")
	if sequence_node != null:
		sequence_node.set("autostart", false)
	root.add_child(_main)
	await process_frame
	await process_frame

	_host = _main.get_node_or_null("LocationHost") as LocationHost
	_player = _main.get_node_or_null("Player") as PlayerController
	_dialogue = _main.get_node_or_null("DialogueController") as DialogueController
	_sequence = _main.get_node_or_null("OpeningSequence") as OpeningSequence
	if _player != null:
		_interaction = _player.get_node_or_null("InteractionController") as InteractionController
	if _host == null or _player == null or _interaction == null or _dialogue == null or _sequence == null:
		Harness.finish(self, ["Main did not expose the nodes this test needs."], "")
		return
	# No authored beats run in this test, and the passive inner voice may open a
	# conversation on its own and lock the player mid-matrix.
	_sequence.allow_player_control()
	var voice := _main.get_node_or_null("InnerVoiceDirector")
	if voice != null:
		voice.set_process(false)
	# Deliberately no Engine.time_scale: check_flaky_waits (#207) forbids fixed
	# frame waits under an accelerated clock, and this test asserts contracts, not
	# tween timing - the watchdog in _initialize is the time budget.
	await _frames(4)

	Harness.stage = "declared exits resolve in their own scene"
	await _check_declared_exits_resolve()
	Harness.stage = "live targeting per exit"
	await _check_live_targeting()
	Harness.stage = "activation per exit"
	await _check_activation()

	Harness.finish(
		self, _failures,
		("all %d exits draw a real outline, light under facing and pointer, and %d "
			+ "non-milestone exits travel home through the E-key intent path.")
		% [_targeting_checked, _activation_checked]
	)


# --- catalog -----------------------------------------------------------------


func _read_location_catalog() -> Dictionary:
	var file := FileAccess.open("res://data/story/locations.json", FileAccess.READ)
	if file == null:
		return {}
	var parsed: Variant = JSON.parse_string(file.get_as_text())
	if not (parsed is Dictionary):
		return {}
	var entries_variant: Variant = (parsed as Dictionary).get("locations")
	if not (entries_variant is Dictionary):
		return {}
	var catalog: Dictionary = {}
	var entries := entries_variant as Dictionary
	for loc_id in entries:
		var entry := entries[loc_id] as Dictionary
		catalog[String(loc_id)] = {
			"scene": String(entry.get("scene", "")),
			"spawn": StringName(String(entry.get("spawn", ""))),
		}
	return catalog


# --- phase 1: declared -------------------------------------------------------


func _check_declared_exits_resolve() -> void:
	var loc_ids: Array = _locations.keys()
	loc_ids.sort()
	for loc_id in loc_ids:
		var entry: Dictionary = _locations[loc_id]
		var scene := String(entry["scene"])
		if not ResourceLoader.exists(scene):
			_failures.append("%s: location scene missing: %s" % [loc_id, scene])
			continue
		var packed := load(scene) as PackedScene
		var location := packed.instantiate() as Node3D
		if location == null:
			_failures.append("%s: %s did not instantiate." % [loc_id, scene])
			continue
		# In the tree so `is_visible_in_tree()` means what it says; the art test
		# instantiates every location the same way.
		root.add_child(location)
		await process_frame
		if not (location is LocationRoot):
			_failures.append("%s: %s is not a LocationRoot." % [loc_id, scene])
			location.free()
			continue
		var root_location := location as LocationRoot
		var exits := _exits_of(root_location)
		if exits.is_empty():
			_failures.append("%s: ships no exits at all." % loc_id)
		for exit in exits:
			_check_declared_one(loc_id, entry, exit)
		location.free()
		await process_frame


func _check_declared_one(loc_id: String, entry: Dictionary, exit: LocationExit) -> void:
	var label := "%s/%s" % [loc_id, exit.interact_id]
	if String(exit.interact_id).is_empty():
		_failures.append("%s/%s: the exit declares no interact_id." % [loc_id, exit.name])
		label = "%s/%s (no id)" % [loc_id, exit.name]
	if exit.prompt_key == &"" and exit.prompt_text.is_empty():
		_failures.append("%s: no prompt (prompt_key and prompt_text are both empty)." % label)

	var collider := _first_collision_shape(exit)
	if collider == null or collider.shape == null:
		_failures.append("%s: no CollisionShape3D with a shape under the exit." % label)

	var paths: PackedStringArray = exit.outline_paths
	if paths.is_empty():
		paths = exit.support_paths
	if paths.is_empty():
		_failures.append((
			"%s: neither outline_paths nor support_paths is set - a LocationExit draws "
			+ "no marker of its own, so the outline is the whole hint."
		) % label)
	else:
		for relative in paths:
			var resolved := exit.get_node_or_null(NodePath(String(relative)))
			if resolved == null:
				_failures.append(
					"%s: outline path does not resolve in the engine: %s (exit node %s)"
					% [label, relative, exit.get_path()]
				)
		var meshes := exit.get_outline_meshes()
		if meshes.is_empty():
			_failures.append("%s: get_outline_meshes() found no meshes." % label)
		else:
			for mesh in meshes:
				if mesh.mesh == null:
					_failures.append("%s: outline mesh has no mesh resource: %s" % [label, mesh.get_path()])
				elif not mesh.is_visible_in_tree():
					_failures.append("%s: outline mesh is not visible in the tree: %s" % [label, mesh.get_path()])

	if exit.is_milestone_end:
		# The card ends the slice: it declares no travel, so an empty destination
		# is correct. A non-empty one still has to exist.
		if not String(exit.destination_scene).is_empty() and not ResourceLoader.exists(exit.destination_scene):
			_failures.append("%s: milestone destination scene missing: %s" % [label, exit.destination_scene])
		return

	if String(exit.destination_id).is_empty():
		_failures.append("%s: no destination_id." % label)
		return
	if not _locations.has(String(exit.destination_id)):
		_failures.append("%s: destination_id '%s' is not in locations.json." % [label, exit.destination_id])
		return
	if not ResourceLoader.exists(exit.destination_scene):
		_failures.append("%s: destination scene missing: %s" % [label, exit.destination_scene])
		return
	var target_packed := load(exit.destination_scene) as PackedScene
	var target := target_packed.instantiate() as LocationRoot
	if target == null:
		_failures.append("%s: destination %s is not a LocationRoot." % [label, exit.destination_scene])
		return
	var spawn := target.get_spawn(exit.destination_spawn)
	if spawn == null:
		_failures.append(
			"%s: destination spawn '%s' does not exist in %s."
			% [label, exit.destination_spawn, exit.destination_id]
		)
	else:
		var rotation := spawn.rotation_degrees
		var heading := spawn.has_meta("entry_facing") or (
			absf(rotation.x) + absf(rotation.y) + absf(rotation.z) > 0.01
		)
		if not heading:
			_failures.append((
				"%s: arrival heading missing at %s/%s (metadata/entry_facing or a "
				+ "non-identity rotation - TRANS-001)."
			) % [label, exit.destination_id, exit.destination_spawn])
	var reverse_found := false
	for other in _exits_of(target):
		if other != exit and other.destination_id == StringName(loc_id) and not other.is_milestone_end:
			reverse_found = true
			break
	if not reverse_found:
		_failures.append((
			"%s: no exit in %s travels back to %s (connection_symmetry_test allowlist "
			+ "is empty, so this should never fire)."
		) % [label, exit.destination_id, loc_id])
	target.free()


# --- phase 2: targeting ------------------------------------------------------


func _check_live_targeting() -> void:
	var loc_ids: Array = _locations.keys()
	loc_ids.sort()
	for loc_id in loc_ids:
		var entry: Dictionary = _locations[loc_id]
		if not _host.load_location(
			String(entry["scene"]), StringName(entry["spawn"]), _player, StringName(loc_id)
		):
			_failures.append("%s: could not load for the targeting pass." % loc_id)
			continue
		await _frames(3)
		await _settle_dialogue()
		var location := _host.get_current()
		if location == null or location.location_id != StringName(loc_id):
			_failures.append("%s: host current location changed while settling." % loc_id)
			continue
		for exit in _exits_of(location):
			await _check_targeting_one(loc_id, entry, exit)


func _check_targeting_one(loc_id: String, entry: Dictionary, exit: LocationExit) -> void:
	var label := "%s/%s" % [loc_id, exit.interact_id]
	_interaction.mouse_targeting = false
	# Some exits only exist for the player once a flag is set (the site gate
	# swaps with its look prop). Enable that state here - the refusal branch
	# belongs to doorway_watch_test - but only when it is actually needed.
	if not exit.can_interact():
		if exit.required_flag == &"":
			_failures.append((
				"%s: interaction is off with no required_flag to enable it - the "
				+ "exit can never be used."
			) % label)
			return
		_game_state.call("set_flag", exit.required_flag, true)
		if not exit.can_interact():
			_failures.append(
				"%s: setting %s did not enable the exit." % [label, exit.required_flag]
			)
			return
	# A player walks around until the prompt appears: three stand-offs on the
	# spawn side, each nudged left and right, each verified - the body must have
	# stayed where it was put and the controller's own gates must pass - before
	# waiting for facing to name the exit.
	var faced := await _face_and_wait(exit, StringName(entry["spawn"]))
	if not faced:
		var in_sensor := false
		for area in _interaction._sensor.get_overlapping_areas():
			if area == exit:
				in_sensor = true
				break
		_failures.append((
			"%s: no stance on the approach made facing pick the exit "
			+ "(last stance: reach=%s los=%s camera=%s interact=%s sensor=%s "
			+ "anchor=%s; last target: %s)."
		) % [
				label,
				_interaction.is_in_reach_at(_player.global_position, exit),
				_interaction.has_line_of_sight_from(
					_player.global_position + Vector3.UP * 1.5, exit
				),
				_interaction.is_seen_by_camera(exit),
				exit.can_interact(),
				in_sensor,
				_interaction._sensor_reaches_anchor(exit),
				_name_of(_interaction.get_current_target()),
			]
		)
		return
	if not exit.is_highlighted():
		_failures.append("%s: facing picked it but the cue did not light." % label)
	var overlay := OutlineOverlay.for_node(_player)
	if overlay == null:
		_failures.append("%s: no OutlineOverlay for the player." % label)
	elif not await Harness.wait_until(func() -> bool: return overlay.is_active(), 1.5):
		_failures.append("%s: facing picked it but the outline overlay never activated." % label)

	# The pointer, on the same ray a click uses, aimed at the drawn centre.
	_interaction.mouse_targeting = true
	_interaction.set_mouse_override(_screen_position_of_drawn(exit))
	var pointed := await _wait_until(
		func() -> bool: return _interaction.get_current_target() == exit,
		TIMEOUT_SECONDS
	)
	if not pointed:
		_failures.append(
			"%s: pointer ray did not select the exit at its drawn centre (last target: %s)."
			% [label, _name_of(_interaction.get_current_target())]
		)
	_interaction.set_mouse_override(Vector2(-100000.0, -100000.0))
	_interaction.mouse_targeting = false
	_targeting_checked += 1

	# Leaving the reach must drop the prompt again - but only assert it when the
	# default spawn really is out of reach of this door.
	var spawn_marker := _host.get_current().get_spawn(StringName(entry["spawn"]))
	if spawn_marker == null:
		return
	_player.teleport(Transform3D(Basis.IDENTITY, spawn_marker.global_position))
	await _physics_frames(3)
	var distance := _player.global_position.distance_to(exit.global_position)
	if distance > LEAVE_DISTANCE:
		var dropped := await _wait_until(
			func() -> bool: return _interaction.get_current_target() != exit,
			TIMEOUT_SECONDS
		)
		if not dropped:
			_failures.append(
				"%s: still the target after leaving to the spawn (%.1f m away)."
				% [label, distance]
			)


# --- phase 3: activation -----------------------------------------------------


func _check_activation() -> void:
	var loc_ids: Array = _locations.keys()
	loc_ids.sort()
	for loc_id in loc_ids:
		var entry: Dictionary = _locations[loc_id]
		if not _host.load_location(
			String(entry["scene"]), StringName(entry["spawn"]), _player, StringName(loc_id)
		):
			_failures.append("%s: could not load for the activation pass." % loc_id)
			continue
		await _frames(3)
		await _settle_dialogue()
		var location := _host.get_current()
		if location == null:
			_failures.append("%s: no current location for the activation pass." % loc_id)
			continue
		var pending: Array[StringName] = []
		for exit in _exits_of(location):
			if not exit.is_milestone_end:
				pending.append(exit.interact_id)
		for exit_id in pending:
			# Each activation leaves the room; come back for the next door.
			var current := _host.get_current()
			if current == null or current.location_id != StringName(loc_id):
				if not _host.load_location(
					String(entry["scene"]), StringName(entry["spawn"]), _player, StringName(loc_id)
				):
					_failures.append("%s: could not reload before activating %s." % [loc_id, exit_id])
					continue
				await _frames(3)
				await _settle_dialogue()
				current = _host.get_current()
			if current == null:
				_failures.append("%s: location vanished before activating %s." % [loc_id, exit_id])
				continue
			var exit := _find_exit(current, exit_id)
			if exit == null:
				_failures.append("%s/%s: exit not found in the live scene." % [loc_id, exit_id])
				continue
			await _activate_one(loc_id, exit)


func _activate_one(loc_id: String, exit: LocationExit) -> void:
	var label := "%s/%s" % [loc_id, exit.interact_id]
	await _settle_dialogue()
	# The refusal branch belongs to doorway_watch_test; open the flag so this
	# matrix exercises the travel the door promises when it is open.
	if exit.required_flag != &"":
		_game_state.call("set_flag", exit.required_flag, true)
	var dest_id: StringName = exit.destination_id
	var dest_spawn: StringName = exit.destination_spawn

	_interaction.request_activation(exit)
	if not _double_probe_done:
		# Same-frame second fire: the guard must swallow it (single activation
		# intent path). A second load would leave two location roots behind.
		_interaction.request_activation(exit)
		_double_probe_done = true

	# Wait only for the location to flip: the host places the body on the marker
	# inside the load, and the authored entry walk that may carry it a few steps
	# off runs seconds later (after the fades), so the placement is measured here
	# - the same instant location_transition_test measures it.
	var changed := await _wait_until(_arrived_at.bind(dest_id), TIMEOUT_SECONDS)
	if not changed:
		_failures.append(
			"%s: E-path activation did not reach %s (still at %s)."
			% [label, dest_id, _host.get_current().location_id if _host.get_current() != null else &"<none>"]
		)
		return
	_activation_checked += 1
	var landed := _host.get_current()
	if landed == null or landed.location_id != dest_id:
		_failures.append("%s: arrival location is not %s." % [label, dest_id])
		return
	if _count_location_roots() != 1:
		_failures.append((
			"%s: %d location roots after the double-trigger probe - the second "
			+ "activation was not swallowed."
		) % [label, _count_location_roots()])
	var spawn_marker := landed.get_spawn(dest_spawn)
	if spawn_marker == null:
		_failures.append("%s: arrival spawn '%s' missing in %s." % [label, dest_spawn, dest_id])
		return
	var placed := Vector2(
		_player.global_position.x - spawn_marker.global_position.x,
		_player.global_position.z - spawn_marker.global_position.z
	).length()
	if placed > 0.6:
		_failures.append(
			"%s: the host placed the player %.2f m from spawn '%s', not on it."
			% [label, placed, dest_spawn]
		)
	# Captured before the walk runs; the host keeps it until the next load.
	var walk_goal: Variant = _host.get_entry_walk_target()
	# Settle the arrival conversation and the transition beat - the entry walk
	# (ENTRY_WALK_META) finishes inside that beat.
	await _settle_dialogue()
	var drift := Vector2(
		_player.global_position.x - spawn_marker.global_position.x,
		_player.global_position.z - spawn_marker.global_position.z
	).length()
	if walk_goal is Vector3:
		drift = minf(
			drift,
			Vector2(
				_player.global_position.x - walk_goal.x,
				_player.global_position.z - walk_goal.z
			).length()
		)
	if drift > 0.6:
		_failures.append(
			"%s: settled %.2f m from spawn '%s' and off the entry-walk goal too."
			% [label, drift, dest_spawn]
		)


# --- helpers -----------------------------------------------------------------


func _exits_of(location: LocationRoot) -> Array:
	var exits: Array = []
	for interactable in location.get_interactables():
		if interactable is LocationExit:
			exits.append(interactable)
	return exits


func _find_exit(location: LocationRoot, exit_id: StringName) -> LocationExit:
	for interactable in location.get_interactables():
		if interactable is LocationExit and interactable.interact_id == exit_id:
			return interactable as LocationExit
	return null


func _first_collision_shape(node: Node) -> CollisionShape3D:
	for child in node.get_children():
		if child is CollisionShape3D:
			return child
		var nested := _first_collision_shape(child)
		if nested != null:
			return nested
	return null


## Three stand-offs from the arrival side of the door, each nudged left and right.
## A stance only counts if the body stayed on it (physics can eject a capsule that
## clips the doorway) and the controller's own reach/LOS/camera gates pass; then
## facing gets two seconds to name the exit.
func _face_and_wait(exit: Interactable, arrival_spawn: StringName) -> bool:
	var location := _host.get_current()
	var spawn := location.get_spawn(arrival_spawn) if location != null else null
	var into := Vector3.RIGHT
	if spawn != null:
		into = Vector3(
			spawn.global_position.x - exit.global_position.x,
			0.0,
			spawn.global_position.z - exit.global_position.z
		)
		if into.length_squared() < 0.04:
			into = Vector3.RIGHT
		else:
			into = into.normalized()
	var side := Vector3(-into.z, 0.0, into.x)
	for stand_off: float in [1.6, 1.0, 0.7]:
		for lateral: float in [0.0, 0.55, -0.55]:
			var point := exit.global_position + into * stand_off + side * lateral
			var ground := _floor_below(point, exit.global_position.y + 1.5)
			if absf(ground - exit.global_position.y) > 1.5:
				continue  # that column is not on the exit's own floor
			var yaw := atan2(
				-(exit.global_position.x - point.x),
				-(exit.global_position.z - point.z)
			)
			_player.teleport(Transform3D(Basis(Vector3.UP, yaw), Vector3(point.x, ground, point.z)))
			await _physics_frames(2)
			var horizontal := Vector2(
				_player.global_position.x - exit.global_position.x,
				_player.global_position.z - exit.global_position.z
			).length()
			if absf(horizontal - stand_off) > 0.5:
				continue  # the doorway ejected the body; try the next spot
			if not _interaction.is_in_reach_at(_player.global_position, exit):
				continue
			if not _interaction.has_line_of_sight_from(
				_player.global_position + Vector3.UP * 1.5, exit
			):
				continue
			if not _interaction.is_seen_by_camera(exit):
				continue
			if await _wait_until(
				func() -> bool: return _interaction.get_current_target() == exit,
				2.0
			):
				return true
	return false


func _floor_below(point: Vector3, from_y: float) -> float:
	var space := get_root().get_world_3d().direct_space_state
	var query := PhysicsRayQueryParameters3D.create(
		Vector3(point.x, from_y, point.z), Vector3(point.x, from_y - 50.0, point.z)
	)
	var hit := space.intersect_ray(query)
	if hit.is_empty():
		return from_y
	return hit["position"].y


func _screen_position_of_drawn(interactable: Interactable) -> Vector2:
	var camera := _player.get_viewport().get_camera_3d()
	var meshes := interactable.get_outline_meshes()
	if meshes.is_empty() or camera == null:
		return Vector2(-100000.0, -100000.0)
	var bounds := meshes[0].get_aabb()
	var center := meshes[0].to_global(bounds.get_center())
	for index in range(1, meshes.size()):
		var mesh_bounds := meshes[index].get_aabb()
		bounds = bounds.merge(mesh_bounds)
		center += meshes[index].to_global(mesh_bounds.get_center())
	center /= float(meshes.size())
	return camera.unproject_position(center)


func _wait_until(condition: Callable, limit_seconds: float) -> bool:
	var started := Time.get_ticks_msec()
	while not condition.call():
		await process_frame
		if float(Time.get_ticks_msec() - started) / 1000.0 > limit_seconds:
			return false
	return true


func _settle_dialogue() -> void:
	var started := Time.get_ticks_msec()
	while _dialogue.is_busy() or _sequence.is_beat_active():
		if _dialogue.is_busy():
			if _dialogue.has_pending_choices():
				_dialogue.select_choice(0)
			else:
				_dialogue.advance_presentation()
		await process_frame
		if float(Time.get_ticks_msec() - started) / 1000.0 > TIMEOUT_SECONDS:
			return
	await _frames(2)


func _arrived_at(dest_id: StringName) -> bool:
	return _host.get_current() != null and _host.get_current().location_id == dest_id


func _count_location_roots() -> int:
	var count := 0
	var pending: Array[Node] = [_main]
	while not pending.is_empty():
		var node: Node = pending.pop_back()
		if node is LocationRoot:
			count += 1
		for child in node.get_children():
			pending.append(child)
	return count


func _name_of(interactable: Interactable) -> String:
	return String(interactable.interact_id) if interactable != null else "<nothing>"


func _frames(count: int) -> void:
	for _index in count:
		await process_frame


func _physics_frames(count: int) -> void:
	for _index in count:
		await physics_frame
