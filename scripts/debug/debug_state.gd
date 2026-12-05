extends CanvasLayer
## The story-state inspector (debug gap fill): a read-only, on-demand window onto
## the facts a scene walk cannot show - every GameState flag with its value, the
## current objective, the check records a flag is holding, the knowledge entries
## NarrativeState has recorded, and the dialogue cursor while a conversation runs.
## Nothing here writes: it reads `get_snapshot()` and `get_entries()` when opened,
## when refreshed, or when the search box filters - never on a timer, never per
## frame. Dict-valued flags are named as check records rather than dumped as raw
## dictionaries, because a rolled result is a different fact from a story flag.

const LAYER := 48
const HINT := "只读快照：旗标、目标、检定记录、知识条目与对白游标。点「刷新」重新读取。"

var _panel: PanelContainer
var _search: LineEdit
var _list: ItemList
var _detail: Label
var _status: Label
var _entries: Array[Dictionary] = []


func _ready() -> void:
	name = "DebugState"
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


## Reads the autoloads once and fills the list. Called on open and on refresh only.
func refresh() -> void:
	_entries.clear()
	var game_state := get_node_or_null(^"/root/GameState")
	var narrative := get_node_or_null(^"/root/NarrativeState")
	if game_state == null or narrative == null:
		_status.text = "GameState / NarrativeState 不可用，无法读取状态。"
		_fill_list(_search.text)
		return
	_collect_cursor()
	_collect_state(game_state, narrative)
	_status.text = "%d 条状态（只读快照，按需读取）" % _entries.size()
	_fill_list(_search.text)
	if _list.item_count > 0:
		_list.select(0)
		_on_item_selected(0)
	else:
		_detail.text = HINT


func _collect_cursor() -> void:
	var scene := get_tree().current_scene if get_tree() != null else null
	if scene == null:
		return
	var controller := scene.get_node_or_null(^"DialogueController")
	if controller == null:
		return
	var runtime: Variant = controller.call("get_runtime")
	if runtime == null or not bool(runtime.call("is_active")):
		return
	var conversation := String(runtime.call("get_active_conversation_id"))
	var node_id := String(runtime.call("get_current_node_id"))
	if conversation.is_empty() or node_id.is_empty():
		return
	_entries.append({
		"kind": "cursor",
		"label": "对白游标 · %s / %s" % [conversation, node_id],
		"fields": [
			"会话（conversation）: %s" % conversation,
			"节点（node）: %s" % node_id,
			"等待选项: %s" % ("是" if bool(runtime.call("is_awaiting_choice")) else "否"),
		],
	})


func _collect_state(game_state: Node, narrative: Node) -> void:
	var snapshot: Dictionary = game_state.call("get_snapshot")
	var objective_key: StringName = StoryFlags.OBJECTIVE_KEY
	var objective: Variant = snapshot.get(objective_key, null)
	_entries.append({
		"kind": "objective",
		"label": (
			"目标 · %s" % _format_value(objective)
			if objective != null
			else "目标 · （未设置）"
		),
		"fields": [
			"名称（flag）: %s" % String(objective_key),
			"值（value）: %s" % ("（未设置）" if objective == null else _format_value(objective)),
			"说明: 当前任务目标的键（StoryFlags.OBJECTIVE_KEY）",
		],
	})
	var flag_names: Array = snapshot.keys()
	flag_names.sort()
	for flag_variant: Variant in flag_names:
		var flag := String(flag_variant)
		var value: Variant = snapshot[flag_variant]
		if flag_variant == objective_key:
			continue
		if value is Dictionary:
			_entries.append({
				"kind": "check",
				"label": "检定 · %s → %s" % [flag, _check_verdict(value as Dictionary)],
				"fields": _check_fields(flag, value as Dictionary),
			})
		else:
			_entries.append({
				"kind": "flag",
				"label": "旗标 · %s = %s" % [flag, _format_value(value)],
				"fields": [
					"名称（flag）: %s" % flag,
					"值（value）: %s" % _format_value(value),
					"类型（type）: %s" % type_string(typeof(value)),
					"来源: GameState 旗标（只读）",
				],
			})
	var entries: Variant = narrative.call("get_entries")
	if entries is Array:
		for entry_variant: Variant in entries:
			var entry := entry_variant as NarrativeEntry
			if entry == null:
				continue
			_entries.append({
				"kind": "knowledge",
				"label": "知识 · %s · %s" % [
					String(entry.entry_id),
					NarrativeEntry.badge_key_for(entry.source),
				],
				"fields": [
					"条目 ID（entry_id）: %s" % String(entry.entry_id),
					"来源（source）: %s（%d）" % [
						NarrativeEntry.badge_key_for(entry.source), int(entry.source)
					],
					"说话人（speaker_id）: %s" % String(entry.speaker_id),
					"文本（text）: %s" % entry.text,
				],
			})


## A check record's plain verdict: the flag holds the whole roll, but the question
## an author asks at a stuck beat is always "did it pass".
func _check_verdict(record: Dictionary) -> String:
	if not record.has("success"):
		return "（无成败字段）"
	return "成功" if bool(record.get("success", false)) else "失败"


func _check_fields(flag: String, record: Dictionary) -> Array[String]:
	var fields: Array[String] = [
		"名称（flag）: %s" % flag,
		"类型（type）: 检定记录（Dictionary）",
		"成败（success）: %s" % _check_verdict(record),
	]
	var keys := record.keys()
	keys.sort()
	for key_variant: Variant in keys:
		fields.append("%s: %s" % [String(key_variant), _format_value(record[key_variant])])
	return fields


func _format_value(value: Variant) -> String:
	match typeof(value):
		TYPE_NIL:
			return "（null）"
		TYPE_BOOL:
			return "true" if value else "false"
		TYPE_STRING, TYPE_STRING_NAME:
			return String(value)
		TYPE_DICTIONARY, TYPE_ARRAY:
			var text := str(value)
			return text if text.length() <= 80 else text.left(77) + "…"
		_:
			return str(value)


func _fill_list(filter: String) -> void:
	var needle := filter.strip_edges().to_lower()
	_list.clear()
	for entry_index in _entries.size():
		var label := String(_entries[entry_index]["label"])
		if not needle.is_empty() and needle not in label.to_lower():
			continue
		var index := _list.add_item(label)
		_list.set_item_metadata(index, entry_index)


func _on_item_selected(index: int) -> void:
	var entry_index := int(_list.get_item_metadata(index))
	if entry_index < 0 or entry_index >= _entries.size():
		_detail.text = HINT
		return
	var fields: Array = _entries[entry_index]["fields"]
	var lines: Array[String] = []
	for field: Variant in fields:
		lines.append(String(field))
	_detail.text = "\n".join(lines)


func _on_search_changed(new_text: String) -> void:
	_fill_list(new_text)


func _build_ui() -> void:
	_panel = PanelContainer.new()
	_panel.name = "StatePanel"
	_panel.position = Vector2(496, 150)
	_panel.custom_minimum_size = Vector2(470, 540)
	_panel.mouse_filter = Control.MOUSE_FILTER_STOP
	add_child(_panel)
	var column := VBoxContainer.new()
	_panel.add_child(column)
	var title := Label.new()
	title.text = "故事状态检视（只读，按需读取）"
	title.add_theme_color_override(&"font_color", Palette.DEBUG_TITLE)
	column.add_child(title)
	var row := HBoxContainer.new()
	column.add_child(row)
	_search = LineEdit.new()
	_search.name = "StateSearch"
	_search.placeholder_text = "按名称过滤旗标 / 检定 / 条目"
	_search.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_search.text_changed.connect(_on_search_changed)
	row.add_child(_search)
	var refresh := Button.new()
	refresh.name = "RefreshState"
	refresh.text = "刷新"
	refresh.pressed.connect(refresh_state_pressed)
	row.add_child(refresh)
	_list = ItemList.new()
	_list.name = "StateList"
	_list.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_list.custom_minimum_size = Vector2(0.0, 240.0)
	_list.item_selected.connect(_on_item_selected)
	column.add_child(_list)
	_detail = Label.new()
	_detail.name = "StateDetail"
	_detail.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_detail.custom_minimum_size = Vector2(0.0, 120.0)
	_detail.text = HINT
	column.add_child(_detail)
	_status = Label.new()
	_status.name = "StateStatus"
	_status.add_theme_color_override(&"font_color", Color(0.7, 0.7, 0.75))
	column.add_child(_status)


func refresh_state_pressed() -> void:
	refresh()
