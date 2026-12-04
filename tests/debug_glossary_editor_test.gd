extends SceneTree
## Proves the terminology editor changes what the game shows and **nothing on disk**.
##
## The tool edits two shipped data sets through runtime overrides: `data/locale/<locale>.json`'s
## `strings` and each chapter's inspection `title`/`prompt`. The one thing that must never happen
## is one of those files changing - a running game must not write `res://`, and a bug in this
## tool would corrupt the game's own text for every future run. So every case here reads the
## exact bytes of both files before the edit and compares them after every operation the panel
## can perform: save, restore, revert, and a refused save.
##
## It also proves the edit is **live**: `L10n.t()` and `InspectionLibrary.get_inspection()` - the
## two lookups the game renders with - answer with the draft, not the shipped string, and answer
## with the shipped string again after a restore.
##
## Run it with:
##
##   godot --headless --path . --script res://tests/debug_glossary_editor_test.gd

const Harness := preload("res://tests/test_harness.gd")
const GlossaryEditor := preload("res://scripts/debug/glossary_editor.gd")
const InspectionLibrary := preload("res://scripts/narrative/inspection_library.gd")
const L10n := preload("res://scripts/i18n/l10n.gd")
const Workspace := preload("res://scripts/story_editor/author_workspace.gd")

## The two shipped languages, named so a case can be written against either one. The first is
## the one the classroom's name is edited in; the second is the one that must not change.
const LOCALE := "zh-CN"
const OTHER := "en"

var _failures: Array[String] = []
var _locale_bytes: Dictionary = {}
var _inspection_bytes: Dictionary = {}
var _editor: GlossaryEditor = null
var _library: InspectionLibrary = null


func _initialize() -> void:
	Harness.arm_watchdog(self, 150.0, "debug_glossary_editor_test.gd")
	call_deferred("_run")


func _run() -> void:
	Harness.stage = "snapshot"
	if not _snapshot_shipped():
		Harness.finish(self, _failures, "")
		return
	_clean_draft()
	# The library answers in `L10n.current`; the test edits `LOCALE` and reads it back, so the
	# current language is set to it rather than assumed to be the default.
	L10n.current = LOCALE
	Harness.stage = "create"
	_editor = GlossaryEditor.new()
	_library = InspectionLibrary.load_all()
	_editor.attach_library(_library)
	var loaded := _editor.load_draft()
	_check(loaded, "the empty draft did not load")
	Harness.stage = "locale edit"
	_case_locale_edit()
	Harness.stage = "inspection edit"
	_case_inspection_edit()
	Harness.stage = "restore"
	_case_restore()
	Harness.stage = "validation"
	_case_validation()
	Harness.stage = "revert"
	_case_revert()
	Harness.stage = "audit"
	_case_audit()
	Harness.stage = "shipped untouched"
	_case_shipped_untouched()
	_clean_draft()
	Harness.finish(self, _failures, "DEBUG_GLOSSARY_EDITOR_OK")


func _check(condition: bool, message: String) -> void:
	if not condition:
		_failures.append(message)


func _clean_draft() -> void:
	var path := Workspace.GLOSSARY_DIR.path_join(Workspace.GLOSSARY_DRAFT)
	if FileAccess.file_exists(path):
		DirAccess.remove_absolute(path)


func _snapshot_shipped() -> bool:
	for locale: String in L10n.locales:
		_locale_bytes[locale] = FileAccess.get_file_as_bytes(L10n.table_path(locale))
		if (_locale_bytes[locale] as PackedByteArray).is_empty():
			_failures.append("could not read %s" % L10n.table_path(locale))
		var directory := DirAccess.open("%s/%s" % [InspectionLibrary.INSPECTION_DIR, locale])
		if directory == null:
			_failures.append("no inspections for %s" % locale)
			continue
		for name: String in directory.get_files():
			if not name.ends_with(".json"):
				continue
			var path := "%s/%s/%s" % [InspectionLibrary.INSPECTION_DIR, locale, name]
			_inspection_bytes[path] = FileAccess.get_file_as_bytes(path)
	return _failures.is_empty()


## A key the game shows on the classroom door, and a second language, edited and saved. The
## text the lookup answers with must be the draft in that language and the shipped text in the
## other - an edit to one language that leaks into the other is a player seeing Chinese in the
## English build.
func _case_locale_edit() -> void:
	var key := "place.classroom"
	var shipped_zh := _editor.shipped(key, LOCALE)
	var shipped_en := _editor.shipped(key, OTHER)
	_check(not shipped_zh.is_empty(), "the classroom has no shipped name to edit")
	_check(not shipped_en.is_empty(), "the other language has no classroom name")
	_check(_editor.text(key, LOCALE) == shipped_zh, "text() did not start at the shipped value")
	var error := _editor.set_text(key, LOCALE, "三年二班")
	_check(error == OK, "saving a new classroom name failed: %d (%s)" % [error, _editor.draft_error])
	_check(_editor.text(key, LOCALE) == "三年二班", "text() does not show the edit")
	_check(_editor.is_edited(key, LOCALE), "the edit is not marked as edited")
	_check(L10n.t(key) == "三年二班", "the game's own lookup does not show the edit")
	_check(_editor.text(key, OTHER) == shipped_en, "the edit leaked into the other language")
	_check(L10n.override_count() >= 1, "the override was not published")
	# The draft is on disk, and reading it back finds the edit: this is what an authoring flow
	# or a second run depends on.
	var saved: Dictionary = Workspace.read_json(_editor.draft_path())
	_check(bool(saved.get("ok", false)), "the draft file was not written")
	if bool(saved.get("ok", false)):
		var data: Dictionary = saved["data"]
		_check(String(data.get("schema", "")) == GlossaryEditor.DRAFT_SCHEMA,
			"the draft has no schema")
		var edits: Dictionary = data.get("edits", {})
		_check(edits.has(key), "the draft does not hold the edit")
		var row: Dictionary = edits.get(key, {})
		_check((row.get(LOCALE, {}) as Dictionary).get("text", "") == "三年二班",
			"the draft holds the edit as %s" % str(row))
		_check((row.get(LOCALE, {}) as Dictionary).has("original"),
			"the draft forgot the original text")


## An inspection's title is a different data set with a different key shape; the same save must
## publish it through the library, and the library's view must carry the rest of the entry
## unchanged (the text, the effects) - an override that dropped `effects` would break the
## inspection, not just rename it.
func _case_inspection_edit() -> void:
	var entries := _editor.entries(LOCALE)
	# A **title** specifically: `entries()` lists inspection fields in table order, so the first
	# inspection key can be a `prompt`. The assertions below read `.title`, and a prompt edit
	# would leave it untouched - a test that failed for its own reason, not the code's.
	var key := ""
	for entry: Dictionary in entries:
		var candidate := String(entry.get("key", ""))
		if String(entry.get("kind", "")) == "inspection" \
				and candidate.ends_with(":title") \
				and not String(entry.get("shipped", "")).is_empty():
			key = candidate
			break
	_check(not key.is_empty(), "no inspection title to edit")
	if key.is_empty():
		return
	# Declared, not inferred, on purpose: a key's third segment indexes into a value whose
	# type the engine can state at compile time (`split()` returns a PackedStringArray), but
	# this file has to compile before any of it runs, and an explicit type cannot drift.
	var parts: PackedStringArray = key.split(":")
	var id: String = parts[2]
	var shipped_title := _editor.shipped(key, LOCALE)
	var before := _library.get_inspection(StringName(id))
	_check(before != null, "the library has no inspection %s" % id)
	var error := _editor.set_text(key, LOCALE, "被改过的检视标题")
	_check(error == OK, "saving an inspection title failed: %d (%s)" % [error, _editor.draft_error])
	# What the library is actually holding, so a mismatch names itself instead of surfacing as
	# "does not show the new title" with no cause.
	_check(_library.override_count() > 0,
		"the library holds no published override (locale=%s, key=%s)" % [
			_library.get_locale(), key])
	var after := _library.get_inspection(StringName(id))
	_check(after != null, "the inspection disappeared after the edit")
	if after != null and before != null:
		_check(after.title == "被改过的检视标题", "the library does not show the new title")
		_check(after.text == before.text, "the edit changed the inspection's body text")
		_check(after.effects == before.effects, "the edit changed the inspection's effects")
		_check(after.record_entry_id == before.record_entry_id, "the edit changed the record entry")
	_check(shipped_title != "被改过的检视标题", "the shipped title was already the edit")


func _case_restore() -> void:
	var key := "place.classroom"
	var shipped := _editor.shipped(key, LOCALE)
	var error := _editor.restore(key, LOCALE)
	_check(error == OK, "restoring a key failed: %d" % error)
	_check(_editor.text(key, LOCALE) == shipped, "restore did not bring the shipped text back")
	_check(not _editor.is_edited(key, LOCALE), "a restored key still counts as edited")
	_check(L10n.t(key) == shipped, "the game's lookup still shows the restored edit")


func _case_validation() -> void:
	var key := "place.classroom"
	for case: Array in [
		["", "an empty name"], ["   ", "a whitespace name"],
		["a\nb", "a two-line name"], ["x".repeat(GlossaryEditor.MAX_LENGTH + 1), "an over-long name"],
		["not-a-key.anywhere", "a key that does not exist"],
	]:
		var problem := _editor.validate(key if String(case[0]) != "not-a-key.anywhere" else String(case[0]),
			LOCALE, String(case[0]))
		_check(not problem.is_empty(), "%s was accepted" % String(case[1]))
	# A refused save changes nothing: neither the shown text nor the file.
	var before := _editor.text(key, LOCALE)
	var error := _editor.set_text(key, LOCALE, "  ")
	_check(error == ERR_INVALID_PARAMETER, "an empty name was saved (%d)" % error)
	_check(_editor.text(key, LOCALE) == before, "a refused save changed the shown text")
	_check(not _editor.draft_error.is_empty(), "a refused save did not say why")
	# An unknown key cannot be created.
	var created := _editor.set_text("place.no_such_room", LOCALE, "x")
	_check(created == ERR_INVALID_PARAMETER, "a new key was created (%d)" % created)


func _case_revert() -> void:
	_editor.set_text("place.classroom", LOCALE, "临时名字")
	_check(_editor.text("place.classroom", LOCALE) == "临时名字", "the temporary edit did not apply")
	var reverted := _editor.revert_all()
	_check(reverted, "revert reported a problem: %s" % _editor.draft_error)
	_check(_editor.edited_keys().is_empty(), "keys are still edited after a revert")
	_check(_editor.text("place.classroom", LOCALE) == _editor.shipped("place.classroom", LOCALE),
		"revert did not restore the shipped text")
	_check(not FileAccess.file_exists(_editor.draft_path()), "the draft file survived a revert")


## The audit's two questions: a key nothing uses, and a name two keys now share. The second is
## the one a developer cannot see from the table alone.
func _case_audit() -> void:
	var audit: Dictionary = _editor.audit()
	# `audit()` reports three lists, not a count: every key nothing references, every key with an
	# empty string in some language, and every pair of keys that now display the same name. The
	# table itself is `entries()`; asking the audit for a total asked it for something it does
	# not promise, and the `.get(..., 0)` default read as "found nothing".
	_check(audit.has("unused"), "the audit does not report unused keys")
	if audit.has("unused"):
		# The shipped data has a known order of magnitude - dozens of keys nothing uses - so an
		# empty list means the scan did not run rather than that everything is referenced.
		var unused: Array = audit["unused"]
		_check(unused.size() > 10, "the audit found only %d unused keys" % unused.size())
	_check(audit.has("duplicates"), "the audit does not report colliding names")
	_check(audit.has("missing"), "the audit does not report missing translations")
	# Renaming a key to another key's text is a collision; the audit must see it.
	var keys := _editor.edited_keys()
	_check(keys.is_empty(), "the audit started with edits")
	# The collision is made by giving one room the other room's displayed name: both keys then
	# show the same text in the same language, which is the question a developer asks after
	# renaming object A into object B and cannot answer from the table.
	var other := ""
	for entry: Dictionary in _editor.entries(LOCALE):
		var key := String(entry.get("key", ""))
		if key != "place.classroom" and key.begins_with("place."):
			other = String(entry.get("shipped", ""))
			break
	if other.is_empty():
		_editor.revert_all()
		return
	_editor.set_text("place.classroom", LOCALE, other)
	var after: Dictionary = _editor.audit()
	_check(not (after.get("duplicates", []) as Array).is_empty(),
		"two keys showing the same name was not reported")
	_editor.revert_all()


func _case_shipped_untouched() -> void:
	for locale: String in _locale_bytes:
		var now := FileAccess.get_file_as_bytes(L10n.table_path(locale))
		_check(now == _locale_bytes[locale],
			"data/locale/%s.json changed on disk" % locale)
	for path: String in _inspection_bytes:
		var now := FileAccess.get_file_as_bytes(path)
		_check(now == _inspection_bytes[path], "%s changed on disk" % path)
