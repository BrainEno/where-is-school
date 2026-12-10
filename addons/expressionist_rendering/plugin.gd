@tool
extends EditorPlugin
## 表现主义渲染框架的编辑器入口。
##
## 它只做一件事：把配置面板放进底部面板。全部界面与逻辑在
## `ui/rendering_config_dock.gd` 与 `core/rendering_config_model.gd`，因此这个文件是唯一
## 碰编辑器 API 的地方——其余部分可以在编辑器外加载（截图脚本就是这么拍的）。
##
## 玩家构建里什么都没有：`addons/` 在导出预设里被排除，项目没有指向它的 autoload，
## 运行时脚本也不 preload 它。

const Dock := preload("res://addons/expressionist_rendering/ui/rendering_config_dock.gd")
const DOCK_TITLE := "渲染配置"
const DOCK_NAME := "ExpressionistRenderingDock"

var _dock: Control = null


func _enter_tree() -> void:
	# 无头编辑器（CI 的 `--import` 与 `--editor --quit`）没有面板，也没有人看。
	# 关键不是「省一个控件」，而是导入阶段文件系统扫描还没结束：此刻实例化面板并读
	# `assets/rendering/**` 的 `.tres`，引擎会直接 abort（exit 134，日志只剩一行 backtrace，
	# CI 上表现为「Import project resources 失败、没有任何输出」）。所以无头时什么都不装。
	if DisplayServer.get_name() == "headless":
		return
	_dock = Dock.new()
	_dock.name = DOCK_NAME
	add_control_to_bottom_panel(_dock, DOCK_TITLE)
	# Keep the dock registered but hidden until selected from the bottom-panel selector.
	# Dock remains registered but hidden until selected from the bottom-panel selector.


func _exit_tree() -> void:
	if _dock == null:
		return
	remove_control_from_bottom_panel(_dock)
	_dock.queue_free()
	_dock = null


func _reveal_dock() -> void:
	if _dock != null and is_instance_valid(_dock):
		make_bottom_panel_item_visible(_dock)
