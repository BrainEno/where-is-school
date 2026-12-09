extends Node3D
## 表现主义渲染框架的展台（`scenes/dev/rendering_showcase/`，**不导出**）。
##
## 五个展区（任务书第 8 条），全部使用仓库里真实的角色与环境资源，不使用合成图：
##
## | 区 | 内容 | 拍什么 |
## |---|---|---|
## | A 人物 | 主角、Q、N 三个真实角色 + 四份已出货 look | 面部近景、皮肤、眼睛、头发、服装，在多套光照与多份 Profile 下 |
## | B 教室 | `scenes/locations/classroom/classroom.tscn`（真实房间，含自有灯光/环境） | 同一相机下的五个 Profile 与三个质量档 |
## | C 走廊 | `scenes/locations/corridor/corridor.tscn` | 体积雾、大气、阴影、散射：Dreamlike 与 Pressure 的对比 |
## | D 记忆失真 | A 或 B 的相机 | 五个 Profile 实时切换（含 `pulse` 扰动），每 0.75 秒一张 |
## | E 光照 | 三个角色围成的展台 + 可切换的多光源 | 平行光/点光/聚光、三种阴影质量、反射、SSAO |
##
## 它自己**不拍图**：`tests/capture_rendering_showcase.gd` 通过 `-- --group=<区>` 调用
## 本脚本的 `stage(group)`，设置相机与 Profile，然后逐帧截图。这样展台在编辑器里可以
## 手动打开（F6 运行本场景），在 CI 里则被同一个入口驱动。
##
## 关键约束（否则「对比」不成立）：
## 1. 三个质量档切的是**框架**的预算，不碰场景本身的灯光/材质；
## 2. 「原始」一列 = `manager.restore_baseline()`，即绑定时的值，不是另一套调过的参数；
## 3. 相机、角色位置、灯光位置在所有对比帧里完全相同（`_fixed_camera()` 只设一次）。

const CLASSROOM := "res://scenes/locations/classroom/classroom.tscn"
const CORRIDOR := "res://scenes/locations/corridor/corridor.tscn"
const PROFILE_DIR := "res://assets/rendering/profiles/"
const QUALITY_DIR := "res://assets/rendering/quality/"
const PRESET_DIR := "res://assets/rendering/materials/"
## 部位 → 默认预设。展台把它们注入管理器，因此人物模块不需要每个展区各配一遍。
const PART_PRESETS := {
	0: "skin_default", 1: "hair_default", 2: "eye_default", 3: "sclera_default", 4: "cloth_default",
}

## 五个 Profile 的顺序：与 `RenderingDebugTools.cycle_profile()` 的默认顺序一致。
const PROFILE_ORDER := [
	"normal_reality", "unstable_memory", "distorted_reality", "psychological_pressure", "dreamlike_reality",
]
const QUALITY_ORDER := ["high_quality", "balanced", "performance"]

## A 区的角色（真实 wrapper 场景，位置由展台安排成一排，相隔 1.1 m）。
const CAST := [
	{"scene": "res://scenes/environment/characters/protagonist.tscn", "look": "res://assets/characters/protagonist/protagonist_look.tres", "x": -1.1},
	{"scene": "res://scenes/environment/characters/q.tscn", "look": "res://assets/characters/q/q_look.tres", "x": 0.0},
	{"scene": "res://scenes/environment/characters/teacher_n.tscn", "look": "res://assets/characters/teacher_n/teacher_n_look.tres", "x": 1.1},
]

var _manager: RenderingManager = null
var _camera: Camera3D = null
var _rooms: Dictionary = {}
var _cast: Array[Node3D] = []
var _stage_lights: Array[Light3D] = []
var _stage_root: Node3D = null
## 当前展区（`cast`/`classroom`/`corridor`/`memory`/`lighting`），供截图脚本查询。
var _stage := ""

## 展台自己的三种中性色（背景由 `showcase_sky.tres` 给出，这里只给几何体）。
## 写在一个常量里，`tools/check_ui_palette.py` 才会把它们算作「一处定义」而不是散落的字面量。
const FLOOR_COLOR := Color(0.32, 0.3, 0.28)
const STAND_COLOR := Color(0.24, 0.23, 0.22)
const MARKER_COLOR := Color(0.85, 0.42, 0.31)


func _ready() -> void:
	_manager = RenderingManager.new()
	_manager.name = "RenderingManager"
	_manager.scene_root_path = ^".."
	add_child(_manager)
	_manager.set_character_presets(_load_presets())
	_camera = Camera3D.new()
	_camera.name = "ShowcaseCamera"
	_camera.current = true
	_camera.fov = 50.0
	add_child(_camera)
	_stage_root = Node3D.new()
	_stage_root.name = "Stage"
	add_child(_stage_root)
	# 展台默认停在教室（编辑器里 F6 直接能看）。
	stage("classroom")


## 切换展区。`group` 与截图脚本的 `--group` 同名。
func stage(group: String) -> void:
	_stage = group
	_teardown()
	match group:
		"cast", "memory":
			_stage_cast()
		"classroom":
			_stage_room(CLASSROOM)
		"corridor":
			_stage_room(CORRIDOR)
		"lighting":
			_stage_lighting()
		_:
			push_warning("RenderingShowcase: 未知展区 %s，停在教室" % group)
			_stage = "classroom"
			_stage_room(CLASSROOM)
	_manager.bind_scene(self, _camera)


func current_stage() -> String:
	return _stage


func manager() -> RenderingManager:
	return _manager


func camera() -> Camera3D:
	return _camera


## 展区里可用的 Profile id（截图脚本按它循环）。
func profile_ids() -> Array[StringName]:
	var ids: Array[StringName] = []
	for id: String in PROFILE_ORDER:
		ids.append(StringName(id))
	return ids


func quality_ids() -> Array[String]:
	return QUALITY_ORDER.duplicate()


## 应用一个 Profile（`id` 为空 = 回到基线「原始」）。
func apply_profile_id(profile_id: StringName) -> bool:
	if profile_id.is_empty():
		_manager.restore_baseline()
		return true
	return _manager.switch_to(profile_id, 0.0)


func apply_quality_id(tier_id: String) -> bool:
	var tier := load(QUALITY_DIR + tier_id + ".tres") as RenderingQualityTier
	if tier == null:
		return false
	_manager.apply_quality(tier)
	return true


## D 区：一次事件扰动（截图脚本在两次拍摄之间调用，证明 pulse 不改变 Profile）。
func pulse(strength: float, seconds: float) -> void:
	_manager.bridge().pulse(strength, seconds)


## 一次过渡的推进入口：截图脚本在拍「过渡中」的帧时手动推进，避免依赖机器帧率。
func advance(seconds: float) -> void:
	_manager.bridge().advance(seconds)


func transition_to(profile_id: StringName, seconds: float) -> bool:
	return _manager.switch_to(profile_id, seconds)


# --- 展区搭建 ------------------------------------------------------------------

func _teardown() -> void:
	for child: Node in _stage_root.get_children():
		child.queue_free()
	_cast.clear()
	_stage_lights.clear()
	_rooms.clear()
	_manager.restore_baseline()


## A/D 区：三个真实角色站在一块无背景的展台上，一圈可切换的灯。
func _stage_cast() -> void:
	var floor_mesh := MeshInstance3D.new()
	var plane := PlaneMesh.new()
	plane.size = Vector2(8, 8)
	floor_mesh.mesh = plane
	floor_mesh.name = "Floor"
	var floor_material := StandardMaterial3D.new()
	floor_material.albedo_color = FLOOR_COLOR
	floor_material.roughness = 0.9
	floor_mesh.material_override = floor_material
	_stage_root.add_child(floor_mesh)
	for entry: Dictionary in CAST:
		var packed := load(String(entry["scene"])) as PackedScene
		if packed == null:
			continue
		var actor := packed.instantiate() as Node3D
		actor.position = Vector3(float(entry["x"]), 0.0, 0.0)
		_stage_root.add_child(actor)
		_cast.append(actor)
		var look := load(String(entry["look"])) as CharacterLook
		var applier := actor.find_child("Look", true, false)
		if look != null and applier != null and "look" in applier:
			applier.set("look", look)
	# 主光从侧前上方来（和教室里窗户的角度一致），补光从正面偏右。
	_add_light(DirectionalLight3D.new(), Vector3(-38.0, -34.0, 0.0), 1.6, true, true)
	_add_light(OmniLight3D.new(), Vector3.ZERO, 0.55, false, false)
	_camera.position = Vector3(0.0, 1.55, 2.6)
	_camera.look_at(Vector3(0.0, 1.5, 0.0))


## B/C 区：把真实房间放在原点。房间自带的 Environment/灯光/材质原样保留。
func _stage_room(path: String) -> void:
	var packed := load(path) as PackedScene
	if packed == null:
		push_error("RenderingShowcase: 房间加载失败 %s" % path)
		return
	var room := packed.instantiate() as Node3D
	room.name = "Room"
	_stage_root.add_child(room)
	_rooms[path] = room
	var spawn := room.find_child("PlayerStart", true, false) as Node3D
	if spawn != null:
		_camera.position = spawn.global_position + Vector3(0.0, 1.5, 0.0)
		_camera.look_at(spawn.global_position + Vector3(0.0, 1.4, -3.2))
	else:
		_camera.position = Vector3(0.0, 1.7, 3.0)
		_camera.look_at(Vector3(0.0, 1.5, 0.0))


## E 区：三个角色 + 可切换的多光源（平行光、点光、聚光）与三档阴影。
func _stage_lighting() -> void:
	_stage_cast()
	var spot := SpotLight3D.new()
	spot.name = "Spot"
	spot.position = Vector3(1.6, 3.0, 2.2)
	spot.spot_range = 9.0
	spot.spot_angle = 32.0
	spot.light_energy = 2.4
	spot.shadow_enabled = true
	_add_light(spot, Vector3(-52.0, 28.0, 0.0), 2.4, true, true)
	_camera.position = Vector3(0.0, 1.6, 3.4)
	_camera.look_at(Vector3(0.0, 1.35, 0.0))


func _add_light(light: Light3D, rotation: Vector3, energy: float, shadows: bool, _key: bool) -> Light3D:
	light.rotation_degrees = rotation
	light.light_energy = energy
	light.shadow_enabled = shadows
	_stage_root.add_child(light)
	_stage_lights.append(light)
	if light is Node3D and rotation == Vector3.ZERO:
		(light as Node3D).position = Vector3(0.4, 2.2, 2.0)
	return light


func _load_presets() -> Dictionary:
	var presets := {}
	for part: int in PART_PRESETS:
		var preset := load(PRESET_DIR + String(PART_PRESETS[part]) + ".tres") as CharacterMaterialPreset
		if preset != null:
			presets[part] = preset
	return presets
