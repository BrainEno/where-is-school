class_name RunRecapComposer
extends RefCounted
## Pure summary of one completed slice run, derived solely from existing state.
##
## No new save fields are introduced: knowledge counts come from `JournalPage`,
## visited places from `JournalRoute`, and check counts from recorded `check:`
## flags in `GameState`.

const CHECK_PREFIX := "check:"


static func compose(
	entries: Array[NarrativeEntry],
	catalog: JournalCatalog,
	locations: LocationCatalog,
	flags: Object,
	locale: String
) -> Dictionary:
	var page := JournalPage.compose(entries, catalog, locale, JournalPage.ALL)
	var counts: Dictionary = page.get("counts", JournalPage.empty_counts())
	var place_counts: Dictionary = page.get("place_counts", {})
	var route := JournalRoute.compose(locations, flags, place_counts)
	var place_keys: PackedStringArray = []
	for row: Dictionary in route:
		var key := String(row.get("place_key", ""))
		if not key.is_empty():
			place_keys.append(key)
	var check_stats := _count_checks(flags)
	var observed := int(counts.get(NarrativeEntry.Source.OBSERVED, 0))
	var reported := int(counts.get(NarrativeEntry.Source.REPORTED, 0))
	var recalled := int(counts.get(NarrativeEntry.Source.RECALLED, 0))
	var imagined := int(counts.get(NarrativeEntry.Source.IMAGINED, 0))
	return {
		"observed": observed,
		"reported": reported,
		"recalled": recalled,
		"imagined": imagined,
		"total_entries": observed + reported + recalled + imagined,
		"place_keys": place_keys,
		"checks_attempted": int(check_stats["attempted"]),
		"checks_succeeded": int(check_stats["succeeded"]),
	}


static func format_lines(recap: Dictionary) -> PackedStringArray:
	var lines: PackedStringArray = []
	if recap.is_empty():
		return lines
	lines.append(L10n.t("recap.heading"))
	lines.append(L10n.t("recap.entries", {
		"observed": int(recap.get("observed", 0)),
		"reported": int(recap.get("reported", 0)),
		"recalled": int(recap.get("recalled", 0)),
		"imagined": int(recap.get("imagined", 0)),
	}))
	var place_keys: PackedStringArray = recap.get("place_keys", PackedStringArray())
	var names: PackedStringArray = []
	for key: String in place_keys:
		names.append(L10n.t(key) if L10n.has_key(key) else key)
	if not names.is_empty():
		lines.append(L10n.t("recap.places", {"places": L10n.t("journal.route_separator").join(names)}))
	else:
		lines.append(L10n.t("recap.places_none"))
	var attempted := int(recap.get("checks_attempted", 0))
	var succeeded := int(recap.get("checks_succeeded", 0))
	if attempted > 0:
		lines.append(L10n.t("recap.checks", {"succeeded": succeeded, "attempted": attempted}))
	else:
		lines.append(L10n.t("recap.checks_none"))
	return lines


static func format_text(recap: Dictionary) -> String:
	return "\n".join(format_lines(recap))


static func _count_checks(flags: Object) -> Dictionary:
	var attempted := 0
	var succeeded := 0
	if flags == null or not flags.has_method("get_snapshot"):
		return {"attempted": 0, "succeeded": 0}
	var snap: Variant = flags.call("get_snapshot")
	if not (snap is Dictionary):
		return {"attempted": 0, "succeeded": 0}
	for key: Variant in (snap as Dictionary).keys():
		if not String(key).begins_with(CHECK_PREFIX):
			continue
		var record: Variant = (snap as Dictionary)[key]
		if record is Dictionary:
			attempted += 1
			if bool((record as Dictionary).get("success", false)):
				succeeded += 1
	return {"attempted": attempted, "succeeded": succeeded}
