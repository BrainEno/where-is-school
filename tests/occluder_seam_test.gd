extends SceneTree
## Hold the real fader on both sides of a seam, then leave both walls behind.
##
## A room's wall is often two bodies that meet at a seam. The ray from the camera
## crosses that seam, so it hits one body this tick and the other one the next tick.
## The seam is one wall, so it has to stay down through that handover: fading one side
## and letting the other come back is what made the wall in front of the player pulse.

const Harness = preload("res://tests/test_harness.gd")


func _initialize() -> void:
	Harness.arm_watchdog(self, 20.0, "occluder_seam_test.gd")
	call_deferred("_run")


## A wall body: a box collider and the mesh that draws it, in the `camera_occluder`
## group the fader looks for.
func _wall(x: float, material: StandardMaterial3D) -> MeshInstance3D:
	var body := StaticBody3D.new()
	body.position = Vector3(x, 1, 0)
	body.add_to_group("camera_occluder")
	var shape := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = Vector3(1.99, 3, .20)
	shape.shape = box
	body.add_child(shape)
	var visual := MeshInstance3D.new()
	var mesh := BoxMesh.new()
	mesh.size = box.size
	visual.mesh = mesh
	visual.material_override = material
	body.add_child(visual)
	root.add_child(body)
	return visual


## A wall that meets the seam wall at a right angle. The fader has to look at it, and
## it has to leave it alone: a corner is an edge, not a seam.
func _corner_wall(material: StandardMaterial3D) -> MeshInstance3D:
	var body := StaticBody3D.new()
	body.position = Vector3(-2.05, 1, 0)
	body.add_to_group("camera_occluder")
	var shape := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = Vector3(.10, 3, 6)
	shape.shape = box
	body.add_child(shape)
	var visual := MeshInstance3D.new()
	var mesh := BoxMesh.new()
	mesh.size = box.size
	visual.mesh = mesh
	visual.material_override = material
	body.add_child(visual)
	root.add_child(body)
	return visual


func _run() -> void:
	var check := Harness.Checker.new()
	var original := StandardMaterial3D.new()
	var west := _wall(-1, original)
	var east := _wall(1, original)
	var corner := _corner_wall(original)
	var target := Node3D.new()
	target.name = "RayTarget"
	root.add_child(target)
	var camera := Camera3D.new()
	root.add_child(camera)
	camera.position = Vector3(-.065, 2.4, 4)
	target.position = Vector3(-.065, 1, -3)
	var fader := CameraOccluderFader.new()
	fader.target_path = ^"../../RayTarget"
	fader.target_eye_height = 0.0
	fader.facing_reach = 0.0
	camera.add_child(fader)
	# The seam is one wall: the side the ray did not hit fades with the side it did.
	check.expect(await Harness.wait_until(func() -> bool:
		return west.transparency > .81 and east.transparency > .81, 2.0),
		"The seam did not fade both of its sides.")
	# Alternate easy, unambiguous ray hits a few centimetres either side of the joint.
	# On the old fader the west wall restores a step on every missed tick, while the
	# east wall repeatedly goes from opaque to one step faded and back to opaque.
	var worst_west := 1.0
	var worst_east := 1.0
	for i in 26:
		await physics_frame
		worst_west = minf(worst_west, west.transparency)
		worst_east = minf(worst_east, east.transparency)
		var x := -.065 if i % 2 else .065
		camera.position.x = x
		target.position.x = x
	await physics_frame
	worst_west = minf(worst_west, west.transparency)
	worst_east = minf(worst_east, east.transparency)
	check.expect(worst_west > .81 and worst_east > .81,
		"An alternating first blocker pulsed at the seam (minimum west %.3f, minimum east %.3f)." % [worst_west, worst_east])
	print("occlusion at seam: west minimum %.3f, east minimum %.3f" % [worst_west, worst_east])
	# The same seam, but the blocker changes hands only every tenth tick. The grace is
	# 0.10 s, so the wall that was skipped for longer than that used to start coming
	# back while the other one was still fading in - the seam pulsed once per handover,
	# with the player standing still. Both walls have to stay down through it.
	var slow_west := 1.0
	var slow_east := 1.0
	var slow_x := -.065
	for i in 40:
		await physics_frame
		slow_west = minf(slow_west, west.transparency)
		slow_east = minf(slow_east, east.transparency)
		if i % 10 == 0:
			slow_x = .065 if slow_x < 0.0 else -.065
		camera.position.x = slow_x
		target.position.x = slow_x
	await physics_frame
	slow_west = minf(slow_west, west.transparency)
	slow_east = minf(slow_east, east.transparency)
	check.expect(slow_west > .81 and slow_east > .81,
		(
			"A slow handover at the seam pulsed (minimum west %.3f, minimum east %.3f)."
			% [slow_west, slow_east]
		))
	print(
		(
			"slow handover at seam: west minimum %.3f, east minimum %.3f"
			% [slow_west, slow_east]
		)
	)
	camera.position.x = 3.5
	target.position.x = 3.5
	check.expect(await Harness.wait_until(func() -> bool:
		return west.transparency == 0.0 and east.transparency == 0.0, .85), "The grace kept an old wall faded after the camera moved away.")
	check.expect(west.material_override == original and east.material_override == original,
		"Cleared blockers did not get back their exact authored material.")
	# A wall that only meets the seam at a corner is a different wall: fading it with
	# the seam would take a wall down that never blocked the view.
	check.expect(corner.transparency == 0.0 and corner.material_override == original,
		"A wall that meets the seam at a corner was faded with it.")
	Harness.finish(self, check.failures, "alternating blockers stay stable at the seam and restore after clearing it.")
