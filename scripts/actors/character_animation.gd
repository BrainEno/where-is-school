class_name CharacterAnimation
extends RefCounted
## Clips for the game's characters, built in code against *semantic* bone names.
##
## The rigged characters do not name their bones the same way:
##
##   protagonist (Protagonist_Character.glb)  Root, Pelvis, Spine, Chest, UpperArm_L, Shin_L, …
##   former protagonist (protagonist.glb)     Root, Spine, Neck, Head, UpperArm.L, LowerArm.L, …
##   approved Q (new-Q.glb)                 Root, Pelvis, Spine, Chest, UpperArm_L, Forearm_L, …
##   substitute teacher N (teacher-n.glb)     Root, Spine, Neck, Head, UpperArm.L, LowerArm.L, …
##   retargeted protagonist (dev test)        Root, Hips, Spine, Chest, UpperChest, …
##
## and the animation library that was attempted first used a third convention
## (`root, pelvis, spine_01, upperarm_l, calf_l, …`). A clip authored against one set of names
## plays on exactly one of them. So the clips here are authored against canonical names —
## `hips`, `spine`, `upper_arm.L`, `shin.R` — and every rig resolves those against its own
## bone names at bind time. A bone a rig does not have is reported and its track is left out;
## nothing is silently dropped and nothing is played on a bone that is not there.
##
## The library includes locomotion, seated poses, gestures and the `get_up` transition.
## Standing speech loops; `sit_talk` is a brief gesture that holds its last pose until the
## speaker changes. What selects these clips is the character's driver, not this file.
## A model that arrives with motion of its own can have one of them rebuilt from it instead
## (`adopt_authored_layers()`): N's idle is the four loops its author made in Blender.
##
## Nothing here needs a third-party animation library, an external `.glb`, or a retarget pass
## in the editor: an `Animation` is a resource and its track paths are
## `"<skeleton path>:<bone name>"`.
##
## **The keys in `CLIPS` are offsets from the rest pose, and `bind()` composes them onto it.**
## A Godot 4 rotation track does not add to the rest: it *replaces* the bone's local rotation.
## Both rigs hang their arms and legs from the body with a local rest rotation of 170–180°, so
## a key of "3° about X" written as-is turned every arm and leg to point straight up — which is
## what the first runtime wiring shipped (both characters stood with their arms raised). Each
## key is therefore written as `rest * offset`, with the offset expressed in the bone's
## *semantic* frame (see `semantic_frame()`): X is the character's side axis, so X swings a
## limb forward and back and Z moves it out to the side, on every rig. A rig's own local axes
## are not trusted for that: the new protagonist's arms are twisted ~35–39° about their length
## and its feet ~19°, so the same local offset would swing an arm diagonally across the body.
##
## Sides are positional, not nominal: the clips' `.L` is the limb on the skeleton's −X side
## (the convention the clips were authored and measured in), whatever the rig calls it. The
## former protagonist names that side `.L`; the new protagonist and approved Q name limbs
## anatomically and put `UpperArm_L` at +X, so on those rigs `upper_arm.L` binds to
## `UpperArm_R`. `bind()` asks `resolve_rig()` to decide this from the rest positions and
## reports it. Retargeting (`AnimationRetarget`) keeps the names' meaning: there, anatomical
## left pairs with anatomical left on both rigs, wherever each one stands.
##
## Every clip also carries a track for every bone *any* clip animates. A bone that one clip
## moves and the next one does not would otherwise keep the last pose the first clip gave it —
## a character that stops walking would stand with one leg still mid-stride. Bones a clip does
## not author are held at rest.
##
## **Which way the model faces.** Everything above is measured in the character's own frame,
## and on the protagonist and Q that frame *is* skeleton space: both were exported looking down
## +Z. A model exported the way `docs/ASSET_PIPELINE.md` §1 asks — looking down −Z, like
## substitute teacher N — has its skeleton turned half way round relative to that frame, so the
## same key would swing its legs backwards when it walks and bend its knees forwards when it
## sits. `bind(…, faces_negative_z = true)` measures the side axis and the positional sides in
## the character's frame instead: the side axis becomes skeleton −X and `.L` the limb on the
## skeleton's +X side. That is exactly what binding a copy of the model turned 180° about Y
## would produce, without turning the asset. The default is +Z, so every existing caller binds
## exactly the clips it always did.

## Bones the clips talk about, in the order the resolver prefers them. The first name that
## exists on a rig wins, so a rig that has both `Hips` and `Root` binds the hips to `Hips`.
const BONE_ALIASES := {
	"hips": ["Hips", "Pelvis", "Root", "root", "pelvis"],
	"spine": ["Spine", "Spine1", "spine_01", "spine"],
	"chest": ["UpperChest", "Chest", "Spine2", "spine_03", "spine_02"],
	"neck": ["Neck", "neck_01", "neck"],
	"head": ["Head", "head"],
	"shoulder.L": ["LeftShoulder", "Shoulder.L", "clavicle_l", "Shoulder_L"],
	"shoulder.R": ["RightShoulder", "Shoulder.R", "clavicle_r", "Shoulder_R"],
	"upper_arm.L": ["UpperArm.L", "UpperArm_L", "LeftUpperArm", "LeftArm", "upperarm_l"],
	"upper_arm.R": ["UpperArm.R", "UpperArm_R", "RightUpperArm", "RightArm", "upperarm_r"],
	"fore_arm.L": ["LowerArm.L", "LeftLowerArm", "LeftForeArm", "lowerarm_l", "forearm_l"],
	"fore_arm.R": ["LowerArm.R", "RightLowerArm", "RightForeArm", "lowerarm_r", "forearm_r"],
	"hand.L": ["Hand.L", "LeftHand", "hand_l"],
	"hand.R": ["Hand.R", "RightHand", "hand_r"],
	"thigh.L": ["Thigh.L", "LeftUpperLeg", "LeftUpLeg", "thigh_l", "upleg_l"],
	"thigh.R": ["Thigh.R", "RightUpperLeg", "RightUpLeg", "thigh_r", "upleg_r"],
	"shin.L": ["Shin.L", "Shin_L", "LeftLowerLeg", "LeftLeg", "calf_l", "lowerleg_l"],
	"shin.R": ["Shin.R", "Shin_R", "RightLowerLeg", "RightLeg", "calf_r", "lowerleg_r"],
	"foot.L": ["Foot.L", "LeftFoot", "foot_l"],
	"foot.R": ["Foot.R", "RightFoot", "foot_r"],
}

## The clips, authored in canonical names. Each key is `[time in seconds, degrees about the
## bone's own axes]`; the last key repeats the first so a looping clip closes the cycle.
## Rotations are offsets from the rest pose, about the bone's semantic axes
## (`semantic_frame()`): Y runs along the bone, X is the character's side axis (skeleton +X;
## −X for a model that faces −Z) made perpendicular to it, and Z = X × Y. X swings a limb and Z reaches out to the side.
## On a hanging limb Z points backwards, so +Z moves the far end towards −X: outwards for a
## `.L` limb, which is why the `.R` keys carry the opposite Z sign.
##
## The sign that matters, because it is the one a new clip gets wrong, was measured from the
## GLB joints and is checked by `tests/runtime_character_animation_test.gd`: **+X moves the
## far end of a hanging limb backward.** So flexion is
##
##   hip (thigh)        −X   (the leg comes forward)
##   knee (shin)        +X   (the shin folds back)
##   shoulder           −X   (the arm comes forward)
##   elbow (fore_arm)   −X   (the hand comes forward)
##   foot               +X points the toe, −X lifts it
##   spine, neck, head  +X leans and nods forward (their rest is close to identity)
##
## A seated pose is therefore `thigh −82, shin +84`. An earlier note read "+X is flexion"
## for every joint; that came from keys written as absolute rotations (the arms-up bug, see
## `bind()`), and it bent hips, shoulders and elbows the wrong way once keys were composed
## with the rest pose.
##
## A non-looping clip holds its last key. An action such as `get_up` hands back to the driver
## at that point; `sit_talk` is not an action and does not take input or own a beat.
const CLIPS := {
	"idle": {
		"length": 2.0,
		"tracks": {
			"spine": [[0.0, Vector3(-1.5, 0.0, 0.0)], [1.0, Vector3(1.5, 0.0, 0.0)], [2.0, Vector3(-1.5, 0.0, 0.0)]],
			"chest": [[0.0, Vector3(1.0, 0.0, 0.0)], [1.0, Vector3(-1.0, 0.0, 0.0)], [2.0, Vector3(1.0, 0.0, 0.0)]],
			"head": [[0.0, Vector3(0.0, 0.0, 1.0)], [1.0, Vector3(-1.5, 0.0, -1.0)], [2.0, Vector3(0.0, 0.0, 1.0)]],
			"upper_arm.L": [[0.0, Vector3(3.0, 0.0, 3.0)], [1.0, Vector3(5.0, 0.0, 4.0)], [2.0, Vector3(3.0, 0.0, 3.0)]],
			"upper_arm.R": [[0.0, Vector3(3.0, 0.0, -3.0)], [1.0, Vector3(5.0, 0.0, -4.0)], [2.0, Vector3(3.0, 0.0, -3.0)]],
			"fore_arm.L": [[0.0, Vector3(-6.0, 0.0, 0.0)], [1.0, Vector3(-8.0, 0.0, 0.0)], [2.0, Vector3(-6.0, 0.0, 0.0)]],
			"fore_arm.R": [[0.0, Vector3(-6.0, 0.0, 0.0)], [1.0, Vector3(-8.0, 0.0, 0.0)], [2.0, Vector3(-6.0, 0.0, 0.0)]],
		},
	},
	"walk": {
		"length": 1.0,
		# Four phases per leg: toe-off (thigh back, foot pointed), swing (knee bent most),
		# heel strike (thigh forward, knee nearly straight, toe up), stance. The right leg is
		# the left leg half a cycle later, and each arm swings against the leg on its side.
		"tracks": {
			"thigh.L": [[0.0, Vector3(20.0, 0.0, 0.0)], [0.25, Vector3(0.0, 0.0, 0.0)], [0.5, Vector3(-22.0, 0.0, 0.0)], [0.75, Vector3(0.0, 0.0, 0.0)], [1.0, Vector3(20.0, 0.0, 0.0)]],
			"thigh.R": [[0.0, Vector3(-22.0, 0.0, 0.0)], [0.25, Vector3(0.0, 0.0, 0.0)], [0.5, Vector3(20.0, 0.0, 0.0)], [0.75, Vector3(0.0, 0.0, 0.0)], [1.0, Vector3(-22.0, 0.0, 0.0)]],
			"shin.L": [[0.0, Vector3(10.0, 0.0, 0.0)], [0.25, Vector3(38.0, 0.0, 0.0)], [0.5, Vector3(4.0, 0.0, 0.0)], [0.75, Vector3(8.0, 0.0, 0.0)], [1.0, Vector3(10.0, 0.0, 0.0)]],
			"shin.R": [[0.0, Vector3(4.0, 0.0, 0.0)], [0.25, Vector3(8.0, 0.0, 0.0)], [0.5, Vector3(10.0, 0.0, 0.0)], [0.75, Vector3(38.0, 0.0, 0.0)], [1.0, Vector3(4.0, 0.0, 0.0)]],
			"foot.L": [[0.0, Vector3(12.0, 0.0, 0.0)], [0.25, Vector3(4.0, 0.0, 0.0)], [0.5, Vector3(-8.0, 0.0, 0.0)], [0.75, Vector3(0.0, 0.0, 0.0)], [1.0, Vector3(12.0, 0.0, 0.0)]],
			"foot.R": [[0.0, Vector3(-8.0, 0.0, 0.0)], [0.25, Vector3(0.0, 0.0, 0.0)], [0.5, Vector3(12.0, 0.0, 0.0)], [0.75, Vector3(4.0, 0.0, 0.0)], [1.0, Vector3(-8.0, 0.0, 0.0)]],
			"upper_arm.L": [[0.0, Vector3(-16.0, 0.0, 3.0)], [0.5, Vector3(16.0, 0.0, 3.0)], [1.0, Vector3(-16.0, 0.0, 3.0)]],
			"upper_arm.R": [[0.0, Vector3(16.0, 0.0, -3.0)], [0.5, Vector3(-16.0, 0.0, -3.0)], [1.0, Vector3(16.0, 0.0, -3.0)]],
			"fore_arm.L": [[0.0, Vector3(-22.0, 0.0, 0.0)], [0.5, Vector3(-12.0, 0.0, 0.0)], [1.0, Vector3(-22.0, 0.0, 0.0)]],
			"fore_arm.R": [[0.0, Vector3(-12.0, 0.0, 0.0)], [0.5, Vector3(-22.0, 0.0, 0.0)], [1.0, Vector3(-12.0, 0.0, 0.0)]],
			"spine": [[0.0, Vector3(2.0, 0.0, 1.5)], [0.5, Vector3(2.0, 0.0, -1.5)], [1.0, Vector3(2.0, 0.0, 1.5)]],
			"head": [[0.0, Vector3(-2.0, 0.0, -1.0)], [0.5, Vector3(-2.0, 0.0, 1.0)], [1.0, Vector3(-2.0, 0.0, -1.0)]],
		},
	},
	"jog": {
		"length": 0.72,
		"tracks": {
			"thigh.L": [[0.0, Vector3(-34.0, 0.0, 0.0)], [0.36, Vector3(34.0, 0.0, 0.0)], [0.72, Vector3(-34.0, 0.0, 0.0)]],
			"thigh.R": [[0.0, Vector3(34.0, 0.0, 0.0)], [0.36, Vector3(-34.0, 0.0, 0.0)], [0.72, Vector3(34.0, 0.0, 0.0)]],
			"shin.L": [[0.0, Vector3(6.0, 0.0, 0.0)], [0.36, Vector3(46.0, 0.0, 0.0)], [0.72, Vector3(6.0, 0.0, 0.0)]],
			"shin.R": [[0.0, Vector3(46.0, 0.0, 0.0)], [0.36, Vector3(6.0, 0.0, 0.0)], [0.72, Vector3(46.0, 0.0, 0.0)]],
			"foot.L": [[0.0, Vector3(-10.0, 0.0, 0.0)], [0.36, Vector3(8.0, 0.0, 0.0)], [0.72, Vector3(-10.0, 0.0, 0.0)]],
			"foot.R": [[0.0, Vector3(8.0, 0.0, 0.0)], [0.36, Vector3(-10.0, 0.0, 0.0)], [0.72, Vector3(8.0, 0.0, 0.0)]],
			"upper_arm.L": [[0.0, Vector3(26.0, 0.0, 5.0)], [0.36, Vector3(-26.0, 0.0, 5.0)], [0.72, Vector3(26.0, 0.0, 5.0)]],
			"upper_arm.R": [[0.0, Vector3(-26.0, 0.0, -5.0)], [0.36, Vector3(26.0, 0.0, -5.0)], [0.72, Vector3(-26.0, 0.0, -5.0)]],
			"fore_arm.L": [[0.0, Vector3(-30.0, 0.0, 0.0)], [0.36, Vector3(-44.0, 0.0, 0.0)], [0.72, Vector3(-30.0, 0.0, 0.0)]],
			"fore_arm.R": [[0.0, Vector3(-44.0, 0.0, 0.0)], [0.36, Vector3(-30.0, 0.0, 0.0)], [0.72, Vector3(-44.0, 0.0, 0.0)]],
			"spine": [[0.0, Vector3(4.0, 0.0, 2.0)], [0.36, Vector3(4.0, 0.0, -2.0)], [0.72, Vector3(4.0, 0.0, 2.0)]],
			"head": [[0.0, Vector3(-3.0, 0.0, -1.5)], [0.36, Vector3(-3.0, 0.0, 1.5)], [0.72, Vector3(-3.0, 0.0, -1.5)]],
		},
	},
	"sit_idle": {
		"length": 2.4,
		"tracks": {
			"thigh.L": [[0.0, Vector3(-82.0, 0.0, 2.0)], [1.2, Vector3(-82.0, 0.0, 3.0)], [2.4, Vector3(-82.0, 0.0, 2.0)]],
			"thigh.R": [[0.0, Vector3(-82.0, 0.0, -2.0)], [1.2, Vector3(-82.0, 0.0, -3.0)], [2.4, Vector3(-82.0, 0.0, -2.0)]],
			"shin.L": [[0.0, Vector3(84.0, 0.0, 0.0)], [1.2, Vector3(84.0, 0.0, 0.0)], [2.4, Vector3(84.0, 0.0, 0.0)]],
			"shin.R": [[0.0, Vector3(84.0, 0.0, 0.0)], [1.2, Vector3(84.0, 0.0, 0.0)], [2.4, Vector3(84.0, 0.0, 0.0)]],
			"foot.L": [[0.0, Vector3(-6.0, 0.0, 0.0)], [1.2, Vector3(-6.0, 0.0, 0.0)], [2.4, Vector3(-6.0, 0.0, 0.0)]],
			"foot.R": [[0.0, Vector3(-6.0, 0.0, 0.0)], [1.2, Vector3(-6.0, 0.0, 0.0)], [2.4, Vector3(-6.0, 0.0, 0.0)]],
			"spine": [[0.0, Vector3(10.0, 0.0, 0.0)], [1.2, Vector3(12.0, 0.0, 0.0)], [2.4, Vector3(10.0, 0.0, 0.0)]],
			"neck": [[0.0, Vector3(4.0, 0.0, 0.0)], [1.2, Vector3(5.0, 0.0, 0.0)], [2.4, Vector3(4.0, 0.0, 0.0)]],
			"head": [[0.0, Vector3(8.0, 0.0, 0.0)], [1.2, Vector3(10.0, 0.0, 0.0)], [2.4, Vector3(8.0, 0.0, 0.0)]],
			"upper_arm.L": [[0.0, Vector3(-26.0, 0.0, 8.0)], [1.2, Vector3(-28.0, 0.0, 8.0)], [2.4, Vector3(-26.0, 0.0, 8.0)]],
			"upper_arm.R": [[0.0, Vector3(-26.0, 0.0, -8.0)], [1.2, Vector3(-28.0, 0.0, -8.0)], [2.4, Vector3(-26.0, 0.0, -8.0)]],
			"fore_arm.L": [[0.0, Vector3(-48.0, 0.0, 0.0)], [1.2, Vector3(-50.0, 0.0, 0.0)], [2.4, Vector3(-48.0, 0.0, 0.0)]],
			"fore_arm.R": [[0.0, Vector3(-48.0, 0.0, 0.0)], [1.2, Vector3(-50.0, 0.0, 0.0)], [2.4, Vector3(-48.0, 0.0, 0.0)]],
		},
	},
	# Same lower body as the start of sit_idle: the chair and floor carry the weight.
	"sit_talk": {
		"length": 2.4,
		"loop": false,
		"tracks": {
			"thigh.L": [[0.0, Vector3(-82, 0, 2)], [2.4, Vector3(-82, 0, 2)]],
			"thigh.R": [[0.0, Vector3(-82, 0, -2)], [2.4, Vector3(-82, 0, -2)]],
			"shin.L": [[0.0, Vector3(84, 0, 0)], [2.4, Vector3(84, 0, 0)]],
			"shin.R": [[0.0, Vector3(84, 0, 0)], [2.4, Vector3(84, 0, 0)]],
			"foot.L": [[0.0, Vector3(-6, 0, 0)], [2.4, Vector3(-6, 0, 0)]],
			"foot.R": [[0.0, Vector3(-6, 0, 0)], [2.4, Vector3(-6, 0, 0)]],
			"spine": [[0.0, Vector3(10, 0, 0)], [2.4, Vector3(10, 0, 0)]],
			"neck": [[0.0, Vector3(4, 0, 0)], [2.4, Vector3(4, 0, 0)]],
			"head": [[0.0, Vector3(8, 0, 0)], [0.5, Vector3(-4, -10, 2)], [2.4, Vector3(8, 0, 0)]],
			"upper_arm.L": [[0.0, Vector3(-26, 0, 8)], [2.4, Vector3(-26, 0, 8)]],
			"upper_arm.R": [[0.0, Vector3(-26, 0, -8)], [2.4, Vector3(-26, 0, -8)]],
			"fore_arm.L": [[0.0, Vector3(-48, 0, 0)], [2.4, Vector3(-48, 0, 0)]],
			"fore_arm.R": [[0.0, Vector3(-48, 0, 0)], [2.4, Vector3(-48, 0, 0)]],
		},
	},
	"get_up": {
		"length": 1.5,
		"loop": false,
		"tracks": {
			"thigh.L": [[0.0, Vector3(-82.0, 0.0, 2.0)], [0.7, Vector3(-40.0, 0.0, 1.0)], [1.5, Vector3(0.0, 0.0, 0.0)]],
			"thigh.R": [[0.0, Vector3(-82.0, 0.0, -2.0)], [0.7, Vector3(-40.0, 0.0, -1.0)], [1.5, Vector3(0.0, 0.0, 0.0)]],
			"shin.L": [[0.0, Vector3(84.0, 0.0, 0.0)], [0.7, Vector3(44.0, 0.0, 0.0)], [1.5, Vector3(0.0, 0.0, 0.0)]],
			"shin.R": [[0.0, Vector3(84.0, 0.0, 0.0)], [0.7, Vector3(44.0, 0.0, 0.0)], [1.5, Vector3(0.0, 0.0, 0.0)]],
			"foot.L": [[0.0, Vector3(-6.0, 0.0, 0.0)], [0.7, Vector3(-4.0, 0.0, 0.0)], [1.5, Vector3(0.0, 0.0, 0.0)]],
			"foot.R": [[0.0, Vector3(-6.0, 0.0, 0.0)], [0.7, Vector3(-4.0, 0.0, 0.0)], [1.5, Vector3(0.0, 0.0, 0.0)]],
			"spine": [[0.0, Vector3(10.0, 0.0, 0.0)], [0.7, Vector3(6.0, 0.0, 0.0)], [1.5, Vector3(0.0, 0.0, 0.0)]],
			"neck": [[0.0, Vector3(4.0, 0.0, 0.0)], [0.7, Vector3(2.0, 0.0, 0.0)], [1.5, Vector3(0.0, 0.0, 0.0)]],
			"head": [[0.0, Vector3(8.0, 0.0, 0.0)], [0.7, Vector3(4.0, 0.0, 0.0)], [1.5, Vector3(0.0, 0.0, 0.0)]],
			"upper_arm.L": [[0.0, Vector3(-26.0, 0.0, 8.0)], [0.7, Vector3(-14.0, 0.0, 4.0)], [1.5, Vector3(0.0, 0.0, 0.0)]],
			"upper_arm.R": [[0.0, Vector3(-26.0, 0.0, -8.0)], [0.7, Vector3(-14.0, 0.0, -4.0)], [1.5, Vector3(0.0, 0.0, 0.0)]],
			"fore_arm.L": [[0.0, Vector3(-48.0, 0.0, 0.0)], [0.7, Vector3(-22.0, 0.0, 0.0)], [1.5, Vector3(0.0, 0.0, 0.0)]],
			"fore_arm.R": [[0.0, Vector3(-48.0, 0.0, 0.0)], [0.7, Vector3(-22.0, 0.0, 0.0)], [1.5, Vector3(0.0, 0.0, 0.0)]],
		},
	},
	"wave": {
		"length": 1.6,
		"tracks": {
			"upper_arm.R": [[0.0, Vector3(-10.0, 0.0, -70.0)], [0.8, Vector3(-10.0, 0.0, -80.0)], [1.6, Vector3(-10.0, 0.0, -70.0)]],
			"fore_arm.R": [[0.0, Vector3(0.0, 0.0, -20.0)], [0.4, Vector3(0.0, 0.0, 25.0)], [0.8, Vector3(0.0, 0.0, -25.0)], [1.2, Vector3(0.0, 0.0, 25.0)], [1.6, Vector3(0.0, 0.0, -20.0)]],
			"hand.R": [[0.0, Vector3(0.0, 0.0, 10.0)], [0.8, Vector3(0.0, 0.0, -10.0)], [1.6, Vector3(0.0, 0.0, 10.0)]],
			"head": [[0.0, Vector3(0.0, 0.0, -3.0)], [0.8, Vector3(-2.0, 0.0, -5.0)], [1.6, Vector3(0.0, 0.0, -3.0)]],
			"upper_arm.L": [[0.0, Vector3(3.0, 0.0, 3.0)], [0.8, Vector3(5.0, 0.0, 4.0)], [1.6, Vector3(3.0, 0.0, 3.0)]],
		},
	},
	"talk": {
		"length": 1.2,
		"tracks": {
			"head": [[0.0, Vector3(3.0, 0.0, 0.0)], [0.4, Vector3(-3.0, 0.0, 2.0)], [0.8, Vector3(2.0, 0.0, -2.0)], [1.2, Vector3(3.0, 0.0, 0.0)]],
			"neck": [[0.0, Vector3(0.0, 0.0, 0.0)], [0.6, Vector3(1.5, 0.0, 0.0)], [1.2, Vector3(0.0, 0.0, 0.0)]],
			"chest": [[0.0, Vector3(0.0, 0.0, 0.0)], [0.6, Vector3(-2.0, 0.0, 1.5)], [1.2, Vector3(0.0, 0.0, 0.0)]],
			"fore_arm.R": [[0.0, Vector3(-20.0, 0.0, 0.0)], [0.4, Vector3(-40.0, 0.0, -10.0)], [0.8, Vector3(-25.0, 0.0, 0.0)], [1.2, Vector3(-20.0, 0.0, 0.0)]],
			"upper_arm.R": [[0.0, Vector3(6.0, 0.0, -4.0)], [0.6, Vector3(14.0, 0.0, -8.0)], [1.2, Vector3(6.0, 0.0, -4.0)]],
		},
	},
}

## The bones the `CLIPS` swing about their own X, on the assumption that they hang down their
## own Y. `bind()` checks that assumption on each rig rather than trusting it: a limb modelled
## in another pose (rigged Q carries its right forearm held out in front, so `LowerArm.R` and
## `Hand.R` point forward) has a different axis under the same name, and a swing about it
## would lift the hand towards the shoulder. Such a bone is held at its modelled pose in every
## clip and listed under `posed` in the report.
const HANGING_LIMBS: Array[String] = [
	"upper_arm.L", "upper_arm.R", "fore_arm.L", "fore_arm.R", "hand.L", "hand.R",
	"thigh.L", "thigh.R", "shin.L", "shin.R",
]
## How closely a hanging limb's rest direction has to follow skeleton −Y (cosine).
const HANGING_MIN_COS := 0.7

## The canonical bones that come in a left/right pair, by their stem (`upper_arm` is
## `upper_arm.L` and `upper_arm.R`). Their sides are decided by position (see `resolve_rig()`).
const SIDE_PAIRS: Array[String] = [
	"shoulder", "upper_arm", "fore_arm", "hand", "thigh", "shin", "foot",
]
## Below this length, a bone's side axis made perpendicular to the bone is too short to define
## a frame (the bone runs along the side axis, like a T-pose clavicle); such a bone keeps its
## own axes. No clip animates one.
const SEMANTIC_MIN_SIDE := 0.2

## Name the built library is registered under, so clips play as `char/idle`.
const LIBRARY_NAME := &"char"
## Samples per second when `adopt_authored_layers()` combines a model's own clips. The
## author's keys are at 24 per second; 30 is finer than that and matches the import rate.
const AUTHORED_SAMPLE_RATE := 30.0


## Every skeleton under `model_root`, in tree order.
static func skeletons_in(model_root: Node) -> Array[Skeleton3D]:
	var found: Array[Skeleton3D] = []
	for node in model_root.find_children("*", "Skeleton3D", true, false):
		var skeleton := node as Skeleton3D
		if skeleton != null:
			found.append(skeleton)
	return found


## Which of a rig's bones each canonical name resolved to, and which canonical names the rig
## cannot express. `resolved` maps canonical → the rig's own bone name.
##
## With `by_position`, which is what the clips need (`bind()`), a canonical pair is then put
## on the sides by where the two bones *are*: `.L` is the bone on the skeleton's −X side. A rig
## whose names say the opposite (the new protagonist, named anatomically, has `UpperArm_L` at
## +X) gets the pair swapped, and the stem is listed in `mirrored`, so a reader of the report
## sees `upper_arm.L → UpperArm_R` and why. Without it the names decide, which is what a
## retarget between two rigs needs: the source's left arm drives the target's left arm.
##
## `faces_negative_z` says the model looks down −Z (see the note at the top): "the −X side" is
## then the character's −X side, which is the skeleton's +X.
static func resolve_rig(
		skeleton: Skeleton3D, by_position: bool = false, faces_negative_z: bool = false
) -> Dictionary:
	var by_lower := {}
	var bones: Array[String] = []
	for index in skeleton.get_bone_count():
		var name := skeleton.get_bone_name(index)
		bones.append(name)
		by_lower[name.to_lower()] = name
	var resolved := {}
	var missing: Array[String] = []
	for canonical in BONE_ALIASES:
		var bone := _match(by_lower, canonical)
		if bone.is_empty():
			missing.append(canonical)
		else:
			resolved[canonical] = bone
	var mirrored: Array[String] = []
	for stem: String in SIDE_PAIRS:
		if not by_position:
			break
		var left := "%s.L" % stem
		var right := "%s.R" % stem
		if not resolved.has(left) or not resolved.has(right):
			continue
		var left_x := _character_x(
			skeleton.get_bone_global_rest(skeleton.find_bone(String(resolved[left]))).origin.x,
			faces_negative_z
		)
		var right_x := _character_x(
			skeleton.get_bone_global_rest(skeleton.find_bone(String(resolved[right]))).origin.x,
			faces_negative_z
		)
		if left_x > right_x:
			var swap: String = resolved[left]
			resolved[left] = resolved[right]
			resolved[right] = swap
			mirrored.append(stem)
	return {
		"skeleton": skeleton, "bones": bones, "resolved": resolved, "missing": missing,
		"mirrored": mirrored,
	}


## A skeleton-space x coordinate in the character's own frame (+Z forward).
static func _character_x(skeleton_x: float, faces_negative_z: bool) -> float:
	return -skeleton_x if faces_negative_z else skeleton_x


## The character's side axis in skeleton space: the axis the clips' X keys swing about.
static func side_axis(faces_negative_z: bool = false) -> Vector3:
	return Vector3.LEFT if faces_negative_z else Vector3.RIGHT


## The bone name on this rig for a canonical name, or "" when the rig does not have it.
## Exact names win. Failing that, Godot's `_2` suffix is tried: a glTF node whose name is
## already taken becomes `Name_2`, which is why the production protagonist's neck answers to
## `Neck_2` here and `Neck` in Blender, while rigged Q answers to `Neck` — Q was exported from
## a scene with nothing else called Neck in it.
static func _match(by_lower: Dictionary, canonical: String) -> String:
	var aliases: Array = BONE_ALIASES[canonical]
	for alias: String in aliases:
		var hit: Variant = by_lower.get(alias.to_lower())
		if hit != null:
			return String(hit)
	for alias: String in aliases:
		for suffix in range(2, 5):
			var hit: Variant = by_lower.get("%s_%d" % [alias.to_lower(), suffix])
			if hit != null:
				return String(hit)
	return ""


## Builds the four clips for one rig and registers them on `player` as `char/…`.
##
## `player.root_node` must be the model root, so that a track path of `"Skeleton3D:Spine"`
## means "this model's skeleton, this bone". Returns the report the caller can print:
## the resolved and missing bones, and the track count of each clip.
##
## `faces_negative_z` is for a model exported looking down −Z (see the note at the top of this
## file). It changes nothing for the +Z models, which is every caller that leaves it out.
##
## `profile` is the character's own way of carrying the clips (`CharacterMotionProfile`):
## replacement tracks, tempo, amplitude, posture and layers, applied at bind time.
## Null — every caller that leaves it out — writes the clips exactly as `CLIPS` has them.
static func bind(
		model_root: Node3D, player: AnimationPlayer, faces_negative_z: bool = false,
		profile: CharacterMotionProfile = null,
		extra_clips: Dictionary = {}
) -> Dictionary:
	var skeletons := skeletons_in(model_root)
	if skeletons.is_empty():
		return {
		"ok": false,
		"reason": "the model has no Skeleton3D",
		"resolved": {},
		"missing": [],
		"bones": [],
		"clips": {},
	}
	var skeleton := skeletons[0]
	if skeletons.size() > 1:
		push_warning(
			"%s has %d skeletons; binding the first (%s)."
			% [model_root.name, skeletons.size(), skeleton.name]
		)
	if player.get_parent() != model_root:
		# Track paths are resolved against the player's root node, so the player has to sit
		# inside the model for `..` to be the model and the skeleton path to be relative to it.
		push_warning("AnimationPlayer should be a child of the model root; binding anyway.")
	var rig := resolve_rig(skeleton, true, faces_negative_z)
	var skeleton_path := model_root.get_path_to(skeleton)
	var resolved: Dictionary = rig["resolved"]
	# Every canonical bone any clip animates, resolved on this rig: each clip writes all of
	# them, so switching clips never leaves a bone where the previous clip put it.
	var specs := CLIPS.merged(extra_clips)
	if profile != null:
		var invalid := profile.track_error(specs)
		if not invalid.is_empty():
			return {"ok": false, "reason": "%s: %s" % [profile.label, invalid]}
	var animated := _animated_bones(resolved, specs)
	var posed := posed_limbs(skeleton, resolved)
	# Each animated bone's semantic frame, as a turn about its own length (see
	# `semantic_frame()`), and how far that turn is: the twist the rig's local axes carry.
	var frames := {}
	var twists := {}
	for canonical: String in animated:
		var frame := semantic_frame(
			skeleton, skeleton.find_bone(String(resolved[canonical])), faces_negative_z
		)
		frames[canonical] = frame
		twists[canonical] = snappedf(rad_to_deg(frame.get_angle()), 0.1)
	# What a profile names that this rig does not animate: reported, never keyed, so a
	# profile cannot widen the set of joints that move.
	var ignored: Array[String] = []
	if profile != null:
		for canonical: String in profile.named_bones():
			if not animated.has(canonical) or posed.has(canonical):
				ignored.append(canonical)
	var library := AnimationLibrary.new()
	var clip_report := {}
	for clip_name: String in specs:
		var spec: Dictionary = specs[clip_name]
		var animation := Animation.new()
		var tempo := 1.0 if profile == null else profile.tempo_for(clip_name)
		animation.length = float(spec["length"]) * tempo
		# A non-looping clip stops on its last key; looping tracks close their cycle.
		var loops := bool(spec.get("loop", true))
		animation.loop_mode = Animation.LOOP_LINEAR if loops else Animation.LOOP_NONE
		var tracks: Dictionary = spec["tracks"]
		var used := 0
		var held := 0
		for canonical: String in animated:
			var bone := String(resolved[canonical])
			var rest := skeleton.get_bone_rest(skeleton.find_bone(bone)).basis.get_rotation_quaternion()
			var path := NodePath("%s:%s" % [String(skeleton_path), bone])
			var track := animation.add_track(Animation.TYPE_ROTATION_3D)
			animation.track_set_path(track, path)
			var keys: Array = []
			if not posed.has(canonical):
				keys = _profiled_keys(clip_name, spec, canonical, profile)
			if keys.is_empty():
				animation.rotation_track_insert_key(track, 0.0, rest)
				animation.rotation_track_insert_key(track, animation.length, rest)
				held += 1
				continue
			var frame: Quaternion = frames[canonical]
			for key: Array in keys:
				var offset := frame * offset_rotation(key[1]) * frame.inverse()
				animation.rotation_track_insert_key(
					track, float(key[0]) * tempo, (rest * offset).normalized()
				)
			used += 1
		library.add_animation(clip_name, animation)
		clip_report[clip_name] = {
			# Tracks that move a bone; `held` tracks pin the rest of the animated set at rest.
			"tracks": used,
			"requested": tracks.size(),
			"held": held,
			"length": animation.length,
			"loops": loops,
		}
	if player.has_animation_library(LIBRARY_NAME):
		player.remove_animation_library(LIBRARY_NAME)
	player.add_animation_library(LIBRARY_NAME, library)
	return {
		"ok": true,
		"faces": "-Z" if faces_negative_z else "+Z",
		"skeleton": skeleton.name,
		"bones": rig["bones"],
		"resolved": rig["resolved"],
		"missing": rig["missing"],
		"mirrored": rig["mirrored"],
		"posed": posed,
		"twist_degrees": twists,
		"clips": clip_report,
		"library": library,
		"profile": "" if profile == null else (
			profile.label if not profile.label.is_empty() else profile.resource_path
		),
		"profile_ignored": ignored,
	}


## The keys `bind()` writes for one bone of one clip, in the clip's own seconds (before the
## profile's tempo): `[[time, Vector3 degrees], ...]`, or empty when the bone is held at rest.
##
## Without a profile these are the `CLIPS` keys, unchanged. With one, every key time of the
## chosen track (authored or fallback) and of the profile's layer is kept, plus both ends, and at each
## the offset is `amplitude × clip(t) + layer(t) + posture × weight(t)` — linear between
## keys, which is what the rotation track does between them anyway.
static func _profiled_keys(
		clip_name: String, spec: Dictionary, canonical: String, profile: CharacterMotionProfile
) -> Array:
	return CharacterAnimationAuthored.profiled_keys(clip_name, spec, canonical, profile)


static func offset_rotation(degrees: Vector3) -> Quaternion:
	return Quaternion.from_euler(
		Vector3(deg_to_rad(degrees.x), deg_to_rad(degrees.y), deg_to_rad(degrees.z))
	)


static func semantic_frame(
		skeleton: Skeleton3D, index: int, faces_negative_z: bool = false
) -> Quaternion:
	var global := skeleton.get_bone_global_rest(index).basis.orthonormalized()
	var along := global.y.normalized()
	var axis := side_axis(faces_negative_z)
	var side := axis - along * along.dot(axis)
	if side.length() < SEMANTIC_MIN_SIDE:
		return Quaternion.IDENTITY
	side = side.normalized()
	var semantic := Basis(side, along, side.cross(along))
	return (global.inverse() * semantic).get_rotation_quaternion().normalized()


static func posed_limbs(skeleton: Skeleton3D, resolved: Dictionary) -> Array[String]:
	return CharacterAnimationAuthored.posed_limbs(skeleton, resolved)


static func _animated_bones(resolved: Dictionary, specs: Dictionary = CLIPS) -> Array[String]:
	return CharacterAnimationAuthored.animated_bones(resolved, specs)


## Rebuilds the bound clip `clip_name` from clips the model's author embedded in the file.
##
## Some models arrive with their own motion: substitute teacher N carries four five-second
## loops made in Blender (breathing, a nervous shift of weight, a small movement of the right
## hand, a slight turn of the head), each moving a different part of the body on the same
## key times. They are layers of one idle rather than four idles, so this plays them
## together: on every bone, each layer's rotation away from rest is applied in turn,
## `rest * delta_1 * delta_2 ...`. Nothing is invented and nothing is retargeted — the keys
## are the author's, on the skeleton they were made for, sampled at `AUTHORED_SAMPLE_RATE`.
##
## The result replaces `clip_name` in the bound library, so the state machine plays it
## exactly where it played the procedural clip. Like every bound clip it writes all the bones
## the other clips animate (the ones no layer moves are held at rest), so leaving a walk for
## this idle puts the arms and legs back where they belong instead of where the walk left
## them. An optional profile applies standing calibration and scales the native duration
## by its tempo; it does not multiply native gestures by procedural amplitude/layers again.
## Call it after `bind()`. With `ok` false the existing clip stays and the reason is returned.
static func adopt_authored_layers(
		model_root: Node3D, player: AnimationPlayer, clip_name: String,
		layer_names: PackedStringArray, profile: CharacterMotionProfile = null,
		faces_negative_z: bool = false
) -> Dictionary:
	return CharacterAnimationAuthored.adopt_authored_layers(
		model_root, player, clip_name, layer_names, profile, faces_negative_z
	)


static func complete_pose_resets(model_root: Node3D, player: AnimationPlayer) -> void:
	CharacterAnimationAuthored.complete_pose_resets(model_root, player)


static func _authored_player(model_root: Node, player: AnimationPlayer) -> AnimationPlayer:
	return CharacterAnimationAuthored.authored_player(model_root, player)


static func play(player: AnimationPlayer, clip_name: String, blend: float = -1.0) -> bool:
	var full := "%s/%s" % [String(LIBRARY_NAME), clip_name]
	if not player.has_animation(full):
		push_error("CharacterAnimation: '%s' is not bound on this player." % full)
		return false
	player.play(full, blend)
	return true


static func describe(report: Dictionary) -> String:
	return CharacterAnimationAuthored.describe(report)
