extends CanvasLayer

const DebugGroups := preload("res://scripts/debug/debug_evidence.gd")
## The world inspector (Phase E): an on-demand scan of the live scene into a
## searchable list, a detail pane that names every identifier in its own labelled
## line - node name, node path, script resource, business id, localization key,
## resolved display text - so nothing is ever conflated with anything else, and an
## optional overlay of world labels that pins each interactable's id to its screen
## position. The scan runs only when asked (open, refresh, search), the labels draw
## from one cached list on a slow timer, and nothing here walks the tree per frame.

const ENTRY_HINT := "点选左侧列表查看该节点的分字段详情；搜索按名称、路径或 ID 过滤。"

var _panel: PanelContainer
var _search: LineEdit
var _list: ItemList
var _detail: Label
var _labels_button: CheckButton
var _status: Label
var _labels: WorldLabels
var _pick_button: CheckButton
var _entries: Array[Dictionary] = []
var _camera_path := NodePath("CameraRig/Camera3D")


class WorldLabels extends Control:
	## One cached list of interactables, redrawn on a timer: the label sits at the
	## thing's unprojected position, the id is the text, and the mouse passes
	## straight through to the game.

	var points: Array[Dictionary] = []
	var timer: Timer
	var camera_provider: Callable = Callable()

	func _ready() -> void:
		mouse_filter = Control.MOUSE_FILTER_IGNORE
		set_anchors_preset(Control.PRESET_FULL_RECT)
		timer = Timer.new()
		timer.name = "LabelTimer"
		timer.wait_time = 0.5
		add_child(timer)
		timer.timeout.connect(queue_redraw)

	func set_active(active: bool) -> void:
		visible = active
		if active:
			timer.start()
			queue_redraw()
		else:
			timer.stop()

	func _draw() -> void:
		if points.is_empty():
			return
		var camera: Camera3D = camera_provider.call() if camera_provider.is_valid() else null
		if camera == null:
			return
		var font := get_theme_default_font()
		var size := 13
		for point: Dictionary in points:
			var target: Vector3 = point["position"]
			if camera.is_position_behind(target):
				continue
			var screen := camera.unproject_position(target)
			if screen.x < -40.0 or screen.y < -40.0:
				continue
			var text := String(point["text"])
			var base := screen + Vector2(0.0, -6.0)
			draw_string_outline(
				font, base, text, HORIZONTAL_ALIGNMENT_LEFT, -1, size, 2, Color(0, 0, 0, 0.85)
			)
			draw_string(
				font, base, text, HORIZONTAL_ALIGNMENT_LEFT, -1, size, Color(1.0, 0.9, 0.55, 0.95)
			)


func _ready() -> void:
	name = "DebugInspector"
	add_to_group(DebugGroups.TOOL_GROUP)
	layer = 45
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
		rescan()
	else:
		_labels.set_active(false)
		if _labels_button != null:
			_labels_button.button_pressed = false
		if _pick_button != null:
			_pick_button.button_pressed = false


## Pick mode (「点选场景对象」): a left click on the world selects the interactable under the
## pointer in this list instead of reaching the game. The pick is the interaction
## controller's own read-only query (`get_target_at_screen_position`), so the highlight
## state stays owned by the controller. Clicks on this window are never picks.
func _input(event: InputEvent) -> void:
	if not visible or _pick_button == null or not _pick_button.button_pressed:
		return
	var click := event as InputEventMouseButton
	if click == null or not click.pressed or click.button_index != MOUSE_BUTTON_LEFT:
		return
	if _click_is_on_debug_ui(click.position):
		return
	get_viewport().set_input_as_handled()
	var controller := _interaction_controller()
	var target: Variant = null
	if controller != null and controller.has_method("get_target_at_screen_position"):
		target = controller.call("get_target_at_screen_position", click.position, false)
	if not target is Interactable:
		_status.text = "这里没有可检视的交互物。点击已被检视吞掉，没有推进游戏。"
		return
	_select_node(target as Node)


## A click on any visible debug control (this window, the panel, the glossary, the
## navigator, the strips) belongs to that control, never to the world.
func _click_is_on_debug_ui(point: Vector2) -> bool:
	var tree := get_tree()
	if tree == null:
		return false
	for group_name in [DebugGroups.TOOL_GROUP, DebugGroups.HUD_GROUP]:
		for layer: Node in tree.get_nodes_in_group(group_name):
			for child in layer.get_children():
				var control := child as Control
				if (
					control != null
					and control.visible
					and control.mouse_filter != Control.MOUSE_FILTER_IGNORE
					and control.get_global_rect().has_point(point)
				):
					return true
	return false


func _interaction_controller() -> Node:
	var scene := get_tree().current_scene if get_tree() != null else null
	return scene.get_node_or_null(^"Player/InteractionController") if scene != null else null


## Selects `node`'s row. A row hidden by the search filter is revealed by clearing the
## filter; a node the last scan never saw asks for a rescan rather than guessing a row.
func _select_node(node: Node) -> void:
	if _entry_index_of(node) < 0:
		rescan()
	var entry_index := _entry_index_of(node)
	if entry_index < 0:
		_status.text = "这个对象不在当前扫描结果里（可能已经离开场景）。"
		return
	if not _select_row_for_entry(entry_index):
		_search.text = ""
		_fill_list("")
		if not _select_row_for_entry(entry_index):
			_status.text = "列表里找不到这个对象。"
			return
	_on_item_selected(_list.get_selected_items()[0])


func _entry_index_of(node: Node) -> int:
	for index in _entries.size():
		if _entries[index]["node"] == node:
			return index
	return -1


func _select_row_for_entry(entry_index: int) -> bool:
	for row in _list.item_count:
		if int(_list.get_item_metadata(row)) == entry_index:
			_list.select(row)
			_list.ensure_current_is_visible()
			return true
	return false


## Walks the current scene once and fills the list. Called on open and on refresh -
## never on a timer, never per frame.
func rescan() -> void:
	var scene := get_tree().current_scene if get_tree() != null else null
	_entries.clear()
	if scene != null:
		_collect(scene, _entries)
	_status.text = "%d 个节点（按需扫描）" % _entries.size()
	_fill_list(_search.text)
	_refresh_labels()


func _collect(node: Node, into: Array[Dictionary]) -> void:
	into.append({
		"node": node,
		"label": "%s  ·  %s" % [String(node.name), str(node.get_path())],
	})
	for child in node.get_children():
		_collect(child, into)


func _fill_list(filter: String) -> void:
	var needle := filter.strip_edges().to_lower()
	_list.clear()
	for entry_index in _entries.size():
		var entry := _entries[entry_index]
		var node := entry["node"] as Node
		if not is_instance_valid(node):
			continue
		if not needle.is_empty() and not _matches(node, needle):
			continue
		var index := _list.add_item(String(entry["label"]))
		_list.set_item_metadata(index, entry_index)


func _matches(node: Node, needle: String) -> bool:
	var haystacks: Array[String] = [String(node.name), str(node.get_path())]
	var script := node.get_script() as Script
	if script != null:
		haystacks.append(String(script.resource_path))
	if node is Interactable:
		var item := node as Interactable
		haystacks.append(String(item.interact_id))
		haystacks.append(item.prompt_key)
		haystacks.append(String(item.speaker_id))
		haystacks.append(String(item.inspection_id))
		haystacks.append(String(item.conversation_route))
	elif node is LocationRoot:
		haystacks.append(String((node as LocationRoot).location_id))
	for text: String in haystacks:
		if needle in text.to_lower():
			return true
	return false


func _on_item_selected(index: int) -> void:
	var entry_index := int(_list.get_item_metadata(index))
	if entry_index < 0 or entry_index >= _entries.size():
		_detail.text = ENTRY_HINT
		return
	var node := _entries[entry_index]["node"] as Node
	if not is_instance_valid(node):
		_detail.text = "该节点已被释放；点「重新扫描」。"
		return
	_detail.text = _detail_for(node)


## Every identifier on its own line with its own name: the node's own name, its path
## in the tree, the script resource that defines it, then - only where the node has
## them - the business id, the localization key and the text that key resolves to.
## Three different things that look alike are never written as one.
func _detail_for(node: Node) -> String:
	var lines: Array[String] = []
	lines.append("节点名（name）: %s" % String(node.name))
	lines.append("节点路径（Path）: %s" % str(node.get_path()))
	var script := node.get_script() as Script
	if script != null:
		lines.append("脚本资源（res://）: %s" % String(script.resource_path))
	else:
		lines.append("脚本资源: （无）")
	if node is Node3D:
		var body := node as Node3D
		lines.append(
			"位置: (%.2f, %.2f, %.2f)"
				% [body.global_position.x, body.global_position.y, body.global_position.z]
		)
	if node is Interactable:
		var item := node as Interactable
		lines.append("interact_id（业务 ID）: %s" % String(item.interact_id))
		lines.append("prompt_key（本地化键）: %s" % (item.prompt_key if not item.prompt_key.is_empty() else "（未设置）"))
		lines.append("prompt_text（原文默认值）: %s" % item.prompt_text)
		lines.append("prompt 显示文本（按当前语言解析）: %s" % _resolved_prompt(item))
		lines.append("speaker_id（说话人 ID）: %s" % String(item.speaker_id))
		lines.append("inspection_id（检视条目 ID）: %s" % String(item.inspection_id))
		lines.append("conversation_route（对话路由 ID）: %s" % String(item.conversation_route))
		lines.append_array(_prompt_provenance(item))
	elif node is LocationRoot:
		lines.append("location_id（地点 ID）: %s" % String((node as LocationRoot).location_id))
	if node is Timer:
		var timer := node as Timer
		lines.append("Timer: wait=%.2fs autostart=%s" % [timer.wait_time, str(timer.autostart)])
	return "\n".join(lines)




## The prompt's source is not always the locale table: an interaction can prefer
## a runtime override, then an inspection record, then its localization key, and
## finally its literal prompt_text. The winner below mirrors
## DialogueController.get_interact_prompt() step for step - a key that does not
## resolve falls through exactly as the game falls through - so the detail names
## what the player is actually reading instead of telling the author to edit a
## key no screen ever looks at.
func _prompt_provenance(item: Interactable) -> Array[String]:
	var lines: Array[String] = []
	var problems: Array[String] = []
	var current := L10n.current
	var other := L10n.other_locale()
	var override_key := String(item.get_prompt_override())
	var prompt_key := String(item.prompt_key)
	var inspection_id := String(item.inspection_id)

	var source := "prompt_text（固定字面量，不来自术语表）"
	var source_key := ""
	if not override_key.is_empty() and L10n.has_key(override_key, current):
		source = "get_prompt_override() → L10n"
		source_key = override_key
	elif not inspection_id.is_empty() and not _inspection_prompt(inspection_id).is_empty():
		source = "InspectionLibrary.prompt（检视条目文本；后备 prompt_key → prompt_text）"
	elif not prompt_key.is_empty() and L10n.has_key(prompt_key, current):
		source = "prompt_key → L10n"
		source_key = prompt_key
	lines.append("提示来源（source）: %s" % source)
	if not source_key.is_empty():
		lines.append("实际读取的本地化键: %s" % source_key)
		lines.append(
			"该键可用语言: %s=%s · %s=%s"
				% [
					current,
					"有" if L10n.has_key(source_key, current) else "缺",
					other,
					"有" if L10n.has_key(source_key, other) else "缺",
				]
		)
		if not L10n.has_key(source_key, other):
			problems.append("%s 中找不到键「%s」；切到该语言会落到后备。" % [other, source_key])
	# Diagnostics for keys that exist but do not resolve in the current language:
	# they are the ones that silently fall through at runtime.
	if not override_key.is_empty() and source_key != override_key:
		if not L10n.has_key(override_key, current):
			problems.append("%s 中找不到覆盖键「%s」，运行时会落到后备。" % [current, override_key])
	if not prompt_key.is_empty() and source_key != prompt_key:
		if not L10n.has_key(prompt_key, current):
			problems.append("%s 中找不到提示键「%s」。" % [current, prompt_key])
	if source.begins_with("prompt_text"):
		problems.append("提示文本是固定字面量；切换语言不会自动翻译它。")
	if String(item.interact_id).is_empty():
		problems.append("缺少 interact_id；问题报告只能依赖可能变化的节点名。")
	lines.append(
		"提示诊断（problems）: %s"
			% ("；".join(problems) if not problems.is_empty() else "未发现来源或本地化问题")
	)
	return lines


## The inspection record's own prompt, read through the live DialogueController -
## the same library the game consults, so a record without text really does fall
## through to prompt_key instead of being claimed as the source.
func _inspection_prompt(inspection_id: String) -> String:
	var scene := get_tree().current_scene if get_tree() != null else null
	if scene == null:
		return ""
	var dialogue := scene.get_node_or_null(^"DialogueController")
	if dialogue == null or not dialogue.has_method("get_inspection_library"):
		return ""
	var library: Variant = dialogue.call("get_inspection_library")
	if library == null or not library.has_method("get_inspection"):
		return ""
	var record: Variant = library.call("get_inspection", StringName(inspection_id))
	if record == null:
		return ""
	var prompt_value: Variant = record.get("prompt")
	return String(prompt_value) if prompt_value is String else ""


func _resolved_prompt(item: Interactable) -> String:
	var scene := get_tree().current_scene if get_tree() != null else null
	if scene != null:
		var dialogue := scene.get_node_or_null(^"DialogueController")
		if dialogue != null and dialogue.has_method("get_interact_prompt"):
			var resolved: Variant = dialogue.call("get_interact_prompt", item)
			if resolved is String and not String(resolved).is_empty():
				return resolved
	if item.prompt_key.is_empty():
		return item.prompt_text
	return L10n.t(item.prompt_key) if L10n.has_key(item.prompt_key) else item.prompt_text


## The label overlay: rebuilt from the same scan, drawn from one cached list, and
## only ever while the switch is on.
func _refresh_labels() -> void:
	_labels.points.clear()
	if _labels_button == null or not _labels_button.button_pressed:
		_labels.set_active(false)
		return
	var scene := get_tree().current_scene if get_tree() != null else null
	if scene != null:
		_collect_labels(scene)
	_labels.set_active(true)
	_labels.queue_redraw()


func _collect_labels(node: Node) -> void:
	if node is Interactable:
		var item := node as Interactable
		var text := String(item.interact_id)
		if text.is_empty():
			text = String(node.name)
		var position := Vector3.ZERO
		if node is Node3D:
			position = (node as Node3D).global_position + Vector3(0.0, 1.4, 0.0)
		_labels.points.append({"text": text, "position": position})
	for child in node.get_children():
		_collect_labels(child)


func _camera() -> Camera3D:
	var scene := get_tree().current_scene if get_tree() != null else null
	if scene == null:
		return null
	return scene.get_node_or_null(_camera_path) as Camera3D


func _build_ui() -> void:
	_panel = PanelContainer.new()
	_panel.name = "InspectorBox"
	_panel.position = Vector2(12, 150)
	_panel.custom_minimum_size = Vector2(470, 540)
	_panel.mouse_filter = Control.MOUSE_FILTER_STOP
	add_child(_panel)
	var column := VBoxContainer.new()
	_panel.add_child(column)

	var title := Label.new()
	title.text = "世界检视（按需扫描，不逐帧遍历）"
	title.add_theme_color_override(&"font_color", Palette.DEBUG_TITLE)
	column.add_child(title)

	var row := HBoxContainer.new()
	column.add_child(row)
	var refresh := Button.new()
	refresh.text = "重新扫描"
	refresh.pressed.connect(rescan)
	row.add_child(refresh)
	_labels_button = CheckButton.new()
	_labels_button.name = "LabelsSwitch"
	_labels_button.text = "世界标签"
	_labels_button.toggled.connect(func(on: bool) -> void: _refresh_labels())
	row.add_child(_labels_button)
	var close := Button.new()
	close.text = "关闭"
	close.pressed.connect(func() -> void: set_shown(false))
	row.add_child(close)

	_pick_button = CheckButton.new()
	_pick_button.name = "PickSwitch"
	_pick_button.text = "点选场景对象（左键选中，不推进游戏）"
	column.add_child(_pick_button)

	_search = LineEdit.new()
	_search.name = "Search"
	_search.placeholder_text = "搜索：节点名 / 路径 / interact_id / prompt_key …"
	_search.text_changed.connect(_fill_list)
	column.add_child(_search)

	_list = ItemList.new()
	_list.name = "NodeList"
	_list.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_list.custom_minimum_size = Vector2(0, 200)
	_list.item_selected.connect(_on_item_selected)
	column.add_child(_list)

	column.add_child(HSeparator.new())

	_detail = Label.new()
	_detail.name = "Detail"
	_detail.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_detail.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_detail.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_detail.add_theme_font_size_override(&"font_size", 13)
	_detail.text = ENTRY_HINT
	column.add_child(_detail)

	_status = Label.new()
	_status.name = "Status"
	_status.add_theme_font_size_override(&"font_size", 12)
	column.add_child(_status)

	_labels = WorldLabels.new()
	_labels.name = "WorldLabels"
	_labels.camera_provider = _camera
	add_child(_labels)
