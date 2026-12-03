class_name OccluderFadeCopies
extends RefCounted
## Renderer-specific material copies for CameraOccluderFader (#471).
##
## Exactly one renderer owns opacity. Forward+ instance-fades and never comes here.
## Mobile and Compatibility ignore `GeometryInstance3D.transparency`, so a wall that
## must fade needs a drawn copy whose alpha follows the fade:
##
##   * a `BaseMaterial3D` duplicates with alpha-blended transparency (issue #115);
##   * a spatial `ShaderMaterial` duplicates with the same shader plus an injected
##     `wis_fade_alpha` uniform multiplied into ALPHA at the end of `fragment()` -
##     the restroom wear, site interior and other ink walls are ShaderMaterials and
##     used to stay black on those renderers (#471);
##   * anything else - no material, a canvas shader - cannot fade, and the caller
##     reports it instead of passing over it in silence.
##
## The injected twins are built once per source shader and cached for the process;
## the originals are never touched, so `_restore` can hand back exact resources.

const FADE_UNIFORM := &"wis_fade_alpha"

## The original Shader -> its injected wis_fade_alpha twin.
static var _faded_shaders: Dictionary = {}


## A copy this renderer can fade: an alpha-blended duplicate for BaseMaterial3D, a
## wis_fade_alpha-injected duplicate for a spatial ShaderMaterial, null otherwise. A
## silent null is how a wall once stayed opaque on Compatibility while the fade was
## "working" everywhere else (#471), so every null is reported by the caller.
static func capable_copy(material: Material) -> Material:
	var base := base_copy(material)
	if base != null:
		return base
	var shaded := material as ShaderMaterial
	if shaded != null:
		return shader_copy(shaded)
	return null


## An alpha-blended duplicate of `material`, or null when it is not a
## `BaseMaterial3D`. Depth is left at the default, opaque-only, so the copy writes
## none; the authored albedo alpha is kept as metadata for the fade to multiply.
static func base_copy(material: Material) -> BaseMaterial3D:
	var base := material as BaseMaterial3D
	if base == null:
		return null
	var copy := base.duplicate() as BaseMaterial3D
	copy.set_meta(&"authored_alpha", base.albedo_color.a)
	if (
		copy.transparency == BaseMaterial3D.TRANSPARENCY_DISABLED
		or copy.transparency == BaseMaterial3D.TRANSPARENCY_ALPHA_SCISSOR
		or copy.transparency == BaseMaterial3D.TRANSPARENCY_ALPHA_HASH
	):
		copy.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	if copy.depth_draw_mode == BaseMaterial3D.DEPTH_DRAW_ALWAYS:
		copy.depth_draw_mode = BaseMaterial3D.DEPTH_DRAW_OPAQUE_ONLY
	# The ink outline rides as `next_pass` and draws its own material at full
	# strength; kept as the original it painted the faded wall black on
	# Compatibility - the owner's symptom (#471). The copy chain gets faded
	# twins instead, or nothing when one cannot fade.
	copy.next_pass = capable_copy(base.next_pass)
	return copy


## A duplicate of `source` whose shader is the same code with a `wis_fade_alpha`
## uniform multiplied into ALPHA at the end of `fragment()`.
static func shader_copy(source: ShaderMaterial) -> ShaderMaterial:
	var faded_shader := faded_shader(source.shader)
	if faded_shader == null:
		return null
	var copy := source.duplicate() as ShaderMaterial
	if copy == null:
		return null
	copy.shader = faded_shader
	# Marks the copy so the fade drive can tell it from an authored resource;
	# its `next_pass` chain is replaced with faded twins like base_copy's (#471).
	copy.set_meta(&"wis_fade_copy", true)
	copy.next_pass = capable_copy(source.next_pass)
	return copy


## The injected twin of `source`, built once and cached; null when the code cannot be
## injected into (no spatial fragment stage to append to).
static func faded_shader(source: Shader) -> Shader:
	if source == null:
		return null
	if _faded_shaders.has(source):
		return _faded_shaders[source]
	var code := source.code
	var marker := "shader_type spatial;"
	var uniform := "\nuniform float wis_fade_alpha : hint_range(0.0, 1.0) = 1.0;"
	var injected: String = ""
	var type_at := code.find(marker)
	var close_at := fragment_close_brace(code)
	if type_at >= 0 and close_at > type_at + marker.length():
		injected = code.insert(type_at + marker.length(), uniform)
		injected = injected.insert(
			close_at + uniform.length(), "\n\tALPHA = ALPHA * wis_fade_alpha;\n"
		)
	if injected.is_empty():
		_faded_shaders[source] = null
		return null
	var faded := Shader.new()
	faded.code = injected
	_faded_shaders[source] = faded
	return faded


## The index of the `}` that closes `void fragment()` in `code`, or -1.
static func fragment_close_brace(code: String) -> int:
	var head := code.find("void fragment")
	if head < 0:
		return -1
	var open := code.find("{", head)
	if open < 0:
		return -1
	var depth := 0
	for index in range(open, code.length()):
		var character := code[index]
		if character == "{":
			depth += 1
		elif character == "}":
			depth -= 1
			if depth == 0:
				return index
	return -1
