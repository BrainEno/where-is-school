extends SceneTree
## Every script in the project compiles (issue #471).
##
##   godot --headless --path . --script res://tests/script_compile_test.gd
##
## `gdparse` reads the *syntax* of a GDScript file. The analyzer is a different
## thing, and it is where the type errors live: a script that calls a method the
## engine does not have parses perfectly and does not compile. Nothing loads a
## script that no scene references, so the failure waits for the one thing that
## does - and a helper that does not compile takes every workflow that loads the
## game down with it.
##
## So every script in the project is compiled here, and the engine's own verdict is
## read. `Script.reload()` is that verdict: it returns `OK` for a script that
## compiles, and the error for one that does not. It refuses a script that has live
## instances (`ERR_ALREADY_IN_USE`), which is not a failure - such a script was
## compiled when it was loaded, and the instances prove it.
##
## The engine's own "Parse Error" line already fails a check in CI
## (`tools/ci_run_check.sh`), so a script that does not compile is reported twice:
## once by the engine, and once by name here.

const Harness = preload("res://tests/test_harness.gd")

var _failures: Array[String] = []
var _notes: Array[String] = []
var _checks := 0


func _initialize() -> void:
	Harness.arm_watchdog(self, 600.0, "script_compile_test.gd")
	call_deferred("_run")


func _run() -> void:
	var checked := 0
	var held := 0
	for path in _scripts("res://"):
		checked += 1
		var script := ResourceLoader.load(path) as Script
		if script == null:
			_failures.append("%s: could not be loaded at all." % path)
			continue
		var error: int = script.reload()
		if error == OK:
			continue
		if error == ERR_ALREADY_IN_USE:
			# The script has instances - an autoload, say - and the engine will not
			# reload it. It compiled when it was loaded.
			held += 1
			continue
		_failures.append("%s: does not compile (error %d)." % [path, error])
	_checks += 1
	for note in _notes:
		print("  ", note)
	print("script compile: %d script(s) checked, %d held by a live instance" % [checked, held])
	Harness.finish(
		self,
		_failures,
		"every script in the project compiles."
	)


## Every GDScript file under `directory`, as a `res://` path. The hidden directories
## are skipped: `.godot` is the engine's own cache and holds no source.
func _scripts(directory: String) -> Array[String]:
	var found: Array[String] = []
	var dir := DirAccess.open(directory)
	if dir == null:
		return found
	dir.list_dir_begin()
	var entry := dir.get_next()
	while entry != "":
		if not entry.begins_with("."):
			var path := directory.path_join(entry)
			if dir.current_is_dir():
				found.append_array(_scripts(path))
			elif entry.ends_with(".gd"):
				found.append(path)
		entry = dir.get_next()
	dir.list_dir_end()
	return found
