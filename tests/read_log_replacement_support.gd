extends Node
## The read log's file replacement, for the cases the registered `dialogue_playback` checks
## do not reach: a copy that cannot be removed after a successful replacement (issue #374).
##
## Invoked by the registered `dialogue_playback` test, which owns the read log's other
## checks; this file is its support, not a test of its own. The fixtures live in the
## host's test folder, so nothing here touches the player's own files.

const Harness = preload("res://tests/test_harness.gd")

## The folder the fixtures live in. The host test owns it and sets it before the run.
var log_dir := "user://playback_test"

var checks := Harness.Checker.new()


## A read log whose removals can be made to fail. Only the two file operations a
## replacement uses are overridden, the same seam the host's own fault test uses.
class FailingLog extends ReadLog:
	## Every removal fails, the way a locked file reports it.
	var refuse_remove := false
	## A rename onto an existing file is refused, the way Windows reports it, so the swap
	## has to move the old log aside first and leave its copy behind when removal fails.
	var refuse_overwrite := false

	func _rename(from: String, to: String) -> Error:
		if refuse_overwrite and FileAccess.file_exists(to):
			return ERR_ALREADY_EXISTS
		return DirAccess.rename_absolute(from, to)

	func _remove(target: String) -> Error:
		if refuse_remove:
			return ERR_FILE_CANT_OPEN
		return DirAccess.remove_absolute(target)


## Runs the checks. Failures are collected on `checks`.
func run() -> void:
	_a_copy_that_cannot_be_removed_is_retired_by_a_later_write()
	_a_stopped_write_with_no_copy_does_not_break_the_next_start()


## A replacement that succeeds but cannot remove the old copy it kept: the save still
## reports success, the next start reads the new log rather than the old copy, and the
## next write that can remove files retires the copy.
func _a_copy_that_cannot_be_removed_is_retired_by_a_later_write() -> void:
	var path := _log_path("stale_copy")
	var backup := "%s.bak" % path
	var first := ReadLog.new(path)
	first.mark_read("conv:c/old", "en", "Old.")
	checks.expect(bool(first.flush().get("ok", false)), "A: the first log was not written.")

	# The old log is moved aside, the new one put in, and the copy that could not be
	# removed afterwards stays beside the log.
	var stuck := FailingLog.new(path)
	stuck.load_file()
	stuck.refuse_overwrite = true
	stuck.refuse_remove = true
	stuck.mark_read("conv:c/new", "en", "New.")
	var saved := stuck.flush()
	checks.expect(bool(saved.get("ok", false)),
		"A: a successful replacement reported failure when only a removal was refused: %s" % str(saved))
	checks.expect(not stuck.is_dirty(), "A: a saved log stayed dirty after a removal was refused.")

	var reread := ReadLog.new(path)
	checks.expect(reread.load_file() and reread.is_read("conv:c/new", "en", "New.")
		and reread.is_read("conv:c/old", "en", "Old."),
		"A: the log did not hold the newest lines after a refused removal.")

	# A later write that can remove files retires the copy.
	var later := ReadLog.new(path)
	later.load_file()
	later.mark_read("conv:c/later", "en", "Later.")
	checks.expect(bool(later.flush().get("ok", false)), "A: the later write failed.")
	checks.expect(not FileAccess.file_exists(backup),
		"A: the copy that could not be removed was never retired by a later write.")
	_remove(path)


## A write that stopped before any copy was made leaves nothing to recover. The next
## start must still come up, with an empty log and no crash.
func _a_stopped_write_with_no_copy_does_not_break_the_next_start() -> void:
	var path := _log_path("no_copy")
	_remove(path)
	_remove("%s.tmp" % path)
	_remove("%s.bak" % path)
	_write_text("%s.tmp" % path, "{ partly written")
	var read_log := ReadLog.new(path)
	checks.expect(read_log.load_file(), "A: a start with only a partly written copy failed.")
	checks.expect(not read_log.is_read("conv:c/none", "en", "None."),
		"A: a partly written copy was read as a log.")
	_remove("%s.tmp" % path)


func _log_path(tag: String) -> String:
	DirAccess.make_dir_recursive_absolute(log_dir)
	return "%s/%s.json" % [log_dir, tag]


func _write_text(path: String, text: String) -> void:
	var file := FileAccess.open(path, FileAccess.WRITE)
	file.store_string(text)
	file.close()


func _remove(target: String) -> void:
	if FileAccess.file_exists(target):
		DirAccess.remove_absolute(target)
