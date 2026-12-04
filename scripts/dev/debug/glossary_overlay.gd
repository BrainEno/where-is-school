extends RefCounted
## The author's overlay layer for interface strings: what the debug tools change, and how it
## gets back to the shipped locale tables without ever touching a player's copy (#395
## developer mode, glossary editor).
##
## `L10n` answers from `data/locale/*.json`, which is the game's own content and not
## writable at runtime. This file is the one place that says "for this run, this key reads
## this instead", and the one place that can turn the accumulated changes into a patch a
## person (or `tools/authoring`) can apply to those files. It is therefore:
##
## - **per-session and in memory**: nothing is written until the author exports a patch, so
##   a crashed run cannot leave half-applied text in the game's content;
## - **key-based, never node-based**: a change names a `L10n` key (`place.gym`,
##   `prompt.door_try`), so editing one object cannot move a label on another one that
##   happens to share a node name;
## - **bilingual**: `set()` requires the key to exist in every supported table, and refuses
##   a value that would leave one language without one - the parity rule
##   `L10n._compare_keys()` enforces at load time is enforced here at write time;
## - **reversible**: `revert()` restores the shipped string for one key, `reset()` drops
##   the whole overlay.
##
## What it deliberately does **not** do: write `res://data/locale/*.json`. A runtime that
## rewrites its own content cannot be trusted to have done it correctly, and a player's
## package must stay read-only. `render_patch()` produces the exact JSON
## `python3 tools/authoring/apply_locale_patch.py` writes, and `tools/authoring/README.zh-CN.md`
## documents the round trip.

## Where `render_patch()` expects the file to go, relative to the repository root. The
## debug panel shows this path so the author knows what to save.
const PATCH_DIRECTORY := "user://debug_mode/locale_patch"
const FORMAT_VERSION := 1

## `{ key: { locale: text } }` - the same shape `L10n`'s tables use for `strings`, so a
## patch is a subtree of the file it patches.
var _overrides := {}
var _problem := ""
## Last thing that went wrong; cleared by the next successful call. Both the panel and the
## headless test read it, so a refusal is never silent.
var last_error := ""


## Whether this key has been changed in this session.
func changed(key: String) -> bool:
	return _overrides.has(key)


## Every key this overlay changes, sorted, so a panel and a patch are in the same order.
func changed_keys() -> Array[String]:
	var result: Array[String] = []
	for key: Variant in _overrides.keys():
		result.append(String(key))
	result.sort()
	return result


## What `key` reads in `locale` with this overlay applied, or `""` when the layer has
## nothing to say about it. `L10n.t_for` is the shipped answer; callers try this first and
## fall back to it, which is what makes the overlay additive.
func text_for(key: String, locale: String) -> String:
	var row: Variant = _overrides.get(key)
	if not row is Dictionary:
		return ""
	return String((row as Dictionary).get(L10n.normalize(locale), ""))


## Changes `key` in every supported language at once - the common case, where the author is
## fixing one name and wants it fixed everywhere. `values` may also be keyed by locale
## (`{"zh-CN": "...", "en": "..."}`), and each language present is set on its own; a
## language the author leaves out keeps what it had.
##
## Refused, with `last_error` set and nothing changed, when: the key is unknown to `L10n`
## (a typo must not create a key no table will ever answer); a value is blank or still
## holds its `{placeholder}`s; a key would end up without text in a language that ships it;
## or two keys would become indistinguishable in one language - which is exactly the
## audience-facing bug this tool exists to fix, so it must not be how it introduces one.
func set_text(key: String, values: Variant) -> bool:
	last_error = ""
	L10n.load_tables()
	if key.strip_edges().is_empty() or not L10n.has_key(key):
		last_error = "未知的术语 Key：%s" % key
		return false
	if not values is Dictionary:
		last_error = "新的名称必须是 {语言: 文本} 的形式。"
		return false
	var incoming: Dictionary = {}
	for locale: Variant in (values as Dictionary).keys():
		var code := L10n.normalize(String(locale))
		# `normalize` falls back to the default locale for anything it does not know, so asking
		# "is this supported?" about its answer would always say yes. The spelling is checked
		# first, which is what makes a typo a refusal instead of an edit to `en`.
		if String(locale).strip_edges() != code or not L10n.is_supported(code):
			last_error = "不认识的语言：%s" % String(locale)
			return false
		var text := String((values as Dictionary)[locale]).strip_edges()
		if text.is_empty():
			last_error = "「%s」在 %s 里不能是空的。" % [key, code]
			return false
		incoming[code] = text
	if incoming.is_empty():
		last_error = "没有要写入的名称。"
		return false
	var candidate := _overrides.duplicate(true)
	var row: Dictionary = candidate.get(key, {})
	for code: String in incoming.keys():
		var text: String = incoming[code]
		var shipped := L10n.t_for(key, code)
		if text == shipped:
			row.erase(code)
		else:
			row[code] = text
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


## Gives one key its shipped text back in one language, or in every language when `locale`
## is empty. Returns whether anything changed.
func revert(key: String, locale: String = "") -> bool:
	last_error = ""
	if not _overrides.has(key):
		return false
	if locale.is_empty():
		_overrides.erase(key)
		return true
	var row: Dictionary = _overrides[key]
	row.erase(L10n.normalize(locale))
	if row.is_empty():
		_overrides.erase(key)
	return true


## Drops every change. The shipped text is what the game reads again, which is what makes
## "close the panel without exporting" safe.
func reset() -> void:
	_overrides = {}
	last_error = ""


## The whole overlay as one comparable value, for a test or a dirty-check.
func snapshot() -> Dictionary:
	return _overrides.duplicate(true)


## The patch to apply to `data/locale/`: the same shape as a locale file's `strings`, per
## language, plus the provenance a human reviewer needs. Nothing is written here - a tool
## outside the game writes it (`tools/authoring/apply_locale_patch.py --write`), after the
## author has looked at it.
func render_patch() -> Dictionary:
	var strings := {}
	for locale: String in L10n.available_locales():
		var table := {}
		for key: String in changed_keys():
			var text := text_for(key, locale)
			if not text.is_empty():
				table[key] = text
		if not table.is_empty():
			strings[locale] = table
	return {
		"format_version": FORMAT_VERSION,
		"kind": "locale_overlay",
		"created_unix": int(Time.get_unix_time_from_system()),
		"keys": changed_keys().size(),
		"strings": strings,
	}


## Where the author should be told to put the patch. Not created until a patch is saved.
func patch_path() -> String:
	return "%s/locale_patch_%d.json" % [
		PATCH_DIRECTORY, int(Time.get_unix_time_from_system())
	]


## Writes `render_patch()` to `patch_path()`. Returns the path, or `""` with `last_error`
## set - an unwritable directory is a real answer, not a reason to claim success.
func save_patch() -> String:
	last_error = ""
	if _overrides.is_empty():
		last_error = "还没有改动，没有可导出的术语补丁。"
		return ""
	if DirAccess.make_dir_recursive_absolute(PATCH_DIRECTORY) != OK \
			and not DirAccess.dir_exists_absolute(PATCH_DIRECTORY):
		last_error = "无法创建目录：%s" % PATCH_DIRECTORY
		return ""
	var path := patch_path()
	var file := FileAccess.open(path, FileAccess.WRITE)
	if file == null:
		last_error = "无法写入：%s（%s）" % [path, error_string(FileAccess.get_open_error())]
		return ""
	file.store_string(JSON.stringify(render_patch(), "\t", false))
	file.close()
	return path


## The rules `set_text` refuses on, applied to a whole candidate overlay so a refusal can
## never leave a half-applied state behind. `""` means the candidate is safe.
func _audit(candidate: Dictionary) -> String:
	for key: Variant in candidate.keys():
		var name := String(key)
		var row: Dictionary = candidate[key]
		for locale: String in row.keys():
			var text := String(row[locale]).strip_edges()
			if text.is_empty():
				return "「%s」在 %s 里不能是空的。" % [name, locale]
			if _has_placeholder(text):
				return "「%s」的 %s 里还有 {占位符}，游戏会把它们原样显示出来。" % [name, locale]
		# A name must identify one thing: two different keys reading the same words in the same
		# language is the defect, not the fix. The comparison is against every shipped key as well
		# as the other changed ones, so renaming a room to a neighbour's name is refused too.
		for locale: String in L10n.available_locales():
			var mine := _text_with(name, locale, candidate)
			if mine.is_empty():
				continue
			for other_key: String in L10n.keys(locale):
				if other_key == name:
					continue
				if _text_with(other_key, locale, candidate) == mine:
					return "「%s」和「%s」在 %s 里会读成同一个名字（%s）。" % [
						name, other_key, locale, mine
					]
	return ""


## What `key` would read under a candidate overlay: its own change if it has one, else the
## shipped text.
func _text_with(key: String, locale: String, candidate: Dictionary) -> String:
	var row: Variant = candidate.get(key)
	if row is Dictionary and (row as Dictionary).has(locale):
		return String((row as Dictionary)[locale])
	return L10n.t_for(key, locale)


func _has_placeholder(text: String) -> bool:
	var open := text.find("{")
	if open < 0:
		return false
	return text.find("}", open + 1) > open + 1
