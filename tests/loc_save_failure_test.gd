extends SceneTree
## `Loc` must report a refused language-preference write through
## `get_last_store_failure()` (same shape as `Settings.get_last_store_failure()`),
## while still switching the language in memory - issue #441. A refused save must
## neither roll the language back nor silently pretend the switch stuck.

const Harness = preload("res://tests/test_harness.gd")
const SettingsStore = preload("res://scripts/save/settings_store.gd")

var checks := Harness.Checker.new()

func _initialize() -> void:
	Harness.arm_watchdog(self, 120.0, "loc_save_failure_test.gd")
	call_deferred("_run")

func _run() -> void:
	var loc := Harness.ensure_autoload(self, "Loc", "res://scripts/i18n/loc.gd")
	checks.expect(loc != null, "Loc autoload created.")
	if loc == null:
		Harness.finish(self, checks.failures, "")
		return

	var path := SettingsStore.PATH
	var held := "user://loc-save-failure-test-held.cfg"
	# Leave the preference file and the current language exactly as found.
	var restore_locale: String = loc.get_locale()
	var other: String = loc.other_locale()

	# --- A writable file: the switch happens and no failure is reported ------
	Harness.stage = "language switches and saves normally"
	checks.expect(loc.set_locale(other), "set_locale switches the language")
	checks.expect(loc.get_locale() == other, "the in-memory language moved")
	checks.expect(loc.get_last_store_failure().is_empty(),
		"a successful write reports no failure: %s" % str(loc.get_last_store_failure()))

	# --- Refused write: block the preferences path ---------------------------
	Harness.stage = "language still switches when the settings file cannot be written"
	# The file may not exist yet on a standalone run; create it so the block is
	# meaningful, then hide it behind a directory at the same path.
	if not FileAccess.file_exists(path):
		var empty := ConfigFile.new()
		SettingsStore.write(empty)
	var removed := DirAccess.rename_absolute(path, held)
	var blocked := removed == OK and DirAccess.make_dir_absolute(path) == OK
	if not checks.expect(blocked, "could not block the preferences file for the test"):
		DirAccess.remove_absolute(path)
		if removed == OK:
			DirAccess.rename_absolute(held, path)
		Harness.finish(self, checks.failures, "")
		return

	checks.expect(loc.set_locale(restore_locale),
		"set_locale still switches when saving is refused")
	checks.expect(loc.get_locale() == restore_locale,
		"the in-memory language moved despite the refusal")
	var failure: Dictionary = loc.get_last_store_failure()
	checks.expect(failure is Dictionary and not String(failure.get("step", "")).is_empty(),
		"a refused write reports the failed step: %s" % str(failure))

	# --- Recovery: the path is writable again --------------------------------
	Harness.stage = "a later write clears the recorded failure"
	checks.expect(DirAccess.remove_absolute(path) == OK, "the blocked directory was removed")
	if not held.is_empty():
		checks.expect(DirAccess.rename_absolute(held, path) == OK, "the preferences file was restored")
	checks.expect(loc.set_locale(other), "set_locale switches again once the file is writable")
	checks.expect(loc.get_locale() == other, "the in-memory language moved after recovery")
	checks.expect(loc.get_last_store_failure().is_empty(),
		"a successful write clears the previous failure: %s" % str(loc.get_last_store_failure()))

	# Leave the preference file and the language as found.
	loc.set_locale(restore_locale)
	checks.expect(loc.get_locale() == restore_locale, "the language is back to what it was")

	Harness.finish(self, checks.failures,
		"Loc reports refused language writes through get_last_store_failure() while still switching in memory")
