extends Node
## G3 battle smoke test (headless, no real server / no sidecar needed).
##
##   A. mapping-data fallback (data/usum/mapping/*.json optional)
##   B. battle UI driven by a fake session: buttons, names, HP, status, log,
##      action payload shapes, battle.end close, resume rebuild, malformed payloads
##   C. UsumNetClient battle.* protocol against the in-process WebSocket mock
##   D. UsumNetSession + BattleUi inside the real world scene: input lock,
##      unlock rules (transition / chat), resume, disconnect abandon, no scene switch
##
## Run: godot_run_headless(project_path="D:\\Code\\pokeworld",
##          scene="gdscript/tests/usum_battle_ui_smoke.tscn", timeout_ms=90000)
## Result line: BATTLE_UI RESULT pass=<n> fail=<n>  (exit 1 on failure)

const UiScript := preload("res://gdscript/battle/usum_battle_ui.gd")
const BattleData := preload("res://gdscript/battle/usum_battle_data.gd")
const ClientScript := preload("res://gdscript/net/usum_net_client.gd")
const MockServerScript := preload("res://gdscript/tests/usum_net_mock_server.gd")
const PlaceholderMaps := preload("res://gdscript/usum/usum_placeholder_maps.gd")
const WorldScene := preload("res://scenes/usum/usum_test.tscn")

var _passes: int = 0
var _fails: int = 0
var _mock = null


## Minimal session stand-in: forwards battle signals and records every action
## the UI submits. Mirrors UsumNetSession's battle surface.
class FakeSession extends Node:
	signal battle_started(payload: Dictionary)
	signal battle_event(payload: Dictionary)
	signal battle_ended(payload: Dictionary)

	var sent: Array = []
	var battle_id: String = "b-ui-0001"
	var fail_sends: bool = false

	func send_battle_action(action: String, opts: Dictionary = {}) -> String:
		var payload: Dictionary = {"battleId": battle_id, "action": action}
		if opts.has("moveId"):
			payload["moveId"] = str(opts["moveId"])
		if opts.has("itemId"):
			payload["itemId"] = str(opts["itemId"])
		sent.append(payload)
		if fail_sends:
			return ""
		return "c-%06d" % sent.size()


func _ready() -> void:
	call_deferred("_run")


func _run() -> void:
	_test_mapping()
	_test_ui()
	await _test_client_protocol()
	await _test_session_integration()
	if _mock != null:
		_mock.stop_listening()
		_mock = null
	await get_tree().process_frame
	await get_tree().process_frame
	print("BATTLE_UI RESULT pass=%d fail=%d" % [_passes, _fails])
	get_tree().quit(0 if _fails == 0 else 1)


# ---------------------------------------------------------------------------
# Assertions / waiting
# ---------------------------------------------------------------------------

func _check(name: String, cond: bool, detail: String = "") -> void:
	if cond:
		_passes += 1
		print("PASS %s" % name)
	else:
		_fails += 1
		if detail == "":
			print("FAIL %s" % name)
		else:
			print("FAIL %s - %s" % [name, detail])


func _pump(timeout_s: float, pred: Callable) -> bool:
	var deadline: int = Time.get_ticks_msec() + int(timeout_s * 1000.0)
	while Time.get_ticks_msec() < deadline:
		if _mock != null:
			_mock.poll()
		await get_tree().process_frame
		if pred.call():
			return true
	return false


func _sleep(seconds: float) -> void:
	await _pump(seconds, func(): return false)


# ---------------------------------------------------------------------------
# Fixtures
# ---------------------------------------------------------------------------

func _make_start_payload(resume: bool = false) -> Dictionary:
	return {
		"battleId": "b-ui-0001",
		"kind": "wild",
		"turn": 1,
		"resume": resume,
		"lastSeq": -1,
		"self": {
			"speciesId": "pikachu", "name": "Pikachu", "level": 5,
			"hp": 20, "maxHp": 20, "status": null,
			"moves": [
				{"id": "thundershock", "name": "Thunder Shock", "type": "electric", "category": "special", "power": 40, "accuracy": 100, "pp": 30, "maxpp": 30},
				{"id": "growl", "name": "Growl", "type": "normal", "category": "status", "power": null, "accuracy": 100, "pp": 40, "maxpp": 40, "disabled": true},
				{"id": "tailwhip", "name": "Tail Whip", "type": "normal", "category": "status", "power": null, "accuracy": 100, "pp": 30, "maxpp": 30},
				{"id": "quickattack", "name": "Quick Attack", "type": "normal", "category": "physical", "power": 40, "accuracy": 100, "pp": 0, "maxpp": 30},
			],
		},
		"opponent": {"speciesId": "rattata", "name": "Rattata", "level": 3, "hp": 13, "maxHp": 13, "status": "par"},
		"balls": {"pokeball": 10, "greatball": 2},
	}


func _expected_species(zh_id: String, fallback: String) -> String:
	var zh := BattleData.species_zh(zh_id)
	return zh if zh != "" else fallback


func _expected_move_name(zh_id: String, fallback: String) -> String:
	var zh := BattleData.move_zh(zh_id)
	return zh if zh != "" else fallback


func _find_ball_button(ui, item_id: String) -> Button:
	for btn in ui.get_ball_buttons():
		var b: Button = btn
		if ui.get_ball_button_item_id(b) == item_id:
			return b
	return null


# ---------------------------------------------------------------------------
# A. Mapping data fallback
# ---------------------------------------------------------------------------

func _test_mapping() -> void:
	BattleData.reload()
	var species_path := "res://data/usum/mapping/species.json"
	var has_file := FileAccess.file_exists(species_path)
	var expected_zh := ""
	if has_file:
		var parsed = JSON.parse_string(FileAccess.get_file_as_string(species_path))
		if parsed is Dictionary and parsed.get("species") is Array:
			for row in parsed["species"]:
				if row is Dictionary and str(row.get("speciesId", "")) == "pikachu":
					expected_zh = str(row.get("nameZh", ""))
	_check("mapping.species_lookup_matches_file", BattleData.species_zh("pikachu") == expected_zh,
		"got='%s' expected='%s' file_exists=%s" % [BattleData.species_zh("pikachu"), expected_zh, str(has_file)])
	_check("mapping.unknown_ids_return_empty",
		BattleData.species_zh("no_such_species_xyz") == "" and BattleData.move_zh("no_such_move_xyz") == ""
		and BattleData.item_zh("no_such_item_xyz") == "" and BattleData.ability_zh("no_such_ability_xyz") == ""
		and BattleData.species_zh("") == "")
	# Fallback chains never crash and never return "" when a fallback exists.
	var pika_expected := expected_zh if expected_zh != "" else "Pikachu"
	_check("mapping.side_name_chain",
		BattleData.side_display_name({"speciesId": "pikachu", "name": "Pikachu"}, "FB") == pika_expected
		and BattleData.side_display_name({"speciesId": "no_such_species_xyz", "name": "EnglishName"}, "FB") == "EnglishName"
		and BattleData.side_display_name({"speciesId": "no_such_species_xyz"}, "FB") == "no_such_species_xyz"
		and BattleData.side_display_name({}, "FB") == "FB")
	_check("mapping.move_name_chain",
		BattleData.move_display_name({"id": "no_such_move_xyz", "name": "English Move"}) == "English Move"
		and BattleData.move_display_name({"id": "no_such_move_xyz"}) == "no_such_move_xyz")
	_check("mapping.item_name_chain",
		BattleData.item_display_name("no_such_item_xyz") == "no_such_item_xyz"
		and BattleData.item_display_name("") == "")


# ---------------------------------------------------------------------------
# B. Battle UI driven by a fake session
# ---------------------------------------------------------------------------

func _test_ui() -> void:
	var ui = UiScript.new()
	ui.name = "BattleUi"
	ui.result_linger_sec = 0.0
	add_child(ui)
	var fake := FakeSession.new()
	fake.name = "FakeSession"
	add_child(fake)
	ui.setup(fake)

	_check("ui.idle_closed", not ui.is_battle_open() and not ui.is_battle_active() and not ui.is_panel_visible())
	_check("ui.idle_no_buttons", ui.get_move_buttons().is_empty() and ui.get_ball_buttons().is_empty())

	var closed_rec: Array = []
	ui.battle_closed.connect(func(result: String, payload: Dictionary) -> void: closed_rec.append([result, payload]))

	# --- battle.start (fresh) -------------------------------------------
	var start := _make_start_payload(false)
	fake.battle_started.emit(start)
	var exp_self := _expected_species("pikachu", "Pikachu")
	var exp_opp := _expected_species("rattata", "Rattata")
	var exp_move0 := _expected_move_name("thundershock", "Thunder Shock")
	var exp_ball := BattleData.item_zh("pokeball")
	if exp_ball == "":
		exp_ball = "pokeball"

	_check("ui.start_open", ui.is_battle_open() and ui.is_battle_active() and ui.is_panel_visible())
	_check("ui.start_move_buttons_count", ui.get_move_buttons().size() == 4, "count=%d" % ui.get_move_buttons().size())
	_check("ui.start_ball_buttons_count", ui.get_ball_buttons().size() == 2, "count=%d" % ui.get_ball_buttons().size())
	_check("ui.start_names", ui.get_active_self_name() == exp_self and ui.get_active_opponent_name().contains(exp_opp),
		"self='%s' opp='%s'" % [ui.get_active_self_name(), ui.get_active_opponent_name()])
	_check("ui.start_hp_texts", ui.get_self_hp_text() == "20/20" and ui.get_opponent_hp_text() == "13/13",
		"self='%s' opp='%s'" % [ui.get_self_hp_text(), ui.get_opponent_hp_text()])
	_check("ui.start_hp_bars", is_equal_approx(ui.get_self_hp_value(), 20.0) and is_equal_approx(ui.get_opponent_hp_value(), 13.0))
	_check("ui.start_status_labels", ui.get_self_status_text() == "" and ui.get_opponent_status_text() == "麻痹",
		"self='%s' opp='%s'" % [ui.get_self_status_text(), ui.get_opponent_status_text()])
	_check("ui.start_turn_text", ui.get_turn_text().contains("1"), "turn='%s'" % ui.get_turn_text())
	_check("ui.start_log_line", ui.get_log_text().contains("战斗开始") and ui.get_log_text().contains(exp_opp),
		"log='%s'" % ui.get_log_text())
	_check("ui.start_move_text", (ui.get_move_buttons()[0] as Button).text.contains(exp_move0),
		"text='%s'" % (ui.get_move_buttons()[0] as Button).text)

	var mb: Array = ui.get_move_buttons()
	_check("ui.start_move_enable_flags",
		(not (mb[0] as Button).disabled) and (mb[1] as Button).disabled and (not (mb[2] as Button).disabled) and (mb[3] as Button).disabled,
		"flags=%s %s %s %s" % [str((mb[0] as Button).disabled), str((mb[1] as Button).disabled), str((mb[2] as Button).disabled), str((mb[3] as Button).disabled)])
	var pkb := _find_ball_button(ui, "pokeball")
	var grb := _find_ball_button(ui, "greatball")
	_check("ui.start_ball_counts",
		pkb != null and grb != null and ui.get_ball_button_count(pkb) == 10 and ui.get_ball_button_count(grb) == 2,
		"pokeball=%s greatball=%s" % [str(ui.get_ball_button_count(pkb) if pkb != null else -1), str(ui.get_ball_button_count(grb) if grb != null else -1)])
	_check("ui.start_ball_text", pkb != null and pkb.text.contains(exp_ball) and pkb.text.contains("10"),
		"text='%s'" % (pkb.text if pkb != null else ""))
	_check("ui.start_run_enabled", ui.get_run_button() != null and not ui.get_run_button().disabled)

	# --- move button -> battle.action {battleId, action:"move", moveId} --
	(ui.get_move_buttons()[0] as Button).pressed.emit()
	_check("ui.move_press_sent_one", fake.sent.size() == 1, "sent=%s" % str(fake.sent))
	if fake.sent.size() == 1:
		var p: Dictionary = fake.sent[0]
		_check("ui.move_payload_shape",
			p.size() == 3 and str(p.get("battleId", "")) == "b-ui-0001" and str(p.get("action", "")) == "move" and str(p.get("moveId", "")) == "thundershock",
			"payload=%s" % str(p))
		_check("ui.move_payload_no_numeric_keys",
			not p.has("damage") and not p.has("hp") and not p.has("amount") and not p.has("maxHp") and not p.has("power"),
			"payload=%s" % str(p))
	_check("ui.awaiting_disables_buttons", (ui.get_move_buttons()[2] as Button).disabled and ui.get_run_button().disabled)
	(ui.get_move_buttons()[2] as Button).pressed.emit()
	_check("ui.awaiting_blocks_second_press", fake.sent.size() == 1, "sent=%d" % fake.sent.size())

	# --- battle.event batch: turn clears awaiting, hp/status update -------
	fake.battle_event.emit({"battleId": "b-ui-0001", "seq": 0, "event": {"type": "turn", "turn": 1}})
	fake.battle_event.emit({"battleId": "b-ui-0001", "seq": 1, "event": {"type": "move", "side": "self", "moveId": "thundershock", "moveName": "Thunder Shock"}})
	fake.battle_event.emit({"battleId": "b-ui-0001", "seq": 2, "event": {"type": "effectiveness", "target": "opponent", "value": 2}})
	fake.battle_event.emit({"battleId": "b-ui-0001", "seq": 3, "event": {"type": "damage", "target": "opponent", "amount": 5, "hp": 8, "maxHp": 13}})
	fake.battle_event.emit({"battleId": "b-ui-0001", "seq": 4, "event": {"type": "status", "target": "opponent", "status": "par"}})
	_check("ui.event_reenables_buttons", not (ui.get_move_buttons()[0] as Button).disabled)
	_check("ui.event_damage_hp_text", ui.get_opponent_hp_text() == "8/13", "text='%s'" % ui.get_opponent_hp_text())
	_check("ui.event_damage_hp_bar", is_equal_approx(ui.get_opponent_hp_value(), 8.0) and is_equal_approx(ui.get_self_hp_value(), 20.0))
	_check("ui.event_status_label", ui.get_opponent_status_text() == "麻痹")
	_check("ui.event_log_paced_queue", ui.get_pending_log_count() == 4, "pending=%d" % ui.get_pending_log_count())
	_check("ui.event_log_paced_not_all_yet", not ui.get_log_text().contains("受到了 5 点伤害"))
	ui.flush_log()
	var log_text: String = ui.get_log_text()
	_check("ui.event_log_move_line", log_text.contains(exp_self) and log_text.contains("使出了") and log_text.contains(exp_move0),
		"log='%s'" % log_text)
	_check("ui.event_log_effectiveness", log_text.contains("效果绝佳"))
	_check("ui.event_log_damage", log_text.contains("受到了 5 点伤害") and log_text.contains(exp_opp), "log='%s'" % log_text)
	_check("ui.event_log_status", log_text.contains("陷入了麻痹"))
	_check("ui.event_log_flushed_empty", ui.get_pending_log_count() == 0)

	# --- disabled move cannot be submitted even if pressed ------------------
	(ui.get_move_buttons()[1] as Button).pressed.emit()
	(ui.get_move_buttons()[3] as Button).pressed.emit()
	_check("ui.disabled_move_not_sent", fake.sent.size() == 1, "sent=%d" % fake.sent.size())

	# --- ball button -> battle.action {battleId, action:"item", itemId} -----
	pkb = _find_ball_button(ui, "pokeball")
	if pkb != null:
		pkb.pressed.emit()
	_check("ui.ball_press_sent", fake.sent.size() == 2, "sent=%d" % fake.sent.size())
	if fake.sent.size() == 2:
		var p2: Dictionary = fake.sent[1]
		_check("ui.ball_payload_shape",
			p2.size() == 3 and str(p2.get("battleId", "")) == "b-ui-0001" and str(p2.get("action", "")) == "item" and str(p2.get("itemId", "")) == "pokeball",
			"payload=%s" % str(p2))
	fake.battle_event.emit({"battleId": "b-ui-0001", "seq": 5, "event": {"type": "ball", "itemId": "pokeball", "shakes": 2, "caught": false}})
	pkb = _find_ball_button(ui, "pokeball")
	_check("ui.ball_count_decremented",
		pkb != null and ui.get_ball_button_count(pkb) == 9 and pkb.text.contains("9"),
		"count=%d text='%s'" % [ui.get_ball_button_count(pkb) if pkb != null else -1, pkb.text if pkb != null else ""])
	ui.flush_log()
	_check("ui.ball_event_log", ui.get_log_text().contains("晃动了 2 次") and ui.get_log_text().contains("挣脱"),
		"log='%s'" % ui.get_log_text())
	# ball count 0 disables the button after the next ball event
	fake.battle_event.emit({"battleId": "b-ui-0001", "seq": 6, "event": {"type": "ball", "itemId": "greatball", "shakes": 3, "caught": true}})
	fake.battle_event.emit({"battleId": "b-ui-0001", "seq": 7, "event": {"type": "ball", "itemId": "greatball", "shakes": 0, "caught": false}})
	grb = _find_ball_button(ui, "greatball")
	_check("ui.ball_zero_disables", grb != null and ui.get_ball_button_count(grb) == 0 and grb.disabled,
		"count=%d disabled=%s" % [ui.get_ball_button_count(grb) if grb != null else -1, str(grb.disabled if grb != null else true)])
	# 2x speed toggle
	var speed_btn: Button = ui.get_speed_button()
	speed_btn.pressed.emit()
	_check("ui.speed_toggle_2x", ui.get_speed() == 2 and speed_btn.text.contains("2x"), "text='%s'" % speed_btn.text)
	speed_btn.pressed.emit()
	_check("ui.speed_toggle_back_1x", ui.get_speed() == 1 and speed_btn.text.contains("1x"))

	# --- run button -> battle.action {battleId, action:"run"} --------------
	fake.battle_event.emit({"battleId": "b-ui-0001", "seq": 8, "event": {"type": "turn", "turn": 2}})
	ui.flush_log()
	_check("ui.event_turn_text", ui.get_turn_text().contains("2"), "turn='%s'" % ui.get_turn_text())
	ui.get_run_button().pressed.emit()
	_check("ui.run_press_sent", fake.sent.size() == 3, "sent=%d" % fake.sent.size())
	if fake.sent.size() == 3:
		var p3: Dictionary = fake.sent[2]
		_check("ui.run_payload_shape",
			p3.size() == 2 and str(p3.get("battleId", "")) == "b-ui-0001" and str(p3.get("action", "")) == "run",
			"payload=%s" % str(p3))

	# --- battle.end -> result shown, UI closed, unlock signal emitted ------
	fake.battle_event.emit({"battleId": "b-ui-0001", "seq": 9, "event": {"type": "run", "ok": true}})
	fake.battle_ended.emit({
		"battleId": "b-ui-0001", "result": "run",
		"state": {"turn": 2, "turns": 2, "self": {"speciesId": "pikachu", "hp": 20, "maxHp": 20, "status": null},
			"opponent": {"speciesId": "rattata", "hp": 8, "maxHp": 13, "status": "par"}},
	})
	_check("ui.end_closed", not ui.is_battle_open() and not ui.is_battle_active() and not ui.is_panel_visible())
	_check("ui.end_result_text", ui.get_result_text().contains("逃") and ui.get_last_result() == "run",
		"text='%s' result='%s'" % [ui.get_result_text(), ui.get_last_result()])
	_check("ui.end_signal_emitted", closed_rec.size() == 1 and str(closed_rec[0][0]) == "run", "closed=%s" % str(closed_rec))
	_check("ui.end_buttons_disabled", ui.get_run_button().disabled and (ui.get_move_buttons()[0] as Button).disabled)
	_check("ui.end_log_has_result", ui.get_log_text().contains("成功逃走") and ui.get_log_text().contains("成功逃走了！"),
		"log='%s'" % ui.get_log_text())

	# --- resume rebuild ----------------------------------------------------
	var resume := _make_start_payload(true)
	resume["battleId"] = "b-ui-0002"
	resume["turn"] = 3
	resume["lastSeq"] = 12
	resume["self"]["hp"] = 5
	resume["self"]["status"] = "brn"
	resume["self"]["moves"] = [
		resume["self"]["moves"][0],
		{"id": "splash", "name": "Splash", "type": "normal", "category": "status", "power": null, "accuracy": 100, "pp": 0, "maxpp": 40},
	]
	resume["opponent"]["hp"] = 2
	resume["balls"] = {"ultraball": 1}
	fake.battle_id = "b-ui-0002"
	fake.battle_started.emit(resume)
	_check("ui.resume_open", ui.is_battle_open())
	_check("ui.resume_log_reset", ui.get_log_line_count() == 1 and ui.get_log_text().contains("战斗继续") and not ui.get_log_text().contains("战斗开始"),
		"lines=%d log='%s'" % [ui.get_log_line_count(), ui.get_log_text()])
	_check("ui.resume_move_buttons", ui.get_move_buttons().size() == 2 and (ui.get_move_buttons()[1] as Button).disabled
		and not (ui.get_move_buttons()[0] as Button).disabled)
	_check("ui.resume_ball_buttons", ui.get_ball_buttons().size() == 1 and _find_ball_button(ui, "ultraball") != null)
	_check("ui.resume_hp", ui.get_self_hp_text() == "5/20" and ui.get_opponent_hp_text() == "2/13",
		"self='%s' opp='%s'" % [ui.get_self_hp_text(), ui.get_opponent_hp_text()])
	_check("ui.resume_status", ui.get_self_status_text() == "灼伤", "self_status='%s'" % ui.get_self_status_text())
	_check("ui.resume_turn_text", ui.get_turn_text().contains("3"), "turn='%s'" % ui.get_turn_text())
	_check("ui.resume_result_hidden", not ui.is_result_label_visible() and ui.get_result_label_text() == "")

	# second battle end (win)
	fake.battle_ended.emit({"battleId": "b-ui-0002", "result": "win", "state": {}})
	_check("ui.resume_end_win", closed_rec.size() == 2 and str(closed_rec[1][0]) == "win" and ui.get_result_text().contains("胜利")
		and not ui.is_battle_open(), "result='%s'" % ui.get_result_text())

	# --- malformed / empty payload robustness -------------------------------
	var ui2 = UiScript.new()
	ui2.name = "BattleUiMalformed"
	ui2.result_linger_sec = 0.0
	add_child(ui2)
	var fake2 := FakeSession.new()
	fake2.name = "FakeSessionMalformed"
	add_child(fake2)
	ui2.setup(fake2)
	fake2.battle_id = ""
	fake2.battle_started.emit({})
	_check("malformed.start_no_crash", ui2.is_battle_open() and ui2.get_move_buttons().is_empty() and ui2.get_ball_buttons().is_empty())
	_check("malformed.default_hp_text", ui2.get_self_hp_text() == "-/-" and ui2.get_opponent_hp_text() == "-/-",
		"self='%s' opp='%s'" % [ui2.get_self_hp_text(), ui2.get_opponent_hp_text()])
	_check("malformed.actions_blocked_without_battle_id", ui2.get_run_button().disabled)
	ui2.get_run_button().pressed.emit()
	fake2.battle_event.emit({})
	fake2.battle_event.emit({"battleId": "", "seq": 0, "event": "not-a-dict"})
	fake2.battle_event.emit({"battleId": "", "seq": 1, "event": {"type": "unknown_type_xyz"}})
	fake2.battle_event.emit({"battleId": "", "seq": 2, "event": {"type": "damage"}})
	fake2.battle_event.emit({"battleId": "", "seq": 3, "event": {"type": "capture", "speciesId": "rattata"}})
	_check("malformed.events_no_crash", ui2.is_battle_open())
	ui2.flush_log()
	_check("malformed.event_defaults", ui2.get_log_text().contains("受到了 0 点伤害") and ui2.get_log_text().contains("被收服了"),
		"log='%s'" % ui2.get_log_text())
	_check("malformed.nothing_sent", fake2.sent.is_empty(), "sent=%s" % str(fake2.sent))
	fake2.battle_ended.emit({})
	_check("malformed.end_closes", not ui2.is_battle_open() and ui2.get_result_text() == "战斗结束。", "text='%s'" % ui2.get_result_text())

	ui.queue_free()
	fake.queue_free()
	ui2.queue_free()
	fake2.queue_free()


# ---------------------------------------------------------------------------
# C. UsumNetClient battle protocol against the in-process mock
# ---------------------------------------------------------------------------

func _test_client_protocol() -> void:
	_mock = MockServerScript.new()
	var listening: bool = _mock.start()
	_check("mock.listen", listening)
	if not listening:
		_mock = null
		return
	var url := "ws://127.0.0.1:%d" % _mock.get_port()
	var client = ClientScript.new()
	client.name = "BattleProtoClient"
	client.auto_reconnect = false
	add_child(client)
	var rec: Dictionary = {"started": [], "events": [], "ended": [], "errors": [], "types": []}
	client.battle_started.connect(func(p: Dictionary) -> void: rec["started"].append(p))
	client.battle_event.connect(func(p: Dictionary) -> void: rec["events"].append(p))
	client.battle_ended.connect(func(p: Dictionary) -> void: rec["ended"].append(p))
	client.server_error.connect(func(code: String, _m: String, _r: String) -> void: rec["errors"].append(code))
	client.message_received.connect(func(t: String, _p: Dictionary) -> void: rec["types"].append(t))

	var started: bool = client.connect_to_server(url)
	var ok: bool = await _pump(6.0, func(): return client.get_state() == "connected")
	_check("client.connected", started and ok, "state=%s" % client.get_state())
	ok = await _pump(6.0, func(): return _mock.get_open_client_count() == 1)
	if not ok:
		_check("mock.accepted_client", false)
		_mock.stop_listening()
		_mock = null
		client.queue_free()
		return

	# login + enter_world handshake (same shape as the real server)
	client.login("ash", "pikachu")
	ok = await _pump(6.0, func(): return _mock.count_received("auth.login") >= 1)
	var login_msg: Dictionary = _mock.get_received_of_type("auth.login")[0] if ok else {}
	var cid: int = _mock.get_latest_client_id()
	if ok:
		_mock.send_to(cid, "auth.ok", {"token": "tok-battle", "character": {"id": 7, "name": "Ash", "mapId": "area_3070"}}, "s-" + str(login_msg["id"]).substr(2))
	ok = await _pump(6.0, func(): return client.get_state() == "connected" and client.is_authenticated())
	_check("client.authenticated", ok, "state=%s" % client.get_state())
	client.enter_world("area_3070", "south")
	ok = await _pump(6.0, func(): return _mock.count_received("world.enter") >= 1)
	if ok:
		_mock.send_to(cid, "world.snapshot", {"mapId": "area_3070", "self": {"characterId": 7, "name": "Ash", "pos": {"x": 0.0, "y": 0.0, "z": 0.0}, "yaw": 0.0}, "players": []}, "s-" + str(_mock.get_received_of_type("world.enter")[0]["id"]).substr(2))
	ok = await _pump(6.0, func(): return client.get_state() == "in_world")
	_check("client.in_world", ok, "state=%s" % client.get_state())

	# --- no active battle: send_battle_action returns "" and sends nothing --
	_check("client.no_battle_id_initially", client.get_battle_id() == "" and not client.has_active_battle() and client.get_battle_last_seq() == -1)
	_check("client.send_action_without_battle_empty",
		client.send_battle_action("move", {"moveId": "tackle"}) == "" and client.send_battle_action("run") == "" and client.send_battle_action("item", {"itemId": "pokeball"}) == "")
	await _sleep(0.2)
	_check("client.no_battle_action_sent_without_battle", _mock.count_received("battle.action") == 0)

	# --- battle.start -------------------------------------------------------
	_mock.send_to(cid, "battle.start", _make_start_payload(false))
	ok = await _pump(3.0, func(): return rec["started"].size() == 1)
	_check("client.battle_started_signal", ok, "got=%d" % rec["started"].size())
	_check("client.battle_start_sets_battle_id", client.get_battle_id() == "b-ui-0001" and client.has_active_battle(), "id='%s'" % client.get_battle_id())
	_check("client.battle_start_message_received", rec["types"].has("battle.start"))

	# --- battle.action move: whitelisted payload, numeric fields stripped ---
	var sent_id: String = client.send_battle_action("move", {"moveId": "thundershock", "damage": 999, "hp": 1, "amount": 5000})
	ok = await _pump(3.0, func(): return _mock.count_received("battle.action") >= 1)
	_check("client.action_move_sent", ok and sent_id.begins_with("c-"), "id='%s'" % sent_id)
	if ok:
		var pa: Dictionary = _mock.get_received_of_type("battle.action")[0]["payload"]
		_check("client.action_move_payload",
			pa.size() == 3 and str(pa.get("battleId", "")) == "b-ui-0001" and str(pa.get("action", "")) == "move" and str(pa.get("moveId", "")) == "thundershock",
			"payload=%s" % str(pa))
		_check("client.action_move_no_numeric_fields",
			not pa.has("damage") and not pa.has("hp") and not pa.has("amount") and not pa.has("maxHp"), "payload=%s" % str(pa))
	_check("client.invalid_actions_rejected",
		client.send_battle_action("move", {}) == "" and client.send_battle_action("item", {}) == "" and client.send_battle_action("explode", {}) == "")
	await _sleep(0.2)
	_check("client.invalid_actions_not_sent", _mock.count_received("battle.action") == 1, "count=%d" % _mock.count_received("battle.action"))

	# --- battle.event: seqs forwarded, wrong battleId ignored --------------
	_mock.send_to(cid, "battle.event", {"battleId": "b-ui-0001", "seq": 0, "event": {"type": "move", "side": "self", "moveId": "thundershock", "moveName": "Thunder Shock"}})
	_mock.send_to(cid, "battle.event", {"battleId": "b-ui-0001", "seq": 1, "event": {"type": "damage", "target": "opponent", "amount": 5, "hp": 8, "maxHp": 13}})
	_mock.send_to(cid, "battle.event", {"battleId": "b-other-9999", "seq": 77, "event": {"type": "damage", "target": "self", "amount": 1, "hp": 19, "maxHp": 20}})
	_mock.send_to(cid, "battle.event", {"battleId": "b-ui-0001", "seq": 2, "event": {"type": "effectiveness", "target": "opponent", "value": 2}})
	ok = await _pump(3.0, func(): return rec["events"].size() >= 3)
	await _sleep(0.15)
	_check("client.battle_event_signal_count", rec["events"].size() == 3, "got=%d" % rec["events"].size())
	if rec["events"].size() >= 3:
		_check("client.battle_event_seqs",
			int(rec["events"][0].get("seq", -1)) == 0 and int(rec["events"][1].get("seq", -1)) == 1 and int(rec["events"][2].get("seq", -1)) == 2,
			"seqs=%s" % str(rec["events"].map(func(e): return int(e.get("seq", -1)))))
		_check("client.battle_event_payload_intact",
			str(rec["events"][1]["event"].get("type", "")) == "damage" and int(rec["events"][1]["event"].get("hp", -1)) == 8
			and int(rec["events"][1]["event"].get("amount", -1)) == 5)
	_check("client.battle_last_seq_tracks", client.get_battle_last_seq() == 2, "last=%d" % client.get_battle_last_seq())

	# --- item + run payload shapes -----------------------------------------
	client.send_battle_action("item", {"itemId": "pokeball", "count": 99, "shiny": true})
	ok = await _pump(3.0, func(): return _mock.count_received("battle.action") >= 2)
	if ok:
		var pi: Dictionary = _mock.get_received_of_type("battle.action")[1]["payload"]
		_check("client.action_item_payload",
			pi.size() == 3 and str(pi.get("battleId", "")) == "b-ui-0001" and str(pi.get("action", "")) == "item" and str(pi.get("itemId", "")) == "pokeball",
			"payload=%s" % str(pi))
	else:
		_check("client.action_item_payload", false)
	client.send_battle_action("run")
	ok = await _pump(3.0, func(): return _mock.count_received("battle.action") >= 3)
	if ok:
		var pr: Dictionary = _mock.get_received_of_type("battle.action")[2]["payload"]
		_check("client.action_run_payload",
			pr.size() == 2 and str(pr.get("battleId", "")) == "b-ui-0001" and str(pr.get("action", "")) == "run",
			"payload=%s" % str(pr))
	else:
		_check("client.action_run_payload", false)

	# --- battle.end: mismatched id ignored, matching id clears -------------
	_mock.send_to(cid, "battle.end", {"battleId": "b-other-9999", "result": "lose", "state": {}})
	await _sleep(0.15)
	_check("client.battle_end_wrong_id_ignored", rec["ended"].is_empty() and client.get_battle_id() == "b-ui-0001")
	_mock.send_to(cid, "battle.end", {"battleId": "b-ui-0001", "result": "win", "state": {"turn": 2, "turns": 2, "self": {"speciesId": "pikachu", "hp": 19, "maxHp": 20}, "opponent": {"speciesId": "rattata", "hp": 0, "maxHp": 13}}})
	ok = await _pump(3.0, func(): return rec["ended"].size() == 1)
	_check("client.battle_ended_signal", ok and str(rec["ended"][0].get("result", "")) == "win" and str(rec["ended"][0].get("battleId", "")) == "b-ui-0001")
	_check("client.battle_end_clears_battle_id", client.get_battle_id() == "" and not client.has_active_battle())
	_check("client.send_action_after_end_empty", client.send_battle_action("run") == "")

	# --- resume battle.start -------------------------------------------------
	var resume := _make_start_payload(true)
	resume["battleId"] = "b-ui-0001"
	resume["turn"] = 4
	resume["lastSeq"] = 9
	_mock.send_to(cid, "battle.start", resume)
	ok = await _pump(3.0, func(): return rec["started"].size() == 2)
	_check("client.resume_battle_started", ok and bool(rec["started"][1].get("resume", false)) and int(rec["started"][1].get("lastSeq", -1)) == 9)
	_check("client.resume_sets_battle_id", client.get_battle_id() == "b-ui-0001" and client.get_battle_last_seq() == 9, "last=%d" % client.get_battle_last_seq())
	_check("client.battle_types_not_unknown", client.get_unknown_type_count() == 0, "unknown=%d" % client.get_unknown_type_count())

	# --- abrupt socket drop clears the battle state -------------------------
	_mock.drop_client(cid)
	ok = await _pump(4.0, func(): return client.get_state() == "disconnected" or client.get_state() == "failed")
	_check("client.drop_disconnects", ok, "state=%s" % client.get_state())
	_check("client.drop_clears_battle", client.get_battle_id() == "" and not client.has_active_battle(), "id='%s'" % client.get_battle_id())

	client.queue_free()
	_mock.stop_listening()
	_mock = null
	await get_tree().process_frame


# ---------------------------------------------------------------------------
# D. Session + world scene integration (real scene, no socket)
# ---------------------------------------------------------------------------

func _test_session_integration() -> void:
	var world = WorldScene.instantiate()
	world.name = "BattleSmokeWorld"
	world.control_mode = "test_step"
	world.start_map_id = PlaceholderMaps.MAP_A
	add_child(world)
	for i in range(4):
		await get_tree().process_frame
	var session = world.get_node_or_null("NetSession")
	_check("session.present", session != null)
	if session == null:
		world.queue_free()
		return
	var ok: bool = await _pump(3.0, func(): return session.get_client() != null and world.player != null)
	_check("session.setup_and_player", ok)
	if not ok:
		world.queue_free()
		return
	var client = session.get_client()
	var ui = session.get_battle_ui()
	_check("session.battle_ui_child", ui != null and ui.get_parent() == session)
	_check("session.ui_idle_closed", ui != null and not ui.is_battle_open())
	_check("session.idle_state", not session.is_in_battle() and session.get_active_battle().is_empty())
	_check("session.player_unlocked_initially", world.player.input_locked == false)

	# --- battle.start arrives through the real client signal chain ----------
	var start := _make_start_payload(false)
	start["battleId"] = "b-sess-0001"
	client._handle_message({"v": 1, "id": "s-900001", "type": "battle.start", "payload": start}, "battle.start", start)
	_check("session.in_battle", session.is_in_battle())
	_check("session.active_battle_fields",
		str(session.get_active_battle().get("battleId", "")) == "b-sess-0001" and int(session.get_active_battle().get("turn", -1)) == 1
		and int(session.get_active_battle().get("balls", {}).get("pokeball", -1)) == 10
		and int(session.get_active_battle().get("state", {}).get("opponent", {}).get("hp", -1)) == 13,
		"active=%s" % str(session.get_active_battle()))
	_check("session.input_locked_on_battle_start", world.player.input_locked == true)
	_check("session.ui_open_on_start", ui.is_battle_open() and ui.get_move_buttons().size() == 4
		and ui.get_opponent_hp_text() == "13/13" and ui.get_active_self_name() == _expected_species("pikachu", "Pikachu"))

	# UI action without an open socket: nothing sent, UI recovers, is logged
	(ui.get_move_buttons()[0] as Button).pressed.emit()
	_check("session.action_not_sent_without_socket", session.send_battle_action("move", {"moveId": "thundershock"}) == "")
	_check("session.ui_recovers_after_unsent", not (ui.get_move_buttons()[0] as Button).disabled)
	ui.flush_log()
	_check("session.ui_logs_unsent", ui.get_log_text().contains("未发送"), "log='%s'" % ui.get_log_text())

	# chat focus does not unlock movement during battle
	session._on_chat_focus_changed(true)
	var locked_focus_in: bool = world.player.input_locked
	session._on_chat_focus_changed(false)
	_check("session.chat_focus_keeps_battle_lock", locked_focus_in and world.player.input_locked == true)

	# --- battle.event through the client -----------------------------------
	var ev_dmg := {"battleId": "b-sess-0001", "seq": 0, "event": {"type": "damage", "target": "opponent", "amount": 5, "hp": 8, "maxHp": 13}}
	client._handle_message({"v": 1, "id": "s-900002", "type": "battle.event", "payload": ev_dmg}, "battle.event", ev_dmg)
	_check("session.event_mirrors_hp", int(session.get_active_battle().get("state", {}).get("opponent", {}).get("hp", -1)) == 8
		and int(session.get_active_battle().get("lastSeq", -1)) == 0)
	_check("session.ui_event_hp", ui.get_opponent_hp_text() == "8/13", "text='%s'" % ui.get_opponent_hp_text())
	var ev_status := {"battleId": "b-sess-0001", "seq": 1, "event": {"type": "status", "target": "self", "status": "psn"}}
	client._handle_message({"v": 1, "id": "s-900003", "type": "battle.event", "payload": ev_status}, "battle.event", ev_status)
	_check("session.event_status", str(session.get_active_battle().get("state", {}).get("self", {}).get("status", "")) == "psn"
		and ui.get_self_status_text() == "中毒", "status='%s'" % ui.get_self_status_text())
	var ev_wrong := {"battleId": "b-other-1", "seq": 50, "event": {"type": "damage", "target": "self", "amount": 9, "hp": 1, "maxHp": 20}}
	client._handle_message({"v": 1, "id": "s-900004", "type": "battle.event", "payload": ev_wrong}, "battle.event", ev_wrong)
	_check("session.event_wrong_battle_ignored", int(session.get_active_battle().get("lastSeq", -1)) == 1
		and ui.get_self_hp_text() == "20/20", "lastSeq=%d hp='%s'" % [int(session.get_active_battle().get("lastSeq", -1)), ui.get_self_hp_text()])

	# BATTLE_* server error is forwarded to the UI log
	client._handle_message({"v": 1, "id": "s-900005", "type": "error", "payload": {"code": "BATTLE_ACTION_INVALID", "message": "bad move", "refId": ""}}, "error", {"code": "BATTLE_ACTION_INVALID", "message": "bad move", "refId": ""})
	ui.flush_log()
	_check("session.battle_error_forwarded_to_ui", ui.get_log_text().contains("这个指令现在无法使用"), "log='%s'" % ui.get_log_text())

	# --- battle.end: unlock + UI close, world untouched ---------------------
	var end1 := {"battleId": "b-sess-0001", "result": "win", "state": {"turn": 2, "turns": 2, "self": {"speciesId": "pikachu", "hp": 18, "maxHp": 20, "status": null}, "opponent": {"speciesId": "rattata", "hp": 0, "maxHp": 13, "status": "par"}}}
	client._handle_message({"v": 1, "id": "s-900006", "type": "battle.end", "payload": end1}, "battle.end", end1)
	_check("session.post_battle_idle", not session.is_in_battle() and session.get_active_battle().is_empty() and client.get_battle_id() == "")
	_check("session.unlocked_after_battle_end", world.player.input_locked == false)
	_check("session.ui_closed_after_end", not ui.is_battle_open() and ui.get_result_text().contains("胜利") and ui.get_opponent_hp_text() == "0/13",
		"text='%s' hp='%s'" % [ui.get_result_text(), ui.get_opponent_hp_text()])
	_check("session.world_map_unchanged", world.has_method("get_map_id") and str(world.get_map_id()) == PlaceholderMaps.MAP_A and is_instance_valid(world))

	# --- transition lock is never overridden by battle end ------------------
	world._transitioning = true
	world.player.input_locked = true
	var start2 := _make_start_payload(false)
	start2["battleId"] = "b-sess-0002"
	client._handle_message({"v": 1, "id": "s-900007", "type": "battle.start", "payload": start2}, "battle.start", start2)
	_check("session.battle_start_during_transition_locked", session.is_in_battle() and world.player.input_locked == true)
	client._handle_message({"v": 1, "id": "s-900008", "type": "battle.end", "payload": {"battleId": "b-sess-0002", "result": "run", "state": {}}}, "battle.end", {"battleId": "b-sess-0002", "result": "run", "state": {}})
	_check("session.transition_lock_preserved", not session.is_in_battle() and world.player.input_locked == true)
	world._transitioning = false
	world.player.input_locked = false

	# --- resume battle.start locks and rebuilds the UI ----------------------
	var resume := _make_start_payload(true)
	resume["battleId"] = "b-sess-0003"
	resume["turn"] = 5
	resume["lastSeq"] = 21
	resume["self"]["hp"] = 6
	client._handle_message({"v": 1, "id": "s-900009", "type": "battle.start", "payload": resume}, "battle.start", resume)
	_check("session.resume_battle_locks_and_opens", session.is_in_battle() and world.player.input_locked == true and ui.is_battle_open()
		and ui.get_self_hp_text() == "6/20" and ui.get_turn_text().contains("5") and ui.get_log_text().contains("战斗继续"),
		"hp='%s' turn='%s' log='%s'" % [ui.get_self_hp_text(), ui.get_turn_text(), ui.get_log_text()])

	# reconnect: awaiting resume -> snapshot starts the grace -> expiry abandons
	session._started = true
	client._set_state("in_world")
	session._awaiting_battle_resume = true
	session._on_snapshot({"mapId": PlaceholderMaps.MAP_A, "self": {"pos": {"x": 0.0, "y": 0.0, "z": 0.0}, "yaw": 0.0}, "players": []})
	_check("session.snapshot_starts_resume_grace", session._battle_resume_grace > 0.0 and session._awaiting_battle_resume == false,
		"grace=%f awaiting=%s" % [session._battle_resume_grace, str(session._awaiting_battle_resume)])
	session._battle_resume_grace = 0.05
	ok = await _pump(1.5, func(): return not session.is_in_battle())
	_check("session.resume_grace_expiry_abandons", ok and not ui.is_battle_open() and ui.get_last_result() == "abandoned"
		and world.player.input_locked == false,
		"in_battle=%s result='%s' locked=%s" % [str(session.is_in_battle()), ui.get_last_result(), str(world.player.input_locked)])
	session._started = false
	client._set_state("disconnected")

	# --- abrupt disconnect abandons an active battle ------------------------
	var start3 := _make_start_payload(false)
	start3["battleId"] = "b-sess-0004"
	client._handle_message({"v": 1, "id": "s-900010", "type": "battle.start", "payload": start3}, "battle.start", start3)
	_check("session.battle3_open", session.is_in_battle() and ui.is_battle_open())
	# Real drops happen from an active state; the client only emits a state
	# transition when the state actually changes.
	client._set_state("in_world")
	client._handle_socket_closed("network_down")
	_check("session.disconnect_abandons_battle", not session.is_in_battle() and not ui.is_battle_open() and ui.get_last_result() == "abandoned"
		and world.player.input_locked == false and client.get_battle_id() == "",
		"in_battle=%s result='%s' locked=%s" % [str(session.is_in_battle()), ui.get_last_result(), str(world.player.input_locked)])

	# --- stop_session while in battle also closes the UI ---------------------
	var start4 := _make_start_payload(false)
	start4["battleId"] = "b-sess-0005"
	client._handle_message({"v": 1, "id": "s-900011", "type": "battle.start", "payload": start4}, "battle.start", start4)
	session.stop_session()
	_check("session.stop_session_closes_battle", not session.is_in_battle() and not ui.is_battle_open() and world.player.input_locked == false,
		"in_battle=%s locked=%s" % [str(session.is_in_battle()), str(world.player.input_locked)])

	world.queue_free()
	await get_tree().process_frame
