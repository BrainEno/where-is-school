extends RefCounted
## Environment and HUD builders split out of biology_classroom.gd (issue #349).

static func _build_environment(host: Node3D) -> void:
	var environment = Environment.new()
	environment.background_mode = Environment.BG_COLOR
	environment.background_color = Color(0.11, 0.09, 0.15)
	environment.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	environment.ambient_light_color = Color(0.44, 0.38, 0.52)
	environment.ambient_light_energy = 1.0
	environment.tonemap_mode = Environment.TONE_MAPPER_LINEAR
	host.world_environment.environment = environment
	# The sun comes from the west, through the window wall, 42 degrees up: the wall's
	# shadow covers the window side of the room, and the front window lays its patch
	# across the lectern.
	var elevation = deg_to_rad(42.0)
	var direction = Vector3(cos(elevation) * 0.96, -sin(elevation), cos(elevation) * 0.28).normalized()
	host.sun.global_transform = Transform3D(Basis.looking_at(direction, Vector3.UP), Vector3(0.0, 10.0, 0.0))
	host.sun.shadow_enabled = true
	host.sun.directional_shadow_max_distance = 40.0


static func _build_hud(host: Node3D) -> void:
	host._hud = CanvasLayer.new()
	host._hud.name = "HUD"
	host._hud.layer = 10
	host.add_child(host._hud)
	var panel = ColorRect.new()
	panel.name = "Panel"
	panel.color = Color(0.06, 0.05, 0.08, 0.78)
	panel.position = Vector2(12, 12)
	panel.size = Vector2(560, 132)
	panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	host._hud.add_child(panel)
	host._hud_text = Label.new()
	host._hud_text.name = "Text"
	host._hud_text.position = Vector2(12, 8)
	host._hud_text.size = Vector2(540, 120)
	host._hud_text.add_theme_font_size_override("font_size", 14)
	host._hud_text.add_theme_color_override("font_color", Color(0.94, 0.91, 0.82))
	panel.add_child(host._hud_text)
	host._prompt = Label.new()
	host._prompt.name = "Prompt"
	_anchor_bottom_centre(host, host._prompt, Vector2(520, 30), 206.0)
	host._prompt.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	host._prompt.add_theme_font_size_override("font_size", 18)
	host._prompt.add_theme_color_override("font_color", Color(0.98, 0.94, 0.84))
	host._prompt.add_theme_color_override("font_outline_color", Color(0.08, 0.06, 0.1))
	host._prompt.add_theme_constant_override("outline_size", 6)
	host._hud.add_child(host._prompt)
	# The dialogue strip: torn paper pinned along the bottom. The impression of B is an ink
	# wedge (the set square's corner) that pushes in over its top-left corner.
	host._dialogue = Control.new()
	host._dialogue.name = "Dialogue"
	_anchor_bottom_centre(host, host._dialogue, Vector2(640, 160), 172.0)
	host._dialogue.mouse_filter = Control.MOUSE_FILTER_IGNORE
	# Its own layer, above the paper and below the fade, and not hidden with the HUD: it is
	# part of what is being proposed, not a debugging aid.
	var stage = CanvasLayer.new()
	stage.name = "DialogueLayer"
	stage.layer = 9
	host.add_child(stage)
	stage.add_child(host._dialogue)
	var strip = TextureRect.new()
	strip.name = "Paper"
	strip.texture = host.Art.dialogue_paper()
	strip.size = Vector2(640, 160)
	strip.mouse_filter = Control.MOUSE_FILTER_IGNORE
	host._dialogue.add_child(strip)
	host._speaker = Label.new()
	host._speaker.name = "Speaker"
	host._speaker.position = Vector2(80, 22)
	host._speaker.size = Vector2(300, 26)
	host._speaker.add_theme_font_size_override("font_size", 17)
	host._speaker.add_theme_color_override("font_color", Color(0.3, 0.16, 0.2))
	host._dialogue.add_child(host._speaker)
	host._line = Label.new()
	host._line.name = "Line"
	host._line.position = Vector2(80, 52)
	host._line.size = Vector2(530, 80)
	host._line.autowrap_mode = TextServer.AUTOWRAP_ARBITRARY
	host._line.add_theme_font_size_override("font_size", 16)
	host._line.add_theme_color_override("font_color", Color(0.16, 0.14, 0.2))
	host._dialogue.add_child(host._line)
	var note = Label.new()
	note.name = "Note"
	note.position = Vector2(400, 128)
	note.size = Vector2(220, 20)
	note.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	note.add_theme_font_size_override("font_size", 11)
	note.add_theme_color_override("font_color", Color(0.45, 0.42, 0.44))
	note.text = "对白框位置示意 · 不是正式台词"
	host._dialogue.add_child(note)
	host._intrusion = Polygon2D.new()
	host._intrusion.name = "Intrusion"
	host._intrusion.color = Color(0.12, 0.1, 0.22, 0.92)
	host._intrusion.polygon = PackedVector2Array([Vector2(0, 0), Vector2(250, 0), Vector2(0, 120)])
	host._intrusion.position = Vector2(-18, -10)
	host._dialogue.add_child(host._intrusion)
	# The set square's own hole, drawn as a pale line inside the wedge.
	var hole = Line2D.new()
	hole.name = "Hole"
	hole.width = 2.0
	hole.default_color = Color(0.88, 0.83, 0.7, 0.8)
	hole.points = PackedVector2Array([
		Vector2(26, 18), Vector2(140, 18), Vector2(26, 74), Vector2(26, 18)
	])
	host._intrusion.add_child(hole)
	host._fade = ColorRect.new()
	host._fade.name = "Fade"
	host._fade.set_anchors_preset(Control.PRESET_FULL_RECT)
	host._fade.color = Color(0.03, 0.02, 0.05, 0.0)
	host._fade.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var curtain_layer = CanvasLayer.new()
	curtain_layer.name = "FadeLayer"
	curtain_layer.layer = 12
	host.add_child(curtain_layer)
	curtain_layer.add_child(host._fade)


static func _anchor_bottom_centre(host: Node3D, control: Control, size: Vector2, from_bottom: float) -> void:
	control.anchor_left = 0.5
	control.anchor_right = 0.5
	control.anchor_top = 1.0
	control.anchor_bottom = 1.0
	control.offset_left = -size.x * 0.5
	control.offset_right = size.x * 0.5
	control.offset_top = -from_bottom
	control.offset_bottom = -from_bottom + size.y


static func _say(host: Node3D, speaker: String, text: String) -> void:
	if host._speaker == null:
		return
	host._speaker.text = speaker
	host._line.text = text
	host._say_timer = 6.0 if not text.is_empty() else 0.0


static func _update_hud(host: Node3D, delta: float) -> void:
	if host._hud_text == null:
		return
	if host._say_timer > 0.0:
		host._say_timer -= delta
	var talking = host._say_timer > 0.0
	# The strip stays up while B presses on it, so the pressure can be seen, empty or not.
	host._dialogue.visible = talking or host.b_weight > 0.35
	if not talking:
		host._speaker.text = ""
		host._line.text = ""
	var interaction = host.current_interaction()
	host._prompt.text = "" if host.locked else String(interaction[1])
	var place = {
		&"yard": "操场", &"corridor": "走廊", &"lectern": "讲台旁", &"curtain": "窗帘旁",
		&"classroom": "教室",
	}
	var lines: Array[String] = [
		"生物课教室 · 重画实验      %s      位置：%s" % [
			String(host.BEAT_TITLES.get(host.beat, "")), String(place.get(host.current_zone(), "教室"))
		],
		"WASD 移动（按画面方向）   Shift 快走   镜头：%s（定点机位，不跟随）" % String(host.current_shot()),
		"空格 互动   1–4 切换剧情段   0 重新开始   M 纸面开关   H 隐藏界面",
		"B 的印象 %.2f   褪色 %.2f   纸面 %s   Q：%s" % [
			host.b_weight, host.dull, "开" if bool(host.paper.call("is_on")) else "关", _q_state_text(host)
		],
	]
	host._hud_text.text = "\n".join(lines)


static func _q_state_text(host: Node3D) -> String:
	var walking = bool(host.q.call("is_walking"))
	var names = {
		host.QPresence.Place.HOME: "在过道", host.QPresence.Place.WINDOW: "在窗边",
		host.QPresence.Place.THRESHOLD: "在门口（不出门）", host.QPresence.Place.SEAT: "在座位上",
	}
	var where: String = names.get(int(host.q.get("place")), "")
	return ("走向" if walking else "") + where
