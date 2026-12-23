class_name JournalEntryRenderer
extends RefCounted
## Stateless UI builders for JournalPanel sections, comparison cards, entry rows,
## and filter tab focus linking. Uses MenuStyle and Palette tokens exclusively.
const StereotypeLedger = preload("res://scripts/narrative/stereotype_ledger.gd")


static func add_section(rows: VBoxContainer, section: Dictionary, first: bool, factor: float) -> void:
	if not first:
		var gap := Control.new()
		gap.custom_minimum_size = Vector2(0.0, 8.0)
		gap.mouse_filter = Control.MOUSE_FILTER_IGNORE
		rows.add_child(gap)
	var heading := MenuStyle.serif_label(
		L10n.t(String(section.get("place_key", JournalCatalog.ELSEWHERE_KEY))),
		MenuStyle.BODY_SIZE, factor, MenuStyle.EMBER, 0.3, 1
	)
	heading.name = "Section_%d" % rows.get_child_count()
	heading.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	heading.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	rows.add_child(heading)
	for row: Variant in section.get("rows", []):
		add_row(row as Dictionary, rows, factor)


static func add_comparison(rows: VBoxContainer, section: Dictionary, factor: float) -> void:
	var card := PanelContainer.new()
	# The frame is decorative; drags must reach the notebook's ScrollContainer.
	card.mouse_filter = Control.MOUSE_FILTER_PASS
	card.name = "Comparison_%s" % section["comparison_id"]
	var style := MenuStyle.panel_style()
	style.content_margin_left = 16.0
	style.content_margin_right = 16.0
	style.content_margin_top = 12.0
	style.content_margin_bottom = 12.0
	card.add_theme_stylebox_override(&"panel", style)
	rows.add_child(card)
	var column := VBoxContainer.new()
	column.add_theme_constant_override(&"separation", 10)
	card.add_child(column)
	var title := MenuStyle.paragraph(L10n.t(section["title_key"]), MenuStyle.ENTRY_SIZE, factor, MenuStyle.PAPER)
	title.name = "Topic"
	column.add_child(title)
	for row: Dictionary in section["rows"]:
		add_row(row, column, factor, true)
	var question := MenuStyle.paragraph(
		L10n.t(section["question_key"]), MenuStyle.BODY_SIZE, factor, MenuStyle.ACCENT
	)
	question.name = "Question"
	column.add_child(question)


static func add_row(
	row: Dictionary,
	parent: VBoxContainer,
	factor: float,
	show_place: bool = false
) -> void:
	var source := int(row.get("source", NarrativeEntry.Source.OBSERVED))
	var color := source_color(source)
	var line := HBoxContainer.new()
	line.name = "Row_%s" % String(row.get("entry_id", ""))
	line.add_theme_constant_override(&"separation", 12)
	line.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	line.set_meta(&"entry_id", row.get("entry_id", &""))
	line.set_meta(&"is_new", bool(row.get("is_new", false)))
	var mark := ColorRect.new()
	mark.name = "Mark"
	mark.color = Color(color, 0.8)
	mark.custom_minimum_size = Vector2(3.0, 0.0)
	mark.mouse_filter = Control.MOUSE_FILTER_IGNORE
	line.add_child(mark)
	var text := VBoxContainer.new()
	text.name = "Text"
	text.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	text.add_theme_constant_override(&"separation", 2)
	line.add_child(text)
	var parts := PackedStringArray([L10n.t(String(row.get("badge_key", "")))])
	if show_place:
		parts.append(L10n.t(String(row.get("place_key", JournalCatalog.ELSEWHERE_KEY))))
	var attribution := String(row.get("attribution", ""))
	if not attribution.is_empty():
		parts.append(attribution)
	if bool(row.get("is_new", false)):
		parts.append(L10n.t("journal.new"))
	var header := MenuStyle.paragraph(
		L10n.t("menu.caption_separator").join(parts), MenuStyle.SMALL_SIZE, factor, color
	)
	header.name = "Header"
	text.add_child(header)
	var body := MenuStyle.paragraph(
		String(row.get("text", "")), MenuStyle.BODY_SIZE, factor, MenuStyle.PAGE_TEXT
	)
	body.name = "Body"
	text.add_child(body)
	parent.add_child(line)


static func source_color(source: int) -> Color:
	return Palette.source_accent(NarrativeEntry.source_to_id(source))


static func filter_slug(filter: int) -> String:
	if filter == JournalPage.ALL:
		return "all"
	if filter == JournalPage.COMPARE:
		return "compare"
	if filter == JournalPage.STEREOTYPES:
		return "stereotypes"
	return NarrativeEntry.source_to_id(filter)


static func link_filter_focus(filter_buttons: Dictionary, order: Array[int]) -> void:
	var count := order.size()
	for index in count:
		var button: Button = filter_buttons[order[index]]
		var next: Button = filter_buttons[order[(index + 1) % count]]
		var previous: Button = filter_buttons[order[(index - 1 + count) % count]]
		button.focus_neighbor_right = button.get_path_to(next)
		button.focus_neighbor_left = button.get_path_to(previous)
		button.focus_neighbor_top = button.get_path_to(button)
		button.focus_neighbor_bottom = button.get_path_to(button)
		button.focus_next = button.focus_neighbor_right
		button.focus_previous = button.focus_neighbor_left


static func build_chrome(
	owner: Control,
	factor: float,
	outer_margin: float,
	mobile_enabled: bool,
	on_filter_pressed: Callable,
	on_filter_gui_input: Callable,
	on_close: Callable
) -> Dictionary:
	owner.add_child(MenuStyle.backdrop())
	var margin := MarginContainer.new()
	margin.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	margin.mouse_filter = Control.MOUSE_FILTER_IGNORE
	for side: String in ["left", "right", "top", "bottom"]:
		margin.add_theme_constant_override("margin_%s" % side, int(outer_margin))
	owner.add_child(margin)
	var center := CenterContainer.new()
	center.mouse_filter = Control.MOUSE_FILTER_IGNORE
	margin.add_child(center)
	var panel := PanelContainer.new()
	panel.name = "Panel"
	panel.add_theme_stylebox_override(&"panel", MenuStyle.sheet_style())
	center.add_child(panel)
	var column := VBoxContainer.new()
	column.add_theme_constant_override(&"separation", 10)
	panel.add_child(column)

	var scroll := ScrollContainer.new()
	scroll.name = "Scroll"
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	var context := column
	if mobile_enabled:
		context = VBoxContainer.new()
		context.name = "Reading"
		context.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		context.add_theme_constant_override(&"separation", 10)
		scroll.add_child(context)

	var title := MenuStyle.serif_label("", MenuStyle.TITLE_SIZE, factor, MenuStyle.PAPER, 0.6, 3)
	title.name = "Title"
	column.add_child(title)
	var subtitle := MenuStyle.paragraph("", MenuStyle.SMALL_SIZE, factor, MenuStyle.MUTED)
	subtitle.name = "Subtitle"
	context.add_child(subtitle)
	var route := MenuStyle.paragraph("", MenuStyle.SMALL_SIZE, factor, MenuStyle.ACCENT)
	route.name = "Route"
	context.add_child(route)
	var objective := MenuStyle.paragraph("", MenuStyle.SMALL_SIZE, factor, MenuStyle.PAGE_TEXT)
	objective.name = "Objective"
	context.add_child(objective)
	var progress := MenuStyle.paragraph("", MenuStyle.SMALL_SIZE, factor, MenuStyle.MUTED)
	progress.name = "ReadingProgress"
	progress.visible = false
	context.add_child(progress)
	context.add_child(MenuStyle.rule(56.0))

	var filters := HFlowContainer.new()
	filters.name = "Filters"
	filters.add_theme_constant_override(&"h_separation", 4 if mobile_enabled else 8)
	filters.add_theme_constant_override(&"v_separation", 4 if mobile_enabled else 6)
	column.add_child(filters)
	var order := JournalPage.filter_order()
	var filter_buttons := {}
	for filter: int in order:
		var tab_size := MenuStyle.SMALL_SIZE if mobile_enabled else MenuStyle.BODY_SIZE
		var button := MenuStyle.entry_button("", tab_size, factor)
		button.name = "Filter_%s" % filter_slug(filter)
		MenuStyle.style_form_entry(button)
		button.autowrap_mode = TextServer.AUTOWRAP_OFF
		button.toggle_mode = true
		button.pressed.connect(on_filter_pressed.bind(filter))
		button.gui_input.connect(on_filter_gui_input)
		filters.add_child(button)
		filter_buttons[filter] = button
	link_filter_focus(filter_buttons, order)

	var caveat := MenuStyle.paragraph("", MenuStyle.SMALL_SIZE, factor, MenuStyle.MUTED)
	caveat.name = "Caveat"
	context.add_child(caveat)

	column.add_child(scroll)
	var rows := VBoxContainer.new()
	rows.name = "Rows"
	rows.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	rows.add_theme_constant_override(&"separation", 10)
	var rows_parent: Control = context if mobile_enabled else scroll
	rows_parent.add_child(rows)
	var empty := MenuStyle.paragraph("", MenuStyle.BODY_SIZE, factor, MenuStyle.MUTED)
	empty.name = "Empty"
	empty.visible = false
	context.add_child(empty)

	var footer := HBoxContainer.new()
	footer.add_theme_constant_override(&"separation", 16)
	column.add_child(footer)
	var back := MenuStyle.page_entry("", MenuStyle.BODY_SIZE, factor)
	back.name = "Back"
	back.autowrap_mode = TextServer.AUTOWRAP_OFF
	back.pressed.connect(on_close)
	footer.add_child(back)
	var hint := MenuStyle.paragraph("", MenuStyle.SMALL_SIZE, factor, MenuStyle.MUTED)
	hint.name = "Hint"
	hint.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	footer.add_child(hint)

	return {
		"outer": margin,
		"panel": panel,
		"scroll": scroll,
		"title": title,
		"subtitle": subtitle,
		"route": route,
		"objective": objective,
		"progress": progress,
		"filters": filters,
		"filter_buttons": filter_buttons,
		"caveat": caveat,
		"rows": rows,
		"empty": empty,
		"back": back,
		"hint": hint,
	}


static func add_page_section(
	rows: VBoxContainer,
	filter: int,
	section: Dictionary,
	first: bool,
	factor: float
) -> void:
	if filter == JournalPage.COMPARE:
		add_comparison(rows, section, factor)
	elif filter == JournalPage.STEREOTYPES:
		add_stereotype_section(rows, section, first, factor)
	else:
		add_section(rows, section, first, factor)


static func add_stereotype_section(
	rows: VBoxContainer,
	section: Dictionary,
	first: bool,
	factor: float
) -> void:
	if not first:
		var gap := Control.new()
		gap.custom_minimum_size = Vector2(0.0, 8.0)
		gap.mouse_filter = Control.MOUSE_FILTER_IGNORE
		rows.add_child(gap)
	var heading := MenuStyle.serif_label(
		String(section.get("npc_label", String(section.get("npc_id", "")))),
		MenuStyle.BODY_SIZE, factor, MenuStyle.EMBER, 0.3, 1
	)
	heading.name = "StereotypeNpc_%s" % String(section.get("npc_id", ""))
	heading.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	rows.add_child(heading)
	for row: Variant in section.get("rows", []):
		add_stereotype_row(row as Dictionary, rows, factor)


static func add_stereotype_row(row: Dictionary, parent: VBoxContainer, factor: float) -> void:
	var state_str := String(row.get("state", StereotypeLedger.STATE_ACTIVE))
	var is_struck := state_str == StereotypeLedger.STATE_STRUCK
	var accent := MenuStyle.MUTED if is_struck else MenuStyle.ACCENT
	var line := HBoxContainer.new()
	line.name = "StereotypeRow_%s" % String(row.get("entry_id", ""))
	line.add_theme_constant_override(&"separation", 12)
	line.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	line.set_meta(&"entry_id", row.get("entry_id", &""))
	line.set_meta(&"stereotype_state", state_str)
	var mark := ColorRect.new()
	mark.name = "Mark"
	mark.color = Color(accent, 0.45 if is_struck else 0.85)
	mark.custom_minimum_size = Vector2(3.0, 0.0)
	mark.mouse_filter = Control.MOUSE_FILTER_IGNORE
	line.add_child(mark)
	var text_col := VBoxContainer.new()
	text_col.name = "Text"
	text_col.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	text_col.add_theme_constant_override(&"separation", 2)
	line.add_child(text_col)
	var badge_key := "journal.stereotype.struck" if is_struck else "journal.stereotype.active"
	var header := MenuStyle.paragraph(L10n.t(badge_key), MenuStyle.SMALL_SIZE, factor, accent)
	header.name = "Header"
	text_col.add_child(header)
	var raw_text := String(row.get("text", ""))
	if is_struck:
		var struck := RichTextLabel.new()
		struck.name = "Body"
		struck.bbcode_enabled = true
		struck.fit_content = true
		struck.scroll_active = false
		struck.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		struck.mouse_filter = Control.MOUSE_FILTER_IGNORE
		struck.add_theme_color_override(&"default_color", MenuStyle.MUTED)
		struck.add_theme_font_size_override(&"normal_font_size", maxi(12, roundi(MenuStyle.BODY_SIZE * factor)))
		struck.text = "[s]%s[/s]" % raw_text
		text_col.add_child(struck)
	else:
		var body := MenuStyle.paragraph(raw_text, MenuStyle.BODY_SIZE, factor, MenuStyle.PAGE_TEXT)
		body.name = "Body"
		text_col.add_child(body)
	parent.add_child(line)
