extends CharacterBody3D
class_name PlayerController
## Camera-relative movement for the 2.5D presentation.
##
## The body never rotates: the camera keeps its authored angle and the visual
## pivot turns to face the direction of travel. Movement can be locked by the
## sequence director (during the wake beat and while dialogue is open) without
## the player losing their physical position.
##
## There is **one** movement implementation. Manual (WASD) and automatic
## (click-to-move) input both end up in `_apply_movement()`: same acceleration, same
## `move_and_slide()`, same facing. Automatic movement only decides which direction to
## ask for, by following the `NavigationAgent3D` path this body owns.
##
## Animation follows from that, not alongside it: the protagonist model carries a
## `CharacterVisualAnimation`, and this body hands itself to it in `_ready()`. The animator
## reads the velocity `_apply_movement()` leaves behind, so WASD and click-to-move walk with
## the same clip for the same reason — the body moved — and the animator never writes a
## transform, so the facing below stays this controller's alone.

signal path_finished
signal path_cancelled
## The current walk stalled, asked the map for a fresh route from where the body stands,
## and got one. At most `STALL_REPATHS_PER_WALK` times per requested walk.
signal path_rerouted

## How many fresh routes one requested walk may ask for after stalling. See
## `_stall_repaths_left`.
const STALL_REPATHS_PER_WALK := 1

## The step-up rule is shared with the companion (`BodyStepUp`): one probe, one set of
## thresholds, so Q and the player take the same climb.
@export_category("Movement")
@export_range(0.5, 12.0, 0.1) var move_speed: float = 3.6
## Speed while the sprint input is held. The model picks it up on its own: above
## `character_visual_animation.gd`'s `jog_speed_threshold` (4.4 m/s) the walk clip becomes
## the jog clip, so the legs follow the body instead of being told separately.
@export_range(1.0, 12.0, 0.1) var jog_speed: float = 5.6
## Speed while crouched (`set_crouching()`): the bent-over walk of a protagonist hiding,
## well under a walk. The sprint input does nothing while it lasts.
@export_range(0.3, 6.0, 0.1) var crouch_speed: float = 1.5
@export_range(1.0, 40.0, 0.5) var acceleration: float = 18.0
@export_range(1.0, 30.0, 0.5) var gravity: float = 9.8
## How quickly the visual turns toward the movement direction.
@export_range(1.0, 30.0, 0.5) var turn_speed: float = 12.0
## How tall a step the body can walk up. `CharacterBody3D` treats every box as a wall,
## so without this a kerb stops the character dead and a click across the street walks
## into it and grinds. Kept equal to the navigation mesh's `agent_max_climb`, because the
## two have to agree: a mesh that promises a taller step than this produces routes the
## character walks into and grinds against, and a mesh that promises less produces routes
## around a kerb the player could have stepped over. The mesh bakes on a 0.25 m grid, so
## the only values that survive the bake are multiples of it, and 0.25 m is one voxel.
@export_range(0.0, 0.6, 0.01) var max_step_height: float = 0.25

@export_category("Camera")
## The rig that frames this body. The offset, the field of view and the aim angle
## live there, not here: the player used to own them, which is why `player.tscn`'s
## `fov` was silently overwritten and why the camera could not move independently
## of the body. A player instantiated without a rig (a placement test, say) still
## walks, on world axes.
@export var camera_rig_path: NodePath = ^"../CameraRig"
## Small roll applied while waking up, in degrees.
@export_range(0.0, 20.0, 0.5) var wake_camera_roll: float = 3.5

@export_category("Wake pose")
## Forward slump of the body mesh while the protagonist is still coming to.
@export_range(0.0, 45.0, 1.0) var wake_tilt_degrees: float = 22.0
## Slump above which the model is *sitting* rather than standing: the protagonist wakes at a
## desk, so the fade-in happens in the seated pose and the settle is the get-up.
const SEATED_WAKE_POSE := 0.5
## Preview/rigless seats still use the shared get_up. The real chair has its own
## sampled performance, calibrated to a wooden seat and two floor contacts.
const WAKE_GET_UP_SECONDS := 0.75
const STANDING_HIP_HEIGHT := 0.9
const SEATED_HIP_DROP := 0.06
## How far the hips sink in the crouch (the knees of `prologue_action_poses.gd`'s `CROUCH`),
## and how long sinking into it or rising out of it takes.
const CROUCH_HIP_DROP := 0.22
const CROUCH_BLEND_SECONDS := 0.25
const HIP_RISE_KEYS: Array[Vector2] = [Vector2(0.0, 0.0), Vector2(0.467, 0.78), Vector2(1.0, 1.0)]
const SEATED_CHAIR_GROUP := &"seated_chair"
const SeatMotion = preload("res://scripts/actors/player/classroom_seat_motion.gd")

## The input action that asks for `jog_speed`.
const SPRINT_ACTION := &"sprint"
## In toggle mode, a jog that was switched on ends by itself after the player has stood
## still this long, so walking off after a conversation or a look around is a walk again.
const SPRINT_LATCH_IDLE_SECONDS := 0.6

@onready var camera_rig: CameraRig = get_node_or_null(camera_rig_path) as CameraRig
@onready var visual_pivot: Node3D = %VisualPivot
## The pivot the authored character model hangs from: a `Node3D` at hip height
## (`player.tscn` puts it at y = 0.9), with the model as its child. The wake beat
## tilts and lowers this node, so the model moves with it; it is not a mesh any
## more, and the model inside it carries its own foot offset.
@onready var visual: Node3D = %Visual
@onready var navigation_agent: NavigationAgent3D = %NavigationAgent3D

## How close to the requested point counts as arrived.
@export_category("Automatic movement")
@export_range(0.1, 2.0, 0.05) var arrival_radius: float = 0.45
## Any manual input this strong cancels an automatic walk.
@export_range(0.05, 1.0, 0.05) var manual_cancel_threshold: float = 0.2
## Give up on a walk that makes no progress for this long, instead of pressing into a
## wall forever.
@export_range(0.5, 10.0, 0.1) var stall_timeout: float = 2.0
## How close to a corner of the route counts as having reached it. The body then walks
## on to the next leg; the map's route is followed by this body rather than by the
## agent's own index, which lags a frame or two behind the body and can leave a walk
## rocking between two corners it has already passed.
@export_range(0.1, 1.5, 0.05) var waypoint_radius: float = 0.35

var _control_enabled: bool = true
var _touch_move := Vector2.ZERO
var _seat: PlayerSeatHandler = null
## Measured from the capsule in `_ready()`, not exported: it is the scene's shape.
var _body_radius: float = 0.4
var _facing_direction: Vector3 = Vector3(0.0, 0.0, -1.0)
var _path: PlayerPathFollower = null
## The protagonist model's idle/walk animator, found under `%Visual`.
var _character_animator: CharacterVisualAnimation = null
## How the sprint input works (`Settings.SPRINT_MODES`): "hold" (the default; jog while it
## is down) or "toggle" (one press jogs, the next walks). Followed from the setting.
var sprint_mode: StringName = &"hold"
var _sprint_latched := false
var _sprint_idle := 0.0
var _crouching := false
var _crouch_weight := 0.0
var _stall_repaths_left: int:
	get: return _path._stall_repaths_left if _path != null else 0
var _path_progress_elapsed: float:
	get: return _path._progress_elapsed if _path != null else 0.0
var _wake_seated: bool:
	get: return _seat.wake_seated if _seat != null else false


func _ready() -> void:
	_seat = PlayerSeatHandler.new(self)
	_path = PlayerPathFollower.new(self)
	_body_radius = BodyStepUp.measure_capsule_radius(self)
	_character_animator = _find_character_animator()
	if _character_animator != null:
		_character_animator.bind_body(self)
		_character_animator.action_finished.connect(_on_get_up_action_finished)
		_character_animator.get_animation_player().mixer_applied.connect(_plant_seated_feet)
	elif visual != null:
		push_warning("PlayerController: the model under %Visual has no CharacterVisualAnimation; the protagonist will not animate.")
	_follow_sprint_setting()


func _find_character_animator() -> CharacterVisualAnimation:
	if visual == null:
		return null
	for node in visual.find_children("*", "Node3D", true, false):
		var animator := node as CharacterVisualAnimation
		if animator != null:
			return animator
	return null


## The protagonist's idle/walk animator, or null if the model has none.
func get_character_animator() -> CharacterVisualAnimation:
	return _character_animator


func _physics_process(delta: float) -> void:
	var input_vector := Vector2.ZERO
	var from_touch := false
	if _control_enabled:
		input_vector = _bound_movement()
		if input_vector.is_zero_approx():
			input_vector = _touch_move
			from_touch = not input_vector.is_zero_approx()

	if is_path_active() and input_vector.length() > manual_cancel_threshold:
		# A hand on the keys always wins, including while a path awaits standing.
		cancel_path()
	update_sprint_latch(input_vector, delta)

	if _seat == null:
		_seat = PlayerSeatHandler.new(self)
	if _seat.wake_seated and _seat._seat_motion == null:
		_seat.attach_wake_seat()
	if _seat.wake_seated and (input_vector.length_squared() > 0.0001 or is_path_active()):
		_seat.begin_get_up_from_seat()
	if _seat.sitting_down:
		_seat.update_sit_down(delta)
	if _seat.getting_up:
		_seat.update_get_up_pose(delta)
	if is_seat_transition_active():
		# Preserve a pending route without advancing its corners/watchdog. Gravity
		# still runs; the action drives the visual, not the collision capsule.
		velocity.x = 0.0
		velocity.z = 0.0
		_apply_movement(Vector3.ZERO, delta)
		return

	var move_direction := Vector3.ZERO
	if is_path_active():
		move_direction = _path_direction(delta)
	elif input_vector.length_squared() > 0.0001:
		move_direction = _camera_relative(input_vector)
		if from_touch:
			move_direction *= input_vector.length()

	_apply_movement(move_direction, delta)


static func _bound_movement() -> Vector2:
	return Input.get_vector(&"move_left", &"move_right", &"move_forward", &"move_back")


## A scene-local manual input source, not a writer to the keyboard/gamepad actions.
func set_touch_move(direction: Vector2) -> void:
	var was_steering := not _touch_move.is_zero_approx()
	_touch_move = direction.limit_length() if _control_enabled else Vector2.ZERO
	if not _touch_move.is_zero_approx():
		cancel_path()
	elif was_steering and not is_path_active() and _bound_movement().is_zero_approx():
		# Thumb up (or another owner takes control): no residual glide. Do not touch
		# vertical motion or stop a concurrently held physical movement action.
		velocity.x = 0.0
		velocity.z = 0.0


## The speed `_apply_movement()` aims for right now: `move_speed`, or `jog_speed` while the
## sprint input is held. Public so the difference can be asserted without a floor to run on.
func target_speed() -> float:
	if _crouching:
		return crouch_speed
	if sprint_mode == &"toggle":
		return jog_speed if _sprint_latched else move_speed
	return jog_speed if Input.is_action_pressed(SPRINT_ACTION) else move_speed


## Bent over, low and slow: `crouch_speed` instead of a walk or a jog, the model's crouch
## clips instead of idle and walk, the hips `CROUCH_HIP_DROP` lower. Owned by the beat that
## asks for it (hiding after the roof jump, `roof_way_down.gd`), which also ends it.
## `instant` skips the easing, for a beat that hands over to its own hip keys right away.
func set_crouching(crouching: bool, instant: bool = false) -> void:
	_crouching = crouching
	if _character_animator != null:
		_character_animator.set_crouched(crouching)
	if instant:
		_crouch_weight = 1.0 if crouching else 0.0
		_apply_crouch_height()


func is_crouching() -> bool:
	return _crouching


## Runs in `_process`, not physics: a staged beat can crouch the body while it moves it
## with physics off (the walk across the container roof).
func _process(delta: float) -> void:
	if not _crouching and _crouch_weight <= 0.0:
		return
	_crouch_weight = move_toward(_crouch_weight, 1.0 if _crouching else 0.0, delta / CROUCH_BLEND_SECONDS)
	_apply_crouch_height()


func _apply_crouch_height() -> void:
	if visual != null:
		visual.position.y = STANDING_HIP_HEIGHT - CROUCH_HIP_DROP * _crouch_weight


## Switches between holding the sprint input and pressing it once. Any jog that was on stops.
func set_sprint_mode(mode: StringName) -> void:
	if mode != &"hold" and mode != &"toggle":
		return
	sprint_mode = mode
	_sprint_latched = false
	_sprint_idle = 0.0


## In toggle mode, whether a press has switched the jog on.
func is_sprint_latched() -> bool:
	return _sprint_latched


## Toggle mode: a press flips the jog; standing still for `SPRINT_LATCH_IDLE_SECONDS`, or
## losing control to a conversation or a scene, ends it. Called every physics frame;
## public so a test can drive it with a fake clock and no floor to run on.
func update_sprint_latch(input_vector: Vector2, delta: float) -> void:
	if sprint_mode != &"toggle":
		_sprint_latched = false
		return
	if not _control_enabled:
		_sprint_latched = false
		_sprint_idle = 0.0
		return
	if Input.is_action_just_pressed(SPRINT_ACTION):
		_sprint_latched = not _sprint_latched
		_sprint_idle = 0.0
	if not _sprint_latched:
		return
	if input_vector.length_squared() > 0.0001 or is_path_active():
		_sprint_idle = 0.0
		return
	_sprint_idle += delta
	if _sprint_idle >= SPRINT_LATCH_IDLE_SECONDS:
		_sprint_latched = false
		_sprint_idle = 0.0


func _follow_sprint_setting() -> void:
	var settings := get_node_or_null(^"/root/Settings")
	if settings == null or not settings.has_method("get_sprint_mode"):
		return
	set_sprint_mode(StringName(settings.call("get_sprint_mode")))
	if not settings.is_connected("setting_changed", _on_setting_changed):
		settings.connect("setting_changed", _on_setting_changed)


func _on_setting_changed(key: StringName) -> void:
	if key == &"sprint_mode" or key == &"all":
		var settings := get_node_or_null(^"/root/Settings")
		if settings != null:
			set_sprint_mode(StringName(settings.call("get_sprint_mode")))


## Turns stick input into a camera-relative world direction.
func _camera_relative(input_vector: Vector2) -> Vector3:
	if camera_rig != null:
		camera_rig.set_movement_input_active(input_vector.length_squared() > 0.0001)
	var camera_right := camera_rig.planar_right() if camera_rig != null else Vector3.RIGHT
	var camera_forward := camera_rig.planar_forward() if camera_rig != null else Vector3.FORWARD

	var direction := (camera_right * input_vector.x + camera_forward * -input_vector.y)
	if direction.length_squared() > 0.0001:
		return direction.normalized()
	return Vector3.ZERO


## How far the body travels between footfalls. The stride is measured against distance
## rather than time on purpose: a walk and a jog move the same feet, so a fixed timer would
## put a jog's steps at the same rate as a walk's and turn fast movement into a slow shuffle.
const STEP_STRIDE_METRES := 1.35
## Below this the body is sliding into place rather than walking: no footstep.
const STEP_MIN_SPEED := 0.35

## Distance travelled since the last footfall was heard.
var _stride_accumulator: float = 0.0


## The one place velocity is written. Manual and automatic movement share it so the
## character accelerates, slides and turns exactly the same way either way.
func _apply_movement(direction: Vector3, delta: float) -> void:
	if direction.length_squared() > 0.0001:
		_facing_direction = direction.normalized()

	var speed := target_speed()
	var target_x := direction.x * speed
	var target_z := direction.z * speed

	velocity.x = move_toward(velocity.x, target_x, acceleration * delta)
	velocity.z = move_toward(velocity.z, target_z, acceleration * delta)

	if not is_on_floor():
		velocity.y -= gravity * delta
	elif velocity.y < 0.0:
		velocity.y = 0.0

	_try_step_up(Vector3(velocity.x, 0.0, velocity.z) * delta)
	var before := global_position
	move_and_slide()
	_update_visual_facing(delta)
	# Horizontal only: a fall is not a stride, and `velocity.length()` would count the drop.
	var moved := global_position - before
	_track_steps(Vector2(moved.x, moved.z).length())


## Looks the world-audio autoload up by path, the way the interaction cues do: a headless
## test that registers no autoloads gets silence rather than a compile error.
func _play_world_sound(method: String) -> void:
	var audio: Node = get_node_or_null("/root/WorldAudio")
	if audio != null and audio.has_method(method):
		audio.call(method)


## A footstep every `STEP_STRIDE_METRES` of ground covered, and never while standing.
##
## The distance is read from where the body actually ended up, not from `velocity`: a body
## pressed against a wall has velocity and no movement, and footsteps on the spot are the
## classic sign that nobody checked.
func _track_steps(travelled: float) -> void:
	if travelled <= 0.0001 or Vector2(velocity.x, velocity.z).length() < STEP_MIN_SPEED:
		# Standing still resets the stride, so the first step after a stop is immediate
		# rather than arriving after a leftover half stride.
		_stride_accumulator = STEP_STRIDE_METRES
		return
	_stride_accumulator += travelled
	if _stride_accumulator < STEP_STRIDE_METRES:
		return
	_stride_accumulator = 0.0
	_play_world_sound("play_step")


## Lifts the body onto a low step instead of letting it press against one.
##
## Only when the body is on the floor, moving, and actually blocked: the block has to
## be low enough to step over (a kerb, a threshold) and there has to be room above it.
## Anything taller — a desk, a wall — still stops the character. The probe uses the
## body's collision mask and only accepts a horizontal tread: a smooth ramp is already
## walkable and must not be repeatedly lifted by this curb helper.
func _try_step_up(motion: Vector3) -> void:
	BodyStepUp.try_lift(self, motion, max_step_height, _body_radius)


func _update_visual_facing(delta: float) -> void:
	if visual_pivot == null:
		return
	var target_angle := atan2(_facing_direction.x, _facing_direction.z)
	visual_pivot.rotation.y = lerp_angle(visual_pivot.rotation.y, target_angle, turn_speed * delta)


# --- Automatic movement -----------------------------------------------------


## Asks to walk to `destination` along the navigation map.
##
## Returns false when control is locked, the touch stick is steering, or a route is not
## available. In particular, a second finger cannot leave a walk queued behind the thumb.
## A false return leaves any previous walk untouched.
func _ensure_path() -> PlayerPathFollower:
	if _path == null:
		_path = PlayerPathFollower.new(self)
	return _path


func request_path_to(destination: Vector3) -> bool:
	return _ensure_path().request_path_to(destination)


func _route_to(map: RID, target: Vector3) -> bool:
	return _ensure_path().route_to(map, target)


func get_path_legs() -> PackedVector3Array:
	return _path.legs if _path != null else PackedVector3Array()


func get_path_index() -> int:
	return _path.index if _path != null else 0


func cancel_path() -> void:
	if _path != null:
		_path.cancel_path()


func is_path_active() -> bool:
	return _path != null and _path.active


func get_path_target() -> Vector3:
	return _path.target if _path != null else Vector3.ZERO


func _path_direction(delta: float) -> Vector3:
	return _ensure_path().step_direction(delta)


func _reroute() -> bool:
	return _ensure_path().reroute()


func _finish_path() -> void:
	if _path != null:
		_path.finish_path()


func _abort_path() -> void:
	if _path != null:
		_path.abort_path()


func _flat_distance(point: Vector3) -> float:
	var delta := point - global_position
	return Vector2(delta.x, delta.z).length()


func _map_has_geometry(map: RID) -> bool:
	return NavMapUtil.has_geometry(map)


# --- Director API -----------------------------------------------------------


## Locked during the wake beat and whenever a presentation is open.
func set_control_enabled(enabled: bool) -> void:
	_control_enabled = enabled
	if not enabled:
		# Dialogue, a scripted beat or a transition owns the body now; a walk in
		# progress must not resume afterwards.
		set_touch_move(Vector2.ZERO)
		cancel_path()


func is_control_enabled() -> bool:
	return _control_enabled


func get_facing_direction() -> Vector3:
	return _facing_direction


func _ensure_seat() -> PlayerSeatHandler:
	if _seat == null:
		_seat = PlayerSeatHandler.new(self)
	return _seat


func set_wake_pose(amount: float) -> void:
	_ensure_seat().set_wake_pose(amount)


func settle_wake_seated_pose(duration: float) -> Tween:
	return _ensure_seat().settle_wake_seated_pose(duration)


func _attach_wake_seat() -> void:
	_ensure_seat().attach_wake_seat()


func _plant_seated_feet() -> void:
	_ensure_seat().plant_seated_feet()


func is_seated() -> bool:
	return _seat != null and _seat.wake_seated


func is_getting_up() -> bool:
	return _seat != null and _seat.getting_up


func is_seat_transition_active() -> bool:
	return _seat != null and _seat.is_seat_transition_active()


func sit_down(chair: PushableChair) -> bool:
	return _ensure_seat().sit_down(chair)


func stand_up() -> void:
	_ensure_seat().begin_get_up_from_seat()


func _on_get_up_action_finished(clip_name: StringName) -> void:
	if _seat != null:
		_seat.on_get_up_action_finished(clip_name)


func _abandon_seat_transition() -> void:
	if _seat != null:
		_seat.abandon_seat_transition()


## The wake beat rolls the view. The rig owns the roll; the player keeps the two
## entry points the director already calls, so the sequencing code did not have to
## learn a second node name.
func set_camera_roll(degrees: float) -> void:
	if camera_rig != null:
		camera_rig.set_roll(degrees)


func settle_camera_roll(duration: float) -> void:
	if camera_rig == null:
		return
	await camera_rig.settle_roll(duration)


## Turns the body to face `direction` (flattened onto the floor) without moving it or
## touching the camera. The turn is kept: the per-frame facing lerp aims at it too, so a
## staged beat that turns the player is not undone a frame later.
func face_toward(direction: Vector3, snap: bool = true) -> void:
	direction.y = 0.0
	if direction.length() < 0.001:
		return
	_facing_direction = direction.normalized()
	if snap and visual_pivot != null:
		visual_pivot.rotation.y = atan2(_facing_direction.x, _facing_direction.z)


func teleport(target: Transform3D) -> void:
	# A route, a seat, and its sampled transfer all belong to the old position.
	cancel_path()
	_abandon_seat_transition()
	global_position = target.origin
	velocity = Vector3.ZERO
	_sprint_latched = false
	_sprint_idle = 0.0
	if not target.basis.is_equal_approx(Basis.IDENTITY):
		_facing_direction = -target.basis.z
	# Snap the view in the same frame as the body: a camera that arrives a frame
	# late is a camera that spends a frame inside the wall the player just left.
	if camera_rig != null:
		camera_rig.snap()
