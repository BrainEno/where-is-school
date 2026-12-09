class_name CharacterMaterialPreset
extends Resource
## 一个角色部位的材质预设：把「皮肤/头发/眼睛/服装」的着色参数从角色资源里拆出来。
##
## 为什么不是每个人物一套 shader：现有 `CharacterLook` 已经是「按材质名逐表面替换材质」的
## 机制（`scripts/actors/character_look_applier.gd`），而那套机制与美术锁定（96 束发型、
## V1 脸型）绑在一起。再复制一套人物 shader 会让两条路径分叉。因此本资源只描述**参数**，
## 由 `CharacterMaterialSystem` 套到 `character_material_extra.gdshader` 的材质副本上。
##
## 预设按**部位**而不是按角色命名：主角和 Q 的皮肤共享 `skin_default`，眼睛共享
## `eye_default`，需要差异时用角色级覆盖（`overrides`）而不是新的预设。

## 部位类别，与 shader 里的 `character_part` 一致。
enum Part { SKIN = 0, HAIR = 1, EYE = 2, SCLERA = 3, CLOTH = 4 }

@export var preset_id: StringName = &""
@export var display_name: String = ""
@export var part: Part = Part.SKIN

## 皮肤：散射近似的强度与颜色、高光。
@export_range(0.0, 1.0, 0.01) var skin_scatter: float = 0.0
@export var skin_scatter_tint: Color = Color(0.86, 0.42, 0.36)
@export_range(0.0, 1.0, 0.01) var scatter_wrap: float = 0.35
@export_range(0.0, 0.2, 0.001) var skin_specular: float = 0.0

## 头发：高光带、轮廓光、层次的强度。
@export_range(0.0, 1.0, 0.01) var hair_sheen: float = 0.0
@export_range(0.02, 1.0, 0.01) var hair_anisotropy: float = 0.35
@export_range(0.0, 1.0, 0.01) var hair_rim: float = 0.0
@export var hair_rim_color: Color = Color(0.95, 0.88, 0.78)
@export_range(0.0, 1.0, 0.01) var hair_depth: float = 0.0

## 眼睛 / 眼白。
@export_range(0.0, 2.0, 0.01) var eye_cornea: float = 0.0
@export_range(0.0, 1.0, 0.01) var eye_iris_depth: float = 0.0
@export_range(0.0, 1.0, 0.01) var eye_wetness: float = 0.0

## 服装。
@export_range(0.0, 1.0, 0.01) var cloth_sheen: float = 0.0
@export_range(0.0, 1.0, 0.01) var cloth_roughness: float = 0.85
@export_range(0.0, 1.0, 0.01) var cloth_contrast: float = 0.0


## 预设里显式给出的字段名集合。`CharacterMaterialSystem` 只写这些键，
## 没写的键保留材质自身（或 Profile）的值。
func parameter_keys() -> PackedStringArray:
	return PackedStringArray([
		"skin_scatter", "skin_scatter_tint", "scatter_wrap", "skin_specular",
		"hair_sheen", "hair_anisotropy", "hair_rim", "hair_rim_color", "hair_depth",
		"eye_cornea", "eye_iris_depth", "eye_wetness",
		"cloth_sheen", "cloth_roughness", "cloth_contrast",
	])


## 部位 → shader 的 `character_part` 整数。
func part_index() -> int:
	return int(part)


## 两个预设之间按 weight 插值（用于 Profile 过渡时材质参数的平滑变化）。
func blend(a: CharacterMaterialPreset, b: CharacterMaterialPreset, weight: float) -> CharacterMaterialPreset:
	var out := CharacterMaterialPreset.new()
	var w := clampf(weight, 0.0, 1.0)
	out.preset_id = b.preset_id if b != null and not b.preset_id.is_empty() else (a.preset_id if a != null else &"")
	out.display_name = b.display_name if b != null else (a.display_name if a != null else "")
	out.part = b.part if w >= 0.5 and b != null else a.part
	var left := a if a != null else CharacterMaterialPreset.new()
	var right := b if b != null else CharacterMaterialPreset.new()
	out.skin_scatter = lerpf(left.skin_scatter, right.skin_scatter, w)
	out.skin_scatter_tint = left.skin_scatter_tint.lerp(right.skin_scatter_tint, w)
	out.scatter_wrap = lerpf(left.scatter_wrap, right.scatter_wrap, w)
	out.skin_specular = lerpf(left.skin_specular, right.skin_specular, w)
	out.hair_sheen = lerpf(left.hair_sheen, right.hair_sheen, w)
	out.hair_anisotropy = lerpf(left.hair_anisotropy, right.hair_anisotropy, w)
	out.hair_rim = lerpf(left.hair_rim, right.hair_rim, w)
	out.hair_rim_color = left.hair_rim_color.lerp(right.hair_rim_color, w)
	out.hair_depth = lerpf(left.hair_depth, right.hair_depth, w)
	out.eye_cornea = lerpf(left.eye_cornea, right.eye_cornea, w)
	out.eye_iris_depth = lerpf(left.eye_iris_depth, right.eye_iris_depth, w)
	out.eye_wetness = lerpf(left.eye_wetness, right.eye_wetness, w)
	out.cloth_sheen = lerpf(left.cloth_sheen, right.cloth_sheen, w)
	out.cloth_roughness = lerpf(left.cloth_roughness, right.cloth_roughness, w)
	out.cloth_contrast = lerpf(left.cloth_contrast, right.cloth_contrast, w)
	return out
