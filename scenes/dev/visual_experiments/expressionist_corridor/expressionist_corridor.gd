extends Node3D
## Dev-only visual experiment: Expressionist 1F Corridor overhaul.
##
## Non-destructively instances corridor.tscn and replaces its smooth Toon
## materials and flat lighting with procedural oil-painting brushwork, impasto
## normal relief, cold blue-grey window shafts, magenta/pink-violet washes,
## crimson floor smears, and deep purple-black shadows.

const CORRIDOR_SCENE_PATH := "res://scenes/locations/corridor/corridor.tscn"
const MATERIALS_SCRIPT := preload(
	"res://scenes/dev/visual_experiments/expressionist_corridor/expressionist_materials.gd"
)
const POST_SHADER := preload(
	"res://scenes/dev/visual_experiments/expressionist_corridor/shaders/expressionist_post.gdshader"
)

const CAMERA_PRESETS: Array[Dictionary] = [
	{
		"name": "1: Diorama (In-Game Angle)",
		"pos": Vector3(2.8, 5.4, 7.2),
		"target": Vector3(-0.3, 0.9, -4.5),
		"fov": 34.0,
		"ceiling": false,
	},
	{
		"name": "2: Corridor Perspective (Wide)",
		"pos": Vector3(-0.35, 1.80, 4.8),
		"target": Vector3(0.0, 1.30, -8.0),
		"fov": 48.0,
		"ceiling": true,
	},
	{
		"name": "3: Window Light & Floor (Oblique)",
		"pos": Vector3(-1.35, 1.60, 2.2),
		"target": Vector3(1.35, 1.15, -4.5),
		"fov": 52.0,
		"ceiling": true,
	},
	{
		"name": "4: Noticeboard & Plaster Close-Up",
		"pos": Vector3(0.65, 1.45, -0.45),
		"target": Vector3(-1.95, 1.15, -2.5),
		"fov": 45.0,
		"ceiling": true,
	},
	{
		"name": "5: Free-Fly (WASD + Q/E + RMB)",
		"pos": Vector3(-0.4, 1.7, 3.6),
		"target": Vector3(0.4, 1.3, -4.0),
		"fov": 50.0,
		"ceiling": true,
	},
]

var _corridor: Node3D
var _materials: RefCounted
var _camera: Camera3D
var _expr_rig: Node3D
var _expr_env_node: WorldEnvironment
var _ceiling_mesh: MeshInstance3D
var _post_layer: CanvasLayer
var _post_rect: ColorRect
var _hud_layer: CanvasLayer
var _hud_label: Label

var _orig_env_nodes: Array[WorldEnvironment] = []
var _orig_lights: Array[Light3D] = []

var _expressionist_on: bool = true
var _post_on: bool = true
var _ceiling_on: bool = true
var _preset_idx: int = 1
var _yaw: float = 0.0
var _pitch: float = 0.0
var _rmb_held: bool = false
var _bound_mesh_count: int = 0


func _ready() -> void:
	_setup_corridor()
	_setup_camera()
	_setup_expressionist_rig()
	_setup_ceiling_canopy()
	_setup_post_process()
	_setup_hud()
	apply_preset(_preset_idx)
	set_expressionist_mode(true)


func apply_preset(idx: int) -> void:
	_preset_idx = clampi(idx, 0, CAMERA_PRESETS.size() - 1)
	var preset: Dictionary = CAMERA_PRESETS[_preset_idx]
	_camera.fov = float(preset["fov"])
	_camera.look_at_from_position(preset["pos"] as Vector3, preset["target"] as Vector3, Vector3.UP)
	var euler: Vector3 = _camera.rotation
	_pitch = euler.x
	_yaw = euler.y
	_ceiling_on = bool(preset["ceiling"])
	_sync_ceiling_visibility()
	_refresh_hud()


func set_expressionist_mode(enabled: bool) -> void:
	_expressionist_on = enabled
	_materials.call("set_expressionist_enabled", enabled)
	_expr_rig.visible = enabled
	if _expr_env_node != null:
		_expr_env_node.environment = _build_expressionist_environment() if enabled else null
	for env_node in _orig_env_nodes:
		if is_instance_valid(env_node):
			env_node.process_mode = Node.PROCESS_MODE_DISABLED if enabled else Node.PROCESS_MODE_INHERIT
			if env_node.has_meta(&"orig_env"):
				env_node.environment = null if enabled else (env_node.get_meta(&"orig_env") as Environment)
	for light in _orig_lights:
		if is_instance_valid(light):
			light.visible = not enabled
	_post_layer.visible = enabled and _post_on
	_sync_ceiling_visibility()
	_refresh_hud()


func set_post_enabled(enabled: bool) -> void:
	_post_on = enabled
	_post_layer.visible = _expressionist_on and _post_on
	_refresh_hud()


func set_hud_visible(visible_flag: bool) -> void:
	if _hud_layer != null:
		_hud_layer.visible = visible_flag


func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventKey and event.pressed and not event.echo:
		var key_ev := event as InputEventKey
		match key_ev.keycode:
			KEY_1:
				apply_preset(0)
			KEY_2:
				apply_preset(1)
			KEY_3:
				apply_preset(2)
			KEY_4:
				apply_preset(3)
			KEY_5:
				apply_preset(4)
			KEY_M, KEY_SPACE:
				set_expressionist_mode(not _expressionist_on)
			KEY_P:
				set_post_enabled(not _post_on)
			KEY_C:
				_ceiling_on = not _ceiling_on
				_sync_ceiling_visibility()
				_refresh_hud()
			KEY_H:
				set_hud_visible(not _hud_layer.visible)
	elif event is InputEventMouseButton:
		var mb := event as InputEventMouseButton
		if mb.button_index == MOUSE_BUTTON_RIGHT:
			_rmb_held = mb.pressed
	elif event is InputEventMouseMotion and _rmb_held:
		var mm := event as InputEventMouseMotion
		_yaw -= mm.relative.x * 0.0045
		_pitch = clampf(_pitch - mm.relative.y * 0.0045, -1.35, 1.35)
		_camera.rotation = Vector3(_pitch, _yaw, 0.0)


func _process(delta: float) -> void:
	if _preset_idx != 4:
		return
	var move := Vector3.ZERO
	if Input.is_key_pressed(KEY_W):
		move -= _camera.global_basis.z
	if Input.is_key_pressed(KEY_S):
		move += _camera.global_basis.z
	if Input.is_key_pressed(KEY_A):
		move -= _camera.global_basis.x
	if Input.is_key_pressed(KEY_D):
		move += _camera.global_basis.x
	if Input.is_key_pressed(KEY_E):
		move += Vector3.UP
	if Input.is_key_pressed(KEY_Q):
		move -= Vector3.UP
	if move.length_squared() > 0.001:
		var speed: float = 7.5 if Input.is_key_pressed(KEY_SHIFT) else 3.4
		_camera.global_position += move.normalized() * speed * delta


func _setup_corridor() -> void:
	var packed: PackedScene = load(CORRIDOR_SCENE_PATH) as PackedScene
	_corridor = packed.instantiate() as Node3D
	add_child(_corridor)

	for cam in _corridor.find_children("*", "Camera3D", true, false):
		if cam is Camera3D:
			(cam as Camera3D).current = false
	for env_n in _corridor.find_children("*", "WorldEnvironment", true, false):
		if env_n is WorldEnvironment:
			var we := env_n as WorldEnvironment
			we.set_meta(&"orig_env", we.environment)
			_orig_env_nodes.append(we)
	for l_node in _corridor.find_children("*", "Light3D", true, false):
		if l_node is Light3D:
			_orig_lights.append(l_node as Light3D)
	for aud in _corridor.find_children("*", "AudioStreamPlayer", true, false):
		if aud is AudioStreamPlayer:
			(aud as AudioStreamPlayer).stop()
	var haze := _corridor.get_node_or_null("StenchHaze")
	if haze is Node3D:
		(haze as Node3D).visible = false

	_materials = MATERIALS_SCRIPT.new()
	_bound_mesh_count = int(_materials.call("bind_corridor", _corridor))


func _setup_camera() -> void:
	_camera = Camera3D.new()
	_camera.name = "DevCamera"
	_camera.current = true
	_camera.near = 0.08
	_camera.far = 160.0
	add_child(_camera)


func _setup_expressionist_rig() -> void:
	_expr_rig = Node3D.new()
	_expr_rig.name = "ExpressionistLighting"
	add_child(_expr_rig)

	_expr_env_node = WorldEnvironment.new()
	_expr_env_node.name = "ExpressionistWorldEnvironment"
	_expr_env_node.environment = _build_expressionist_environment()
	_expr_rig.add_child(_expr_env_node)

	# Primary cold blue-grey daylight raking diagonally from the east windows.
	var sun := DirectionalLight3D.new()
	sun.name = "ColdWindowSun"
	sun.light_color = Color(0.62, 0.80, 1.0)
	sun.light_energy = 2.35
	sun.shadow_enabled = true
	sun.shadow_blur = 1.6
	sun.shadow_bias = 0.03
	sun.rotation_degrees = Vector3(-26.0, 68.0, 0.0)
	_expr_rig.add_child(sun)

	# Localized cold blue-grey window spill pools cutting diagonally across floor & west wall.
	var window_zs: Array[float] = [1.8, -2.8, -7.8, -13.5]
	for i in range(window_zs.size()):
		var spot := SpotLight3D.new()
		spot.name = "WindowSpill_%d" % i
		spot.light_color = Color(0.56, 0.76, 0.98)
		spot.light_energy = 4.2
		spot.spot_range = 10.5
		spot.spot_angle = 44.0
		spot.spot_attenuation = 1.25
		spot.shadow_enabled = i < 2
		spot.shadow_blur = 1.8
		var z_pos: float = window_zs[i]
		_expr_rig.add_child(spot)
		spot.look_at_from_position(
			Vector3(2.35, 2.05, z_pos),
			Vector3(-1.85, 0.35, z_pos - 1.5),
			Vector3.UP
		)

	# Dusty rose-lavender bounce along the corridor without neon oversaturation.
	var bounce_positions: Array[Vector3] = [
		Vector3(-0.4, 2.35, 2.2),
		Vector3(-0.5, 2.35, -5.2),
		Vector3(-0.4, 2.35, -13.0),
	]
	for i in range(bounce_positions.size()):
		var omni := OmniLight3D.new()
		omni.name = "MagentaBounce_%d" % i
		omni.light_color = Color(0.76, 0.52, 0.64)
		omni.light_energy = 0.50
		omni.omni_range = 9.0
		omni.omni_attenuation = 1.45
		omni.position = bounce_positions[i]
		_expr_rig.add_child(omni)

	# Haunting deep crimson-amber glow at the far north end for depth contrast.
	var far_accent := OmniLight3D.new()
	far_accent.name = "FarCrimsonAccent"
	far_accent.light_color = Color(0.88, 0.24, 0.22)
	far_accent.light_energy = 1.35
	far_accent.omni_range = 12.5
	far_accent.omni_attenuation = 1.3
	far_accent.position = Vector3(0.0, 2.2, -21.5)
	_expr_rig.add_child(far_accent)


func _build_expressionist_environment() -> Environment:
	var env := Environment.new()
	var sky := Sky.new()
	var sky_mat := ProceduralSkyMaterial.new()
	sky_mat.sky_top_color = Color(0.14, 0.11, 0.19)
	sky_mat.sky_horizon_color = Color(0.42, 0.29, 0.38)
	sky_mat.ground_bottom_color = Color(0.08, 0.06, 0.12)
	sky_mat.ground_horizon_color = Color(0.28, 0.22, 0.32)
	sky.sky_material = sky_mat
	env.background_mode = Environment.BG_SKY
	env.sky = sky

	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color = Color(0.30, 0.18, 0.29)
	env.ambient_light_energy = 0.44

	env.tonemap_mode = Environment.TONE_MAPPER_FILMIC
	env.tonemap_exposure = 1.12
	env.tonemap_white = 4.2

	env.glow_enabled = true
	env.glow_intensity = 0.42
	env.glow_strength = 0.68
	env.glow_bloom = 0.16
	env.glow_hdr_threshold = 0.94

	env.fog_enabled = true
	env.fog_mode = Environment.FOG_MODE_DEPTH
	env.fog_light_color = Color(0.19, 0.13, 0.21)
	env.fog_light_energy = 0.58
	env.fog_density = 0.022
	env.fog_depth_begin = 5.5
	env.fog_depth_end = 44.0

	env.adjustment_enabled = true
	env.adjustment_brightness = 1.03
	env.adjustment_contrast = 1.14
	env.adjustment_saturation = 1.06
	return env


func _setup_ceiling_canopy() -> void:
	_ceiling_mesh = MeshInstance3D.new()
	_ceiling_mesh.name = "EyeLevelPaintedCeiling"
	var quad := BoxMesh.new()
	quad.size = Vector3(4.5, 0.14, 36.5)
	_ceiling_mesh.mesh = quad
	_ceiling_mesh.position = Vector3(0.0, 3.28, -10.5)
	_ceiling_mesh.material_override = _materials.call("get_material", "ceiling") as Material
	_ceiling_mesh.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON
	add_child(_ceiling_mesh)


func _sync_ceiling_visibility() -> void:
	if _ceiling_mesh != null:
		_ceiling_mesh.visible = _expressionist_on and _ceiling_on


func _setup_post_process() -> void:
	_post_layer = CanvasLayer.new()
	_post_layer.name = "ExpressionistPostLayer"
	_post_layer.layer = 2
	add_child(_post_layer)

	_post_rect = ColorRect.new()
	_post_rect.set_anchors_preset(Control.PRESET_FULL_RECT)
	_post_rect.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var post_mat := ShaderMaterial.new()
	post_mat.shader = POST_SHADER
	_post_rect.material = post_mat
	_post_layer.add_child(_post_rect)


func _setup_hud() -> void:
	_hud_layer = CanvasLayer.new()
	_hud_layer.name = "DevHUD"
	_hud_layer.layer = 10
	add_child(_hud_layer)

	var panel := ColorRect.new()
	panel.position = Vector2(14.0, 14.0)
	panel.size = Vector2(600.0, 82.0)
	panel.color = Color(0.06, 0.03, 0.08, 0.78)
	panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_hud_layer.add_child(panel)

	_hud_label = Label.new()
	_hud_label.position = Vector2(12.0, 8.0)
	_hud_label.size = Vector2(576.0, 68.0)
	_hud_label.add_theme_color_override(&"font_color", Color(0.95, 0.88, 0.90))
	_hud_label.add_theme_font_size_override(&"font_size", 14)
	panel.add_child(_hud_label)


func _refresh_hud() -> void:
	if _hud_label == null:
		return
	var mode_text: String = "EXPRESSIONIST OIL" if _expressionist_on else "ORIGINAL TOON"
	var post_text: String = "ON" if (_expressionist_on and _post_on) else "OFF"
	var ceil_text: String = "ON" if (_expressionist_on and _ceiling_on) else "OFF"
	var preset_name: String = str(CAMERA_PRESETS[_preset_idx]["name"])
	_hud_label.text = (
		"1F Corridor Expressionist Dev Test  |  Mode: %s  |  Meshes: %d\n"
		+ "Cam: %s  |  Post [P]: %s  |  Ceiling [C]: %s\n"
		+ "[1-5] Camera  [Space/M] A/B Toggle  [P] Canvas Pass  [C] Ceiling  [H] Hide HUD"
	) % [mode_text, _bound_mesh_count, preset_name, post_text, ceil_text]
