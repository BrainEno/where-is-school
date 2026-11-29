extends SceneTree
## PROMPT-TARGET-SANITY: an exit's prompt says what the door really does.
##
## NAMING-002 was the shipped case: the alley's way back to the flats' courtyard still
## used `prompt.back_to_street`, because the street was the place the route touched
## before the flats existed - the text named a neighbouring room, not the destination.
## What is asserted, for every exit that really moves the player:
##
## 1. the prompt is a locale key, and the key resolves in *both* shipped locales (an
##    exit that only carries a literal `prompt_text` bypasses the tables and would show
##    English to a Chinese player);
## 2. the prompt's own outline resolves to at least one visible mesh, so the highlight
##    a player reads the prompt against exists (ENTRY-002's static half; the outline
##    machinery itself has its own tests);
## 3. every place word inside the key names the place the door actually connects to:
##    "back_to_street" must lead to the street, "to_gym" into the gym, "grove_to_yard"
##    from the grove towards the yard. A word may name the source or the destination -
##    both directions ship keys that do - but never a third room. This is the rule
##    NAMING-002 broke, generalized so the next renamed room trips the test instead of
##    a playtest.
##
## Place words are matched longest-first against the key's own tokens, so
## "container_yard" is matched whole and "yard" never matches inside it. The alias table
## is the map of what players call each room (docs/GLOSSARY.md); a new room that players
## will call something else adds one line here.

const Harness = preload("res://tests/test_harness.gd")
const Connections = preload("res://tests/location_connection_support.gd")

## What players call each room, as the words that may appear inside a prompt key.
## Each word must resolve to the source or the destination location of any exit whose
## key contains it; the value lists the location ids the word can honestly stand for.
const PLACE_TERMS := {
	"north_grove": ["north_grove"],
	"grove": ["north_grove"],
	"container_yard": ["container_yard"],
	"court": ["playground"],
	"yard": ["front_yard", "playground"],
	"school": ["front_yard", "corridor", "classroom"],
	"classroom": ["classroom"],
	"corridor": ["corridor"],
	"street": ["street"],
	"courtyard": ["residential"],
	"flats": ["residential"],
	"alley": ["alley"],
	"gym": ["gym"],
	"laboratory": ["laboratory"],
	"restroom": ["restroom", "restroom_02", "restroom_03"],
	"office": ["staff_office", "principal_office", "vacant_office"],
	"archive": ["archive"],
	"plan_room": ["plan_room"],
	"projection_room": ["projection_room"],
	"computer_room": ["computer_room"],
	"site": ["site_interior"],
	"porch": ["site_interior"],
	"port": ["port"],
}

var checks := Harness.Checker.new()


func _initialize() -> void:
	Harness.arm_watchdog(self, 180.0, "exit_prompt_target_test.gd")
	call_deferred("_run")


func _run() -> void:
	var load_errors := L10n.load_tables()
	for error: String in load_errors:
		checks.fail("The locale tables do not load cleanly: %s" % error)
	var registry_errors: Array[String] = []
	var world := Connections.read_world(registry_errors)
	for error: String in registry_errors:
		checks.fail(error)
	if not world.is_empty():
		_check_prompts(world)
	Harness.finish(
		self, checks.failures,
		"every exit's prompt exists in both locales, resolves to an outline, and only names places it connects."
	)


func _check_prompts(world: Dictionary) -> void:
	var checked := 0
	for source_id: String in world.keys():
		var source: Connections.LocationData = world[source_id]
		for exit: Connections.ExitData in source.exits:
			if exit.is_milestone_end:
				continue
			checked += 1
			var label := "%s/%s" % [source_id, exit.interact_id]
			var destination := Connections.location_for_scene(world, exit.destination_scene)
			var destination_id := String(destination.location_id) if destination != null else ""
			_check_key(label, source_id, destination_id, exit)
			if exit.outline_mesh_count == 0:
				checks.fail(
					"%s: the exit has nothing to outline; the player gets the fallback "
					+ "diamond instead of the highlighted way out (fix outline_paths in %s)."
					% [label, source.scene_path]
				)
	if checked < 12:
		checks.fail(
			"Only %d exit(s) were read; the game ships more than that." % checked
		)
	print("CONNECTION prompts: %d moving exits checked" % checked)


func _check_key(
	label: String,
	source_id: String,
	destination_id: String,
	exit: Connections.ExitData
) -> void:
	var key := exit.prompt_key
	if key.is_empty():
		checks.fail(
			"%s: the exit carries no prompt_key; it would show its literal prompt_text "
			+ "in every language." % label
		)
		return
	for locale: String in Locales.codes():
		if not L10n.has_key(key, locale):
			checks.fail(
				"%s: prompt '%s' has no %s text; add it to data/locale/%s.json."
				% [label, key, locale, locale]
			)
	for term: String in _place_terms_of(key):
		var allowed: Array = PLACE_TERMS[term]
		if not allowed.has(source_id) and not allowed.has(destination_id):
			checks.fail(
				("%s: prompt '%s' says \"%s\" but the door runs %s -> %s; the text names a "
					+ "room the door does not touch (NAMING-002's shape). Fix the prompt key "
					+ "or the connection, not just the wording.")
				% [label, key, term, source_id, destination_id or "<unregistered>"]
			)


## The place words a key contains, longest first, each consumed once: "container_yard"
## is matched whole and the bare "yard" cannot match inside it.
func _place_terms_of(key: String) -> Array[String]:
	var terms: Array[String] = []
	var length_sorted: Array = PLACE_TERMS.keys()
	length_sorted.sort_custom(func(a: String, b: String) -> bool: return a.length() > b.length())
	var rest := key
	for term: String in length_sorted:
		if rest.contains(term):
			terms.append(term)
			rest = rest.replace(term, " ")
	return terms
