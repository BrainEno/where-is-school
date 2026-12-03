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
	var finished := [false]
	var runner := func() -> void:
		await _sequence._handle_exit(door)
		finished[0] = true
	runner.call()
	var worst := 0
	var frames := 0
	while frames < 900:
		var detached := _detached_held(overlay)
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
	if overlay.is_active():
		_failures.append("The outline of the room the player left was still drawn in the new one.")
	if not overlay.get_meshes().is_empty():
		_failures.append(
			"The overlay still claims %d mesh(es) after the room that owned them was replaced."
			% overlay.get_meshes().size()
		)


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


# --- helpers -----------------------------------------------------------------


## How many meshes the overlay is holding that have left the SceneTree.
func _detached_held(overlay: OutlineOverlay) -> int:
	var detached := 0
	for mesh in overlay.get_meshes():
		if is_instance_valid(mesh) and not mesh.is_inside_tree():
			detached += 1
	return detached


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
