extends CanvasLayer

const DebugGroups := preload("res://scripts/debug/debug_evidence.gd")
## The scene navigator and debug teleport (Phase F). The list is exactly what
## `data/story/locations.json` declares - read through LocationCatalog on demand,
## never a hand-maintained copy - and a jump calls LocationHost.load_location
## directly, so the production travel flow (arrival conversation, objective line,
## arrival autosave) is deliberately not run: nothing is written to the save file
## and the status line says so. The first press arms a confirmation, the second
## commits; when the host refuses the jump (missing scene, no usable spawn) the
## player stays put and the refusal is explained instead of guessed at. The
## departure's location, scene, spawn and CURRENT_LOCATION are stored so one click
## walks back - and swaps, so you can shuttle between two rooms.

const LAYER := 47
const HINT := "选一个地点 → 点「传送」→ 再点一次确认。直接切场景：不写存档、不播到达对白、不设置到达标志；只更新 CURRENT_LOCATION（与正常出口一致）。"
const TAG_NOTE := "locations.json 没有隐藏 / 测试 / 未完成 字段，本面板不做这类分类（需要作者在数据里声明，待所有者决定）。"

var _panel: PanelContainer
var _current: Label
var _list: ItemList
var _detail: Label
var _spawn_pick: OptionButton
var _status: Label
var _undeclared: Label
var _go: Button
var _back: Button
var _catalog: LocationCatalog
var _selected: StringName = &""
var _armed := false
var _departure: Dictionary = {}


func _ready() -> void:
	name = "DebugNavigator"
	add_to_group(DebugGroups.TOOL_GROUP)
	layer = LAYER
	visible = false
	_build_ui()
	visibility_changed.connect(_on_visibility_changed)


func set_shown(shown: bool) -> void:
	visible = shown


func toggle() -> void:
	visible = not visible


func is_shown() -> bool:
	return visible


func _on_visibility_changed() -> void:
	if visible:
		refresh()
	else:
		_disarm()


## Re-reads the catalog and the live "where am I" line. On demand only.
func refresh() -> void:
	_catalog = LocationCatalog.load_all()
	_list.clear()
	if _catalog != null:
		for id: StringName in _catalog.get_ids_in_file_order():
			_list.add_item(String(id))
	_selected = &""
	_disarm()
	_detail.text = "点选左侧列表查看场景路径与出生点。"
	_undeclared.text = _undeclared_text()
	_refresh_current()
	if _catalog != null and not _catalog.is_valid():
		_status.text = "locations.json 有问题：%s" % _catalog.describe_errors()
	else:
		_status.text = HINT


## Scene files under scenes/locations that no entry in locations.json points at. Listed
## by path only: whether one is a location, a prop or a test is not decided from its name.
func _undeclared_text() -> String:
	var declared := {}
	if _catalog != null:
		for id: StringName in _catalog.get_ids_in_file_order():
			var entry: LocationCatalog.Entry = _catalog.get_entry(id)
			if entry != null:
				declared[entry.scene] = true
	var found: Array[String] = []
	_scan_scene_files("res://scenes/locations", declared, found)
	found.sort()
	if found.is_empty():
		return "未声明的场景文件：无。 " + TAG_NOTE
	return "未在 locations.json 声明的场景文件 %d 个（只列路径，不判断用途）：\n%s\n%s" % [
		found.size(), "\n".join(found), TAG_NOTE,
	]


func _scan_scene_files(folder: String, declared: Dictionary, found: Array[String]) -> void:
	var dir := DirAccess.open(folder)
	if dir == null:
		return
	for sub in dir.get_directories():
		_scan_scene_files(folder.path_join(sub), declared, found)
	for file_name in dir.get_files():
		if file_name.ends_with(".tscn"):
			var path := folder.path_join(file_name)
			if not declared.has(path):
				found.append(path)


func _refresh_current() -> void:
	var host := _host()
	var player := _player()
	if host == null or player == null:
		_current.text = "当前位置：（找不到 LocationHost / Player）"
		return
	var location: LocationRoot = host.call("get_current")
	var spawn: StringName = host.call("get_current_spawn")
	_current.text = "当前位置：%s（出生点 %s）%s" % [
		String(location.location_id) if location != null else "（未加载）",
		String(spawn),
		"" if location == null else "  ·  %s" % location.scene_file_path,
	]


func _host() -> Node:
	var scene := get_tree().current_scene if get_tree() != null else null
	return scene.get_node_or_null(^"LocationHost") if scene != null else null


func _player() -> Node:
	var scene := get_tree().current_scene if get_tree() != null else null
	return scene.get_node_or_null(^"Player") if scene != null else null


func _on_item_selected(index: int) -> void:
	_disarm()
	_selected = StringName(_list.get_item_text(index))
	_spawn_pick.clear()
	_spawn_pick.add_item("— 先选一个出生点 —")
	_spawn_pick.set_item_metadata(0, "")
	if _catalog == null:
		return
	var entry: LocationCatalog.Entry = _catalog.get_entry(_selected)
	if entry == null:
		_detail.text = "目录里没有「%s」。" % String(_selected)
		return
	_detail.text = "\n".join([
		"地点 ID: %s" % String(entry.location_id),
		"场景: %s" % entry.scene,
		"声明出生点: %s" % String(entry.spawn),
		"到达目标文本键: %s" % (entry.objective if not entry.objective.is_empty() else "（无）"),
		"起始地点: %s" % ("是" if entry.is_start else "否"),
	])
	# The scene is opened off-tree once, on demand, to read the spawn markers it
	# really has - the catalog's declared default often is not one of them, and
	# guessing a marker by name is exactly the kind of fiction this tool refuses.
	var ids := _probe_spawns(entry.scene)
	if ids.is_empty():
		_status.text = "打不开「%s」，选不了出生点。" % entry.scene
		return
	var declared_valid := false
	for id: StringName in ids:
		_spawn_pick.add_item(String(id))
		_spawn_pick.set_item_metadata(_spawn_pick.item_count - 1, String(id))
		if id == entry.spawn:
			_spawn_pick.select(_spawn_pick.item_count - 1)
			declared_valid = true
	if not declared_valid:
		_spawn_pick.select(0)
		_status.text = (
			"「%s」的声明出生点「%s」在场景里不存在；已列出真实的 %d 个出生点，请明选一个再传送。"
			% [String(_selected), String(entry.spawn), ids.size()]
		)
	else:
		_status.text = "已选「%s」。点「传送」开始两步确认。" % String(_selected)


## Opens the location scene off-tree, reads its spawn markers and throws the
## instance away: nothing enters the game, nothing is saved.
func _probe_spawns(scene_path: String) -> Array[StringName]:
	var empty: Array[StringName] = []
	if scene_path.is_empty() or not ResourceLoader.exists(scene_path):
		return empty
	var packed := load(scene_path) as PackedScene
	if packed == null:
		return empty
	var instance := packed.instantiate()
	var location := instance as LocationRoot
	var ids: Array[StringName] = location.get_spawn_ids() if location != null else []
	instance.free()
	return ids


func _on_go_pressed() -> void:
	if _selected == &"" or _catalog == null:
		_status.text = "先在列表里选一个地点。"
		return
	var spawn_id := StringName(String(_spawn_pick.get_item_metadata(_spawn_pick.selected)))
	if String(spawn_id).is_empty():
		_status.text = "还没有出生点：请在「出生点」里明选一个（不替你猜）。"
		return
	if not _armed:
		_armed = true
		_go.text = "确认：传送到 %s" % String(_selected)
		_status.text = "再点一次确认传送。不写存档、不播到达对白；取消就换一个地点。"
		return
	var entry: LocationCatalog.Entry = _catalog.get_entry(_selected)
	if entry == null:
		_disarm()
		_status.text = "目录里没有「%s」，取消。" % String(_selected)
		return
	_attempt(entry.scene, spawn_id, entry.location_id)


## One teleport. Returns whether the jump happened; the status line always says
## what happened, including the host's refusal - never a silent failure.
func _attempt(scene_path: String, spawn_id: StringName, location_id: StringName) -> bool:
	var host := _host()
	var player := _player()
	if host == null or player == null:
		_disarm()
		_status.text = "传送失败：找不到 LocationHost 或 Player。"
		return false
	if not ResourceLoader.exists(scene_path):
		_disarm()
		_status.text = "传送失败：场景文件不存在（%s），留在原地。" % scene_path
		return false
	# The state a jump departs from: recorded only once the jump succeeds, so the
	# return button never points at a place the player is already standing in.
	# The scene is the one being left, not the one being entered.
	var here: LocationRoot = host.call("get_current")
	var before := {
		"location_id": here.location_id if here != null else &"",
		"scene": String(here.scene_file_path) if here != null else "",
		"spawn": String(host.call("get_current_spawn")),
		"transform": (player as Node3D).global_transform,
	}
	var ok: bool = host.call("load_location", scene_path, spawn_id, player, location_id)
	_disarm()
	if not ok:
		_status.text = (
			"传送被拒绝：目标场景没有可用的出生点，或场景/地点对不上（引擎日志有具体原因）。"
			+ "已留在原地，什么都没改。"
		)
		return false
	var state := get_tree().root.get_node_or_null(^"GameState") if get_tree() != null else null
	if state != null and state.has_method("set_flag_quiet"):
		# Quiet: the CURRENT_LOCATION flag describes where the player is, it is not
		# a reason to write the save file.
		state.call("set_flag_quiet", StoryFlags.CURRENT_LOCATION, location_id)
	_departure = before
	_back.disabled = false
	_status.text = (
		"已传送到 %s（未写存档、未播到达对白、未跑到达目标）。点「回到传送前」可原路返回。"
		% String(location_id)
	)
	_refresh_current()
	return true


## One click back: the stored departure becomes the new departure, so the two
## rooms shuttle until the player stops it.
func _on_back_pressed() -> void:
	if _departure.is_empty():
		_status.text = "还没有可返回的传送记录。"
		return
	var back: Dictionary = _departure
	if _attempt(String(back["scene"]), StringName(String(back["spawn"])), StringName(String(back["location_id"]))):
		_status.text = "已回到 %s（同样是直接切换，不写存档）。" % String(back["location_id"])


func _current_location_id(host: Node) -> StringName:
	var location: LocationRoot = host.call("get_current")
	return location.location_id if location != null else &""


func _disarm() -> void:
	_armed = false
	if _go != null:
		_go.text = "传送（两步确认）"


func _build_ui() -> void:
	_panel = PanelContainer.new()
	_panel.name = "NavigatorBox"
	_panel.position = Vector2(12, 150)
	_panel.custom_minimum_size = Vector2(520, 470)
	_panel.mouse_filter = Control.MOUSE_FILTER_STOP
	add_child(_panel)
	var column := VBoxContainer.new()
	_panel.add_child(column)

	var header := HBoxContainer.new()
	column.add_child(header)
	var title := Label.new()
	title.text = "场景导航与调试传送（data/story/locations.json）"
	title.add_theme_color_override(&"font_color", Palette.DEBUG_TITLE)
	title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	header.add_child(title)
	var close := Button.new()
	close.text = "关闭"
	close.pressed.connect(func() -> void: set_shown(false))
	header.add_child(close)

	_current = Label.new()
	_current.name = "Current"
	_current.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_current.add_theme_font_size_override(&"font_size", 13)
	column.add_child(_current)

	var split := HBoxContainer.new()
	split.size_flags_vertical = Control.SIZE_EXPAND_FILL
	column.add_child(split)

	_list = ItemList.new()
	_list.name = "LocationList"
	_list.custom_minimum_size = Vector2(150, 0)
	_list.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_list.item_selected.connect(_on_item_selected)
	split.add_child(_list)

	_detail = Label.new()
	_detail.name = "Detail"
	_detail.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_detail.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_detail.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_detail.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_detail.add_theme_font_size_override(&"font_size", 13)
	split.add_child(_detail)

	var spawn_row := HBoxContainer.new()
	column.add_child(spawn_row)
	var spawn_label := Label.new()
	spawn_label.text = "出生点（场景实测）:"
	spawn_row.add_child(spawn_label)
	_spawn_pick = OptionButton.new()
	_spawn_pick.name = "SpawnPick"
	_spawn_pick.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	spawn_row.add_child(_spawn_pick)

	var actions := HBoxContainer.new()
	column.add_child(actions)
	_go = Button.new()
	_go.name = "GoButton"
	_go.text = "传送（两步确认）"
	_go.pressed.connect(_on_go_pressed)
	actions.add_child(_go)
	_back = Button.new()
	_back.name = "BackButton"
	_back.text = "回到传送前"
	_back.disabled = true
	_back.pressed.connect(_on_back_pressed)
	actions.add_child(_back)

	_undeclared = Label.new()
	_undeclared.name = "Undeclared"
	_undeclared.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_undeclared.add_theme_font_size_override(&"font_size", 12)
	column.add_child(_undeclared)

	_status = Label.new()
	_status.name = "Status"
	_status.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_status.add_theme_font_size_override(&"font_size", 12)
	column.add_child(_status)
