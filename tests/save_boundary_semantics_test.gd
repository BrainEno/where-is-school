extends SceneTree
## Verifies issue #375 save boundary semantics:
## - int64 check_seed validation (rejects fractional, NaN, Inf)
## - finite + bounded world.position (<= MAX_WORLD_COORD)
## - finite, non-zero, non-vertical world.facing
## - OpeningSave.saved_transform vertical facing guard
## - OpeningSave.load_world_or_rollback rollback on unknown location
## - SaveFileStore.new_nonce Unix-timestamp prefix ordering

const Harness = preload("res://tests/test_harness.gd")


func _initialize() -> void:
	Harness.arm_watchdog(self, 180.0, "save_boundary_semantics_test.gd")
	call_deferred("_run")


func _run() -> void:
	var c := Harness.Checker.new()
	_test_signed_integer_boundaries(c)
	_test_payload_and_world_validation(c)
	_test_saved_transform_and_rollback(c)
	_test_nonce_ordering(c)
	Harness.clear_session_state(self)
	if not c.failures.is_empty():
		for msg in c.failures:
			push_error("save_boundary_semantics_test: " + msg)
		quit(1)
		return
	print("PASS: save_boundary_semantics_test")
	quit(0)


func _test_signed_integer_boundaries(c: Harness.Checker) -> void:
	c.expect(SaveCodec.is_signed_integer(0), "0 is a signed integer")
	c.expect(SaveCodec.is_signed_integer(-42), "-42 is a signed integer")
	c.expect(SaveCodec.is_signed_integer(9223372036854775807), "INT64_MAX is a signed integer")
	c.expect(SaveCodec.is_signed_integer(123.0), "whole float 123.0 is accepted")
	c.expect(not SaveCodec.is_signed_integer(12.5), "fractional float is rejected")
	c.expect(not SaveCodec.is_signed_integer(NAN), "NAN is rejected")
	c.expect(not SaveCodec.is_signed_integer(INF), "INF is rejected")
	c.expect(not SaveCodec.is_signed_integer("42"), "string is rejected")
	c.expect(
		SaveCodec.decode_value({"t": "f", "v": NAN}, "flags.x")["ok"] == false,
		"TAG_FLOAT rejects NAN"
	)
	c.expect(
		SaveCodec.decode_value({"t": "f", "v": INF}, "flags.x")["ok"] == false,
		"TAG_FLOAT rejects INF"
	)


func _test_payload_and_world_validation(c: Harness.Checker) -> void:
	var save := root.get_node(^"/root/Save")
	var valid := {
		"flags": {},
		"entries": [],
		"check_seed": 123456,
		"world": {
			"location_id": "classroom",
			"spawn": "Start",
			"position": [1.0, 0.0, -2.5],
			"facing": [0.0, 0.0, -1.0],
		},
	}
	c.expect(save.validate_payload(valid).is_empty(), "valid payload passes validation")

	var bad_seed := valid.duplicate(true)
	bad_seed["check_seed"] = 3.14
	c.expect(not save.validate_payload(bad_seed).is_empty(), "fractional check_seed is refused")

	var bad_nan := valid.duplicate(true)
	bad_nan["world"]["position"] = [NAN, 0.0, 0.0]
	c.expect(not save.validate_payload(bad_nan).is_empty(), "NaN world.position is refused")

	var bad_bound := valid.duplicate(true)
	bad_bound["world"]["position"] = [10001.0, 0.0, 0.0]
	c.expect(not save.validate_payload(bad_bound).is_empty(), "out-of-bounds world.position is refused")

	var bad_zero_facing := valid.duplicate(true)
	bad_zero_facing["world"]["facing"] = [0.0, 0.0, 0.0]
	c.expect(not save.validate_payload(bad_zero_facing).is_empty(), "zero world.facing is refused")

	var bad_up_facing := valid.duplicate(true)
	bad_up_facing["world"]["facing"] = [0.0, 1.0, 0.0]
	c.expect(not save.validate_payload(bad_up_facing).is_empty(), "vertical world.facing is refused")


func _test_saved_transform_and_rollback(c: Harness.Checker) -> void:
	var vertical_pose := OpeningSave.saved_transform({
		"position": [2.0, 1.0, 3.0],
		"facing": [0.0, 1.0, 0.0],
	})
	c.expect(
		vertical_pose.origin.is_equal_approx(Vector3(2.0, 1.0, 3.0)),
		"saved_transform preserves origin when guarding vertical facing"
	)
	c.expect(
		vertical_pose.basis.is_equal_approx(Basis.IDENTITY),
		"saved_transform falls back to Basis.IDENTITY on vertical facing"
	)

	var game_state := root.get_node(^"/root/GameState")
	var narrative_state := root.get_node(^"/root/NarrativeState")
	game_state.clear()
	narrative_state.clear()
	game_state.set_flag(&"met_q", true)
	narrative_state.record(&"rollback_test", NarrativeEntry.Source.OBSERVED, &"protagonist", "Temp note")

	var opening_save := OpeningSave.new()
	opening_save.restored = true
	var catalog := LocationCatalog.load_all()
	# Legacy save without `world` block must NOT roll back valid restored progress.
	var legacy_ok := opening_save.load_world_or_rollback(
		{}, catalog, null, null, game_state, narrative_state
	)
	c.expect(not legacy_ok, "empty world returns false for start-location placement")
	c.expect(opening_save.restored, "legacy save without world keeps restored=true")
	c.expect(bool(game_state.get_flag(&"met_q", false)), "legacy save without world preserves GameState flags")
	c.expect(narrative_state.get_entries().size() == 1, "legacy save without world preserves NarrativeState entries")

	# Non-empty corrupt/unloadable `world` block must roll back both GameState and NarrativeState.
	var ok := opening_save.load_world_or_rollback(
		{"location_id": "nonexistent_room_xyz", "spawn": "Start"},
		catalog,
		null,
		null,
		game_state,
		narrative_state
	)
	c.expect(not ok, "load_world_or_rollback returns false for unknown location")
	c.expect(not opening_save.restored, "rollback clears restored flag")
	c.expect(not bool(game_state.get_flag(&"met_q", false)), "rollback clears restored GameState flags")
	c.expect(narrative_state.get_entries().is_empty(), "rollback clears restored NarrativeState entries")


func _test_nonce_ordering(c: Harness.Checker) -> void:
	var store_a := SaveFileStore.new()
	var store_b := SaveFileStore.new()
	var seen: Dictionary = {}
	var prev := ""
	for i in 12:
		var nonce := store_a.new_nonce() if (i % 2 == 0) else store_b.new_nonce()
		c.expect(nonce.split("-").size() == 5, "new_nonce has 5 hyphen-separated components (unix-ticks-pid-serial-rand)")
		c.expect(not seen.has(nonce), "cross-instance nonces are unique")
		seen[nonce] = true
		if not prev.is_empty():
			c.expect(prev < nonce, "cross-instance nonces sort chronologically (%s < %s)" % [prev, nonce])
		prev = nonce
