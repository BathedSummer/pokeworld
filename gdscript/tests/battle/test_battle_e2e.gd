extends Node
## G3 真实服务端 E2E 冒烟（真实 usum_test 世界 + 真实 WebSocket 传输 + java/server + showdown sidecar）。
##
## 先启动服务端（默认端口 8765，可用任选空闲端口），再运行：
##   $env:PW_E2E_URL='ws://127.0.0.1:8791'
##   godot --headless --path . res://gdscript/tests/battle/test_battle_e2e.tscn
## 未设置 PW_E2E_URL 时打印 SKIP 并以 0 退出（不依赖服务端，可安全重复运行）。
## 可选环境变量：PW_E2E_USER（默认随机 e2e_<n>，服务端首次登录自动注册）。
## 覆盖：真实登录 → B 发起 battle.request → battle.start → 点击招式按钮循环推进回合 →
##       battle.end → 结果面板 → 关闭 → 解锁移动 → 再次开战 → 逃跑按钮 → result=run → 清理。

const WORLD_SCENE := "res://scenes/usum/usum_test.tscn"

var _passed := 0
var _failed := 0
var _failures: Array[String] = []


func _ready() -> void:
	call_deferred("_run")


func _check(cond: bool, name: String, detail: String = "") -> void:
	if cond:
		_passed += 1
	else:
		_failed += 1
		_failures.append(name)
		print("FAIL %s%s" % [name, (" :: " + detail) if detail != "" else ""])


## 以真实时间（毫秒）为上限等待条件成立；网络往返依赖真实时钟（headless 的 process frame 不按实时节流）。
func _wait_until(cond: Callable, max_ms: int = 15000) -> bool:
	var deadline := Time.get_ticks_msec() + max_ms
	while not cond.call():
		if Time.get_ticks_msec() >= deadline:
			return bool(cond.call())
		await get_tree().create_timer(0.03).timeout
	return true


func _settle() -> void:
	for i in 4:
		await get_tree().physics_frame


func _press_b() -> void:
	var ev := InputEventKey.new()
	ev.keycode = KEY_B
	ev.physical_keycode = KEY_B
	ev.pressed = true
	Input.parse_input_event(ev)


## 目标地址来源：环境变量 PW_E2E_URL → 用户参数 --e2e-url=... → 本地文件 res://gdscript/tests/battle/e2e_url.txt（临时）。
func _e2e_url() -> String:
	var url := OS.get_environment("PW_E2E_URL").strip_edges()
	if url != "":
		return url
	for a in OS.get_cmdline_user_args():
		if str(a).begins_with("--e2e-url="):
			return str(a).substr("--e2e-url=".length()).strip_edges()
	var marker := "res://gdscript/tests/battle/e2e_url.txt"
	if FileAccess.file_exists(marker):
		return FileAccess.get_file_as_string(marker).strip_edges()
	return ""


func _e2e_trace() -> bool:
	return OS.get_environment("PW_E2E_TRACE") == "1" or FileAccess.file_exists("res://gdscript/tests/battle/e2e_trace.txt")


func _run() -> void:
	var url := _e2e_url()
	if url == "":
		print("E2E SKIP: PW_E2E_URL not set")
		get_tree().quit(0)
		return

	var world: Node3D = (load(WORLD_SCENE) as PackedScene).instantiate()
	add_child(world)
	for i in 5:
		await get_tree().process_frame
	# java/server 只认 placeholder_a / placeholder_b 两张地图；世界默认可能停在导入的真实地图上，先切到占位地图。
	if str(world.get_map_id()) != "placeholder_a":
		world.load_map("placeholder_a")
		for i in 5:
			await get_tree().process_frame
	var net: Node = world.net
	var session = net.session
	var ctl: Node = net.get_battle()
	var ui: Variant = ctl.get_ui()
	var user := OS.get_environment("PW_E2E_USER")
	if user == "":
		user = "e2e_%d" % int(Time.get_ticks_usec() % 100000000)
	print("E2E url=%s user=%s" % [url, user])

	net.ui.set_inputs(url, user, "pw-e2e-pass")
	if _e2e_trace():
		session.state_changed.connect(func(s: int) -> void: print("E2E state -> %d phase=%s ready=%s" % [s, str(session.get_phase()), str(session.is_connected_ready())]))
		session.error_received.connect(func(code: String, message: String, ref_id: String) -> void: print("E2E error_received %s %s ref=%s" % [code, message, ref_id]))
		session.protocol_warning.connect(func(d: String) -> void: print("E2E protocol_warning %s" % d))
		session.connection_lost.connect(func(reason: String) -> void: print("E2E connection_lost %s" % reason))
	_check(net.connect_from_ui(), "connect_started")
	var ready := await _wait_until(func() -> bool: return session.is_connected_ready(), 30000)
	_check(ready, "session_ready", "state=%d phase=%s" % [session.state, str(session.get_phase())])
	if not ready:
		_finish(world)
		return
	_check(not ctl.is_active() and not world.player.input_locked, "battle_inactive_after_login")

	# --- battle 1: B → battle.request → battle.start → 招式循环 → battle.end -----------
	_press_b()
	var started := await _wait_until(func() -> bool: return ctl.is_active() and ui.is_open() and ui.is_action_enabled(), 15000)
	_check(started, "battle_started_from_B", "active=%s open=%s enabled=%s" % [str(ctl.is_active()), str(ui.is_open()), str(ui.is_action_enabled())])
	_check(world.player.input_locked, "movement_locked_in_battle")
	if started:
		print("E2E battle.start: %s %s vs %s %s turn=%s moves=%s" % [ui.get_self_name(), ui.get_self_level_text(), ui.get_opponent_name(), ui.get_opponent_level_text(), ui.get_turn_text(), str(ui.get_move_order())])
		var actions := 0
		var guard := 0
		while not ctl.is_finished() and not ui.is_result_visible() and guard < 40:
			guard += 1
			if ui.is_action_enabled():
				var order: Array = ui.get_move_order()
				if order.is_empty():
					_check(false, "has_move_buttons")
					break
				var mv := str(order[0])
				ui.get_move_button(mv).pressed.emit()
				actions += 1
				# 等待本回合结算（重新可操作）或战斗结束（最长约 10 秒）
				await _wait_until(func() -> bool: return ctl.is_finished() or ui.is_result_visible() or ui.is_action_enabled(), 10000)
			else:
				await get_tree().process_frame
		_check(actions >= 1, "sent_move_actions", "actions=%d" % actions)
		_check(ctl.is_finished(), "battle_1_finished", "active=%s enabled=%s" % [str(ctl.is_active()), str(ui.is_action_enabled())])
		_check(ui.is_result_visible(), "battle_1_result_visible")
		print("E2E battle 1 result: %s | %s | actions=%d" % [ui.get_result_text(), ui.get_result_sub_text(), actions])
		ui.get_dismiss_button().pressed.emit()
		await _wait_until(func() -> bool: return not ui.is_open(), 3000)
		await _settle()  # input_locked 由 usum_world._physics_process 刷新，等几帧再断言
		_check(not ctl.is_active() and not ui.is_open(), "battle_1_closed")
		_check(not world.player.input_locked, "movement_unlocked_after_battle_1")

	# --- battle 2: B → battle.start → 逃跑 → battle.end result=run --------------------
	_press_b()
	var started2 := await _wait_until(func() -> bool: return ctl.is_active() and ui.is_open() and ui.is_action_enabled(), 15000)
	_check(started2, "battle_2_started")
	if started2:
		ui.get_run_button().pressed.emit()
		var ended2 := await _wait_until(func() -> bool: return ctl.is_finished() and ui.is_result_visible(), 15000)
		_check(ended2, "battle_2_run_ended")
		if ended2:
			print("E2E battle 2 result: %s | %s" % [ui.get_result_text(), ui.get_result_sub_text()])
			_check(ui.get_result_text() == "成功逃走了！", "run_result_text", ui.get_result_text())
		ui.get_dismiss_button().pressed.emit()
		await _wait_until(func() -> bool: return not ui.is_open(), 3000)
		await _settle()
		_check(not ctl.is_active() and not world.player.input_locked, "cleanup_after_run")

	_check(session.is_connected_ready(), "session_still_ready_at_end")
	_finish(world)


func _finish(world: Node) -> void:
	remove_child(world)
	world.free()
	print("BATTLE E2E TEST SUMMARY passed=%d failed=%d" % [_passed, _failed])
	if _failed > 0:
		print("BATTLE E2E TEST FAILURES: " + ", ".join(_failures))
	get_tree().quit(1 if _failed > 0 else 0)
