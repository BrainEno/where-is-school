extends SceneTree
## Every way out of a room can be seen when the player is pointed at it.
##
## ENTRY-002: the prompt and the highlight of a door must agree in both directions. The
## highlight of an exit is the outline traced around the meshes `get_outline_meshes()`
## resolves. An exit whose outline paths resolve to nothing, or to meshes that are hidden,
## shows its prompt with no visible cue; the player then cannot tell which opening the
## prompt belongs to. That includes the special entrances: the fence gap in the playground
## (the milestone end), the site's porch and climb, and the hidden passages.
##
## For every location scene under scenes/locations, instanced into the running tree:
##
## 1. every LocationExit resolves at least one visible mesh to outline;
## 2. every outline or support path the exit names resolves to a node;
## 3. no two exits in one scene share an interact_id (two controllers for one door would
##    fight over the highlight and the prompt);
## 4. every exit with a destination names a prompt key that the locale tables define.
##
## Hover and leave (the controller's highlight following the target) are covered by
## interaction_hover_test.gd; this test checks the geometry and wiring each cue depends on,
## for every shipped door rather than the handful a test happened to pick.
##
## Failures print the scene, the exit, and what is wrong, so the fix can be found without
## a search.

const Harness = preload("res://tests/test_harness.gd")
const LOCATIONS_DIR := "res://scenes/locations"
const EN_STRINGS := "res://data/locale/en.json"
const ZH_STRINGS := "res://data/locale/zh-CN.json"

var _failures: Array[String] = []
var _scenes_checked := 0
var _exits_checked := 0


func _initialize() -> void:
	Harness.arm_watchdog(self, 360.0, "entry_cue_test.gd")
	call_deferred("_run")


func _run() -> void:
	var autoloads := Harness.ensure_state_autoloads(self)
	if autoloads["game_state"] == null or autoloads["narrative_state"] == null:
		Harness.finish(self, ["State autoloads are unavailable."], "")
		return
	Harness.clear_session_state(self)

	var keys := _locale_keys()
	if keys.is_empty():
		Harness.finish(self, ["Could not read the locale tables."], "")
		return

	for scene_path in _location_scenes():
		await _check_scene(scene_path, keys)

	if _exits_checked == 0:
		_failures.append("No LocationExit was found in any location scene; the check saw nothing.")
	Harness.finish(
		self,
		_failures,
		"entry cues: %d exit(s) in %d scene(s) each have a visible outline, resolvable paths, a unique id and a defined prompt."
		% [_exits_checked, _scenes_checked],
	)


func _check_scene(scene_path: String, keys: Dictionary) -> void:
	var packed := load(scene_path) as PackedScene
	if packed == null:
		_failures.append("%s could not be loaded." % scene_path)
		return
	var scene := packed.instantiate() as Node3D
	if scene == null:
		_failures.append("%s did not instantiate as a Node3D." % scene_path)
		return
	root.add_child(scene)
	# Two frames: the props' transforms settle, and visibility reaches the meshes.
	await process_frame
	await process_frame
	_scenes_checked += 1

	var seen_ids := {}
	for exit_node in _exits_in(scene):
		var exit := exit_node as LocationExit
		_exits_checked += 1
		var where := "%s: exit '%s'" % [scene_path.get_file(), exit.name]
		var id := String(exit.interact_id)
		if id.is_empty():
			_failures.append("%s has no interact_id." % where)
		elif seen_ids.has(id):
			_failures.append("%s: interact_id '%s' is already used by '%s' in this scene; two controllers would fight over one door." % [where, id, seen_ids[id]])
		else:
			seen_ids[id] = exit.name

		_check_outline(exit, where)
		_check_prompt_key(exit, where, keys)

	root.remove_child(scene)
	scene.free()
	await process_frame


## The outline must trace something the player can see. A door with no visible mesh still
## shows its prompt, so the cue would be text with nothing pointing at it.
func _check_outline(exit: LocationExit, where: String) -> void:
	var paths := exit.outline_paths if not exit.outline_paths.is_empty() else exit.support_paths
	for path in paths:
		if exit.get_node_or_null(NodePath(path)) == null:
			_failures.append("%s: outline/support path '%s' resolves to no node, so part of the cue is missing. Fix the path in the scene file." % [where, path])
	var meshes := exit.get_outline_meshes()
	if meshes.is_empty():
		_failures.append("%s: no visible mesh to outline (paths: %s). The prompt would show with no highlight. Fix outline_paths in the scene, or make the mesh visible." % [where, str(paths)])
	_check_hover(exit, where)


## Pointing at a door reveals its outline; looking away conceals it at once. The controller
## drives exactly these two calls (`InteractionController._set_highlighted`), so this is the
## same path a player's hover takes, one door at a time.
func _check_hover(exit: LocationExit, where: String) -> void:
	exit.set_highlighted(true)
	var cue := exit.get_cue()
	if exit.is_highlighted() == false or cue == null or not cue.is_revealed():
		_failures.append("%s: hovering does not reveal its cue." % where)
	elif not cue.is_outlining():
		_failures.append("%s: hovering shows the fallback diamond, not an outline of the door; its meshes were not traced." % where)
	exit.set_highlighted(false)
	if exit.is_highlighted() or (cue != null and cue.is_revealed()):
		_failures.append("%s: leaving the door does not conceal its cue, so the outline would stay after the player looks away." % where)


## The prompt key must be a key both locales define. (Non-empty text per locale is also
## checked by the connection contract; this is the runtime view of the same key.)
func _check_prompt_key(exit: LocationExit, where: String, keys: Dictionary) -> void:
	if exit.is_milestone_end or exit.prompt_key.is_empty():
		return
	for locale in ["en", "zh-CN"]:
		if not keys[locale].has(exit.prompt_key):
			_failures.append("%s: prompt key '%s' is not defined in %s." % [where, exit.prompt_key, locale])


func _exits_in(node: Node) -> Array[Node]:
	var found: Array[Node] = []
	for child in node.find_children("*", "LocationExit", true, false):
		found.append(child)
	return found


## Each location is one folder whose root scene shares its name (`classroom/classroom.tscn`).
## Other scenes in the folder are parts of a location (a terminal's screen, say), not rooms.
func _location_scenes() -> Array[String]:
	var scenes: Array[String] = []
	var dirs := DirAccess.get_directories_at(LOCATIONS_DIR)
	dirs.sort()
	for dir_name in dirs:
		var scene_path := "%s/%s/%s.tscn" % [LOCATIONS_DIR, dir_name, dir_name]
		if FileAccess.file_exists(scene_path):
			scenes.append(scene_path)
	return scenes


func _locale_keys() -> Dictionary:
	var result := {}
	for pair in [["en", EN_STRINGS], ["zh-CN", ZH_STRINGS]]:
		var text := FileAccess.get_file_as_string(pair[1])
		var parsed = JSON.parse_string(text)
		if typeof(parsed) != TYPE_DICTIONARY or not parsed.has("strings"):
			return {}
		result[pair[0]] = parsed["strings"]
	return result
