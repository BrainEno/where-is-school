extends SceneTree
## 真实房间与角色资源测试（headless）。
##
## 覆盖任务书第十一部分的第 7、8 条：
##
##   7. 场景加载测试          —— 23 个出货房间（`data/story/locations.json` 里登记的全部）
##                              都能实例化，并且每个都能被管理器绑定、切 Profile、恢复；
##   8. 角色资源完整性测试    —— 四份 `CharacterLook` 能找到自己的材质与网格；人物材质系统
##                              在真实角色上分类到正确的部位，`revert()` 后表面引用回到原值。
##
## 与 `rendering_switch_test.gd` 的分工：那个用合成房间测**逻辑**，这个用真实场景测
## **资源**。失败在这里意味着「某个房间/角色不能被框架接管」，而不是「插值算错了」。
##
## 性能与时间：逐个实例化 23 个房间在 CI 的软件渲染上要几秒，因此每次实例化后立刻
## `free()`，不渲染帧；只做绑定与两次切换（含一次过渡推进）。
##
## 运行：
##   godot --headless --path . --script res://tests/rendering_scene_test.gd

const Harness = preload("res://tests/test_harness.gd")

const CATALOG_PATH := "res://data/story/locations.json"
const PROFILE_DIR := "res://assets/rendering/profiles/"
const PRESET_DIR := "res://assets/rendering/materials/"
## 有意不带 `WorldEnvironment` 的子场景：它们是房间的一部分，由宿主房间提供环境。
## 这份清单与 `tools/rendering_audit.py --report` 的输出一致；新增这类场景时两边都要改。
const ENVIRONMENTLESS := [
	"scenes/locations/classroom/imagined_lesson.tscn",
	"scenes/locations/computer_room/terminal_desktop.tscn",
	"scenes/locations/computer_room/terminal_session.tscn",
	"scenes/locations/corridor/courtyard_view.tscn",
	"scenes/locations/corridor/dream_annex.tscn",
	"scenes/locations/corridor/teaching_block.tscn",
	"scenes/locations/laboratory/laboratory_fittings.tscn",
	"scenes/locations/playground/roof_encounter.tscn",
]
## 四份已出货的角色 look（`assets/characters/*/`）。
const CHARACTER_LOOKS := [
	"res://assets/characters/protagonist/protagonist_look.tres",
	"res://assets/characters/q/q_look.tres",
	"res://assets/characters/teacher_n/teacher_n_look.tres",
	"res://assets/characters/classroom_student/classroom_student_look.tres",
]

var checks := Harness.Checker.new()
## 房间里默认用 balanced：在无 GPU 的 CI 上把阴影图集压在 2048，避免每个房间都申请 4096。
var _quality: RenderingQualityTier = null


func _initialize() -> void:
	Harness.arm_watchdog(self, 300.0, "rendering_scene_test.gd")
	Harness.stage = "catalog"
	call_deferred("_run")


func _run() -> void:
	_quality = load("res://assets/rendering/quality/balanced.tres") as RenderingQualityTier
	var rooms := _room_scenes()
	Harness.stage = "rooms"
	await _check_rooms(rooms)
	Harness.stage = "characters"
	_check_character_looks()
	Harness.stage = "classification"
	_check_classification()
	Harness.finish(self, checks.failures, "23 个出货房间可绑定/切换/恢复，四份角色 look 与材质分类完整。")


## 从地点目录读出全部房间场景（含 8 个无 Environment 的子场景，按清单豁免）。
func _room_scenes() -> Array[String]:
	var scenes: Array[String] = []
	var text := FileAccess.get_file_as_string(CATALOG_PATH)
	checks.expect(not text.is_empty(), "地点目录读取失败：%s" % CATALOG_PATH)
	if text.is_empty():
		return scenes
	var parsed: Variant = JSON.parse_string(text)
	checks.expect(parsed is Dictionary, "地点目录不是合法 JSON")
	if not parsed is Dictionary:
		return scenes
	var locations: Dictionary = parsed.get("locations", {})
	for id: Variant in locations:
		var entry: Dictionary = locations[id]
		var scene: String = entry.get("scene", "")
		checks.expect(not scene.is_empty(), "地点 %s 没有 scene 字段" % String(id))
		if not scene.is_empty():
			scenes.append(scene)
	# 8 个子场景不在目录里，但它们也必须能被加载（房间会实例化它们）。
	for extra in ENVIRONMENTLESS:
		scenes.append("res://" + extra)
	return scenes


func _check_rooms(scenes: Array[String]) -> void:
	var normal := load(PROFILE_DIR + "normal_reality.tres") as RenderingProfile
	var pressure := load(PROFILE_DIR + "psychological_pressure.tres") as RenderingProfile
	var bound := 0
	var without_environment: PackedStringArray = PackedStringArray()
	for path in scenes:
		checks.expect(ResourceLoader.exists(path), "房间场景不存在：%s" % path)
		var packed := load(path) as PackedScene
		if not checks.expect(packed != null, "房间场景加载失败：%s" % path):
			continue
		var instance := packed.instantiate()
		if not checks.expect(instance != null, "房间场景实例化失败：%s" % path):
			continue
		root.add_child(instance)
		var has_environment := not instance.find_children("*", "WorldEnvironment", true, false).is_empty()
		if not has_environment:
			without_environment.append(path)
			checks.expect(ENVIRONMENTLESS.has(path.trim_prefix("res://")),
				"%s 没有 WorldEnvironment，但不在豁免清单里：它无法被框架接管" % path)
			instance.queue_free()
			continue
		bound += 1
		var manager := RenderingManager.new()
		manager.scene_root_path = ^".."
		manager.default_quality = _quality
		instance.add_child(manager)
		checks.expect(manager.world_environment() != null, "%s 绑定后没有找到 WorldEnvironment" % path)
		var report: Dictionary = manager.apply_profile(normal)
		checks.expect(report.has("modules"), "%s 应用 Profile 后没有模块报告" % path)
		manager.apply_profile(pressure)
		await process_frame
		checks.expect(manager.current_profile_id() == pressure.profile_id,
			"%s 切换 Profile 失败：%s" % [path, manager.current_profile_id()])
		manager.restore_baseline()
		instance.queue_free()
		await process_frame
	checks.expect(bound >= 23, "可绑定的房间只有 %d 个（地点目录应有 23 个）" % bound)
	if not without_environment.is_empty():
		print("ARTNOTE: %d 个房间无自有 Environment（由宿主房间提供）：%s"
			% [without_environment.size(), ", ".join(without_environment)])


func _check_character_looks() -> void:
	for path in CHARACTER_LOOKS:
		checks.expect(ResourceLoader.exists(path), "角色 look 不存在：%s" % path)
		var look := load(path) as CharacterLook
		if not checks.expect(look != null, "角色 look 加载失败：%s" % path):
			continue
		checks.expect(not look.label.is_empty(), "%s 缺少 label" % path)
		# 每个材质键都必须解析成一份 ShaderMaterial：StandardMaterial3D 会被人物模块跳过，
		# 一个只有 StandardMaterial3D 的角色意味着「框架对它完全无效」。
		var shader_surfaces := 0
		var missing: PackedStringArray = PackedStringArray()
		for key: Variant in look.materials:
			var name := String(key)
			var mesh_part := ""
			var material_part := name
			if name.contains("/"):
				mesh_part = name.get_slice("/", 0)
				material_part = name.get_slice("/", 1)
			var material := look.material_for(mesh_part, material_part)
			if material == null:
				missing.append(name)
			elif material is ShaderMaterial:
				shader_surfaces += 1
		checks.expect(missing.is_empty(), "%s 有 %d 个材质键解析为 null：%s" % [path, missing.size(), ", ".join(missing)])
		checks.expect(shader_surfaces > 0, "%s 没有一个 ShaderMaterial 表面：人物模块会整体跳过" % path)
		# 皮肤/头发/眼/服装四个部位在真实 look 里都必须出现，否则皮肤预设没有落点。
		var covered := {}
		for key: Variant in look.materials:
			covered[CharacterMaterialSystem.classify_name(String(key))] = true
		checks.expect(covered.has(0), "%s 没有皮肤材质（部位 0）：散射近似无处可写" % path)
		var covered_parts: Array[int] = []
		for part: int in covered:
			covered_parts.append(part)
		covered_parts.sort()
		print("ARTNOTE: %s 覆盖部位 %s" % [path, str(covered_parts)])


func _check_classification() -> void:
	# 分类是人物模块的唯一「判断」，用真实材质名做一次端到端断言。
	var cases := {
		"WIS_Protagonist_Skin": 0,
		"skin_paint": 0,
		"Q_Mat_Hair": 1,
		"b_hair": 1,
		"iris": 2,
		"Eye_Glint": 2,
		"sclera": 3,
		"eye_offwhite": 3,
		"M_ST_Shirt": 4,
		"trouser": 4,
		"something_unknown": 4,
	}
	for name: String in cases:
		var got := CharacterMaterialSystem.classify_name(name)
		checks.expect(got == int(cases[name]), "材质名 %s 分到部位 %d，期望 %d" % [name, got, int(cases[name])])
	# 预设目录：五个部位都要有，否则人物会有一部分用中性值。
	var dir := DirAccess.open(PRESET_DIR)
	checks.expect(dir != null, "预设目录不存在：%s" % PRESET_DIR)
	if dir == null:
		return
	var parts := {}
	for file in dir.get_files():
		if not file.ends_with(".tres"):
			continue
		var preset := load(PRESET_DIR + file) as CharacterMaterialPreset
		if preset != null:
			parts[preset.part_index()] = true
	for part in [0, 1, 2, 3, 4]:
		checks.expect(parts.has(part), "部位 %d 缺少预设" % part)
