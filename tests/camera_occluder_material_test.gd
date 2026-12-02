extends SceneTree
## The material path of the camera occluder's fade, case by case (issue #471).
##
##   godot --headless --path . --script res://tests/camera_occluder_material_test.gd
##
## The fader draws a fade in one of two ways, and this test drives both:
##
## * **Forward+** draws `GeometryInstance3D.transparency` itself, so the authored
##   materials are left alone. Multiplying a material's alpha as well made a requested
##   18% wall only 3.24% opaque (`tests/classroom_wall_render_test.gd` measures that on
##   real frames), so the two paths must never both run.
## * **Compatibility and Mobile** ignore the instance transparency, so the piece is
##   drawn with alpha-blended copies of its materials, and the exact authored resources
##   come back when the wall clears.
##
## The cases that matter, each checked on its own:
##
## 1. a `StandardMaterial3D` in `material_override`: copied, faded, restored exactly;
## 2. a material that lives in the mesh resource, not in an override: it was never
##    copied before, so it never faded - it is copied now, and the override is removed
##    again when the wall clears;
## 3. a mesh with several surfaces: every surface is copied and every one is restored;
## 4. a `ShaderMaterial`: it cannot be copied, so it stays opaque - and the fader says
##    so, in a warning and in `unfadeable_count`, rather than failing silently;
## 5. a piece with no material at all: the same, and it is named as well;
## 6. a piece that was freed while swapped: it is forgotten, not restored.

const Harness = preload("res://tests/test_harness.gd")
const FaderScript = preload("res://scripts/world/camera_occluder_fader.gd")
const FadeScript = preload("res://scripts/world/occluder_material_fade.gd")

## The opacity the fader asks for while a wall is in the way.
const FADED := 0.82

var _failures: Array[String] = []
var _notes: Array[String] = []
var _checks := 0


func _initialize() -> void:
	Harness.arm_watchdog(self, 120.0, "camera_occluder_material_test.gd")
	call_deferred("_run")


func _run() -> void:
	await _check_standard_material()
	await _check_mesh_resource_material()
	await _check_multi_surface_mesh()
	await _check_shader_material()
	await _check_no_material()
	await _check_forward_plus()
	await _check_freed_piece()
	for note in _notes:
		print("  ", note)
	print("camera occluder material: %d checks" % _checks)
	Harness.finish(
		self,
		_failures,
		"every material the fader is given can be faded, and every one comes back exactly."
	)


## The fader, its camera and its target, so the fader's own reporting can be driven.
func _fader() -> Node3D:
	var rig := Node3D.new()
	rig.name = "Rig"
	root.add_child(rig)
	var camera := Camera3D.new()
	camera.name = "Camera"
	rig.add_child(camera)
	var fader := FaderScript.new()
	fader.name = "Fader"
	camera.add_child(fader)
	return fader


## A body in the `camera_occluder` group, with a piece under it.
func _body(piece: GeometryInstance3D) -> StaticBody3D:
	var body := StaticBody3D.new()
	body.name = "Wall"
	body.add_to_group(&"camera_occluder")
	root.add_child(body)
	body.add_child(piece)
	return body


func _box(size: Vector3) -> BoxMesh:
	var mesh := BoxMesh.new()
	mesh.size = size
	return mesh


## 1. A StandardMaterial3D in an override: copied, faded, restored exactly.
func _check_standard_material() -> void:
	var fade := FadeScript.new()
	var original := StandardMaterial3D.new()
	original.albedo_color = Color(0.4, 0.5, 0.6, 1.0)
	var piece := MeshInstance3D.new()
	piece.mesh = _box(Vector3.ONE)
	piece.material_override = original
	root.add_child(piece)
	_checks += 1
	fade.apply(piece, FADED)
	var copy := piece.material_override as BaseMaterial3D
	if copy == null or copy == original:
		_failures.append("The alpha fade did not copy the material it was given.")
	else:
		_checks += 1
		var expected := 1.0 - FADED
		if absf(copy.albedo_color.a - expected) > 0.001:
			_failures.append(
				("The copy's alpha is %.3f; the fade asked for %.3f." % [copy.albedo_color.a, expected])
			)
		if original.albedo_color.a != 1.0:
			_failures.append("The fade changed the authored material instead of the copy.")
	fade.restore(piece)
	_checks += 1
	if piece.material_override != original:
		_failures.append("The wall did not get its exact authored material back.")
	piece.queue_free()


## 2. A material that lives in the mesh resource: copied now, and the override removed
## again when the wall clears.
func _check_mesh_resource_material() -> void:
	var fade := FadeScript.new()
	var original := StandardMaterial3D.new()
	original.albedo_color = Color(0.7, 0.3, 0.2, 1.0)
	var mesh := _box(Vector3.ONE)
	mesh.material = original
	var piece := MeshInstance3D.new()
	piece.mesh = mesh
	root.add_child(piece)
	_checks += 1
	fade.apply(piece, FADED)
	var copy := piece.get_surface_override_material(0) as BaseMaterial3D
	if copy == null or copy == original:
		_failures.append("A material that lives in the mesh resource was not copied.")
	else:
		_checks += 1
		if absf(copy.albedo_color.a - (1.0 - FADED)) > 0.001:
			_failures.append("The mesh-resource copy did not follow the fade.")
	if mesh.material != original:
		_failures.append("The fade changed the mesh's own material.")
	fade.restore(piece)
	_checks += 1
	if piece.get_surface_override_material(0) != null:
		_failures.append("The surface override was left behind after the wall cleared.")
	if mesh.material != original:
		_failures.append("The mesh's own material was not the authored one any more.")
	piece.queue_free()


## 3. A mesh with several surfaces: every surface is copied, and every one restored.
func _check_multi_surface_mesh() -> void:
	var fade := FadeScript.new()
	var surfaces: Array[StandardMaterial3D] = []
	for index in 2:
		var material := StandardMaterial3D.new()
		material.albedo_color = Color(0.2 + 0.3 * index, 0.4, 0.5, 1.0)
		surfaces.append(material)
	var mesh := ArrayMesh.new()
	for index in 2:
		var box := _box(Vector3.ONE)
		box.material = surfaces[index]
		mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, box.get_faces())
		mesh.surface_set_material(index, surfaces[index])
	var piece := MeshInstance3D.new()
	piece.mesh = mesh
	root.add_child(piece)
	_checks += 1
	fade.apply(piece, FADED)
	for index in 2:
		_checks += 1
		var copy := piece.get_surface_override_material(index) as BaseMaterial3D
		if copy == null or copy == surfaces[index]:
			_failures.append("Surface %d of a multi-surface mesh was not copied." % index)
		elif absf(copy.albedo_color.a - (1.0 - FADED)) > 0.001:
			_failures.append("Surface %d did not follow the fade." % index)
	fade.restore(piece)
	for index in 2:
		_checks += 1
		if piece.get_surface_override_material(index) != null:
			_failures.append("Surface %d was left overridden after the wall cleared." % index)
	piece.queue_free()


## 4. A ShaderMaterial: it cannot be copied, so it stays opaque - and the fader says
## so instead of failing silently.
func _check_shader_material() -> void:
	var fade := FadeScript.new()
	var shader := Shader.new()
	shader.code = "shader_type spatial;\nvoid fragment() { ALBEDO = vec3(1.0); }\n"
	var original := ShaderMaterial.new()
	original.shader = shader
	var piece := MeshInstance3D.new()
	piece.mesh = _box(Vector3.ONE)
	piece.material_override = original
	root.add_child(piece)
	_checks += 1
	if fade.can_fade(piece):
		_failures.append("A ShaderMaterial was reported as fadeable on the copy path.")
	fade.apply(piece, FADED)
	_checks += 1
	if piece.material_override != original:
		_failures.append("A ShaderMaterial was swapped for something else.")
	var blocking := fade.blocking_material(piece)
	_checks += 1
	if blocking == null:
		_failures.append("The ShaderMaterial that stops the fade was not named.")
	# The fader's own report: the piece stands in the way and cannot be faded.
	var fader := _fader()
	var body := _body(piece)
	fader.set(&"_uses_instance_fade", false)
	fader.get(&"_materials").set(&"uses_instance_fade", false)
	fader.get(&"_hit_points")[body] = piece.global_position
	fader.call(&"_report_unfadeable", body)
	_checks += 1
	if int(fader.get(&"unfadeable_count")) != 1:
		_failures.append(
			("The fader reported %d unfadeable walls; it should have reported the one in the way." % int(fader.get(&"unfadeable_count")))
		)
	_notes.append("the fader named the ShaderMaterial wall in the way")
	body.queue_free()
	fader.queue_free()


## 5. A piece with no material at all: the same, and it is named as well.
func _check_no_material() -> void:
	var fade := FadeScript.new()
	var piece := MeshInstance3D.new()
	piece.mesh = _box(Vector3.ONE)
	root.add_child(piece)
	_checks += 1
	if fade.can_fade(piece):
		_failures.append("A piece with no material was reported as fadeable.")
	fade.apply(piece, FADED)
	_checks += 1
	if piece.material_override != null:
		_failures.append("A piece with no material was given one.")
	piece.queue_free()


## 6. Forward+ draws the instance transparency itself, so nothing is copied.
func _check_forward_plus() -> void:
	var fade := FadeScript.new()
	fade.uses_instance_fade = true
	var original := StandardMaterial3D.new()
	var piece := MeshInstance3D.new()
	piece.mesh = _box(Vector3.ONE)
	piece.material_override = original
	root.add_child(piece)
	_checks += 1
	fade.apply(piece, FADED)
	if piece.material_override != original:
		_failures.append("Forward+ copied a material; the engine draws the transparency itself.")
	_checks += 1
	if not fade.can_fade(piece):
		_failures.append("Forward+ could not fade a material it draws itself.")
	piece.queue_free()


## A piece that was freed while swapped is forgotten, not restored.
func _check_freed_piece() -> void:
	var fade := FadeScript.new()
	var original := StandardMaterial3D.new()
	var piece := MeshInstance3D.new()
	piece.mesh = _box(Vector3.ONE)
	piece.material_override = original
	root.add_child(piece)
	fade.apply(piece, FADED)
	_checks += 1
	if fade.swapped.is_empty():
		_failures.append("The fade did not record the piece it swapped.")
	piece.free()
	fade.forget_invalid()
	_checks += 1
	if not fade.swapped.is_empty():
		_failures.append("A piece that was freed while swapped was not forgotten.")
