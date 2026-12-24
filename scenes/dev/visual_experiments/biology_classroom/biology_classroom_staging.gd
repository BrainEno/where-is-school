extends RefCounted
## Interactions, seating, fall, bell, and N-actor staging split out of biology_classroom.gd (issue #349).

## What Space would do here, as a key and a prompt; empty key = nothing.
static func current_interaction(host: Node3D) -> Array:
	var feet = host.visitor.global_position
	if host.seated:
		return [&"", "移动键 站起来"]
	if host.Room.is_in_yard(feet):
		if _flat_distance(host, feet, host.YARD_DOOR_FEET) < 2.0:
			return [&"stair_up", "空格 上楼，回到走廊"]
		return [&"", ""]
	if host.Room.is_in_corridor(feet):
		if _flat_distance(host, feet, host.Room.door_centre()) < host.INTERACT_RADIUS:
			return [&"door", "空格 关门" if host.door_open else "空格 开门"]
		if feet.z < -4.0:
			return [&"stair_down", "空格 下楼，去操场"]
		if absf(feet.z - host.Room.NEIGHBOUR_DOOR_Z) < 1.2:
			return [&"neighbour", "空格 看看旁边的班"]
		return [&"", ""]
	if host._n_standing and _flat_distance(host, feet, host._n.global_position) < 1.8:
		return [&"n", "空格 问 N 关于 B"]
	if _flat_distance(host, feet, host.q.global_position) < 1.6:
		return [&"q", "空格 和 Q 说话"]
	if _flat_distance(host, feet, host.Room.door_centre()) < host.INTERACT_RADIUS:
		return [&"door", "空格 关门" if host.door_open else "空格 开门"]
	if _near_opening(host, 2.2):
		return [&"curtain", "空格 探身出去" if host.curtain_open else "空格 拉开窗帘"]
	if _flat_distance(host, feet, host.Room.LECTERN) < 1.9:
		return [&"lectern", "空格 离开讲台" if host._observing else "空格 看讲台"]
	if _flat_distance(host, feet, host.Room.seat_feet(host.Room.PLAYER_DESK)) < 1.1:
		if host.beat == host.NO_BOOK and not host.searched:
			return [&"search", "空格 翻书桌和书包"]
		return [&"sit", "空格 坐下"]
	return [&"", ""]


static func _interact(host: Node3D) -> void:
	var action: StringName = current_interaction(host)[0]
	match action:
		&"q":
			_talk_to_q(host)
		&"n":
			host._say("N", "［占位］问起 B，N 答得含糊：他也不清楚，只说这节课自由活动。")
		&"door":
			host.open_door(not host.door_open)
		&"curtain":
			if host.curtain_open:
				_fall(host)
			else:
				host.open_curtain(false)
		&"lectern":
			_observe_lectern(host)
		&"search":
			host.search_desk()
		&"sit":
			_sit_down(host, false)
		&"stair_down":
			_travel(host, host.YARD_DOOR_FEET + Vector3(-0.8, 0.0, 0.0), host.YARD_DOOR_FEET + Vector3(-4.0, 0.0, 0.0))
		&"stair_up":
			_travel(host, host.CORRIDOR_ARRIVAL, host.CORRIDOR_ARRIVAL + Vector3(0.0, 0.0, 2.0))
		&"neighbour":
			host._say("旁边的班", "［占位］门关着。去要课本的那一段，留给后续剧情。")


static func _talk_to_q(host: Node3D) -> void:
	if host.beat == host.BELL:
		host._say("Q", "［占位］自由活动。Q 坐在自己的位子上，没有跟来。")
		return
	host.show_note_for_beat()
	if host.beat == host.WAKE:
		host.set_beat(host.LESSON)
	elif host.beat == host.LESSON:
		host.set_beat(host.NO_BOOK)


static func _observe_lectern(host: Node3D) -> void:
	if host._observing:
		host._observing = false
		host._story_shot = &""
		host._direct(false)
		return
	host._observing = true
	host._story_shot = &"lectern_close"
	host._direct(false)
	host._say("讲台", "三角尺（裂过，用胶带缠着），点名册和一支红笔，粉笔盒，靠在一边的教杆。")


static func _near_opening(host: Node3D, distance: float) -> bool:
	var feet = host.visitor.global_position
	return host.Room.is_inside_room(feet) and _flat_distance(host, feet, host.Room.opening_centre()) < distance


static func _flat_distance(host: Node3D, a: Vector3, b: Vector3) -> float:
	return Vector2(a.x - b.x, a.z - b.z).length()


static func _place_ring(host: Node3D) -> void:
	var ring = host.room.get("ring_mark") as MeshInstance3D
	var feet = host.visitor.global_position
	ring.global_position = Vector3(feet.x, feet.y + 0.008, feet.z)
	ring.visible = true
	host._ring_amount = 0.0
	host.Room.set_mark_amount(ring, 0.0)


static func _sit_down(host: Node3D, instant: bool) -> void:
	var feet = host.Room.seat_feet(host.Room.PLAYER_DESK)
	host._observing = false
	host._story_shot = &""
	host.visitor.call("place", feet, feet + Vector3(0.0, 0.0, -2.0))
	host.visitor.set_physics_process(false)
	host.seated = true
	var visual = host.visitor.get("visual") as Node3D
	visual.rotation_degrees.x = host.SLUMP_DEGREES
	var character = host.visitor.call("character") as Node3D
	if character != null and character.has_method("set_seated"):
		character.call("set_seated", true)
	host._direct(instant)
	if not instant:
		host.focus = maxf(host.focus, 0.5)


static func _stand_up(host: Node3D, instant: bool) -> void:
	if not host.seated:
		return
	host.seated = false
	var visual = host.visitor.get("visual") as Node3D
	var character = host.visitor.call("character") as Node3D
	if character != null and character.has_method("set_seated"):
		character.call("set_seated", false)
	if instant:
		visual.rotation_degrees.x = 0.0
		host.visitor.set_physics_process(true)
		return
	host.locked = true
	if character != null and character.has_method("play_action"):
		character.call("play_action", "get_up", host.GET_UP_SECONDS)
	var tween = host.create_tween()
	tween.tween_property(visual, "rotation_degrees:x", 0.0, host.GET_UP_SECONDS)
	await tween.finished
	host.visitor.set_physics_process(true)
	host.locked = false
	host._direct(false)


static func _fall(host: Node3D) -> void:
	host.locked = true
	host.falls += 1
	host.visitor.set_physics_process(false)
	host.visitor.call("stop_gliding")
	var visual = host.visitor.get("visual") as Node3D
	var feet = host.visitor.global_position
	var toward = host.Room.opening_centre() - feet
	toward.y = 0.0
	var yaw = atan2(toward.x, toward.z)
	visual.rotation = Vector3(0.0, yaw, 0.0)
	var forward = Vector3(sin(yaw), 0.0, cos(yaw))
	var distance = toward.length()
	var rest = visual.position
	var lean_reach = clampf(distance - 0.45, 0.3, 1.1)
	var lean = host.create_tween()
	lean.set_parallel(true)
	lean.set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_IN_OUT)
	lean.tween_property(visual, "rotation_degrees:x", host.LEAN_DEGREES, host.LEAN_SECONDS)
	lean.tween_property(visual, "position", rest + Vector3(0.0, 0.3, 0.0) + forward * lean_reach, host.LEAN_SECONDS)
	await lean.finished
	# The blank gives way: the sheet is gone, the paper lifts, and he drops into colour.
	(host.room.get("blank_sheet") as Node3D).visible = false
	host.paper.call("set_paper", false)
	var drop = host.create_tween()
	drop.set_parallel(true)
	drop.set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_IN)
	drop.tween_property(visual, "rotation_degrees:x", host.DROP_DEGREES, host.DROP_SECONDS)
	drop.tween_property(visual, "position", rest + Vector3(0.0, -host.DROP_DEPTH, 0.0) + forward * (distance + 0.6), host.DROP_SECONDS)
	await _fade_to(host, 1.0, 0.6)
	host.paper.call("set_paper", false, true)
	visual.rotation = Vector3.ZERO
	visual.position = rest
	(host.room.get("blank_sheet") as Node3D).visible = true
	host._story_shot = &""
	host.visitor.call("place", host.Room.LANDING, host.Room.LANDING + Vector3(-3.0, 0.0, 0.0))
	host._direct(true)
	var character = host.visitor.call("character") as Node3D
	if character != null and character.has_method("set_seated"):
		character.call("set_seated", true)
		character.call("set_seated", false)
		character.call("play_action", "get_up", host.GET_UP_SECONDS)
	await _fade_to(host, 0.0, 0.9)
	host.visitor.set_physics_process(true)
	host.locked = false


## Stairs: the screen goes dark, and you are at the other end.
static func _travel(host: Node3D, feet: Vector3, target: Vector3) -> void:
	host.locked = true
	await _fade_to(host, 1.0, 0.45)
	host.visitor.call("place", feet, target)
	host._direct(true)
	await _fade_to(host, 0.0, 0.55)
	host.locked = false


static func _fade_to(host: Node3D, alpha: float, seconds: float) -> void:
	var tween = host.create_tween()
	tween.tween_property(host._fade, "color:a", alpha, seconds)
	await tween.finished


static func _start_bell(host: Node3D, instant: bool) -> void:
	host._say("", "［铃声］")
	host.q.call("go", host.QPresence.Place.SEAT)
	var clock = host.create_tween()
	clock.tween_method(host._set_clock_minutes, 52.0, 60.0, 0.01 if instant else 0.8)
	_remove_n(host)
	host._n = host.N_SCENE.instantiate() as Node3D
	host._n.name = "TeacherN"
	host.add_child(host._n)
	var body = AnimatableBody3D.new()
	body.name = "Body"
	body.sync_to_physics = false
	var shape = CollisionShape3D.new()
	var capsule = CapsuleShape3D.new()
	capsule.radius = 0.28
	capsule.height = 1.65
	shape.shape = capsule
	shape.position = Vector3(0.0, 0.83, 0.0)
	body.add_child(shape)
	host._n.add_child(body)
	if instant:
		host._n.position = host.N_SPOT
		_face_n(host, Vector3(0.0, 0.0, 1.0), 1.0)
		host._n_route.clear()
		host._n_standing = true
		host._say("N", "［占位］N 没有准备，说这节课自由活动。")
		return
	host._n.position = host.N_ROUTE[0]
	host._n_route = host.N_ROUTE.duplicate()
	host._n_route.remove_at(0)
	host._n_delay = 2.5
	host._n.visible = false
	host._n_standing = false


static func _set_clock_minutes(host: Node3D, minutes: float) -> void:
	var whole = int(round(minutes))
	if whole >= 60:
		host.room.call("set_clock", 11, 0)
	else:
		host.room.call("set_clock", 10, whole)


static func _remove_n(host: Node3D) -> void:
	if host._n != null and is_instance_valid(host._n):
		host._n.queue_free()
	host._n = null
	host._n_route.clear()
	host._n_standing = false
	if host._story_shot == &"bell":
		host._story_shot = &""


static func _update_n(host: Node3D, delta: float) -> void:
	if host._n == null or host._n_route.is_empty():
		return
	if host._n_delay > 0.0:
		host._n_delay -= delta
		if host._n_delay <= 0.0:
			host._n.visible = true
			host.door_open = true
			# A character's entrance: the camera takes the shot that sees the door and the
			# platform, if he is in the room to see it, and holds it while N walks in.
			if host.Room.is_inside_room(host.visitor.global_position) and not host.seated:
				host._story_shot = &"bell"
		return
	var goal: Vector3 = host._n_route[0]
	var to_goal = goal - host._n.position
	to_goal.y = 0.0
	var step = host.N_WALK_SPEED * delta
	var moved = to_goal
	if to_goal.length() <= step:
		host._n_route.remove_at(0)
	else:
		moved = to_goal.normalized() * step
	host._n.position += moved
	# Up the platform's ramp.
	if host._n.position.x < host.Room.PLATFORM_MAX.x:
		var onto = clampf((host.Room.PLATFORM_MAX.y + host.Room.RAMP - host._n.position.z) / host.Room.RAMP, 0.0, 1.0)
		host._n.position.y = host.Room.PLATFORM_HEIGHT * onto
	if moved.length() > 0.0001:
		_face_n(host, moved, clampf(6.0 * delta, 0.0, 1.0))
	if host._n.has_method("report_velocity"):
		host._n.call("report_velocity", moved / maxf(delta, 0.0001))
	if host._n_route.is_empty():
		if host._story_shot == &"bell":
			host._story_shot = &""
		if host._n.has_method("report_velocity"):
			host._n.call("report_velocity", Vector3.ZERO)
		host._n_standing = true
		_face_n(host, Vector3(0.3, 0.0, 1.0), 1.0)
		host._say("N", "［占位］N 没有准备，说这节课自由活动。")


## N's model looks down -Z: turn it half a turn further than Q or the protagonist.
static func _face_n(host: Node3D, direction: Vector3, weight: float) -> void:
	var angle = atan2(direction.x, direction.z) + PI
	host._n.rotation.y = lerp_angle(host._n.rotation.y, angle, weight)
