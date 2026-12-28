class_name PointerNavigator
extends Node
## Turns left-clicks (and double-click jog / hold-to-steer drags) into walks and
## automatic interactable activation via `InteractionController.request_activation()`.
## Order: (1) ignore if control locked, (2) approach & activate interactable under cursor,
## (3) walk to walkable navmesh ground. Input arrives via `_unhandled_input`, so UI wins.

const MobileLayout := preload("res://scripts/ui/mobile_layout.gd")

## Emitted when a ground destination was accepted.
signal destination_accepted(point: Vector3)
## Emitted when a click landed somewhere the character cannot walk.
signal destination_rejected(point: Vector3)
## Emitted when an interactable was accepted as the automatic-interaction target.
signal approach_started(interactable: Interactable)
## Emitted when the walk finished and the interactable was activated.
signal approach_activated(interactable: Interactable)
## Emitted when the walk ended without activating: gone, disabled, out of reach,
## unreachable, or cancelled by the player.
signal approach_abandoned(interactable: Interactable)

## How far below an object's anchor `_ground_point_under` looks for the floor.
const GROUND_PROBE_DEPTH := 4.0
## Maximum physics ray hits walked when skipping see-through/overhead storeys.
const GROUND_RAY_LIMIT := 12
## Surfaces more than this far above the player's feet belong to an upper storey;
## pass through them when looking for walkable ground underneath, keeping them only
## as a fallback if nothing walkable exists below.
const UPPER_STOREY_MARGIN := 2.2
## Minimum elapsed time between hold-drag ground steer updates.
const HOLD_STEER_INTERVAL := 0.08
## Minimum cursor movement (px) before a hold-drag updates the ground walk.
const HOLD_STEER_MIN_MOVE_PX := 12.0

@export var player_path: NodePath = ^".."
@export var interaction_path: NodePath = ^"../InteractionController"
## Physics layers that can be walked on.
@export_flags_3d_physics var ground_mask: int = 1
## Radii tried around an interactable, as fractions of the controller's actual reach.
## An object's proximity-sensor radius is not its activation distance.
@export var ring_fractions: PackedFloat32Array = PackedFloat32Array([0.35, 0.6, 0.85])
## How many evenly spaced candidate spots are tried on each ring.
@export_range(4, 48, 1) var ring_samples: int = 16
## A ground click further than this from the navigation mesh is refused rather than
## snapped onto it.
@export var max_snap_distance: float = 0.9
## Highest surface normal that still counts as ground (1 = perfectly flat).
@export_range(0.0, 1.0, 0.01) var min_ground_normal_y: float = 0.6
## Draw the destination cue where a click lands (turn off for a bare capture).
@export var marker_enabled: bool = true
## The location host, whose `location_entered` ends whatever the old room's click started.
## Optional: a player used outside `main.tscn` simply has no room changes to follow.
@export var location_host_path: NodePath = ^"../../LocationHost"

var _player: PlayerController = null
var _interaction: InteractionController = null
var _cue: DestinationCue = null
var _pending: Interactable = null
## Whether `_pending` names a target we are still walking towards. Kept separately
## because a freed object compares equal to `null`: `_pending != null` cannot tell
## "no target" from "the target I was walking to has been deleted".
var _has_pending := false
var _approaching := false
var _enabled := true
var _last_click_accepted := false
## Clicks handed to `click_at_screen_position` (tests and the capture run).
var _click_count := 0
## Mouse presses that actually reached the world as unhandled input. A click consumed
## by a `Control` — a dialogue choice, an overlay — never shows up here, which is how
## the tests prove the two input paths stay separate.
var _world_click_events := 0
## Best-effort point to mark when a click is refused; never used for movement.
var _last_ground_hint: Vector3 = Vector3.ZERO
## Why the last click did nothing, in words. A refused click is quiet on screen; this is
## the sentence a log or a test can print instead.
var _last_rejection: String = ""
## Native touch only: one finger may begin a tap; a drag or second finger cancels it.
var _fingers := {}
var _tap_index := -1
var _tap_start := Vector2.ZERO
var _tap_deadzone := 16.0
## Left mouse button hold-to-steer state (desktop pointer exploration).
var _left_held := false
var _last_drag_pos := Vector2.ZERO
var _drag_cooldown := 0.0
var _drag_jog := false


func _ready() -> void:
	set_process_input(MobileLayout.enabled)
	_player = get_node_or_null(player_path) as PlayerController
	if _player == null:
		push_error("PointerNavigator: player_path '%s' did not resolve." % player_path)
		return
	_interaction = get_node_or_null(interaction_path) as InteractionController
	if _interaction == null:
		push_error("PointerNavigator: interaction_path '%s' did not resolve." % interaction_path)
	_player.path_finished.connect(_on_path_finished)
	_player.path_cancelled.connect(_on_path_cancelled)
	var host := get_node_or_null(location_host_path)
	if host != null and host.has_signal("location_entered"):
		host.location_entered.connect(_on_location_entered)
	if host is LocationHost:
		host.player_recovered.connect(cancel)


func set_enabled(interact: bool) -> void:
	_enabled = interact
	if not interact:
		cancel()


func is_enabled() -> bool:
	return _enabled


## Diagnostics: how many clicks reached the world, and whether the last one was
## accepted. The capture run and the tests use these instead of guessing.
func get_click_count() -> int:
	return _click_count


func was_last_click_accepted() -> bool:
	return _last_click_accepted


func get_last_rejection() -> String:
	return _last_rejection


func get_world_click_event_count() -> int:
	return _world_click_events


func get_pending_target() -> Interactable:
	return _pending if _has_pending and is_instance_valid(_pending) else null


func is_approaching() -> bool:
	return _approaching


## Forgets the current walk and target. Safe to call at any time.
func cancel() -> void:
	_tap_index = -1
	_left_held = false
	_drag_jog = false
	var abandoned := _pending
	var had_pending := _has_pending
	_pending = null
	_has_pending = false
	_approaching = false
	_clear_cue(true)
	if _player != null:
		_player.cancel_path()
	if had_pending:
		approach_abandoned.emit(abandoned if is_instance_valid(abandoned) else null)


## A click at a screen position, in the same shape the real mouse produces. Public so
## a headless test or the capture run can click the world without a real cursor.
func click_at_screen_position(screen_position: Vector2, jog: bool = false) -> void:
	if not _enabled:
		return
	_click_count += 1
	_last_click_accepted = false
	_last_rejection = ""
	if _player == null or _interaction == null:
		return
	if not _player.is_control_enabled():
		# Presentation owns input. Do not queue the click for later.
		_last_rejection = "the player does not have control"
		cancel()
		return
	var target := _interaction.get_target_at_screen_position(screen_position, false)
	if target != null:
		_begin_approach(target, jog)
		return
	var point: Variant = _ground_point_at(screen_position)
	if point == null:
		_reject_point(_screen_hint(screen_position))
		return
	_last_ground_hint = point
	_walk_to(point, jog)


## The walkable point a click at this screen position would use, or null. Public so a
## test or the capture run can aim at the floor without guessing where it is.
func get_ground_point_at(screen_position: Vector2) -> Variant:
	if _player == null:
		return null
	return _ground_point_at(screen_position)


## Whether a click at this screen position would land on walkable ground.
func can_walk_to_screen_position(screen_position: Vector2) -> bool:
	return get_ground_point_at(screen_position) != null


## A target freed mid-walk is noticed at once: pursuing a spot next to something that
## no longer exists is how a click turns into a character walking at nothing.
func _physics_process(delta: float) -> void:
	if _drag_cooldown > 0.0:
		_drag_cooldown = maxf(0.0, _drag_cooldown - delta)
	if _left_held and _player != null and not _player.is_control_enabled():
		_left_held = false
		_drag_jog = false
	if _tap_index >= 0 and not _player.is_control_enabled():
		_tap_index = -1
	if not _has_pending:
		return
	# A target that was freed, or switched off, while the character walked towards it is
	# no longer something to arrive at. Catching the disabled case here is the difference
	# between "the prompt stopped offering it" and "the character keeps walking at it".
	if is_instance_valid(_pending) and _pending.can_interact():
		# Do not walk past a valid interaction point just because the sampled spot
		# lies farther along the route. Clear the pending target before cancelling,
		# so the path cancellation cannot report a second, spurious abandonment.
		if _approaching and not _is_falling():
			if _can_activate_now(_pending):
				_activate_pending()
				_player.cancel_path()
			elif not _player.is_path_active():
				# A path that ended during a fall must wait until recovery before it
				# can either use the target or report an unreachable approach.
				_last_rejection = "%s is no longer usable from here" % String(_pending.interact_id)
				_abandon_pending()
		return
	_abandon_pending()
	if _player != null:
		_player.cancel_path()


func _input(event: InputEvent) -> void:
	if event is InputEventScreenTouch:
		var touch := event as InputEventScreenTouch
		if touch.pressed:
			_fingers[touch.index] = true
			if _fingers.size() != 1:
				_tap_index = -1
		else:
			_fingers.erase(touch.index)
			if touch.canceled:
				_tap_index = -1
	elif event is InputEventScreenDrag:
		var drag := event as InputEventScreenDrag
		if drag.index == _tap_index and drag.position.distance_to(_tap_start) > _tap_deadzone:
			_tap_index = -1


func _notification(what: int) -> void:
	if what in [NOTIFICATION_APPLICATION_FOCUS_OUT, NOTIFICATION_APPLICATION_PAUSED, NOTIFICATION_PAUSED]:
		_tap_index = -1
		_fingers.clear()
		_left_held = false
		_drag_jog = false


func _unhandled_input(event: InputEvent) -> void:
	if not _enabled:
		return
	if MobileLayout.enabled:
		if event is InputEventScreenTouch:
			_world_tap(event as InputEventScreenTouch)
			return
		if MobileLayout.is_emulated_mouse(event):
			return
	if event is InputEventMouseButton:
		var mouse := event as InputEventMouseButton
		if mouse.button_index != MOUSE_BUTTON_LEFT:
			return
		if not mouse.pressed:
			_left_held = false
			_drag_jog = false
			return
		_left_held = true
		_last_drag_pos = mouse.position
		_drag_cooldown = HOLD_STEER_INTERVAL
		_drag_jog = mouse.double_click
		get_viewport().set_input_as_handled()
		_world_click_events += 1
		click_at_screen_position(mouse.position, mouse.double_click)
		return
	if event is InputEventMouseMotion and _left_held:
		var motion := event as InputEventMouseMotion
		if (motion.button_mask & MOUSE_BUTTON_MASK_LEFT) == 0:
			_left_held = false
			_drag_jog = false
			return
		if _drag_cooldown <= 0.0 and motion.position.distance_to(_last_drag_pos) >= HOLD_STEER_MIN_MOVE_PX:
			_last_drag_pos = motion.position
			_drag_cooldown = HOLD_STEER_INTERVAL
			_steer_ground_to_screen_position(motion.position, _drag_jog)
			get_viewport().set_input_as_handled()


func _steer_ground_to_screen_position(screen_position: Vector2, jog: bool = false) -> void:
	if not _enabled or _player == null or _interaction == null:
		return
	if not _player.is_control_enabled():
		_left_held = false
		_drag_jog = false
		return
	var point: Variant = _ground_point_at(screen_position)
	if point == null:
		return
	if _has_pending:
		_abandon_pending()
	_approaching = false
	if _player.request_path_to(point, jog):
		_last_click_accepted = true
		_last_ground_hint = point
		_last_rejection = ""


func _world_tap(touch: InputEventScreenTouch) -> void:
	get_viewport().set_input_as_handled()
	if touch.pressed:
		_tap_index = -1
		if _fingers.size() == 1 and _player != null and _player.is_control_enabled() \
				and MobileLayout.safe_rect(self).has_point(touch.position):
			_tap_index = touch.index
			_tap_start = touch.position
			_tap_deadzone = MobileLayout.hit_size(self) / 5.0
		return
	if touch.index != _tap_index:
		return
	_tap_index = -1
	if _player.is_control_enabled() and touch.position.distance_to(_tap_start) <= _tap_deadzone \
			and MobileLayout.safe_rect(self).has_point(touch.position):
		_world_click_events += 1
		click_at_screen_position(touch.position)


# --- Ground picking ---------------------------------------------------------


## Where a ground click lands, or null when there is no walkable surface there.
##
## The ray only asks for static world geometry (`ground_mask`) and skips the player and
## the interaction areas, so an NPC's body cannot be mistaken for floor. The hit must
## face up, and the point must be on the navigation mesh: a click on a desk top, a
## fence rail or a roof is a click on nothing walkable.
func _ground_point_at(screen_position: Vector2) -> Variant:
	var camera: Camera3D = get_viewport().get_camera_3d() if is_inside_tree() else null
	return PointerNavApproach.ground_point_at(
		_player, camera, screen_position, ground_mask, max_snap_distance,
		min_ground_normal_y, GROUND_RAY_LIMIT, UPPER_STOREY_MARGIN
	)


## Replaces any in-flight walk or pending target with a walk to `point`.
func _walk_to(point: Vector3, jog: bool = false) -> void:
	if _has_pending:
		_abandon_pending()
	_approaching = false
	if _player.request_path_to(point, jog):
		_last_click_accepted = true
		_last_rejection = ""
		if _player.is_path_active():
			_mark_destination(point)
		else:
			# Already standing there: `request_path_to()` finished the walk before it
			# returned, so `path_finished` has come and gone. A mark drawn now would mark a
			# walk that is already over, and nothing would ever take it down again. The
			# click still answers in the ears.
			_announce(WorldCue.ROLE_DESTINATION)
		destination_accepted.emit(point)
		return
	_last_rejection = "no route from here to that point"
	_reject_point(point)


func _reject_point(point: Vector3) -> void:
	_last_click_accepted = false
	if _last_rejection.is_empty():
		_last_rejection = "no walkable ground under the click"
	_last_ground_hint = point
	destination_rejected.emit(point)
	# Restrained: the cue collapses inward where the click landed and flickers twice.
	# Nothing modal, no walk, no line of text to dismiss.
	_mark_refused(point)


## Where a refused click visually lands: the camera ray against the plane the player
## stands on. Only used to place the "not here" feedback.
func _screen_hint(screen_position: Vector2) -> Vector3:
	var camera: Camera3D = get_viewport().get_camera_3d() if is_inside_tree() else null
	if camera == null:
		return _player.global_position
	var from := camera.project_ray_origin(screen_position)
	var direction := camera.project_ray_normal(screen_position)
	var plane := Plane(Vector3.UP, _player.global_position.y)
	var hit = plane.intersects_ray(from, direction)
	if hit == null:
		return _player.global_position + _player.get_facing_direction() * 1.5
	return hit as Vector3


# --- Automatic interaction --------------------------------------------------


## Walks to `target` and activates on arrival, or immediately if already in reach.
func _begin_approach(target: Interactable, jog: bool = false) -> void:
	if target == null or not is_instance_valid(target):
		return
	if _has_pending:
		# A new click replaces the old target, whether it named the same object or a
		# different one. The old approach is abandoned exactly once, before the walk it
		# replaces is cancelled, so the cancellation is not mistaken for a fresh loss.
		_abandon_pending()
	_approaching = false
	_player.cancel_path()
	_clear_cue()
	_pending = target
	_has_pending = true
	if not _is_falling() and _can_activate_now(target):
		# Nothing to walk to, so there is no shape to draw — the action is already happening
		# under the cursor. The click still answers in the ears: a mouse that makes no sound
		# when it works is the one case a player reads as "the click was lost".
		_announce(WorldCue.ROLE_TARGET)
		_activate_pending()
		return
	var spot: Variant = _find_approach_spot(target)
	if spot == null:
		# Nothing the character can stand next to, or no route to it: say so with the
		# same quiet ring a refused ground click gets, and stay put.
		_last_rejection = "no walkable spot with a clear view next to %s" % String(target.interact_id)
		_abandon_pending()
		_mark_refused(_ground_point_under(target.global_position))
		return
	# Set this before the request: an already-near path can finish synchronously.
	_approaching = true
	if not _player.request_path_to(spot, jog):
		_last_rejection = "no route to the spot next to %s" % String(target.interact_id)
		_abandon_pending()
		_mark_refused(_ground_point_under(target.global_position))
		return
	if not _player.is_path_active():
		# The request can finish synchronously. In midair the target stays pending
		# until landing or recovery, rather than locking control during a fall.
		if _has_pending:
			_last_click_accepted = true
		_announce(WorldCue.ROLE_TARGET)
		return
	_approaching = true
	_last_click_accepted = true
	# Amber, at the spot the walk ends on: the cue says "this walk ends by using
	# something", without lighting the object itself (the highlight belongs to the
	# interaction controller and to E, and only one object may carry it).
	_mark_target(spot)
	approach_started.emit(target)


## A spot inside the object's interaction radius, on the navigation mesh, with a real
## route to it and a clear view of the object. The nearest one wins.
func _find_approach_spot(target: Interactable) -> Variant:
	return PointerNavApproach.find_approach_spot(
		_player, _interaction, target, ring_fractions, ring_samples
	)


func _path_length(path: PackedVector3Array) -> float:
	return PointerNavApproach.path_length(path)


## Match the recovery system's falling threshold: floor contact may take a physics
## tick after a teleport, but a body already falling must not open a presentation.
func _is_falling() -> bool:
	return _player != null and not _player.is_on_floor() and _player.velocity.y < -1.5


func _can_activate_now(target: Interactable) -> bool:
	if not is_instance_valid(target) or not target.can_interact():
		return false
	if not _interaction.is_in_reach(target):
		return false
	return _interaction.has_line_of_sight(target)


func _activate_pending() -> void:
	var target := _pending
	_pending = null
	_has_pending = false
	_approaching = false
	_clear_cue(true)
	if target == null or not is_instance_valid(target):
		return
	# Re-validated at the last moment: the object may have been disabled or freed
	# while the character was walking.
	if not _can_activate_now(target):
		_last_rejection = "%s is no longer usable from here" % String(target.interact_id)
		approach_abandoned.emit(target)
		return
	_interaction.request_activation(target)
	_last_click_accepted = true
	_last_rejection = ""
	approach_activated.emit(target)


func _abandon_pending() -> void:
	var target := _pending
	_pending = null
	_has_pending = false
	_approaching = false
	_clear_cue()
	# A target that was freed while the character walked has no object left to name,
	# so the signal carries null. It still fires: a walk that ends because the thing
	# at the other end vanished is not a walk that quietly succeeded.
	approach_abandoned.emit(target if is_instance_valid(target) else null)


func _on_path_finished() -> void:
	if _has_pending:
		if _player != null and not _is_falling():
			_activate_pending()
		return
	_approaching = false
	# A ground walk arrived: the mark has nothing left to say, so it fades. Only the
	# marks that stand for a walk are taken down here. A refusal drawn while the walk
	# went on is about a different click and ends its own short gesture.
	_clear_walk_cue()


## A new room clears whatever walk or fading cue belonged to the old one.
func _on_location_entered(_location: Node, _spawn_id: StringName) -> void:
	cancel()


func _on_path_cancelled() -> void:
	_tap_index = -1
	# Cancelled from outside (manual input, control lock, transition): drop the target
	# so a later arrival in another room cannot activate it.
	if _has_pending:
		_abandon_pending()
	else:
		_approaching = false
		_clear_cue(true)


# --- Destination cue ---------------------------------------------------------


func _ensure_cue() -> void:
	_cue = PointerCueHelper.ensure_cue(_player, _cue, marker_enabled)


func _mark_destination(point: Vector3) -> void:
	_cue = PointerCueHelper.show_role(
		self, _player, _cue, marker_enabled, WorldCue.ROLE_DESTINATION, point, _ground_normal_at(point)
	)


func _mark_target(point: Vector3) -> void:
	_cue = PointerCueHelper.show_role(
		self, _player, _cue, marker_enabled, WorldCue.ROLE_TARGET, point, _ground_normal_at(point)
	)


func _mark_refused(point: Vector3) -> void:
	_cue = PointerCueHelper.show_role(
		self, _player, _cue, marker_enabled, WorldCue.ROLE_REFUSED, point, _ground_normal_at(point)
	)


func _announce(role: String) -> void:
	PointerCueHelper.announce(self, role, marker_enabled)


func _clear_walk_cue() -> void:
	_cue = PointerCueHelper.clear_walk_cue(_cue)


func _clear_cue(immediate: bool = false) -> void:
	_cue = PointerCueHelper.clear_cue(_cue, immediate)


func get_cue() -> DestinationCue:
	return _cue


func get_cue_role() -> String:
	return PointerCueHelper.get_cue_role(_cue)


func _ground_point_under(point: Vector3) -> Vector3:
	return PointerNavApproach.ground_point_under(_player, point, ground_mask, GROUND_PROBE_DEPTH)


func _ground_normal_at(point: Vector3) -> Vector3:
	return PointerNavApproach.ground_normal_at(_player, point, ground_mask)


## The rule lives in `NavMapUtil`, which the companion and the pointer use too: a walk may
## only be planned on a map that holds geometry (issue #212).
func _map_has_geometry(map: RID) -> bool:
	return NavMapUtil.has_geometry(map)
