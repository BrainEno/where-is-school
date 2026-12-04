extends RefCounted
## Session-only glossary changes. A running exported game can read res:// but cannot
## rewrite its packed locale tables, so edits stay in this overlay until the author
## exports a patch under user:// and applies it to a working tree outside the game.

const PATCH_DIRECTORY := "user://debug_mode/locale_patch"
const FORMAT_VERSION := 1

var _overrides: Dictionary = {}
var _patch_path := ""
var last_error := ""


func changed_keys() -> Array[String]:
	var result: Array[String] = []
	for key: Variant in _overrides.keys():
		result.append(String(key))
	result.sort()
	return result


func text_for(key: String, locale: String) -> String:
	var row: Variant = _overrides.get(key)
	if not row is Dictionary:
		return ""
	return String((row as Dictionary).get(L10n.normalize(locale), ""))


func set_text(key: String, values: Variant) -> bool:
	last_error = ""
	L10n.load_tables()
	if key.strip_edges().is_empty() or not L10n.has_key(key):
		last_error = "未知的术语 Key：%s" % key
		return false
	if not values is Dictionary:
		last_error = "新的名称需要是 {语言: 文本} 的形式。"
		return false
	var incoming: Dictionary = {}
	for raw_locale: Variant in (values as Dictionary).keys():
		var locale_text := String(raw_locale).strip_edges()
		var locale := L10n.normalize(locale_text)
		if locale_text != locale or not L10n.is_supported(locale):
			last_error = "不认识的语言：%s" % locale_text
			return false
		if not L10n.has_key(key, locale):
			last_error = "%s 中不存在术语 Key：%s" % [locale, key]
			return false
		var text := String((values as Dictionary)[raw_locale]).strip_edges()
		if text.is_empty():
			last_error = "「%s」在 %s 里不能是空的。" % [key, locale]
			return false
		if _placeholders(text) != _placeholders(L10n.base_t_for(key, locale)):
			last_error = "「%s」的 %s 占位符与原文不相符。" % [key, locale]
			return false
		incoming[locale] = text
	if incoming.is_empty():
		last_error = "没有要写入的名称。"
		return false
	var candidate := _overrides.duplicate(true)
	var row: Dictionary = candidate.get(key, {})
	for locale: String in incoming.keys():
		var text: String = incoming[locale]
		if text == L10n.base_t_for(key, locale):
			row.erase(locale)
		else:
			row[locale] = text
	if row.is_empty():
		candidate.erase(key)
	else:
		candidate[key] = row
	var problem := _audit(candidate)
	if not problem.is_empty():
		last_error = problem
		return false
	_overrides = candidate
	return true


func _audit(candidate: Dictionary) -> String:
	for key: Variant in candidate.keys():
		var name := String(key)
		var row: Dictionary = candidate[key]
		for locale: String in row.keys():
			var text := String(row[locale]).strip_edges()
			if text.is_empty():
				return "「%s」在 %s 里不能是空的。" % [name, locale]
			if _placeholders(text) != _placeholders(L10n.base_t_for(name, locale)):
				return "「%s」的 %s 占位符与原文不相符。" % [name, locale]
		if not _is_name_key(name):
			continue
		for locale: String in L10n.available_locales():
			var mine := _text_with(name, locale, candidate)
			if mine.is_empty():
				continue
			for other_key: String in L10n.keys(locale):
				if other_key == name or not _is_name_key(other_key):
					continue
				if _text_with(other_key, locale, candidate) == mine:
					return "「%s」和「%s」在 %s 里会读成同一个名字（%s）。" % [
						name, other_key, locale, mine
					]
	return ""


func _is_name_key(key: String) -> bool:
	return key.begins_with("place.") or key.begins_with("prompt.")


func _text_with(key: String, locale: String, candidate: Dictionary) -> String:
	var row: Variant = candidate.get(key)
	if row is Dictionary and (row as Dictionary).has(locale):
		return String((row as Dictionary)[locale])
	return L10n.base_t_for(key, locale)


func _placeholders(value: String) -> Array[String]:
	var result: Array[String] = []
	var cursor := 0
	while true:
		var opening := value.find("{", cursor)
		if opening < 0:
			break
		var closing := value.find("}", opening + 1)
		if closing < 0:
			break
		result.append(value.substr(opening, closing - opening + 1))
		cursor = closing + 1
	return result


func snapshot() -> Dictionary:
	return _overrides.duplicate(true)


func restore(snapshot: Dictionary) -> bool:
	last_error = ""
	var candidate := snapshot.duplicate(true)
	var problem := _audit(candidate)
	if not problem.is_empty():
		last_error = problem
		return false
	_overrides = candidate
	return true


func render_patch() -> Dictionary:
	var strings: Dictionary = {}
	for locale: String in L10n.available_locales():
		var table: Dictionary = {}
		for key: String in changed_keys():
			var value := text_for(key, locale)
			if not value.is_empty():
				table[key] = value
		if not table.is_empty():
			strings[locale] = table
	return {
		"format_version": FORMAT_VERSION,
		"kind": "locale_overlay",
		"created_unix": int(Time.get_unix_time_from_system()),
		"keys": changed_keys().size(),
		"strings": strings,
	}


func patch_path() -> String:
	if _patch_path.is_empty():
		var stem := "locale_patch_%d_%d" % [
			int(Time.get_unix_time_from_system()), Time.get_ticks_usec()
		]
		_patch_path = "%s/%s.json" % [PATCH_DIRECTORY, stem]
		var suffix := 1
		while FileAccess.file_exists(_patch_path):
			_patch_path = "%s/%s_%d.json" % [PATCH_DIRECTORY, stem, suffix]
			suffix += 1
	return _patch_path


## Writes this session's cumulative patch atomically with a same-directory temporary file and backup.
## An empty overlay removes only this session's patch, never another session's pending edits.
func save_patch() -> String:
	last_error = ""
	var target_path := patch_path()
	var absolute_dir := ProjectSettings.globalize_path(PATCH_DIRECTORY)
	var absolute_target := ProjectSettings.globalize_path(target_path)
	var absolute_temp := absolute_target + ".tmp"
	var absolute_backup := absolute_target + ".bak"
	var make_error := DirAccess.make_dir_recursive_absolute(absolute_dir)
	if make_error != OK and not DirAccess.dir_exists_absolute(absolute_dir):
		last_error = "无法创建修改文件目录：%s（%s）" % [PATCH_DIRECTORY, error_string(make_error)]
		return ""
	if _overrides.is_empty():
		if FileAccess.file_exists(absolute_target):
			var remove_error := DirAccess.remove_absolute(absolute_target)
			if remove_error != OK:
				last_error = "无法清除已撤销的修改文件：%s" % error_string(remove_error)
				return ""
		return ""
	if FileAccess.file_exists(absolute_temp):
		DirAccess.remove_absolute(absolute_temp)
	var file := FileAccess.open(absolute_temp, FileAccess.WRITE)
	if file == null:
		last_error = "无法写入修改文件临时文件：%s" % error_string(FileAccess.get_open_error())
		return ""
	file.store_string(JSON.stringify(render_patch(), "\t", false))
	file.flush()
	var write_error := file.get_error()
	file.close()
	if write_error != OK:
		DirAccess.remove_absolute(absolute_temp)
		last_error = "修改文件写入不完整：%s" % error_string(write_error)
		return ""
	var had_target := FileAccess.file_exists(absolute_target)
	if FileAccess.file_exists(absolute_backup):
		DirAccess.remove_absolute(absolute_backup)
	if had_target:
		var backup_error := DirAccess.rename_absolute(absolute_target, absolute_backup)
		if backup_error != OK:
			DirAccess.remove_absolute(absolute_temp)
			last_error = "无法副本旧修改文件：%s" % error_string(backup_error)
			return ""
	var publish_error := DirAccess.rename_absolute(absolute_temp, absolute_target)
	if publish_error != OK:
		if had_target:
			DirAccess.rename_absolute(absolute_backup, absolute_target)
		DirAccess.remove_absolute(absolute_temp)
		last_error = "无法发布新修改文件：%s" % error_string(publish_error)
		return ""
	if had_target:
		var cleanup_error := DirAccess.remove_absolute(absolute_backup)
		if cleanup_error != OK:
			push_warning("DebugGlossaryOverlay: old patch backup remains at %s" % absolute_backup)
	return target_path
