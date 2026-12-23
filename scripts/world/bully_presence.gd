class_name BullyPresence
extends Node3D
## Runtime presence controller for the truancy bully encounter near the ground-floor
## corridor yard door (#534). Spawns `court_classmate.glb` only at runtime when
## truancy conditions hold, leaving static scene files and art budgets untouched.

const EncounterMachine = preload("res://scripts/narrative/bully_encounter_machine.gd")
const RhizomeState = preload("res://scripts/narrative/prologue_rhizome_state.gd")

signal encounter_resolved(result: Dictionary)
signal q_divergence_evaluated(info: Dictionary)

var _active := false
var _visual: Node3D = null
var _model_path := ""
var _near_exit: StringName = &"YardDoor"
var _last_q_divergence: Dictionary = {}


static func attach_to_corridor(corridor: Node3D, state: Node) -> BullyPresence:
	if corridor == null:
		return null
	var existing := corridor.get_node_or_null(^"BullyPresence") as BullyPresence
	var controller := existing if existing != null else BullyPresence.new()
	if existing == null:
		controller.name = "BullyPresence"
		var exit_node := corridor.get_node_or_null("Interactables/" + String(EncounterMachine.get_near_exit())) as Node3D
		if exit_node == null:
			exit_node = corridor.get_node_or_null(^"Interactables/YardDoor") as Node3D
		if exit_node != null:
			controller.position = exit_node.position + Vector3(0.0, 0.0, 1.35)
		corridor.add_child(controller)
	controller.sync_with_state(state, &"corridor")
	return controller


func sync_with_state(state: Node, location_id: StringName = &"corridor") -> bool:
	_model_path = EncounterMachine.get_model_path()
	_near_exit = EncounterMachine.get_near_exit()
	if state != null and bool(state.call("get_flag", StoryFlags.SKIPPED_CLASS, false)):
		RhizomeState.evaluate_q_follow(state)
	var should_show := EncounterMachine.should_trigger(state, location_id)
	_active = should_show
	visible = should_show
	if should_show:
		_last_q_divergence = EncounterMachine.get_q_divergence_hook(state)
		q_divergence_evaluated.emit(_last_q_divergence)
		if _visual == null:
			_spawn_visual()
		else:
			_visual.visible = true
	else:
		_cleanup_visual()
	return _active


func is_active() -> bool:
	return _active


func get_model_path() -> String:
	return _model_path if not _model_path.is_empty() else EncounterMachine.get_model_path()


func get_near_exit() -> StringName:
	return _near_exit


func has_visual() -> bool:
	return _visual != null and is_instance_valid(_visual)


func get_q_divergence() -> Dictionary:
	return _last_q_divergence.duplicate(true)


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
		_cleanup_visual()
		encounter_resolved.emit(result)
	return result


func transition_to_playground(location_host: Node, spawn_name: StringName = &"FromCorridor") -> bool:
	return EncounterMachine.transition_to_playground(location_host, spawn_name)


func _cleanup_visual() -> void:
	if _visual != null and is_instance_valid(_visual):
		if _visual.get_parent() == self:
			remove_child(_visual)
		_visual.queue_free()
	_visual = null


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
