extends RefCounted
## Room shell, exterior, furniture, and ink builders split out of room.gd (issue #349).

static func _build_shell(room: Node3D) -> void:
	var tool = room.Kit.begin_field()
	var x0 = room.ROOM_MIN.x
	var x1 = room.ROOM_MAX.x
	var z0 = room.ROOM_MIN.y
	var z1 = room.ROOM_MAX.y
	# North wall, full height, and its dado.
	room._box(tool, Vector3(x0 - room.WALL, 0.0, z0 - room.WALL), Vector3(x1 + room.WALL, room.WALL_HEIGHT, z0), room.C_WALL_NORTH)
	room._box(tool, Vector3(x0, 0.0, z0), Vector3(x1, room.DADO, z0 + 0.02), room.C_DADO)
	# West wall, full height, cut by the front window and the back opening.
	var wx0 = x0 - room.WALL
	var spans: Array = [
		[z0 - room.WALL, room.FRONT_WINDOW.position.x, 0.0, room.WALL_HEIGHT],
		[room.FRONT_WINDOW.position.x, room.FRONT_WINDOW.end.x, 0.0, room.FRONT_WINDOW.position.y],
		[room.FRONT_WINDOW.position.x, room.FRONT_WINDOW.end.x, room.FRONT_WINDOW.end.y, room.WALL_HEIGHT],
		[room.FRONT_WINDOW.end.x, room.BACK_OPENING.position.x, 0.0, room.WALL_HEIGHT],
		[room.BACK_OPENING.position.x, room.BACK_OPENING.end.x, 0.0, room.BACK_OPENING.position.y],
		[room.BACK_OPENING.position.x, room.BACK_OPENING.end.x, room.BACK_OPENING.end.y, room.WALL_HEIGHT],
		[room.BACK_OPENING.end.x, z1 + room.WALL, 0.0, room.WALL_HEIGHT],
	]
	for span: Array in spans:
		var low = Vector3(wx0, float(span[2]), float(span[0]))
		var high = Vector3(x0, float(span[3]), float(span[1]))
		room._box(tool, low, high, room.C_WALL)
		var dado_top = minf(float(span[3]), room.DADO)
		if float(span[2]) < room.DADO:
			room._box(tool, Vector3(x0, float(span[2]), low.z), Vector3(x0 + 0.02, dado_top, high.z), room.C_DADO)
	# Sills: the front window's is deep enough for a jar.
	room._box(tool, Vector3(x0 - 0.05, room.FRONT_WINDOW.position.y - 0.04, room.FRONT_WINDOW.position.x - 0.05),
		Vector3(x0 + 0.16, room.FRONT_WINDOW.position.y, room.FRONT_WINDOW.end.x + 0.05), room.C_BONE)
	# East wall: full height, the two doorways cut into it, a lintel over each. The east
	# and south walls are their own mesh and cast no shadow: the sun comes from the west,
	# so their shadows would only fall outside, across the corridor that stays in daylight.
	var near = room.Kit.begin_field()
	var door_spans: Array = [
		[z0 - room.WALL, room.FRONT_DOOR_Z - room.DOOR_WIDTH * 0.5],
		[room.FRONT_DOOR_Z + room.DOOR_WIDTH * 0.5, room.REAR_DOOR_Z - room.DOOR_WIDTH * 0.5],
		[room.REAR_DOOR_Z + room.DOOR_WIDTH * 0.5, z1 + room.WALL],
	]
	for span: Array in door_spans:
		room._box(near, Vector3(x1, 0.0, float(span[0])), Vector3(x1 + room.WALL, room.WALL_HEIGHT, float(span[1])), room.C_WALL)
		room._box(near, Vector3(x1 - 0.02, 0.0, float(span[0])), Vector3(x1, room.DADO, float(span[1])), room.C_DADO)
	for door_z: float in [room.FRONT_DOOR_Z, room.REAR_DOOR_Z]:
		room._box(near, Vector3(x1, room.DOOR_HEIGHT, door_z - room.DOOR_WIDTH * 0.5),
			Vector3(x1 + room.WALL, room.WALL_HEIGHT, door_z + room.DOOR_WIDTH * 0.5), room.C_WALL)
	# South wall: full height, with its dado.
	room._box(near, Vector3(x0 - room.WALL, 0.0, z1), Vector3(x1 + room.WALL, room.WALL_HEIGHT, z1 + room.WALL), room.C_WALL)
	room._box(near, Vector3(x0, 0.0, z1 - 0.02), Vector3(x1, room.DADO, z1), room.C_DADO)
	# A bone-white picture rail round the three plain walls, at the dado line.
	room._box(near, Vector3(x0, room.DADO - 0.02, z1 - 0.03), Vector3(x1, room.DADO + 0.02, z1), room.C_BONE)
	for span: Array in door_spans:
		room._box(near, Vector3(x1 - 0.03, room.DADO - 0.02, maxf(float(span[0]), z0)),
			Vector3(x1, room.DADO + 0.02, minf(float(span[1]), z1)), room.C_BONE)
	room._box(tool, Vector3(x0, room.DADO - 0.02, z0), Vector3(x1, room.DADO + 0.02, z0 + 0.03), room.C_BONE)
	# The threshold strip under the east wall, so the doorway has a floor.
	room._box(tool, Vector3(x1, -0.2, z0 - room.WALL), Vector3(x1 + room.WALL, 0.0, z1 + room.WALL), room.C_FLOOR_LINE)
	room._commit("Shell", tool, room.room_material)
	var near_walls = room._commit("ShellNear", near, room.near_wall_material)
	near_walls.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	# The ceiling: plaster, the room's lid. It casts no shadow, so the afternoon still
	# falls into the room the way it is painted.
	var lid = room.Kit.begin_field()
	room._box(lid, Vector3(x0 - room.WALL, room.WALL_HEIGHT, z0 - room.WALL), Vector3(x1 + room.WALL, room.WALL_HEIGHT + 0.12, z1 + room.WALL), room.C_CEILING)
	var ceiling = room._commit("Ceiling", lid, room.room_material)
	ceiling.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	# The floor: poured concrete (concrete.gdshader), its own mesh.
	var slab = room.Kit.begin_field()
	room._box(slab, Vector3(x0, -0.2, z0), Vector3(x1, 0.0, z1), Color.WHITE)
	room._commit("Floor", slab, room.floor_material)
	# The platform, its front and east edges bevelled down to the floor (the ramps the
	# feet take): a second pour, darker, laid on the first.
	var p_low = Vector3(room.PLATFORM_MIN.x, 0.0, room.PLATFORM_MIN.y)
	var p_high = Vector3(room.PLATFORM_MAX.x, room.PLATFORM_HEIGHT, room.PLATFORM_MAX.y)
	var stage = room.Kit.begin_field()
	room._box(stage, p_low + Vector3(0.0, 0.002, 0.0), p_high, Color.WHITE)
	var top = room.PLATFORM_HEIGHT
	var front: Array[Color] = [Color(0.86, 0.86, 0.86)]
	room.Kit.field_quad(stage, Vector3(p_low.x, top, p_high.z), Vector3(p_low.x, 0.0, p_high.z + room.RAMP),
		Vector3(p_high.x, 0.0, p_high.z + room.RAMP), Vector3(p_high.x, top, p_high.z), front)
	room.Kit.field_quad(stage, Vector3(p_high.x, top, p_high.z), Vector3(p_high.x + room.RAMP, 0.0, p_high.z),
		Vector3(p_high.x + room.RAMP, 0.0, p_low.z), Vector3(p_high.x, top, p_low.z), front)
	var platform = room._commit("Platform", stage, room.platform_material)
	platform.material_overlay = room.fine_hull_material
	# Colliders: the floor, the walls (full height now: the room is closed), the lintels,
	# the platform and its ramps.
	room._solid("Floor", Vector3(x0 - room.WALL, -0.4, room.CORRIDOR_MIN.y), Vector3(room.CORRIDOR_MAX.x, 0.0, room.CORRIDOR_MAX.y))
	room._solid("WallNorth", Vector3(x0 - room.WALL, 0.0, z0 - room.WALL), Vector3(x1 + room.WALL, room.WALL_HEIGHT, z0))
	room._solid("WallWest", Vector3(wx0, 0.0, z0 - room.WALL), Vector3(x0, room.WALL_HEIGHT, z1 + room.WALL))
	room._solid("WallSouth", Vector3(x0 - room.WALL, 0.0, z1), Vector3(x1 + room.WALL, room.WALL_HEIGHT, z1 + room.WALL))
	for index in door_spans.size():
		var span: Array = door_spans[index]
		room._solid("WallEast%d" % index, Vector3(x1, 0.0, float(span[0])),
			Vector3(x1 + room.WALL, room.WALL_HEIGHT, float(span[1])))
	var lintel = 0
	for door_z: float in [room.FRONT_DOOR_Z, room.REAR_DOOR_Z]:
		room._solid("Lintel%d" % lintel, Vector3(x1, room.DOOR_HEIGHT, door_z - room.DOOR_WIDTH * 0.5),
			Vector3(x1 + room.WALL, room.WALL_HEIGHT, door_z + room.DOOR_WIDTH * 0.5))
		lintel += 1
	room._solid("Platform", p_low, p_high)
	_ramp(room, "RampFront", Vector3((p_low.x + p_high.x) * 0.5, 0.0, p_high.z + room.RAMP * 0.5),
		p_high.x - p_low.x, Vector3.RIGHT, 1.0)
	_ramp(room, "RampEast", Vector3(p_high.x + room.RAMP * 0.5, 0.0, (p_low.z + p_high.z) * 0.5),
		p_high.z - p_low.z, Vector3.FORWARD, 1.0)


## A thin slab whose top surface runs from the platform's edge down to the floor.
static func _ramp(room: Node3D, node_name: String, foot: Vector3, length: float, axis: Vector3, sense: float) -> void:
	var angle = atan2(room.PLATFORM_HEIGHT, room.RAMP)
	var slope = sqrt(room.PLATFORM_HEIGHT * room.PLATFORM_HEIGHT + room.RAMP * room.RAMP)
	var body = StaticBody3D.new()
	body.name = node_name
	var shape = CollisionShape3D.new()
	var box = BoxShape3D.new()
	var thickness = 0.06
	if axis == Vector3.RIGHT:
		box.size = Vector3(length, thickness, slope)
	else:
		box.size = Vector3(slope, thickness, length)
	shape.shape = box
	body.add_child(shape)
	body.basis = Basis(axis, angle * sense)
	var normal = body.basis.y
	body.position = foot + Vector3(0.0, room.PLATFORM_HEIGHT * 0.5, 0.0) - normal * thickness * 0.5
	room._solids_root.add_child(body)
	room.solids.append(body)


static func _build_outside(room: Node3D) -> void:
	var tool = room.Kit.begin_field()
	var x0 = room.ROOM_MIN.x - room.WALL
	# The storey below: the classroom and corridor stand on it; its west face is the
	# building the yard looks at.
	# Under the classroom it is exactly as deep as the room (so nothing reaches south past
	# the drawn wall); under the corridor it runs the corridor's length.
	room._box(tool, Vector3(x0, room.YARD_Y, room.YARD_MIN.y), Vector3(room.ROOM_MAX.x + room.WALL, -0.2, room.YARD_MAX.y), room.C_FACADE)
	room._box(tool, Vector3(room.ROOM_MAX.x + room.WALL, room.YARD_Y, room.CORRIDOR_MIN.y), Vector3(room.CORRIDOR_MAX.x, -0.2, room.CORRIDOR_MAX.y),
		room.C_FACADE)
	# Ground-floor windows and the stair door, west face (the yard) and east face.
	for z: float in [-0.6, 3.2]:
		room._box(tool, Vector3(x0 - 0.02, room.YARD_Y + 1.1, z - 0.7), Vector3(x0, room.YARD_Y + 2.5, z + 0.7), room.C_FACADE_DARK)
	room._box(tool, Vector3(x0 - 0.02, room.YARD_Y, room.YARD_DOOR_Z - 0.55), Vector3(x0, room.YARD_Y + 2.2, room.YARD_DOOR_Z + 0.55), room.C_WOOD)
	for z: float in [-4.0, 0.0, 4.0, 8.0]:
		room._box(tool, Vector3(room.CORRIDOR_MAX.x, room.YARD_Y + 1.1, z - 0.8), Vector3(room.CORRIDOR_MAX.x + 0.02, room.YARD_Y + 2.5, z + 0.8), room.C_FACADE_DARK)
	# The upper storey's skin, seen from the yard, cut by the same two openings.
	var skin = x0 - 0.02
	var spans: Array = [
		[room.ROOM_MIN.y - room.WALL, room.FRONT_WINDOW.position.x, 0.0, room.WALL_HEIGHT],
		[room.FRONT_WINDOW.position.x, room.FRONT_WINDOW.end.x, 0.0, room.FRONT_WINDOW.position.y],
		[room.FRONT_WINDOW.position.x, room.FRONT_WINDOW.end.x, room.FRONT_WINDOW.end.y, room.WALL_HEIGHT],
		[room.FRONT_WINDOW.end.x, room.BACK_OPENING.position.x, 0.0, room.WALL_HEIGHT],
		[room.BACK_OPENING.position.x, room.BACK_OPENING.end.x, 0.0, room.BACK_OPENING.position.y],
		[room.BACK_OPENING.position.x, room.BACK_OPENING.end.x, room.BACK_OPENING.end.y, room.WALL_HEIGHT],
		[room.BACK_OPENING.end.x, room.ROOM_MAX.y + room.WALL, 0.0, room.WALL_HEIGHT],
	]
	for span: Array in spans:
		room._box(tool, Vector3(skin, float(span[2]), float(span[0])), Vector3(x0, float(span[3]), float(span[1])), room.C_FACADE)
	# The corridor: its floor, the next classroom's wall, the stairwell's wall, the rail.
	room._box(tool, Vector3(room.ROOM_MAX.x + room.WALL, -0.2, room.CORRIDOR_MIN.y), Vector3(room.CORRIDOR_MAX.x, 0.0, room.CORRIDOR_MAX.y), room.C_CORRIDOR)
	room._box(tool, Vector3(room.ROOM_MAX.x, 0.0, room.ROOM_MAX.y + room.WALL), Vector3(room.ROOM_MAX.x + room.WALL, room.WALL_HEIGHT, room.CORRIDOR_MAX.y), room.C_FACADE)
	room._box(tool, Vector3(room.ROOM_MAX.x, 0.0, room.CORRIDOR_MIN.y), Vector3(room.ROOM_MAX.x + room.WALL, room.WALL_HEIGHT, room.ROOM_MIN.y - room.WALL), room.C_FACADE)
	room._box(tool, Vector3(room.ROOM_MAX.x, 0.0, room.CORRIDOR_MAX.y), Vector3(room.CORRIDOR_MAX.x, room.WALL_HEIGHT, room.CORRIDOR_MAX.y + room.WALL), room.C_FACADE)
	room._box(tool, Vector3(room.ROOM_MAX.x, 0.0, room.CORRIDOR_MIN.y - room.WALL), Vector3(room.CORRIDOR_MAX.x, room.WALL_HEIGHT, room.CORRIDOR_MIN.y), room.C_FACADE)
	room._box(tool, Vector3(room.ROOM_MAX.x + room.WALL - 0.02, 0.0, room.NEIGHBOUR_DOOR_Z - 0.5),
		Vector3(room.ROOM_MAX.x + room.WALL + 0.02, room.DOOR_HEIGHT, room.NEIGHBOUR_DOOR_Z + 0.5), room.C_REAR_DOOR.darkened(0.2))
	var rail_x = room.CORRIDOR_MAX.x - 0.08
	room._box(tool, Vector3(rail_x - 0.04, 0.98, room.CORRIDOR_MIN.y), Vector3(rail_x + 0.04, 1.04, room.CORRIDOR_MAX.y), room.C_IRON)
	room._box(tool, Vector3(rail_x - 0.02, 0.5, room.CORRIDOR_MIN.y), Vector3(rail_x + 0.02, 0.53, room.CORRIDOR_MAX.y), room.C_IRON)
	var post = room.CORRIDOR_MIN.y
	while post <= room.CORRIDOR_MAX.y:
		room._box(tool, Vector3(rail_x - 0.03, 0.0, post - 0.03), Vector3(rail_x + 0.03, 1.0, post + 0.03), room.C_IRON)
		post += 1.2
	# The stair head: a dark well with the edges of the steps going down, railed off on
	# its open sides.
	room._box(tool, Vector3(room.STAIR_MIN.x + 0.2, 0.0, room.STAIR_MIN.y), Vector3(room.STAIR_MAX.x, 0.004, room.STAIR_MAX.y), room.C_FACADE_DARK.darkened(0.4))
	for step in 6:
		var z = room.STAIR_MAX.y - 0.12 - step * 0.26
		room._box(tool, Vector3(room.STAIR_MIN.x + 0.3, 0.004, z - 0.02), Vector3(room.STAIR_MAX.x - 0.1, 0.008, z + 0.02),
			room.C_FACADE.darkened(0.35 + step * 0.08))
	room._box(tool, Vector3(room.STAIR_MIN.x + 1.0, 0.98, room.STAIR_MAX.y - 0.03), Vector3(room.STAIR_MAX.x, 1.04, room.STAIR_MAX.y + 0.03), room.C_IRON)
	room._box(tool, Vector3(room.STAIR_MAX.x - 0.03, 0.98, room.STAIR_MIN.y), Vector3(room.STAIR_MAX.x + 0.03, 1.04, room.STAIR_MAX.y), room.C_IRON)
	# The ground, the yard's far wall, its fences, the washing line's posts.
	room._box(tool, Vector3(-24.0, room.YARD_Y - 0.2, -14.0), Vector3(24.0, room.YARD_Y, 16.0), room.C_YARD)
	room._box(tool, Vector3(room.YARD_MIN.x - 0.3, room.YARD_Y, room.YARD_MIN.y), Vector3(room.YARD_MIN.x, room.YARD_Y + 1.3, room.YARD_MAX.y), room.C_BRICK)
	for z: float in [room.YARD_MIN.y, room.YARD_MAX.y]:
		room._box(tool, Vector3(room.YARD_MIN.x, room.YARD_Y + 0.85, z - 0.03), Vector3(x0, room.YARD_Y + 0.9, z + 0.03), room.C_IRON)
		var fence = room.YARD_MIN.x
		while fence < x0:
			room._box(tool, Vector3(fence - 0.025, room.YARD_Y, z - 0.025), Vector3(fence + 0.025, room.YARD_Y + 0.9, z + 0.025), room.C_IRON)
			fence += 0.6
	for z: float in [-4.0, 4.0]:
		room._box(tool, Vector3(-16.04, room.YARD_Y, z - 0.04), Vector3(-15.96, room.YARD_Y + 2.2, z + 0.04), room.C_IRON)
	room._box(tool, Vector3(-16.01, room.YARD_Y + 2.1, -4.0), Vector3(-15.99, room.YARD_Y + 2.12, 4.0), room.C_IRON)
	room._commit("Outside", tool, room.outside_material)
	# Washing on the line, and the trees: cut-outs (the visual lab's paper).
	var whites: Array[Color] = [Color(0.95, 0.94, 0.9), Color(0.7, 0.78, 0.88), Color(0.94, 0.86, 0.72)]
	for index in 5:
		var texture = room.Art.shirt(whites[index % whites.size()], 60 + index)
		var material = room.Kit.textured_paper(texture, Vector2(0.7, 0.7), 40.0 + index, 0.0)
		var where = Transform3D(Basis(Vector3.UP, -PI * 0.5), Vector3(-16.0, room.YARD_Y + 1.78, -3.0 + index * 1.5))
		room.Kit.sheet(room, "Washing%d" % index, Vector2(0.7, 0.7), where, material)
	var trees: Array = [
		[Vector3(-13.0, room.YARD_Y, -8.6), -PI * 0.5], [Vector3(-11.5, room.YARD_Y, 7.2), -PI * 0.5],
		[Vector3(13.6, room.YARD_Y, -8.0), PI * 0.5], [Vector3(14.2, room.YARD_Y, 12.0), PI * 0.5],
		[Vector3(15.0, room.YARD_Y, 2.0), PI * 0.5],
	]
	for index in trees.size():
		var entry: Array = trees[index]
		var texture = room.Art.tree(Color(0.32, 0.46, 0.34), 70 + index)
		var material = room.Kit.textured_paper(texture, Vector2(4.0, 6.0), 50.0 + index, 0.0)
		var base: Vector3 = entry[0]
		var where = Transform3D(Basis(Vector3.UP, float(entry[1])), base + Vector3(0.0, 3.0, 0.0))
		room.Kit.sheet(room, "Tree%d" % index, Vector2(4.0, 6.0), where, material)
	# Colliders: the corridor's rail and ends, the stair well, the yard's ground and
	# bounds, the building's face below the windows.
	room._solid("CorridorRail", Vector3(rail_x - 0.1, 0.0, room.CORRIDOR_MIN.y), Vector3(room.CORRIDOR_MAX.x + 0.2, 1.2, room.CORRIDOR_MAX.y))
	room._solid("CorridorNeighbourWall", Vector3(room.ROOM_MAX.x, 0.0, room.ROOM_MAX.y), Vector3(room.ROOM_MAX.x + room.WALL, room.WALL_HEIGHT, room.CORRIDOR_MAX.y))
	room._solid("CorridorStairWall", Vector3(room.ROOM_MAX.x, 0.0, room.CORRIDOR_MIN.y), Vector3(room.ROOM_MAX.x + room.WALL, room.WALL_HEIGHT, room.ROOM_MIN.y))
	room._solid("CorridorSouthEnd", Vector3(room.ROOM_MAX.x, 0.0, room.CORRIDOR_MAX.y), Vector3(room.CORRIDOR_MAX.x, room.WALL_HEIGHT, room.CORRIDOR_MAX.y + room.WALL))
	room._solid("CorridorNorthEnd", Vector3(room.ROOM_MAX.x, 0.0, room.CORRIDOR_MIN.y - room.WALL), Vector3(room.CORRIDOR_MAX.x, room.WALL_HEIGHT, room.CORRIDOR_MIN.y))
	room._solid("StairWell", Vector3(room.STAIR_MIN.x + 0.2, 0.0, room.STAIR_MIN.y), Vector3(room.STAIR_MAX.x + 0.05, 1.1, room.STAIR_MAX.y + 0.05))
	room._solid("YardGround", Vector3(-24.0, room.YARD_Y - 0.4, -14.0), Vector3(x0, room.YARD_Y, 16.0))
	room._solid("YardFarWall", Vector3(room.YARD_MIN.x - 0.3, room.YARD_Y, room.YARD_MIN.y), Vector3(room.YARD_MIN.x, room.YARD_Y + 1.3, room.YARD_MAX.y))
	room._solid("YardFenceNorth", Vector3(room.YARD_MIN.x, room.YARD_Y, room.YARD_MIN.y - 0.1), Vector3(x0, room.YARD_Y + 1.2, room.YARD_MIN.y))
	room._solid("YardFenceSouth", Vector3(room.YARD_MIN.x, room.YARD_Y, room.YARD_MAX.y), Vector3(x0, room.YARD_Y + 1.2, room.YARD_MAX.y + 0.1))
	room._solid("Facade", Vector3(x0 - 0.02, room.YARD_Y, room.YARD_MIN.y - 0.1), Vector3(x0, 0.0, room.YARD_MAX.y + 0.1))
	room._solid("WashingPosts", Vector3(-16.08, room.YARD_Y, -4.1), Vector3(-15.92, room.YARD_Y + 2.2, -3.9))
	room._solid("WashingPostsSouth", Vector3(-16.08, room.YARD_Y, 3.9), Vector3(-15.92, room.YARD_Y + 2.2, 4.1))


static func _build_furniture(room: Node3D) -> void:
	var tool = room.Kit.begin_field()
	for column: int in room.DESK_COLUMNS.size():
		for row: int in room.DESK_ROWS.size():
			var desk = Vector3(room.DESK_COLUMNS[column], 0.0, room.DESK_ROWS[row])
			_desk(room, tool, desk)
			_chair(room, tool, desk + Vector3(0.0, 0.0, room.CHAIR_BACK))
			room._solid("Desk%d%d" % [column, row], desk + Vector3(-0.6, 0.0, -0.275), desk + Vector3(0.6, 0.76, 0.275))
			var is_player = desk.is_equal_approx(room.PLAYER_DESK)
			if not is_player:
				var chair = desk + Vector3(0.0, 0.0, room.CHAIR_BACK)
				room._solid("Chair%d%d" % [column, row], chair + Vector3(-0.22, 0.0, -0.21), chair + Vector3(0.22, 0.9, 0.21))
	# The protagonist's schoolbag, on the hook at the side of his desk.
	var bag = room.PLAYER_DESK + Vector3(0.66, 0.0, 0.05)
	room._box(tool, bag + Vector3(-0.06, 0.3, -0.17), bag + Vector3(0.06, 0.64, 0.17), Color(0.42, 0.34, 0.24))
	room._box(tool, bag + Vector3(-0.07, 0.5, -0.17), bag + Vector3(0.07, 0.66, 0.17), Color(0.34, 0.27, 0.2))
	# A jar of bean sprouts on the front window's sill: the biology lesson's experiment.
	var sill = Vector3(room.ROOM_MIN.x + 0.08, room.FRONT_WINDOW.position.y, room.FRONT_WINDOW.position.x + 0.45)
	room._box(tool, sill + Vector3(-0.06, 0.0, -0.06), sill + Vector3(0.06, 0.15, 0.06), Color(0.72, 0.8, 0.76))
	for sprout in 3:
		var at = sill + Vector3(-0.02 + sprout * 0.02, 0.15, -0.02 + sprout * 0.015)
		room._box(tool, at + Vector3(-0.006, 0.0, -0.006), at + Vector3(0.006, 0.09 + sprout * 0.03, 0.006), Color(0.5, 0.66, 0.36))
	var instance = room._commit("Furniture", tool, room.room_material)
	instance.material_overlay = room.hull_material


static func _desk(room: Node3D, tool: SurfaceTool, desk: Vector3) -> void:
	room._box(tool, desk + Vector3(-0.6, 0.71, -0.275), desk + Vector3(0.6, 0.76, 0.275), room.C_DESK_TOP)
	room._box(tool, desk + Vector3(-0.56, 0.56, -0.25), desk + Vector3(0.56, 0.71, 0.2), room.C_DESK_BODY)
	for corner: Vector2 in [Vector2(-0.55, -0.23), Vector2(0.55, -0.23), Vector2(-0.55, 0.23), Vector2(0.55, 0.23)]:
		var at = desk + Vector3(corner.x, 0.0, corner.y)
		room._box(tool, at + Vector3(-0.02, 0.0, -0.02), at + Vector3(0.02, 0.71, 0.02), room.C_IRON)


static func _chair(room: Node3D, tool: SurfaceTool, chair: Vector3) -> void:
	room._box(tool, chair + Vector3(-0.21, 0.43, -0.2), chair + Vector3(0.21, 0.47, 0.2), room.C_CHAIR)
	room._box(tool, chair + Vector3(-0.21, 0.62, 0.17), chair + Vector3(0.21, 0.86, 0.2), room.C_CHAIR)
	for corner: Vector2 in [Vector2(-0.18, -0.17), Vector2(0.18, -0.17), Vector2(-0.18, 0.18), Vector2(0.18, 0.18)]:
		var at = chair + Vector3(corner.x, 0.0, corner.y)
		room._box(tool, at + Vector3(-0.015, 0.0, -0.015), at + Vector3(0.015, 0.45, 0.015), room.C_IRON)
	room._box(tool, chair + Vector3(-0.2, 0.45, 0.17), chair + Vector3(-0.17, 0.86, 0.2), room.C_IRON)
	room._box(tool, chair + Vector3(0.17, 0.45, 0.17), chair + Vector3(0.2, 0.86, 0.2), room.C_IRON)


static func _build_ink(room: Node3D) -> void:
	var rng = RandomNumberGenerator.new()
	rng.seed = 2026
	var tool = room.Kit.begin_field()
	var w = 0.03
	var h = room.WALL_HEIGHT
	# The room's corners and the ceiling's edges, drawn on the inside: the closed room is
	# still a drawing.
	var ix0 = room.ROOM_MIN.x + 0.01
	var ix1 = room.ROOM_MAX.x - 0.01
	var iz0 = room.ROOM_MIN.y + 0.01
	var iz1 = room.ROOM_MAX.y - 0.01
	var top = h - 0.01
	room._ink_line(tool, Vector3(ix1, top, iz0), Vector3(ix1, top, iz1), w, rng)
	room._ink_line(tool, Vector3(ix0, top, iz1), Vector3(ix1, top, iz1), w, rng)
	for corner: Vector2 in [Vector2(ix0, iz0), Vector2(ix1, iz0), Vector2(ix0, iz1), Vector2(ix1, iz1)]:
		room._ink_line(tool, Vector3(corner.x, 0.0, corner.y), Vector3(corner.x, top, corner.y), w, rng)
	# Door frames, on the inside of the east wall.
	for door_z: float in [room.FRONT_DOOR_Z, room.REAR_DOOR_Z]:
		var a = door_z - room.DOOR_WIDTH * 0.5
		var b = door_z + room.DOOR_WIDTH * 0.5
		var fx = room.ROOM_MAX.x - 0.012
		room._ink_line(tool, Vector3(fx, 0.0, a), Vector3(fx, room.DOOR_HEIGHT + 0.05, a), w, rng)
		room._ink_line(tool, Vector3(fx, 0.0, b), Vector3(fx, room.DOOR_HEIGHT + 0.05, b), w, rng)
		room._ink_line(tool, Vector3(fx, room.DOOR_HEIGHT + 0.05, a), Vector3(fx, room.DOOR_HEIGHT + 0.05, b), w, rng)
	# The real walls' top edges, and the window and opening frames.
	room._ink_line(tool, Vector3(ix0, top, iz0), Vector3(ix1, top, iz0), 0.02, rng)
	room._ink_line(tool, Vector3(ix0, top, iz0), Vector3(ix0, top, iz1), 0.02, rng)
	for rect: Rect2 in [room.FRONT_WINDOW, room.BACK_OPENING]:
		var x = room.ROOM_MIN.x + 0.005
		room._ink_line(tool, Vector3(x, rect.position.y, rect.position.x), Vector3(x, rect.end.y, rect.position.x), 0.025, rng)
		room._ink_line(tool, Vector3(x, rect.position.y, rect.end.x), Vector3(x, rect.end.y, rect.end.x), 0.025, rng)
		room._ink_line(tool, Vector3(x, rect.end.y, rect.position.x), Vector3(x, rect.end.y, rect.end.x), 0.025, rng)
		room._ink_line(tool, Vector3(x, rect.position.y, rect.position.x), Vector3(x, rect.position.y, rect.end.x), 0.025, rng)
	# The front window's cross bar.
	var mid = room.FRONT_WINDOW.position.x + room.FRONT_WINDOW.size.x * 0.5
	room._ink_line(tool, Vector3(room.ROOM_MIN.x - 0.1, room.FRONT_WINDOW.position.y, mid), Vector3(room.ROOM_MIN.x - 0.1, room.FRONT_WINDOW.end.y, mid), 0.035, rng)
	# The platform's lip.
	room._ink_line(tool, Vector3(room.PLATFORM_MIN.x, room.PLATFORM_HEIGHT + 0.005, room.PLATFORM_MAX.y),
		Vector3(room.PLATFORM_MAX.x, room.PLATFORM_HEIGHT + 0.005, room.PLATFORM_MAX.y), 0.02, rng)
	var instance = room._commit("Ink", tool, room.ink_material)
	instance.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	# The window shows a picture of outside, not outside: one-sided, seen only from in.
	var view = _window_view_texture(room)
	var pane = StandardMaterial3D.new()
	pane.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	pane.albedo_texture = view
	pane.cull_mode = BaseMaterial3D.CULL_BACK
	var centre = Vector3(room.ROOM_MIN.x - 0.11, room.FRONT_WINDOW.position.y + room.FRONT_WINDOW.size.y * 0.5, mid)
	var sheet = room.Kit.sheet(room, "WindowView", Vector2(room.FRONT_WINDOW.size.x, room.FRONT_WINDOW.size.y),
		Transform3D(Basis(Vector3.UP, PI * 0.5), centre), pane)
	sheet.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF


## The ordinary view through the front window: pale sky, the yard's low wall, the washing.
static func _window_view_texture(room: Node3D) -> ImageTexture:
	var rng = RandomNumberGenerator.new()
	rng.seed = 9
	var image = Image.create_empty(300, 260, false, Image.FORMAT_RGBA8)
	for row in 260:
		var t = float(row) / 260.0
		image.fill_rect(Rect2i(0, row, 300, 1), Color(0.74, 0.82, 0.88).lerp(Color(0.9, 0.88, 0.8), t))
	image.fill_rect(Rect2i(0, 170, 300, 90), room.C_YARD)
	image.fill_rect(Rect2i(0, 150, 300, 26), room.C_BRICK)
	room.Kit.stroke(image, Vector2(20, 96), Vector2(280, 104), 2.0, room.C_IRON, rng)
	for index in 4:
		var x = 40.0 + index * 62.0
		var shirt = PackedVector2Array([
			Vector2(x, 100), Vector2(x + 34, 101), Vector2(x + 44, 112), Vector2(x + 36, 118),
			Vector2(x + 34, 146), Vector2(x, 146), Vector2(x, 118), Vector2(x - 8, 112)
		])
		var colours: Array[Color] = [Color(0.96, 0.95, 0.9), Color(0.7, 0.78, 0.88)]
		room.Kit.fill_polygon(image, shirt, colours[index % 2], rng)
	image.generate_mipmaps()
	return ImageTexture.create_from_image(image)
