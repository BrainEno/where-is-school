extends SceneTree
## Verifies hold-Tab global interactable highlighting:
## 1. InputMap registers `highlight_interactables` on Tab while preserving `backlog` on Tab.
## 2. `HighlightLayout.classify` distinguishes OBJECT, TALK, and EXIT interactables.
## 3. `HighlightLayout.resolve_overlaps` separates overlapping badges inside viewport bounds.
## 4. `HighlightOverlay` fades in when held, shows visible object/talk/exit cues,
##    skips disabled/hidden/occluded targets, and fades out on release or dialogue open.

const Harness := preload("res://tests/test_harness.gd")

var _check: Harness.Checker = Harness.Checker.new()


func _init() -> void:
	Harness.arm_watchdog(self, 90.0, "highlight_interactables_test.gd")
	call_deferred("_run")


func _run() -> void:
	_check_input_map()
	_check_classification()
	_check_overlap_solver()
	await _check_overlay_runtime()
	Harness.finish(self, _check.failures, "hold-Tab highlight overlay classifies, de-overlaps, filters, and fades.")


func _check_input_map() -> void:
	_check.expect(
		InputMap.has_action(&"highlight_interactables"),
		"InputMap must define highlight_interactables."
	)
	_check.expect(InputMap.has_action(&"backlog"), "InputMap must preserve backlog.")
	var has_tab := false
	for ev in InputMap.action_get_events(&"highlight_interactables"):
		if ev is InputEventKey and (ev as InputEventKey).physical_keycode == KEY_TAB:
			has_tab = true
			break
	_check.expect(has_tab, "highlight_interactables must include KEY_TAB.")
	var backlog_tab := false
	for ev in InputMap.action_get_events(&"backlog"):
		if ev is InputEventKey and (ev as InputEventKey).physical_keycode == KEY_TAB:
			backlog_tab = true
			break
	_check.expect(backlog_tab, "backlog must keep KEY_TAB for dialogue log access.")


func _check_classification() -> void:
	var obj := _make_interactable(&"desk", "Desk")
	var outline_prop := _make_interactable(&"board", "Chalkboard")
	outline_prop.cue_style = Interactable.CueStyle.OUTLINE
	var npc := _make_interactable(&"q", "Talk to Q")
	npc.speaker_id = &"q"
	var outline_npc := _make_interactable(&"teacher", "Talk to N")
	outline_npc.speaker_id = &"n"
	outline_npc.cue_style = Interactable.CueStyle.OUTLINE
	var exit_node := LocationExit.new()
	exit_node.interact_id = &"door"
	exit_node.prompt_text = "Door"
	var shape := CollisionShape3D.new()
	shape.name = "CollisionShape3D"
	exit_node.add_child(shape)
	_check.expect(
		HighlightLayout.classify(obj) == HighlightLayout.Kind.OBJECT,
		"Plain interactable should classify as OBJECT."
	)
	_check.expect(
		HighlightLayout.classify(outline_prop) == HighlightLayout.Kind.OBJECT,
		"Non-exit OUTLINE prop must classify as OBJECT, not EXIT."
	)
	_check.expect(
		HighlightLayout.classify(npc) == HighlightLayout.Kind.TALK,
		"Speaker interactable should classify as TALK."
	)
	_check.expect(
		HighlightLayout.classify(outline_npc) == HighlightLayout.Kind.TALK,
		"Speaker interactable with OUTLINE cue_style must still classify as TALK."
	)
	_check.expect(
		HighlightLayout.classify(exit_node) == HighlightLayout.Kind.EXIT,
		"LocationExit should classify as EXIT."
	)
	obj.free()
	outline_prop.free()
	npc.free()
	outline_npc.free()
	exit_node.free()


func _check_overlap_solver() -> void:
	var vp := Vector2(800.0, 600.0)
	var items: Array[Dictionary] = [
		{"anchor": Vector2(400.0, 300.0), "pos": Vector2(400.0, 300.0), "size": Vector2(80.0, 26.0), "kind": HighlightLayout.Kind.EXIT},
		{"anchor": Vector2(400.0, 300.0), "pos": Vector2(400.0, 300.0), "size": Vector2(80.0, 26.0), "kind": HighlightLayout.Kind.EXIT},
		{"anchor": Vector2(12.0, 10.0), "pos": Vector2(12.0, 10.0), "size": Vector2(40.0, 24.0), "kind": HighlightLayout.Kind.OBJECT},
	]
	HighlightLayout.resolve_overlaps(items, vp, 6.0, 14.0, 10)
	var r0 := Rect2(items[0]["pos"] - items[0]["size"] * 0.5, items[0]["size"])
	var r1 := Rect2(items[1]["pos"] - items[1]["size"] * 0.5, items[1]["size"])
	_check.expect(not r0.intersects(r1), "Overlapping exit pills must be separated by resolve_overlaps.")
	for idx in items.size():
		var rect := Rect2(items[idx]["pos"] - items[idx]["size"] * 0.5, items[idx]["size"])
		_check.expect(
			rect.position.x >= 13.5 and rect.position.y >= 13.5
			and rect.end.x <= vp.x - 13.5 and rect.end.y <= vp.y - 13.5,
			"Item %d must stay clamped inside viewport margins: %s" % [idx, str(rect)]
		)


func _check_overlay_runtime() -> void:
	var stage := Node3D.new()
	root.add_child(stage)

	var camera := Camera3D.new()
	camera.position = Vector3(0.0, 2.5, 6.0)
	camera.current = true
	stage.add_child(camera)
	camera.look_at(Vector3(0.0, 0.8, 0.0), Vector3.UP)

	var room := Node3D.new()
	room.name = "Room"
	stage.add_child(room)

	var desk := _make_interactable(&"desk", "Desk")
	desk.position = Vector3(-1.8, 0.9, 0.0)
	room.add_child(desk)

	var npc := _make_interactable(&"q", "Talk to Q")
	npc.speaker_id = &"q"
	npc.position = Vector3(0.0, 1.1, 0.0)
	room.add_child(npc)

	var exit_node := LocationExit.new()
	exit_node.interact_id = &"classroom_door"
	exit_node.prompt_text = "Door"
	exit_node.position = Vector3(1.8, 1.0, 0.0)
	var shape := CollisionShape3D.new()
	shape.name = "CollisionShape3D"
	exit_node.add_child(shape)
	room.add_child(exit_node)

	var hidden_item := _make_interactable(&"hidden", "Hidden")
	hidden_item.position = Vector3(0.5, 0.9, 0.0)
	hidden_item.visible = false
	room.add_child(hidden_item)

	var disabled_item := _make_interactable(&"disabled", "Disabled")
	disabled_item.position = Vector3(-0.5, 0.9, 0.0)
	disabled_item.interaction_enabled = false
	room.add_child(disabled_item)

	var behind_item := _make_interactable(&"behind", "Behind")
	behind_item.position = Vector3(0.0, 1.0, 10.0)
	room.add_child(behind_item)

	var fake_ui := CanvasLayer.new()
	fake_ui.name = "GameUI"
	stage.add_child(fake_ui)
	var fake_dialogue := Control.new()
	fake_dialogue.name = "DialoguePanel"
	fake_dialogue.visible = false
	fake_ui.add_child(fake_dialogue)
	var fake_backlog := Control.new()
	fake_backlog.name = "BacklogPanel"
	fake_backlog.visible = false
	fake_ui.add_child(fake_backlog)

	var layer := CanvasLayer.new()
	stage.add_child(layer)
	var overlay := HighlightOverlay.new()
	overlay.player_path = NodePath("")
	overlay.location_host_path = NodePath("../../Room")
	overlay.dialogue_panel_path = NodePath("../../GameUI/DialoguePanel")
	overlay.game_ui_path = NodePath("../../GameUI")
	overlay.pause_menu_path = NodePath("")
	overlay.occluder_mask = 0
	layer.add_child(overlay)

	await process_frame
	await process_frame

	_check.expect(overlay.get_opacity() <= 0.01, "Overlay must start hidden.")
	overlay.set_active_override(true)
	overlay.refresh_now()
	for _i in 12:
		await process_frame
		overlay._process(0.03)
	_check.expect(overlay.is_highlight_active(), "Overlay should report active while held.")
	_check.expect(overlay.get_opacity() > 0.9, "Overlay should fade in toward 1.0.")

	var ids := {}
	for entry in overlay.get_items():
		ids[String(entry["id"])] = int(entry["kind"])
	_check.expect(ids.has("desk") and ids["desk"] == HighlightLayout.Kind.OBJECT, "Visible desk must show as OBJECT.")
	_check.expect(ids.has("q") and ids["q"] == HighlightLayout.Kind.TALK, "Visible NPC must show as TALK.")
	_check.expect(ids.has("classroom_door") and ids["classroom_door"] == HighlightLayout.Kind.EXIT, "Visible exit must show as EXIT.")
	_check.expect(not ids.has("hidden"), "Hidden interactable must not be shown.")
	_check.expect(not ids.has("disabled"), "Disabled interactable must not be shown.")
	_check.expect(not ids.has("behind"), "Behind-camera interactable must not be shown.")

	# Tab-vs-Backlog / Dialogue arbitration: opening BacklogPanel or DialoguePanel
	# suppresses the highlight overlay even while Tab is still held.
	fake_backlog.visible = true
	for _i in 15:
		await process_frame
		overlay._process(0.03)
	_check.expect(not overlay.is_highlight_active(), "Overlay must yield when BacklogPanel is open.")
	_check.expect(overlay.get_opacity() <= 0.001, "Overlay must fade out when BacklogPanel opens.")
	fake_backlog.visible = false
	fake_dialogue.visible = true
	overlay._process(0.03)
	_check.expect(not overlay.is_highlight_active(), "Overlay must stay inactive while DialoguePanel is open.")
	fake_dialogue.visible = false
	for _i in 12:
		await process_frame
		overlay._process(0.03)
	_check.expect(overlay.is_highlight_active(), "Overlay should resume once modals close while still held.")

	# Releasing fades smoothly out and clears items.
	overlay.set_active_override(false)
	for _i in 15:
		await process_frame
		overlay._process(0.03)
	_check.expect(not overlay.is_highlight_active(), "Overlay should deactivate on release.")
	_check.expect(overlay.get_opacity() <= 0.001, "Overlay should fade back to 0.0.")
	_check.expect(overlay.get_item_count() == 0, "Overlay should clear items once faded out.")

	stage.queue_free()
	await process_frame


func _make_interactable(id: StringName, prompt: String) -> Interactable:
	var item := Interactable.new()
	item.interact_id = id
	item.prompt_text = prompt
	var shape := CollisionShape3D.new()
	shape.name = "CollisionShape3D"
	item.add_child(shape)
	return item
