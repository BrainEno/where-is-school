extends SceneTree
## World Inspector for the Developer Debug Mode: the current location, its
## interactables and spawns, and the selection behavior. With no world booted the
## inspector reports nothing instead of inventing objects.

const Harness := preload("res://tests/test_harness.gd")
const WorldInspector := preload("res://scripts/debug/modules/world_inspector.gd")

const TIMEOUT_SECONDS := 60.0

var _check := Harness.Checker.new()
var _inspector: WorldInspector = null


func _initialize() -> void:
	Harness.arm_watchdog(self, TIMEOUT_SECONDS, "world_inspector_test.gd")
	call_deferred("_run")


func _run() -> void:
	_inspector = WorldInspector.new()

	# --- No world: nothing to inspect ------------------------------------------
	Harness.stage = "no booted world reports nothing"
	_check.expect(_inspector.current_location_id() == "", "No world means no location id")
	_check.expect(_inspector.list_interactables() == [], "No world means no interactables")
	_check.expect(_inspector.list_spawns() == [], "No world means no spawns")
	_check.expect(_inspector.relevant_flags() == {}, "No world means no flags")

	# --- Selection -------------------------------------------------------------
	Harness.stage = "selection is a plain string"
	_check.expect(_inspector.selected() == "", "Nothing is selected at first")
	_inspector.select("blackboard")
	_check.expect(_inspector.selected() == "blackboard", "Selection is remembered")
	_inspector.select("")
	_check.expect(_inspector.selected() == "", "Selection can be cleared")

	# --- Glossary key resolution -----------------------------------------------
	# The glossary key is the interact id when set, falling back to the node name.
	# This is exercised through the panel's own objects when a world is booted;
	# here we only confirm the method exists and returns a string.
	Harness.stage = "glossary key method is present"
	_check.expect(_inspector.has_method("_glossary_key"), "_glossary_key exists")

	_inspector = null
	Harness.finish(self, _check.failures,
		"world inspector: no world, selection, glossary key method present")


Harness.finish(self, [], "")
