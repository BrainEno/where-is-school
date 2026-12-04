extends RefCounted
## What the thing under the crosshair actually is, keeping five names apart that a debug overlay
## easily blurs together (#395 developer mode: "distinguish node name / object id / glossary key /
## display name / localization key").
##
## For one interactable the game may carry all of:
##
## - **node name** - `Door` in the scene tree, a Godot identifier, unique only within its parent,
##   and the thing an artist renamed last week;
## - **object / interact id** - `interact_id` (`&"north_door"`), the stable name the story and the
##   save flags use. This is the one to quote in a bug report;
## - **glossary / prompt key** - `prompt_key` (`prompt.door_try`) or the inspection id that resolves
##   it, i.e. which row of `data/locale/*.json` the label comes from;
## - **display name** - what the player reads right now in the current language, which is a
##   *rendering* of the key and changes with the locale;
## - **localization key** - the same thing seen from the localization side, plus the other
##   language's reading, so a mismatch is visible in one glance.
##
## `describe()` returns all five with their sources labelled, and `problems()` lists the ones that
## disagree in a way that is a bug (a key with no table row, a literal prompt where a key was meant).
## Everything is read through the objects that already exist; nothing is derived from a filename.
##
## The interactable is read, never changed, and is held as a `WeakRef` when the panel keeps it, so an
## inspector that is open while a room unloads cannot keep the room alive.

const MAX_ROWS := 40


## Everything this file can honestly say about `interactable`.
## `{node, id, prompt_key, inspection_id, conversation, speaker, locale, display, other_locale,
## other_display, source, problems}`.
func describe(interactable: Interactable) -> Dictionary:
	if interactable == null or not is_instance_valid(interactable):
		return {"problems": ["没有选中任何可交互物。"]}
	var prompt_key := String(interactable.prompt_key)
	var inspection := String(interactable.inspection_id)
	var source := "literal prompt_text"
	if not prompt_key.is_empty():
		source = "prompt_key → L10n"
	elif not inspection.is_empty():
		# `DialogueController.get_interact_prompt()` serves an inspection's prompt from
		# `data/inspections/<locale>/*.json`, not from the L10n tables - so this is content, and
		# it is labelled as such instead of being blamed on a missing locale key.
		source = "inspection.prompt（data/inspections，不是 locale 表）"
	var locale := L10n.current
	var other := L10n.other_locale()
	var display := String(interactable.get_prompt())
	var row := {
		"node": String(interactable.name),
		"path": String(interactable.get_path()) if interactable.is_inside_tree() else "",
		"id": String(interactable.interact_id),
		"prompt_key": prompt_key,
		"inspection_id": inspection,
		"conversation": String(interactable.conversation_route),
		"speaker": String(interactable.speaker_id),
		"locale": locale,
		"display": display,
		"other_locale": other,
		"other_display": L10n.t_for(prompt_key, other) if not prompt_key.is_empty() and L10n.has_key(prompt_key, other) else "",
		"source": source,
		"problems": [],
	}
	var problems: Array = row["problems"]
	if not prompt_key.is_empty() and not L10n.has_key(prompt_key, locale):
		problems.append("prompt_key「%s」在当前语言 %s 里没有词条。" % [prompt_key, locale])
	if String(interactable.interact_id).is_empty():
		problems.append("这个交互物没有 interact_id：证据里只能记节点名，节点名会随改名丢失。")
	if prompt_key.is_empty() and inspection.is_empty():
		# The literal came from `prompt_text` on the node; it is what the player reads, and it is
		# also the one label this tool cannot translate or rename.
		problems.append("提示是写死的字面量（%s），切换语言不会变。" % display)
	return row


## The rows of the glossary the current label comes from, for the panel's glossary half:
## `[{key, current, other, other_locale, editable}]`. A literal prompt has no key and therefore no
## editable row, which is the distinction the panel must show rather than hide.
func glossary_entries() -> Array[Dictionary]:
	var rows: Array[Dictionary] = []
	var locale := L10n.current
	var other := L10n.other_locale()
	for key: String in L10n.keys(locale):
		if not _is_display_key(key):
			continue
		rows.append({
			"key": key,
			"current": L10n.t_for(key, locale),
			"other": L10n.t_for(key, other),
			"other_locale": other,
			"editable": L10n.has_key(key, other),
		})
		if rows.size() >= MAX_ROWS:
			break
	return rows


## Only the keys a person reads as a name or a prompt: `place.*` and `prompt.*`. The rest of the
## table (menu labels, hint verbs) is deliberately out of scope, so the editor cannot become a
## general text-field for strings whose layout was measured for their length.
func _is_display_key(key: String) -> bool:
	return key.begins_with("place.") or key.begins_with("prompt.")


## The keys the current label could be about, so the panel can open on the right row: the
## interactable's own key first, then the inspection's, then nothing.
func keys_for(row: Dictionary) -> Array[String]:
	var keys: Array[String] = []
	if not String(row.get("prompt_key", "")).is_empty():
		keys.append(String(row["prompt_key"]))
	var inspection := String(row.get("inspection_id", ""))
	if not inspection.is_empty():
		keys.append("inspection.%s.prompt" % inspection)
	return keys
