extends Node
## G3 战斗网络/世界集成测试（真实 usum_test 世界 + NetController + FakeTransport，无需服务端）。
##
## 运行：godot --headless --path . res://gdscript/tests/battle/test_battle_world.tscn
## 覆盖：离线按 B 不发请求、登录后按 B 发 battle.request（带 mapId）、聊天聚焦时 B 被禁用、
## battle.start → 战斗界面 + 玩家移动锁、battle.event → UI 刷新/解锁、按钮 → battle.action 载荷、
## battle.end → 结果面板 → 关闭后解锁移动、重连后服务端主动重发 battle.start 直接进战斗、
## 断线时战斗 UI 离线提示、重连后恢复输入、退出登录中止战斗并解锁。

const FakeTransport := preload("res://gdscript/tests/net/fake_transport.gd")
const NetSession := preload("res://gdscript/net/net_session.gd")

var _passed := 0
var _failed := 0
var _failures: Array[String] = []
var _transports: Array = []


func _ready() -> void:
	call_deferred("_run")


func _check(cond: bool, name: String, detail: String = "") -> void:
	if cond:
		_passed += 1
	else:
		_failed += 1
		_failures.append(name)
		print("FAIL %s%s" % [name, (" :: " + detail) if detail != "" else ""])


func _frames(n: int) -> void:
	for i in n:
		await get_tree().physics_frame


func _key(code: Key) -> InputEventKey:
	var ev := InputEventKey.new()
	ev.keycode = code
	ev.physical_keycode = code
	ev.pressed = true
	return ev


func _push_env(tr: RefCounted, type: String, payload: Dictionary, id: String = "s-1") -> void:
	tr.events.append({"type": "message", "text": JSON.stringify({"v": 1, "id": id, "type": type, "payload": payload})})


func _last_env(tr: RefCounted, type: String) -> Dictionary:
	for i in range(tr.sent.size() - 1, -1, -1):
		var parsed: Variant = JSON.parse_string(tr.sent[i])
		if typeof(parsed) == TYPE_DICTIONARY and str((parsed as Dictionary).get("type", "")) == type:
			return parsed
	return {}


## JSON 往返后数字都是 float，这里做数值容忍的载荷比较（字符串/布尔严格相等）。
func _payload_matches(actual: Variant, expected: Dictionary) -> bool:
	if typeof(actual) != TYPE_DICTIONARY:
		return false
	var a: Dictionary = actual
	if a.size() != expected.size():
		return false
	for k in expected:
		if not a.has(k):
			return false
		var av: Variant = a[k]
		var ev: Variant = expected[k]
		if typeof(ev) == TYPE_INT or typeof(ev) == TYPE_FLOAT:
			if typeof(av) != TYPE_INT and typeof(av) != TYPE_FLOAT:
				return false
			if float(av) != float(ev):
				return false
		elif av != ev:
			return false
	return true


func _count_env(tr: RefCounted, type: String) -> int:
	var n := 0
	for text in tr.sent:
		var parsed: Variant = JSON.parse_string(text)
		if typeof(parsed) == TYPE_DICTIONARY and str((parsed as Dictionary).get("type", "")) == type:
			n += 1
	return n


func _snapshot_payload(map_id: String, self_pos: Vector3) -> Dictionary:
	return {
		"mapId": map_id,
		"self": {"characterId": 11, "name": "爱丽丝", "pos": {"x": self_pos.x, "y": self_pos.y, "z": self_pos.z}, "yaw": 0.0},
		"players": [],
		"serverTime": 1000,
		"online": 1,
	}


func _start_payload(battle_id: String) -> Dictionary:
	return {
		"battleId": battle_id,
		"kind": "wild",
		"self": {"speciesId": "pikachu", "level": 25, "hp": 60, "maxHp": 60, "moves": ["thunderbolt", "quickattack"]},
		"opponent": {"speciesId": "rattata", "level": 5, "hp": 24, "maxHp": 24},
		"turn": 1,
	}


func _run() -> void:
	var scene: PackedScene = load("res://scenes/usum/usum_test.tscn")
	var world: Node3D = scene.instantiate()
	add_child(world)
	await _frames(3)

	var net: Node = world.net
	var session = net.session
	var ctl: Node = net.get_battle()
	var ui: Variant = ctl.get_ui()
	var map_id := str(world.get_map_id())

	_check(ctl != null and ui != null, "world_has_battle_controller_and_ui")
	_check(not net.is_battle_active(), "no_battle_at_boot")
	_check(not world.player.input_locked, "player_unlocked_at_boot")

	# --- offline: B does nothing (not logged in) -------------------------------------
	Input.parse_input_event(_key(KEY_B))
	await _frames(3)
	_check(session.state == NetSession.STATE_DISCONNECTED, "offline_B_keeps_disconnected")
	_check(not net.is_battle_active() and not ui.is_open(), "offline_B_does_not_open_battle")

	# --- online with FakeTransport ----------------------------------------------------
	session.transport_factory = func() -> RefCounted:
		var t: RefCounted = FakeTransport.new()
		_transports.append(t)
		return t
	_check(session.start("alice", "pw123456"), "fake_session_start")
	# FakeTransport 的 open 事件由测试推入，session 在下一次 poll 读到后才发 auth.login。
	await _frames(2)
	_check(_transports.size() == 1, "fake_transport_created")
	var tr: RefCounted = _transports[0]
	tr.events.append({"type": "open"})
	await _frames(4)
	_check(_count_env(tr, "auth.login") == 1, "auth_login_sent")
	_push_env(tr, "auth.ok", {"token": "tk-1", "character": {"id": 11, "name": "爱丽丝", "mapId": map_id}})
	await _frames(2)
	_check(session.get_phase() == NetSession.PHASE_ENTER_SENT, "world_enter_sent")
	_push_env(tr, "world.snapshot", _snapshot_payload(map_id, world.get_player_feet()))
	await _frames(2)
	_check(session.is_connected_ready(), "session_ready_after_snapshot")
	_check(not world.player.input_locked, "player_unlocked_when_online")
	_check(int(session.get_unknown_type_count()) == 0, "no_unknown_types_during_login")

	# --- chat focus disables B --------------------------------------------------------
	Input.parse_input_event(_key(KEY_T))
	await _frames(2)
	_check(net.is_ui_typing(), "t_focuses_chat")
	Input.parse_input_event(_key(KEY_B))
	await _frames(2)
	_check(_count_env(tr, "battle.request") == 0, "B_ignored_while_chat_focused")
	Input.parse_input_event(_key(KEY_ESCAPE))
	await _frames(2)
	_check(not net.is_ui_typing(), "esc_releases_chat")

	# --- B sends battle.request with mapId --------------------------------------------
	Input.parse_input_event(_key(KEY_B))
	await _frames(3)
	var req := _last_env(tr, "battle.request")
	_check(not req.is_empty(), "B_sends_battle_request_when_logged_in")
	_check(req.get("payload", {}) == {"mapId": map_id}, "battle_request_carries_mapId", str(req.get("payload", {})))
	_check(_count_env(tr, "battle.request") == 1, "single_battle_request_sent")
	_check(not net.is_battle_active() and not world.player.input_locked, "not_in_battle_before_start")

	# --- battle.start -> UI opens, movement locks ------------------------------------
	_push_env(tr, "battle.start", _start_payload("b-1"))
	await _frames(3)
	_check(ctl.is_active() and ui.is_open(), "battle_start_opens_ui")
	_check(ui.get_self_name() == "pikachu" and ui.get_opponent_name() == "rattata", "battle_start_sides_shown")
	_check("|".join(ui.get_move_order()) == "thunderbolt|quickattack", "battle_start_moves_shown")
	_check(ui.is_action_enabled(), "battle_ui_accepts_input")
	_check(world.player.input_locked, "movement_locked_in_battle")
	_check(int(session.get_unknown_type_count()) == 0, "battle_start_not_unknown_type")
	_check(int(session.get_bad_message_count()) == 0, "battle_start_not_bad_message")
	var p0: Vector3 = world.get_player_feet()
	Input.action_press("move_right")
	await _frames(20)
	Input.action_release("move_right")
	await _frames(2)
	_check(world.get_player_feet().distance_to(p0) < 0.05, "player_frozen_during_battle", "drift=%.3f" % world.get_player_feet().distance_to(p0))
	# B again while in battle: ignored (no extra request)
	Input.parse_input_event(_key(KEY_B))
	await _frames(2)
	_check(_count_env(tr, "battle.request") == 1, "B_ignored_during_battle")

	# --- battle action via button -> battle.action envelope ---------------------------
	ui.get_move_button("thunderbolt").pressed.emit()
	await _frames(1)
	var act := _last_env(tr, "battle.action")
	_check(_payload_matches(act.get("payload", {}), {"battleId": "b-1", "action": "move", "moveId": "thunderbolt", "target": 0}), "move_button_sends_battle_action_move", str(act.get("payload", {})))
	_check(not ui.is_action_enabled(), "ui_locked_after_sending")

	# --- battle.event: damage + turn unlock -------------------------------------------
	_push_env(tr, "battle.event", {"battleId": "b-1", "seq": 1, "event": {"type": "move", "side": "self", "move": "thunderbolt"}})
	_push_env(tr, "battle.event", {"battleId": "b-1", "seq": 2, "event": {"type": "damage", "target": "opponent", "amount": 10, "hp": 14, "maxHp": 24}})
	_push_env(tr, "battle.event", {"battleId": "b-1", "seq": 3, "event": {"type": "turn", "turn": 2}})
	await _frames(3)
	_check(ui.get_opponent_hp_text() == "14/24", "battle_event_damage_updates_ui", ui.get_opponent_hp_text())
	_check(ui.get_turn_text() == "第 2 回合", "battle_event_turn_updates_ui", ui.get_turn_text())
	_check(ui.is_action_enabled(), "battle_event_turn_unlocks_ui")
	_check(int(session.get_unknown_type_count()) == 0 and int(session.get_bad_message_count()) == 0, "battle_event_not_unknown_or_bad")

	# --- item button -> action=item itemId=pokeball -----------------------------------
	ui.get_item_button().pressed.emit()
	await _frames(1)
	act = _last_env(tr, "battle.action")
	_check(_payload_matches(act.get("payload", {}), {"battleId": "b-1", "action": "item", "itemId": "pokeball"}), "item_button_sends_battle_action_item", str(act.get("payload", {})))

	# --- end event + battle.end -> result -> dismiss -> unlock -------------------------
	_push_env(tr, "battle.event", {"battleId": "b-1", "seq": 4, "event": {"type": "end", "winner": "p1", "reason": "ko"}})
	await _frames(2)
	_check(not ui.is_action_enabled(), "end_event_disables_actions")
	_push_env(tr, "battle.end", {"battleId": "b-1", "result": "win", "state": {"reason": "ko"}})
	await _frames(3)
	_check(ctl.is_finished(), "battle_end_finishes_controller")
	_check(ui.is_result_visible() and ui.get_result_text() == "战斗胜利！", "battle_end_shows_result", ui.get_result_text())
	_check(ui.get_result_sub_text() == "胜者：我方 · 原因：ko", "battle_end_result_detail", ui.get_result_sub_text())
	_check(int(session.get_unknown_type_count()) == 0 and int(session.get_bad_message_count()) == 0, "battle_end_not_unknown_or_bad")
	ui.get_dismiss_button().pressed.emit()
	await _frames(3)
	_check(not ctl.is_active() and not ui.is_open(), "dismiss_closes_battle_ui")
	_check(not world.player.input_locked, "movement_unlocked_after_dismiss")
	p0 = world.get_player_feet()
	Input.action_press("move_right")
	await _frames(20)
	Input.action_release("move_right")
	await _frames(2)
	_check(world.get_player_feet().distance_to(p0) > 0.05, "player_moves_again_after_battle", "moved=%.3f" % world.get_player_feet().distance_to(p0))

	# --- server-initiated battle.start (reconnect restore) opens UI directly ----------
	_push_env(tr, "battle.start", _start_payload("b-2"))
	await _frames(3)
	_check(ctl.is_active() and ui.is_open() and ui.is_action_enabled(), "pushed_battle_start_opens_ui_without_B")
	_check(world.player.input_locked, "movement_locked_again_after_pushed_start")

	# --- transport drop mid-battle: offline prompt, reconnect restores input ---------
	tr.events.append({"type": "close", "code": 1006})
	await _frames(3)
	_check(session.state == NetSession.STATE_RECONNECTING, "transport_close_enters_reconnecting")
	_check(ui.is_open() and not ui.is_action_enabled(), "battle_ui_offline_locked")
	_check(ui.get_status_text() == "连接中断，等待服务器恢复战斗……", "battle_ui_offline_text", ui.get_status_text())
	_check(world.player.input_locked, "still_locked_while_battle_offline")
	_check(session.retry_now(), "retry_now_opens_new_transport")
	await _frames(2)
	_check(_transports.size() == 2, "second_fake_transport_created")
	var tr2: RefCounted = _transports[1]
	tr2.events.append({"type": "open"})
	await _frames(4)
	_check(_count_env(tr2, "auth.login") == 1, "reauth_sent_on_new_transport")
	_push_env(tr2, "auth.ok", {"token": "tk-2", "character": {"id": 11, "name": "爱丽丝", "mapId": map_id}})
	await _frames(2)
	_push_env(tr2, "world.snapshot", _snapshot_payload(map_id, world.get_player_feet()))
	await _frames(2)
	_check(session.is_connected_ready(), "session_ready_after_reconnect")
	_check(ui.is_action_enabled() and ui.get_status_text() == "请选择行动", "battle_ui_unlocked_after_reconnect", ui.get_status_text())
	_push_env(tr2, "battle.start", _start_payload("b-2"))
	await _frames(3)
	_check(ctl.is_active() and ui.is_open() and ui.get_turn_text() == "第 1 回合" and ui.is_action_enabled(), "server_repush_battle_start_restores_ui")

	# --- logout/disconnect aborts battle and unlocks movement -------------------------
	net.disconnect_from_ui()
	await _frames(3)
	_check(not ctl.is_active() and not ui.is_open(), "disconnect_aborts_battle_and_closes_ui")
	_check(not world.player.input_locked, "movement_unlocked_after_disconnect")
	_check(session.state == NetSession.STATE_DISCONNECTED, "session_disconnected_at_end")

	remove_child(world)
	world.free()
	print("BATTLE WORLD TEST SUMMARY passed=%d failed=%d" % [_passed, _failed])
	if _failed > 0:
		print("BATTLE WORLD TEST FAILURES: " + ", ".join(_failures))
	get_tree().quit(1 if _failed > 0 else 0)
