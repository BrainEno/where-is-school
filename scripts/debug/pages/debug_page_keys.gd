extends "res://scripts/debug/pages/debug_page_base.gd"
## What every key does, what it is bound to, and what conflicts with what.
##
## This page exists because a debug tool with invisible shortcuts is a tool only its author can
## use. It lists every debug action with its key, its label, and `DebugKeys.conflict()`'s
## answer when two actions claim the same key - the conflict is shown, not resolved silently,
## because a shortcut that works only sometimes is worse than one that never does.
##
## Reserved keys are listed with what holds them (the project's own `toggle_fullscreen`, the
## pause menu's Escape, the editor's F9) so a developer adding a tool sees the constraint before
## they pick a key, not after it fights the game.

const DebugKeys := preload("res://scripts/debug/debug_keys.gd")

var _rows: VBoxContainer


func _build() -> void:
	set_header("快捷键")
	_rows = VBoxContainer.new()
	_rows.name = "Rows"
	_rows.add_theme_constant_override(&"separation", 2)
	body().add_child(_rows)


func page_entered() -> void:
	refresh()


func refresh() -> void:
	for child: Node in _rows.get_children():
		child.queue_free()
	var conflicts := 0
	var rebinds: Dictionary = mode.get("key_rebinds") if mode != null else {}
	for action: StringName in DebugKeys.ACTIONS:
		var row_box := HBoxContainer.new()
		var name_label := label(String(DebugKeys.LABELS.get(action, action)),
			MenuStyle.SMALL_SIZE, Palette.TEXT)
		name_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		row_box.add_child(name_label)
		var key := DebugKeys.key_for(action, rebinds)
		var key_text := DebugKeys.key_name(key)
		var conflict := DebugKeys.conflict(action, key, rebinds)
		if not conflict.is_empty():
			conflicts += 1
			key_text += "（和 %s 冲突）" % conflict
		var key_label := label(key_text, MenuStyle.SMALL_SIZE,
			Palette.WARN if not conflict.is_empty() else Palette.PAPER)
		key_label.custom_minimum_size.x = 150.0
		row_box.add_child(key_label)
		_rows.add_child(row_box)
	_rows.add_child(rule())
	_rows.add_child(label("不能用（游戏或编辑器已占用）", MenuStyle.SMALL_SIZE, Palette.MUTED))
	var reserved: Dictionary = DebugKeys.RESERVED
	var keys: Array = reserved.keys()
	keys.sort()
	for key: int in keys:
		_rows.add_child(label(
			"%s：%s" % [DebugKeys.key_name(key), String(reserved[key])],
			MenuStyle.SMALL_SIZE, Palette.MUTED
		))
	set_footer(
		"没有冲突。" if conflicts == 0 else "%d 个快捷键冲突，冲突时按下不会执行任何一边。" % conflicts
	)
