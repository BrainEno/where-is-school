extends SceneTree
## `RenderingRoomTracker` 的行为测试（headless，不需要主场景）。
##
## 它管三件事，三件都单独测：找到宿主、接/断信号、把失效节点变成 null。
## 第三种是真实崩溃的来源——GDScript 把已释放实例赋给类型化变量会抛
## "Trying to assign invalid previously freed instance"，房间切走之后这条路一定会走。
##
## 运行：
##   godot --headless --path . --script res://tests/rendering_room_tracker_test.gd

const Harness = preload("res://tests/test_harness.gd")


## 一个满足能力契约（`load_location()` + `location_entered` 信号）的替身：
## tracker 用鸭子类型找宿主，所以不必是真正的 `LocationHost`。
class FakeHost:
	extends Node3D
	signal location_entered(location: Node, spawn_id: StringName)
	var current: Node = null
	func load_location(_path: String, _spawn: StringName, _player: Node) -> bool:
		return true
	func get_current() -> Node:
		return current


var checks := Harness.Checker.new()
var _root: Node3D


func _initialize() -> void:
	Harness.arm_watchdog(self, 60.0, "rendering_room_tracker_test.gd")
	Harness.stage = "setup"
	call_deferred("_run")


func _run() -> void:
	_root = Node3D.new()
	root.add_child(_root)

	Harness.stage = "static_contract"
	_check_static_contract()
	Harness.stage = "adopt"
	_check_adopt()
	Harness.stage = "signals"
	_check_signals()
	Harness.stage = "freed"
	_check_freed()

	Harness.finish(self, checks.failures,
		"房间跟踪：按能力契约找到宿主、接发信号、宿主被释放后不报错。")


func _check_static_contract() -> void:
	var plain := Node3D.new()
	checks.expect(not RenderingRoomTracker.is_location_host(plain),
		"没有 load_location()/location_entered 的节点被当成了宿主")
	plain.free()
	checks.expect(RenderingRoomTracker.is_location_host(FakeHost.new()),
		"满足能力契约的替身没有被认作宿主")
	# live_scope：null、普通值、活节点、已释放节点
	checks.expect(RenderingRoomTracker.live_scope(null) == null, "live_scope(null) 不是 null")
	checks.expect(RenderingRoomTracker.live_scope(3) == null, "live_scope(整数) 不是 null")
	var alive := Node3D.new()
	_root.add_child(alive)
	checks.expect(RenderingRoomTracker.live_scope(alive) == alive, "live_scope 弄丢了活节点")
	alive.free()
	checks.expect(RenderingRoomTracker.live_scope(alive) == null, "live_scope 没有把已释放节点变成 null")


func _check_adopt() -> void:
	var tracker := RenderingRoomTracker.new()
	checks.expect(tracker.adopt(null) == null, "adopt(null) 找到了宿主")
	var outer := Node3D.new()
	outer.name = "Outer"
	_root.add_child(outer)
	var deep := Node3D.new()
	deep.name = "Deep"
	outer.add_child(deep)
	var host := FakeHost.new()
	host.name = "LocationHost"
	deep.add_child(host)
	checks.expect(tracker.adopt(_root) == host, "没有在子树里找到宿主")
	checks.expect(tracker.host() == host, "找到之后 host() 不是它")
	# 已经是宿主本身时直接采用
	var direct := RenderingRoomTracker.new()
	checks.expect(direct.adopt(host) == host, "宿主自己作为根时没有被采用")
	# 找不到就是 null，不许乱猜。注意 `outer` 的子树此刻**有**宿主（上面那个），
	# 所以「没有宿主」的树必须另建一棵——上一版用了同一棵，测试自己把自己绊倒。
	var bare := Node3D.new()
	_root.add_child(bare)
	var none := RenderingRoomTracker.new()
	checks.expect(none.adopt(bare) == null, "在没有宿主的树里找到了宿主")
	bare.free()


func _check_signals() -> void:
	var tracker := RenderingRoomTracker.new()
	var host := FakeHost.new()
	_root.add_child(host)
	tracker.adopt(host)
	var received: Array = []
	var handler := func(location: Node, spawn: StringName) -> void:
		received.append([location, spawn])
	checks.expect(tracker.connect_host(handler), "接信号失败")
	checks.expect(tracker.connect_host(handler), "重复接信号返回 false")
	# 只接了一次：发一次事件只应收到一次
	var room := Node3D.new()
	_root.add_child(room)
	host.location_entered.emit(room, &"Door")
	checks.expect(received.size() == 1, "接两次导致收到了 %d 次" % received.size())
	checks.expect(received[0][0] == room and received[0][1] == &"Door", "信号参数不对")
	# current()：宿主挂着的房间
	host.current = room
	checks.expect(tracker.current() == room, "current() 没有返回宿主挂着的房间")
	# 断开之后不再收
	tracker.disconnect_host(handler)
	host.location_entered.emit(room, &"Door")
	checks.expect(received.size() == 1, "断开之后仍然收到信号")


func _check_freed() -> void:
	var tracker := RenderingRoomTracker.new()
	var host := FakeHost.new()
	_root.add_child(host)
	tracker.adopt(host)
	var room := Node3D.new()
	_root.add_child(room)
	tracker.set_location(room)
	checks.expect(tracker.location() == room, "set_location 之后取不到")
	# 房间被释放：location() / current() 必须给 null，而不是把失效实例塞给调用方。
	room.free()
	checks.expect(tracker.location() == null, "房间释放之后 location() 仍是失效实例")
	# 宿主被释放：host() / current() 给 null，断开信号不报错。
	var handler := func(_l: Node, _s: StringName) -> void: pass
	tracker.connect_host(handler)
	host.free()
	checks.expect(tracker.host() == null, "宿主释放之后 host() 仍是失效实例")
	checks.expect(tracker.current() == null, "宿主释放之后 current() 不是 null")
	tracker.disconnect_host(handler)
	checks.expect(not tracker.connect_host(handler), "宿主没了还能接信号")
