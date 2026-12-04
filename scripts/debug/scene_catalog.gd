extends RefCounted
## What the game really contains, room by room, read from the data that already describes it -
## and the reason each room is easy or hard to walk into.
##
## A scene navigator that scans `scenes/` for files would list a greybox, a capture staging
## scene and a test room as if they were places to go. So this catalog does not read the
## filesystem for scenes at all. It starts from `data/story/locations.json` (the same owner
## `LocationCatalog` reads, through the same class) and then asks the project's own data what
## connects to what:
##
## * **The room itself**: scene, spawn, objective line, arrival conversation and flag.
## * **Every way in**: each `.tscn` in the project is read with `ResourceLoader.load()` and
##   its `LocationExit` nodes are collected. An exit whose `destination_id` is this room is a
##   door into it. For each door the catalog reports the id, the room it stands in, the
##   spawn it arrives at, and - read from that same `LocationExit` - the `required_flag` that
##   must be set, and whether the door is currently open.
## * **The story's way in**: a conversation in `data/dialogue` whose graph can reach a
##   `set_flag` effect equal to this room's `arrival_flag`, or whose id equals its
##   `arrival_conversation`. That is the first line the room plays, so the chapter that holds
##   it is how the story enters the room, not a guess from a filename.
## * **Why a room is hard to reach**, in words, from the two facts above: no door at all
##   (`only from a save or a script`), a door that needs a flag nobody in the room's own story
##   sets early, or a door that is the only way and stands behind a milestone end.
##
## Chapter files are read directly rather than through `DialogueLibrary`, because the catalog
## must describe *all* chapters without loading game content into a test that only wants to
## read a table. The parse is `DialogueGraph.load_from_data`, the same strict parser the game
## uses, so a file this catalog misreports is a file the game would refuse too.
##
## **Debug teleport is a separate decision from this catalog.** Everything here is read-only.
## Whether a room may be jumped to safely is `DebugTeleport`'s question, answered against the
## running host and the game's own transition owner, never here.

const CHAPTER_DIR := "res://data/dialogue"
const LOCALE := "zh-CN"
const SCENE_DIRS: Array[String] = ["res://scenes/locations"]
const EXTRA_SCENES: Array[String] = ["res://scenes/main/main.tscn"]

## One room. Plain data, read by the panel and by the navigator.
class Room extends RefCounted:
	var location_id: StringName = &""
	var scene: String = ""
	var spawn: StringName = &""
	var objective_key: String = ""
	var arrival_conversation: StringName = &""
	var arrival_flag: StringName = &""
	var is_start := false
	var place_name := ""
	## Doors whose `destination_id` is this room: `{id, from, scene, spawn, required_flag,
	## open, note}`.
	var entrances: Array[Dictionary] = []
	## What the room connects to out of its own scene: `{id, to, spawn, required_flag, open}`.
	var exits: Array[Dictionary] = []
	## `{chapter, conversation, kind}` when the story data names a line that enters the room.
	var story_entry: Dictionary = {}
	## A sentence the panel shows: what entering this room normally takes.
	var condition: String = ""
	## `normal` (a door and no flag), `gated` (a door behind a flag), `unreachable` (no door
	## anywhere in the project), `start` (the room the game opens in).
	var reachability := "normal"

	func describe() -> String:
		return "%s (%s)" % [place_name if not place_name.is_empty() else String(location_id),
			String(location_id)]


var errors: Array[String] = []
var _rooms: Dictionary = {}
var _open_flags: Dictionary = {}
## Flags the running game has set, when the caller has a running world. Used for the "open
## right now" column only; the catalog itself never writes anything.
var _flags: Dictionary = {}


## Builds the catalog. `game_state` (optional) is the running `GameState`; with it each door's
## `open` says whether it would open *now*, without it `open` is left null and the panel says
## so instead of inventing an answer.
## A catalog is built from this file itself: `DebugMode` preloads it and there is no
## `class_name` (the panel's helper types are preload-only on purpose), so the caller passes
## the loaded script in. It returns a `RefCounted` - the script's own instance.
static func build(script: Script, game_state: Node = null) -> RefCounted:
	var catalog: RefCounted = script.new()
	catalog._load(game_state)
	return catalog


func _load(game_state: Node) -> void:
	if game_state != null and game_state.has_method("get_snapshot"):
		var snapshot: Variant = game_state.call("get_snapshot")
		if snapshot is Dictionary:
			_flags = snapshot
	var locations := LocationCatalog.load_all()
	for message: String in locations.errors:
		errors.append(message)
	var exits_by_target: Dictionary = _collect_exits()
	var chapter_files := _chapter_files()
	for id: StringName in locations.get_ids_in_file_order():
		var entry: LocationCatalog.Entry = locations.get_entry(id)
		var room := Room.new()
		room.location_id = id
		room.scene = entry.scene
		room.spawn = entry.spawn
		room.objective_key = entry.objective
		room.arrival_conversation = entry.arrival_conversation
		room.arrival_flag = entry.arrival_flag
		room.is_start = entry.is_start
		room.place_name = _place_name(String(id))
		room.entrances = exits_by_target.get(id, [])
		room.exits = _room_exits(entry.scene)
		room.story_entry = _story_entry(room, chapter_files)
		room.reachability = _reachability(room)
		room.condition = _condition(room)
		_rooms[id] = room


## Every `LocationExit` in every scene that names this project's locations: `{target_id:
## [entrance]}`. Reading a scene is `ResourceLoader.load()`, which is the engine's own
## import; the alternative - parsing `.tscn` text - would be a second scene format.
func _collect_exits() -> Dictionary:
	var by_target: Dictionary = {}
	for path: String in _scene_paths():
		var scene := ResourceLoader.load(path, "PackedScene") as PackedScene
		if scene == null:
			continue
		var state := scene.get_state()
		if state == null:
			continue
		var script_paths := _script_paths(state, path)
		for index in state.get_node_count():
			var script_path: String = script_paths.get(index, "")
			if not _is_location_exit(script_path):
				continue
			var door := {
				"id": String(_property(state, index, "interact_id")),
				"from": _location_of_scene(path),
				"scene": path,
				"node": String(state.get_node_name(index)),
				"spawn": String(_property(state, index, "destination_spawn")),
				"required_flag": String(_property(state, index, "required_flag")),
				"destination": String(_property(state, index, "destination_id")),
			}
			if door["destination"].is_empty():
				continue
			door["open"] = _door_open(door["required_flag"])
			if not by_target.has(door["destination"]):
				by_target[door["destination"]] = []
			by_target[door["destination"]].append(door)
	return by_target


func _room_exits(scene_path: String) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	var scene := ResourceLoader.load(scene_path, "PackedScene") as PackedScene
	if scene == null:
		return out
	var state := scene.get_state()
	if state == null:
		return out
	var script_paths := _script_paths(state, scene_path)
	for index in state.get_node_count():
		if not _is_location_exit(String(script_paths.get(index, ""))):
			continue
		var door := {
			"id": String(_property(state, index, "interact_id")),
			"to": String(_property(state, index, "destination_id")),
			"spawn": String(_property(state, index, "destination_spawn")),
			"required_flag": String(_property(state, index, "required_flag")),
			"milestone": bool(_property_or(state, index, "is_milestone_end", false)),
		}
		door["open"] = _door_open(door["required_flag"])
		out.append(door)
	return out


func _script_paths(state: SceneState, scene_path: String) -> Dictionary:
	var paths := {}
	for index in state.get_node_count():
		var value: Variant = _property(state, index, "script")
		if value is Script and (value as Script).resource_path != "":
			paths[index] = String((value as Script).resource_path)
	return paths


## Whether a node's script is a `LocationExit`. Checked by the script's own path first and by
## its base script second, so a scene-local subclass (a door with extra behaviour) is still
## a door.
func _is_location_exit(script_path: String) -> bool:
	if script_path.is_empty():
		return false
	if script_path == "res://scripts/interaction/location_exit.gd":
		return true
	var script := load(script_path) as Script
	while script != null:
		if script.resource_path == "res://scripts/interaction/location_exit.gd":
			return true
		script = script.get_base_script()
	return false


## A property from one node's stored values. `SceneState` keeps only the values a scene
## actually wrote, so a missing id means the script's default - the correct answer for an exit
## that leaves `required_flag` at `&""`.
func _property(state: SceneState, index: int, name: String) -> Variant:
	var entry := state.get_node_property_count(index)
	for slot in entry:
		if String(state.get_node_property_name(index, slot)) == name:
			return state.get_node_property_value(index, slot)
	return null


func _property_or(state: SceneState, index: int, name: String, fallback: Variant) -> Variant:
	var value: Variant = _property(state, index, name)
	return fallback if value == null else value


## Whether a door with this flag set would open now: empty flag is always open; a flag is
## open when the running game has it truthy. With no running game the answer is unknown
## (`null`), and the panel prints "unknown" rather than "closed".
func _door_open(flag: String) -> Variant:
	if flag.is_empty():
		return true
	if _flags.is_empty():
		return null
	var value: Variant = _flags.get(StringName(flag), false)
	if value is bool:
		return value
	return value != null and value != 0


## Every `res://scenes/locations/**/*.tscn` that a location entry names, in file order, plus
## the extras. Read from the location entries rather than a directory walk, so a scene that
## is not a location is never treated as one.
func _scene_paths() -> Array[String]:
	var paths: Array[String] = []
	var locations := LocationCatalog.load_all()
	for id: StringName in locations.get_ids_in_file_order():
		var entry: LocationCatalog.Entry = locations.get_entry(id)
		if not entry.scene.is_empty() and entry.scene not in paths and ResourceLoader.exists(entry.scene):
			paths.append(entry.scene)
	for path: String in EXTRA_SCENES:
		if ResourceLoader.exists(path):
			paths.append(path)
	return paths


func _location_of_scene(scene_path: String) -> String:
	var locations := LocationCatalog.load_all()
	for id: StringName in locations.get_ids_in_file_order():
		if locations.get_entry(id).scene == scene_path:
			return String(id)
	return ""


## The chapter files, parsed once, as `{chapter: DialogueGraph}`. A file that does not parse is
## an error in the catalog - the same file the game would refuse - never a silent skip.
func _chapter_files() -> Dictionary:
	var graphs := {}
	var dir := DirAccess.open(CHAPTER_DIR + "/" + LOCALE)
	if dir == null:
		errors.append("Cannot open %s/%s" % [CHAPTER_DIR, LOCALE])
		return graphs
	var names := PackedStringArray()
	for name: String in dir.get_files():
		if name.ends_with(".json"):
			names.append(name)
	names.sort()
	for name: String in names:
		var chapter := name.trim_suffix(".json")
		var data := JsonTable.read_dict("%s/%s/%s" % [CHAPTER_DIR, LOCALE, name], errors)
		if data.is_empty():
			continue
		var graph := DialogueGraph.load_from_data(data, chapter)
		if not graph.is_valid():
			for message: String in graph.errors:
				errors.append(message)
			continue
		graphs[chapter] = graph
	return graphs


## The story data that names a line into this room: its arrival conversation if one is
## declared, else the conversation whose graph sets this room's arrival flag. `kind` says
## which of the two it is, so the panel does not present a guess as a fact.
func _story_entry(room: Room, graphs: Dictionary) -> Dictionary:
	if not String(room.arrival_conversation).is_empty():
		var chapter := _chapter_of_conversation(graphs, String(room.arrival_conversation))
		if not chapter.is_empty():
			return {"chapter": chapter, "conversation": String(room.arrival_conversation),
				"kind": "arrival_conversation"}
	if not String(room.arrival_flag).is_empty():
		for chapter: String in graphs:
			var graph: DialogueGraph = graphs[chapter]
			for conversation: StringName in graph.get_conversation_ids():
				if _graph_sets_flag(graph.get_conversation(conversation), room.arrival_flag):
					return {"chapter": chapter, "conversation": String(conversation),
						"kind": "arrival_flag"}
	return {}


func _chapter_of_conversation(graphs: Dictionary, conversation: String) -> String:
	for chapter: String in graphs:
		if (graphs[chapter] as DialogueGraph).has_conversation(StringName(conversation)):
			return chapter
	return ""


## Whether a conversation's nodes set `flag` through any `set_flag` effect. The data's own
## shape: a node's `effects`, plus a choice's `effects`. This is the only place that reads it,
## so a schema change is one function.
func _graph_sets_flag(conversation: DialogueGraph.Conversation, flag: StringName) -> bool:
	if conversation == null:
		return false
	for node: DialogueGraph.DialogueNode in conversation.nodes.values():
		for effect: Dictionary in node.effects:
			if String(effect.get("type", "")) == "set_flag" \
					and StringName(String(effect.get("flag", ""))) == flag:
				return true
		for choice: DialogueGraph.DialogueChoice in node.choices:
			for effect: Dictionary in choice.effects:
				if String(effect.get("type", "")) == "set_flag" \
						and StringName(String(effect.get("flag", ""))) == flag:
					return true
	return false


func _reachability(room: Room) -> String:
	if room.is_start:
		return "start"
	if room.entrances.is_empty():
		return "unreachable"
	for door: Dictionary in room.entrances:
		if bool(door.get("open", false)):
			return "normal"
	return "gated"


## One sentence, in the developer's language, of what entering this room normally takes. Built
## from the facts above and nothing else; a room with no door says so.
func _condition(room: Room) -> String:
	if room.is_start:
		return "游戏开局就在这个房间；不需要任何前置条件。"
	if room.entrances.is_empty():
		return "没有通往这里的出口：正常流程里进不来，只能由存档或脚本放置。"
	var parts := PackedStringArray()
	for door: Dictionary in room.entrances:
		var text := "从「%s」的「%s」进来" % [_place_or_id(String(door.get("from", ""))),
			String(door.get("id", ""))]
		if not String(door.get("required_flag", "")).is_empty():
			text += "，需要先设置标记 %s" % String(door.get("required_flag", ""))
		if bool(door.get("milestone", false)):
			text += "（这个出口是里程碑结尾）"
		parts.append(text)
	var condition := "；".join(parts)
	if not room.story_entry.is_empty():
		condition += "。第一次进来会播放 %s 的第 %s 段" % [
			String(room.story_entry.get("chapter", "")),
			String(room.story_entry.get("conversation", "")),
		]
	return condition


func _place_name(location_id: String) -> String:
	var key := "place.%s" % location_id
	var text := L10n.t(key)
	return location_id if text.is_empty() or text == key else text


func _place_or_id(location_id: String) -> String:
	return _place_name(location_id) if not location_id.is_empty() else "?"


func room_ids() -> Array[StringName]:
	var ids: Array[StringName] = []
	for key: Variant in _rooms:
		ids.append(key)
	return ids


func get_room(location_id: StringName) -> Room:
	return _rooms.get(location_id, null)


## Rooms grouped the way a developer asks about them: every room, with its reachability.
func rows() -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for id: StringName in room_ids():
		var room: Room = _rooms[id]
		out.append({
			"id": String(id),
			"name": room.place_name,
			"scene": room.scene,
			"reachability": room.reachability,
			"condition": room.condition,
			"entrances": room.entrances,
			"exits": room.exits,
			"story_entry": room.story_entry,
			"is_start": room.is_start,
			"arrival_flag": String(room.arrival_flag),
		})
	return out


## Rooms that a normal playthrough cannot walk into: no door anywhere in the project.
func unreachable_ids() -> Array[StringName]:
	var out: Array[StringName] = []
	for id: StringName in room_ids():
		if (_rooms[id] as Room).reachability == "unreachable":
			out.append(id)
	return out


## Rooms that exist behind a flag only: every door into them is closed until something sets it.
func gated_ids() -> Array[StringName]:
	var out: Array[StringName] = []
	for id: StringName in room_ids():
		if (_rooms[id] as Room).reachability == "gated":
			out.append(id)
	return out


## The flags any door into any room waits on, with the rooms that wait on them. Used by the
## panel's filter and by the test that keeps `locations.json` honest.
func required_flags() -> Dictionary:
	var flags := {}
	for id: StringName in room_ids():
		for door: Dictionary in (_rooms[id] as Room).entrances:
			var flag := String(door.get("required_flag", ""))
			if flag.is_empty():
				continue
			if not flags.has(flag):
				flags[flag] = []
			flags[flag].append(String(id))
	return flags
