class_name RenderingLightingController
extends RefCounted
## 光照控制器：把 `RenderLightingSettings` 应用到当前场景的灯与环境光。
##
## 灯光属于场景（`docs/ARCHITECTURE.md` §4），所以这里**不创建灯、不删除灯、不重排**，
## 只在原值上做倍率与开关，并在 `release()` 时逐灯还原。四条写入规则：
##
## 1. **环境光**：写 `Environment.ambient_light_energy` / `ambient_light_color`，与
##    `RenderingEnvironmentController` 分开管理字段，互不覆盖。
## 2. **关键光 / 补光**：优先用组标记（`render_key`、`render_fill`）；没有组时退化为
##    「场景里第一盏开启的 DirectionalLight3D 是关键光，其余非阴影本地光是补光」。
##    组标记是给以后的新场景用的显式契约，退化规则保证现有 31 个场景不需要改动。
## 3. **被作者关掉的灯**：`light_hidden_lamps` 会把 `visible == false` 的本地灯打开，
##    并记录哪些灯被打开（这是对场景作者决定的覆盖，必须能完整撤回）。
##    教室的三盏吸顶灯与补光就是这种情况（审计报告 §1.3）。
## 4. **阴影**：`shadow_opacity` 改 `Light3D.shadow_opacity`，
##    `shadow_distance_scale` 缩放 `directional_shadow_max_distance`。
##
## 质量档位另有一条：`RenderingQualityTier.max_shadowed_local_lights` 限制同时投影的
## 本地灯数量，超出者只关阴影、不关灯（`apply_quality_budget()`）。

## 关键光组名。场景作者显式标记用。
const GROUP_KEY := &"render_key"
## 补光组名。
const GROUP_FILL := &"render_fill"

## 灯光节点 id → 原值快照。用实例 id 而不是节点引用，避免持有已被释放的场景节点。
var _saved: Dictionary = {}
var _saved_ambient := {}
var _environment: Environment = null
## 无类型：房间被释放后数组里会留下失效实例，`Array[Light3D]` 每次取用都要
## 把失效实例塞进类型化变量，引擎会报 "Trying to assign invalid previously freed
## instance"。还原路径必须能安全地跨过它们。
var _lights: Array = []
var _hidden_lamps_lit: Array[int] = []
var _written: int = 0
var _active: bool = false
var _last_notes: PackedStringArray = PackedStringArray()


## 绑定当前环境与灯光。`root` 是灯光所在的子树（通常是活动 location）。
## `_lights` 里此刻仍然有效的那些灯。房间切走、旧节点被释放之后，
## `_lights` 里的旧条目会失效；所有遍历都走这里，不再直接读 `_lights`。
func live_lights() -> Array[Light3D]:
	var out: Array[Light3D] = []
	for index in _lights.size():
		var recorded: Object = _lights[index]
		if recorded == null or not is_instance_valid(recorded):
			continue
		var light := recorded as Light3D
		if light != null:
			out.append(light)
	return out


func bind(environment: Environment, root: Node) -> bool:
	if _active:
		release()
	_environment = environment
	_lights.clear()
	if root != null:
		for child in root.find_children("*", "Light3D", true, false):
			_lights.append(child)
	for light: Light3D in live_lights():
		var snapshot := {
			"energy": light.light_energy,
			"color": light.light_color,
			"visible": light.visible,
			"shadow": light.shadow_enabled,
			"shadow_opacity": light.shadow_opacity,
		}
		if light is DirectionalLight3D:
			snapshot["distance"] = (light as DirectionalLight3D).directional_shadow_max_distance
		_saved[light.get_instance_id()] = snapshot
	_saved_ambient = {}
	if _environment != null:
		_saved_ambient["energy"] = _environment.ambient_light_energy
		_saved_ambient["color"] = _environment.ambient_light_color
		_saved_ambient["source"] = _environment.ambient_light_source
	_active = true
	_written = 0
	_hidden_lamps_lit.clear()
	_last_notes = PackedStringArray()
	return _environment != null or not live_lights().is_empty()


func apply(settings: RenderLightingSettings) -> int:
	if not _active:
		return 0
	_written = 0
	_last_notes = PackedStringArray()
	if settings == null or not settings.enabled or settings.is_identity():
		_restore_all()
		return 0
	_apply_ambient(settings)
	var key := _key_light()
	var fill := _fill_lights(key)
	for light: Light3D in live_lights():
		var saved: Dictionary = _saved.get(light.get_instance_id(), {})
		if saved.is_empty():
			continue
		var energy_scale := 1.0
		if light == key:
			energy_scale = settings.key_energy_scale
		elif fill.has(light):
			energy_scale = settings.fill_energy_scale
		if not is_equal_approx(energy_scale, 1.0):
			_set_light(light, "light_energy", float(saved["energy"]) * energy_scale)
		if not is_equal_approx(settings.shadow_opacity, 1.0):
			_set_light(light, "shadow_opacity", settings.shadow_opacity)
		if not is_equal_approx(settings.shadow_distance_scale, 1.0) and light is DirectionalLight3D:
			var directional := light as DirectionalLight3D
			_set_light(directional, "directional_shadow_max_distance",
				float(saved.get("distance", directional.directional_shadow_max_distance)) * settings.shadow_distance_scale)
	_apply_hidden_lamps(settings)
	return _written


func _apply_ambient(settings: RenderLightingSettings) -> void:
	if _environment == null:
		return
	if not is_equal_approx(settings.ambient_energy_scale, 1.0):
		_environment.ambient_light_energy = float(_saved_ambient.get("energy", 1.0)) * settings.ambient_energy_scale
		_written += 1
	if settings.ambient_color_mix > 0.0:
		var base: Color = _saved_ambient.get("color", Color.WHITE)
		_environment.ambient_light_color = base.lerp(settings.ambient_color_tint, settings.ambient_color_mix)
		_written += 1


## 显式点亮被作者关掉的本地灯。只处理 `visible == false` 且不是太阳的灯（太阳关掉通常是
## 夜景设计，不该被一个 profile 点亮）。
func _apply_hidden_lamps(settings: RenderLightingSettings) -> void:
	for light: Light3D in live_lights():
		if light is DirectionalLight3D:
			continue
		var saved: Dictionary = _saved.get(light.get_instance_id(), {})
		if saved.is_empty() or bool(saved["visible"]):
			continue
		if settings.light_hidden_lamps:
			if not _hidden_lamps_lit.has(light.get_instance_id()):
				_hidden_lamps_lit.append(light.get_instance_id())
			if not light.visible:
				light.visible = true
				_written += 1
			light.light_energy = settings.hidden_lamp_energy
		else:
			if light.visible:
				light.visible = false
				_written += 1
			light.light_energy = float(saved["energy"])


## 质量档位：限制同时投影的本地灯。**只关阴影**，不关灯——一盏灯突然消失比投影消失更显眼。
func apply_quality_budget(tier: RenderingQualityTier) -> int:
	if not _active or tier == null:
		return 0
	var budget := tier.max_shadowed_local_lights
	if budget <= 0:
		return 0
	var shadowing: Array[Light3D] = []
	for light: Light3D in live_lights():
		if light is DirectionalLight3D:
			continue
		var saved: Dictionary = _saved.get(light.get_instance_id(), {})
		if saved.is_empty() or not bool(saved["shadow"]):
			continue
		shadowing.append(light)
	var changed := 0
	for index in shadowing.size():
		var light: Light3D = shadowing[index]
		var wanted := index < budget
		if light.shadow_enabled != wanted:
			light.shadow_enabled = wanted
			changed += 1
		if not wanted:
			_last_notes.append("阴影预算：%s 的阴影被 %s 档关闭" % [light.name, String(tier.tier_id)])
	return changed


## 逐灯与逐字段还原。
func release() -> void:
	if not _active:
		return
	_restore_all()
	_active = false
	_written = 0
	_hidden_lamps_lit.clear()


func rebind(environment: Environment, root: Node) -> bool:
	return bind(environment, root)


func light_count() -> int:
	return _lights.size()


func is_active() -> bool:
	return _active


func written_fields() -> int:
	return _written


func last_notes() -> PackedStringArray:
	return _last_notes


func hidden_lamps_lit() -> Array[int]:
	return _hidden_lamps_lit.duplicate()


# --- 内部 -----------------------------------------------------------------------

func _key_light() -> Light3D:
	for light: Light3D in live_lights():
		if light.is_in_group(GROUP_KEY):
			return light
	for light: Light3D in live_lights():
		if light is DirectionalLight3D and light.visible:
			return light
	return null


func _fill_lights(key: Light3D) -> Array[Light3D]:
	var found: Array[Light3D] = []
	for light: Light3D in live_lights():
		if light == key:
			continue
		if light.is_in_group(GROUP_FILL):
			found.append(light)
	if not found.is_empty():
		return found
	# 退化规则：非关键的、不投影的本地光当补光。投影的本地光通常是作者刻意打的形状光，
	# 压它会把构图里的影子一起改掉。
	for light: Light3D in live_lights():
		if light == key or light is DirectionalLight3D:
			continue
		var saved: Dictionary = _saved.get(light.get_instance_id(), {})
		if saved.is_empty() or not bool(saved["shadow"]):
			found.append(light)
	return found


func _set_light(light: Light3D, property: String, value: Variant) -> void:
	if light.get(property) == value:
		return
	light.set(property, value)
	_written += 1


func _restore_all() -> void:
	# 用 `Object` 逐个取：旧房间被释放之后，数组里的元素是失效实例，
	# 把它放进 `Light3D` 类型的循环变量会触发
	# "Trying to assign invalid previously freed instance"。
	for light: Light3D in live_lights():
		var saved: Dictionary = _saved.get(light.get_instance_id(), {})
		if saved.is_empty():
			continue
		light.light_energy = float(saved["energy"])
		light.light_color = saved["color"]
		light.visible = bool(saved["visible"])
		light.shadow_enabled = bool(saved["shadow"])
		light.shadow_opacity = float(saved["shadow_opacity"])
		# 方向光的阴影距离也在快照里，见 `apply()` 的 distance 键。
		if saved.has("distance") and light is DirectionalLight3D:
			(light as DirectionalLight3D).directional_shadow_max_distance = float(saved["distance"])
	if _environment != null and not _saved_ambient.is_empty():
		_environment.ambient_light_energy = float(_saved_ambient["energy"])
		_environment.ambient_light_color = _saved_ambient["color"]
		_environment.ambient_light_source = int(_saved_ambient["source"])
