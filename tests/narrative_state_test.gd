extends SceneTree
## Unit tests for the narrative knowledge log.
##
## These are the properties the notebook log guarantees: ids are unique, repeat visits
## do not duplicate, empty ids are rejected, and a snapshot round-trip preserves entries.

const Harness = preload("res://tests/test_harness.gd")

var _failures: Array[String] = []


func _initialize() -> void:
	Harness.arm_watchdog(self, 120.0, "narrative_state_test.gd")
	call_deferred("_run")


func _run() -> void:
	var autoloads := Harness.ensure_state_autoloads(self)
	var narrative: Node = autoloads["narrative_state"]
	if narrative == null:
		Harness.finish(self, ["NarrativeState could not be created."], "")
		return
	narrative.clear()

	if not narrative.record(&"seen_board", &"protagonist", "Board read."):
		_failures.append("A first record call should succeed.")
	if narrative.record(&"seen_board", &"protagonist", "Different text."):
		_failures.append("Recording the same entry id twice must be rejected.")
	if not narrative.has_entry(&"seen_board"):
		_failures.append("Recorded entry is missing.")
	if narrative.get_entry(&"seen_board").text != "Board read.":
		_failures.append("A duplicate record must not change the original text.")

	if not narrative.record(&"imagined_b", &"b", "B says stand."):
		_failures.append("Recording an entry should succeed.")
	if not narrative.record(&"claim_b", &"q", "Q says B is strict."):
		_failures.append("Recording an attributed entry should succeed.")
	if not narrative.record(&"recall_desk", &"protagonist", "Groove."):
		_failures.append("Recording another entry should succeed.")

	if narrative.get_entries().size() != 4:
		_failures.append("Expected 4 entries, found %d." % narrative.get_entries().size())

	# Empty input must be refused, not silently stored.
	if narrative.record(&"", &"protagonist", "No id."):
		_failures.append("An empty entry id must be rejected.")

	var snapshot: Dictionary = narrative.to_snapshot()
	narrative.clear()
	if narrative.get_entries().size() != 0:
		_failures.append("clear() did not empty the log.")
	narrative.restore_snapshot(snapshot)
	if narrative.get_entries().size() != 4 or not narrative.has_entry(&"imagined_b") \
			or not narrative.has_entry(&"recall_desk"):
		_failures.append("Snapshot round-trip lost recorded entries.")

	Harness.finish(self, _failures, "narrative entries keep unique ids and survive snapshots.")
