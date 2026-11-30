extends Node
## Autoload `Loc`: the player's language choice, persisted between runs.
##
## All lookup logic lives in L10n (static, usable from headless tests). This node
## adds the two things a static class cannot: a `locale_changed` signal for the
## screens that have to redraw, and a saved preference.

signal locale_changed(locale: String)

## Where the preference is stored, and under which keys. The path and the key names live
## in `SettingsStore`, which `Settings` also reads: one file, one place that names it
## (issue #215). This node writes only `[display] locale`; every other key in the file
## belongs to `Settings` and is carried through untouched.
const SETTINGS_SECTION := SettingsStore.SECTION_DISPLAY
const SETTINGS_KEY := SettingsStore.KEY_LOCALE

var _last_error_count: int = 0

## The last refused save of the language preference, in `Settings.get_last_store_failure`'s
## shape - `{}` when the choice reached the file, else `{"step": String, "error": Error}` -
## so the screens can tell "switched for this run" from "saved" (#441). A save that goes
## through clears it.
var _store_failure := {}


func _ready() -> void:
	var errors := L10n.load_tables()
	_last_error_count = errors.size()
	for message in errors:
		push_error("Loc: %s" % message)
	var saved := _load_saved_locale()
	if not saved.is_empty():
		L10n.set_locale(saved)
	TranslationServer.set_locale(L10n.current)
	# The switch is available from the first frame, including on the title fade.
	process_mode = Node.PROCESS_MODE_ALWAYS


func _unhandled_input(event: InputEvent) -> void:
	if not event.is_action_pressed("toggle_language"):
		return
	get_viewport().set_input_as_handled()
	toggle()


func get_locale() -> String:
	return L10n.current


func other_locale() -> String:
	return L10n.other_locale()


func locale_name(locale: String = "") -> String:
	return L10n.locale_name(locale)


func available_locales() -> Array[String]:
	return L10n.available_locales()


## Returns true when the language actually changed: for this run, saved or not. Saving is a
## separate fact that never blocks the switch - `get_last_store_failure()` says whether the
## choice reached the file, and the screens that must warn about it read that (#441).
func set_locale(locale: String) -> bool:
	if not L10n.set_locale(locale):
		return false
	TranslationServer.set_locale(L10n.current)
	_save_locale(L10n.current)
	locale_changed.emit(L10n.current)
	return true


## The step `SettingsStore` refused the last save over, in `Settings.get_last_store_failure`'s
## shape: `{}` when the preference is on the file, else `{"step": String, "error": Error}`.
func get_last_store_failure() -> Dictionary:
	return _store_failure.duplicate(true)


func toggle() -> bool:
	return set_locale(L10n.other_locale())


func load_errors() -> Array[String]:
	return L10n.errors()


func _load_saved_locale() -> String:
	var config := ConfigFile.new()
	if SettingsStore.read(config) != OK:
		return ""
	return String(config.get_value(SETTINGS_SECTION, SETTINGS_KEY, ""))


func _save_locale(locale: String) -> void:
	# Load first, then set one key: this file is shared with `Settings`, and saving a
	# fresh `ConfigFile` would drop everything it wrote. The report is kept the way
	# `Settings._write` keeps it, refused step and all (#441).
	var config := SettingsStore.open()
	config.set_value(SETTINGS_SECTION, SETTINGS_KEY, locale)
	var report := {}
	var error := SettingsStore.write(config, report)
	_store_failure = report
	if error != OK:
		push_error("Loc: could not write %s (error %d)." % [SettingsStore.PATH, error])
