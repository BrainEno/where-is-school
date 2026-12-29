class_name HighlightLayout
extends RefCounted
## Pure classification, label resolution, and screen-space de-overlapping for
## `HighlightOverlay` (holding Tab to reveal all visible interactables and exits).
##
## Keeping these rules in a `RefCounted` helper lets headless tests verify the
## classification and overlap solver without needing a live viewport or window.

enum Kind { OBJECT, TALK, EXIT }

const DEFAULT_MIN_GAP := 6.0
const DEFAULT_MARGIN := 14.0
const DEFAULT_ITERATIONS := 8


## Categorises an interactable into the visual mark `HighlightOverlay` draws:
## exits (`LocationExit`) get labelled pill badges, people get speech bubbles,
## and everything else (including non-exit `OUTLINE` props) gets the small
## look-green ring.
static func classify(interactable: Interactable) -> int:
	if interactable == null:
		return Kind.OBJECT
	if interactable is LocationExit:
		return Kind.EXIT
	if interactable.uses_talk_cue() or not String(interactable.speaker_id).is_empty():
		return Kind.TALK
	return Kind.OBJECT


## World-space point that the screen mark tracks for `interactable`.
static func world_anchor(interactable: Interactable) -> Vector3:
	if interactable == null:
		return Vector3.ZERO
	if classify(interactable) == Kind.TALK:
		return interactable.get_talk_marker_position()
	return interactable.get_marker_position()


## Concise localized label for an exit badge (falls back cleanly when autoloads
## are absent in isolated headless tests).
static func exit_label(interactable: Interactable, characters: CharacterDirectory = null) -> String:
	if interactable == null:
		return ""
	var override_key := interactable.get_prompt_override()
	if not override_key.is_empty():
		var resolved := DialogueInspectionHelper.resolve_prompt_key(
			override_key, interactable, characters
		)
		if not resolved.is_empty():
			return resolved
	if not interactable.prompt_key.is_empty():
		var resolved := DialogueInspectionHelper.resolve_prompt_key(
			interactable.prompt_key, interactable, characters
		)
		if not resolved.is_empty():
			return resolved
	return interactable.get_prompt()


## Separates overlapping screen-space marker rectangles while gently pulling each
## item back toward its original `anchor` and clamping inside the viewport.
##
## Each entry must carry:
##   - `"anchor"`: `Vector2` (projected screen point, unmodified)
##   - `"pos"`: `Vector2` (relaxed centre point, updated in place)
##   - `"size"`: `Vector2` (drawn width/height in pixels)
##   - `"kind"`: `int` (`Kind.OBJECT` / `Kind.TALK` / `Kind.EXIT`)
static func resolve_overlaps(
	items: Array[Dictionary],
	viewport_size: Vector2,
	min_gap: float = DEFAULT_MIN_GAP,
	margin: float = DEFAULT_MARGIN,
	iterations: int = DEFAULT_ITERATIONS
) -> Array[Dictionary]:
	var count := items.size()
	if count == 0:
		return items
	var min_x := margin
	var min_y := margin
	var max_x := maxf(viewport_size.x - margin, margin)
	var max_y := maxf(viewport_size.y - margin, margin)
	for index in count:
		var item := items[index]
		var anchor: Vector2 = item.get("anchor", Vector2.ZERO)
		item["pos"] = _clamp_centre(anchor, item.get("size", Vector2.ZERO), min_x, min_y, max_x, max_y)
	if count == 1:
		return items
	for _iter in iterations:
		var moved := false
		for i in count:
			for j in range(i + 1, count):
				var a := items[i]
				var b := items[j]
				var pos_a: Vector2 = a["pos"]
				var pos_b: Vector2 = b["pos"]
				var half_a: Vector2 = a["size"] * 0.5
				var half_b: Vector2 = b["size"] * 0.5
				var delta := pos_b - pos_a
				var need_x := half_a.x + half_b.x + min_gap
				var need_y := half_a.y + half_b.y + min_gap
				var overlap_x := need_x - absf(delta.x)
				var overlap_y := need_y - absf(delta.y)
				if overlap_x <= 0.0 or overlap_y <= 0.0:
					continue
				moved = true
				# Prefer separating vertically for exit pills and talk bubbles so
				# neighbouring labels stack cleanly rather than sliding sideways.
				var push := Vector2.ZERO
				if overlap_y <= overlap_x * 1.35:
					var sign_y := 1.0 if delta.y >= 0.0 else -1.0
					if absf(delta.y) < 0.001:
						sign_y = -1.0 if int(a.get("kind", 0)) >= int(b.get("kind", 0)) else 1.0
					push = Vector2(0.0, sign_y * overlap_y * 0.5)
				else:
					var sign_x := 1.0 if delta.x >= 0.0 else -1.0
					if absf(delta.x) < 0.001:
						sign_x = 1.0
					push = Vector2(sign_x * overlap_x * 0.5, 0.0)
				a["pos"] = pos_a - push
				b["pos"] = pos_b + push
		for index in count:
			var item := items[index]
			var cur: Vector2 = item["pos"]
			item["pos"] = _clamp_centre(cur, item["size"], min_x, min_y, max_x, max_y)
		if not moved:
			break
	return items


static func _clamp_centre(
	centre: Vector2,
	size: Vector2,
	min_x: float,
	min_y: float,
	max_x: float,
	max_y: float
) -> Vector2:
	var half := size * 0.5
	var lo_x := minf(min_x + half.x, (min_x + max_x) * 0.5)
	var hi_x := maxf(max_x - half.x, (min_x + max_x) * 0.5)
	var lo_y := minf(min_y + half.y, (min_y + max_y) * 0.5)
	var hi_y := maxf(max_y - half.y, (min_y + max_y) * 0.5)
	return Vector2(clampf(centre.x, lo_x, hi_x), clampf(centre.y, lo_y, hi_y))
