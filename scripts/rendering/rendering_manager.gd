class_name RenderingManager
extends Node
## 表现主义渲染框架的总入口：**编排者，不是实现者**。
##
## 它只做四件事，其余全部委托：
##
## 1. **绑定**当前场景的 `WorldEnvironment`、相机和灯光（`bind_scene`）；
## 2. 把一份 `RenderingProfile` 按模块分发给 5 个控制器（环境 / 光照 / 大气 / 后处理 /
##    人物），并汇总每个模块的报告；
## 3. 持有画质档位，把档位削减后的 Profile 交给控制器（`set_quality`）；
## 4. 提供叙事接口 `bridge()`（过渡、脉冲、恢复）与调试快照 `describe()`。
##
## 它**不认识**剧情、对话、任务、存档；也不持有任何场景角色。挂在 `main.tscn` 里即可，
## 但**默认不指定 Profile**：没有被要求时，`_ready()` 后画面与加入框架之前相同。
##
## 模块边界（每个控制器一个文件、一份责任）：
##
## | 模块 | 控制器 | 写什么 |
## |---|---|---|
## | 环境 | `RenderingEnvironmentController` | `Environment` 的色调映射/辉光/遮蔽/反射/景深 |
## | 光照 | `RenderingLightingController` | 灯的强度/阴影/环境光 |
## | 大气 | `RenderingAtmosphereController` | `fog_*` / `volumetric_fog_*` |
## | 后处理 | `RenderingPostProcessController` | 合成层节点 + 调色 + 艺术化 |
## | 人物 | `CharacterMaterialSystem` | 角色表面的材质副本参数 |
##
## 恢复：`apply_profile(null)` 或 `restore_baseline()` 让所有控制器 `release()`，逐字段写回
## 绑定时的原值。**这不是「看起来一样」，而是同一组值。**

signal profile_applied(profile: RenderingProfile)
signal quality_changed(tier: RenderingQualityTier)
## 在一次过渡或切换开始时发出。叙事层可以据此暂停快进/等待画面稳定。
signal transition_requested(profile_id: StringName, seconds: float)

## 可切换的 Profile 清单。叙事层按 id 请求（`switch_to`），调试工具用它列菜单。
## 留空时 `profile_by_id()` 仍会去 `assets/rendering/profiles/` 找同名文件。
@export var available_profiles: Array[RenderingProfile] = []
@export var default_profile: RenderingProfile = null
@export var default_quality: RenderingQualityTier = null

## Profile 的默认目录：`profile_by_id()` 的兜底查找路径。
const PROFILE_DIR := "res://assets/rendering/profiles/"
## 场景里要绑定的环境所在子树。为空时用 `get_parent()`（通常是 main 场景根）。
@export var scene_root_path: NodePath = ^".."
## 相机。为空时取 `scene_root_path` 下第一盏 current 的 Camera3D。
@export var camera_path: NodePath = ^""

var _environment_controller := RenderingEnvironmentController.new()
var _lighting_controller := RenderingLightingController.new()
var _atmosphere_controller := RenderingAtmosphereController.new()
var _post_controller: RenderingPostProcessController = null
var _character_system := CharacterMaterialSystem.new()
var _bridge: NarrativeRenderBridge = null

var _world_environment: WorldEnvironment = null
var _camera: Camera3D = null
var _scene_root: Node = null
## 当前活动房间（`LocationHost` 的 `_current`）。环境、灯光与角色的作用域。
var _location: Node = null
## 房间宿主，监听它的 `location_entered`。
var _location_host: Node = null
var _is_ready := false
var _profile: RenderingProfile = null
var _current: RenderingProfile = null
var _quality: RenderingQualityTier = null
var _pulse := 0.0
var _force_quality: RenderingQualityTier = null
var _last_report: Dictionary = {}
var _transition_duration := 0.0
var _transition_speed := 1.0


func _ready() -> void:
	_post_controller = RenderingPostProcessController.new(_environment_controller)
	_post_controller.mount(self)
	_bridge = NarrativeRenderBridge.new(self)
	scene_root_path = scene_root_path if not scene_root_path.is_empty() else ^".."
	_scene_root = get_node_or_null(scene_root_path)
	_is_ready = true
	if _scene_root != null:
		# 先绑主场景（找到 CameraRig 下的相机、记下 LocationHost），再绑**已经在**的那个房间。
		# `_ready()` 通常早于第一个房间加载：那时 `bind_location(null)` 只是把相机接好，
		# 真正的环境绑定由 `location_entered` 触发。
		bind_scene(_scene_root, _camera_at(camera_path) if not camera_path.is_empty() else _camera_for(_scene_root))
		var current := _current_location()
		if current != null:
			bind_location(current)
	apply_quality(default_quality)
	if default_profile != null:
		apply_profile(default_profile)


func _exit_tree() -> void:
	if _location_host != null and is_instance_valid(_location_host) \
			and _location_host.location_entered.is_connected(_on_location_entered):
		_location_host.location_entered.disconnect(_on_location_entered)
	release_all()


func _process(delta: float) -> void:
	if _bridge == null:
		return
	if _bridge.advance(delta):
		_frame_reports += 1


## 绑定一个场景：找到（或使用传入的）WorldEnvironment、相机、灯光子树。
## 场景切换时可以再次调用；旧的绑定会先逐字段还原。
func bind_scene(root: Node, camera: Camera3D = null) -> bool:
	if not _is_ready:
		# `_ready()` 之前的调用（例如测试里在 add_child 之后立刻 bind）直接接受，
		# 因为控制器本身不需要节点生命周期，只有合成层挂载需要。
		_is_ready = true
	if root == null:
		return false
	_scene_root = root
	_watch_location_host()
	replace_environment(_find_world_environment(root))
	_camera = camera if camera != null else _camera_for(root)
	return _world_environment != null


## 绑定**当前活动的房间**，这是真实游戏里唯一正确的绑定方式。
##
## 为什么不能只用 `bind_scene(Main)`：房间不是 `Main` 的子节点，而是
## `Main/LocationHost/<room>`；`WorldEnvironment` 与灯光都长在房间里。用 `Main` 去
## `find_children()` 在房间还没进来时找到的是别的房间／什么也找不到，而房间切走之后
## `Main` 下已经没有它了。所以：
##
## - **环境与灯光的作用域是房间**（`scope` = 活动 location）；
## - **相机的作用域是主场景**（`CameraRig/Camera3D` 在 `Main` 下，不随房间重建）；
## - 角色系统的作用域也是房间（人物在房间里）。
##
## 旧房间的还原由 `replace_environment()` 里的 `release_all()` 完成，并且发生在
## **绑定新房间之前**——那时旧房间的节点还在（`LocationHost` 是 `location_entered`
## 发出之后再 `queue_free` 吗？不是：它在 emit 之前就 `remove_child` 了）。所以
## 这里额外做一件事：`location_entered` 发出时旧房间已经被移出树，控制器持有的
## 旧环境指针可能已经失效，`release()` 因此必须能安全地作用于「已离开树的 Environment
## 资源」——`Environment` 是 Resource，节点没了它仍然有效，写回是安全的。
func bind_location(location: Node) -> bool:
	if location == null:
		if _scene_root == null:
			return false
		return bind_scene(_scene_root)
	if _scene_root == null:
		_scene_root = location
	_watch_location_host()
	# 环境一定在房间里找；找不到才退回主场景（有些房间把环境放在父级）。
	var world := _find_world_environment(location)
	if world == null:
		world = _find_world_environment(_scene_root)
	if _camera == null:
		_camera = _camera_at(camera_path) if not camera_path.is_empty() else _camera_for(_scene_root)
	# 顺序要紧：`replace_environment_for()` 第一件事是 `release_all()`，而它按
	# `_location` 找人物质材来还原。如果先把 `_location` 换成新房间，还原就会写到
	# 新房间上，旧房间的人物材质**永远**留在 Profile 写的那个材质上。
	# 所以先还原（此时 `_location` 还是旧的），再换指针。
	replace_environment_for(world, location)
	_location = location
	return world != null


## `replace_environment()` 的实现，额外指定「灯光与角色的作用域」。
## 房间切换与场景绑定共用这一条路径，保证两处的还原/重放顺序一致。
func replace_environment_for(world: WorldEnvironment, scope: Node) -> bool:
	# 1) 先还原旧环境（逐字段写回场景原值）。此时旧房间可能已离开树，
	#    但 Environment 是 Resource，指针仍然有效。
	if _current != null:
		release_all()
	elif _environment_controller.is_active() or _lighting_controller.is_active():
		# 即使没有 Profile，只要写过就要还原（例如默认 Profile 被清空之后）。
		release_all()
	_world_environment = world
	var environment: Environment = null if world == null else world.environment
	# 2) 再绑定新环境。灯光的根用房间，而不是 Main：否则新房间的灯一颗也拿不到。
	_environment_controller.bind(world, _camera)
	_atmosphere_controller.bind(environment)
	_lighting_controller.bind(environment, scope if scope != null else _scene_root)
	# 3) 新场景继承**当前有效**的 Profile，并把 QualityTier 重新应用一遍
	#    （灯光阴影预算只存在于控制器里，重新 bind 会把它们丢掉）。
	if _quality != null:
		_lighting_controller.apply_quality_budget(_quality)
		if _post_controller != null:
			_post_controller.set_force_lite(_quality.tier_id == &"performance")
	if _current != null:
		_apply_resolved(_resolve(_profile if _profile != null else _current))
	return world != null


## 找到 `LocationHost` 并监听 `location_entered`。
##
## 这是「真实游戏里房间切换」唯一的接线点：管理器的 `_ready()` 早于第一个房间加载，
## 而房间此后还会换两次、三次。没有这条监听，控制器会一直指着第一个房间的
## `WorldEnvironment`——而那个节点在第一次换房时就被 `queue_free` 了。
func _watch_location_host() -> void:
	if _location_host != null and is_instance_valid(_location_host):
		return
	var root: Node = _scene_root if _scene_root != null else get_parent()
	if root == null:
		return
	# 不按脚本类名找（`LocationHost` 是脚本类，`find_children` 的类型参数认引擎类），
	# 而是按「有 load_location() 且有 location_entered 信号」这个能力契约找：
	# 这是一条鸭子类型契约，测试替身也能满足它。
	var host: Node = root if _is_location_host(root) else null
	if host == null:
		for node: Node in root.find_children("*", "Node3D", true, false):
			if _is_location_host(node):
				host = node
				break
	if host == null:
		return
	_location_host = host
	if not _location_host.location_entered.is_connected(_on_location_entered):
		_location_host.location_entered.connect(_on_location_entered)
	# 监听上之后立刻补一次：`_ready()` 绑定时房间可能已经在了，也可能还没。
	var current: Variant = _location_host.get_current() if _location_host.has_method("get_current") else null
	if current is Node and is_instance_valid(current):
		_location = current


func _on_location_entered(location: Node, _spawn_id: StringName) -> void:
	bind_location(location)


func _is_location_host(node: Node) -> bool:
	return node != null and node.has_method("load_location") and node.has_signal("location_entered")


## `LocationHost` 现在挂着的房间；宿主还没找到或还没加载时返回 null。
func _current_location() -> Node:
	if _location_host == null or not is_instance_valid(_location_host):
		return null
	if not _location_host.has_method("get_current"):
		return null
	var current: Variant = _location_host.get_current()
	return current if current is Node and is_instance_valid(current) else null


## 当前绑定的房间（调试与测试读）。
func current_location() -> Node:
	return _location


## 合成层（调试与测试读）。测试直接读它的 shader 参数，而不是信管理器的报告。
func artistic_layer() -> RenderingArtisticLayer:
	if _post_controller == null:
		return null
	return _post_controller.layer()


## 当前绑定的相机（调试与测试读）。相机不随房间重建，始终是 `CameraRig/Camera3D`。
func camera() -> Camera3D:
	return _camera


## 换绑环境（房间切换时调用）。先把旧环境逐字段还原，再绑定新的。
func replace_environment(world: WorldEnvironment) -> bool:
	if _current != null:
		release_all()
	_world_environment = world
	var environment: Environment = null if world == null else world.environment
	_environment_controller.bind(world, _camera)
	_atmosphere_controller.bind(environment)
	_lighting_controller.bind(environment, _scene_root)
	if _current != null:
		# 保持当前画面：新房间立即得到同一个 Profile（不加过渡）。
		# 走 `apply_profile()` 而不是 `_apply_resolved(_current)`：后者会跳过
		# 质量档重解析，新房间就拿不到当前档位的预算。
		apply_profile(_profile if _profile != null else _current)
	return world != null


func set_camera(camera: Camera3D) -> void:
	_camera = camera
	if _world_environment != null:
		_environment_controller.rebind(_world_environment, _camera)


func apply_quality(tier: RenderingQualityTier) -> void:
	var previous := _quality
	_quality = tier
	if tier != null:
		RenderingServer.directional_shadow_atlas_set_size(tier.directional_shadow_atlas, true)
		var scale := tier.render_scale
		if get_viewport() != null and not is_equal_approx(scale, 1.0):
			get_viewport().scaling_3d_scale = scale
		if _post_controller != null:
			_post_controller.set_force_lite(tier.tier_id == &"performance")
		_lighting_controller.apply_quality_budget(tier)
	if previous != tier:
		quality_changed.emit(tier)
	if _current != null:
		# 必须重新走 `_resolve()`：`_current` 是上一档位削减**之后**的 Profile，
		# 直接重放它等于把旧档位的削减结果又写一遍——切到 performance 也不会
		# 关掉体积雾/SSAO，切回 high 也不会把它们还回来。
		_apply_resolved(_resolve(_profile if _profile != null else _current))


## 立即应用一份 Profile（不做过渡）。`null` = 回到场景原样。
func apply_profile(profile: RenderingProfile) -> Dictionary:
	_profile = profile
	_ensure_bound()
	var resolved := _resolve(profile)
	_apply_resolved(resolved)
	if _bridge != null:
		transition_requested.emit(current_profile_id(), _transition_duration)
	return _last_report


## bridge 在开始一次过渡时调用，让 `transition_requested` 带上时长。
func note_transition(seconds: float) -> void:
	_transition_duration = seconds


## 过渡用：应用 `a` 与 `b` 之间 `weight` 处的插值结果。不动 `_profile`（它表示目标）。
func apply_blended(a: RenderingProfile, b: RenderingProfile, weight: float) -> Dictionary:
	_ensure_bound()
	# `null` 表示「场景原样」，不是一个空结构体：用基线端点插值。
	var left: RenderingProfile = a if a != null else baseline_profile()
	var right: RenderingProfile = b if b != null else baseline_profile()
	var blended: RenderingProfile = RenderingProfile.new().blend(left, right, weight)
	var resolved := _resolve(blended)
	_apply_resolved(resolved)
	return _last_report


## 回到绑定时的基线。
func restore_baseline() -> void:
	_profile = null
	_current = null
	release_all()


## 让所有控制器释放写入，逐字段还原。
func release_all() -> void:
	_environment_controller.release()
	_lighting_controller.release()
	_atmosphere_controller.release()
	if _post_controller != null:
		_post_controller.shutdown()
	# 人物材质在房间里；用 Main 遍历既找不到，也会在换房后写到已经不存在的树上。
	var character_scope: Node = _location if _location != null else _scene_root
	if character_scope != null:
		_character_system.revert(character_scope)
	_last_report = {}


## 按 id 切到某个 Profile（从 `available_profiles` 里找）。叙事层与调试工具用这个，
## 因为它们通常只有 id（来自数据文件/命令行），没有加载好的资源。
## 找不到时返回 false 并保留当前画面；`seconds <= 0` 表示立刻切换。
func switch_to(profile_id: StringName, seconds: float = 1.0) -> bool:
	var profile := profile_by_id(profile_id)
	if profile == null:
		return false
	if seconds <= 0.0:
		apply_profile(profile)
		return true
	return _bridge.request_profile(profile, seconds, "switch_to(%s)" % profile_id)


## 按 id 找 Profile 资源（先查 `available_profiles`，再查默认目录）。
func profile_by_id(profile_id: StringName) -> RenderingProfile:
	for entry: RenderingProfile in available_profiles:
		if entry != null and entry.profile_id == profile_id:
			return entry
	return load(PROFILE_DIR + String(profile_id) + ".tres") as RenderingProfile


## `available_profiles` 里全部 id（调试工具/编辑器面板列菜单用）。
func profile_ids() -> Array[StringName]:
	var ids: Array[StringName] = []
	for entry: RenderingProfile in available_profiles:
		if entry != null and not entry.profile_id.is_empty():
			ids.append(entry.profile_id)
	return ids


## 艺术化层的瞬时额外强度（由 bridge 的 pulse 驱动）。
func set_artistic_pulse(value: float) -> void:
	_pulse = clampf(value, 0.0, 1.0)
	if _current != null:
		_ensure_bound()
		_apply_resolved(_resolve(_profile if _profile != null else _current))


## 当前目标 Profile 的副本（过渡中断时作为新的起点）。
func current_profile_copy() -> RenderingProfile:
	return null if _current == null else _current.duplicate_profile()


func current_profile() -> RenderingProfile:
	return _current


func current_profile_id() -> StringName:
	return &"" if _current == null else _current.profile_id


func quality() -> RenderingQualityTier:
	return _quality


func bridge() -> NarrativeRenderBridge:
	return _bridge


func is_ready() -> bool:
	return _is_ready


func world_environment() -> WorldEnvironment:
	return _world_environment


func environment() -> Environment:
	return null if _world_environment == null else _world_environment.environment


func character_system() -> CharacterMaterialSystem:
	return _character_system


## 调试快照：不含节点引用，可以安全打印或写进日志。
func describe() -> Dictionary:
	return {
		"ready": _is_ready,
		"method": RenderFrameworkSupport.method_name(),
		"capabilities": RenderFrameworkSupport.describe(),
		"profile": current_profile_id(),
		"profile_name": "" if _current == null else _current.display_name,
		"quality": "" if _quality == null else String(_quality.tier_id),
		"pulse": _pulse,
		"bound_environment": _world_environment != null,
		"bound_camera": _camera != null,
		"lights": _lighting_controller.light_count(),
		"characters": _character_system.overridden_count(),
		"last_report": _last_report,
		"bridge": null if _bridge == null else _bridge.describe(),
		"support_notes": RenderFrameworkSupport.notes(),
	}


# --- 内部 -----------------------------------------------------------------------

## 能力修正 + 档位削减。返回实际要兑现的 Profile。
##
## 顺序是固定的：**先按渲染方法关掉不可兑现的效果**（那是硬件事实），**再按档位削减**
## （那是预算决定）。反过来会让档位削减记录里混入「本来就不支持」的条目，调试时无法分辨。
## 场景原样的 Profile 表示：过渡的 `null` 一侧（= 不指定 Profile）用它当端点，
## 否则插值会从结构体默认值出发（`tonemap_exposure` 默认 0 = 「保持场景原值」），
## 于是「从原样进入某个 Profile」的第一帧是一段亮度断崖。
func baseline_profile() -> RenderingProfile:
	_ensure_bound()
	return _environment_controller.baseline_profile()


## 确保控制器处于「可以写」的状态。
##
## `release_all()` 会把三个控制器置为 inactive（还原写完的字段），但**不解除绑定**——
## 它们仍然记得那份 Environment / WorldEnvironment / 相机。`restore_baseline()` 之后
## 再 `apply_profile()` 是完全正常的一步（游玩过程中回到场景原样，然后剧情又切了一次），
## 而曾经的实现只 release 不重新 arm：之后每一次 apply 都写进一个 inactive 的控制器，
## **静默地什么都不做**，只有 `written_fields()` 为 0 这一条线索。
##
## 所以每个写入口先走这里：需要时按当前绑定的对象重新 bind 一次（bind 会重新采样基线，
## 而这时环境已经被 release 还原成基线，采样结果与第一次 bind 相同）。
func _ensure_bound() -> void:
	if _world_environment == null:
		return
	# 三个控制器一起判断、一起重新绑定：`release_all()` 总是三个一起释放，
	# 所以「有一个 idle」就等于「三个都 idle」。分开判断会在某个控制器单独
	# 释放时留下「一半 active」的状态，那比全 idle 更难查。
	if _environment_controller.is_active() and _atmosphere_controller.is_active() \
			and _lighting_controller.is_active():
		return
	_environment_controller.bind(_world_environment, _camera)
	_atmosphere_controller.bind(_world_environment.environment)
	_lighting_controller.bind(_world_environment.environment, _scene_root)


func _resolve(profile: RenderingProfile) -> RenderingProfile:
	if profile == null:
		return null
	var notes: Array[String] = []
	var resolved := profile.enforce_capabilities(notes)
	var tier := _force_quality if _force_quality != null else _quality
	if tier != null:
		resolved = tier.apply_to(resolved, notes)
	_resolution_notes = notes
	return resolved


var _resolution_notes: Array[String] = []
## 本帧是否有过渡在推进写入（调试面板读它，避免无谓的重绘）。
var _frame_reports := 0


func _apply_resolved(profile: RenderingProfile) -> void:
	_current = profile
	var report: Dictionary = {"profile": &"" if profile == null else profile.profile_id, "modules": {}}
	var post: RenderPostSettings = null
	var artistic: RenderArtisticSettings = null
	if profile != null:
		var lighting := profile.lighting
		report["modules"]["lighting"] = _lighting_controller.apply(lighting)
		var atmosphere := profile.atmosphere
		report["modules"]["atmosphere"] = _atmosphere_controller.apply(atmosphere)
		post = profile.post
		artistic = profile.artistic
		var characters := profile.characters
		# 人物模型长在房间里。用 `_scene_root`（Main）遍历既找不到、也会在换房后
		# 把旧房间的材质改回来——那时旧房间已经不在树上。
		var character_scope: Node = _location if _location != null else _scene_root
		if characters != null and characters.has_any_effect() and character_scope != null:
			report["modules"]["characters"] = _character_system.apply_to(
				character_scope, characters, _character_presets)
		elif character_scope != null:
			_character_system.revert(character_scope)
	else:
		release_all()
	if _post_controller != null:
		var post_with_pulse := _with_pulse(post, artistic)
		var post_report: Dictionary = _post_controller.apply(post_with_pulse[0], post_with_pulse[1])
		report["modules"]["post"] = post_report
		report["modules"]["artistic"] = post_report
	report["notes"] = _resolution_notes.duplicate()
	report["support"] = RenderFrameworkSupport.notes()
	_last_report = report
	profile_applied.emit(profile)


## 把脉冲叠加到艺术化层：脉冲只影响「不稳定」类参数（颗粒、流动、抖动），
## 不改变颜色/曝光——否则一次剧情事件会把整个房间的调色改掉再改回来。
func _with_pulse(post: RenderPostSettings, artistic: RenderArtisticSettings) -> Array:
	if is_zero_approx(_pulse):
		return [post, artistic]
	var pulsed := artistic
	if artistic == null:
		pulsed = RenderArtisticSettings.new()
		pulsed.enabled = true
		pulsed.flow_strength = 0.0
	else:
		pulsed = artistic.duplicate(true) as RenderArtisticSettings
	pulsed.grain = clampf(pulsed.grain + _pulse * 0.35, 0.0, 1.0)
	pulsed.flow_strength = clampf(pulsed.flow_strength + _pulse * 0.012, 0.0, 0.05)
	pulsed.instability = clampf(pulsed.instability + _pulse * 0.4, 0.0, 1.0)
	if artistic == null:
		pulsed.grain = clampf(_pulse * 0.35, 0.0, 1.0)
		pulsed.flow_strength = clampf(_pulse * 0.012, 0.0, 0.05)
		pulsed.instability = clampf(_pulse * 0.4, 0.0, 1.0)
	return [post, pulsed]


## 人物材质预设（部位 → 预设）。由场景/Showcase 通过 `set_character_presets` 注入；
## 框架本身不内置一份「通用预设」，因为那等于替美术决定皮肤怎么画。
var _character_presets: Dictionary = {}


func set_character_presets(presets: Dictionary) -> void:
	_character_presets = presets
	if _current != null:
		_apply_resolved(_resolve(_profile if _profile != null else _current))


func character_presets() -> Dictionary:
	return _character_presets


func _find_world_environment(root: Node) -> WorldEnvironment:
	if root == null:
		return null
	var own := root as WorldEnvironment
	if own != null:
		return own
	var found := root.find_children("*", "WorldEnvironment", true, false)
	return found[0] as WorldEnvironment if not found.is_empty() else null


## 从 `camera_path` 取相机（相对 `scene_root_path`）。路径失效时退回 `_camera_for()`，
## 不报错：相机通常由 `CameraRig` 在运行时换，写死的路径过期是正常现象。
func _camera_at(path: NodePath) -> Camera3D:
	var direct := get_node_or_null(path)
	if direct is Camera3D:
		return direct as Camera3D
	return _camera_for(_scene_root)


func _camera_for(root: Node) -> Camera3D:
	if root == null:
		return null
	var camera: Camera3D = root.get_viewport().get_camera_3d() if root.is_inside_tree() else null
	if camera != null:
		return camera
	var found := root.find_children("*", "Camera3D", true, false)
	if found.is_empty():
		return null
	for node in found:
		var candidate := node as Camera3D
		if candidate != null and candidate.current:
			return candidate
	return found[0] as Camera3D
