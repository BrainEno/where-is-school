extends SceneTree
## Render regression for the whole occluder pipeline (#471), both shipping renderers.
## Run with a real renderer, both --rendering-method forward_plus and gl_compatibility;
## a headless run explicitly fails rather than pretending to have checked pixels.
##
## Two sections:
##
##   1. Material matrix - four walls a sightline can meet: StandardMaterial3D, a
##      spatial ShaderMaterial (the restroom/site-interior ink walls), a body drawing
##      two meshes with two different materials, and a mesh with no material at all.
##      The first three must match an authored 18% twin of the same wall,
##      rendered under the same renderer: blending and readback differ per
##      renderer (Forward+ blends in linear space, Compatibility does not), so a
##      hard-coded 0.18 is only true on one of them. The no-material wall fades
##      only where instance transparency exists (Forward+) - its reference is the
##      bare mesh at that transparency, because an authored twin draws a
##      different BRDF than the engine's default material; on Compatibility/
##      Mobile it must stay opaque AND the fader's `unfaded_count` must have
##      counted it - "cannot fade" reported, never silent.
##
##   2. Real locations - the two routes the owner's black walls came from: the
##      residential stairwell wall between camera and player, and the street passage
##      ceiling above a player seen from above. A cyan marker sits where the player
##      would stand; the control frame must hide it behind the wall, the fader frame
##      must reveal it. Both rays are asserted (first physics hit) to cross the very
##      body this issue fixed, so the pixels cannot pass on a different wall.
##
## CI passes --expect-renderer/--expect-driver (same rule as the classroom pixel
## test): a pixel verdict must name the renderer it measured, because Godot falls
## back from Vulkan to OpenGL on its own.

const Harness = preload("res://tests/test_harness.gd")
const FaderScript = preload("res://scripts/world/camera_occluder_fader.gd")

const EXPECTED_OPACITY := 0.18
const BLANK_RANGE := 0.15
const MARKER_CYAN := Color(0.0, 1.0, 1.0)
## Cyan-dominant: green and blue both clearly above red. Brick, concrete and dusk
## light never satisfy both at once.
const CYAN_MARGIN := 0.15

var _out := "res://build/classroom-evidence/occluder-fade"
var _expect_renderer := ""
var _expect_driver := ""
var _failures: Array[String] = []
var _facts: Array[String] = []


func _initialize() -> void:
	Harness.arm_watchdog(self, 300.0, "occluder_fade_render_test.gd")
	for argument in OS.get_cmdline_user_args():
		if argument.begins_with("--output="):
			_out = argument.trim_prefix("--output=")
		elif argument.begins_with("--expect-renderer="):
			_expect_renderer = argument.trim_prefix("--expect-renderer=")
		elif argument.begins_with("--expect-driver="):
			_expect_driver = argument.trim_prefix("--expect-driver=")
	call_deferred("_run")


func _run() -> void:
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(_out))
	_check_renderer()
	if DisplayServer.get_name() == "headless":
		_failures.append("Pixel assertions require a window/real renderer, not --headless.")
		_write_result()
		Harness.finish(self, _failures, "")
		return
	Harness.ensure_state_autoloads(self)
	await _material_matrix()
	await _route(
		"residential stairwell",
		"res://scenes/locations/residential/residential.tscn",
		Vector3(-22.2, 2.5, 16.0),
		Vector3(-22.2, 1.0, 10.8),
		Vector3(-22.2, 0.7115, 9.8),
		"StairwellWallNorth"
	)
	await _route(
		"street passage ceiling",
		"res://scenes/locations/street/street.tscn",
		Vector3(10.5, 8.0, -38.6),
		Vector3(10.5, 1.6, -39.3),
		# Feet on the passage floor (its box top is y=1.6): at y=0.5 the marker
		# sat *inside* the floor slab and no fade could ever reveal it.
		Vector3(10.5, 1.6, -39.3),
		"PassageCeiling"
	)
	_write_result()
	(
		Harness
		. finish(
			self,
			_failures,
			"every occluder material fades, unfadeable ones are counted, and both located routes reveal the player marker."
		)
	)


## Section 1: the material matrix, one control/reference/fader trio per case.
func _material_matrix() -> void:
	var cases: Array[Dictionary] = [
		{"name": "standard", "kind": "base"},
		{"name": "shader", "kind": "shader"},
		{"name": "multi_mesh", "kind": "multi"},
		{"name": "no_material", "kind": "none"},
	]
	for case in cases:
		Harness.stage = "material matrix " + String(case["name"])
		var control := _fixture(false, String(case["kind"]))
		# The same wall authored at 18% opacity: what a real fade must look like
		# under this renderer, whatever space it blends and reads back in (#471).
		var reference := _fixture(false, String(case["kind"]), EXPECTED_OPACITY)
		var faded := _fixture(true, String(case["kind"]))
		for _index in 35:
			await physics_frame
		await RenderingServer.frame_post_draw
		var control_image := control.get_texture().get_image()
		var reference_image := reference.get_texture().get_image()
		var faded_image := faded.get_texture().get_image()
		var control_mean := _centre_mean(control_image)
		var reference_mean := _centre_mean(reference_image)
		var faded_mean := _centre_mean(faded_image)
		for pair: Array in [["control", control_image], ["fader", faded_image]]:
			var spread := _brightness_range(pair[1] as Image)
			if spread < BLANK_RANGE:
				_failures.append(
					"The %s frame of %s is blank (range %.5f)." % [pair[0], case["name"], spread]
				)
		var fader := faded.get_node("Fixture/Camera/Fader") as CameraOccluderFader
		var instance_fade := RenderingServer.get_current_rendering_method() == "forward_plus"
		var must_fade := String(case["kind"]) != "none" or instance_fade
		if must_fade:
			var error := absf(faded_mean - reference_mean)
			_facts.append(
				(
					"%s_control=%.5f reference=%.5f faded=%.5f error=%.5f"
					% [case["name"], control_mean, reference_mean, faded_mean, error]
				)
			)
			if control_mean < 0.1 or control_mean > 1.05:
				_failures.append(
					(
						"The %s control wall is not a usable rendered frame (%.5f)."
						% [case["name"], control_mean]
					)
				)
			if error > 0.05:
				(
					_failures
					. append(
						(
							"The %s wall did not fade to 18%% (control %.5f, reference %.5f, faded %.5f)."
							% [case["name"], control_mean, reference_mean, faded_mean]
						)
					)
				)
		else:
			_facts.append(
				(
					"%s_control=%.5f faded=%.5f unfaded=%d"
					% [case["name"], control_mean, faded_mean, fader.unfaded_count]
				)
			)
			if absf(faded_mean - control_mean) > 0.05:
				(
					_failures
					. append(
						(
							"The no-material wall changed on Compatibility (%.5f -> %.5f); the fade path should have refused it."
							% [control_mean, faded_mean]
						)
					)
				)
			if fader.unfaded_count < 1:
				(
					_failures
					. append(
						"The no-material wall was skipped without being counted; an unfadeable wall must be reported (#471)."
					)
				)
		control.queue_free()
		reference.queue_free()
		faded.queue_free()
		await process_frame
		await process_frame


## Section 2: a located route - control hides the cyan marker, the fader reveals it,
## and the physics ray's first hit is the body this issue is about.
func _route(
	label: String,
	scene_path: String,
	camera_at: Vector3,
	aim_at: Vector3,
	marker_at: Vector3,
	expected_body: String
) -> void:
	Harness.stage = "route " + label
	var viewports: Array[SubViewport] = []
	var images: Array[Image] = []
	var marker_screen := Vector2.ZERO
	for use_fader in [false, true]:
		var viewport := _route_viewport("RouteControl" if not use_fader else "RouteFader")
		viewports.append(viewport)
		var location := (load(scene_path) as PackedScene).instantiate()
		# The bake is navigation, not pixels; the frames below only need the meshes.
		if location.get("bake_on_ready") != null:
			location.set("bake_on_ready", false)
		viewport.add_child(location)
		var marker := _marker()
		marker.position = marker_at
		viewport.add_child(marker)
		var camera := Camera3D.new()
		camera.name = "Camera"
		camera.position = camera_at
		viewport.add_child(camera)
		camera.look_at(aim_at, Vector3.UP)
		camera.current = true
		if use_fader:
			var fader := FaderScript.new() as CameraOccluderFader
			fader.name = "Fader"
			# The fader is a child of the camera, so the marker is two levels up
			# from it - "../Marker" would look for a child of the camera and never
			# resolve, silently disabling the fade this route exists to prove.
			fader.target_path = NodePath("../../Marker")
			camera.add_child(fader)
		for _index in 35:
			await physics_frame
		await RenderingServer.frame_post_draw
		# Where the marker really lands in this frame: the cyan verdict samples the
		# marker's own footprint, not the image centre, so aiming beside it (or a
		# roll from a steep look_at) cannot pass on background pixels.
		marker_screen = camera.unproject_position(marker_at)
		# The ray this issue is about: camera to the marker's eye. Its first body has
		# to be the wall this route is named for, or the pixels would prove another.
		var space := camera.get_world_3d().direct_space_state
		var eye := marker_at + Vector3.UP * 1.1
		var query := PhysicsRayQueryParameters3D.create(camera_at, eye)
		query.collide_with_areas = false
		var hit := space.intersect_ray(query)
		var first := "(none)"
		if not hit.is_empty():
			var collider := hit["collider"] as Node
			first = collider.name if collider != null else "(none)"
		if first != expected_body:
			_failures.append(
				(
					"The %s ray hits '%s', not %s; the pixels would prove another wall."
					% [label, first, expected_body]
				)
			)
		var image := viewport.get_texture().get_image()
		images.append(image)
		if _brightness_range(image) < BLANK_RANGE:
			_failures.append(
				"The %s %s frame is blank." % [label, "fader" if use_fader else "control"]
			)
		var tag := label.replace(" ", "_") + ("_fader" if use_fader else "_control")
		if image != null and not image.is_empty():
			image.save_png(ProjectSettings.globalize_path(_out.path_join(tag + ".png")))
	var control_image := images[0]
	var fader_image := images[1]
	var control_rgb := _rgb_at(control_image, marker_screen)
	var fader_rgb := _rgb_at(fader_image, marker_screen)
	var control_cyan := _cyan_share(control_rgb)
	var fader_cyan := _cyan_share(fader_rgb)
	(
		_facts
		. append(
			(
				"route_%s control=(%.3f,%.3f,%.3f) fader=(%.3f,%.3f,%.3f)"
				% [
					label.replace(" ", "_"),
					control_rgb.r,
					control_rgb.g,
					control_rgb.b,
					fader_rgb.r,
					fader_rgb.g,
					fader_rgb.b,
				]
			)
		)
	)
	if control_cyan:
		_failures.append(
			(
				"The %s control frame shows the marker through the wall; nothing was occluding it."
				% label
			)
		)
	if not fader_cyan:
		_failures.append(
			(
				"The %s fader frame still hides the marker; %s did not fade (#471)."
				% [label, expected_body]
			)
		)
	for viewport in viewports:
		viewport.queue_free()
	await process_frame
	await process_frame


func _route_viewport(viewport_name: String) -> SubViewport:
	var viewport := SubViewport.new()
	viewport.name = viewport_name
	viewport.size = Vector2i(256, 256)
	viewport.own_world_3d = true
	viewport.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	root.add_child(viewport)
	return viewport


func _marker() -> MeshInstance3D:
	var marker := MeshInstance3D.new()
	marker.name = "Marker"
	var box := BoxMesh.new()
	box.size = Vector3(0.6, 0.6, 0.6)
	marker.mesh = box
	var material := StandardMaterial3D.new()
	material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	material.albedo_color = MARKER_CYAN
	marker.material_override = material
	return marker


## One control/reference/fader piece: a white wall across the sightline of an
## orthographic camera, drawn with `kind` material(s), at `opacity` when a reference
## frame is asked for, and (when asked) the real fader on the camera.
func _fixture(use_fader: bool, kind: String, opacity: float = 1.0) -> SubViewport:
	var viewport := SubViewport.new()
	var tag := "Control_"
	if use_fader:
		tag = "Faded_"
	elif opacity < 1.0:
		tag = "Reference_"
	viewport.name = tag + kind
	viewport.size = Vector2i(256, 256)
	viewport.own_world_3d = true
	viewport.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	root.add_child(viewport)
	var fixture := Node3D.new()
	fixture.name = "Fixture"
	viewport.add_child(fixture)
	var world_environment := WorldEnvironment.new()
	var environment := Environment.new()
	environment.background_mode = Environment.BG_COLOR
	environment.background_color = Color.BLACK
	environment.tonemap_mode = Environment.TONE_MAPPER_LINEAR
	world_environment.environment = environment
	fixture.add_child(world_environment)
	var sun := DirectionalLight3D.new()
	sun.rotation_degrees = Vector3(-45.0, 30.0, 0.0)
	sun.light_energy = 1.0
	fixture.add_child(sun)
	var camera := Camera3D.new()
	camera.name = "Camera"
	camera.projection = Camera3D.PROJECTION_ORTHOGONAL
	camera.size = 4.0
	camera.position = Vector3(0.0, 1.1, 4.0)
	fixture.add_child(camera)
	camera.look_at(Vector3(0.0, 1.1, 0.0), Vector3.UP)
	camera.current = true
	var wall := StaticBody3D.new()
	wall.name = "Wall"
	wall.position = Vector3(0.0, 1.1, 2.0)
	if use_fader:
		wall.add_to_group("camera_occluder")
	fixture.add_child(wall)
	var box := BoxMesh.new()
	box.size = Vector3(2.8, 2.8, 0.1)
	match kind:
		"multi":
			for half in [-0.7, 0.7]:
				var piece := MeshInstance3D.new()
				piece.name = "Left" if half < 0.0 else "Right"
				var half_box := BoxMesh.new()
				half_box.size = Vector3(1.4, 2.8, 0.1)
				piece.mesh = half_box
				piece.position = Vector3(half, 0.0, 0.0)
				piece.material_override = (
					_white_base(opacity) if half < 0.0 else _white_shader_material(opacity)
				)
				wall.add_child(piece)
		"shader":
			var mesh := MeshInstance3D.new()
			mesh.name = "Mesh"
			mesh.mesh = box
			mesh.material_override = _white_shader_material(opacity)
			wall.add_child(mesh)
		"none":
			var bare := MeshInstance3D.new()
			bare.name = "Mesh"
			bare.mesh = box
			# The control keeps the bare mesh - that is the case under test. The
			# reference is that same bare mesh at the instance transparency the
			# fader sets: an authored-material twin would draw a different BRDF
			# than the engine's default material (#471).
			if opacity < 1.0:
				bare.transparency = 1.0 - opacity
			wall.add_child(bare)
		_:
			var base_mesh := MeshInstance3D.new()
			base_mesh.name = "Mesh"
			base_mesh.mesh = box
			base_mesh.material_override = _white_base(opacity)
			wall.add_child(base_mesh)
	var collision := CollisionShape3D.new()
	var shape := BoxShape3D.new()
	shape.size = box.size
	collision.shape = shape
	wall.add_child(collision)
	if use_fader:
		var fader := FaderScript.new() as CameraOccluderFader
		fader.name = "Fader"
		fader.faded_transparency = 1.0 - EXPECTED_OPACITY
		camera.add_child(fader)
	return viewport


func _white_base(opacity: float = 1.0) -> StandardMaterial3D:
	var material := StandardMaterial3D.new()
	material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	material.albedo_color = Color(1.0, 1.0, 1.0, opacity)
	if opacity < 1.0:
		material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	return material


## The ink-wall shape: a spatial shader that never writes ALPHA - exactly what the
## injected wis_fade_alpha copy has to reach on Compatibility (#471). A reference
## frame writes a constant ALPHA instead, so it *is* an 18% wall.
func _white_shader_material(opacity: float = 1.0) -> ShaderMaterial:
	var shader := Shader.new()
	var fragment := "void fragment() {\n\tALBEDO = vec3(1.0);\n}\n"
	if opacity < 1.0:
		fragment = ("void fragment() {\n\tALBEDO = vec3(1.0);\n\tALPHA = %.4f;\n}\n" % opacity)
	shader.code = "shader_type spatial;\nrender_mode unshaded;\n\n" + fragment
	var material := ShaderMaterial.new()
	material.shader = shader
	return material


func _centre_rgb(image: Image) -> Color:
	if image == null or image.is_empty():
		_failures.append("The viewport did not produce an image.")
		return Color.BLACK
	var value := Color(0, 0, 0)
	for y in range(112, 144):
		for x in range(112, 144):
			var pixel := image.get_pixel(x, y)
			value.r += pixel.r
			value.g += pixel.g
			value.b += pixel.b
	return Color(value.r / 1024.0, value.g / 1024.0, value.b / 1024.0)


## Mean colour of a 16 x 16 window around `centre` - the marker's own footprint
## when sampled at its projected position - clamped into the image.
func _rgb_at(image: Image, centre: Vector2) -> Color:
	if image == null or image.is_empty():
		_failures.append("The viewport did not produce an image.")
		return Color.BLACK
	var half := 8
	var cx := clampi(int(round(centre.x)), half, image.get_width() - half - 1)
	var cy := clampi(int(round(centre.y)), half, image.get_height() - half - 1)
	var value := Color(0, 0, 0)
	for y in range(cy - half, cy + half):
		for x in range(cx - half, cx + half):
			var pixel := image.get_pixel(x, y)
			value.r += pixel.r
			value.g += pixel.g
			value.b += pixel.b
	return Color(value.r / 256.0, value.g / 256.0, value.b / 256.0)


func _centre_mean(image: Image) -> float:
	var rgb := _centre_rgb(image)
	return (rgb.r + rgb.g + rgb.b) / 3.0


func _cyan_share(rgb: Color) -> bool:
	return rgb.g > rgb.r + CYAN_MARGIN and rgb.b > rgb.r + CYAN_MARGIN


## Brightness spread of a coarse 32 x 32 resample: low means one flat colour.
func _brightness_range(image: Image) -> float:
	if image == null or image.is_empty():
		return 0.0
	var sample := image.duplicate() as Image
	sample.resize(32, 32, Image.INTERPOLATE_BILINEAR)
	var lowest := 1.0
	var highest := 0.0
	for y in sample.get_height():
		for x in sample.get_width():
			var pixel := sample.get_pixel(x, y)
			var value := (pixel.r + pixel.g + pixel.b) / 3.0
			lowest = minf(lowest, value)
			highest = maxf(highest, value)
	return highest - lowest


## Fails unless the renderer and driver actually running are the ones this run was
## asked to measure. Never switches renderer itself; it only reports what Godot started.
func _check_renderer() -> void:
	var method := RenderingServer.get_current_rendering_method()
	var driver := _driver_name()
	print(
		(
			"OCCLUDER_FADE_RENDERER method=%s driver=%s display=%s adapter=%s"
			% [method, driver, DisplayServer.get_name(), RenderingServer.get_video_adapter_name()]
		)
	)
	if _expect_renderer.is_empty() or _expect_driver.is_empty():
		_failures.append(
			"No --expect-renderer/--expect-driver given; a pixel verdict must name its renderer."
		)
	if not _expect_renderer.is_empty() and method != _expect_renderer:
		_failures.append(
			(
				"The renderer is '%s', not the expected '%s' (Godot may have fallen back)."
				% [method, _expect_renderer]
			)
		)
	if not _expect_driver.is_empty() and driver != _expect_driver:
		_failures.append(
			"The rendering driver is '%s', not the expected '%s'." % [driver, _expect_driver]
		)


func _driver_name() -> String:
	if RenderingServer.has_method("get_current_rendering_driver_name"):
		return String(RenderingServer.call("get_current_rendering_driver_name"))
	return ""


func _write_result() -> void:
	var path := ProjectSettings.globalize_path(_out.path_join("RESULT.txt"))
	var file := FileAccess.open(path, FileAccess.WRITE)
	if file == null:
		_failures.append("Could not write %s." % path)
		return
	file.store_line("engine=" + Engine.get_version_info().string)
	file.store_line("renderer=" + RenderingServer.get_current_rendering_method())
	file.store_line("driver=" + _driver_name())
	file.store_line("expected_renderer=" + _expect_renderer)
	file.store_line("expected_driver=" + _expect_driver)
	file.store_line("display=" + DisplayServer.get_name())
	file.store_line("adapter=" + RenderingServer.get_video_adapter_name())
	for fact in _facts:
		file.store_line(fact)
	for failure in _failures:
		file.store_line("failure=" + failure)
	file.store_line("verdict=" + ("PASS" if _failures.is_empty() else "FAIL"))
	file.close()
