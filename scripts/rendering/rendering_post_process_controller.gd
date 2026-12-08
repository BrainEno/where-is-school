class_name RenderingPostProcessController
extends RefCounted
## 后处理控制器：把 `post`（引擎后处理 + 合成层调色）与 `artistic`（艺术化层）组合起来。
##
## 分工：
##
## - `RenderingEnvironmentController` 负责写 `Environment` 里的引擎后处理
##   （色调映射、辉光、SSAO、SSIL、SSR、景深）；
## - 本控制器负责**合成层**：它持有 `RenderingArtisticLayer`，把
##   `RenderPostSettings` 的 lift/gamma/gain/saturation/contrast/曝光交给同一个 shader pass，
##   再把 `RenderArtisticSettings` 的墨色/边缘/颗粒/色差/流动/暗角一起交给它。
##
## 这样做的理由：调色与艺术化在数学上是同一件事（对同一帧做颜色/坐标变换），分成两个
## 全屏 pass 会让采样与带宽翻倍，而且两个 pass 之间无法共享中间结果。合成层因此是
## **一次采样**、一次输出的。
##
## `apply()` 返回一份字典报告（是否绘制、用了哪个变体、写了哪些字段），供调试工具与
## 测试断言「关掉之后真的什么都不画」。
##
## 节点生命周期：合成层是本控制器 `new()` 出来的，挂在 `RenderingManager` 下；控制器
## 没有「删除」路径——整个框架被释放时它跟着走，和 `rendering_manager` 的其它子节点一样。

const LITE_SCALE_THRESHOLD := 0.85

var _layer: RenderingArtisticLayer = null
var _environment_controller: RenderingEnvironmentController = null
var _applied_post: RenderPostSettings = null
var _applied_artistic: RenderArtisticSettings = null
var _last_report: Dictionary = {}
var _force_lite := false


func _init(environment_controller: RenderingEnvironmentController) -> void:
	_environment_controller = environment_controller


## 创建并挂载合成层。只能调用一次；重复调用返回已有的层。
func mount(owner_node: Node) -> RenderingArtisticLayer:
	if _layer != null:
		return _layer
	if owner_node == null:
		return null
	_layer = RenderingArtisticLayer.new()
	_layer.name = "ArtisticComposite"
	owner_node.add_child(_layer)
	return _layer


## 当前渲染方法或质量档位是否要求 lite 变体。
func set_force_lite(value: bool) -> void:
	_force_lite = value


## 应用一帧的设置。`post` 可以带引擎后处理字段；两个资源都可以为 null/未启用。
## 返回报告字典：`{"drawing": bool, "shader": String, "environment_fields": int, "reason": String}`。
func apply(post: RenderPostSettings, artistic: RenderArtisticSettings) -> Dictionary:
	_applied_post = post
	_applied_artistic = artistic
	var environment_fields := 0
	if _environment_controller != null:
		environment_fields = _environment_controller.apply(post)

	var artistic_on := artistic != null and artistic.needs_composite_pass()
	var grade_on := _grade_is_active(post)
	var report := {
		"drawing": false,
		"shader": "",
		"environment_fields": environment_fields,
		"reason": "",
	}
	if _layer == null:
		report["reason"] = "合成层未挂载"
		_last_report = report
		return _last_report
	if not artistic_on and not grade_on:
		_layer.shutdown()
		report["reason"] = "没有需要合成的项（合成层隐藏，零开销）"
		_last_report = report
		return _last_report

	var use_lite := _force_lite or artistic_on and _wants_lite(artistic)
	var artistic_arg: RenderArtisticSettings = artistic if artistic_on else null
	_layer.apply(artistic_arg, use_lite)
	if grade_on:
		_layer.apply_grade(post)
	if not artistic_on and grade_on:
		# 只有调色时，也需要强度与层显示（apply(null) 会隐藏它）。
		_layer.visible = true
		_layer.material().set_shader_parameter("strength", 1.0)
	var viewport := _viewport_size()
	if viewport != Vector2.ZERO:
		_layer.set_viewport_size(viewport)
	report["drawing"] = _layer.is_drawing()
	report["shader"] = _layer.shader_kind
	report["reason"] = "调色与艺术化同成一个 pass" if (artistic_on and grade_on) else ("仅调色" if grade_on else "仅艺术化")
	_last_report = report
	return _last_report


## 调色是否需要合成层。`RenderPostSettings` 的引擎后处理字段不在此列。
func _grade_is_active(post: RenderPostSettings) -> bool:
	if post == null or not post.enabled:
		return false
	if not is_equal_approx(post.exposure, 1.0):
		return true
	if not post.lift.is_equal_approx(Color.BLACK) or not post.gain.is_equal_approx(Color.WHITE):
		return true
	if not post.gamma.is_equal_approx(Color.WHITE):
		return true
	if not is_equal_approx(post.saturation, 1.0):
		return true
	if not is_equal_approx(post.contrast, 1.0):
		return true
	if not is_zero_approx(post.temperature):
		return true
	if not is_zero_approx(post.split_strength):
		return true
	return false


## Performance 档（质量档位调用了 `set_force_lite(true)`）或驱动本身是 GLES3 时用 lite。
func _wants_lite(artistic: RenderArtisticSettings) -> bool:
	if _force_lite:
		return true
	if RenderFrameworkSupport.is_compatibility():
		return true
	# 没有色差/边缘/套色这几项时，full 与 lite 的差别只剩「多编译几段代码」，
	# 用 full 更省事；反之必须用 full 才能真的画出它们。
	return is_zero_approx(artistic.chroma) and is_zero_approx(artistic.edge) \
		and is_zero_approx(artistic.misregistration)


func _viewport_size() -> Vector2:
	if _layer == null or _layer.get_viewport() == null:
		return Vector2.ZERO
	return _layer.get_viewport().get_visible_rect().size


## 隐藏合成层。不还原任何 `Environment` 字段（那属于环境控制器）。
func shutdown() -> void:
	if _layer != null:
		_layer.shutdown()
	_last_report = {}


func layer() -> RenderingArtisticLayer:
	return _layer


func last_report() -> Dictionary:
	return _last_report


func force_lite() -> bool:
	return _force_lite
