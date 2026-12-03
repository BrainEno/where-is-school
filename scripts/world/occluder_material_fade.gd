class_name OccluderMaterialFade
extends RefCounted
## The material half of the camera occluder's fade (issue #471).
##
## The fader decides *what* fades; this owns *how the pixels fade*:
##
## * On Forward+ the engine draws `GeometryInstance3D.transparency` itself, so the
##   authored materials are left alone. Multiplying a material's alpha by the same
##   fade as well made a requested 18% wall only 3.24% opaque
##   (`tests/classroom_wall_render_test.gd` measures that on real frames).
## * On Mobile and Compatibility the instance transparency is ignored, so the piece
##   is drawn with alpha-blended copies of its materials whose albedo alpha follows
##   the fade. The copies are restored to the exact authored resources when the wall
##   clears.
##
## A copy can only be made of a `BaseMaterial3D`. A `ShaderMaterial` - or a piece with
## no material at all - has nothing to copy, so it stays opaque on those two
## renderers. That is not a silent detail: `can_fade()` answers the question, and the
## fader names the piece that cannot be faded.
##
## The copy path covers every material a piece is drawn with, not only
## `material_override`: a mesh whose material lives in its own mesh resource (or a
## mesh with several surfaces) was never faded here before, and a wall that stays
## opaque is a wall the player cannot be seen past.
##
## **What is drawn with what.** A `MeshInstance3D` is drawn with its
## `material_override` when it has one, and otherwise with one material per surface -
## its own override, or the material in the mesh resource. A `MultiMeshInstance3D` has
## no per-surface override at all in Godot 4.7 (`get_surface_override_material()` does
## not exist on it), so the only per-piece control it has is `material_override`; the
## fade is drawn through that, and the exact authored resources come back when the
## wall clears.

## True on Forward+, where the engine draws the instance transparency itself.
var uses_instance_fade: bool = false
## Geometry -> the record of what was swapped, for every piece whose materials are
## currently copied.
##   "override": the authored `material_override` (null when the piece had none).
##   "surfaces": the authored per-surface materials, for a `MeshInstance3D`.
##   "copies": the alpha-blended copies that are drawn instead.
##   "through_override": true when the copies are drawn through `material_override`,
##   which is the only way a `MultiMeshInstance3D` can be faded.
var swapped: Dictionary = {}


## Draws `geometry` at `transparency` (0 is opaque, 1 is invisible). On Forward+ this
## only moves the instance transparency; elsewhere it swaps in the alpha copies.
func apply(geometry: GeometryInstance3D, transparency: float) -> void:
	if uses_instance_fade or transparency <= 0.0:
		restore(geometry)
		return
	if not swapped.has(geometry):
		swap(geometry)
	var entry: Dictionary = swapped.get(geometry, {})
	var copies: Array = entry.get("copies", [])
	var alpha := clampf(1.0 - transparency, 0.0, 1.0)
	for copy: Variant in copies:
		var material := copy as BaseMaterial3D
		if material == null:
			continue
		var colour := material.albedo_color
		colour.a = alpha * float(material.get_meta(&"authored_alpha", 1.0))
		material.albedo_color = colour


## Puts the authored materials back and forgets the piece.
func restore(geometry: GeometryInstance3D) -> void:
	if not swapped.has(geometry):
		return
	var entry: Dictionary = swapped[geometry]
	swapped.erase(geometry)
	if not is_instance_valid(geometry):
		return
	# The authored override goes back exactly as it was, including "there was none":
	# a null override is what a `MultiMeshInstance3D` had, and putting it back means
	# the source mesh's own materials are drawn again.
	geometry.material_override = entry["override"] as Material
	if bool(entry.get("through_override", false)):
		return
	var mesh := geometry as MeshInstance3D
	if mesh == null:
		return
	var surfaces: Array = entry["surfaces"]
	for index in surfaces.size():
		mesh.set_surface_override_material(index, surfaces[index] as Material)


## Whether the piece can be faded on this renderer. Forward+ can fade anything it
## draws; the other two need a material they can copy.
func can_fade(geometry: GeometryInstance3D) -> bool:
	if uses_instance_fade:
		return true
	if geometry.material_override != null:
		return geometry.material_override is BaseMaterial3D
	var multi := geometry as MultiMeshInstance3D
	if multi != null:
		var material := _multimesh_material(multi)
		return material != null and material is BaseMaterial3D
	var mesh := geometry as MeshInstance3D
	if mesh == null or mesh.mesh == null:
		return false
	var count := mesh.mesh.get_surface_count()
	if count == 0:
		return false
	for index in count:
		var surface := surface_material(mesh, index)
		# A surface with no material at all has nothing to copy, so it stays opaque:
		# it is not fadeable, and the fader names it.
		if surface == null or not (surface is BaseMaterial3D):
			return false
	return true


## The material that stops `geometry` from being faded here, or null when it can be
## faded. The class name is what the report names.
func blocking_material(geometry: GeometryInstance3D) -> Material:
	if geometry.material_override != null:
		return null if geometry.material_override is BaseMaterial3D else geometry.material_override
	var multi := geometry as MultiMeshInstance3D
	if multi != null:
		var material := _multimesh_material(multi)
		return null if material is BaseMaterial3D else material
	var mesh := geometry as MeshInstance3D
	if mesh == null or mesh.mesh == null:
		return null
	for index in mesh.mesh.get_surface_count():
		var surface := surface_material(mesh, index)
		if surface != null and not (surface is BaseMaterial3D):
			return surface
	return null


## Forgets the pieces that were freed while swapped (a location swap), so a stale
## entry is never restored onto a new node.
func forget_invalid() -> void:
	for key: Variant in swapped.keys():
		if not is_instance_valid(key):
			swapped.erase(key)


## Replaces the piece's materials with alpha-blended copies of them.
func swap(geometry: GeometryInstance3D) -> void:
	var entry: Dictionary = {
		"override": geometry.material_override,
		"surfaces": [],
		"copies": [],
		"through_override": false,
	}
	var copies: Array = entry["copies"]
	if geometry.material_override != null:
		var copy := faded_copy(geometry.material_override)
		if copy != null:
			geometry.material_override = copy
			copies.append(copy)
			entry["through_override"] = true
	else:
		var multi := geometry as MultiMeshInstance3D
		if multi != null:
			# A MultiMeshInstance3D cannot be faded per surface, so the fade is drawn
			# through the one material control it has.
			var copy := faded_copy(_multimesh_material(multi))
			if copy != null:
				geometry.material_override = copy
				copies.append(copy)
				entry["through_override"] = true
		else:
			var mesh := geometry as MeshInstance3D
			var surfaces: Array = entry["surfaces"]
			if mesh != null and mesh.mesh != null:
				for index in mesh.mesh.get_surface_count():
					var authored := surface_material(mesh, index)
					surfaces.append(authored)
					var copy := faded_copy(authored)
					if copy != null:
						mesh.set_surface_override_material(index, copy)
						copies.append(copy)
	swapped[geometry] = entry


## The material a `MultiMeshInstance3D` is drawn with, when it has no override of its
## own: the material of its source mesh. A source mesh with several surfaces cannot
## be drawn with one material, so it is not fadeable this way and there is no single
## material to name.
func _multimesh_material(multi: MultiMeshInstance3D) -> Material:
	if multi.multimesh == null or multi.multimesh.mesh == null:
		return null
	var source := multi.multimesh.mesh
	if source.get_surface_count() != 1:
		return null
	return source.surface_get_material(0)


## The material a surface is drawn with: its override when it has one, the mesh's own
## material otherwise.
func surface_material(mesh: MeshInstance3D, index: int) -> Material:
	if mesh.mesh == null:
		return null
	var override := mesh.get_surface_override_material(index)
	if override != null:
		return override
	return mesh.mesh.surface_get_material(index)


## An alpha-blended copy of `material`, or null when it cannot be faded this way (not a
## `BaseMaterial3D`). Depth is left at the default, opaque-only, so the copy writes none.
func faded_copy(material: Material) -> BaseMaterial3D:
	var base := material as BaseMaterial3D
	if base == null:
		return null
	var copy := base.duplicate() as BaseMaterial3D
	copy.set_meta(&"authored_alpha", base.albedo_color.a)
	if copy.transparency == BaseMaterial3D.TRANSPARENCY_DISABLED \
			or copy.transparency == BaseMaterial3D.TRANSPARENCY_ALPHA_SCISSOR \
			or copy.transparency == BaseMaterial3D.TRANSPARENCY_ALPHA_HASH:
		copy.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	if copy.depth_draw_mode == BaseMaterial3D.DEPTH_DRAW_ALWAYS:
		copy.depth_draw_mode = BaseMaterial3D.DEPTH_DRAW_OPAQUE_ONLY
	return copy
