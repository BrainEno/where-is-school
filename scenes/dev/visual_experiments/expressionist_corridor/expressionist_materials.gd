extends RefCounted
## Non-destructive material swapper for the expressionist 1F corridor experiment.
##
## Classifies every MeshInstance3D inside an instanced corridor.tscn by node path
## and source material name, caches original overrides, and applies painterly
## oil-surface or glass ShaderMaterials matching the reference palette.

const OIL_SHADER_PATH := "res://scenes/dev/visual_experiments/expressionist_corridor/shaders/expressionist_oil_surface.gdshader"
const GLASS_SHADER_PATH := "res://scenes/dev/visual_experiments/expressionist_corridor/shaders/expressionist_glass.gdshader"

var _oil_shader: Shader
var _glass_shader: Shader
var _palette: Dictionary = {}
var _records: Array[Dictionary] = []


func _init() -> void:
	_oil_shader = load(OIL_SHADER_PATH) as Shader
	_glass_shader = load(GLASS_SHADER_PATH) as Shader
	_build_palette()


func bind_corridor(corridor_root: Node3D) -> int:
	_records.clear()
	var meshes: Array[Node] = corridor_root.find_children("*", "MeshInstance3D", true, false)
	for node in meshes:
		var mi := node as MeshInstance3D
		if mi == null or mi.mesh == null:
			continue
		var rel_path: String = str(corridor_root.get_path_to(mi))
		var orig_override: Material = mi.material_override
		var active_mat: Material = mi.get_active_material(0)
		var mat_key: String = _material_key(active_mat)
		var bucket: String = _classify_mesh(rel_path, mi.name, mat_key, mi.global_position)
		if bucket.is_empty():
			continue
		var target_mat: Material = _palette.get(bucket, null) as Material
		if target_mat == null:
			continue
		_records.append({
			"mesh": mi,
			"orig_override": orig_override,
			"expr_mat": target_mat,
			"bucket": bucket,
		})
	return _records.size()


func set_expressionist_enabled(enabled: bool) -> void:
	for rec in _records:
		var mi := rec["mesh"] as MeshInstance3D
		if mi == null or not is_instance_valid(mi):
			continue
		if enabled:
			mi.material_override = rec["expr_mat"] as Material
		else:
			mi.material_override = rec["orig_override"] as Material


func get_material(bucket: String) -> Material:
	return _palette.get(bucket, null) as Material


func _build_palette() -> void:
	# 1. Upper corridor plaster wall: dusty rose / chalky pink-violet washes
	#    with cold blue-grey light spill and choppy palette-knife impasto.
	_palette["plaster_wall"] = _make_oil({
		"base_color": Color(0.75, 0.57, 0.65),
		"wash_color": Color(0.42, 0.24, 0.36),
		"accent_color": Color(0.48, 0.61, 0.73),
		"stain_color": Color(0.56, 0.12, 0.18),
		"shadow_tint": Color(0.11, 0.06, 0.17),
		"stroke_scale": 1.35,
		"stroke_anisotropy": 2.9,
		"stroke_angle": 0.26,
		"wash_strength": 0.70,
		"accent_strength": 0.44,
		"stain_strength": 0.07,
		"impasto_strength": 0.64,
		"knife_scrape": 0.58,
		"edge_grime": 0.52,
		"roughness_base": 0.86,
		"roughness_var": 0.24,
	})

	# 2. Lower dado / skirting: bruised plum-slate & dark umber brushwork.
	_palette["dado_wall"] = _make_oil({
		"base_color": Color(0.30, 0.19, 0.28),
		"wash_color": Color(0.15, 0.09, 0.19),
		"accent_color": Color(0.32, 0.40, 0.50),
		"stain_color": Color(0.50, 0.10, 0.14),
		"shadow_tint": Color(0.08, 0.04, 0.13),
		"stroke_scale": 1.65,
		"stroke_anisotropy": 3.4,
		"stroke_angle": -0.22,
		"wash_strength": 0.74,
		"accent_strength": 0.36,
		"stain_strength": 0.20,
		"impasto_strength": 0.68,
		"knife_scrape": 0.62,
		"edge_grime": 0.58,
		"roughness_base": 0.78,
		"roughness_var": 0.26,
	})

	# 3. Corridor floor: smeared dusty-magenta & slate-blue oil wash with bold
	#    crimson/dark-red smeared paint pools and semi-reflective wet varnish sheen.
	_palette["floor"] = _make_oil({
		"base_color": Color(0.46, 0.30, 0.40),
		"wash_color": Color(0.20, 0.13, 0.24),
		"accent_color": Color(0.42, 0.56, 0.70),
		"stain_color": Color(0.64, 0.09, 0.13),
		"shadow_tint": Color(0.08, 0.04, 0.14),
		"stroke_scale": 1.15,
		"stroke_anisotropy": 3.8,
		"stroke_angle": 0.34,
		"wash_strength": 0.78,
		"accent_strength": 0.52,
		"stain_strength": 0.76,
		"impasto_strength": 0.62,
		"knife_scrape": 0.60,
		"edge_grime": 0.22,
		"roughness_base": 0.42,
		"roughness_var": 0.26,
	})

	# 4. Ceiling / upper soffit: velvety deep purple-umber with rough dragged strokes.
	_palette["ceiling"] = _make_oil({
		"base_color": Color(0.29, 0.19, 0.29),
		"wash_color": Color(0.13, 0.08, 0.18),
		"accent_color": Color(0.36, 0.32, 0.44),
		"shadow_tint": Color(0.07, 0.04, 0.12),
		"stroke_scale": 1.10,
		"stroke_anisotropy": 3.2,
		"stroke_angle": -0.28,
		"wash_strength": 0.78,
		"accent_strength": 0.30,
		"impasto_strength": 0.58,
		"knife_scrape": 0.50,
		"edge_grime": 0.25,
		"roughness_base": 0.90,
		"roughness_var": 0.20,
	})

	# 5. Window mullions & dark iron/architectural framing: charred ink-violet / dark umber.
	_palette["window_frame"] = _make_oil({
		"base_color": Color(0.13, 0.09, 0.16),
		"wash_color": Color(0.06, 0.04, 0.09),
		"accent_color": Color(0.24, 0.28, 0.36),
		"shadow_tint": Color(0.04, 0.02, 0.07),
		"stroke_scale": 2.1,
		"stroke_anisotropy": 3.6,
		"stroke_angle": 0.08,
		"wash_strength": 0.55,
		"accent_strength": 0.18,
		"impasto_strength": 0.36,
		"knife_scrape": 0.38,
		"edge_grime": 0.18,
		"roughness_base": 0.62,
		"roughness_var": 0.20,
		"metallic_val": 0.15,
	})

	# 6. Classroom doors: dusty rose-grey / weathered chalky wood with heavy dark strokes.
	_palette["door_leaf"] = _make_oil({
		"base_color": Color(0.56, 0.42, 0.50),
		"wash_color": Color(0.26, 0.16, 0.26),
		"accent_color": Color(0.42, 0.50, 0.60),
		"shadow_tint": Color(0.07, 0.03, 0.12),
		"stroke_scale": 1.9,
		"stroke_anisotropy": 7.5,
		"stroke_angle": 1.52,
		"wash_strength": 0.70,
		"accent_strength": 0.32,
		"impasto_strength": 0.78,
		"knife_scrape": 0.52,
		"edge_grime": 0.55,
		"roughness_base": 0.74,
		"roughness_var": 0.24,
	})

	# 7. Wood props (noticeboard frame, bench, lectern): warm burnt umber / ochre-brown.
	_palette["wood_prop"] = _make_oil({
		"base_color": Color(0.44, 0.24, 0.19),
		"wash_color": Color(0.18, 0.08, 0.10),
		"accent_color": Color(0.62, 0.36, 0.24),
		"shadow_tint": Color(0.07, 0.02, 0.08),
		"stroke_scale": 2.2,
		"stroke_anisotropy": 8.0,
		"stroke_angle": 0.12,
		"wash_strength": 0.72,
		"accent_strength": 0.36,
		"impasto_strength": 0.80,
		"knife_scrape": 0.50,
		"edge_grime": 0.35,
		"roughness_base": 0.72,
		"roughness_var": 0.26,
	})

	# 8. Crimson accent props (extinguisher, bench seat, red pins, signage accents):
	#    echoes the vivid red upturned chairs in the reference oil painting.
	_palette["crimson_accent"] = _make_oil({
		"base_color": Color(0.76, 0.13, 0.16),
		"wash_color": Color(0.34, 0.04, 0.09),
		"accent_color": Color(0.88, 0.28, 0.22),
		"shadow_tint": Color(0.09, 0.01, 0.07),
		"stroke_scale": 2.1,
		"stroke_anisotropy": 5.0,
		"stroke_angle": -0.35,
		"wash_strength": 0.68,
		"accent_strength": 0.40,
		"impasto_strength": 0.82,
		"knife_scrape": 0.58,
		"edge_grime": 0.20,
		"roughness_base": 0.52,
		"roughness_var": 0.26,
	})

	# 9. Noticeboard paper & signage backing: aged creamy rose-ivory painted paper.
	_palette["paper_note"] = _make_oil({
		"base_color": Color(0.86, 0.76, 0.78),
		"wash_color": Color(0.62, 0.46, 0.54),
		"accent_color": Color(0.72, 0.78, 0.84),
		"shadow_tint": Color(0.14, 0.06, 0.16),
		"stroke_scale": 3.2,
		"stroke_anisotropy": 3.8,
		"stroke_angle": 0.18,
		"wash_strength": 0.52,
		"accent_strength": 0.25,
		"impasto_strength": 0.45,
		"knife_scrape": 0.30,
		"edge_grime": 0.12,
		"roughness_base": 0.92,
		"roughness_var": 0.14,
	})

	# 10. Corridor fluorescent tubes / lamps: cold eerie blue-white painterly glow.
	_palette["lamp_glow"] = _make_oil({
		"base_color": Color(0.76, 0.86, 0.98),
		"wash_color": Color(0.88, 0.74, 0.86),
		"accent_color": Color(0.66, 0.82, 0.98),
		"shadow_tint": Color(0.20, 0.16, 0.28),
		"stroke_scale": 2.6,
		"stroke_anisotropy": 4.0,
		"wash_strength": 0.35,
		"accent_strength": 0.35,
		"impasto_strength": 0.25,
		"edge_grime": 0.0,
		"roughness_base": 0.35,
		"emission_boost": 1.35,
	})

	# 11. Window glass: cold blue-grey + hazy pink sky + orange-red foliage shimmer.
	var glass_mat := ShaderMaterial.new()
	glass_mat.shader = _glass_shader
	_palette["glass"] = glass_mat


func _make_oil(params: Dictionary) -> ShaderMaterial:
	var mat := ShaderMaterial.new()
	mat.shader = _oil_shader
	for key in params.keys():
		mat.set_shader_parameter(key, params[key])
	return mat


func _material_key(mat: Material) -> String:
	if mat == null:
		return ""
	if not mat.resource_name.is_empty():
		return mat.resource_name.to_lower()
	if not mat.resource_path.is_empty():
		return mat.resource_path.get_file().get_basename().to_lower()
	return ""


func _classify_mesh(rel_path: String, node_name: String, mat_key: String, world_pos: Vector3) -> String:
	var p := rel_path.to_lower()
	var n := node_name.to_lower()

	# Keep distant stage-art skybox/buildings subtly tinted as plaster/frame, skip hidden helpers.
	if "lamp" in n or "bulb" in n or "lightbar" in n or "mat_lamp_tube" in mat_key:
		return "lamp_glow"
	if "glass" in n or "transom" in n or "glazing" in mat_key or "mat_clear_glass" in mat_key \
			or "mat_peek_glass" in mat_key or "mat_entry_pane" in mat_key:
		if "sill" in n or "head" in n or "left" in n or "right" in n or "frame" in n or "stile" in n:
			return "window_frame"
		return "glass"
	if "extinguisher" in p or "benchseat" in n or "mat_bucket_red" in mat_key \
			or "mat_vermilion" in mat_key or "red_oxide" in mat_key or "iron_red" in mat_key:
		if "hose" in n or "plate" in n or "neck" in n:
			return "window_frame"
		return "crimson_accent"
	if "notice_paper" in n or "card" in n or "dutyslip" in n or "paper" in mat_key:
		return "paper_note"
	if "ruledpour" in n or "slab" in n or "tread" in n or "mat_lower" in mat_key \
			or "mat_upper" in mat_key or "mat_cement" in mat_key or "mat_warm_tile" in mat_key \
			or "mat_folded_tile" in mat_key:
		if "roof" in n or world_pos.y > 3.1:
			return "ceiling"
		return "floor"
	if "roof" in n or "ceiling" in n or "fascia" in n or "soffit" in n:
		return "ceiling"
	if "dado" in mat_key or "skirt" in n or "plinth" in mat_key or "mat_cool_trim" in mat_key:
		return "dado_wall"
	if "door_leaf" in n or "leaf" in n or "door_gray" in mat_key or "door_white" in mat_key \
			or "mat_door_leaf" in mat_key or "mat_room_blue" in mat_key or "mat_room_pale" in mat_key:
		return "door_leaf"
	if "frame" in n or "jamb" in n or "sill" in n or "head" in n or "mullion" in n \
			or "handrail" in n or "guard" in p or "gate" in p or "handle" in n or "lever" in n \
			or "hinge" in n or "speaker" in p or "blackboard" in n or "mat_gallery_frame" in mat_key \
			or "mat_iron_green" in mat_key or "metal" in mat_key or "ink" in mat_key or "trim_teal" in mat_key \
			or "exit_frame" in mat_key or "exit_steel" in mat_key or "directory_black" in mat_key:
		return "window_frame"
	if "noticeboard" in p or "bench" in p or "lectern" in n or "wood" in mat_key or "cork" in n \
			or "trolley" in p:
		if "cork" in n or "trolley" in p:
			return "dado_wall"
		return "wood_prop"
	if "wall" in n or "pier" in n or "plaster" in mat_key or "frieze" in n \
			or "chalk" in mat_key or "sage" in mat_key or "roomback" in n:
		return "plaster_wall"
	return "plaster_wall"
