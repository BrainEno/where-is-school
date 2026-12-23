class_name PointerCueHelper
extends RefCounted
## Destination cue lifecycle and cue-audio routing for PointerNavigator.
## Keeps cue creation, role display, audio announcement, and dismissal out of the
## pointer navigation state machine while preserving identical public behaviour.


static func ensure_cue(player: Node, cue: DestinationCue, marker_enabled: bool) -> DestinationCue:
	if not marker_enabled or cue != null:
		return cue
	var parent: Node = player.get_parent() if player != null else null
	# Created on first use, never in _ready(): adding a child to a node that is still
	# setting up its own children fails, and an orphan cue would report a transform error
	# on every click.
	if parent == null or not parent.is_inside_tree():
		return null
	var created := DestinationCue.new()
	created.name = "DestinationCue"
	parent.add_child(created)
	return created


static func announce(owner: Node, role: String, marker_enabled: bool) -> void:
	if not marker_enabled:
		return
	var audio := owner.get_node_or_null("/root/CueAudio")
	if audio == null or not audio.has_method("play"):
		return
	audio.play(StringName(role))


static func show_role(
	owner: Node,
	player: Node,
	cue: DestinationCue,
	marker_enabled: bool,
	role: String,
	point: Vector3,
	normal: Vector3
) -> DestinationCue:
	announce(owner, role, marker_enabled)
	if not marker_enabled:
		return cue
	var active := ensure_cue(player, cue, marker_enabled)
	if active == null:
		return null
	match role:
		WorldCue.ROLE_DESTINATION:
			active.show_destination(point, normal)
		WorldCue.ROLE_TARGET:
			active.show_target(point, normal)
		WorldCue.ROLE_REFUSED:
			active.show_refused(point, normal)
	return active


static func get_cue_role(cue: DestinationCue) -> String:
	if cue == null or not is_instance_valid(cue):
		return ""
	return cue.get_role()


static func clear_cue(cue: DestinationCue, immediate: bool = false) -> DestinationCue:
	if cue == null:
		return null
	if not is_instance_valid(cue):
		return null
	cue.dismiss(immediate)
	return cue


static func clear_walk_cue(cue: DestinationCue) -> DestinationCue:
	var role := get_cue_role(cue)
	if role == WorldCue.ROLE_DESTINATION or role == WorldCue.ROLE_TARGET:
		return clear_cue(cue)
	return cue
