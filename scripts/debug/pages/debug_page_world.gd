extends "res://scripts/debug/pages/debug_page_base.gd"
## The world as the running game sees it: where the player is, what is in front of them, which
## conversation would start, and what the story flags say.
##
## This is the state a bug report needs and that a screenshot cannot carry. The snapshot comes
## from `DebugWorldSnapshot`, the same code the evidence report and the recording report use, so
## the page, the mark and the clip cannot disagree about where the player was.
##
## Read-only, and refreshing is manual (a button, or entering the page): a panel that re-walks
## the world every frame is a panel that changes the thing it is measuring.

var _text: RichTextLabel
var _snapshot: Dictionary = {}


func _build() -> void:
	set_header("世界与状态")
	var row := row()
	row.add_child(button("重新读取", func() -> void: refresh()))
	row.add_child(button("标记问题（带这份快照）", func() -> void: _mark()))
	body().add_child(row)
	_text = RichTextLabel.new()
	_text.name = "Snapshot"
	_text.bbcode_enabled = false
	_text.fit_content = false
	_text.scroll_active = true
	_text.custom_minimum_size.y = 300.0
	_text.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_text.add_theme_color_override(&"default_color", Palette.TEXT)
	_text.add_theme_font_size_override(&"normal_font_size", MenuStyle.SMALL_SIZE)
	body().add_child(_text)


func page_entered() -> void:
	refresh()


func refresh() -> void:
	if mode == null:
		return
	_snapshot = mode.call("world_snapshot")
	_text.text = _format(_snapshot)
	set_footer("快照来自正在运行的场景，和截图、标记、录制报告是同一份。")


func _format(snapshot: Dictionary) -> String:
	if snapshot.is_empty():
		return "没有正在运行的世界。"
	var lines: Array[String] = []
	lines.append("房间：%s（%s）" % [
		String(snapshot.get("location_id", "")), String(snapshot.get("location_name", "")),
	])
	var player: Dictionary = snapshot.get("player", {})
	if not player.is_empty():
		lines.append("玩家：位置 %s · 朝向 %.0f°" % [
			_vec(player.get("position")), rad_to_deg(float(player.get("rotation_y", 0.0))),
		])
	var camera: Dictionary = snapshot.get("camera", {})
	if not camera.is_empty():
		lines.append("镜头：位置 %s · 朝向 %s · FOV %.0f" % [
			_vec(camera.get("position")), _vec(camera.get("forward")), float(camera.get("fov", 0.0)),
		])
	lines.append("交互目标：%s" % String(snapshot.get("target", "") if not String(
		snapshot.get("target", "")).is_empty() else "（没有）"))
	var conversation := String(snapshot.get("conversation", ""))
	lines.append("对话：%s" % ("%s · %s" % [conversation, String(snapshot.get("node_id", ""))]
		if not conversation.is_empty() else "（没有）"))
	var objective := String(snapshot.get("objective_key", ""))
	if not objective.is_empty():
		lines.append("当前目标：%s" % objective)
	var flags: Dictionary = snapshot.get("flags", {})
	lines.append("")
	lines.append("剧情旗标（%d 个）：" % flags.size())
	var keys: Array = flags.keys()
	keys.sort()
	for key: String in keys:
		lines.append("  %s = %s" % [key, str(flags[key])])
	var targets: Array = snapshot.get("targets", [])
	lines.append("")
	lines.append("这个房间里的交互物（%d 个）：" % targets.size())
	for target: Dictionary in targets:
		lines.append("  %s · %s · %s" % [
			String(target.get("id", "")), String(target.get("inspection", "")),
			"启用" if bool(target.get("enabled", false)) else "关闭",
		])
	return "\n".join(lines)


func _vec(value: Variant) -> String:
	if value is Vector3:
		var v: Vector3 = value
		return "(%.2f, %.2f, %.2f)" % [v.x, v.y, v.z]
	return "?"


func _mark() -> void:
	if mode == null:
		return
	var result: Dictionary = mode.call("mark_problem", "世界快照页标记")
	set_footer(String(result.get("note", "")))
