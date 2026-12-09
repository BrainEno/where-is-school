class_name RenderingRoomTracker
extends RefCounted
## 房间跟踪：找到 `LocationHost`，在它换房时告诉渲染管理器。
##
## 从 `RenderingManager` 里拆出来的单独职责，理由有三条：
##
## 1. 它是**唯一**知道「房间在哪一层」的地方。管理器只管拿到一个房间节点，
##    不关心它藏在哪个节点下、宿主是不是叫 `LocationHost`；
## 2. 「按能力契约找宿主」与「判断一个节点是否还活着」这一类逻辑有独立测试
##    （`tests/rendering_room_tracker_test.gd`），不需要起整个管理器；
## 3. 它挂在树上、持有信号连接，有明确的生命周期（`_exit_tree` 必须断开），
##    这件事与管理器的其它决定（Profile、质量档、过渡）没有关系。
##
## 它不读 Profile、不碰 Environment、不认识剧情。

## 宿主换了房间。参数是新的房间节点与库里的 spawn id。
signal location_bound(location: Node, spawn_id: StringName)

## 能力契约：有 `load_location()` 且有 `location_entered` 信号。
## 用鸭子类型而不是 `is LocationHost`，是为了让测试替身也能满足它。
static func is_location_host(node: Node) -> bool:
	return node != null and node.has_method("load_location") and node.has_signal("location_entered")


## 把「可能已经被释放」的对象变成可安全赋值的节点或 null。
##
## GDScript 把失效实例赋给类型化变量会报
## "Trying to assign invalid previously freed instance"——房间切走之后这件事一定会发生，
## 所以每一条从 `LocationHost` 或旧记录里取节点的路径都要经过这里。
static func live_scope(value: Variant) -> Node:
	# 顺序不能反：对**已释放**的实例做 `value is Object` 会报
	# "Left operand of 'is' is a previously freed instance"。
	# 先问「它是不是对象」（用 `typeof`，不碰对象本身），再问「它还活着」。
	if typeof(value) != TYPE_OBJECT:
		return null
	if not is_instance_valid(value):
		return null
	return value as Node


var _host: Node = null
## 当前绑定的房间。
var _location: Node = null


## 在 `root` 的子树里找宿主。`root` 是主场景（`Main`），宿主是它的子节点。
func adopt(root: Node) -> Node:
	if _host != null and is_instance_valid(_host):
		return _host
	if root == null:
		return null
	if is_location_host(root):
		_host = root
		return _host
	for node: Node in root.find_children("*", "Node3D", true, false):
		if is_location_host(node):
			_host = node
			return _host
	return null


## 接上宿主的信号。已经在同一个宿主上接过时不重复连接。
func connect_host(handler_callable: Callable) -> bool:
	if _host == null or not is_instance_valid(_host):
		return false
	if _host.location_entered.is_connected(handler_callable):
		return true
	_host.location_entered.connect(handler_callable)
	return true


## 断开。节点离开树时必须调用——否则宿主被释放之后信号连接还挂着。
func disconnect_host(handler_callable: Callable) -> void:
	if _host == null or not is_instance_valid(_host):
		return
	if _host.location_entered.is_connected(handler_callable):
		_host.location_entered.disconnect(handler_callable)


## 宿主现在挂着的房间（可能为 null）。
func current() -> Node:
	var host := live_scope(_host)
	if host == null or not host.has_method("get_current"):
		return null
	return live_scope(host.get_current())


func host() -> Node:
	return live_scope(_host)


func location() -> Node:
	_location = live_scope(_location)
	return _location


func set_location(value: Variant) -> void:
	_location = live_scope(value)
