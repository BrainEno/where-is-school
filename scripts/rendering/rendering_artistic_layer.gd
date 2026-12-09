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

## 本层会写入的**全部** uniform（与 `artistic_composite.gdshaderinc` 的声明一一对应）。
##
## 这份清单是「状态完整同步」的契约：每次 `apply()` 都把清单里的每一项写一遍，包括
## 这一帧不生效的项（写它的中性值）。不做增量推送的理由见 `_reset_all()`。
const GRADE_UNIFORMS: Array[String] = [
	"exposure", "lift", "gamma", "gain", "saturation", "contrast", "temperature",
	"shadow_tint", "highlight_tint", "split_strength", "split_balance",
]
const ARTISTIC_UNIFORMS: Array[String] = [
	"strength", "ink", "ink_color", "grain", "grain_scale", "vignette", "vignette_start",
	"flow_strength", "flow_scale", "instability",
	"chroma", "edge", "edge_color", "edge_threshold", "misregistration",
]
const TIME_UNIFORMS: Array[String] = ["flow_time"]
## 由视口尺寸派生、不属于任何模块状态的 uniform：归零会把边缘检测的采样步长写错，
## 所以它不参与 `_reset_all()`，只在 `set_viewport_size()` 里写。
const VIEWPORT_UNIFORMS: Array[String] = ["pixel_size"]

## 每个 uniform 在 shader 里声明的默认值（即 `artistic_composite.gdshaderinc` 的 `= ...`）。
## 「关掉一个模块」= 把它的 uniform 写回这里的值，而不是「留着上一帧的值再隐藏层」：
## 隐藏的层下一帧可能因为另一份 Profile 重新显示，那时残留值会直接出现在画面上。
const UNIFORM_DEFAULTS := {
	# 引擎后处理 / 调色（恒等变换）
	"exposure": 1.0,
	"lift": Vector3(0.0, 0.0, 0.0),
	"gamma": Vector3(1.0, 1.0, 1.0),
	"gain": Vector3(1.0, 1.0, 1.0),
	"saturation": 1.0,
	"contrast": 1.0,
	"temperature": 0.0,
	"shadow_tint": Vector3(0.0, 0.0, 0.0),
	"highlight_tint": Vector3(1.0, 1.0, 1.0),
	"split_strength": 0.0,
	"split_balance": 0.5,
	# 艺术化（全零 = 不做任何艺术处理）
	"strength": 0.0,
	"ink": 0.0,
	"ink_color": RenderArtisticSettings.DEFAULT_INK_COLOR,
	"grain": 0.0,
	"grain_scale": 900.0,
	"vignette": 0.0,
	"vignette_start": 0.55,
	"flow_strength": 0.0,
	"flow_scale": 6.0,
	"instability": 0.0,
	"chroma": 0.0,
	"edge": 0.0,
	"edge_color": RenderArtisticSettings.DEFAULT_EDGE_COLOR,
	"edge_threshold": 0.12,
	"misregistration": 0.0,
	# 动画相位
	"flow_time": 0.0,
}


## 当前用的是哪份 shader（调试工具显示）。
var shader_kind := "full"

var _rect: ColorRect = null
var _material: ShaderMaterial = null
var _phase := 0.0
var _applied := {}
var _animates := false
## 已经写进 shader 的、**每一个** uniform 的值。`apply()` 每次都写全量并更新这里，
## 所以它始终等于 shader 上的实际状态；测试读它来核对「没有残留」。
var _pushed: Dictionary = {}


func _ready() -> void:
	layer = LAYER
	add_to_group(&"world_filter")
	_ensure_rect()
	set_process(false)


## 每帧推进流动相位。`flow_time` 是唯一随帧变化的 uniform，因此它走 `_push()`
## 以保持 `_applied` 记录一致；`_process` 只在 `_animates` 为真时运行。
func _process(delta: float) -> void:
	if not _animates:
		return
	_phase += delta
	_push("flow_time", _phase)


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


## 把设置写进 shader 并决定是否显示。`grade` 为 null 表示本帧没有调色。
##
## **每次都写全部 uniform**（不做「值没变就跳过」的增量推送）：一份 Profile 关掉一个
## 模块时，该模块的 uniform 必须回到中性值，否则下一份 Profile 显示这一层时会带着上次
## 的调色/颗粒（这正是上一版的状态残留）。28 次 `set_shader_parameter` 只发生在
## Profile 改变时，不在每帧路径上，开销可以忽略。
func apply(settings: RenderArtisticSettings, grade: RenderPostSettings = null, lite: bool = false) -> bool:
	_ensure_rect()
	use_shader("lite" if lite else "full")
	# 先回到中性值：这一帧没被下面覆盖到的项就是「关闭」。
	_reset_all()
	var artistic_on := settings != null and settings.needs_composite_pass()
	var grade_on := grade != null and _grade_is_active(grade)
	if not artistic_on and not grade_on:
		# 保持隐藏，但参数已经归零：重新启用时不会继承上一次的值。
		visible = false
		_animates = false
		set_process(false)
		return false
	visible = true
	if artistic_on:
		_push("strength", settings.strength)
		_push("ink", settings.ink)
		_push("ink_color", settings.ink_color)
		_push("grain", settings.grain)
		_push("grain_scale", settings.grain_scale)
		_push("vignette", settings.vignette)
		_push("vignette_start", settings.vignette_start)
		_push("flow_strength", settings.flow_strength)
		_push("flow_scale", settings.flow_scale)
		_push("instability", settings.instability)
		# lite 变体没有编译 chrome/edge/misregistration（见 `#define ARTISTIC_*`），
		# 写进去也没有消费者；写入只会让「lite 不留旧值」这条断言失去意义。
		if shader_kind == "full":
			_push("chroma", settings.chroma)
			_push("edge", settings.edge)
			_push("edge_color", settings.edge_color)
			_push("edge_threshold", settings.edge_threshold)
			_push("misregistration", settings.misregistration)
	else:
		# 只有调色：强度交给调色用满（艺术化项保持中性）。
		_push("strength", 1.0)
	if grade_on:
		push_grade(grade)
	_animates = artistic_on and (
		not is_zero_approx(settings.flow_strength) or not is_zero_approx(settings.grain)
	)
	# 只有需要动画时才跑 _process；静止的画面不花 CPU。
	if not _animates:
		# 静止时把相位归零：否则上一段流动停在某个非零 flow_time 上，
		# 之后启用稳定性更高的 Profile 会带着那一帧的相位重新开始。
		_phase = 0.0
		_push("flow_time", 0.0)
	set_process(_animates)
	return true


## 把 `RenderPostSettings` 的调色字段写进 shader。`apply()` 内部已归零，这里只覆盖生效的项。
func push_grade(settings: RenderPostSettings) -> void:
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


## 调色是否真的会改变画面（与 `_grade_is_active()` 同一判据，供控制器复用）。
static func _grade_is_active(post: RenderPostSettings) -> bool:
	if post == null or not post.enabled:
		return false
	return (
		not is_equal_approx(post.exposure, 1.0)
		or not post.lift.is_equal_approx(Color.BLACK)
		or not post.gain.is_equal_approx(Color.WHITE)
		or not post.gamma.is_equal_approx(Color.WHITE)
		or not is_equal_approx(post.saturation, 1.0)
		or not is_equal_approx(post.contrast, 1.0)
		or not is_zero_approx(post.temperature)
		or not is_zero_approx(post.split_strength)
	)


## 把全部 uniform 写回 shader 声明的默认值。
func _reset_all() -> void:
	for name: String in GRADE_UNIFORMS:
		_push(name, UNIFORM_DEFAULTS[name])
	for name: String in ARTISTIC_UNIFORMS:
		_push(name, UNIFORM_DEFAULTS[name])
	for name: String in TIME_UNIFORMS:
		_push(name, UNIFORM_DEFAULTS[name])


## 把 `RenderPostSettings` 的调色字段也交给同一个 pass：两者合成**一次**采样得到的画面，
## 而不是「调色一次 + 艺术化再一次」。`exposure` 等 uniform 是 `RenderPostSettings`
## 的字段（`RenderArtisticSettings` 没有曝光参数），因此两边的名字不会打架。
##
## 保留 `apply_grade()` 这个旧名字作为别名：外部（测试、调试工具）按名字调用过它。
func apply_grade(settings: RenderPostSettings) -> void:
	push_grade(settings)


## 视口尺寸变化时更新边缘采样的像素尺寸。
func set_viewport_size(size: Vector2) -> void:
	if size.x <= 0.0 or size.y <= 0.0:
		return
	_push("pixel_size", Vector2(1.0 / size.x, 1.0 / size.y))


## 关掉合成层：隐藏，并把全部模块 uniform 写回中性值。
##
## 「只隐藏不归零」是上一版的状态残留来源之一：`apply()` 只写这一帧生效的项，
## 于是关掉之后 shader 上还留着上一份 Profile 的 exposure/grain，下一次启用直接继承。
## 这里与 `apply()` 走同一条归零路径，`_pushed` 保留（不清空），所以记录始终等于
## shader 上的实际值——测试可以据此断言「没有残留」。
func shutdown() -> void:
	visible = false
	_animates = false
	set_process(false)
	_phase = 0.0
	_reset_all()


## 从 **shader 本身**读回一个 uniform 的当前值。
##
## 测试断言的是这个，不是管理器/层内部记录的字典：`set_shader_parameter()` 之后
## 只有 `get_shader_parameter()` 能证明「shader 上确实是这个值」。
func uniform_value(parameter: String) -> Variant:
	_ensure_rect()
	return _material.get_shader_parameter(parameter)


## 全部模块 uniform 的当前值（`{名字: 值}`），用于「关闭后必须全部回到中性值」的断言。
func uniform_snapshot() -> Dictionary:
	var out := {}
	for name: String in GRADE_UNIFORMS + ARTISTIC_UNIFORMS + TIME_UNIFORMS:
		out[name] = uniform_value(name)
	return out


## 本层声明的全部 uniform 名（含视口派生项），测试用它核对与 shader 声明一致。
static func uniform_names() -> Array[String]:
	var out: Array[String] = []
	out.append_array(GRADE_UNIFORMS)
	out.append_array(ARTISTIC_UNIFORMS)
	out.append_array(TIME_UNIFORMS)
	out.append_array(VIEWPORT_UNIFORMS)
	return out


func is_drawing() -> bool:
	return visible and _rect != null and _rect.visible


func material() -> ShaderMaterial:
	_ensure_rect()
	return _material


func rect() -> ColorRect:
	_ensure_rect()
	return _rect


func _push(parameter: String, value: Variant) -> void:
	if _material == null:
		return
	_pushed[parameter] = value
	_material.set_shader_parameter(parameter, value)
	_applied[parameter] = value
