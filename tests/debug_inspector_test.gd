extends SceneTree
## Developer Debug Mode world inspector (Phase E): the scan runs only when the
## window opens or refresh is pressed, the list searches by name, path or any id,
## the detail pane names every identifier on its own line - node name, path, script
## resource, business id, localization key, resolved display text - so none of them
## are ever conflated, world labels exist only while their switch is on, and
## shutdown takes the window with the mode. Isolated data directory required.

const Harness := preload("res://tests/test_harness.gd")
const Main := preload("res://scenes/main/main.tscn")
const Entry := preload("res://scripts/ui/debug_entry.gd")
const StoryEntry := preload("res://scripts/ui/story_editor_entry.gd")

var _check := Harness.Checker.new()
var _world: Node
var _settings: Node
var _session: Node


func _initialize() -> void:
	Harness.arm_watchdog(self, 180.0, "debug_inspector_test.gd")
	call_deferred("_run")


func _run() -> void:
	if not _check.expect(
		OS.get_environment("XDG_DATA_HOME").is_absolute_path()
			and OS.get_user_data_dir().begins_with(OS.get_environment("XDG_DATA_HOME") + "/"),
		"Use an isolated test data directory"
	):
		Harness.finish(self, _check.failures, "")
		return
	Harness.ensure_state_autoloads(self)
	Harness.clear_session_state(self)
	_settings = Harness.ensure_autoload(self, "Settings", "res://scripts/autoload/settings_manager.gd")
	_session = Harness.ensure_autoload(self, "Session", "res://scripts/ui/game_session.gd")
	if not _check.expect(
		_settings != null and _session != null
			and bool(_session.call("is_processing_shortcut_input")),
		"The owner of the debug keys is not receiving shortcut input"
	):
		Harness.finish(self, _check.failures, "")
		return
	StoryEntry.window_forced = 1
	StoryEntry.debug_run = true
	await _boot_world()

	Harness.stage = "install the mode"
	_press(Entry.key_for(&"panel"))
	var installed := await Harness.wait_until(
		func() -> bool: return Entry.installed(root) != null, 4.0
	)
	if not _check.expect(installed, "F10 did not install the debug manager"):
		Harness.finish(self, _check.failures, "")
		return
	var manager := Entry.installed(root)
	var panel := manager.get_node_or_null(^"DebugPanel")
	if not _check.expect(panel != null, "The panel is missing"):
		Harness.finish(self, _check.failures, "")
		return
	_check.expect(
		_find_button(panel, "打开世界检视") != null and _find_button(panel, "打开术语表") != null,
		"The panel's world/glossary buttons are missing"
	)

	Harness.stage = "the window opens hidden and scans on demand"
	var inspector := manager.get_node_or_null(^"DebugInspector")
	if not _check.expect(inspector != null, "The inspector window is missing"):
		Harness.finish(self, _check.failures, "")
		return
	_check.expect(not bool(inspector.get("visible")), "The inspector opens with the mode")
	inspector.call("set_shown", true)
	await process_frame
	var list := _find_node(inspector, "NodeList") as ItemList
	var detail := _find_node(inspector, "Detail") as Label
	var status := _find_node(inspector, "Status") as Label
	if not _check.expect(
		list != null and detail != null and status != null,
		"The inspector's list, detail or status is missing"
	):
		Harness.finish(self, _check.failures, "")
		return
	_check.expect(list.item_count > 10, "The on-demand scan found almost nothing: %d" % list.item_count)
	_check.expect(status.text.contains("按需扫描"), "The scan does not say it was on demand")

	Harness.stage = "search filters by name and id"
	var player_entry := _find_interactable()
	if not _check.expect(player_entry != null, "No interactable exists in the loaded scene"):
		Harness.finish(self, _check.failures, "")
		return
	var search := _find_node(inspector, "Search") as LineEdit
	search.text = String(player_entry.name)
	search.text_changed.emit(search.text)
	await process_frame
	_check.expect(list.item_count >= 1, "Search found not even the node itself")
	var matched := false
	for index in list.item_count:
		if String(list.get_item_text(index)).contains(String(player_entry.name)):
			matched = true
	_check.expect(matched, "The searched node is not in the list")

	Harness.stage = "detail names every identifier on its own line"
	var detail_index := -1
	for index in list.item_count:
		if String(list.get_item_text(index)).contains(String(player_entry.name)):
			detail_index = index
			break
	if not _check.expect(detail_index >= 0, "The interactable did not survive the filter"):
		Harness.finish(self, _check.failures, "")
		return
	list.item_selected.emit(detail_index)
	await process_frame
	_check.expect(detail.text.contains("节点名（name）"), "The detail hides the node name")
	_check.expect(detail.text.contains("节点路径（Path）"), "The detail hides the node path")
	_check.expect(detail.text.contains("脚本资源"), "The detail hides the script resource")
	_check.expect(
		detail.text.contains("interact_id（业务 ID）"),
		"The detail hides the business id"
	)
	_check.expect(
		detail.text.contains("prompt_key（本地化键）"),
		"The detail hides the localization key"
	)
	_check.expect(
		detail.text.contains("prompt 显示文本（按当前语言解析）"),
		"The detail hides the resolved display text"
	)
	_check.expect(
		detail.text.count("interact_id（业务 ID）") == 1,
		"The business id appears more than once - fields are conflated"
	)
	_check.expect(
		detail.text.contains("提示来源（source）"),
		"The detail does not identify the real source of the displayed prompt"
	)
	_check.expect(
		detail.text.contains("提示诊断（problems）"),
		"The detail does not report prompt-key or interact-id problems"
	)
	_check.expect(
		detail.text.contains("场景资源（scene）"),
		"The detail hides the scene resource path"
	)
	_check.expect(
		detail.text.contains("旋转角度（deg）"),
		"The detail hides the node rotation"
	)
	_check.expect(
		detail.text.contains("碰撞状态（collision）"),
		"The detail hides the collision summary"
	)
	search.text = "zzzz_no_such_node"
	search.text_changed.emit(search.text)
	await process_frame
	_check.expect(bool(inspector.call("focus_node", player_entry)), "focus_node failed for interactable")
	await process_frame
	_check.expect(
		detail.text.contains(String(player_entry.name)),
		"focus_node did not show the target detail"
	)
	var audit_lines: Array = inspector.call("run_asset_audit")
	_check.expect(
		not audit_lines.is_empty() and String(audit_lines[0]).contains("当前地点资产自检"),
		"run_asset_audit returned unexpected output: %s" % str(audit_lines)
	)

	Harness.stage = "world labels exist only while the switch is on"
	var labels := _find_node(inspector, "WorldLabels")
	if not _check.expect(labels != null, "The world label layer is missing"):
		Harness.finish(self, _check.failures, "")
		return
	_check.expect(not bool(labels.get("visible")), "Labels are on by default")
	var switch := _find_toggle(inspector, "世界标签")
	if _check.expect(switch != null, "The world label switch is missing"):
		switch.button_pressed = true
		await process_frame
		_check.expect(bool(labels.get("visible")), "The switch did not turn labels on")
		var points: Array = labels.get("points")
		_check.expect(points.size() > 0, "No interactable carries a world label")
		switch.button_pressed = false
		await process_frame
		_check.expect(not bool(labels.get("visible")), "Labels stayed on after the switch")

	Harness.stage = "closing the window clears its labels"
	inspector.call("set_shown", true)
	switch.button_pressed = true
	await process_frame
	inspector.call("set_shown", false)
	await process_frame
	_check.expect(not bool(labels.get("visible")), "Hiding the window left labels drawn")

	Harness.stage = "shutdown leaves no inspector behind"
	var close := _find_button(manager, "关闭调试模式")
	if not _check.expect(close != null, "The shutdown button is missing"):
		Harness.finish(self, _check.failures, "")
		return
	close.pressed.emit()
	var gone := await Harness.wait_until(
		func() -> bool: return Entry.installed(root) == null, 4.0
	)
	if not _check.expect(gone, "Shutdown left the manager behind"):
		Harness.finish(self, _check.failures, "")
		return
	_check.expect(
		_find_node(root, "DebugInspector") == null,
		"The inspector window outlived the mode"
	)

	StoryEntry.window_forced = -1
	paused = false
	_world.queue_free()
	await process_frame
	Harness.finish(
		self,
		_check.failures,
		"An on-demand inspector lists, searches and labels the world without conflating ids"
	)


func _boot_world() -> void:
	Harness.stage = "actual classroom loading"
	_world = Main.instantiate()
	var opening := _world.get_node(^"OpeningSequence") as OpeningSequence
	opening.autostart = false
	root.add_child(_world)
	current_scene = _world
	opening.allow_player_control()
	_world.get_node(^"InnerVoiceDirector").set_process(false)
	await process_frame
	await process_frame


func _press(key: Key) -> void:
	var event := InputEventKey.new()
	event.keycode = key
	event.physical_keycode = key
	event.pressed = true
	root.push_input(event, true)
	var release := InputEventKey.new()
	release.keycode = key
	release.physical_keycode = key
	release.pressed = false
	root.push_input(release, true)


func _find_interactable() -> Node:
	return _scan(root)


func _scan(node: Node) -> Node:
	if node is Interactable:
		return node
	for child in node.get_children():
		var found := _scan(child)
		if found != null:
			return found
	return null


func _find_button(node: Node, text: String) -> Button:
	if node is Button and (node as Button).text == text:
		return node
	for child in node.get_children():
		var found := _find_button(child, text)
		if found != null:
			return found
	return null


func _find_toggle(node: Node, text: String) -> Button:
	if node is CheckButton and (node as Button).text == text:
		return node
	for child in node.get_children():
		var found := _find_toggle(child, text)
		if found != null:
			return found
	return null


func _find_node(node: Node, name: String) -> Node:
	if String(node.name) == name:
		return node
	for child in node.get_children():
		var found := _find_node(child, name)
		if found != null:
			return found
	return null
