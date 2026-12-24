extends RefCounted
## Room lectern, front/back wall, curtain, doors, lamps, projector, and marks builders split out of room.gd (issue #349).

static func _build_lectern(room: Node3D) -> void:
	room.lectern = Node3D.new()
	room.lectern.name = "Lectern"
	room.lectern.position = room.LECTERN
	room.add_child(room.lectern)
	var size = room.LECTERN_SIZE
	# Cast concrete (concrete.gdshader, board-formed): one block on a recessed plinth, a
	# step cut out of its window-side back, a slot down the face toward the class. The same
	# pour as the floor, a paler mix, and it carries the boards it was cast in.
	var tool = room.Kit.begin_field()
	var plinth = Color(0.5, 0.5, 0.54)
	room._box(tool, Vector3(-0.4, 0.0, -0.22), Vector3(0.4, 0.1, 0.22), plinth)
	room._box(tool, Vector3(-size.x * 0.5, 0.1, -size.z * 0.5), Vector3(size.x * 0.5, size.y, size.z * 0.5 - 0.12), Color.WHITE)
	room._box(tool, Vector3(-size.x * 0.5 + 0.16, 0.1, size.z * 0.5 - 0.12), Vector3(size.x * 0.5, size.y, size.z * 0.5), Color.WHITE)
	room._box(tool, Vector3(-size.x * 0.5, 0.1, size.z * 0.5 - 0.12), Vector3(-size.x * 0.5 + 0.16, 0.62, size.z * 0.5), Color(0.9, 0.9, 0.9))
	# The slot, toward the class, and a strip of paper tape pasted down beside it.
	room._box(tool, Vector3(0.08, 0.16, size.z * 0.5), Vector3(0.12, size.y - 0.1, size.z * 0.5 + 0.004), Color(0.34, 0.34, 0.38))
	room._box(tool, Vector3(-0.12, 0.3, size.z * 0.5), Vector3(-0.04, size.y - 0.24, size.z * 0.5 + 0.006), Color(1.3, 1.26, 1.1))
	var body = room._commit_into(room.lectern, "Body", tool, room.lectern_material)
	body.material_overlay = room.hull_material
	room.lectern_body = body
	# The pointer, leaning on the side that faces the room.
	var pointer = room.Kit.begin_field()
	room._box(pointer, Vector3(-0.012, 0.0, -0.012), Vector3(0.012, 1.15, 0.012), room.C_WOOD)
	var pointer_mesh = room._commit_into(room.lectern, "Pointer", pointer, room.room_material)
	pointer_mesh.position = Vector3(size.x * 0.5 + 0.1, 0.0, 0.18)
	pointer_mesh.rotation = Vector3(0.0, 0.0, deg_to_rad(6.0))
	pointer_mesh.material_overlay = room.fine_hull_material
	# The top, and on it B's things. The top is its own node: when the lectern grows in
	# memory the body stretches and the top rides up with everything on it, unstretched.
	room.lectern_top = Node3D.new()
	room.lectern_top.name = "Top"
	room.lectern_top.position = Vector3(0.0, size.y, 0.0)
	room.lectern.add_child(room.lectern_top)
	var slab = room.Kit.begin_field()
	room._box(slab, Vector3(-0.6, 0.0, -0.38), Vector3(0.6, room.LECTERN_TOP, 0.38), Color(1.08, 1.06, 1.02))
	room._box(slab, Vector3(-0.6, room.LECTERN_TOP, 0.35), Vector3(0.6, room.LECTERN_TOP + 0.03, 0.38), Color(0.62, 0.62, 0.64))
	var slab_mesh = room._commit_into(room.lectern_top, "Slab", slab, room.lectern_material)
	slab_mesh.material_overlay = room.hull_material
	room.set_square = _build_set_square(room)
	var register = room.Kit.begin_field()
	room._box(register, Vector3(-0.15, 0.0, -0.11), Vector3(0.15, 0.03, 0.11), Color(0.18, 0.2, 0.34))
	room._box(register, Vector3(-0.14, 0.03, -0.1), Vector3(0.14, 0.032, 0.1), Color(0.9, 0.88, 0.82))
	var register_mesh = room._commit_into(room.lectern_top, "Register", register, room.room_material)
	register_mesh.position = Vector3(0.2, room.LECTERN_TOP, -0.08)
	register_mesh.rotation.y = deg_to_rad(-8.0)
	register_mesh.material_overlay = room.fine_hull_material
	var pencil = room.Kit.begin_field()
	room._box(pencil, Vector3(-0.09, 0.0, -0.006), Vector3(0.09, 0.012, 0.006), Color(0.82, 0.16, 0.12))
	var pencil_mesh = room._commit_into(room.lectern_top, "RedPencil", pencil, room.room_material)
	pencil_mesh.position = Vector3(0.22, room.LECTERN_TOP + 0.032, -0.05)
	pencil_mesh.rotation.y = deg_to_rad(24.0)
	var chalk = room.Kit.begin_field()
	room._box(chalk, Vector3(-0.07, 0.0, -0.045), Vector3(0.07, 0.07, 0.045), Color(0.9, 0.88, 0.8))
	for stick in 4:
		var x = -0.045 + stick * 0.03
		room._box(chalk, Vector3(x - 0.008, 0.07, -0.03), Vector3(x + 0.008, 0.085, 0.03), Color(0.98, 0.98, 0.95))
	var chalk_mesh = room._commit_into(room.lectern_top, "ChalkBox", chalk, room.room_material)
	chalk_mesh.position = Vector3(0.4, room.LECTERN_TOP, 0.17)
	chalk_mesh.material_overlay = room.fine_hull_material
	var shape = room.Kit.solid(room.lectern, "Collider", Vector3(size.x, size.y + room.LECTERN_TOP, size.z),
		Vector3(0.0, (size.y + room.LECTERN_TOP) * 0.5, 0.0))
	room.solids.append(shape)


## B's set square: a wooden right triangle with its triangular hole, cracked across one
## leg and held with a strip of tape. Its hole is the lectern's top showing through.
static func _build_set_square(room: Node3D) -> MeshInstance3D:
	var tool = room.Kit.begin_field()
	var t = 0.014
	var a = Vector3(0.0, 0.0, 0.0)
	var b = Vector3(0.55, 0.0, 0.0)
	var c = Vector3(0.0, 0.0, -0.42)
	var up = Vector3(0.0, t, 0.0)
	var wood: Array[Color] = [Color(0.78, 0.6, 0.38)]
	var edge: Array[Color] = [Color(0.6, 0.44, 0.26)]
	room.Kit.field_quad(tool, a + up, b + up, c + up, c + up, wood)
	room.Kit.field_quad(tool, a, c, b, b, wood)
	for pair: Array in [[a, b], [b, c], [c, a]]:
		var p: Vector3 = pair[0]
		var q: Vector3 = pair[1]
		room.Kit.field_quad(tool, p, q, q + up, p + up, edge)
	var inset_a = Vector3(0.07, t + 0.001, -0.06)
	var inset_b = Vector3(0.33, t + 0.001, -0.06)
	var inset_c = Vector3(0.07, t + 0.001, -0.26)
	var hole: Array[Color] = [room.C_BONE]
	room.Kit.field_quad(tool, inset_a, inset_b, inset_c, inset_c, hole)
	room._box(tool, Vector3(0.36, t, -0.03), Vector3(0.38, t + 0.002, 0.002), room.C_INK)
	room._box(tool, Vector3(0.32, t, -0.05), Vector3(0.42, t + 0.003, 0.004), Color(0.92, 0.9, 0.78, 1.0))
	var mesh = room._commit_into(room.lectern_top, "SetSquare", tool, room.room_material)
	mesh.position = Vector3(-0.5, room.LECTERN_TOP, 0.24)
	mesh.rotation.y = deg_to_rad(10.0)
	mesh.material_overlay = room.fine_hull_material
	return mesh


static func _build_front_wall(room: Node3D) -> void:
	var z = room.ROOM_MIN.y
	var tool = room.Kit.begin_field()
	room._box(tool, Vector3(-2.6, 0.95, z), Vector3(1.8, 2.25, z + 0.04), room.C_BOARD)
	room._box(tool, Vector3(-2.64, 0.91, z), Vector3(1.84, 0.95, z + 0.1), room.C_WOOD)
	var board = room._commit("Board", tool, room.room_material)
	board.material_overlay = room.hull_material
	var wing = room.Kit.textured_paper(room.Art.wing_chart(), Vector2(0.95, 1.25), 21.0, 0.03)
	room.Kit.sheet(room, "WingChart", Vector2(0.95, 1.25), Transform3D(Basis.IDENTITY, Vector3(-5.4, 1.95, z + 0.01)), wing)
	var cell = room.Kit.textured_paper(room.Art.cell_chart(), Vector2(0.95, 1.25), 22.0, 0.03)
	room.Kit.sheet(room, "CellChart", Vector2(0.95, 1.25), Transform3D(Basis.IDENTITY, Vector3(3.9, 1.85, z + 0.01)), cell)
	var face = StandardMaterial3D.new()
	face.albedo_texture = room.Art.clock_face()
	face.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA_SCISSOR
	face.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	var clock_centre = Vector3(2.7, 2.55, z + 0.02)
	room.Kit.sheet(room, "Clock", Vector2(0.56, 0.56), Transform3D(Basis.IDENTITY, clock_centre), face)
	room.clock_hour = _clock_hand(room, "ClockHour", clock_centre + Vector3(0, 0, 0.01), 0.14, 0.025)
	room.clock_minute = _clock_hand(room, "ClockMinute", clock_centre + Vector3(0, 0, 0.015), 0.22, 0.016)
	room.set_clock(10, 52)


static func _clock_hand(room: Node3D, node_name: String, centre: Vector3, length: float, width: float) -> Node3D:
	var pivot = Node3D.new()
	pivot.name = node_name
	pivot.position = centre
	room.add_child(pivot)
	var tool = room.Kit.begin_field()
	room.Kit.field_box(tool, Vector3(0.0, length * 0.5 - 0.02, 0.0), Vector3(width, length, 0.004), room.C_INK)
	room.Kit.commit_field(pivot, "Hand", tool, room.ink_material, false)
	return pivot


static func _build_curtain(room: Node3D) -> void:
	# Behind the curtain: a blank sheet, both sides white, unlit. From the yard it is a
	# white rectangle in the face of the building.
	var blank = StandardMaterial3D.new()
	blank.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	blank.cull_mode = BaseMaterial3D.CULL_DISABLED
	blank.albedo_color = Color(0.97, 0.96, 0.93)
	var opening = room.opening_centre()
	room.blank_sheet = room.Kit.sheet(room, "BlankSheet", Vector2(room.BACK_OPENING.size.x, room.BACK_OPENING.size.y),
		Transform3D(Basis(Vector3.UP, PI * 0.5), opening), blank)
	# The curtain: floor to rod, deep pleats. Its node sits at the south end of the
	# opening; drawing it squeezes the pleats toward that end.
	room.curtain = Node3D.new()
	room.curtain.name = "Curtain"
	room.curtain.position = Vector3(room.ROOM_MIN.x + 0.14, 0.0, room.BACK_OPENING.end.x + 0.2)
	room.add_child(room.curtain)
	var width = room.BACK_OPENING.size.x + 0.4
	var tool = room.Kit.begin_field()
	var strips = 22
	for strip in strips:
		var z0 = -width * float(strip) / strips
		var z1 = -width * float(strip + 1) / strips
		# Alternate deep and shallow: a pleat every strip.
		var x0 = 0.06 if strip % 2 == 0 else -0.02
		var x1 = -0.02 if strip % 2 == 0 else 0.06
		var shade = room.C_CURTAIN.lightened(0.12) if strip % 2 == 0 else room.C_CURTAIN.darkened(0.2)
		var colours: Array[Color] = [shade]
		room.Kit.field_quad(tool, Vector3(x0, 0.02, z0), Vector3(x1, 0.02, z1),
			Vector3(x1, room.WALL_HEIGHT - 0.08, z1), Vector3(x0, room.WALL_HEIGHT - 0.08, z0), colours)
	var cloth = room.Kit.commit_field(room.curtain, "Cloth", tool, room.room_material, false)
	cloth.material_overlay = room.fine_hull_material
	var rod = room.Kit.begin_field()
	room._box(rod, Vector3(0.02, room.WALL_HEIGHT - 0.1, -width - 0.1), Vector3(0.06, room.WALL_HEIGHT - 0.06, 0.1), room.C_IRON)
	room._commit("CurtainRod", rod, room.room_material).position = room.curtain.position
	_build_curtain_light(room)


## The one place the room is not closed: the blank behind the curtain is brighter than the
## afternoon, and it shows. A rim of its light round the opening's edges (where a curtain
## never quite meets the wall) and a pale spill on the floor in front of it, stronger as
## the curtain is drawn. Additive, unshaded, no shadows: light that is not the sun's.
static func _build_curtain_light(room: Node3D) -> void:
	room.leak_material = StandardMaterial3D.new()
	room.leak_material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	room.leak_material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	room.leak_material.blend_mode = BaseMaterial3D.BLEND_MODE_ADD
	room.leak_material.vertex_color_use_as_albedo = true
	room.leak_material.cull_mode = BaseMaterial3D.CULL_DISABLED
	room.leak_material.no_depth_test = false
	var x = room.ROOM_MIN.x + 0.006
	var z0 = room.BACK_OPENING.position.x
	var z1 = room.BACK_OPENING.end.x
	var y0 = room.BACK_OPENING.position.y
	var y1 = room.BACK_OPENING.end.y
	var rim = 0.05
	var bright: Array[Color] = [room.C_LIGHT_LEAK * 0.55]
	var tool = room.Kit.begin_field()
	room.Kit.field_quad(tool, Vector3(x, y1, z0 - rim), Vector3(x, y1, z1 + rim), Vector3(x, y1 + rim, z1 + rim), Vector3(x, y1 + rim, z0 - rim), bright)
	room.Kit.field_quad(tool, Vector3(x, y0, z0 - rim), Vector3(x, y1, z0 - rim), Vector3(x, y1, z0), Vector3(x, y0, z0), bright)
	room.Kit.field_quad(tool, Vector3(x, y0 - rim, z0 - rim), Vector3(x, y0 - rim, z1 + rim), Vector3(x, y0, z1 + rim), Vector3(x, y0, z0 - rim), bright)
	# The spill: from the foot of the opening, fanning into the room and fading.
	var near = room.C_LIGHT_LEAK * 0.42
	var far = Color(0.0, 0.0, 0.0, 1.0)
	var foot0 = Vector3(room.ROOM_MIN.x + 0.02, 0.004, z0)
	var foot1 = Vector3(room.ROOM_MIN.x + 0.02, 0.004, z1)
	var reach0 = Vector3(room.ROOM_MIN.x + 1.9, 0.004, z0 - 0.5)
	var reach1 = Vector3(room.ROOM_MIN.x + 1.9, 0.004, z1 + 0.5)
	var verts: Array[Vector3] = [foot0, reach1, reach0, foot0, foot1, reach1]
	var tints: Array[Color] = [near, far, far, near, near, far]
	for index in 6:
		tool.set_color(tints[index])
		tool.set_normal(Vector3.UP)
		tool.add_vertex(verts[index])
	room.light_spill = room.Kit.commit_field(room, "CurtainLight", tool, room.leak_material, false)
	room.light_spill.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF


static func _build_doors(room: Node3D) -> void:
	var x = room.ROOM_MAX.x + room.WALL * 0.5
	room.door_pivot = Node3D.new()
	room.door_pivot.name = "FrontDoor"
	room.door_pivot.position = Vector3(x, 0.0, room.FRONT_DOOR_Z + room.DOOR_WIDTH * 0.5)
	room.add_child(room.door_pivot)
	var tool = room.Kit.begin_field()
	room._box(tool, Vector3(-0.025, 0.0, -room.DOOR_WIDTH + 0.02), Vector3(0.025, room.DOOR_HEIGHT, -0.02), room.C_DOOR)
	room._box(tool, Vector3(-0.03, 1.5, -room.DOOR_WIDTH + 0.22), Vector3(0.03, 1.9, -0.22), room.C_DOOR.lightened(0.2))
	room._box(tool, Vector3(-0.06, 0.98, -room.DOOR_WIDTH + 0.08), Vector3(0.06, 1.02, -room.DOOR_WIDTH + 0.16), room.C_IRON)
	var panel = room.Kit.commit_field(room.door_pivot, "Panel", tool, room.room_material, false)
	panel.material_overlay = room.hull_material
	var blocker = room._solid("FrontDoorBlocker",
		Vector3(room.ROOM_MAX.x, 0.0, room.FRONT_DOOR_Z - room.DOOR_WIDTH * 0.5), Vector3(room.ROOM_MAX.x + room.WALL, room.DOOR_HEIGHT, room.FRONT_DOOR_Z + room.DOOR_WIDTH * 0.5))
	room.door_blocker = blocker.get_child(0) as CollisionShape3D
	var rear = room.Kit.begin_field()
	room._box(rear, Vector3(x - 0.025, 0.0, room.REAR_DOOR_Z - room.DOOR_WIDTH * 0.5 + 0.02), Vector3(x + 0.025, room.DOOR_HEIGHT, room.REAR_DOOR_Z + room.DOOR_WIDTH * 0.5 - 0.02), room.C_REAR_DOOR)
	room._box(rear, Vector3(x - 0.06, 0.98, room.REAR_DOOR_Z - 0.4), Vector3(x + 0.06, 1.02, room.REAR_DOOR_Z - 0.32), room.C_IRON)
	room._commit("RearDoor", rear, room.room_material).material_overlay = room.hull_material
	room._solid("RearDoorBlocker", Vector3(room.ROOM_MAX.x, 0.0, room.REAR_DOOR_Z - room.DOOR_WIDTH * 0.5), Vector3(room.ROOM_MAX.x + room.WALL, room.DOOR_HEIGHT, room.REAR_DOOR_Z + room.DOOR_WIDTH * 0.5))


static func _build_lamps(room: Node3D) -> void:
	for index in 2:
		var x = -1.6 + index * 3.2
		var tool = room.Kit.begin_field()
		room.Kit.field_box(tool, Vector3(0.0, 0.0, 0.0), Vector3(0.1, 0.06, 1.3), Color.WHITE)
		var tube = room.Kit.commit_field(room, "Lamp%d" % index, tool, room.lamp_material, false)
		tube.position = Vector3(x, 2.95, 1.4)
		tube.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		room.lamps.append(tube)
		var wires = room.Kit.begin_field()
		for end: float in [-0.5, 0.5]:
			room.Kit.field_box(wires, Vector3(0.0, 2.5, end), Vector3(0.01, 5.0, 0.01), room.C_INK)
		var wire_mesh = room.Kit.commit_field(tube, "Wires", wires, room.ink_material, false)
		wire_mesh.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF


static func _build_classmates(room: Node3D) -> void:
	var built = room.Classmates.build(room, room.DESK_COLUMNS, room.DESK_ROWS, room.CHAIR_BACK, room.seat_feet(room.PLAYER_DESK))
	var meshes: Array = built[0]
	var materials: Array = built[1]
	for mesh: MeshInstance3D in meshes:
		room.classmates.append(mesh)
	for material: ShaderMaterial in materials:
		room.register_materials.append(material)
	# The pupil who is not in his seat stands at the class board on the back wall.
	var feet = room.Classmates.STANDING_AT
	room._solid("StandingPupil", feet + Vector3(-0.24, 0.0, -0.12), feet + Vector3(0.24, 1.7, 0.14))


## The back wall: the class's own board (the wall newspaper), a timetable, papers pinned.
static func _build_back_wall(room: Node3D) -> void:
	var z = room.ROOM_MAX.y
	var tool = room.Kit.begin_field()
	room._box(tool, Vector3(-4.0, 1.0, z - 0.04), Vector3(2.0, 2.4, z), room.C_BOARD.lightened(0.06))
	room._box(tool, Vector3(-4.04, 0.96, z - 0.08), Vector3(2.04, 1.0, z), room.C_WOOD)
	var board = room._commit("BackBoard", tool, room.room_material)
	board.material_overlay = room.hull_material
	var papers: Array = [
		[1, Color(0.95, 0.94, 0.88), Vector2(0.62, 0.8), Vector3(-3.3, 1.75, z - 0.045), 3.0],
		[2, Color(0.9, 0.93, 0.9), Vector2(0.7, 0.55), Vector3(-2.2, 1.95, z - 0.045), -4.0],
		[3, Color(0.86, 0.84, 0.78), Vector2(0.9, 0.62), Vector3(-0.9, 1.6, z - 0.045), 2.0],
		[4, Color(0.74, 0.6, 0.44), Vector2(0.5, 0.7), Vector3(1.3, 1.85, z - 0.045), -6.0],
		# The sheet the standing pupil is pinning up, under his hands.
		[1, Color(0.96, 0.95, 0.9), Vector2(0.56, 0.4), Vector3(0.45, 1.98, z - 0.05), 9.0],
	]
	for index in papers.size():
		var entry: Array = papers[index]
		var size: Vector2 = entry[2]
		var material = room.Kit.paper(int(entry[0]), entry[1], room.C_INK, size, 120.0 + index)
		var basis = Basis(Vector3.UP, PI) * Basis(Vector3.BACK, deg_to_rad(float(entry[4])))
		room.Kit.sheet(room, "BackPaper%d" % index, size, Transform3D(basis, entry[3]), material)


## A teaching projector over the front aisle, aimed at the board; its screen half pulled
## down over the board, so the slide lands partly on the screen and partly on the board
## below it (the chalk ghosts show through). Collage: an enamel tin body with a pen-drawn
## vent grille, a kraft cardboard side taped on, a specimen jar for a lens; its beam a
## cone of tracing paper. Its cable runs along the ceiling, down the front wall's corner
## and across the platform to a switch box on the lectern: it is the lectern's machine.
## `set_projector` and `set_projection` are the hooks the story can use later.
static func _build_projector(room: Node3D) -> void:
	# The ceiling plate and the drop rod stay plumb; the body hangs from a pivot on the
	# rod, tipped down at the image's centre.
	var mount = room.Kit.begin_field()
	var drop = room.WALL_HEIGHT - room.PROJECTOR.y
	room._box(mount, room.PROJECTOR + Vector3(-0.12, drop - 0.02, -0.02), room.PROJECTOR + Vector3(0.12, drop, 0.22), room.C_IRON)
	room._box(mount, room.PROJECTOR + Vector3(-0.018, 0.09, 0.08), room.PROJECTOR + Vector3(0.018, drop - 0.02, 0.116), room.C_IRON)
	room._box(mount, room.PROJECTOR + Vector3(-0.06, 0.07, 0.07), room.PROJECTOR + Vector3(0.06, 0.09, 0.126), room.C_IRON)
	room._commit("ProjectorMount", mount, room.room_material).material_overlay = room.fine_hull_material
	room.projector = Node3D.new()
	room.projector.name = "Projector"
	room.projector.position = room.PROJECTOR
	var aim = room.PROJECTION.get_center()
	room.projector.rotation.x = -atan2(room.PROJECTOR.y - aim.y, room.PROJECTOR.z - room.ROOM_MIN.y)
	room.add_child(room.projector)
	var tool = room.Kit.begin_field()
	# The body: enamel, lens end toward the board (-Z).
	room._box(tool, Vector3(-0.2, -0.065, 0.0), Vector3(0.2, 0.07, 0.34), room.C_ENAMEL)
	room._box(tool, Vector3(-0.21, -0.075, 0.3), Vector3(0.21, -0.065, 0.34), room.C_IRON)
	# Pen-drawn grille on its top, and a strip of tape over the seam.
	for slot in 6:
		var x = -0.14 + slot * 0.05
		room._box(tool, Vector3(x, 0.07, 0.16), Vector3(x + 0.012, 0.0712, 0.3), room.C_INK)
	room._box(tool, Vector3(-0.21, -0.03, 0.12), Vector3(0.21, 0.072, 0.17), Color(0.93, 0.9, 0.78))
	# The lens: a specimen jar laid on its side (the bean jar's twin), its lid the bezel.
	var lens_centre = Vector3(0.0, 0.0, 0.0)
	var glass: Array[Color] = [Color(0.72, 0.82, 0.8)]
	var rim: Array[Color] = [room.C_IRON]
	var sides = 10
	for side in sides:
		var a0 = TAU * float(side) / sides
		var a1 = TAU * float(side + 1) / sides
		var p0 = Vector3(cos(a0), sin(a0), 0.0) * 0.055
		var p1 = Vector3(cos(a1), sin(a1), 0.0) * 0.055
		var front = Vector3(0.0, 0.0, -0.09)
		room.Kit.field_quad(tool, lens_centre + p0, lens_centre + p1, lens_centre + p1 + front, lens_centre + p0 + front, glass)
		room.Kit.field_quad(tool, lens_centre + p0 * 1.12 + front, lens_centre + p1 * 1.12 + front,
			lens_centre + p1 * 1.12 + front * 0.82, lens_centre + p0 * 1.12 + front * 0.82, rim)
	var body = room._commit_into(room.projector, "Body", tool, room.room_material)
	body.material_overlay = room.fine_hull_material
	room.projector_body = body
	# The cardboard side, taped on (the lab's kraft paper), with a pen-drawn label.
	var kraft = room.Kit.paper(4, Color(0.66, 0.52, 0.36), room.C_INK, Vector2(0.3, 0.12), 77.0)
	room.Kit.sheet(room.projector, "Cardboard", Vector2(0.3, 0.12),
		Transform3D(Basis(Vector3.UP, PI * 0.5) * Basis(Vector3.BACK, deg_to_rad(-3.0)), Vector3(0.208, 0.0, 0.17)), kraft)
	# The pilot light: amber on standby, green when it is projecting.
	var pilot = room.Kit.begin_field()
	room._box(pilot, Vector3(-0.012, -0.012, 0.0), Vector3(0.012, 0.012, 0.006), Color.WHITE)
	room.pilot_material = StandardMaterial3D.new()
	room.pilot_material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	room.pilot_light = room.Kit.commit_field(room.projector, "Pilot", pilot, room.pilot_material, false)
	room.pilot_light.position = Vector3(0.14, 0.03, 0.341)
	room.pilot_light.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_build_screen(room)
	_build_projector_cable(room)
	room.set_projection(room.Art.projection_slide())
	room.set_projector(false)


static func _build_screen(room: Node3D) -> void:
	var z = room.ROOM_MIN.y
	var left = room.SCREEN_CENTRE_X - room.SCREEN_WIDTH * 0.5
	var right = room.SCREEN_CENTRE_X + room.SCREEN_WIDTH * 0.5
	room.projection_screen = Node3D.new()
	room.projection_screen.name = "ProjectionScreen"
	room.add_child(room.projection_screen)
	var tool = room.Kit.begin_field()
	# The case under the ceiling, its brackets, and the half-lowered sheet with its bar.
	room._box(tool, Vector3(left - 0.08, 2.86, z), Vector3(right + 0.08, 2.98, z + 0.13), room.C_ENAMEL.darkened(0.08))
	for x: float in [left - 0.06, right + 0.02]:
		room._box(tool, Vector3(x, 2.98, z), Vector3(x + 0.04, room.WALL_HEIGHT, z + 0.03), room.C_IRON)
	room._box(tool, Vector3(left + 0.05, room.SCREEN_BOTTOM, z + 0.07), Vector3(right - 0.05, 2.86, z + 0.075), Color(0.95, 0.94, 0.9))
	room._box(tool, Vector3(left + 0.03, room.SCREEN_BOTTOM - 0.03, z + 0.06), Vector3(right - 0.03, room.SCREEN_BOTTOM, z + 0.09), room.C_IRON)
	# The pull cord, hanging from the bar.
	room._box(tool, Vector3(room.SCREEN_CENTRE_X - 0.004, room.SCREEN_BOTTOM - 0.32, z + 0.074), Vector3(room.SCREEN_CENTRE_X + 0.004, room.SCREEN_BOTTOM - 0.03, z + 0.078), room.C_INK)
	room._box(tool, Vector3(room.SCREEN_CENTRE_X - 0.02, room.SCREEN_BOTTOM - 0.36, z + 0.068), Vector3(room.SCREEN_CENTRE_X + 0.02, room.SCREEN_BOTTOM - 0.32, z + 0.084), room.C_WOOD)
	var screen_mesh = room.Kit.commit_field(room.projection_screen, "Screen", tool, room.room_material, false)
	screen_mesh.material_overlay = room.fine_hull_material
	# The image: one sheet of light in two parts, bright on the screen, dim and green on
	# the board below it. Unshaded, see-through enough for the chalk to show.
	room.projection_material = StandardMaterial3D.new()
	room.projection_material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	room.projection_material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	room.projection_material.vertex_color_use_as_albedo = true
	room.projection_material.cull_mode = BaseMaterial3D.CULL_BACK
	var image = room.Kit.begin_field()
	var low = room.PROJECTION.position
	var high = room.PROJECTION.end
	var split = clampf((room.SCREEN_BOTTOM - low.y) / (high.y - low.y), 0.0, 1.0)
	_uv_quad(room, image, Vector3(low.x, room.SCREEN_BOTTOM, z + 0.079), Vector3(high.x, room.SCREEN_BOTTOM, z + 0.079),
		Vector3(high.x, high.y, z + 0.079), Vector3(low.x, high.y, z + 0.079),
		Rect2(0.0, 0.0, 1.0, 1.0 - split), Color(1.0, 0.99, 0.94, 0.96))
	_uv_quad(room, image, Vector3(low.x, low.y, z + 0.05), Vector3(high.x, low.y, z + 0.05),
		Vector3(high.x, room.SCREEN_BOTTOM, z + 0.05), Vector3(low.x, room.SCREEN_BOTTOM, z + 0.05),
		Rect2(0.0, 1.0 - split, 1.0, split), Color(0.56, 0.68, 0.6, 0.62))
	room.projected_image = room.Kit.commit_field(room.projection_screen, "ProjectedImage", image, room.projection_material, false)
	room.projected_image.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	# The beam: tracing paper, a cone from the lens to the image's corners, faint and warm,
	# fading toward the wall.
	var beam_material = StandardMaterial3D.new()
	beam_material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	beam_material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	beam_material.blend_mode = BaseMaterial3D.BLEND_MODE_ADD
	beam_material.vertex_color_use_as_albedo = true
	beam_material.cull_mode = BaseMaterial3D.CULL_DISABLED
	var beam = room.Kit.begin_field()
	var lens = room.PROJECTOR + Vector3(0.0, 0.0, -0.09)
	var corners: Array[Vector3] = [
		Vector3(low.x, low.y, z + 0.06), Vector3(high.x, low.y, z + 0.06),
		Vector3(high.x, high.y, z + 0.06), Vector3(low.x, high.y, z + 0.06),
	]
	var near = Color(0.32, 0.3, 0.24, 1.0)
	var far = Color(0.05, 0.05, 0.04, 1.0)
	for index in 4:
		var c0 = corners[index]
		var c1 = corners[(index + 1) % 4]
		var l0 = lens + (c0 - lens).normalized() * 0.04
		var l1 = lens + (c1 - lens).normalized() * 0.04
		var verts: Array[Vector3] = [l0, c0, c1, l0, c1, l1]
		var tints: Array[Color] = [near, far, far, near, far, near]
		for vertex in 6:
			beam.set_color(tints[vertex])
			beam.set_normal(Vector3.UP)
			beam.add_vertex(verts[vertex])
	room.projector_beam = room.Kit.commit_field(room.projection_screen, "Beam", beam, beam_material, false)
	room.projector_beam.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF


## The cable: up the drop rod, along the ceiling to the window end, down the front wall's
## corner in a bone trunking, and across the platform to the switch box on the lectern.
static func _build_projector_cable(room: Node3D) -> void:
	var tool = room.Kit.begin_field()
	var ceiling = room.WALL_HEIGHT - 0.03
	# Down the front wall between the wing chart (and B's shadow) and the board.
	var wall_x = -3.2
	var z0 = room.ROOM_MIN.y
	room._box(tool, Vector3(room.PROJECTOR.x - 0.02, ceiling, room.PROJECTOR.z + 0.15), Vector3(wall_x + 0.02, ceiling + 0.03, room.PROJECTOR.z + 0.19), room.C_BONE)
	room._box(tool, Vector3(wall_x - 0.02, ceiling, z0), Vector3(wall_x + 0.02, ceiling + 0.03, room.PROJECTOR.z + 0.19), room.C_BONE)
	room._box(tool, Vector3(wall_x - 0.025, room.PLATFORM_HEIGHT, z0), Vector3(wall_x + 0.025, ceiling, z0 + 0.035), room.C_BONE)
	# Loose cable from the trunking's foot to the lectern's back, lying on the platform.
	var foot = Vector3(wall_x, room.PLATFORM_HEIGHT, z0 + 0.03)
	var back = room.LECTERN + Vector3(0.2, 0.0, -room.LECTERN_SIZE.z * 0.5)
	var bend = Vector3(wall_x + 0.3, room.PLATFORM_HEIGHT, (foot.z + back.z) * 0.5)
	var runs: Array = [[foot, bend], [bend, back]]
	for index in runs.size():
		var pair: Array = runs[index]
		var from: Vector3 = pair[0]
		var to: Vector3 = pair[1]
		var mid = (from + to) * 0.5
		var run = to - from
		var length = Vector2(run.x, run.z).length()
		var yaw = atan2(run.x, run.z)
		var cable = room.Kit.begin_field()
		room.Kit.field_box(cable, Vector3.ZERO, Vector3(0.016, 0.016, length), room.C_INK)
		var piece = room.Kit.commit_field(room, "ProjectorCable%d" % index, cable, room.room_material, false)
		piece.transform = Transform3D(Basis(Vector3.UP, yaw), mid + Vector3(0.0, 0.008, 0.0))
	room._box(tool, back + Vector3(-0.012, 0.0, -0.012), back + Vector3(0.012, room.LECTERN_SIZE.y, 0.012), room.C_INK)
	room._commit("ProjectorTrunking", tool, room.room_material)
	# The switch box on the lectern's top, by the register: enamel, one black toggle.
	var switch = room.Kit.begin_field()
	room._box(switch, Vector3(-0.05, 0.0, -0.035), Vector3(0.05, 0.045, 0.035), room.C_ENAMEL)
	room._box(switch, Vector3(-0.008, 0.045, -0.01), Vector3(0.008, 0.07, 0.01), room.C_IRON)
	var switch_mesh = room._commit_into(room.lectern_top, "ProjectorSwitch", switch, room.room_material)
	switch_mesh.position = Vector3(0.38, room.LECTERN_TOP, -0.24)
	switch_mesh.material_overlay = room.fine_hull_material


## A quad with its own UV rectangle (v down) and vertex colour: a b c d counter-clockwise
## from the front, starting bottom-left.
static func _uv_quad(room: Node3D, tool: SurfaceTool, a: Vector3, b: Vector3, c: Vector3, d: Vector3, uv: Rect2, colour: Color) -> void:
	var corners: Array[Vector3] = [a, b, c, d]
	var uvs: Array[Vector2] = [
		Vector2(uv.position.x, uv.end.y), Vector2(uv.end.x, uv.end.y),
		Vector2(uv.end.x, uv.position.y), Vector2(uv.position.x, uv.position.y),
	]
	var normal = (b - a).cross(c - a).normalized()
	var order: Array[int] = [0, 2, 1, 0, 3, 2]
	for index: int in order:
		tool.set_color(colour)
		tool.set_normal(normal)
		tool.set_uv(uvs[index])
		tool.add_vertex(corners[index])


static func _build_marks(room: Node3D) -> void:
	var shadow_ink = Color(0.12, 0.1, 0.22, 1.0)
	room.b_shadow = room._mark("BShadow", room.Art.b_shadow(), Vector2(1.9, 3.0),
		Transform3D(Basis.IDENTITY, Vector3(-4.95, room.PLATFORM_HEIGHT + 1.5, room.ROOM_MIN.y + 0.03)),
		shadow_ink, 0, 0.84, 0.0)
	# The set square's shadow: from the foot of the platform, below the lectern, across the
	# floor to the front edge of the protagonist's desk.
	var start = Vector3(room.LECTERN.x + 0.3, 0.006, room.PLATFORM_MAX.y + room.RAMP + 0.05)
	var end = Vector3(room.PLAYER_DESK.x - 0.35, 0.006, room.PLAYER_DESK.z - 0.3)
	var run = end - start
	var length = run.length()
	var direction = run / length
	var yaw = atan2(-direction.x, -direction.z)
	room.square_shadow = room._mark("SquareShadow", room.Art.set_square_shadow(), Vector2(0.9, length),
		Transform3D(room.Kit.floor_basis(yaw), start + run * 0.5), shadow_ink, 0, 0.78, 0.0)
	room.chalk_overlay = room._mark("ChalkGhosts", room.Art.chalk_ghosts(), Vector2(4.3, 1.25),
		Transform3D(Basis.IDENTITY, Vector3(-0.4, 1.6, room.ROOM_MIN.y + 0.045)),
		Color(0.92, 0.92, 0.86, 1.0), 2, 0.3, 1.0)
	room.ring_mark = room._mark("RedRing", room.Art.ring(), Vector2(1.7, 1.7),
		Transform3D(room.Kit.floor_basis(0.0), Vector3(0.0, 0.008, 0.0)),
		Color(0.86, 0.1, 0.08, 1.0), 1, 0.95, 0.0)
	room.ring_mark.visible = false
	room.book_mark = room._mark("BookOutline", room.Art.book_outline(), Vector2(0.42, 0.32),
		Transform3D(room.Kit.floor_basis(0.1), room.PLAYER_DESK + Vector3(-0.15, 0.765, 0.02)),
		Color(0.22, 0.18, 0.32, 1.0), 2, 0.9, 0.0)
