class_name BullyPresence
extends Node3D
## Runtime presence controller for the truancy bully encounter near the ground-floor
## corridor yard door (#534). Spawns `court_classmate.glb` only at runtime when
## truancy conditions hold, leaving static scene files and art budgets untouched.

const EncounterMachine = preload("res://scripts/narrative/bully_encounter_machine.gd")

signal encounter_resolved(result: Dictionary)

var _active := false
var _visual: Node3D = null
var _model_path := ""
var _near_exit: StringName = &"PlaygroundDoor"


func sync_with_state(state: Node, location_id: StringName = &"corridor") -> bool:
	_model_path = EncounterMachine.get_model_path()
	_near_exit = EncounterMachine.get_near_exit()
	var should_show := EncounterMachine.should_trigger(state, location_id)
	_active = should_show
	visible = should_show
	if should_show and _visual == null:
		_spawn_visual()
	elif not should_show and _visual != null:
		_visual.visible = false
	elif should_show and _visual != null:
		_visual.visible = true
	return _active


func is_active() -> bool:
	return _active


func get_model_path() -> String:
	return _model_path if not _model_path.is_empty() else EncounterMachine.get_model_path()


func get_near_exit() -> StringName:
	return _near_exit


func has_visual() -> bool:
	return _visual != null


func interact(
	branch_id: String,
	state: Node,
	voice_level: int = 5,
	roll_override: float = -1.0
) -> Dictionary:
	var result := EncounterMachine.resolve_branch(branch_id, state, voice_level, roll_override)
	if bool(result.get("ok", false)):
		_active = false
		visible = false
		if _visual != null:
			_visual.visible = false
		encounter_resolved.emit(result)
	return result


func _spawn_visual() -> void:
	var path := get_model_path()
	if ResourceLoader.exists(path):
		var packed := load(path)
		if packed is PackedScene:
			var instance := (packed as PackedScene).instantiate()
			if instance is Node3D:
				_visual = instance as Node3D
				_visual.name = "BullyVisual"
				add_child(_visual)
				return
	var fallback := Node3D.new()
	fallback.name = "BullyVisualFallback"
	add_child(fallback)
	_visual = fallback
