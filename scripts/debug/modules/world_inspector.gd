class_name WorldInspector
extends RefCounted
## World Inspector for the Developer Debug Mode.
##
## Lists the current location's interactables and other world objects, showing for
## each: node name, object id (Interactable.interact_id), glossary key, current
## display name, and belonging scene. Debug labels can be drawn above objects while
## the inspector is open.
##
## Reads from `LocationRoot` and `Interactable` only - never writes game state or
## the player's save.

var evidence_bus: Object = null
var _enabled := false
var _selected: String = ""  # interact_id of the selected object
var _label_nodes: Array[Node3D] = []  # debug labels currently drawn

func _init() -> void:
	DirAccess.make_dir("user://debug/")

func set_evidence_bus(bus: Object) -> void:
	evidence_bus = bus

func is_enabled() -> bool:
	return _enabled

func set_enabled(enabled: bool) -> void:
	_enabled = enabled
	if not enabled:
		_clear_labels()

## The location id of the current room, or "".
func current_location_id() -> String:
	var world := get_tree().current_scene
	if world == null:
		return ""
	var root := world.get_node_or_null(^"LocationRoot")
	if root != null:
		return String(root.location_id)
	var host := world.get_node_or_null("LocationHost")
	if host != null and host.has_method("get_current"):
		var current := host.call("get_current")
		if current != null:
			return String(current.get("location_id", ""))
	return ""

## All interactables in the current location, as dictionaries.
func list_interactables() -> Array[Dictionary]:
	var result := []
	var world := get_tree().current_scene
	if world == null:
		return result
	var root := world.get_node_or_null(^"LocationRoot")
	var location_id := ""
	if root != null:
		location_id = String(root.location_id)
		interactables := root.get_interactables()
	else:
		interactables = []
	for it in interactables:
		if it == null:
			continue
		result.append({
			"node_name": it.name,
			"interact_id": String(it.interact_id),
			"inspection_id": String(it.inspection_id),
			"conversation_route": String(it.conversation_route),
			"speaker_id": String(it.speaker_id),
			"glossary_key": _glossary_key(it),
			"display_name": it.get_prompt(),
			"location": location_id,
			"enabled": it.can_interact(),
			"highlighted": it.is_highlighted(),
		})
	return result

## Spawn markers declared by the current location.
func list_spawns() -> Array[StringName]:
	var world := get_tree().current_scene
	if world == null:
		return []
	var root := world.get_node_or_null(^"LocationRoot")
	if root == null:
		return []
	return root.get_spawn_ids()

## Story flags relevant to the current location (those mentioning the location id).
func relevant_flags() -> Dictionary:
	var flags := {}
	var game_state := get_node_or_null("/root/GameState")
	if game_state == null or not game_state.has_method("get_snapshot"):
		return flags
	var snapshot := game_state.call("get_snapshot")
	var loc_id := current_location_id()
	for key in snapshot.keys():
		var k := String(key)
		if k.find(loc_id) >= 0 or loc_id.find(k) >= 0:
			flags[k] = snapshot[key]
	return flags

## Select an object by interact_id; draws a debug label above it.
func select(interact_id: String) -> void:
	_selected = interact_id
	_refresh_labels()

## The currently selected interact_id.
func selected() -> String:
	return _selected

## Glossary key for an interactable: its interact_id, falling back to node name.
func _glossary_key(it: Interactable) -> String:
	var id := String(it.interact_id)
	if not id.is_empty():
		return id
	return it.name

## Draw / remove 3D debug labels above the selected interactable(s).
func _refresh_labels() -> void:
	_clear_labels()
	if not _enabled or _selected.is_empty():
		return
	var world := get_tree().current_scene
	if world == null:
		return
	var root := world.get_node_or_null(^"LocationRoot")
	if root == null:
		return
	for it in root.get_interactables():
		if it == null or String(it.interact_id) != _selected:
			continue
		var label := _make_label(it.get_prompt())
		if label != null:
			world.add_child(label)
			_label_nodes.append(label)

func _make_label(text: String) -> Node3D:
	var label := Label3D.new()
	label.name = "DebugLabel"
	label.text = text
	label.billboard = Label3D.BILLBOARD_ENABLED
	label.depth_test = true
	label.fixed_size = false
	return label

func _clear_labels() -> void:
	for label in _label_nodes:
		if is_instance_valid(label):
			label.queue_free()
	_label_nodes.clear()
