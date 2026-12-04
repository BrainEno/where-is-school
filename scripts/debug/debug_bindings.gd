extends RefCounted
## Where a developer's own Debug Mode keys are remembered - and the only place that reads or
## writes them.
##
## The preferences file (`user://settings.cfg`) has exactly one writer per section-owner, and
## `SettingsManager` is the owner of `[authoring]`. Debug Mode is not that node and must not
## become a second writer of the same file: a debug key saved at the wrong moment would drop the
## volume the player changed a minute earlier. But it is also not something `SettingsManager`
## should grow (it is already at its size limit, and a tool a release export does not carry has
## no business in the settings of a released game).
##
## So this file owns a key of its own, in the same file, through `SettingsStore` - the class that
## exists precisely so the path and the write discipline are not re-implemented. It writes one
## key and preserves everything else, which is the contract `SettingsStore.write()` documents.
##
## **What is stored is a keycode per action** (`{"open": 4194345, ...}`), never a label or a
## chord string: a stored number cannot be misread as a different key by a later release, and a
## value that is not a key is ignored rather than guessed at. A refused write is returned, not
## thrown - the rebind still applies to this run, and the page says the file did not take it.

const DebugKeys := preload("res://scripts/debug/debug_keys.gd")
const SettingsStore := preload("res://scripts/save/settings_store.gd")

const SECTION := "authoring"
const KEY := "debug_tools"


## The stored bindings, filtered to the actions that exist and the values that are keys. Empty
## when nothing is stored, when the file cannot be read, or when every value is nonsense - the
## defaults are always usable, which is what makes an empty set safe.
static func load_bindings() -> Dictionary:
	var config := SettingsStore.open()
	if not config.has_section_key(SECTION, KEY):
		return {}
	var stored: Variant = config.get_value(SECTION, KEY)
	if not stored is Dictionary:
		return {}
	var out := {}
	var values := stored as Dictionary
	for action: StringName in DebugKeys.ACTIONS:
		var value: Variant = values.get(String(action), null)
		if value is int and int(value) > 0:
			out[String(action)] = int(value)
	return out


## Saves the bindings. Returns the `Error` the file gave: `OK` means the next launch remembers,
## and anything else means this run only. Only the actions Debug Mode owns are written, so a
## hand-added key in the file is not silently deleted by a rebind of a different action.
static func save_bindings(bindings: Dictionary) -> int:
	var clean := {}
	for action: StringName in DebugKeys.ACTIONS:
		var value: Variant = bindings.get(String(action), null)
		if value is int and int(value) > 0:
			clean[String(action)] = int(value)
	var config := SettingsStore.open()
	config.set_value(SECTION, KEY, clean)
	var report := {}
	var error := SettingsStore.write(config, report)
	if error != OK and OS.is_debug_build():
		push_warning("DebugMode: rebound keys were not saved (%s); this run only." % String(
			report.get("step", "write")))
	return error


## Drops every stored binding, back to `DebugKeys.DEFAULT_KEYS`.
static func clear_bindings() -> int:
	var config := SettingsStore.open()
	if not config.has_section_key(SECTION, KEY):
		return OK
	config.erase_section_key(SECTION, KEY)
	var report := {}
	return SettingsStore.write(config, report)
