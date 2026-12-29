extends SceneTree
## Headless tests for CheckDifficultyTier and ChoiceCheckPreview, including
## live DialogueRuntime.get_current_choices() preview annotation.

var _failures: Array[String] = []


func _assert(cond: bool, msg: String) -> void:
	if not cond:
		_failures.append(msg)
		push_error("FAIL: " + msg)


func _initialize() -> void:
	call_deferred("_run")


func _run() -> void:
	_test_difficulty_tiers_and_math()
	_test_crit_and_margin_descriptors()
	_test_choice_check_preview_lookahead()
	_test_hidden_check_stays_secret()
	_test_recorded_white_and_red_retry_states()
	_test_runtime_choice_annotation()
	_test_l10n_zh_cn_and_locale_parity()
	if _failures.is_empty():
		print("PASS: check_difficulty_and_preview_test")
		quit(0)
	else:
		print("check_difficulty_and_preview_test: FAIL (%d)" % _failures.size())
		quit(1)


func _test_difficulty_tiers_and_math() -> void:
	_assert(
		CheckDifficultyTier.classify_difficulty(5) == CheckDifficultyTier.Tier.TRIVIAL,
		"DC 5 is Trivial"
	)
	_assert(
		CheckDifficultyTier.classify_difficulty(8) == CheckDifficultyTier.Tier.EASY,
		"DC 8 is Easy"
	)
	_assert(
		CheckDifficultyTier.classify_difficulty(10) == CheckDifficultyTier.Tier.MEDIUM,
		"DC 10 is Medium"
	)
	_assert(
		CheckDifficultyTier.classify_difficulty(12) == CheckDifficultyTier.Tier.CHALLENGING,
		"DC 12 is Challenging"
	)
	_assert(
		CheckDifficultyTier.classify_difficulty(14) == CheckDifficultyTier.Tier.FORMIDABLE,
		"DC 14 is Formidable"
	)
	_assert(
		CheckDifficultyTier.classify_difficulty(16) == CheckDifficultyTier.Tier.LEGENDARY,
		"DC 16 is Legendary"
	)
	_assert(
		CheckDifficultyTier.classify_difficulty(18) == CheckDifficultyTier.Tier.HEROIC,
		"DC 18 is Heroic"
	)
	_assert(
		CheckDifficultyTier.classify_difficulty(20) == CheckDifficultyTier.Tier.GODLY,
		"DC 20 is Godly"
	)
	_assert(
		CheckDifficultyTier.classify_difficulty(22) == CheckDifficultyTier.Tier.IMPOSSIBLE,
		"DC 22 is Impossible"
	)

	# 2d6 exact tail counts: needed=7 -> 21/36 -> 58%
	_assert(
		CheckDifficultyTier.winning_outcomes_2d6(3, 10, 0) == 21,
		"ability 3 vs DC 10 needs 7+ -> 21/36"
	)
	_assert(
		CheckDifficultyTier.exact_percent(3, 10, 0) == 58,
		"21/36 rounds to 58%"
	)
	_assert(
		CheckDifficultyTier.exact_percent(3, 10, 0) == CheckResolver.probability_percent(3, 10, 0),
		"exact_percent matches CheckResolver.probability_percent"
	)
	_assert(
		CheckDifficultyTier.exact_percent(8, 10, 0) == 100,
		"needed 2 -> 100%"
	)
	_assert(
		CheckDifficultyTier.exact_percent(0, 15, 0) == 0,
		"needed 15 -> 0%"
	)
	# Disco crit-adjusted: even impossible DC has 1/36 (3%) for boxcars, trivial has 35/36 (97%)
	_assert(
		CheckDifficultyTier.disco_crit_adjusted_percent(0, 20, 0) == 3,
		"Disco crit-adjusted impossible roll has 3% boxcars floor"
	)
	_assert(
		CheckDifficultyTier.disco_crit_adjusted_percent(10, 6, 0) == 97,
		"Disco crit-adjusted trivial roll has 97% snake-eyes ceiling"
	)

	var tag := CheckDifficultyTier.format_compact_tag("white", "Scrutiny", 10, 72, 2)
	_assert(tag == "[WHITE | Scrutiny | MED 72% +2]", "compact tag formatting matches")


func _test_crit_and_margin_descriptors() -> void:
	_assert(
		CheckDifficultyTier.detect_crit([6, 6]) == CheckDifficultyTier.CritKind.CRITICAL_SUCCESS,
		"[6,6] is CRITICAL_SUCCESS"
	)
	_assert(
		CheckDifficultyTier.detect_crit([1, 1]) == CheckDifficultyTier.CritKind.CRITICAL_FAILURE,
		"[1,1] is CRITICAL_FAILURE"
	)
	_assert(
		CheckDifficultyTier.detect_crit([3, 4]) == CheckDifficultyTier.CritKind.NONE,
		"[3,4] is NONE"
	)
	_assert(
		CheckDifficultyTier.detect_crit_from_result({"dice": [6, 6], "success": false})
		== CheckDifficultyTier.CritKind.NONE,
		"failed [6,6] must not report CRITICAL_SUCCESS against CheckResolver verdict"
	)
	_assert(
		CheckDifficultyTier.detect_crit_from_result({"dice": [1, 1], "success": true})
		== CheckDifficultyTier.CritKind.NONE,
		"succeeded [1,1] must not report CRITICAL_FAILURE against CheckResolver verdict"
	)
	_assert(
		CheckDifficultyTier.margin_descriptor(0, true) == "barely_passed",
		"margin 0 pass -> barely_passed"
	)
	_assert(
		CheckDifficultyTier.margin_descriptor(4, true) == "decisive_pass",
		"margin 4 pass -> decisive_pass"
	)
	_assert(
		CheckDifficultyTier.margin_descriptor(-1, false) == "near_miss",
		"margin -1 fail -> near_miss"
	)
	_assert(
		CheckDifficultyTier.margin_descriptor(-5, false) == "crushing_miss",
		"margin -5 fail -> crushing_miss"
	)
	_assert(
		CheckDifficultyTier.classify_odds_band(100) == CheckDifficultyTier.OddsBand.GUARANTEED,
		"100% -> GUARANTEED"
	)
	_assert(
		CheckDifficultyTier.classify_odds_band(28) == CheckDifficultyTier.OddsBand.RISKY,
		"28% -> RISKY"
	)


func _test_choice_check_preview_lookahead() -> void:
	var abilities := InnerAbilities.load_all()
	_assert(abilities.is_valid(), "InnerAbilities loaded cleanly")

	var state: Node = preload("res://scripts/autoload/game_state.gd").new()
	state.set_flag(&"clue_chalk", true)

	var graph := _build_test_graph()
	_assert(graph.is_valid(), "Synthetic test graph is valid: %s" % graph.describe_errors())
	var conv := graph.get_conversation(&"test_conv")
	var start_node: DialogueGraph.DialogueNode = conv.nodes[&"start"]
	var choice_visible: DialogueGraph.DialogueChoice = start_node.choices[0]

	var preview := ChoiceCheckPreview.analyze_choice(conv, choice_visible, state, abilities)
	_assert(preview.has_check, "choice leading to visible check produces preview")
	_assert(preview.ability_id == &"scrutiny", "preview identifies scrutiny ability")
	_assert(preview.difficulty == 10, "preview captures difficulty 10")
	_assert(preview.check_type == "white", "repeatable check resolves as white")
	_assert(preview.modifier == 2, "active clue_chalk flag contributes +2 modifier")
	_assert(preview.modifier_sources.size() == 1, "modifier_sources has 1 active source")
	_assert(preview.badge_text.contains("WHITE"), "badge_text includes WHITE")
	_assert(preview.tooltip_text.contains("DC 10"), "tooltip_text includes DC 10")
	state.free()


func _test_hidden_check_stays_secret() -> void:
	var abilities := InnerAbilities.load_all()
	var state: Node = preload("res://scripts/autoload/game_state.gd").new()
	var graph := _build_test_graph()
	var conv := graph.get_conversation(&"test_conv")
	var start_node: DialogueGraph.DialogueNode = conv.nodes[&"start"]
	var choice_hidden: DialogueGraph.DialogueChoice = start_node.choices[1]

	var preview := ChoiceCheckPreview.analyze_choice(conv, choice_hidden, state, abilities)
	_assert(not preview.has_check, "hidden check choice MUST NOT expose a pre-choice preview")
	state.free()


func _test_recorded_white_and_red_retry_states() -> void:
	var abilities := InnerAbilities.load_all()
	var state: Node = preload("res://scripts/autoload/game_state.gd").new()
	var graph := _build_test_graph()
	var conv := graph.get_conversation(&"test_conv")
	var start_node: DialogueGraph.DialogueNode = conv.nodes[&"start"]
	var white_choice: DialogueGraph.DialogueChoice = start_node.choices[0]
	var red_choice: DialogueGraph.DialogueChoice = start_node.choices[2]

	# Record prior failure on white check (repeatable -> retry unlocked)
	var white_key := StoryFlags.check_record_flag(&"test_conv", &"check_white")
	state.set_flag(white_key, {"success": false, "ability_value": 2})
	var p_white := ChoiceCheckPreview.analyze_choice(conv, white_choice, state, abilities)
	_assert(p_white.already_recorded, "white check sees recorded attempt")
	_assert(p_white.retry_unlocked, "repeatable white check unlocks retry")
	_assert(p_white.badge_text.contains("[RETRY]"), "white badge shows [RETRY]")

	# Record prior failure on red check (single attempt -> locked)
	var red_key := StoryFlags.check_record_flag(&"test_conv", &"check_red")
	state.set_flag(red_key, {"success": false, "ability_value": 2})
	var p_red := ChoiceCheckPreview.analyze_choice(conv, red_choice, state, abilities)
	_assert(p_red.already_recorded, "red check sees recorded attempt")
	_assert(not p_red.retry_unlocked, "red check does not unlock retry")
	_assert(p_red.badge_text.contains("[FAILED]"), "red badge shows [FAILED]")
	state.free()


func _test_runtime_choice_annotation() -> void:
	var abilities := InnerAbilities.load_all()
	var state: Node = preload("res://scripts/autoload/game_state.gd").new()
	var narrative: Node = preload("res://scripts/autoload/narrative_state.gd").new()
	var chars := CharacterDirectory.load_all(abilities)
	var resolver := CheckResolver.new(12345)
	var runtime := DialogueRuntime.new(state, narrative, chars, abilities, resolver)
	runtime.log_session = false

	var graph := _build_test_graph()
	var started := runtime.start(graph, &"test_conv")
	_assert(started, "runtime starts synthetic conversation")
	var presented := runtime.get_current_choices()
	_assert(presented.size() == 3, "3 choices presented at start")

	var c0: Dictionary = presented[0]
	var c1: Dictionary = presented[1]
	var c2: Dictionary = presented[2]
	_assert(c0.has("check_preview"), "visible white check choice is annotated by runtime")
	_assert(not c1.has("check_preview"), "hidden check choice is NOT annotated by runtime")
	_assert(c2.has("check_preview"), "visible red check choice is annotated by runtime")
	_assert(
		String((c2["check_preview"] as Dictionary).get("check_type", "")) == "red",
		"annotated red check keeps check_type == red"
	)

	state.free()
	narrative.free()


func _build_test_graph() -> DialogueGraph:
	var data := {
		"format_version": 2,
		"locale": "en",
		"chapter": "test",
		"conversations": {
			"test_conv": {
				"start": "start",
				"nodes": [
					{
						"id": "start",
						"speaker": "protagonist",
						"text": "You inspect the locked desk.",
						"choices": [
							{
								"id": "try_white",
								"text": "Inspect the keyhole closely.",
								"next": "check_white",
							},
							{
								"id": "try_hidden",
								"text": "Wait quietly.",
								"next": "check_hidden",
							},
							{
								"id": "try_red",
								"text": "Force the drawer open.",
								"next": "check_red",
							},
						],
					},
					{
						"id": "check_white",
						"speaker": "voice_scrutiny",
						"text": "Look at the brass scratches.",
						"check": {
							"ability": "scrutiny",
							"difficulty": 10,
							"kind": "visible",
							"repeatable": true,
							"modifiers": [{"flag": "clue_chalk", "value": 2}],
							"success": "done_ok",
							"failure": "done_fail",
						},
					},
					{
						"id": "check_hidden",
						"speaker": "voice_insight",
						"text": "Something feels off.",
						"check": {
							"ability": "insight",
							"difficulty": 9,
							"kind": "hidden",
							"success": "done_ok",
							"failure": "done_fail",
						},
					},
					{
						"id": "check_red",
						"speaker": "voice_inference",
						"text": "Pull hard on the handle.",
						"check": {
							"ability": "inference",
							"difficulty": 13,
							"kind": "visible",
							"repeatable": false,
							"success": "done_ok",
							"failure": "done_fail",
						},
					},
					{
						"id": "done_ok",
						"speaker": "protagonist",
						"text": "It clicks open.",
						"next": null,
					},
					{
						"id": "done_fail",
						"speaker": "protagonist",
						"text": "Nothing budges.",
						"next": null,
					},
				],
			}
		},
	}
	return DialogueGraph.load_from_data(data, "memory://test_check_preview.json")


func _test_l10n_zh_cn_and_locale_parity() -> void:
	L10n.reset_for_tests()
	var errs := L10n.errors()
	_assert(errs.is_empty(), "L10n en/zh-CN key parity has zero errors: %s" % ", ".join(errs))

	# Switch to zh-CN and verify localized difficulty tiers, check types, compact tags, and previews
	L10n.set_locale("zh-CN")
	for tier_val: int in CheckDifficultyTier.TIER_KEYS.keys():
		var t := tier_val as CheckDifficultyTier.Tier
		var lbl := CheckDifficultyTier.tier_label(t)
		var short_lbl := CheckDifficultyTier.tier_short_label(t)
		_assert(not lbl.is_empty() and not lbl.begins_with("[["), "zh-CN tier_label valid for %d" % tier_val)
		_assert(
			lbl != String(CheckDifficultyTier.TIER_LABELS.get(t, "")),
			"zh-CN tier_label localized (not English fallback): %s" % lbl
		)
		_assert(
			short_lbl != String(CheckDifficultyTier.TIER_SHORT_LABELS.get(t, "")),
			"zh-CN tier_short_label localized (not English fallback): %s" % short_lbl
		)

	_assert(CheckDifficultyTier.check_type_tag("white") == "白检", "zh-CN white check tag")
	_assert(CheckDifficultyTier.check_type_tag("red") == "红检", "zh-CN red check tag")
	_assert(CheckDifficultyTier.check_type_tag("passive") == "被动", "zh-CN passive check tag")

	var zh_tag := CheckDifficultyTier.format_compact_tag("white", "审视", 10, 72, 2)
	_assert(zh_tag.contains("白检") and zh_tag.contains("中等") and zh_tag.contains("72%") and zh_tag.contains("+2"),
		"zh-CN compact tag localized: %s" % zh_tag)

	var abilities := InnerAbilities.load_all()
	var state: Node = preload("res://scripts/autoload/game_state.gd").new()
	state.set_flag(&"clue_chalk", true)
	var graph := _build_test_graph()
	var conv := graph.get_conversation(&"test_conv")
	var start_node: DialogueGraph.DialogueNode = conv.nodes[&"start"]
	var white_choice: DialogueGraph.DialogueChoice = start_node.choices[0]
	var red_choice: DialogueGraph.DialogueChoice = start_node.choices[2]

	var zh_preview := ChoiceCheckPreview.analyze_choice(conv, white_choice, state, abilities)
	_assert(zh_preview.badge_text.contains("白检"), "zh-CN preview badge contains 白检: %s" % zh_preview.badge_text)
	_assert(not zh_preview.badge_text.contains("WHITE"), "zh-CN preview badge has no English WHITE leakage")
	_assert(zh_preview.tooltip_text.contains("成功率"), "zh-CN tooltip contains 成功率: %s" % zh_preview.tooltip_text)

	var white_key := StoryFlags.check_record_flag(&"test_conv", &"check_white")
	state.set_flag(white_key, {"success": false, "ability_value": 2})
	var zh_retry := ChoiceCheckPreview.analyze_choice(conv, white_choice, state, abilities)
	_assert(zh_retry.badge_text.contains("[可重试]"), "zh-CN retry badge shows [可重试]: %s" % zh_retry.badge_text)

	var red_key := StoryFlags.check_record_flag(&"test_conv", &"check_red")
	state.set_flag(red_key, {"success": false, "ability_value": 2})
	var zh_failed := ChoiceCheckPreview.analyze_choice(conv, red_choice, state, abilities)
	_assert(zh_failed.badge_text.contains("[已失败]"), "zh-CN failed red badge shows [已失败]: %s" % zh_failed.badge_text)

	# Switch back to en and verify runtime locale switch restores English
	L10n.set_locale("en")
	var en_retry := ChoiceCheckPreview.analyze_choice(conv, white_choice, state, abilities)
	_assert(en_retry.badge_text.contains("[RETRY]") and en_retry.badge_text.contains("WHITE"),
		"en locale switch restores WHITE and [RETRY]: %s" % en_retry.badge_text)
	_assert(en_retry.tooltip_text.contains("Chance:"), "en locale switch restores English tooltip: %s" % en_retry.tooltip_text)

	state.free()
	L10n.reset_for_tests()

