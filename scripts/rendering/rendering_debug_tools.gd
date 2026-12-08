class_name RenderingDebugTools
extends CanvasLayer
## 渲染框架的运行时调试工具：**只给开发者窗口用**，并且只读/只切画面，不改进度、不存盘。
##
## 它做五件事（任务书第 7 条的运行时一半）：
##
## 1. 叠层：左上角一页状态（渲染方法、能力、当前 Profile/档位、过渡进度、降级说明）；
## 2. 切换：`cycle_profile()` / `switch_to()` 在五个 Profile 之间即时切换；
## 3. 单效果开关：`set_module_enabled()` 只停掉一个模块，其余照常；
## 4. 对比：`set_comparison()` 在「原画 / 新框架」之间来回切（Showcase 的 A/B 用它）；
## 5. 采样：`sample()` 读 `Performance` 的帧时间与显存，供性能表使用。
##
## 它不是 autoload，也不在 `main.tscn` 里。谁需要它谁 `add_child()`：
## 开发者工具（`scripts/debug/**`，不导出）与 Showcase 各自创建一份。这样玩家构建里
## 没有这个类的实例，甚至没有它的调用点。
##
## 已知限制：叠层用 `Label` 直接画在 `CanvasLayer` 上，字号固定，不随 DPI 缩放——
## 它是给作者看的，不是 UI。要截图给报告用时用 `--resolution 1600x900`。

## 叠层所在的层号。比游戏 UI（1）高，比暂停菜单（20）低：暂停时它应当被盖住。
const OVERLAY_LAYER := 12
## 采样窗口：保留最近 N 帧的帧时间，报告用中位数而不是均值（均值会被一次卡顿带偏）。
const SAMPLE_WINDOW := 120

var _manager: RenderingManager = null
var _label: Label = null
var _overlay_enabled := false
var _frame_times: PackedFloat32Array = PackedFloat32Array()
## 对比模式：保存「正在对比的两侧」，`toggle_comparison()` 在它们之间换。
var _comparison_a: RenderingProfile = null
var _comparison_b: RenderingProfile = null
var _showing_b := false
## 被单独关掉的模块名（`lighting`、`atmosphere`、`post`、`artistic`、`characters`）。
var _disabled_modules: Dictionary = {}
var _last_snapshot: Dictionary = {}


func _ready() -> void:
	layer = OVERLAY_LAYER
	_label = Label.new()
	_label.name = "Status"
	_label.position = Vector2(16, 12)
	_label.add_theme_font_size_override("font_size", 14)
	_label.add_theme_color_override("font_color", Color(0.95, 0.94, 0.9))
	_label.add_theme_color_override("font_shadow_color", Color(0, 0, 0, 0.85))
	_label.add_theme_constant_override("shadow_offset_x", 1)
	_label.add_theme_constant_override("shadow_offset_y", 1)
	_label.visible = false
	add_child(_label)
	set_process(true)


## 绑定管理器并立即画一帧状态。
func attach(manager: RenderingManager) -> void:
	_manager = manager
	refresh()


func manager() -> RenderingManager:
	return _manager


func _process(delta: float) -> void:
	_frame_times.append(delta)
	if _frame_times.size() > SAMPLE_WINDOW:
		_frame_times.remove_at(0)
	if _overlay_enabled:
		refresh()


# --- 叠层 ---------------------------------------------------------------------

func toggle_overlay(enabled: bool = true) -> void:
	set_overlay_enabled(enabled)


func set_overlay_enabled(enabled: bool) -> void:
	_overlay_enabled = enabled
	if _label != null:
		_label.visible = enabled
	refresh()


func overlay_enabled() -> bool:
	return _overlay_enabled


## 重画叠层。管理器没绑定时给出「未绑定」，而不是空白——空白会被误读成「一切正常」。
func refresh() -> void:
	if _label == null:
		return
	_last_snapshot = snapshot()
	_label.text = format_snapshot(_last_snapshot)


## 当前状态的结构化快照（不含节点引用，可以直接 `print` 或写进报告）。
func snapshot() -> Dictionary:
	if _manager == null:
		return {"attached": false}
	var described: Dictionary = _manager.describe()
	var bridge: Dictionary = described.get("bridge", {}) if described.get("bridge") is Dictionary else {}
	return {
		"attached": true,
		"method": described.get("method", ""),
		"capabilities": described.get("capabilities", {}),
		"profile": described.get("profile", &""),
		"profile_name": described.get("profile_name", ""),
		"quality": described.get("quality", ""),
		"lights": described.get("lights", 0),
		"characters": described.get("characters", 0),
		"pulse": described.get("pulse", 0.0),
		"transitioning": bridge.get("transitioning", false),
		"progress": bridge.get("progress", 1.0),
		"target": bridge.get("target", &""),
		"notes": described.get("support_notes", []),
		"disabled_modules": _disabled_modules.keys(),
		"sample": sample(),
	}


## 把快照排成几行文本。抽成 static 是为了能用固定输入做测试，不需要真的挂叠层。
static func format_snapshot(data: Dictionary) -> String:
	if not bool(data.get("attached", false)):
		return "渲染框架未绑定（RenderingDebugTools.attach）"
	var lines: PackedStringArray = PackedStringArray()
	lines.append("渲染方法 %s" % String(data.get("method", "?")))
	var profile: Variant = data.get("profile", &"")
	var profile_text: String = "基线（场景原样）" if String(profile).is_empty() else "%s（%s）" % [String(data.get("profile_name", "")), String(profile)]
	lines.append("Profile %s" % profile_text)
	lines.append("画质 %s　灯 %d　人物表面 %d" % [String(data.get("quality", "?")), int(data.get("lights", 0)), int(data.get("characters", 0))])
	if bool(data.get("transitioning", false)):
		lines.append("过渡 → %s　%.0f%%" % [String(data.get("target", "")), float(data.get("progress", 0.0)) * 100.0])
	var pulse: float = float(data.get("pulse", 0.0))
	if pulse > 0.001:
		lines.append("脉冲 %.2f" % pulse)
	var raw_sample: Variant = data.get("sample", {})
	var sample_data: Dictionary = raw_sample if raw_sample is Dictionary else {}
	if not sample_data.is_empty():
		lines.append(
			"帧 %.2f ms（%.0f fps）　主线程 %.2f ms　显存 %.0f MB"
			% [
				float(sample_data.get("frame_ms", 0.0)),
				float(sample_data.get("fps", 0.0)),
				float(sample_data.get("cpu_process_ms", 0.0)),
				float(sample_data.get("video_mem_mb", 0.0)),
			]
		)
	var disabled: Array = data.get("disabled_modules", [])
	if not disabled.is_empty():
		lines.append("已关闭模块：%s" % ", ".join(PackedStringArray(disabled)))
	var notes: Array = data.get("notes", [])
	if not notes.is_empty():
		lines.append("降级 %d 条" % notes.size())
		for note: Variant in notes:
			lines.append("  · %s" % String(note))
	return "\n".join(lines)


# --- 切换 ---------------------------------------------------------------------

## 依次切到下一个 Profile（没有绑定时什么都不做）。返回切换后的 id。
func cycle_profile(seconds: float = 0.0) -> StringName:
	if _manager == null:
		return &""
	var ids := _manager.profile_ids()
	if ids.is_empty():
		# 管理器没配 `available_profiles`：退回默认目录的五个 id。
		ids = [&"normal_reality", &"unstable_memory", &"distorted_reality", &"psychological_pressure", &"dreamlike_reality"]
	var index := ids.find(_manager.current_profile_id())
	var next: StringName = ids[(index + 1) % ids.size()]
	_manager.switch_to(next, seconds)
	refresh()
	return next


## 切到某个 id。返回是否成功（找不到该 Profile 时保留当前画面）。
func switch_to(profile_id: StringName, seconds: float = 0.0) -> bool:
	if _manager == null:
		return false
	var ok := _manager.switch_to(profile_id, seconds)
	refresh()
	return ok


## 对比模式：`a`/`b` 是要对比的两侧（`b` 为 `null` 表示「原画」）。第一次调用直接显示 `b`。
func set_comparison(a: RenderingProfile, b: RenderingProfile) -> void:
	_comparison_a = a
	_comparison_b = b
	_showing_b = true
	_apply_comparison()


## 在 `a` 与 `b` 之间来回换。返回当前显示的是 `b` 侧吗。
func toggle_comparison() -> bool:
	if _comparison_a == null and _comparison_b == null:
		return false
	_showing_b = not _showing_b
	_apply_comparison()
	return _showing_b


func _apply_comparison() -> void:
	if _manager == null:
		return
	_manager.apply_profile(_comparison_b if _showing_b else _comparison_a)
	refresh()


# --- 单模块开关 ----------------------------------------------------------------

## 停用/启用一个模块。**不改 Profile 资源**：记录在一个副本里，重新应用即可。
##
## 实现方式与「单效果开关」的契约一致：模块关掉 = 它的 settings 在交给控制器时为
## `null`，因此控制器 `release()` 该模块写过的字段，其它模块不受影响。
func set_module_enabled(module: String, enabled: bool) -> bool:
	var known := ["lighting", "atmosphere", "post", "artistic", "characters"]
	if not known.has(module):
		push_warning("RenderingDebugTools: 未知模块 %s（可用：%s）" % [module, ", ".join(PackedStringArray(known))])
		return false
	if enabled:
		_disabled_modules.erase(module)
	else:
		_disabled_modules[module] = true
	_apply_module_mask()
	refresh()
	return true


func is_module_enabled(module: String) -> bool:
	return not _disabled_modules.has(module)


func _apply_module_mask() -> void:
	if _manager == null or _manager.current_profile() == null:
		return
	var masked: RenderingProfile = _manager.current_profile().duplicate_profile()
	if _disabled_modules.has("lighting"):
		masked.lighting = null
	if _disabled_modules.has("atmosphere"):
		masked.atmosphere = null
	if _disabled_modules.has("post"):
		masked.post = null
	if _disabled_modules.has("artistic"):
		masked.artistic = null
	if _disabled_modules.has("characters"):
		masked.characters = null
	_manager.apply_profile(masked)


# --- 采样 ---------------------------------------------------------------------

## 当前采样。帧时间取窗口**中位数**（一次编译卡顿不会让整页数字失真）。
##
## **GPU 帧时间这一栏是空的，而且故意留空**：Godot 的 `Performance` 没有暴露 GPU 时间，
## 要拿它只能上厂商查询（`Vulkan` timestamp / `GL_EXT_disjoint_timer_query`），而项目没有
## 引这类依赖。因此这里只报 `cpu_process_ms`（主线程 `TIME_PROCESS`），报 GPU 会把「不知道」
## 写成「0 ms」。真机 GPU 时间在验收报告里标「未测量」，测量方案见
## `docs/rendering/RENDERING_ACCEPTANCE.zh-CN.md`。
func sample() -> Dictionary:
	var frame_ms := 0.0
	if not _frame_times.is_empty():
		var sorted: PackedFloat32Array = _frame_times.duplicate()
		sorted.sort()
		frame_ms = sorted[sorted.size() / 2] * 1000.0
	var fps := 0.0 if frame_ms <= 0.0 else 1000.0 / frame_ms
	return {
		"frame_ms": frame_ms,
		"fps": fps,
		"cpu_process_ms": Performance.get_monitor(Performance.TIME_PROCESS) * 1000.0,
		"video_mem_mb": Performance.get_monitor(Performance.RENDER_VIDEO_MEM_USED) / (1024.0 * 1024.0),
		"texture_mem_mb": Performance.get_monitor(Performance.RENDER_TEXTURE_MEM_USED) / (1024.0 * 1024.0),
		"draw_calls": Performance.get_monitor(Performance.RENDER_TOTAL_DRAW_CALLS_IN_FRAME),
		"objects": Performance.get_monitor(Performance.RENDER_TOTAL_OBJECTS_IN_FRAME),
		"frames_sampled": _frame_times.size(),
	}


## 把当前状态打印成一段可粘贴的文本（报告、CI 日志、issue）。
func dump_state(prefix: String = "RENDERING") -> void:
	var data := snapshot()
	print("%s: %s" % [prefix, JSON.stringify(data, "  ")])
	if _label != null:
		print(format_snapshot(data))
