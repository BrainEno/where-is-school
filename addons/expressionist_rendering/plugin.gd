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
	_dock = Dock.new()
	_dock.name = DOCK_NAME
	add_control_to_bottom_panel(_dock, DOCK_TITLE)
	# 作者启用插件就是为了用它，所以第一次显示出来；关掉后从底部面板选择器可以再打开。
	# 无头编辑器（CI 的导入步骤）没有面板可显示。
	if DisplayServer.get_name() != "headless":
		call_deferred("_reveal_dock")


func _exit_tree() -> void:
	if _dock == null:
		return
	remove_control_from_bottom_panel(_dock)
	_dock.queue_free()
	_dock = null


func _reveal_dock() -> void:
	if _dock != null and is_instance_valid(_dock):
		make_bottom_panel_item_visible(_dock)
