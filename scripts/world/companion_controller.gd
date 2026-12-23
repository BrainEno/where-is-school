class_name CompanionController
extends CharacterBody3D
## Q walks with the player between locations.
## Lives on the main scene next to the player (not under `LocationRoot`), follows the baked
## navigation mesh as a `CharacterBody3D`, steps aside via `CompanionAvoidance`, waits instead
## of teleporting when stalled, and hides automatically where a location has an authored Q.
## Heavy navigation, follow-decision, and locomotion routines are delegated to
## `CompanionNavigation`, `CompanionFollowLogic`, and `CompanionLocomotion`.

signal joined()
signal waiting_changed(waiting: bool)

## How fast the player must still be walking towards Q before Q steps aside for
## them in the stop band. Slow drifts are not an approach — but a player pressed
## against Q is not drifting either: below `YIELD_CONTACT_DISTANCE` the yield runs
## whatever their velocity says, or a player blocked by Q and a Q waiting for the
## player to keep moving deadlock on the spot (the residence stair's head-on leg).
const YIELD_CLOSING_SPEED := 0.3
## Separation within which the player's own motion is no longer required for Q to
## step aside: contact means the way is taken now, not that it might be taken soon.
const YIELD_CONTACT_DISTANCE := 0.9

@export_category("Wiring")
@export var player_path: NodePath = ^"../Player"
@export var host_path: NodePath = ^"../LocationHost"
@export var actor_path: NodePath = ^"Actor"
@export var ask_along_path: NodePath = ^"AskAlong"
## The "Talk to Q" hotspot, enabled only while Q is accompanying the player
## outside the classroom (waiting is the AskAlong's turn, not the talk's).
@export var talk_path: NodePath = ^"TalkQ"
## The actor id this companion stands in for.
@export var npc_id: StringName = &"q"
## Story flag written on the first join, so later visits know Q came along.
@export var joined_flag: StringName = StoryFlags.Q_COMPANION

@export_category("Following")
## Past this separation Q starts walking; closer than `stop_distance` Q stops again.
## The two together are the hysteresis that keeps Q from shuffling in place.
@export var follow_distance: float = 2.6
## Q stops here, so it does not walk into the player's back.
@export var stop_distance: float = 1.8
## How far above or below the player Q may be and still count as standing beside them.
## Flat distance alone stranded Q on a stair: it entered the stop band at a step's height
## while the player stood at the foot, stopped there, and the follow never completed —
## the player had arrived and Q was "close enough" from above. The value is the same
## tolerance the follow's own catch-up check judges Q by, so Q stops exactly when the
## arrival it is aiming at would be accepted.
@export_range(0.0, 2.0, 0.05) var stop_height_tolerance: float = 0.3
## Faster than the player's walk (3.6) so being left behind is recoverable.
@export var catch_up_speed: float = 4.4
@export_range(1.0, 40.0, 0.5) var acceleration: float = 14.0
@export_range(1.0, 30.0, 0.5) var gravity: float = 9.8
## Past this separation Q gives up chasing and waits.
@export var give_up_distance: float = 11.0
## Once Q has stopped and is waiting, it tries again when the player has moved this far
## since. Without it a wall that the mesh does not know about is walked into forever:
## stop, press, stop, press.
@export var resume_move_distance: float = 1.5
## A route longer than the straight line by more than this is a detour — around a desk,
## through a doorway — and Q walks it even when the player looks close enough to stop.
@export var detour_slack: float = 0.75
## How often Q looks somewhere else while standing still.
@export var idle_look_interval: float = 5.0
## How quickly Q turns towards the way it is walking. Q faces its route while it walks — the
## walk cycle swings the legs forward and back, so a Q that kept staring at the player while
## its route bent round a desk would be seen stepping sideways — and turns back to the player
## when it stops.
@export_range(1.0, 30.0, 0.5) var walk_turn_speed: float = 10.0

@export_category("Avoidance")
## Local steering around moving people. Off means Q follows the route exactly as
## before — no side-steps, no holding at a blocked spot.
@export var avoidance_enabled: bool = true
## Closer than this, with the player still walking towards Q, Q steps aside instead
## of backing up: two characters meeting head-on must not end in a staring contest
## with each other's collision doing the pushing.
@export_range(0.5, 3.0, 0.1) var yield_distance: float = 1.4

@export_category("Navigation")
## How tall a step Q walks up, through `BodyStepUp`. Equal to the player's `max_step_height`
## and to the navigation mesh's `agent_max_climb`: Q's route is planned with that climb, so Q
## has to be able to take it. A kerb on the route used to be a wall for Q alone.
@export_range(0.0, 0.6, 0.01) var max_step_height: float = 0.25
## The route to the player is rebuilt at most this often. Walking does not need a new
## route every frame, and asking for one every frame is wasted work in every language.
@export_range(0.05, 2.0, 0.05) var repath_interval: float = 0.4
## ...and at once when the player has moved this far since the last request, which is
## what keeps Q's route to a walking player from going stale between intervals.
@export_range(0.2, 4.0, 0.1) var repath_distance: float = 0.8
## How close to a corner of the route counts as having reached it.
@export_range(0.1, 1.5, 0.05) var waypoint_radius: float = 0.35
## How close to the end of the route counts as arrived.
@export_range(0.1, 1.5, 0.05) var arrival_radius: float = 0.5
## No route, or no movement along one, for this long ends the chase: Q stops and waits
## instead of pressing into whatever is in the way.
@export_range(0.2, 10.0, 0.1) var stall_timeout: float = 2.0
## How long a location change may take to answer navigation queries before Q is placed
## by hand on the plain geometry instead.
@export_range(0.5, 15.0, 0.5) var navigation_ready_timeout: float = 5.0
## Which physics layer the body occupies. Layer 4 is not world geometry, so the
## navigation bake, the ground pick and the line-of-sight probe all ignore it.
@export_flags_3d_physics var body_collision_layer: int = 4
## The floors Q collides with, applied whenever Q is shown: world geometry (layer 1) and the
## walkable landing tops (layer 6, `LANDING_TOP_LAYER` in the outdoor generator). Layer 3 is
## deliberately not here: it carries the classroom chairs and the glass safety panels, which
## Q must not be blocked by. `player.tscn` carries the player's floors (this plus layer 3).
@export_flags_3d_physics var walk_collision_mask: int = 33

var _player: Node3D = null
var _host: LocationHost = null
var _actor: NpcActor = null
var _ask: Interactable = null
var _talk: Interactable = null
var _joined := false
var _waiting := false
## True between "asked along" and "caught up". While catching up, the give-up rule
## does not apply: a player who deliberately walks far away and then asks Q along
## expects Q to arrive, not to give up again immediately.
var _catching_up := false
## Between "wants to follow" and "is close enough to stop".
var _moving := false
var _look_timer := 0.0
var _look_aside := false
## The route currently being walked, in order, and which corner of it is next.
var _route := PackedVector3Array()
var _route_index := 0
## The end of the route the map gave, and the point the map considers the player's
## ground position. When those differ the map cannot reach the player at all.
var _route_target: Vector3 = Vector3.ZERO
var _route_goal: Vector3 = Vector3.ZERO
## True while Q is waiting because a chase went wrong (a wall, a gap it could not
## cross), and where the player stood when that happened.
var _stuck := false
var _stuck_player_position: Vector3 = Vector3.ZERO
var _repath_timer := 0.0
var _last_repath_player_position: Vector3 = Vector3.ZERO
var _stall_elapsed := 0.0
var _no_route_elapsed := 0.0
var _last_body_position: Vector3 = Vector3.ZERO
## The radius of Q's capsule, read once in `_ready()`: where the shared step probe looks.
var _body_radius: float = 0.4
## True once the current location can answer a path query. Q does not walk on a map
## that has not finished loading.
var _navigation_ready := false
## Diagnostics, read by tests: how many routes were requested and why the last chase
## ended, in words.
var _repath_count := 0
var _last_chase_note := ""
## Where the last placement put Q, and where it wanted to. Read by tests: a companion
## that is "behind the player" and actually 1 m from the intended spot is worth knowing
## about before blaming the follow logic.
var _place_count := 0
var _last_place_from: Vector3 = Vector3.ZERO
var _last_place_to: Vector3 = Vector3.ZERO
## Local steering around moving people, kept apart from the route decisions above:
## a detour around someone bends this frame's direction and cannot rewrite the path.
var _avoidance := CompanionAvoidance.new()
var _locomotion: CompanionLocomotion = null


func _ready() -> void:
	_locomotion = CompanionLocomotion.new(self)
	_player = get_node_or_null(player_path) as Node3D
	if _player == null:
		push_error("CompanionController: player_path '%s' did not resolve." % player_path)
	_host = get_node_or_null(host_path) as LocationHost
	if _host == null:
		push_error("CompanionController: host_path '%s' did not resolve." % host_path)
	else:
		_host.location_entered.connect(_on_location_entered)
	_actor = get_node_or_null(actor_path) as NpcActor
	_ask = get_node_or_null(ask_along_path) as Interactable
	_talk = get_node_or_null(talk_path) as Interactable
	if _actor == null:
		push_error("CompanionController: actor_path did not resolve to an NpcActor.")
	elif _actor.get_character_animator() != null:
		# Q's walk and idle come from this body's velocity, exactly as the player's do.
		_actor.get_character_animator().bind_body(self)
	_last_body_position = global_position
	_body_radius = BodyStepUp.measure_capsule_radius(self)
	# Waiting never survives a session start: a save taken while Q waited would
	# otherwise leave q_waiting set for a Q that starts out walking (#279).
	var game_state := get_node_or_null(^"/root/GameState")
	if game_state != null and bool(game_state.get_flag(StoryFlags.Q_WAITING, false)):
		game_state.set_flag(StoryFlags.Q_WAITING, false)
	_refresh_visibility(null)
	_restore_from_story()


## Called by the director when the player leaves the classroom during the free period.
func join() -> void:
	_ensure_locomotion().join()


## Detaches the companion so it stops following and disappears from the current scene.
func leave() -> void:
	_ensure_locomotion().leave()


func _restore_from_story() -> void:
	_ensure_locomotion().restore_from_story()


func _story_says_joined() -> bool:
	if String(joined_flag).is_empty():
		return false
	var game_state := get_node_or_null(^"/root/GameState")
	if game_state == null:
		return false
	if StoryFlags.has_curtain_landing(game_state):
		return false
	var value: Variant = game_state.get_flag(joined_flag, false)
	return value is bool and value


func is_joined() -> bool:
	return _joined


func is_waiting() -> bool:
	return _waiting


func is_with_player() -> bool:
	return _joined and visible


## True when the companion is far enough behind to be worth asking along.
func can_ask_along() -> bool:
	return _joined and visible and _waiting


## True when the player can strike up a conversation with Q: accompanying the
## player, visible here (a room with its own Q has nobody to talk to), and not
## waiting for them to catch up - waiting is the AskAlong's turn.
func can_talk() -> bool:
	return _joined and visible and not _waiting


## Applies `can_talk()` to the hotspot. Called wherever visibility, joining or the
## waiting band changes, so the two interactables stay mutually exclusive.
func _refresh_talk() -> void:
	if _talk == null:
		return
	_talk.interaction_enabled = can_talk()


## True while Q is walking a route rather than standing.
func is_walking_route() -> bool:
	return not _route.is_empty()


## Q's locomotion animator (idle/walk), or null while the actor is a graybox.
func get_character_animator() -> CharacterVisualAnimation:
	return _actor.get_character_animator() if _actor != null else null


## Diagnostics for tests and logs.
func get_route() -> PackedVector3Array:
	return _route


func get_route_length() -> float:
	var total := 0.0
	for index in range(1, _route.size()):
		total += Vector2(
			_route[index].x - _route[index - 1].x, _route[index].z - _route[index - 1].z
		).length()
	return total


func get_repath_count() -> int:
	return _repath_count


func get_last_chase_note() -> String:
	return _last_chase_note


## One line about the last time Q was put somewhere by hand.
func get_placement_report() -> String:
	return "%d: %s -> %s" % [_place_count, str(_last_place_from), str(_last_place_to)]


## Diagnostics for tests: whether Q is currently stepping around someone, and
## whether it is holding because the way ahead has no room.
func is_avoiding() -> bool:
	return _avoidance.is_steering()


func is_avoidance_holding() -> bool:
	return _avoidance.is_blocked()


## Counters and per-frame timings from the local steering, cumulative since boot
## (or since `reset_avoidance_stats()`).
func get_avoidance_stats() -> Dictionary:
	return _avoidance.get_stats()


func reset_avoidance_stats() -> void:
	_avoidance.reset_stats()


## Whether Q is allowed to walk yet. False only between a location change and the new
## scene's navigation answering.
func is_navigation_ready() -> bool:
	return _navigation_ready


## How many navigation regions the map Q is querying holds. Zero means every path
## query answers with nothing, however good the mesh is.
func get_navigation_region_count() -> int:
	var map := _navigation_map()
	if not map.is_valid():
		return -1
	return NavigationServer3D.map_get_regions(map).size()


## Resumes following. The interaction that calls this is an ordinary conversation;
## afterwards Q simply catches up again, along a fresh route.
func resume_following() -> void:
	if not _joined:
		return
	_catching_up = true
	_stuck = false
	_avoidance.reset()
	_clear_route()
	_stall_elapsed = 0.0
	_no_route_elapsed = 0.0
	_set_waiting(false)


# --- Movement ---------------------------------------------------------------


func _physics_process(delta: float) -> void:
	var direction := Vector3.ZERO
	if _can_follow():
		_update_navigation_readiness()
		direction = _follow_direction(delta)
	else:
		_clear_route()
	_apply_movement(direction, delta)


func _can_follow() -> bool:
	return _joined and visible and _player != null and _actor != null


## Readiness is a live question — "is the mesh under Q the one this location baked" — not
## a state that only the location signal may set. A missed signal must not leave Q frozen
## for the rest of the scene, and a map still holding the previous room must not count.
func _update_navigation_readiness() -> void:
	if _navigation_ready:
		return
	_navigation_ready = _current_mesh_is_ready()


func _ensure_locomotion() -> CompanionLocomotion:
	if _locomotion == null:
		_locomotion = CompanionLocomotion.new(self)
	return _locomotion


func _follow_direction(delta: float) -> Vector3:
	return _ensure_locomotion().follow_direction(delta)


## The local layer: bends the walk direction around people without ever replacing
## it. Returns the direction to actually walk, or ZERO when the way ahead is
## blocked and there is no room to step into.
func _steer_around_characters(direction: Vector3, delta: float) -> Vector3:
	if not avoidance_enabled or not is_inside_tree() or not visible:
		return direction
	return _avoidance.steer(self, direction, delta)


func _yield_to_approacher(delta: float) -> Vector3:
	var step := CompanionFollowLogic.yield_to_approacher(
		self, _player, avoidance_enabled, yield_distance,
		YIELD_CLOSING_SPEED, YIELD_CONTACT_DISTANCE, _steer_around_characters, delta
	)
	if step.length_squared() <= 0.0001:
		return Vector3.ZERO
	_moving = true
	_actor.turn_towards(global_position + step, delta, walk_turn_speed)
	_look_timer = 0.0
	_look_aside = false
	return step


func _repath_due(delta: float) -> bool:
	_repath_timer -= delta
	if _route.size() < 2:
		return true
	if _repath_timer <= 0.0:
		return true
	return _player.global_position.distance_to(_last_repath_player_position) > repath_distance


func _should_resume(distance: float) -> bool:
	return CompanionFollowLogic.should_resume(
		_catching_up, _player, _stuck, distance,
		follow_distance, give_up_distance, _stuck_player_position, resume_move_distance
	)


func _release_waiting() -> void:
	_ensure_locomotion().release_waiting()


func _enter_waiting(note: String, stuck: bool = true) -> void:
	_ensure_locomotion().enter_waiting(note, stuck)


func _apply_movement(direction: Vector3, delta: float) -> void:
	_ensure_locomotion().apply_movement(direction, delta)


func _watch_progress(delta: float) -> void:
	_ensure_locomotion().watch_progress(delta)


func _remaining_route_length() -> float:
	return CompanionNavigation.remaining_route_length(global_position, _route, _route_index)


func _route_reaches_the_player() -> bool:
	if _route.size() < 2:
		return false
	return _flat_length(_route_target - _route_goal) <= arrival_radius + 0.3


func _flat_length(offset: Vector3) -> float:
	return Vector2(offset.x, offset.z).length()


func _route_direction() -> Vector3:
	var step := CompanionNavigation.step_route_direction(
		global_position, _route, _route_index, _route_target, waypoint_radius, arrival_radius
	)
	_route_index = int(step["index"])
	if bool(step["short_of_player"]):
		_enter_waiting("the route ends %.1f m short of the player" % (
			_player.global_position.distance_to(global_position)
		))
		return Vector3.ZERO
	return step["direction"] as Vector3


# --- Navigation -------------------------------------------------------------


func _navigation_map() -> RID:
	return CompanionNavigation.navigation_map(self)


func _current_navigation() -> LocationNavigation:
	return CompanionNavigation.current_navigation(_host)


func _current_mesh_is_ready() -> bool:
	return CompanionNavigation.current_mesh_is_ready(self, _host)


func _map_has_geometry(map: RID) -> bool:
	return NavMapUtil.has_geometry(map)


func _rebuild_route() -> bool:
	if _player == null:
		return false
	_repath_timer = repath_interval
	_last_repath_player_position = _player.global_position
	var built := CompanionNavigation.build_route(self, _player)
	if not bool(built.get("ok", false)):
		return false
	_route = built["path"]
	_route_index = 1
	_route_goal = built["goal"]
	_route_target = built["target"]
	_repath_count += 1
	return true


func _clear_route() -> void:
	_route = PackedVector3Array()
	_route_index = 0


# --- Waiting, joining, looking ----------------------------------------------


func _idle_look(delta: float) -> void:
	_ensure_locomotion().idle_look(delta)


func _face_player() -> void:
	if _player != null and _actor != null:
		_actor.face_towards(_player.global_position)


func _set_waiting(value: bool) -> void:
	if _waiting == value:
		return
	_waiting = value
	if _ask != null:
		_ask.interaction_enabled = value
	_refresh_talk()
	# The dialogue condition for "Q is waiting behind the player": outdoor lines
	# gate on `not_flags: ["q_waiting"]` so being left behind changes what Q can
	# say (#279). Waiting is transient, so this is the only write besides the
	# session-start clear in _ready().
	var game_state := get_node_or_null(^"/root/GameState")
	if game_state != null:
		game_state.set_flag(StoryFlags.Q_WAITING, value)
	waiting_changed.emit(_waiting)


# --- The location seam ------------------------------------------------------


func _place_behind_player() -> void:
	if _player == null or _actor == null:
		return
	var spot := CompanionFollowLogic.compute_behind_spot(_host, _player, stop_distance)
	_place_count += 1
	_last_place_from = spot
	_last_place_to = spot
	global_position = spot
	velocity = Vector3.ZERO
	_last_body_position = spot
	_clear_route()
	_face_player()


func _pick_standing_spot(back: Vector3) -> Vector3:
	return CompanionNavigation.pick_standing_spot(_host, _player, back, stop_distance)


func _current_region_owns(point: Vector3) -> bool:
	return CompanionNavigation.current_region_owns(_host, point)


func _snap_to_the_mesh(spot: Vector3) -> Vector3:
	return CompanionNavigation.snap_to_mesh(self, _host, spot)


func _on_location_entered(location: LocationRoot, _spawn_id: StringName) -> void:
	_refresh_visibility(location)
	# Deferred: while the signal runs, the new location is still being assembled and
	# its navigation has not been baked yet.
	call_deferred("_settle_after_transition")


func _settle_after_transition() -> void:
	await _ensure_locomotion().settle_after_transition()


func _refresh_visibility(location: LocationRoot) -> void:
	_ensure_locomotion().refresh_visibility(location)
