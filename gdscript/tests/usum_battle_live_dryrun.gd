extends Node
## Dry run of gdscript/tests/usum_battle_live.gd against the in-process mock
## server (no Java server, no sidecar). It starts the mock on an ephemeral port,
## points the live script at it through PW_BATTLE_URL and acts as a tiny scripted
## "battle server":
##   auth.login -> auth.ok ; world.enter -> world.snapshot
##   player.move -> first time: battle.start (2 initial switch events, a status
##                  move listed first so the live script must pick the damaging
##                  move) ; second time (after battle 1 ended): battle #2
##   battle.action move -> turn/move/effectiveness/damage ... faint/end/battle.end
##                  (win after 2 thunder shocks; anything else -> BATTLE_ACTION_INVALID)
##   battle.action item pokeball in battle #2 -> ball/capture/end/battle.end (capture)
##   player.move while a battle is active -> error BATTLE_ACTIVE
## The live script calls get_tree().quit() itself, so the process exit code and
## the LIVE RESULT / QUIT_OK lines on stdout are the real live script's.
##
## Run: godot_run_headless(project_path="D:\\Code\\pokeworld",
##          scene="gdscript/tests/usum_battle_live_dryrun.tscn", timeout_ms=60000)

const MockServerScript := preload("res://gdscript/tests/usum_net_mock_server.gd")
const LiveScene := preload("res://gdscript/tests/usum_battle_live.tscn")

var _mock = null
var _cursor: int = 0
var _battle_id: String = ""
var _battle_counter: int = 0
var _seq: int = 0
var _opp_hp: int = 13
var _turn: int = 1


func _ready() -> void:
	_mock = MockServerScript.new()
	if not _mock.start():
		print("DRYRUN FAIL mock.start")
		get_tree().quit(1)
		return
	OS.set_environment("PW_BATTLE_URL", "ws://127.0.0.1:%d" % _mock.get_port())
	OS.set_environment("PW_BATTLE_USER", "")
	OS.set_environment("PW_BATTLE_PASS", "")
	print("INFO dryrun mock port = %d" % _mock.get_port())
	var live = LiveScene.instantiate()
	live.name = "UsumBattleLive"
	add_child(live)


func _process(_delta: float) -> void:
	if _mock == null:
		return
	_mock.poll()
	var cid: int = _mock.get_latest_client_id()
	if cid < 0:
		return
	while _cursor < _mock.received.size():
		var msg: Dictionary = _mock.received[_cursor]
		_cursor += 1
		if int(msg.get("client", -1)) != cid:
			continue
		var payload = msg.get("payload", {})
		_handle(str(msg.get("type", "")), payload if payload is Dictionary else {}, str(msg.get("id", "")))


func _handle(t: String, payload: Dictionary, req_id: String) -> void:
	var reply_id := "s-" + req_id.substr(2)
	match t:
		"auth.login":
			_send("auth.ok", {"token": "tok-dryrun", "character": {"id": 1, "name": "DryRun", "mapId": "area_3070"}}, reply_id)
		"world.enter":
			_send("world.snapshot", {"mapId": "area_3070", "self": {"characterId": 1, "name": "DryRun", "pos": {"x": 0.0, "y": 0.0, "z": 0.0}, "yaw": 0.0}, "players": []}, reply_id)
		"player.move":
			if _battle_id != "":
				_send_error("BATTLE_ACTIVE", "battle active")
				return
			_start_battle()
		"battle.action":
			_handle_action(payload)
		"world.map_change":
			_send_error("MAP_CHANGE_REJECTED", "dryrun does not change maps")
		"ping":
			_send("pong", payload)
		_:
			pass


func _start_battle() -> void:
	_battle_counter += 1
	_battle_id = "b-dry0000%d" % _battle_counter
	_seq = 0
	_opp_hp = 13
	_turn = 1
	_send("battle.start", {
		"battleId": _battle_id, "kind": "wild",
		"self": {
			"speciesId": "pikachu", "level": 5, "hp": 20, "maxHp": 20, "status": null,
			"moves": [
				{"id": "growl", "name": "Growl", "type": "normal", "category": "status", "power": null, "accuracy": 100, "pp": 40, "maxpp": 40},
				{"id": "thundershock", "name": "Thunder Shock", "type": "electric", "category": "special", "power": 40, "accuracy": 100, "pp": 30, "maxpp": 30},
			],
		},
		"opponent": {"speciesId": "rattata", "level": 3, "hp": 13, "maxHp": 13, "status": null},
		"turn": 1, "resume": false, "lastSeq": -1,
		"balls": {"pokeball": 10, "greatball": 2},
	})
	_event({"type": "switch", "side": "self", "speciesId": "pikachu", "hp": 20, "maxHp": 20})
	_event({"type": "switch", "side": "opponent", "speciesId": "rattata", "hp": 13, "maxHp": 13})


func _handle_action(payload: Dictionary) -> void:
	if _battle_id == "" or str(payload.get("battleId", "")) != _battle_id:
		_send_error("BATTLE_NOT_FOUND", "no battle")
		return
	var action := str(payload.get("action", ""))
	if action == "move":
		if _battle_counter != 1:
			_send_error("BATTLE_ACTION_INVALID", "dryrun battle#2 only takes an item")
			return
		if str(payload.get("moveId", "")) != "thundershock":
			_send_error("BATTLE_ACTION_INVALID", "expected thundershock, got '%s'" % str(payload.get("moveId", "")))
			return
		_turn += 1
		_event({"type": "turn", "turn": _turn})
		_event({"type": "move", "side": "self", "moveId": "thundershock", "moveName": "Thunder Shock", "target": "opponent"})
		_event({"type": "effectiveness", "target": "opponent", "value": 2})
		_opp_hp = max(_opp_hp - 7, 0)
		_event({"type": "damage", "target": "opponent", "amount": 7, "hp": _opp_hp, "maxHp": 13})
		if _opp_hp <= 0:
			_event({"type": "faint", "target": "opponent"})
			_event({"type": "end", "winner": "self"})
			_finish_battle("win", {"turn": _turn, "turns": _turn, "self": {"speciesId": "pikachu", "hp": 20, "maxHp": 20}, "opponent": {"speciesId": "rattata", "hp": 0, "maxHp": 13}, "caught": null})
	elif action == "item":
		if _battle_counter == 2 and str(payload.get("itemId", "")) == "pokeball":
			_event({"type": "ball", "itemId": "pokeball", "shakes": 3, "caught": true})
			_event({"type": "capture", "speciesId": "rattata", "level": 3})
			_event({"type": "end", "winner": "self"})
			_finish_battle("capture", {"turn": _turn, "turns": _turn, "self": {"speciesId": "pikachu", "hp": 20, "maxHp": 20}, "opponent": {"speciesId": "rattata", "hp": _opp_hp, "maxHp": 13}, "caught": {"speciesId": "rattata", "level": 3, "hp": 13, "maxHp": 13}})
		else:
			_send_error("BATTLE_ACTION_INVALID", "unexpected item in battle#%d" % _battle_counter)
	elif action == "run":
		_event({"type": "run", "ok": true})
		_event({"type": "end", "winner": "opponent"})
		_finish_battle("run", {"turn": _turn, "turns": _turn, "self": {"speciesId": "pikachu", "hp": 20, "maxHp": 20}, "opponent": {"speciesId": "rattata", "hp": _opp_hp, "maxHp": 13}, "caught": null})
	else:
		_send_error("BATTLE_ACTION_INVALID", "bad action '%s'" % action)


func _finish_battle(result: String, state: Dictionary) -> void:
	_send("battle.end", {"battleId": _battle_id, "result": result, "state": state})
	_battle_id = ""


func _event(ev: Dictionary) -> void:
	_send("battle.event", {"battleId": _battle_id, "seq": _seq, "event": ev})
	_seq += 1


func _send(msg_type: String, payload: Dictionary, id: String = "") -> void:
	var cid: int = _mock.get_latest_client_id()
	if cid >= 0:
		_mock.send_to(cid, msg_type, payload, id)
	print("DRYRUN -> %s payload=%s" % [msg_type, str(payload)])


func _send_error(code: String, message: String) -> void:
	_send("error", {"code": code, "message": message, "refId": ""})
