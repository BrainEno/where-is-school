extends SceneTree
## The ladder's arm and boot contacts (`CharacterLimbContact.hold_at`) must keep
## solving when the authored bend direction degenerates, because the descent's
## grasp targets sweep through frames where the reach runs nearly along the
## elbow pole. The old guard normalized the pole projection *before* testing it,
## so a near-parallel pole bent the elbow on a numerically random plane, and an
## exactly parallel one silently skipped the whole contact, snapping the wrist
## back to its FK pose for a frame.
##
## This file builds synthetic three-bone chains and pins the contract:
##
##   1. a healthy, well-away-from-parallel pole still lands the wrist on the
##      mark exactly (the happy path must not change);
##   2. a pole parallel to the reach, with the limb itself off-axis, still
##      lands the wrist on the mark, bending on the limb's own plane;
##   3. the elbow then sits where the documented fallback plane says it must,
##      so the plane choice is deterministic, not engine noise;
##   4. a pole parallel to the reach *and* to the limb (nothing defines a
##      plane) leaves the limb untouched and sets no NaNs;
##   5. mirrored rigs with mirrored poles solve to mirrored elbows, which pins
##      the pole's handedness (the class of bug that flips one elbow only);
##   6. after a healthy solve, a frame whose pole *and* limb both run along the
##      reach still solves on the plane the previous frame bent on (the old
##      code skipped the contact), so the elbow cannot jump or flicker.
##
##   godot --headless --path . --script res://tests/ladder_contact_test.gd

const Harness = preload("res://tests/test_harness.gd")
const Limb = preload("res://scripts/actors/character_limb_contact.gd")

## Two equal segments; every case below uses the same chain lengths.
const SEGMENT := 0.25
## A solved wrist sits this close to the mark, and an analytic elbow this close
## to the measured one.
const SOLVE_TOLERANCE := 0.002
## Raw pole-projection squared below which hold_at switches to its fallback
## plane (hold_at's own threshold). The cases below use poles parallel to the
## reach, whose projection is exactly zero, so they exercise the fallback for
## any threshold value.
const DEGENERATE := 0.0001

var _failures: Array[String] = []


func _initialize() -> void:
	Harness.arm_watchdog(self, 60.0, "ladder_contact_test.gd")
	call_deferred("_run")


func _run() -> void:
	Harness.stage = "healthy pole"
	_check_healthy_pole()
	Harness.stage = "parallel pole, off-axis limb"
	_check_parallel_pole_off_axis_limb()
	Harness.stage = "degenerate everywhere"
	_check_degenerate_everywhere()
	Harness.stage = "mirror symmetry"
	_check_mirror_symmetry()
	Harness.stage = "hint continuity"
	_check_hint_continuity()
	Harness.finish(self, _failures, "hold_at solves through the degenerate pole band")


func _chain(directions: Array) -> Skeleton3D:
	## A three-bone chain: the shoulder (Bone0) rests at the skeleton origin,
	## the elbow (Bone1) rests one SEGMENT along `directions[0]` from it, and
	## the wrist (Bone2) one SEGMENT along `directions[1]` from the elbow —
	## `set_bone_rest` takes parent-relative transforms, so the rest origins
	## are the offsets, not absolute positions. Bases are identity, so
	## `first`/`second` measure SEGMENT and the reach starts at the shoulder.
	var rig := Node3D.new()
	root.add_child(rig)
	var skeleton := Skeleton3D.new()
	skeleton.name = &"Skeleton3D"
	rig.add_child(skeleton)
	var offsets: Array[Vector3] = [Vector3.ZERO, directions[0] * SEGMENT,
			directions[1] * SEGMENT]
	for index in 3:
		skeleton.add_bone("Bone%d" % index)
		if index > 0:
			skeleton.set_bone_parent(index, index - 1)
		skeleton.set_bone_rest(index, Transform3D(Basis(), offsets[index]))
	skeleton.reset_bone_poses()
	return skeleton


func _contact(skeleton: Skeleton3D) -> Limb:
	return Limb.new(skeleton, Vector3i(0, 1, 2))


func _fail(message: String) -> void:
	_failures.append(message)


func _check_healthy_pole() -> void:
	# Chain along +X, reach up-forward, pole perpendicular to the reach: the
	# plain law-of-cosines case. hold_at must land the wrist on the mark and
	# put the elbow where the plane maths says.
	var skeleton := _chain([Vector3.RIGHT, Vector3.RIGHT])
	var contact := _contact(skeleton)
	var target := Vector3(0.36, 0.28, 0.0)
	var bend := Vector3.BACK
	contact.hold_at(target, bend, 1.0)
	skeleton.force_update_all_bone_transforms()
	var hand := skeleton.get_bone_global_pose(2).origin
	if not _expect_close(hand, target, "healthy pole wrist"):
		return
	var elbow := skeleton.get_bone_global_pose(1).origin
	var expected := _analytic_elbow(Vector3.ZERO, target, bend.normalized())
	if not _expect_close(elbow, expected, "healthy pole elbow"):
		return
	print("LADDER_CONTACT healthy pole: wrist %.4f elbow %.4f" % [hand.length(), elbow.length()])


func _check_parallel_pole_off_axis_limb() -> void:
	# The descent's degenerate band: the reach points along the pole while the
	# limb itself hangs off-axis, so the limb's own direction still defines a
	# plane. The contact must solve (the old code skipped it) and the elbow
	# must sit on the limb-direction plane.
	var skeleton := _chain([Vector3.DOWN, Vector3.DOWN])
	var contact := _contact(skeleton)
	var target := Vector3(0.40, 0.0, 0.0)
	var bend := Vector3.RIGHT
	contact.hold_at(target, bend, 1.0)
	skeleton.force_update_all_bone_transforms()
	var hand := skeleton.get_bone_global_pose(2).origin
	if not _expect_close(hand, target, "parallel-pole wrist"):
		return
	var limb := Vector3.DOWN
	var expected := _analytic_elbow(Vector3.ZERO, target, _fallback_plane(limb, Vector3.RIGHT))
	var elbow := skeleton.get_bone_global_pose(1).origin
	if not _expect_close(elbow, expected, "parallel-pole elbow on limb plane"):
		return
	print("LADDER_CONTACT parallel pole: wrist on mark, elbow %.4f" % elbow.length())


func _check_degenerate_everywhere() -> void:
	# Pole and limb both along the reach: no plane exists. hold_at must leave
	# the limb exactly as it stood (no partial rotation, no NaN) instead of
	# inventing a direction from noise.
	var skeleton := _chain([Vector3.RIGHT, Vector3.RIGHT])
	var contact := _contact(skeleton)
	contact.hold_at(Vector3(0.40, 0.0, 0.0), Vector3.RIGHT, 1.0)
	skeleton.force_update_all_bone_transforms()
	var hand := skeleton.get_bone_global_pose(2).origin
	if not _expect_close(hand, Vector3.RIGHT * 2.0 * SEGMENT, "untouched wrist"):
		return
	var upper := skeleton.get_bone_global_pose(0)
	for value: float in [upper.basis.x.length_squared(), upper.basis.y.length_squared(),
			upper.basis.z.length_squared(), upper.origin.length_squared()]:
		if not is_finite(value):
			_fail("degenerate pole produced a non-finite transform")
			return
	print("LADDER_CONTACT degenerate everywhere: limb left untouched")


func _check_mirror_symmetry() -> void:
	# Two chains with mirrored reach targets and mirrored poles must produce
	# mirrored elbows. This pins the pole's handedness: an inverted cross
	# product or a sign-flipped pole shows up as one elbow bending backwards.
	var left := _chain([Vector3.DOWN, Vector3.DOWN])
	var right := _chain([Vector3.DOWN, Vector3.DOWN])
	var contact_l := _contact(left)
	var contact_r := _contact(right)
	var bend := Vector3(1.0, 0.0, 0.6).normalized()
	contact_l.hold_at(Vector3(0.40, 0.0, 0.20), bend, 1.0)
	contact_r.hold_at(Vector3(-0.40, 0.0, 0.20), Vector3(-bend.x, bend.y, bend.z), 1.0)
	left.force_update_all_bone_transforms()
	right.force_update_all_bone_transforms()
	var elbow_l := left.get_bone_global_pose(1).origin
	var elbow_r := right.get_bone_global_pose(1).origin
	var mirrored := Vector3(-elbow_r.x, elbow_r.y, elbow_r.z)
	if not _expect_close(elbow_l, mirrored, "mirrored elbow"):
		return
	var hand_l := left.get_bone_global_pose(2).origin
	if not _expect_close(hand_l, Vector3(0.40, 0.0, 0.20), "left wrist"):
		return
	print("LADDER_CONTACT mirror: elbows %.4f apart after mirroring" % elbow_l.distance_to(mirrored))


func _check_hint_continuity() -> void:
	# Frame 1 solves healthy (pole well away from the reach) and records its
	# bend plane. Frame 2's pole runs along the reach AND the limb runs along
	# the reach, so neither the pole nor the limb direction defines a plane;
	# hold_at must reuse frame 1's plane through the hint instead of skipping.
	var skeleton := _chain([Vector3.RIGHT, Vector3.RIGHT])
	var contact := _contact(skeleton)
	var target_1 := Vector3(0.36, 0.28, 0.0)
	contact.hold_at(target_1, Vector3.UP, 1.0)
	skeleton.force_update_all_bone_transforms()
	var elbow_1 := skeleton.get_bone_global_pose(1).origin
	var axis_1 := target_1.normalized()
	var side_1 := (Vector3.UP - axis_1 * axis_1.dot(Vector3.UP)).normalized()
	if not _expect_close(elbow_1, _analytic_elbow(Vector3.ZERO, target_1, side_1),
			"hint frame 1 elbow"):
		return
	# Frame 2 from the rest pose (the real caller samples FK fresh each frame).
	skeleton.reset_bone_poses()
	var target_2 := Vector3(0.40, 0.0, 0.0)
	contact.hold_at(target_2, Vector3.RIGHT, 1.0)
	skeleton.force_update_all_bone_transforms()
	var hand := skeleton.get_bone_global_pose(2).origin
	if not _expect_close(hand, target_2, "hint-continuity wrist"):
		return
	var elbow_2 := skeleton.get_bone_global_pose(1).origin
	# side_1 projected onto the plane perpendicular to frame 2's reach.
	var side_2 := side_1 - Vector3.RIGHT * side_1.dot(Vector3.RIGHT)
	if not _expect_close(elbow_2,
			_analytic_elbow(Vector3.ZERO, target_2, side_2.normalized()),
			"hint frame 2 elbow on frame 1's plane"):
		return
	print("LADDER_CONTACT hint: degenerate frame reused the previous bend plane")


# --- helpers ----------------------------------------------------------------


func _expect_close(measured: Vector3, expected: Vector3, label: String) -> bool:
	var gap := measured.distance_to(expected)
	if not is_finite(gap) or gap > SOLVE_TOLERANCE:
		_fail("%s drifted %.4f m from its mark (%s vs %s)" % [label, gap, measured, expected])
		return false
	return true


## The elbow position hold_at must produce: the law-of-cosines knee offset along
## the reach, pushed onto the given bend plane, in the two-bone construction.
func _analytic_elbow(upper_origin: Vector3, target: Vector3, side: Vector3) -> Vector3:
	var a := SEGMENT
	var b := SEGMENT
	var axis := (target - upper_origin).normalized()
	var distance := clampf((target - upper_origin).length(), absf(a - b) + 0.005, a + b - 0.005)
	var along := (a * a - b * b + distance * distance) / (2.0 * distance)
	var height := sqrt(maxf(0.0, a * a - along * along))
	var knee := axis * along + side * height
	return upper_origin + knee


## The fallback plane hold_at picks for a degenerate pole: the limb direction
## projected onto the plane perpendicular to the reach.
func _fallback_plane(limb: Vector3, axis: Vector3) -> Vector3:
	return limb - axis * axis.dot(limb)
