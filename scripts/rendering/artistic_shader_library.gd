class_name ArtisticShaderLibrary
extends RefCounted
## Shader 库：艺术化层与人物材质用到的 shader 的唯一登记处。
##
## 为什么要这个类，而不是各处直接 `preload`：一个 shader 路径被写两次，就会出现两种
## 编译变体、两份参数名、以及「改了其中一处忘了另一处」的经典问题。本类：
##
## - 把路径写成常量，别处只能通过 `shader_for()` 取；
## - 记录每个 shader 的**变体**（`artistic_composite` 有 full/lite 两份，共用一份 include），
##   让质量档位与控制器不需要知道文件名；
## - 提供 `validate()`：资源是否存在、是否真的是 `Shader`、include 是否在磁盘上。
##   headless 下不能编译 GLSL，但能检查「路径写错」这一类最常见的问题
##   （`tests/rendering_framework_test.gd` 用它，`tools/rendering_audit.py --check` 也检查同一组路径）。

const COMPOSITE_FULL := "res://assets/shaders/rendering/artistic_composite.gdshader"
const COMPOSITE_LITE := "res://assets/shaders/rendering/artistic_composite_lite.gdshader"
const COMPOSITE_INCLUDE := "res://assets/shaders/rendering/artistic_composite.gdshaderinc"
const CHARACTER_VARIANT := "res://assets/shaders/characters/character_material_extra.gdshader"
const CHARACTER_VARIANT_INCLUDE := "res://assets/shaders/characters/character_material_extra.gdshaderinc"
const CHARACTER_BASE := "res://assets/shaders/characters/character_paint.gdshader"
const CHARACTER_BASE_INCLUDE := "res://assets/shaders/characters/character_paint.gdshaderinc"
const CHARACTER_OUTLINE := "res://assets/shaders/characters/character_outline.gdshader"

## 变体名 → 路径。
const VARIANTS := {
	"composite_full": COMPOSITE_FULL,
	"composite_lite": COMPOSITE_LITE,
}

var _cache: Dictionary = {}


## 按变体名取 shader；`full` 与 `lite` 是 `composite_*` 的简写。
func shader_for(variant: String) -> Shader:
	var key := variant
	if variant == "full":
		key = "composite_full"
	elif variant == "lite":
		key = "composite_lite"
	if _cache.has(key):
		return _cache[key] as Shader
	var path: String = VARIANTS.get(key, "")
	if path.is_empty():
		return null
	var shader := load(path) as Shader
	if shader != null:
		_cache[key] = shader
	return shader


## 人物材质变体的 shader，供 `CharacterMaterialSystem` 替换使用。
func character_variant() -> Shader:
	if _cache.has("character_variant"):
		return _cache["character_variant"] as Shader
	var shader := load(CHARACTER_VARIANT) as Shader
	if shader != null:
		_cache["character_variant"] = shader
	return shader


## 检查库里的每个路径指向一个真实存在的资源，并返回问题列表。
## 不加载、不编译：`FileAccess.file_exists` 足够发现拼错路径，且能在 CI 的任意阶段跑。
static func validate() -> PackedStringArray:
	var problems := PackedStringArray()
	var paths := [
		COMPOSITE_FULL, COMPOSITE_LITE, COMPOSITE_INCLUDE,
		CHARACTER_VARIANT, CHARACTER_VARIANT_INCLUDE,
		CHARACTER_BASE, CHARACTER_BASE_INCLUDE, CHARACTER_OUTLINE,
	]
	for path in paths:
		if not ResourceLoader.exists(path):
			problems.append("资源不存在：%s" % path)
			continue
		if path.ends_with(".gdshader") and not (load(path) is Shader):
			problems.append("不是 Shader：%s" % path)
	# include 必须真的被某个 .gdshader 包含，否则是死文件。
	var sources := [COMPOSITE_FULL, COMPOSITE_LITE]
	for include in [COMPOSITE_INCLUDE, CHARACTER_VARIANT_INCLUDE]:
		var included := false
		for source in sources:
			var text := _read(source)
			if text.contains(include.get_file()):
				included = true
				break
		if not included:
			# 人物附加层由 character_material_extra.gdshader 包含；它不在上面的 sources 里。
			if _read(CHARACTER_VARIANT).contains(include.get_file()):
				included = true
		if not included:
			problems.append("include 没有被任何变体包含：%s" % include)
	return problems


static func _read(path: String) -> String:
	if not FileAccess.file_exists(path):
		return ""
	return FileAccess.get_file_as_string(path)


## 调试工具用：库的完整清单。
static func inventory() -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for variant: String in VARIANTS:
		out.append({"variant": variant, "path": VARIANTS[variant]})
	out.append({"variant": "character_variant", "path": CHARACTER_VARIANT})
	out.append({"variant": "composite_include", "path": COMPOSITE_INCLUDE})
	out.append({"variant": "character_variant_include", "path": CHARACTER_VARIANT_INCLUDE})
	return out
