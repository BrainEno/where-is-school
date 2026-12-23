class_name JournalPanel
extends Control
## The notebook: everything the protagonist has come to know this run, and how he knows
## it.
##
## It reads `NarrativeState` - the log of observed, reported, recalled and imagined
## entries the dialogue and inspections record - and never writes to it or to the story
## flags. Each entry is drawn under the place it was learned in, with its kind of
## knowledge as a coloured badge, the person it came from when it came from someone, and
## a short caveat for the kind on show: something seen is not something understood, and
## something heard only proves somebody said it. Above the entries, a route line names the
## places this run has reached (`JournalRoute`, from flags the story already keeps), the
## objective on screen, and how much of the game's text has been read across every run
## (`ReadingProgress`, asked for through `set_progress_source`). That distinction is the game's (see
## `docs/PRODUCT_BRIEF.md`); the notebook is where the player can read it back.
## The Compare tab groups two related notes without changing their origin. Each card
## preserves the badges, places and attributions, and asks a question without adding
## an entry.
##
## Rows are worded from their identity, not from the stored text: a `JournalCatalog`
## built from the loaded content gives the words for an `entry_id` in the language on
## screen, so a language switch re-words the whole notebook and adds or loses nothing.
## An entry the content no longer knows keeps the words it was recorded with.
##
## "New" is presentation state only. Entries already in the log when the notebook comes
## into being (a Continue) or restored into it later are not news; entries recorded after
## that are, until the notebook has been closed once with them in it. Nothing about it is
## saved: the save format stays what ADR 0005 says it is.
##
## Built in code, set like the settings screen (one face, `MenuStyle.page_theme()`), and
## usable without a mouse: ←/→ move between tabs, Enter/A picks one, ↑/↓ and Page
## Up/Down scroll the page, and Esc/B, the menu button or the notebook key close it.

const MobileLayout := preload("res://scripts/ui/mobile_layout.gd")

signal closed

const PANEL_MAX_WIDTH := 940.0
const OUTER_MARGIN := 40.0
const SCROLL_STEP := 72.0

var _factor := 1.0
var _panel: PanelContainer = null
var _outer: MarginContainer
var _title: Label = null
var _subtitle: Label = null
var _route: Label = null
var _objective: Label = null
var _progress: Label = null
## Returns `ReadingProgress.measure()`'s dictionary; asked again on every rebuild.
var _progress_source: Callable = Callable()
var _filters: HFlowContainer = null
var _caveat: Label = null
var _scroll: ScrollContainer = null
var _rows: VBoxContainer = null
var _empty: Label = null
var _hint: Label = null
var _back: Button = null
## Notebook tab -> its button.
var _filter_buttons: Dictionary = {}
var _filter: int = JournalPage.ALL
var _catalog: JournalCatalog = null
var _locations: LocationCatalog = null
## The flags the page reads (`JournalRoute.dependencies`). Story flags are written
## constantly - arrivals, dialogue effects, the concussion countdown - and any other flag
## leaves every line on the page unchanged, so it must not rebuild it.
var _route_flags: Dictionary = {}
var _characters: CharacterDirectory = null
## entry_id -> true, for every entry that is not news any more.
var _read: Dictionary = {}
## The page on screen, as `JournalPage.compose()` returned it.
var _page: Dictionary = {}
var _rebuild_queued := false


func _init() -> void:
	name = "JournalPanel"
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_STOP
	visible = false


func _ready() -> void:
	theme = MenuStyle.page_theme()
	_factor = UiTextScale.current(self)
	var ui := JournalEntryRenderer.build_chrome(
		self, _factor, OUTER_MARGIN, MobileLayout.enabled,
		set_filter, _on_filter_gui_input, close
	)
	_outer = ui["outer"]
	_panel = ui["panel"]
	_scroll = ui["scroll"]
	_title = ui["title"]
	_subtitle = ui["subtitle"]
	_route = ui["route"]
	_objective = ui["objective"]
	_progress = ui["progress"]
	_filters = ui["filters"]
	_filter_buttons = ui["filter_buttons"]
	_caveat = ui["caveat"]
	_rows = ui["rows"]
	_empty = ui["empty"]
	_back = ui["back"]
	_hint = ui["hint"]

	var state := _narrative_state()
	if state != null:
		# What the log held before the notebook existed is not news (a Continue).
		mark_all_read()
		state.connect("entry_recorded", _on_entry_recorded)
		state.connect("entries_cleared", _on_entries_cleared)
		state.connect("entries_restored", _on_entries_restored)
		if state.has_signal("stereotype_changed"):
			state.connect("stereotype_changed", _on_stereotype_changed)
	var game_state := _game_state()
	if game_state != null:
		game_state.connect("story_flag_changed", _on_story_flag_changed)
		game_state.connect("story_state_replaced", _on_story_state_replaced)
	var settings := get_node_or_null(^"/root/Settings")
	if settings != null:
		settings.connect("setting_changed", _on_setting_changed)
		settings.connect("input_device_changed", _on_device_changed)
		settings.connect("bindings_changed", _refresh_hint)
	var loc := get_node_or_null(^"/root/Loc")
	if loc != null:
		loc.connect("locale_changed", _on_locale_changed)
	MobileLayout.watch(self, _fit)
	_rebuild()


# --- Public ---------------------------------------------------------------------------


## The content index rows are worded from. Without one, rows keep their stored words.
func set_catalog(catalog: JournalCatalog) -> void:
	_catalog = catalog
	if visible:
		_queue_rebuild()


func get_catalog() -> JournalCatalog:
	return _catalog


func has_catalog() -> bool:
	return _catalog != null


## The locations the route line is drawn from. Defaults to `data/story/locations.json`.
func set_locations(locations: LocationCatalog) -> void:
	_locations = locations
	if visible:
		_queue_rebuild()


func get_route_text() -> String:
	return _route.text if _route != null and _route.visible else ""


func get_objective_text() -> String:
	return _objective.text if _objective != null and _objective.visible else ""


## Where the reading progress comes from: a callable returning `ReadingProgress.measure()`'s
## dictionary (the dialogue controller's `get_reading_progress`). It is called each time the
## page is built, so reopening the notebook always shows the current numbers.
func set_progress_source(source: Callable) -> void:
	_progress_source = source
	if visible:
		_queue_rebuild()


func has_progress_source() -> bool:
	return _progress_source.is_valid()


## The reading progress as drawn, or "" when it is not shown.
func get_progress_text() -> String:
	return _progress.text if _progress != null and _progress.visible else ""


## Names for "Q said so". Defaults to the shared cached directory.
func set_characters(characters: CharacterDirectory) -> void:
	_characters = characters


func open(filter: int = JournalPage.ALL) -> void:
	_filter = filter if _filter_buttons.has(filter) else JournalPage.ALL
	_factor = UiTextScale.current(self)
	UiTextScale.apply(self, _factor)
	_rebuild()
	show()
	move_to_front()
	_fit()
	focus_filter(_filter)
	_scroll.scroll_vertical = 0
	# Bring the first new entry into view once the rows have a layout.
	_scroll_to_first_new.call_deferred()


## Closes the notebook. Whatever was in it has now been seen.
func close() -> void:
	if not visible:
		return
	mark_all_read()
	hide()
	closed.emit()


func is_open() -> bool:
	return visible


func get_filter() -> int:
	return _filter


## Shows all records, a single source, or the pairs known in this run.
func set_filter(filter: int) -> void:
	if not _filter_buttons.has(filter):
		return
	_filter = filter
	_rebuild()
	_scroll.scroll_vertical = 0
	if visible:
		focus_filter(filter)


func focus_filter(filter: int) -> void:
	var button := _filter_buttons.get(filter) as Button
	if button != null and button.is_inside_tree() and button.is_visible_in_tree():
		button.grab_focus()


func get_filter_button(filter: int) -> Button:
	return _filter_buttons.get(filter) as Button


func get_back_button() -> Button:
	return _back


func get_scroll() -> ScrollContainer:
	return _scroll


func get_panel() -> PanelContainer:
	return _panel


## The page on screen (see `JournalPage.compose()`), a copy.
func get_page() -> Dictionary:
	return _page.duplicate(true)


func get_row_ids() -> Array[StringName]:
	return JournalPage.row_ids(_page)


func get_row_texts() -> PackedStringArray:
	return JournalPage.row_texts(_page)


## The place headings on screen, as drawn.
func get_section_titles() -> PackedStringArray:
	var titles := PackedStringArray()
	for child in _rows.get_children():
		if child is Label and String(child.name).begins_with("Section"):
			titles.append((child as Label).text)
	return titles


## The drawn header line of every row ("Seen · new"), in drawing order.
func get_row_headers() -> PackedStringArray:
	var headers := PackedStringArray()
	for child: Node in _entry_rows():
		var header := child.get_node_or_null(^"Text/Header") as Label
		if header != null:
			headers.append(header.text)
	return headers


func get_title_text() -> String:
	return _title.text if _title != null else ""


func get_caveat_text() -> String:
	return _caveat.text if _caveat != null else ""


func get_hint_text() -> String:
	return _hint.text if _hint != null else ""


func get_empty_text() -> String:
	return _empty.text if _empty != null and _empty.visible else ""


## Entries recorded since the notebook last closed with them in it.
func get_unread_count() -> int:
	var state := _narrative_state()
	if state == null:
		return 0
	var count := 0
	for entry: NarrativeEntry in state.call("get_entries"):
		if not _read.has(entry.entry_id):
			count += 1
	return count


func is_new(entry_id: StringName) -> bool:
	var state := _narrative_state()
	return state != null and bool(state.call("has_entry", entry_id)) and not _read.has(entry_id)


func mark_all_read() -> void:
	var state := _narrative_state()
	if state == null:
		return
	for entry: NarrativeEntry in state.call("get_entries"):
		_read[entry.entry_id] = true


# --- Building -------------------------------------------------------------------------


func _rebuild() -> void:
	_rebuild_queued = false
	if _rows == null:
		return
	var state := _narrative_state()
	var entries: Array[NarrativeEntry] = []
	if state != null:
		entries = state.call("get_entries")
	if _characters == null:
		_characters = CharacterDirectory.load_cached()
	var stereos: Dictionary = state.get_stereotypes_snapshot() if state != null and state.has_method("get_stereotypes_snapshot") else {}
	_page = JournalPage.compose(entries, _catalog, L10n.current, _filter, _read, _characters, stereos)

	_title.text = L10n.t("journal.title")
	_subtitle.text = L10n.t("journal.subtitle")
	_refresh_route()
	_back.text = L10n.t("menu.back")
	var counts: Dictionary = _page.get("counts", {})
	for filter: Variant in _filter_buttons.keys():
		var button := _filter_buttons[filter] as Button
		button.text = L10n.t("journal.filter_count", {
			"label": L10n.t(JournalPage.filter_label_key(int(filter))),
			"count": int(counts.get(int(filter), 0)),
		})
		button.set_pressed_no_signal(int(filter) == _filter)
		if JournalPage.SOURCES.has(int(filter)):
			button.add_theme_color_override(&"font_color", _source_color(int(filter)))
	_caveat.text = L10n.t(JournalPage.caveat_key(_filter))
	_caveat.add_theme_color_override(
		&"font_color",
		Color(_source_color(_filter), 0.85) if JournalPage.SOURCES.has(_filter) else MenuStyle.MUTED
	)

	for child in _rows.get_children():
		_rows.remove_child(child)
		child.queue_free()
	var first := true
	for section: Dictionary in _page.get("sections", []):
		JournalEntryRenderer.add_page_section(_rows, _filter, section, first, _factor)
		first = false
	var shown := int(_page.get("shown", 0))
	_empty.visible = shown == 0
	_rows.visible = shown > 0
	_scroll.visible = shown > 0 or MobileLayout.enabled
	if _filter == JournalPage.COMPARE:
		_empty.text = L10n.t("journal.empty_compare")
	elif int(_page.get("total", 0)) == 0:
		_empty.text = L10n.t("journal.empty")
	else:
		_empty.text = L10n.t("journal.empty_filter")
	_refresh_hint()


func _add_row(row: Dictionary, parent: VBoxContainer, show_place: bool = false) -> void:
	JournalEntryRenderer.add_row(row, parent, _factor, show_place)


func _refresh_route() -> void:
	if _route == null:
		return
	if _locations == null:
		_locations = LocationCatalog.load_all()
	_route_flags = JournalRoute.dependencies(_locations)
	var flags := _game_state()
	var rows := JournalRoute.compose(_locations, flags, _page.get("place_counts", {}))
	_route.text = JournalRoute.describe(rows)
	_route.visible = not _route.text.is_empty()
	var objective := JournalRoute.objective_text(flags)
	_objective.text = L10n.t("journal.objective", {"objective": objective}) \
		if not objective.is_empty() else ""
	_objective.visible = not _objective.text.is_empty()
	_refresh_progress()


func _refresh_progress() -> void:
	if _progress == null:
		return
	var progress: Dictionary = {}
	if _progress_source.is_valid():
		var measured: Variant = _progress_source.call()
		if measured is Dictionary:
			progress = measured
	_progress.text = ReadingProgress.describe(progress)
	_progress.visible = not _progress.text.is_empty()


func _refresh_hint() -> void:
	if _hint == null:
		return
	var pad := MenuStyle.using_gamepad(self)
	_hint.visible = not MobileLayout.enabled or pad
	_hint.text = L10n.t(
		"journal.hint_pad" if pad else "journal.hint_keyboard",
		{"close": MenuStyle.key(self, &"ui_cancel"), "confirm": MenuStyle.key(self, &"ui_accept")}
	)


func _queue_rebuild() -> void:
	if _rebuild_queued:
		return
	_rebuild_queued = true
	_rebuild.call_deferred()


func _scroll_to_first_new() -> void:
	if not visible or _rows == null:
		return
	for row: Node in _entry_rows():
		if bool(row.get_meta(&"is_new", false)):
			_scroll.ensure_control_visible(row as Control)
			return


func _entry_rows() -> Array[Node]:
	return _rows.find_children("Row_*", "HBoxContainer", true, false)


static func _source_color(source: int) -> Color:
	return JournalEntryRenderer.source_color(source)


static func _filter_slug(filter: int) -> String:
	return JournalEntryRenderer.filter_slug(filter)


func _unhandled_input(event: InputEvent) -> void:
	if not visible:
		return
	if event.is_action_pressed(&"ui_cancel") or event.is_action_pressed(&"pause") \
			or event.is_action_pressed(&"cancel") or _is_journal_key(event):
		if event is InputEventKey and (event as InputEventKey).echo:
			get_viewport().set_input_as_handled()
			return
		get_viewport().set_input_as_handled()
		close()
		return
	if event.is_action_pressed(&"ui_down") or event.is_action_pressed(&"ui_up") \
			or event.is_action_pressed(&"ui_page_down") or event.is_action_pressed(&"ui_page_up"):
		get_viewport().set_input_as_handled()
		_scroll_by_event(event)
		return
	if event is InputEventKey or event is InputEventJoypadButton:
		if not event.is_action_pressed(&"toggle_language") \
				and not event.is_action_pressed(&"toggle_fullscreen"):
			get_viewport().set_input_as_handled()


func _link_filter_focus(order: Array[int]) -> void:
	JournalEntryRenderer.link_filter_focus(_filter_buttons, order)


## ↑/↓ on a tab scroll the page instead of leaving the tab strip: the rows are text,
## not things to focus, so scrolling is the only thing up and down can mean here.
func _on_filter_gui_input(event: InputEvent) -> void:
	if event.is_action_pressed(&"ui_down") or event.is_action_pressed(&"ui_up") \
			or event.is_action_pressed(&"ui_page_down") or event.is_action_pressed(&"ui_page_up"):
		accept_event()
		_scroll_by_event(event)


func _scroll_by_event(event: InputEvent) -> void:
	var page := maxf(_scroll.size.y * 0.85, SCROLL_STEP)
	var step := SCROLL_STEP * maxf(_factor, 1.0)
	if event.is_action_pressed(&"ui_down"):
		scroll_by(step)
	elif event.is_action_pressed(&"ui_up"):
		scroll_by(-step)
	elif event.is_action_pressed(&"ui_page_down"):
		scroll_by(page)
	elif event.is_action_pressed(&"ui_page_up"):
		scroll_by(-page)


func scroll_by(pixels: float) -> void:
	if _scroll == null:
		return
	var bar := _scroll.get_v_scroll_bar()
	var limit := maxf(0.0, bar.max_value - bar.page)
	_scroll.scroll_vertical = int(clampf(float(_scroll.scroll_vertical) + pixels, 0.0, limit))


# --- Signals --------------------------------------------------------------------------


func _on_entry_recorded(_entry: NarrativeEntry) -> void:
	if visible:
		_queue_rebuild()


func _on_entries_cleared() -> void:
	_read.clear()
	_queue_rebuild()


## A restored log is the run picked up again, not news.
func _on_stereotype_changed(_npc: StringName, _id: StringName, _st: String) -> void:
	if visible:
		_queue_rebuild()


func _on_entries_restored(_count: int) -> void:
	mark_all_read()
	_queue_rebuild()


## The location, the objective or an arrival flag can each change the route line; any other
## flag changes nothing the page draws, so the expensive rebuild (`JournalPage.compose`
## plus every row and the reading-progress measurement) is not spent on it.
##
## Nothing is rebuilt before the first page exists, either: the route flags describe
## `_locations`, which only a rebuild loads, and the first page is the open call's to make.
func _on_story_flag_changed(flag: StringName, _previous: Variant, _value: Variant) -> void:
	if not visible or _page.is_empty() or not _route_flags.has(flag):
		return
	_queue_rebuild()


func _on_story_state_replaced() -> void:
	if visible and not _page.is_empty():
		_queue_rebuild()


func _on_setting_changed(key: StringName) -> void:
	if UiTextScale.is_text_size_key(key):
		_factor = UiTextScale.current(self)
		UiTextScale.apply(self, _factor)
		_queue_rebuild()
		_fit.call_deferred()


func _on_device_changed(_device: StringName) -> void:
	_refresh_hint()


func _on_locale_changed(_locale: String) -> void:
	_queue_rebuild()


# --- Layout ---------------------------------------------------------------------------


func _fit() -> void:
	if _panel == null:
		return
	var view := MobileLayout.safe_rect(self).size
	if MobileLayout.enabled:
		MobileLayout.inset(_outer)
		MobileLayout.enlarge(_back)
		for button: Button in _filter_buttons.values():
			MobileLayout.enlarge(button)
		MobileLayout.setup_scroll(_scroll)
	var width := minf(view.x - OUTER_MARGIN * 2.0, PANEL_MAX_WIDTH * maxf(_factor, 1.0))
	var height := view.y - OUTER_MARGIN * 2.0
	_panel.custom_minimum_size = Vector2(maxf(width, 320.0), maxf(height, 240.0))


static func _is_journal_key(event: InputEvent) -> bool:
	return InputMap.has_action(&"journal") and event.is_action_pressed(&"journal")


func _game_state() -> Node:
	if not is_inside_tree():
		return null
	return get_node_or_null(^"/root/GameState")


func _narrative_state() -> Node:
	if not is_inside_tree():
		return null
	return get_node_or_null(^"/root/NarrativeState")
