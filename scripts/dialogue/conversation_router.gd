class_name ConversationRouter
extends RefCounted
## Picks which conversation an NPC anchor should play, from story flags.
##
## This is a lookup table, not a quest system: rules are ordered, the first match
## wins, and an empty `requires` map is the fallback. Keeping it declarative means
## the routing can be tested without instantiating a scene.

const ROUTES: Dictionary = {
	# Q: the opening conversation happens automatically; later visits change tone.
	&"q": [
		{
			"conversation": &"q_after_dismissal",
			"requires": {StoryFlags.CLASS_DISMISSED: true},
		},
		{
			"conversation": &"q_studying",
			"requires": {StoryFlags.TEXTBOOK_MISSING: true, StoryFlags.Q_BOOK_TALK_DONE: true},
		},
		{
			"conversation": &"q_after_bag",
			"requires": {StoryFlags.TEXTBOOK_MISSING: true},
		},
		# The waiting phase after Q's talk, before the second bell: the imagined lesson
		# is settled (played or skipped) and the bell has not rung. `BELL_RUNG: false`
		# reads an absent flag as false (see `matches`), which is exactly a run still
		# waiting. A bag searched earlier still wins through the rules above, and after
		# the bell this falls through to the studying response.
		{
			"conversation": &"q_waiting",
			"requires": {
				StoryFlags.MET_Q: true,
				StoryFlags.EXPECTATION_PLAYED: true,
				StoryFlags.BELL_RUNG: false,
			},
		},
		{
			"conversation": &"q_waiting",
			"requires": {
				StoryFlags.MET_Q: true,
				StoryFlags.EXPECTATION_SKIPPED: true,
				StoryFlags.BELL_RUNG: false,
			},
		},
		# MET_Q is set on the first line, but interaction stays locked until the
		# conversation ends. Legal checkpoints are after that beat, never mid-line.
		# Keep the older flag/save contract; bag and dismissal still win above it.
		{
			"conversation": &"q_studying",
			"requires": {StoryFlags.MET_Q: true},
		},
		{
			"conversation": &"q_wake",
			"requires": {},
		},
	],
	# N only speaks once, from the front of the room.
	&"n": [
		{
			"conversation": &"n_class",
			"requires": {},
		},
	],
	# Before dismissal it is only looked at. A steady first look leaves a new action
	# available at the open edge; after a landing the ordinary interaction is a look.
	&"classroom_curtain": [
		{
			"conversation": &"classroom_curtain_step",
			"requires": {StoryFlags.CURTAIN_DRAWN: true, StoryFlags.CURTAIN_EDGE_HELD: true},
		},
		{
			"conversation": &"classroom_curtain_drawn",
			"requires": {StoryFlags.CURTAIN_DRAWN: true},
		},
		{
			"conversation": &"classroom_curtain",
			"requires": {StoryFlags.CLASS_DISMISSED: true},
		},
		{
			"conversation": &"classroom_curtain_lesson",
			"requires": {},
		},
	],
	# Outside the school the routes are things, not people: a wall, a notice, a
	# staircase. Same table, same rules.
	# The companion only ever says one thing when asked along, and it is not advice.
	&"q_ask_along": [{"conversation": &"q_ask_along", "requires": {}}],
	# Talking to Q on the walk: the interactable only exists while Q is with the
	# player outside the classroom, so the first exchange after joining is the
	# longer one and every later talk is the shorter, familiar loop.
	&"q_talk": [
		{
			"conversation": &"q_walk_talk_again",
			"requires": {StoryFlags.Q_WALK_TALK_DONE: true},
		},
		{"conversation": &"q_walk_talk", "requires": {}},
	],
	# The walkway's optional activities. They are conversations rather than plain
	# inspections because Q has something to say in them when it is there, and the
	# `conditions` on those lines are content, not a special case in code.
	&"corridor_speaker": [{"conversation": &"corridor_speaker", "requires": {}}],
	&"corridor_trolley": [{"conversation": &"corridor_trolley", "requires": {}}],
	&"corridor_wait": [{"conversation": &"corridor_wait", "requires": {}}],
	&"corridor_directory_tab": [{"conversation": &"corridor_directory_tab", "requires": {}}],
	&"street_wall": [{"conversation": &"street_wall", "requires": {}}],
	# The classmate at the last desk is a witness, not a quest giver: he is the one who
	# stayed and has been counting the empty desks, and what he offers is a habit of not
	# looking too closely. After N dismisses the class he has a second, quieter exchange
	# (`student_after_lesson`); the lesson conversation's "class has started" ending
	# would be stage-wrong by then. No state of his own beyond having been asked.
	&"student": [
		{
			"conversation": &"student_after_lesson",
			"requires": {StoryFlags.CLASS_DISMISSED: true},
		},
		{"conversation": &"student", "requires": {}},
	],
	&"street_notice": [{"conversation": &"street_notice", "requires": {}}],
	&"residential_stair": [{"conversation": &"residential_stair", "requires": {}}],
	# The yard's two attempts are conversations with a choice (and then a check), not
	# inspections: the player has to commit to an approach before dice are involved.
	&"pg_shed": [{"conversation": &"pg_shed", "requires": {}}],
	&"pg_ball": [{"conversation": &"pg_ball", "requires": {}}],
	# The door never rolls: the adjacent registration slide plays an authored check.
	&"align_archive": [{"conversation": &"align_archive", "requires": {}}],
	&"align_plan_room": [{"conversation": &"align_plan_room", "requires": {}}],
	&"align_projection_room": [{"conversation": &"align_projection_room", "requires": {}}],
	&"align_computer_room": [{"conversation": &"align_computer_room", "requires": {}}],
	&"align_vacant_office": [{"conversation": &"align_vacant_office", "requires": {}}],
	&"align_principal_office": [{"conversation": &"align_principal_office", "requires": {}}],
	# The animal is met, not summoned: the first visit is the discovery, every
	# later visit is a shorter look. Neither one explains what it is.
	&"green_animal": [
		{
			"conversation": &"animal_again",
			"requires": {StoryFlags.ANIMAL_SEEN: true},
		},
		{
			"conversation": &"animal_sighting",
			"requires": {},
		},
	],
}


## Returns an empty StringName when the anchor has no rule at all.
static func select(route_id: StringName, flags: Dictionary) -> StringName:
	var rules: Variant = ROUTES.get(route_id, null)
	if not (rules is Array):
		return &""
	for rule: Variant in (rules as Array):
		if not (rule is Dictionary):
			continue
		var rule_data: Dictionary = rule
		if matches(rule_data.get("requires", {}), flags):
			return StringName(String(rule_data.get("conversation", "")))
	return &""


static func matches(requires: Dictionary, flags: Dictionary) -> bool:
	for flag: Variant in requires.keys():
		var wanted: Variant = requires[flag]
		var actual: Variant = flags.get(flag, null)
		# A boolean requirement reads an absent flag as false. Flags are only written
		# when they happen (a few, like `q_first_talk_done`, are written false once),
		# so `{bell_rung: false}` must match a run where the bell has not rung yet -
		# which is how the waiting phase's route asks for "before the bell". Positive
		# requirements are unchanged: absent still fails to match `true`.
		if actual == null and typeof(wanted) == TYPE_BOOL:
			actual = false
		if actual != wanted:
			return false
	return true


static func has_route(route_id: StringName) -> bool:
	return ROUTES.has(route_id)
