class_name CompanionController
extends CharacterBody3D
## Q walks with the player between locations.
##
## The companion is deliberately **not** part of any location scene. A location
## swap frees everything under `LocationRoot`, so anything authored inside a
## location would disappear the moment the player walks through a door. This node
## lives on the main scene instead, next to the player, and only ever reports
## itself to the current location.
##
## What Q does, and what Q deliberately does not do:
##
## - follows at a natural distance, speeding up only to catch up;
## - walks the **navigation route** to the player, not the straight line: the route
##   comes from the same baked mesh the player's click-to-move uses, so Q goes around
##   a desk, a fence or a wall instead of through it;
## - is a `CharacterBody3D`, so even a route that is wrong cannot push Q through
##   solid geometry — the body stops against the wall and the stall watchdog notices;
## - stands on the floors the player stands on (world geometry and the raised landing tops,
##   `walk_collision_mask`) and climbs the steps the navigation mesh promises
##   (`max_step_height` = `agent_max_climb`, through the shared `BodyStepUp`). A landing the
##   mesh walks onto but the body cannot collide with is a fall through the porch;
## - stops when the player stops, and looks around rather than staring;
## - steps aside for people in the way — the player walking back into Q, a walker
##   crossing the path — and stands rather than pushing when there is no room; the
##   steering is local and never rewrites the route;
## - waits instead of teleporting when left far behind, when there is no route at all,
##   or when the route stops making progress, and can be asked along again through one
##   ordinary interaction;
## - never points at anything, never opens a conversation on its own, never
##   comments on a check result. It is company, not a guide or a quest log.
##
## If the current location already has an authored Q (the classroom does), this
## companion hides itself, so two Qs are never visible at once.
##
## The parts are kept apart on purpose:
##
## - **appearance** — the `NpcActor` child (`Actor`), which only turns and is drawn;
## - **collision** — this body's capsule, on its own layer (4) so the player's ground
##   picking and line-of-sight probes do not mistake Q for a wall or for floor;
## - **navigation and movement** — map path queries plus `move_and_slide()`, both here,
##   both written once;
## - **avoidance** — `CompanionAvoidance`, the local steering around moving people: it
##   bends the walk direction for as long as someone is in the way and cannot touch the
##   route, the waiting band or the location seam;
## - **waiting and resuming** — the `_waiting` band and the `AskAlong` interactable;
## - **talking** — the `TalkQ` hotspot, enabled only while Q is accompanying the
##   player outside the classroom, routing `q_talk` to the walk conversations;
## - **the location seam** — `_on_location_entered()` / `_settle_after_transition()`,
##   which place Q behind the player and check that the new scene's navigation is
##   answering before Q tries to walk on it.
## - **restoring** - `_restore_from_story()`, which reads `joined_flag` once in `_ready()`.
##   A save is restored, and its room loaded, before this node is ready (the director sits
##   above it in `main.tscn`), so the `location_entered` that would have shown Q has already
##   fired by then. The flag is the only thing a save keeps about Q; the node state is
##   rebuilt from it here and is never serialised.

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


func _ready() -> void:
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


## Called by the director when the player has actually left the classroom during
## the free period. Idempotent: joining twice does not duplicate anything.
func join() -> void:
	if _joined:
		return
	_joined = true
	_look_timer = 0.0
	_avoidance.reset()
	_set_waiting(false)
	var game_state := get_node_or_null(^"/root/GameState")
	if game_state != null and not String(joined_flag).is_empty():
		game_state.set_flag(joined_flag, true)
	_refresh_visibility(_host.get_current() if _host != null else null)
	joined.emit()


## Detaches the companion so it stops following and disappears from the current scene
## (e.g. when the protagonist falls from the classroom window alone).
func leave() -> void:
	_joined = false
	_look_timer = 0.0
	_avoidance.reset()
	_set_waiting(false)
	var game_state := get_node_or_null(^"/root/GameState")
	if game_state != null and not String(joined_flag).is_empty():
		game_state.set_flag(joined_flag, false)
	visible = false
	collision_layer = 0
	_catching_up = false
	_moving = false
	_stuck = false
	_clear_route()
	_stall_elapsed = 0.0
	_no_route_elapsed = 0.0
	if _ask != null:
		_ask.interaction_enabled = false
	_refresh_talk()


## Picks up a companion the story already has. A session that comes back from a save
## (or any main scene built after Q joined) has `joined_flag` set while this node starts
## with `_joined` false, and the arrival that normally calls `join()` only runs when the
## player walks through a door. Without this, Q stayed missing until the next door.
##
## This is not a second `join()`: the flag is already written and nothing has just
## happened, so `joined` is not emitted. What it shares with a location change is the
## rest - the same visibility rule (hidden where the room has its own Q), the same
## placement behind the player, and the same wait for the room's navigation before Q
## walks on it.
func _restore_from_story() -> void:
	if _joined or not _story_says_joined():
		return
	_joined = true
	_look_timer = 0.0
	var location: LocationRoot = _host.get_current() if _host != null else null
	if location == null:
		# No room yet. `_on_location_entered()` shows and places Q when one arrives.
		return
	_refresh_visibility(location)
	if visible:
		# Deferred for the same reason as after a transition: the room may still be
		# baking its navigation in this frame.
		call_deferred("_settle_after_transition")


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


## The one place the chase decides anything: whether to walk, where to walk, and when
## to stop and wait. Returns the direction to ask for this frame.
##
## The decision follows the **route**, not the straight line. A player standing 2 m away
## across a wall is not "close enough": the route to them is either a detour Q has to
## walk or it does not exist, and in the second case pressing forward is the bug this
## whole class was rewritten for.
func _follow_direction(delta: float) -> Vector3:
	var to_player := _player.global_position - global_position
	to_player.y = 0.0
	var distance := to_player.length()
	var height_delta := absf(_player.global_position.y - global_position.y)

	if _waiting:
		if _should_resume(distance):
			_release_waiting()
		else:
			_face_player()
			_idle_look(delta)
			return Vector3.ZERO

	if distance > give_up_distance and not _catching_up:
		_enter_waiting("the player is %.1f m away, past the give-up distance" % distance, false)
		_face_player()
		return Vector3.ZERO

	if distance <= stop_distance and height_delta <= stop_height_tolerance and not _waiting:
		# Close enough — at the player's level — to stand beside them without walking
		# into their back. Height is part of "beside": see `stop_height_tolerance`.
		_moving = false
		_catching_up = false
		_no_route_elapsed = 0.0
		var stepped := _yield_to_approacher(delta)
		if stepped.length_squared() > 0.0001:
			return stepped
		# Standing by choice now: any hold or blend from the walk just ended is
		# history, and diagnostics must not report it as a live avoidance state.
		_avoidance.reset()
		_face_player()
		_idle_look(delta)
		return Vector3.ZERO

	if not _navigation_ready:
		# The new location's mesh is not answering yet. Standing still is the only
		# honest thing to do on a map that cannot say where a wall is.
		_avoidance.reset()
		return Vector3.ZERO

	if _repath_due(delta):
		if not _rebuild_route():
			_face_player()
			_avoidance.reset()
			_no_route_elapsed += delta
			if _no_route_elapsed >= stall_timeout:
				_enter_waiting("no route to the player from %s" % str(global_position))
			return Vector3.ZERO
		_no_route_elapsed = 0.0

	if not _route_reaches_the_player():
		# The map answered with a route that stops somewhere else: the player is on the
		# far side of something with no way round. Walking the rest is walking into it.
		_enter_waiting(
			"the route ends %.1f m short of the player" % _flat_length(_route_target - _route_goal)
		)
		_face_player()
		return Vector3.ZERO

	var remaining := _remaining_route_length()
	var detour := remaining > distance + detour_slack
	if not _moving and not detour and distance <= follow_distance and height_delta <= stop_height_tolerance:
		# Inside the band, on a route that is the straight line, and at the player's
		# level: stay put. Moving here is what produces the shuffle.
		_avoidance.reset()
		_face_player()
		_idle_look(delta)
		return Vector3.ZERO

	if remaining <= stop_distance and height_delta <= stop_height_tolerance:
		_moving = false
		_catching_up = false
		_avoidance.reset()
		_face_player()
		_idle_look(delta)
		return Vector3.ZERO

	_moving = true
	var direction := _route_direction()
	if direction.length_squared() > 0.0001:
		var wanted := direction
		direction = _steer_around_characters(direction, delta)
		if direction.length_squared() <= 0.0001:
			# The way ahead is a person and there is no room to step into: stand
			# facing the route and hold it. Not waiting — the map is fine — and
			# not a repath, because the map cannot see people anyway. The hold
			# lifts the frame the way is clear, on the same route.
			_moving = false
			_actor.turn_towards(global_position + wanted, delta, walk_turn_speed)
			return Vector3.ZERO
		_actor.turn_towards(global_position + direction, delta, walk_turn_speed)
		_look_timer = 0.0
		_look_aside = false
	return direction


## The local layer: bends the walk direction around people without ever replacing
## it. Returns the direction to actually walk, or ZERO when the way ahead is
## blocked and there is no room to step into.
func _steer_around_characters(direction: Vector3, delta: float) -> Vector3:
	if not avoidance_enabled or not is_inside_tree() or not visible:
		return direction
	return _avoidance.steer(self, direction, delta)


## Two characters meeting head-on: the one who stands still is the one who gets
## walked into, so Q steps aside while the player is close and still approaching.
## The step is the same local steering as everywhere else — bounded, rate-limited,
## and gone the moment the player has passed. Player velocity is read from the
## body, not assumed: a teleport or a scripted slide is not an approach.
func _yield_to_approacher(delta: float) -> Vector3:
	if not avoidance_enabled or _player == null:
		return Vector3.ZERO
	var player_body := _player as CharacterBody3D
	if player_body == null:
		return Vector3.ZERO
	var away := global_position - player_body.global_position
	away.y = 0.0
	var separation := away.length()
	if separation <= 0.001 or separation > yield_distance:
		return Vector3.ZERO
	var towards := away / separation
	if (
		player_body.velocity.dot(towards) < YIELD_CLOSING_SPEED
		and separation > YIELD_CONTACT_DISTANCE
	):
		return Vector3.ZERO
	var step := _steer_around_characters(towards, delta)
	if step.length_squared() <= 0.0001:
		return Vector3.ZERO
	_moving = true
	_actor.turn_towards(global_position + step, delta, walk_turn_speed)
	_look_timer = 0.0
	_look_aside = false
	return step


## Path queries are throttled on two clocks: the interval, and how far the player has
## moved since the last one. Standing still must not cost a query per frame.
func _repath_due(delta: float) -> bool:
	_repath_timer -= delta
	if _route.size() < 2:
		return true
	if _repath_timer <= 0.0:
		return true
	return _player.global_position.distance_to(_last_repath_player_position) > repath_distance


## Nobody gets up from waiting for no reason. Q waits because the chase failed, and
## tries again when the player has moved somewhere that might make a difference — or
## when the player walks back into arm's reach, or after being asked along.
func _should_resume(distance: float) -> bool:
	if _catching_up:
		return true
	if _player == null:
		return false
	if not _stuck:
		# Waiting because the player went too far: coming back into reach is enough.
		return distance <= follow_distance
	if distance > give_up_distance:
		return false
	# A chase that ended against something: only a player who has actually moved, so that
	# the retry is a new situation rather than the same wall from the same angle.
	return _player.global_position.distance_to(_stuck_player_position) > resume_move_distance


func _release_waiting() -> void:
	_stuck = false
	_stall_elapsed = 0.0
	_no_route_elapsed = 0.0
	_avoidance.reset()
	_set_waiting(false)


## Ends a chase that cannot work, and records where the player was so the retry has a
## reason to happen later. `stuck` separates the two kinds of waiting: a player who
## walked too far away is worth following again the moment they come back, while a chase
## that ended against a wall only makes sense to retry once something has changed.
func _enter_waiting(note: String, stuck: bool = true) -> void:
	if not note.is_empty():
		_last_chase_note = note
	_moving = false
	_catching_up = false
	_stall_elapsed = 0.0
	_no_route_elapsed = 0.0
	_avoidance.reset()
	_clear_route()
	_stuck = stuck
	if _player != null:
		_stuck_player_position = _player.global_position
	_set_waiting(true)


func _apply_movement(direction: Vector3, delta: float) -> void:
	var target := direction * catch_up_speed
	velocity.x = move_toward(velocity.x, target.x, acceleration * delta)
	velocity.z = move_toward(velocity.z, target.z, acceleration * delta)
	if not is_on_floor():
		velocity.y -= gravity * delta
	elif velocity.y < 0.0:
		velocity.y = 0.0
	# The same climb the player takes: a kerb on the mesh's route is lifted onto, not pressed
	# against.
	var step_motion := Vector3(velocity.x, 0.0, velocity.z) * delta
	BodyStepUp.try_lift(self, step_motion, max_step_height, _body_radius)
	move_and_slide()
	_watch_progress(delta)


## The stall watchdog counts what the *body* did, not what the route wanted: a route
## through a wall that has since been built ends with the body pressed against it, and
## that has to end the chase, not continue forever.
func _watch_progress(delta: float) -> void:
	var moved := global_position.distance_to(_last_body_position)
	_last_body_position = global_position
	if not _moving or _route.is_empty() or _waiting:
		_stall_elapsed = 0.0
		return
	if moved > 0.01:
		_stall_elapsed = 0.0
		return
	_stall_elapsed += delta
	if _stall_elapsed >= stall_timeout:
		_enter_waiting("no progress for %.1f s; stopped at %s" % [stall_timeout, str(global_position)])


## How much walking the route still asks for, from where Q stands to its last point.
func _remaining_route_length() -> float:
	if _route.size() < 2:
		return 0.0
	var previous := Vector3(global_position.x, 0.0, global_position.z)
	var total := 0.0
	var from := maxi(_route_index, 0)
	for index in range(from, _route.size()):
		var point := Vector3(_route[index].x, 0.0, _route[index].z)
		total += previous.distance_to(point)
		previous = point
	return total


## Whether the route the map gave actually ends at the player, as opposed to stopping at
## the edge of the walkable island the player is not standing on.
func _route_reaches_the_player() -> bool:
	if _route.size() < 2:
		return false
	return _flat_length(_route_target - _route_goal) <= arrival_radius + 0.3


func _flat_length(offset: Vector3) -> float:
	return Vector2(offset.x, offset.z).length()


func _route_direction() -> Vector3:
	if _route.size() < 2:
		return Vector3.ZERO
	var here := Vector3(global_position.x, 0.0, global_position.z)
	while _route_index < _route.size() - 1:
		var leg := Vector3(_route[_route_index].x, 0.0, _route[_route_index].z)
		if leg.distance_to(here) <= waypoint_radius:
			_route_index += 1
		else:
			break
	var next := _route[_route_index]
	var to_next := next - global_position
	to_next.y = 0.0
	if to_next.length() < 0.05:
		var to_target := _route_target - global_position
		to_target.y = 0.0
		if to_target.length() <= arrival_radius:
			# The route is finished but the player is still far away: this is the
			# nearest place the map can take Q, and pressing on would be walking into
			# whatever blocks the rest.
			_enter_waiting("the route ends %.1f m short of the player" % (
				_player.global_position.distance_to(global_position)
			))
			return Vector3.ZERO
		return to_target.normalized()
	return to_next.normalized()


# --- Navigation -------------------------------------------------------------


func _navigation_map() -> RID:
	if not is_inside_tree():
		return RID()
	return get_world_3d().navigation_map


## The navigation node of the location the player is in, if it has one.
func _current_navigation() -> LocationNavigation:
	if _host == null:
		return null
	var location := _host.get_current()
	if location == null:
		return null
	return location.get_node_or_null("Navigation") as LocationNavigation


## True when the mesh the player is standing on belongs to the location they are in and
## can answer a route. The world map alone cannot say that: right after a swap it can still
## be holding the room the player left.
func _current_mesh_is_ready() -> bool:
	var navigation := _current_navigation()
	if navigation == null:
		return _map_has_geometry(_navigation_map())
	# Baked is not enough, and `is_routable()` cannot tell: the question is whether the map
	# is answering from *this* room's mesh. `LocationNavigation.is_synchronized()` is that
	# question in one place, so Q and the tests cannot drift apart on it.
	return navigation.is_synchronized()


## The rule lives in `NavMapUtil`, which the companion and the pointer use too: a walk may
## only be planned on a map that holds geometry (issue #212).
func _map_has_geometry(map: RID) -> bool:
	return NavMapUtil.has_geometry(map)


## Asks the map for a route from Q to the player. Returns false when there is no route
## — the player off the mesh, a wall with no way around, navigation not loaded yet —
## and leaves the caller to decide what that means.
func _rebuild_route() -> bool:
	if _player == null:
		return false
	_repath_timer = repath_interval
	_last_repath_player_position = _player.global_position
	var map := _navigation_map()
	if not _map_has_geometry(map):
		return false
	var goal := NavigationServer3D.map_get_closest_point(map, _player.global_position)
	if Vector2(goal.x - _player.global_position.x, goal.z - _player.global_position.z).length() > 1.0:
		# The player is not standing on walkable ground. There is nothing to path to,
		# and walking at them would be walking at a wall.
		return false
	var path := NavigationServer3D.map_get_path(map, global_position, goal, true)
	if path.size() < 2:
		return false
	_route = path
	_route_index = 1
	_route_goal = goal
	# The map may answer with a path that stops at the edge of a different island. Where
	# it actually ends is what says whether the player can be reached at all.
	_route_target = path[path.size() - 1]
	_repath_count += 1
	return true


func _clear_route() -> void:
	_route = PackedVector3Array()
	_route_index = 0


# --- Waiting, joining, looking ----------------------------------------------


## Q does not stare. Every few seconds it looks off to one side and comes back,
## which is enough to read as a person standing with you rather than a statue.
func _idle_look(delta: float) -> void:
	_look_timer += delta
	if _look_timer < idle_look_interval:
		return
	_look_timer = 0.0
	_look_aside = not _look_aside
	if _look_aside:
		var aside := global_position + global_basis.x * 2.0
		_actor.face_towards(aside)
	else:
		_face_player()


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


## Places Q just behind the player without a walk animation: a location change is
## not something the player can see, so walking Q across the seam would be a lie.
func _place_behind_player() -> void:
	if _player == null or _actor == null:
		return
	var back := _player.global_basis.z
	back.y = 0.0
	if back.length_squared() <= 0.0001:
		back = Vector3.BACK
	var spot := _pick_standing_spot(back.normalized())
	spot.y = _player.global_position.y
	# No snapping here on purpose. At the moment of the swap the map may still be
	# answering from the room the player just left, and "the nearest walkable point" then
	# means a point in the wrong room. The correction below runs once the new scene's own
	# mesh is the one answering.
	_place_count += 1
	_last_place_from = spot
	_last_place_to = spot
	global_position = spot
	velocity = Vector3.ZERO
	_last_body_position = spot
	_clear_route()
	_face_player()


## Where a person can actually stand: behind the player may be inside a doorway, against
## a wall, or off the floor entirely. The candidates are asked about the current location's
## **own** region, not the world map — during a swap the map may still be answering from
## the room the player just left, and its answer would be a point in the wrong room.
func _pick_standing_spot(back: Vector3) -> Vector3:
	var here := _player.global_position
	var shoulder := _player.global_basis.x
	var candidates: Array[Vector3] = [
		here + back * stop_distance,
		here + back * (stop_distance * 0.7),
		here + back * (stop_distance * 1.4),
		here + back * stop_distance + shoulder * 1.0,
		here + back * stop_distance - shoulder * 1.0,
	]
	for candidate: Vector3 in candidates:
		if _current_region_owns(candidate):
			return candidate
	# Nothing answered — an un-baked or missing mesh. The plain spot behind is still the
	# right place; being off the mesh is corrected once the location's mesh is up.
	return candidates[0]


## True when the current location's own navigation region covers this point. Deliberately
## not a question for the world map: that map can still hold the previous location.
func _current_region_owns(point: Vector3) -> bool:
	var navigation := _current_navigation()
	if navigation == null or not navigation.is_baked():
		return false
	var region := navigation.get_rid()
	if not region.is_valid():
		return false
	return NavigationServer3D.region_owns_point(region, point)


## The new location's own mesh decides where a person can actually stand. A map that
## cannot answer leaves the spot alone rather than guessing.
func _snap_to_the_mesh(spot: Vector3) -> Vector3:
	var snapped := NavigationServer3D.map_get_closest_point(_navigation_map(), spot)
	if Vector2(snapped.x - spot.x, snapped.z - spot.z).length() > 1.5:
		return spot
	if not _current_region_owns(snapped):
		return spot
	return Vector3(snapped.x, spot.y, snapped.z)


func _on_location_entered(location: LocationRoot, _spawn_id: StringName) -> void:
	_refresh_visibility(location)
	# Deferred: while the signal runs, the new location is still being assembled and
	# its navigation has not been baked yet.
	call_deferred("_settle_after_transition")


## A location change is the one moment where Q legitimately stands still on a map that
## is not there yet. Wait for the new scene's navigation to answer, then snap Q onto it
## — but only while Q is still standing where it was put. Once Q has walked, moving it
## again would be a teleport the player can see.
func _settle_after_transition() -> void:
	_navigation_ready = false
	_avoidance.reset()
	_clear_route()
	_moving = false
	_stall_elapsed = 0.0
	_no_route_elapsed = 0.0
	if not visible:
		_navigation_ready = true
		return
	var placed_at := global_position
	# Counted in physics frames, not milliseconds: a test (or a slow frame) can make
	# wall-clock time mean nothing here.
	var budget := maxi(1, int(minf(navigation_ready_timeout, 0.5) * 60.0))
	while is_inside_tree() and budget > 0:
		if _current_mesh_is_ready():
			break
		await get_tree().physics_frame
		budget -= 1
	_navigation_ready = true
	if global_position.distance_to(placed_at) > 0.5:
		# Q has already walked on the new floor; the mesh is good enough.
		return
	# Q was already put behind the player when the location changed. What may still be
	# wrong is the floor under it: snapping the place Q is standing, and nothing else, is
	# the only correction that cannot teleport it across a room the player has since
	# walked through.
	var snapped := _snap_to_the_mesh(placed_at)
	if snapped.distance_to(placed_at) <= 0.01:
		return
	_place_count += 1
	_last_place_from = placed_at
	_last_place_to = snapped
	global_position = snapped
	velocity = Vector3.ZERO
	_last_body_position = snapped


## Q is visible only where it belongs: joined, and not standing in a location that
## already has its own authored Q.
func _refresh_visibility(location: LocationRoot) -> void:
	var game_state := get_node_or_null(^"/root/GameState")
	var fell_from_curtain := StoryFlags.has_curtain_landing(game_state)
	var authored := location.find_actor(npc_id) if location != null else null
	var should_show := _joined and not fell_from_curtain and authored == null
	visible = should_show
	# A hidden Q is not a wall either: the body leaves the collision world entirely, so
	# nothing the player does can bump into an invisible classmate.
	collision_layer = body_collision_layer if should_show else 0
	collision_mask = walk_collision_mask
	_catching_up = false
	_moving = false
	_stuck = false
	_avoidance.reset()
	_clear_route()
	_stall_elapsed = 0.0
	_no_route_elapsed = 0.0
	_set_waiting(false)
	if _ask != null:
		_ask.interaction_enabled = false
	_refresh_talk()
	if should_show:
		_place_behind_player()
