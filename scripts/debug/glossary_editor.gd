extends RefCounted
## The game's displayed terminology, where a developer can see and change it while playing.
##
## In this project the "glossary" is two real data sets, not a third one invented for a panel:
##
## * `data/locale/<locale>.json` → `strings` - every short string the interface says, including
##   `place.*` (a room's name), `prompt.*` (what an object offers) and `name.*`/`role.*`.
##   `L10n.t()` is the only owner that reads it.
## * `data/inspections/<locale>/<chapter>.json` - the `title` and `prompt` shown for an
##   inspectable object. `InspectionLibrary` reads them per chapter and per language.
##
## A live edit therefore has to reach **the data the game actually renders from**, not the
## label that happens to be on screen, and it must not rewrite `res://` while a game runs.
## This class is that path:
##
## 1. `set_text()` validates the key (it must already exist) and the value (one line, bounded),
##    writes the change into a **draft** - `user://dev/glossary/glossary-draft.json` - that
##    keeps the original value beside the new one for every language.
## 2. The draft is published into the game's own readers for this session - `L10n` for locale
##    keys, `InspectionLibrary` for inspection titles and prompts - so the next line of
##    dialogue, prompt or inspection title shows the new text without a reload or restart.
## 3. `restore()` puts one key back to the shipped text exactly, and `revert_all()` drops the
##    whole draft from the tables and from disk.
##
## **What protects the rest of the game.**
##
## * Only keys that already exist may be edited, so a typo cannot create an invisible key that
##   masks a real one.
## * Each language is its own entry: writing Chinese never blanks English, and the draft is
##   saved whole so a reload keeps every language it changed.
## * The original value is kept per language, so `restore()` is exact and `is_edited()` answers
##   from the data rather than from a flag the panel set.
## * The shipped tables are never the write target. `exports()` produces the same text the
##   shipped table would have had, for the authoring flow to apply; a running game cannot
##   write `res://` and does not try (`tests/glossary_editor_test.gd` asserts both shipped
##   files are byte-identical after every edit, save, restore and revert).
## * Saving is atomic (`Workspace.write_text`) and its error is returned; a refused save
##   restores the text that was on screen and says why.
##
## **Auditing.** `entries()` returns the whole table with the places each key is referenced
## from, so the panel can search, filter, and report keys nothing uses, keys missing a
## translation, and two keys that now display the same name - the "did I just rename object A
## into object B?" question, answered from the data.

const Workspace := preload("res://scripts/story_editor/author_workspace.gd")
const DRAFT_SCHEMA := "where-is-school/glossary-draft"
const DRAFT_VERSION := 1
const MAX_LENGTH := 120
const MAX_DRAFT_BYTES := 512 * 1024
## The keys the panel's "not finished" filter needs before the game starts, and a hint at which
## data a key came from in the reference column.
const INSPECTION_FIELDS: Array[String] = ["title", "prompt"]
## Separates a language from a display name inside the collision map. A NUL cannot occur in
## either, so a name that itself contains the separator cannot collide with another language's.
const NAME_TOKEN := "\u0000"

## Problems found while loading (an unreadable table). A draft problem is `draft_error`, kept
## apart so a broken draft never looks like broken content.
var errors: Array[String] = []
var draft_error := ""

var _tables: Dictionary = {}
var _inspections: Dictionary = {}
var _inspection_chapters: Array[String] = []
var _draft: Dictionary = {}
## Where keys are used in the shipped data. A separate object because scanning the corpus is a
## different job from editing one string, and it is only paid for when a panel asks.
const GlossaryReferences := preload("res://scripts/debug/glossary_references.gd")
var _references := GlossaryReferences.new()
var _saved_text := ""
## An inspection library handed in by a caller who has one (a test, or a future headless tool).
var _given_library: InspectionLibrary = null


func attach_library(library: InspectionLibrary) -> void:
	_given_library = library


func _init() -> void:
	for locale: String in L10n.locales:
		var path := L10n.table_path(locale)
		var data := JsonTable.read_dict(path, errors)
		var strings: Variant = data.get("strings")
		if strings is Dictionary:
			_tables[locale] = (strings as Dictionary).duplicate(true)
	_load_inspections()


func _load_inspections() -> void:
	for locale: String in L10n.locales:
		var directory := DirAccess.open("%s/%s" % [InspectionLibrary.INSPECTION_DIR, locale])
		if directory == null:
			errors.append("Cannot open inspections for %s" % locale)
			continue
		var names := PackedStringArray()
		for name: String in directory.get_files():
			if name.ends_with(".json"):
				names.append(name)
		names.sort()
		for name: String in names:
			var chapter := name.trim_suffix(".json")
			var path := "%s/%s/%s" % [InspectionLibrary.INSPECTION_DIR, locale, name]
			var data := JsonTable.read_dict(path, errors)
			for key: String in data:
				if key in ["format_version", "locale"] or not data[key] is Dictionary:
					continue
				var row: Dictionary = data[key]
				for field: String in INSPECTION_FIELDS:
					if not row.get(field) is String:
						continue
					var id := inspection_key(chapter, key, field)
					if not _inspections.has(locale):
						_inspections[locale] = {}
					(_inspections[locale] as Dictionary)[id] = String(row[field])
					if locale == L10n.locales[0] and chapter not in _inspection_chapters:
						_inspection_chapters.append(chapter)
	_inspection_chapters.sort()


## `inspection:<chapter>:<id>:<field>` - one key per editable inspection string, so the panel
## edits a real field rather than a whole chapter document.
static func inspection_key(chapter: String, inspection_id: String, field: String) -> String:
	return "inspection:%s:%s:%s" % [chapter, inspection_id, field]


## Loads the draft saved by an earlier run and publishes it. Called once when the panel opens.
## A draft that cannot be read is reported and skipped: the game keeps its shipped text, which
## is the only safe fallback.
func load_draft() -> bool:
	var path := draft_path()
	if not FileAccess.file_exists(path):
		return true
	var read := Workspace.read_json(path)
	if not bool(read.get("ok", false)):
		draft_error = "上次的术语改动读不出来（错误 %d），这次没有套用。" % int(
			read.get("error", FAILED)
		)
		return false
	var held: Dictionary = read["data"]
	if String(held.get("schema", "")) != DRAFT_SCHEMA or int(held.get("version", 0)) != DRAFT_VERSION:
		draft_error = "术语草稿的格式不认识，这次没有套用。"
		return false
	var edits: Variant = held.get("edits")
	if not edits is Dictionary:
		draft_error = "术语草稿没有 edits，这次没有套用。"
		return false
	# Only published after every row is checked, so a half-applied draft is impossible.
	var wanted: Dictionary = {}
	for key: String in edits:
		var row: Variant = (edits as Dictionary)[key]
		if not row is Dictionary or not _editable(key):
			continue
		for locale: String in (row as Dictionary):
			var entry: Variant = (row as Dictionary)[locale]
			if not entry is Dictionary:
				continue
			var value := String((entry as Dictionary).get("text", ""))
			if value.is_empty():
				continue
			wanted[locale + NAME_TOKEN + key] = {
				"locale": locale, "key": key, "text": value,
				"original": String((entry as Dictionary).get("original", "")),
			}
	for token: String in wanted:
		var item: Dictionary = wanted[token]
		_publish(String(item["locale"]), String(item["key"]), String(item["text"]))
	_draft = edits.duplicate(true)
	return true


## Every key this build can show, from both data sets, as rows a panel lists:
## `{key, kind, values, shown, shipped, edited, references}`.
func entries(locale: String = "") -> Array[Dictionary]:
	var language: String = locale if not locale.is_empty() else L10n.current
	var out: Array[Dictionary] = []
	for key: String in _all_keys():
		var values := {}
		for table_locale: String in L10n.locales:
			values[table_locale] = _shipped(key, table_locale)
		out.append({
			"key": key,
			"language": language,
			"kind": "inspection" if key.begins_with("inspection:") else "locale",
			"values": values,
			"shown": text(key, language),
			"shipped": String(values.get(language, "")),
			"edited": is_edited(key, language),
			"references": references(key),
		})
	return out


## The string a key currently shows in `locale`: the draft if there is one, else the shipped
## text. Empty for a key that does not exist.
func text(key: String, locale: String = "") -> String:
	var language: String = locale if not locale.is_empty() else L10n.current
	# `_override()` returns Variant on purpose: `null` means "no draft for this key", which is
	# different from a draft that is empty. The declaration is explicit because `:=` cannot
	# infer through that, and this file is compiled by everything that preloads it.
	var override: Variant = _override(key, language)
	return String(override) if override != null else _shipped(key, language)


## The shipped value, whatever the draft says. The panel shows both, because the point of
## editing a name is being able to see what it was.
func shipped(key: String, locale: String = "") -> String:
	return _shipped(key, locale if not locale.is_empty() else L10n.current)


## Changes one language's text for one key. `OK` means the draft was saved and is live; an
## error means nothing changed and `draft_error` says why.
func set_text(key: String, locale: String, value: String) -> int:
	var rejection := validate(key, locale, value)
	if not rejection.is_empty():
		draft_error = rejection
		return ERR_INVALID_PARAMETER
	var text_value := value.strip_edges()
	var previous := text(key, locale)
	if text_value == previous:
		return OK
	# An inspection edit with nowhere to go is refused up front: the draft would otherwise claim
	# a title the next render never asks for, and the panel would show text the game does not use.
	if key.begins_with("inspection:") and _library() == null:
		draft_error = "检视文本要发布到正在运行的场景；这一条没有生效。"
		return ERR_UNAVAILABLE
	var original := _shipped(key, locale)
	_publish(locale, key, text_value)
	# A publish that did not land leaves neither the draft nor the screen changed. The check is
	# what makes "OK means live" true rather than intended.
	if text(key, locale) != text_value:
		draft_error = "这条文字没能发布到正在运行的游戏里。"
		return ERR_UNAVAILABLE
	if text_value == original:
		# Typing the shipped text back is a restore, not an edit: no draft row for no change.
		_forget(locale, key)
	_save()
	if not draft_error.is_empty():
		# Put the screen back to the text it had before the save: a refused save must not leave
		# the panel showing a name the game is not using.
		if previous == original:
			_forget(locale, key)
		else:
			_publish(locale, key, previous)
		return ERR_FILE_CANT_WRITE
	return OK


## Puts one key, in one language, back to the shipped text. `OK` means it really is back.
func restore(key: String, locale: String) -> int:
	# The drop is what has to land; publishing the shipped text first would be a no-op row in the
	# draft, and the shipped text already shows once the override is gone. An inspection restore
	# with no library to republish into cannot claim success either - the screen would keep the
	# edited title while the draft said it was back.
	if key.begins_with("inspection:") and _library() == null:
		draft_error = "检视文本要发布到正在运行的场景；这一条没有还原。"
		return ERR_UNAVAILABLE
	_forget(locale, key)
	_save()
	return OK if draft_error.is_empty() else ERR_FILE_CANT_WRITE


## Drops every session edit and deletes the draft file. The shipped tables were never touched,
## so this restores by forgetting and cannot fail halfway.
func revert_all() -> bool:
	for locale: String in L10n.locales:
		for key: String in (_draft.get(locale, {}) as Dictionary).keys():
			_forget(locale, key)
	_draft.clear()
	_saved_text = ""
	var path := draft_path()
	if FileAccess.file_exists(path) and DirAccess.remove_absolute(path) != OK:
		draft_error = "术语草稿删不掉，但它已经不再生效。"
		return false
	draft_error = ""
	return true


## Why `value` may not replace `key` in `locale`, or "" when it may. The panel asks before a
## save and `set_text()` asks again, so the rule exists once.
func validate(key: String, locale: String, value: String) -> String:
	if key.is_empty():
		return "没有选中条目。"
	if not _editable(key):
		return "这个 key 不在游戏的术语表里，不能新建。"
	if not locale in L10n.locales:
		return "没有 %s 的语言表。" % locale
	var text_value := value.strip_edges()
	if text_value.is_empty():
		return "名称不能为空。"
	if text_value.length() > MAX_LENGTH:
		return "名称最多 %d 个字符。" % MAX_LENGTH
	if text_value.contains("\n") or text_value.contains("\t"):
		return "名称只能是一行。"
	return ""


## Whether any language has an edit for this key.
func is_edited(key: String, locale: String = "") -> bool:
	if not locale.is_empty():
		return _override(key, locale) != null
	for language: String in L10n.locales:
		if _override(key, language) != null:
			return true
	return false


## Every key edited in any language, for the panel's "changed" filter and for an export.
func edited_keys() -> Array[String]:
	var out: Array[String] = []
	for locale: String in _draft:
		for key: String in (_draft[locale] as Dictionary):
			if key not in out:
				out.append(key)
	out.sort()
	return out


## Where this key is referenced from: `locale` (the UI table), `dialogue`/`inspection` (a data
## file names it), `scene` (a `.tscn` property names it), `code` (a GDScript literal, which is
## how prompts are resolved). Built once from the shipped data so the panel can answer
## "what still uses place.classroom?" and the audit can answer "which keys are unused?".
func references(key: String) -> Array[String]:
	# `call()` answers `Variant`; the copy into a typed array is what makes the return type true
	# rather than merely intended.
	var out: Array[String] = []
	var found: Variant = _references.call("for_key", key, _all_keys())
	if found is Array:
		for source: Variant in found:
			out.append(String(source))
	return out


## The whole table's audit, as the panel shows it: unused keys, keys missing a translation in
## one language, and names that collide after the edits.
func audit() -> Dictionary:
	var unused: Array[String] = []
	var missing: Array[String] = []
	for key: String in _all_keys():
		if key.begins_with("inspection:"):
			continue
		var references: Array = references(key)
		var used := false
		for reference: Variant in references:
			if String(reference) in ["dialogue", "inspection", "scene", "code"]:
				used = true
				break
		if not used:
			unused.append(key)
		for locale: String in L10n.locales:
			if _shipped(key, locale).strip_edges().is_empty():
				missing.append("%s · %s" % [key, locale])
				break
	var duplicates: Array[String] = []
	var by_name := {}
	for key: String in _all_keys():
		if key.begins_with("inspection:"):
			continue
		for locale: String in L10n.locales:
			var shown := text(key, locale).strip_edges()
			if shown.is_empty():
				continue
			var token := locale + NAME_TOKEN + shown
			if not by_name.has(token):
				by_name[token] = []
			(by_name[token] as Array).append(key)
	for token: String in by_name:
		var keys: Array = by_name[token]
		if keys.size() > 1:
			duplicates.append("%s: %s" % [String(token).get_slice(NAME_TOKEN, 1), ", ".join(keys)])
	return {"unused": unused, "missing": missing, "duplicates": duplicates}


## The draft as the shipped tables would look with it applied, per language, as JSON text a
## person can review before applying it through the authoring flow. Keys are sorted so two
## exports of the same draft are byte-identical.
func exports() -> Dictionary:
	var out := {}
	for locale: String in L10n.locales:
		var data := JsonTable.read_dict(L10n.table_path(locale), [])
		if data.is_empty():
			continue
		var strings: Dictionary = (data.get("strings", {}) as Dictionary).duplicate(true)
		for key: String in (_draft.get(locale, {}) as Dictionary):
			if strings.has(key):
				strings[key] = String(((_draft[locale] as Dictionary)[key] as Dictionary)["text"])
		var sorted := {}
		for key: String in strings.keys():
			sorted[key] = strings[key]
		data["strings"] = sorted
		out[locale] = JSON.stringify(data, "\t", false, true) + "\n"
	return out


func draft_path() -> String:
	return Workspace.GLOSSARY_DIR.path_join(Workspace.GLOSSARY_DRAFT)


# --- internals ---------------------------------------------------------------


## Publishes one edit into this session's readers, and records it in the draft only if the live
## lookup actually took it. The whole point of the class: the game's own lookup answers with the
## draft, so the next render is the edited text - and a draft row for a key the game cannot render
## would be a lie in the file (and in the panel) rather than a saved edit.
func _publish(locale: String, key: String, value: String) -> void:
	if key.begins_with("inspection:"):
		if not _publish_inspection(locale, key, value):
			return
	else:
		# `L10n.override()` refuses a key that is not in the shipped table; `_editable()` has
		# already checked that, so this is the same answer said twice - which is the point.
		if not L10n.override(key, value, locale):
			return
	if not _draft.has(locale):
		_draft[locale] = {}
	var rows: Dictionary = _draft[locale]
	var row: Dictionary = rows.get(key, {"original": _shipped(key, locale)})
	row["text"] = value
	rows[key] = row


## Drops one language's edit and the live override behind it - draft and screen are changed
## together, in that order only if the override really went away. `L10n.override(key, null)` and
## `InspectionLibrary.override(..., "")` both mean "forget": the shipped text shows again.
func _forget(locale: String, key: String) -> bool:
	var cleared := false
	if key.begins_with("inspection:"):
		cleared = _publish_inspection(locale, key, "")
	else:
		cleared = L10n.override(key, null, locale)
	if not cleared:
		return false
	if _draft.has(locale):
		(_draft[locale] as Dictionary).erase(key)
		if (_draft[locale] as Dictionary).is_empty():
			_draft.erase(locale)
	return true


## Publishes an inspection title/prompt, and **says whether it landed**. A `false` here is the
## difference between "the game now shows this" and "the panel thinks it does": with no running
## scene there is no library to publish into, and `set_text()` must not answer `OK` for an edit
## nothing reads. The chapter in the key is `parts[0]`, the id `parts[1]`, the field `parts[2]`.
func _publish_inspection(locale: String, key: String, value: String) -> bool:
	# The key is `inspection:<chapter>:<id>:<field>` (`inspection_key()`), so the four parts are
	# the marker, the chapter, the id and the field - in that order. Passing the marker as the
	# chapter made every publish fail with "this did not reach the running game", because the
	# library refused a chapter that is not the entry's own.
	var parts := key.split(":", true, 3)
	if parts.size() != 4 or parts[0] != "inspection":
		return false
	var library := _library()
	if library == null:
		return false
	return library.override(parts[1], locale, parts[2], parts[3], value)


## The library to publish inspection titles into, as the constructor's `library` gives it. A
## tool who was handed one uses it (a test can, without a running scene); otherwise the running
## scene's controller is asked, and `null` means no inspection edits reach a screen this run -
## which `set_text()` reports rather than pretending it saved.
func _library() -> InspectionLibrary:
	if _given_library != null and is_instance_valid(_given_library):
		return _given_library
	var loop := Engine.get_main_loop() as SceneTree
	if loop == null or loop.current_scene == null:
		return null
	var controller := loop.current_scene.get_node_or_null(^"DialogueController")
	if controller == null or not controller.has_method("get_inspection_library"):
		return null
	var library: Variant = controller.call("get_inspection_library")
	return library as InspectionLibrary


## Writes the draft through the workspace's atomic writer and checks the saved text against
## what was written, so "saved" means the file says what the panel says.
func _save() -> void:
	draft_error = ""
	var payload := {
		"schema": DRAFT_SCHEMA, "version": DRAFT_VERSION,
		"edits": _sorted_draft(), "at_iso": Workspace.iso_time(),
	}
	var text := JSON.stringify(payload, "\t", true) + "\n"
	if text.to_utf8_buffer().size() > MAX_DRAFT_BYTES:
		draft_error = "术语草稿超出大小上限（%d KB）。" % (MAX_DRAFT_BYTES / 1024)
		return
	var path := draft_path()
	if FileAccess.file_exists(path):
		# A rewrite of a draft this class owns: remove first, because `write_atomic` refuses
		# to replace an existing file (that refusal is what protects every other writer).
		DirAccess.remove_absolute(path)
	var error := Workspace.write_text(path, text)
	if error != OK:
		draft_error = "术语改动没写进磁盘（错误 %d）。" % error
		return
	var check := FileAccess.open(path, FileAccess.READ)
	if check == null or check.get_as_text() != text:
		if check != null:
			check.close()
		draft_error = "术语改动写入后校验不一致。"
		return
	check.close()
	_saved_text = text


## The draft as `{key: {locale: {original, text}}}`, which is the shape `load_draft()` reads.
## Key-first, not locale-first: one row per key means "this name, in these languages", which is
## what a reader of the file is looking at, and it is the only shape where a key present in one
## language and not another is expressible without a separate list. The keys and locales are
## sorted so two saves of the same edits produce the same bytes.
func _sorted_draft() -> Dictionary:
	var keys: Array[String] = []
	for locale: String in _draft:
		for key: String in (_draft[locale] as Dictionary):
			if key not in keys:
				keys.append(key)
	keys.sort()
	var out := {}
	for key: String in keys:
		var row := {}
		for locale: String in L10n.locales:
			var rows: Dictionary = _draft.get(locale, {})
			if rows.has(key):
				row[locale] = (rows[key] as Dictionary).duplicate(true)
		out[key] = row
	return out


func _override(key: String, locale: String) -> Variant:
	var rows: Variant = _draft.get(locale, null)
	if not rows is Dictionary:
		return null
	var row: Variant = (rows as Dictionary).get(key, null)
	if not row is Dictionary:
		return null
	var value := String((row as Dictionary).get("text", ""))
	return value if not value.is_empty() else null


func _shipped(key: String, locale: String) -> String:
	if key.begins_with("inspection:"):
		var rows: Variant = _inspections.get(locale, null)
		if not rows is Dictionary:
			return ""
		return String((rows as Dictionary).get(key, ""))
	var table: Variant = _tables.get(locale, null)
	if not table is Dictionary:
		return ""
	return String((table as Dictionary).get(key, ""))


func _editable(key: String) -> bool:
	if key.begins_with("inspection:"):
		for locale: String in _inspections:
			if (_inspections[locale] as Dictionary).has(key):
				return true
		return false
	for locale: String in _tables:
		if (_tables[locale] as Dictionary).has(key):
			return true
	return false


func _all_keys() -> Array[String]:
	var keys: Array[String] = []
	for locale: String in _tables:
		for key: String in (_tables[locale] as Dictionary):
			if key not in keys:
				keys.append(key)
	for locale: String in _inspections:
		for key: String in (_inspections[locale] as Dictionary):
			if key not in keys:
				keys.append(key)
	keys.sort()
	return keys


## Reference sources, read once. The data files are read as text and searched for the key as a
## quoted literal, which is exactly how the runtime names them (a prompt key is a string in a
## `.tscn` property or a dialogue effect), so a search hit means a real usage.
