extends SceneTree
## G3 battle state machine tests (no scene / no transport needed).
## Run: godot --headless --path <project> --script res://gdscript/tests/battle/test_battle_logic.gd

const BattleState := preload("res://gdscript/battle/battle_state.gd")

var _passed := 0
var _failed := 0


func _initialize() -> void:
	_test_start_validation()
	_test_fallback_moves()
	_test_event_basics()
	_test_seq_ordering()
	_test_hp_boundaries()
	_test_status_cure_boost_weather()
	_test_switch_faint_message_unknown()
	_test_end_event_and_end()
	_test_turn_unlock_and_offline()
	_test_seq_from_zero_and_resync()
	_test_side_aliases_and_snapshot()
	print("SUMMARY test_battle_logic passed=%d failed=%d" % [_passed, _failed])
	quit(1 if _failed > 0 else 0)


func _check(cond: bool, label: String) -> void:
	if cond:
		_passed += 1
	else:
		_failed += 1
		print("FAIL: " + label)


func _hp(s, side: String) -> int:
	return int(s.get_side(side).get("hp", -1))


func _maxhp(s, side: String) -> int:
	return int(s.get_side(side).get("maxHp", -1))


func _boost(s, side: String, stat: String) -> int:
	return int(s.get_side(side).get("boosts", {}).get(stat, 0))


func _start_payload() -> Dictionary:
	return {
		"battleId": "b-1",
		"kind": "wild",
		"self": {"speciesId": "pikachu", "level": 25, "hp": 60, "maxHp": 60,
			"moves": ["thunderbolt", "quickattack"], "status": null},
		"opponent": {"speciesId": "rattata", "level": 5, "hp": 20, "maxHp": 24},
		"turn": 1,
	}


func _test_start_validation() -> void:
	var s = BattleState.new()
	_check(not s.apply_start({}), "start: empty payload rejected")
	_check(not s.active, "start: rejected payload leaves state inactive")
	_check(s.last_error == "battle.start 缺少 battleId", "start: missing battleId error")
	_check(not s.apply_start({"battleId": "b-1"}), "start: missing sides rejected")
	_check(s.last_error.contains("self/opponent"), "start: missing sides error")
	_check(not s.apply_start({"battleId": "b-1",
		"self": {"speciesId": "", "level": 5, "hp": 1, "maxHp": 1},
		"opponent": {"speciesId": "b", "level": 5, "hp": 1, "maxHp": 1}}), "start: empty self speciesId rejected")
	_check(not s.apply_start({"battleId": "b-1",
		"self": {"speciesId": "a", "level": 5, "hp": 1, "maxHp": 1},
		"opponent": {"level": 5, "hp": 1, "maxHp": 1}}), "start: missing opponent speciesId rejected")

	# Out-of-range numbers are clamped for display (no crash, no NaN).
	var clamp_payload := {"battleId": "b-clamp", "kind": "wild",
		"self": {"speciesId": "a", "level": 0, "hp": 9, "maxHp": 5},
		"opponent": {"speciesId": "b", "level": 101, "hp": -3, "maxHp": 10}}
	_check(s.apply_start(clamp_payload), "start: clamping payload accepted")
	_check(s.self_side.level == 1 and s.self_side.hp == 5 and s.self_side.maxHp == 5, "start: self level/hp clamped")
	_check(s.opponent_side.level == 100 and s.opponent_side.hp == 0 and s.opponent_side.fainted, "start: opponent level/hp clamped")

	var ok: bool = s.apply_start(_start_payload())
	_check(ok, "start: valid payload accepted")
	_check(s.active and not s.finished, "start: active, not finished")
	_check(s.battle_id == "b-1", "start: battleId")
	_check(s.kind == "wild", "start: kind wild")
	_check(s.turn == 1, "start: turn 1")
	_check(s.self_side.speciesId == "pikachu", "start: self species")
	_check(s.self_side.level == 25, "start: self level")
	_check(_hp(s, "self") == 60 and _maxhp(s, "self") == 60, "start: self hp/maxHp")
	_check(s.opponent_side.speciesId == "rattata", "start: opponent species")
	_check(_hp(s, "opponent") == 20 and _maxhp(s, "opponent") == 24, "start: opponent hp/maxHp")
	_check(s.self_side.status == "", "start: null status becomes empty")
	_check(s.get_self_moves() == ["thunderbolt", "quickattack"], "start: self moves")
	_check(s.opponent_side.moves.is_empty(), "start: opponent moves empty (not sent)")
	_check(s.can_act() and s.waiting_for_input, "start: waiting for input")
	_check(s.last_error == "", "start: last_error cleared")
	_check(s.next_seq == 1 and s.last_applied_seq == 0 and s.applied_count == 0, "start: seq baseline")
	_check(s.log_lines.size() == 2, "start: 2 log lines")
	_check(s.log_lines[0] == "野生的 rattata（Lv.5）出现了！", "start: intro log line")
	_check(s.log_lines[1] == "去吧！pikachu（Lv.25）！", "start: send-out log line")
	_check(s.queue.is_empty(), "start: queue empty until events")


func _test_fallback_moves() -> void:
	var s = BattleState.new()
	var p := _start_payload()
	p["self"] = {"speciesId": "pikachu", "level": 5, "hp": 10, "maxHp": 10}
	p["opponent"]["moves"] = []
	_check(s.apply_start(p), "fallback: accepted")
	_check(s.get_self_moves() == ["tackle"], "fallback: missing moves -> tackle")
	_check(s.self_side.moves == ["tackle"], "fallback: side.moves holds fallback")
	_check(s.opponent_side.moves.is_empty(), "fallback: opponent never gets a fallback")


func _test_event_basics() -> void:
	var s = BattleState.new()
	s.apply_start(_start_payload())
	var queued: Array = []
	var changes: Array = []
	s.event_queued.connect(func(rec): queued.append(rec))
	s.input_changed.connect(func(enabled): changes.append(enabled))

	_check(not s.apply_event({"battleId": "b-1", "event": {"type": "turn", "turn": 1}}), "event: missing seq rejected")
	_check(s.last_error.contains("seq"), "event: missing seq error")
	_check(not s.apply_event({"battleId": "b-1", "seq": 1}), "event: missing event rejected")
	_check(not s.apply_event({"battleId": "b-1", "seq": 1, "event": {"type": ""}}), "event: empty type rejected")
	_check(not s.apply_event({"battleId": "b-1", "seq": -1, "event": {"type": "turn"}}), "event: negative seq rejected")
	_check(not s.apply_event({"battleId": "other", "seq": 1, "event": {"type": "turn"}}), "event: foreign battleId rejected")
	_check(s.stale_count == 1, "event: foreign battleId counted stale")
	_check(s.applied_count == 0 and queued.is_empty(), "event: rejected events not applied/queued")

	_check(s.apply_event({"battleId": "b-1", "seq": 1, "event": {"type": "turn", "turn": 1}}), "event: turn 1 accepted")
	_check(s.applied_count == 1 and s.last_applied_seq == 1 and s.next_seq == 2, "event: applied bookkeeping")
	_check(queued.size() == 1, "event: turn beat queued")
	_check(queued[0]["type"] == "turn" and queued[0]["lines"] == ["第 1 回合开始"], "event: turn log")
	_check(not s.apply_event({"battleId": "b-1", "seq": 1, "event": {"type": "turn", "turn": 1}}), "event: duplicate seq rejected")
	_check(s.duplicate_count == 1, "event: duplicate counted")
	_check(queued.size() == 1, "event: duplicate not queued again")
	var drained: Array = s.drain_queue()
	_check(drained.size() == 1 and s.queue.is_empty(), "event: drain_queue empties queue")
	_check(s.applied_count == 1 and s.last_applied_seq == 1, "event: drain_queue keeps bookkeeping")


func _test_seq_ordering() -> void:
	var s = BattleState.new()
	s.apply_start(_start_payload())
	_check(s.apply_event({"battleId": "b-1", "seq": 1, "event": {"type": "turn", "turn": 1}}), "seq: seq 1 accepted")
	# seq 3 arrives before 2: buffer it, do not apply.
	_check(s.apply_event({"battleId": "b-1", "seq": 3, "event": {"type": "damage", "target": "opponent", "hp": 10, "maxHp": 20}}), "seq: future seq accepted into buffer")
	_check(s.out_of_order_count == 1, "seq: out_of_order counted")
	_check(s.applied_count == 1 and s._pending.size() == 1, "seq: buffered event not applied yet")
	_check(s.last_applied_seq == 1, "seq: last_applied_seq stays at the gap")
	_check(_hp(s, "opponent") == 20 and _maxhp(s, "opponent") == 24, "seq: opponent state unchanged before gap filled")
	# duplicate of the buffered seq is rejected.
	_check(not s.apply_event({"battleId": "b-1", "seq": 3, "event": {"type": "message", "text": "dup"}}), "seq: duplicate buffered seq rejected")
	_check(s.duplicate_count == 1 and s._pending.size() == 1, "seq: duplicate buffered not overwritten")
	# seq 2 fills the gap and seq 3 is flushed in order.
	_check(s.apply_event({"battleId": "b-1", "seq": 2, "event": {"type": "move", "side": "p1", "move": "thunderbolt", "name": "十万伏特"}}), "seq: gap filler accepted")
	_check(s.applied_count == 3 and s.last_applied_seq == 3 and s._pending.is_empty(), "seq: gap filler + buffered flushed")
	_check(_hp(s, "opponent") == 10, "seq: damage hp applied verbatim")
	_check(_maxhp(s, "opponent") == 20, "seq: maxHp from event applied")
	_check(s.log_lines.has("我方 pikachu 使用了 十万伏特！"), "seq: move log line")
	_check(s.log_lines.has("对手 rattata 受到了 0 点伤害（HP 10/20）"), "seq: damage log uses authoritative hp")
	_check(s.queue[0]["type"] == "turn" and s.queue[1]["type"] == "move" and s.queue[2]["type"] == "damage" and s.queue[2]["seq"] == 3, "seq: queue order follows seq")
	# Duplicate of an already-applied flushed seq.
	_check(not s.apply_event({"battleId": "b-1", "seq": 3, "event": {"type": "damage", "target": "opponent", "hp": 5}}), "seq: duplicate of flushed seq rejected")
	_check(s.duplicate_count == 2, "seq: duplicate of flushed seq counted")
	# Two future events, then fill gap: order must be 4,5,6.
	_check(s.apply_event({"battleId": "b-1", "seq": 6, "event": {"type": "message", "text": "six"}}), "seq: 6 buffered")
	_check(s.apply_event({"battleId": "b-1", "seq": 5, "event": {"type": "message", "text": "five"}}), "seq: 5 buffered")
	_check(s.apply_event({"battleId": "b-1", "seq": 4, "event": {"type": "message", "text": "four"}}), "seq: 4 fills gap")
	_check(s.last_applied_seq == 6 and s.applied_count == 6, "seq: all buffered flushed")
	_check(s._pending.is_empty(), "seq: pending buffer drained")
	var msgs: Array = []
	for rec in s.queue:
		if rec["type"] == "message":
			msgs.append(rec["event"]["text"])
	_check(msgs == ["four", "five", "six"], "seq: buffered messages applied in seq order")
	_check(s.last_message_text == "six", "seq: last_message_text follows applied order")


func _test_hp_boundaries() -> void:
	var s = BattleState.new()
	s.apply_start(_start_payload())
	var seq := 0
	# damage without hp field: subtract amount, clamp to 0.
	seq += 1
	s.apply_event({"battleId": "b-1", "seq": seq, "event": {"type": "damage", "target": "opponent", "amount": 999}})
	_check(_hp(s, "opponent") == 0, "hp: amount damage clamps at 0")
	_check(s.opponent_side.fainted == true, "hp: fainted flag set at 0")
	_check(s.log_lines.has("对手 rattata 受到了 999 点伤害（HP 0/24）"), "hp: damage log uses clamped hp")
	# heal without hp: amount added, clamp to maxHp.
	seq += 1
	s.apply_event({"battleId": "b-1", "seq": seq, "event": {"type": "heal", "target": "opponent", "amount": 999}})
	_check(_hp(s, "opponent") == 24, "hp: heal clamps at maxHp")
	_check(s.opponent_side.fainted == false, "hp: fainted cleared by heal")
	_check(s.log_lines.has("对手 rattata 回复了 999 点体力（HP 24/24）"), "hp: heal log")
	# damage with hp > maxHp: clamp to maxHp.
	seq += 1
	s.apply_event({"battleId": "b-1", "seq": seq, "event": {"type": "damage", "target": "p1", "hp": 99}})
	_check(_hp(s, "self") == 60, "hp: hp field above maxHp clamped")
	# damage with hp < 0 clamps to 0.
	seq += 1
	s.apply_event({"battleId": "b-1", "seq": seq, "event": {"type": "damage", "target": "p1", "hp": -5}})
	_check(_hp(s, "self") == 0, "hp: negative hp field clamps to 0")
	# heal with explicit hp clamps to maxHp.
	seq += 1
	s.apply_event({"battleId": "b-1", "seq": seq, "event": {"type": "heal", "target": "p1", "hp": 77}})
	_check(_hp(s, "self") == 60, "hp: heal hp field clamps to maxHp")
	# zero-amount damage with no hp field leaves hp unchanged.
	seq += 1
	s.apply_event({"battleId": "b-1", "seq": seq, "event": {"type": "damage", "target": "p1", "amount": 0}})
	_check(_hp(s, "self") == 60, "hp: zero-amount damage keeps hp")
	# negative amount is treated as 0 (display never increases from damage).
	seq += 1
	s.apply_event({"battleId": "b-1", "seq": seq, "event": {"type": "damage", "target": "p1", "amount": -50}})
	_check(_hp(s, "self") == 60, "hp: negative amount damage keeps hp")
	# event carrying a larger maxHp updates maxHp too.
	seq += 1
	s.apply_event({"battleId": "b-1", "seq": seq, "event": {"type": "damage", "target": "opponent", "hp": 30, "maxHp": 30}})
	_check(_maxhp(s, "opponent") == 30 and _hp(s, "opponent") == 30, "hp: maxHp carried by event applied")
	# non-numeric hp/amount is ignored (no NaN, no crash).
	seq += 1
	s.apply_event({"battleId": "b-1", "seq": seq, "event": {"type": "damage", "target": "self", "amount": "boom"}})
	_check(_hp(s, "self") == 60, "hp: non-numeric amount ignored")
	seq += 1
	s.apply_event({"battleId": "b-1", "seq": seq, "event": {"type": "damage", "target": "self", "hp": "boom"}})
	_check(_hp(s, "self") == 60, "hp: non-numeric hp ignored")
	# unknown target does not crash and does not touch either side.
	seq += 1
	s.apply_event({"battleId": "b-1", "seq": seq, "event": {"type": "damage", "target": "nobody", "amount": 5}})
	_check(_hp(s, "self") == 60 and _hp(s, "opponent") == 30, "hp: unknown target ignored safely")
	_check(s.log_lines.has("未知目标受到了 5 点伤害"), "hp: unknown target log")


func _test_status_cure_boost_weather() -> void:
	var s = BattleState.new()
	s.apply_start(_start_payload())
	var seq := 0
	seq += 1
	s.apply_event({"battleId": "b-1", "seq": seq, "event": {"type": "status", "target": "p2", "status": "par", "hp": 8, "maxHp": 20}})
	_check(s.opponent_side.status == "par", "status: applied")
	_check(_hp(s, "opponent") == 8 and _maxhp(s, "opponent") == 20, "status: hp/maxHp carried")
	_check(s.log_lines.has("对手 rattata 陷入了麻痹状态"), "status: log line")
	seq += 1
	s.apply_event({"battleId": "b-1", "seq": seq, "event": {"type": "curestatus", "target": "opponent", "status": "par"}})
	_check(s.opponent_side.status == "", "curestatus: cleared")
	_check(s.log_lines.has("对手 rattata 的麻痹状态解除了"), "curestatus: log line")
	seq += 1
	s.apply_event({"battleId": "b-1", "seq": seq, "event": {"type": "boost", "target": "p1", "stat": "def", "amount": 1}})
	_check(_boost(s, "self", "def") == 1, "boost: +1")
	_check(s.log_lines.has("我方 pikachu 的防御提高了 1 级"), "boost: raise log")
	seq += 1
	s.apply_event({"battleId": "b-1", "seq": seq, "event": {"type": "boost", "target": "p1", "stat": "def", "amount": 10}})
	_check(_boost(s, "self", "def") == 6, "boost: clamp +6")
	seq += 1
	s.apply_event({"battleId": "b-1", "seq": seq, "event": {"type": "boost", "target": "p1", "stat": "def", "amount": -20}})
	_check(_boost(s, "self", "def") == -6, "boost: clamp -6")
	_check(s.log_lines.has("我方 pikachu 的防御降低了 20 级"), "boost: lower log")
	seq += 1
	s.apply_event({"battleId": "b-1", "seq": seq, "event": {"type": "boost", "target": "p2", "stat": "spa", "amount": 0}})
	_check(_boost(s, "opponent", "spa") == 0, "boost: zero stays zero")
	_check(s.log_lines.has("对手 rattata 的特攻没有变化"), "boost: zero log")
	seq += 1
	s.apply_event({"battleId": "b-1", "seq": seq, "event": {"type": "weather", "weather": "sunnyday"}})
	_check(s.weather == "sunnyday", "weather: set")
	_check(s.log_lines.has("天气变成了大晴天"), "weather: log line")
	seq += 1
	s.apply_event({"battleId": "b-1", "seq": seq, "event": {"type": "weather", "weather": "none"}})
	_check(s.weather == "none" and s.log_lines.has("天气恢复了正常"), "weather: none clears")
	_check(BattleState.status_label("par") == "麻痹", "status_label: par")
	_check(BattleState.status_label("brn") == "烧伤", "status_label: brn")
	_check(BattleState.weather_label("raindance") == "下雨", "weather_label: raindance")


func _test_switch_faint_message_unknown() -> void:
	var s = BattleState.new()
	s.apply_start(_start_payload())
	var seq := 0
	# opponent switch replaces the active side and resets boosts/moves.
	seq += 1
	s.apply_event({"battleId": "b-1", "seq": seq, "event": {"type": "switch", "side": "opponent",
		"speciesId": "pidgey", "level": 7, "hp": 18, "maxHp": 22, "status": null}})
	_check(s.opponent_side.speciesId == "pidgey", "switch: opponent species replaced")
	_check(s.opponent_side.level == 7, "switch: opponent level")
	_check(_hp(s, "opponent") == 18 and _maxhp(s, "opponent") == 22, "switch: opponent hp/maxHp")
	_check(s.opponent_side.status == "", "switch: null status -> empty")
	_check(s.opponent_side.moves.is_empty(), "switch: opponent moves cleared")
	_check(s.log_lines.has("对手 派出了 pidgey（Lv.7）！"), "switch: opponent log")
	# self switch to a new species without moves -> fallback tackle.
	seq += 1
	s.apply_event({"battleId": "b-1", "seq": seq, "event": {"type": "switch", "side": "self",
		"speciesId": "bulbasaur", "level": 6, "hp": 20, "maxHp": 20}})
	_check(s.self_side.speciesId == "bulbasaur", "switch: self species replaced")
	_check(s.get_self_moves() == ["tackle"], "switch: new self species without moves -> tackle")
	_check(s.log_lines.has("我方 派出了 bulbasaur（Lv.6）！"), "switch: self log")
	# self switch to the same species keeps the move list.
	s.apply_start(_start_payload())
	seq = 0
	seq += 1
	s.apply_event({"battleId": "b-1", "seq": seq, "event": {"type": "switch", "side": "p1", "speciesId": "pikachu",
		"level": 25, "hp": 50, "maxHp": 60, "status": "brn"}})
	_check(s.get_self_moves() == ["thunderbolt", "quickattack"], "switch: same species keeps moves")
	_check(s.self_side.status == "brn", "switch: status applied")
	_check(_hp(s, "self") == 50, "switch: hp updated")
	_check(s.log_lines.has("我方 派出了 pikachu（Lv.25）！"), "switch: self same-species log")
	# faint event marks hp 0.
	seq += 1
	s.apply_event({"battleId": "b-1", "seq": seq, "event": {"type": "faint", "side": "p2"}})
	_check(_hp(s, "opponent") == 0 and s.opponent_side.fainted, "faint: hp 0 + fainted")
	_check(s.log_lines.has("对手 rattata 倒下了！"), "faint: log line")
	# message event.
	seq += 1
	s.apply_event({"battleId": "b-1", "seq": seq, "event": {"type": "message", "text": "你好"}})
	_check(s.last_message_text == "你好", "message: text captured")
	_check(s.queue.back()["type"] == "message" and s.queue.back()["event"]["text"] == "你好", "message: queue record")
	_check(s.queue.back()["lines"].is_empty(), "message: no synthesized log line")
	# unknown event: applied + counted, no lines.
	seq += 1
	_check(s.apply_event({"battleId": "b-1", "seq": seq, "event": {"type": "mystery", "foo": 1}}), "unknown: accepted")
	_check(s.unknown_event_count == 1, "unknown: counted")
	_check(s.queue.back()["type"] == "mystery" and s.queue.back()["lines"].is_empty(), "unknown: queued with no lines")
	_check(s.applied_count == seq, "unknown: still advances seq")


func _test_end_event_and_end() -> void:
	var s = BattleState.new()
	s.apply_start(_start_payload())
	var ended: Array = []
	var inputs: Array = []
	s.battle_ended.connect(func(result, payload): ended.append([result, payload]))
	s.input_changed.connect(func(enabled): inputs.append(enabled))

	# end event does NOT finish the battle; it locks input and waits for battle.end.
	_check(s.apply_event({"battleId": "b-1", "seq": 1, "event": {"type": "end", "winner": "p1", "reason": "ko"}}), "end event: accepted")
	_check(s.end_seen, "end event: end_seen")
	_check(not s.finished, "end event: battle not finished yet")
	_check(not s.can_act() and not s.waiting_for_input, "end event: input locked")
	_check(inputs == [false], "end event: input_changed(false) emitted once")
	_check(s.end_winner == "self" and s.end_reason == "ko", "end event: winner/reason captured")
	_check(s.queue.back()["type"] == "end" and s.queue.back()["lines"] == ["战斗结束"], "end event: end beat queued")
	_check(s.log_lines.back() == "战斗结束", "end event: log line")
	# events after the end event are stale.
	_check(not s.apply_event({"battleId": "b-1", "seq": 2, "event": {"type": "message", "text": "late"}}), "end event: later events stale")
	_check(s.stale_count == 1, "end event: stale counted")
	# battle.end for another battle is rejected and harmless.
	_check(not s.apply_end({"battleId": "other", "result": "win", "state": {}}), "battle.end: wrong battleId rejected")
	_check(s.stale_count == 2 and not s.finished, "battle.end: wrong battleId does not finish")
	# valid battle.end.
	_check(s.apply_end({"battleId": "b-1", "result": "win", "state": {"reason": "ko"}}), "battle.end: accepted")
	_check(s.finished, "battle.end: finished")
	_check(s.result == "win" and s.result_text() == "战斗胜利！", "battle.end: result text")
	_check(s.end_state.get("reason", "") == "ko", "battle.end: state kept")
	_check(not s.can_act() and not s.waiting_for_input, "battle.end: input locked")
	_check(ended.size() == 1 and ended[0][0] == "win", "battle.end: battle_ended signal")
	_check(s.queue.back()["type"] == "end" and s.queue.back()["seq"] == -1 and s.queue.back()["lines"][0] == "战斗胜利！", "battle.end: result beat queued")
	_check(s.log_lines.back() == "战斗胜利！", "battle.end: result logged")
	_check(s.apply_start(_start_payload()) == true and not s.finished, "battle.end: a new battle.start reopens state")
	s.apply_end({"battleId": "b-1", "result": "win", "state": {}})
	# duplicate battle.end rejected.
	_check(not s.apply_end({"battleId": "b-1", "result": "win", "state": {}}), "battle.end: duplicate rejected")
	_check(s.duplicate_count == 1, "battle.end: duplicate counted")
	# events after finish are stale.
	_check(not s.apply_event({"battleId": "b-1", "seq": 1, "event": {"type": "message", "text": "late"}}), "battle.end: events after finish stale")
	# unknown result maps to the neutral label.
	var s2 = BattleState.new()
	s2.apply_start(_start_payload())
	s2.apply_end({"battleId": "b-1", "result": "timeout", "state": null})
	_check(s2.result == "unknown" and s2.result_text() == "战斗结束", "battle.end: unknown result neutral")
	# result labels for all four results.
	var labels := {"win": "战斗胜利！", "lose": "战斗失败……", "run": "成功逃走了！", "capture": "捕捉成功！"}
	for key in labels:
		_check(BattleState.result_label(key) == labels[key], "result_label: " + key)


func _test_turn_unlock_and_offline() -> void:
	var s = BattleState.new()
	s.apply_start(_start_payload())
	_check(s.lock_for_action(), "turn: lock_for_action true when waiting")
	_check(not s.can_act() and not s.waiting_for_input, "turn: locked")
	_check(not s.lock_for_action(), "turn: second lock returns false")
	_check(s.unlock_for_action(), "turn: unlock_for_action true")
	_check(s.can_act(), "turn: unlocked")
	# send -> lock -> next turn event unlocks.
	s.lock_for_action()
	_check(s.apply_event({"battleId": "b-1", "seq": 1, "event": {"type": "turn", "turn": 2}}), "turn: turn 2 applied")
	_check(s.turn == 2, "turn: turn number")
	_check(s.can_act() and s.waiting_for_input, "turn: next turn event unlocks")
	# turn event without a turn number increments the local turn.
	s.lock_for_action()
	s.apply_event({"battleId": "b-1", "seq": 2, "event": {"type": "turn"}})
	_check(s.turn == 3 and s.can_act(), "turn: missing number increments")
	# offline (reconnecting): locked; turn event during offline does not unlock.
	s.set_offline(true)
	_check(s.offline and not s.can_act() and not s.waiting_for_input, "offline: locks input")
	s.apply_event({"battleId": "b-1", "seq": 3, "event": {"type": "turn", "turn": 4}})
	_check(not s.can_act() and s.turn == 4, "offline: turn event applied but does not unlock")
	s.set_offline(false)
	_check(s.can_act(), "offline: reconnect unlocks")
	# send lock, then transport lost mid-command; reconnect unlocks.
	s.lock_for_action()
	s.set_offline(true)
	_check(not s.can_act(), "offline: lock while offline")
	s.set_offline(false)
	_check(s.can_act(), "offline: unlock after reconnect")
	# end_seen blocks unlock_for_action.
	s.apply_event({"battleId": "b-1", "seq": 4, "event": {"type": "end", "winner": "p2", "reason": "ko"}})
	_check(not s.unlock_for_action(), "end_seen: unlock_for_action refused")
	# clear() resets everything.
	s.clear()
	_check(not s.active and not s.finished and not s.can_act(), "clear: resets flags")
	_check(s.log_lines.is_empty() and s.queue.is_empty() and s.battle_id == "" and s.turn == 0, "clear: resets data")
	_check(s.applied_count == 0 and s.duplicate_count == 0 and s.next_seq == 1, "clear: resets counters")


func _test_seq_from_zero_and_resync() -> void:
	var s = BattleState.new()
	s.apply_start(_start_payload())
	_check(s.apply_event({"battleId": "b-1", "seq": 0, "event": {"type": "turn", "turn": 1}}), "seq0: accepted as first")
	_check(s.last_applied_seq == 0 and s.next_seq == 1, "seq0: bookkeeping")
	_check(not s.apply_event({"battleId": "b-1", "seq": 0, "event": {"type": "turn", "turn": 1}}), "seq0: duplicate rejected")
	s.apply_event({"battleId": "b-1", "seq": 2, "event": {"type": "message", "text": "two"}})
	_check(s.out_of_order_count == 1, "seq0: seq 2 buffered")
	s.apply_event({"battleId": "b-1", "seq": 1, "event": {"type": "message", "text": "one"}})
	_check(s.last_applied_seq == 2 and s.applied_count == 3, "seq0: gap flushed")
	var msgs: Array = []
	for rec in s.queue:
		if rec["type"] == "message":
			msgs.append(rec["event"]["text"])
	_check(msgs == ["one", "two"], "seq0: order one,two")

	# resync: same battle resent after reconnect replaces state, resets seq bookkeeping.
	s.lock_for_action()
	var resync := _start_payload()
	resync["self"]["hp"] = 33
	resync["opponent"]["hp"] = 11
	resync["turn"] = 4
	_check(s.apply_start(resync), "resync: accepted")
	_check(s.active and s.can_act(), "resync: active + unlocked")
	_check(_hp(s, "self") == 33 and _hp(s, "opponent") == 11, "resync: hp replaced")
	_check(s.turn == 4, "resync: turn replaced")
	_check(s.next_seq == 1 and s.applied_count == 0 and s.queue.is_empty() and s._pending.is_empty(), "resync: seq/queue reset")
	_check(s.apply_event({"battleId": "b-1", "seq": 1, "event": {"type": "turn", "turn": 4}}), "resync: events restart at seq 1")


func _test_side_aliases_and_snapshot() -> void:
	_check(BattleState.side_key("self") == "self", "side: self")
	_check(BattleState.side_key("p1") == "self", "side: p1")
	_check(BattleState.side_key("player") == "self", "side: player")
	_check(BattleState.side_key("opponent") == "opponent", "side: opponent")
	_check(BattleState.side_key("p2") == "opponent", "side: p2")
	_check(BattleState.side_key("wild") == "opponent", "side: wild")
	_check(BattleState.side_key("junk") == "", "side: junk -> empty")
	_check(BattleState.side_key(null) == "", "side: null -> empty")

	var s = BattleState.new()
	s.apply_start(_start_payload())
	var snap: Dictionary = s.get_snapshot()
	_check(snap.get("active", false) == true, "snapshot: active")
	_check(snap.get("battleId", "") == "b-1", "snapshot: battleId")
	_check(snap.get("turn", 0) == 1, "snapshot: turn")
	_check(snap.get("weather", "") == "none", "snapshot: weather none")
	_check(snap.get("canAct", false) == true and snap.get("waitingForInput", false) == true, "snapshot: input flags")
	_check(snap.get("opponent", {}).get("speciesId", "") == "rattata", "snapshot: opponent")
	_check(snap.get("self", {}).get("speciesId", "") == "pikachu", "snapshot: self")
	_check(snap.get("finished", true) == false and snap.get("endSeen", true) == false, "snapshot: finished flags")
	s.get_side("self")["hp"] = 1
	_check(_hp(s, "self") == 1, "side: get_side mutation is live")
