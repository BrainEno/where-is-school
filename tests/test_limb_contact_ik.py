#!/usr/bin/env python3
"""Regression tests for CharacterLimbContact.hold_at() two-bone IK.

These tests port the IK math out of scripts/actors/character_limb_contact.gd into
plain Python so the contact solver can be verified without a Godot build.

The solver locks a wrist/ankle to a world-space mark each frame. It is a
world-space solver: ``target`` is a world mark and ``bend`` is a world pole
direction. The historical bug mixed spaces - ``tip.origin`` (world) was lerped
against ``skeleton.to_local(target)`` (local) and the pole was converted with
``skeleton.global_basis.inverse() * bend`` (local) - which made the hand miss
its mark and the elbow fold the wrong way whenever the character's skeleton was
at a non-origin world transform (exactly what happens while descending the
container ladder, where the player is repositioned each frame).

Covered:
- With weight 1 the hand/tip reaches the target mark.
- With partial weight the hand moves toward the mark but not all the way.
- With weight 0 the limb pose is left untouched.
- An unreachable target clamps instead of exploding.
- Opposite pole directions fold the elbow to opposite sides.
- Regression: under a translated skeleton transform, the fixed solver reaches
  the mark while the historical mixed-space solver does not (the ladder bug).
"""

from __future__ import annotations

import math
import unittest


# --------------------------------------------------------------------------- #
# Small math helpers (Godot-equivalent, pure Python).


def _dot(a, b):
	return a[0] * b[0] + a[1] * b[1] + a[2] * b[2]


def _cross(a, b):
	return (a[1] * b[2] - a[2] * b[1],
			a[2] * b[0] - a[0] * b[2],
			a[0] * b[1] - a[1] * b[0])


def _normalize(v):
	n = math.sqrt(_dot(v, v)) or 1.0
	return (v[0] / n, v[1] / n, v[2] / n)


def _quat_length(q):
	return math.sqrt(q[0] * q[0] + q[1] * q[1] + q[2] * q[2] + q[3] * q[3])


def _quat_norm(q):
	n = _quat_length(q) or 1.0
	return (q[0] / n, q[1] / n, q[2] / n, q[3] / n)


def _quat_from_axis_angle(axis, radians):
	x, y, z = _normalize(axis)
	s = math.sin(radians / 2.0)
	return _quat_norm((x * s, y * s, z * s, math.cos(radians / 2.0)))


def _quat_mul(a, b):
	ax, ay, az, aw = a
	bx, by, bz, bw = b
	return _quat_norm((
		aw * bx + ax * bw + ay * bz - az * by,
		aw * by - ax * bz + ay * bw + az * bx,
		aw * bz + ax * by - ay * bx + az * bw,
		aw * bw - ax * bx - ay * by - az * bz,
	))


def _quat_from_to(from_v, to_v):
	from_v = _normalize(from_v)
	to_v = _normalize(to_v)
	dot = _dot(from_v, to_v)
	if dot > 0.999999:
		return (0.0, 0.0, 0.0, 1.0)
	if dot < -0.999999:
		ortho = (1.0, 0.0, 0.0) if abs(from_v[0]) <= 0.9 else (0.0, 1.0, 0.0)
		ortho = _normalize(_cross(from_v, ortho))
		return _quat_from_axis_angle(ortho, math.pi)
	axis = _normalize(_cross(from_v, to_v))
	half_cos = math.sqrt((1.0 + dot) / 2.0)
	half_sin = math.sqrt(max(0.0, 1.0 - half_cos * half_cos))
	return _quat_norm((axis[0] * half_sin, axis[1] * half_sin, axis[2] * half_sin, half_cos))


def _rot_vec(q, v):
	qx, qy, qz, qw = q
	tx = 2.0 * (qy * v[2] - qz * v[1])
	ty = 2.0 * (qz * v[0] - qx * v[2])
	tz = 2.0 * (qx * v[1] - qy * v[0])
	cx = qy * tz - qz * ty
	cy = qz * tx - qx * tz
	cz = qx * ty - qy * tx
	return (v[0] + qw * tx + cx,
			v[1] + qw * ty + cy,
			v[2] + qw * tz + cz)


def _quat_to_basis(q):
	# Columns of the basis are the rotated world axes.
	return (_rot_vec(q, (1.0, 0.0, 0.0)),
			_rot_vec(q, (0.0, 1.0, 0.0)),
			_rot_vec(q, (0.0, 0.0, 1.0)))


def _basis_mul_quat(basis, q):
	# basis * rotation(q): rotate every column of basis by q.
	return (_rot_vec(q, basis[0]), _rot_vec(q, basis[1]), _rot_vec(q, basis[2]))


def _add(a, b):
	return (a[0] + b[0], a[1] + b[1], a[2] + b[2])


def _sub(a, b):
	return (a[0] - b[0], a[1] - b[1], a[2] - b[2])


def _mul(v, s):
	return (v[0] * s, v[1] * s, v[2] * s)


def _length(v):
	return math.sqrt(_dot(v, v))


def _lerp(a, b, t):
	return _add(a, _mul(_sub(b, a), t))


# --------------------------------------------------------------------------- #
# Port of CharacterLimbContact.hold_at() (all inputs in world space).


def hold_at_fixed(upper_origin, upper_basis, lower_origin, lower_basis,
	tip_origin, tip_basis, target, bend, weight):
	"""Fixed IK: world-space target and pole, world-space rotations on the bones."""
	if weight <= 0.001:
		return upper_basis, lower_basis, 0.0

	first = _sub(lower_origin, upper_origin)
	second = _sub(tip_origin, lower_origin)
	a = _length(first)
	b = _length(second)
	reach = _sub(_lerp(tip_origin, target, weight), upper_origin)
	if min(a, b) < 0.01 or _dot(reach, reach) < 0.0001:
		return upper_basis, lower_basis, 0.0

	axis = _normalize(reach)
	pole = bend  # world-space pole direction (no local conversion)
	side = _sub(pole, _mul(axis, _dot(pole, axis)))
	side_len = _length(side)
	if side_len < 0.1:
		return upper_basis, lower_basis, 0.0
	side = _mul(side, 1.0 / side_len)
	distance = min(max(_length(reach), abs(a - b) + 0.005), a + b - 0.005)
	along = (a * a - b * b + distance * distance) / (2.0 * distance)
	knee = _add(_mul(axis, along),
				_mul(side, math.sqrt(max(0.0, a * a - along * along))))

	q_upper = _quat_from_to(_normalize(first), _normalize(knee))
	upper_basis = _basis_mul_quat(upper_basis, q_upper)

	forearm_dir = _sub(tip_origin, lower_origin)
	aim = _sub(_add(upper_origin, _mul(axis, distance)), lower_origin)
	if _length(aim) > 0.0001:
		aim = _normalize(aim)
	q_lower = _quat_from_to(_normalize(forearm_dir), aim)
	lower_basis = _basis_mul_quat(lower_basis, q_lower)

	# Forward kinematics from the solved bases: bones hang along their local Y.
	elbow = _add(upper_origin, _mul(upper_basis[1], a))
	solved_tip = _add(elbow, _mul(lower_basis[1], b))
	reached = _length(_sub(solved_tip, target))
	return upper_basis, lower_basis, reached


def hold_at_buggy(upper_origin, upper_basis, lower_origin, lower_basis,
	tip_origin, tip_basis, target, bend, skeleton_inv_basis,
	skeleton_translation, weight):
	"""Historical buggy IK: mixes world tip with local target and local pole.

	``skeleton.to_local(target)`` applies the skeleton's full inverse world
	transform (rotation *and* translation), so under a translated skeleton it
	produces a local-space point that the buggy code lerps against the world-space
	tip - a frame mismatch.
	"""
	if weight <= 0.001:
		return upper_basis, lower_basis, 0.0
	first = _sub(lower_origin, upper_origin)
	second = _sub(tip_origin, lower_origin)
	a = _length(first)
	b = _length(second)
	# BUG: lerps world-space tip.origin with local-space skeleton.to_local(target).
	local_target = tuple(
		sum(skeleton_inv_basis[r][c] * (target[c] - skeleton_translation[c])
			for c in range(3)) for r in range(3)
	)
	reach = _sub(_lerp(tip_origin, local_target, weight), upper_origin)
	if min(a, b) < 0.01 or _dot(reach, reach) < 0.0001:
		return upper_basis, lower_basis, 0.0
	axis = _normalize(reach)
	# BUG: pole converted to local frame, then mixed with the world axis.
	pole = tuple(
		sum(skeleton_inv_basis[r][c] * bend[c] for c in range(3)) for r in range(3)
	)
	side = _sub(pole, _mul(axis, _dot(pole, axis)))
	side_len = _length(side)
	if side_len < 0.1:
		return upper_basis, lower_basis, 0.0
	side = _mul(side, 1.0 / side_len)
	distance = min(max(_length(reach), abs(a - b) + 0.005), a + b - 0.005)
	along = (a * a - b * b + distance * distance) / (2.0 * distance)
	knee = _add(_mul(axis, along),
				_mul(side, math.sqrt(max(0.0, a * a - along * along))))
	q_upper = _quat_from_to(_normalize(first), _normalize(knee))
	upper_basis = _basis_mul_quat(upper_basis, q_upper)
	forearm_dir = _sub(tip_origin, lower_origin)
	aim = _sub(_add(upper_origin, _mul(axis, distance)), lower_origin)
	if _length(aim) > 0.0001:
		aim = _normalize(aim)
	q_lower = _quat_from_to(_normalize(forearm_dir), aim)
	lower_basis = _basis_mul_quat(lower_basis, q_lower)
	elbow = _add(upper_origin, _mul(upper_basis[1], a))
	solved_tip = _add(elbow, _mul(lower_basis[1], b))
	return upper_basis, lower_basis, _length(_sub(solved_tip, target))


# --------------------------------------------------------------------------- #
# Tests.


class LimbContactIKTest(unittest.TestCase):
	"""World-space IK regression: tip reaches mark, pole bends the elbow."""

	def setUp(self):
		# Limb in skeleton-local space: shoulder -> elbow -> wrist, hanging down -Y.
		# Bones hang along their local Y, so local Y == (0, -1, 0).
		self.local_upper = (0.0, 0.0, 0.0)
		self.local_lower = (0.0, -0.30, 0.0)
		self.local_tip = (0.0, -0.60, 0.0)
		# Limb-aligned orthonormal basis: local Y points down the limb.
		self.limb_basis = ((1.0, 0.0, 0.0), (0.0, -1.0, 0.0), (0.0, 0.0, -1.0))
		# A non-identity skeleton world transform, as the ladder places the model.
		self.skeleton_translation = (2.0, 0.0, 3.0)

	def _world_pos(self, local):
		return _add(local, self.skeleton_translation)

	def test_hand_reaches_target_at_full_weight(self):
		target = self._world_pos((0.2, -0.5, 0.1))
		_, _, reached = hold_at_fixed(
			self._world_pos(self.local_upper), self.limb_basis,
			self._world_pos(self.local_lower), self.limb_basis,
			self._world_pos(self.local_tip), self.limb_basis,
			target, (0.0, -1.0, 0.0), 1.0,
		)
		self.assertLess(reached, 0.02, f"hand did not reach the mark: {reached} m")

	def test_hand_partially_reaches_at_low_weight(self):
		target = self._world_pos((0.4, -0.2, 0.0))
		_, _, reached = hold_at_fixed(
			self._world_pos(self.local_upper), self.limb_basis,
			self._world_pos(self.local_lower), self.limb_basis,
			self._world_pos(self.local_tip), self.limb_basis,
			target, (0.0, -1.0, 0.0), 0.25,
		)
		direct = _length(_sub(self._world_pos(self.local_tip), target))
		self.assertLess(reached, direct, "partial weight should improve reach")

	def test_zero_weight_leaves_pose_untouched(self):
		target = self._world_pos((10.0, 10.0, 10.0))
		ub, lb, reached = hold_at_fixed(
			self._world_pos(self.local_upper), self.limb_basis,
			self._world_pos(self.local_lower), self.limb_basis,
			self._world_pos(self.local_tip), self.limb_basis,
			target, (0.0, -1.0, 0.0), 0.0,
		)
		self.assertEqual(ub, self.limb_basis)
		self.assertEqual(lb, self.limb_basis)
		self.assertEqual(reached, 0.0)

	def test_unreachable_target_clamps(self):
		target = self._world_pos((0.0, -5.0, 0.0))  # 5 m away, limb is 0.6 m
		ub, lb, _ = hold_at_fixed(
			self._world_pos(self.local_upper), self.limb_basis,
			self._world_pos(self.local_lower), self.limb_basis,
			self._world_pos(self.local_tip), self.limb_basis,
			target, (0.0, -1.0, 0.0), 1.0,
		)
		for row in ub + lb:
			for c in row:
				self.assertTrue(math.isfinite(c), "solver must not produce NaN/inf")

	def test_opposite_pole_folds_elbow_opposite_sides(self):
		# Reach mostly downward so the pole cleanly picks the bend side.
		target = self._world_pos((0.05, -0.55, 0.0))
		ub_r, _, _ = hold_at_fixed(
			self._world_pos(self.local_upper), self.limb_basis,
			self._world_pos(self.local_lower), self.limb_basis,
			self._world_pos(self.local_tip), self.limb_basis,
			target, (1.0, 0.0, 0.0), 1.0,
		)
		ub_l, _, _ = hold_at_fixed(
			self._world_pos(self.local_upper), self.limb_basis,
			self._world_pos(self.local_lower), self.limb_basis,
			self._world_pos(self.local_tip), self.limb_basis,
			target, (-1.0, 0.0, 0.0), 1.0,
		)
		# The upper arm's local Y (second column) should tilt to opposite sides.
		self.assertGreater(ub_r[1][0], ub_l[1][0])

	def test_regression_skeleton_translation_buggy_misses_mark(self):
		"""The ladder moves the skeleton away from origin; the buggy mixed-space
		solver fails to converge on the mark there, the fixed one does not."""
		target = self._world_pos((0.2, -0.5, 0.1))
		pole = (0.0, -1.0, 0.0)
		inv_basis = ((1.0, 0.0, 0.0), (0.0, 1.0, 0.0), (0.0, 0.0, 1.0))

		_, _, reached_fixed = hold_at_fixed(
			self._world_pos(self.local_upper), self.limb_basis,
			self._world_pos(self.local_lower), self.limb_basis,
			self._world_pos(self.local_tip), self.limb_basis,
			target, pole, 1.0,
		)
		_, _, reached_buggy = hold_at_buggy(
			self._world_pos(self.local_upper), self.limb_basis,
			self._world_pos(self.local_lower), self.limb_basis,
			self._world_pos(self.local_tip), self.limb_basis,
			target, pole, inv_basis, self.skeleton_translation, 1.0,
		)
		self.assertLess(reached_fixed, 0.02, "fixed solver must reach the mark")
		self.assertGreater(reached_buggy, 0.05,
						  "buggy mixed-space solver must miss the mark under translation")

	def test_gdscript_uses_rotation_only_bone_pose_updates(self):
		"""CharacterLimbContact must only mutate bone_pose_rotation (never
		set_bone_global_pose) so AnimationPlayer's rotation-only clips cannot
		accumulate bone scale or translation drift."""
		import pathlib
		src = (
			pathlib.Path(__file__).resolve().parents[1]
			/ "scripts" / "actors" / "character_limb_contact.gd"
		).read_text(encoding="utf-8")
		self.assertIn("set_bone_pose_rotation(", src)
		self.assertNotIn("set_bone_global_pose(", src)


if __name__ == "__main__":
	unittest.main(verbosity=2)
