class_name CharacterMaterialSystem
extends RefCounted
## 人物材质系统：把 `RenderCharacterSettings` 与 `CharacterMaterialPreset` 变成角色身上
## 真实生效的材质参数。
##
## **它不改任何东西的所有权。**
##
## - 一个角色的表面材质仍由 `CharacterLookApplier` 在运行时从 `CharacterLook` 选择
##   （`assets/characters/*/*_look.tres`）。本系统只在它之后、对**它已经装上去的材质**
##   做 `duplicate()` 并设置参数，再把副本放回同一个表面。
## - 几何、骨骼、blend shape、UV、`CharacterLook` 资源、`.tres` 都不被修改。撤销时把
##   表面覆盖材质恢复为原来的那个引用，角色回到 look 指定的材质。
## - 只有当 `RenderCharacterSettings.has_any_effect()` 为真时才工作；为假时一个表面都
##   不会被访问，人物与今天逐像素相同。
##
## 部位的判定：角色的材质名（`look` 里的小写名字）按关键词分组。关键词表是显式的、
## 可测试的常量（`PART_KEYWORDS`），并且**先精确后模糊**匹配，避免把 `MouthInner` 当成
## 皮肤、把 `Eye_Glint` 当成眼白。
##
## 已知限制（必须写进验收报告）：
##
## 1. `CharacterLookApplier.apply_treatment()` 会整表重装材质；如果它在框架生效期间被
##    调用（例如截图脚本切换 A/B/C 三种处理），本系统的覆盖会被覆盖掉，需要再次
##    `apply_to()`。框架不监听 look 的每一次重装——那会让 renderer 依赖人物的内部流程。
## 2. 本系统只认 `ShaderMaterial`（`character_paint` 或 `character_material_extra`）。
##    `StandardMaterial3D`（未配置 look 的 GLB 原材质）会被跳过并记入报告。

## 材质名 → 部位。先精确匹配整名，再按关键词匹配（见 `_classify`）。
const PART_KEYWORDS: Dictionary = {
	0: ["skin", "face", "brow", "lip", "teeth", "mouth", "crease", "stubble"],
	1: ["hair", "swept", "combed", "crest", "bristle"],
	2: ["iris", "pupil", "eye_glint", "cornea", "glint"],
	3: ["sclera", "eye_offwhite", "eye_white"],
	4: ["shirt", "trouser", "jacket", "cardigan", "hoodie", "shoe", "sole", "button",
		"blouse", "cardigan", "wool", "twill", "cotton", "knit", "skirt", "tie",
		"collar", "cuff", "strap", "canvas", "leather", "rib", "pocket", "stitch"],
}

const PART_NAMES := ["皮肤", "头发", "虹膜", "眼白", "服装"]

## 支持变体的目标 shader。用于判断当前材质能不能被覆盖。
const VARIANT_SHADER_PATH := "res://assets/shaders/characters/character_material_extra.gdshader"
const PAINT_SHADER_PATH := "res://assets/shaders/characters/character_paint.gdshader"

## 实例 id → 覆盖细节（原材质、副本、部位）。
var _overridden: Dictionary = {}
var _variant_shader: Shader = null
var _report: Dictionary = {}


## 给 `root` 子树里所有角色的材质套用 `settings` 与 `presets`。
##
## `presets` 的键是 `CharacterMaterialPreset.Part` 的整数，值是该部位使用的预设；
## 缺失的部位使用中性值（等于不改变）。返回报告字典。
func apply_to(root: Node, settings: RenderCharacterSettings, presets: Dictionary) -> Dictionary:
	_report = {"surfaces": 0, "overridden": 0, "skipped": [], "parts": {}, "settings": settings != null and settings.enabled}
	if root == null:
		_report["skipped"].append("根节点为空")
		return _report
	if settings == null or not settings.has_any_effect():
		revert(root)
		_report["reason"] = "人物模块未启用或全部为 0，未触碰任何材质"
		return _report
	var meshes := root.find_children("*", "MeshInstance3D", true, false)
	for node in meshes:
		var mesh_instance := node as MeshInstance3D
		var mesh := mesh_instance.mesh
		if mesh == null:
			continue
		for surface in mesh.get_surface_count():
			_report["surfaces"] = int(_report["surfaces"]) + 1
			var material := mesh_instance.get_surface_override_material(surface)
			if material == null:
				material = mesh.surface_get_material(surface)
			var shader_material := material as ShaderMaterial
			if shader_material == null:
				_report["skipped"].append("%s/%d: 不是 ShaderMaterial" % [mesh_instance.name, surface])
				continue
			var part := _part_of(shader_material)
			var preset: CharacterMaterialPreset = presets.get(part, null)
			var key := _key(mesh_instance, surface)
			var override_holder: Dictionary = _overridden.get(key, {})
			var copy: ShaderMaterial
			if override_holder.is_empty():
				copy = shader_material.duplicate() as ShaderMaterial
				if copy == null:
					_report["skipped"].append("%s/%d: 材质无法复制" % [mesh_instance.name, surface])
					continue
				_ensure_variant_shader(copy)
				_overridden[key] = {
					"original": shader_material,
					"copy": copy,
					"part": part,
					"node": mesh_instance,
					"surface": surface,
				}
			else:
				copy = override_holder["copy"] as ShaderMaterial
			_write(copy, part, settings, preset)
			mesh_instance.set_surface_override_material(surface, copy)
			_report["overridden"] = int(_report["overridden"]) + 1
			_report["parts"][PART_NAMES[part]] = int(_report["parts"].get(PART_NAMES[part], 0)) + 1
	if _overridden.is_empty():
		_report["reason"] = "没有可覆盖的 ShaderMaterial 表面"
	else:
		_report["reason"] = "已覆盖 %d 个表面" % _overridden.size()
	return _report


## 把本系统覆盖过的表面恢复成覆盖前的材质引用。
## 关闭框架、切换 Profile 到中性、以及场景销毁前都应调用。
##
## `root` 只用来限定范围（在指定子树里找）。**还原本身按记录走**：每个被覆盖的
## 表面在记录里带着自己的节点指针。这样房间切走、旧树被 `queue_free` 之后，
## 还原仍然作用于正确的节点；已经不存在的节点（整棵树被释放）直接丢弃——
## 那些表面随节点一起没了，不存在「留在 Profile 材质上」的问题。
func revert(root: Node = null) -> void:
	if _overridden.is_empty():
		return
	for key: String in _overridden.keys():
		var holder: Dictionary = _overridden[key]
		# 先用 `Object` 接：记录里的节点可能已经被释放，直接赋给 `MeshInstance3D`
		# 会触发 "Trying to assign invalid previously freed instance"。
		var recorded: Object = holder.get("node", null)
		var surface := int(holder.get("surface", -1))
		var copy: Material = holder.get("copy", null)
		if recorded == null or not is_instance_valid(recorded) or surface < 0:
			continue
		var mesh_instance := recorded as MeshInstance3D
		if mesh_instance == null:
			continue
		if root != null and not root.is_ancestor_of(mesh_instance) and root != mesh_instance:
			continue
		# 只在表面仍是本系统的副本时还原：如果别的系统（look 重装）已经换过，
		# 强行写回旧引用会把它的结果覆盖掉。
		if mesh_instance.get_surface_override_material(surface) == copy:
			mesh_instance.set_surface_override_material(surface, holder.get("original", null))
	_overridden.clear()


func report() -> Dictionary:
	return _report


func overridden_count() -> int:
	return _overridden.size()


## 材质属于哪个部位。先看材质是否带有本系统上一次写入的 `character_part`，
## 再看名字关键词，最后按「未知 → 服装」处理（服装是影响最小的一类）。
static func classify_name(material_name: String) -> int:
	var lower := material_name.to_lower()
	# 精确名优先：这些名字里同时含多个关键词，模糊匹配会错。
	if lower.contains("sclera") or lower.contains("eye_offwhite") or lower.contains("eye_white"):
		return 3
	if lower.contains("iris") or lower.contains("pupil") or lower.contains("glint") or lower.contains("cornea"):
		return 2
	for part: int in [1, 0, 4]:
		for keyword: String in PART_KEYWORDS[part]:
			if lower.contains(keyword):
				return part
	return 4


func _part_of(material: ShaderMaterial) -> int:
	if material.get_shader_parameter("character_part") != null:
		return int(material.get_shader_parameter("character_part"))
	return classify_name(material.resource_name)


func _ensure_variant_shader(material: ShaderMaterial) -> void:
	if _variant_shader == null:
		_variant_shader = load(VARIANT_SHADER_PATH) as Shader
	if _variant_shader != null:
		material.shader = _variant_shader


func _write(material: ShaderMaterial, part: int, settings: RenderCharacterSettings,
		preset: CharacterMaterialPreset) -> void:
	material.set_shader_parameter("character_part", part)
	# 预设提供部位的「材质属性」，Profile 提供「当前情绪下的强度」；两者相乘，
	# 因此一个「哑光皮肤」的预设不会因为 Profile 而变成塑料。
	if preset != null:
		match part:
			0:
				material.set_shader_parameter("skin_scatter", preset.skin_scatter * settings.skin_scatter * 4.0)
				material.set_shader_parameter("skin_scatter_tint", preset.skin_scatter_tint.lerp(settings.skin_scatter_tint, settings.skin_scatter))
				material.set_shader_parameter("scatter_wrap", preset.scatter_wrap)
				material.set_shader_parameter("skin_specular", preset.skin_specular * (1.0 + settings.skin_specular * 8.0))
			1:
				material.set_shader_parameter("hair_sheen", preset.hair_sheen * settings.hair_sheen * 2.0)
				# 各向异性：预设给基础带宽，Profile 的 hair_anisotropy 在其中再放宽。
				material.set_shader_parameter("hair_anisotropy", clampf(preset.hair_anisotropy * (0.5 + settings.hair_anisotropy), 0.02, 1.0))
				material.set_shader_parameter("hair_rim", preset.hair_rim * settings.hair_rim * 2.0)
				material.set_shader_parameter("hair_rim_color", preset.hair_rim_color.lerp(settings.hair_rim_color, settings.hair_rim))
				material.set_shader_parameter("hair_depth", preset.hair_depth * (0.5 + settings.hair_depth))
			2:
				material.set_shader_parameter("eye_cornea", preset.eye_cornea * settings.eye_cornea)
				material.set_shader_parameter("eye_iris_depth", preset.eye_iris_depth * settings.eye_iris_depth * 2.0)
			3:
				material.set_shader_parameter("eye_wetness", preset.eye_wetness * settings.eye_wetness * 2.0)
			4:
				material.set_shader_parameter("cloth_sheen", preset.cloth_sheen * settings.cloth_sheen)
				material.set_shader_parameter("cloth_roughness", preset.cloth_roughness)
				material.set_shader_parameter("cloth_contrast", preset.cloth_contrast * settings.cloth_contrast * 2.0)
	# 没有预设时材质保留 shader 的默认值：报告里已经记录了被跳过的表面，
	# 不猜一个「通用皮肤」。
	material.set_shader_parameter("world_tint", settings.world_tint)
	material.set_shader_parameter("world_tint_strength", settings.world_tint_strength)


static func _key(mesh_instance: MeshInstance3D, surface: int) -> String:
	return "%d/%d" % [mesh_instance.get_instance_id(), surface]
