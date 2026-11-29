extends SceneTree
## PLACE-LOCALE-TEST: the location registry and the `place.*` locale keys agree.
##
## NAMING-001 shipped with `place.gym`, `place.north_grove` and `place.laboratory`
## missing from both tables while those locations were fully walkable: the journal's
## route view and the pause menu fell back to the raw key, so a player's notebook showed
## "place.north_grove" instead of a name. What is asserted:
##
## 1. every location registered in `locations.json` has a `place.<id>` key in *both*
##    shipped locales (en and zh-CN), so a new location cannot land without its names;
## 2. the reverse: every `place.*` key in either table names a registered location, so
##    a renamed or removed id cannot leave a stale key behind;
## 3. no two locations in one language share a display name - the journal route lists
##    places by name, and two rooms called the same thing would be indistinguishable;
## 4. the locale tables themselves load without parse errors (a broken JSON file would
##    otherwise fall back to English silently, which is its own bug).
##
## The display strings are read straight from the tables, not through `L10n.t()`, so a
## missing key is a named failure here rather than a `[[key]]` seen somewhere in play.

const Harness = preload("res://tests/test_harness.gd")
const Connections = preload("res://tests/location_connection_support.gd")

const PLACE_PREFIX := "place."

var checks := Harness.Checker.new()


func _initialize() -> void:
	Harness.arm_watchdog(self, 120.0, "place_locale_test.gd")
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
		for locale: String in Locales.codes():
			_check_locale(world, locale)
	Harness.finish(
		self, checks.failures,
		"every registered location has a place name in both locales, and every place key names a location."
	)


func _check_locale(world: Dictionary, locale: String) -> void:
	# Display strings are read per locale: `set_locale` only moves the static cursor the
	# lookup reads, so the same key can be compared across both tables in one process.
	L10n.set_locale(locale)
	var ids := world.keys()
	ids.sort()
	# Forward: registry -> tables.
	var missing: Array[String] = []
	for id: String in ids:
		if not L10n.has_key(PLACE_PREFIX + id, locale):
			missing.append(PLACE_PREFIX + id)
	if not missing.is_empty():
		checks.fail(
			"%s: locations with no place name: %s. Add the keys to data/locale/%s.json."
			% [locale, ", ".join(missing), locale]
		)
	# Reverse: tables -> registry, plus duplicate display names.
	var seen_names: Dictionary = {}
	var stale: Array[String] = []
	for key: String in L10n.keys(locale):
		if not key.begins_with(PLACE_PREFIX):
			continue
		var id := key.trim_prefix(PLACE_PREFIX)
		if not world.has(id):
			stale.append(key)
			continue
		var display := L10n.t(key)
		if seen_names.has(display):
			checks.fail(
				"%s: '%s' and '%s' are both named \"%s\"; the journal route cannot tell them apart."
				% [locale, seen_names[display], key, display]
			)
		else:
			seen_names[display] = key
	if not stale.is_empty():
		checks.fail(
			"%s: place keys that name no registered location: %s."
			% [locale, ", ".join(stale)]
		)
	var count := 0
	for key: String in L10n.keys(locale):
		if key.begins_with(PLACE_PREFIX):
			count += 1
	print(
		"CONNECTION locale %s: %d place keys for %d registered locations" % [locale, count, world.size()]
	)
