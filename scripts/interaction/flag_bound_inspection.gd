class_name FlagBoundInspection
extends Node
## Swaps the interactable's inspection - and therefore its prompt and text - while a
## story flag holds. This is the plain-inspection version of what `LocationExit`
## already does with `required_flag` / `blocked_inspection_id`: one room event, two
## authored readings of the same object, no second interactable fighting for the
## same hotspot.
##
## Attach as a child of the `Interactable` (the default `target_path`); the scene
## keeps its own `inspection_id` as the reading used while the flag is off. The
## director re-resolves the contextual prompt on every flag change, so a swap is
## visible immediately even while the player is standing at the object.

## The `Interactable` to retarget; a child of this node's parent by default.
@export var target_path: NodePath = ^".."
## Story flag that selects `active_inspection`.
@export var flag: StringName = &""
## Inspection used while the flag equals `active_value`.
@export var active_inspection: StringName = &""
## Inspection used otherwise. Empty keeps the scene's own `inspection_id`.
@export var idle_inspection: StringName = &""
## Which value of `flag` means "active" (flags are usually written `true`).
@export var active_value: bool = true

var _target: Interactable = null
var _scene_inspection: StringName = &""


func _ready() -> void:
	_target = get_node_or_null(target_path) as Interactable
	if _target == null:
		push_error(
			"FlagBoundInspection: target_path '%s' is not an Interactable." % target_path
		)
		return
	if String(flag).is_empty() or String(active_inspection).is_empty():
		push_error(
			"FlagBoundInspection on '%s' needs both a flag and an active_inspection."
			% _target.interact_id
		)
		return
	_scene_inspection = _target.inspection_id
	var story := get_node_or_null(^"/root/GameState")
	if story == null:
		push_error("FlagBoundInspection: GameState is missing; the swap cannot follow flags.")
		return
	story.story_flag_changed.connect(_on_story_flag_changed)
	_apply()


func _on_story_flag_changed(changed: StringName, _previous: Variant, _value: Variant) -> void:
	if changed == flag:
		_apply()


func _apply() -> void:
	if _target == null:
		return
	var story := get_node_or_null(^"/root/GameState")
	var active := story != null and bool(story.get_flag(flag, false)) == active_value
	if active:
		_target.inspection_id = active_inspection
	elif not String(idle_inspection).is_empty():
		_target.inspection_id = idle_inspection
	else:
		_target.inspection_id = _scene_inspection
