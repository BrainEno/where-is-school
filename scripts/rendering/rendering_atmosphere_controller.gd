class_name RenderingAtmosphereController
extends RefCounted
## 大气控制器：雾、高度雾、空气透视与体积雾。
##
## 场景自己的雾是美术决定（走廊的深度 + 高度雾、室外场景的密度雾），这里只在其上做
## **倍率与染色**，不重写。两类字段分别处理：
##
## - **雾**（`fog_*`）：`RenderAtmosphereSettings.density_scale` 乘到场景原密度上，
##   `height_density_scale` 乘到原高度密度上，`fog_color_mix` 在雾色与原色之间插值。
## - **体积雾**（`volumetric_fog_*`）：默认关闭。开启时**整组**写入（密度/散射颜色/
##   各向异性/长度），因为只开一半的体积雾会出现「区块边界」；关闭时整组还原。
##   仅 Forward+ 支持，其它渲染方法下记录降级原因并跳过。
##
## 与 `RenderingEnvironmentController` 的字段集合互斥：那边不写 `fog_*`/`volumetric_fog_*`。
## 两个控制器共享同一个 `Environment`，但每个字段只有一个写者。

const FOG_FIELDS: Array[String] = [
	"fog_enabled",
	"fog_density",
	"fog_light_color",
	"fog_height_density",
	"fog_aerial_perspective",
]
const VOLUMETRIC_FIELDS: Array[String] = [
	"volumetric_fog_enabled",
	"volumetric_fog_density",
	"volumetric_fog_albedo",
	"volumetric_fog_emission",
	"volumetric_fog_anisotropy",
	"volumetric_fog_length",
]

var _environment: Environment = null
var _saved: Dictionary = {}
var _active: bool = false
var _written: int = 0
var _last_notes: PackedStringArray = PackedStringArray()


func bind(environment: Environment) -> bool:
	if _active:
		release()
	_environment = environment
	_saved.clear()
	if _environment == null:
		_active = false
		return false
	for field in FOG_FIELDS:
		_saved[field] = _environment.get(field)
	for field in VOLUMETRIC_FIELDS:
		_saved[field] = _environment.get(field)
	_active = true
	_written = 0
	_last_notes = PackedStringArray()
	return true


func apply(settings: RenderAtmosphereSettings) -> int:
	if not _active or _environment == null:
		return 0
	_written = 0
	_last_notes = PackedStringArray()
	if settings == null or not settings.enabled:
		_restore()
		return 0
	_apply_fog(settings)
	_apply_volumetric(settings)
	return _written


func _apply_fog(settings: RenderAtmosphereSettings) -> void:
	var base_enabled: bool = bool(_saved.get("fog_enabled", false))
	if settings.force_fog_off:
		_write_field("fog_enabled", false)
	else:
		_write_field("fog_enabled", base_enabled or settings.fog_enabled)
	var base_density: float = float(_saved.get("fog_density", 0.0))
	if not is_zero_approx(base_density):
		_write_field("fog_density", base_density * settings.density_scale)
	elif settings.fog_enabled:
		# 场景原本没有雾，但 Profile 要求有：给一个有意义的起始密度，
		# 否则「开启雾」在无雾场景里不会产生任何画面。
		_write_field("fog_density", 0.12 * settings.density_scale)
	if settings.fog_color_mix > 0.0:
		var base_color: Color = _saved.get("fog_light_color", Color(0.5, 0.55, 0.6))
		_write_field("fog_light_color", base_color.lerp(settings.fog_color, settings.fog_color_mix))
	if not is_equal_approx(settings.height_density_scale, 1.0):
		var base_height: float = float(_saved.get("fog_height_density", 0.0))
		_write_field("fog_height_density", base_height * settings.height_density_scale)
	if not is_zero_approx(settings.aerial_perspective):
		_write_field("fog_aerial_perspective", settings.aerial_perspective)


func _apply_volumetric(settings: RenderAtmosphereSettings) -> void:
	if not settings.volumetric_fog_enabled:
		for field in VOLUMETRIC_FIELDS:
			_restore_field(field)
		return
	if not RenderFrameworkSupport.supports(RenderFrameworkSupport.Capability.VOLUMETRIC_FOG):
		RenderFrameworkSupport.note_unsupported(RenderFrameworkSupport.Capability.VOLUMETRIC_FOG, "RenderAtmosphereSettings.volumetric_fog_enabled")
		_last_notes.append("体积雾不可用，已跳过（见 RenderFrameworkSupport.notes()）")
		for field in VOLUMETRIC_FIELDS:
			_restore_field(field)
		return
	_write_field("volumetric_fog_enabled", true)
	_write_field("volumetric_fog_density", settings.volumetric_density)
	_write_field("volumetric_fog_albedo", settings.volumetric_albedo)
	_write_field("volumetric_fog_emission", settings.volumetric_emission)
	_write_field("volumetric_fog_anisotropy", settings.volumetric_anisotropy)
	_write_field("volumetric_fog_length", settings.volumetric_length)


func release() -> void:
	if not _active:
		return
	_restore()
	_active = false
	_written = 0


func rebind(environment: Environment) -> bool:
	return bind(environment)


func is_active() -> bool:
	return _active


func written_fields() -> int:
	return _written


func last_notes() -> PackedStringArray:
	return _last_notes


func _write_field(field: String, value: Variant) -> void:
	if _environment == null:
		return
	if _environment.get(field) == value:
		return
	_environment.set(field, value)
	_written += 1


func _restore_field(field: String) -> void:
	if _environment == null or not _saved.has(field):
		return
	if _environment.get(field) != _saved[field]:
		_environment.set(field, _saved[field])
		_written += 1


func _restore() -> void:
	if _environment == null:
		return
	for field: String in _saved:
		_environment.set(field, _saved[field])
