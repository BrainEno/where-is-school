extends RefCounted
## Atomic session patch and Git-reviewable handoff bundle writer for the Developer
## Workbench (`scripts/debug/`). Always writes under `user://debug_mode/` or an explicit
## absolute directory outside `res://`; never modifies shipped game files.

const Journal := preload("res://scripts/story_editor/draft_journal.gd")
const Patch := preload("res://scripts/story_editor/dialogue_patch.gd")

const STORY_PATCH_DIR := "user://debug_mode/story_patch"
const STORY_PATCH_LATEST := "user://debug_mode/story_patch/story_patch_latest.json"
const HANDOFF_DIR := "user://debug_mode/handoff"
const BUNDLE_FORMAT := "where-is-school/workbench-bundle"
const BUNDLE_VERSION := 1


static func applied_chapter_ids(store: RefCounted) -> Array[String]:
	var ids: Array[String] = []
	if store == null:
		return ids
	var entries: Variant = store.get("_entries")
	if entries is Dictionary:
		for ch: Variant in (entries as Dictionary).keys():
			ids.append(String(ch))
	ids.sort()
	return ids


static func journal_sequence(store: RefCounted) -> int:
	if store == null:
		return 0
	var journal: Variant = store.get("_journal")
	if journal != null and journal.has_method("sequence"):
		return int(journal.call("sequence"))
	return 0


static func pending_en_count(store: RefCounted, chapter: String = "") -> int:
	if store == null:
		return 0
	var mirrors: Variant = store.get("_mirrors")
	if not (mirrors is Dictionary):
		return 0
	if not chapter.is_empty():
		var m: Dictionary = (mirrors as Dictionary).get(chapter, {})
		return (m.get("pending", []) as Array).size()
	var total := 0
	for m: Variant in (mirrors as Dictionary).values():
		if m is Dictionary:
			total += ((m as Dictionary).get("pending", []) as Array).size()
	return total


## Atomically updates the cumulative story patch JSON for the running session.
static func write_session_story_patch(store: RefCounted, patch_path_override: String = "") -> Dictionary:
	if store == null:
		return {"ok": false, "path": "", "absolute_path": "", "error": "工作区未初始化。"}
	var changes := int(store.call("change_count"))
	if changes <= 0 and not bool(store.call("has_exportable_changes")):
		return {
			"ok": true, "path": "", "absolute_path": "",
			"digest": "", "changes": 0, "pending_en": 0, "error": "",
		}
	var target_path := STORY_PATCH_LATEST if patch_path_override.strip_edges().is_empty() else patch_path_override
	var json_text := String(store.call("export_json"))
	var err := Journal.write_checked(target_path, json_text)
	if err != OK:
		return {
			"ok": false, "path": "", "absolute_path": "",
			"digest": "", "changes": changes,
			"pending_en": pending_en_count(store),
			"error": "写入待提交补丁失败（错误 %d）。" % err,
		}
	var abs_path := ProjectSettings.globalize_path(target_path)
	return {
		"ok": true,
		"path": target_path,
		"absolute_path": abs_path,
		"digest": json_text.sha256_text(),
		"changes": changes,
		"pending_en": pending_en_count(store),
		"error": "",
	}


## Checks that a caller-supplied export directory is absolute and outside the project root.
static func is_outside_project(path: String) -> bool:
	if path.strip_edges().is_empty() or not path.is_absolute_path() or path.begins_with("res://"):
		return false
	var abs_path := ProjectSettings.globalize_path(path).replace("\\", "/").simplify_path().trim_suffix("/")
	var project := ProjectSettings.globalize_path("res://").replace("\\", "/").simplify_path().trim_suffix("/")
	if OS.has_feature("windows") or OS.has_feature("macos"):
		abs_path = abs_path.to_lower()
		project = project.to_lower()
	return abs_path != project and not abs_path.begins_with(project + "/")


## Writes a self-contained handoff folder containing the dialogue draft, validated
## bilingual chapter candidates, any glossary locale patch, and a MANIFEST.json with
## exact commands for reviewing or applying them to a Git working tree.
static func export_handoff_bundle(
	store: RefCounted, glossary_overlay: RefCounted, target_dir_override: String = ""
) -> Dictionary:
	var has_story := store != null and bool(store.call("has_exportable_changes"))
	var locale_keys: Array = []
	if glossary_overlay != null and glossary_overlay.has_method("changed_keys"):
		locale_keys = glossary_overlay.call("changed_keys")
	var has_locale := not locale_keys.is_empty()
	if not has_story and not has_locale:
		return {
			"ok": false, "dir": "", "absolute_dir": "", "files": [],
			"summary": "当前没有可导出的剧情或术语修改。",
			"error": "当前没有可导出的剧情或术语修改。",
		}

	var out_dir := ""
	if not target_dir_override.strip_edges().is_empty():
		if not is_outside_project(target_dir_override):
			return {
				"ok": false, "dir": "", "absolute_dir": "", "files": [],
				"summary": "导出目录必须位于项目目录之外的绝对路径。",
				"error": "导出目录必须位于项目目录之外的绝对路径。",
			}
		out_dir = target_dir_override.trim_suffix("/")
	else:
		var stamp := Time.get_datetime_string_from_system(true).replace(":", "-")
		out_dir = "%s/workbench_bundle_%s_%d" % [HANDOFF_DIR, stamp, Time.get_ticks_usec() % 100000]

	var abs_dir := ProjectSettings.globalize_path(out_dir)
	var mk_err := DirAccess.make_dir_recursive_absolute(abs_dir)
	if mk_err != OK and not DirAccess.dir_exists_absolute(abs_dir):
		return {
			"ok": false, "dir": "", "absolute_dir": "", "files": [],
			"summary": "无法创建导出目录：%s" % error_string(mk_err),
			"error": "无法创建导出目录：%s" % error_string(mk_err),
		}

	var written: Array[String] = []
	var modified_chapters: Array[String] = []
	var skipped_chapters: Dictionary = {}
	var commands: Array[String] = []
	var pending_en := 0
	var story_changes := 0

	if has_story:
		story_changes = int(store.call("change_count"))
		pending_en = pending_en_count(store)
		var draft_path := out_dir.path_join("dialogue_draft.json")
		var err := Journal.write_checked(draft_path, String(store.call("export_json")))
		if err != OK:
			return _fail_write(out_dir, abs_dir, "dialogue_draft.json", err)
		written.append("dialogue_draft.json")
		var abs_draft := ProjectSettings.globalize_path(draft_path)
		commands.append(
			"python3 tools/review_author_draft.py \"%s\" --output \"%s\""
			% [abs_draft, abs_dir.path_join("reviewed_copy")]
		)
		var chapters := applied_chapter_ids(store)
		for ch_var: Variant in chapters:
			var ch := String(ch_var)
			var exported: Dictionary = store.call("export_chapter", ch)
			if exported.has("error"):
				skipped_chapters[ch] = String(exported["error"])
				continue
			modified_chapters.append(ch)
			var files_dict: Dictionary = exported.get("files", {})
			for rel: Variant in files_dict.keys():
				var rel_path := "chapters/%s/%s" % [ch, String(rel)]
				var ferr := Journal.write_checked(out_dir.path_join(rel_path), String(files_dict[rel]))
				if ferr != OK:
					return _fail_write(out_dir, abs_dir, rel_path, ferr)
				written.append(rel_path)

	if has_locale:
		var locale_dict: Dictionary = glossary_overlay.call("render_patch")
		var locale_path := out_dir.path_join("locale_patch.json")
		var lerr := Journal.write_checked(locale_path, JSON.stringify(locale_dict, "\t", false) + "\n")
		if lerr != OK:
			return _fail_write(out_dir, abs_dir, "locale_patch.json", lerr)
		written.append("locale_patch.json")
		var abs_locale := ProjectSettings.globalize_path(locale_path)
		commands.append(
			"python3 tools/authoring/apply_locale_patch.py \"%s\" --write" % abs_locale
		)

	var manifest := {
		"format": BUNDLE_FORMAT,
		"version": BUNDLE_VERSION,
		"created_utc": Time.get_datetime_string_from_system(true) + "Z",
		"base_commit": ProjectSettings.get_setting("authoring/base_commit", "local"),
		"story_changes": story_changes,
		"pending_en": pending_en,
		"modified_chapters": modified_chapters,
		"skipped_chapters": skipped_chapters,
		"locale_keys": locale_keys,
		"files": written,
		"apply_commands": commands,
		"note": "未改写 res://；请通过审阅工具或 Agent 审核后再提交至 Git 版本控制。",
	}
	var merr := Journal.write_checked(
		out_dir.path_join("MANIFEST.json"), JSON.stringify(manifest, "\t", false, true) + "\n"
	)
	if merr != OK:
		return _fail_write(out_dir, abs_dir, "MANIFEST.json", merr)
	written.append("MANIFEST.json")

	var summary := "已导出修改包（%d 个文件 · 剧情 %d 项 · 术语 %d 键）：%s" % [
		written.size(), story_changes, locale_keys.size(), abs_dir,
	]
	return {
		"ok": true,
		"dir": out_dir,
		"absolute_dir": abs_dir,
		"files": written,
		"summary": summary,
		"error": "",
	}


static func _fail_write(out_dir: String, abs_dir: String, rel: String, err: Error) -> Dictionary:
	var msg := "写入 %s 失败（错误 %d）。" % [rel, err]
	return {"ok": false, "dir": out_dir, "absolute_dir": abs_dir, "files": [], "summary": msg, "error": msg}
