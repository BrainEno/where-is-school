extends "res://scripts/debug/pages/debug_page_base.gd"
## The Scene Navigator: walk the game's rooms and jump to one.
##
## The list is `SceneCatalog`'s - built from `locations.json`, each location scene's own exit
## nodes and the dialogue graphs, not from a directory scan - so it shows what the game can
## actually reach, including the rooms no door reaches yet. Each row says how the player gets
## there (`normal`, `gated`, `unreachable`, `start`) and which flag a gated door needs, which is
## the question a developer asks when a room will not open.
##
## **Jumping** goes through `DebugTeleport`, which uses the game's own transition. This page
## only decides *which* room: the guards (a running beat, a conversation, a bad scene) are the
## teleport's, and its refusal is shown verbatim rather than swallowed - a jump that silently
## did nothing is worse than one that explains itself.
##
## The catalog is built on first entry, not at install: parsing eight chapter graphs is work
## nobody should pay for unless they open this page.

const SceneCatalog := preload("res://scripts/debug/scene_catalog.gd")

var _filter: LineEdit
var _list: VBoxContainer
var _summary: Label
var _catalog: RefCounted = null
var _only_problems := false
var _rooms: Array = []


func _build() -> void:
	set_header("场景导航")
	var row := row()
	_filter = field("筛选：房间 id / 地名 / 目标")
	_filter.name = "Filter"
	_filter.text_changed.connect(func(_text: String) -> void: _fill_list())
	row.add_child(_filter)
	var problems := CheckBox.new()
	problems.text = "只看进不去的"
	problems.add_theme_color_override(&"font_color", Palette.MUTED)
	problems.toggled.connect(func(on: bool) -> void:
		_only_problems = on
		_fill_list())
	row.add_child(problems)
	row.add_child(button("返回原位", func() -> void: _return()))
	body().add_child(row)
	_summary = label("", MenuStyle.SMALL_SIZE, Palette.MUTED)
	body().add_child(_summary)
	_list = VBoxContainer.new()
	_list.name = "Rooms"
	_list.add_theme_constant_override(&"separation", 2)
	body().add_child(_list)


func page_entered() -> void:
	if _catalog == null:
		_catalog = mode.call("scene_catalog")
	refresh()


func refresh() -> void:
	if _catalog == null:
		return
	_rooms = _catalog.call("rows")
	var total := _rooms.size()
	var unreachable := (_catalog.call("unreachable_ids") as Array).size()
	var gated := (_catalog.call("gated_ids") as Array).size()
	_summary.text = "%d 个房间 · %d 个没有门能到 · %d 个要旗标才能进" % [total, unreachable, gated]
	set_footer("跳转会改 CURRENT_LOCATION（报告里写明），不会写存档。")
	_fill_list()


func _fill_list() -> void:
	for child: Node in _list.get_children():
		child.queue_free()
	var needle := _filter.text.strip_edges().to_lower()
	var shown := 0
	for room: Dictionary in _rooms:
		if _only_problems and String(room.get("reachability", "")) in ["normal", "start"]:
			continue
		if not needle.is_empty() and not _matches(room, needle):
			continue
		_list.add_child(_room_row(room))
		shown += 1
	if shown == 0:
		_list.add_child(label("（没有匹配的房间）", MenuStyle.SMALL_SIZE, Palette.MUTED))


func _matches(room: Dictionary, needle: String) -> bool:
	for key in ["id", "name", "scene", "arrival_flag"]:
		if needle in String(room.get(key, "")).to_lower():
			return true
	return false


func _room_row(room: Dictionary) -> Control:
	var row_box := HBoxContainer.new()
	var id := String(room.get("id", ""))
	var where := label(id, MenuStyle.SMALL_SIZE, Palette.PAPER)
	where.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row_box.add_child(where)
	var reason := _reach_text(room)
	row_box.add_child(label(reason.text, MenuStyle.SMALL_SIZE, reason.color))
	var here: bool = bool(mode.call("is_current_location", id)) if mode != null else false
	var go := button("在这里" if here else "前往", func() -> void: _go(id))
	go.disabled = here
	row_box.add_child(go)
	return row_box


func _reach_text(room: Dictionary) -> Dictionary:
	match String(room.get("reachability", "")):
		"start":
			return {"text": "起点", "color": Palette.LOOK_GREEN}
		"gated":
			var flag := String(room.get("arrival_flag", ""))
			return {"text": "需要 " + flag if not flag.is_empty() else "需要旗标",
				"color": Palette.WARN}
		"unreachable":
			return {"text": "进不去", "color": Palette.WARN}
	return {"text": "", "color": Palette.MUTED}


func _go(id: String) -> void:
	if mode == null:
		return
	var result: Dictionary = mode.call("teleport_to", id)
	set_footer(String(result.get("note", "")))
	if bool(result.get("ok", false)):
		refresh()
	else:
		set_footer("没有跳转：%s" % String(result.get("note", "")))


func _return() -> void:
	if mode == null:
		return
	var result: Dictionary = mode.call("return_from_teleport")
	set_footer(String(result.get("note", "")))
	refresh()
