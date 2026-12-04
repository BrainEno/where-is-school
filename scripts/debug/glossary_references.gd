extends RefCounted
## Where a glossary key is used in the shipped data - the answer to "if I rename this, what else
## says the old name?".
##
## The scan is one pass over four corpora, done once and cached, because the alternative is
## re-reading every dialogue chapter on each keystroke of the panel's search box:
##
## | Corpus                 | Source label | Why it counts as a use                                     |
## |------------------------|--------------|------------------------------------------------------------|
## | `data/dialogue/**`     | `dialogue`   | a chapter names the key in a line or an effect             |
## | `data/inspections/**`  | `inspection` | a检视 row points at the key                                |
## | `scenes/**/*.tscn`     | `scene`      | a node property holds the key                              |
## | `scripts/**/*.gd`      | `code`       | a prompt/place key is built as a string in code            |
##
## The match is a **quoted literal**, which is how the runtime names a key: `"place.classroom"` in
## JSON and code, and `&"prompt.blackboard"` where a `.tscn` property is a `StringName`. A bare
## substring would match `place.classroom_door` when looking for `place.classroom`, and a rename
## judged on that would be wrong in the most expensive direction - it would claim a use that does
## not exist, or miss the one that does. Both quoted forms are therefore checked, and a key built
## from a template (`"place.%s" % id`) counts as used where its template appears.
##
## Every key is also always `locale` (the string table itself is where it is defined), which is
## not a use and is listed first so a reader can tell a defined-but-unused key from a missing one.
##
## This class does not edit anything and holds no state beyond the cache; `GlossaryEditor` owns it
## and is the only caller.

const CORPORA := [
	{"directory": "data/dialogue", "source": "dialogue", "suffix": ".json"},
	{"directory": "data/inspections", "source": "inspection", "suffix": ".json"},
	{"directory": "scenes", "source": "scene", "suffix": ".tscn"},
	{"directory": "scripts", "source": "code", "suffix": ".gd"},
]
## Directories under `scripts/` that are **not** part of the game the glossary describes. The
## developer tools name keys in their own comments and in this file's own constants; scanning them
## would make every key the tools happen to mention look used, which is exactly the answer the
## audit exists to get right. The story editor is excluded for the same reason: it edits text, it
## does not render it to a player.
const CODE_SKIP := ["scripts/debug", "scripts/story_editor"]
## How the code names a key it builds at runtime: `"place.%s" % id`. A key with a dot is used when
## its template appears, even though the full literal never does - without this, every room name
## would be reported unused, which is the opposite of true.
const TEMPLATE_SUFFIX := ".%s"

var _cache: Dictionary = {}


## The sources that use `key`, in a stable order (`locale` first, then the corpora in the order
## above). `keys` is the whole table, passed in so the scan knows what to look for without
## loading the editor's data a second time; an empty list means nothing to search.
func for_key(key: String, keys: Array[String]) -> Array[String]:
	if _cache.is_empty():
		_build(keys)
	var out: Array[String] = []
	for source: Variant in _cache.get(key, []):
		out.append(String(source))
	return out


## The whole map, for an audit that asks about every key at once: `{key: [sources]}`.
func all(keys: Array[String]) -> Dictionary:
	if _cache.is_empty():
		_build(keys)
	return _cache.duplicate(true)


func clear() -> void:
	_cache.clear()


func _build(keys: Array[String]) -> void:
	_cache.clear()
	for key: String in keys:
		var sources: Array[String] = []
		_cache[key] = sources
	for corpus: Dictionary in CORPORA:
		_scan(
			String(corpus["directory"]), String(corpus["source"]), String(corpus["suffix"])
		)
	for key: String in keys:
		(_cache[key] as Array).append("locale")


func _scan(directory: String, source: String, suffix: String) -> void:
	for path: String in files(directory, suffix):
		if source == "code" and _skipped(path):
			continue
		var text := _read(path)
		if text.is_empty():
			continue
		for key: String in _cache:
			if _literal_hit(text, key) or _template_hit(text, key):
				var rows: Array = _cache[key]
				if source not in rows:
					rows.append(source)


## Whether `text` names `key` as a quoted string or a quoted `StringName`.
static func _literal_hit(text: String, key: String) -> bool:
	return text.contains("\"" + key + "\"") or text.contains("&\"" + key + "\"")


## Whether `text` builds `key` from a template instead of naming it: `place.classroom` is used by
## the code that says `"place.%s" % location_id`.
static func _template_hit(text: String, key: String) -> bool:
	var dot := key.rfind(".")
	if dot <= 0:
		return false
	var stem := key.left(dot) + TEMPLATE_SUFFIX
	return text.contains("\"" + stem + "\"") or text.contains("&\"" + stem + "\"")


static func _skipped(path: String) -> bool:
	for directory: String in CODE_SKIP:
		if path.begins_with(directory + "/"):
			return true
	return false


## Every file under `directory` with `suffix`, sorted, recursing into subdirectories. `res://`
## paths only: this reads the project's own data to answer a question about it.
static func files(directory: String, suffix: String) -> Array[String]:
	var out: Array[String] = []
	var dir := DirAccess.open(directory)
	if dir == null:
		return out
	dir.list_dir_begin()
	var name := dir.get_next()
	while not name.is_empty():
		var path := directory.path_join(name)
		if dir.current_is_dir():
			if not name.begins_with("."):
				out.append_array(files(path, suffix))
		elif name.ends_with(suffix):
			out.append(path)
		name = dir.get_next()
	dir.list_dir_end()
	out.sort()
	return out


func _read(path: String) -> String:
	var file := FileAccess.open(path, FileAccess.READ)
	if file == null:
		return ""
	var text := file.get_as_text()
	file.close()
	return text
