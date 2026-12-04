extends RefCounted
## Moving the developer to a room, through the game's own transition - or saying why that
## room cannot be entered safely from here.
##
## **This is not a scene change.** `change_scene_to_file()` would free the world and rebuild it
## from `main.tscn`, losing the player, the camera rig, the story director and every node a
## running game holds - a debugging tool that does that produces a second, different bug. The
## game already has one owner of "move the player to another room": `LocationHost` performs a
## transactional swap, and `OpeningSequence` owns the beat lock and the camera framing that
## make a swap legal. A teleport goes **through those**, so the arrival is the arrival a door
## would have produced.
##
## **What it will not do**, and why:
##
## * It will not write the player's save. `LocationHost.load_location()` does not save; the
##   game's own checkpoint writes (`OpeningSequence.autosave()`, `LocationFlow._checkpoint()`)
##   are the only owners of `user://save.json`, and a debug jump must not add a writer. The
##   take/evidence reports may copy the room the developer jumped to, never the save file.
## * It will not set `StoryFlags.CURRENT_LOCATION` behind the game's back. The flag describes
##   the room the player is in, and `LocationHost.hooks`/`LocationFlow` keep it correct for a
##   door. A debug jump sets it explicitly **and says so in its report**, because the player
##   is now in that room and a flag that disagreed would be the real corruption.
## * It refuses while a beat, a conversation, an inspection or a transition owns the frame -
##   and says what holds it - rather than tearing a scene out from under a running effect.
## * It refuses a room whose scene does not load, whose spawn marker is missing, or whose
##   `location_id` disagrees with the entry, with the host's own reason in the report.
##
## **Returning.** The room the developer came from is remembered with the position they stood
## at, and `return_to_origin()` performs the same transition back and puts them at that
## position (via a teleport request to the player, which is the owner of the body). The camera
## framing is reset by the transition, so the way back is not a second, silent change.

const StoryFlags := preload("res://scripts/narrative/story_flags.gd")

var last_report: Dictionary = {}
var origin: Dictionary = {}
var history: Array[Dictionary] = []


## Jumps to `location_id`. Returns `{ok, reason, note, report}`; `reason` is a short code the
## panel can branch on ("busy", "no_host", "bad_scene", "no_spawn", "refused", ...).
func jump(world: Node, location_id: StringName, spawn_id: StringName = &"") -> Dictionary:
	last_report = {}
	if world == null or not world.is_inside_tree():
		return _refuse("no_world", "没有正在运行的世界。")
	var host := world.get_node_or_null(^"LocationHost") as LocationHost
	if host == null:
		return _refuse("no_host", "这个场景没有 LocationHost，不能按房间切换。")
	var player := world.get_node_or_null(^"Player") as Node3D
	if player == null:
		return _refuse("no_player", "找不到玩家。")
	var opener := world.get_node_or_null(^"OpeningSequence") as OpeningSequence
	if opener != null and opener.is_beat_active():
		return _refuse("busy", "剧情动作正在进行，等它结束再跳。")
	var dialogue := world.get_node_or_null(^"DialogueController")
	if dialogue != null and dialogue.has_method("is_busy") and bool(dialogue.call("is_busy")):
		return _refuse("busy", "正在播放对话或检视，跳转会把角色留在中间。")
	var catalog := LocationCatalog.load_all()
	var entry := catalog.get_entry(location_id)
	if entry == null:
		return _refuse("unknown", "locations.json 里没有这个房间。")
	if not ResourceLoader.exists(entry.scene):
		return _refuse("bad_scene", "场景文件不存在：%s" % entry.scene)
	var target_spawn: StringName = spawn_id if not spawn_id.is_empty() else entry.spawn
	var previous := {
		"location_id": host.get_current().location_id if host.get_current() != null else &"",
		"position": player.global_position,
		"spawn": host.get_current_spawn(),
	}
	var started := Time.get_ticks_usec()
	var loaded := host.load_location(entry.scene, target_spawn, player, location_id)
	if not loaded:
		var transition := host.get_last_transition()
		return _refuse(
			"refused",
			"切换被拒绝（%s），房间还是原来那个。%s" % [
				String(transition.get("reason", "?")),
				String(transition.get("detail", "")),
			]
		)
	var entered := host.get_current()
	var landed: StringName = entered.location_id if entered != null else &""
	if landed != location_id:
		return _refuse("mismatch", "进入的场景自称 %s，不是 %s。" % [landed, location_id])
	# The flag describes the room the player is in. A door's transition sets it; this jump must
	# too, or the next save would describe the old room. It is named in the report so nobody
	# confuses a debug jump with a normal arrival.
	var state := world.get_tree().root.get_node_or_null(^"GameState")
	if state != null and state.has_method("set_flag"):
		state.call("set_flag", StoryFlags.CURRENT_LOCATION, location_id)
	# The first jump of a sweep remembers where it started; jumping on from B to C keeps A as
	# the origin, so "return" means "back to where I was playing", not "one step back".
	if previous["location_id"] != location_id and (origin.is_empty() or origin.get("location_id") == location_id):
		origin = previous
	origin["from"] = "debug_teleport"
	last_report = {
		"ok": true,
		"kind": "debug_teleport",
		"at_iso": _iso_time(),
		"from_location": String(previous["location_id"]),
		"from_position": previous["position"],
		"to_location": String(location_id),
		"to_spawn": String(target_spawn),
		"elapsed_ms": float(Time.get_ticks_usec() - started) / 1000.0,
		"story_flag_set": true,
		"save_written": false,
		"note": "调试跳转：不是正常剧情进入，没有写入存档。",
	}
	history.append(last_report.duplicate(true))
	if history.size() > 32:
		history.pop_front()
	return {"ok": true, "reason": "", "note": last_report["note"], "report": last_report}


## Goes back to the room the developer was in before the last jump, at the position they stood
## at. The position is restored through `PlayerController.teleport()` - the owner of the body -
## after the transition places them at the room's own spawn.
func return_to_origin(world: Node) -> Dictionary:
	if origin.is_empty():
		return _refuse("no_origin", "还没有跳转记录，不知道要回到哪里。")
	var target := StringName(String(origin.get("location_id", "")))
	if String(target).is_empty():
		return _refuse("no_origin", "上一个房间没有记录。")
	var position: Variant = origin.get("position", null)
	var result := jump(world, target, StringName(String(origin.get("spawn", ""))))
	if not bool(result.get("ok", false)):
		return result
	if world == null or not world.is_inside_tree():
		return result
	var player := world.get_node_or_null(^"Player")
	if player != null and player.has_method("teleport") and position is Vector3:
		# `PlayerController.teleport()` takes the whole pose, not a position: the rotation is
		# kept and only the origin is moved, which is enough to stand where the developer stood
		# and still be placed by the room's own transition for everything else.
		var pose := Transform3D(Basis.IDENTITY, position as Vector3)
		player.call("teleport", pose)
		last_report["return_position"] = position
	origin = {}
	return result


func has_origin() -> bool:
	return not origin.is_empty()


func _iso_time() -> String:
	var zone := Time.get_time_zone_from_system()
	var moment := Time.get_datetime_dict_from_unix_time(
		int(Time.get_unix_time_from_system()) + int(zone.get("bias", 0)) * 60
	)
	return "%04d-%02d-%02dT%02d:%02d:%02d" % [
		int(moment["year"]), int(moment["month"]), int(moment["day"]),
		int(moment["hour"]), int(moment["minute"]), int(moment["second"]),
	]


func _refuse(reason: String, note: String) -> Dictionary:
	last_report = {"ok": false, "reason": reason, "note": note, "at_iso": _iso_time()}
	return {"ok": false, "reason": reason, "note": note, "report": last_report}
