extends CanvasLayer

const OverlayScript := preload("res://scripts/debug/debug_glossary_overlay.gd")
const GlossaryContext := preload("res://scripts/debug/debug_glossary_context.gd")
## The glossary (Phase E): edits the localization keys used by the shipped game.
## In a development run, changes are a live in-memory overlay and are exported to a
## per-session patch in user://; the game never tries to rewrite its packed res:// data.
## A separate repository tool validates and applies that patch. Tests may inject a
## private writable data root to exercise the legacy file-backed test adapter without
## ever mutating the repository's own locale tables.

const STATUS_HINT := "选一个键编辑；改动立即用于本次运行，保存会导出修改文件，不会改写游戏包。"

var _root: String = ""
var _panel: PanelContainer
var _search: LineEdit
var _location_label: Label
var _location_filter: CheckButton
var _key_context_label: Label
var _list: ItemList
var _editors: VBoxContainer
var _undo_button: Button
var _status: Label
var _locales: Array[String] = []
var _keys: Array[String] = []
var _tables: Dictionary = {}
var _current_key: String = ""
var _original: Dictionary = {}
var _undo_snapshot: Dictionary = {}
var _overlay: RefCounted = null
var _overlay_undo_snapshot: Dictionary = {}
var _has_overlay_undo := false
var _location_context: Dictionary = {}
var _location_key_set: Dictionary = {}


## Tests point this at a private writable copy; production leaves it empty to use the patch overlay.
func set_data_root(path: String) -> void:
	_root = path
	if _root.is_empty():
		_ensure_overlay()
	else:
		L10n.set_overlay(null)


func _ensure_overlay() -> void:
	if _overlay == null:
		_overlay = OverlayScript.new()
	L10n.set_overlay(_overlay)


func _exit_tree() -> void:
	if _overlay != null:
		L10n.set_overlay(null)


func _ready() -> void:
	if _root.is_empty():
		_ensure_overlay()
	name = "DebugGlossary"
	layer = 46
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
		reload_model()
		_status.text = STATUS_HINT
		_select_key(_current_key)


func _path_for(locale: String) -> String:
	if _root.is_empty():
		return L10n.table_path(locale)
	return _root.path_join(locale + ".json")


func get_overlay() -> RefCounted:
	if _root.is_empty():
		_ensure_overlay()
	return _overlay


func location_context_keys() -> Array[String]:
	var out: Array[String] = []
	for k: Variant in _location_context.get("keys", []):
		out.append(String(k))
	return out


func _refresh_location_context() -> void:
	var scene := get_tree().current_scene if get_tree() != null else null
	_location_context = GlossaryContext.collect_location_context(scene)
	_location_key_set.clear()
	for k: Variant in _location_context.get("keys", []):
		_location_key_set[String(k)] = true
	if _location_label != null:
		var loc_id := String(_location_context.get("location_id", ""))
		var loc_name := String(_location_context.get("location_name", ""))
		var blds: Array = _location_context.get("buildings", [])
		var bld_text := (" · 建筑：%s" % "、".join(blds.slice(0, 6))) if not blds.is_empty() else ""
		_location_label.text = "当前地点：%s (%s)%s · 关联键 %d 个" % [
			loc_name if not loc_name.is_empty() else "（未知）",
			loc_id if not loc_id.is_empty() else "-",
			bld_text,
			_location_key_set.size(),
		]


## Re-reads every locale file into the in-memory model and refreshes the key list.
func reload_model() -> void:
	if _root.is_empty():
		_ensure_overlay()
	_refresh_location_context()
	_locales.clear()
	_tables.clear()
	var directory := DirAccess.open(_root if not _root.is_empty() else "res://data/locale")
	if directory != null:
		for file_name in directory.get_files():
			if file_name.ends_with(".json"):
				_locales.append(file_name.trim_suffix(".json"))
	_locales.sort()
	if _locales.is_empty():
		_locales = [L10n.current]
	for locale: String in _locales:
		var parsed: Variant = _read_table(locale)
		if parsed is Dictionary:
			# The file is a document (format_version, locale, name, strings); the
			# glossary edits the strings table inside it, never the wrapper.
			var wrapper: Dictionary = parsed
			var strings: Variant = wrapper.get("strings", {})
			_tables[locale] = strings if strings is Dictionary else {}
	var key_set := {}
	for locale: String in _locales:
		var table: Dictionary = _tables.get(locale, {})
		for key: String in table:
			key_set[key] = true
	_keys.clear()
	for key: String in key_set:
		_keys.append(key)
	_keys.sort()
	_fill_list(_search.text)


func _read_table(locale: String) -> Variant:
	var path := _path_for(locale)
	if not FileAccess.file_exists(path):
		return {}
	var file := FileAccess.open(path, FileAccess.READ)
	if file == null:
		return {}
	var parsed: Variant = JSON.parse_string(file.get_as_text())
	return parsed if parsed is Dictionary else {}


func get_value(key: String, locale: String) -> String:
	if _root.is_empty() and _overlay != null:
		var replacement := String(_overlay.call("text_for", key, locale))
		if not replacement.is_empty():
			return replacement
	if not _tables.has(locale):
		return ""
	var table: Dictionary = _tables[locale]
	return String(table.get(key, ""))


func has_value(key: String, locale: String) -> bool:
	return _tables.has(locale) and (_tables[locale] as Dictionary).has(key)


func _fill_list(filter: String) -> void:
	var needle := filter.strip_edges().to_lower()
	var only_local := _location_filter != null and _location_filter.button_pressed
	_list.clear()
	var local_keys: Array[String] = []
	var other_keys: Array[String] = []
	for key: String in _keys:
		var is_local := _location_key_set.has(key)
		if only_local and not is_local:
			continue
		if not needle.is_empty() and not (needle in key.to_lower()):
			continue
		if is_local:
			local_keys.append(key)
		else:
			other_keys.append(key)
	for key: String in local_keys:
		var index := _list.add_item("[本地点] %s" % key)
		_list.set_item_metadata(index, key)
	for key: String in other_keys:
		var index := _list.add_item(key)
		_list.set_item_metadata(index, key)


func _on_item_selected(index: int) -> void:
	_select_key(String(_list.get_item_metadata(index)))


func _select_key(key: String) -> void:
	_current_key = key
	for child in _editors.get_children():
		# Immediate free: rebuilt rows must never coexist with the old ones for a
		# frame, or a caller holding the previous editor would touch a dead node.
		child.free()
	_original.clear()
	if _key_context_label != null:
		_key_context_label.text = GlossaryContext.format_key_context(key, _location_context)
	if key.is_empty():
		return
	_original = {}
	for locale: String in _locales:
		var row := HBoxContainer.new()
		var name_label := Label.new()
		name_label.text = locale
		name_label.custom_minimum_size = Vector2(70, 0)
		row.add_child(name_label)
		var editor := LineEdit.new()
		editor.name = "Value_%s" % locale
		editor.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		editor.text = get_value(key, locale)
		if not has_value(key, locale):
			editor.placeholder_text = "（此语言暂无此键）"
		row.add_child(editor)
		_editors.add_child(row)
		_original[locale] = get_value(key, locale)
	_undo_button.disabled = true


func _collect_edits() -> Dictionary:
	var edits := {}
	for locale: String in _locales:
		var editor: LineEdit = null
		for row in _editors.get_children():
			if row.get_child_count() >= 2 and String(row.get_child(0).text) == locale:
				editor = row.get_child(1) as LineEdit
		if editor != null:
			var text: String = editor.text
			if text != String(_original.get(locale, "")):
				edits[locale] = text
	return edits


## Saves every changed language in one two-phase pass: stage every file first,
## only then move them into place - so a failure in the second language cannot
## leave the first one already changed.
func save() -> void:
	var edits := _collect_edits()
	if edits.is_empty():
		_status.text = "没有改动。"
		return
	if _root.is_empty():
		_save_overlay_edits(edits)
		return
	var staged: Array[Dictionary] = []
	for locale: String in edits:
		var path := _path_for(locale)
		var error := _stage_key(path, locale, String(edits[locale]))
		if error != OK:
			_discard_staged(staged)
			_status.text = "保存失败（%s）：%s —— 文件未改动，编辑框保留你的输入，可重试。" % [
				locale, error_name(error)
			]
			return
		staged.append({"tmp": path + ".tmp", "path": path, "locale": locale})
	for entry: Dictionary in staged:
		var move_error := DirAccess.rename_absolute(entry["tmp"], entry["path"])
		if move_error != OK:
			_status.text = "保存失败（写入 %s）：%s —— 已停止，未完成的改动不落盘。" % [
				entry["locale"], error_name(move_error)
			]
			return
	_undo_snapshot = {}
	for locale: String in _original:
		_undo_snapshot[locale] = String(_original[locale])
	reload_model()
	_select_key(_current_key)
	_undo_button.disabled = false
	_status.text = "已保存 %d 个语言的「%s」。" % [edits.size(), _current_key]
	_reload_live_tables()


func _save_overlay_edits(edits: Dictionary) -> void:
	_ensure_overlay()
	var previous: Dictionary = _overlay.call("snapshot")
	if not bool(_overlay.call("set_text", _current_key, edits)):
		_status.text = String(_overlay.get("last_error"))
		return
	L10n.set_overlay(_overlay)
	var patch_path := String(_overlay.call("save_patch"))
	var error_text := String(_overlay.get("last_error"))
	if patch_path.is_empty() and not error_text.is_empty():
		_overlay.call("restore", previous)
		L10n.set_overlay(_overlay)
		_status.text = "修改文件保存失败：%s。输入仍保留，可重试。" % error_text
		return
	_overlay_undo_snapshot = previous
	_has_overlay_undo = true
	reload_model()
	_select_key(_current_key)
	_undo_button.disabled = false
	_reload_live_tables()
	if patch_path.is_empty():
		_status.text = "本次改动已撤销；已清除这次生成的文件。"
	else:
		var absolute_patch_path := ProjectSettings.globalize_path(patch_path)
		_status.text = (
			"本次运行已生效。修改记录：%s\n"
			+ "复制到项目目录工作树后运行：python3 tools/authoring/apply_locale_patch.py \"%s\""
			+ "；先预检，确认后追加 --write。"
		) % [absolute_patch_path, absolute_patch_path]


func _undo_overlay_edits() -> void:
	if not _has_overlay_undo or _overlay == null:
		return
	var current: Dictionary = _overlay.call("snapshot")
	if not bool(_overlay.call("restore", _overlay_undo_snapshot)):
		_status.text = "撤销失败：%s" % String(_overlay.get("last_error"))
		return
	L10n.set_overlay(_overlay)
	var patch_path := String(_overlay.call("save_patch"))
	var error_text := String(_overlay.get("last_error"))
	if patch_path.is_empty() and not error_text.is_empty():
		_overlay.call("restore", current)
		L10n.set_overlay(_overlay)
		_status.text = "撤销失败，修改记录未更新：%s" % error_text
		return
	_overlay_undo_snapshot.clear()
	_has_overlay_undo = false
	reload_model()
	_select_key(_current_key)
	_undo_button.disabled = true
	_reload_live_tables()
	_status.text = "已撤销上次改动；本次运行中的术语已恢复。"


func _stage_key(path: String, locale: String, value: String) -> Error:
	var text := _read_text(path)
	if text.is_empty() and not FileAccess.file_exists(path):
		return ERR_FILE_NOT_FOUND
	var replaced := _replace_line(text, _current_key, value)
	if replaced.is_empty():
		return ERR_DOES_NOT_EXIST
	var tmp := path + ".tmp"
	var file := FileAccess.open(tmp, FileAccess.WRITE)
	if file == null:
		return FileAccess.get_open_error()
	file.store_string(replaced)
	file.flush()
	if file.get_error() != OK:
		return file.get_error()
	return OK


func _discard_staged(staged: Array[Dictionary]) -> void:
	for entry: Dictionary in staged:
		if FileAccess.file_exists(entry["tmp"]):
			DirAccess.remove_absolute(entry["tmp"])


func _read_text(path: String) -> String:
	if not FileAccess.file_exists(path):
		return ""
	var file := FileAccess.open(path, FileAccess.READ)
	return file.get_as_text() if file != null else ""


## One line, one key: the line keeps its original indentation and position, only
## the value is rewritten as JSON, so formatting, key order and every other line
## stay byte-identical. A key this language does not have is refused rather than
## silently appended - adding keys is an authoring decision, not a runtime one.
func _replace_line(text: String, key: String, value: String) -> String:
	var escaped := JSON.stringify(key)
	var needle := escaped + ":"
	var lines := text.split("\n")
	for index in lines.size():
		var line := lines[index]
		var trimmed := line.strip_edges()
		if trimmed.begins_with(needle):
			var indent := line.substr(0, line.length() - trimmed.length())
			var had_comma := trimmed.ends_with(",")
			lines[index] = indent + escaped + ": " + JSON.stringify(value) + ("," if had_comma else "")
			return "\n".join(lines)
	return ""


## Production reload: L10n re-reads the real tables and Loc tells the running game
## to repaint. Injected (test) roots only refresh the in-memory model - the game's
## real tables are deliberately left alone.
func _reload_live_tables() -> void:
	if _root.is_empty():
		_ensure_overlay()
		L10n.load_tables()
		var loc := get_tree().root.get_node_or_null(^"Loc")
		if loc != null:
			loc.locale_changed.emit(L10n.current)


func undo() -> void:
	if _root.is_empty():
		_undo_overlay_edits()
		return
	if _undo_snapshot.is_empty():
		return
	var restore := {}
	for locale: String in _undo_snapshot:
		if get_value(_current_key, locale) != String(_undo_snapshot[locale]):
			restore[locale] = String(_undo_snapshot[locale])
	if restore.is_empty():
		_status.text = "没有可撤销的内容。"
		return
	for locale: String in restore:
		var path := _path_for(locale)
		var text := _read_text(path)
		var replaced := _replace_line(text, _current_key, String(restore[locale]))
		if replaced.is_empty():
			_status.text = "撤销失败（%s 找不到该键）。" % locale
			return
		var file := FileAccess.open(path, FileAccess.WRITE)
		if file == null:
			_status.text = "撤销失败（写入 %s）：%s" % [locale, error_name(FileAccess.get_open_error())]
			return
		file.store_string(replaced)
	_undo_snapshot.clear()
	_undo_button.disabled = true
	reload_model()
	_select_key(_current_key)
	_status.text = "已撤销「%s」的改动。" % _current_key
	_reload_live_tables()


func error_name(code: Error) -> String:
	return (
		"写入被拒"
		if code == ERR_FILE_CANT_OPEN
		else "找不到文件" if code == ERR_FILE_NOT_FOUND else "键不存在" if code == ERR_DOES_NOT_EXIST else str(code)
	)


func _build_ui() -> void:
	_panel = PanelContainer.new()
	_panel.name = "GlossaryBox"
	_panel.position = Vector2(12, 150)
	_panel.custom_minimum_size = Vector2(560, 480)
	_panel.mouse_filter = Control.MOUSE_FILTER_STOP
	add_child(_panel)
	var column := VBoxContainer.new()
	_panel.add_child(column)

	var header := HBoxContainer.new()
	column.add_child(header)
	var title := Label.new()
	title.text = "术语表（本次运行即时显示；保存为修改文件）"
	title.add_theme_color_override(&"font_color", Palette.DEBUG_TITLE)
	title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	header.add_child(title)
	var close := Button.new()
	close.text = "关闭"
	close.pressed.connect(func() -> void: set_shown(false))
	header.add_child(close)

	_location_label = Label.new()
	_location_label.name = "LocationContextLabel"
	_location_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_location_label.add_theme_font_size_override(&"font_size", 11)
	_location_label.add_theme_color_override(&"font_color", Palette.DEBUG_STRIP)
	_location_label.text = "当前地点：-"
	column.add_child(_location_label)

	var filter_row := HBoxContainer.new()
	column.add_child(filter_row)
	_search = LineEdit.new()
	_search.name = "Search"
	_search.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_search.placeholder_text = "搜索键名，如 place. / prompt. / journal."
	_search.text_changed.connect(_fill_list)
	filter_row.add_child(_search)
	_location_filter = CheckButton.new()
	_location_filter.name = "LocationFilterToggle"
	_location_filter.text = "仅看本地点"
	_location_filter.button_pressed = false
	_location_filter.toggled.connect(func(_on: bool) -> void: _fill_list(_search.text))
	filter_row.add_child(_location_filter)

	var split := HBoxContainer.new()
	split.size_flags_vertical = Control.SIZE_EXPAND_FILL
	column.add_child(split)

	_list = ItemList.new()
	_list.name = "KeyList"
	_list.custom_minimum_size = Vector2(220, 0)
	_list.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_list.item_selected.connect(_on_item_selected)
	split.add_child(_list)

	var right_col := VBoxContainer.new()
	right_col.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	right_col.size_flags_vertical = Control.SIZE_EXPAND_FILL
	split.add_child(right_col)

	_key_context_label = Label.new()
	_key_context_label.name = "KeyContextLabel"
	_key_context_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_key_context_label.add_theme_font_size_override(&"font_size", 11)
	_key_context_label.add_theme_color_override(&"font_color", Palette.ACCENT)
	_key_context_label.text = "选择键名可查看本地点关联节点与资源路径。"
	right_col.add_child(_key_context_label)

	_editors = VBoxContainer.new()
	_editors.name = "Editors"
	_editors.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_editors.size_flags_vertical = Control.SIZE_EXPAND_FILL
	right_col.add_child(_editors)

	var actions := HBoxContainer.new()
	column.add_child(actions)
	var save_button := Button.new()
	save_button.text = "保存 / 导出修改文件"
	save_button.pressed.connect(save)
	actions.add_child(save_button)
	_undo_button = Button.new()
	_undo_button.text = "撤销上次保存"
	_undo_button.disabled = true
	_undo_button.pressed.connect(undo)
	actions.add_child(_undo_button)

	_status = Label.new()
	_status.name = "Status"
	_status.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_status.add_theme_font_size_override(&"font_size", 12)
	column.add_child(_status)
