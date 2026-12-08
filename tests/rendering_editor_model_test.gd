extends SceneTree
## 编辑器配置面板的数据层测试（headless）。
##
## 覆盖任务书第 7 条里唯一无法靠截图证明的部分：面板**读到的是真实数据**。
## 截图能证明面板画得出来，不能证明它列的是真的五个 Profile、真的三个档、真的能力表。
##
## 这个测试只加载 `addons/expressionist_rendering/core/rendering_config_model.gd`：
## 数据层不碰编辑器 API，也不创建控件，因此在 `--headless --script` 下能跑。
## 界面本身由 `tests/capture_rendering_showcase.gd -- --group=editor` 在 CI 里真实拍摄。
##
## 运行：
##   godot --headless --path . --script res://tests/rendering_editor_model_test.gd

const Harness = preload("res://tests/test_harness.gd")
const Model := preload("res://addons/expressionist_rendering/core/rendering_config_model.gd")

const PROFILE_IDS := ["normal_reality", "unstable_memory", "distorted_reality", "psychological_pressure", "dreamlike_reality"]
const QUALITY_IDS := ["high_quality", "balanced", "performance"]

var checks := Harness.Checker.new()


func _initialize() -> void:
	Harness.arm_watchdog(self, 60.0, "rendering_editor_model_test.gd")
	Harness.stage = "profiles"
	call_deferred("_run")


func _run() -> void:
	var model: RenderingConfigModel = Model.new()
	_check_profiles(model)
	Harness.stage = "quality"
	_check_quality(model)
	Harness.stage = "presets"
	_check_presets(model)
	Harness.stage = "capabilities"
	_check_capabilities(model)
	Harness.finish(self, checks.failures, "配置面板数据层：5 份 Profile、3 个档位、人物预设与本机能力全部来自真实资源。")


func _check_profiles(model: RenderingConfigModel) -> void:
	var rows := model.profile_rows()
	checks.expect(rows.size() == 5, "Profile 表有 %d 行，期望 5" % rows.size())
	for i in rows.size():
		var row: Dictionary = rows[i]
		checks.expect(String(row["id"]) == PROFILE_IDS[i], "第 %d 行 id 是 %s，期望 %s" % [i, row["id"], PROFILE_IDS[i]])
		checks.expect(not String(row["name"]).is_empty(), "%s 没有中文名" % row["id"])
		checks.expect(String(row["name"]) != "（加载失败）", "%s 加载失败" % row["id"])
		checks.expect(not String(row["modules"]).is_empty(), "%s 没有列出任何模块" % row["id"])
		checks.expect(not String(row["intent"]).is_empty(), "%s 没有意图说明" % row["id"])
		# 模块数 ≥2：与运行时测试同一条要求。
		checks.expect(String(row["modules"]).contains("、") or String(row["modules"]).contains(","),
			"%s 只组合了一个模块：%s" % [row["id"], row["modules"]])


func _check_quality(model: RenderingConfigModel) -> void:
	var rows := model.quality_rows()
	checks.expect(rows.size() == 3, "档位表有 %d 行，期望 3" % rows.size())
	for i in rows.size():
		var row: Dictionary = rows[i]
		checks.expect(String(row["id"]) == QUALITY_IDS[i], "第 %d 行档位 id 是 %s" % [i, row["id"]])
		checks.expect(String(row["name"]) != "（加载失败）", "%s 加载失败" % row["id"])
		checks.expect(not String(row["effects"]).is_empty(), "%s 没有列出任何效果预算" % row["id"])


func _check_presets(model: RenderingConfigModel) -> void:
	var rows := model.preset_rows()
	checks.expect(rows.size() >= 5, "人物预设只有 %d 行" % rows.size())
	var parts := {}
	for row: Dictionary in rows:
		parts[String(row["part"])] = true
		checks.expect(not String(row["id"]).is_empty(), "预设缺少 id")
	for part in ["皮肤", "头发", "虹膜", "眼白", "服装"]:
		checks.expect(parts.has(part), "预设表缺少部位：%s" % part)


func _check_capabilities(model: RenderingConfigModel) -> void:
	var rows := model.capability_rows()
	checks.expect(rows.size() >= 8, "能力表只有 %d 行" % rows.size())
	var names := {}
	for row: Dictionary in rows:
		names[String(row["capability"])] = true
		checks.expect(not String(row["method"]).is_empty(), "能力行缺少渲染方法")
	checks.expect(names.has("全屏采样"), "能力表缺少「全屏采样」：合成层依赖它")
	checks.expect(names.has("体积雾"), "能力表缺少「体积雾」")
	var line := model.method_line()
	checks.expect(line.contains("渲染方法"), "method_line() 没有读出渲染方法：%s" % line)
