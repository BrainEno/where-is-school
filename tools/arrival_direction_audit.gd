extends SceneTree
## ARRIVAL DIRECTION AUDIT - what the arrival heading of every connection reads
## like on screen, and which doors reverse it.
##
## The camera rig keeps one world orientation in every room (its offset is in
## world axes and it never rotates), so a world heading always reads the same
## way on screen and only the room's own layout decides whether an arrival
## shows the character's face or their back. This tool re-derives that table
## from the real scenes, so the numbers in `docs/ARRIVAL_DIRECTION.md` can be
## checked against the engine rather than read out of the text files.
##
## It is a report, not a gate: it prints the table and exits 0. It only exits
## nonzero when its own arithmetic is wrong - the eight doorway headings that
## `tests/corridor_art_test.gd` already pins as world vectors are the self-check.
##
##   godot --headless --path . --script res://tools/arrival_direction_audit.gd

const CATALOG_PATH := "res://data/story/locations.json"
const MAIN_SCENE := "res://scenes/main/main.tscn"
const REPORT_PATH := "res://docs/ARRIVAL_DIRECTION.md"

## The doorway headings `tests/corridor_art_test.gd` pins as world vectors. If
## the rotation arithmetic here disagrees with the shipped contract, the audit
## is wrong and says so rather than printing a confident table.
const SELF_CHECK: Array = [
	["corridor", "FromTeachingEntrance", Vector3.FORWARD],
	["corridor", "FromSchoolyard", Vector3.FORWARD],
	["front_yard", "FromCorridor", Vector3.RIGHT],
	["playground", "FromCorridor", Vector3.BACK],
	["north_grove", "FromFrontYard", Vector3.BACK],
	["north_grove", "FromPlayground", Vector3.RIGHT],
	["alley", "FromPlayground", Vector3.BACK],
	["playground", "FromAlley", Vector3.FORWARD],
]

## The rig's default framing, read once from the shipped scene.
var _view := Vector3.ZERO
var _right := Vector3.ZERO


func _initialize() -> void:
	if not _read_camera_axes():
		push_error("ARRIVAL_DIRECTION_AUDIT: the camera rig could not be read.")
		quit(1)
		return
	var catalog := _load_catalog()
	if catalog.is_empty():
		push_error("ARRIVAL_DIRECTION_AUDIT: %s parsed to no locations." % CATALOG_PATH)
		quit(1)
		return

	var spawns := _read_spawns(catalog)
	var rows := _read_rows(catalog, spawns)
	var failures := _self_check(spawns)

	print("ARRIVAL DIRECTION AUDIT")
	print("  view axis (world): %s" % str(_view))
	print("  screen right (world): %s" % str(_right))
	print("  connections read: %d" % rows.size())
	print("")
	print("%-16s %-18s %-16s %-19s %-9s %-12s %-7s %s" % [
		"FROM", "EXIT", "TO", "SPAWN", "HEADING", "SCREEN", "HAND", "WALK"
	])
	for row: Dictionary in rows:
		print("%-16s %-18s %-16s %-19s %-9s %-12s %-7s %.1f" % [
			row["from"], row["exit"], row["to"], row["spawn"],
			_compass(row["heading"]), _screen_of(row["heading"]),
			_hand_of(row["heading"]), row["walk"],
		])

	var flips := _flips(rows)
	print("")
	print("screen flips (the facing reverses with the direction of travel): %d of %d" % [
		flips.size(), rows.size()
	])
	for row: Dictionary in flips:
		print("  %s/%s -> %s/%s" % [row["from"], row["exit"], row["to"], row["spawn"]])
	print("")
	print("lateral differences (the facing holds, the side of the screen changes): %d" % [
		_lateral(rows).size()
	])
	for row: Dictionary in _lateral(rows):
		print("  %s/%s -> %s/%s" % [row["from"], row["exit"], row["to"], row["spawn"]])

	failures.append_array(_check_report(rows, flips))
	if failures.is_empty():
		print(
			"PASS: every connection's arrival heading, and the report's tables, agree with the scenes."
		)
		quit(0)
		return
	for failure: String in failures:
		push_error("TEST FAILURE: %s" % failure)
	print("FAIL: %d problem(s) found." % failures.size())
	quit(1)


# --- the camera's own axes ----------------------------------------------------


## The rig's default framing, read from the shipped scene: the offset is in
## world axes and the camera always looks at the player from it, so the view and
## the screen's right axis are the same in every room.
func _read_camera_axes() -> bool:
	var packed := load(MAIN_SCENE) as PackedScene
	if packed == null:
		return false
	var main := packed.instantiate()
	var rig := main.get_node_or_null(NodePath("CameraRig")) as CameraRig
	if rig == null:
		main.free()
		return false
	var look := Vector3(0.0, rig.target_height, 0.0) - rig.offset
	var basis := Basis.looking_at(look, Vector3.UP)
	_view = _flat(-basis.z)
	_right = _flat(basis.x)
	main.free()
	return not _view.is_zero_approx() and not _right.is_zero_approx()


# --- the scenes ---------------------------------------------------------------


func _load_catalog() -> Dictionary:
	var file := FileAccess.open(CATALOG_PATH, FileAccess.READ)
	if file == null:
		return {}
	var parsed: Variant = JSON.parse_string(file.get_as_text())
	if not (parsed is Dictionary) or not parsed.has("locations"):
		return {}
	return parsed["locations"]


## Every spawn marker of every location, with the world heading it declares.
func _read_spawns(catalog: Dictionary) -> Dictionary:
	var out: Dictionary = {}
	for location_id: String in catalog:
		var scene_path := String(catalog[location_id]["scene"])
		var root := _instantiate(scene_path)
		if root == null:
			continue
		var points := root.get_node_or_null(NodePath("SpawnPoints"))
		if points != null:
			for child in points.get_children():
				var marker := child as Marker3D
				if marker == null or not marker.is_in_group("spawn_point"):
					continue
				out["%s/%s" % [location_id, marker.name]] = {
					"heading": _flat(-_scene_transform(marker).basis.z),
					"facing": bool(marker.get_meta("entry_facing", false)),
					"walk": float(marker.get_meta("entry_walk", 0.0)),
				}
		root.free()
	return out


## Every non-milestone exit, with the arrival heading it lands on.
func _read_rows(catalog: Dictionary, spawns: Dictionary) -> Array:
	var out: Array = []
	for location_id: String in catalog:
		var scene_path := String(catalog[location_id]["scene"])
		var root := _instantiate(scene_path)
		if root == null:
			continue
		var location := root as LocationRoot
		if location != null:
			for interactable in location.get_interactables():
				var exit := interactable as LocationExit
				if exit == null or exit.is_milestone_end:
					continue
				var key := "%s/%s" % [exit.destination_id, exit.destination_spawn]
				if not spawns.has(key):
					push_warning("ARRIVAL_DIRECTION_AUDIT: no spawn '%s'." % key)
					continue
				out.append({
					"from": location_id,
					"exit": String(exit.name),
					"to": String(exit.destination_id),
					"spawn": String(exit.destination_spawn),
					"heading": spawns[key]["heading"],
					"walk": spawns[key]["walk"],
				})
		root.free()
	return out


func _instantiate(scene_path: String) -> Node:
	var packed := load(scene_path) as PackedScene
	if packed == null:
		return null
	return packed.instantiate()


## A node's place in the scene it was loaded from. The scenes are read without
## being put in the tree - a location scene runs its navigation bake and its
## ambience on `_ready`, and an audit has no business starting either - so the
## transform is composed from the parents instead of read from the engine.
##
## Every location scene's root carries an identity transform and `LocationHost`
## adds the scene to the tree as it is, so this is the world transform the
## player is placed at.
func _scene_transform(node: Node3D) -> Transform3D:
	var xform := node.transform
	var parent := node.get_parent()
	while parent is Node3D:
		xform = (parent as Node3D).transform * xform
		parent = parent.get_parent()
	return xform


# --- the report ---------------------------------------------------------------


## A door flips when the direction the player walks into it and the direction
## they face on arrival read differently on screen. The walking-in direction is
## the reverse connection's arrival heading, negated: the player came in through
## that door and walked away from it, so they walk back towards it.
##
## The facing is the criterion, and the facing is what "the character turned
## around on screen" means: a door whose two rooms are mirrored relative to
## each other makes the two directions opposite on screen, and a door whose two
## rooms are merely rotated keeps the facing and moves the character to the
## other side of the screen. The latter is counted separately.
func _flips(rows: Array) -> Array:
	var out: Array = []
	for row: Dictionary in rows:
		var reverse: Dictionary = _reverse_of(row, rows)
		if reverse.is_empty():
			continue
		var reverse_heading: Vector3 = reverse["heading"]
		var arrival_heading: Vector3 = row["heading"]
		if _screen_of(-reverse_heading) != _screen_of(arrival_heading):
			var flipped := row.duplicate()
			flipped["walking_in"] = -reverse_heading
			out.append(flipped)
	return out


## The same pair, but the character keeps its facing and moves across the screen.
func _lateral(rows: Array) -> Array:
	var out: Array = []
	for row: Dictionary in rows:
		var reverse: Dictionary = _reverse_of(row, rows)
		if reverse.is_empty():
			continue
		var reverse_heading: Vector3 = reverse["heading"]
		var arrival_heading: Vector3 = row["heading"]
		var walking_in := -reverse_heading
		if (
			_screen_of(walking_in) == _screen_of(arrival_heading)
			and _hand_of(walking_in) != _hand_of(arrival_heading)
		):
			out.append(row)
	return out


## The connection that crosses the same door the other way, if there is one.
func _reverse_of(row: Dictionary, rows: Array) -> Dictionary:
	for other: Dictionary in rows:
		if other["from"] == row["to"] and other["to"] == row["from"]:
			return other
	return {}


# --- the self-check -----------------------------------------------------------


## The same eight doorway headings `tests/corridor_art_test.gd` pins. If the
## audit's arithmetic disagrees with them, the audit is wrong.
func _self_check(spawns: Dictionary) -> Array[String]:
	var failures: Array[String] = []
	for case: Array in SELF_CHECK:
		var key := "%s/%s" % [case[0], case[1]]
		if not spawns.has(key):
			failures.append("the self-check could not find the marker %s." % key)
			continue
		var heading: Vector3 = spawns[key]["heading"]
		var want: Vector3 = case[2]
		if heading.dot(want) < 0.99:
			failures.append(
				"the self-check disagrees with the shipped contract: %s reads %s, not %s."
				% [key, str(heading), str(want)]
			)
	return failures


# --- the report --------------------------------------------------------------


## The report's own tables, checked against what the engine just measured.
## `docs/ARRIVAL_DIRECTION.md` is written by hand, so it can drift from the
## scenes; this is what stops it from being trusted on its own.
func _check_report(rows: Array, flips: Array) -> Array[String]:
	var failures: Array[String] = []
	var file := FileAccess.open(REPORT_PATH, FileAccess.READ)
	if file == null:
		failures.append("the report %s could not be read." % REPORT_PATH)
		return failures
	var text := file.get_as_text()

	var wanted: Dictionary = {}
	for row: Dictionary in rows:
		wanted[_row_key(row)] = [
			_compass(row["heading"]), _screen_of(row["heading"]),
			_hand_of(row["heading"]), "%.1f" % float(row["walk"]),
		]
	var written := _table(text, "## Appendix A", 8)
	if written.size() != wanted.size():
		failures.append(
			"the report's appendix lists %d connection(s), the scenes have %d."
			% [written.size(), wanted.size()]
		)
	for key: String in wanted:
		if not written.has(key):
			failures.append("the report's appendix is missing %s." % key)
			continue
		if written[key] != wanted[key]:
			failures.append(
				"the report's appendix disagrees with the engine for %s: it says %s, the engine says %s."
				% [key, str(written[key]), str(wanted[key])]
			)
	for key: String in written:
		if not wanted.has(key):
			failures.append("the report's appendix lists %s, which no connection uses." % key)

	var wanted_flips: Dictionary = {}
	for row: Dictionary in flips:
		var walking_in: Vector3 = row["walking_in"]
		var arrival: Vector3 = row["heading"]
		wanted_flips[_row_key(row)] = [
			"%s %s/%s" % [_compass(walking_in), _screen_of(walking_in), _hand_of(walking_in)],
			"%s %s/%s" % [_compass(arrival), _screen_of(arrival), _hand_of(arrival)],
		]
	var written_flips := _table(text, "### The ", 6)
	if written_flips.size() != wanted_flips.size():
		failures.append(
			"the report lists %d screen flip(s), the engine finds %d."
			% [written_flips.size(), wanted_flips.size()]
		)
	for key: String in wanted_flips:
		if not written_flips.has(key):
			failures.append("the report is missing the screen flip %s." % key)
			continue
		if written_flips[key] != wanted_flips[key]:
			failures.append(
				"the report disagrees with the engine about the screen flip %s: it says %s, the engine says %s."
				% [key, str(written_flips[key]), str(wanted_flips[key])]
			)
	for key: String in written_flips:
		if not wanted_flips.has(key):
			failures.append("the report lists the screen flip %s, which the engine does not find." % key)

	for row: Dictionary in _lateral(rows):
		var mention := "%s/%s -> %s/%s" % [row["from"], row["exit"], row["to"], row["spawn"]]
		if not text.contains(mention):
			failures.append(
				"the report does not mention the lateral difference %s." % mention
			)
	return failures


## The key a row is filed under: the connection it describes.
func _row_key(row: Dictionary) -> String:
	return "%s/%s -> %s/%s" % [row["from"], row["exit"], row["to"], row["spawn"]]


## The rows of the first markdown table at or after `marker`, keyed by the first
## four columns and filed with the rest as an array of strings.
func _table(text: String, marker: String, columns: int) -> Dictionary:
	var out: Dictionary = {}
	var start := text.find(marker)
	if start < 0:
		return out
	var seen_header := false
	for line in text.substr(start).split("\n"):
		var trimmed := line.strip_edges()
		if not trimmed.begins_with("|"):
			if seen_header:
				break
			continue
		var cells: Array[String] = []
		for cell in trimmed.substr(1, trimmed.length() - 2).split("|"):
			cells.append(cell.strip_edges())
		if cells.size() != columns:
			continue
		if not seen_header:
			seen_header = true
			continue
		if cells[0].begins_with("---"):
			continue
		out["%s/%s -> %s/%s" % [cells[0], cells[1], cells[2], cells[3]]] = cells.slice(4)
	return out


# --- helpers ------------------------------------------------------------------


## The heading on the floor: the marker's world -Z without its pitch or roll.
func _flat(v: Vector3) -> Vector3:
	var out := Vector3(v.x, 0.0, v.z)
	return out if out.length() > 0.0001 else Vector3.ZERO


## How the heading reads on screen: the character faces the camera, or away
## from it. This is the criterion `docs/ARRIVAL_DIRECTION.md` counts its flips
## by; the side of the screen is reported separately by `_hand_of()`.
func _screen_of(heading: Vector3) -> String:
	if heading.is_zero_approx():
		return "none"
	var flat := heading.normalized()
	return "INTO-SCREEN" if flat.dot(_view) > 0.0 else "AT-CAMERA"


## Which side of the screen the heading leans to.
func _hand_of(heading: Vector3) -> String:
	if heading.is_zero_approx():
		return "none"
	var side := heading.normalized().dot(_right)
	if side > 0.35:
		return "right"
	if side < -0.35:
		return "left"
	return "centre"


func _compass(v: Vector3) -> String:
	if v.is_zero_approx():
		return "zero"
	var x := v.x
	var z := v.z
	if absf(x) < 0.001 and absf(z) < 0.001:
		return "zero"
	if absf(x) < 0.001:
		return "-Z" if z < 0.0 else "+Z"
	if absf(z) < 0.001:
		return "+X" if x > 0.0 else "-X"
	return ("+X" if x > 0.0 else "-X") + ("+Z" if z > 0.0 else "-Z")
