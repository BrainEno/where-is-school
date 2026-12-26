extends SceneTree
## Automated test for the upgraded in-engine Narrative Editor Dock & live Narrative Preview.
## Verifies shared runtime renderer usage, bilingual parity reporting, check simulation,
## and node graph quick-jump navigation.

const DockScript := preload("res://addons/narrative_editor/ui/narrative_editor_dock.gd")

var _failures: Array[String] = []


func _assert(cond: bool, msg: String) -> void:
	if not cond:
		_failures.append(msg)
		push_error("FAIL: " + msg)


func _initialize() -> void:
	call_deferred("_run")


func _run() -> void:
	var dock := DockScript.new()
	dock.size = Vector2(1280, 720)
	root.add_child(dock)
	await process_frame
	await process_frame

	var preview: Control = dock.get_preview_panel()
	_assert(preview != null, "NarrativePreviewPanel is mounted inside NarrativeEditorDock")
	if preview != null:
		var initial_count := int(preview.call("get_rendered_entry_count"))
		_assert(initial_count > 0, "preview renders entries via shared NarrativeEntryRenderer")

		# Switch preview locale
		preview.call("set_preview_locale", "en")
		await process_frame
		_assert(String(preview.call("get_preview_locale")) == "en", "preview switches to English")
		preview.call("set_preview_locale", "zh-CN")
		await process_frame

		# Simulate skill check success & failure
		preview.call("simulate_check_outcome", "success")
		await process_frame
		var pass_count := int(preview.call("get_rendered_entry_count"))
		_assert(pass_count >= initial_count + 1, "check success simulation appends check card")

		preview.call("simulate_check_outcome", "failure")
		await process_frame
		var fail_count := int(preview.call("get_rendered_entry_count"))
		_assert(fail_count >= initial_count + 1, "check failure simulation appends check card")

	# Verify bilingual parity report runs cleanly and catches empty required fields
	var parity := dock.store.bilingual_parity_report()
	_assert(parity.has("missing_count"), "bilingual_parity_report returns missing_count")
	var preview_model := load("res://addons/narrative_editor/core/narrative_preview_model.gd")
	var req_fields: Array[Dictionary] = [
		{"label": "台词", "required": true, "values": {"zh-CN": "", "en": "   "}}
	]
	var locs: Array[String] = ["zh-CN", "en"]
	var empty_req: Dictionary = preview_model.bilingual_parity_report(req_fields, locs)
	_assert(int(empty_req.get("missing_count", 0)) == 1, "bilingual parity catches required field empty in all locales")
	var one_fields: Array[Dictionary] = [
		{"label": "标题", "values": {"zh-CN": "教室", "en": ""}}
	]
	var one_sided: Dictionary = preview_model.bilingual_parity_report(one_fields, locs)
	_assert(int(one_sided.get("missing_count", 0)) == 1, "bilingual parity catches missing single-locale translation")

	# Verify navigation links API returns predecessors/successors structure
	var ids := dock.store.list_ids()
	if not ids.is_empty():
		var nav := dock.store.node_navigation_links(ids[0], 0)
		_assert(nav.has("predecessors") and nav.has("successors"), "node_navigation_links returns graph edges")

	dock.queue_free()
	await process_frame
	if _failures.is_empty():
		print("PASS: narrative_editor_preview_test")
		quit(0)
	else:
		print("narrative_editor_preview_test: FAIL (%d)" % _failures.size())
		quit(1)
