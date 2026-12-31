@tool
extends Control
const DockUI := preload("res://addons/narrative_editor/ui/narrative_editor_dock_ui.gd")
## Editor-only: the narrative editor dock.
##
## Bilingual editing of what the game says, inside the editor, without the five-step ritual
## of finding a chapter file, finding a node and making the same edit twice. The layout is
## three columns: what exists on the left, the two languages in the middle, and the
## structure of whatever is selected on the right.
##
## The split with `core/narrative_store.gd` is deliberate. This file only builds Controls
## and asks the store questions; it does not open a file, does not know a JSON address and
## cannot write anything the store has not offered as an editable field. That is what lets
## the store be tested headlessly against a `user://` copy of the content while the dock
## itself needs a running editor — or, for the capture in CI, a window.
##
## Everything the author reads here is Chinese; the code comments stay English like the
## rest of the repository.

const Store := preload("res://addons/narrative_editor/core/narrative_store.gd")
const APP_THEME := "res://assets/ui/app_theme.tres"

const KIND_ENTRIES: Array[Dictionary] = [
	{"kind": "dialogue", "label": "剧情对话"},
	{"kind": "inspections", "label": "场景检视"},
	{"kind": "abilities", "label": "内心声音文案"},
]
const LIST_TITLES: Dictionary = {
	"dialogue": "对话",
	"inspections": "可检视的东西",
	"abilities": "内心声音",
}
const FIELD_HEIGHT := 108

var store: Store = null

var _kind: String = "dialogue"
var _chapter: String = ""
var _ids: Array[String] = []
var _nodes: Array[Dictionary] = []
var _hits: Array[Dictionary] = []
var _selected_id: String = ""
var _selected_node: int = -1
var _model_state: Dictionary = {}
var _pending_action: Callable = Callable()
var _pending_focus: String = ""
var _updating: bool = false
var _follow_live: bool = true
var _pending_live_target: Dictionary = {}

var _widgets: DockUI.Widgets = null
var _kind_picker: OptionButton = null
var _chapter_label: Label = null
var _chapter_picker: OptionButton = null
var _search_box: LineEdit = null
var _reload_button: Button = null
var _save_button: Button = null
var _discard_button: Button = null
var _validate_button: Button = null
var _follow_live_toggle: CheckButton = null
var _dirty_label: Label = null
var _parity_label: Label = null
var _file_label: Label = null
var _list_title: Label = null
var _id_list: ItemList = null
var _node_title: Label = null
var _node_list: ItemList = null
var _editor_scroll: ScrollContainer = null
var _editor_box: VBoxContainer = null
var _preview_panel: Control = null
var _structure_box: TextEdit = null
var _guard_panel: PanelContainer = null
var _guard_label: Label = null
var _live_sync_panel: PanelContainer = null
var _live_sync_label: Label = null
var _status_label: Label = null
var _status_text: TextEdit = null


func _ready() -> void:
	if store == null:
		store = Store.new()
	name = "NarrativeEditor"
	custom_minimum_size = Vector2(760, 480)
	size_flags_horizontal = Control.SIZE_EXPAND_FILL
	size_flags_vertical = Control.SIZE_EXPAND_FILL
	var app_theme: Variant = load(APP_THEME)
	if app_theme is Theme:
		# The tool lives inside this project, so it wears this project's interface font.
		# That is also what makes the Chinese labels legible in an editor whose own
		# default font has no CJK coverage.
		theme = app_theme
	_build_ui()
	_open_kind(_kind)


# --- construction -----------------------------------------------------------


func _build_ui() -> void:
	var callbacks := {
		"on_kind_picked": _on_kind_picked,
		"on_chapter_picked": _on_chapter_picked,
		"on_reload_pressed": _on_reload_pressed,
		"on_search_changed": _on_search_changed,
		"on_validate_pressed": _on_validate_pressed,
		"on_save_pressed": _on_save_pressed,
		"on_discard_pressed": _on_discard_pressed,
		"on_guard_save": _on_guard_save,
		"on_guard_discard": _on_guard_discard,
		"on_guard_cancel": _on_guard_cancel,
		"on_follow_live_toggled": _on_follow_live_toggled,
		"on_live_sync_save_jump": _on_live_sync_save_jump,
		"on_live_sync_discard_jump": _on_live_sync_discard_jump,
		"on_live_sync_ignore": _on_live_sync_ignore,
		"on_id_picked": _on_id_picked,
		"on_node_picked": _on_node_picked,
	}
	_widgets = DockUI.build_ui(self, KIND_ENTRIES, callbacks)
	_kind_picker = _widgets.kind_picker
	_chapter_label = _widgets.chapter_label
	_chapter_picker = _widgets.chapter_picker
	_search_box = _widgets.search_box
	_reload_button = _widgets.reload_button
	_save_button = _widgets.save_button
	_discard_button = _widgets.discard_button
	_validate_button = _widgets.validate_button
	_follow_live_toggle = _widgets.follow_live_toggle
	_dirty_label = _widgets.dirty_label
	_parity_label = _widgets.parity_label
	_file_label = _widgets.file_label
	_list_title = _widgets.list_title
	_id_list = _widgets.id_list
	_node_title = _widgets.node_title
	_node_list = _widgets.node_list
	_editor_scroll = _widgets.editor_scroll
	_editor_box = _widgets.editor_box
	_preview_panel = _widgets.preview_panel
	_structure_box = _widgets.structure_box
	_guard_panel = _widgets.guard_panel
	_guard_label = _widgets.guard_label
	_live_sync_panel = _widgets.live_sync_panel
	_live_sync_label = _widgets.live_sync_label
	_status_label = _widgets.status_label
	_status_text = _widgets.status_text
	if _preview_panel != null:
		_preview_panel.jump_requested.connect(_on_preview_jump_requested)
		_preview_panel.locale_changed.connect(func(_loc: String) -> void: _refresh_preview())


# --- switching units --------------------------------------------------------


func _open_kind(unit_kind: String) -> void:
	_kind = unit_kind
	_sync_kind_picker()
	var chapters := store.available_chapters(unit_kind)
	var is_ability := unit_kind == "abilities"
	_chapter_label.visible = not is_ability
	_chapter_picker.visible = not is_ability
	_fill_chapter_picker(chapters)
	var chapter: String = chapters[0] if not chapters.is_empty() else ""
	_open_unit(unit_kind, chapter)


func _sync_kind_picker() -> void:
	for index in KIND_ENTRIES.size():
		if String(KIND_ENTRIES[index]["kind"]) == _kind:
			_updating = true
			_kind_picker.select(index)
			_updating = false
			return


func _fill_chapter_picker(chapters: Array[String]) -> void:
	_updating = true
	_chapter_picker.clear()
	for chapter: String in chapters:
		_chapter_picker.add_item(chapter)
	_updating = false


func _open_unit(unit_kind: String, unit_chapter: String) -> void:
	_kind = unit_kind
	_chapter = unit_chapter
	_ids.clear()
	_nodes.clear()
	_hits.clear()
	_selected_id = ""
	_selected_node = -1
	var ok := store.open(unit_kind, unit_chapter)
	_list_title.text = String(LIST_TITLES.get(unit_kind, "内容"))
	_node_title.visible = unit_kind == "dialogue"
	_node_list.visible = unit_kind == "dialogue"
	if not ok:
		_id_list.clear()
		_node_list.clear()
		_clear_editor()
		_structure_box.text = ""
		_show_errors("打开失败：")
		return
	_ids = store.list_ids()
	_fill_id_list()
	_file_label.text = " · ".join(PackedStringArray(store.file_paths()))
	_report_warnings()
	if _ids.is_empty():
		_clear_editor()
		_set_status("这个内容类型下没有任何条目。", false)
	else:
		_id_list.select(0)
		_choose_id(_ids[0])
	_refresh_dirty()


func _fill_id_list() -> void:
	_updating = true
	_id_list.clear()
	if not _hits.is_empty():
		for hit: Dictionary in _hits:
			var locales: Array = hit.get("locales", [])
			# ItemList rows are single-line, so the snippet is joined with a separator
			# rather than a newline that would render as a missing glyph.
			_id_list.add_item(
				"%s · %s · %s"
				% [
					",".join(PackedStringArray(locales)),
					String(hit.get("label", "")),
					String(hit.get("snippet", "")),
				]
			)
	else:
		for id: String in _ids:
			_id_list.add_item(id)
	_updating = false


func _fill_node_list() -> void:
	_updating = true
	_node_list.clear()
	for entry: Dictionary in _nodes:
		_node_list.add_item(String(entry["label"]))
	_updating = false


# --- selections -------------------------------------------------------------


func _on_kind_picked(index: int) -> void:
	if _updating or index < 0 or index >= KIND_ENTRIES.size():
		return
	var unit_kind := String(KIND_ENTRIES[index]["kind"])
	if unit_kind == _kind:
		return
	_with_guard(func() -> void: _open_kind(unit_kind))


func _on_chapter_picked(index: int) -> void:
	if _updating:
		return
	var chapters := store.available_chapters(_kind)
	if index < 0 or index >= chapters.size():
		return
	var chapter := chapters[index]
	if chapter == _chapter:
		return
	_with_guard(func() -> void: _open_unit(_kind, chapter))


func _on_id_picked(index: int) -> void:
	if _updating or index < 0:
		return
	if not _hits.is_empty():
		var hit_index := index
		_with_guard(func() -> void: _jump_to_hit(hit_index))
		return
	if index >= _ids.size():
		return
	var id := _ids[index]
	_with_guard(func() -> void: _choose_id(id))


func _on_node_picked(index: int) -> void:
	if _updating or index < 0 or index >= _nodes.size():
		return
	if index == _selected_node:
		return
	_with_guard(func() -> void: _choose_node(index))


func _choose_id(id: String) -> void:
	_selected_id = id
	_selected_node = -1
	match _kind:
		"dialogue":
			_nodes = store.node_entries(id)
			_fill_node_list()
			if _nodes.is_empty():
				_clear_editor()
				_set_status("%s 里没有节点。" % id, false)
				return
			_choose_node(0)
		"inspections":
			_show_model(store.inspection_model(id))
		_:
			_show_model(store.ability_model(id))
	_refresh_dirty()


func _choose_node(index: int) -> void:
	if index < 0 or index >= _nodes.size():
		return
	_selected_node = index
	_updating = true
	_node_list.select(index)
	_updating = false
	_show_model(store.node_model(_selected_id, index))


func _hit_owner_id(hit: Dictionary) -> String:
	match _kind:
		"dialogue":
			return String(hit.get("conversation", ""))
		"inspections":
			return String(hit.get("inspection_id", ""))
		_:
			return String(hit.get("ability_id", ""))


func _jump_to_hit(index: int) -> void:
	if index < 0 or index >= _hits.size():
		return
	var hit: Dictionary = _hits[index]
	_updating = true
	_search_box.text = ""
	_updating = false
	_hits.clear()
	_fill_id_list()
	var id := _hit_owner_id(hit)
	var id_index := _ids.find(id)
	if id_index < 0:
		_set_status("这一条已经不在文件里了。", false)
		return
	_updating = true
	_id_list.select(id_index)
	_updating = false
	_pending_focus = String(hit.get("field_id", ""))
	if _kind == "dialogue":
		_selected_id = id
		_nodes = store.node_entries(id)
		_fill_node_list()
		_choose_node(int(hit.get("node_index", 0)))
		return
	_choose_id(id)


# --- the editor pane --------------------------------------------------------


func _clear_editor() -> void:
	_model_state = {}
	DockUI.clear_editor(_widgets)


func _show_model(model: Dictionary) -> void:
	_model_state = model
	DockUI.show_model(
		_widgets,
		model,
		store.locales,
		store.reference_locale,
		FIELD_HEIGHT,
		_pending_focus,
		_on_field_changed
	)
	_pending_focus = ""
	_refresh_preview()
	_refresh_parity_badge()


func _refresh_preview() -> void:
	if _preview_panel == null or _selected_id.is_empty():
		return
	var locale := String(_preview_panel.call("get_preview_locale"))
	var payload := store.preview_payload(_selected_id, _selected_node, locale)
	var nav := {}
	if _kind == "dialogue" and _selected_node >= 0:
		nav = store.node_navigation_links(_selected_id, _selected_node)
	_preview_panel.call("update_preview", payload, nav)


func _on_preview_jump_requested(target_node_index: int) -> void:
	if _kind != "dialogue" or target_node_index < 0 or target_node_index >= _nodes.size():
		return
	_with_guard(func() -> void: _choose_node(target_node_index))


func _refresh_parity_badge() -> void:
	if _parity_label == null or not store.is_loaded():
		return
	var report := store.bilingual_parity_report()
	var missing := int(report.get("missing_count", 0))
	if missing == 0:
		_parity_label.text = "双语检查：完整"
		_parity_label.add_theme_color_override(&"font_color", Palette.STREAM_CHECK_PASS)
	else:
		_parity_label.text = "双语缺译：%d 处" % missing
		_parity_label.add_theme_color_override(&"font_color", Palette.STREAM_CHECK_FAIL)


func get_preview_panel() -> Control:
	return _preview_panel


func _build_readonly_row(label_text: String, value: String) -> Control:
	return DockUI.build_readonly_row(label_text, value)


func _build_field_block(field: Dictionary) -> Control:
	return DockUI.build_field_block(
		field, store.locales, store.reference_locale, FIELD_HEIGHT, _pending_focus, _on_field_changed
	)


func _on_field_changed(field: Dictionary, locale: String, edit: TextEdit) -> void:
	if _updating:
		return
	if not store.set_field(field, locale, edit.text):
		_show_errors("这一处没有写进去：")
		return
	var values: Dictionary = field.get("values", {})
	values[locale] = edit.text
	_refresh_dirty()
	_refresh_preview()
	_refresh_parity_badge()


# --- saving and status ------------------------------------------------------


func _on_save_pressed() -> void:
	_save_now()


func _save_now() -> bool:
	if not store.is_dirty():
		_set_status("没有需要保存的修改。", false)
		return true
	if not store.save():
		_show_errors("保存失败，磁盘上的文件没有改动：")
		_refresh_dirty()
		return false
	_set_status("已保存：%s" % "、".join(PackedStringArray(store.file_paths())), true)
	_refresh_dirty()
	_refresh_current()
	_report_warnings("已保存，另有警告需要检查")
	return true


func _on_validate_pressed() -> void:
	if not store.is_dirty():
		_set_status("没有未保存的修改，没有可校验的内容。", false)
		_status_text.text = ""
		return
	if store.validate():
		_set_status("校验通过：现在保存不会改变结构。", true)
		_status_text.text = ""
		_report_warnings("校验通过，另有警告需要检查")
		return
	_show_errors("校验没有通过：")


func _on_discard_pressed() -> void:
	if not store.is_dirty():
		return
	store.discard_edits()
	_set_status("已放弃未保存的修改。", false)
	_refresh_dirty()
	_refresh_current()


func _on_reload_pressed() -> void:
	_with_guard(
		func() -> void:
			if not store.reload():
				_show_errors("重新读取失败：")
				return
			_ids = store.list_ids()
			_hits.clear()
			_fill_id_list()
			_refresh_dirty()
			_refresh_current()
			_set_status("已重新读取磁盘上的内容。", false)
	)


func _refresh_current() -> void:
	if _selected_id.is_empty():
		return
	if _kind == "dialogue":
		_nodes = store.node_entries(_selected_id)
		_fill_node_list()
		if _selected_node >= 0:
			_choose_node(_selected_node)
		return
	if _kind == "inspections":
		_show_model(store.inspection_model(_selected_id))
	else:
		_show_model(store.ability_model(_selected_id))


func _refresh_dirty() -> void:
	var dirty := store.is_dirty()
	_save_button.disabled = not dirty
	_discard_button.disabled = not dirty
	if not dirty:
		_dirty_label.text = "没有未保存的修改"
		return
	_dirty_label.text = (
		"有 %d 处未保存的修改：%s"
		% [store.edit_count(), "；".join(PackedStringArray(store.dirty_summary()))]
	)


func _set_status(message: String, success: bool) -> void:
	_status_label.text = message
	_status_label.add_theme_color_override(
		"font_color", Color(0.45, 0.85, 0.5) if success else Color(0.95, 0.75, 0.45)
	)
	if success:
		_status_text.text = ""


func _show_errors(headline: String) -> void:
	_status_label.text = headline
	_status_label.add_theme_color_override("font_color", Color(1.0, 0.45, 0.4))
	_status_text.text = store.describe_errors()
	if not store.warnings.is_empty():
		_status_text.text += "\n\n警告：\n" + "\n".join(PackedStringArray(store.warnings))


func _report_warnings(headline: String = "内容有一处需要注意的地方（不影响编辑）") -> void:
	if store.warnings.is_empty():
		return
	_status_label.text = headline
	_status_label.add_theme_color_override("font_color", Color(0.95, 0.8, 0.4))
	_status_text.text = "\n".join(PackedStringArray(store.warnings))


# --- unsaved-change guard ---------------------------------------------------


func _with_guard(action: Callable) -> void:
	if not store.is_dirty():
		action.call()
		return
	_pending_action = action
	_guard_label.text = "有 %d 处未保存的修改，切换之前先决定怎么处理。" % store.edit_count()
	_guard_panel.visible = true
	# The selection the author just clicked is undone: the guard decides first, and the
	# action then runs against the selection that is still open.
	_updating = true
	if _hits.is_empty():
		var current := _ids.find(_selected_id)
		if current >= 0:
			_id_list.select(current)
	if _selected_node >= 0 and _selected_node < _nodes.size():
		_node_list.select(_selected_node)
	var chapter_index := store.available_chapters(_kind).find(_chapter)
	if chapter_index >= 0:
		_chapter_picker.select(chapter_index)
	_updating = false


func _on_guard_save() -> void:
	if not _save_now():
		return
	_run_pending()


func _on_guard_discard() -> void:
	store.discard_edits()
	_refresh_dirty()
	_run_pending()


func _on_guard_cancel() -> void:
	_pending_action = Callable()
	_guard_panel.visible = false
	_refresh_dirty()


func _run_pending() -> void:
	_guard_panel.visible = false
	var action := _pending_action
	_pending_action = Callable()
	if action.is_valid():
		action.call()


# --- search -----------------------------------------------------------------


func _on_search_changed(query: String) -> void:
	if _updating:
		return
	if query.strip_edges().is_empty():
		_hits.clear()
		_fill_id_list()
		_set_status("", false)
		_status_text.text = ""
		return
	_with_guard(
		func() -> void:
			_hits = store.search(query)
			for hit: Dictionary in _hits:
				hit["label"] = _hit_label(hit)
			_fill_id_list()
			_set_status("找到 %d 处。" % _hits.size(), false)
	)


func _hit_label(hit: Dictionary) -> String:
	return DockUI.hit_label(_kind, hit)


# --- programmatic interface -------------------------------------------------


## Switches the panel to a content type, as if the author had picked it in the toolbar.
## Public because the capture run has to photograph three panels without a mouse, and
## because a future test may want to drive the dock the same way a person does.
func show_kind(unit_kind: String, unit_chapter: String = "") -> void:
	_kind = unit_kind
	_sync_kind_picker()
	var chapters := store.available_chapters(unit_kind)
	var chapter: String = unit_chapter
	if chapter.is_empty() and not chapters.is_empty():
		chapter = chapters[0]
	_fill_chapter_picker(chapters)
	_open_unit(unit_kind, chapter)
	var index := chapters.find(chapter)
	if index >= 0:
		_updating = true
		_chapter_picker.select(index)
		_updating = false


## Selects an entry by id: a conversation (and one of its nodes) for dialogue, an
## inspection id, or an ability id.
func show_entry(id: String, node_index: int = 0) -> void:
	var index := _ids.find(id)
	if index < 0:
		return
	_updating = true
	_id_list.select(index)
	_updating = false
	_hits.clear()
	_fill_id_list()
	_choose_id(id)
	if _kind == "dialogue" and node_index > 0:
		_choose_node(node_index)


## Puts text in the search box, as if it had been typed.
func search_for(query: String) -> void:
	_search_box.text = query
	_on_search_changed(query)


## Rebuilds the panel from the store: the status strip and the editor in front of the
## author. Used after a programmatic change.
func refresh() -> void:
	_refresh_dirty()
	_refresh_current()


# --- live game debugger sync ------------------------------------------------


func is_follow_live_enabled() -> bool:
	return _follow_live


func set_follow_live(enabled: bool) -> void:
	_follow_live = enabled
	if _follow_live_toggle != null and _follow_live_toggle.button_pressed != enabled:
		_follow_live_toggle.set_pressed_no_signal(enabled)
	if not enabled and _live_sync_panel != null:
		_live_sync_panel.visible = false
		_pending_live_target.clear()


func _on_follow_live_toggled(pressed: bool) -> void:
	_follow_live = pressed
	if not pressed and _live_sync_panel != null:
		_live_sync_panel.visible = false
		_pending_live_target.clear()


## Entry point for `NarrativeDebuggerBridge` (`wis_narrative:focus`).
## When `reveal` is true (explicit click/button in game), jumps even if auto-follow is off.
func on_live_focus_message(
	unit_kind: String, chapter: String, entry_id: String, node_id: String = "", reveal: bool = false
) -> bool:
	if not reveal and not _follow_live:
		return false
	return focus_live_target(unit_kind, chapter, entry_id, node_id, reveal)


## Navigates the dock to a specific running dialogue node or inspection entry.
## Respects unsaved edits by showing a non-blocking banner instead of discarding work.
func focus_live_target(
	unit_kind: String, chapter: String, entry_id: String, node_id: String = "", _reveal: bool = false
) -> bool:
	if unit_kind.is_empty() or entry_id.is_empty():
		return false
	if store.is_dirty():
		_pending_live_target = {
			"kind": unit_kind,
			"chapter": chapter,
			"entry_id": entry_id,
			"node_id": node_id,
		}
		if _live_sync_label != null and _live_sync_panel != null:
			var target_desc := "%s / %s" % [chapter, entry_id]
			if not node_id.is_empty():
				target_desc += " / %s" % node_id
			_live_sync_label.text = "游戏已定位到 %s（当前有 %d 处未保存修改）" % [target_desc, store.edit_count()]
			_live_sync_panel.visible = true
		return false
	return _apply_live_target(unit_kind, chapter, entry_id, node_id)


func _apply_live_target(unit_kind: String, chapter: String, entry_id: String, node_id: String) -> bool:
	_pending_live_target.clear()
	if _live_sync_panel != null:
		_live_sync_panel.visible = false
	if not _hits.is_empty() or (_search_box != null and not _search_box.text.is_empty()):
		_updating = true
		if _search_box != null:
			_search_box.text = ""
		_updating = false
		_hits.clear()
	if _kind != unit_kind or (unit_kind != "abilities" and _chapter != chapter):
		var chapters := store.available_chapters(unit_kind)
		if unit_kind != "abilities" and not chapter.is_empty() and chapter not in chapters:
			_set_status("实时定位失败：未找到章节 %s。" % chapter, false)
			return false
		show_kind(unit_kind, chapter)
	var id_index := _ids.find(entry_id)
	if id_index < 0:
		_set_status("实时定位失败：未找到条目 %s。" % entry_id, false)
		return false
	var target_node_index := 0
	if unit_kind == "dialogue":
		var rows := store.node_entries(entry_id)
		if not node_id.is_empty():
			var found := -1
			for i in rows.size():
				if String(rows[i].get("id", "")) == node_id:
					found = i
					break
			if found >= 0:
				target_node_index = found
	show_entry(entry_id, target_node_index)
	if _id_list != null:
		_id_list.ensure_current_is_visible()
	if unit_kind == "dialogue" and _node_list != null:
		_node_list.ensure_current_is_visible()
	var label := "%s / %s" % [_chapter, entry_id]
	if unit_kind == "dialogue" and not node_id.is_empty():
		label += " / %s" % node_id
	_set_status("已随游戏定位：%s" % label, true)
	return true


func _on_live_sync_save_jump() -> void:
	if _pending_live_target.is_empty():
		return
	var target := _pending_live_target.duplicate()
	if not _save_now():
		return
	_apply_live_target(
		String(target.get("kind", "")),
		String(target.get("chapter", "")),
		String(target.get("entry_id", "")),
		String(target.get("node_id", ""))
	)


func _on_live_sync_discard_jump() -> void:
	if _pending_live_target.is_empty():
		return
	var target := _pending_live_target.duplicate()
	store.discard_edits()
	_refresh_dirty()
	_apply_live_target(
		String(target.get("kind", "")),
		String(target.get("chapter", "")),
		String(target.get("entry_id", "")),
		String(target.get("node_id", ""))
	)


func _on_live_sync_ignore() -> void:
	_pending_live_target.clear()
	if _live_sync_panel != null:
		_live_sync_panel.visible = false


## Called when the in-game Debug Story Workbench wrote chapters back to `res://data/`.
## Reloads cleanly from disk if the currently open chapter was updated and has no unsaved edits.
func on_repo_updated(chapters: Array) -> bool:
	if _kind != "dialogue" or _chapter.is_empty():
		return false
	var matched := false
	for ch: Variant in chapters:
		if String(ch) == _chapter:
			matched = true
			break
	if not matched:
		return false
	if store.is_dirty():
		_set_status("检测到游戏工作台写回了 %s，因插件有未保存修改未自动重载；可点「重新载入」。" % _chapter, false)
		return false
	if not store.reload():
		_show_errors("工作台写回后重新读取失败：")
		return false
	_ids = store.list_ids()
	_hits.clear()
	_fill_id_list()
	_refresh_dirty()
	_refresh_current()
	_set_status("已自动同步工作台写回的最新 %s 章节。" % _chapter, true)
	return true
