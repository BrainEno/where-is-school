extends Node3D
const ShellBuilder := preload("res://scenes/dev/visual_experiments/biology_classroom/room_shell_builder.gd")
const PropsBuilder := preload("res://scenes/dev/visual_experiments/biology_classroom/room_props_builder.gd")
## Builds the biology classroom of the experiment, and the outside it opens onto.
##
## The plan keeps the game's classroom where it matters (docs/MAP_PLAN.md, the production
## room): 14 x 10 m, the board on the north wall, the windows on the west, the doors on
## the east, twelve two-seat desks in four columns, the protagonist's desk second column
## second row, Q's beside it across the aisle. What changes is the teacher's corner:
##
## * the low teacher's desk is gone. A raised platform runs along the front wall, and at
##   its window end, where the low desk used to stand, a **tall standing lectern** carries
##   B's things: the taped wooden set square, the register and its red pencil, a box of
##   chalk, a pointer leaning on its side;
## * the back window is the curtained opening; behind the curtain is not the yard but a
##   blank sheet (see biology_classroom.gd for what drawing it does);
## * the front door opens, into a real outside: an open corridor along the building's
##   east face, a stair head at its north end down to the yard, the next class's door at
##   its south end. The yard lies below the west windows, where the fall lands.
##
## How it is drawn (the visual language of the experiment):
##
## * **Colour fields, not materials.** Walls, desks and things are flat fields of vertex
##   colour lit by a two-step terminator (`room_tone.gdshader`); shade is the room's
##   ambient colour.
## * **Except the concrete.** The floor, the platform and the lectern are poured concrete
##   (`concrete.gdshader`): blotched, grained, stony, and wrong for a school: the floor was
##   poured against an answer sheet (its ruled grooves and red margin run under the
##   desks), the lectern still carries the boards it was cast in.
## * **The room is closed** (round 2): four full walls and a ceiling, the doors cut
##   through the east wall. The fixed cameras (`fixed_camera.gd`) stand inside it. The
##   one place it is not closed is the curtained opening: light leaks round it.
## * **The class is cut paper** (`classmates.gd`): layered, folded, different papers, no
##   card behind them.
## * **The projector** hangs over the front aisle, a collage machine wired to the lectern.
## * **Furniture is outlined** (`ink_hull.gdshader`), the room's shell is not; its corners
##   and frames are drawn in pen.
## * **The real light is the sun through the west wall**: the wall's shadow covers the
##   window side of the room, the front window lays a bright patch across the lectern.
##   The painted marks (`ink_mark.gdshader`) are the light and shadow that are not real.
##
## Everything here is decoration plus a closed list of box colliders; no navigation mesh.

const Kit := preload("res://scenes/dev/visual_experiments/collage_kit.gd")
const Art := preload("res://scenes/dev/visual_experiments/biology_classroom/room_art.gd")
const Classmates := preload("res://scenes/dev/visual_experiments/biology_classroom/classmates.gd")
const TONE_SHADER := preload(
	"res://scenes/dev/visual_experiments/biology_classroom/shaders/room_tone.gdshader"
)
const HULL_SHADER := preload(
	"res://scenes/dev/visual_experiments/biology_classroom/shaders/ink_hull.gdshader"
)
const CONCRETE_SHADER := preload(
	"res://scenes/dev/visual_experiments/biology_classroom/shaders/concrete.gdshader"
)
const MARK_SHADER := preload(
	"res://scenes/dev/visual_experiments/biology_classroom/shaders/ink_mark.gdshader"
)

# --- Plan (metres; Y up, the room's floor at 0, the yard at YARD_Y) -----------------------

const ROOM_MIN := Vector2(-7.0, -5.0)
const ROOM_MAX := Vector2(7.0, 5.0)
const WALL := 0.2
const WALL_HEIGHT := 3.2
const DADO := 1.1
const YARD_Y := -3.4
## The desks: x per column, z per row (the desk's centre; its chair is 0.58 behind it).
const DESK_COLUMNS: Array[float] = [-4.8, -1.6, 1.6, 4.8]
const DESK_ROWS: Array[float] = [-0.4, 1.6, 3.6]
const CHAIR_BACK := 0.58
const PLAYER_DESK := Vector3(-1.6, 0.0, 1.6)
const Q_DESK := Vector3(-4.8, 0.0, 1.6)
## Where a seated pupil's feet are (production: desk + 0.65).
const SEAT_OFFSET := 0.65
## The platform along the front wall and the tall lectern at its window end.
const PLATFORM_MIN := Vector2(-7.0, -5.0)
const PLATFORM_MAX := Vector2(3.6, -2.1)
const PLATFORM_HEIGHT := 0.15
const RAMP := 0.3
const LECTERN := Vector3(-4.7, PLATFORM_HEIGHT, -2.55)
const LECTERN_SIZE := Vector3(1.0, 1.1, 0.6)
const LECTERN_TOP := 0.05
## Openings in the west wall: z range and sill/head heights.
const FRONT_WINDOW := Rect2(-3.15, 1.1, 1.5, 1.3)
const BACK_OPENING := Rect2(0.95, 0.5, 2.5, 2.4)
## Doors in the east wall: the z of the hinge side and the width.
const FRONT_DOOR_Z := -3.55
const REAR_DOOR_Z := 3.55
const DOOR_WIDTH := 1.0
const DOOR_HEIGHT := 2.1
## Outside: the corridor along the east face and the yard below the west face.
const CORRIDOR_MIN := Vector2(7.2, -7.2)
const CORRIDOR_MAX := Vector2(10.4, 10.2)
const STAIR_MIN := Vector2(7.2, -7.2)
const STAIR_MAX := Vector2(9.2, -5.6)
const NEIGHBOUR_DOOR_Z := 7.6
const YARD_MIN := Vector2(-20.0, -5.2)
const YARD_MAX := Vector2(-7.2, 5.2)
const YARD_DOOR_Z := -3.5
const LANDING := Vector3(-9.2, YARD_Y, 2.2)

# --- Palette -------------------------------------------------------------------------------
# Cool chalky walls over an ink-teal dado, an ochre floor, bone desks, the teacher's corner
# in rose (docs/ART_BIBLE.md: the teacher's area), the curtain in ultramarine. The exit
# door is amber, the one cue colour on the shell. Broad planes stay low in chroma.

const C_WALL := Color(0.6, 0.63, 0.7)
const C_WALL_NORTH := Color(0.66, 0.66, 0.68)
const C_DADO := Color(0.2, 0.28, 0.32)
const C_FLOOR_LINE := Color(0.52, 0.43, 0.33)
const C_DESK_TOP := Color(0.86, 0.8, 0.67)
const C_DESK_BODY := Color(0.7, 0.62, 0.5)
const C_IRON := Color(0.2, 0.19, 0.23)
const C_CHAIR := Color(0.58, 0.36, 0.3)
const C_BONE := Color(0.88, 0.83, 0.7)
const C_BOARD := Color(0.13, 0.16, 0.2)
const C_CURTAIN := Color(0.17, 0.21, 0.42)
const C_DOOR := Color(0.78, 0.58, 0.3)
const C_REAR_DOOR := Color(0.78, 0.76, 0.68)
const C_INK := Color(0.16, 0.14, 0.2)
const C_FACADE := Color(0.82, 0.78, 0.7)
const C_FACADE_DARK := Color(0.3, 0.32, 0.38)
const C_CORRIDOR := Color(0.66, 0.64, 0.6)
const C_YARD := Color(0.74, 0.7, 0.6)
const C_BRICK := Color(0.62, 0.44, 0.36)
const C_WOOD := Color(0.66, 0.46, 0.28)
const C_CEILING := Color(0.7, 0.7, 0.74)
const C_ENAMEL := Color(0.86, 0.82, 0.66)
const C_LIGHT_LEAK := Color(1.0, 0.98, 0.9)
## The projector hangs here (the lens's centre), over the front aisle, aimed at the screen.
const PROJECTOR := Vector3(-0.4, 2.62, -1.5)
## The pull-down screen's case, over the middle of the board.
const SCREEN_CENTRE_X := -0.4
const SCREEN_WIDTH := 3.0
## The screen is pulled down only this far: below it the slide falls on the board.
const SCREEN_BOTTOM := 1.85
## The projected image on the front wall: x and y (low corner), width and height.
const PROJECTION := Rect2(-1.55, 1.08, 2.3, 1.45)


## The interior's one material: its uniforms are the room's registers.
var room_material: ShaderMaterial = null
## Poured concrete: the floor, the platform laid on it, the lectern cast from it.
var floor_material: ShaderMaterial = null
## The east and south walls' own copy of the room's material (less sun; see _make_materials).
var near_wall_material: ShaderMaterial = null
var platform_material: ShaderMaterial = null
var lectern_material: ShaderMaterial = null
## Every interior material the registers drive (chill, dull, focus).
var register_materials: Array[ShaderMaterial] = []
var projector: Node3D = null
var projector_body: MeshInstance3D = null
var projector_on: bool = false
var projection_screen: Node3D = null
var projector_beam: MeshInstance3D = null
var projected_image: MeshInstance3D = null
var projection_material: StandardMaterial3D = null
var pilot_light: MeshInstance3D = null
var pilot_material: StandardMaterial3D = null
## Light from the blank behind the curtain, round its edges and on the floor.
var light_spill: MeshInstance3D = null
var leak_material: StandardMaterial3D = null
## The outside's material: the same shader, never chilled.
var outside_material: ShaderMaterial = null
var hull_material: ShaderMaterial = null
var fine_hull_material: ShaderMaterial = null
var ink_material: StandardMaterial3D = null

var lectern: Node3D = null
var lectern_body: Node3D = null
var lectern_top: Node3D = null
var set_square: MeshInstance3D = null
var curtain: Node3D = null
var blank_sheet: MeshInstance3D = null
var door_pivot: Node3D = null
var door_blocker: CollisionShape3D = null
var b_shadow: MeshInstance3D = null
var square_shadow: MeshInstance3D = null
var chalk_overlay: MeshInstance3D = null
var ring_mark: MeshInstance3D = null
var book_mark: MeshInstance3D = null
var clock_minute: Node3D = null
var clock_hour: Node3D = null
var lamps: Array[MeshInstance3D] = []
var lamp_material: StandardMaterial3D = null
var classmates: Array[MeshInstance3D] = []
var marks: Array[MeshInstance3D] = []
var solids: Array[StaticBody3D] = []

var _solids_root: Node3D = null


func _ready() -> void:
	_make_materials()
	_solids_root = Node3D.new()
	_solids_root.name = "Solids"
	add_child(_solids_root)
	_build_shell()
	_build_outside()
	_build_furniture()
	_build_ink()
	_build_lectern()
	_build_front_wall()
	_build_curtain()
	_build_doors()
	_build_lamps()
	_build_classmates()
	_build_back_wall()
	_build_projector()
	_build_marks()


# --- Queries used by the experiment, the test and the captures ---------------------------


static func seat_feet(desk: Vector3) -> Vector3:
	return Vector3(desk.x, 0.0, desk.z + SEAT_OFFSET)


static func opening_centre() -> Vector3:
	return Vector3(ROOM_MIN.x - WALL * 0.5, BACK_OPENING.position.y + BACK_OPENING.size.y * 0.5,
		BACK_OPENING.position.x + BACK_OPENING.size.x * 0.5)


static func door_centre() -> Vector3:
	return Vector3(ROOM_MAX.x + WALL * 0.5, 0.0, FRONT_DOOR_Z)


static func is_inside_room(point: Vector3) -> bool:
	return (point.y > -1.0 and point.x > ROOM_MIN.x and point.x < ROOM_MAX.x
		and point.z > ROOM_MIN.y and point.z < ROOM_MAX.y)


static func is_in_corridor(point: Vector3) -> bool:
	return point.y > -1.0 and point.x >= ROOM_MAX.x + WALL * 0.5


static func is_in_yard(point: Vector3) -> bool:
	return point.y < YARD_Y + 2.0


func lectern_top_height() -> float:
	return lectern_top.global_position.y + LECTERN_TOP


# --- Materials -----------------------------------------------------------------------------


func _make_materials() -> void:
	room_material = ShaderMaterial.new()
	room_material.shader = TONE_SHADER
	room_material.set_shader_parameter("focus_point", seat_feet(PLAYER_DESK))
	outside_material = ShaderMaterial.new()
	outside_material.shader = TONE_SHADER
	outside_material.set_shader_parameter("streak_strength", 0.035)
	hull_material = ShaderMaterial.new()
	hull_material.shader = HULL_SHADER
	hull_material.set_shader_parameter("ink", C_INK)
	hull_material.set_shader_parameter("width", 0.012)
	fine_hull_material = ShaderMaterial.new()
	fine_hull_material.shader = HULL_SHADER
	fine_hull_material.set_shader_parameter("ink", C_INK)
	fine_hull_material.set_shader_parameter("width", 0.005)
	ink_material = StandardMaterial3D.new()
	ink_material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	ink_material.vertex_color_use_as_albedo = true
	ink_material.albedo_color = Color.WHITE
	# A pen line close to the lens would be a bar across the picture (a fixed shot stands
	# against a wall, beside the corner lines): it dissolves within a few metres of the camera.
	ink_material.distance_fade_mode = BaseMaterial3D.DISTANCE_FADE_PIXEL_DITHER
	ink_material.distance_fade_min_distance = 2.2
	ink_material.distance_fade_max_distance = 4.6
	floor_material = _concrete(Color(0.55, 0.54, 0.52), 1.0, 0.0, 2.3)
	platform_material = _concrete(Color(0.44, 0.42, 0.42), 0.0, 0.0, 0.0)
	platform_material.set_shader_parameter("warm_color", Color(0.56, 0.42, 0.4))
	platform_material.set_shader_parameter("aggregate_density", 0.42)
	lectern_material = _concrete(Color(0.6, 0.58, 0.55), 0.0, 1.0, 0.0)
	lectern_material.set_shader_parameter("cool_color", Color(0.46, 0.5, 0.56))
	lectern_material.set_shader_parameter("aggregate_density", 0.18)
	# The east and south walls: the same colour fields, in the shade they would be in. The
	# afternoon that falls into the room through the (shadowless) ceiling does not reach
	# them: lit, their plaster went as pale as the sky, and from the window side the closed
	# room read as open above the dado. (Their outer faces look away from the sun anyway.)
	near_wall_material = room_material.duplicate() as ShaderMaterial
	near_wall_material.set_shader_parameter("light_gain", 0.06)
	register_materials = [room_material, floor_material, platform_material, lectern_material, near_wall_material]
	lamp_material = StandardMaterial3D.new()
	lamp_material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	lamp_material.albedo_color = Color(0.46, 0.48, 0.47)


func _concrete(base: Color, ruled: float, boards: float, joints: float) -> ShaderMaterial:
	var material := ShaderMaterial.new()
	material.shader = CONCRETE_SHADER
	material.set_shader_parameter("base_color", base)
	material.set_shader_parameter("ruled_lines", ruled)
	material.set_shader_parameter("formwork", boards)
	material.set_shader_parameter("joint_spacing", joints)
	material.set_shader_parameter("margin_x", ROOM_MIN.x + 0.8)
	material.set_shader_parameter("focus_point", seat_feet(PLAYER_DESK))
	return material


# --- Helpers -------------------------------------------------------------------------------


func _box(tool: SurfaceTool, low: Vector3, high: Vector3, colour: Color) -> void:
	Kit.field_box(tool, (low + high) * 0.5, high - low, colour)


func _solid(node_name: String, low: Vector3, high: Vector3) -> StaticBody3D:
	var body := Kit.solid(_solids_root, node_name, high - low, (low + high) * 0.5)
	solids.append(body)
	return body


func _commit(node_name: String, tool: SurfaceTool, material: Material) -> MeshInstance3D:
	var instance := Kit.commit_field(self, node_name, tool, material, false)
	return instance


## A pen line: a thin box from `a` to `b`, broken into three slightly misaligned lengths
## the way a hand draws a long line.
func _ink_line(
	tool: SurfaceTool, a: Vector3, b: Vector3, width: float, rng: RandomNumberGenerator
) -> void:
	var pieces := 3
	for piece in pieces:
		var p0 := a.lerp(b, float(piece) / pieces)
		var p1 := a.lerp(b, float(piece + 1) / pieces + 0.01)
		var wobble := Vector3(rng.randf_range(-1, 1), rng.randf_range(-1, 1), rng.randf_range(-1, 1)) * width * 0.4
		var centre := (p0 + p1) * 0.5 + wobble
		var span := (p1 - p0).abs()
		var size := Vector3(maxf(span.x, width), maxf(span.y, width), maxf(span.z, width))
		Kit.field_box(tool, centre, size, C_INK)


func _mark(
	node_name: String, texture: Texture2D, size: Vector2, xform: Transform3D, tint: Color,
	mode: int, opacity: float, amount: float
) -> MeshInstance3D:
	var material := ShaderMaterial.new()
	material.shader = MARK_SHADER
	material.set_shader_parameter("mark", texture)
	material.set_shader_parameter("tint", tint)
	material.set_shader_parameter("mode", mode)
	material.set_shader_parameter("opacity", opacity)
	material.set_shader_parameter("amount", amount)
	material.set_shader_parameter("seed", float(marks.size()) * 3.7)
	var instance := Kit.sheet(self, node_name, size, xform, material)
	marks.append(instance)
	return instance


# --- The shell -----------------------------------------------------------------------------


func _build_shell() -> void:
	ShellBuilder._build_shell(self)


func _ramp(node_name: String, foot: Vector3, length: float, axis: Vector3, sense: float) -> void:
	ShellBuilder._ramp(self, node_name, foot, length, axis, sense)


# --- Outside -------------------------------------------------------------------------------


func _build_outside() -> void:
	ShellBuilder._build_outside(self)


# --- Furniture -----------------------------------------------------------------------------


func _build_furniture() -> void:
	ShellBuilder._build_furniture(self)


func _desk(tool: SurfaceTool, desk: Vector3) -> void:
	ShellBuilder._desk(self, tool, desk)


func _chair(tool: SurfaceTool, chair: Vector3) -> void:
	ShellBuilder._chair(self, tool, chair)


# --- Pen lines: corners, frames, the platform's lip ----------------------------------------


func _build_ink() -> void:
	ShellBuilder._build_ink(self)


func _window_view_texture() -> ImageTexture:
	return ShellBuilder._window_view_texture(self)


# --- The lectern ---------------------------------------------------------------------------


func _build_lectern() -> void:
	PropsBuilder._build_lectern(self)


func _build_set_square() -> MeshInstance3D:
	return PropsBuilder._build_set_square(self)


func _commit_into(parent: Node3D, node_name: String, tool: SurfaceTool, material: Material) -> MeshInstance3D:
	return Kit.commit_field(parent, node_name, tool, material, false)


## Grows the lectern in memory: 0 = as built, 1 = as tall as it was. Collision is the
## built size either way; only the picture changes.
func set_lectern_stretch(amount: float) -> void:
	var stretch := 1.0 + 0.3 * clampf(amount, 0.0, 1.0)
	lectern_body.scale = Vector3(1.0, stretch, 1.0)
	lectern_top.position.y = LECTERN_SIZE.y * stretch


# --- The front wall: board, charts, clock ------------------------------------------------


func _build_front_wall() -> void:
	PropsBuilder._build_front_wall(self)


func _clock_hand(node_name: String, centre: Vector3, length: float, width: float) -> Node3D:
	return PropsBuilder._clock_hand(self, node_name, centre, length, width)


func set_clock(hours: int, minutes: int) -> void:
	var minute_angle := TAU * float(minutes) / 60.0
	var hour_angle := TAU * (float(hours % 12) + float(minutes) / 60.0) / 12.0
	clock_minute.rotation.z = -minute_angle
	clock_hour.rotation.z = -hour_angle


# --- The curtain and what is behind it -----------------------------------------------------


func _build_curtain() -> void:
	PropsBuilder._build_curtain(self)


func _build_curtain_light() -> void:
	PropsBuilder._build_curtain_light(self)


## 0 = closed across the opening, 1 = drawn to its south end.
func set_curtain_open(amount: float) -> void:
	var open := clampf(amount, 0.0, 1.0)
	curtain.scale = Vector3(1.0, 1.0, lerpf(1.0, 0.14, open))
	if leak_material != null:
		leak_material.albedo_color = Color.WHITE * lerpf(0.55, 1.6, open)


# --- Doors ---------------------------------------------------------------------------------


func _build_doors() -> void:
	PropsBuilder._build_doors(self)


## 0 = shut, 1 = open outward into the corridor. The doorway is passable past half-way.
func set_door_open(amount: float) -> void:
	var open := clampf(amount, 0.0, 1.0)
	door_pivot.rotation.y = -deg_to_rad(100.0) * open
	door_blocker.set_deferred("disabled", open > 0.5)


# --- The fluorescent tubes -----------------------------------------------------------------


func _build_lamps() -> void:
	PropsBuilder._build_lamps(self)


## The tubes are not there until the bell: they catch into being with their own flicker.
func set_lamps(level: float) -> void:
	for tube: MeshInstance3D in lamps:
		tube.visible = level > 0.0
	lamp_material.albedo_color = Color(0.46, 0.48, 0.47).lerp(Color(1.0, 1.0, 0.94), clampf(level, 0.0, 1.0))


# --- The class -----------------------------------------------------------------------------


func _build_classmates() -> void:
	PropsBuilder._build_classmates(self)


func _build_back_wall() -> void:
	PropsBuilder._build_back_wall(self)


# --- The projector ------------------------------------------------------------------------


func _build_projector() -> void:
	PropsBuilder._build_projector(self)


func _build_screen() -> void:
	PropsBuilder._build_screen(self)


func _build_projector_cable() -> void:
	PropsBuilder._build_projector_cable(self)


func _uv_quad(tool: SurfaceTool, a: Vector3, b: Vector3, c: Vector3, d: Vector3, uv: Rect2, colour: Color) -> void:
	PropsBuilder._uv_quad(self, tool, a, b, c, d, uv, colour)


## Turns the projector on (the beam and the image) or to standby.
func set_projector(on: bool) -> void:
	projector_on = on
	projector_beam.visible = on
	projected_image.visible = on
	pilot_material.albedo_color = Color(0.4, 0.95, 0.5) if on else Color(1.0, 0.62, 0.2)


## What the projector shows: a hook for the story (another medium could come through it).
func set_projection(texture: Texture2D) -> void:
	projection_material.albedo_texture = texture


# --- Painted marks: the light and shadow that are not real ---------------------------------


func _build_marks() -> void:
	PropsBuilder._build_marks(self)


static func set_mark_amount(mark: MeshInstance3D, amount: float) -> void:
	var material := mark.material_override as ShaderMaterial
	material.set_shader_parameter("amount", clampf(amount, 0.0, 1.0))


static func set_mark_opacity(mark: MeshInstance3D, opacity: float) -> void:
	var material := mark.material_override as ShaderMaterial
	material.set_shader_parameter("opacity", clampf(opacity, 0.0, 1.0))
