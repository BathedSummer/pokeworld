extends Node
## G3 战斗 UI / 控制器无头冒烟（合成消息，不需要真实服务端）。
##
## 运行：godot --headless --path . res://gdscript/tests/battle/test_battle_ui.tscn
## 覆盖：battle.request 载荷、battle.start 进入界面、招式/道具/逃跑按钮动作载荷、
## 发送后锁定与回合解锁、事件日志与数值刷新、乱序/重复 seq、发送失败回滚、
## 服务端拒绝解锁、断线/重连提示、battle.end 结果面板与关闭清理。

const BattleControllerScript := preload("res://gdscript/battle/battle_controller.gd")

var _passed := 0
var _failed := 0
var _sent: Array = []
var _requests: Array = []
var _allow_send := true


func _ready() -> void:
	await _run()
	print("SUMMARY test_battle_ui passed=%d failed=%d" % [_passed, _failed])
	get_tree().quit(1 if _failed > 0 else 0)


# ---------------------------------------------------------------------------
# helpers
# ---------------------------------------------------------------------------

func _check(cond: bool, label: String) -> void:
	if cond:
		_passed += 1
	else:
		_failed += 1
		printerr("FAIL: " + label)


func _fake_send_action(payload: Dictionary) -> bool:
	_sent.append(payload.duplicate(true))
	return _allow_send


func _fake_send_request(payload: Dictionary) -> bool:
	_requests.append(payload.duplicate(true))
	return true


func _start_payload(battle_id: String = "b-1", with_moves: bool = true) -> Dictionary:
	var self_side := {"speciesId": "pikachu", "level": 25, "hp": 60, "maxHp": 60}
	if with_moves:
		self_side["moves"] = ["thunderbolt", "quickattack"]
	return {
		"battleId": battle_id,
		"kind": "wild",
		"self": self_side,
		"opponent": {"speciesId": "rattata", "level": 5, "hp": 24, "maxHp": 24, "moves": ["tackle"]},
		"turn": 1,
	}


func _ev(battle_id: String, seq: int, event: Dictionary) -> Dictionary:
	return {"battleId": battle_id, "seq": seq, "event": event}


func _has_log(ui, needle: String) -> bool:
	return ui.get_log_text().find(needle) >= 0


# ---------------------------------------------------------------------------
# main
# ---------------------------------------------------------------------------

func _run() -> void:
	var ctl = BattleControllerScript.new()
	ctl.name = "BattleController"
	add_child(ctl)
	await get_tree().process_frame
	ctl.setup(_fake_send_action, _fake_send_request)
	await get_tree().process_frame
	var ui: Variant = ctl.get_ui()

	var begun: Array = []
	var finished: Array = []
	var closed: Array = []
	var aborted: Array = []
	var errors: Array = []
	ctl.battle_begun.connect(func(id): begun.append(id))
	ctl.battle_finished.connect(func(id, r): finished.append([id, r]))
	ctl.battle_closed.connect(func(id, r): closed.append([id, r]))
	ctl.battle_aborted.connect(func(reason): aborted.append(reason))
	ctl.error_occurred.connect(func(t): errors.append(t))

	_check(ui != null, "setup creates UI")
	_check(not ui.is_open(), "UI closed before battle")
	_check(not ctl.is_active(), "controller idle before battle")
	_check(not ui.is_result_visible(), "result hidden before battle")

	# --- 1. battle.request -------------------------------------------------
	_check(ctl.request_battle("1-1") == true, "request_battle sends when idle")
	_check(_requests.size() == 1 and _requests[0] == {"mapId": "1-1"}, "request payload carries mapId")

	# --- 2. battle.start ---------------------------------------------------
	_check(ctl.handle_start(_start_payload()) == true, "handle_start accepted")
	_check(ctl.is_active(), "controller active after start")
	_check(begun == ["b-1"], "battle_begun emitted with battleId")
	_check(ui.is_open() and ui.visible, "UI open after start")
	_check(not ui.is_result_visible(), "result hidden at start")
	_check("|".join(ui.get_move_order()) == "thunderbolt|quickattack", "move buttons follow self.moves")
	_check(ui.get_self_name() == "pikachu", "self name shown")
	_check(ui.get_self_level_text() == "Lv.25", "self level shown")
	_check(ui.get_self_hp_text() == "60/60", "self hp text")
	_check(ui.get_opponent_name() == "rattata", "opponent name shown")
	_check(ui.get_opponent_level_text() == "Lv.5", "opponent level shown")
	_check(ui.get_opponent_hp_text() == "24/24", "opponent hp text")
	_check(ui.get_self_status_text() == "" and ui.get_opponent_status_text() == "", "no status texts at start")
	_check(ui.get_turn_text() == "第 1 回合", "turn text")
	_check(ui.get_weather_text() == "天气：无", "weather text")
	_check(ui.is_action_enabled(), "actions enabled waiting for input")
	_check(not ui.get_move_button("thunderbolt").disabled, "move button enabled at start")
	_check(not ui.get_item_button().disabled and not ui.get_run_button().disabled, "item/run buttons enabled at start")
	_check(ui.get_status_text() == "请选择行动", "status prompt at start")
	_check(_has_log(ui, "野生的 rattata（Lv.5）出现了！"), "intro log opponent line")
	_check(_has_log(ui, "去吧！pikachu（Lv.25）！"), "intro log self line")
	_check(ctl.request_battle("1-1") == false, "request_battle refused while in battle")
	_check(_requests.size() == 1, "no extra request while in battle")

	# --- 3. move button -> battle.action move ------------------------------
	ui.get_move_button("thunderbolt").pressed.emit()
	_check(_sent.size() == 1, "move press sends one action")
	_check(_sent.size() == 1 and _sent[0] == {"battleId": "b-1", "action": "move", "moveId": "thunderbolt", "target": 0}, "move action payload")
	_check(not ui.is_action_enabled(), "UI locked after sending")
	_check(ui.get_move_button("thunderbolt").disabled and ui.get_item_button().disabled and ui.get_run_button().disabled, "all buttons disabled after sending")
	_check(ui.get_status_text() == "已发送，等待服务器结算……", "status after sending")
	# Pressing again while locked must not send.
	ui.get_move_button("thunderbolt").pressed.emit()
	ui.get_item_button().pressed.emit()
	ui.get_run_button().pressed.emit()
	_check(_sent.size() == 1, "presses ignored while locked")

	# --- 4. events: move / damage / status / weather / boost / turn --------
	# seq 1: move
	_check(ctl.handle_event(_ev("b-1", 1, {"type": "move", "side": "self", "move": "thunderbolt"})) == true, "seq1 move accepted")
	_check(_has_log(ui, "我方 pikachu 使用了 thunderbolt！"), "move log line")
	# seq 2: damage on opponent
	ctl.handle_event(_ev("b-1", 2, {"type": "damage", "target": "opponent", "amount": 12, "hp": 12, "maxHp": 24}))
	_check(ui.get_opponent_hp_text() == "12/24", "damage updates opponent hp text")
	_check(int(ui.get_opponent_hp_bar().value) == 12 and int(ui.get_opponent_hp_bar().max_value) == 24, "damage updates opponent hp bar")
	_check(_has_log(ui, "对手 rattata 受到了 12 点伤害（HP 12/24）"), "damage log line")
	_check(not ui.is_action_enabled(), "still locked after non-turn event")
	# seq 3: status
	ctl.handle_event(_ev("b-1", 3, {"type": "status", "target": "opponent", "status": "par"}))
	_check(ui.get_opponent_status_text() == "状态：麻痹", "status shown on opponent")
	_check(ui.get_self_status_text() == "", "self status untouched")
	_check(_has_log(ui, "对手 rattata 陷入了麻痹状态"), "status log line")
	# seq 4: weather
	ctl.handle_event(_ev("b-1", 4, {"type": "weather", "weather": "sunnyday"}))
	_check(ui.get_weather_text() == "天气：大晴天", "weather label updated")
	_check(_has_log(ui, "天气变成了大晴天"), "weather log line")
	# seq 5: boost
	ctl.handle_event(_ev("b-1", 5, {"type": "boost", "target": "self", "stat": "def", "amount": 1}))
	_check(_has_log(ui, "我方 pikachu 的防御提高了 1 级"), "boost log line")
	_check(int(ctl.get_state().self_side.boosts.get("def", 0)) == 1, "boost recorded on state")
	# seq 6: turn -> unlock
	ctl.handle_event(_ev("b-1", 6, {"type": "turn", "turn": 2}))
	_check(ui.get_turn_text() == "第 2 回合", "turn label updated")
	_check(ui.is_action_enabled(), "actions unlocked by turn event")
	_check(not ui.get_move_button("thunderbolt").disabled and not ui.get_item_button().disabled and not ui.get_run_button().disabled, "buttons re-enabled by turn event")
	_check(ui.get_status_text() == "请选择行动", "status prompt after turn")
	_check(_has_log(ui, "第 2 回合开始"), "turn log line")

	# --- 5. out-of-order seq + duplicate --------------------------------
	# seq 8 arrives first: buffered, UI must not change yet.
	_check(ctl.handle_event(_ev("b-1", 8, {"type": "damage", "target": "self", "amount": 5, "hp": 54})) == true, "out-of-order seq buffered")
	_check(ui.get_self_hp_text() == "60/60", "buffered event does not touch UI")
	_check(int(ctl.get_state().out_of_order_count) >= 1, "out-of-order counted")
	# seq 7 fills the gap: 7 (heal -> 57) then buffered 8 (damage -> 54).
	ctl.handle_event(_ev("b-1", 7, {"type": "heal", "target": "self", "amount": 3, "hp": 57}))
	_check(ui.get_self_hp_text() == "54/60", "gap fill applies both events in order")
	_check(int(ui.get_self_hp_bar().value) == 54, "self hp bar in sync after flush")
	_check(_has_log(ui, "我方 pikachu 回复了 3 点体力（HP 57/60）"), "heal log line")
	_check(_has_log(ui, "我方 pikachu 受到了 5 点伤害（HP 54/60）"), "buffered damage log line")
	var log_before: String = ui.get_log_text()
	# duplicate seq 7 must be ignored.
	_check(ctl.handle_event(_ev("b-1", 7, {"type": "heal", "target": "self", "amount": 3, "hp": 57})) == false, "duplicate seq rejected")
	_check(ui.get_log_text() == log_before, "duplicate seq does not change log")
	_check(ui.get_self_hp_text() == "54/60", "duplicate seq does not change hp")
	_check(int(ctl.get_state().duplicate_count) >= 1, "duplicate counted")

	# --- 6. item / run buttons ---------------------------------------------
	ui.get_item_button().pressed.emit()
	_check(_sent.size() == 2 and _sent[1] == {"battleId": "b-1", "action": "item", "itemId": "pokeball"}, "item action payload")
	_check(not ui.is_action_enabled(), "locked after item")
	ctl.handle_event(_ev("b-1", 9, {"type": "turn", "turn": 3}))
	_check(ui.is_action_enabled() and ui.get_turn_text() == "第 3 回合", "turn 3 unlocks")
	ui.get_run_button().pressed.emit()
	_check(_sent.size() == 3 and _sent[2] == {"battleId": "b-1", "action": "run"}, "run action payload")
	_check(not ui.is_action_enabled(), "locked after run")
	ctl.handle_event(_ev("b-1", 10, {"type": "turn", "turn": 4}))
	_check(ui.is_action_enabled() and ui.get_turn_text() == "第 4 回合", "turn 4 unlocks")

	# --- 7. send failure rolls back the lock -------------------------------
	_allow_send = false
	ui.get_move_button("quickattack").pressed.emit()
	_check(ui.is_action_enabled(), "lock rolled back after send failure")
	_check(not ui.get_move_button("quickattack").disabled and not ui.get_item_button().disabled, "buttons enabled after send failure")
	_check(ui.get_status_text() == "发送失败：未连接服务器", "send failure status text")
	_check(errors.has("发送失败：未连接服务器"), "send failure error emitted")
	_check(ctl.get_state().waiting_for_input == true, "state waiting again after send failure")
	_allow_send = true
	var sent_after_fail := _sent.size()

	# --- 8. switch event refreshes side + moves ----------------------------
	ctl.handle_event(_ev("b-1", 11, {"type": "switch", "side": "self", "speciesId": "bulbasaur", "level": 6, "hp": 20, "maxHp": 20}))
	_check(ui.get_self_name() == "bulbasaur", "switch updates self name")
	_check(ui.get_self_level_text() == "Lv.6", "switch updates self level")
	_check(ui.get_self_hp_text() == "20/20", "switch updates self hp")
	_check(ui.get_self_status_text() == "", "switch clears self status")
	_check("|".join(ui.get_move_order()) == "tackle", "switch without moves falls back to tackle button")
	_check(_has_log(ui, "我方 派出了 bulbasaur（Lv.6）！"), "switch log line")
	_check(ui.is_action_enabled(), "still can act after switch")
	# wrong battleId is ignored
	_check(ctl.handle_event(_ev("b-old", 12, {"type": "turn", "turn": 9})) == false, "event for another battleId ignored")
	_check(ui.get_turn_text() == "第 4 回合", "turn unchanged after foreign event")
	_check(ctl.handle_end({"battleId": "b-old", "result": "lose"}) == false, "battle.end for another battleId ignored")
	_check(not ctl.is_finished(), "not finished after foreign end")

	# --- 9. faint + end event + battle.end ---------------------------------
	ctl.handle_event(_ev("b-1", 12, {"type": "faint", "target": "opponent"}))
	_check(ui.get_opponent_hp_text() == "0/24", "faint zeroes opponent hp")
	_check(_has_log(ui, "对手 rattata 倒下了！"), "faint log line")
	ctl.handle_event(_ev("b-1", 13, {"type": "end", "winner": "p1", "reason": "ko"}))
	_check(not ui.is_action_enabled(), "end event disables actions")
	_check(ui.get_move_button("tackle").disabled, "move button disabled after end event")
	_check(ui.get_status_text() == "战斗结束，等待结算……", "status after end event")
	_check(not ui.is_result_visible(), "result waits for battle.end")
	_check(_has_log(ui, "战斗结束"), "end event log line")
	_check(ctl.handle_event(_ev("b-1", 14, {"type": "turn", "turn": 5})) == false, "events ignored after end event")

	var end_ok: bool = ctl.handle_end({"battleId": "b-1", "result": "win", "state": {"reason": "ko"}})
	_check(end_ok == true, "battle.end accepted")
	_check(ctl.is_finished(), "controller finished")
	_check(finished.size() == 1 and finished[0] == ["b-1", "win"], "battle_finished signal")
	_check(ui.is_result_visible(), "result overlay visible after battle.end")
	_check(ui.get_result_text() == "战斗胜利！", "win result text")
	_check(ui.get_result_sub_text() == "胜者：我方 · 原因：ko", "result sub text")
	_check(ui.get_status_text() == "战斗结束", "status when finished")
	_check(not ui.is_action_enabled(), "actions disabled when finished")
	_check(ctl.handle_end({"battleId": "b-1", "result": "lose"}) == false, "duplicate battle.end rejected")
	_check(finished.size() == 1, "no duplicate battle_finished")
	_check(ctl.get_last_finished() == {"battleId": "b-1", "result": "win"}, "last finished recorded")

	# dismiss via the result button
	ui.get_dismiss_button().pressed.emit()
	_check(closed.size() == 1 and closed[0] == ["b-1", "win"], "battle_closed emitted on dismiss")
	_check(not ctl.is_active() and not ctl.is_finished(), "state cleared after dismiss")
	_check(not ui.is_open() and not ui.is_result_visible(), "UI closed after dismiss")
	_check(ui.get_move_order().is_empty(), "move buttons cleared after dismiss")
	_check(ctl.request_battle("1-1") == true and _requests.size() == 2, "can request battle again after dismiss")

	# --- 10. fallback tackle without moves + dismiss guard + wrong id ------
	var sent_before := _sent.size()
	_check(ctl.handle_start(_start_payload("b-2", false)) == true, "second battle start accepted")
	_check("|".join(ui.get_move_order()) == "tackle", "missing moves falls back to single tackle button")
	_check(ui.get_log_text().find("野生的 rattata") >= 0 and ui.get_log_text().find("去吧！pikachu") >= 0, "log reset to intro for new battle")
	_check(not _has_log(ui, "第 4 回合开始"), "old battle log cleared")
	ctl.dismiss()
	_check(ctl.is_active() and ui.is_open(), "dismiss ignored before battle.end")
	ui.get_move_button("tackle").pressed.emit()
	_check(_sent.size() == sent_before + 1 and _sent[-1] == {"battleId": "b-2", "action": "move", "moveId": "tackle", "target": 0}, "fallback tackle payload")
	_check(not ui.is_action_enabled(), "locked after fallback tackle")
	# server rejects the action -> unlock with detail
	ctl.on_battle_error("BATTLE_INVALID_ACTION", "行动无效")
	_check(ui.is_action_enabled() and not ui.get_move_button("tackle").disabled, "server rejection unlocks UI")
	_check(ui.get_status_text() == "操作未被接受：行动无效", "server rejection status text")
	# a missed throw is normal feedback: unlock immediately with a battle-specific status
	ui.get_item_button().pressed.emit()
	_check(_sent[-1] == {"battleId": "b-2", "action": "item", "itemId": "pokeball"}, "item payload for second battle")
	_check(not ui.is_action_enabled(), "locked after pokeball")
	ctl.on_battle_error("BATTLE_CAPTURE_MISSED", "the wild pokemon broke free")
	_check(ui.is_action_enabled(), "capture miss unlocks UI immediately")
	_check(ui.get_status_text() == "野生的宝可梦挣脱了精灵球，请重新选择行动", "capture miss status text")
	_check(ctl.is_active() and ui.is_open(), "capture miss keeps battle open")
	# lock again, then BATTLE_NOT_FOUND aborts the battle
	ui.get_run_button().pressed.emit()
	_check(_sent[-1] == {"battleId": "b-2", "action": "run"}, "run payload for second battle")
	ctl.on_battle_error("BATTLE_NOT_FOUND", "战斗不存在")
	_check(aborted == ["战斗不存在或已失效"], "BATTLE_NOT_FOUND aborts with reason")
	_check(not ctl.is_active() and not ui.is_open(), "UI closed after abort")

	# --- 11. transport lost / reconnected ---------------------------------
	_check(ctl.handle_start(_start_payload("b-3", true)) == true, "third battle start accepted")
	# Space does nothing while no result overlay is visible.
	var space_ev := InputEventKey.new()
	space_ev.keycode = KEY_SPACE
	space_ev.pressed = true
	ui._unhandled_input(space_ev)
	_check(ctl.is_active() and ui.is_open(), "space without result does nothing")
	ctl.on_transport_lost()
	_check(ui.get_status_text() == "连接中断，等待服务器恢复战斗……", "offline status text")
	_check(not ui.is_action_enabled() and ui.get_move_button("thunderbolt").disabled, "UI disabled while offline")
	_check(not ctl.get_state().can_act(), "state cannot act while offline")
	var sent_offline := _sent.size()
	ui.get_move_button("thunderbolt").pressed.emit()
	_check(_sent.size() == sent_offline and _sent[-1] == {"battleId": "b-2", "action": "run"}, "offline press does not send")
	ctl.on_reconnected()
	_check(ui.is_action_enabled() and ui.get_status_text() == "请选择行动", "reconnected unlocks UI")
	_check(_sent.size() == sent_offline, "no action sent by reconnect itself")
	ui.get_run_button().pressed.emit()
	_check(_sent.size() == sent_offline + 1 and _sent[-1] == {"battleId": "b-3", "action": "run"}, "run payload after reconnect")
	# end + result via Enter key
	ctl.handle_event(_ev("b-3", 1, {"type": "end", "winner": "p2", "reason": "faint"}))
	_check(ctl.handle_end({"battleId": "b-3", "result": "lose", "state": {"reason": "faint"}}) == true, "lose end accepted")
	_check(ui.get_result_text() == "战斗失败……", "lose result text")
	_check(ui.get_result_sub_text() == "胜者：对手 · 原因：faint", "lose result sub text")
	var enter_ev := InputEventKey.new()
	enter_ev.keycode = KEY_ENTER
	enter_ev.pressed = true
	ui._unhandled_input(enter_ev)
	_check(closed.size() == 2 and closed[1] == ["b-3", "lose"], "Enter on result dismisses battle")
	_check(not ui.is_open() and not ctl.is_active(), "UI closed after Enter dismiss")

	# --- 12. disconnect aborts an unfinished battle ------------------------
	_check(ctl.handle_start(_start_payload("b-4", true)) == true, "fourth battle start accepted")
	ctl.on_disconnected()
	_check(aborted.size() == 2 and aborted[1] == "已断开连接", "disconnect aborts battle")
	_check(not ctl.is_active() and not ui.is_open(), "UI closed after disconnect")

	# --- 13. reconnect-driven battle.start (server pushes after reconnect) --
	_check(ctl.handle_start(_start_payload("b-5", true)) == true, "pushed battle.start opens UI directly")
	_check(ui.is_open() and ui.is_action_enabled() and ui.get_turn_text() == "第 1 回合", "pushed start ready for input")
	_check("|".join(ui.get_move_order()) == "thunderbolt|quickattack", "pushed start shows moves")
	_check(begun.size() == 5 and begun[-1] == "b-5", "battle_begun emitted for pushed start")

	# --- 14. action watchdog: silent server (e.g. failed pokeball) unlocks ----
	_check(ctl.handle_start(_start_payload("b-6", true)) == true, "sixth battle start accepted")
	_check(ui.is_action_enabled(), "sixth battle ready for input")
	_sent.clear()
	ui.get_item_button().pressed.emit()
	_check(_sent.size() == 1 and _sent[0] == {"battleId": "b-6", "action": "item", "itemId": "pokeball"}, "pokeball action payload")
	_check(not ui.is_action_enabled(), "locked after pokeball sent")
	ctl._awaiting_since = 100.0
	_check(ctl.poll_action_timeout(104.0) == false, "watchdog silent before timeout")
	_check(not ui.is_action_enabled(), "still locked before timeout")
	_check(ctl.poll_action_timeout(108.5) == true, "watchdog unlocks after timeout")
	_check(ui.is_action_enabled(), "action enabled after watchdog")
	_check(ui.get_status_text() == "未收到服务器结算，可重新选择行动", "watchdog status text")
	ui.get_move_button("quickattack").pressed.emit()
	_check(_sent.size() == 2 and _sent[1]["action"] == "move" and _sent[1]["moveId"] == "quickattack", "move after watchdog payload")
	ctl.handle_event(_ev("b-6", 1, {"type": "turn", "turn": 2}))
	_check(ui.is_action_enabled(), "turn event re-enables input")
	ctl._awaiting_since = 100.0
	ctl.handle_event(_ev("b-6", 2, {"type": "turn", "turn": 3}))
	_check(ctl.poll_action_timeout(200.0) == false, "watchdog reset after events")
	# 断线状态下看门狗不能解锁（离线期间按钮必须保持禁用）
	ui.get_move_button("thunderbolt").pressed.emit()
	ctl._awaiting_since = 100.0
	ctl.on_transport_lost()
	_check(ctl.poll_action_timeout(200.0) == false, "watchdog inert while offline")
	_check(not ui.is_action_enabled(), "still disabled while offline")
	ctl.on_reconnected()
	_check(ui.is_action_enabled(), "reconnect restores input")
	# 看门狗只对"等待结算"生效：没有在途动作时不会误解锁
	ctl._awaiting_since = -1.0
	_check(ctl.poll_action_timeout(1000.0) == false, "watchdog idle without pending action")
	# 收尾：结束这局并关闭，确认清理路径不受影响
	ctl.handle_end({"battleId": "b-6", "result": "win", "state": {}})
	ui.get_dismiss_button().pressed.emit()
	_check(not ctl.is_active() and not ui.is_open(), "cleanup after watchdog battle")
