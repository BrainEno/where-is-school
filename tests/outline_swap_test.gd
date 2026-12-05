extends SceneTree
## The interaction outline across a room swap: issue #475.
##
## `HoverCue` is the owner of the outline and `OutlineOverlay` is the shared node that draws
## it. A room the host replaces is detached whole (`remove_child`, then `queue_free`), so a
## cue leaves the tree on the swap and is freed a frame or more later. Two things then read a
## mesh that is a valid `Object` but no longer in the tree:
##
## 1. the overlay still claimed the outgoing room's meshes, so `_far_plane()` read their
##    `global_transform` - which the engine refuses with
##    `Condition "!is_inside_tree()" is true. Returning: Transform3D()`;
## 2. the cue released the overlay only on `NOTIFICATION_PREDELETE`, so a fade tween that
##    was already running called back into it on that frame.
##
## The fix is in the layer this audit is allowed to touch: the overlay prunes what has left
## the tree and unmarks it, and the cue lets go on `_exit_tree()`.
##
## The window is one frame wide, so the case that actually reproduces it is the reduced one:
## detach a room, let the tween fire once, and ask whether the overlay still claims a mesh
## that is outside the tree. The in-game case is kept beside it as a smoke check.

const Harness = preload("res://tests/test_harness.gd")

var _failures: Array[String] = []
var _main: Node = null
var _host: LocationHost = null
var _sequence: OpeningSequence = null


func _initialize() -> void:
	Harness.arm_watchdog(self, 240.0, "outline_swap_test.gd")
	call_deferred("_run")


func _run() -> void:
	var autoloads := Harness.ensure_state_autoloads(self)
	if autoloads["game_state"] == null or autoloads["narrative_state"] == null:
		Harness.finish(self, ["State autoloads are unavailable."], "")
		return
	Harness.clear_session_state(self)
	var packed := load("res://scenes/main/main.tscn") as PackedScene
	if packed == null:
		Harness.finish(self, ["main.tscn could not be loaded."], "")
		return
	_main = packed.instantiate()
	var sequence_node := _main.get_node_or_null("OpeningSequence")
	if sequence_node != null:
		sequence_node.set("autostart", false)
	root.add_child(_main)
	await _physics_frames(3)

	_host = _main.get_node_or_null("LocationHost") as LocationHost
	_sequence = _main.get_node_or_null("OpeningSequence") as OpeningSequence
	if _host == null or _sequence == null:
		Harness.finish(self, ["Main did not expose the host or the director."], "")
		return
	_sequence.allow_player_control()
	var voice := _main.get_node_or_null("InnerVoiceDirector")
	if voice != null:
		voice.set_process(false)
	await _physics_frames(2)

	Harness.stage = "a cue that outlives its room"
	await _check_cue_outliving_its_room()
	Harness.stage = "a room swap under a live outline"
	await _check_outline_across_swap()
	Harness.stage = "corridor to front yard under a live outline"
	await _check_outline_walk_to(&"front_yard", "corridor to front yard")
	Harness.stage = "rapid consecutive swaps under a live outline"
	await _check_rapid_swaps_under_live_outline()
	Harness.stage = "repeated detaches that each leave an outline behind"
	await _check_repeated_detaches_leave_nothing()
	Harness.stage = "queue_free then an immediate outline refresh"
	await _check_queue_free_then_immediate_refresh()

	Harness.finish(
		self,
		_failures,
		"an outline never outlives the room it was drawn in: the overlay drops the meshes that left the tree and the cue lets go on the frame it leaves.",
	)


## A real interactable's outline up, then the room swapped out from under it (issue #475).
##
## The overlay must not keep claiming the outgoing room's meshes, and nothing may read a
## detached mesh's transform: that read is what logged `!is_inside_tree()` from
## `OutlineOverlay._far_plane()`. The window is short - the host detaches the old room and
## frees it a frame later - so this samples **every frame of the swap**, not the state after
## it. Sampling only the end state passes on the broken code, which is how the first draft
## of this case proved nothing.
func _check_outline_across_swap() -> void:
	# The classroom is where the boot lands; its east door is the one to outline.
	var room := _host.get_current()
	if room == null:
		_failures.append("No room is loaded, so the outline case is unmeasured.")
		return
	var door := _exit_to(room, &"corridor")
	if door == null:
		_failures.append("The classroom has no door to the corridor, so the outline case is unmeasured.")
		return
	door.required_flag = &""
	var exit := _first_exit(room)
	var overlay := OutlineOverlay.for_node(_main)
	if exit == null or overlay == null:
		_failures.append("No exit or no overlay, so the outline case is unmeasured.")
		return
	var meshes := exit.get_outline_meshes()
	if meshes.is_empty():
		_failures.append("The exit resolves no outline meshes, so the outline case is unmeasured.")
		return
	overlay.show_meshes(exit, meshes)
	overlay.set_opacity(exit, 0.7)
	await _physics_frames(1)
	if not overlay.is_active():
		_failures.append("The overlay did not take the outline, so the outline case is unmeasured.")
		return

	# Walk the door without waiting for it, then watch every frame it takes. The door
	# reports its own outcome, so the loop observes the transition instead of racing it.
	#
	# Every count below is of *these* meshes, not of the overlay's total: the overlay is the
	# main scene's and is shared with the running game, whose own cues may legitimately be
	# outlining something in the room being entered by the time this looks. A total would
	# have measured the game rather than the swap, and flaked whenever a cue happened to be
	# up (it did, on the fixed code, while the branch was being reviewed).
	var claimed: Array[GeometryInstance3D] = []
	claimed.assign(meshes)
	var finished := [false]
	var runner := func() -> void:
		await _sequence._handle_exit(door)
		finished[0] = true
	runner.call()
	var worst := 0
	var frames := 0
	while frames < 900:
		var detached := _detached_held_of(overlay, claimed)
		worst = maxi(worst, detached)
		frames += 1
		if finished[0] and detached == 0:
			break
		await process_frame
	if not finished[0]:
		_failures.append("The swap under the outline never finished.")
	if worst > 0:
		_failures.append(
			"The overlay kept %d detached mesh(es) during the %d-frame room swap (#475): "
			% [worst, frames]
			+ "`_far_plane()` reads their global transform, which the engine refuses."
		)
	var surviving := _claimed_of(overlay, claimed)
	if surviving > 0:
		_failures.append(
			"The outline of the room the player left was still drawn in the new one: %d of "
			% surviving + "the meshes this case marked are still claimed."
		)
	# The mark itself, not just the claim: a mesh that went back into the tree wearing
	# `MASK_LAYER` would outline itself with nothing asking it to.
	for mesh in claimed:
		if is_instance_valid(mesh) and (mesh.layers & OutlineOverlay.MASK_LAYER) != 0:
			_failures.append(
				"A mesh of the room the player left is still on the mask layer, so it would "
				+ "outline itself if its room came back."
			)
			break


## Three detaches in a row, each one entered with a live outline, and nothing from any of
## them may survive into the next.
##
## One clean detach only proves the fix works once. The defect is a claim the overlay
## forgets to drop, so the way it comes back is as a mark that *accumulates*: a mesh left
## carrying `MASK_LAYER` (and, where there is no twin, a keyed `material_overlay`) after its
## room is gone. That is the residue a player sees as a surface permanently lit in whatever
## room it is re-parented into — a room the player walks back into, or an interactable a
## second room shares.
##
## This is the reduced form on purpose, for the reason the case below gives: a real swap
## frees the outgoing room before `_handle_exit()` returns, so `is_instance_valid()` is
## already false and the window is gone by the time a test can look. Keeping each holder
## alive but out of the tree is what makes the residue observable, and it is measured three
## times so a fix that only forgets the *last* mark is caught too.
func _check_repeated_detaches_leave_nothing() -> void:
	# A private scene root, so the overlay is this case's own. The main scene's overlay is
	# shared with the running game: its cues keep claiming and releasing it while this case
	# waits a frame, and a count taken on it measures the game, not the detach.
	var stage := Node3D.new()
	root.add_child(stage)
	var camera := Camera3D.new()
	camera.current = true
	stage.add_child(camera)
	await process_frame
	var overlay := OutlineOverlay.for_node(stage)
	if overlay == null:
		_failures.append("No overlay could be made, so the repeated case is unmeasured.")
		stage.free()
		return
	var holders: Array[Node3D] = []
	var bodies: Array[MeshInstance3D] = []
	var authored_layers: Array[int] = []
	for _round in 3:
		var holder := Node3D.new()
		stage.add_child(holder)
		var body := MeshInstance3D.new()
		body.mesh = BoxMesh.new()
		holder.add_child(body)
		holders.append(holder)
		bodies.append(body)
		authored_layers.append(body.layers)
	await process_frame
	for round_index in 3:
		var holder := holders[round_index]
		var body := bodies[round_index]
		overlay.show_meshes(holder, [body] as Array[GeometryInstance3D])
		overlay.set_opacity(holder, 0.7)
		await _physics_frames(1)
		if not overlay.is_active():
			_failures.append(
				"The overlay did not take round %d's outline, so the repeated case is "
				% (round_index + 1) + "unmeasured from there."
			)
			break
		# The room goes, the meshes stay alive: exactly the state a swap leaves for a frame.
		stage.remove_child(holder)
		await _physics_frames(1)
		if not overlay.get_meshes().is_empty():
			_failures.append(
				"Round %d of three left the overlay claiming %d mesh(es) whose room had left "
				% [round_index + 1, overlay.get_meshes().size()]
				+ "the tree (#475)."
			)
		if (body.layers & OutlineOverlay.MASK_LAYER) != 0:
			_failures.append(
				"Round %d of three left a detached mesh on the mask layer, so the surface "
				% (round_index + 1) + "would stay lit if its room came back."
			)
	for holder in holders:
		holder.free()
	stage.free()
	await _physics_frames(1)


## The same defect, reduced to the two frames that produce it, with no room content.
##
## The game's own window is one frame wide and depends on when the host frees the room, so
## an in-game case cannot be made to fail deterministically. This can: a cue's room is
## detached, the cue is freed a frame later, and the fade tween that was already running
## calls back into the overlay once in between - `HoverCue._exit_tree()` vs predelete, and
## a `set_opacity()` on a mesh that is already out of the tree. On the broken code the
## overlay keeps the detached mesh (and `_far_plane()` reads its transform, which the
## engine refuses); on the fixed code it has let go by the time the tween fires again.
func _check_cue_outliving_its_room() -> void:
	var holder := Node3D.new()
	root.add_child(holder)
	var body := MeshInstance3D.new()
	body.mesh = BoxMesh.new()
	holder.add_child(body)
	var camera := Camera3D.new()
	camera.current = true
	root.add_child(camera)
	var overlay := OutlineOverlay.for_node(self.root)
	await process_frame
	if overlay == null:
		_failures.append("No overlay could be made, so the detach case is unmeasured.")
		holder.free()
		camera.free()
		return
	overlay.show_meshes(holder, [body] as Array[GeometryInstance3D])
	# `show_meshes()` alone claims the meshes; the opacity the owner drives is what makes
	# them draw. Both are needed before detaching, or there is nothing to keep.
	overlay.set_opacity(holder, 0.7)
	if not overlay.is_active() or overlay.get_meshes().is_empty():
		_failures.append("The overlay did not take the outline, so the detach case is unmeasured.")
		holder.free()
		camera.free()
		return

	# The room goes: the mesh is detached, still a valid Object, still claimed.
	root.remove_child(holder)
	if not body.is_inside_tree() and is_instance_valid(body):
		# The fade that started in the old room ticks one more time.
		overlay.set_opacity(holder, 0.3)
		if not overlay.get_meshes().is_empty():
			_failures.append(
				"The overlay kept %d mesh(es) that had left the tree (#475)."
				% overlay.get_meshes().size()
			)
		if overlay.is_active():
			_failures.append(
				"The overlay was still drawing an outline for a room that had been detached."
			)
	holder.free()
	camera.free()


## The same per-frame watch as `_check_outline_across_swap`, but the marked meshes are
## the door being walked and the destination is chosen - so the corridor's glass entrance
## can be taken to the front yard (issue #475 acceptance: corridor <-> front yard) with
## the outline still fading in when the swap starts.
func _check_outline_walk_to(destination: StringName, label: String) -> void:
	var room := _host.get_current()
	if room == null:
		_failures.append("No room is loaded, so '%s' is unmeasured." % label)
		return
	var door := _exit_to(room, destination)
	if door == null:
		_failures.append(
			"'%s' is unreachable: %s has no exit to '%s'."
				% [label, room.location_id, destination]
		)
		return
	door.required_flag = &""
	var overlay := OutlineOverlay.for_node(_main)
	var meshes := door.get_outline_meshes()
	if overlay == null or meshes.is_empty():
		_failures.append("'%s' resolved no overlay or no meshes, so it is unmeasured." % label)
		return
	overlay.show_meshes(door, meshes)
	overlay.set_opacity(door, 0.7)
	await _physics_frames(1)
	if not overlay.is_active():
		_failures.append("'%s' never claimed the outline, so it is unmeasured." % label)
		return
	var claimed: Array[GeometryInstance3D] = []
	claimed.assign(meshes)
	var finished := [false]
	var runner := func() -> void:
		await _sequence._handle_exit(door)
		finished[0] = true
	runner.call()
	var worst := 0
	var frames := 0
	while frames < 900:
		worst = maxi(worst, _detached_held_of(overlay, claimed))
		frames += 1
		if finished[0] and _detached_held_of(overlay, claimed) == 0:
			break
		await process_frame
	if not finished[0]:
		_failures.append("The '%s' swap never finished." % label)
	if worst > 0:
		_failures.append(
			"The overlay kept %d detached mesh(es) during the %d-frame '%s' swap (#475)."
				% [worst, frames, label]
		)
	if _claimed_of(overlay, claimed) > 0:
		_failures.append("'%s' left the outgoing door's meshes claimed in the new room." % label)
	for mesh in claimed:
		if is_instance_valid(mesh) and (mesh.layers & OutlineOverlay.MASK_LAYER) != 0:
			_failures.append(
				"'%s' left a mesh of the room the player left on the mask layer." % label
			)
			break


## Two swaps back to back with an outline lit on each leg and no settling frames between
## them - the "door slammed twice" case. Each leg is watched every frame exactly like the
## single-swap case; what this adds is that the second swap starts while the first one's
## residue would still be observable if anything accumulated.
func _check_rapid_swaps_under_live_outline() -> void:
	# Boot lands us in the front yard after the corridor leg above; take the back-inside
	# door to the corridor and then the classroom door home, lighting each as we go.
	await _check_outline_walk_to(&"corridor", "rapid: front yard to corridor")
	await _check_outline_walk_to(&"classroom", "rapid: corridor to classroom")


## queue_free() the outlined target, let the frame end (the object is gone), then refresh
## the outline immediately: the prune must drop the freed key without reading it, the
## claim must go empty, and the overlay must stop drawing. This is the only case where
## `_marked` still holds an invalid key when `_live_meshes()` runs - the real swap prunes
## a detached-but-valid mesh a frame before the room is freed.
func _check_queue_free_then_immediate_refresh() -> void:
	var stage := Node3D.new()
	root.add_child(stage)
	var camera := Camera3D.new()
	camera.current = true
	stage.add_child(camera)
	await process_frame
	var overlay := OutlineOverlay.for_node(stage)
	if overlay == null:
		_failures.append("No overlay could be made, so the queue_free case is unmeasured.")
		stage.free()
		return
	var holder := Node3D.new()
	stage.add_child(holder)
	var body := MeshInstance3D.new()
	body.mesh = BoxMesh.new()
	holder.add_child(body)
	await process_frame
	overlay.show_meshes(holder, [body] as Array[GeometryInstance3D])
	overlay.set_opacity(holder, 0.7)
	await _physics_frames(1)
	if not overlay.is_active():
		_failures.append("The queue_free case never claimed the outline, so it is unmeasured.")
		holder.free()
		stage.free()
		return
	# The target is doomed but the fade continues one tick - the state the issue describes
	# as "destroyed during fade-out".
	body.queue_free()
	overlay.set_opacity(holder, 0.4)
	await process_frame
	# `body` is freed now; a refresh must survive the invalid key and let go.
	overlay.set_opacity(holder, 0.3)
	if not overlay.get_meshes().is_empty():
		_failures.append(
			"The overlay still claims %d mesh(es) after the outlined target was queue_freed (#475)."
				% overlay.get_meshes().size()
		)
	if overlay.is_active():
		_failures.append("The overlay still draws for a target that queue_free'd (#475).")
	holder.free()
	stage.free()
	await _physics_frames(1)


# --- helpers -----------------------------------------------------------------


## How many meshes the overlay is holding that have left the SceneTree.
func _detached_held(overlay: OutlineOverlay) -> int:
	return _detached_held_of(overlay, overlay.get_meshes())


## How many of `watched` the overlay is claiming while they are outside the tree.
func _detached_held_of(overlay: OutlineOverlay, watched: Array[GeometryInstance3D]) -> int:
	var claimed := overlay.get_meshes()
	var detached := 0
	for mesh in watched:
		if is_instance_valid(mesh) and claimed.has(mesh) and not mesh.is_inside_tree():
			detached += 1
	return detached


## How many of `watched` the overlay is still claiming at all.
func _claimed_of(overlay: OutlineOverlay, watched: Array[GeometryInstance3D]) -> int:
	var claimed := overlay.get_meshes()
	var still := 0
	for mesh in watched:
		if claimed.has(mesh):
			still += 1
	return still


# --- helpers -----------------------------------------------------------------


func _enter(id: StringName, label: String) -> bool:
	var room := _host.get_current()
	if room == null:
		_failures.append("No room is loaded, so '%s' is unmeasured." % label)
		return false
	var door := _exit_to(room, id)
	if door == null:
		_failures.append("'%s' is unreachable: %s has no exit to '%s'." % [label, room.location_id, id])
		return false
	door.required_flag = &""
	await _sequence._handle_exit(door)
	await _physics_frames(1)
	var now := _host.get_current()
	if now == null or now.location_id != id:
		_failures.append("'%s' did not arrive in '%s'." % [label, id])
		return false
	return true


func _exit_to(room: LocationRoot, id: StringName) -> LocationExit:
	for interactable in room.get_interactables():
		var exit := interactable as LocationExit
		if exit != null and not exit.is_milestone_end and exit.destination_id == id:
			return exit
	return null


func _first_exit(room: LocationRoot) -> LocationExit:
	for interactable in room.get_interactables():
		var exit := interactable as LocationExit
		if exit != null and not exit.is_milestone_end:
			return exit
	return null


func _physics_frames(count: int) -> void:
	for _index in count:
		await physics_frame
