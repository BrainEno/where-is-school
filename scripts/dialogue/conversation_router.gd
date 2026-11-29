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
		# The doodle question: one look at Q's desk unlocks it, and Q answers it
		# exactly once (`q_doodle_told` retires it). The `false` requirement matches
		# an absent flag: unset means "not told yet".
		{
			"conversation": &"q_doodle",
			"requires": {StoryFlags.Q_DESK_SEEN: true, StoryFlags.Q_DOODLE_TOLD: false},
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
	# looking too closely. One conversation, no state of his own beyond having been asked.
	&"student": [{"conversation": &"student", "requires": {}}],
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
		# An absent flag counts as false, so a rule may ask for "not told yet"
		# (`{flag: false}`) without the snapshot having to carry every flag.
		if flags.get(flag, false) != requires[flag]:
			return false
	return true


static func has_route(route_id: StringName) -> bool:
	return ROUTES.has(route_id)
