class_name CorridorNoticeboardState
extends Node3D
## Return-visit consequence on the corridor noticeboard (issue #283).
##
## Once the player brings back any playground finding, a fresh duty-sheet slip
## appears pinned to the board and `NoticeboardInspect` updates its prompt.
## Idempotent across room re-entry and save/quit/Continue because it derives
## strictly from `GameState` flags.

const OUTCOME_FLAGS: Array[StringName] = [
	&"playground_checked",
	&"playground_rota_read",
	&"playground_shed_open",
	&"playground_tag_found",
	&"playground_shadow_measured",
	&"playground_roof_heard",
]
const RETURN_PROMPT_KEY := "prompt.noticeboard_return"

@export var noticeboard_interactable_path: NodePath = ^"../../Interactables/NoticeboardInspect"

var _slip: MeshInstance3D = null


func _ready() -> void:
	_ensure_slip()
	var game_state := _game_state()
	if game_state != null and game_state.has_signal("story_flag_changed"):
		game_state.story_flag_changed.connect(_on_story_flag_changed)
	refresh()


func has_playground_outcome() -> bool:
	var game_state := _game_state()
	if game_state == null:
		return false
	for flag: StringName in OUTCOME_FLAGS:
		if bool(game_state.get_flag(flag, false)):
			return true
	return false


func is_slip_visible() -> bool:
	return _slip != null and _slip.visible


func refresh() -> void:
	_ensure_slip()
	var active := has_playground_outcome()
	if _slip != null:
		_slip.visible = active
	var interactable := get_node_or_null(noticeboard_interactable_path) as Interactable
	if interactable != null:
		if active:
			interactable.set_prompt(RETURN_PROMPT_KEY)
		else:
			interactable.clear_prompt_override()


func _ensure_slip() -> void:
	if _slip != null:
		return
	_slip = MeshInstance3D.new()
	_slip.name = "DutySlip"
	var mesh := BoxMesh.new()
	mesh.size = Vector3(0.24, 0.30, 0.012)
	_slip.mesh = mesh
	var mat := StandardMaterial3D.new()
	mat.albedo_color = Palette.PAPER
	mat.roughness = 0.88
	_slip.material_override = mat
	_slip.position = Vector3(0.18, 1.38, 0.055)
	_slip.rotation_degrees = Vector3(0.0, 0.0, -3.5)
	_slip.visible = false
	add_child(_slip)


func _on_story_flag_changed(flag: StringName, _previous: Variant, _value: Variant) -> void:
	if OUTCOME_FLAGS.has(flag):
		refresh()


func _game_state() -> Node:
	return get_node_or_null(^"/root/GameState")
