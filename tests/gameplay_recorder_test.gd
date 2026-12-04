extends SceneTree
## Gameplay Recorder for the Developer Debug Mode: start, throttled frame
## capture, stop, manifest, and the rule that nothing is recorded while idle.

const Harness := preload("res://tests/test_harness.gd")
const GameplayRecorder := preload("res://scripts/debug/modules/gameplay_recorder.gd")

const TIMEOUT_SECONDS := 60.0
const DIR := "user://debug/recordings/"

var _check := Harness.Checker.new()
var _recorder: GameplayRecorder = null


func _initialize() -> void:
	Harness.arm_watchdog(self, TIMEOUT_SECONDS, "gameplay_recorder_test.gd")
	call_deferred("_run")


func _run() -> void:
	# Clean slate.
	if DirAccess.dir_exists_absolute(DIR):
		_dir_remove(DIR)

	_recorder = GameplayRecorder.new()

	# --- Idle: nothing is recorded ---------------------------------------------
	Harness.stage = "an idle recorder writes nothing"
	_check.expect(_recorder.is_recording() == False, "The recorder starts idle")
	_check.expect(_recorder.session_dir() == "", "No session directory while idle")
	_recorder._process(0.016)
	_check.expect(not DirAccess.dir_exists_absolute(DIR), "An idle recorder created no directory")

	# --- Start / stop writes frames + manifest ---------------------------------
	Harness.stage = "start records a throttled frame sequence and a manifest"
	_recorder.start("flicker repro", fps_cap=60)
	_check.expect(_recorder.is_recording(), "The recorder is recording")
	_check.expect(not _recorder.session_dir().is_empty(), "A session directory exists")
	_check.expect(_recorder.session_dir().begins_with(DIR), "The session is under user://debug/recordings/")
	for _ in range(20):
		_recorder._process(0.016)
	var report := _recorder.stop()
	_check.expect(not _recorder.is_recording(), "The recorder is idle after stop")
	_check.expect(report.has("session"), "The stop report names the session")
	_check.expect(report.get("frames", 0) > 0, "At least one frame was captured (%d)" % report.get("frames", 0))
	_check.expect(FileAccess.file_exists(report.get("path", "")), "The manifest was written")

	var manifest_data := {}
	var file := FileAccess.open(report.get("path", ""), FileAccess.READ)
	if file != null:
		var json := JSON.new()
		if json.parse(file.get_as_text()) == OK:
			manifest_data = json.data
		file.close()
	_check.expect(manifest_data.has("format"), "The manifest declares its format")
	_check.expect(manifest_data.has("frames"), "The manifest counts frames")
	_check.expect(manifest_data.has("notes"), "The manifest carries the developer notes")
	_check.expect(String(manifest_data.get("notes", "")) == "flicker repro", "The notes survived in the manifest")
	_check.expect(manifest_data.get("frames", 0) == report.get("frames", 0),
		"The manifest frame count matches the report")

	# --- Evidence reporting ----------------------------------------------------
	Harness.stage = "stop reports to the evidence bus"
	class RecBus:
		extends Node
		var added: Array = []
		var func add(kind: String, path: String, meta: Dictionary) -> void:
			added.append({"kind": kind, "path": path, "meta": meta})
	var bus := RecBus.new()
	bus.name = "RecBus"
	root.add_child(bus)
	_recorder.set_evidence_bus(bus)
	_recorder.start("bus check", fps_cap=30)
	for _ in range(3):
		_recorder._process(0.016)
	_recorder.stop()
	_check.expect(bus.added.size() >= 1, "The evidence bus received the recording")
	_check.expect(String(bus.added[bus.added.size() - 1].get("kind", "")) == "recording",
		"The evidence kind is recording")

	# --- A note can be added mid-recording -------------------------------------
	Harness.stage = "mid-recording notes"
	_recorder.start("note test")
	_recorder.add_note("flicker begins here")
	_recorder.stop()
	manifest_data = {}
	file = FileAccess.open(_recorder.session_dir() + "manifest.json", FileAccess.READ)
	if file != null:
		var json := JSON.new()
		if json.parse(file.get_as_text()) == OK:
			manifest_data = json.data
		file.close()
	_check.expect(String(manifest_data.get("notes", "")).find("flicker begins here") >= 0,
		"The mid-recording note is in the manifest")

	# --- Cleanup ---------------------------------------------------------------
	_dir_remove(DIR)
	_check.expect(not DirAccess.dir_exists_absolute(DIR), "Cleanup removed the recordings directory")
	_recorder = null
	Harness.finish(self, _check.failures,
		"gameplay recorder: start/stop, throttled frames, manifest, evidence, mid-recording notes")


func _dir_remove(path: String) -> void:
	if not DirAccess.dir_exists_absolute(path):
		return
	for name: String in DirAccess.list_dir_absolute(path, skip_navigational=True):
		var full := path.path_join(name)
		if DirAccess.dir_exists_absolute(full):
			_dir_remove(full)
		elif FileAccess.file_exists(full):
			FileAccess.remove(full)
	DirAccess.remove_absolute(path)


Harness.finish(self, [], "")
