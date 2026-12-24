extends Node3D
const ClassroomHud := preload("res://scenes/dev/visual_experiments/biology_classroom/biology_classroom_hud.gd")
const ClassroomStaging := preload("res://scenes/dev/visual_experiments/biology_classroom/biology_classroom_staging.gd")
const ClassroomDirector := preload("res://scenes/dev/visual_experiments/biology_classroom/biology_classroom_director.gd")
## 生物课教室美术重构实验 — the biology classroom, redrawn. Open
## `biology_classroom.tscn` and press F6.
##
## The idea (docs/BIOLOGY_CLASSROOM_EXPERIMENT.md has the long form): the room is not a
## place with a mood on top, it is a drawing whose **register** changes with what the
## protagonist is attending to. One material carries the whole interior, and the story
## beats move its few controls:
##
##   1 醒来 wake        the room arrives around one desk: everything else sunk in shade
##                      until he stands up
##   2 生物课 lesson    B is mentioned and B is not here. The lectern's shadow climbs the
##                      front wall as somebody tall and stooped; the set square's shadow
##                      runs across the floor to his desk; the warm room cools to ink;
##                      the lectern is taller than it is. Stronger the nearer you go.
##   3 没有课本 no book the room is ordinary again; the desk holds the outline of a book
##                      that is not there
##   4 铃声与 N bell    the fluorescent hour: colour drains, the tubes come on, N walks in
##                      from the corridor and stands beside the lectern, not behind it
##
## and two moments that are not beats:
##
##   the curtain        behind it is a blank sheet. Drawing it puts the picture itself on
##                      paper: the room becomes a pencil drawing on an answer sheet,
##                      spreading from the window, and a red pencil circles where you
##                      stand. Lean out and the blank gives way: you fall into colour,
##                      into the yard below
##   the door           opens onto an open corridor in daylight. Q comes to the doorway
##                      and no further
##
## The dialogue strip at the bottom shows *where* lines would sit and how the impression
## of B presses on them; it carries stage notes, never lines (the script is not ours).
##
## The camera (round 2) is a set of **fixed shots** (`fixed_camera.gd`), not a follow
## camera: one shot holds while you move inside the space it frames; when you walk into
## another part of the room the camera glides (once, eased) to that part's shot, and when
## you go through a door or down the stairs it cuts behind a short dip to dark. It never
## follows, turns by itself, shakes or zooms. A story moment may take a shot of its own:
## seated at the desk, looking at the lectern, N's entrance at the bell, the fall.
##
## Controls (also on the HUD): WASD walk (relative to the shot on screen; a held key keeps
## its direction across a change of shot until you let go), Shift faster, Space interact,
## 1-4 jump to a beat, 0 start over, M paper on/off, H hide the HUD, P print a
## performance sample.

const Room := preload("res://scenes/dev/visual_experiments/biology_classroom/room.gd")
const Art := preload("res://scenes/dev/visual_experiments/biology_classroom/room_art.gd")
const QPresence := preload("res://scenes/dev/visual_experiments/biology_classroom/q_presence.gd")
const Kit := preload("res://scenes/dev/visual_experiments/collage_kit.gd")
const Classmates := preload("res://scenes/dev/visual_experiments/biology_classroom/classmates.gd")
const N_SCENE := preload("res://scenes/environment/characters/teacher_n.tscn")

const WAKE := 1
const LESSON := 2
const NO_BOOK := 3
const BELL := 4
const BEAT_TITLES := {
	WAKE: "第 1 段 · 醒来",
	LESSON: "第 2 段 · 生物课",
	NO_BOOK: "第 3 段 · 没有课本",
	BELL: "第 4 段 · 铃声与 N",
}

## The shots: name -> [eye, look at, space]. Every shot stands inside the closed room (or
## in the corridor's air, or the yard's), under the ceiling. Their framings were laid out
## so each shot's zone (`shot_for`) lies inside its frame with a margin at 16:9, feet and
## head; `tests/biology_classroom_experiment_test.gd` walks the zones to check it.
const SHOTS := {
	# The whole room from its south-east corner: the board, the projector, the lectern by
	# the window, the curtain, the desks. The default.
	&"classroom": [Vector3(6.6, 2.85, 4.65), Vector3(-3.2, 0.3, -2.4), &"room"],
	# The east aisle and both doors, from by the front window.
	&"east": [Vector3(-6.6, 2.85, -1.0), Vector3(4.6, 0.3, 0.4), &"room"],
	# The back of the room, its board and the rear door, from the front.
	&"rear": [Vector3(2.6, 2.8, -4.6), Vector3(-0.8, 0.0, 3.6), &"room"],
	# The curtain and the opening, Q's desk beside it.
	&"curtain": [Vector3(-1.0, 2.7, 3.8), Vector3(-6.8, 0.8, 1.8), &"room"],
	# The teaching corner: lectern, board, screen, the projector's beam overhead.
	&"lectern": [Vector3(1.6, 2.8, 1.8), Vector3(-4.2, 0.6, -3.0), &"room"],
	# Story shots.
	&"seated": [Vector3(1.0, 2.3, 4.4), Vector3(-1.8, 0.75, 1.4), &"room"],
	&"lectern_close": [Vector3(-3.2, 2.2, -1.05), Vector3(-4.8, 1.3, -2.55), &"room"],
	&"bell": [Vector3(-5.8, 2.8, 4.4), Vector3(3.5, 0.6, -3.0), &"room"],
	# Outside.
	&"corridor": [Vector3(10.0, 3.1, 9.9), Vector3(8.6, 0.0, -2.0), &"corridor"],
	&"corridor_south": [Vector3(9.6, 3.0, 1.0), Vector3(8.4, 0.0, 9.0), &"corridor"],
	&"yard": [Vector3(-19.4, 0.4, 0.0), Vector3(-9.0, -3.0, 0.5), &"yard"],
	&"yard_far": [Vector3(-7.6, -0.2, -4.6), Vector3(-17.0, -3.2, 1.0), &"yard"],
}
## How far inside the frame (in half-frames, 0 = edge) the protagonist must stay for a
## shot to keep holding him.
const FRAME_MARGIN := 0.04
const DIP_OUT := 0.16
const DIP_IN := 0.3
const GLIDE_MAX_TURN := 75.0
const GLIDE_MAX_TRAVEL := 9.0

const INTERACT_RADIUS := 1.5
const PAPER_ON_DISTANCE := 4.5
const PAPER_OFF_DISTANCE := 5.5
const GET_UP_SECONDS := 1.3
const SLUMP_DEGREES := 12.0
const LEAN_SECONDS := 0.75
const LEAN_DEGREES := 38.0
const DROP_SECONDS := 0.45
const DROP_DEGREES := 85.0
const DROP_DEPTH := 2.4
const N_WALK_SPEED := 1.3
const N_SPOT := Vector3(0.6, Room.PLATFORM_HEIGHT, -3.2)
const N_ROUTE: Array[Vector3] = [
	Vector3(9.8, 0.0, -6.6), Vector3(9.8, 0.0, -4.4), Vector3(8.0, 0.0, -3.55),
	Vector3(6.4, 0.0, -3.55), Vector3(4.4, 0.0, -1.5), Vector3(0.6, 0.0, -1.5), N_SPOT,
]
const CORRIDOR_ARRIVAL := Vector3(8.0, 0.0, -4.85)
const YARD_DOOR_FEET := Vector3(-8.0, Room.YARD_Y, Room.YARD_DOOR_Z)

## The current beat (1-4).
var beat: int = WAKE
## True while the protagonist sits at his desk.
var seated: bool = false
## True while a scripted moment holds the controls (getting up, the fall, a fade).
var locked: bool = false
var curtain_open: bool = false
var searched: bool = false
var door_open: bool = false
var falls: int = 0
## Smoothed registers (0-1), applied to the room every frame.
var b_weight: float = 0.0
var dull: float = 0.0
var focus: float = 0.0
var outside: float = 0.0
var lamp_level: float = 0.0

var _curtain_amount: float = 0.0
var _door_amount: float = 0.0
var _book_amount: float = 0.0
var _ring_amount: float = 0.0
var _ring_drawing: bool = false
var _forced_b: float = -1.0
var _bell_timer: float = -1.0
var _flicker: float = 0.0
var _observing: bool = false
## The shot a story moment asked for (empty = the zones decide).
var _story_shot: StringName = &""
var _dipping: bool = false
## True while an authored camera (`look_from`) holds; moving hands it back to the shots.
var _authored: bool = false
var _say_timer: float = 0.0
var _n: Node3D = null
var _n_route: Array[Vector3] = []
var _n_delay: float = 0.0
var _n_standing: bool = false
var _hud_shown: bool = true

@onready var room: Node3D = $Room
@onready var visitor: CharacterBody3D = $Visitor
@onready var camera: Camera3D = $ShotCamera
@onready var paper: Node = $PaperSwitch
@onready var sun: DirectionalLight3D = $Sun
@onready var world_environment: WorldEnvironment = $WorldEnvironment

var q: Node3D = null
var _hud: CanvasLayer = null
var _hud_text: Label = null
var _prompt: Label = null
var _dialogue: Control = null
var _speaker: Label = null
var _line: Label = null
var _intrusion: Polygon2D = null
var _fade: ColorRect = null


func _ready() -> void:
	_build_environment()
	q = QPresence.new()
	q.name = "QPresence"
	add_child(q)
	paper.call("bind", camera)
	paper.call("set_origin", Room.opening_centre())
	_build_hud()
	reset_experiment()


# --- Public: the captures and the test drive the scene through these ----------------------


func reset_experiment() -> void:
	ClassroomDirector.reset_experiment(self)


func set_beat(value: int, instant: bool = false) -> void:
	var previous := beat
	beat = clampi(value, WAKE, BELL)
	if beat == BELL and previous != BELL:
		_start_bell(instant)
	elif beat != BELL and previous == BELL:
		_remove_n()
		room.call("set_clock", 10, 52)
		q.call("go", QPresence.Place.HOME)
	if beat < NO_BOOK:
		searched = false
	_sync_projector()
	if instant:
		snap_registers()


## The projector runs through the lesson (beats 2 and 3), whoever is teaching it; on
## standby before, and after the bell (N has not prepared anything).
func _sync_projector() -> void:
	room.call("set_projector", beat == LESSON or beat == NO_BOOK)


## Places the protagonist (standing) and cuts to the shot of where he is, or to `shot`.
func observe(feet: Vector3, target: Vector3, shot: StringName = &"") -> void:
	if seated:
		_stand_up(true)
	_observing = false
	_authored = false
	_story_shot = shot
	visitor.call("place", feet, target)
	_direct(true)


## An authored camera at `eye` looking at `target` (captures); the character stays where
## it is. The next change of zone hands the camera back to the shots.
func look_from(eye: Vector3, target: Vector3) -> void:
	_authored = true
	camera.call("frame", &"authored", eye, target, true)
	visitor.set("view_yaw", float(camera.call("view_yaw")))


func set_hud_visible(shown: bool) -> void:
	_hud_shown = shown
	if _hud != null:
		_hud.visible = shown


## Overrides the impression of B (captures); a negative value hands it back to the beats.
func force_b(value: float) -> void:
	_forced_b = value


## Draws the curtain. `instant` skips the cloth's movement and the paper's spread.
func open_curtain(instant: bool = false) -> void:
	if curtain_open:
		return
	curtain_open = true
	q.call("go", QPresence.Place.WINDOW)
	if instant:
		_curtain_amount = 1.0
		room.call("set_curtain_open", 1.0)
		if _near_opening(PAPER_ON_DISTANCE):
			paper.call("set_paper", true, true)
			_place_ring()
			_ring_amount = 1.0
			_ring_drawing = false
			Room.set_mark_amount(room.get("ring_mark") as MeshInstance3D, 1.0)


func open_door(open: bool = true) -> void:
	door_open = open


## Shows the current beat's stage note in the dialogue strip without moving the story on.
func show_note_for_beat() -> void:
	match beat:
		WAKE:
			_say("Q", "［占位］Q 逗他。他还想不起 Q 是谁。")
		LESSON:
			_say("Q", "［占位］Q 提起上学期的白卷和零分，说 B 可能会打手心。")
		NO_BOOK:
			_say("Q", "［占位］他没有课本。Q 说可以去旁边的班要一本，或者在座位上再找找。")
		_:
			_say("N", "［占位］N 没有准备，说这节课自由活动。")


func search_desk() -> void:
	searched = true
	_say("书桌", "［占位］书桌里、书包里，都没有生物课本。只有它该在的地方。")
	if beat == NO_BOOK and _bell_timer < 0.0:
		_bell_timer = 2.8


## Snaps every smoothed register to its target (captures, tests, resets).
func snap_registers() -> void:
	b_weight = _b_target()
	dull = _dull_target()
	focus = _focus_target() if seated else 0.0
	outside = _outside_target()
	lamp_level = 1.0 if beat == BELL else 0.0
	_curtain_amount = 1.0 if curtain_open else 0.0
	_door_amount = 1.0 if door_open else 0.0
	room.call("set_curtain_open", _curtain_amount)
	room.call("set_door_open", _door_amount)
	_apply_registers()


func shot_for(point: Vector3) -> StringName:
	return ClassroomDirector.shot_for(self, point)


func _zone_shot(point: Vector3) -> StringName:
	return ClassroomDirector._zone_shot(self, point)


func _holds(shot: StringName, point: Vector3) -> bool:
	return ClassroomDirector._holds(self, shot, point)


func _space_at(point: Vector3) -> StringName:
	return ClassroomDirector._space_at(self, point)


func frame_margin(shot: StringName, feet: Vector3) -> float:
	return ClassroomDirector.frame_margin(self, shot, feet)


func current_shot() -> StringName:
	return camera.get("shot")


func current_zone() -> StringName:
	var feet := visitor.global_position
	if Room.is_in_yard(feet):
		return &"yard"
	if Room.is_in_corridor(feet):
		return &"corridor"
	if feet.x <= -4.4 and feet.z >= 0.2:
		return &"curtain"
	if feet.x <= -2.2 and feet.z <= -0.9:
		return &"lectern"
	return &"classroom"


func n_actor() -> Node3D:
	return _n


func is_n_standing() -> bool:
	return _n_standing


func sample_performance(frames: int = 30) -> Dictionary:
	return await ClassroomDirector.sample_performance(self, frames)


# --- Input ---------------------------------------------------------------------------------


func _unhandled_input(event: InputEvent) -> void:
	var key := event as InputEventKey
	if key == null or not key.pressed or key.echo:
		return
	match key.keycode:
		KEY_SPACE, KEY_ENTER:
			if not locked:
				_interact()
		KEY_1:
			set_beat(WAKE)
		KEY_2:
			set_beat(LESSON)
		KEY_3:
			set_beat(NO_BOOK)
		KEY_4:
			set_beat(BELL)
		KEY_0:
			reset_experiment()
		KEY_M:
			paper.call("set_paper", not bool(paper.call("is_on")))
		KEY_H:
			set_hud_visible(not _hud_shown)
		KEY_P:
			var sample: Dictionary = await sample_performance(30)
			print("BIOLOGY_CLASSROOM_PERF %s" % JSON.stringify(sample))


func _moving_keys_held() -> bool:
	for keycode in [KEY_W, KEY_A, KEY_S, KEY_D, KEY_UP, KEY_DOWN, KEY_LEFT, KEY_RIGHT]:
		if Input.is_key_pressed(keycode):
			return true
	return false


# --- Frame ---------------------------------------------------------------------------------


func _physics_process(_delta: float) -> void:
	if seated and not locked and _moving_keys_held():
		_stand_up(false)
	if _observing and _moving_keys_held():
		_observing = false
		_story_shot = &""
	if _authored and _moving_keys_held():
		_authored = false
	var feet := visitor.global_position
	q.set("look_target", feet)
	q.set("has_look_target", true)
	# Q's place follows what the protagonist does, never where he is: he comes to the
	# door when you go out of it, goes back when you come in.
	var in_corridor := Room.is_in_corridor(feet)
	if beat != BELL:
		if in_corridor:
			q.call("go", QPresence.Place.THRESHOLD)
		elif Room.is_inside_room(feet) and int(q.get("place")) == QPresence.Place.THRESHOLD:
			q.call("go", QPresence.Place.HOME)
	if curtain_open and not locked:
		if bool(paper.call("is_on")):
			if not _near_opening(PAPER_OFF_DISTANCE):
				paper.call("set_paper", false)
		elif _near_opening(PAPER_ON_DISTANCE):
			paper.call("set_paper", true)
	if not locked and not _dipping and not _authored:
		_direct(false)


func _process(delta: float) -> void:
	_curtain_amount = move_toward(_curtain_amount, 1.0 if curtain_open else 0.0, delta / 1.2)
	room.call("set_curtain_open", _curtain_amount)
	_door_amount = move_toward(_door_amount, 1.0 if door_open else 0.0, delta / 0.6)
	room.call("set_door_open", _door_amount)
	if curtain_open and _curtain_amount >= 1.0 and bool(paper.call("is_on")) \
			and float(paper.call("get_reveal")) >= 0.98 and not _ring_drawing and _ring_amount <= 0.0:
		_place_ring()
		_ring_drawing = true
	if _ring_drawing:
		_ring_amount = move_toward(_ring_amount, 1.0, delta / 1.4)
		Room.set_mark_amount(room.get("ring_mark") as MeshInstance3D, _ring_amount)
		if _ring_amount >= 1.0:
			_ring_drawing = false
	_book_amount = move_toward(_book_amount, 1.0 if searched else 0.0, delta / 1.0)
	Room.set_mark_amount(room.get("book_mark") as MeshInstance3D, _book_amount)
	if _bell_timer >= 0.0:
		_bell_timer -= delta
		if _bell_timer < 0.0:
			set_beat(BELL)
	_update_n(delta)
	var rate_b := 0.7 * delta
	b_weight = move_toward(b_weight, _b_target(), rate_b)
	dull = move_toward(dull, _dull_target(), 0.8 * delta)
	focus = move_toward(focus, _focus_target(), 0.35 * delta)
	outside = move_toward(outside, _outside_target(), 1.2 * delta)
	_update_lamps(delta)
	_apply_registers()
	_update_hud(delta)


# --- Registers -----------------------------------------------------------------------------


func _lectern_nearness() -> float:
	return ClassroomDirector._lectern_nearness(self)


func _b_target() -> float:
	return ClassroomDirector._b_target(self)


func _dull_target() -> float:
	return ClassroomDirector._dull_target(self)


func _focus_target() -> float:
	return ClassroomDirector._focus_target(self)


func _outside_target() -> float:
	return ClassroomDirector._outside_target(self)


func _apply_registers() -> void:
	ClassroomDirector._apply_registers(self)


func _update_lamps(delta: float) -> void:
	ClassroomDirector._update_lamps(self, delta)


func _direct(instant: bool) -> void:
	ClassroomDirector._direct(self, instant)


func _glides_to(shot: StringName) -> bool:
	return ClassroomDirector._glides_to(self, shot)


func _dip_cut(shot: StringName) -> void:
	await ClassroomDirector._dip_cut(self, shot)


# --- Interactions --------------------------------------------------------------------------


func current_interaction() -> Array:
	return ClassroomStaging.current_interaction(self)


func _interact() -> void:
	ClassroomStaging._interact(self)


func _talk_to_q() -> void:
	ClassroomStaging._talk_to_q(self)


func _observe_lectern() -> void:
	ClassroomStaging._observe_lectern(self)


func _near_opening(distance: float) -> bool:
	return ClassroomStaging._near_opening(self, distance)


func _flat_distance(a: Vector3, b: Vector3) -> float:
	return ClassroomStaging._flat_distance(self, a, b)


func _place_ring() -> void:
	ClassroomStaging._place_ring(self)


# --- Seated, standing ----------------------------------------------------------------------


func _sit_down(instant: bool) -> void:
	ClassroomStaging._sit_down(self, instant)


func _stand_up(instant: bool) -> void:
	await ClassroomStaging._stand_up(self, instant)


# --- The fall, and the ways back -----------------------------------------------------------


func _fall() -> void:
	await ClassroomStaging._fall(self)


func _travel(feet: Vector3, target: Vector3) -> void:
	await ClassroomStaging._travel(self, feet, target)


func _fade_to(alpha: float, seconds: float) -> void:
	await ClassroomStaging._fade_to(self, alpha, seconds)


# --- The bell and N ------------------------------------------------------------------------


func _start_bell(instant: bool) -> void:
	ClassroomStaging._start_bell(self, instant)


func _set_clock_minutes(minutes: float) -> void:
	ClassroomStaging._set_clock_minutes(self, minutes)


func _remove_n() -> void:
	ClassroomStaging._remove_n(self)


func _update_n(delta: float) -> void:
	ClassroomStaging._update_n(self, delta)


func _face_n(direction: Vector3, weight: float) -> void:
	ClassroomStaging._face_n(self, direction, weight)


# --- Environment and HUD -------------------------------------------------------------------


func _build_environment() -> void:
	ClassroomHud._build_environment(self)


func _build_hud() -> void:
	ClassroomHud._build_hud(self)


func _anchor_bottom_centre(control: Control, size: Vector2, from_bottom: float) -> void:
	ClassroomHud._anchor_bottom_centre(self, control, size, from_bottom)


func _say(speaker: String, text: String) -> void:
	ClassroomHud._say(self, speaker, text)


func _update_hud(delta: float) -> void:
	ClassroomHud._update_hud(self, delta)


func _q_state_text() -> String:
	return ClassroomHud._q_state_text(self)
