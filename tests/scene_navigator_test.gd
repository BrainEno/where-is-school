extends SceneTree
## Scene Navigator for the Developer Debug Mode: the declared locations, their
## entry conditions, and the current-location read. No teleport is exercised here
## because teleport mutates the running world; it is covered by the manual checklist.

const Harness := preload("res://tests/test_harness.gd")
const SceneNavigator := preload("res://scripts/debug/modules/scene_navigator.gd")

const TIMEOUT_SECONDS := 60.0

var _check := Harness.Checker.new()
var _nav: SceneNavigator = null


func _initialize() -> void:
	Harness.arm_watchdog(self, TIMEOUT_SECONDS, "scene_navigator_test.gd")
	call_deferred("_run")


func _run() -> void:
	_nav = SceneNavigator.new()

	# --- The declared locations ------------------------------------------------
	Harness.stage = "locations declared in data/story/locations.json"
	var locations := _nav.list_locations()
	_check.expect(locations.size() >= 8, "The navigator lists the shipped locations (%d)" % locations.size())
	_check.expect(locations.has(&"classroom"), "The classroom is a declared location")
	_check.expect(locations.has(&"corridor"), "The corridor is a declared location")
	_check.expect(locations.has(&"playground"), "The playground is a declared location")

	# --- Entry conditions for a known location ---------------------------------
	Harness.stage = "entry conditions come from locations.json"
	var classroom := _nav.entry_conditions(&"classroom")
	_check.expect(String(classroom.get("location_id", "")) == "classroom", "The classroom entry names itself")
	_check.expect(bool(classroom.get("is_start", False)), "The classroom is the start location")
	_check.expect(classroom.get("reachable", False) == True, "The start location is reachable")

	var corridor := _nav.entry_conditions(&"corridor")
	_check.expect(String(corridor.get("location_id", "")) == "corridor", "The corridor entry names itself")
	_check.expect(bool(corridor.get("is_start", False)) == False, "The corridor is not the start location")

	# An unknown location reports nothing rather than inventing conditions.
	var nowhere := _nav.entry_conditions(&"no_such_place")
	_check.expect(String(nowhere.get("location_id", "")) == "no_such_place", "An unknown location echoes its id")
	_check.expect(nowhere.get("reachable", True) == False, "An unknown location is not reachable")
	_check.expect(String(nowhere.get("scene", "")) == "", "An unknown location has no scene")

	# --- Current location without a booted world -------------------------------
	Harness.stage = "current location with no world"
	_check.expect(_nav.current_location() == "", "No world means no current location")

	# --- Teleport refuses without a LocationHost / Player ----------------------
	Harness.stage = "teleport has no host to hand to"
	_check.expect(_nav.teleport(&"classroom") == False, "Teleport refuses when there is no LocationHost")

	_nav = null
	Harness.finish(self, _check.failures,
		"scene navigator: declared locations, entry conditions, unknown location, current location")


Harness.finish(self, [], "")
