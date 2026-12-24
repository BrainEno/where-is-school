extends RefCounted
## Shot selection, framing margin, and register/lighting direction split out of biology_classroom.gd (issue #349).

## The shot the zones give for `point` (the protagonist's feet), holding the current one
## while he is still inside its hold area and its frame.
static func shot_for(host: Node3D, point: Vector3) -> StringName:
	var current: StringName = host.camera.get("shot")
	if host.SHOTS.has(current) and _holds(host, current, point):
		return current
	var zoned = _zone_shot(host, point)
	if frame_margin(host, zoned, point) >= host.FRAME_MARGIN:
		return zoned
	# Nowhere a zone has thought of (a doorway, the stairs): the shot of this space that
	# frames him best.
	var space = _space_at(host, point)
	var best = zoned
	var best_margin = -INF
	for shot: StringName in host.SHOTS:
		if host.SHOTS[shot][2] != space or shot == &"seated" or shot == &"lectern_close" or shot == &"bell":
			continue
		var margin = frame_margin(host, shot, point)
		if margin > best_margin:
			best_margin = margin
			best = shot
	return best


## Where each zone's shot takes over (enter) and how far it holds (hold, a little wider):
## the gap between the two keeps the camera from swapping back and forth on a line.
static func _zone_shot(host: Node3D, point: Vector3) -> StringName:
	if host.Room.is_in_yard(point):
		return &"yard_far" if point.x < -13.5 else &"yard"
	if host.Room.is_in_corridor(point):
		return &"corridor_south" if point.z > 6.0 else &"corridor"
	if host.seated:
		return &"seated"
	if point.x <= -4.4 and point.z >= 0.2:
		return &"curtain"
	if point.x <= -2.2 and point.z <= -0.9:
		return &"lectern"
	if point.x >= 4.0:
		return &"east"
	if point.z >= 2.6:
		return &"rear"
	return &"classroom"


static func _holds(host: Node3D, shot: StringName, point: Vector3) -> bool:
	if host.SHOTS[shot][2] != _space_at(host, point):
		return false
	if host.seated != (shot == &"seated"):
		return false
	if frame_margin(host, shot, point) < host.FRAME_MARGIN:
		return false
	match shot:
		&"seated":
			return host.seated
		&"lectern_close":
			return host._observing
		&"bell":
			return host._story_shot == &"bell"
		&"curtain":
			return point.x <= -4.0 and point.z >= -0.1
		&"lectern":
			return point.x <= -1.7 and point.z <= -0.4
		&"east":
			return point.x >= 3.6
		&"rear":
			return point.z >= 2.3 and point.x > -4.4 and point.x < 4.3
		&"classroom":
			return point.x <= 4.15 and point.z <= 2.7 and not (point.x <= -4.4 and point.z >= 0.2) \
				and not (point.x <= -2.2 and point.z <= -0.9)
		&"corridor":
			return point.z <= 6.6
		&"corridor_south":
			return point.z >= 5.2
		&"yard":
			return point.x >= -14.2
		&"yard_far":
			return point.x <= -12.5
	return false


static func _space_at(host: Node3D, point: Vector3) -> StringName:
	if host.Room.is_in_yard(point):
		return &"yard"
	if host.Room.is_in_corridor(point):
		return &"corridor"
	return &"room"


## How far inside `shot`'s frame the protagonist standing at `feet` is: 1 = the centre,
## 0 = touching the edge, negative = (partly) out. Feet and head both count.
static func frame_margin(host: Node3D, shot: StringName, feet: Vector3) -> float:
	if not host.SHOTS.has(shot):
		return -1.0
	var entry: Array = host.SHOTS[shot]
	var eye: Vector3 = entry[0]
	var look: Vector3 = entry[1]
	var view = Basis.looking_at(look - eye, Vector3.UP).inverse()
	var tan_y = tan(deg_to_rad(host.camera.fov * 0.5))
	var size = host.get_viewport().get_visible_rect().size
	var aspect = size.x / size.y if size.y > 0.0 and size.x > 0.0 else 16.0 / 9.0
	var worst = 1.0
	for height: float in [0.05, 1.75]:
		var local = view * (feet + Vector3(0.0, height, 0.0) - eye)
		var depth = -local.z
		if depth < 0.2:
			return -1.0
		var x = local.x / (depth * tan_y * aspect)
		var y = local.y / (depth * tan_y)
		worst = minf(worst, 1.0 - maxf(absf(x), absf(y)))
	return worst


static func _lectern_nearness(host: Node3D) -> float:
	var feet = host.visitor.global_position
	var distance = Vector2(feet.x - host.Room.LECTERN.x, feet.z - host.Room.LECTERN.z).length()
	return clampf(1.0 - (distance - 1.3) / 3.2, 0.0, 1.0)


static func _b_target(host: Node3D) -> float:
	if host._forced_b >= 0.0:
		return host._forced_b
	var feet = host.visitor.global_position
	if not host.Room.is_inside_room(feet):
		return 0.0
	var near = _lectern_nearness(host)
	match host.beat:
		host.LESSON:
			return 0.55 + 0.45 * near
		host.BELL:
			return 0.12 * near
		_:
			return 0.35 * near


static func _dull_target(host: Node3D) -> float:
	return 1.0 if host.beat == host.BELL else 0.0


static func _focus_target(host: Node3D) -> float:
	return 1.0 if host.seated and host.beat == host.WAKE else 0.0


static func _outside_target(host: Node3D) -> float:
	var feet = host.visitor.global_position
	return 1.0 if host.Room.is_in_corridor(feet) or host.Room.is_in_yard(feet) else 0.0


static func _apply_registers(host: Node3D) -> void:
	var materials: Array[ShaderMaterial] = host.room.get("register_materials")
	for material: ShaderMaterial in materials:
		material.set_shader_parameter("chill", host.b_weight * 0.85)
		material.set_shader_parameter("dull", host.dull * 0.6)
		material.set_shader_parameter("focus_amount", host.focus * 0.85)
	var warm = Color(1.0, 0.86, 0.66)
	var cold = Color(0.72, 0.8, 1.0)
	var fluorescent = Color(0.94, 0.98, 0.95)
	host.sun.light_color = warm.lerp(cold, host.b_weight).lerp(fluorescent, host.dull * 0.6)
	# Outside is daylight, not glare: the yard's pale ground needs less light than the room.
	host.sun.light_energy = lerpf(lerpf(1.35, 0.95, host.b_weight), 0.9, host.outside)
	var environment = host.world_environment.environment
	var inside_ambient = Color(0.44, 0.38, 0.52).lerp(Color(0.22, 0.26, 0.44), host.b_weight)
	inside_ambient = inside_ambient.lerp(Color(0.5, 0.52, 0.5), host.dull)
	environment.ambient_light_color = inside_ambient.lerp(Color(0.4, 0.44, 0.52), host.outside)
	var inside_background = Color(0.11, 0.09, 0.15).lerp(Color(0.05, 0.06, 0.12), host.b_weight)
	inside_background = inside_background.lerp(Color(0.16, 0.17, 0.16), host.dull)
	environment.background_color = inside_background.lerp(Color(0.72, 0.8, 0.86), host.outside)
	var b_shadow = host.room.get("b_shadow") as MeshInstance3D
	host.Room.set_mark_amount(b_shadow, smoothstep(0.12, 0.85, host.b_weight))
	host.Room.set_mark_amount(host.room.get("square_shadow") as MeshInstance3D, (host.b_weight - 0.45) / 0.45)
	host.Room.set_mark_opacity(host.room.get("chalk_overlay") as MeshInstance3D, 0.22 + 0.55 * host.b_weight)
	host.room.call("set_lectern_stretch", (host.b_weight - 0.3) / 0.6)
	if host._intrusion != null:
		host._intrusion.scale = Vector2.ONE * clampf((host.b_weight - 0.2) / 0.7, 0.0, 1.0)
		host._intrusion.visible = host._intrusion.scale.x > 0.01
		host._dialogue.modulate = Color.WHITE.lerp(Color(0.78, 0.84, 1.0), host.b_weight)


static func _update_lamps(host: Node3D, delta: float) -> void:
	var target = 1.0 if host.beat == host.BELL else 0.0
	if target > 0.0 and host.lamp_level < 1.0:
		# Fluorescent tubes do not fade up: they catch, fail, and catch.
		host._flicker += delta
		host.lamp_level = minf(1.0, host._flicker / 1.1)
		var shown = host.lamp_level if fmod(host._flicker, 0.23) > 0.08 or host.lamp_level >= 1.0 else 0.15
		host.room.call("set_lamps", shown)
	elif target <= 0.0:
		host._flicker = 0.0
		host.lamp_level = 0.0
		host.room.call("set_lamps", 0.0)
	else:
		host.room.call("set_lamps", 1.0)


## Gives the camera the shot it should have now: a story moment's, or the zones'. Same
## space: a glide (or a cut if `instant`); another space: a cut behind a dip to dark.
static func _direct(host: Node3D, instant: bool) -> void:
	var feet = host.visitor.global_position
	var wanted = host._story_shot
	if wanted != &"" and host.SHOTS.has(wanted) and host.SHOTS[wanted][2] != _space_at(host, feet):
		host._observing = false
		wanted = &""
	if wanted == &"" or not host.SHOTS.has(wanted) or frame_margin(host, wanted, feet) < host.FRAME_MARGIN:
		if wanted != &"lectern_close" or not host._observing:
			host._story_shot = &""
			wanted = shot_for(host, feet)
	var current: StringName = host.camera.get("shot")
	if wanted == current and not instant:
		return
	var entry: Array = host.SHOTS[wanted]
	var from_space: StringName = &""
	if host.SHOTS.has(current):
		from_space = host.SHOTS[current][2]
	if instant:
		host.camera.call("frame", wanted, entry[0], entry[1], true)
	elif from_space != entry[2] or not _glides_to(host, wanted):
		_dip_cut(host, wanted)
		return
	else:
		host.camera.call("frame", wanted, entry[0], entry[1], false)
	host.visitor.set("view_yaw", float(host.camera.call("view_yaw")))


## A glide only between shots that look roughly the same way from not too far apart: a
## reverse angle is a cut (a swing of 150 degrees through the room is what makes people
## dizzy), and so is anything through a wall.
static func _glides_to(host: Node3D, shot: StringName) -> bool:
	var target: Transform3D = host.camera.call("target_transform")
	var entry: Array = host.SHOTS[shot]
	var eye: Vector3 = entry[0]
	var look: Vector3 = entry[1]
	var forward = (look - eye).normalized()
	var current = -target.basis.z
	return forward.dot(current) > cos(deg_to_rad(host.GLIDE_MAX_TURN)) and eye.distance_to(target.origin) < host.GLIDE_MAX_TRAVEL


static func _dip_cut(host: Node3D, shot: StringName) -> void:
	if host._dipping:
		return
	host._dipping = true
	await host._fade_to(0.92, host.DIP_OUT)
	var entry: Array = host.SHOTS[shot]
	host.camera.call("frame", shot, entry[0], entry[1], true)
	host.visitor.set("view_yaw", float(host.camera.call("view_yaw")))
	await host._fade_to(0.0, host.DIP_IN)
	host._dipping = false


## Back to the start: seated at the desk, beat 1, curtain shut, door shut, Q at home.
static func reset_experiment(host: Node3D) -> void:
	host.locked = false
	host._observing = false
	host._authored = false
	host._story_shot = &""
	host.curtain_open = false
	host.searched = false
	host.door_open = false
	host._curtain_amount = 0.0
	host._door_amount = 0.0
	host._book_amount = 0.0
	host._ring_amount = 0.0
	host._ring_drawing = false
	host._bell_timer = -1.0
	host._forced_b = -1.0
	host.room.call("set_curtain_open", 0.0)
	host.room.call("set_door_open", 0.0)
	(host.room.get("ring_mark") as Node3D).visible = false
	(host.room.get("blank_sheet") as Node3D).visible = true
	host.paper.call("set_paper", false, true)
	host._remove_n()
	host.beat = host.WAKE
	host._sync_projector()
	host.q.call("set_place_instant", host.QPresence.Place.HOME)
	host.room.call("set_clock", 10, 52)
	host._sit_down(true)
	host.focus = 1.0
	host.snap_registers()
	host._say("", "")


static func sample_performance(host: Node3D, frames: int = 30) -> Dictionary:
	var draw_calls = 0.0
	var primitives = 0.0
	var objects = 0.0
	var frame_ms = 0.0
	var worst_ms = 0.0
	var tree = host.get_tree()
	await tree.process_frame
	var last = Time.get_ticks_usec()
	for _frame in frames:
		await tree.process_frame
		var now = Time.get_ticks_usec()
		var elapsed = float(now - last) / 1000.0
		last = now
		frame_ms += elapsed
		worst_ms = maxf(worst_ms, elapsed)
		draw_calls += Performance.get_monitor(Performance.RENDER_TOTAL_DRAW_CALLS_IN_FRAME)
		primitives += Performance.get_monitor(Performance.RENDER_TOTAL_PRIMITIVES_IN_FRAME)
		objects += Performance.get_monitor(Performance.RENDER_TOTAL_OBJECTS_IN_FRAME)
	var count = float(maxi(frames, 1))
	return {
		"renderer": RenderingServer.get_current_rendering_method(),
		"draw_calls": snappedf(draw_calls / count, 0.1),
		"primitives": int(primitives / count),
		"objects": snappedf(objects / count, 0.1),
		"frame_ms": snappedf(frame_ms / count, 0.01),
		"worst_ms": snappedf(worst_ms, 0.01),
		"video_mem_mib": snappedf(Performance.get_monitor(Performance.RENDER_VIDEO_MEM_USED) / 1048576.0, 0.1),
		"texture_mem_mib": snappedf(Performance.get_monitor(Performance.RENDER_TEXTURE_MEM_USED) / 1048576.0, 0.1),
		"generated_texture_kib": int((host.Art.generated_bytes() + host.Kit.generated_bytes() + host.Classmates.generated_bytes()) / 1024),
		"paper": bool(host.paper.call("is_on")),
		"beat": host.beat,
	}
