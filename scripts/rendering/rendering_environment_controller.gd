class_name RenderingEnvironmentController
extends RefCounted
## 环境控制器：把一个 Profile 的 `post` 部分写进「当前活动的 WorldEnvironment」。
##
## **一个写者、一份快照、一次还原。**
##
## - 只认当前活动的 `WorldEnvironment`（由 `RenderingManager.bind_environment()` 指定，
##   默认取场景里唯一的那个），不遍历、不猜。
## - 第一次写入前，逐字段记下原值（`Environment` 的全部相关属性 + `CameraAttributes` 的
##   景深字段）。`release()` 逐字段写回，因此「关掉框架」得到的画面与打开框架之前相同，
##   而不是「看起来差不多」。
## - 场景切换时调用 `rebind()`：先把旧的还原，再对新环境重新记录。
## - 只在数值变化时写：`Environment` 的大部分属性写入会触发渲染服务器的状态更新，
##   每帧无条件重写（例如过渡期间）会带来可以避免的 CPU 开销。`_write` 系列函数内部
##   比较后跳过相同值。
##
## 场景自己的 `WorldEnvironment` 是场景作者的决定（`docs/ARCHITECTURE.md` §4），
## 本控制器**不删除、不替换**它；`release()` 之后它仍是最初那份配置。

## 记录过的原值。键是 `Environment` 属性名。
var _saved: Dictionary = {}
## 记录过原值的 `CameraAttributes`（没有则 null）。
var _saved_camera: CameraAttributes = null
var _saved_dof_far_enabled := false
var _saved_dof_far_distance := 0.0
var _saved_dof_far_transition := 0.0
var _camera: Camera3D = null
var _environment: Environment = null
var _world: WorldEnvironment = null
## 当前是否持有一次写入（即 `release()` 有意义）。
var _active: bool = false
## 最近一次写入的字段数，供调试与测试读取。
var written_count := 0
var written_camera_count := 0
var _last_notes: PackedStringArray = PackedStringArray()

## 本控制器管理的 `Environment` 字段。只认这些，避免误碰别的系统设置的属性。
##
## **雾不在列表里**（`fog_*` / `volumetric_fog_*`）：它们归
## `RenderingAtmosphereController`。曾经这里也列了它们，于是「profile 关掉 post 模块」
## 会让本控制器把 atmosphere 写下的雾一起按快照还原——模块边界失效，测试
## `rendering_switch` 的 `单效果开关` 一条就是这么红的。同一个字段只能有一个写者。
const MANAGED_FIELDS: Array[String] = [
	"tonemap_mode",
	"tonemap_exposure",
	"tonemap_white",
	"glow_enabled",
	"glow_intensity",
	"glow_bloom",
	"glow_hdr_threshold",
	"glow_blend_mode",
	"glow_levels/1",
	"glow_levels/2",
	"glow_levels/3",
	"glow_levels/4",
	"glow_levels/5",
	"glow_levels/6",
	"glow_levels/7",
	"ssao_enabled",
	"ssao_radius",
	"ssao_intensity",
	"ssao_power",
	"ssil_enabled",
	"ssr_enabled",
]


## 绑定当前活动的世界环境与相机。会先释放上一份绑定（如果还有写入）。
## 返回是否成功绑定（没有 `WorldEnvironment` 时返回 false 并保持空闲状态）。
func bind(world: WorldEnvironment, camera: Camera3D) -> bool:
	if _active:
		release()
	_world = world
	_camera = camera
	_environment = null if world == null else world.environment
	if _environment == null:
		return false
	_saved.clear()
	for field in MANAGED_FIELDS:
		if _has_field(field):
			_saved[field] = _environment.get(field)
	_saved_camera = null
	_saved_dof_far_enabled = false
	_saved_dof_far_distance = 0.0
	_saved_dof_far_transition = 0.0
	if _camera != null and _camera.attributes != null:
		var practical := _camera.attributes as CameraAttributesPractical
		if practical != null:
			_saved_camera = practical
			_saved_dof_far_enabled = practical.dof_blur_far_enabled
			_saved_dof_far_distance = practical.dof_blur_far_distance
			_saved_dof_far_transition = practical.dof_blur_far_transition
	_active = true
	written_count = 0
	written_camera_count = 0
	_last_notes = PackedStringArray()
	return true


## 场景原样在「Profile 语言」里的样子：用绑定时记录的快照拼出一份 Profile，
## 让过渡可以把 `null`（= 不指定 Profile）当作一个有具体数值的端点。
##
## 只用能得到真实数值的字段：雾的开关/密度/颜色（大气控制器的快照同源）、
## 色调映射算子与曝光。没绑定时返回 `null`。
func baseline_profile() -> RenderingProfile:
	if _environment == null:
		return null
	var out := RenderingProfile.new()
	var post := RenderPostSettings.new()
	post.enabled = true
	post.tonemap_mode_enabled = true
	post.tonemap_mode = int(_saved.get("tonemap_mode", _environment.tonemap_mode))
	post.tonemap_exposure = float(_saved.get("tonemap_exposure", _environment.tonemap_exposure))
	post.tonemap_white = float(_saved.get("tonemap_white", _environment.tonemap_white))
	post.glow_enabled = bool(_saved.get("glow_enabled", _environment.glow_enabled))
	post.ssao_enabled = bool(_saved.get("ssao_enabled", _environment.ssao_enabled))
	post.ssil_enabled = bool(_saved.get("ssil_enabled", _environment.ssil_enabled))
	post.ssr_enabled = bool(_saved.get("ssr_enabled", _environment.ssr_enabled))
	out.post = post
	return out


## 把 `settings` 写进绑定的 Environment（外加相机景深）。
## 返回实际写入的字段数；未绑定或 `settings` 未启用时返回 0 且不写。
func apply(settings: RenderPostSettings) -> int:
	if not _active or _environment == null:
		return 0
	if settings == null or not settings.enabled:
		# 关掉后处理模块：把本模块管理的字段还原到原值，让画面回到场景自己的配置。
		_restore_managed_fields()
		return 0
	written_count = 0
	written_camera_count = 0
	_last_notes = PackedStringArray()

	if settings.tonemap_mode_enabled:
		_write_field("tonemap_mode", settings.tonemap_mode)
		_write_field("tonemap_exposure", settings.tonemap_exposure if settings.tonemap_exposure > 0.0 else _saved.get("tonemap_exposure", 1.0))
		if not is_zero_approx(settings.tonemap_white):
			_write_field("tonemap_white", settings.tonemap_white)
	else:
		_restore_field("tonemap_mode")
		_restore_field("tonemap_exposure")
		_restore_field("tonemap_white")

	_write_glow(settings)
	_write_ssao(settings)
	_write_screen_space(settings)
	_write_fog_from_post(settings)
	_write_dof(settings)
	return written_count + written_camera_count


func _write_glow(settings: RenderPostSettings) -> void:
	if settings.glow_enabled:
		_write_field("glow_enabled", true)
		_write_field("glow_intensity", settings.glow_intensity)
		_write_field("glow_bloom", settings.glow_bloom)
		_write_field("glow_hdr_threshold", settings.glow_hdr_threshold)
		_write_field("glow_blend_mode", settings.glow_blend_mode)
		for level in range(1, 8):
			_write_field("glow_levels/%d" % level, 1.0 if level <= settings.glow_levels else 0.0)
	else:
		for field in ["glow_enabled", "glow_intensity", "glow_bloom", "glow_hdr_threshold", "glow_blend_mode"]:
			_restore_field(field)
		for level in range(1, 8):
			_restore_field("glow_levels/%d" % level)


func _write_ssao(settings: RenderPostSettings) -> void:
	if settings.ssao_enabled:
		if not RenderFrameworkSupport.supports(RenderFrameworkSupport.Capability.SSAO):
			RenderFrameworkSupport.note_unsupported(RenderFrameworkSupport.Capability.SSAO, "RenderPostSettings.ssao_enabled")
			_last_notes.append("SSAO 不可用，已跳过")
		else:
			_write_field("ssao_enabled", true)
			_write_field("ssao_radius", settings.ssao_radius)
			_write_field("ssao_intensity", settings.ssao_intensity)
			_write_field("ssao_power", settings.ssao_power)
	else:
		_restore_field("ssao_enabled")
		_restore_field("ssao_radius")
		_restore_field("ssao_intensity")
		_restore_field("ssao_power")


func _write_screen_space(settings: RenderPostSettings) -> void:
	if settings.ssil_enabled and RenderFrameworkSupport.supports(RenderFrameworkSupport.Capability.SSIL):
		_write_field("ssil_enabled", true)
	elif settings.ssil_enabled:
		RenderFrameworkSupport.note_unsupported(RenderFrameworkSupport.Capability.SSIL, "RenderPostSettings.ssil_enabled")
	else:
		_restore_field("ssil_enabled")
	if settings.ssr_enabled and RenderFrameworkSupport.supports(RenderFrameworkSupport.Capability.SSR):
		_write_field("ssr_enabled", true)
	elif settings.ssr_enabled:
		RenderFrameworkSupport.note_unsupported(RenderFrameworkSupport.Capability.SSR, "RenderPostSettings.ssr_enabled")
	else:
		_restore_field("ssr_enabled")


## 后处理模块不拥有雾（大气模块拥有）；这里只处理 `RenderPostSettings` 明确要求的雾字段，
## 保持「一个字段只有一个写者」的边界：`RenderPostSettings` 没有雾字段，因此什么也不做。
func _write_fog_from_post(_settings: RenderPostSettings) -> void:
	pass


func _write_dof(settings: RenderPostSettings) -> void:
	var practical := _saved_camera as CameraAttributesPractical
	if practical == null:
		if settings.dof_enabled:
			RenderFrameworkSupport.note_unsupported(RenderFrameworkSupport.Capability.DEPTH_OF_FIELD, "相机没有 CameraAttributesPractical")
			_last_notes.append("景深需要相机的 CameraAttributesPractical，当前相机没有，已跳过")
		return
	if settings.dof_enabled and RenderFrameworkSupport.supports(RenderFrameworkSupport.Capability.DEPTH_OF_FIELD):
		practical.dof_blur_far_enabled = true
		practical.dof_blur_far_distance = settings.dof_far_distance
		practical.dof_blur_far_transition = settings.dof_far_transition
		written_camera_count += 3
	else:
		if settings.dof_enabled:
			RenderFrameworkSupport.note_unsupported(RenderFrameworkSupport.Capability.DEPTH_OF_FIELD, "RenderPostSettings.dof_enabled")
		practical.dof_blur_far_enabled = _saved_dof_far_enabled
		practical.dof_blur_far_distance = _saved_dof_far_distance
		practical.dof_blur_far_transition = _saved_dof_far_transition


## 还原本控制器写过的全部字段，并结束本次持有。
func release() -> void:
	if not _active:
		return
	_restore_managed_fields()
	_active = false
	written_count = 0
	written_camera_count = 0


## 场景切换：旧环境还原后换绑新的。
func rebind(world: WorldEnvironment, camera: Camera3D) -> bool:
	return bind(world, camera)


func environment() -> Environment:
	return _environment


func is_active() -> bool:
	return _active


func written_fields() -> int:
	return written_count


func last_notes() -> PackedStringArray:
	return _last_notes


# --- 内部 -----------------------------------------------------------------------

func _has_field(field: String) -> bool:
	return _environment != null and field in MANAGED_FIELDS and _environment.get(field) != null


func _write_field(field: String, value: Variant) -> void:
	if _environment == null:
		return
	if _environment.get(field) == value:
		return
	_environment.set(field, value)
	written_count += 1


func _restore_field(field: String) -> void:
	if _environment == null or not _saved.has(field):
		return
	if _environment.get(field) != _saved[field]:
		_environment.set(field, _saved[field])
		written_count += 1


func _restore_managed_fields() -> void:
	if _environment == null:
		return
	for field: String in _saved:
		_environment.set(field, _saved[field])
	var practical := _saved_camera as CameraAttributesPractical
	if practical != null:
		practical.dof_blur_far_enabled = _saved_dof_far_enabled
		practical.dof_blur_far_distance = _saved_dof_far_distance
		practical.dof_blur_far_transition = _saved_dof_far_transition
