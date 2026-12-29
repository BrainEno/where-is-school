class_name CheckDifficultyTier
extends RefCounted
## Disco-style skill check difficulty classification, exact 2d6 probability math,
## critical roll detection, and presentation descriptors.
##
## Keeps every numeric threshold, odds band, and margin descriptor in one pure-logic
## leaf module so choice previews, dice overlays, narrative stream cards, and audio
## cues never drift on what counts as "Formidable", "Critical Success", or "Narrow".

enum Tier {
	TRIVIAL,
	EASY,
	MEDIUM,
	CHALLENGING,
	FORMIDABLE,
	LEGENDARY,
	HEROIC,
	GODLY,
	IMPOSSIBLE,
}

enum CritKind {
	NONE,
	CRITICAL_SUCCESS,
	CRITICAL_FAILURE,
}

enum OddsBand {
	GUARANTEED,
	HIGH,
	EVEN,
	RISKY,
	LONG_SHOT,
	IMPOSSIBLE_ODDS,
}

const TOTAL_2D6_OUTCOMES := 36
## Exact 2d6 cumulative tail counts for needed sum in 2..12.
const TAIL_COUNTS_2D6: Dictionary = {
	2: 36,
	3: 35,
	4: 33,
	5: 30,
	6: 26,
	7: 21,
	8: 15,
	9: 10,
	10: 6,
	11: 3,
	12: 1,
}

const TIER_KEYS: Dictionary = {
	Tier.TRIVIAL: "trivial",
	Tier.EASY: "easy",
	Tier.MEDIUM: "medium",
	Tier.CHALLENGING: "challenging",
	Tier.FORMIDABLE: "formidable",
	Tier.LEGENDARY: "legendary",
	Tier.HEROIC: "heroic",
	Tier.GODLY: "godly",
	Tier.IMPOSSIBLE: "impossible",
}

const TIER_LABELS: Dictionary = {
	Tier.TRIVIAL: "Trivial",
	Tier.EASY: "Easy",
	Tier.MEDIUM: "Medium",
	Tier.CHALLENGING: "Challenging",
	Tier.FORMIDABLE: "Formidable",
	Tier.LEGENDARY: "Legendary",
	Tier.HEROIC: "Heroic",
	Tier.GODLY: "Godly",
	Tier.IMPOSSIBLE: "Impossible",
}

const TIER_SHORT_LABELS: Dictionary = {
	Tier.TRIVIAL: "TRIV",
	Tier.EASY: "EASY",
	Tier.MEDIUM: "MED",
	Tier.CHALLENGING: "CHAL",
	Tier.FORMIDABLE: "FORM",
	Tier.LEGENDARY: "LEGD",
	Tier.HEROIC: "HERO",
	Tier.GODLY: "GODL",
	Tier.IMPOSSIBLE: "IMPS",
}


## Classifies raw difficulty (1..30) into the nine Disco-style tiers.
static func classify_difficulty(difficulty: int) -> Tier:
	var d := clampi(difficulty, CheckResolver.MIN_DIFFICULTY, CheckResolver.MAX_DIFFICULTY)
	if d <= 6:
		return Tier.TRIVIAL
	if d <= 8:
		return Tier.EASY
	if d <= 10:
		return Tier.MEDIUM
	if d <= 12:
		return Tier.CHALLENGING
	if d <= 14:
		return Tier.FORMIDABLE
	if d <= 16:
		return Tier.LEGENDARY
	if d <= 18:
		return Tier.HEROIC
	if d <= 20:
		return Tier.GODLY
	return Tier.IMPOSSIBLE


static func tier_key(tier: Tier) -> String:
	return String(TIER_KEYS.get(tier, "medium"))


static func tier_label(tier: Tier) -> String:
	var key := "check.tier.%s" % tier_key(tier)
	if L10n.has_key(key):
		return L10n.t(key)
	return String(TIER_LABELS.get(tier, "Medium"))


static func tier_short_label(tier: Tier) -> String:
	var key := "check.tier_short.%s" % tier_key(tier)
	if L10n.has_key(key):
		return L10n.t(key)
	return String(TIER_SHORT_LABELS.get(tier, "MED"))


static func check_type_tag(check_type: String) -> String:
	var clean := check_type.strip_edges().to_lower()
	var key := "check.type.generic"
	var fallback := "CHECK"
	match clean:
		"white":
			key = "check.type.white"
			fallback = "WHITE"
		"red":
			key = "check.type.red"
			fallback = "RED"
		"passive":
			key = "check.type.passive"
			fallback = "PASSIVE"
		_:
			if not clean.is_empty():
				fallback = clean.to_upper()
	if L10n.has_key(key):
		return L10n.t(key)
	return fallback


static func tier_color(tier: Tier) -> Color:
	match tier:
		Tier.TRIVIAL, Tier.EASY:
			return Palette.STREAM_CHECK_PASS
		Tier.MEDIUM:
			return Palette.STREAM_WHITE_CHECK
		Tier.CHALLENGING, Tier.FORMIDABLE:
			return Palette.WARN
		Tier.LEGENDARY, Tier.HEROIC:
			return Palette.EMBER
		Tier.GODLY, Tier.IMPOSSIBLE:
			return Palette.STREAM_RED_CHECK
		_:
			return Palette.NOTEBOOK_MUTED


## Returns the exact minimum 2d6 sum required to pass.
static func needed_roll(ability_value: int, difficulty: int, modifier: int = 0) -> int:
	var safe_diff := clampi(difficulty, CheckResolver.MIN_DIFFICULTY, CheckResolver.MAX_DIFFICULTY)
	return safe_diff - ability_value - modifier


## Returns the number of winning combinations out of 36 for standard 2d6.
static func winning_outcomes_2d6(ability_value: int, difficulty: int, modifier: int = 0) -> int:
	var needed := needed_roll(ability_value, difficulty, modifier)
	if needed <= 2:
		return TOTAL_2D6_OUTCOMES
	if needed > 12:
		return 0
	return int(TAIL_COUNTS_2D6.get(needed, 0))


## Exact 2d6 success probability in [0.0, 1.0].
static func exact_probability(ability_value: int, difficulty: int, modifier: int = 0) -> float:
	return float(winning_outcomes_2d6(ability_value, difficulty, modifier)) / float(
		TOTAL_2D6_OUTCOMES
	)


## Exact integer percentage (0..100), consistent with CheckResolver.probability_percent.
static func exact_percent(ability_value: int, difficulty: int, modifier: int = 0) -> int:
	return roundi(exact_probability(ability_value, difficulty, modifier) * 100.0)


## Exact probability when natural double-sixes (6+6) always succeed and snake-eyes (1+1)
## always fail (Disco rule variant, useful for previewing dramatic edge odds).
static func disco_crit_adjusted_percent(
	ability_value: int, difficulty: int, modifier: int = 0
) -> int:
	var needed := needed_roll(ability_value, difficulty, modifier)
	var wins := 0
	for d1 in range(1, 7):
		for d2 in range(1, 7):
			if d1 == 6 and d2 == 6:
				wins += 1
			elif d1 == 1 and d2 == 1:
				continue
			elif d1 + d2 >= needed:
				wins += 1
	return roundi(float(wins) * 100.0 / float(TOTAL_2D6_OUTCOMES))


## Detects critical success ([6, 6]) or critical failure ([1, 1]) from a dice array.
static func detect_crit(faces: Array) -> CritKind:
	if faces.size() != 2:
		return CritKind.NONE
	var d1 := int(faces[0])
	var d2 := int(faces[1])
	if d1 == 6 and d2 == 6:
		return CritKind.CRITICAL_SUCCESS
	if d1 == 1 and d2 == 1:
		return CritKind.CRITICAL_FAILURE
	return CritKind.NONE


static func detect_crit_from_result(result: Dictionary) -> CritKind:
	var raw_faces: Variant = result.get("dice", [])
	if not (raw_faces is Array):
		return CritKind.NONE
	var crit := detect_crit(raw_faces as Array)
	if crit == CritKind.NONE or not result.has("success"):
		return crit
	var succeeded := bool(result.get("success", false))
	if crit == CritKind.CRITICAL_SUCCESS and not succeeded:
		return CritKind.NONE
	if crit == CritKind.CRITICAL_FAILURE and succeeded:
		return CritKind.NONE
	return crit


static func crit_label(crit: CritKind) -> String:
	match crit:
		CritKind.CRITICAL_SUCCESS:
			if L10n.has_key("check.crit_success"):
				return L10n.t("check.crit_success")
			return "CRITICAL SUCCESS"
		CritKind.CRITICAL_FAILURE:
			if L10n.has_key("check.crit_failure"):
				return L10n.t("check.crit_failure")
			return "CRITICAL FAILURE"
		_:
			return ""


static func crit_color(crit: CritKind) -> Color:
	match crit:
		CritKind.CRITICAL_SUCCESS:
			return Palette.CRIT_GOLD
		CritKind.CRITICAL_FAILURE:
			return Palette.CRIT_CRIMSON
		_:
			return Palette.NOTEBOOK_MUTED


static func classify_odds_band(percent: int) -> OddsBand:
	if percent >= 97:
		return OddsBand.GUARANTEED
	if percent >= 72:
		return OddsBand.HIGH
	if percent >= 42:
		return OddsBand.EVEN
	if percent >= 17:
		return OddsBand.RISKY
	if percent > 0:
		return OddsBand.LONG_SHOT
	return OddsBand.IMPOSSIBLE_ODDS


static func odds_color(percent: int) -> Color:
	match classify_odds_band(percent):
		OddsBand.GUARANTEED, OddsBand.HIGH:
			return Palette.STREAM_CHECK_PASS
		OddsBand.EVEN:
			return Palette.STREAM_WHITE_CHECK
		OddsBand.RISKY:
			return Palette.WARN
		OddsBand.LONG_SHOT, OddsBand.IMPOSSIBLE_ODDS:
			return Palette.STREAM_CHECK_FAIL
		_:
			return Palette.NOTEBOOK_MUTED


## Describes how close or decisive a resolved check was from its margin (total - difficulty).
static func margin_descriptor(margin: int, success: bool, crit: CritKind = CritKind.NONE) -> String:
	if crit == CritKind.CRITICAL_SUCCESS:
		return "boxcars"
	if crit == CritKind.CRITICAL_FAILURE:
		return "snake_eyes"
	if success:
		if margin <= 0:
			return "barely_passed"
		if margin <= 2:
			return "clean_pass"
		return "decisive_pass"
	if margin >= -1:
		return "near_miss"
	if margin >= -3:
		return "clear_miss"
	return "crushing_miss"


## Computes a complete structured profile dictionary for UI, telemetry, and tests.
static func build_profile(
	ability_value: int, difficulty: int, modifier: int = 0
) -> Dictionary:
	var tier := classify_difficulty(difficulty)
	var needed := needed_roll(ability_value, difficulty, modifier)
	var winning := winning_outcomes_2d6(ability_value, difficulty, modifier)
	var percent := exact_percent(ability_value, difficulty, modifier)
	return {
		"difficulty": clampi(difficulty, CheckResolver.MIN_DIFFICULTY, CheckResolver.MAX_DIFFICULTY),
		"tier": tier,
		"tier_key": tier_key(tier),
		"tier_label": tier_label(tier),
		"tier_short": tier_short_label(tier),
		"needed_roll": needed,
		"winning_outcomes": winning,
		"total_outcomes": TOTAL_2D6_OUTCOMES,
		"percent": percent,
		"disco_percent": disco_crit_adjusted_percent(ability_value, difficulty, modifier),
		"odds_band": classify_odds_band(percent),
		"tier_color": tier_color(tier),
		"odds_color": odds_color(percent),
	}


## Formats a compact localized preview tag suitable for dialogue choice badges:
## e.g. "[WHITE | Scrutiny | MED 72%]" or "[白检 | 审视 | 中等 72% +2]"
static func format_compact_tag(
	check_type: String,
	ability_label: String,
	difficulty: int,
	percent: int,
	modifier: int = 0
) -> String:
	var kind_tag := check_type_tag(check_type)
	var tier := classify_difficulty(difficulty)
	var mod_part := ""
	if modifier > 0:
		mod_part = " +%d" % modifier
	elif modifier < 0:
		mod_part = " -%d" % absi(modifier)
	return "[%s | %s | %s %d%%%s]" % [
		kind_tag,
		ability_label,
		tier_short_label(tier),
		clampi(percent, 0, 100),
		mod_part,
	]
