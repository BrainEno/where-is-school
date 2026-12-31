class_name CharacterLimbContact
extends RefCounted
## Lock a wrist or ankle to a set mark during the support part of a staged pose.
## Start from the sampled FK pose each frame; the contact only turns the two joints
## and does not stretch the rig, modify a clip or affect ordinary locomotion.
var skeleton: Skeleton3D
var joints: Vector3i
var rest_end: Transform3D

func _init(rig: Skeleton3D, indices: Vector3i) -> void:
	skeleton = rig
	joints = indices
	rest_end = rig.get_bone_global_rest(indices.z)

func plant(sole: Vector3, bend: Vector3, weight: float = 1.0) -> void:
	# The rig stands on y=0; its rest ankle is above the sole, not on it.
	hold_at(sole + skeleton.global_basis * Vector3.UP * rest_end.origin.y, bend, weight, true)

func plant_flat(sole: Vector3, bend: Vector3, weight: float = 1.0) -> void:
	var up_scale := skeleton.global_basis.y.length()
	var forward := skeleton.global_basis.z.slide(Vector3.UP)
	if forward.length_squared() < 0.000001:
		forward = Vector3.FORWARD
	forward = forward.normalized()
	var level := Basis.looking_at(-forward, Vector3.UP)
	var boot := skeleton.global_basis.orthonormalized().inverse() * level * rest_end.basis.orthonormalized()
	hold_at(sole + Vector3.UP * up_scale * rest_end.origin.y, bend, weight, true, boot)


func hold_at(
	target: Vector3, bend: Vector3, weight: float, level_boot: bool = false,
	boot_basis: Basis = Basis()
) -> void:
	if weight <= 0.001:
		return
	# Skeleton3D.get_bone_global_pose() is global in SKELETON-LOCAL space, not
	# world space. Convert the world-space contact mark and pole into that same
	# frame before solving; otherwise translated/rotated characters mix coordinate
	# spaces and the IK can fold a planted leg almost horizontally.
	var upper := skeleton.get_bone_global_pose(joints.x)
	var lower := skeleton.get_bone_global_pose(joints.y)
	var tip := skeleton.get_bone_global_pose(joints.z)
	var first := lower.origin - upper.origin
	var second := tip.origin - lower.origin
	var a := first.length()
	var b := second.length()
	var reach := tip.origin.lerp(skeleton.to_local(target), weight) - upper.origin
	if minf(a, b) < 0.01 or reach.length_squared() < 0.0001:
		return
	var axis := reach.normalized()
	var pole := skeleton.global_basis.orthonormalized().inverse() * bend
	var side := pole - axis * axis.dot(pole)
	if side.length_squared() < 0.0001:
		# Fall back to the limb's current bend plane when the pole aligns with the reach axis.
		side = first - axis * axis.dot(first)
		if side.length_squared() < 0.0001:
			return
	side = side.normalized()
	var distance := clampf(reach.length(), absf(a - b) + 0.005, a + b - 0.005)
	var along := (a * a - b * b + distance * distance) / (2.0 * distance)
	var knee := axis * along + side * sqrt(maxf(0.0, a * a - along * along))
	if knee.length_squared() < 0.000001:
		return
	# Write rotation-only bone poses so IK never mutates bone_pose_position or
	# bone_pose_scale (AnimationPlayer tracks only drive TYPE_ROTATION_3D).
	_set_global_rotation(
		joints.x, Basis(Quaternion(first.normalized(), knee.normalized())) * upper.basis
	)
	lower = skeleton.get_bone_global_pose(joints.y)
	tip = skeleton.get_bone_global_pose(joints.z)
	var lower_vec := tip.origin - lower.origin
	var aim_vec := upper.origin + axis * distance - lower.origin
	if lower_vec.length_squared() >= 0.000001 and aim_vec.length_squared() >= 0.000001:
		_set_global_rotation(
			joints.y, Basis(Quaternion(lower_vec.normalized(), aim_vec.normalized())) * lower.basis
		)
	if level_boot:
		tip = skeleton.get_bone_global_pose(joints.z)
		var aim_basis := (
			rest_end.basis.orthonormalized()
			if boot_basis == Basis()
			else boot_basis.orthonormalized()
		)
		_set_global_rotation(
			joints.z, tip.basis.orthonormalized().slerp(aim_basis, clampf(weight, 0.0, 1.0))
		)


func _set_global_rotation(bone_idx: int, desired_global_basis: Basis) -> void:
	var clean_target := desired_global_basis.orthonormalized()
	if not clean_target.is_finite():
		return
	var parent_idx := skeleton.get_bone_parent(bone_idx)
	var parent_basis := (
		skeleton.get_bone_global_pose(parent_idx).basis.orthonormalized()
		if parent_idx >= 0
		else Basis.IDENTITY
	)
	var local_basis := (parent_basis.inverse() * clean_target).orthonormalized()
	if not local_basis.is_finite():
		return
	skeleton.set_bone_pose_rotation(bone_idx, local_basis.get_rotation_quaternion().normalized())


static func bind(animator: CharacterVisualAnimation) -> Dictionary:
	if animator == null:
		return {}
	var rigs := CharacterAnimation.skeletons_in(animator)
	if rigs.is_empty():
		return {}
	var skeleton: Skeleton3D = rigs[0]
	var resolved: Dictionary = CharacterAnimation.resolve_rig(skeleton, true, animator.faces_negative_z)["resolved"]
	var result := {}
	for side: String in [".L", ".R"]:
		for chain: Array in [["thigh", "shin", "foot"], ["upper_arm", "fore_arm", "hand"]]:
			var ids := Vector3i(-1, -1, -1)
			for i in 3:
				ids[i] = skeleton.find_bone(String(resolved.get(chain[i] + side, "")))
			if mini(ids.x, mini(ids.y, ids.z)) >= 0:
				result[chain[2] + side] = CharacterLimbContact.new(skeleton, ids)
	return result
