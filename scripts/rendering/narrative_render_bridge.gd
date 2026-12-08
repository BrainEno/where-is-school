class_name NarrativeRenderBridge
extends RefCounted
## 叙事 → 渲染的接口：剧情、对话、镜头可以「把画面变成某种状态」，但不需要知道任何
## 渲染模块的存在。
##
## 设计约束（来自任务书第七部分）：
##
## 1. **游戏逻辑只与本类打交道**。它不认识 `Environment`、shader、`CanvasLayer`，只发
##    语义请求：`request_profile("unstable_memory", 2.5)`、`pulse(0.4, 1.2)`。
## 2. **渲染层不认识剧情**。本类不引用 `StoryFlags`、对话控制器或任何 `scripts/world/*`；
##    要按剧情自动切换的地方由那边的代码调用本类（示例见
##    `docs/rendering/RENDERING_USAGE.zh-CN.md`）。
## 3. **过渡**：请求总是带一个时长；0 表示立刻切换。过渡期间返回的权重是缓动后的 0..1。
## 4. **可中断**：新的请求立即替换当前过渡，从**当前实际值**开始，不回到起点，
##    也不会把两个 Profile 的中间值叠加起来。
## 5. **可恢复**：`restore()` 回到「绑定时的基线」（即场景原样），不是回到某个 Profile。
## 6. **脉冲**：短暂的事件（「剧情事件触发一次视觉扰动」）走 `pulse()`，它在已有 Profile
##    之上加一层随时间的衰减量，结束后精确归零，不会累积。
##
## 本类是纯逻辑（秒级时间由调用方 `advance(delta)` 驱动），因此可以在 headless 测试里
## 用假时钟验证过渡曲线、中断与恢复，不需要渲染。

## 当前状态。
var _manager: RenderingManager = null
## 过渡方向：从 `_from`（null 表示基线）到 `_to`（null 表示回基线）。
var _from: RenderingProfile = null
var _to: RenderingProfile = null
var _elapsed := 0.0
var _duration := 0.0
var _interrupted := 0
var _last_reason := ""
## 脉冲：当前强度与剩余时间。
var _pulse_strength := 0.0
var _pulse_remaining := 0.0
var _pulse_duration := 0.0
var _pulse_peak := 0.0


func _init(manager: RenderingManager) -> void:
	_manager = manager


## 请求切换到 `profile`，用 `seconds` 秒平滑过去。`reason` 只用于日志/调试，可为空。
## 返回是否被接受（管理器未就绪时返回 false，调用方可以据此决定是否等待）。
func request_profile(profile: RenderingProfile, seconds: float = 1.0, reason: String = "") -> bool:
	if _manager == null or not _manager.is_ready():
		return false
	_last_reason = reason
	if is_transitioning():
		_interrupted += 1
	# 中断：新的起点是「当前画面实际所处的值」（管理器持有它的副本），
	# 而不是上一个过渡的起点，因此画面不会跳回再走过去。
	_from = _manager.current_profile_copy()
	_to = profile
	_elapsed = 0.0
	_duration = maxf(seconds, 0.0)
	_manager.note_transition(_duration)
	if _duration <= 0.0:
		_manager.apply_profile(profile)
	else:
		_manager.apply_blended(_from, _to, _eased(0.0))
	return true


## 请求回到基线（场景原样），用 `seconds` 秒淡出。
func restore(seconds: float = 1.0, reason: String = "") -> bool:
	if _manager == null or not _manager.is_ready():
		return false
	_last_reason = reason
	if is_transitioning():
		_interrupted += 1
	_from = _manager.current_profile_copy()
	_to = null
	_elapsed = 0.0
	_duration = maxf(seconds, 0.0)
	if _duration <= 0.0:
		_manager.apply_profile(null)
	else:
		_manager.apply_blended(_from, null, _eased(0.0))
	return true


## 一次短暂的视觉扰动：`strength` 是叠加在艺术化层上的额外强度（0..1），
## `seconds` 是它从峰值衰减到 0 的时间。
func pulse(strength: float, seconds: float = 0.6) -> void:
	_pulse_peak = clampf(strength, 0.0, 1.0)
	_pulse_strength = _pulse_peak
	_pulse_duration = maxf(seconds, 0.01)
	_pulse_remaining = _pulse_duration


## 每帧推进。返回当前画面是否与上一帧不同（用于调试工具的刷新判定）。
func advance(delta: float) -> bool:
	var changed := false
	if is_transitioning():
		_elapsed = minf(_elapsed + delta, _duration)
		var weight := _eased(_elapsed / _duration)
		_manager.apply_blended(_from, _to, weight)
		changed = true
		if _elapsed >= _duration:
			# 终点精确落位：插值在最后一步可能与目标有 1e-7 的差，这里直接应用目标值，
			# 保证「过渡结束后正确恢复/到达配置」不是一个近似说法。
			_manager.apply_profile(_to)
	if _pulse_remaining > 0.0:
		_pulse_remaining = maxf(_pulse_remaining - delta, 0.0)
		_pulse_strength = _pulse_peak * (_pulse_remaining / _pulse_duration)
		_manager.set_artistic_pulse(_pulse_strength)
		changed = true
		if _pulse_remaining <= 0.0:
			_manager.set_artistic_pulse(0.0)
	return changed


## 平滑起步、平滑收尾（smoothstep）。用 `smootherstep` 会在两端更慢，长过渡更耐看。
static func _eased(t: float) -> float:
	var x := clampf(t, 0.0, 1.0)
	return x * x * (3.0 - 2.0 * x)


## 立即停止过渡：停在当前画面（不跳向目标）。用于「剧情被打断」。
## 之后的 `request_profile()` 会从这个停住的值继续，不会跳。
func freeze() -> void:
	if is_transitioning():
		_duration = 0.0
		_elapsed = 0.0


func is_transitioning() -> bool:
	return _duration > 0.0 and _elapsed < _duration


func transition_progress() -> float:
	if _duration <= 0.0:
		return 1.0
	return clampf(_elapsed / _duration, 0.0, 1.0)


func pulse_strength() -> float:
	return _pulse_strength


func interrupted_count() -> int:
	return _interrupted


func last_reason() -> String:
	return _last_reason


## 状态快照：调试工具与测试读它。
func describe() -> Dictionary:
	return {
		"target": _to.profile_id if _to != null else &"",
		"from": _from.profile_id if _from != null else &"",
		"progress": transition_progress(),
		"transitioning": is_transitioning(),
		"pulse": _pulse_strength,
		"interruptions": _interrupted,
		"reason": _last_reason,
	}
