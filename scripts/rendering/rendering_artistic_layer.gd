class_name RenderingArtisticLayer
extends CanvasLayer
## 艺术化合成层的宿主节点：一个 `CanvasLayer` + 一张全屏 `ColorRect`。
##
## 职责只有三件：**待在哪一层、画不画、把哪些数值交给 shader**。
## 它不决定画面长什么样（那是 `RenderArtisticSettings`），不做 IO，不认识剧情。
##
## **层序协议**（写死并有测试断言）：
##
## | layer | 属于 |
## |---|---|
## | 20 | `PauseMenu` |
## | 0  | `GameUI`、`OutlineOverlay` |
## | -1 | 操场误印（`YardImpactMisprint`） |
## | -2 | 脑震荡拼贴（`ConcussionView`） |
## | -3 | stench haze、site trip |
## | **-4** | **本层** |
##
## 本层必须低于所有已有世界滤镜：它们读的是 `hint_screen_texture`，读到的应当是
## 已经调过色的画面；反过来让本层去读它们，会把「叙事一瞬间的滤镜」固化进整幅画。
##
## 本层是**世界滤镜**（group `world_filter`），和其它世界滤镜一样被断言「在 outline 之下」：
## `tests/interaction_outline_content_test.gd` 用这个组区分「应当垫在 outline 下面的全屏滤镜」
## 与「应当盖在 outline 上面的界面」。
##
## **零开销关闭**：所有模块都是恒等变换时，`apply()` 把 `visible` 设为 false。
## 一个隐藏的 `CanvasLayer` 不绘制任何东西，`hint_screen_texture` 也不会被多采样一次。

## 固定的层号。改它就要同时改协议表与测试。
const LAYER := -4
const FULL_SHADER := preload("res://assets/shaders/rendering/artistic_composite.gdshader")
const LITE_SHADER := preload("res://assets/shaders/rendering/artistic_composite_lite.gdshader")

## 当前用的是哪份 shader（调试工具显示）。
var shader_kind := "full"

var _rect: ColorRect = null
var _material: ShaderMaterial = null
var _time := 0.0
var _applied := {}
var _animates := false


func _ready() -> void:
	layer = LAYER
	add_to_group(&"world_filter")
	_ensure_rect()
	set_process(false)


func _process(delta: float) -> void:
	if not _animates:
		return
	_time += delta
	if _material != null:
		_material.set_shader_parameter("flow_time", _time)


func _ensure_rect() -> void:
	if _rect != null:
		return
	_rect = ColorRect.new()
	_rect.name = "Composite"
	_rect.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_rect.set_anchors_preset(Control.PRESET_FULL_RECT)
	_rect.color = Color(1, 1, 1, 1)
	_material = ShaderMaterial.new()
	_material.shader = FULL_SHADER
	_rect.material = _material
	add_child(_rect)


## 选择 full / lite 变体。切换时 shader 会重新编译一次（只发生一次，不在每帧路径上）。
func use_shader(kind: String) -> bool:
	if kind == shader_kind and _material != null:
		return true
	var shader: Shader = LITE_SHADER if kind == "lite" else FULL_SHADER
	if _material == null or shader == null:
		return false
	shader_kind = kind
	_material.shader = shader
	_pushed.clear()
	return true


## 把设置写进 shader 并决定是否显示。
## 返回是否真的在绘制。
func apply(settings: RenderArtisticSettings, lite: bool = false) -> bool:
	_ensure_rect()
	use_shader("lite" if lite else "full")
	if settings == null or not settings.needs_composite_pass():
		visible = false
		_animates = false
		set_process(false)
		return false
	visible = true
	_push("strength", settings.strength)
	_push("ink", settings.ink)
	_push("ink_color", settings.ink_color)
	_push("grain", settings.grain if shader_kind == "full" else settings.grain)
	_push("grain_scale", settings.grain_scale)
	_push("vignette", settings.vignette)
	_push("vignette_start", settings.vignette_start)
	_push("flow_strength", settings.flow_strength)
	_push("flow_scale", settings.flow_scale)
	_animates = not is_zero_approx(settings.flow_strength) or not is_zero_approx(settings.grain)
	if shader_kind == "full":
		_push("chroma", settings.chroma)
		_push("edge", settings.edge)
		_push("edge_color", settings.edge_color)
		_push("edge_threshold", settings.edge_threshold)
		_push("misregistration", settings.misregistration)
	# 只有需要动画时才跑 _process；静止的画面不花 CPU。
	set_process(_animates)
	return true


## 把 `RenderPostSettings` 的调色字段也交给同一个 pass：两者合成**一次**采样得到的画面，
## 而不是「调色一次 + 艺术化再一次」。`exposure` 等 uniform 是 `RenderPostSettings`
## 的字段（`RenderArtisticSettings` 没有曝光参数），因此两边的名字不会打架。
func apply_grade(settings: RenderPostSettings) -> void:
	if settings == null:
		return
	_push("exposure", settings.exposure)
	_push("lift", Vector3(settings.lift.r, settings.lift.g, settings.lift.b))
	_push("gamma", Vector3(maxf(settings.gamma.r, 0.001), maxf(settings.gamma.g, 0.001), maxf(settings.gamma.b, 0.001)))
	_push("gain", Vector3(settings.gain.r, settings.gain.g, settings.gain.b))
	_push("saturation", settings.saturation)
	_push("contrast", settings.contrast)
	_push("temperature", settings.temperature)
	_push("shadow_tint", Vector3(settings.shadow_tint.r, settings.shadow_tint.g, settings.shadow_tint.b))
	_push("highlight_tint", Vector3(settings.highlight_tint.r, settings.highlight_tint.g, settings.highlight_tint.b))
	_push("split_strength", settings.split_strength)
	_push("split_balance", settings.split_balance)


## 视口尺寸变化时更新边缘采样的像素尺寸。
func set_viewport_size(size: Vector2) -> void:
	if size.x <= 0.0 or size.y <= 0.0:
		return
	_push("pixel_size", Vector2(1.0 / size.x, 1.0 / size.y))


## 隐藏并清空推送记录。下一次 `apply()` 会重新写入全部参数。
func shutdown() -> void:
	visible = false
	_animates = false
	set_process(false)
	_pushed.clear()


func is_drawing() -> bool:
	return visible and _rect != null and _rect.visible


func material() -> ShaderMaterial:
	_ensure_rect()
	return _material


func rect() -> ColorRect:
	_ensure_rect()
	return _rect


# 上一次推送过的值：同样的值不重复 `set_shader_parameter`，过渡期间只写变化的量。
var _pushed: Dictionary = {}


func _push(parameter: String, value: Variant) -> void:
	if _material == null:
		return
	if _pushed.has(parameter) and _pushed[parameter] == value:
		return
	_pushed[parameter] = value
	_material.set_shader_parameter(parameter, value)
	_applied[parameter] = value
