extends SceneTree
## Photographs the protagonist, Q and substitute teacher N together in the running game,
## for the character integration work (docs/CHARACTER_INTEGRATION.md): the same frames with
## the looks the characters had before it, with each visual experiment, and with the looks
## the wrappers ship now.
##
##   xvfb-run godot --path . --resolution 1600x900 --rendering-driver opengl3 \
##     --script res://tests/capture_character_integration.gd -- --group=q --variants=before,q_oil
##
## Boots `main.tscn` without its opening (as `capture_prologue_art.gd` does), enters the real
## classroom with its own sun, environment and tonemapping, and photographs the three real
## wrapper scenes (`protagonist.tscn` on the player, `q.tscn` and `teacher_n.tscn` on the
## room's own actors) with their real animation drivers. A *variant* only changes which
## `CharacterLook` each character's `CharacterLookApplier` carries (or, for `ORIGINAL`, which
## treatment): nothing else in the scene differs between the columns of a sheet.
##
## Variants (see VARIANTS): `before` is main before this work - Q's painted look as it was
## (frozen copy under scenes/dev/character_lab/looks/before/) and N in her GLB's own
## materials, which is what she shipped with. The protagonist is now a textured model with
## no painted look and no face channel, so `before` captures *its* native GLB materials
## (the historical painted look cannot bind to it - that comparison lives in the `compare_p`
## dual-session, base GLB + old look vs new GLB). `after` is whatever the wrappers carry
## (the protagonist's textured materials, Q's oil, N's chalk). `q_paper` and `n_woodcut`
## are the second schemes, tried and not shipped, under scenes/dev/character_lab/looks/.
##
## Groups (one CI job each, so each has its own annotation budget):
##   protagonist  head to feet in the sun and in the west wall's shade, the face, the
##                game's own camera, and a side-on strip at four bound-walk phases
##   q            head to feet lit and back-lit, the face front and three-quarter, and a
##                talk and a walk still
##   n            head to feet in the sun and in the shade, the face, and N at the lectern
##   lineup       the three side by side in the sun and in the shade, and the game camera
##                with all three in the room
##   dialogue     talking to Q (the camera's focus, the dialogue panel up) and N's class
##                conversation, from the game's own camera
##   student      the seated classroom student: face, clothing, own chair and game camera
##   motion       fixed game camera/crop across walk, lesson and A1 pose phases (`after`)
##   closeup_p    issue #384's close-up spec for the protagonist: native 1920x1080 frames
##                with the head at about 600 px - front in the sun, in the shade and
##                back-lit, both three-quarters, a profile, the back of the head, a flat
##                grey model, and the game's own camera for comparison; the same front
##                view again with a blink held at 1.0 and with each directed face state
##                held at full weight
##   closeup_q    the same spec frames for Q (Q blinks and has the same three states, so
##                the deformation frames are produced for him too)
##   motion_spec  issue #384's run frames: one animated close-up of a moving head (idle,
##                a short look away and back, the friendly-to-listening expression
##                change, the camera turning round the head), held for a video capture,
##                plus a fixed-camera strip of the blink and the expression at their
##                0/0.5/1 weights
## `--frames=a,b` limits a group to some of its frame kinds. `--freeze-pose` holds the same
## idle/sit pose in each variant (not for motion/dialogue captures). For a new material
## change, `--variants=baseline,after --baseline-dir=<dir>` loads the matching looks
## saved from that change's base; the historical `before` is NOT a current-look baseline.
## That switch alone DOES NOT replace geometry or motion. tools/capture_character_geometry.sh
## runs separate sessions with base/current GLBs, looks and (for the lead) motion profiles.
## It joins only their genuine panels and records the input hashes in the artifact.
##
## Every frame kind becomes one sheet, one column per variant, printed as
## `ARTSHEET: <name>.jpg <base64>` for the workflow to publish as annotations; full-size
## frames go to docs/screenshots/character_integration/ (an artifact, never committed by
## Actions). Measurements are `ARTNOTE:` lines. It fails - `RESULT: FAILURE`, exit 1 - when a
## character is missing, a look did not load or apply, a painted look kept a GLB material,
## or a character draws nothing where it stands.

const Harness = preload("res://tests/test_harness.gd")
const SHOT_DIR := "res://docs/screenshots/character_integration"
const CLASSROOM := "res://scenes/locations/classroom/classroom.tscn"
const LAB := "res://scenes/dev/character_lab/looks/"
const BACKGROUND := Color(0.1, 0.09, 0.12)
## A character not named in a variant keeps the look its wrapper ships ("wrapper").
## "original" is the GLB's own materials (the ORIGINAL treatment).
const VARIANTS := {
	"before": {
		"protagonist": LAB + "before/protagonist_look.tres",
		"q": LAB + "before/q_look.tres",
		"n": "original",
	},
	"after": {},
	"baseline": {}, # Filled from --baseline-dir; never silently falls back to historical paint.
	"q_paper": {"q": LAB + "q_paper.tres"},
	"n_woodcut": {"n": LAB + "n_woodcut.tres"},
}
const GROUP_FRAMES := {
	"protagonist": ["body_sun", "body_shade", "face", "gameplay", "stride_profile"],
	"q": ["body_sun", "body_backlit", "face", "face_three_quarter", "talk", "walk"],
	"n": ["body_sun", "body_shade", "face", "face_three_quarter", "hands", "cloth", "lectern", "walk"],
	"student": ["face", "face_three_quarter", "hands", "cloth", "seated", "gameplay"],
	"lineup": ["lineup_sun", "lineup_shade", "lineup_game"],
	"motion": ["cast_stride", "lectern_motion", "seat_motion"],
	"dialogue": ["dialogue_q", "dialogue_n"],
	"closeup_p": [
		"cp_front", "cp_front_shade", "cp_front_backlit", "cp_tq_left", "cp_tq_right",
		"cp_side", "cp_back", "cp_grey_front", "cp_gameplay", "cp_blink", "cp_states",
	],
	# Q gets the same front, light and angle set, plus the deformation frames: he blinks
	# and carries the same three directed states, so #384's face checks apply to him.
	"closeup_q": [
		"cp_front", "cp_front_shade", "cp_front_backlit", "cp_tq_left", "cp_tq_right",
		"cp_side", "cp_back", "cp_grey_front", "cp_gameplay", "cp_blink", "cp_states",
	],
	# The run frames are one subject per group: `--group=motion_spec_p|motion_spec_q`.
	"motion_spec_p": ["ms_blink", "ms_states", "ms_run"],
	"motion_spec_q": ["ms_blink", "ms_states", "ms_run"],
	# What the dual-session geometry comparison photographs (`tools/
	# capture_character_geometry.sh`): the same groups in a real base-GLB session and
	# a real head-GLB session, so the geometry proof carries the front view, a
	# three-quarter, the grey model and the moving head, not only stills of paint.
	"compare_p": ["cp_front", "cp_tq_left", "cp_grey_front", "ms_blink", "ms_states", "ms_run"],
	"compare_q": ["cp_front", "cp_tq_left", "cp_grey_front", "ms_blink", "ms_states", "ms_run"],
}
## In front of the board, west aisle: the sun comes in low from the west windows (the
## classroom's `Sun`, -42 deg pitch, travelling +X), so this spot is in full light, and the
## board behind is the darkest backdrop in the room.
const SUN_SPOT := Vector3(-1.25, 0.0, -2.6)
## Against the west wall between the first two rows of desks: below the line the 3.2 m wall
## casts at this sun angle, so the whole figure stands in the room's ambient shade.
const SHADE_SPOT := Vector3(-5.75, 0.0, 0.2)
## Three in a row for the shared-light frames (protagonist, Q, N, left to right as seen).
const LINEUP_SUN := [Vector3(-2.15, 0.0, -2.75), Vector3(-1.25, 0.0, -2.55), Vector3(-0.35, 0.0, -2.75)]
## Behind the second row, against the west wall: clear of the seated classmate (z -0.22)
## and of desks B1 and C1, so the camera in the aisle sees all three head to foot.
const LINEUP_SHADE := [Vector3(-5.85, 0.0, 2.0), Vector3(-5.85, 0.0, 2.45), Vector3(-5.85, 0.0, 2.9)]
## The protagonist's desk (the prologue's start), Q at his own, N at the lectern.
const GAME_PLAYER := Vector3(-1.6, 0.0, 1.95)
const LECTERN := Vector3(0.7, 0.12, -4.19)
## The budget for one job's sheets, in base64 characters: 46 annotation parts of 4000 (a job
## keeps 50 notices; the rest are the measurements and a possible error).
const GROUP_BUDGET := 184000
const BODY_PANEL := Vector2i(240, 400)
const FACE_PANEL := Vector2i(300, 300)
const WIDE_PANEL := Vector2i(480, 300)
## Issue #384's close-up spec: one vertical field of view for every staged frame, the
## head at this height in the native 1920x1080 frame, and the fixed anatomical span the
## distance is solved against (skull top +0.12 m above the head bone, chin -0.09 m
## below it - the definition the spec freeze confirms against real silhouettes).
const CLOSEUP_FOV := 45.0
const CLOSEUP_HEAD_PX := 600.0
const CLOSEUP_SKULL_TOP := 0.12
const CLOSEUP_CHIN := 0.09
## The solved frame fails outside this band (the spec's 600 +/- 50, with a little
## slack for the first review round before the spec is frozen).
const CLOSEUP_MIN_PX := 540.0
const CLOSEUP_MAX_PX := 660.0
const CLOSEUP_VIEWPORT := Vector2i(1920, 1080)
## The directed face states the deformation strip walks, in this order: the weights the
## close-up shows are 0 (rest), 0.5 (half blended, the number that reveals a bad blend)
## and 1 (held), for the blink and for one expression change.
const CLOSEUP_STATES := [&"friendly", &"listening"]
## Frames the run capture holds after staging and after each beat. Under the movie
## maker (`--write-movie`) these are rendered frames and set the length of the video;
## in an ordinary window they are only pauses, and the stills come from `ms_blink`.
## The first recorded run came out at 12.5 s (301 frames), below the issue's 15 s
## floor: the holds are longer now, so the beats plus the boot before them land inside
## 15-30 s at 24 fps (the workflow still refuses anything outside it).
const RUN_HOLD := 110
const RUN_BEAT := 45

var _group := "lineup"
var _variants: Array[String] = ["before", "after"]
var _frames_only: Array[String] = []
var _baseline_dir := ""
var _freeze_pose := false
var _student_authored := Transform3D()
var _main: Node = null
var _host: LocationHost = null
var _player: PlayerController = null
var _dialogue: DialogueController = null
var _room: Node = null
var _ui: CanvasLayer = null
## label -> {"animator": CharacterVisualAnimation, "holder": Node3D, "applier": CharacterLookApplier}
var _cast: Dictionary = {}
## label -> the CharacterLook its wrapper ships (null for none).
var _shipped: Dictionary = {}
## frame kind -> Array[Image], one per variant in order.
var _panels: Dictionary = {}
var _sheets: Array[Dictionary] = []
var _failures: Array[String] = []
var _log: Array[String] = []
var _temporary_camera: Camera3D = null
## Q's transform as the room authors it, for the frames that show the room as played.
var _q_authored := Transform3D()
## The run frames' staging: the mark the head turns to, the facing proxy a player's
## gaze is measured from, and that gaze. Kept alive for the whole capture: a gaze that
## outlives its target would keep processing a freed object.
var _closeup_mark: Node3D = null
var _closeup_proxy: Node3D = null
var _closeup_gaze: NpcGaze = null


func _initialize() -> void:
	Harness.arm_watchdog(self, 1200.0, "capture_character_integration.gd")
	call_deferred("_run")


func _run() -> void:
	for argument in OS.get_cmdline_user_args():
		if argument.begins_with("--group="):
			_group = argument.get_slice("=", 1)
		elif argument.begins_with("--variants="):
			_variants.clear()
			for name in argument.get_slice("=", 1).split(",", false):
				_variants.append(name.strip_edges())
		elif argument.begins_with("--frames="):
			for name in argument.get_slice("=", 1).split(",", false):
				_frames_only.append(name.strip_edges())
		elif argument.begins_with("--baseline-dir="):
			_baseline_dir = argument.trim_prefix("--baseline-dir=")
		elif argument == "--freeze-pose":
			_freeze_pose = true
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(SHOT_DIR))
	_note("group %s, variants %s, started %s" % [_group, ",".join(_variants), Time.get_datetime_string_from_system()])
	if not GROUP_FRAMES.has(_group):
		_failures.append("Unknown group '%s'." % _group)
		await _finish()
		return
	for variant in _variants:
		if not VARIANTS.has(variant):
			_failures.append("Unknown variant '%s'." % variant)
	if _variants.has("baseline") and _baseline_dir.is_empty():
		_failures.append("The baseline variant requires --baseline-dir with the base revision's looks.")
	if not _failures.is_empty() or not await _boot():
		await _finish()
		return
	var kinds: Array = GROUP_FRAMES[_group]
	for variant in _variants:
		if not await _apply_variant(variant):
			continue
		for kind: String in kinds:
			if not _frames_only.is_empty() and not _frames_only.has(kind):
				continue
			var panel: Image = await Callable(self, "_frame_" + kind).call(variant)
			if panel == null:
				_failures.append("Frame %s for %s came back empty." % [kind, variant])
				continue
			if not _panels.has(kind):
				_panels[kind] = []
			(_panels[kind] as Array).append(panel)
	for kind: String in kinds:
		if _panels.has(kind):
			_sheet("%s_%s__%s" % [_group, kind, "_".join(_variants)], _panels[kind], _variants.size())
	await _finish()


# --- boot ---------------------------------------------------------------------


func _boot() -> bool:
	var autoloads := Harness.ensure_state_autoloads(self)
	var game_state: Node = autoloads["game_state"]
	Harness.clear_session_state(self)
	var loc := Harness.ensure_autoload(self, "Loc", "res://scripts/i18n/loc.gd")
	if loc != null:
		loc.set_locale("zh-CN")
	var packed: PackedScene = load("res://scenes/main/main.tscn")
	if packed == null:
		_failures.append("main.tscn did not load.")
		return false
	_main = packed.instantiate()
	var sequence := _main.get_node_or_null("OpeningSequence")
	if sequence != null:
		sequence.set("autostart", false)
	root.add_child(_main)
	await _frames(3)
	_host = _main.get_node_or_null("LocationHost") as LocationHost
	_player = _main.get_node_or_null("Player") as PlayerController
	_dialogue = _main.get_node_or_null("DialogueController") as DialogueController
	_ui = _main.get_node_or_null("GameUI") as CanvasLayer
	if _host == null or _player == null or _dialogue == null or game_state == null:
		_failures.append("main.tscn did not expose its location host, player and dialogue controller.")
		return false
	if root.get_texture() == null or root.get_texture().get_image() == null:
		_failures.append("The viewport has no image: this is not a real window.")
		return false
	if _is_spec_group() and root.size != CLOSEUP_VIEWPORT:
		_failures.append("The close-up spec needs a native %s viewport; the window is %s." % [str(CLOSEUP_VIEWPORT), str(root.size)])
		return false
	if _host.get_current_path() != CLASSROOM or _host.get_current() == null:
		if not _host.load_location(CLASSROOM, &"PlayerStart", _player):
			_failures.append("The classroom could not be entered.")
			return false
	game_state.set_flag(StoryFlags.CURRENT_LOCATION, &"classroom")
	if sequence != null and sequence.has_method("allow_player_control"):
		sequence.call("allow_player_control")
	await _quiet(20.0)
	_room = _host.get_current()
	_set_ui(false)
	# No hover highlight in the frames (its warm line reads as a rim on whoever is in
	# reach); the Q dialogue frame turns interaction back on for its click.
	_set_interaction(false)
	var protagonist := _player.get_node_or_null(^"VisualPivot/Visual/Model") as CharacterVisualAnimation
	var q_actor := _room.get_node_or_null(^"Actors/Q") as NpcActor
	var n_actor := _room.get_node_or_null(^"Actors/N") as NpcActor
	var student := _room.get_node_or_null(^"Actors/SeatedStudent") as CharacterVisualAnimation
	if protagonist == null or q_actor == null or n_actor == null or student == null:
		_failures.append("The protagonist wrapper, Actors/Q, Actors/N or Actors/SeatedStudent is missing.")
		return false
	n_actor.visible = true
	_q_authored = q_actor.global_transform
	var q := q_actor.get_visual() as CharacterVisualAnimation
	var n := n_actor.get_visual() as CharacterVisualAnimation
	if q == null or n == null:
		_failures.append("Q or N has no CharacterVisualAnimation visual.")
		return false
	_cast = {
		"protagonist": {"animator": protagonist, "holder": _player},
		"q": {"animator": q, "holder": q_actor},
		"n": {"animator": n, "holder": n_actor},
		"student": {"animator": student, "holder": student},
	}
	_student_authored = student.global_transform
	for label: String in _cast:
		var animator: CharacterVisualAnimation = _cast[label]["animator"]
		var applier := animator.get_node_or_null(^"Look") as CharacterLookApplier
		_shipped[label] = applier.look if applier != null else null
		if applier == null:
			# N shipped without an applier before this work; the experiments need one. It
			# starts in ORIGINAL, which is exactly what she looked like without it.
			applier = CharacterLookApplier.new()
			applier.name = "Look"
			applier.treatment = CharacterLookApplier.Treatment.ORIGINAL
			animator.add_child(applier)
			await _frames(1)
		_cast[label]["applier"] = applier
		if animator.is_seated() and label != "student":
			animator.set_seated(false)
	await _wait(3.0)
	_hide_nameplates()
	print(
		"CHARACTER_INTEGRATION renderer=%s driver=%s size=%s"
		% [RenderingServer.get_current_rendering_method(), RenderingServer.get_current_rendering_driver_name(), str(root.size)]
	)
	if _is_spec_group():
		_closeup_context()
	return true


## Everything issue #384 asks to record next to the pixels: the commit under test, the
## engine build, the backend, and the md5 of every source GLB and shipped look feeding
## these frames.
func _closeup_context() -> void:
	# pull_request runs stamp GITHUB_SHA with the synthetic merge commit, so the
	# workflow passes the head/base SHAs it actually checked out explicitly.
	var sha := OS.get_environment("CAPTURE_SHA")
	if sha.is_empty():
		sha = OS.get_environment("GITHUB_SHA")
	var base := OS.get_environment("CAPTURE_BASE")
	if base.is_empty():
		base = OS.get_environment("GITHUB_BASE_SHA")
	_note(
		"closeup context: sha=%s base=%s engine=%s renderer=%s driver=%s viewport=%s"
		% [
			sha if sha != "" else "(local)", base if base != "" else "(local)",
			String(Engine.get_version_info().get("string", "?")),
			RenderingServer.get_current_rendering_method(),
			RenderingServer.get_current_rendering_driver_name(), str(root.size),
		]
	)
	for folder in ["res://assets/models/protagonist", "res://assets/models/q"]:
		var dir := DirAccess.open(folder)
		if dir == null:
			continue
		for file in dir.get_files():
			if file.ends_with(".glb"):
				_note("closeup input: %s/%s md5=%s" % [folder, file, FileAccess.get_md5(folder + "/" + file)])
	for label: String in ["protagonist", "q"]:
		var look := _shipped.get(label) as CharacterLook
		if look != null and not look.resource_path.is_empty():
			_note("closeup look: %s %s md5=%s" % [label, look.resource_path, FileAccess.get_md5(look.resource_path)])


## The `res://` paths a saved `.tres` names in its `[ext_resource]` blocks that are not
## in this tree. A base revision's look is loaded from a temporary directory, so its own
## dependencies are checked against the project: an empty list means the resource failed
## for some other reason and the caller still treats that as a failure.
func _missing_ext_resources(path: String) -> PackedStringArray:
	var missing := PackedStringArray()
	var file := FileAccess.open(path, FileAccess.READ)
	if file == null:
		return missing
	var text := file.get_as_text()
	file.close()
	var regex := RegEx.new()
	regex.compile("path=\"(res://[^\"]+)\"")
	for found in regex.search_all(text):
		var referenced := found.get_string(1)
		if not FileAccess.file_exists(referenced):
			missing.append(referenced)
	return missing


## Does the model behind `animator` carry a face channel (blend shapes / expression /
## blink)? A textured model has none - its panels are the GLB's own materials, and a
## painted look has nothing to bind. The historical painted look must never be forced on it.
func _model_has_face_channel(animator: CharacterVisualAnimation) -> bool:
	var model := animator.get_node_or_null(^"Model") as Node3D
	if model == null:
		return false
	for mesh_instance in model.find_children("*", "MeshInstance3D", true, false):
		var mesh := mesh_instance.mesh as Mesh
		if mesh != null and mesh.get_blend_shape_count() > 0:
			return true
	return false


func _apply_variant(variant: String) -> bool:
	var spec: Dictionary = VARIANTS[variant].duplicate()
	if variant == "baseline":
		# A dual-session geometry comparison pairs the character's own base look with
		# its base GLB (swapped by tools/capture_character_geometry.sh). closeup_p and
		# motion_spec_p are the protagonist's groups; the n/student pair is the
		# refinement comparison's.
		var labels: Array = ["n", "student"]
		if _group == "protagonist":
			labels = ["protagonist"]
		elif _is_spec_group():
			labels = [_subject_label()]
		for entry: String in labels:
			spec[entry] = _baseline_dir.path_join(entry + ".tres")
	var ok := true
	for label: String in _cast:
		var applier: CharacterLookApplier = _cast[label]["applier"]
		var choice := String(spec.get(label, "wrapper"))
		var look: CharacterLook = null
		var treatment := CharacterLookApplier.Treatment.PAINTED
		if choice == "original":
			treatment = CharacterLookApplier.Treatment.ORIGINAL
		elif choice == "wrapper":
			look = _shipped[label]
			if look == null:
				treatment = CharacterLookApplier.Treatment.ORIGINAL
		else:
			# A historical painted look. The textured protagonist (no blend shapes, no face
			# channel) cannot carry it: no surface name matches, every GLB surface is kept,
			# and the old CI leg failed on exactly that ("kept GLB materials under a painted
			# look"). Capture the textured model with its native materials instead. Q and any
			# other character whose model carries a face channel keep the PAINTED treatment
			# and its kept-material check below, and the old painted look is compared against
			# the new GLB in the compare_p dual-session (base GLB + old look vs new GLB).
			if (variant == "before" or variant == "baseline") and not _model_has_face_channel(_cast[label]["animator"]):
				treatment = CharacterLookApplier.Treatment.ORIGINAL
				_note(
					"variant %s: %s is the textured model (no face channel); capturing native materials, not the historical painted look"
					% [variant, label]
				)
			else:
				look = load(choice) as CharacterLook
				if look == null:
					var missing := _missing_ext_resources(choice)
					if not missing.is_empty():
						# A base revision's look can name files this change removes on purpose.
						# The 29-bone Q shipped two WebP maps next to its retargeted rig; the
						# rollback drops the rig and the maps together, so main's saved
						# q_look.tres no longer resolves against this tree. The saved look is
						# obsolete - there is nothing left to compare against - so name what
						# is gone and skip this leg rather than fail the group for it.
						_note(
							"variant %s: %s's base look %s is obsolete here; it references %s, which this change removes. Skipped the baseline leg."
							% [variant, label, choice, ", ".join(missing)]
						)
						# Returning false skips this whole variant, frames included: a
						# baseline strip shot with no base look would not be a baseline.
						return false
					_failures.append("Variant %s: %s's look %s did not load." % [variant, label, choice])
					ok = false
					continue
		applier.look = look
		var report := applier.apply_treatment(treatment)
		_note(
			"%s / %s: %s %s, %d of %d surfaces replaced, outlined %d, %d meshes rebuilt, %d kept"
			% [
				variant, label, String(report.get("treatment", "?")), String(report.get("look", "")),
				int(report.get("replaced", 0)), int(report.get("surfaces", 0)),
				(report.get("outlined", []) as Array).size(), (report.get("rebuilt_meshes", []) as Array).size(),
				(report.get("kept", []) as Array).size(),
			]
		)
		if treatment == CharacterLookApplier.Treatment.PAINTED and not (report.get("kept", []) as Array).is_empty():
			_failures.append("Variant %s: %s kept GLB materials under a painted look: %s" % [variant, label, str(report["kept"])])
			ok = false
		if _freeze_pose:
			var animator: CharacterVisualAnimation = _cast[label]["animator"]
			_pose(animator, "sit_idle" if animator.is_seated() else "idle", 0.31)
			applier.set_process(false) # Hold the blink too, not just the skeleton.
	await _wait(0.4)
	return ok


# --- frames -------------------------------------------------------------------


func _frame_body_sun(variant: String) -> Image:
	var subject := _subject_for_group()
	await _solo(subject, SUN_SPOT, 22.0)
	return await _body_panel(subject, Vector3.BACK, "%s_body_sun_%s" % [_group, variant])


func _frame_body_shade(variant: String) -> Image:
	var subject := _subject_for_group()
	await _solo(subject, SHADE_SPOT, 90.0 - 22.0)
	return await _body_panel(subject, Vector3.RIGHT, "%s_body_shade_%s" % [_group, variant])


## Facing away from the windows, seen from the window side: the sun behind the figure, its
## shadow side to the camera.
func _frame_body_backlit(variant: String) -> Image:
	var subject := _subject_for_group()
	await _solo(subject, SUN_SPOT, -90.0 + 25.0)
	return await _body_panel(subject, Vector3.LEFT, "%s_body_backlit_%s" % [_group, variant])


func _frame_face(variant: String) -> Image:
	var subject := _subject_for_group()
	await _solo(subject, SUN_SPOT, 15.0)
	return await _face_panel(subject, Vector3.BACK, "%s_face_%s" % [_group, variant])


func _frame_face_three_quarter(variant: String) -> Image:
	var subject := _subject_for_group()
	await _solo(subject, SUN_SPOT, -40.0)
	return await _face_panel(subject, Vector3.BACK, "%s_face_three_quarter_%s" % [_group, variant])


func _frame_talk(variant: String) -> Image:
	var subject := _subject_for_group()
	await _solo(subject, SUN_SPOT, 30.0)
	_pose(subject, "talk", 0.33)
	await _wait(0.1)
	var panel := await _body_panel(subject, Vector3.BACK, "%s_talk_%s" % [_group, variant])
	_release(subject)
	return panel


func _frame_walk(variant: String) -> Image:
	var subject := _subject_for_group()
	await _solo(subject, SUN_SPOT, 70.0)
	_pose(subject, "walk", 0.0)
	await _wait(0.1)
	var panel := await _body_panel(subject, Vector3.BACK, "%s_walk_%s" % [_group, variant])
	_release(subject)
	return panel


## The game's own camera rig, the player at the start desk.
func _frame_gameplay(variant: String) -> Image:
	_show_all()
	await _stage_room()
	var label := "student" if _group == "student" else "protagonist"
	return await _rig_panel("%s_gameplay_%s" % [_group, variant], [label], WIDE_PANEL, 1.4)


## The student's real chair and desk, not an unseated clone in an empty preview scene.
func _frame_seated(variant: String) -> Image:
	_show_all()
	await _stage_room()
	var student: CharacterVisualAnimation = _cast["student"]["animator"]
	var base := student.global_position
	var side := _forward(student).rotated(Vector3.UP, deg_to_rad(-35.0))
	var shot_name := "%s_seated_%s" % [_group, variant]
	var frame := await _frame_from(base + side * 2.2 + Vector3.UP * 1.3, base + Vector3.UP * 0.75, 45.0)
	var image: Image = frame["image"]
	var box := _screen_box(frame["camera"], _subtree_aabb(student))
	await _measure_drawn(student, frame["camera"], image, box, shot_name)
	_drop_camera()
	image.save_png("%s/%s.png" % [SHOT_DIR, shot_name])
	return _fit(image, box.grow(int(box.size.y * 0.25)), WIDE_PANEL)


## A hand in the wrapper's actual held idle/seated pose. Look along its palm plane,
## choosing the outward side so the body cannot cover it. The camera is identical for
## the two geometry legs because it is derived only from the unchanged Hand rest/pose.
func _frame_hands(variant: String) -> Image:
	var subject := _subject_for_group()
	await _solo(subject, SUN_SPOT, 15.0)
	var skeleton := subject.get_skeleton()
	var resolved: Dictionary = subject.get_bind_report().get("resolved", {})
	if skeleton == null or not resolved.has("hand.R"):
		_failures.append("Hand close-up: the wrapper did not resolve hand.R.")
		return null
	var bone := skeleton.find_bone(String(resolved["hand.R"]))
	var hand := skeleton.global_transform * skeleton.get_bone_global_pose(bone)
	var centre := hand.origin + hand.basis.y.normalized() * 0.065
	var normal := (-hand.basis.x if _group == "n" else hand.basis.z).normalized()
	if normal.dot(centre - subject.global_position) < 0.0:
		normal = -normal
	var frame := await _frame_from(centre + normal * 0.45 + Vector3.UP * 0.04, centre, 38.0)
	var image: Image = frame["image"]
	_drop_camera()
	image.save_png("%s/%s_hands_%s.png" % [SHOT_DIR, _group, variant])
	var size := int(image.get_height() * 0.82)
	return _fit(image, Rect2i(image.get_size() / 2 - Vector2i(size, size) / 2, Vector2i(size, size)), FACE_PANEL)


## A closer look at the upper clothing under the same real classroom light.
func _frame_cloth(variant: String) -> Image:
	var subject := _subject_for_group()
	await _solo(subject, SUN_SPOT, 15.0)
	var centre := subject.global_position + Vector3.UP * (0.85 if subject.is_seated() else 1.12)
	var frame := await _frame_from(centre + Vector3(0.0, 0.04, 0.8), centre, 45.0)
	var image: Image = frame["image"]
	_drop_camera()
	image.save_png("%s/%s_cloth_%s.png" % [SHOT_DIR, _group, variant])
	var size := int(image.get_height() * 0.8)
	return _fit(image, Rect2i(image.get_size() / 2 - Vector2i(size, size) / 2, Vector2i(size, size)), FACE_PANEL)


## N at the lectern, from the room: a little above eye height, from the front desks.
func _frame_lectern(variant: String) -> Image:
	_show_all()
	await _stage_room()
	var n: CharacterVisualAnimation = _cast["n"]["animator"]
	var head := _head_point(n)
	var frame := await _frame_from(head + Vector3(0.9, 0.15, 2.2), head + Vector3(-0.1, -0.4, 0.0), 42.0)
	var image: Image = frame["image"]
	var box := _screen_box(frame["camera"], _subtree_aabb(n))
	await _measure_drawn(n, frame["camera"], image, box, "%s_lectern_%s" % [_group, variant])
	_drop_camera()
	image.save_png("%s/%s_lectern_%s.png" % [SHOT_DIR, _group, variant])
	return _fit(image, box.grow(int(box.size.y * 0.3)), WIDE_PANEL)


func _frame_lineup_sun(variant: String) -> Image:
	return await _lineup(LINEUP_SUN, 25.0, Vector3.BACK, "%s_lineup_sun_%s" % [_group, variant])


func _frame_lineup_shade(variant: String) -> Image:
	return await _lineup(LINEUP_SHADE, 90.0 - 15.0, Vector3.RIGHT, "%s_lineup_shade_%s" % [_group, variant])


func _frame_lineup_game(variant: String) -> Image:
	_show_all()
	await _stage_room()
	return await _rig_panel("%s_lineup_game_%s" % [_group, variant], ["protagonist", "q", "n"], WIDE_PANEL, 0.25)


## Talking to Q: the click's own path, held on the first line while the focus settles.
func _frame_dialogue_q(variant: String) -> Image:
	var image := await _dialogue_q_native("%s_dialogue_q_%s" % [_group, variant])
	if image == null:
		return null
	return _fit(image, Rect2i(Vector2i.ZERO, image.get_size()), WIDE_PANEL)


## Q's conversation from the game's own camera, at native size - the #384 close-up
## spec keeps an unmodified game frame next to its staged close-ups.
func _dialogue_q_native(shot_name: String) -> Image:
	_show_all()
	await _stage_room()
	_player.teleport(Transform3D(Basis(), Vector3(-3.3, 0.0, 4.2)))
	_player.face_toward(Vector3.FORWARD)
	await _frames(30)
	var interaction := _player.get_node_or_null(^"InteractionController") as InteractionController
	var target: Interactable = (_room as LocationRoot).find_interactable(&"q_talk") if _room is LocationRoot else null
	if interaction == null or target == null:
		_failures.append("Could not talk to Q for the dialogue frame.")
		return null
	_set_ui(true)
	interaction.set_enabled(true)
	interaction.request_activation(target)
	await _wait(2.4)
	var image := await _grab(shot_name)
	await _quiet(20.0)
	_set_ui(false)
	_set_interaction(false)
	return image


## N's class conversation with N at the lectern, from the game camera.
func _frame_dialogue_n(variant: String) -> Image:
	_show_all()
	await _stage_room()
	_player.teleport(Transform3D(Basis(), Vector3(0.3, 0.0, -1.6)))
	_player.face_toward(Vector3.FORWARD)
	await _frames(45)
	_set_ui(true)
	_dialogue.play_conversation(&"n_class")
	await _wait(2.0)
	var image := await _grab("%s_dialogue_n_%s" % [_group, variant])
	await _quiet(30.0)
	_set_ui(false)
	return _fit(image, Rect2i(Vector2i.ZERO, image.get_size()), WIDE_PANEL)


# --- motion evidence ----------------------------------------------------------


## Same side-on camera and pixel crop in both renders, independent of hair bounds.
func _frame_stride_profile(variant: String) -> Image:
	var subject := _subject_for_group()
	await _solo(subject, SUN_SPOT, 0.0)
	var centre := subject.global_position + Vector3.UP * 0.88
	var frame := await _frame_from(centre + Vector3.LEFT * 2.65, centre, 45.0)
	var camera := frame["camera"] as Camera3D
	var frame_size := (frame["image"] as Image).get_size()
	var crop := Vector2i(roundi(frame_size.y * 0.52), roundi(frame_size.y * 0.92))
	var box := Rect2i((frame_size - crop) / 2, crop)
	var sheet := await _motion_strip("profile_" + variant, ["protagonist"], "walk",
		[0.0, 0.24, 0.55, 0.76], Vector2i(192, 340), camera, box)
	_drop_camera()
	return sheet


## No alternate rig or clip: scrub the three real walk libraries in a staged lineup,
## without advancing the actors through space. Runtime tests cover actual foot travel.
func _frame_cast_stride(variant: String) -> Image:
	_show_all()
	var labels: Array[String] = ["protagonist", "q", "n"]
	for index in labels.size():
		_place(_cast[labels[index]]["animator"], LINEUP_SUN[index], -20.0)
	await _player.camera_rig.frame_point(LINEUP_SUN[1], 0.0)
	await _wait(0.4)
	var sheet := await _motion_strip("stride_" + variant, labels, "walk", [0.0, 0.23, 0.48, 0.74], Vector2i(312, 268))
	await _player.camera_rig.release_frame(0.0)
	return sheet


## Keep the real scene presentation on an N line before sampling the active clip.
func _frame_lectern_motion(variant: String) -> Image:
	_show_all()
	await _stage_room()
	_player.teleport(Transform3D(Basis.IDENTITY, Vector3(0.3, 0.0, -1.6)))
	_player.face_toward(Vector3.FORWARD)
	_set_ui(true)
	if not _dialogue.play_conversation(&"n_class"):
		_failures.append("The lesson motion fixture could not open n_class.")
		return null
	var n: CharacterVisualAnimation = _cast["n"]["animator"]
	if not await Harness.wait_until(func() -> bool: return n.get_current_clip() == "talk", 5.0):
		_failures.append("N did not enter talk from the lesson's first visible line.")
		return null
	await _wait(0.45)
	# Hide the right-side narrative panel while sampling N's 3D lectern talk poses so
	# the opaque reading column does not cover N's screen box (dialogue UI is covered
	# separately by _frame_dialogue_n).
	_set_ui(false)
	var sheet := await _motion_strip("lesson_" + variant, ["n"], "talk", [0.0, 0.31, 0.51, 0.86], Vector2i(200, 214))
	await _quiet(30.0)
	return sheet


func _frame_seat_motion(variant: String) -> Image:
	_show_all()
	await _stage_room()
	var student: CharacterVisualAnimation = _cast["student"]["animator"]
	await _player.camera_rig.frame_point(student.global_position, 0.0)
	await _wait(0.4)
	var sheet := await _motion_strip("seat_" + variant, ["student"], "sit_idle", [0.0, 0.36, 0.55, 0.92], Vector2i(200, 214))
	await _player.camera_rig.release_frame(0.0)
	return sheet


## Keep the lens, angle and crop fixed within each strip. Original full viewport frames
## go in the artifact too. A paired capture supplies the same framing to both legs.
func _motion_strip(
	shot_name: String, labels: Array[String], clip: String, phases: Array[float], cell: Vector2i,
	capture_camera: Camera3D = null, fixed_crop: Rect2i = Rect2i()
) -> Image:
	var camera := _player.camera_rig.camera if capture_camera == null else capture_camera
	camera.current = true
	var bounds := Rect2i()
	for label in labels:
		var own := _screen_box(camera, _subtree_aabb(_cast[label]["animator"]))
		if own.intersection(Rect2i(Vector2i.ZERO, root.size)).size.y < 10:
			_failures.append("%s is out of the capture camera in %s." % [label, shot_name])
			return null
		bounds = own if bounds.size == Vector2i.ZERO else bounds.merge(own)
	var box := bounds.grow(int(bounds.size.y * 0.15)) if fixed_crop.size == Vector2i.ZERO else fixed_crop
	var rig := _player.camera_rig
	rig.set_physics_process(false)
	const GAP := 4
	var width := (cell.x + GAP) * phases.size() - GAP
	var strip := Image.create(width, cell.y, false, Image.FORMAT_RGB8)
	strip.fill(BACKGROUND)
	for index in phases.size():
		for label in labels:
			_pose(_cast[label]["animator"], clip, phases[index])
		var frame_name := "motion_%s_%02d" % [shot_name, roundi(phases[index] * 100.0)]
		var image := await _grab(frame_name)
		if index == 0:
			for label in labels:
				var subject: CharacterVisualAnimation = _cast[label]["animator"]
				await _measure_drawn(subject, camera, image, _screen_box(camera, _subtree_aabb(subject)), frame_name)
		var panel := _fit(image, box, cell)
		strip.blit_rect(panel, Rect2i(Vector2i.ZERO, cell), Vector2i(index * (cell.x + GAP), 0))
	for label in labels:
		var animator: CharacterVisualAnimation = _cast[label]["animator"]
		CharacterAnimation.play(animator.get_animation_player(), animator.get_current_clip(), 0.0)
		animator.set_process(true)
	rig.set_physics_process(true)
	_note("%s: char/%s at phases %s; fov %.1f°, fixed crop %s" % [shot_name, clip, str(phases), camera.fov, str(box)])
	return strip


# --- #384 close-up specification frames ---------------------------------------


## The groups that follow #384's native viewport: one 1920x1080 frame per job, no
## cropping, no rescaling of the published pixels.
func _is_spec_group() -> bool:
	return _group.begins_with("closeup_") or _group.begins_with("motion_spec_") \
		or _group.begins_with("compare_")


## The camera distance that puts the head span (skull top to chin) on CLOSEUP_HEAD_PX.
## Shared by the still frames, the deformation strip and the run frames, so the scale
## is one number everywhere.
func _closeup_distance() -> float:
	var span := CLOSEUP_SKULL_TOP + CLOSEUP_CHIN
	return span * float(root.size.y) / (2.0 * CLOSEUP_HEAD_PX * tan(deg_to_rad(CLOSEUP_FOV * 0.5)))

## One staged close-up frame: `spot` and `facing` place the character exactly like the
## body frames do, the camera orbits `orbit` degrees round from the character's front
## and solves its distance so the measured head span lands on CLOSEUP_HEAD_PX, and
## `grey` swaps every material (look, outline, overlay, next pass) for one flat grey
## override so structure can be judged without paint, line work or noise. The frame
## comes back untouched at native size; the sheet machinery publishes it as-is.
func _closeup_shot(kind: String, variant: String, spot: Vector3, facing: float, orbit: float, grey: bool) -> Image:
	var subject := _subject_for_group()
	await _solo(subject, spot, facing)
	var head := _head_point(subject)
	var direction := _forward(subject).rotated(Vector3.UP, deg_to_rad(orbit))
	var centre := head + Vector3.UP * ((CLOSEUP_SKULL_TOP - CLOSEUP_CHIN) * 0.5)
	var distance := _closeup_distance()
	var shot_name := "%s_%s_%s" % [_group, kind, variant]
	var saved: Array = []
	if grey:
		saved = _grey_on(subject)
	var image: Image = null
	var camera: Camera3D = null
	var head_px := 0.0
	for attempt in 4:
		var frame := await _frame_from(centre + direction * distance, centre, CLOSEUP_FOV)
		camera = frame["camera"]
		image = frame["image"]
		var top: Vector2 = camera.unproject_position(head + Vector3.UP * CLOSEUP_SKULL_TOP)
		var bottom: Vector2 = camera.unproject_position(head - Vector3.UP * CLOSEUP_CHIN)
		head_px = absf(top.y - bottom.y)
		_note("%s: pass %d head span %.0f px at %.3f m" % [shot_name, attempt + 1, head_px, distance])
		if head_px >= CLOSEUP_MIN_PX and head_px <= CLOSEUP_MAX_PX:
			break
		distance *= head_px / CLOSEUP_HEAD_PX
	if head_px < CLOSEUP_MIN_PX or head_px > CLOSEUP_MAX_PX:
		_failures.append("%s: head span solved to %.0f px, outside %d-%d." % [shot_name, head_px, int(CLOSEUP_MIN_PX), int(CLOSEUP_MAX_PX)])
	await _measure_drawn(subject, camera, image, _head_screen_box(camera, head), shot_name)
	_drop_camera()
	if grey:
		_grey_off(saved)
	# A black frame would still pass the distance solve; publish nothing without
	# proof something was actually on screen (the preview is the deliverable).
	var total := 0.0
	var count := 0
	for y in range(0, image.get_height(), 16):
		for x in range(0, image.get_width(), 16):
			total += image.get_pixel(x, y).get_luminance()
			count += 1
	var mean := total / float(maxi(count, 1))
	if mean < 0.04:
		_failures.append("%s is black (mean luminance %.3f): nothing reached the frame." % [shot_name, mean])
	image.save_png("%s/%s.png" % [SHOT_DIR, shot_name])
	_note(
		"%s: subject=%s spot=%s facing=%.0f orbit=%.0f fov=%.1f distance=%.3f head_px=%.0f span=skull%+.2f/chin-%.2fm grey=%s engine=%s/%s"
		% [
			shot_name, _subject_label(), str(spot), facing, orbit, CLOSEUP_FOV,
			distance, head_px, CLOSEUP_SKULL_TOP, CLOSEUP_CHIN, str(grey),
			RenderingServer.get_current_rendering_method(), RenderingServer.get_current_rendering_driver_name(),
		]
	)
	return image


## The two projection points the head span and its screen box are measured between.
func _head_screen_box(camera: Camera3D, head: Vector3) -> Rect2i:
	var top: Vector2 = camera.unproject_position(head + Vector3.UP * CLOSEUP_SKULL_TOP)
	var bottom: Vector2 = camera.unproject_position(head - Vector3.UP * CLOSEUP_CHIN)
	var half := maxf(absf(top.y - bottom.y), 40.0) * 0.8
	var centre := Vector2((top.x + bottom.x) * 0.5, (top.y + bottom.y) * 0.5)
	return Rect2i(
		Vector2i(int(centre.x - half), int(centre.y - half)),
		Vector2i(int(half * 2.0), int(half * 2.0))
	)


## One row of the deformation check: the same staged close-up with one face channel
## held at 0, 0.5 and 1, laid side by side. The channel is written through the applier
## that owns it in the game - `_hold_blink` for the lid, `set_face_state` for a directed
## state - never by setting a blend shape here. Each step must move the drawn pixels
## (a face that does not move is the failure this exists to catch), and the step is
## photographed by the same staged camera as the still frames.
func _face_weight_strip(
	subject: CharacterVisualAnimation, variant: String, kind: String, channel: StringName,
	state: StringName
) -> Image:
	var applier := _cast[_subject_label()]["applier"] as CharacterLookApplier
	if applier == null:
		_failures.append("%s: %s has no CharacterLookApplier to hold a face channel." % [_group, _subject_label()])
		return null
	if applier.look == null:
		# The textured protagonist has no face channel (no morphs): publish the resting
		# close-up tiled where the weight strip would be, and say so in the log, instead
		# of failing a frame that has no channel by construction.
		_note("%s_%s: %s has no face channel (textured model); capturing the resting close-up instead of a weight strip"
			% [_group, kind, _subject_label()])
		await _solo(subject, SUN_SPOT, -90.0)
		subject.set_process(false)
		var applier_was_processing := applier.is_processing()
		applier.set_process(false)
		var head := _head_point(subject)
		var centre := head + Vector3.UP * ((CLOSEUP_SKULL_TOP - CLOSEUP_CHIN) * 0.5)
		await _frame_from(centre + _forward(subject) * _closeup_distance(), centre, CLOSEUP_FOV)
		await _frames(3)
		await RenderingServer.frame_post_draw
		var image := root.get_texture().get_image()
		var panel := _fit(image, Rect2i(Vector2i(160, 0), Vector2i(1920 - 320, 1080)), Vector2i(480, 270))
		var sheet := Image.create(480 * 3 + 16, 270, false, panel.get_format())
		sheet.fill(Color(0.04, 0.04, 0.04))
		for index in 3:
			sheet.blit_rect(panel, Rect2i(Vector2i.ZERO, Vector2i(480, 270)), Vector2i(index * 488, 0))
		subject.set_process(true)
		applier.set_process(applier_was_processing)
		_drop_camera()
		sheet.save_png("%s/%s_%s__%s.png" % [SHOT_DIR, _group, kind, variant])
		return sheet
	if channel == &"state" and not (applier.look != null and (applier.look.face_states as Dictionary).has(String(state))):
		_failures.append("%s: the %s look has no '%s' face state to photograph." % [_group, _subject_label(), state])
		return null
	if channel == &"blink" and (applier.look == null or applier.look.blink_shapes.is_empty()):
		_failures.append("%s: the %s look has no blink shapes to photograph." % [_group, _subject_label()])
		return null
	await _solo(subject, SUN_SPOT, -90.0)
	# A held channel needs a body that is not being animated under it: the idle clip
	# sways the whole skeleton, and a sway of a few pixels between panels would be
	# counted as the channel moving. Stop the clip as well as the frame hook, so what
	# the strip measures is the face and nothing else.
	subject.set_process(false)
	# The applier owns the face blend clock. Pause it too: otherwise its _process
	# advances a requested 0.5 state toward 1.0 while the strip is being captured,
	# making the half and full panels indistinguishable on a fast local renderer.
	var applier_was_processing := applier.is_processing()
	applier.set_process(false)
	var player := subject.get_animation_player()
	var resume_speed := 1.0
	if player != null:
		resume_speed = player.speed_scale
		player.pause()
	var head := _head_point(subject)
	var centre := head + Vector3.UP * ((CLOSEUP_SKULL_TOP - CLOSEUP_CHIN) * 0.5)
	var frame := await _frame_from(centre + _forward(subject) * _closeup_distance(), centre, CLOSEUP_FOV)
	var camera: Camera3D = frame["camera"]
	var weights: Array[float] = [0.0, 0.5, 1.0]
	var panels: Array = []
	var previous: Image = null
	var changed: Array[float] = []
	var box := _head_screen_box(camera, head)
	for weight: float in weights:
		if not _hold_face_channel(applier, channel, state, weight):
			_failures.append("%s: weight %.1f could not be written on %s." % [_group, weight, _subject_label()])
			applier.set_process(applier_was_processing)
			subject.set_process(true)
			if player != null:
				player.speed_scale = resume_speed
				player.play()
			_drop_camera()
			return null
		await _frames(3)
		await RenderingServer.frame_post_draw
		var image := root.get_texture().get_image()
		if previous != null:
			changed.append(_changed_share(previous, image, box))
		previous = image
		panels.append(_fit(image, Rect2i(Vector2i(160, 0), Vector2i(1920 - 320, 1080)), Vector2i(480, 270)))
	# The control: back at rest, the same frame again. If the body or the camera crept
	# while the strip was taken, this pair differs as much as a weight step would and
	# the numbers above would be measuring the creep, not the face.
	_hold_face_channel(applier, channel, state, 0.0)
	await _frames(3)
	await RenderingServer.frame_post_draw
	var rest_again: Image = root.get_texture().get_image()
	var drift := _changed_share(panels[0] as Image, rest_again, box)
	_note("%s_%s: rest frame drift between the first and last panel %.3f%% of the head box" % [_group, kind, drift * 100.0])
	if drift > 0.0015:
		_failures.append(
			"%s_%s: the body moved %.3f%% between the rest frames - the strip is not a face comparison."
			% [_group, kind, drift * 100.0]
		)
	# One row per channel: rest, half blend, held. The panels are the real frames.
	var sheet := Image.create(480 * 3 + 16, 270, false, (panels[0] as Image).get_format())
	sheet.fill(Color(0.04, 0.04, 0.04))
	for index in panels.size():
		sheet.blit_rect(panels[index], Rect2i(Vector2i.ZERO, Vector2i(480, 270)), Vector2i(index * 488, 0))
	if player != null:
		player.speed_scale = resume_speed
		player.play()
	subject.set_process(true)
	applier.set_process(applier_was_processing)
	_drop_camera()
	var shot_name := "%s_%s__%s" % [_group, kind, variant]
	sheet.save_png("%s/%s.png" % [SHOT_DIR, shot_name])
	var what := "blink" if channel == &"blink" else String(state)
	var largest := 0.0
	for share: float in changed:
		largest = maxf(largest, share)
	_note(
		"%s: %s weights 0/0.5/1 changed %.2f%% then %.2f%% of the head box"
		% [shot_name, what, float(changed[0] if changed.size() > 0 else 0.0) * 100.0,
			float(changed[1] if changed.size() > 1 else 0.0) * 100.0]
	)
	# A channel that draws the same pixels at every weight is the defect this frame
	# exists to catch: report it instead of publishing a strip as evidence it moved.
	# Historical baseline/before variants may carry the unfixed weights that the PR
	# is replacing, so record their low motion in the log without failing the fix.
	if largest < 0.0015:
		if variant == "baseline" or variant == "before":
			_note(
				"%s: historical %s moved %.3f%% of the head box at full weight (below 0.15%% gate; baseline exempt)."
				% [shot_name, what, largest * 100.0]
			)
		else:
			_failures.append(
				"%s: %s moved %.3f%% of the head box at full weight - the face did not change."
				% [shot_name, what, largest * 100.0]
			)
	return sheet


## Writes `weight` on the channel through its owning API: the lid through the
## applier's own blink channel, a directed state through `set_face_state` (0 clears,
## 0.5 holds a half blend, 1 is the held state). Returns false when the channel does
## not exist for this character, so the caller reports it rather than drawing nothing.
func _hold_face_channel(applier: CharacterLookApplier, channel: StringName, state: StringName, weight: float) -> bool:
	if channel == &"blink":
		if applier.look == null or applier.look.blink_shapes.is_empty():
			return false
		applier.blinking = false
		applier.call(&"_set_blink", weight)
		return true
	if weight <= 0.0:
		applier.clear_face_state(0.0)
		return true
	if not applier.set_face_state(state, 0.0):
		return false
	if weight < 1.0:
		# A half blend is written by the applier's own composition, at the weight the
		# frame asks for: the state's target under the resting expression.
		applier.set(&"_state_weight", weight)
		applier.call(&"_write_state_shapes")
	return true


## The share of `box` whose pixels differ between two frames, sampled every third pixel
## (the same step `_measure_drawn` uses).
func _changed_share(before: Image, after: Image, box: Rect2i) -> float:
	var area := box.intersection(Rect2i(Vector2i.ZERO, before.get_size()))
	if area.size.x < 8 or area.size.y < 8:
		return 0.0
	var changed := 0
	var total := 0
	for y in range(area.position.y, area.end.y, 3):
		for x in range(area.position.x, area.end.x, 3):
			total += 1
			var a := before.get_pixel(x, y)
			var b := after.get_pixel(x, y)
			if absf(a.r - b.r) + absf(a.g - b.g) + absf(a.b - b.b) > 0.06:
				changed += 1
	return float(changed) / float(maxi(total, 1))


## One flat grey StandardMaterial3D over every mesh, overlay (outline pass) cleared;
## returns what has to be put back. Surface overrides are the level that renders -
## material_override alone changed nothing against the look applier's paint - and
## Godot 4 has no material_next_pass to clear.
func _grey_on(subject: Node3D) -> Array:
	var material := StandardMaterial3D.new()
	material.albedo_color = Color(0.62, 0.62, 0.62)
	material.roughness = 1.0
	material.metallic = 0.0
	var saved: Array = []
	var meshes := 0
	for node in subject.find_children("*", "MeshInstance3D", true, false):
		var mesh := node as MeshInstance3D
		if mesh == null:
			continue
		meshes += 1
		var surfaces: Array = []
		for surface in mesh.get_surface_override_material_count():
			surfaces.append(mesh.get_surface_override_material(surface))
			# Both levels: the look applier paints through surface overrides, so a
			# grey frame has to beat them wherever the renderer reads them from.
			mesh.set_surface_override_material(surface, material)
		saved.append([mesh, mesh.material_override, mesh.material_overlay, surfaces])
		mesh.material_override = material
		mesh.material_overlay = null
	_note("grey: %d mesh(es) under %s overridden" % [meshes, subject.name])
	if meshes == 0:
		_failures.append("Grey frame found no MeshInstance3D under %s." % subject.name)
	return saved


func _grey_off(saved: Array) -> void:
	for entry: Array in saved:
		var mesh := entry[0] as MeshInstance3D
		if not is_instance_valid(mesh):
			continue
		var surfaces: Array = entry[3]
		for surface in surfaces.size():
			mesh.set_surface_override_material(surface, surfaces[surface])
		mesh.material_override = entry[1]
		mesh.material_overlay = entry[2]


func _frame_cp_front(variant: String) -> Image:
	return await _closeup_shot("cp_front", variant, SUN_SPOT, -90.0, 0.0, false)


## In the west wall's shade, facing into the room: the same distance maths, ambient
## light only, so the form reads without the sun's modelling.
func _frame_cp_front_shade(variant: String) -> Image:
	return await _closeup_shot("cp_front_shade", variant, SHADE_SPOT, 90.0, 0.0, false)


## Facing away from the windows with the camera on the room side: the sun rims the
## silhouette from behind and the face falls to its shadow side.
func _frame_cp_front_backlit(variant: String) -> Image:
	return await _closeup_shot("cp_front_backlit", variant, SUN_SPOT, 90.0, 0.0, false)


func _frame_cp_tq_left(variant: String) -> Image:
	return await _closeup_shot("cp_tq_left", variant, SUN_SPOT, -90.0, 45.0, false)


func _frame_cp_tq_right(variant: String) -> Image:
	return await _closeup_shot("cp_tq_right", variant, SUN_SPOT, -90.0, -45.0, false)


func _frame_cp_side(variant: String) -> Image:
	return await _closeup_shot("cp_side", variant, SUN_SPOT, -90.0, 90.0, false)


## Behind the head with the sun behind the camera: the hair and the back of the
## skull in full light.
func _frame_cp_back(variant: String) -> Image:
	return await _closeup_shot("cp_back", variant, SUN_SPOT, -90.0, 180.0, false)


func _frame_cp_grey_front(variant: String) -> Image:
	return await _closeup_shot("cp_grey_front", variant, SUN_SPOT, -90.0, 0.0, true)


## The game's own camera at native size: the normal framing the close-ups sit next
## to - the conversation with Q as the game frames it, the protagonist at the start
## desk otherwise.
func _frame_cp_gameplay(variant: String) -> Image:
	if _group == "closeup_q":
		return await _dialogue_q_native("%s_cp_gameplay_%s" % [_group, variant])
	_show_all()
	await _stage_room()
	return await _rig_panel("%s_cp_gameplay_%s" % [_group, variant], ["protagonist"], Vector2i.ZERO, 1.4)


## The deformation frames: the same front close-up, one face channel held at each of
## its 0 / 0.5 / 1 weights. Every weight is written through the applier that owns the
## channel in the game (`_hold_blink`, `CharacterLookApplier.set_face_state`), never
## by setting a blend shape here, and the picture is taken while the channel is held:
## if the mesh did not move there is nothing to see and the frame is a failure.
func _frame_cp_blink(variant: String) -> Image:
	return await _face_weight_strip(_subject_for_group(), variant, "cp_blink", &"blink", CLOSEUP_STATES[0])


func _frame_cp_states(variant: String) -> Image:
	return await _face_weight_strip(_subject_for_group(), variant, "cp_states", &"state", CLOSEUP_STATES[0])


# --- #384 run frames: an animated close-up, and the same channels as weights -----


func _frame_ms_blink(variant: String) -> Image:
	return await _face_weight_strip(_subject_for_group(), variant, "ms_blink", &"blink", CLOSEUP_STATES[0])


func _frame_ms_states(variant: String) -> Image:
	return await _face_weight_strip(_subject_for_group(), variant, "ms_states", &"state", CLOSEUP_STATES[0])


## The animated close-up: the head is really moving while it is photographed - the idle
## clip plays, a look away and back turns the head through the game's own `NpcGaze`,
## the directed face changes from friendly to listening through the applier, and the
## camera turns round the head as a last beat. The still is the first rendered frame;
## held under the movie maker (`--write-movie`, `--fixed-fps`), the same beats are the
## 15-30 s run video #384 asks for. Nothing is scrubbed here: no `_pose()` and no
## `set_process(false)`, so the pixels come from the running scene.
func _frame_ms_run(variant: String) -> Image:
	var subject := _subject_for_group()
	var applier := _cast[_subject_label()]["applier"] as CharacterLookApplier
	await _solo(subject, SUN_SPOT, -90.0)
	# The game's own state, not a frozen pose: locomotion and the idle layers run.
	subject.set_process(true)
	var player := subject.get_animation_player()
	if player != null:
		player.play("%s/idle" % String(CharacterAnimation.LIBRARY_NAME), 0.2)
	# A real camera, held while the beats run, so every frame is a close-up.
	var head := _head_point(subject)
	var centre := head + Vector3.UP * ((CLOSEUP_SKULL_TOP - CLOSEUP_CHIN) * 0.5)
	var distance := _closeup_distance()
	var direction := _forward(subject)
	var frame := await _frame_from(centre + direction * distance, centre, CLOSEUP_FOV)
	var camera: Camera3D = frame["camera"]
	var first: Image = frame["image"]
	var start_clip := subject.get_current_clip()
	var turned_degrees := 0.0
	# One sampled frame before the beats too: a black render tells us now, not only
	# after the whole run has been held.
	await _grab("%s_ms_run_start" % _group)
	await _hold_frames(RUN_HOLD)
	# Beat 1: the head turns away and comes back - the gaze the game uses to look at
	# the player, on a mark beside the lens, then released.
	var turn_target := _turn_mark(centre, camera, 24.0, 2.0)
	var ok_gaze := await _hold_gaze(subject, turn_target, 3.0)
	if ok_gaze:
		var gaze: NpcGaze = _gaze_of(subject)
		if gaze == null:
			gaze = _closeup_gaze
		if gaze != null:
			turned_degrees = gaze.get_measured_head_turn_degrees()
			_note(
				"%s: gaze turn applied %.1f deg of %.1f wanted, head bone turned %.1f deg"
				% [_group, gaze.get_applied_yaw_degrees(), gaze.get_desired_yaw_degrees(), turned_degrees]
			)
	await _hold_frames(RUN_BEAT)
	_release_gaze(subject)
	await _hold_frames(RUN_BEAT)
	# Beat 2: the expression change, through the single writer of face state. The
	# textured protagonist has no face states (no morphs); the beat is skipped, not
	# failed - the gaze and camera beats above and below are the motion under test.
	var friendly := 0.0
	if applier == null or applier.look == null or not (applier.look.face_states as Dictionary).has("friendly"):
		_note("%s: no face states on %s; expression beat skipped" % [_group, _subject_label()])
		await _hold_frames(RUN_BEAT)
	else:
		if not applier.set_face_state(&"friendly", 0.35):
			_failures.append("%s: the %s look has no 'friendly' state." % [_group, _subject_label()])
			return null
		await _hold_frames(RUN_BEAT)
		friendly = applier.get_face_state_weight()
		if not applier.set_face_state(&"listening", 0.35):
			_failures.append("%s: the %s look has no 'listening' state." % [_group, _subject_label()])
			return null
		await _hold_frames(RUN_BEAT * 2)
		applier.clear_face_state(0.35)
		await _hold_frames(RUN_BEAT)
	# Beat 3: the camera turns round the head, the same distance solve kept.
	var turned := await _frame_from(centre + direction.rotated(Vector3.UP, deg_to_rad(-45.0)) * distance, centre, CLOSEUP_FOV)
	var last: Image = turned["image"]
	_note(
		"%s: run frames end to end - gaze ok=%s (%.1f deg measured), friendly weight %.2f, clip %s"
		% [_group, str(ok_gaze), turned_degrees, friendly, start_clip]
	)
	# The head really moved: a run that never turns is not the motion #384 asks for.
	if ok_gaze and absf(turned_degrees) < 5.0:
		_failures.append("%s: the run's gaze left the head bone turned only %.1f deg." % [_group, turned_degrees])
	_drop_camera()
	_note(
		"%s: run still is the first rendered frame at %dx%d; the video is the same run under --write-movie"
		% [_group, first.get_width(), first.get_height()]
	)
	first.save_png("%s/%s_ms_run_%s.png" % [SHOT_DIR, _group, variant])
	last.save_png("%s/%s_ms_run_end_%s.png" % [SHOT_DIR, _group, variant])
	# The run's two ends are also published inline (at half size - the native PNGs and
	# the video stay in the artifact), so the owner can see where the run starts and
	# where the turn round the head leaves it without downloading anything.
	var half := Rect2i(Vector2i.ZERO, Vector2i(first.get_width(), first.get_height()))
	_sheet(
		"%s_ms_run_ends__%s" % [_group, variant],
		[
			_fit(first, half, Vector2i(960, 540)),
			_fit(last, half, Vector2i(960, 540)),
		],
		2
	)
	return first


## Holds `count` rendered frames. Under the movie maker every `process_frame` renders
## one output frame, so this is the video's length; in a window it is a pause.
func _hold_frames(count: int) -> void:
	for index in count:
		await process_frame


## A mark about `degrees` off the face, `metres` out from `head`: what the head turns
## to. It is placed from the head, not from the lens - the camera stands *in front of*
## the head looking back at it, so a mark measured from the lens would land behind the
## head and ask for a half-turn the close-up never gets to show.
func _turn_mark(head: Vector3, camera: Camera3D, degrees: float, metres: float) -> Node3D:
	var mark := Node3D.new()
	mark.name = "CloseupTurnMark"
	_room.add_child(mark)
	var towards_camera := camera.global_position - head
	towards_camera.y = 0.0
	towards_camera = towards_camera.normalized() if towards_camera.length_squared() > 0.0001 else Vector3.BACK
	mark.global_position = head + towards_camera.rotated(Vector3.UP, deg_to_rad(degrees)) * metres
	_closeup_mark = mark
	return mark


func _gaze_of(subject: CharacterVisualAnimation) -> NpcGaze:
	for label: String in _cast:
		if _cast[label]["animator"] == subject:
			var holder: Node = _cast[label]["holder"]
			if holder.has_method("get_gaze"):
				return holder.call("get_gaze") as NpcGaze
	return null


## Turns `subject` to the mark with the game's own gaze and waits for the turn to land.
## The player has no `NpcActor.watch()`: `NpcGaze` itself is the mechanism both the
## holder and the player can use, so it is added under the skeleton the way
## `NpcActor._ensure_gaze()` adds it, and the measured head turn is the proof.
func _hold_gaze(subject: CharacterVisualAnimation, mark: Node3D, limit_seconds: float) -> bool:
	var label := _subject_label()
	var holder: Node = _cast.get(label, {}).get("holder")
	var gaze: NpcGaze = _gaze_of(subject)
	if holder != null and holder.has_method("watch"):
		holder.call("watch", mark, mark.global_position.y)
		gaze = _gaze_of(subject)
	elif gaze == null:
		var skeleton := subject.get_skeleton()
		if skeleton == null:
			_failures.append("%s: %s has no skeleton to turn." % [_group, label])
			return false
		# `NpcGaze` measures its turn from the actor's own `-Z`, which the player's
		# pivot and the visual's 180 degree offset do not share. A proxy that points
		# its `-Z` the way the model is drawn gives the modifier the same convention
		# the NPC actors have, without touching the player's transforms.
		var proxy := Node3D.new()
		proxy.name = "CloseupFacingProxy"
		_room.add_child(proxy)
		var facing := _forward(subject)
		proxy.global_position = subject.global_position
		proxy.rotation.y = atan2(-facing.x, -facing.z)
		_closeup_proxy = proxy
		gaze = NpcGaze.new()
		gaze.name = "CloseupGaze"
		gaze.setup(proxy)
		skeleton.add_child(gaze)
		_closeup_gaze = gaze
		gaze.look_at_node(mark, mark.global_position.y)
	if gaze == null:
		_failures.append("%s: no NpcGaze on %s's skeleton." % [_group, label])
		return false
	# 0.8 of the way in and clearly turned is the claim: the head is on its way to a
	# mark it can see, with the eyes leading it. Waiting for 1.0 exactly would race the
	# skeleton modifier's own blend.
	var arrived := await Harness.wait_until(
		func() -> bool: return gaze.get_weight() > 0.8 and absf(gaze.get_applied_yaw_degrees()) > 8.0,
		limit_seconds
	)
	if not arrived:
		_failures.append(
			"%s: the head did not turn to the mark (weight %.2f, applied %.1f deg)."
			% [_group, gaze.get_weight(), gaze.get_applied_yaw_degrees()]
		)
	return arrived


func _release_gaze(subject: CharacterVisualAnimation) -> void:
	var label := _subject_label()
	var holder: Node = _cast.get(label, {}).get("holder")
	if holder != null and holder.has_method("stop_watching"):
		holder.call("stop_watching")
	var gaze := _gaze_of(subject)
	if gaze != null and gaze.has_method("let_go"):
		gaze.call("let_go")
	for node in _room.get_children():
		if node.name == "CloseupTurnMark" or node.name == "CloseupFacingProxy":
			node.queue_free()



# --- staging ------------------------------------------------------------------


func _subject_for_group() -> CharacterVisualAnimation:
	var label := _subject_label()
	if not _cast.has(label):
		label = "protagonist"
	return _cast[label]["animator"]


## The cast label a group photographs: closeup_p and motion_spec_p are the
## protagonist's groups, closeup_q and motion_spec_q are Q's.
func _subject_label() -> String:
	var label := _group
	for prefix: String in ["closeup_", "motion_spec_", "compare_"]:
		if label.begins_with(prefix):
			label = label.trim_prefix(prefix)
			break
	return "protagonist" if label == "p" else label


func _hide_nameplates() -> void:
	for label: String in _cast:
		var holder: Node = _cast[label]["holder"]
		var plate := holder.get_node_or_null(^"Nameplate") as Node3D
		if plate != null:
			plate.visible = false


func _show_all() -> void:
	for label: String in _cast:
		(_cast[label]["animator"] as Node3D).visible = true
		(_cast[label]["holder"] as Node3D).visible = true


## One character alone at `at`, facing `facing` degrees round from +Z; the others hidden.
func _solo(subject: CharacterVisualAnimation, at: Vector3, facing: float) -> void:
	for label: String in _cast:
		var animator: CharacterVisualAnimation = _cast[label]["animator"]
		animator.visible = animator == subject
	_place(subject, at, facing)
	await _wait(0.4)
	_hide_nameplates()


## Everyone where the room puts them: the player at the start desk, Q at his desk, N at
## the lectern facing the room.
func _stage_room() -> void:
	_place(_cast["protagonist"]["animator"], GAME_PLAYER, 200.0)
	(_cast["q"]["holder"] as Node3D).global_transform = _q_authored
	_place(_cast["n"]["animator"], LECTERN, 0.0)
	(_cast["student"]["holder"] as Node3D).global_transform = _student_authored
	await _wait(1.4)
	_hide_nameplates()


func _lineup(spots: Array, facing: float, side: Vector3, shot_name: String) -> Image:
	_show_all()
	var labels := ["protagonist", "q", "n"]
	for index in labels.size():
		_place(_cast[labels[index]]["animator"], spots[index], facing)
	await _wait(0.6)
	_hide_nameplates()
	var centre: Vector3 = (spots[0] + spots[1] + spots[2]) / 3.0
	var frame := await _frame_from(centre + side * 3.6 + Vector3.UP * 1.25, centre + Vector3.UP * 0.92, 45.0)
	var camera: Camera3D = frame["camera"]
	var image: Image = frame["image"]
	var box := Rect2i()
	for label: String in labels:
		var animator: CharacterVisualAnimation = _cast[label]["animator"]
		var own := _screen_box(camera, _subtree_aabb(animator))
		await _measure_drawn(animator, camera, image, own, "%s (%s)" % [shot_name, label])
		box = own if box.size == Vector2i.ZERO else box.merge(own)
	_drop_camera()
	image.save_png("%s/%s.png" % [SHOT_DIR, shot_name])
	return _fit(image, box.grow(int(box.size.y * 0.08)), WIDE_PANEL)


## Puts the body carrying `subject` at `at` and turns it until the model faces `facing`
## degrees round from +Z (measured on the model, so pivots and visual yaws need no knowing).
func _place(subject: CharacterVisualAnimation, at: Vector3, facing: float) -> void:
	var wanted := deg_to_rad(facing)
	if subject == _cast["protagonist"]["animator"]:
		var yaw := wanted
		for attempt in 3:
			_player.teleport(Transform3D(Basis(Vector3.UP, yaw + PI + 0.0001), at))
			_player.visual_pivot.rotation.y = yaw
			var error := wrapf(wanted - _yaw_of(subject), -PI, PI)
			if absf(error) < 0.01:
				break
			yaw += error
		return
	for label: String in _cast:
		if _cast[label]["animator"] != subject:
			continue
		var holder: Node3D = _cast[label]["holder"]
		holder.global_position = at
		for attempt in 3:
			var error := wrapf(wanted - _yaw_of(subject), -PI, PI)
			if absf(error) < 0.01:
				break
			holder.rotation.y += error
		return


func _yaw_of(subject: CharacterVisualAnimation) -> float:
	var forward := _forward(subject)
	return atan2(forward.x, forward.z)


func _forward(subject: CharacterVisualAnimation) -> Vector3:
	var forward := subject.global_basis.z
	if subject.faces_negative_z:
		forward = -forward
	forward.y = 0.0
	return forward.normalized() if forward.length() > 0.01 else Vector3.BACK


func _pose(animator: CharacterVisualAnimation, clip: String, fraction: float) -> void:
	animator.set_process(false)
	var player := animator.get_animation_player()
	var full := "%s/%s" % [String(CharacterAnimation.LIBRARY_NAME), clip]
	if player == null or not player.has_animation(full):
		_failures.append("%s has no clip %s." % [animator.name, full])
		return
	player.play(full, 0.0)
	player.seek(player.get_animation(full).length * fraction, true)
	player.pause()


func _release(animator: CharacterVisualAnimation) -> void:
	var player := animator.get_animation_player()
	if player != null:
		player.play("%s/idle" % String(CharacterAnimation.LIBRARY_NAME), 0.0)
	animator.set_process(true)


func _set_interaction(enabled: bool) -> void:
	var interaction := _player.get_node_or_null(^"InteractionController") as InteractionController
	if interaction != null:
		interaction.set_enabled(enabled)


func _set_ui(shown: bool) -> void:
	if _ui == null:
		return
	_ui.visible = shown
	if shown:
		# Without the opening, the wake-up fade is never lifted and the end card never
		# hidden by the story: clear both, or the dialogue frames are a black screen.
		var fade := _ui.get_node_or_null(^"FadeLayer") as FadeLayer
		if fade != null:
			fade.set_clear()
			fade.visible = false
		var end_card := _ui.get_node_or_null(^"EndCard") as Control
		if end_card != null:
			end_card.visible = false


# --- cameras and panels ---------------------------------------------------------


func _head_point(animator: CharacterVisualAnimation) -> Vector3:
	var skeleton := animator.get_skeleton()
	var resolved: Dictionary = animator.get_bind_report().get("resolved", {})
	if skeleton == null or not resolved.has("head"):
		return animator.global_position + Vector3.UP * 1.5
	var index := skeleton.find_bone(String(resolved["head"]))
	return skeleton.global_transform * skeleton.get_bone_global_pose(index).origin + Vector3.UP * 0.08


## Head to feet from 2.7 m along `side` from the character.
func _body_panel(subject: CharacterVisualAnimation, side: Vector3, shot_name: String) -> Image:
	var base := subject.global_position
	var frame := await _frame_from(base + side * 2.7 + Vector3.UP * 1.2, base + Vector3.UP * 0.88, 50.0)
	var camera: Camera3D = frame["camera"]
	var image: Image = frame["image"]
	var box := _screen_box(camera, _subtree_aabb(subject))
	await _measure_drawn(subject, camera, image, box, shot_name)
	_drop_camera()
	image.save_png("%s/%s.png" % [SHOT_DIR, shot_name])
	return _fit(image, box.grow(int(box.size.y * 0.06)), BODY_PANEL)


## The face at about 0.75 m along `side`.
func _face_panel(subject: CharacterVisualAnimation, side: Vector3, shot_name: String) -> Image:
	var head := _head_point(subject)
	var frame := await _frame_from(head + side * 0.75 + Vector3.UP * 0.02, head - Vector3.UP * 0.05, 45.0)
	var image: Image = frame["image"]
	_drop_camera()
	image.save_png("%s/%s.png" % [SHOT_DIR, shot_name])
	var size := int(image.get_height() * 0.66)
	return _fit(image, Rect2i(image.get_size() / 2 - Vector2i(size, size) / 2, Vector2i(size, size)), FACE_PANEL)


## Whatever the game's camera rig shows now, cropped round `labels` (`margin` of their
## height around them).
func _rig_panel(shot_name: String, labels: Array, size: Vector2i, margin: float) -> Image:
	var rig_camera := _main.get_node_or_null(^"CameraRig/Camera3D") as Camera3D
	if rig_camera == null and _player.camera_rig != null:
		rig_camera = _player.camera_rig.camera
	if rig_camera != null:
		rig_camera.current = true
	await _frames(45)
	await _wait(0.8)
	var image := await _grab(shot_name)
	var camera := root.get_camera_3d()
	var box := Rect2i()
	for label: String in labels:
		var own := _screen_box(camera, _subtree_aabb(_cast[label]["animator"]))
		box = own if box.size == Vector2i.ZERO else box.merge(own)
	_note("%s: %s cover %s of the %dx%d frame" % [shot_name, ",".join(labels), str(box), image.get_width(), image.get_height()])
	if box.size.x < 6 or box.size.y < 6:
		_failures.append("The game camera does not see %s in %s." % [",".join(labels), shot_name])
		return image if size == Vector2i.ZERO else _fit(image, Rect2i(Vector2i.ZERO, image.get_size()), size)
	# Vector2i.ZERO asks for the untouched native frame (the #384 close-up spec's
	# game-camera comparison); every other caller wants the fitted panel.
	if size == Vector2i.ZERO:
		return image
	return _fit(image, box.grow(int(box.size.y * margin)), size)


func _frame_from(eye: Vector3, target: Vector3, fov: float) -> Dictionary:
	_drop_camera()
	var camera := Camera3D.new()
	camera.fov = fov
	camera.far = 120.0
	camera.near = 0.03
	_room.add_child(camera)
	camera.global_position = eye
	camera.look_at(target, Vector3.UP)
	camera.current = true
	_temporary_camera = camera
	await _frames(12)
	await RenderingServer.frame_post_draw
	return {"camera": camera, "image": root.get_texture().get_image()}


func _drop_camera() -> void:
	if _temporary_camera != null and is_instance_valid(_temporary_camera):
		_temporary_camera.current = false
		_temporary_camera.queue_free()
	_temporary_camera = null
	var rig_camera: Camera3D = _player.camera_rig.camera if _player.camera_rig != null else null
	if rig_camera != null:
		rig_camera.current = true


func _grab(shot_name: String) -> Image:
	await RenderingServer.frame_post_draw
	var image := root.get_texture().get_image()
	image.save_png("%s/%s.png" % [SHOT_DIR, shot_name])
	var total := 0.0
	var count := 0
	for y in range(0, image.get_height(), 16):
		for x in range(0, image.get_width(), 16):
			total += image.get_pixel(x, y).get_luminance()
			count += 1
	var mean := total / float(maxi(count, 1))
	_note("%s: mean luminance %.3f" % [shot_name, mean])
	if mean < 0.04:
		_failures.append("%s is black (mean luminance %.3f): something covers the view." % [shot_name, mean])
	return image


## The share of a character's screen box its model draws (the frame rendered once more
## without it; the pixels that change are the model), and their mean luminance.
func _measure_drawn(subject: Node3D, camera: Camera3D, frame: Image, box: Rect2i, shot_name: String) -> void:
	var area := box.intersection(Rect2i(Vector2i.ZERO, frame.get_size()))
	if area.size.x < 8 or area.size.y < 8:
		_failures.append("%s is not in frame for %s." % [subject.name, shot_name])
		return
	camera.current = true
	subject.visible = false
	await _frames(3)
	await RenderingServer.frame_post_draw
	var without := root.get_texture().get_image()
	subject.visible = true
	await _frames(1)
	var changed := 0
	var total := 0
	var lum_sum := 0.0
	for y in range(area.position.y, area.end.y, 3):
		for x in range(area.position.x, area.end.x, 3):
			total += 1
			var a := frame.get_pixel(x, y)
			var b := without.get_pixel(x, y)
			if absf(a.r - b.r) + absf(a.g - b.g) + absf(a.b - b.b) > 0.12:
				changed += 1
				lum_sum += a.get_luminance()
	var share := float(changed) / float(maxi(total, 1))
	_note("%s: model draws %.0f%% of its box, mean luminance %.3f" % [shot_name, share * 100.0, lum_sum / float(maxi(changed, 1))])
	# The skinned AABB keeps the bind pose's arm span (the protagonist's is 0.98 m wide),
	# so a correctly drawn figure fills only a tenth of it; this catches a model that is
	# missing or transparent, not a thin one.
	if share < 0.05:
		_failures.append("%s draws only %.0f%% of its screen box in %s." % [subject.name, share * 100.0, shot_name])


func _screen_box(camera: Camera3D, box: AABB) -> Rect2i:
	var low := Vector2(INF, INF)
	var high := Vector2(-INF, -INF)
	for index in 8:
		var corner := box.get_endpoint(index)
		if camera.is_position_behind(corner):
			continue
		var screen := camera.unproject_position(corner)
		low = low.min(screen)
		high = high.max(screen)
	if low.x == INF:
		return Rect2i()
	return Rect2i(Vector2i(low.floor()), Vector2i((high - low).ceil()))


func _subtree_aabb(node: Node) -> AABB:
	var result := AABB()
	var first := true
	for child in node.find_children("*", "MeshInstance3D", true, false):
		var mesh_instance := child as MeshInstance3D
		if mesh_instance.mesh == null or not mesh_instance.is_visible_in_tree():
			continue
		var box := mesh_instance.global_transform * mesh_instance.get_aabb()
		result = box if first else result.merge(box)
		first = false
	return result


## `rect` of `image`, widened to the panel's aspect around its centre, scaled to `size`.
func _fit(image: Image, rect: Rect2i, size: Vector2i) -> Image:
	var aspect := float(size.x) / float(size.y)
	var centre := rect.get_center()
	var height := float(rect.size.y)
	var width := float(rect.size.x)
	if width / maxf(height, 1.0) < aspect:
		width = height * aspect
	else:
		height = width / aspect
	var wanted := Rect2i(
		Vector2i(int(centre.x - width * 0.5), int(centre.y - height * 0.5)),
		Vector2i(maxi(int(width), 4), maxi(int(height), 4))
	)
	var canvas := Image.create(wanted.size.x, wanted.size.y, false, Image.FORMAT_RGB8)
	canvas.fill(BACKGROUND)
	var source := image.duplicate() as Image
	source.convert(Image.FORMAT_RGB8)
	var inside := wanted.intersection(Rect2i(Vector2i.ZERO, source.get_size()))
	if inside.size.x > 0 and inside.size.y > 0:
		canvas.blit_rect(source, inside, inside.position - wanted.position)
	canvas.resize(size.x, size.y, Image.INTERPOLATE_LANCZOS)
	return canvas


func _sheet(sheet_name: String, panels: Array, columns: int) -> void:
	if panels.is_empty():
		return
	var cell: Vector2i = (panels[0] as Image).get_size()
	var gap := 4
	var rows := int(ceil(float(panels.size()) / float(columns)))
	# blit_rect needs both sides in the same format: the fitted panels are RGB8,
	# a close-up's native frame is whatever the viewport returns (RGBA8), and a
	# format mismatch silently leaves the fill colour behind.
	var sheet := Image.create(
		columns * cell.x + (columns - 1) * gap, rows * cell.y + (rows - 1) * gap,
		false, (panels[0] as Image).get_format()
	)
	sheet.fill(Color(0.04, 0.04, 0.04))
	for index in panels.size():
		var panel: Image = panels[index]
		var at := Vector2i((index % columns) * (cell.x + gap), (index / columns) * (cell.y + gap))
		sheet.blit_rect(panel, Rect2i(Vector2i.ZERO, panel.get_size()), at)
	sheet.save_png("%s/%s.png" % [SHOT_DIR, sheet_name])
	_sheets.append({"name": sheet_name, "image": sheet})
	_note("sheet %s: %d panels, %dx%d" % [sheet_name, panels.size(), sheet.get_width(), sheet.get_height()])


## Every sheet as a JPEG small enough that the job's sheets together fit its budget.
## A close-up group's sheet IS the native frame: it may spend the whole job's budget
## and is only re-encoded (never resized), so the published pixels stay 1920x1080.
func _print_sheets() -> void:
	if _sheets.is_empty():
		return
	var native := _group.begins_with("closeup_") or _group.begins_with("motion_spec_") or _group.begins_with("compare_")
	var share := GROUP_BUDGET if native else GROUP_BUDGET / _sheets.size()
	# The whole job budget is only spent on one sheet when there is one sheet; the
	# deformation strips are small, but a job that photographs several panels still
	# has to fit its annotation parts inside the budget.
	if _sheets.size() > 1:
		share = GROUP_BUDGET / _sheets.size()
	for entry: Dictionary in _sheets:
		var image := (entry["image"] as Image).duplicate() as Image
		var encoded := ""
		for attempt in 9:
			var quality: float = [0.8, 0.72, 0.64, 0.56, 0.5, 0.5, 0.45, 0.45, 0.4][attempt]
			if native:
				quality = [0.8, 0.72, 0.64, 0.56, 0.5, 0.45, 0.4, 0.35, 0.3][attempt]
			elif attempt >= 5:
				image.resize(int(image.get_width() * 0.85), int(image.get_height() * 0.85), Image.INTERPOLATE_LANCZOS)
			encoded = Marshalls.raw_to_base64(image.save_jpg_to_buffer(quality))
			if encoded.length() <= share:
				break
		print("ARTSHEET: %s.jpg %s" % [String(entry["name"]), encoded])
		_note("published %s: %d base64 characters at %dx%d" % [String(entry["name"]), encoded.length(), image.get_width(), image.get_height()])


# --- driving ------------------------------------------------------------------


func _quiet(timeout_seconds: float) -> void:
	var started := Time.get_ticks_msec()
	while Time.get_ticks_msec() - started < int(timeout_seconds * 1000.0):
		if not _dialogue.is_busy():
			return
		if _dialogue.has_pending_choices():
			_dialogue.select_choice(0)
		else:
			_dialogue.advance_presentation()
		await _frames(2)


func _frames(count: int) -> void:
	for index in count:
		await process_frame


func _wait(seconds: float) -> void:
	if seconds > 0.0:
		await create_timer(seconds).timeout
	await process_frame


# --- result -------------------------------------------------------------------


func _note(message: String) -> void:
	var line := "[%s] %s" % [Time.get_time_string_from_system(), message]
	_log.append(line)
	print("ARTNOTE: %s" % line)


func _finish() -> void:
	_print_sheets()
	for failure: String in _failures:
		_note("FAILURE: %s" % failure)
	_note("RESULT: %s" % ("FAILURE" if not _failures.is_empty() else "SUCCESS"))
	var file := FileAccess.open("%s/CHARACTER_INTEGRATION_%s.log" % [SHOT_DIR, _group], FileAccess.WRITE)
	if file != null:
		file.store_string("\n".join(_log) + "\n")
		file.close()
	quit(1 if not _failures.is_empty() else 0)
