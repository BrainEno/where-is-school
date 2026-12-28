extends CanvasLayer
## The Debug Mode main panel: one column of sections, each owned by its module, so no
## single script has to know how every tool works. Sections that do not exist yet say
## so - an honest "not implemented, phase X" row, never a button that pretends. The
## panel sits top-right on its own layer, eats clicks only on itself, and the game
## keeps running underneath (it never pauses anything).

signal shutdown_requested
signal overlay_toggled(shown: bool)
signal perf_toggled(shown: bool)
signal screenshot_requested
signal mark_requested
signal inspector_requested
signal glossary_requested
signal navigator_requested
signal state_requested
signal narrative_debugger_requested
signal story_workbench_requested
signal recording_toggled(shown: bool)
signal minimap_toggled(shown: bool)

const StoryEditorEntry := preload("res://scripts/ui/story_editor_entry.gd")
const Entry := preload("res://scripts/ui/debug_entry.gd")

var _root: PanelContainer
var _editor_status: Label
var _shot_includes_overlay: bool = false
var _description: LineEdit
var _result: Label
var _perf_switch: CheckButton
var _minimap_switch: CheckButton


func _ready() -> void:
	name = "DebugPanel"
	layer = 42
	visible = false
	_root = PanelContainer.new()
	_root.name = "PanelBox"
	_root.anchor_left = 1.0
	_root.anchor_right = 1.0
	_root.anchor_top = 0.0
	_root.anchor_bottom = 1.0
	_root.offset_left = -392
	_root.offset_right = -12
	_root.offset_top = 12
	_root.offset_bottom = -12
	_root.mouse_filter = Control.MOUSE_FILTER_STOP
	add_child(_root)
	var scroll := ScrollContainer.new()
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	scroll.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_root.add_child(scroll)
	var column := VBoxContainer.new()
	column.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scroll.add_child(column)
	_header(column)
	_story_editor_section(column)
	_overlay_section(column)
	_perf_section(column)
	_world_section(column)
	_state_section(column)
	_recording_section(column)
	_evidence_section(column)
	_minimap_section(column)
	_hotkey_section(column)
	_shutdown_row(column)
	visibility_changed.connect(_refresh_editor_status)


## Whether a screenshot or issue mark should include the information strip. Off by
## default: the picture is the game frame, not the tool drawn over it.
func wants_overlay_in_shot() -> bool:
	return _shot_includes_overlay


## The description typed for the next issue mark (may be empty).
func issue_description() -> String:
	return _description.text.strip_edges() if _description != null else ""


## Where the last screenshot or issue mark landed, or why it failed.
func show_result(text: String) -> void:
	if _result != null:
		_result.text = text


func _header(column: VBoxContainer) -> void:
	var title := Label.new()
	title.text = "开发者调试模式"
	title.add_theme_color_override(&"font_color", Palette.DEBUG_TITLE)
	column.add_child(title)
	var hint := Label.new()
	hint.text = "F10 收起/展开 · 只在开发构建生效"
	hint.add_theme_font_size_override(&"font_size", 13)
	column.add_child(hint)
	column.add_child(HSeparator.new())


func _story_editor_section(column: VBoxContainer) -> void:
	column.add_child(_section_title("剧情编辑器（Live Story Editor）"))
	_editor_status = Label.new()
	_editor_status.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	column.add_child(_editor_status)
	var button := Button.new()
	button.text = "切换剧情编辑器（与 F9 同效）"
	button.pressed.connect(_toggle_story_editor)
	column.add_child(button)
	var workbench := Button.new()
	workbench.name = "StoryWorkbenchButton"
	workbench.text = "打开剧情工作台（节点 / 选项 / 补丁）"
	workbench.pressed.connect(func() -> void: story_workbench_requested.emit())
	column.add_child(workbench)
	column.add_child(HSeparator.new())


func _overlay_section(column: VBoxContainer) -> void:
	column.add_child(_section_title("游戏内信息条"))
	var toggle := CheckButton.new()
	toggle.text = "显示场景 / 房间 / 对白节点 / 帧率"
	toggle.toggled.connect(func(shown: bool) -> void: overlay_toggled.emit(shown))
	column.add_child(toggle)
	column.add_child(HSeparator.new())


func _perf_section(column: VBoxContainer) -> void:
	column.add_child(_section_title("性能监视"))
	_perf_switch = CheckButton.new()
	_perf_switch.name = "PerfSwitch"
	_perf_switch.text = "显示帧率 / 帧时间 / 历史（F6）"
	_perf_switch.toggled.connect(func(shown: bool) -> void: perf_toggled.emit(shown))
	column.add_child(_perf_switch)
	var note := Label.new()
	note.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	note.add_theme_font_size_override(&"font_size", 13)
	note.text = "只在显示时采样；每个数字标注来源（引擎 / 采样 / 不可得）"
	column.add_child(note)
	column.add_child(HSeparator.new())


## Keeps the panel's switch in step when F6 is the thing that moved it.
func sync_perf_switch(shown: bool) -> void:
	if _perf_switch != null and _perf_switch.button_pressed != shown:
		_perf_switch.button_pressed = shown


## Phase E: the inspector and the glossary open as their own windows so this
## panel stays one column of buttons.
func _world_section(column: VBoxContainer) -> void:
	column.add_child(_section_title("世界检视与术语表"))
	var row := HBoxContainer.new()
	column.add_child(row)
	var inspector := Button.new()
	inspector.name = "InspectorButton"
	inspector.text = "打开世界检视"
	inspector.pressed.connect(func() -> void: inspector_requested.emit())
	row.add_child(inspector)
	var glossary := Button.new()
	glossary.name = "GlossaryButton"
	glossary.text = "打开术语表"
	glossary.pressed.connect(func() -> void: glossary_requested.emit())
	row.add_child(glossary)
	var navigator := Button.new()
	navigator.name = "NavigatorButton"
	navigator.text = "打开场景导航"
	navigator.pressed.connect(func() -> void: navigator_requested.emit())
	row.add_child(navigator)
	var note := Label.new()
	note.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	note.add_theme_font_size_override(&"font_size", 13)
	note.text = "检视按需扫描并分字段标注 ID；术语表即时生效、导出修改文件；导航传送不写存档"
	column.add_child(note)
	column.add_child(HSeparator.new())


var _recording_switch: CheckButton
var _recording_status: Label


## The story-state window (read-only flags/objective/knowledge): its own section so
## the world row keeps its three buttons and this one states what it never does.
func _state_section(column: VBoxContainer) -> void:
	column.add_child(_section_title("故事与叙事调试"))
	var button := Button.new()
	button.name = "StateButton"
	button.text = "打开状态检视（旗标 / 目标 / 知识）"
	button.pressed.connect(func() -> void: state_requested.emit())
	column.add_child(button)
	var narrative_btn := Button.new()
	narrative_btn.name = "NarrativeDebuggerButton"
	narrative_btn.text = "打开叙事调试器（关系图 / 审计 / 沙盒）"
	narrative_btn.pressed.connect(func() -> void: narrative_debugger_requested.emit())
	column.add_child(narrative_btn)
	var note := Label.new()
	note.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	note.add_theme_font_size_override(&"font_size", 13)
	note.text = "状态检视只读；叙事调试器提供关系图、分支审计、检定覆盖、节点跳转并联动工作台"
	column.add_child(note)
	column.add_child(HSeparator.new())


func _recording_section(column: VBoxContainer) -> void:
	column.add_child(_section_title("游戏录制（MJPEG AVI）"))
	_recording_switch = CheckButton.new()
	_recording_switch.name = "RecordingSwitch"
	_recording_switch.text = "录制游戏画面（%s）" % Entry._key_name(Entry.key_for(&"record"))
	_recording_switch.toggled.connect(func(shown: bool) -> void: recording_toggled.emit(shown))
	column.add_child(_recording_switch)
	_recording_status = Label.new()
	_recording_status.name = "RecordingStatus"
	_recording_status.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_recording_status.add_theme_font_size_override(&"font_size", 13)
	_recording_status.text = "未录制"
	column.add_child(_recording_status)
	column.add_child(HSeparator.new())


## Keeps the switch in step when F5 is the thing that moved it.
func sync_recording_switch(shown: bool) -> void:
	if _recording_switch != null and _recording_switch.button_pressed != shown:
		_recording_switch.button_pressed = shown


func set_recording_status(text: String) -> void:
	if _recording_status != null:
		_recording_status.text = text


func _evidence_section(column: VBoxContainer) -> void:
	column.add_child(_section_title("截图与问题标记"))
	var include := CheckButton.new()
	include.text = "截图包含信息条（默认不含）"
	include.toggled.connect(func(shown: bool) -> void: _shot_includes_overlay = shown)
	column.add_child(include)
	var row := HBoxContainer.new()
	var shot := Button.new()
	shot.text = "截图（%s）" % Entry._key_name(Entry.key_for(&"screenshot"))
	shot.pressed.connect(func() -> void: screenshot_requested.emit())
	row.add_child(shot)
	var mark := Button.new()
	mark.text = "标记问题（%s）" % Entry._key_name(Entry.key_for(&"mark"))
	mark.pressed.connect(func() -> void: mark_requested.emit())
	row.add_child(mark)
	column.add_child(row)
	_description = LineEdit.new()
	_description.name = "IssueDescription"
	_description.placeholder_text = "问题描述（可选，写入 issue.json）"
	column.add_child(_description)
	_result = Label.new()
	_result.name = "EvidenceResult"
	_result.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_result.add_theme_font_size_override(&"font_size", 13)
	_result.text = "尚未截图"
	column.add_child(_result)
	column.add_child(HSeparator.new())


## The 8th mode row: the location schematic with the player's physical coordinates,
## plus the right-click that copies the same facts for an agent report.
func _minimap_section(column: VBoxContainer) -> void:
	column.add_child(_section_title("方位示意图（小地图 + 物理坐标）"))
	var toggle := CheckButton.new()
	toggle.name = "MinimapSwitch"
	toggle.text = "显示小地图与主角物理坐标"
	toggle.toggled.connect(func(shown: bool) -> void: minimap_toggled.emit(shown))
	_minimap_switch = toggle
	column.add_child(toggle)
	var note := Label.new()
	note.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	note.add_theme_font_size_override(&"font_size", 13)
	note.text = "小地图标出当前地点的出口、主角位置与东南西北方位，并显示主角物理坐标与帧率；游戏画面上右键单击，一键展示并复制「地点 + 坐标」调试信息，可直接粘贴给 Agent"
	column.add_child(note)
	column.add_child(HSeparator.new())


## The mode opens with the schematic ON - the map is the first thing the panel is
## asked to show. The manager calls this once after the signal is wired; the switch
## (and every later press of it) still turns the schematic off.
func set_minimap_shown(shown: bool) -> void:
	if _minimap_switch != null and _minimap_switch.button_pressed != shown:
		_minimap_switch.button_pressed = shown


func _hotkey_section(column: VBoxContainer) -> void:
	column.add_child(_section_title("快捷键"))
	var keys := Label.new()
	keys.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	keys.text = (
		"面板 F10 · 剧情编辑 F9 · 全屏/语言 F11\n"
		+ "截图 %s · 标记 %s · 性能 %s · 录制 %s（开始/停止；均需调试模式已开启）"
		% [
			Entry._key_name(Entry.key_for(&"screenshot")),
			Entry._key_name(Entry.key_for(&"mark")),
			Entry._key_name(Entry.key_for(&"perf")),
			Entry._key_name(Entry.key_for(&"record")),
		]
	)
	column.add_child(keys)
	column.add_child(HSeparator.new())


func _shutdown_row(column: VBoxContainer) -> void:
	var close := Button.new()
	close.text = "关闭调试模式"
	close.pressed.connect(func() -> void: shutdown_requested.emit())
	column.add_child(close)


func _section_title(text: String) -> Label:
	var label := Label.new()
	label.text = text
	label.add_theme_color_override(&"font_color", Color(0.65, 0.85, 1.0))
	return label


func _toggle_story_editor() -> void:
	var report: Dictionary = StoryEditorEntry.toggle(get_tree().root)
	_refresh_editor_status()
	if not bool(report.get("changed", false)) and not String(report.get("step", "")).is_empty():
		push_warning("DebugMode: F9 could not store the switch (%s)" % String(report["step"]))


func _refresh_editor_status() -> void:
	if _editor_status == null:
		return
	var settings := get_tree().root.get_node_or_null(^"Settings")
	var on := (
		settings != null
		and settings.has_method("is_story_editor_enabled")
		and bool(settings.call("is_story_editor_enabled"))
	)
	_editor_status.text = (
		"当前状态：%s（面板关闭时 F9 仍可用）"
		% ["开" if on else "关"]
	)
