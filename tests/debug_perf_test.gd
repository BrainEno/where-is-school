extends SceneTree
## Developer Debug Mode performance strip (Phase D): F6 shows a foldable monitor whose
## numbers name their source (engine monitor, sample taken while visible, or an honest
## "not available"), sampling runs only while the strip is on screen, hiding it stops
## both the timer and the per-frame bookkeeping, the information strip's own timer
## idles while it is hidden, and the panel's switch and F6 stay in step. Isolated data
## directory required.

const Harness := preload("res://tests/test_harness.gd")
const Main := preload("res://scenes/main/main.tscn")
const Entry := preload("res://scripts/ui/debug_entry.gd")
const StoryEntry := preload("res://scripts/ui/story_editor_entry.gd")

var _check := Harness.Checker.new()
var _world: Node
var _settings: Node
var _session: Node


func _initialize() -> void:
	Harness.arm_watchdog(self, 180.0, "debug_perf_test.gd")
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
	var perf := manager.get_node_or_null(^"DebugPerf")
	if not _check.expect(perf != null, "The performance strip is missing"):
		Harness.finish(self, _check.failures, "")
		return

	Harness.stage = "the information strip's timer idles while the strip is hidden"
	var strip_timer := manager.get_node_or_null(^"DebugOverlay/StripTimer") as Timer
	if _check.expect(strip_timer != null, "The strip timer is missing"):
		_check.expect(
			strip_timer.is_stopped(),
			"The hidden information strip is still ticking"
		)
		var toggle := _find_toggle(manager, "显示场景 / 房间 / 对白节点 / 帧率")
		if _check.expect(toggle != null, "The overlay toggle is missing"):
			toggle.button_pressed = true
			await process_frame
			_check.expect(not strip_timer.is_stopped(), "The visible strip does not tick")
			toggle.button_pressed = false
			await process_frame
			_check.expect(strip_timer.is_stopped(), "The hidden strip kept ticking")

	Harness.stage = "F6 shows the monitor with sourced numbers"
	_press(Entry.key_for(&"perf"))
	await process_frame
	_check.expect(manager.call("is_perf_visible"), "F6 did not show the performance strip")
	var switch := _find_toggle(manager, "显示帧率 / 帧时间 / 历史（F6）")
	if _check.expect(switch != null, "The panel's performance switch is missing"):
		_check.expect(switch.button_pressed, "The panel switch did not follow F6")
	var headline := _find_node(perf, "Headline") as Label
	var table := _find_node(perf, "Table") as Label
	var history := _find_node(perf, "History") as Label
	if not _check.expect(
		headline != null and table != null and history != null,
		"The monitor's labels are missing"
	):
		Harness.finish(self, _check.failures, "")
		return
	_check.expect(headline.text.contains("FPS"), "The headline is not a frame rate: %s" % headline.text)
	_check.expect(table.text.contains("引擎"), "Engine-sourced rows are not marked: %s" % table.text)
	_check.expect(table.text.contains("采样"), "Sampled rows are not marked: %s" % table.text)
	_check.expect(
		table.text.contains("不可得"),
		"The monitor pretends to know a value the engine does not provide: %s" % table.text
	)
	_check.expect(history.text.contains("采样"), "The history is not marked as sampled: %s" % history.text)
	for required: String in ["内存", "对象", "节点", "绘制调用", "最低"]:
		_check.expect(table.text.contains(required), "The monitor has no %s row: %s" % [required, table.text])
	_check.expect(table.text.contains("MB（引擎"), "The memory row does not name its engine source: %s" % table.text)

	Harness.stage = "sampling runs only while the strip is visible"
	_check.expect(bool(perf.call("is_sampling")), "The visible monitor is not sampling")
	var shown_samples := await _settle_samples(perf, func(count: int) -> bool: return count > 0)
	_check.expect(shown_samples > 0, "No frame samples were taken while visible")
	_press(Entry.key_for(&"perf"))
	await process_frame
	_check.expect(not manager.call("is_perf_visible"), "F6 did not hide the performance strip")
	_check.expect(not bool(perf.call("is_sampling")), "A hidden monitor is still sampling")
	if _check.expect(switch != null, "The panel's performance switch is missing"):
		_check.expect(not switch.button_pressed, "The panel switch did not follow F6 off")
	var frozen := int(perf.call("sample_count"))
	for index in 8:
		await process_frame
	_check.expect(
		int(perf.call("sample_count")) == frozen,
		"A hidden monitor kept sampling: %d -> %d" % [frozen, int(perf.call("sample_count"))]
	)

	Harness.stage = "the monitor folds to its headline"
	_press(Entry.key_for(&"perf"))
	await process_frame
	_check.expect(manager.call("is_perf_visible"), "F6 did not show the monitor again")
	var fold := _find_button(perf, "▼ 性能")
	if _check.expect(fold != null, "The fold button is missing"):
		fold.pressed.emit()
		await process_frame
		_check.expect(not table.visible, "The folded monitor still shows its table")
		_check.expect(headline.visible, "The folded monitor lost its headline")
		var unfold := _find_button(perf, "▶ 性能")
		if _check.expect(unfold != null, "The unfold button is missing"):
			unfold.pressed.emit()
			await process_frame
			_check.expect(table.visible, "The unfolded monitor stays collapsed")

	Harness.stage = "the panel switch drives the monitor"
	if _check.expect(switch != null, "The panel's performance switch is missing"):
		switch.button_pressed = false
		await process_frame
		_check.expect(
			not manager.call("is_perf_visible"),
			"The panel switch did not hide the monitor"
		)
		switch.button_pressed = true
		await process_frame
		_check.expect(
			manager.call("is_perf_visible"),
			"The panel switch did not show the monitor"
		)
		switch.button_pressed = false
		await process_frame

	Harness.stage = "shutdown leaves no monitor behind"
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
	var leftover := _find_node(root, "DebugPerf")
	_check.expect(leftover == null, "The performance strip outlived the mode")

	StoryEntry.window_forced = -1
	paused = false
	_world.queue_free()
	await process_frame
	Harness.finish(
		self,
		_check.failures,
		"F6 toggles a sourced, foldable monitor that samples only while it is visible"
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


## One press through the engine's own shortcut path: a real key event, routed by the
## window into `Session._shortcut_input()` and then the shared entry.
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


## Waits until the monitor's sample count satisfies the predicate; returns the count.
func _settle_samples(perf: Node, accepted: Callable) -> int:
	await Harness.wait_until(
		func() -> bool: return bool(accepted.call(int(perf.call("sample_count")))), 4.0
	)
	return int(perf.call("sample_count"))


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
