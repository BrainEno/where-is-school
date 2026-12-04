extends RefCounted
## The list of rooms the debug teleport can go to, read from the registry the game itself reads
## (#395 follow-up: scene navigator with real scenes, no filename guessing).
##
## `data/story/locations.json` is the only place a location's scene path, spawn id and entry
## conditions exist. A navigator that walked `res://scenes/locations/` and turned folder names into
## ids would drift from the game the first time a folder is renamed, would list a scene nothing
## points at, and could never show an entry condition it had to invent. So: one row per registry
## entry, and `scene_exists` is checked rather than assumed, so a listed row that would refuse is
## visibly marked instead of failing on the press.
##
## **Entry conditions** are shown two ways, and the difference is stated in the panel:
## - `declared`: what the registry itself says (`start`, `arrival_flags`, `arrival_flag`,
##   `arrival_conversation`, `objective`) - read, not inferred;
## - `reachable_now`: whether the *current* game state satisfies those declarations. Anything the
##   registry does not declare (a gate inside the room's own script, a locked door modelled as an
##   interactable, a dialogue branch) is **not** visible here, and the panel says so instead of
##   claiming a room is open. That is the honest split the issue asks for between "derived" and
##   "hand-maintained", and this file only ever derives from declared data.
##
## Nothing here moves the player. `teleport()` hands the row to `LocationHost.load_location()`,
## which is the same transaction a door uses: it refuses an unknown scene, it runs the room's
## setup, and it is what the arrival flags and the autosave hook are attached to. The debug panel
## suspend the save writer for the trip (see `debug_panel.gd`), so a teleport cannot end up in a
## player's save.

## Rows, in registry order. `{id, scene, spawn, objective, arrival_flags, start, scene_exists,
## spawn_found, declared, note}`.
var rows: Array[Dictionary] = []
var problems: Array[String] = []
var _registry: Dictionary = {}


## Reads the registry. `path` is a parameter so a test can point at a fixture; the game always
## passes `LOCATIONS`.
const LOCATIONS := "res://data/story/locations.json"


func load_registry(path: String = LOCATIONS) -> bool:
	rows.clear()
	problems.clear()
	_registry = {}
	var file := FileAccess.open(path, FileAccess.READ)
	if file == null:
		problems.append("无法读取地点表：%s" % path)
		return false
	var parsed: Variant = JSON.parse_string(file.get_as_text())
	file.close()
	if not parsed is Dictionary or not (parsed as Dictionary).get("locations") is Dictionary:
		problems.append("地点表格式无效：%s" % path)
		return false
	_registry = (parsed as Dictionary)["locations"]
	for id: String in _registry.keys():
		var entry: Variant = _registry[id]
		if not entry is Dictionary:
			problems.append("地点 %s 不是对象" % id)
			continue
		var data: Dictionary = entry
		var scene := String(data.get("scene", ""))
		if scene.is_empty():
			problems.append("地点 %s 没有 scene 字段" % id)
			continue
		var spawn := String(data.get("spawn", ""))
		rows.append({
			"id": id,
			"scene": scene,
			"spawn": spawn,
			"objective": String(data.get("objective", "")),
			"arrival_flags": data.get("arrival_flags", []),
			"arrival_flag": String(data.get("arrival_flag", "")),
			"arrival_conversation": String(data.get("arrival_conversation", "")),
			"start": bool(data.get("start", false)),
			"scene_exists": ResourceLoader.exists(scene),
			"spawn_found": null,
			"declared": _declared(data),
			"note": "",
		})
	return not rows.is_empty() and problems.is_empty()


## The entry conditions the registry declares, as one readable line. Empty means the registry says
## nothing about when this room is entered - which the panel renders as "未声明", not as "无条件".
func _declared(data: Dictionary) -> String:
	var parts: Array[String] = []
	if bool(data.get("start", false)):
		parts.append("起始房间")
	if data.get("arrival_flags") is Array and not (data["arrival_flags"] as Array).is_empty():
		var names: Array[String] = []
		for flag: Variant in (data["arrival_flags"] as Array):
			names.append(String(flag))
		parts.append("到达后设置 %s" % ", ".join(names))
	if not String(data.get("arrival_flag", "")).is_empty():
		parts.append("到达后设置 %s" % String(data["arrival_flag"]))
	if not String(data.get("arrival_conversation", "")).is_empty():
		parts.append("到达后播放 %s" % String(data["arrival_conversation"]))
	if not String(data.get("objective", "")).is_empty():
		parts.append("目标 %s" % String(data["objective"]))
	return "；".join(parts)


## Checks the spawn marker really exists in the scene, once per row, on demand - loading 23 scenes
## to look for a `Marker3D` is not something a panel may do at startup, so the panel asks for this
## when the author selects a row and the row says "未检查" until then.
func check_spawn(row: Dictionary) -> bool:
	if not bool(row.get("scene_exists", false)):
		row["spawn_found"] = false
		return false
	var packed := load(String(row["scene"])) as PackedScene
	if packed == null:
		row["spawn_found"] = false
		return false
	var state := packed.get_state()
	for index in state.get_node_count():
		if String(state.get_node_name(index)) == String(row["spawn"]):
			row["spawn_found"] = true
			return true
	# A room with no declared spawn is entered at the scene's origin, which is legitimate: the
	# registry only names one where the room needs a particular door.
	row["spawn_found"] = String(row["spawn"]).is_empty()
	return bool(row["spawn_found"])


## `{state, detail}` for the row, from the game's *declared* state only.
##
## `state` is one of:
## - `"open"`: the registry itself says nobody can be kept out - `start: true` is the one such
##   declaration, and the game's own boot proves it every run;
## - `"undetermined"`: the registry declares no prerequisite at all. That is the truth for most
##   rooms, and it is printed as such rather than as "open", because a locked door in this game is
##   modelled by the room's own script or by a conversation route, neither of which this file can
##   see. An `arrival_flags` entry is what the room *sets on arrival* - it is not a gate, and
##   treating its absence as "closed" would be the exact kind of invention the issue forbids.
##
## `flag_lookup` is `GameState.get_flag`-shaped (returns `null` for an unset flag). It is passed in
## as a callable so this file needs no autoload and a test can hand it a dictionary. It is used only
## to *report current state* (`已到达` / `尚未到达`), never to decide `state`.
func reachability(row: Dictionary, flag_lookup: Callable) -> Dictionary:
	var markers: Array[String] = []
	for flag: Variant in row.get("arrival_flags", []):
		markers.append(String(flag))
	if not String(row.get("arrival_flag", "")).is_empty():
		markers.append(String(row["arrival_flag"]))
	var seen: Array[String] = []
	var unseen: Array[String] = []
	for name: String in markers:
		var value: Variant = flag_lookup.call(name) if flag_lookup.is_valid() else null
		if value == null or value == false:
			unseen.append(name)
		else:
			seen.append(name)
	if bool(row.get("start", false)):
		return {"state": "open", "detail": "起始房间：每次新游戏都从这里开始"}
	var detail := "地点表未声明进入前提"
	if not markers.is_empty():
		detail += "；到达标记已设：%s" % (", ".join(seen) if not seen.is_empty() else "无")
		if not unseen.is_empty():
			detail += "（未设：%s）" % ", ".join(unseen)
	return {"state": "undetermined", "detail": detail}


## What the panel draws for one row.
func describe(row: Dictionary) -> String:
	var spawn := String(row.get("spawn", ""))
	var spawn_text := "场景原点" if spawn.is_empty() else spawn
	return "%s  ·  %s  ·  %s%s" % [
		String(row["id"]),
		row["scene"].get_file(),
		spawn_text,
		"" if bool(row.get("scene_exists", false)) else "  ·  [缺失] 场景不存在",
	]


## The row with this id, or `{}`.
func find(id: String) -> Dictionary:
	for row: Dictionary in rows:
		if String(row["id"]) == id:
			return row
	return {}
