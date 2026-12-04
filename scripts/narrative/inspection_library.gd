class_name InspectionLibrary
extends RefCounted
## Inspectable object content, in every language, per chapter.
##
## Layout mirrors the dialogue: data/inspections/<locale>/<chapter>.json.
## Descriptions stay short on purpose: a player should be able to read a desk
## without reading a paragraph.

## Compatibility view; the catalog is the only source of location IDs.
static var chapter_list: Array[String]:
	get:
		return chapters()
const INSPECTION_DIR := "res://data/inspections"


class InspectionData extends RefCounted:
	var inspection_id: StringName = &""
	## The chapter file it was read from (`classroom`, `street`, ...), so a view can say
	## where a thing was seen without a second table of places.
	var chapter: String = ""
	var title: String = ""
	## Short contextual prompt shown next to the interact key.
	var prompt: String = "Look"
	var speaker_id: StringName = &"protagonist"
	## Narrative category of the observation text itself.
	var source: int = 0
	var text: String = ""
	## Shown instead of `text` after the first read; may be empty.
	var repeat_text: String = ""
	## Optional second line: the protagonist's uncertain memory about the object.
	var recall_text: String = ""
	var recall_entry_id: StringName = &""
	## Entry recorded the first time the object is read.
	var record_entry_id: StringName = &""
	var record_source: int = 0
	var record_text: String = ""
	## Applied once, on first read only.
	var effects: Array = []


var errors: Array[String] = []
var _entries: Dictionary = {}
var _locale: String = L10n.DEFAULT_LOCALE
## Session-only title/prompt overrides for the glossary editor: one dictionary per
## `locale + _TOKEN + inspection_id`, holding the fields a developer changed. Empty for an
## ordinary run, and never written to a shipped file.
var _overrides: Dictionary = {}
const _TOKEN := "|"

## What the last `load_all()` cost and loaded, per language and per chapter:
##
##     {"total_usec": int,
##      "locales": {"zh-CN": {"bytes": int, "entries": int, "usec": int,
##                            "chapters": {"classroom": {"bytes": int,
##                                                       "entries": int,
##                                                       "usec": int}, ...}}, ...}}
##
## ``entries`` is how many inspectables that chapter contributed, so the report answers
## "how much is there to read" as well as "how much does it weigh". Filled once per load.
var load_report: Dictionary = {}


static func chapter_path(locale: String, chapter: String) -> String:
	return "%s/%s/%s.json" % [INSPECTION_DIR, locale, chapter]


## An optional catalog lets authoring tools and tests inspect an alternate data set.
static func chapters(catalog: LocationCatalog = null) -> Array[String]:
	var source := catalog if catalog != null else LocationCatalog.load_all()
	var ids: Array[String] = []
	for id: StringName in source.get_ids_in_file_order():
		ids.append(String(id))
	return ids


static func load_all(catalog_path: String = LocationCatalog.PATH, data_dir: String = INSPECTION_DIR) -> InspectionLibrary:
	var library := InspectionLibrary.new()
	var catalog := LocationCatalog.load_all(catalog_path)
	library.errors.append_array(catalog.errors)
	var chapter_ids := chapters(catalog)
	var started := Time.get_ticks_usec()
	for locale in L10n.locales:
		library._entries[locale] = {}
		for chapter in chapter_ids:
			var path := "%s/%s/%s.json" % [data_dir, locale, chapter]
			var before: int = (library._entries[locale] as Dictionary).size()
			var chapter_started := Time.get_ticks_usec()
			library._parse_file(path, locale)
			library._note_chapter(
				locale,
				chapter,
				path,
				(library._entries[locale] as Dictionary).size() - before,
				Time.get_ticks_usec() - chapter_started
			)
	library._check_parity()
	library.load_report["total_usec"] = Time.get_ticks_usec() - started
	library._print_load_report()
	library.set_locale(L10n.current)
	return library


## Adds one chapter's size, entry count and parse time to `load_report`.
func _note_chapter(
	locale: String, chapter: String, path: String, entries: int, usec: int
) -> void:
	var bytes := _file_bytes(path)
	var locales: Dictionary = load_report.get("locales", {})
	var entry: Dictionary = locales.get(
		locale, {"bytes": 0, "entries": 0, "usec": 0, "chapters": {}}
	)
	entry["bytes"] = int(entry["bytes"]) + bytes
	entry["entries"] = int(entry["entries"]) + entries
	entry["usec"] = int(entry["usec"]) + usec
	var chapters: Dictionary = entry["chapters"]
	chapters[chapter] = {"bytes": bytes, "entries": entries, "usec": usec}
	entry["chapters"] = chapters
	locales[locale] = entry
	load_report["locales"] = locales


static func _file_bytes(path: String) -> int:
	return JsonTable.file_bytes(path)


func get_load_report() -> Dictionary:
	return load_report


## The report as text, for the console, a test, or a document.
func describe_load_report() -> String:
	if load_report.is_empty():
		return "InspectionLibrary: nothing loaded."
	var locales: Dictionary = load_report.get("locales", {})
	var lines: Array[String] = []
	lines.append(
		"InspectionLibrary: %d language(s) in %.1f ms."
		% [locales.size(), int(load_report.get("total_usec", 0)) / 1000.0]
	)
	for locale: String in locales.keys():
		var entry: Dictionary = locales[locale]
		lines.append(
			"  %s: %.1f KB, %d entries, parsed in %.1f ms"
			% [
				locale,
				int(entry["bytes"]) / 1024.0,
				int(entry["entries"]),
				int(entry["usec"]) / 1000.0,
			]
		)
		var chapters: Dictionary = entry["chapters"]
		for chapter: String in chapter_list:
			if not chapters.has(chapter):
				continue
			var chapter_entry: Dictionary = chapters[chapter]
			lines.append(
				"    %s: %.1f KB, %d entries, %.1f ms"
				% [
					chapter,
					int(chapter_entry["bytes"]) / 1024.0,
					int(chapter_entry["entries"]),
					int(chapter_entry["usec"]) / 1000.0,
				]
			)
	return "\n".join(lines)


func _print_load_report() -> void:
	if not OS.is_debug_build():
		return
	print(describe_load_report())


func set_locale(locale: String) -> bool:
	var code := L10n.normalize(locale)
	if not _entries.has(code):
		errors.append("InspectionLibrary: no content loaded for locale '%s'." % locale)
		return false
	_locale = code
	return true


func get_locale() -> String:
	return _locale


func is_valid() -> bool:
	return errors.is_empty()


func has_inspection(inspection_id: StringName) -> bool:
	return _entries.get(_locale, {}).has(inspection_id)


func get_inspection(inspection_id: StringName) -> InspectionData:
	var data: InspectionData = _entries.get(_locale, {}).get(inspection_id, null)
	var published := _override(_locale, inspection_id)
	if data == null or published.is_empty() \
			or not (published.has("title") or published.has("prompt")):
		return data
	# A view over the shipped entry, not a replacement: this session's edit shows through the
	# two fields the glossary owns, everything else (text, effects, record) is the same object.
	var view := InspectionData.new()
	view.inspection_id = data.inspection_id
	view.chapter = data.chapter
	view.title = String(published.get("title", data.title))
	view.prompt = String(published.get("prompt", data.prompt))
	view.speaker_id = data.speaker_id
	view.source = data.source
	view.text = data.text
	view.repeat_text = data.repeat_text
	view.recall_text = data.recall_text
	view.recall_entry_id = data.recall_entry_id
	view.record_entry_id = data.record_entry_id
	view.record_source = data.record_source
	view.record_text = data.record_text
	view.effects = data.effects
	return view


## The same inspection in a named language, whatever language is on screen. Null when
## that language has no such inspection.
func get_inspection_in(locale: String, inspection_id: StringName) -> InspectionData:
	return _entries.get(L10n.normalize(locale), {}).get(inspection_id, null)


## Publishes a title or prompt for this session (#395 Developer Debug Mode). The shipped
## chapter files are never written by a running game; `value` of `null` or `""` drops the
## published field and the shipped text shows again. Only fields that already exist can be
## published - an unknown id or field is refused, so a typo cannot add a string.
func override(chapter: String, locale: String, inspection_id: String, field: String, value: String) -> bool:
	var code := L10n.normalize(locale)
	var data: InspectionData = _entries.get(code, {}).get(StringName(inspection_id), null)
	if data == null or not (field in ["title", "prompt"]):
		return false
	if chapter not in ["", data.chapter]:
		return false
	var token := code + _TOKEN + inspection_id
	if value.strip_edges().is_empty():
		if _overrides.has(token):
			(_overrides[token] as Dictionary).erase(field)
			if (_overrides[token] as Dictionary).is_empty():
				_overrides.erase(token)
		return true
	if not _overrides.has(token):
		_overrides[token] = {}
	(_overrides[token] as Dictionary)[field] = value
	return true


## How many fields this session is publishing; 0 for an ordinary run.
func override_count() -> int:
	var total := 0
	for token: Variant in _overrides:
		total += (_overrides[token] as Dictionary).size()
	return total


func _override(locale: String, inspection_id: StringName) -> Dictionary:
	return (_overrides.get(locale + _TOKEN + String(inspection_id), {}) as Dictionary)


func get_ids(locale: String = "") -> Array[StringName]:
	var ids: Array[StringName] = []
	for key: Variant in _entries.get(locale if not locale.is_empty() else _locale, {}).keys():
		ids.append(key)
	ids.sort()
	return ids


func get_ids_for(locale: String) -> Array[StringName]:
	return get_ids(locale)


func describe_errors() -> String:
	return JsonTable.describe_errors("Inspection content", errors)


# --- Parsing ----------------------------------------------------------------


func _parse_file(path: String, locale: String) -> void:
	var data := JsonTable.read_dict(
		path,
		errors,
		"%s: root value must be an object.",
		"Inspection file not found: %s",
		"Inspection file could not be opened: %s (error %d)"
	)
	if data.is_empty() and not errors.is_empty():
		return
	if data.has("locale") and String(data["locale"]) != locale:
		errors.append(
			"%s: declares locale '%s' but is stored under '%s'." % [path, data["locale"], locale]
		)

	var entries: Dictionary = _entries[locale]
	var raw_inspections: Variant = data.get("inspections", data)
	if not (raw_inspections is Dictionary):
		errors.append("%s: 'inspections' must be an object." % path)
		return
	for key: Variant in (raw_inspections as Dictionary).keys():
		if String(key) in ["format_version", "locale"]:
			continue
		var inspection_id := StringName(String(key))
		var raw: Variant = (raw_inspections as Dictionary)[key]
		if not (raw is Dictionary):
			errors.append("%s: inspection '%s' must be an object." % [path, inspection_id])
			continue
		if entries.has(inspection_id):
			errors.append("%s: duplicate inspection id '%s'." % [path, inspection_id])
			continue
		var entry := _parse_entry(inspection_id, raw as Dictionary, path, locale)
		if entry != null:
			entry.chapter = path.get_file().get_basename()
			entries[inspection_id] = entry


func _parse_entry(
	inspection_id: StringName, data: Dictionary, path: String, locale: String
) -> InspectionData:
	var context := "%s: inspection '%s'" % [path, inspection_id]
	var entry := InspectionData.new()
	entry.inspection_id = inspection_id
	entry.title = String(data.get("title", "")).strip_edges()
	entry.prompt = String(data.get("prompt", "Look")).strip_edges()
	if entry.prompt.is_empty():
		entry.prompt = L10n.t("prompt.look")
	entry.speaker_id = StringName(String(data.get("speaker", "protagonist")))
	entry.source = _source_or_error(
		String(data.get("source", "observed")), context + " source", NarrativeEntry.Source.OBSERVED
	)
	entry.text = String(data.get("text", "")).strip_edges()
	if entry.text.is_empty():
		errors.append("%s: needs non-empty 'text'." % context)
		return null
	entry.repeat_text = String(data.get("repeat_text", "")).strip_edges()

	if data.has("recall"):
		var recall: Variant = data["recall"]
		if not (recall is Dictionary):
			errors.append("%s: 'recall' must be an object." % context)
		else:
			entry.recall_text = String((recall as Dictionary).get("text", "")).strip_edges()
			entry.recall_entry_id = StringName(String((recall as Dictionary).get("entry_id", "")))
			if entry.recall_text.is_empty() or String(entry.recall_entry_id).is_empty():
				errors.append("%s: 'recall' needs 'text' and 'entry_id'." % context)

	if data.has("record"):
		var record: Variant = data["record"]
		if not (record is Dictionary):
			errors.append("%s: 'record' must be an object." % context)
		else:
			var record_data: Dictionary = record
			entry.record_entry_id = StringName(String(record_data.get("entry_id", "")))
			entry.record_text = String(record_data.get("text", "")).strip_edges()
			entry.record_source = _source_or_error(
				String(record_data.get("source", "observed")),
				context + " record source",
				NarrativeEntry.Source.OBSERVED
			)
			if String(entry.record_entry_id).is_empty() or entry.record_text.is_empty():
				errors.append("%s: 'record' needs 'entry_id' and 'text'." % context)
	entry.effects = _parse_effects(data.get("effects", []), context, locale)
	return entry


func _parse_effects(raw: Variant, context: String, locale: String) -> Array:
	var effects: Array = []
	if raw == null:
		return effects
	if not (raw is Array):
		errors.append("%s: 'effects' must be an array." % context)
		return effects
	for index in (raw as Array).size():
		var raw_effect: Variant = (raw as Array)[index]
		var effect_context := "%s effect #%d" % [context, index]
		if not (raw_effect is Dictionary):
			errors.append("%s: must be an object." % effect_context)
			continue
		var effect: Dictionary = raw_effect
		match String(effect.get("type", "")):
			"set_flag":
				if String(effect.get("flag", "")).is_empty() or not effect.has("value"):
					errors.append("%s: set_flag needs 'flag' and 'value'." % effect_context)
					continue
			"set_objective":
				var key := String(effect.get("key", "")).strip_edges()
				if key.is_empty():
					errors.append(
						"%s: set_objective needs a 'key' (a locale key, not literal text)."
						% effect_context
					)
					continue
				if not L10n.has_key(key, locale):
					errors.append(
						"%s: objective key '%s' does not exist in data/locale/%s.json."
						% [effect_context, key, locale]
					)
					continue
			_:
				errors.append(
					"%s: unsupported type '%s' (inspections support set_flag/set_objective)."
					% [effect_context, String(effect.get("type", ""))]
				)
				continue
		effects.append(effect)
	return effects


func _check_parity() -> void:
	var reference_locale: String = L10n.locales[0]
	var reference := InspectionLibrary.new()
	# get_ids()/get_inspection() read the library's own locale, so the two shells
	# used for the comparison must be told which language they are holding.
	reference._locale = reference_locale
	for locale in L10n.locales:
		if locale == reference_locale:
			reference._entries[reference_locale] = _entries[reference_locale]
			continue
		var other := InspectionLibrary.new()
		other._locale = locale
		other._entries[locale] = _entries[locale]
		errors.append_array(
			DialogueParity.compare_inspections(reference, other, reference_locale, locale)
		)


func _source_or_error(source_name: String, context: String, fallback: int) -> int:
	var value := NarrativeEntry.source_from_id(source_name)
	if value < 0:
		errors.append("%s: unknown source '%s'." % [context, source_name])
		return fallback
	return value
