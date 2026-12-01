extends SceneTree
## The four imported models, **in the game** rather than in a preview scene.
##
##   godot --headless --path . --script res://tests/imported_placement_test.gd
##
## `imported_assets_test.gd` measures the assets themselves: size, origin, facing, and
## the collision of the wrapper. That is necessary and not sufficient — a model in
## `assets/` that no location instantiates has no screen time, and a model dropped into
## a hand-built blockout brings its own ways to be wrong:
##
##  1. **The stand-in stays.** A graybox desk or a capsule left in the tree renders
##     inside or through the model, and nothing that measures the model notices.
##  2. **Two colliders, one desk.** The old body plus the model's wrapper collides twice,
##     which the navigation bake reads as a thicker obstacle and the interaction line of
##     sight reads as a wall that is drawn nowhere.
##  3. **Floating or sunk.** A model whose origin is not on its base, dropped at a y that
##     looked right for the previous asset, hovers over the floor or buries its feet.
##     The characters and the desk dressing are both in this category.
##  4. **Facing without a rule.** The protagonist and Q look down +Z, N and the pipeline
##     look down −Z, and the player's turn and the NPC's turn each apply an angle. Get one of
##     them wrong and a character walks backwards while every size still matches.
##
## So this test loads the real scenes — `classroom.tscn`, `player.tscn`,
## `companion.tscn`, `npc_actor.tscn` — and checks what the player sees and bumps into.
## It does not photograph anything (that is `capture_playthrough.gd`) and it is not a
## scale rework: every desk still fits its bay and has a matching seat beside it.
##
## Where a number could be read off the thing being tested, it is read rather than
## copied: the desk's top is measured on the instantiated desk, and the character's feet
## are measured on the instantiated character.

const Harness = preload("res://tests/test_harness.gd")
const DeskContract = preload("res://tests/classroom_desk_contract.gd")

const CLASSROOM := "res://scenes/locations/classroom/classroom.tscn"
const PLAYER := "res://scenes/actors/player/player.tscn"
const COMPANION := "res://scenes/actors/npc/companion.tscn"
const CLASSROOM_DESK := "res://scenes/environment/props/classroom_desk.tscn"
const SCHOOL_DESK := "res://scenes/environment/props/school_desk.tscn"
const TEACHER_DESK := "res://scenes/environment/props/teacher_desk.tscn"
const STATIONERY := "res://scenes/environment/props/stationery_supplies.tscn"
const PROTAGONIST := "res://scenes/environment/characters/protagonist.tscn"
const Q_CHARACTER := "res://scenes/environment/characters/q.tscn"
const N_CHARACTER := "res://scenes/environment/characters/teacher_n.tscn"
const NPC_ACTOR := "res://scenes/actors/npc/npc_actor.tscn"

## The player's own desk, and therefore the one desk that carries the stationery.
const OWN_DESK := "DeskB2"
## How far off its surface a prop may sit before it is floating or sunk.
const CONTACT_TOLERANCE := 0.02
## How far past the desk's footprint the dressing may hang before it is on air.
const FOOTPRINT_SLACK := 0.01
## Measured in `imported_assets_test.gd`; repeated so a placement cannot hide a
## re-export that changed the size.
const DESK_SIZE := Vector3(0.7118, 0.8826, 0.5460)
const SIZE_TOLERANCE := 0.02
## The desk's collision box covers the whole desk, so it is centred at half its height.
const DESK_BODY_CENTER_Y := 0.4413
const BODY_CENTER_TOLERANCE := 0.01
## The chair's seat plane, and the gap between the seat's front edge and the desk's back.
const SEAT_HEIGHT := 0.45
const SEAT_HEIGHT_TOLERANCE := 0.02
const SEAT_GAP_MIN := 0.03
const SEAT_GAP_MAX := 0.25
## The protagonist's authored height (`Protagonist_Character.glb`) and the distance between
## its origin and its sole: none, its feet stand on the origin. (The former protagonist,
## `protagonist.glb`, stood 1.7 cm above its origin; it is a seated student now.) The height
## is the owner-restored spiked silhouette (see tests/head_v2_test.py), not the V4 1.708 m cut.
const PROTAGONIST_HEIGHT := 1.7669
const PROTAGONIST_SOLE_OFFSET := 0.0
## Where the wake beat expects the visual pivot to rest (it writes this value).
const VISUAL_PIVOT_Y := 0.9
## The half turn `face_towards()` applies for a −Z model.
const NPC_TURN := PI
## The half turn the +Z characters need on their own visual node.
const VISUAL_CORRECTION := PI
## Approved new-Q, sole to crown at unit scale, as independently measured from its
## supplied POSITION arrays. Keep the original tolerance and test BOTH placements;
## 1.6466 m described the retired Q mesh, not a placement contract to shrink this one to.
const Q_HEIGHT := 1.78449
## 1.654 m, substitute teacher N as exported (`teacher-n.glb`, sole to crown). N is the one
## character exported the way `docs/ASSET_PIPELINE.md` §1 asks — looking down −Z — so its
## visual needs no correction at all.
const N_HEIGHT := 1.654

var _failures: Array[String] = []


func _initialize() -> void:
	Harness.arm_watchdog(self, 240.0, "imported_placement_test.gd")
	call_deferred("_run")


func _run() -> void:
	Harness.ensure_state_autoloads(self)

	var holder := Node3D.new()
	holder.name = "ImportedPlacementHolder"
	root.add_child(holder)
	await process_frame

	Harness.stage = "classroom desks and dressing"
	await _check_classroom(holder)

	Harness.stage = "player"
	await _check_player(holder)

	Harness.stage = "q"
	await _check_q(holder)

	root.remove_child(holder)
	holder.free()

	Harness.finish(
		self, _failures,
		"24 imported desks and chairs in 12 pairs, with one collider per desk and a narrow seam per pair; "
		+ "stationery sits on the player's own desk, the player and Q both wear their "
		+ "authored models with their feet on the floor, the grayboxes are retired, and "
		+ "N keeps his."
	)


# --- the classroom ----------------------------------------------------------


func _check_classroom(holder: Node3D) -> void:
	var packed := load(CLASSROOM) as PackedScene
	if packed == null:
		_failures.append("The classroom scene could not be loaded.")
		return
	var location := packed.instantiate() as Node3D
	if location == null:
		_failures.append("The classroom scene is not a 3D scene.")
		return
	holder.add_child(location)
	await process_frame
	await process_frame

	_check_student_desks(location)
	_check_desk_pairs(location)
	_check_teacher_desk(location)
	_check_stationery(location)

	holder.remove_child(location)
	location.free()


func _check_student_desks(location: Node3D) -> void:
	var furniture := location.get_node_or_null(^"Furniture")
	if furniture == null:
		_failures.append("The classroom has no Furniture node.")
		return
	var expected_positions := DeskContract.positions()
	var student_desk_count := 0
	for child: Node in furniture.get_children():
		if child.scene_file_path == CLASSROOM_DESK or String(child.name).begins_with("Desk"):
			student_desk_count += 1
	if student_desk_count != 24:
		_failures.append(
			"The expanded classroom has %d student desks; exactly 24 are required." % student_desk_count
		)
	for desk_name: String in expected_positions:
		var desk := furniture.get_node_or_null(NodePath(desk_name)) as Node3D
		if desk == null:
			_failures.append("The classroom has no desk named '%s'." % desk_name)
			continue
		var expected: Vector3 = expected_positions[desk_name]
		if not desk.position.is_equal_approx(expected):
			_failures.append(
				"'%s' stands at %s; its authored position is %s."
				% [desk_name, str(desk.position), str(expected)]
			)
		if desk.scene_file_path != CLASSROOM_DESK:
			_failures.append(
				"'%s' instances '%s' rather than the classroom desk wrapper."
				% [desk_name, desk.scene_file_path]
			)
			continue
		var model := desk.get_node_or_null(^"Desk") as Node3D
		_check_desk_body(desk_name, desk, model)
		_check_chair(desk_name, desk, model)


## A measured seam: not touching, but not an aisle. Both desk tops are in the same row.
func _check_desk_pairs(location: Node3D) -> void:
	var seam_min := INF
	var seam_max := 0.0
	var pairs := 0
	for anchor: String in DeskContract.ANCHORS:
		var mate := DeskContract.mate_of(anchor)
		var first := location.get_node_or_null(NodePath("Furniture/%s/Desk" % anchor)) as Node3D
		var second := location.get_node_or_null(NodePath("Furniture/%s/Desk" % mate)) as Node3D
		if first == null or second == null:
			continue  # _check_student_desks reports the missing model.
		var a := _subtree_aabb(first)
		var b := _subtree_aabb(second)
		var seam := maxf(a.position.x, b.position.x) - minf(a.end.x, b.end.x)
		if seam < 0.015 or seam > 0.06 or not is_equal_approx(a.position.z, b.position.z) \
				or not is_equal_approx(a.end.z, b.end.z) or not is_equal_approx(a.end.y, b.end.y) \
				or not first.global_basis.is_equal_approx(second.global_basis):
			_failures.append(
				"%s and %s need parallel, level desktops with a small seam (%.3f m)." % [anchor, mate, seam]
			)
		pairs += 1
		seam_min = minf(seam_min, seam)
		seam_max = maxf(seam_max, seam)
	print("::notice title=classroom desk pairs::count=%d desktop_seam_range=%.3f–%.3f m" % [pairs, seam_min, seam_max])


## The desk the classroom draws is the imported model, and the only solid part of the
## desk is that model's own wrapper: one body, one box, the size of the desk.
func _check_desk_body(desk_name: String, desk: Node3D, model: Node3D) -> void:
	if model == null:
		_failures.append(
			"'%s' has no 'Desk' child, so the old graybox body is still what is drawn."
			% desk_name
		)
		return
	if model.scene_file_path != SCHOOL_DESK:
		_failures.append(
			"'%s/Desk' instances '%s', not the school desk wrapper '%s'."
			% [desk_name, model.scene_file_path, SCHOOL_DESK]
		)
		return
	if not model.scale.is_equal_approx(Vector3.ONE):
		_failures.append(
			"'%s/Desk' is scaled to %s; the desk is used at its authored size."
			% [desk_name, str(model.scale)]
		)

	# The chair standing at the desk is not part of the desk. `_check_chair` checks
	# the two chairs that can slide.
	var bodies: Array[Node] = []
	var shapes: Array[Node] = []
	for node in _descendants(desk):
		if _under_chair(desk, node):
			continue
		if node is CollisionObject3D:
			bodies.append(node)
		if node is CollisionShape3D:
			shapes.append(node)

	if bodies.size() != 1:
		_failures.append(
			"'%s' has %d collision bodies; the model's wrapper is the only one a desk may "
			% [desk_name, bodies.size()]
			+ "have (a second one is the old graybox, colliding inside the model)."
		)
	if shapes.size() != 1:
		_failures.append(
			"'%s' has %d collision shapes; one box per desk, or the navigation bake carves "
			% [desk_name, shapes.size()]
			+ "two obstacles out of one desk."
		)
		return
	if bodies.size() != 1:
		return

	var body := bodies[0] as StaticBody3D
	if body == null or body != model:
		_failures.append(
			"'%s' is made solid by '%s', not by the school desk wrapper."
			% [desk_name, bodies[0].name]
		)
		return
	if not (body.collision_layer & 1):
		_failures.append(
			"'%s' is not on the world layer, so it neither blocks nor bakes." % desk_name
		)

	var shape_node := shapes[0] as CollisionShape3D
	if shape_node.disabled:
		_failures.append("'%s' has a disabled desk collider." % desk_name)
	var box := shape_node.shape as BoxShape3D
	if box == null:
		_failures.append("'%s' does not collide with a box; the desk is a box." % desk_name)
		return
	if not _sizes_within(box.size, DESK_SIZE):
		_failures.append(
			"'%s' collides %.3f x %.3f x %.3f m, the desk is %.3f x %.3f x %.3f."
			% [
				desk_name, box.size.x, box.size.y, box.size.z,
				DESK_SIZE.x, DESK_SIZE.y, DESK_SIZE.z,
			]
		)
	if absf(shape_node.position.y - DESK_BODY_CENTER_Y) > BODY_CENTER_TOLERANCE:
		_failures.append(
			"'%s' centres its collider at y = %.3f; a box on the floor is centred at %.3f."
			% [desk_name, shape_node.position.y, DESK_BODY_CENTER_Y]
		)

	# The visual the collider is supposed to cover: on the floor, at the authored height.
	var extent := _subtree_aabb(model)
	if absf(extent.position.y) > CONTACT_TOLERANCE:
		_failures.append(
			"'%s/Desk' has its base at y = %.3f m; the desk has to stand on the floor."
			% [desk_name, extent.position.y]
		)
	if absf(extent.end.y - DESK_SIZE.y) > CONTACT_TOLERANCE:
		_failures.append(
			"'%s/Desk' is %.3f m tall, the model is %.3f m."
			% [desk_name, extent.end.y, DESK_SIZE.y]
		)


## True for a node under the desk's `Chair` child, which the desk's own one-box rule skips.
func _under_chair(desk: Node, node: Node) -> bool:
	var chair := desk.get_node_or_null(^"Chair")
	if chair == null:
		return false
	var walk: Node = node
	while walk != null and walk != desk:
		if walk == chair:
			return true
		walk = walk.get_parent()
	return false


## The detailed chair keeps the original seat and collision boundary.
##
## Only the desk mates' chairs get colliders, authored by the room and not the
## shared prop. The other 22 chairs remain decorative.
func _check_chair(desk_name: String, desk: Node3D, model: Node3D) -> void:
	var chair := desk.get_node_or_null(^"Chair") as Node3D
	if chair == null:
		_failures.append("'%s' lost its Chair subtree." % desk_name)
		return
	# The sliding pair uses layer 3: solid to the body at the pushed stops, but
	# invisible to the navigation bake and interaction rays.
	for node in _descendants(chair):
		if not (node is CollisionObject3D or node is CollisionShape3D):
			continue
		var holder := node as CollisionObject3D
		if holder == null:
			holder = node.get_parent() as CollisionObject3D
		# Its layer reads 0, not 3: the chair opens its collision in `_ready` because the
		# opening has the protagonist asleep inside it. The authored layer is checked in
		# `pushable_chair_test.py`, which reads the scene file rather than a built tree.
		var is_sliding_chair := desk_name in ["DeskB2", "DeskQ"] and (
			String(node.name) == "Solid" or String(node.name) == "CollisionShape3D"
		)
		if is_sliding_chair and holder != null and holder.collision_layer == 0:
			continue
		_failures.append(
			"'%s/Chair/%s' collides at home. Only the sliding pair may have a body at the pushed stop."
			% [desk_name, node.name]
		)
		break
	if not chair.position.is_equal_approx(Vector3(0.0, 0.0, 0.58)) \
			or not chair.basis.is_equal_approx(Basis.IDENTITY):
		_failures.append("'%s' chair is not centred and aligned behind its desk." % desk_name)
	var seat := chair.get_node_or_null(^"Seat") as MeshInstance3D
	if seat == null:
		_failures.append("'%s/Chair' has no Seat." % desk_name)
		return
	var seat_height := seat.global_position.y - desk.global_position.y
	if absf(seat_height - SEAT_HEIGHT) > SEAT_HEIGHT_TOLERANCE:
		_failures.append(
			"'%s' seat pivot is at %.3f m, expected %.3f m."
			% [desk_name, seat_height, SEAT_HEIGHT]
		)
	_check_chair_visuals(desk_name, chair, seat)
	if model == null:
		return
	# The seat has to sit at the desk's back edge: not under the middle of it, and not a
	# stride away. The imported desk is 0.55 m deep where the old one was 0.8 m.
	var seat_box := _subtree_aabb(seat)
	var desk_box := _subtree_aabb(model)
	var gap := seat_box.position.z - desk_box.end.z
	if gap < SEAT_GAP_MIN or gap > SEAT_GAP_MAX:
		_failures.append(
			"'%s' leaves %.3f m between the desk's back edge and the seat's front edge; "
			% [desk_name, gap]
			+ "expected %.2f-%.2f m for a chair someone sits on."
			% [SEAT_GAP_MIN, SEAT_GAP_MAX]
		)


func _check_chair_visuals(desk_name: String, chair: Node3D, seat: MeshInstance3D) -> void:
	if seat.mesh == null:
		_failures.append("'%s' has an empty seat mesh." % desk_name)
		return
	var pan := seat.get_aabb()
	if not is_equal_approx(pan.size.x, 0.46) or not is_equal_approx(pan.size.z, 0.42) \
		or not is_equal_approx(seat.position.y + pan.end.y, 0.475):
		_failures.append("'%s' chair changed the sit/stand contact envelope." % desk_name)
	for path: NodePath in [^"Seat", ^"Back", ^"Frame"]:
		var part := chair.get_node_or_null(path) as MeshInstance3D
		var mesh := part.mesh as ArrayMesh if part != null else null
		var paint := part.material_override as StandardMaterial3D if part != null else null
		if mesh == null or mesh.get_surface_count() != 1 or paint == null \
			or not paint.vertex_color_use_as_albedo or paint.next_pass != null \
			or paint.transparency != BaseMaterial3D.TRANSPARENCY_DISABLED:
			_failures.append("'%s/%s' must have one opaque vertex-coloured surface." % [desk_name, path])
			continue
		var arrays := mesh.surface_get_arrays(0)
		if not arrays[Mesh.ARRAY_COLOR] is PackedColorArray:
			_failures.append("'%s/%s' lost its painted vertex colours." % [desk_name, path])
			continue
		var colors: PackedColorArray = arrays[Mesh.ARRAY_COLOR]
		if colors.is_empty():
			_failures.append("'%s/%s' has no painted vertices." % [desk_name, path])
		for color: Color in colors:
			var chroma := maxf(color.r, maxf(color.g, color.b)) - minf(color.r, minf(color.g, color.b))
			if chroma > 0.14 or not is_equal_approx(color.a, 1.0):
				_failures.append("'%s/%s' colours exceed the quiet, opaque chair palette." % [desk_name, path])
				break
		if path == ^"Frame":
			var vertices: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
			_check_chair_feet(desk_name, part, vertices)


func _check_chair_feet(desk_name: String, frame: MeshInstance3D, vertices: PackedVector3Array) -> void:
	var feet := {}
	for vertex: Vector3 in vertices:
		var point := frame.transform * vertex
		if absf(point.y) <= 0.001 and absf(point.x) >= 0.17 and absf(point.z) >= 0.14:
			feet[Vector2(signf(point.x), signf(point.z))] = true
	if feet.size() != 4 or absf((frame.transform * frame.get_aabb()).position.y) > 0.001:
		_failures.append("'%s' chair must stand on all four feet, without sinking." % desk_name)


## The low teacher's desk was taken out of the classroom (its set square lies on the
## lectern now). Its wrapper stays in the project, but no instance of it may come back as a
## second front desk beside the lectern.
func _check_teacher_desk(location: Node3D) -> void:
	for node in _descendants(location):
		if node is Node3D and node.scene_file_path == TEACHER_DESK:
			_failures.append(
				"The classroom instances the low teacher's desk again at '%s'; the lectern is the "
				% String(location.get_path_to(node))
				+ "only teacher's furniture."
			)
	var lectern := location.get_node_or_null(^"Stage/Lectern") as Node3D
	if lectern == null:
		_failures.append("The classroom lost the lectern that replaced the teacher's desk.")


func _check_stationery(location: Node3D) -> void:
	var found: Array[Node] = []
	for node in _descendants(location):
		if node is Node3D and node.scene_file_path == STATIONERY:
			found.append(node)
	if found.size() != 1:
		_failures.append(
			"The classroom holds %d stationery set(s); the player's desk is dressed once."
			% found.size()
		)
		if found.is_empty():
			return

	var set_node := found[0] as Node3D
	var parent := set_node.get_parent()
	var parent_path := String(parent.get_path()) if parent != null else "<none>"
	if not parent_path.ends_with("Furniture/%s" % OWN_DESK):
		_failures.append(
			"The stationery hangs under '%s', not under the player's own desk (%s)."
			% [parent_path, OWN_DESK]
		)

	# No collision of its own: dressing sits on furniture that already collides, and a
	# 0.16 m prop with a collider would carve a hole in the baked navigation mesh.
	for node in _descendants(set_node):
		if node is CollisionObject3D or node is CollisionShape3D:
			_failures.append(
				"The stationery set carries collision (%s); desk dressing must not."
				% node.name
			)
			break

	var desk := location.get_node_or_null(^"Furniture/DeskB2") as Node3D
	var desk_model: Node3D = null
	if desk != null:
		desk_model = desk.get_node_or_null(^"Desk") as Node3D
	if desk_model == null:
		_failures.append("The player's own desk has no model, so the dressing has no top.")
		return

	var set_box := _subtree_aabb(set_node)
	var desk_box := _subtree_aabb(desk_model)
	var top := desk_box.end.y
	if absf(set_box.position.y - top) > CONTACT_TOLERANCE:
		_failures.append(
			"The stationery's base is at y = %.3f m, the desk's top at %.3f m: %.1f cm off "
			% [set_box.position.y, top, (set_box.position.y - top) * 100.0]
			+ "the surface."
		)
	if set_box.position.x < desk_box.position.x - FOOTPRINT_SLACK:
		_failures.append("The stationery hangs off the left edge of the desk.")
	if set_box.end.x > desk_box.end.x + FOOTPRINT_SLACK:
		_failures.append("The stationery hangs off the right edge of the desk.")
	if set_box.position.z < desk_box.position.z - FOOTPRINT_SLACK:
		_failures.append("The stationery hangs off the far edge of the desk.")
	if set_box.end.z > desk_box.end.z + FOOTPRINT_SLACK:
		_failures.append(
			"The stationery hangs off the near edge of the desk, where the player sits."
		)
	if absf(set_box.size.y - 0.1643) > SIZE_TOLERANCE:
		_failures.append(
			"The stationery is %.3f m tall; the imported set is 0.164 m and is not scaled."
			% set_box.size.y
		)


# --- the player -------------------------------------------------------------


func _check_player(holder: Node3D) -> void:
	var packed := load(PLAYER) as PackedScene
	if packed == null:
		_failures.append("The player scene could not be loaded.")
		return
	var player := packed.instantiate() as PlayerController
	if player == null:
		_failures.append("The player scene is not a PlayerController.")
		return
	holder.add_child(player)
	await process_frame
	await process_frame

	var visual := player.get_node_or_null(^"%Visual") as Node3D
	if visual == null:
		_failures.append(
			"%Visual is gone or is no longer a Node3D; the wake beat tilts this node."
		)
		holder.remove_child(player)
		player.free()
		return
	if visual is MeshInstance3D:
		_failures.append("%Visual is still the graybox capsule mesh.")
	if not visual.position.is_equal_approx(Vector3(0.0, VISUAL_PIVOT_Y, 0.0)):
		_failures.append(
			"%Visual rests at %s; the wake beat writes y = %.2f, so those have to agree."
			% [str(visual.position), VISUAL_PIVOT_Y]
		)
	if not visual.scale.is_equal_approx(Vector3.ONE):
		_failures.append("%Visual is scaled to %s; the model is used at its size." % str(visual.scale))
	# Two corrections cancel out and the mistake then looks like a distant bug: the model
	# is dropped in straight, and the only yaw is the controller's own `atan2`.
	if absf(angle_difference(visual.rotation.y, 0.0)) > 0.001:
		_failures.append(
			"%Visual is turned %.1f degrees; the protagonist looks down +Z already."
			% rad_to_deg(visual.rotation.y)
		)

	var model := visual.get_node_or_null(^"Model") as Node3D
	if model == null:
		_failures.append("The player's visual carries no 'Model'.")
		holder.remove_child(player)
		player.free()
		return
	if model.scene_file_path != PROTAGONIST:
		_failures.append(
			"The player's visual instances '%s', not the authored protagonist."
			% model.scene_file_path
		)
	# pivot + model offset + the authored sole offset = the floor.
	var expected_model_y := -(VISUAL_PIVOT_Y + PROTAGONIST_SOLE_OFFSET)
	if absf(model.position.y - expected_model_y) > 0.005:
		_failures.append(
			"The model hangs at y = %.4f under the pivot; %.4f puts its feet on the floor."
			% [model.position.y, expected_model_y]
		)

	var extent := _subtree_aabb(visual)
	if absf(extent.position.y - player.global_position.y) > CONTACT_TOLERANCE:
		_failures.append(
			"The protagonist's lowest point is at y = %.3f m while the player stands at "
			% extent.position.y
			+ "%.3f m: the feet hover or sink." % player.global_position.y
		)
	if absf(extent.size.y - PROTAGONIST_HEIGHT) > SIZE_TOLERANCE:
		_failures.append(
			"The protagonist measures %.3f m; the authored character is %.3f m."
			% [extent.size.y, PROTAGONIST_HEIGHT]
		)

	# The turn: the model faces where the body walks, with no extra half turn.
	player._facing_direction = Vector3(1.0, 0.0, 0.0)
	player.turn_speed = 30.0
	for _frame in 20:
		await physics_frame
	var pivot := player.get_node_or_null(^"%VisualPivot") as Node3D
	if pivot == null:
		_failures.append("%VisualPivot is gone; the model has nothing to turn.")
	else:
		var expected_angle := atan2(1.0, 0.0)
		if absf(angle_difference(pivot.rotation.y, expected_angle)) > 0.02:
			_failures.append(
				"The player faces +X but the pivot sits at %.1f degrees, not %.1f: the turn "
				% [rad_to_deg(pivot.rotation.y), rad_to_deg(expected_angle)]
				+ "is not atan2(facing.x, facing.z)."
			)
		var forward := pivot.global_basis * Vector3(0.0, 0.0, 1.0)
		forward.y = 0.0
		if forward.length() > 0.0001:
			if forward.normalized().dot(Vector3(1.0, 0.0, 0.0)) < 0.99:
				_failures.append(
					"The model's +Z points %s while the player walks +X: the character "
					% str(forward.normalized())
					+ "would walk backwards."
				)

	# The wake beat still owns the pivot, and the feet do not leave the floor with it.
	player.set_wake_pose(1.0)
	if absf(visual.position.y - (VISUAL_PIVOT_Y - 0.06)) > 0.001:
		_failures.append(
			"The wake slump leaves the pivot at y = %.3f; the beat writes %.2f."
			% [visual.position.y, VISUAL_PIVOT_Y - 0.06]
		)
	if absf(rad_to_deg(visual.rotation.x) - player.wake_tilt_degrees) > 0.01:
		_failures.append(
			"The wake slump tilts the visual %.1f degrees, the beat asks for %.1f."
			% [rad_to_deg(visual.rotation.x), player.wake_tilt_degrees]
		)
	var slumped := _subtree_aabb(visual)
	if slumped.position.y > CONTACT_TOLERANCE:
		_failures.append(
			"Slumped, the model's lowest point is %.3f m above the floor; the shoulders "
			% slumped.position.y
			+ "slump, the feet stay down."
		)
	player.set_wake_pose(0.0)

	holder.remove_child(player)
	player.free()


# --- Q ----------------------------------------------------------------------


func _check_q(holder: Node3D) -> void:
	var packed := load(CLASSROOM) as PackedScene
	if packed == null:
		_failures.append("The classroom scene could not be loaded for the Q checks.")
		return
	var location := packed.instantiate() as Node3D
	if location == null:
		return
	holder.add_child(location)
	await process_frame
	await process_frame
	var actors := location.get_node_or_null(^"Actors")
	var classroom_q: NpcActor = null
	var classroom_n: NpcActor = null
	if actors != null:
		classroom_q = actors.get_node_or_null(^"Q") as NpcActor
		classroom_n = actors.get_node_or_null(^"N") as NpcActor
	if classroom_q == null:
		_failures.append("The classroom's Q is gone.")
	else:
		_check_authored_actor("The classroom Q", classroom_q, Q_CHARACTER)
		_check_actor_turn("The classroom Q", classroom_q)
	if classroom_n == null:
		_failures.append("The classroom's N is gone.")
	else:
		_check_authored_actor(
			"The classroom N", classroom_n, N_CHARACTER, 0.0, N_HEIGHT, "N", Vector3.FORWARD
		)
		_check_actor_turn("The classroom N", classroom_n, Vector3.FORWARD)
		if classroom_n.visible:
			_failures.append(
				"The classroom N is visible when the scene loads; it is hidden until the "
				+ "opening brings it in through the door."
			)
	holder.remove_child(location)
	location.free()

	# With Q and N both modelled, no location shows the blockout any more; the fallback is
	# still the contract for the next person to arrive, so it is checked on a bare actor.
	var actor_packed := load(NPC_ACTOR) as PackedScene
	if actor_packed == null:
		_failures.append("The NPC actor scene could not be loaded.")
	else:
		var bare := actor_packed.instantiate() as NpcActor
		if bare == null:
			_failures.append("The NPC actor scene's root is not an NpcActor.")
		else:
			holder.add_child(bare)
			await process_frame
			_check_graybox_actor("A bare NpcActor", bare)
			holder.remove_child(bare)
			bare.free()

	# The companion is the second Q, and the one a model swap forgets: the director
	# spawns it, so nothing about the classroom proves it wears the same model.
	var stub_root := Node3D.new()
	stub_root.name = "CompanionHolder"
	holder.add_child(stub_root)
	var stub_player := Node3D.new()
	stub_player.name = "Player"
	stub_root.add_child(stub_player)
	var stub_host := LocationHost.new()
	stub_host.name = "LocationHost"
	stub_root.add_child(stub_host)
	var companion_packed := load(COMPANION) as PackedScene
	if companion_packed == null:
		_failures.append("The companion scene could not be loaded.")
	else:
		var companion := companion_packed.instantiate() as CharacterBody3D
		if companion == null:
			_failures.append("The companion scene is not a CharacterBody3D.")
		else:
			stub_root.add_child(companion)
			await process_frame
			await process_frame
			var actor := companion.get_node_or_null(^"Actor") as NpcActor
			if actor == null:
				_failures.append("The companion has no Actor.")
			else:
				_check_authored_actor("The companion's Q", actor, Q_CHARACTER)
				_check_actor_turn("The companion's Q", actor)
			# The model is a visual: the body's capsule is still the only thing the
			# companion collides with, and the Ask Along hotspot is its own Area3D, which
			# is not part of either.
			var body_shape := companion.get_node_or_null(^"CollisionShape3D") as CollisionShape3D
			if body_shape == null or not (body_shape.shape is CapsuleShape3D):
				_failures.append("The companion's body has no capsule any more.")
			else:
				var capsule := body_shape.shape as CapsuleShape3D
				if not is_equal_approx(capsule.height, 1.8) or not is_equal_approx(capsule.radius, 0.34):
					_failures.append("The new Q companion lost its 1.8 m capsule or widened its navigation footprint.")
				if absf(body_shape.position.y - capsule.height * 0.5) > CONTACT_TOLERANCE:
					_failures.append("The new Q companion's capsule no longer rests on the actor's floor.")
			if actor != null:
				for node in _descendants(actor):
					if node is CollisionObject3D or node is CollisionShape3D:
						_failures.append(
							"The companion's Q carries a collider (%s); the model is a "
							% node.name
							+ "visual and the body owns the capsule."
						)
						break
			stub_root.remove_child(companion)
			companion.free()
	holder.remove_child(stub_root)
	stub_root.free()


## An actor with an authored model: the model is there, turned to match the actor's −Z
## convention, standing on the actor's floor, with the graybox behind it not drawn.
##
## `correction` is the yaw the visual node must carry (a half turn for a +Z character, none
## for a −Z one), `height` the character's measured sole-to-crown height, and `model_faces`
## the way the model itself looks in its wrapper's space: +Z for Q, −Z for N. That last one is
## not taken on trust either: the feet are measured, and the toes have to point along it.
func _check_authored_actor(
	label: String, actor: NpcActor, expected_scene: String,
	correction: float = VISUAL_CORRECTION, height: float = Q_HEIGHT,
	nameplate_text: String = "Q", model_faces: Vector3 = Vector3.BACK
) -> void:
	if actor.visual_scene == null:
		_failures.append("%s has no visual_scene, so it is still drawn as the capsule." % label)
		return
	var visual := actor.get_visual()
	if visual == null:
		_failures.append("%s did not build its visual." % label)
		return
	if visual.scene_file_path != expected_scene:
		_failures.append(
			"%s draws '%s', not '%s'." % [label, visual.scene_file_path, expected_scene]
		)
	if String(visual.name) != "Visual":
		_failures.append(
			"%s's model is named '%s'; the tree and the tests call it 'Visual'."
			% [label, visual.name]
		)
	if absf(angle_difference(visual.rotation.y, correction)) > 0.001:
		_failures.append(
			"%s's model is turned %.1f degrees on its own axis; a %s character needs %.0f."
			% [
				label, rad_to_deg(visual.rotation.y), "+Z" if model_faces.z > 0.0 else "−Z",
				rad_to_deg(correction),
			]
		)
	_check_model_facing(label, visual, model_faces)
	if not visual.scale.is_equal_approx(Vector3.ONE):
		_failures.append("%s's model is scaled to %s." % [label, str(visual.scale)])

	# Feet on the floor: the actor's own origin is the floor for both the classroom Q
	# (placed at y = 0) and the companion (a body standing on it).
	var extent := _subtree_aabb(visual)
	if absf(extent.position.y - actor.global_position.y) > CONTACT_TOLERANCE:
		_failures.append(
			"%s's feet are at y = %.3f m while the actor stands at %.3f m."
			% [label, extent.position.y, actor.global_position.y]
		)
	if absf(extent.size.y - height) > SIZE_TOLERANCE:
		_failures.append(
			"%s's model measures %.3f m; the rigged authored character is %.3f m."
			% [label, extent.size.y, height]
		)

	var body := actor.get_node_or_null(^"Body") as MeshInstance3D
	var head := actor.get_node_or_null(^"Head") as MeshInstance3D
	if body == null or head == null:
		_failures.append("%s lost its Body or Head node instead of hiding it." % label)
	else:
		if body.visible or head.visible:
			_failures.append(
				"%s still draws the graybox capsule and head inside the model." % label
			)
	var nameplate := actor.get_node_or_null(^"Nameplate") as Label3D
	if nameplate == null or not nameplate.visible:
		_failures.append("%s has no nameplate any more." % label)
	elif String(nameplate.text) != nameplate_text:
		_failures.append(
			"%s's nameplate reads '%s', not '%s'." % [label, nameplate.text, nameplate_text]
		)
	# A model is not a body: nothing under the actor may collide.
	for node in _descendants(actor):
		if node is CollisionObject3D or node is CollisionShape3D:
			_failures.append(
				"%s carries a collider (%s); the model is a visual and the controller owns "
				% [label, node.name]
				+ "the capsule."
			)
			break


## The model's toes, measured on its skeleton, point the way the test says the model looks;
## and the wrapper binds its clips for that same direction. A model that faced one way while
## its clips assumed the other would walk with its knees bending forwards.
func _check_model_facing(label: String, visual: Node3D, model_faces: Vector3) -> void:
	var animator := visual as CharacterVisualAnimation
	if animator == null:
		_failures.append("%s's model has no CharacterVisualAnimation at its root." % label)
		return
	if animator.faces_negative_z != (model_faces.z < 0.0):
		_failures.append(
			"%s's wrapper binds its clips for a model facing %s, but the model faces %s."
			% [label, "−Z" if animator.faces_negative_z else "+Z", str(model_faces)]
		)
	var skeleton := animator.get_skeleton()
	var resolved: Dictionary = animator.get_bind_report().get("resolved", {})
	if skeleton == null or not resolved.has("foot.L"):
		_failures.append("%s has no skeleton with a left foot to measure its facing on." % label)
		return
	var foot := skeleton.find_bone(String(resolved["foot.L"]))
	var to_wrapper := animator.global_transform.affine_inverse() * skeleton.global_transform
	var toes := to_wrapper.basis * skeleton.get_bone_global_rest(foot).basis.y
	toes.y = 0.0
	if toes.length() < 0.0001 or toes.normalized().dot(model_faces) < 0.9:
		_failures.append(
			"%s's toes point %s in its wrapper; the test expects a model facing %s."
			% [label, str(toes.normalized()), str(model_faces)]
		)


## The actor's own turn is unchanged, and the model ends up looking at the target.
func _check_actor_turn(label: String, actor: NpcActor, model_faces: Vector3 = Vector3.BACK) -> void:
	var visual := actor.get_visual()
	if visual == null:
		return
	var saved := actor.global_transform
	actor.global_position = Vector3.ZERO
	actor.rotation = Vector3.ZERO
	var target := Vector3(1.0, 0.0, 0.0)
	actor.face_towards(target)
	var expected := atan2(target.x, target.z) + NPC_TURN
	if absf(angle_difference(actor.rotation.y, expected)) > 0.001:
		_failures.append(
			"%s turns %.1f degrees to face +X; face_towards() has always applied the half "
			% [label, rad_to_deg(actor.rotation.y)]
			+ "turn for a −Z model, and this round does not change that."
		)
	var model_forward := (actor.global_basis * visual.transform.basis) * model_faces
	model_forward.y = 0.0
	if model_forward.length() > 0.0001:
		if model_forward.normalized().dot(target.normalized()) < 0.99:
			_failures.append(
				"%s's model looks %s while the actor was told to face %s: the character "
				% [label, str(model_forward.normalized()), str(target)]
				+ "walks backwards."
			)
	actor.global_transform = saved


## An actor with no `visual_scene` keeps the blockout it always had.
func _check_graybox_actor(label: String, actor: NpcActor) -> void:
	if actor.visual_scene != null:
		_failures.append("%s has a visual_scene it was not given." % label)
	if actor.get_visual() != null:
		_failures.append("%s built a visual it was not given." % label)
	var body := actor.get_node_or_null(^"Body") as MeshInstance3D
	var head := actor.get_node_or_null(^"Head") as MeshInstance3D
	if body == null or head == null:
		_failures.append("%s has no Body or Head." % label)
		return
	if not body.visible or not head.visible:
		_failures.append("%s's graybox is hidden although it has no model to draw." % label)

# --- helpers ----------------------------------------------------------------


func _descendants(node: Node) -> Array[Node]:
	var result: Array[Node] = []
	for child in node.get_children():
		result.append(child)
		result.append_array(_descendants(child))
	return result


## The world-space box around everything a node draws, **including the node itself**.
## The chair's `Seat` is a mesh with no children, so a version that only walked the
## children measured an empty box and reported a 1.2 m gap that was not there.
func _subtree_aabb(node: Node) -> AABB:
	var result := AABB()
	var first := true
	var pending: Array[Node] = [node]
	while not pending.is_empty():
		var current: Node = pending.pop_back()
		for child in current.get_children():
			pending.append(child)
		var instance := current as MeshInstance3D
		if instance == null or instance.mesh == null:
			continue
		var box := instance.global_transform * instance.get_aabb()
		result = box if first else result.merge(box)
		first = false
	return result


func _sizes_within(a: Vector3, b: Vector3) -> bool:
	return (
		absf(a.x - b.x) <= SIZE_TOLERANCE
		and absf(a.y - b.y) <= SIZE_TOLERANCE
		and absf(a.z - b.z) <= SIZE_TOLERANCE
	)
