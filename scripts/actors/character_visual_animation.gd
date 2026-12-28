class_name CharacterVisualAnimation
extends Node3D
## The one animation state machine every authored character uses.
##
## Hangs off a character wrapper (`protagonist.tscn`, `q.tscn`, `teacher_n.tscn`), builds that model's clips
## with `CharacterAnimation.bind()` on an `AnimationPlayer` of its own, and decides each frame
## which clip the character holds. Three things can hold a clip, in this order of precedence:
##
##   1. an *action*: a one-shot transition (`get_up`), started by `play_action()`, which owns
##      the body until its clip reports `animation_finished` and then hands back;
##   2. *seated*: `set_seated(true)` holds `sit_idle` or an opted-in seated speech clip,
##      ignoring body velocity. The protagonist can still start slumped at a desk;
##   3. *locomotion*: `idle`, `walk` or `jog`, from the planar velocity the character's own
##      controller already produces. It is the same decision for everyone:
##
##   the player, WASD           PlayerController._apply_movement()    -> body velocity
##   the player, click-to-move  PlayerController._path_direction()    -> body velocity
##   Q following                CompanionController._apply_movement() -> body velocity
##   an NPC walking a route     NpcActor.walk_along()                 -> reported velocity
##
##   all four                   -> _update_locomotion()
##
## No controller has a second, animation-only notion of "moving". A `CharacterBody3D` reports
## its velocity *after* `move_and_slide()`, so a body pressed against a wall reads as still
## and stands instead of walking on the spot. The locomotion decision keeps running while an
## action or the seated pose holds the clip, so the character resumes in the right state.
##
## What this node never does: write a transform. The clips are bone-rotation tracks on the
## skeleton and nothing else (no root motion, no yaw, no position), so the controller's
## facing (`VisualPivot` for the player, the actor's own rotation for an NPC) and the wake
## beat's slump stay exactly where the controller put them.

signal dialogue_line_presented(line: Dictionary, speaking: bool)
signal locomotion_changed(state: StringName)
## Emitted after a one-shot has reached its last pose and handed back to locomotion.
signal action_finished(clip_name: StringName)

const STATE_IDLE := &"idle"
const STATE_WALK := &"walk"
const STATE_JOG := &"jog"
## The clip a seated character holds.
const SEATED_CLIP := "sit_idle"
## What a crouched character (`set_crouched()`) holds instead of `idle` and `walk`/`jog`.
## Only rigs that bind them (the protagonist's `prologue_actions`) can crouch.
const CROUCH_IDLE_CLIP := "crouch_idle"
const CROUCH_WALK_CLIP := "crouch_walk"

## Planar speed (m/s) above which a standing character starts walking...
@export_range(0.01, 2.0, 0.01) var walk_enter_speed: float = 0.2
## ...and below which a walking one stops. The gap is the hysteresis that keeps a body that
## is just settling (the last few centimetres of a deceleration) from flickering between clips.
@export_range(0.0, 2.0, 0.01) var walk_exit_speed: float = 0.08
## Above this horizontal speed, walking becomes jogging. `PlayerController.move_speed` is
## 3.6 m/s and its sprint speed 5.6, so 4.4 sits between the two: a walker accelerating
## towards a sprint passes through `walk` for a moment, and an `NpcActor` (1.6 m/s) never
## gets near it.
@export_range(0.5, 12.0, 0.1) var jog_speed_threshold: float = 4.4
## A jogging character drops back to walking below this, so a speed hovering at the
## threshold (Q catching up runs at exactly 4.4) does not alternate between the two clips.
@export_range(0.5, 12.0, 0.1) var jog_exit_speed: float = 4.0
## The ground speed the walk clip is authored for at playback speed 1. Faster characters play
## it faster so the feet keep roughly in step with the ground instead of skating.
@export_range(0.3, 6.0, 0.05) var stride_speed: float = 1.6
## The same for the jog clip.
@export_range(0.5, 12.0, 0.1) var jog_stride_speed: float = 5.0
## The same for the crouched walk: short, deep steps cover less ground per cycle.
@export_range(0.3, 6.0, 0.05) var crouch_stride_speed: float = 1.1
@export_range(0.1, 2.0, 0.05) var min_walk_playback: float = 0.7
@export_range(0.5, 4.0, 0.05) var max_walk_playback: float = 1.9
## Cross-fade between locomotion clips, in seconds. Every clip keys every animated bone, so
## the fade always has a pose to fade *to*. Actions and the seated pose cut: `get_up` starts
## on exactly the pose `sit_idle` holds.
@export_range(0.0, 1.0, 0.01) var blend_time: float = 0.18
## Opens in the seated pose (`sit_idle`) instead of idle, as if `set_seated(true)` had been
## called before the first frame. For a character that is placed in a chair and never driven:
## the classroom's seated student. Nothing else changes; `set_seated(false)` still stands it up.
@export var start_seated: bool = false
## The model looks down −Z, the way `docs/ASSET_PIPELINE.md` §1 asks, instead of +Z like the
## protagonist and Q. The clips are then bound in the character's frame rather than the
## skeleton's (see `CharacterAnimation.bind()`), so a walk still swings the legs forward.
## Which way the *placement* turns the model is a separate setting on the actor
## (`NpcActor.visual_yaw_degrees`); this one only tells the clips which way is forward.
@export var faces_negative_z: bool = false
## Clips embedded in the model file whose combination replaces the procedural `idle`
## (`CharacterAnimation.adopt_authored_layers()`). Empty — every character but N — keeps the
## procedural one. A name the file does not carry is an error and the procedural idle stays.
@export var authored_idle_layers: PackedStringArray = PackedStringArray()
## Per-character native rotation layers, keyed by the bound state/action name. Q
## supplies idle/talk and its extra authored actions. Empty leaves existing rigs
## untouched; source AnimationPlayers never autoplay alongside the bound player.
@export var authored_clip_layers: Dictionary[String, PackedStringArray] = {}
## Optional standing speech state. Moving, sitting and actions take precedence.
@export var dialogue_clip: String = ""
## Optional speech while seated; never substitutes the standing clip for a seat pose.
@export var seated_dialogue_clip: String = ""
## For static speakers with no NpcActor; moving actors keep their own npc_id.
@export var dialogue_speaker_id: StringName = &""
## Per-character motion in `assets/characters/*/…_motion.tres`: semantic tracks, tempo,
## amplitude, posture and layers. A null profile uses the shared defaults. The controller
## and state names are the same regardless of who authored the keys.
@export var motion_profile: CharacterMotionProfile = null

## Only the protagonist binds the prologue's staged, manually timed actions.
@export var prologue_actions: bool = false

const ProloguePoses = preload("res://scripts/actors/prologue_action_poses.gd")

var _player: AnimationPlayer
var _bound := false
var _bind_report: Dictionary = {}
## The body whose velocity drives this character. Found as the nearest `CharacterBody3D`
## ancestor at `_ready()`; a controller can also hand itself over with `bind_body()`.
var _body: CharacterBody3D = null
## A velocity reported by a controller that moves without physics (a tween walk).
var _reported_velocity := Vector3.ZERO
var _reporting := false
var _seated := false
var _crouched := false
var _talking := false
var _action := ""
var _action_watchdog := 0
## Generation counter: invalidates a pending looping-action watchdog on the next play.
var _sampling_action := false
var _state: StringName = STATE_IDLE
var _current_clip := ""
var _planar_speed := 0.0
var _transitions := 0


func _ready() -> void:
	_player = AnimationPlayer.new()
	_player.name = "BoundAnimationPlayer"
	add_child(_player)
	_player.root_node = _player.get_path_to(self)

	_bind_report = CharacterAnimation.bind(
		self, _player, faces_negative_z, motion_profile,
		ProloguePoses.clips() if prologue_actions else {}
	)
	_bound = bool(_bind_report.get("ok", false))
	if not _bound:
		push_error(
			"CharacterVisualAnimation on '%s' could not bind: %s"
			% [name, String(_bind_report.get("reason", "unknown"))]
		)
		return
	if not authored_idle_layers.is_empty():
		var authored := CharacterAnimation.adopt_authored_layers(
			self, _player, String(STATE_IDLE), authored_idle_layers
		)
		_bind_report["authored_idle"] = authored
		if not bool(authored.get("ok", false)):
			push_error(
				"CharacterVisualAnimation on '%s' kept the procedural idle: %s"
				% [name, String(authored.get("reason", "unknown"))]
			)
		else:
			print(
				"CharacterVisualAnimation: %s — idle from the model's own clips %s (%d bone(s), %.2fs)"
				% [
					name,
					", ".join(authored_idle_layers),
					(authored["bones"] as Array).size(),
					float(authored["length"]),
				]
			)
	var authored_clips := {}
	for clip_name: String in authored_clip_layers:
		# Shared states keep the character's calibrated posture. The additional source
		# actions are preserved in their authored frame for inspection/playback.
		var profile := motion_profile if CharacterAnimation.CLIPS.has(clip_name) else null
		var adopted := CharacterAnimation.adopt_authored_layers(
			self, _player, clip_name, authored_clip_layers[clip_name], profile, faces_negative_z
		)
		authored_clips[clip_name] = adopted
		if not bool(adopted.get("ok", false)):
			_bound = false
			push_error("CharacterVisualAnimation on '%s': '%s' failed: %s" % [
				name, clip_name, String(adopted.get("reason", "unknown")),
			])
	_bind_report["authored_clips"] = authored_clips
	CharacterAnimation.complete_pose_resets(self, _player)
	if not authored_clips.is_empty():
		# Diagnostics must describe the final native library, not the procedural
		# clips it replaced (which have different durations and no finger tracks).
		var library := _player.get_animation_library(CharacterAnimation.LIBRARY_NAME)
		var clips: Dictionary = _bind_report["clips"]
		for clip_name in library.get_animation_list():
			var animation := library.get_animation(clip_name)
			var info: Dictionary = clips.get(clip_name, {})
			if authored_clips.has(clip_name) and bool(authored_clips[clip_name].get("ok", false)):
				var bones: Array = authored_clips[clip_name]["bones"]
				info["tracks"] = bones.size()
				info["requested"] = bones.size()
				info["authored_layers"] = authored_clips[clip_name]["layers"]
			info["total_tracks"] = animation.get_track_count()
			info["held"] = animation.get_track_count() - int(info.get("tracks", 0))
			info["length"] = animation.length
			info["loops"] = animation.loop_mode != Animation.LOOP_NONE
			clips[clip_name] = info
	for node in find_children("*", "AnimationPlayer", true, false):
		var embedded_source := node as AnimationPlayer
		if embedded_source == null or embedded_source == _player:
			continue
		if not embedded_source.autoplay.is_empty():
			embedded_source.autoplay = ""
		if embedded_source.is_playing():
			embedded_source.stop()
	_player.animation_finished.connect(_on_animation_finished)
	print("CharacterVisualAnimation: %s — %s" % [name, CharacterAnimation.describe(_bind_report)])
	if _body == null:
		_body = _find_body_ancestor()
	_seated = _seated or start_seated
	_show(_resume_clip(), 0.0)
	if not dialogue_speaker_id.is_empty():
		add_to_group("seated_dialogue_speaker")
	visibility_changed.connect(_on_visibility_changed)


func _process(_delta: float) -> void:
	if not _bound:
		return
	_update_locomotion(get_planar_velocity())


# --- Inputs -----------------------------------------------------------------


## Drives this character from `body`'s velocity. Controllers call it so the wiring is
## explicit; a wrapper without a call still finds its nearest `CharacterBody3D` ancestor.
func bind_body(body: CharacterBody3D) -> void:
	_body = body


## For a controller that moves the character without physics: the velocity it is moving
## at, in world space. `report_velocity(Vector3.ZERO)` ends the walk; `clear_reported_velocity()`
## hands the decision back to the body, if there is one.
func report_velocity(velocity: Vector3) -> void:
	_reported_velocity = velocity
	_reporting = true
	if _bound:
		_update_locomotion(get_planar_velocity())


func clear_reported_velocity() -> void:
	_reported_velocity = Vector3.ZERO
	_reporting = false
	if _bound:
		_update_locomotion(get_planar_velocity())


## Compatibility with the first wiring: a walking flag is a reported velocity at the clip's
## own stride speed.
func set_walking(walking: bool) -> void:
	if walking:
		report_velocity(global_basis.z.normalized() * stride_speed)
	else:
		clear_reported_velocity()


## Holds the seated pose until `set_seated(false)`. Ignored while an action is playing; the
## state is remembered and applied when the action ends.
func set_seated(seated: bool) -> void:
	_seated = seated
	if _bound and _action.is_empty():
		_show(_resume_clip(), 0.0 if seated else blend_time)


func is_seated() -> bool:
	return _seated


## Bent over: `crouch_idle` standing still, `crouch_walk` moving, until `set_crouched(false)`.
## The locomotion decision is unchanged; only the clip each state shows is. Hiding the
## hips lower is the controller's job (`PlayerController.set_crouching()`), not this node's.
## A rig without the crouch clips ignores the request.
func set_crouched(crouched: bool) -> void:
	var can := crouched and _bound and _player.has_animation(_library_clip(CROUCH_WALK_CLIP)) \
		and _player.has_animation(_library_clip(CROUCH_IDLE_CLIP))
	if can == _crouched:
		return
	_crouched = can
	if _bound and _action.is_empty() and not _seated:
		_show(_resume_clip(), blend_time)
		_player.speed_scale = playback_for(_state, _planar_speed)


func is_crouched() -> bool:
	return _crouched


func _library_clip(clip_name: String) -> String:
	return "%s/%s" % [String(CharacterAnimation.LIBRARY_NAME), clip_name]


## Visible NPC presentations can carry a staged reaction even on someone else's line.
## Ordinary visuals only need the speaker request. An empty line clears the presentation.
func present_dialogue_line(line: Dictionary, speaking: bool) -> void:
	set_talking(speaking)
	dialogue_line_presented.emit(line, speaking)


## A request from presentation, not an action lock. The current posture decides how
## to answer; a seated performance must not lift the actor off the chair to speak.
func set_talking(talking: bool) -> void:
	if (dialogue_clip.is_empty() and seated_dialogue_clip.is_empty()) or _talking == talking:
		return
	_talking = talking
	if _bound and _action.is_empty():
		_show(_resume_clip(), blend_time)
		_player.speed_scale = 1.0 if _seated else playback_for(_state, _planar_speed)


func _on_visibility_changed() -> void:
	if not is_visible_in_tree():
		set_talking(false)


func is_talking() -> bool:
	return _talking


## Plays a transition clip once. Returns false when this rig cannot play it, so a caller can
## fall back instead of freezing. A positive duration fits the WHOLE profiled clip into that
## many seconds; zero preserves authored timing for existing callers and other characters.
func play_action(clip_name: String, duration: float = 0.0) -> bool:
	if not _bound:
		return false
	if not is_finite(duration) or duration < 0.0:
		push_error("CharacterVisualAnimation: action duration must be finite and non-negative.")
		return false
	if not CharacterAnimation.play(_player, clip_name, 0.0):
		return false
	var animation := _player.get_animation("%s/%s" % [String(CharacterAnimation.LIBRARY_NAME), clip_name])
	_player.speed_scale = animation.length / duration if duration > 0.0 else 1.0
	_action = clip_name
	_current_clip = clip_name
	# An action must "play once and hand back" (character_animation_test pins this).
	# Looping clips never emit `animation_finished`, so a watchdog closes the single
	# cycle for them - the adopted authored layers (`legacy_*`, `pose_preview`, ...)
	# are all LOOP_LINEAR and would otherwise own the body forever.
	_action_watchdog += 1
	if animation.loop_mode != Animation.LOOP_NONE:
		var watchdog := _action_watchdog
		var cycle := animation.length / maxf(_player.speed_scale, 0.001)
		var timer := get_tree().create_timer(cycle)
		timer.timeout.connect(func() -> void:
			if _action == clip_name and not _sampling_action and _action_watchdog == watchdog:
				_on_animation_finished(
					StringName("%s/%s" % [String(CharacterAnimation.LIBRARY_NAME), _action])))
	# Install the first pose now, before a controller reads its progress in physics.
	_player.advance(0.0)
	return true


## A staged beat owns both the body's travel and the limb pose. Scrub them on one
## clock, including still frames held while the player reads or makes a choice.
func sample_action(clip_name: String, progress: float) -> void:
	if not _sampling_action or _action != clip_name:
		if not play_action(clip_name):
			return
		_sampling_action = true
		_player.callback_mode_process = AnimationMixer.ANIMATION_CALLBACK_MODE_PROCESS_MANUAL
	_player.seek(clampf(progress, 0.0, 1.0) * _player.current_animation_length, true, true)


func release_sampled_action() -> void:
	if not _sampling_action:
		return
	_sampling_action = false
	_player.callback_mode_process = AnimationMixer.ANIMATION_CALLBACK_MODE_PROCESS_IDLE
	_on_animation_finished(StringName("%s/%s" % [CharacterAnimation.LIBRARY_NAME, _action]))


func is_playing_action() -> bool:
	return not _action.is_empty()


## The action's own clock, including per-character tempo and requested playback speed.
## A finished action is exactly 1, regardless of which idle/walk clip replaced it.
func get_action_progress() -> float:
	if _action.is_empty():
		return 1.0
	return clampf(_player.current_animation_position / maxf(_player.current_animation_length, 0.001), 0.0, 1.0)


# --- The decision -----------------------------------------------------------


## The planar velocity this character is moving at: the reported one while a controller is
## reporting, otherwise the body's.
func get_planar_velocity() -> Vector3:
	var velocity := Vector3.ZERO
	if _reporting:
		velocity = _reported_velocity
	elif _body != null and is_instance_valid(_body):
		velocity = _body.velocity
	velocity.y = 0.0
	return velocity


## The whole locomotion rule, shared by every character. Public so a test can feed it a
## velocity directly and get the same answer the game would.
func _update_locomotion(planar_velocity: Vector3) -> void:
	_planar_speed = Vector2(planar_velocity.x, planar_velocity.z).length()
	var next := _next_state(_state, _planar_speed)
	if next != _state:
		_state = next
		_transitions += 1
		locomotion_changed.emit(_state)
	# An action or the seated pose owns the clip; the decision above still ran, so the
	# character comes out of either into what its body is doing now.
	if not _action.is_empty() or _seated:
		return
	_show(_resume_clip(), blend_time)
	_player.speed_scale = playback_for(_state, _planar_speed)


func _next_state(state: StringName, speed: float) -> StringName:
	match state:
		STATE_JOG:
			if speed < walk_exit_speed:
				return STATE_IDLE
			if speed < jog_exit_speed:
				return STATE_WALK
		STATE_WALK:
			if speed < walk_exit_speed:
				return STATE_IDLE
			if speed > jog_speed_threshold:
				return STATE_JOG
		_:
			if speed > jog_speed_threshold:
				return STATE_JOG
			if speed > walk_enter_speed:
				return STATE_WALK
	return state


## Playback speed of a locomotion clip for a ground speed: 1 for idle, the stride ratio for
## walk and jog.
func playback_for(state: StringName, speed: float) -> float:
	if _crouched:
		if state == STATE_IDLE:
			return 1.0
		return clampf(speed / maxf(crouch_stride_speed, 0.01), min_walk_playback, max_walk_playback)
	if state == STATE_WALK:
		return walk_playback_for(speed)
	if state == STATE_JOG:
		return clampf(speed / maxf(jog_stride_speed, 0.01), 0.8, 1.4)
	return 1.0


## Playback speed of the walk clip for a ground speed.
func walk_playback_for(speed: float) -> float:
	return clampf(speed / maxf(stride_speed, 0.01), min_walk_playback, max_walk_playback)


## The clip that follows an action or the seated pose: sitting if the character still is,
## otherwise whatever the body is doing.
func _resume_clip() -> String:
	if _seated:
		return seated_dialogue_clip if _talking and not seated_dialogue_clip.is_empty() else SEATED_CLIP
	if _crouched:
		return CROUCH_IDLE_CLIP if _state == STATE_IDLE else CROUCH_WALK_CLIP
	if _talking and _state == STATE_IDLE and not dialogue_clip.is_empty():
		return dialogue_clip
	return String(_state)


func _on_animation_finished(clip_name: StringName) -> void:
	if _action.is_empty():
		return
	if String(clip_name) != "%s/%s" % [String(CharacterAnimation.LIBRARY_NAME), _action]:
		return
	var finished := StringName(_action)
	_action = ""
	_show(_resume_clip(), blend_time)
	_player.speed_scale = 1.0 if _seated else playback_for(_state, _planar_speed)
	action_finished.emit(finished)


func _show(clip_name: String, blend: float) -> void:
	if clip_name == _current_clip:
		return
	if not CharacterAnimation.play(_player, clip_name, blend):
		return
	_current_clip = clip_name
	if _seated or clip_name == String(STATE_IDLE) or clip_name == CROUCH_IDLE_CLIP:
		_player.speed_scale = 1.0


# --- Read-outs --------------------------------------------------------------


## The locomotion decision (`idle`, `walk`, `jog`), whatever clip currently holds the body.
func get_locomotion_state() -> StringName:
	return _state


## The clip actually playing: an action, `sit_idle`, or the locomotion clip.
func get_current_clip() -> String:
	return _current_clip


func get_planar_speed() -> float:
	return _planar_speed


func get_transition_count() -> int:
	return _transitions


func is_bound() -> bool:
	return _bound


func get_bind_report() -> Dictionary:
	return _bind_report


func get_animation_player() -> AnimationPlayer:
	return _player


## The body this character reads its velocity from, or null.
func get_locomotion_body() -> CharacterBody3D:
	return _body


## The first `Skeleton3D` of the model, for tests and diagnostics.
func get_skeleton() -> Skeleton3D:
	var skeletons := CharacterAnimation.skeletons_in(self)
	return skeletons[0] if not skeletons.is_empty() else null


func _find_body_ancestor() -> CharacterBody3D:
	var ancestor := get_parent()
	while ancestor != null:
		var body := ancestor as CharacterBody3D
		if body != null:
			return body
		ancestor = ancestor.get_parent()
	return null
