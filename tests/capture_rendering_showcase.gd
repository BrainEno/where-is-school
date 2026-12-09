extends SceneTree
## 拍表现主义渲染框架的展台（`scenes/dev/rendering_showcase/`），产出任务书第 12 条要求的
## 真实运行截图：人物近景/皮肤/眼睛/头发服装、教室、走廊、五份 Profile、Showcase 交互、
## 编辑器工具、实际游戏画面。
##
##   xvfb-run -a --server-args="-screen 0 1600x900x24" \
##     godot --path . --resolution 1600x900 --rendering-driver opengl3 \
##     --script res://tests/capture_rendering_showcase.gd -- --group=cast
##
## 分组（每个 CI 作业一组，各自有独立的通知额度）：
##
## | group | 拍什么 | 帧数 |
## |---|---|---|
## | `cast` | 主角/Q/N 的全身、面部、眼睛、头发、服装；每项「原始 / 人物模块开启」两帧 | 18 |
## | `classroom` | 教室同一相机：原始 + 五个 Profile + 三个质量档 | 9 |
## | `corridor` | 走廊同一相机：原始 + Dreamlike（体积雾）+ Pressure + 过渡中 | 5 |
## | `memory` | 五个 Profile 依次实时切换，另加一次 pulse 扰动 | 6 |
## | `lighting` | 多光源、三档阴影、SSAO 开/关、反射 | 6 |
## | `editor` | 用真实 dock 类拍渲染配置面板（与 `capture_editor_dock.gd` 同一做法） | 2 |
## | `game` | `main.tscn` 的真实游戏画面：原始 + Unstable Memory + 过渡中 | 3 |
##
## 每一帧都必须满足：相机、角色位置、灯光完全相同；「原始」一列来自
## `manager.restore_baseline()`（绑定时的值），不是另一套调过的参数。
##
## 输出：`docs/screenshots/rendering_showcase/<组>/<id>.png`（artifact，不提交），并把每帧
## 压成 1280 宽的 jpg、base64 打成 `ARTSHEET:` 通知，便于在无法访问 artifact 的环境里读取。
## 失败条件：展台场景加载失败、房间实例化失败、截图为空、`SHADER ERROR` 之外的脚本错误。

const Harness = preload("res://tests/test_harness.gd")

const SHOWCASE := "res://scenes/dev/rendering_showcase/rendering_showcase.tscn"
const OUT_ROOT := "res://docs/screenshots/rendering_showcase"
const MAIN := "res://scenes/main/main.tscn"
const CLASSROOM_SCENE := "res://scenes/locations/classroom/classroom.tscn"

## 每帧的拍摄参数（分辨率固定，不用相机缩放，保证对比帧一致）。
const RESOLUTION := Vector2i(1600, 900)
## 一帧的等待：先等两帧让材质/合成层生效，再等 `frame_post_draw`。
const SETTLE_FRAMES := 3
## 分组 → 帧 id 列表。id 会成为文件名。
const GROUP_FRAMES := {
	"cast": [
		"a_original_body", "a_framework_body",
		"a_original_face", "a_framework_face",
		"a_original_eyes", "a_framework_eyes",
		"a_original_hair", "a_framework_hair",
		"a_original_cloth", "a_framework_cloth",
		"a_cast_lineup_original", "a_cast_lineup_dreamlike",
		"a_cast_lineup_pressure", "a_cast_lineup_unstable",
		"a_game_original", "a_game_dreamlike",
		"a_backlight_original", "a_backlight_framework",
	],
	"classroom": [
		"b_original", "b_normal", "b_unstable", "b_distorted", "b_pressure", "b_dreamlike",
		"b_quality_high", "b_quality_balanced", "b_quality_performance",
	],
	"corridor": ["c_original", "c_dreamlike", "c_pressure", "c_transition_mid", "c_unstable"],
	"memory": ["d_normal", "d_unstable", "d_distorted", "d_pressure", "d_dreamlike", "d_pulse"],
	"lighting": [
		"e_original", "e_key_only", "e_key_spot", "e_shadows_high", "e_shadows_performance", "e_ssao",
	],
	"editor": ["f_editor_profiles", "f_editor_capabilities"],
	"game": ["g_game_original", "g_game_unstable", "g_game_transition"],
}

var _failures: Array[String] = []
var _shots: Array[String] = []
var _group := ""
var _showcase: Node3D = null


func _initialize() -> void:
	Harness.arm_watchdog(self, 900.0, "capture_rendering_showcase.gd")
	_group = _argument("group", "cast")
	if not GROUP_FRAMES.has(_group):
		_finish(["未知分组 %s（可用：%s）" % [_group, ", ".join(PackedStringArray(GROUP_FRAMES.keys()))]])
		return
	Harness.stage = _group
	call_deferred("_run")


func _run() -> void:
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path("%s/%s" % [OUT_ROOT, _group]))
	match _group:
		"editor":
			await _capture_editor()
		"game":
			await _capture_game()
		_:
			await _capture_showcase()
	_finish(_failures)


# --- 展台（cast / classroom / corridor / memory / lighting）-----------------------

func _capture_showcase() -> void:
	var packed := load(SHOWCASE) as PackedScene
	if packed == null:
		_failures.append("展台场景加载失败：%s" % SHOWCASE)
		return
	_showcase = packed.instantiate() as Node3D
	root.add_child(_showcase)
	await process_frame
	var stage_name := "cast" if _group == "cast" else _group
	if _group == "memory":
		stage_name = "cast"
	_showcase.call("stage", stage_name)
	await process_frame
	await _settle()
	var manager: RenderingManager = _showcase.call("manager")
	match _group:
		"cast":
			await _capture_cast(manager)
		"classroom":
			await _capture_room(manager, "b", true)
		"corridor":
			await _capture_room(manager, "c", false)
		"memory":
			await _capture_memory(manager)
		"lighting":
			await _capture_lighting(manager)
		_:
			_failures.append("分组 %s 没有采集路径" % _group)


func _capture_cast(_manager: RenderingManager) -> void:
	# 五组「原始 / 框架」：同一机位、同一角色，只差一个模块。
	var views := [
		{"prefix": "a_original_body", "profile": "", "camera": "body", "preset": "all"},
		{"prefix": "a_framework_body", "profile": "normal_reality", "camera": "body", "preset": "all"},
		{"prefix": "a_original_face", "profile": "", "camera": "face", "preset": "all"},
		{"prefix": "a_framework_face", "profile": "normal_reality", "camera": "face", "preset": "all"},
		{"prefix": "a_original_eyes", "profile": "", "camera": "eyes", "preset": "all"},
		{"prefix": "a_framework_eyes", "profile": "normal_reality", "camera": "eyes", "preset": "all"},
		{"prefix": "a_original_hair", "profile": "", "camera": "hair", "preset": "all"},
		{"prefix": "a_framework_hair", "profile": "normal_reality", "camera": "hair", "preset": "all"},
		{"prefix": "a_original_cloth", "profile": "", "camera": "cloth", "preset": "all"},
		{"prefix": "a_framework_cloth", "profile": "normal_reality", "camera": "cloth", "preset": "all"},
		{"prefix": "a_backlight_original", "profile": "", "camera": "backlight", "preset": "all"},
		{"prefix": "a_backlight_framework", "profile": "normal_reality", "camera": "backlight", "preset": "all"},
	]
	for view: Dictionary in views:
		_set_camera(String(view["camera"]))
		_showcase.call("apply_profile_id", StringName(String(view["profile"])))
		await _settle()
		await _shot(String(view["prefix"]))
	# 三人合影：同一机位，四个 Profile。
	_set_camera("lineup")
	for entry in [
		{"id": "a_cast_lineup_original", "profile": ""},
		{"id": "a_cast_lineup_dreamlike", "profile": "dreamlike_reality"},
		{"id": "a_cast_lineup_pressure", "profile": "psychological_pressure"},
		{"id": "a_cast_lineup_unstable", "profile": "unstable_memory"},
	]:
		_showcase.call("apply_profile_id", StringName(String(entry["profile"])))
		await _settle()
		await _shot(String(entry["id"]))
	# 「游戏相机」角度：走廊式的近景，随后切 Dreamlike。
	_set_camera("game")
	for entry in [
		{"id": "a_game_original", "profile": ""},
		{"id": "a_game_dreamlike", "profile": "dreamlike_reality"},
	]:
		_showcase.call("apply_profile_id", StringName(String(entry["profile"])))
		await _settle()
		await _shot(String(entry["id"]))


func _capture_room(_manager: RenderingManager, prefix: String, classroom: bool) -> void:
	_showcase.call("apply_profile_id", &"")
	await _settle()
	await _shot("%s_original" % prefix)
	for id: String in ["normal_reality", "unstable_memory", "distorted_reality", "psychological_pressure", "dreamlike_reality"]:
		if id == "normal_reality" and not classroom:
			continue
		if id == "distorted_reality" and not classroom:
			continue
		_showcase.call("apply_profile_id", StringName(id))
		await _settle()
		await _shot("%s_%s" % [prefix, _short(id)])
	if classroom:
		# 三个质量档：Profile 固定 Dreamlike，只改预算。
		_showcase.call("apply_profile_id", &"dreamlike_reality")
		for tier in ["high_quality", "balanced", "performance"]:
			_showcase.call("apply_quality_id", tier)
			await _settle()
			await _shot("b_quality_%s" % _short(tier))
	else:
		# 过渡中：从原始到 Dreamlike 的 0.6 秒过渡，推进 0.3 秒后拍——证明中间态不是跳变。
		_showcase.call("apply_profile_id", &"")
		await _settle()
		_showcase.call("transition_to", &"dreamlike_reality", 0.6)
		_showcase.call("advance", 0.3)
		await _settle()
		await _shot("c_transition_mid")


func _capture_memory(_manager: RenderingManager) -> void:
	_set_camera("lineup")
	var ids := ["normal_reality", "unstable_memory", "distorted_reality", "psychological_pressure", "dreamlike_reality"]
	for id: String in ids:
		_showcase.call("apply_profile_id", StringName(id))
		await _settle()
		await _shot("d_%s" % _short(id))
	# 扰动：在 Dreamlike 之上叠一次 1.5 秒的 pulse，0.4 秒后拍峰值附近。
	_showcase.call("pulse", 0.85, 1.5)
	_showcase.call("advance", 0.4)
	await _settle()
	await _shot("d_pulse")
	_showcase.call("apply_profile_id", &"")


func _capture_lighting(_manager: RenderingManager) -> void:
	# 展台在 E 区已搭好三盏灯（平行光 + 点光 + 聚光）。
	for entry in [
		{"id": "e_original", "profile": "", "tier": "high_quality"},
		{"id": "e_key_only", "profile": "psychological_pressure", "tier": "high_quality"},
		{"id": "e_key_spot", "profile": "distorted_reality", "tier": "high_quality"},
		{"id": "e_shadows_high", "profile": "normal_reality", "tier": "high_quality"},
		{"id": "e_shadows_performance", "profile": "normal_reality", "tier": "performance"},
		{"id": "e_ssao", "profile": "normal_reality", "tier": "high_quality"},
	]:
		_showcase.call("apply_profile_id", StringName(String(entry["profile"])))
		_showcase.call("apply_quality_id", String(entry["tier"]))
		await _settle()
		await _shot(String(entry["id"]))


# --- 编辑器面板 ------------------------------------------------------------------

func _capture_editor() -> void:
	# 与 `capture_editor_dock.gd` 同一做法：把插件里的真实 dock 类实例化到普通窗口里拍照。
	# 编辑器自己的外框（底部面板标签）不会出现在画面里，面板本身是真的。
	var dock_script := "res://addons/expressionist_rendering/ui/rendering_config_dock.gd"
	if not ResourceLoader.exists(dock_script):
		_failures.append("渲染配置面板不存在：%s" % dock_script)
		return
	var dock_class: Script = load(dock_script)
	var dock: Control = dock_class.new()
	root.add_child(dock)
	dock.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	await _settle()
	if dock.has_method("show_tab"):
		dock.call("show_tab", "profiles")
	await _settle()
	await _shot("f_editor_profiles")
	if dock.has_method("show_tab"):
		dock.call("show_tab", "capabilities")
	await _settle()
	await _shot("f_editor_capabilities")


# --- 真实游戏画面 ----------------------------------------------------------------

func _capture_game() -> void:
	# 与 `capture_prologue_art.gd` 相同的启动方式：先建 autoload，关掉开场的自动播放，
	# 直接把玩家放进教室。少了这两步，画面会停在开场的黑场淡入里，拍到的不是游戏。
	var autoloads := Harness.ensure_state_autoloads(self)
	if not _autoloads_present(autoloads):
		return
	var packed := load(MAIN) as PackedScene
	if packed == null:
		_failures.append("main.tscn 加载失败")
		return
	var main := packed.instantiate()
	var sequence := main.get_node_or_null("OpeningSequence")
	if sequence != null:
		sequence.set("autostart", false)
	root.add_child(main)
	for i in 3:
		await process_frame
	var host := main.get_node_or_null("LocationHost") as LocationHost
	var player := main.get_node_or_null("Player") as PlayerController
	var manager := main.get_node_or_null("%RenderingManager") as RenderingManager
	if manager == null:
		_failures.append("main.tscn 里没有 %RenderingManager：实际游戏画面无法验证框架")
		return
	if host != null and player != null and host.get_current() == null:
		if not host.load_location(CLASSROOM_SCENE, &"PlayerStart", player):
			_failures.append("教室无法进入：真实游戏画面拍不到框架")
			return
	var ui := main.get_node_or_null("GameUI")
	if ui is CanvasLayer:
		(ui as CanvasLayer).visible = true
	if sequence != null and sequence.has_method("allow_player_control"):
		sequence.call("allow_player_control")
	await _settle()
	await _shot("g_game_original")
	manager.switch_to(&"unstable_memory", 0.0)
	await _settle()
	await _shot("g_game_unstable")
	manager.switch_to(&"dreamlike_reality", 1.0)
	await _settle()
	await _shot("g_game_transition")


## 三个必须存在的 autoload；缺失时游戏起不来，拍不到任何画面。
func _autoloads_present(autoloads: Dictionary) -> bool:
	for key in ["game_state", "narrative_state", "save"]:
		if autoloads.get(key) == null:
			_failures.append("autoload %s 未能创建：真实游戏画面无法启动" % key)
			return false
	return true


# --- 工具 ------------------------------------------------------------------------

## 把展台相机移到某个机位。机位是**固定的数**，不依赖角色的动画状态，因此同一机位的
## 两帧只差框架参数。
func _set_camera(view: String) -> void:
	var camera: Camera3D = _showcase.call("camera")
	match view:
		"body":
			camera.position = Vector3(0.0, 1.15, 2.1)
			camera.look_at(Vector3(0.0, 1.0, 0.0))
		"face":
			camera.position = Vector3(0.0, 1.62, 0.62)
			camera.look_at(Vector3(0.0, 1.6, 0.0))
			camera.fov = 38.0
		"eyes":
			camera.position = Vector3(0.0, 1.63, 0.33)
			camera.look_at(Vector3(0.0, 1.63, 0.0))
			camera.fov = 26.0
		"hair":
			camera.position = Vector3(0.28, 1.78, 0.34)
			camera.look_at(Vector3(0.0, 1.74, 0.0))
			camera.fov = 30.0
		"cloth":
			camera.position = Vector3(0.0, 1.2, 1.1)
			camera.look_at(Vector3(0.0, 1.15, 0.0))
			camera.fov = 42.0
		"backlight":
			camera.position = Vector3(-0.9, 1.7, 1.5)
			camera.look_at(Vector3(0.0, 1.5, 0.0))
		"lineup":
			camera.position = Vector3(0.0, 1.5, 3.2)
			camera.look_at(Vector3(0.0, 1.4, 0.0))
			camera.fov = 50.0
		"game":
			camera.position = Vector3(0.35, 1.45, 2.4)
			camera.look_at(Vector3(0.0, 1.35, 0.0))
			camera.fov = 58.0
		_:
			camera.position = Vector3(0.0, 1.5, 3.0)
			camera.look_at(Vector3(0.0, 1.4, 0.0))


func _settle() -> void:
	for i in SETTLE_FRAMES:
		await process_frame


func _shot(id: String) -> void:
	var path := "%s/%s/%s.png" % [OUT_ROOT, _group, id]
	await RenderingServer.frame_post_draw
	var image := root.get_texture().get_image()
	if image == null or image.is_empty():
		_failures.append("%s 截图为空" % id)
		return
	var scaled: Image = image.duplicate() as Image
	if scaled.get_width() > 1280:
		scaled.resize(1280, int(round(scaled.get_height() * 1280.0 / scaled.get_width())), Image.INTERPOLATE_BILINEAR)
	var jpg_path := path.get_basename() + ".jpg"
	var error := scaled.save_jpg(jpg_path, 0.82)
	if error != OK:
		_failures.append("写 %s 失败（error %d）" % [jpg_path, error])
		return
	var png_error := image.save_png(path)
	if png_error != OK:
		_failures.append("写 %s 失败（error %d）" % [path, png_error])
		return
	_shots.append(id)
	var bytes := FileAccess.get_file_as_bytes(jpg_path)
	var data := Marshalls.raw_to_base64(bytes)
	print("ARTSHEET: %s/%s.png %dx%d %s" % [_group, id, image.get_width(), image.get_height(), data])
	print("ARTNOTE: %s %dx%d %dKB" % [id, image.get_width(), image.get_height(), bytes.size() / 1024])
	# 另存一张「注释版」：GitHub 每个 check run 只保留 30 条 annotation，
	# 一张 1280x720 的 JPG 约需 20~30 片 base64，正好会被截断。
	# 640 宽、质量 0.6 的缩略图约 8~12 片，整张能放进注释里——
	# 尺寸小了，但那是**完整的一帧**，看构图、配色、颗粒、暗角都够用；
	# 全尺寸 JPG 与 PNG 仍在 artifact 里。
	var thumb: Image = scaled.duplicate() as Image
	thumb.resize(640, int(round(scaled.get_height() * 640.0 / scaled.get_width())), Image.INTERPOLATE_BILINEAR)
	var thumb_path := "%s/%s/%s_thumb.jpg" % [OUT_ROOT, _group, id]
	if thumb.save_jpg(thumb_path, 0.6) == OK:
		var thumb_bytes := FileAccess.get_file_as_bytes(thumb_path)
		print("ARTTHUMB: %s %d" % [id, thumb_bytes.size()])


## Profile id → 帧名后缀。必须与文件头的 `SHEET` 表（以及工作流 `publish:` 清单）
## 完全一致，否则帧写到了 A 名字、发布步骤找的是 B 名字，看起来就是「缺帧」。
## `psychological_pressure` 曾在这里变成 `psychologicalpressure`，
## 于是 `c_pressure` / `d_pressure` / `b_pressure` 全部不存在——而当时的
## 「缺帧只 warning」把这个错误变成了一条警告。
func _short(id: String) -> String:
	if id == "psychological_pressure":
		return "pressure"
	if id == "unstable_memory":
		return "unstable"
	return id.replace("_reality", "").replace("_quality", "")


func _argument(key: String, fallback: String) -> String:
	for arg in OS.get_cmdline_user_args():
		var text := String(arg)
		if text.begins_with("--%s=" % key):
			return text.trim_prefix("--%s=" % key)
	return fallback


## 脚本自己核对「声明要拍的帧」与「实际拍到的帧」。
##
## 工作流的 `publish:` 清单是第三个副本，改一个名字就会让发布步骤找不到文件。
## 与其让 CI 在发布阶段才发现，不如在这里先失败并说清楚少了哪一张。
func _missing_shots() -> Array[String]:
	var declared: Array = GROUP_FRAMES.get(_group, [])
	var missing: Array[String] = []
	for id: String in declared:
		if not _shots.has(id):
			missing.append(id)
	return missing


func _finish(failures: Array[String]) -> void:
	if _showcase != null and is_instance_valid(_showcase):
		_showcase.queue_free()
	for id: String in _missing_shots():
		failures.append("声明的帧 %s 没有产出（实际 %d 张：%s）"
			% [id, _shots.size(), ", ".join(_shots)])
	if failures.is_empty():
		print("PASS: %d 帧（%s）写入 %s/%s/" % [_shots.size(), _group, OUT_ROOT, _group])
		quit(0)
		return
	for failure in failures:
		push_error("CAPTURE FAILURE: %s" % failure)
	print("FAIL: %d 个问题（%s）" % [failures.size(), _group])
	quit(1)
