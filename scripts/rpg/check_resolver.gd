class_name CheckResolver
extends RefCounted
## The one dice core both visible and hidden checks go through.
##
## Rules are deliberately small enough to explain in one line:
##
##     2d6 + ability value + situational modifier  >=  difficulty  -> success
##
## The formula and every difficulty in the content are **provisional**: they are
## an engineering proposal for playtesting, not an owner decision. Keeping it in
## one place is what makes it cheap to retune later.
##
## Three properties matter more than the numbers:
##
## - **One code path.** A visible check (the player picked an inner voice) and a
##   hidden check (a voice speaks up on its own) differ only in whether the result
##   is shown. They cannot drift into two different systems.
## - **The dice are a function of the run and the check, not of the moment.** The
##   faces come from `hash(session seed, key)`, so the same check always falls the
##   same way inside one session. Reloading a scene or clicking the same option
##   again cannot reroll it, which is exactly the exploit a plain `randi()` invites.
## - **Testable without the engine's clock.** `session_seed` is injected, so a test
##   fixes it, computes what the dice must be and asserts the whole result.
##
## The resolver knows nothing about content, UI, or story flags: callers pass the
## ability value, the difficulty and the situational modifier they already worked
## out. That keeps it usable from the dialogue runtime, from a passive-ability
## trigger, and from a unit test that has no scene at all.

## Two six-sided dice. Kept in constants so the maths can be read in one place.
const DICE_COUNT := 2
const DIE_FACES := 6
## Smallest and largest a roll can be before modifiers. 2d6 is a bell curve, so
## most results sit near 7; difficulties are tuned against that, not against d20.
const MIN_TOTAL := DICE_COUNT
const MAX_TOTAL := DICE_COUNT * DIE_FACES
## Content validation refuses values outside this range; the resolver clamps, so a
## hand-edited file can never produce a negative difficulty or a 0-face roll.
const MIN_DIFFICULTY := 1
const MAX_DIFFICULTY := 30

## The seed of this play session. Injected by whoever owns the resolver.
var _session_seed: int = 0
## Test/debug overrides: never written to saves.
var _forced_outcome: String = "none" # "none", "success", "failure"
var _forced_dice: Array[int] = []

## Process-wide Debug Mode overrides (used by DebugNarrative; never persisted).
static var _global_forced_outcome: String = "none"
static var _global_forced_dice: Array[int] = []


static func set_global_forced_outcome(mode: String) -> void:
	var clean := mode.strip_edges().to_lower()
	_global_forced_outcome = clean if clean in ["success", "failure"] else "none"


static func get_global_forced_outcome() -> String:
	return _global_forced_outcome


static func set_global_forced_dice(faces: Array[int]) -> void:
	_global_forced_dice.clear()
	for f in faces:
		_global_forced_dice.append(clampi(int(f), 1, DIE_FACES))


static func get_global_forced_dice() -> Array[int]:
	return _global_forced_dice.duplicate()


static func clear_global_overrides() -> void:
	_global_forced_outcome = "none"
	_global_forced_dice.clear()


static func has_global_overrides() -> bool:
	return _global_forced_outcome != "none" or not _global_forced_dice.is_empty()


func _init(session_seed: int = 0) -> void:
	_session_seed = session_seed


func get_session_seed() -> int:
	return _session_seed


func set_session_seed(session_seed: int) -> void:
	_session_seed = session_seed


## Injects fixed dice faces (e.g. [6, 6] or [1, 1]) for deterministic tests or Debug Mode.
func set_forced_dice(faces: Array[int]) -> void:
	_forced_dice.clear()
	for f in faces:
		_forced_dice.append(clampi(int(f), 1, DIE_FACES))


func get_forced_dice() -> Array[int]:
	return _forced_dice.duplicate()


## Forces every subsequent roll to succeed or fail ("success", "failure", or "none").
func set_forced_outcome(mode: String) -> void:
	var clean := mode.strip_edges().to_lower()
	_forced_outcome = clean if clean in ["success", "failure"] else "none"


func get_forced_outcome() -> String:
	return _forced_outcome


func clear_overrides() -> void:
	_forced_outcome = "none"
	_forced_dice.clear()


func has_overrides() -> bool:
	return _forced_outcome != "none" or not _forced_dice.is_empty()


## The individual faces a given check shows in this session. Exposed so a test
## can predict the outcome instead of looping until the roll happens to be
## interesting.
func faces_for(key: String) -> Array[int]:
	if _forced_dice.size() == DICE_COUNT:
		return _forced_dice.duplicate()
	if _global_forced_dice.size() == DICE_COUNT:
		return _global_forced_dice.duplicate()
	var rng := RandomNumberGenerator.new()
	rng.seed = hash("%d|%s" % [_session_seed, key])
	var faces: Array[int] = []
	for _index in DICE_COUNT:
		faces.append(rng.randi_range(1, DIE_FACES))
	return faces


## The sum a given check shows in this session: 2..12.
func dice_total_for(key: String) -> int:
	var total := 0
	for face in faces_for(key):
		total += face
	return total


## Rolls one check and returns the whole result as data, not as a boolean: the
## presentation layer needs the numbers the player saw, and the content layer
## needs to know which branch to take.
##
## `die` keeps the meaning "the number the dice produced" (the 2d6 sum) so the
## overlay, the record flags and the tests read the same field for the total.
## Modifiers may be negative (a distracting noise, a punished memory).
func roll(
	ability_id: StringName,
	ability_value: int,
	difficulty: int,
	modifier: int = 0,
	key: String = "",
	modifier_sources: Array = []
) -> Dictionary:
	var safe_difficulty := clampi(difficulty, MIN_DIFFICULTY, MAX_DIFFICULTY)
	var faces := faces_for(key)
	var die := 0
	for face in faces:
		die += face
	var total := die + ability_value + modifier
	var success := total >= safe_difficulty
	var forced := false
	var effective_outcome := _forced_outcome if _forced_outcome != "none" else _global_forced_outcome
	if effective_outcome == "success":
		if not success:
			faces = [DIE_FACES, DIE_FACES]
			die = MAX_TOTAL
			total = die + ability_value + modifier
		success = true
		forced = true
	elif effective_outcome == "failure":
		if success:
			faces = [1, 1]
			die = MIN_TOTAL
			total = die + ability_value + modifier
		success = false
		forced = true
	elif _forced_dice.size() == DICE_COUNT or _global_forced_dice.size() == DICE_COUNT:
		forced = true
	return {
		"ability": ability_id,
		"ability_value": ability_value,
		"dice": faces,
		"die": die,
		"die_faces": DIE_FACES,
		"dice_count": DICE_COUNT,
		"modifier": modifier,
		"modifier_sources": modifier_sources.duplicate(true),
		"total": total,
		"difficulty": safe_difficulty,
		"margin": total - safe_difficulty,
		"success": success,
		"chance_percent": probability_percent(ability_value, safe_difficulty, modifier),
		"forced": forced,
		"key": key,
	}


## Exact 2d6 success probability as an integer percentage (0..100).
static func probability_percent(ability_value: int, difficulty: int, modifier: int = 0) -> int:
	var needed := clampi(difficulty, MIN_DIFFICULTY, MAX_DIFFICULTY) - ability_value - modifier
	if needed <= MIN_TOTAL:
		return 100
	if needed > MAX_TOTAL:
		return 0
	var winning := 0
	var total_outcomes := DIE_FACES * DIE_FACES
	for d1 in range(1, DIE_FACES + 1):
		for d2 in range(1, DIE_FACES + 1):
			if d1 + d2 >= needed:
				winning += 1
	return roundi(float(winning) * 100.0 / float(total_outcomes))


## Resolves canonical Disco-inspired check type ("passive", "white", or "red") from a check block.
static func resolve_check_type(check: Dictionary) -> String:
	var explicit := String(check.get("check_type", "")).strip_edges().to_lower()
	if explicit in ["passive", "white", "red"]:
		return explicit
	if String(check.get("kind", "visible")) == "hidden":
		return "passive"
	if bool(check.get("repeatable", false)):
		return "white"
	return "red"


## Rebuilds a result dictionary from a recorded one, so re-entering a check that
## already happened reports the same dice instead of pretending to roll again. The
## `reused` flag is what the panel uses to avoid showing a second animation.
static func reuse(recorded: Dictionary) -> Dictionary:
	var copy := recorded.duplicate()
	copy["reused"] = true
	return copy


## Sums the situational modifier a check declares (a list of flag/value pairs).
## Missing flags contribute nothing, so content can gate a bonus on something the
## player may never have done.
static func modifier_breakdown(modifier_table: Array, flag_lookup: Callable) -> Array[Dictionary]:
	var active: Array[Dictionary] = []
	var seen: Dictionary = {}
	for entry: Variant in modifier_table:
		if not (entry is Dictionary):
			continue
		var data: Dictionary = entry
		var raw_flag: Variant = data.get("flag", "")
		if not (raw_flag is String or raw_flag is StringName):
			continue
		var flag_text := String(raw_flag)
		if flag_text.is_empty() or seen.has(flag_text):
			continue
		var raw_value: Variant = data.get("value", 0)
		var value := 0
		if raw_value is int:
			value = int(raw_value)
		elif raw_value is float:
			var number := float(raw_value)
			if not is_finite(number) or number != floorf(number):
				continue
			value = int(number)
		else:
			continue
		if value == 0:
			continue
		if flag_lookup.call(StringName(flag_text), false) == true:
			seen[flag_text] = true
			active.append({"flag": flag_text, "value": value})
	return active


static func modifier_sum(breakdown: Array) -> int:
	var total := 0
	for entry: Variant in breakdown:
		if entry is Dictionary:
			total += int((entry as Dictionary).get("value", 0))
	return total


static func modifier_for(modifier_table: Array, flag_lookup: Callable) -> int:
	return modifier_sum(modifier_breakdown(modifier_table, flag_lookup))


static func is_valid_difficulty(value: int) -> bool:
	return value >= MIN_DIFFICULTY and value <= MAX_DIFFICULTY


## One readable line for logs and failure reports:
## "scrutiny 3 + 2d6 (4+6) 10 + 0 = 13 vs 9 (success)".
static func describe(result: Dictionary) -> String:
	var faces: Array = result.get("dice", [])
	var face_text := ""
	for index in faces.size():
		face_text += ("+" if index > 0 else "") + str(int(faces[index]))
	var roll_text := "%dd%d" % [
		int(result.get("dice_count", DICE_COUNT)), int(result.get("die_faces", DIE_FACES))
	]
	if not face_text.is_empty():
		roll_text += " (%s)" % face_text
	return "%s %d + %s %d %s%d = %d vs %d (%s)" % [
		String(result.get("ability", "")),
		int(result.get("ability_value", 0)),
		roll_text,
		int(result.get("die", 0)),
		"+" if int(result.get("modifier", 0)) >= 0 else "-",
		absi(int(result.get("modifier", 0))),
		int(result.get("total", 0)),
		int(result.get("difficulty", 0)),
		"success" if result.get("success", false) == true else "failure",
	]
