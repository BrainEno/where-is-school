class_name RenderingConfigModel
extends RefCounted
## 渲染配置面板的数据层：**只读**仓库里的资源，把「有哪些 Profile / 档位 / 能力」整理成
## 面板能直接显示的行。
##
## 它不碰编辑器 API，也不碰节点树，因此可以在 headless 测试与截图脚本里直接用真实数据跑
## （`tests/capture_rendering_showcase.gd -- --group=editor` 就是这么拍面板的）。
##
## **它不写资源。** 面板是配置的入口，不是批量改数的工具：改 Profile 的数值请打开
## `assets/rendering/profiles/*.tres`（那里有字段注释）。这一条是刻意的——一个能一键改五份
## Profile 的面板，等于给「谁改的画」这个问题加了一个没有记录的答案。

const PROFILE_DIR := "res://assets/rendering/profiles/"
const QUALITY_DIR := "res://assets/rendering/quality/"
const PRESET_DIR := "res://assets/rendering/materials/"

## 面板里 Profile 表的显示顺序（与 `RenderingDebugTools.cycle_profile()` 一致）。
const PROFILE_ORDER := [
	"normal_reality", "unstable_memory", "distorted_reality", "psychological_pressure", "dreamlike_reality",
]
const QUALITY_ORDER := ["high_quality", "balanced", "performance"]


## 每个 Profile 一行：id、中文名、组合的模块、只在 Forward+ 兑现的能力、一句话意图。
func profile_rows() -> Array[Dictionary]:
	var rows: Array[Dictionary] = []
	for id: String in PROFILE_ORDER:
		var profile := load(PROFILE_DIR + id + ".tres") as RenderingProfile
		if profile == null:
			rows.append({"id": id, "name": "（加载失败）", "modules": "", "capabilities": "", "intent": ""})
			continue
		rows.append({
			"id": String(profile.profile_id),
			"name": profile.display_name,
			"modules": ", ".join(PackedStringArray(_modules_of(profile))),
			"capabilities": ", ".join(profile.required_capabilities),
			"intent": profile.intent,
		})
	return rows


## 每个档位一行：id、中文名、渲染缩放、阴影图集、是否允许体积雾/SSAO/景深/GI。
func quality_rows() -> Array[Dictionary]:
	var rows: Array[Dictionary] = []
	for id: String in QUALITY_ORDER:
		var tier := load(QUALITY_DIR + id + ".tres") as RenderingQualityTier
		if tier == null:
			rows.append({"id": id, "name": "（加载失败）", "scale": "-", "shadow": "-", "effects": ""})
			continue
		rows.append({
			"id": String(tier.tier_id),
			"name": tier.display_name,
			"scale": "%.2f" % tier.render_scale,
			"shadow": str(tier.directional_shadow_atlas),
			"effects": _effects_of(tier),
		})
	return rows


## 每个材质预设一行：部位、id、中文名。
func preset_rows() -> Array[Dictionary]:
	var rows: Array[Dictionary] = []
	var dir := DirAccess.open(PRESET_DIR)
	if dir == null:
		return rows
	var files := Array(dir.get_files())
	files.sort()
	for file: Variant in files:
		var name := String(file)
		if not name.ends_with(".tres"):
			continue
		var preset := load(PRESET_DIR + name) as CharacterMaterialPreset
		if preset == null:
			continue
		rows.append({
			"id": String(preset.preset_id),
			"name": preset.display_name,
			"part": ["皮肤", "头发", "虹膜", "眼白", "服装"][int(preset.part)],
		})
	return rows


## 当前编辑器进程的渲染方法能兑现哪些能力（面板「能力」页用）。
## 注意：编辑器跑 Forward+ 时看到的答案，与玩家的手机不同——页面顶部会写明这一点。
func capability_rows() -> Array[Dictionary]:
	var rows: Array[Dictionary] = []
	var described: Dictionary = RenderFrameworkSupport.describe()
	var capabilities: Dictionary = described.get("capabilities", {})
	for key: Variant in capabilities:
		rows.append({
			"capability": String(key),
			"supported": bool(capabilities[key]),
			"method": String(described.get("method", "")),
		})
	return rows


func method_line() -> String:
	var described: Dictionary = RenderFrameworkSupport.describe()
	return "当前编辑器渲染方法：%s（%s）。玩家的设备可能不同：能力页显示的是本机答案。" % [
		String(described.get("method", "?")),
		String(described.get("driver", "?")),
	]


func _modules_of(profile: RenderingProfile) -> Array[String]:
	var modules: Array[String] = []
	if profile.lighting != null:
		modules.append("光照")
	if profile.atmosphere != null:
		modules.append("大气")
	if profile.post != null:
		modules.append("后处理")
	if profile.artistic != null:
		modules.append("艺术化")
	if profile.characters != null:
		modules.append("人物")
	return modules


func _effects_of(tier: RenderingQualityTier) -> String:
	var parts: Array[String] = []
	if tier.allow_volumetric_fog:
		parts.append("体积雾")
	if tier.allow_ssao:
		parts.append("SSAO")
	if tier.allow_dof:
		parts.append("景深")
	if tier.allow_screen_space_gi:
		parts.append("屏幕空间 GI")
	if tier.allow_glow:
		parts.append("辉光 %d 层" % tier.max_glow_levels)
	if not tier.allow_expensive_composite:
		parts.append("lite 合成")
	return ", ".join(PackedStringArray(parts))
