extends SceneTree
## Debug Evidence for the Developer Debug Mode: screenshots, recordings and
## developer issues are kept as structured records under user://debug/evidence/,
## never mixed with the player's save.

const Harness := preload("res://tests/test_harness.gd")
const DebugEvidence := preload("res://scripts/debug/modules/debug_evidence.gd")

const TIMEOUT_SECONDS := 60.0
const DIR := "user://debug/evidence/"

var _check := Harness.Checker.new()
var _evidence: DebugEvidence = null


func _initialize() -> void:
	Harness.arm_watchdog(self, TIMEOUT_SECONDS, "debug_evidence_test.gd")
	call_deferred("_run")


func _run() -> void:
	# Clean slate.
	var index := DIR + "index.json"
	if FileAccess.file_exists(index):
		FileAccess.remove(index)

	_evidence = DebugEvidence.new()

	# --- A screenshot record ---------------------------------------------------
	Harness.stage = "a screenshot is recorded"
	_evidence.add("screenshot", "user://debug/screenshots/debug_001.png",
		{"scene": "Main", "room": "classroom", "fps": 60})

	# --- A recording record ----------------------------------------------------
	Harness.stage = "a recording is recorded"
	_evidence.add("recording", "user://debug/recordings/recording_001/manifest.json",
		{"frames": 300, "duration_ms": 30000, "notes": "flicker at the blackboard"})

	# --- A developer issue -----------------------------------------------------
	Harness.stage = "an issue record carries the developer description"
	_evidence.report_issue("the blackboard flickers when the curtain opens",
		"user://debug/screenshots/debug_001.png")

	# --- Listing is newest first -----------------------------------------------
	Harness.stage = "listing returns records newest first"
	var list := _evidence.list()
	_check.expect(list.size() == 3, "Three records were stored (%d)" % list.size())
	_check.expect(String(list[0].get("kind", "")) == "issue", "The newest record is the issue")
	_check.expect(String(list[0].get("meta", {}).get("description", "")) == "the blackboard flickers when the curtain opens",
		"The issue description is stored")
	_check.expect(list[0].get("meta", {}).has("artefact"), "The issue links its artefact")
	_check.expect(list[2].get("kind", "") == "screenshot", "The oldest record is the screenshot")

	# --- Each record has an id and a time --------------------------------------
	_check.expect(not String(list[0].get("id", "")).is_empty(), "Every record has an id")
	_check.expect(not String(list[0].get("time", "")).is_empty(), "Every record has a time")

	# --- Clear removes everything -----------------------------------------------
	Harness.stage = "clear empties the index"
	_evidence.clear()
	_check.expect(_evidence.list().size() == 0, "Clear removed all records")

	if FileAccess.file_exists(index):
		FileAccess.remove(index)
	_evidence = null
	Harness.finish(self, _check.failures,
		"debug evidence: screenshot, recording and issue records, newest-first listing, clear")


Harness.finish(self, [], "")
