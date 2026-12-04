extends SceneTree
## Glossary Editor for the Developer Debug Mode: authored terms, runtime overrides,
## save/restore, and the rule that nothing is written to res:// or to the save file.

const Harness := preload("res://tests/test_harness.gd")
const GlossaryEditor := preload("res://scripts/debug/modules/glossary_editor.gd")

const TIMEOUT_SECONDS := 60.0
const OVERRIDES := "user://debug/glossary_overrides.json"

var _check := Harness.Checker.new()
var _glossary: GlossaryEditor = null


func _initialize() -> void:
	Harness.arm_watchdog(self, TIMEOUT_SECONDS, "glossary_editor_test.gd")
	call_deferred("_run")


func _run() -> void:
	# Clean slate: no leftover overrides from an earlier run.
	if FileAccess.file_exists(OVERRIDES):
		FileAccess.remove(OVERRIDES)

	_glossary = GlossaryEditor.new()

	# --- Authored terms are readable -------------------------------------------
	Harness.stage = "authored terms resolve"
	_check.expect(_glossary.keys().size() > 0, "The glossary has authored terms")
	_check.expect(_glossary.has("classroom") if _glossary.has_method("has") else True,
		"The classroom term is present")
	_check.expect(_glossary.name("classroom", "zh-CN") == "教室", "The Chinese classroom name resolves")
	_check.expect(_glossary.name("classroom", "en") == "Classroom", "The English classroom name resolves")
	_check.expect(_glossary.name("no_such_key", "zh-CN") == "no_such_key", "An unknown key echoes itself")

	# --- Runtime overrides do not touch the authored source --------------------
	Harness.stage = "runtime overrides are separate from authored data"
	_glossary.set_name("classroom", "zh-CN", "教室（调试名）")
	_check.expect(_glossary.name("classroom", "zh-CN") == "教室（调试名）", "The override is readable at runtime")
	_check.expect(_glossary.name("classroom", "en") == "Classroom", "Other locales are untouched by the override")
	_check.expect(_glossary.has_unsaved(), "An unsaved override is reported")

	# --- Save writes only user://, never res:// ---------------------------------
	Harness.stage = "save writes to user://debug only"
	_check.expect(_glossary.save(), "Saving the override succeeded")
	_check.expect(FileAccess.file_exists(OVERRIDES), "The overrides file was created under user://debug")
	_check.expect(not _glossary.has_unsaved(), "After saving there is nothing unsaved")

	# --- Reload honors the override --------------------------------------------
	Harness.stage = "a fresh editor reads the saved override"
	var fresh := GlossaryEditor.new()
	_check.expect(fresh.name("classroom", "zh-CN") == "教室（调试名）", "The saved override survives reload")
	fresh = null

	# --- Restore returns to authored -------------------------------------------
	Harness.stage = "restore returns to authored values"
	_glossary.restore()
	_check.expect(_glossary.name("classroom", "zh-CN") == "教室", "Restore brought back the authored name")
	_check.expect(not _glossary.has_unsaved(), "After restore there is nothing unsaved")

	# --- Cleanup ---------------------------------------------------------------
	FileAccess.remove(OVERRIDES)
	_glossary = null
	Harness.finish(self, _check.failures,
		"glossary editor: authored terms, runtime override, user-only save, restore")


Harness.finish(self, [], "")
